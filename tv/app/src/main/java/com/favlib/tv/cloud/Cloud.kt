package com.favlib.tv.cloud

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.favlib.tv.data.*
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.watch.WatchCache
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.json.JSONObject
import java.util.UUID

/** TV-private overlay. Never edit LibrarySnapshot or send account or file references to the phone. */
internal object Cloud {
    private lateinit var context: Context
    private val prefs by lazy {
        val master = MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build()
        EncryptedSharedPreferences.create(context,"cloud_private",master,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM)
    }
    private val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
    private val mutex = Mutex()
    @Volatile private var vault = Vault()
    private val missed = hashMapOf<String,Long>()
    val playback = MutableStateFlow(false)
    val progress = MutableStateFlow("")
    val fraction = MutableStateFlow(0f)
    val state = MutableStateFlow(CloudIndex())
    val message = MutableStateFlow("")
    val busy = MutableStateFlow(false)
    private var unlocked = false
    val scanning = MutableStateFlow(false)
    fun init(c: Context) {
        context = c.applicationContext
        scope.launch {
            try {
                mutex.withLock {
                    prefs.getString("v1",null)?.let { vault = Json.decodeFromString<Vault>(it) }
                    unlocked = true
                }
                Graph.library.snapshot.collect { mutex.withLock { rebuild() } }
            } catch (_: Exception) { message.value = "تعذّر فتح التخزين المشفّر" }
        }
        scope.launch {
            while (isActive) {
                delay(900)
                if (!vault.automatic || busy.value) continue
                try { advance() }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) {
                    progress.value = "تعذّر حفظ الفحص، بنحاول بعد شوي"
                    delay(60_000)
                }
            }
        }
        scope.launch {
            delay(30_000)
            while (isActive) {
                val stale = vault.accounts.filter { System.currentTimeMillis()-it.refreshed > 24*3600_000L }
                for (a in stale) {
                    if (!busy.value && !playback.value && vault.accounts.contains(a)) refresh(a.slot)?.join()
                }
                delay(6*3600_000L)
            }
        }
    }

    fun settings() = vault.copy(accounts=emptyList(),prints=emptyMap(),looks=emptyMap(),refs=emptyMap(),visited=emptySet())

    // Ranking every file against every work after each probe was O(files x works x pictures x frames) with
    // ~files x works objects, under the lock. Only the probed file changes between two probes, so keep its
    // shortlist until the inputs change. Always used under [mutex].
    private var rankInputs: List<Any?> = emptyList()
    private var rankDay: java.time.LocalDate? = null
    private val ranks = HashMap<Pair<CloudFile,Int>,List<Suggestion>>()
    private fun rebuild() {
        val v = vault
        val snapshot = Graph.library.snapshot.value
        val posters = if (v.prints.isEmpty()) emptyMap() else snapshot.works.mapNotNull { w ->
            v.prints[w.p]?.let { w.key to it }
        }.toMap()
        val today = java.time.LocalDate.now()
        val inputs = listOf(snapshot,v.person,v.studio,v.prints,v.refs,v.looks)
        if (today != rankDay || inputs.size != rankInputs.size || inputs.indices.any { inputs[it] !== rankInputs[it] }) {
            ranks.clear()
            rankInputs = inputs
            rankDay = today
        }
        val used = HashSet<Pair<CloudFile,Int>>()
        state.value = makeIndex(v,snapshot,posters,today) { f, works ->
            val key = f to works.size
            used.add(key)
            ranks.getOrPut(key) { shortlist(suggest(f,works,posters,v.refs,v.looks)) }
        }
        ranks.keys.retainAll(used)
        scanning.value = v.automatic
    }

    // Scan results are kept in memory and written at most every 30 s (and when the scan pauses): the whole
    // vault is re-encoded and re-encrypted on every write, which on a big account is megabytes per probe.
    @Volatile private var dirty = false
    private var written = 0L
    private fun persist(v: Vault) {
        check(unlocked && prefs.edit().putString("v1",Json.encodeToString(v)).commit())
        dirty = false
        written = System.currentTimeMillis()
        vault = v
        rebuild()
    }
    private fun keep(v: Vault) {
        check(unlocked)
        vault = v
        dirty = true
        rebuild()
    }
    private fun flush() { if (dirty) persist(vault) }
    private fun job(block: suspend () -> String): Job? {
        if (!busy.compareAndSet(false,true)) return null
        message.value = "لحظة…"
        return scope.launch {
            try { message.value = mutex.withLock { check(unlocked); block() } }
            catch (_: TimeoutCancellationException) { message.value = "انتهت مهلة الاتصال، جرّب مرة ثانية" }
            catch (_: CancellationException) { message.value = "وقفنا الفحص" }
            catch (_: Exception) { message.value = "تعذّر الربط أو التحديث، تأكد من الدخول ورمز التحقق والاتصال" }
            finally { busy.value = false }
        }
    }
    fun reset() = job {
        check(vault.accounts.isEmpty())
        missed.clear()
        persist(Vault())
        "فكّينا ربط الممثلة"
    }
    fun setup(person: String, studio: String, alias: String, date: String) = job {
        require(vault.accounts.isEmpty() || vault.person == person)
        require(studio.isNotBlank() && alias.isNotBlank())
        val p = checkNotNull(Graph.library.performer(person))
        require(com.favlib.tv.sites.CreatorCatalog.eligible(p))
        if (date.isNotBlank()) {
            val day = java.time.LocalDate.parse(date)
            require(day <= java.time.LocalDate.now() && com.favlib.tv.sites.CreatorCatalog.eligible(p,day))
        }
        persist(vault.copy(person=person,studio=studio.trim(),alias=alias.trim(),photoDate=date,fetched=0))
        "حفظنا الربط على هالتلفزيون"
    }
    fun refresh(slot: Int, email: String = "", password: String = "", code: String = "") = job {
        require(slot in 1..5 && vault.person.isNotBlank())
        val old = vault.accounts.find { it.slot==slot }
        val input = if (password.isEmpty()) {
            requireNotNull(old)
            JSONObject().put("user",old.user).put("key",old.key).put("sid",old.sid)
        } else JSONObject().put("email",email.trim()).put("password",password).put("secondFactorCode",code.trim())
        val a = MegaClient.index(context,input.toString())
        if (vault.accounts.any { (it.slot==slot) != (it.user==a.user) }) {
            MegaClient.logout(a.sid)
            return@job "هالحساب مربوط بمكان ثاني، أو الخانة لحساب مختلف"
        }
        val before = old?.files?.associateBy { it.node }.orEmpty()
        val files = a.files.filter { !it.photo || slot == 5 }.map { f ->
            before[f.node]?.takeIf { it.secret == f.secret && it.size == f.size }?.copy(name=f.name)
                ?: f.copy(id=UUID.randomUUID().toString())
        }
        val updated = a.copy(slot=slot,files=files,refreshed=System.currentTimeMillis())
        persist(vault.copy(accounts=vault.accounts.filterNot { it.slot==slot } + updated))
        if (old != null && old.sid != a.sid) MegaClient.logout(old.sid)
        MegaClient.clear()
        "فهرسنا "+files.size+" ملف بالحساب "+slot
    }
    fun remove(slot: Int) = job {
        val a = vault.accounts.first { it.slot==slot }
        persist(vault.copy(accounts=vault.accounts-a, automatic=vault.automatic && vault.accounts.size>1))
        MegaClient.clear()
        if (MegaClient.logout(a.sid)) "فصلنا الحساب" else "حذفناه محليًا، أنهِ الجلسة من MEGA"
    }
    private fun update(id: String, edit: (CloudFile) -> CloudFile) {
        persist(vault.copy(accounts=vault.accounts.map { a ->
            a.copy(files=a.files.map { if (it.id == id) edit(it) else it })
        }))
    }
    fun match(id: String, key: String) = job {
        update(id) { it.copy(manual=key) }
        if (key.isEmpty()) "فكّينا الربط" else "حفظنا اختيارك"
    }
    fun stopScan() = job {
        persist(vault.copy(automatic=false))
        progress.value=""
        "وقفنا الفحص وحفظنا تقدّمك"
    }
    fun inspect() = job {
        require(vault.accounts.isNotEmpty())
        progress.value = "أراجع الملفات اللي فحصناها"
        persist(vault.copy(automatic=true,fetched=0))
        ""
    }

    private fun paused() = playback.value || !com.favlib.tv.diag.DiagMonitor.foreground

    // A single consumer. Network and media reads never hold the vault lock. Check the snapshot
    // again before committing so an unlink or a manual correction always wins the race.
    private var catalog: LibrarySnapshot? = null
    private var config = ""
    private var eligible = emptyList<Work>()
    private var wakeAt = 0L
    private var previous: Vault? = null
    private val started = System.currentTimeMillis()
    private suspend fun advance() {
        if (dirty && (paused() || System.currentTimeMillis()-written >= 30_000L)) mutex.withLock { flush() }
        val v = vault
        val now = System.currentTimeMillis()
        val lib = Graph.library.snapshot.value
        if (paused()) {
            progress.value="الفحص موقف مؤقتًا، بنكمّل بعد المشاهدة"
            previous=null
            return
        }
        if (lib.performers.isEmpty() || state.value.person!=v.person) {
            progress.value="ننتظر بيانات المكتبة"
            return
        }
        if (previous===v && catalog===lib && now<wakeAt) return
        val key = v.person + "|" + v.studio + "|" + v.accounts.any { it.slot==5 }
        if (catalog!==lib || key!=config) {
            val mixed = v.accounts.any { it.slot==5 }
            eligible = allowedWorks(v,lib).filter { mixed || sameStudio(it.s,v.studio) }
            catalog=lib
            config=key
        }
        val todo = plan(v,now)
        fraction.value = todo.done.toFloat()/todo.total.coerceAtLeast(1)
        val left = todo.total-todo.done
        val line = "فحصنا "+todo.done+" من "+todo.total+" · باقي "+left
        if (eligible.isNotEmpty() && now-v.fetched>24*3600_000L) {
            progress.value="أراجع المدة بالثواني وصور الأعمال"
            val p=lib.performers.singleOrNull { it.id==v.person } ?: return
            val fresh=References.catalog(p,eligible) { paused() || vault!==v }
            if (paused() || !com.favlib.tv.discover.DiscoverKeys.has.value.any && v.fetched==0L && now-started<10_000) return
            mutex.withLock {
                if (vault===v) keep(v.copy(refs=v.refs+fresh,fetched=if(fresh.isEmpty()) now-23*3600_000L else now))
            }
            return
        }
        val unread = unhashed(v)
        val due = unread.firstOrNull { (a,f) -> a.quotaUntil<=now && f.retryAt<=now }
        if (due!=null) {
            progress.value="أتعرف على الملفات من بصمتها · باقي "+unread.size
            // one batch per account, committed together: re-indexing after every file would cost more than reading it
            val (account,_) = due
            var quota = 0L
            val read = HashMap<String,CloudFile>()
            for ((a,f) in unread) {
                if (a!==account || f.retryAt>now) continue
                if (read.size>=8 || quota>0 || paused() || vault!==v) break
                val probe = Probe(a.sid,f) { paused() || vault!==v }
                val hash = runCatching { probe.oshash() }.getOrNull()
                quota = probe.quotaSeconds
                if (hash!=null) read[f.id]=f.copy(oshash=hash)
                else if (quota==0L && !paused() && vault===v) read[f.id]=f.copy(retryAt=System.currentTimeMillis()+30*60_000L)
            }
            mutex.withLock {
                if (vault===v && (read.isNotEmpty() || quota>0)) {
                    val changed = account.copy(files=account.files.map { read[it.id] ?: it },
                        quotaUntil=if (quota>0) System.currentTimeMillis()+quota*1000 else account.quotaUntil)
                    keep(v.copy(accounts=v.accounts.map { if (it.slot==account.slot) changed else it }))
                }
            }
            return
        }
        val pages=eligible.mapNotNull { w ->
            val ref=v.refs[w.key]
            val url=References.studioPage(w.u).ifEmpty { ref?.page.orEmpty() }
            if (url.isNotEmpty() && url !in v.visited && (ref==null || ref.seconds==0 || ref.pictures.size<2))
                w to url else null
        }
        if (pages.isNotEmpty()) {
            progress.value="أراجع صور الاستوديو · باقي "+pages.size
            val (w,url)=pages.first()
            val info=References.publicInfo(url,w)
            val old=v.refs[w.key] ?: Reference()
            mutex.withLock {
                if(vault===v) keep(v.copy(visited=v.visited+url,
                    refs=if(info==null) v.refs else v.refs+(w.key to info.plus(old))))
            }
            return
        }
        val covers=eligible.flatMap { listOf(it.p)+v.refs[it.key]?.pictures.orEmpty() }
            .filter { it.isNotBlank() }.distinct()
        val missing = covers.filter { it !in v.looks && missed.getOrDefault(it,0L)<=now }
        if (missing.isNotEmpty()) {
            progress.value = line+" · أقارن الأغلفة، باقي "+missing.size
            val looks = v.looks.toMutableMap()
            for (ref in missing.take(8)) {
                if (paused() || vault!==v) break
                val hash = try { Probe.poster(context,ref) }
                    catch (e: CancellationException) { throw e }
                    catch (_: Exception) { null }
                if (hash==null) missed[ref]=now+6*3600_000L else looks[ref]=hash
            }
            mutex.withLock {
                if (vault===v && looks.size!=v.looks.size) keep(v.copy(looks=looks))
            }
            return
        }
        val extra = if (todo.next==null) deeper(v,state.value,now) else emptyList()
        val next = todo.next ?: extra.firstOrNull { (a,f) -> a.quotaUntil<=now && f.retryAt<=now }
        if (next==null) {
            progress.value = when {
                extra.isNotEmpty() -> "بانتظار إعادة محاولة المقارنة · باقي "+extra.size
                left==0 -> "تم الفحص · "+todo.done+" فيديو · "+eligible.count { (v.refs[it.key]?.seconds ?: 0)>0 }+" عمل بالثواني · "+state.value.hashed+" بالبصمة · نتابع الجديد"
                todo.limited -> line+" · ننتظر تجدد حصة MEGA"
                else -> line+" · بنعيد محاولة الملفات المتعثرة تلقائيًا"
            }
            previous=v
            wakeAt=minOf(now+60_000L,todo.retry)
            return
        }
        val (account,file) = next
        progress.value = if (file.checked) "أقارن لقطات إضافية · باقي "+extra.size else line+" · حساب "+account.slot
        val probe = Probe(account.sid,file) { paused() || vault!==v }
        val result = Probe.lock.withLock { runCatching { probe.inspect(extra=file.checked) }.getOrNull() }
        if (paused() && probe.quotaSeconds==0L) return
        mutex.withLock {
            if (vault!==v) return@withLock
            val time = System.currentTimeMillis()
            val updated = when {
                probe.quotaSeconds>0 -> file
                result?.checked==true && (!file.checked || result.detailed) -> result.copy(retryAt=0)
                else -> file.copy(retryAt=time+30*60_000L)
            }
            val changed = account.copy(files=account.files.map { if (it.id==file.id) updated else it },
                quotaUntil=if (probe.quotaSeconds>0) time+probe.quotaSeconds*1000 else 0)
            keep(v.copy(accounts=v.accounts.map { if (it.slot==account.slot) changed else it }))
        }
    }
    suspend fun preview(file: CloudFile, date: String): android.graphics.Bitmap? = withContext(Dispatchers.IO) {
        val v = vault
        val day = java.time.LocalDate.parse(date)
        val p = checkNotNull(Graph.library.performer(v.person))
        require(day <= java.time.LocalDate.now() && com.favlib.tv.sites.CreatorCatalog.eligible(p,day))
        require(state.value.pending.any { it.second.id==file.id })
        val a = v.accounts.first { file in it.files }
        Probe.lock.withLock { Probe(a.sid,file).preview() }
    }
    fun resolve(id: String): Pair<Account,CloudFile>? {
        val index = state.value
        if (index.person.isBlank()) return null
        if (index.works.values.none { files -> files.any { it.id == id } } &&
            index.photos.none { it == "https://cloud.invalid/$id.jpg" }) return null
        for (a in vault.accounts) a.files.find { it.id == id }?.let { return a to it }
        return null
    }
    fun play(key: String?, nav: AppNav): Boolean {
        if (key==null || key !in state.value.works) return false
        val w = Graph.library.work(key) ?: return false
        val item = WatchItem("local:"+w.key,w.t,w.date,w.p,w.who,workKey=w.key,studio=w.s)
        WatchCache.put(item)
        nav.play(PlayRequest(item.key))
        return true
    }
}
