package com.favlib.tv.ui.menus

// The order of every menu of the TV app in one place (docs/MENUS.md, docs/PLAN-V4.md «Order rules»). Pure, tested by MenusTest:
// the screens draw what is listed here, so a new entry belongs here first.

/** The side rail, by how often he needs a page. Values are [com.favlib.tv.ui.Routes]. */
val RAIL = listOf("home", "watch", "library", "works", "discover", "clips", "news", "stats", "settings")

/** Places to go from the watch section: a shelf at the top of «لك», behind «المزيد» on the other tabs. Never among the filters. */
enum class Place(val id: String, val title: String) {
    NEXT("queue", "التالي"), TIME("time", "على قد وقتك"), CHANNEL("channel", "قناتك"), SAVED("saved", "محفوظاتي"), GLIMPSES("glimpses", "لمحات"), MOMENTS("moments", "لحظاتي"),
    FOLLOWS("follows", "القنوات"), ROWS("myRows", "صفوفي"),
}

/** The words of an action are the same wherever it is offered. */
object Say {
    fun queue(on: Boolean) = if (on) "شيله من «للمشاهدة»" else "أضفه للمشاهدة"
    fun seen(on: Boolean) = if (on) "ما شفته" else "علّمه شفته"
    fun rate(on: Boolean) = if (on) "غيّر تقييمه" else "قيّمه"
    fun rateHer(on: Boolean) = if (on) "غيّر تقييمها" else "قيّمها"
    fun fav(on: Boolean) = if (on) "شيلها من المفضلة" else "أضفها للمفضلة"
    fun pin(on: Boolean, her: Boolean = false) = if (on) (if (her) "شيلها من صفوفي" else "شيله من صفوفي") else if (her) "ثبّتها في صفوفي" else "ثبّته في صفوفي"
}

/** A line of the card menu, in the one order it always has; [group] = between two dividers. */
enum class CardAct(val group: Int) {
    PLAY(0), NEXT(0), SOURCES(0),
    QUEUE(1), SEEN(1), RATE(1),
    PAGE(2), SIMILAR(2), WHO(2), STUDIO(2), CHANNEL(2), WHAT(2),
    OLD_COPY(3),
    NOT_SUGGEST(4), NOT_HER(4), HIDE(4),
}

/** What is true of a card: decides which lines its menu has, never their order. */
data class CardFacts(
    /** A library work, or something of an add-on: has a page of its own. */
    val work: Boolean = false,
    /** A video of a site. */
    val site: Boolean = false,
    /** Not out yet: nothing to play or to have seen. */
    val upcoming: Boolean = false,
    val seen: Boolean = false,
    val rateable: Boolean = false,
    val performers: Int = 0,
    val studio: Boolean = false,
    /** A site video that has a page of its own: he watched it, or it is a work of his library. */
    val sitePage: Boolean = false,
    /** OK on the card opens this page already. */
    val opensPage: Boolean = false,
    /** The card is a suggestion: it can be turned away. */
    val suggested: Boolean = false,
    /** A better copy took its place less than a day ago. */
    val upgraded: Boolean = false,
)

fun cardMenu(f: CardFacts): List<List<CardAct>> = CardAct.entries.filter {
    when (it) {
        CardAct.PLAY, CardAct.NEXT, CardAct.SOURCES -> !f.upcoming
        CardAct.QUEUE -> f.work || f.site
        CardAct.SEEN -> (f.work || f.site) && (!f.upcoming || f.seen)
        CardAct.RATE -> f.rateable
        CardAct.SIMILAR -> f.site || (f.work && f.performers > 0)
        CardAct.WHO -> f.performers > 0
        CardAct.STUDIO -> f.studio
        CardAct.CHANNEL, CardAct.WHAT, CardAct.HIDE -> f.site
        CardAct.PAGE -> (f.work || f.sitePage) && !f.opensPage
        CardAct.OLD_COPY -> f.upgraded
        CardAct.NOT_SUGGEST -> f.suggested
        CardAct.NOT_HER -> f.site && f.performers > 0
    }
}.groupBy { it.group }.values.toList()

/** The menu of a performer's card, same idea. */
enum class PersonAct(val group: Int) { OPEN(0), CHANNEL(0), CLIPS(0), FAV(1), RATE(1), ALBUM(2), PIN(2), NOT_SUGGEST(3) }

fun personMenu(known: Boolean, photos: Boolean, suggested: Boolean): List<List<PersonAct>> = PersonAct.entries.filter {
    when (it) { PersonAct.OPEN -> true; PersonAct.ALBUM -> known && photos; PersonAct.NOT_SUGGEST -> suggested; else -> known }
}.groupBy { it.group }.values.toList()

