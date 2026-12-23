package com.favlib.tv.cloud

import com.favlib.tv.ui.components.field
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.theme.FavType
import androidx.compose.ui.graphics.asImageBitmap
import com.favlib.tv.ui.components.FavImage
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import com.favlib.tv.ui.components.tryFocus
import kotlinx.coroutines.delay
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.*
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.theme.Fav
import java.time.LocalDate

@Composable private fun Entry(label: String, value: String, hidden: Boolean = false, modifier: Modifier = Modifier,
                              keyboard: KeyboardType = if (hidden) KeyboardType.Password else KeyboardType.Text,
                              change: (String)->Unit) {
    var focus by remember { mutableStateOf(false) }
    Text(label,color=Fav.muted,style=FavType.meta)
    BasicTextField(value,{ change(it.take(300)) },
        modifier.fillMaxWidth().onFocusChanged { focus=it.isFocused }.field(focus),
        singleLine=true, textStyle=MaterialTheme.typography.bodyLarge.copy(color=Fav.text),
        cursorBrush=SolidColor(Fav.gold), keyboardOptions=KeyboardOptions(
            keyboardType=keyboard, autoCorrectEnabled=false),
        visualTransformation=if(hidden) PasswordVisualTransformation() else VisualTransformation.None)
}

@Composable internal fun CloudDialog(person: String = "", close: () -> Unit) {
    val index by Cloud.state.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val msg by Cloud.message.collectAsState()
    val busy by Cloud.busy.collectAsState()
    val scanning by Cloud.scanning.collectAsState()
    val progress by Cloud.progress.collectAsState()
    val fraction by Cloud.fraction.collectAsState()
    val cfg = Cloud.settings()
    val id = cfg.person.ifBlank { person }
    val name = lib.performers.firstOrNull { it.id == id }?.name
    var screen by remember { mutableStateOf("main") }
    var slot by remember { mutableIntStateOf(0) }
    var selected by remember { mutableStateOf<CloudFile?>(null) }
    var studio by remember { mutableStateOf(cfg.studio) }
    var alias by remember { mutableStateOf(cfg.alias) }
    var date by remember { mutableStateOf(cfg.photoDate) }
    // D-pad: every page of the dialog starts on its first control (a closed page would leave focus nowhere).
    val first = remember { FocusRequester() }
    val fallback = remember { FocusRequester() }
    val start = Modifier.focusRequester(first)
    LaunchedEffect(screen,selected?.id) { delay(80); if (!first.tryFocus()) fallback.tryFocus() }
    fun back() {
        if (selected != null) selected=null
        else if (screen!="main") screen="main" else close()
    }
    Dialog(onDismissRequest=::back,properties=DialogProperties(usePlatformDefaultWidth=false,securePolicy=SecureFlagPolicy.SecureOn)) {
        Column(Modifier.fillMaxHeight().panel(690.dp),
            verticalArrangement=Arrangement.spacedBy(8.dp)) {
            Text("التخزين السحابي"+(name?.let { ": "+it } ?: ""),color=Fav.text,style=FavType.section)
            if (msg.isNotEmpty() && screen!="login" && screen!="setup") Text(msg,color=Fav.text,maxLines=2)
            val f = selected
            key(screen,f?.id) {
                if (screen=="login") {
                    var email by remember { mutableStateOf("") }
                    var pass by remember { mutableStateOf("") }
                    var code by remember { mutableStateOf("") }
                    Text("حساب MEGA رقم $slot. نحفظ الجلسة مشفّرة على التلفزيون بس",color=Fav.text)
                    Entry("البريد",email,modifier=start,keyboard=KeyboardType.Email) { email=it }
                    Entry("كلمة المرور",pass,true) { pass=it }
                    Entry("رمز التحقق لو مفعّل",code,true,keyboard=KeyboardType.NumberPassword) { code=it.filter(Char::isDigit).take(8) }
                    FavButton("اربط وافهرس ملفاتي",{
                        Cloud.refresh(slot,email,pass,code)
                        pass=""; code=""; screen="main"
                    },enabled=!busy && email.isNotBlank() && pass.isNotEmpty())
                } else if (screen=="setup") {
                    Entry("استوديو الحسابات الأربعة مثل ما هو بالمكتبة",studio,modifier=start) { studio=it }
                    Entry("اسم الممثلة عند هالاستوديو",alias) { alias=it }
                    Entry("أقدم تاريخ تصوير مؤكّد لصور الحساب الخامس (YYYY-MM-DD) أو اتركه فاضي عشان تخفيها",date) { date=it }
                    Text("اربط حساباتك الخاصة بهالممثلة بس. تأكّد إن الصور لها وحدها وعمرها وقتها ١٨ أو أكثر.",color=Fav.muted)
                    FavButton("تأكيد وحفظ",{ Cloud.setup(id,studio,alias,date.trim()); screen="main" },
                        enabled=!busy && studio.isNotBlank() && alias.isNotBlank() && (date.isBlank() ||
                            runCatching { val day=LocalDate.parse(date.trim())
                                !day.isAfter(LocalDate.now()) && lib.performers.any { it.id==id &&
                                    com.favlib.tv.sites.CreatorCatalog.eligible(it,day) } }.getOrDefault(false)))
                } else if (screen=="remove") {
                    Text("تفصل الحساب $slot وتحذف ربط ملفاته من التلفزيون؟ ملفاتك في MEGA ما تتغيّر.",color=Fav.text)
                    FavButton("افصل الحساب",{ Cloud.remove(slot); screen="main" },start,enabled=!busy)
                } else if (screen=="review") {
                    if (f==null) {
                        Text("اختر ملف عشان تربطه بعمل أو تغيّر الربط",color=Fav.text)
                        LazyColumn(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                            itemsIndexed(index.pending) { i,(n,file) ->
                                FavButton(file.name,{ slot=n; selected=file },(if (i==0) start else Modifier).fillMaxWidth(),dense=true,
                                    sub="حساب "+n+" · "+file.seconds+" ث · "+file.size/1048576+" م.ب · "+index.reasons[file.id].orEmpty())
                            }
                            for ((wk,files) in index.works) items(files) { file ->
                                FavButton(file.name,{ Cloud.match(file.id,"") },Modifier.fillMaxWidth(),enabled=!busy,
                                    sub="فك الربط مع "+lib.works.find { it.key==wk }?.t,dense=true)
                            }
                        }
                    } else {
                        Text(f.name+"، "+f.seconds+" ثانية",color=Fav.text)
                        var confirmed by remember { mutableStateOf("") }
                        var checkDate by remember { mutableStateOf("") }
                        if (confirmed.isEmpty()) {
                            Entry("للمعاينة فقط، أكّد أقدم تاريخ تصوير للمقطع الفردي (YYYY-MM-DD)",checkDate,modifier=start) { checkDate=it }
                            FavButton("أؤكد إن المقطع لها وحدها، عاين", { confirmed=checkDate },dense=true,
                                enabled=runCatching { val day=LocalDate.parse(checkDate)
                                    day<=LocalDate.now() && lib.performers.any { it.id==id && com.favlib.tv.sites.CreatorCatalog.eligible(it,day) }
                                }.getOrDefault(false))
                        } else {
                            val preview by produceState<android.graphics.Bitmap?>(null,f,confirmed) {
                                value=runCatching { Cloud.preview(f,confirmed) }.getOrNull()
                            }
                            preview?.let { androidx.compose.foundation.Image(it.asImageBitmap(),null,Modifier.height(108.dp)) }
                                ?: Text("المعاينة ما وصلت للحين",color=Fav.muted)
                        }
                        val ranked = remember(f.id,lib,index.review[f.id]) {
                            val best = index.review[f.id].orEmpty().map { it.work }
                            (best + allowedWorks(cfg,lib,LocalDate.now()).filter { slot==5 || sameStudio(it.s,cfg.studio) }).distinctBy { it.key }
                        }
                        LazyColumn(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                            itemsIndexed(ranked) { i,work ->
                                val hint = index.review[f.id]?.find { it.work.key==work.key }
                                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                                    val ref=hint?.picture?.ifBlank { work.p } ?: work.p
                                    if(ref.isNotBlank()) FavImage(ref,100.dp,60.dp,Modifier.size(100.dp,60.dp))
                                    FavButton(work.t,{ Cloud.match(f.id,work.key); selected=null },
                                        (if (i==0 && confirmed.isNotEmpty()) start else Modifier).weight(1f),
                                        sub=if (hint!=null) hint.reason+"   "+work.date else work.s+"   "+work.date,
                                        enabled=!busy,dense=true)
                                }
                            }
                        }
                    }
                } else {
                    if (name==null) Text("افتح صفحة الممثلة من المكتبة واختر ربط التخزين السحابي",color=Fav.text)
                    if (cfg.person.isNotBlank() && index.slots.isEmpty())
                        FavButton("فك ربط الممثلة",{ Cloud.reset(); close() },enabled=!busy,dense=true)
                    if (name!=null) FavButton("اضبط الاستوديو والاسم والصور",{ screen="setup" },start,enabled=!busy,dense=true)
                    if ((index.person==id && id.isNotBlank()) || index.slots.isNotEmpty()) {
                        Text("١–٤ للاستوديو المحدد، و٥ للفيديوهات والصور من أي استوديو",color=Fav.text)
                        LazyColumn(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                            items(5) { pos ->
                                val n = pos+1
                                Row(horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                                    val count = index.slots[n]
                                    FavButton(if(count==null) "اربط حساب $n" else "تحديث $n ($count ملف)",{
                                        slot=n
                                        if(count==null) screen="login" else Cloud.refresh(n)
                                    },enabled=!busy,dense=true)
                                    if(count!=null) {
                                        FavButton("جدّد الدخول",{slot=n; screen="login"},enabled=!busy,dense=true)
                                        FavButton("فصل",{slot=n; screen="remove"},enabled=!busy,dense=true)
                                    }
                                }
                            }
                        }
                        if (scanning) {
                            Text(progress,color=Fav.text,maxLines=2)
                            Box(Modifier.fillMaxWidth().height(5.dp).background(Fav.line)) {
                                Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(Fav.gold))
                            }
                            FavButton("وقف الفحص التلقائي",{ Cloud.stopScan() },enabled=!busy,dense=true)
                        } else FavButton("افحص الكل وتابع الجديد تلقائيًا",{ Cloud.inspect() },
                            sub="يستخدم من حصة MEGA، حتى ٤ م.ب لكل جولة فحص للفيديو",
                            enabled=!busy && index.slots.isNotEmpty(),dense=true)
                        FavButton("راجع الملفات: "+index.pending.size+" بدون ربط، "+index.works.size+" عمل",{ screen="review" },dense=true)
                    }
                }
            }
            FavButton("رجوع",::back,Modifier.focusRequester(fallback),dense=true)
        }
    }
}
