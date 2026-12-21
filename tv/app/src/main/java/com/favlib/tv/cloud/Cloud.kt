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
    private val posters = hashMapOf<String,Long>()
    val state = MutableStateFlow(CloudIndex())
    val message = MutableStateFlow("")
    val busy = MutableStateFlow(false)
    private var unlocked = false
    private var scan: Job? = null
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
            delay(30_000)
            while (isActive) {
                val stale = vault.accounts.filter { System.currentTimeMillis()-it.refreshed > 24*3600_000L }
                for (a in stale) {
                    if (!busy.value && vault.accounts.contains(a)) refresh(a.slot)?.join()
                }
                delay(6*3600_000L)
            }
        }
    }

    fun settings() = vault.copy(accounts=emptyList())
    private fun rebuild() {
        state.value = makeIndex(vault,Graph.library.snapshot.value,posters)
    }
    private fun persist(v: Vault) {
        check(unlocked && prefs.edit().putString("v1",Json.encodeToString(v)).commit())
        vault = v
        rebuild()
    }
    private fun job(block: suspend () -> String): Job? {
        if (!busy.compareAndSet(false,true)) return null
        message.value = "لحظة…"
        return scope.launch {
            try { message.value = mutex.withLock { check(unlocked); block() } }
            catch (_: TimeoutCancellationException) { message.value = "انتهت مهلة الاتصال، جرّب مرة ثانية" }
            catch (_: CancellationException) { message.value = "وقفنا الفحص" }
            catch (_: Exception) { message.value = "تعذّر الربط أو التحديث، تأكد من الدخول ورمز التحقق والاتصال" }
            finally { scanning.value=false; busy.value = false }
        }
    }
    fun reset() = job {
        check(vault.accounts.isEmpty())
        posters.clear()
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
        persist(vault.copy(person=person,studio=studio.trim(),alias=alias.trim(),photoDate=date))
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
        persist(vault.copy(accounts=vault.accounts-a))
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
    fun stopScan() { scan?.cancel() }
    fun inspect() {
        scan = job {
            scanning.value=true
            val v = vault
            val works = allowedWorks(v,Graph.library.snapshot.value)
            for (w in works.filter { it.p.isNotBlank() && it.key !in posters }.take(50)) {
                currentCoroutineContext().ensureActive()
                runCatching { Probe.poster(context,w.p) }.getOrNull()?.let { posters[w.key]=it }
            }
            val remaining = v.accounts.flatMap { a -> a.files.filter { !it.photo && !it.checked }.map { a to it } }
            val files = remaining.shuffled().take(25)
            var count = 0
            var successful = 0
            for ((a,f) in files) {
                currentCoroutineContext().ensureActive()
                message.value = "أفحص ملف "+(++count)+" من "+files.size
                val checked = runCatching { Probe(a.sid,f).inspect() }.getOrNull() ?: continue
                if (checked.checked) { update(f.id) { checked }; successful++ }
            }
            rebuild()
            "فحصنا $successful من $count · راجع اللي ما تطابق"
        }
    }
    suspend fun preview(file: CloudFile, date: String): android.graphics.Bitmap? = withContext(Dispatchers.IO) {
        val v = vault
        val day = java.time.LocalDate.parse(date)
        val p = checkNotNull(Graph.library.performer(v.person))
        require(day <= java.time.LocalDate.now() && com.favlib.tv.sites.CreatorCatalog.eligible(p,day))
        require(state.value.pending.any { it.second.id==file.id })
        val a = v.accounts.first { file in it.files }
        Probe(a.sid,file).preview()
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