/** The sections of the players' panel, both players. */
enum class PanelPart(val title: String) {
    PLAY("التشغيل"), SOUND("الصوت والترجمة"), PICTURE("الصورة"), MOMENTS("لحظاتي"), THIS("هذا العمل"),
}

/** One option of Settings and the stored keys it changes (none = an action or facts). */
enum class SetOpt(val title: String, vararg val keys: String) {
    LINK("ربط الجوال"), UNLINK("إلغاء الربط"), ARRIVED("اللي وصل من جوالك"),
    ASK("اسألني من وين أشغّل", "ask_source"), PEEK("معاينة على البطاقات", "card_peek"), TRAILER("الإعلان خلف صفحة العمل", "trailer_hero"),
    HISTORY("حد سجل المشاهدة", "history_cap"), CLOUD("التخزين السحابي"), RULES("شروط الروابط"),
    SITES("إدارة المواقع", "siteEnabled", "siteOrder", "userSites"), HEALTH("صحة المواقع"), FULL("10 دقايق وفوق بس", "site_full"),
    NATIVE("شغّل داخل التطبيق", "native"), UNHIDE("رجّع المخفي"),
    NIGHT("صوت الليل", "play_night"), EVEN("نفس علو الصوت", "play_even"), SOFT("بداية هادية للصوت", "play_soft"), CAPTIONS("ترجمة عربية", "play_captions"),
    SMOOTH("حركة ناعمة", "play_smooth"), LOOK("ألوان الفيديو", "play_look"), ZOOM("حجم الصورة", "play_zoom"), INFO("معلومات التشغيل", "play_info"),
    PALETTE("ألوان التطبيق", "look"), ROWS("صفوفي", "rows"), IGNORED("ما تبغاه يُقترح"), HOME_TIME("الرئيسية تتبع الوقت", "home_time"),
    PHOTOS("صور المكتبة تتحرك", "library_photos"), SAVER("شاشة التوقف", "saver_minutes", "saver_names"), DREAM("شاشة توقف للتلفزيون كله"),
    LOCK("قفل التطبيق"), TV_HOME("يطلع في شاشة التلفزيون", "tv_home_row"), FX("خلّصت عليه، هنا بعد"), VPN("VPN للتطبيق"),
    UPDATE("الإصدار"), AUTO_UPDATE("تحديث لحاله", "auto_update"), PERF("مستوى المؤثرات", "perf_fixed"), DIAG("الأداء والأعطال"), CRASH("آخر خطأ"),
}

/** Settings: the categories beside the rail, each with at most seven options. */
enum class SetCat(val id: String, val title: String, vararg options: SetOpt) {
    PHONE("phone", "التلفزيون والجوال", SetOpt.LINK, SetOpt.ARRIVED, SetOpt.UNLINK),
    WATCH("watch", "المشاهدة", SetOpt.ASK, SetOpt.PEEK, SetOpt.TRAILER, SetOpt.CLOUD, SetOpt.HISTORY, SetOpt.RULES, SetOpt.CAPTIONS),
    SITES("sites", "المواقع", SetOpt.SITES, SetOpt.HEALTH, SetOpt.FULL, SetOpt.NATIVE, SetOpt.UNHIDE),
    MEDIA("media", "الصوت والصورة", SetOpt.NIGHT, SetOpt.EVEN, SetOpt.SOFT, SetOpt.SMOOTH, SetOpt.LOOK, SetOpt.ZOOM, SetOpt.INFO),
    LOOK("look", "الشكل والرئيسية", SetOpt.PALETTE, SetOpt.ROWS, SetOpt.HOME_TIME, SetOpt.IGNORED, SetOpt.PHOTOS, SetOpt.SAVER, SetOpt.DREAM),
    PRIVACY("privacy", "الخصوصية والقفل", SetOpt.LOCK, SetOpt.TV_HOME, SetOpt.FX, SetOpt.VPN),
    APP("app", "التطبيق", SetOpt.UPDATE, SetOpt.AUTO_UPDATE, SetOpt.PERF, SetOpt.DIAG, SetOpt.CRASH);

    val options: List<SetOpt> = options.toList()

    companion object { fun of(id: String?): SetCat? = entries.firstOrNull { it.id == id } }
}

/** Kept settings that are changed where they act, in «فلترة» of the watch section, not in Settings. */
val FILTER_KEYS = setOf("browse_views", "site_kind", "site_hd")
