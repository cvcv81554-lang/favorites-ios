import Foundation

// «من المواقع»: البحث عن العمل في مواقع الفيديو وترتيب النتائج، وقراءة رابط الفيديو المباشر من صفحة الموقع.
// نفس منطق التلفزيون (tv/.../sites/Sites.kt و Extract.kt) — أي تعديل هنا يتعدّل هناك.
// واجهات رسمية حيث توجد (Eporner v2، واجهات Pornhub/RedTube للمواقع)، والباقي من صفحة البحث العامة.
// كل شي هنا بدون شبكة (قابل للاختبار)؛ الشبكة في App/SitesNet.swift.

// MARK: الأنواع

public struct SiteQuery: Hashable, Codable, Sendable {
    public var title: String
    public var performers: [String]
    public var studio: String
    public var durSec: Int
    /// صفحة العمل نفسه (مشهد StashDB): تنقرا مرة عشان نعرف الاسم اللي انكتب فيه.
    public var source: String
    /// اسم كل ممثلة في هالعمل بالذات، "" لو نفس اسمها المعروف ([SceneCredits]).
    public var credits: [String]
    public init(title: String, performers: [String] = [], studio: String = "", durSec: Int = 0, source: String = "", credits: [String] = []) {
        self.title = title; self.performers = performers; self.studio = studio; self.durSec = durSec; self.source = source; self.credits = credits
    }
    /// الأسماء في هالعمل: المكتوب فيه لو يختلف.
    public func credited() -> [String] {
        performers.enumerated().map { i, n in i < credits.count && !credits[i].trimmingCharacters(in: .whitespaces).isEmpty ? credits[i] : n }
    }
    /// بحث باسم ممثلة فقط (صفّها، «كل نتايجها»).
    public var performerOnly: Bool { title.trimmingCharacters(in: .whitespaces).isEmpty && performers.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    public var text: String {
        let p = performers.prefix(2).joined(separator: " ")
        return String([p, title.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }.joined(separator: " ").prefix(120))
    }
    /// عمليات البحث بالترتيب، وتوقف أول ما يطلع تطابق قوي: «الممثلة + العنوان» ثم العنوان ثم الأسماء.
    public func variants() -> [String] {
        let t = String(SiteMatch.cleanTitle(title).prefix(110))
        let names = performers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if t.isEmpty { let n = names.prefix(2).joined(separator: " "); return n.isEmpty ? [] : [n] }
        var out: [String] = []
        // الاسم المكتوب في العمل أول، بعده اسمها المعروف
        let used = credited().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let renamed = used != names
        if renamed, let first = used.first { out.append(String("\(first) \(t)".prefix(120))) }
        if let first = names.first { out.append(String("\(first) \(t)".prefix(120))) }
        if SiteMatch.words(t).count >= 2 || names.isEmpty { out.append(t) }
        if renamed { out.append(used.prefix(2).joined(separator: " ")) }
        if !names.isEmpty { out.append(names.prefix(2).joined(separator: " ")) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }
}

public enum SiteKind: String, Sendable { case epornerAPI, pornhubAPI, redtubeAPI, html }
public enum SiteMediaKind: String, Sendable { case eporner, phNetwork, xvideos, spankbang, xhamster, kvs, fourtube, iframe, generic }

public struct SiteDef: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let kind: SiteKind
    /// رابط البحث فيه {q} (مرمّز، المسافة +) أو {qd} (الكلمات بشرطة) و{p} رقم الصفحة.
    public let search: String
    /// للمواقع العادية: نمط المجموعة 1 فيه رابط صفحة الفيديو.
    public let link: String
    public let base: String
    public let official: Bool
    public let browse: String
    /// صفحة الممثلة في الموقع ({slug} = first-last) — تُجرّب أول لما يكون البحث باسمها فقط.
    public let performer: String
    public let media: SiteMediaKind
    public let domains: [String]
    /// صيغ ثانية لرابط البحث، تنجرّب بالترتيب لو الأولى ردت بخطأ أو صفحة بلا نتايج (مواقع KVS تغيّرها).
    public let alt: [String]
    /// «ما فيه نتايج» عند هالموقع صفحته برمز 404: مو خطأ.
    public let notFoundEmpty: Bool

    public init(_ id: String, _ name: String, _ kind: SiteKind, _ search: String, link: String = "", base: String = "", official: Bool = false,
         browse: String = "", performer: String = "", media: SiteMediaKind = .generic, domains: [String] = [],
         alt: [String] = [], notFoundEmpty: Bool = false) {
        self.alt = alt; self.notFoundEmpty = notFoundEmpty
        self.id = id; self.name = name; self.kind = kind; self.search = search; self.link = link; self.base = base
        self.official = official; self.browse = browse; self.performer = performer; self.media = media; self.domains = domains
    }

    /// يعبّي {q} و{qd} و{p} في صيغة بحث.
    public static func fill(_ template: String, _ text: String, _ page: Int = 1) -> String {
        let enc = formEncode(text), dashed = SiteMatch.words(text).joined(separator: "-")
        return template.replacingOccurrences(of: "{q}", with: enc)
            .replacingOccurrences(of: "{qd}", with: dashed.isEmpty ? enc : formEncode(dashed))
            .replacingOccurrences(of: "{p}", with: String(page))
    }
    /// كم صفحة نتايج يقدر رابط البحث يعطي.
    public var pages: Int { search.contains("{p}") ? 4 : 1 }
    /// خطوات البحث باسم ممثلة: 0 = صفحتها في الموقع (لو له)، 1…n صفحات النتايج.
    public var steps: [Int] { (performer.isEmpty ? [] : [0]) + Array(1...pages) }
    /// صيغ البحث بالترتيب: اللي نجحت آخر مرة أول.
    public func searchForms(page: Int, working: String?) -> [String] {
        let forms = ([search] + alt).filter { page == 1 || $0.contains("{p}") }
        if let w = working, forms.contains(w) { return [w] + forms.filter { $0 != w } }
        return forms
    }
    func with(performer p: String? = nil, media m: SiteMediaKind? = nil, link l: String? = nil) -> SiteDef {
        SiteDef(id, name, kind, search, link: l ?? link, base: base, official: official, browse: browse, performer: p ?? performer,
                media: m ?? media, domains: domains, alt: alt, notFoundEmpty: notFoundEmpty)
    }

    /// موقع تغيّر بحثه، بالبحث اللي انقرا من الموقع نفسه؛ والعنوان القديم يبقى محاولة ثانية.
    public func fixed(_ r: UserSite?) -> SiteDef {
        guard let r, r.test.searchable, !r.search.isEmpty, !r.link.isEmpty else { return self }
        return SiteDef(id, name, .html, r.search, link: r.link, base: r.base.isEmpty ? base : r.base, official: official, performer: r.performer.isEmpty ? performer : r.performer,
                       media: r.kvs ? .kvs : media, domains: domains + r.domains.filter { !domains.contains($0) }, alt: kind == .html ? [search] + alt : [], notFoundEmpty: notFoundEmpty)
    }

    public func searchURL(_ text: String, page: Int = 1) -> URL? { URL(string: Self.fill(search, text, page)) }
    public func browseURL(_ text: String) -> URL? {
        URL(string: (browse.isEmpty ? search : browse).replacingOccurrences(of: "{q}", with: formEncode(text))
            .replacingOccurrences(of: "{qd}", with: formEncode(SiteMatch.words(text).joined(separator: "-")))
            .replacingOccurrences(of: "{p}", with: "1"))
    }
    public func performerURL(_ name: String) -> URL? {
        let slug = SiteMatch.words(name).joined(separator: "-")
        guard !performer.isEmpty, !slug.isEmpty else { return nil }
        return URL(string: performer.replacingOccurrences(of: "{slug}", with: slug))
    }
}

/// مثل URLEncoder في جافا: حروف وأرقام و-._* كما هي، والمسافة +.
func formEncode(_ s: String) -> String {
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._* ")
    return (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "").replacingOccurrences(of: " ", with: "+")
}

public struct SiteHit: Hashable, Sendable, Identifiable {
    public let siteId: String
    public var title: String
    /// اللي يفتحه المشغّل (صفحة التضمين لو الموقع يوفرها).
    public var page: String
    public var thumb: String
    public var durSec: Int
    /// أسماء الممثلات اللي يذكرها الموقع نفسه (طاقم الواجهة أو صفحة الفيديو).
    public var names: [String]
    public var score: Double
    /// نفس الفيديو في مواقع ثانية.
    public var others: [SiteHit]
    /// أحسن دقة معروفة (شارة البطاقة، صفحته، أو اللي اشتغل فعلًا)، 0 = مجهولة.
    public var q: Int
    /// وسوم اللي رفع الفيديو تشبه الأسماء (كلمات Eporner): كثير منها دعاية لغيرها، مو طاقم.
    public var weak: [String]
    /// طلع من صفحتها في الموقع (والصفحة تعرض مقترحات لغيرها بعد).
    public var credited: Bool
    /// false = طلع في بحثها وما تأكدنا إنه لها ([HitRules]).
    public var sure: Bool
    /// مفتاح عمل المكتبة اللي هو، لو انعرف.
    public var work: String?
    /// مقطع الموقع القصير الصامت، ولقطات تعطيها واجهته ([SitePeek]).
    public var clip: String
    public var stills: [String]
    /// وش تقول وسوم الموقع عنه (معرّفات [SiteTags]).
    public var tags: [String]
    public var id: String { page }
    public init(siteId: String, title: String, page: String, thumb: String = "", durSec: Int = 0, names: [String] = [], score: Double = 0,
                others: [SiteHit] = [], q: Int = 0, weak: [String] = [], credited: Bool = false, sure: Bool = true, work: String? = nil,
                clip: String = "", stills: [String] = [], tags: [String] = []) {
        self.tags = tags; self.siteId = siteId; self.title = title; self.page = page; self.thumb = thumb; self.durSec = durSec; self.names = names; self.score = score
        self.others = others; self.q = q; self.weak = weak; self.credited = credited; self.sure = sure; self.work = work; self.clip = clip; self.stills = stills
    }
    public var site: SiteDef? { SiteCatalog.def(siteId) }
    public var siteName: String { site?.name ?? siteId }
    /// هو ونسخه في المواقع الثانية.
    public var copies: [SiteHit] { [self] + others }
}

public enum SiteState: String, Sendable { case ok, empty, blocked, offline, timeout, error }

public struct SiteResult: Sendable, Equatable {
    public let state: SiteState
    public let count: Int
    public let at: Date
    /// سبب قصير للفشل على الشريحة («404»، «مهلة»…).
    public let why: String
    public init(_ state: SiteState, count: Int = 0, at: Date = Date(), why: String = "") { self.state = state; self.count = count; self.at = at; self.why = why }
    public var failed: Bool { state == .blocked || state == .offline || state == .timeout || state == .error }
    /// موقع فشل قبل شوي ما ينسأل: 404 لاسم واحد ما يعني إن الموقع كله واقف.
    public func recentlyFailed(_ now: Date = Date()) -> Bool {
        let age = now.timeIntervalSince(at)
        if state == .error { return why == "404" && age < 20 }
        return failed && age < (state == .timeout ? 30 : 15 * 60)
    }
    /// كلمة قصيرة على شريحة الموقع.
    public var label: String {
        let base: String
        switch state {
        case .ok: return "\(count)"
        case .empty: return "ما لقى"
        case .timeout: return "تأخّر"
        case .blocked: base = "حاجب البحث"
        case .offline: base = "ما يفتح"
        case .error: base = "تعذّر"
        }
        return why.isEmpty ? base : "\(base) · \(why)"
    }
}

// MARK: المواقع

public enum SiteCatalog {
    /// روابط فيديو KVS: ‎/video/‎ أو ‎/videos/‎ أو ‎/v/‎ ثم رقم أو كلمات بشرطات (القراءة تبعد روابط غير الموقع).
    static let kvsLink = #"href="((?:https?://[^/"]+)?/(?:videos?|v)/(?:[0-9]{2,}(?:/[^"?#/]+)?|[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)+)/?)""#

    /// المواقع اللي تجي مع التطبيق (نفس قائمة التلفزيون).
    public static let builtin: [SiteDef] = [
        SiteDef("eporner", "Eporner", .epornerAPI, "https://www.eporner.com/api/v2/video/search/?query={q}&per_page=40&page={p}&thumbsize=big&order=most-popular&gay=0&lq=0&format=json",
                official: true, browse: "https://www.eporner.com/search/{qd}/", media: .eporner, domains: ["eporner.com"]),
        SiteDef("pornhub", "Pornhub", .pornhubAPI, "https://www.pornhub.com/webmasters/search?search={q}&thumbsize=large&page={p}",
                official: true, browse: "https://www.pornhub.com/video/search?search={q}", media: .phNetwork, domains: ["pornhub.com", "pornhub.org", "phncdn.com"]),
        SiteDef("redtube", "RedTube", .redtubeAPI, "https://api.redtube.com/?data=redtube.Videos.searchVideos&output=json&search={q}&thumbsize=big&page={p}",
                official: true, browse: "https://www.redtube.com/?search={q}", media: .phNetwork, domains: ["redtube.com", "rdtcdn.com"]),
        SiteDef("spankbang", "SpankBang", .html, "https://spankbang.com/s/{q}/?o=all",
                link: #"href="(/[a-z0-9]{3,10}/video/[^"?#]+)""#, base: "https://spankbang.com", media: .spankbang, domains: ["spankbang.com", "sb-cd.com"]),
        SiteDef("hqporner", "HQporner", .html, "https://hqporner.com/?q={q}",
                link: #"href="((?:https?://(?:www\.)?hqporner\.com)?/hdporn/[0-9]+-[^"?#]+\.html)""#, base: "https://hqporner.com", performer: "https://hqporner.com/actress/{slug}", media: .iframe, domains: ["hqporner.com", "mydaddy.cc", "bigcdn.cc"]),
        SiteDef("porntrex", "PornTrex", .html, "https://www.porntrex.com/search/{qd}/",
                link: #"href="((?:https://www\.porntrex\.com)?/video/[0-9]+/[^"?#]+)""#, base: "https://www.porntrex.com", performer: "https://www.porntrex.com/models/{slug}/", media: .kvs, domains: ["porntrex.com"], alt: ["https://www.porntrex.com/search/?q={q}"]),
        SiteDef("xvideos", "XVideos", .html, "https://www.xvideos.com/?k={q}",
                link: #"href="((?:https://www\.xvideos\.com)?/video\.?[a-z0-9]+/[^"?#]+)""#, base: "https://www.xvideos.com", media: .xvideos, domains: ["xvideos.com", "xvideos-cdn.com"], alt: ["https://www.xvideos.com/?k={qd}", "https://www.xvideos.com/search/{qd}"], notFoundEmpty: true),
        SiteDef("xhamster", "xHamster", .html, "https://xhamster.com/search/{q}",
                link: #"href="((?:https://(?:[a-z]{2}\.)?xhamster[0-9]*\.[a-z]+)?/videos/[^"?#]+)""#, base: "https://xhamster.com", performer: "https://xhamster.com/pornstars/{slug}", media: .xhamster, domains: ["xhamster.com", "xhamster.desi", "xhamster2.com", "xhamster3.com", "xhamster19.com", "xhcdn.com"]),
        SiteDef("xnxx", "XNXX", .html, "https://www.xnxx.com/search/{q}",
                link: #"href="((?:https://www\.xnxx\.com)?/video-[a-z0-9]+/[^"?#]+)""#, base: "https://www.xnxx.com", media: .xvideos, domains: ["xnxx.com", "xnxx-cdn.com"], alt: ["https://www.xnxx.com/search/{qd}/", "https://www.xnxx.com/search/{q}/0"], notFoundEmpty: true),
        SiteDef("youporn", "YouPorn", .html, "https://www.youporn.com/search/?query={q}",
                link: #"href="((?:https://www\.youporn\.com)?/watch/[0-9]+/[^"?#]*)""#, base: "https://www.youporn.com", performer: "https://www.youporn.com/pornstar/{slug}/", media: .phNetwork, domains: ["youporn.com", "ypncdn.com"]),
        SiteDef("4tube", "4tube", .html, "https://www.4tube.com/search?q={q}",
                link: #"href="((?:https://www\.4tube\.com)?/videos/[0-9]+/[^"?#]+)""#, base: "https://www.4tube.com", media: .fourtube, domains: ["4tube.com"]),
        SiteDef("tnaflix", "TNAFlix", .html, "https://www.tnaflix.com/search?what={q}",
                link: #"href="((?:https://www\.tnaflix\.com)?/(?:[^/"?#]+/){0,3}video[0-9]+)""#, base: "https://www.tnaflix.com", domains: ["tnaflix.com"]),
        SiteDef("pornhat", "PornHat", .html, "https://www.pornhat.com/search/{qd}/",
                link: kvsLink, base: "https://www.pornhat.com", performer: "https://www.pornhat.com/models/{slug}/", media: .kvs, domains: ["pornhat.com"], alt: ["https://www.pornhat.com/search/?q={q}", "https://www.pornhat.com/search/{q}/", "https://www.pornhat.com/search/{qd}/?mode=async&function=get_block&block_id=list_videos_videos_list_search_result&q={q}&from_videos=1", "https://www.pornhat.com/?q={q}&from_videos=1"]),
        SiteDef("porntube", "PornTube", .html, "https://www.porntube.com/search?q={q}",
                link: #"href="((?:https?://(?:www\.)?porntube\.com)?/videos?/[^"?#]+)""#, base: "https://www.porntube.com", domains: ["porntube.com"], alt: ["https://www.porntube.com/search/{qd}"]),
        SiteDef("drtuber", "DrTuber", .html, "https://www.drtuber.com/search/videos/{qd}",
                link: #"href="((?:https?://(?:www\.)?drtuber\.com)?/video/[0-9]+(?:/[^"?#]*)?)""#, base: "https://www.drtuber.com", performer: "https://www.drtuber.com/pornstar/{slug}", domains: ["drtuber.com"], alt: ["https://www.drtuber.com/search/videos?search={q}"]),
        SiteDef("sunporno", "SunPorno", .html, "https://www.sunporno.com/s/?q={q}",
                link: #"href="((?:https?://(?:www\.)?sunporno\.com)?/(?:v|videos)/[0-9]+(?:/[^"?#]*)?)""#, base: "https://www.sunporno.com", performer: "https://www.sunporno.com/pornstars/{slug}/", domains: ["sunporno.com"], alt: ["https://www.sunporno.com/search/{qd}/", "https://www.sunporno.com/search?q={q}"]),
        SiteDef("pornflip", "PornFlip", .html, "https://www.pornflip.com/videos?qry={q}",
                link: #"href="((?:https?://(?:www\.)?pornflip\.com)?/[A-Za-z0-9_-]{11}/(?:[a-z]{2}/)?[^"?#/]{6,})""#, base: "https://www.pornflip.com", domains: ["pornflip.com"], alt: ["https://www.pornflip.com/sq?q={q}"]),
        SiteDef("thumbzilla", "Thumbzilla", .html, "https://www.thumbzilla.com/search/?query={q}",
                link: #"href="((?:https?://(?:www\.)?thumbzilla\.com)?/(?:video|watch)/[^"?#]+)""#, base: "https://www.thumbzilla.com", media: .phNetwork, domains: ["thumbzilla.com"], alt: ["https://www.thumbzilla.com/search/{qd}/"]),
        SiteDef("pornotube", "PornoTube", .html, "https://www.pornotube.com/search/{qd}",
                link: #"href="((?:https?://(?:www\.)?pornotube\.com)?/(?:[^/"?#]+/){0,3}video/[0-9]+(?:/[^"?#]*)?)""#, base: "https://www.pornotube.com", domains: ["pornotube.com"], alt: ["https://www.pornotube.com/search?q={q}"]),
        SiteDef("goodporn", "GoodPorn", .html, "https://goodporn.to/search/{qd}/",
                link: kvsLink, base: "https://goodporn.to", media: .kvs, domains: ["goodporn.to"], alt: ["https://goodporn.to/search/?q={q}"]),
        SiteDef("pornhits", "PornHits", .html, "https://www.pornhits.com/search/{qd}/",
                link: kvsLink, base: "https://www.pornhits.com", media: .kvs, domains: ["pornhits.com"], alt: ["https://www.pornhits.com/search/?q={q}"]),
        SiteDef("youjizz", "YouJizz", .html, "https://www.youjizz.com/search/{qd}-{p}.html",
                link: #"href="((?:https?://(?:www\.)?youjizz\.com)?/videos/[^"/?#]*-[0-9]+\.html)""#, base: "https://www.youjizz.com", domains: ["youjizz.com"]),
        SiteDef("nuvid", "Nuvid", .html, "https://www.nuvid.com/search/{qd}",
                link: #"href="((?:https?://(?:www\.)?nuvid\.com)?/video/[0-9]+(?:/[^"?#]*)?)""#, base: "https://www.nuvid.com", performer: "https://www.nuvid.com/pornstar/{slug}", domains: ["nuvid.com"], alt: ["https://www.nuvid.com/search?keyword={q}", "https://www.nuvid.com/search/videos/{qd}", "https://www.nuvid.com/search?q={q}"]),
        SiteDef("tube8", "Tube8", .html, "https://www.tube8.com/searches.html?q={q}",
                link: #"href="((?:https://www\.tube8\.com)?/(?:porn-video/[0-9]{4,}|[a-z0-9-]+/[a-z0-9-]+/[0-9]{5,})/?)""#, base: "https://www.tube8.com", performer: "https://www.tube8.com/pornstar/{slug}/", media: .phNetwork, domains: ["tube8.com", "t8cdn.com"], alt: ["https://www.tube8.com/search/?query={q}"]),
        SiteDef("pornerbros", "PornerBros", .html, "https://www.pornerbros.com/search?q={q}",
                link: #"href="((?:https://www\.pornerbros\.com)?/videos/[^"?#/]+_[0-9]+)""#, base: "https://www.pornerbros.com", domains: ["pornerbros.com"]),
        SiteDef("fux", "Fux", .html, "https://www.fux.com/search?q={q}",
                link: #"href="((?:https://www\.fux\.com)?/video/[0-9]+/[^"?#]+)""#, base: "https://www.fux.com", domains: ["fux.com"]),
        SiteDef("empflix", "EMPFlix", .html, "https://www.empflix.com/search?what={q}",
                link: #"href="((?:https://www\.empflix\.com)?/(?:[A-Za-z0-9._-]+/[^"/?#]+/video[0-9]+|videos/[^"/?#]+-[0-9]+\.html))""#, base: "https://www.empflix.com", domains: ["empflix.com"]),
        SiteDef("analdin", "Analdin", .html, "https://www.analdin.com/search/{qd}/",
                link: kvsLink, base: "https://www.analdin.com", media: .kvs, domains: ["analdin.com"], alt: ["https://www.analdin.com/search/?q={q}"]),
        SiteDef("xozilla", "Xozilla", .html, "https://www.xozilla.com/search/{qd}/",
                link: kvsLink, base: "https://www.xozilla.com", media: .kvs, domains: ["xozilla.com"], alt: ["https://www.xozilla.com/search/?q={q}"]),
    ]

    /// أضفناها بعدين: مقفّلة لين يشغّلها صاحب التطبيق أو ينجح فحصها.
    public static let optional: Set<String> = ["porntube", "drtuber", "sunporno", "pornflip", "thumbzilla", "pornotube", "goodporn", "pornhits", "youjizz",
                                               "nuvid", "tube8", "pornerbros", "fux", "empflix", "analdin", "xozilla"]
    public static let builtinIds = Set(builtin.map(\.id))
    /// سكّرت نهائيًا (٢٣ ديسمبر ٢٠٢٦): باقية في القائمة وما تنسأل.
    public static let dead: Set<String> = ["goodporn", "pornhits", "pornotube"]
    /// «الأساسية» في إدارة المواقع.
    public static let basic = builtinIds.subtracting(optional)
    public static func isOptional(_ id: String) -> Bool { optional.contains(id) || id.hasPrefix("u.") }
    /// المواقع الخفيفة لصفوف «فلانة من المواقع».
    public static let homeSet: Set<String> = ["eporner", "pornhub", "redtube", "xvideos", "xnxx", "xhamster", "youporn"]

    /// صفحات قوائم يلقطها نمط واسع (‎/videos/most-popular/‎): مو فيديو أبدًا.
    static let listing: Set<String> = ["most-popular", "top-rated", "most-viewed", "most-commented", "most-favourited", "most-favorited", "being-watched",
                                       "latest-updates", "new-videos", "longest-videos", "random-videos", "hd-videos", "top-videos"]

    // المواقع المضافة ونطاقات المرايا: تنقرا من خيوط البحث وتتغيّر من الواجهة
    private static let lock = NSLock()
    private static var extra: [SiteDef] = []
    private static var mine = builtin
    /// رقم الموقع ← بحثه الجديد ([SiteDef.fixed]).
    public static func setFixed(_ m: [String: UserSite]) {
        let l = lock.withLock { () -> [SiteDef] in mine = builtin.map { $0.fixed(m[$0.id]) }; return extra }
        setExtra(l)
    }
    private static var byId: [String: SiteDef] = Dictionary(uniqueKeysWithValues: builtin.map { ($0.id, $0) })
    private static var mirrors: [String: String] = [:]

    /// [builtin] ثم مواقع صاحب التطبيق اللي نجح فحصها ([UserSite]).
    public static var all: [SiteDef] { lock.withLock { mine + extra } }
    public static func setExtra(_ l: [SiteDef]) {
        lock.withLock {
            extra = l
            byId = Dictionary((mine + l).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }
    public static func def(_ id: String) -> SiteDef? { lock.withLock { byId[id] } }
    public static func byHost(_ host: String) -> SiteDef? {
        let d = baseDomain(host)
        guard !d.isEmpty else { return nil }
        let (list, mirror) = lock.withLock { (mine + extra, mirrors[d].flatMap { byId[$0] }) }
        return list.first { $0.domains.contains(d) || baseDomain(SiteCapture.host($0.base)) == d } ?? mirror
    }
    /// نطاق مراية: سيرفر الموقع نفسه حوّل بحثنا له، واسمه يبدأ باسم الموقع. بالذاكرة فقط، ٢٠ بالكثير.
    @discardableResult public static func noteMirror(_ def: SiteDef, _ finalURL: String) -> Bool {
        let h = SiteCapture.host(finalURL)
        if h.isEmpty || SiteCapture.looksLikeBlockHost(h) { return false }
        let d = baseDomain(h), own = baseDomain(SiteCapture.host(def.base))
        let brand = own.components(separatedBy: ".").first ?? ""
        if d == own || def.domains.contains(d) || brand.count < 4 || !d.hasPrefix(brand) { return false }
        return lock.withLock {
            if mirrors[d] == def.id || mirrors.count >= 20 { return false }
            mirrors[d] = def.id
            return true
        }
    }
    public static func baseDomain(_ host: String) -> String {
        var h = host.lowercased()
        if h.hasPrefix("www.") { h.removeFirst(4) }
        let parts = h.split(separator: ".")
        return parts.count >= 2 ? parts.suffix(2).joined(separator: ".") : h
    }
}

// MARK: Regex صغير

struct RxMatch {
    let groups: [String]; let range: NSRange
    var end: Int { range.location + range.length }
}

/// الأنماط تنبني مرة وحدة: القراءة تطلب نفسها لكل نتيجة.
private let rxCache = NSCache<NSString, NSRegularExpression>()
func rx(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
    let key = "\(options.rawValue)|\(pattern)" as NSString
    if let r = rxCache.object(forKey: key) { return r }
    guard let r = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    rxCache.setObject(r, forKey: key)
    return r
}
func rxHas(_ pattern: String, _ s: String) -> Bool { rxFirst(pattern, s) != nil }
func rxReplace(_ pattern: String, _ s: String, _ with: String) -> String {
    guard let re = rx(pattern) else { return s }
    return re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: with)
}

func rxAll(_ pattern: String, _ s: String, _ options: NSRegularExpression.Options = []) -> [RxMatch] {
    guard let re = rx(pattern, options) else { return [] }
    let ns = s as NSString
    return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
        RxMatch(groups: (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r)
        }, range: m.range)
    }
}

func rxFirst(_ pattern: String, _ s: String, _ options: NSRegularExpression.Options = []) -> RxMatch? {
    guard let re = rx(pattern, options) else { return nil }
    let ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return RxMatch(groups: (0..<m.numberOfRanges).map { i in
        let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r)
    }, range: m.range)
}

func rx1(_ pattern: String, _ s: String, _ options: NSRegularExpression.Options = []) -> String? {
    guard let m = rxFirst(pattern, s, options), m.groups.count > 1 else { return nil }
    return m.groups[1]
}

// MARK: قراءة النتائج

public enum SiteParse {
    /// [at]: الرابط اللي انقرت منه الصفحة (الروابط النسبية والمرايا).
    public static func parse(_ def: SiteDef, _ body: String, at: String = "") -> [SiteHit] {
        switch def.kind {
        case .epornerAPI: return eporner(def, body)
        case .pornhubAPI: return pornhub(def, body)
        case .redtubeAPI: return redtube(def, body)
        case .html: return page(def, body, at: at)
        }
    }

    /// صفحة من الموقع نفسه (بحث، ممثلة، قناة، مشابهة) لأي موقع، حتى اللي نبحث فيه بواجهته.
    public static func page(_ def: SiteDef, _ body: String, at: String = "") -> [SiteHit] {
        if def.id == "xhamster" { let x = xhamster(def, body); if !x.isEmpty { return x } }
        guard let link = apiLinks[def.id] else { return html(def, body, at: at) }
        var seen = Set<String>()
        return html(def.with(link: link), body, at: at).map { var h = $0; h.page = embed(h.page); return h }.filter { seen.insert($0.page).inserted }
    }

    private static let apiLinks = [
        "eporner": #"href="((?:https://www\.eporner\.com)?/(?:video-[A-Za-z0-9]+|hd-porn/[A-Za-z0-9]+)/[^"?#]*)""#,
        "pornhub": #"href="((?:https://www\.pornhub\.(?:com|org))?/view_video\.php\?viewkey=[a-z0-9]+)""#,
        "redtube": #"href="((?:https://www\.redtube\.com)?/[0-9]{4,})""#,
    ]

    /// رابط الفيديو مثل ما تعطيه واجهة موقعه: مفتاح واحد لنفس الفيديو وين ما لقيناه. عكس [SiteExtract.watchURL].
    static func embed(_ url: String) -> String {
        switch SiteCatalog.baseDomain(SiteCapture.host(url)) {
        case "eporner.com": if let id = rx1("^(?:video-|hd-porn/)([A-Za-z0-9]+)", path(url)) { return "https://www.eporner.com/embed/\(id)/" }
        case "pornhub.com", "pornhub.org": if let id = rx1("viewkey=([a-z0-9]+)", url) { return "https://www.pornhub.com/embed/\(id)" }
        case "redtube.com": if let id = rx1("^([0-9]{4,})$", path(url)) { return "https://embed.redtube.com/?id=\(id)" }
        default: break
        }
        return url
    }

    /// اسم القناة من صفحتها.
    public static func heading(_ body: String) -> String {
        let h = unescape(rxReplace("<[^>]+>", rx1(#"(?is)<h1[^>]*>(.*?)</h1>"#, String(body.prefix(400_000))) ?? "", " "))
        return (2...60).contains(h.count) ? h : ""
    }

    /// ‎«/pornstar/a-name/»‎: مو فيديو أبدًا، مهما قال نمط واسع.
    static let menu: Set<String> = ["pornstar", "pornstars", "model", "models", "channel", "channels", "category", "categories", "tag", "tags", "search", "user", "users", "member", "members", "profile", "profiles"]
    static func isMenu(_ u: String) -> Bool {
        let p = (u.contains("://") ? path(u) : u.components(separatedBy: "?")[0]).split(separator: "/")
        return p.count <= 2 && menu.contains(p.first.map { $0.lowercased() } ?? "")
    }

    /// بعض البطاقات تكتب وسوم الفيديو أو أقسامه.
    static func cardTags(_ block: String) -> [String] {
        guard block.contains("/tag") || block.contains("/cat") else { return [] }
        return SiteTags.of("", tags: rxAll(#"(?is)<a\b[^>]{0,300}?href=["'][^"']*/(?:tags?|categor(?:y|ies)|cats?)/[^"']{2,80}["'][^>]{0,200}>(.{0,120}?)</a>"#, block).prefix(30)
            .map { unescape(rxReplace("<[^>]+>", $0.groups[1], " ")) })
    }

    static func videos(_ body: String) -> [JSONValue]? { (try? JSONValue.parse(body))?["videos"]?.array }

    /// الواجهة ترد «ما فيه فيديو» بكائن خطأ؛ غير كذا معناه مو الواجهة (حجب أو صفحة ثانية).
    public static func isApiEmpty(_ body: String) -> Bool {
        body.contains("\"code\"") || body.range(of: "No Videos", options: .caseInsensitive) != nil || body.contains("\"count\"")
    }

    public static func eporner(_ def: SiteDef, _ body: String) -> [SiteHit] {
        (videos(body) ?? []).compactMap { v in
            let id = v["id"]?.text ?? ""
            var page = v["embed"]?.text ?? ""
            if page.isEmpty { page = id.isEmpty ? (v["url"]?.text ?? "") : "https://www.eporner.com/embed/\(id)/" }
            guard !page.isEmpty else { return nil }
            let words = (v["keywords"]?.text ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let kw = words.filter { $0.contains(" ") && (5...40).contains($0.count) }
            // الكلمات فيها الطاقم وفيها أسماء غيرهم بعد: تلميح بس
            return SiteHit(siteId: def.id, title: unescape(v["title"]?.text ?? ""), page: https(page), thumb: https(v["default_thumb"]?["src"]?.text ?? ""),
                           durSec: Int(v["length_sec"]?.text ?? "") ?? 0, weak: Array(kw.prefix(20)), tags: SiteTags.of("", tags: words))
        }
    }

    public static func pornhub(_ def: SiteDef, _ body: String) -> [SiteHit] {
        (videos(body) ?? []).compactMap { v in
            let id = v["video_id"]?.text ?? ""
            let page = id.isEmpty ? (v["url"]?.text ?? "") : "https://www.pornhub.com/embed/\(id)"
            guard !page.isEmpty else { return nil }
            let names = (v["pornstars"]?.array ?? []).compactMap { $0["pornstar_name"]?.text }.filter { !$0.isEmpty }
            let thumb = v["default_thumb"]?.text ?? v["thumb"]?.text ?? ""
            return SiteHit(siteId: def.id, title: unescape(v["title"]?.text ?? ""), page: https(page), thumb: https(thumb),
                           durSec: SiteMatch.clock(v["duration"]?.text ?? ""), names: names, stills: stills(v), tags: apiTags(v))
        }
    }

    /// وسوم وأقسام واجهات شبكة Pornhub: كائنات أو نصوص.
    static func apiTags(_ v: JSONValue) -> [String] {
        SiteTags.of("", tags: ["tags", "categories"].flatMap { k in
            (v[k]?.array ?? []).compactMap { $0.string ?? $0["tag_name"]?.text ?? $0["category"]?.text }
        })
    }

    /// الواجهة تعطي ١٦ لقطة لكل فيديو: خمس منها متباعدة.
    static func stills(_ v: JSONValue) -> [String] {
        let l = (v["thumbs"]?.array ?? []).compactMap { $0["src"]?.string }.filter { !$0.isEmpty }
        return l.count < 5 ? [] : (0..<5).map { https(l[$0 * (l.count - 1) / 4]) }
    }

    public static func redtube(_ def: SiteDef, _ body: String) -> [SiteHit] {
        (videos(body) ?? []).compactMap { row in
            let v = row["video"] ?? row
            let id = v["video_id"]?.text ?? ""
            var page = v["embed_url"]?.text ?? ""
            if page.isEmpty { page = id.isEmpty ? (v["url"]?.text ?? "") : "https://embed.redtube.com/?id=\(id)" }
            guard !page.isEmpty else { return nil }
            let names = (v["pornstars"]?.array ?? []).map { $0.string ?? $0["pornstar_name"]?.text ?? "" }.filter { !$0.isEmpty }
            return SiteHit(siteId: def.id, title: unescape(v["title"]?.text ?? ""), page: https(page),
                           thumb: https(v["default_thumb"]?.text ?? v["thumb"]?.text ?? ""), durSec: SiteMatch.clock(v["duration"]?.text ?? ""), names: names,
                           stills: stills(v), tags: apiTags(v))
        }
    }

    /// xHamster: قوائمه من JSON ‏window.initials — كل فيديو فيه pageURL و title و duration و thumbURL (الأقرب لـ pageURL).
    public static func xhamster(_ def: SiteDef, _ body: String) -> [SiteHit] {
        let text = body.replacingOccurrences(of: "\\/", with: "/")
        let ns = text as NSString
        let ms = rxAll(#""pageURL"\s*:\s*"(https://[^"]*xhamster[0-9]*\.[a-z]+/videos/[^"]+)""#, text)
        var out: [SiteHit] = [], seen = Set<String>()
        for (i, m) in ms.enumerated() {
            let url = m.groups[1]
            guard seen.insert(url).inserted else { continue }
            let prev = i > 0 ? ms[i - 1].range.location + ms[i - 1].range.length : 0
            let from = max(m.range.location - 1500, prev)
            let to = min(i + 1 < ms.count ? ms[i + 1].range.location : m.range.location + m.range.length + 1500, ns.length)
            let win = ns.substring(with: NSRange(location: from, length: max(0, to - from)))
            let at = m.range.location - from
            let title = nearest(win, at, #""title"\s*:\s*"((?:[^"\\]|\\.){4,200})""#).map(jsonUnescape) ?? slugTitle(url)
            let dur = Int(nearest(win, at, #""duration"\s*:\s*(\d{1,5})"#) ?? "") ?? 0
            let thumb = nearest(win, at, #""thumbURL"\s*:\s*"(https://[^"]+)""#) ?? ""
            let q = rxHas(#""isUHD"\s*:\s*true"#, win) ? 2160 : rxHas(#""isHD"\s*:\s*true"#, win) ? 720 : 0
            out.append(SiteHit(siteId: def.id, title: unescape(title), page: url, thumb: thumb, durSec: dur, q: q,
                               clip: nearest(win, at, #""trailerURL"\s*:\s*"(https://[^"]+)""#) ?? ""))
            if out.count >= 40 { break }
        }
        return out
    }

    static func nearest(_ win: String, _ at: Int, _ pattern: String) -> String? {
        rxAll(pattern, win).min { abs($0.range.location - at) < abs($1.range.location - at) }.map { $0.groups[1] }
    }

    /// يفك هروب الروابط داخل السكربتات، ويوحّد ‎data-href‎ وأشباهها إلى ‎href‎.
    static func normalizeMarkup(_ body: String) -> String {
        var t = body
        if t.contains("\\/") { t = t.replacingOccurrences(of: "\\/", with: "/") }
        if t.range(of: "\\u002F", options: .caseInsensitive) != nil { t = t.replacingOccurrences(of: "\\u002F", with: "/", options: .caseInsensitive) }
        if t.contains("\\\"") { t = t.replacingOccurrences(of: "\\\"", with: "\"") }
        if t.contains("data-") { t = rxReplace(#"(?i)\bdata-(?:video-url|href|link)\s*="#, t, "href=") }
        return t
    }

    static let standIn = #"(?i)placeholder|blank|loading|spinner|pixel|1x1|18plus|no[-_]?image|/icons?/|logo|avatar"#
    static let button = #"(?i)^(?:add to|watch later|remove from|favou?rites?|play(?: video)?|like|dislike|share|report|download|preview)\b.{0,20}$"#
    static let thumbRx = #"(?:data-src|data-original|data-thumb_url|data-mediumthumb|data-poster|data-thumbnail|poster|src)="((?:https?:)?//[^"]+\.(?:jpe?g|webp|png)[^"]*)""#

    /// روابط الفيديو بنمط الموقع؛ تفاصيل كل نتيجة من الكود اللي بين رابطها ورابط اللي بعدها فقط (ما يختلط عنوان بعنوان).
    public static func html(_ def: SiteDef, _ body: String, at: String = "") -> [SiteHit] {
        var path = def.link
        if path.hasPrefix("href=\"") { path.removeFirst(6) }
        if path.hasSuffix("\"") { path.removeLast() }
        path = path.replacingOccurrences(of: "[^\"", with: "[^\"'")
        let atHost = SiteCapture.host(at)
        let origin = !atHost.isEmpty && SiteCatalog.byHost(atHost)?.id == def.id ? "https://\(atHost)" : def.base
        let source = normalizeMarkup(body)
        let ns = source as NSString
        func cut(_ from: Int, _ to: Int) -> String { ns.substring(with: NSRange(location: from, length: max(0, min(to, ns.length) - from))) }
        var starts: [RxMatch] = [], seen = Set<String>(), looked = 0
        for m in rxAll(#"\bhref\s*=\s*["']"# + path + #"["'?#]"#, source, .caseInsensitive) where m.groups.count > 1 {
            let u = m.groups[1]
            if SiteCatalog.listing.contains(u.split(separator: "/").last.map(String.init) ?? "") || isMenu(u) { continue }
            if u.lowercased().hasPrefix("http") {
                // رابط كامل: نطاقات الموقع ومراياه بس (مو إعلان ولا موقع شريك)
                let h = SiteCapture.host(u)
                guard def.domains.contains(SiteCatalog.baseDomain(h)) || SiteCatalog.byHost(h)?.id == def.id else { continue }
            } else if !u.hasPrefix("/") || u.hasPrefix("//") { continue }
            looked += 1
            if looked > 800 { break }
            if seen.insert(u).inserted { starts.append(m) }
        }
        var out: [SiteHit] = []
        for (i, m) in starts.enumerated() {
            let link = m.groups[1]
            let url = link.lowercased().hasPrefix("http") ? link : origin + link
            let linkStart = m.range.location, linkEnd = m.end
            let prevEnd = i > 0 ? starts[i - 1].end : 0
            let next = i + 1 < starts.count ? starts[i + 1].range.location : ns.length
            func upTo(_ n: Int) -> String { cut(linkStart, max(linkEnd, min(linkEnd + n, next))) }
            let block = upTo(1800)
            // بعض البطاقات فيها درزن صور معاينة قبل المدة
            let wide = upTo(9000)
            // شوي من اللي قبله للصورة بس: عنوان ومدة الفيديو السابق هناك بعد
            let before = cut(min(max(linkStart - 400, prevEnd), linkStart), linkStart)
            let lt = ns.range(of: "<", options: .backwards, range: NSRange(location: 0, length: linkStart)).location
            let gt = ns.range(of: ">", range: NSRange(location: linkEnd, length: ns.length - linkEnd)).location
            let tag = cut(lt == NSNotFound ? 0 : lt, gt == NSNotFound ? ns.length : gt + 1)
            let slug = slugTitle(url)
            let title = rx1(#"\stitle="([^"]{6,250})""#, tag) ?? rx1(#"\saria-label="([^"]{6,250})""#, tag)
                ?? rxAll(#"title="([^"]{6,250})""#, block).map { $0.groups[1] }.first { !rxHas(button, $0) }
                ?? rx1(#"alt="([^"]{6,250})""#, block)
                ?? (slug.contains(where: \.isLetter) ? slug : nil)
                ?? rx1(#"(?i)class=["'][^"']*title[^"']*["'][^>]*>\s*(?:<[^>]*>\s*)?([^<]{4,200})<"#, upTo(5000))?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? slug
            func real(_ u: String) -> Bool { !rxHas(standIn, u) }
            let thumb = rxAll(thumbRx, block).map { $0.groups[1] }.first(where: real)
                ?? rxAll(thumbRx, before).map { $0.groups[1] }.last(where: real)
                ?? rxAll(#"(?:https?:)?//[^"'()\s<>,]{8,400}\.(?:jpe?g|webp)"#, wide).map { $0.groups[0] }.first(where: real) ?? ""
            var dur = SiteMatch.durationIn(block)
            if dur == 0 { dur = SiteMatch.durationIn(wide) }
            var q = HitRules.cardQuality(wide)
            if q == 0 && def.id == "hqporner" { q = 1080 }   // ما عنده أقل
            let clip = SitePeek.clip(wide + before)
            out.append(SiteHit(siteId: def.id, title: unescape(title), page: url, thumb: https(thumb), durSec: dur, q: q,
                               clip: clip.hasPrefix("/") && !clip.hasPrefix("//") ? origin + clip : https(clip), tags: cardTags(block)))
            if out.count >= 80 { break }
        }
        return out
    }

    /// صفحة الممثلة اللي طلبناها، مو تحويل للبحث أو لوحدة تشبهها: الرابط فيه اسمها، واسمها كامل في العنوان أو أول h1.
    public static func isHerPage(finalURL: String, body: String, name: String) -> Bool {
        let nw = SiteMatch.words(name)
        guard nw.count >= 2, finalURL.lowercased().contains(nw.joined(separator: "-")) else { return false }
        let head = String(body.prefix(200_000))
        let h1 = (rx1(#"(?is)<h1[^>]*>(.*?)</h1>"#, head) ?? "").replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return [rx1(#"(?is)<title[^>]*>(.*?)</title>"#, head) ?? "", h1].contains { t in
            let w = SiteMatch.words(unescape(t))
            return w.count >= nw.count && (0...(w.count - nw.count)).contains { Array(w[$0..<($0 + nw.count)]) == nw }
        }
    }

    /// صفحة الموقع نفسه (اسمه فيها وحجمها صفحة حقيقية)، مو خطأ من الشبكة.
    public static func isOwnPage(_ def: SiteDef, _ body: String) -> Bool {
        let brand = SiteCatalog.baseDomain(SiteCapture.host(def.base)).components(separatedBy: ".").first ?? ""
        return body.utf8.count >= 3000 && body.range(of: brand, options: .caseInsensitive) != nil
    }

    static func path(_ url: String) -> String {
        guard let r = url.range(of: "://") else { return "" }
        let rest = url[r.upperBound...]
        guard let s = rest.firstIndex(of: "/") else { return "" }
        return String(rest[rest.index(after: s)...]).components(separatedBy: CharacterSet(charactersIn: "?#"))[0].trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// ليش صفحة بحث بلا نتايج مو «ما فيه نتايج»: حوّلنا للرئيسية، أو جدار دولة / عمر. nil = صفحة عادية.
    public static func wall(asked: String, final: String, body: String) -> String? {
        func bare(_ u: String) -> String { SiteCapture.host(u).replacingOccurrences(of: "www.", with: "") }
        if !path(asked).isEmpty, path(final).isEmpty, bare(asked) == bare(final) { return "redirect" }
        if body.utf8.count > 150_000 { return nil }
        let t = body.lowercased()
        if ["not available in your country", "not available in your region", "unavailable in your country", "unavailable in your region",
            "blocked due to legislation", "blocked in your country", "access from your country", "is not available in your location"].contains(where: t.contains) { return "region" }
        if ["verify your age to continue", "age verification is required", "you must verify your age", "complete age verification",
            "verify your age with"].contains(where: t.contains) { return "age wall" }
        return nil
    }

    /// فحص البوتات / الكابتشا اللي ترجع 200.
    public static func looksBlocked(_ body: String) -> Bool {
        let head = String(body.prefix(6000))
        return head.contains("cf-chl-") || head.contains("challenge-platform") || head.contains("<title>Just a moment")
            || (head.contains("g-recaptcha") && head.count < 6000) || head.contains("Attention Required! | Cloudflare")
    }

    static func slugTitle(_ url: String) -> String {
        var s = String(url.split(separator: "/").last ?? "")
        if s.hasSuffix(".html") { s.removeLast(5) }
        s = s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? s
        s = rxReplace("(?<=[A-Za-z])-[0-9]{6,}$", s, "")
        s = rxReplace("^[0-9]+-", s, "")
        s = rxReplace("-xh[A-Za-z0-9]{4,}$", s, "")
        s = s.components(separatedBy: CharacterSet(charactersIn: "-_+")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static let entities: [String: String] = [
        "rsquo": "'", "lsquo": "'", "sbquo": "'", "prime": "'", "ldquo": "\"", "rdquo": "\"", "bdquo": "\"", "ndash": "-", "mdash": "-", "hellip": "…",
        "eacute": "é", "egrave": "è", "aacute": "á", "iacute": "í", "oacute": "ó", "uacute": "ú", "ntilde": "ñ", "ccedil": "ç", "auml": "ä", "ouml": "ö",
        "uuml": "ü", "szlig": "ß", "bull": "•", "middot": "·", "trade": "", "reg": "", "copy": "", "hearts": "♥", "ampersand": "&"]

    public static func unescape(_ s: String) -> String {
        var t = s
        if t.contains("&") {
            for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#039;", "'"), ("&apos;", "'")] { t = t.replacingOccurrences(of: a, with: b) }
            for m in rxAll("&(?!lt;|gt;|nbsp;)([A-Za-z]{3,10});", t).reversed() {
                t = (t as NSString).replacingCharacters(in: m.range, with: entities[m.groups[1].lowercased()] ?? " ")
            }
            for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] { t = t.replacingOccurrences(of: a, with: b) }
            for m in rxAll(#"&#(x?)([0-9a-fA-F]{2,6});"#, t).reversed() {
                let v = m.groups[1].isEmpty ? UInt32(m.groups[2]) : UInt32(m.groups[2], radix: 16)
                let ch = v.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? ""
                t = (t as NSString).replacingCharacters(in: m.range, with: ch)
            }
        }
        return rxReplace(#"\s+"#, t, " ").trimmingCharacters(in: .whitespaces)
    }

    static func jsonUnescape(_ s: String) -> String { (try? JSONValue.parse("\"\(s)\""))?.string ?? s }

    public static func https(_ u: String) -> String {
        if u.hasPrefix("http://") { return "https://" + u.dropFirst(7) }
        if u.hasPrefix("//") { return "https:" + u }
        return u
    }
}

// MARK: المطابقة والترتيب

public enum SiteMatch {
    static let stop: Set<String> = ["the", "a", "an", "and", "with", "in", "on", "of", "to", "for", "her", "his", "is", "at", "scene", "video",
                                    "hd", "4k", "1080p", "720p", "full", "porn", "xxx", "new", "sex", "by", "from", "my", "me", "it", "you", "s"]
    static let compilation: Set<String> = ["compilation", "pmv", "trailer", "preview", "teaser", "highlights", "cumpilation", "recap", "promo"]

    public static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "'s ", with: " ").replacingOccurrences(of: "’s ", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 && !stop.contains($0) }
    }

    /// يشيل اللي ما يكون في عناوين المواقع: «Scene 2»، «(2024)»، «[4K]».
    public static func cleanTitle(_ s: String) -> String {
        s.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\((?:19|20)\d{2}\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bscene\s*\d+\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:4k|2160p|1080p|720p|uhd|hd)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// «12:34» / «1:02:03» / «754» ثواني.
    public static func clock(_ s: String) -> Int {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return 0 }
        if t.allSatisfy(\.isNumber) { return Int(t) ?? 0 }
        var total = 0
        for p in t.split(separator: ":", omittingEmptySubsequences: false) { guard let v = Int(p) else { return 0 }; total = total * 60 + v }
        return total
    }

    /// أول مدة في كود النتيجة: 12:34، 12 min، 12m، 25m 12s، 1h 2m، 38 sec.
    public static func durationIn(_ block: String) -> Int {
        if let c = rx1(#">\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*<"#, block) { return clock(c) }
        for m in rxAll(#">\s*(?:(\d{1,2})\s*h(?:ours?)?\s*:?\s*)?(?:(\d{1,3})\s*m(?:in(?:utes?)?)?\s*:?\s*)?(?:(\d{1,2})\s*s(?:ec)?)?\s*<"#, block) {
            let total = (Int(m.groups[1]) ?? 0) * 3600 + (Int(m.groups[2]) ?? 0) * 60 + (Int(m.groups[3]) ?? 0)
            if total > 0 { return total }
        }
        if let d = rx1(#""(?:duration|length)"\s*:\s*"?(\d{2,5})"?"#, block) { return Int(d) ?? 0 }
        if let d = rx1(#"data-(?:duration|length|time)\s*=\s*["'](\d{1,2}:\d{2}(?::\d{2})?|\d{2,5})["']"#, block) { return clock(d) }
        // «Full video 23:10»: أي ساعة داخل نص البطاقة
        if let c = rx1(#"(?<![\d:])(\d{1,2}:[0-5]\d(?::[0-5]\d)?)(?![\d:])"#, rxReplace("<[^>]*>", block, " ")) { return clock(c) }
        return 0
    }

    /// قاعدة البيت: لا محتوى ولا مصادر يابانية.
    public static func isExcluded(_ title: String) -> Bool {
        if title.range(of: #"[\u3040-\u30ff]"#, options: .regularExpression) != nil { return true }
        let w = words(title)
        return w.contains { $0 == "jav" || $0 == "amwf" || $0 == "japanese" || $0 == "japan" } || (w.contains("uncensored") && w.contains("jav"))
    }

    static func compact(_ s: String) -> String { words(s).joined() }

    /// 0..1: احتمال إن النتيجة هي العمل. العنوان (الكلمات الموجودة + الزوائد)، الممثلات، الاستوديو، المدة، وخصم للتجميعات.
    public static func score(_ q: SiteQuery, _ h: SiteHit) -> Double {
        let hitTitle = words(h.title)
        let hw = Set(hitTitle + words((h.names + h.weak).joined(separator: " ")))
        let pairs: [(name: String, also: String)] = q.performers.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { ($0.element, $0.offset < q.credits.count ? q.credits[$0.offset] : "") }
        let names = pairs.map(\.name)
        let nameWords = Set(pairs.flatMap { words($0.name) + words($0.also) })
        let studioWords = Set(words(q.studio))
        var tw: [String] = []
        for w in words(cleanTitle(q.title)) where !tw.contains(w) { tw.append(w) }

        var titlePart = -1.0
        if !tw.isEmpty {
            let recall = Double(tw.filter { hw.contains($0) }.count) / Double(tw.count)
            let extra = hitTitle.filter { !tw.contains($0) && !nameWords.contains($0) && !studioWords.contains($0) }.count
            let precision = hitTitle.isEmpty ? 0 : 1 - Double(extra) / Double(hitTitle.count)
            titlePart = recall == 0 ? 0 : 0.75 * recall + 0.25 * precision
            let tc = compact(cleanTitle(q.title))
            if tc.count >= 8 && compact(h.title).contains(tc) { titlePart = max(titlePart, 0.97) }
        }
        var namePart = -1.0
        if !names.isEmpty {
            namePart = pairs.map { p -> Double in
                let nw = words(p.name), cw = words(p.also)
                if !cw.isEmpty, cw.allSatisfy({ hw.contains($0) }) { return 1 }
                if nw.isEmpty { return 0 }
                if nw.allSatisfy({ hw.contains($0) }) { return 1 }
                if nw.count > 1, hw.contains(nw[0]), h.names.isEmpty { return 0.35 }
                return 0
            }.reduce(0, +) / Double(names.count)
        }
        var base: Double
        if titlePart >= 0 && namePart >= 0 { base = 0.62 * titlePart + 0.38 * namePart }
        else if titlePart >= 0 { base = titlePart }
        else if namePart >= 0 { base = namePart }
        else { base = 0 }
        if !studioWords.isEmpty {
            let sc = compact(q.studio)
            if studioWords.allSatisfy({ hw.contains($0) }) || (sc.count >= 5 && compact(h.title).contains(sc)) { base += 0.08 }
        }
        if q.durSec > 0 && h.durSec > 0 {
            let d = Double(abs(q.durSec - h.durSec)) / Double(q.durSec)
            base += d < 0.05 ? 0.12 : d < 0.15 ? 0.06 : d < 0.35 ? 0 : -0.12
        }
        let qw = Set(words(q.title))
        if hitTitle.contains(where: { compilation.contains($0) }) && !qw.contains(where: { compilation.contains($0) }) { base -= 0.15 }
        return min(1, max(0, base))
    }

    /// الأفضل أول؛ داخل نفس الدرجة تتناوب المواقع (ما يملي موقع واحد الصف)، والفيديو الكامل قبل المقطع القصير.
    public static func rank(_ hits: [SiteHit]) -> [SiteHit] {
        func band(_ h: SiteHit) -> Int { Int(h.score * 20) }
        let sorted = hits.enumerated().sorted { a, b in
            if band(a.element) != band(b.element) { return band(a.element) > band(b.element) }
            let la = a.element.durSec >= 300, lb = b.element.durSec >= 300
            if la != lb { return la }
            if a.element.score != b.element.score { return a.element.score > b.element.score }
            return a.offset < b.offset
        }.map(\.element)
        var out: [SiteHit] = []
        var i = 0
        while i < sorted.count {
            let b = band(sorted[i])
            var j = i
            while j < sorted.count && band(sorted[j]) == b { j += 1 }
            var order: [String] = [], groups: [String: [SiteHit]] = [:]
            for h in sorted[i..<j] { if groups[h.siteId] == nil { order.append(h.siteId) }; groups[h.siteId, default: []].append(h) }
            var k = 0, any = true
            while any {
                any = false
                for s in order { if let g = groups[s], k < g.count { out.append(g[k]); any = true } }
                k += 1
            }
            i = j
        }
        return out
    }

    public static func label(_ score: Double) -> String { score >= 0.6 ? "تطابق قوي" : score >= 0.35 ? "ممكن يكون هو" : "" }
}

// MARK: الرابط المباشر

public struct SiteMediaCand: Hashable, Sendable {
    public let url: String
    public let quality: Int
    public let hls: Bool
    public init(_ url: String, _ quality: Int, _ hls: Bool) { self.url = url; self.quality = quality; self.hls = hls }
}

/// يقرأ رابط mp4/HLS من صفحة الفيديو بنفس البيانات العامة اللي يقراها مشغّل الموقع (ومستخرجات yt-dlp).
public enum SiteExtract {
    public static let maxHeight = 1080

    /// صفحة التضمين → الصفحة اللي فيها بيانات المشغّل.
    public static func watchURL(_ page: String) -> String {
        guard let u = URLComponents(string: page) else { return page }
        let host = (u.host ?? "").lowercased()
        if let id = rx1(#"^/embed/([A-Za-z0-9]+)"#, u.path) {
            if host.hasSuffix("eporner.com") { return "https://www.eporner.com/video-\(id)/" }
            if host.hasSuffix("pornhub.com") { return "https://www.pornhub.com/view_video.php?viewkey=\(id)" }
            if host.hasSuffix("pornhub.org") { return "https://www.pornhub.org/view_video.php?viewkey=\(id)" }
            if id.allSatisfy(\.isNumber) {
                if host.hasSuffix("youporn.com") { return "https://www.youporn.com/watch/\(id)/" }
                if host.hasSuffix("redtube.com") { return "https://www.redtube.com/\(id)" }
            }
        }
        if host.hasSuffix("spankbang.com"), let id = rx1(#"^/([a-z0-9]{3,10})/embed/?$"#, u.path) { return "https://spankbang.com/\(id)/video/" }
        if host == "embed.redtube.com", let id = u.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty, id.allSatisfy(\.isNumber) {
            return "https://www.redtube.com/\(id)"
        }
        return page
    }

    /// الصفحات اللي يجربها المتصفح المخفي بالترتيب: مشغّل RedTube المضمّن ينتظر ضغطة، فصفحة الفيديو الكاملة أول؛ غيره المضمّن أخف.
    public static func capturePages(_ page: String) -> [String] {
        let watch = watchURL(page)
        if watch == page { return [page] }
        return SiteCatalog.baseDomain(SiteCapture.host(page)) == "redtube.com" ? [watch, page] : [page, watch]
    }

    /// الأفضل ≤ 1080p؛ نفس الدقة: mp4 قبل HLS؛ المجهول آخر (HLS الرئيسي قبل mp4 المجهول).
    public static func pick(_ cands: [SiteMediaCand]) -> SiteMediaCand? {
        func rank(_ c: SiteMediaCand) -> Int {
            if (1...maxHeight).contains(c.quality) { return c.quality * 10 + (c.hls ? 0 : 1) }
            if c.quality > maxHeight { return 5 - c.quality / 1000 }
            return c.hls ? 7000 : 3000
        }
        return cands.filter { ($0.url.hasPrefix("http") || $0.url.hasPrefix("/")) && !bad($0.url) }.max { rank($0) < rank($1) }
    }

    /// قائمة HLS الرئيسية → أوضح نسخة ≤ 1080p برابطها. nil: مو قائمة رئيسية، أو صوتها منفصل (وقتها تنشغل الرئيسية نفسها).
    public static func bestVariant(_ master: String, base: String) -> SiteMediaCand? {
        guard master.contains("#EXT-X-STREAM-INF"), let root = URL(string: base) else { return nil }
        let lines = master.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var best: (url: String, h: Int, rate: Int)?
        for (i, l) in lines.enumerated() where l.hasPrefix("#EXT-X-STREAM-INF") {
            guard i + 1 < lines.count, !lines[i + 1].hasPrefix("#"), !l.contains("AUDIO="),
                  let h = rx1(#"RESOLUTION=\d+x(\d+)"#, l).flatMap({ Int($0) }), h <= maxHeight,
                  rx1(#"CODECS="([^"]*)""#, l)?.contains("av01") != true, let u = URL(string: lines[i + 1], relativeTo: root)?.absoluteString else { continue }
            let rate = rx1(#"(?:^|[:,])BANDWIDTH=(\d+)"#, l).flatMap { Int($0) } ?? 0
            if best == nil || (h, rate) > (best!.h, best!.rate) { best = (u, h, rate) }
        }
        return best.map { SiteMediaCand($0.url, $0.h, true) }
    }

    static func bad(_ u: String) -> Bool {
        let l = u.lowercased()
        return ["preview", "thumb", "/tn/", "sprite", "teaser", "trailer", "/ads/", "advert", "vast", "doubleclick", "_small.mp4"].contains { l.contains($0) }
    }

    public static func absolute(_ u: String, page: String) -> String {
        if u.hasPrefix("//") { return "https:" + u }
        if u.hasPrefix("/") { return "https://" + (URL(string: page)?.host ?? "") + u }
        if u.hasPrefix("http://") { return "https://" + u.dropFirst(7) }
        return u
    }

    static func clean(_ u: String) -> String {
        u.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\u0026", with: "&").replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
    }

    static func height(_ s: String) -> Int {
        if let h = rx1(#"(?i)(\d{3,4})p"#, s), let v = Int(h) { return v }
        if s.lowercased() == "4k" { return 2160 }
        return Int(s) ?? 0
    }

    public static func pageTitle(_ html: String) -> String {
        String(SiteParse.unescape(rx1(#"(?is)<title[^>]*>(.*?)</title>"#, String(html.prefix(200_000))) ?? "").prefix(80))
    }
    /// نص الصفحة تقريبًا (بدون السكربتات والوسوم)، أول ٣٠٠٠ حرف: لمعرفة صفحات الحجب والتحقق.
    public static func pageText(_ html: String) -> String {
        let body = html.range(of: "<body").map { String(html[$0.lowerBound...]) } ?? html
        let bare = rxReplace(#"(?s)<[^>]+>"#, rxReplace(#"(?is)<(script|style|noscript)[^>]*>.*?</\1>"#, String(body.prefix(300_000)), " "), " ")
        return String(SiteParse.unescape(bare).prefix(3000))
    }

    // Eporner: الهاش (32 هكس) → كل 8 خانات بأساس 36، ثم xhr/video.
    public static func epornerHash(_ h: String) -> String? {
        guard h.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil else { return nil }
        let chars = Array(h)
        return stride(from: 0, to: 32, by: 8).map { i -> String in
            String(UInt64(String(chars[i..<i + 8]), radix: 16) ?? 0, radix: 36)
        }.joined()
    }

    public static func epornerParams(_ html: String) -> (vid: String, hash: String)? {
        guard let hash = rx1(#"hash\s*[:=]\s*["']([\da-f]{32})"#, html),
              let vid = rx1(#"EP\.video\.player\.vid\s*=\s*["']([0-9A-Za-z]+)"#, html) ?? rx1(#"vid\s*[:=]\s*["']([0-9A-Za-z]{5,20})["']"#, html) else { return nil }
        return (vid, hash)
    }

    public static func epornerXhrURL(vid: String, hash: String) -> URL? {
        guard let x = epornerHash(hash) else { return nil }
        return URL(string: "https://www.eporner.com/xhr/video/\(vid)?hash=\(x)&device=generic&domain=www.eporner.com&fallback=false&embed=false&supportedFormats=hls,mp4")
    }

    public static func parseEpornerXhr(_ body: String) -> [SiteMediaCand] {
        guard let o = try? JSONValue.parse(body), o["available"]?.bool != false, let src = o["sources"]?.object else { return [] }
        var out: [SiteMediaCand] = []
        for (kind, group) in src {
            for (label, f) in group.object ?? [:] {
                guard let u = f["src"]?.string, u.hasPrefix("http") else { continue }
                out.append(SiteMediaCand(u, kind == "hls" ? 0 : height(label), kind == "hls"))
            }
        }
        return out
    }

    // شبكة Pornhub (Pornhub، RedTube، YouPorn): mediaDefinitions؛ عناصر mp4 «البعيدة» رابط يرجع قائمة الدقات.
    public static func mediaDefinitions(_ html: String) -> [JSONValue]? {
        guard let m = rxFirst(#"mediaDefinitions?["']?\s*[:=]\s*\["#, html) else { return nil }
        let ns = html as NSString
        let open = m.range.location + m.range.length - 1
        guard let close = matchBracket(ns, open) else { return nil }
        return (try? JSONValue.parse(ns.substring(with: NSRange(location: open, length: close - open + 1))))?.array
    }

    /// مكان القوس اللي يقفل القوس عند [open]، مع تجاهل ما داخل النصوص.
    static func matchBracket(_ s: NSString, _ open: Int) -> Int? {
        var depth = 0, i = open, quote: unichar? = nil
        let limit = min(s.length, open + 200_000)
        let bs = unichar(92), dq = unichar(34), sq = unichar(39)
        while i < limit {
            let c = s.character(at: i)
            if let q = quote {
                if c == bs { i += 1 } else if c == q { quote = nil }
            } else if c == dq || c == sq { quote = c }
            else if c == 91 || c == 123 { depth += 1 }
            else if c == 93 || c == 125 { depth -= 1; if depth == 0 { return i } }
            i += 1
        }
        return nil
    }

    public static func phEntries(_ defs: [JSONValue]) -> (direct: [SiteMediaCand], remote: [String]) {
        var direct: [SiteMediaCand] = [], remote: [String] = []
        for o in defs {
            let u = clean(o["videoUrl"]?.string ?? "")
            if u.isEmpty { continue }
            let format = (o["format"]?.text ?? "").lowercased()
            let q = o["quality"]?.array == nil ? height(o["quality"]?.text ?? "") : 0
            let hls = format == "hls" || u.contains(".m3u8")
            // روابط واجهة الموقع (get_media، /media/hls بدون m3u8) ترجع قائمة JSON مو فيديو
            let playlist = u.contains(".m3u8")
            let viaApi = !playlist && (u.contains("get_media") || u.contains("/media/mp4") || u.contains("/media/hls"))
            let isRemote = o["quality"]?.array != nil || o["remote"]?.bool == true || (format == "hls" && !playlist) || (viaApi && q == 0)
            if isRemote { remote.append(u) } else { direct.append(SiteMediaCand(u, q, hls)) }
        }
        return (direct, remote)
    }

    // XVideos / XNXX
    public static func xvideos(_ html: String) -> [SiteMediaCand] {
        var out: [SiteMediaCand] = []
        if let u = rx1(#"setVideoHLS\(\s*['"]([^'"]+)['"]"#, html) { out.append(SiteMediaCand(clean(u), 0, true)) }
        if let u = rx1(#"setVideoUrlHigh\(\s*['"]([^'"]+)['"]"#, html) { out.append(SiteMediaCand(clean(u), 480, false)) }
        if let u = rx1(#"setVideoUrlLow\(\s*['"]([^'"]+)['"]"#, html) { out.append(SiteMediaCand(clean(u), 240, false)) }
        return out
    }

    // SpankBang: stream_data = {'720p': ['…mp4'], 'm3u8': ['…']}
    public static func spankbang(_ html: String) -> [SiteMediaCand] {
        guard let m = rxFirst(#"stream_data\s*=\s*\{"#, html) else { return [] }
        let ns = html as NSString
        let open = m.range.location + m.range.length - 1
        guard let close = matchBracket(ns, open) else { return [] }
        let body = ns.substring(with: NSRange(location: open, length: close - open + 1))
        return rxAll(#"["'](\d{3,4}p|4k|m3u8(?:_\d{3,4}p|_4k)?)["']\s*:\s*\[\s*["']([^"']+)["']"#, body).map { e in
            let k = e.groups[1]
            return SiteMediaCand(clean(e.groups[2]), k == "m3u8" ? 0 : height(k.replacingOccurrences(of: "m3u8_", with: "")), k.hasPrefix("m3u8"))
        }.filter { $0.url.hasPrefix("http") || $0.url.hasPrefix("//") }
    }

    // xHamster: xplayerSettings.sources
    public static func xhamster(_ html: String) -> [SiteMediaCand] {
        let t = html.replacingOccurrences(of: "\\/", with: "/")
        let ns = t as NSString
        var at = ns.range(of: "\"xplayerSettings\"").location
        if at == NSNotFound { at = ns.range(of: "\"sources\"").location }
        guard at != NSNotFound else { return [] }
        let s = ns.substring(with: NSRange(location: at, length: min(ns.length - at, 60_000)))
        var out: [SiteMediaCand] = []
        if let u = rx1(#""hls"\s*:\s*\{\s*"h264"\s*:\s*\{[^{}]*?"url"\s*:\s*"(https://[^"]+)""#, s) { out.append(SiteMediaCand(u, 0, true)) }
        if out.isEmpty, let u = rx1(#""hls"\s*:\s*\{[^{}]*?"url"\s*:\s*"(https://[^"]+)""#, s) { out.append(SiteMediaCand(u, 0, true)) }
        if out.isEmpty, let m = rxFirst(#"https://[^"\s]+?\.m3u8[^"\s]*"#, s) { out.append(SiteMediaCand(m.groups[0], 0, true)) }
        for o in rxAll(#"\{[^{}]*?"quality"\s*:\s*"(\d{3,4})p"[^{}]*?\}"#, s) {
            if let u = rx1(#""url"\s*:\s*"(https://[^"]+)""#, o.groups[0]) {
                if u.contains(".av1.") || u.contains("/av1/") { continue }   // مو كل جوال يفك AV1
                out.append(SiteMediaCand(u, Int(o.groups[1]) ?? 0, u.contains(".m3u8")))
            }
        }
        return out
    }

    // 4tube: أزرار data-id + data-quality ثم POST على token.4tube.com/{id}/desktop/{q+q}
    public static func fourtubeParams(_ html: String) -> (id: String, qualities: [String])? {
        guard let id = rx1(#"<button[^>]+data-id=["'](\d+)["'][^>]+data-quality="#, html) else { return nil }
        var qs: [String] = []
        for m in rxAll(#"<button[^>]+data-quality=["'](\d{3,4})["']"#, html) where !qs.contains(m.groups[1]) { qs.append(m.groups[1]) }
        return qs.isEmpty ? nil : (id, qs)
    }
    public static func fourtube(_ body: String, _ qualities: [String]) -> [SiteMediaCand] {
        guard let o = try? JSONValue.parse(body) else { return [] }
        return qualities.compactMap { q in
            guard let u = o[q]?["token"]?.string, u.hasPrefix("http") else { return nil }
            return SiteMediaCand(u, Int(q) ?? 0, false)
        }
    }

    // KVS (PornTrex، PornHat): flashvars video_url / video_alt_url{n} + _text؛ روابط function/0/ مخلوطة بالرخصة.
    public static func kvs(_ html: String) -> [SiteMediaCand] {
        let license = rx1(#"license_code\s*:\s*['"](\$?[0-9]+)['"]"#, html) ?? ""
        var texts: [String: String] = [:]
        for m in rxAll(#"(video_(?:alt_)?url\d*)_text\s*:\s*['"]([^'"]*)['"]"#, html) { texts[m.groups[1]] = m.groups[2] }
        return rxAll(#"(video_(?:alt_)?url\d*)\s*:\s*['"]([^'"]+)['"]"#, html).compactMap { m in
            guard let real = kvsRealURL(clean(m.groups[2]), license: license), real.contains("get_file") || real.contains(".mp4") else { return nil }
            return SiteMediaCand(real, height(texts[m.groups[1]] ?? real), false)
        }
    }

    /// مثل `_kvs_get_real_url` في yt-dlp: الهاش (32 خانة) في المسار يتبدّل حسب الرخصة.
    public static func kvsRealURL(_ videoURL: String, license: String) -> String? {
        guard videoURL.hasPrefix("function/0/") else { return videoURL }
        guard let token = kvsLicenseToken(license), token.count >= 32 else { return nil }
        let url = String(videoURL.dropFirst("function/0/".count))
        guard let schemeEnd = url.range(of: "://"), let pathStart = url[schemeEnd.upperBound...].firstIndex(of: "/") else { return nil }
        let queryStart = url[pathStart...].firstIndex(of: "?") ?? url.endIndex
        var parts = url[pathStart..<queryStart].split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, parts[3].count >= 32 else { return nil }
        let hash = Array(parts[3].prefix(32))
        var idx = Array(0..<32), accum = 0
        for src in stride(from: 31, through: 0, by: -1) {
            accum += token[src]
            let dest = (src + accum) % 32
            idx.swapAt(src, dest)
        }
        parts[3] = String(idx.map { hash[$0] }) + parts[3].dropFirst(32)
        return String(url[..<pathStart]) + parts.joined(separator: "/") + String(url[queryStart...])
    }

    public static func kvsLicenseToken(_ license: String) -> [Int]? {
        let lic = license.replacingOccurrences(of: "$", with: "")
        guard lic.count >= 8, lic.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let values = lic.compactMap { $0.wholeNumberValue }
        let mod = Array(lic.replacingOccurrences(of: "0", with: "1"))
        let center = mod.count / 2
        guard let front = Int64(String(mod[0...center])), let back = Int64(String(mod[center...])) else { return nil }
        let m2 = String(String(4 * abs(front - back)).prefix(center + 1))
        var out: [Int] = []
        for (index, ch) in m2.enumerated() {
            let cur = ch.wholeNumberValue ?? 0
            for offset in 0..<4 {
                guard index + offset < values.count else { return nil }
                out.append((values[index + offset] + cur) % 10)
            }
        }
        return out
    }

    /// iframe المشغّل (HQporner → mydaddy.cc …).
    private static let adFrame = #"(?i)syndication|exosrv|exoclick|magsrv|adserv|/ads?[/.-]|/spots?/|googletag|banner|chaturbate|/zone/"#
    /// [own]: صفحة المشغّل يمكن تكون في الموقع نفسه («player.site.com/…»).
    public static func playerIframe(_ html: String, page: String, own: Bool = false) -> String? {
        let home = SiteCatalog.baseDomain(URL(string: page)?.host ?? "")
        func bare(_ u: String) -> String { u.components(separatedBy: "?")[0] }
        func plays(_ u: String) -> Bool {
            let away = SiteCatalog.baseDomain(URL(string: u)?.host ?? "") != home
            if !away && (!own || bare(u) == bare(page)) { return false }
            if bad(u) || rxHas(adFrame, u) { return false }
            return u.contains("/video/") || u.contains("embed") || u.contains("player")
        }
        let frames = rxAll(#"<iframe[^>]+src=["']((?:https?:)?//[^"']+)["']"#, html).map { $0.groups[1].hasPrefix("//") ? "https:" + $0.groups[1] : $0.groups[1] }
        return frames.first(where: plays)
            // HQporner يكتب المشغّل بسكربت: «…altplayer.php?i=//mydaddy.cc/video/<id>/»
            ?? rxFirst(#"(?:https?:)?//(?:www\.)?(?:mydaddy\.cc|[a-z0-9-]+\.bigcdn\.cc)/video/[A-Za-z0-9]+/?"#, html).map { $0.groups[0].hasPrefix("//") ? "https:" + $0.groups[0] : $0.groups[0] }
    }

    /// YouJizz: ‎dataEncodings = [{"quality":"720","filename":"…"}]‎، و«Auto» قائمة HLS الرئيسية.
    public static func encodings(_ html: String) -> [SiteMediaCand] {
        guard let m = rxFirst(#"\bdataEncodings\s*=\s*\["#, html) else { return [] }
        let ns = html as NSString, open = m.end - 1
        guard let end = matchBracket(ns, open), let l = (try? JSONValue.parse(ns.substring(with: NSRange(location: open, length: end - open + 1))))?.array else { return [] }
        var seen = Set<String>()
        return l.compactMap { o in
            let u = clean(o["filename"]?.text ?? "")
            guard !u.isEmpty, seen.insert(u).inserted else { return nil }
            let q = [height(o["quality"]?.text ?? ""), height(o["name"]?.text ?? "")].first { (100...4400).contains($0) } ?? 0
            return SiteMediaCand(u, q, u.contains(".m3u8"))
        }
    }

    private static let configSites: Set<String> = ["drtuber.com", "nuvid.com", "viptube.com", "vivatube.com", "tubeon.com", "hd21.com", "iceporn.com", "winporn.com", "yeptube.com", "proporn.com"]
    /// DrTuber وNuvid وأخواتها: مشغّل الصفحة يطلب ملفاته من هالرابط. nil = مو منهم.
    public static func configURL(_ page: String, html: String) -> String? {
        let host = SiteCapture.host(page)
        guard html.contains("player_config") || html.contains("config_json") || configSites.contains(SiteCatalog.baseDomain(host)), let id = rx1(#"/videos?/(\d{3,})"#, page) else { return nil }
        return "https://\(host)/player_config_json/?vid=\(id)&aid=0&domain_id=0&embed=0&ref=null&check_speed=0"
    }
    /// ‎{"files":{"lq":"…","hq":"…","4k":"…"}}‎؛ «hq» عندهم 720 وفوق، و«lq» 360 أو 480.
    public static func configFiles(_ body: String) -> [SiteMediaCand] {
        guard let f = (try? JSONValue.parse(body))?["files"]?.object else { return [] }
        return f.keys.sorted().compactMap { k in
            let u = clean(f[k]?.text ?? "")
            guard u.hasPrefix("http") || u.hasPrefix("//") else { return nil }
            let named = ["4k": 2160, "hq": 720, "lq": 360][k.lowercased()] ?? 0
            return SiteMediaCand(u, height(u) > 0 ? height(u) : named, u.contains(".m3u8"))
        }
    }

    /// عام: ‎<source src>، ‏"file"/video_url بإعدادات المشغّلات، وروابط HLS في الصفحة.
    public static func generic(_ raw: String) -> [SiteMediaCand] {
        // مشغّلات يكتبها سكربت: الكود والشرطات فيها هروب
        let html = raw.contains("\\\"") || raw.contains("\\/") ? raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\/", with: "/") : raw
        var out: [SiteMediaCand] = []
        for m in rxAll(#"<video[^>]+?(?:data-)?src=["']([^"']+\.(?:mp4|m3u8)[^"']*)["']"#, html) {
            let u = clean(m.groups[1]); out.append(SiteMediaCand(u, height(u), u.contains(".m3u8")))
        }
        for tag in rxAll("<meta[^>]+>", html) where rxHas(#"(?i)(?:og:video(?::url|:secure_url)?|twitter:player:stream|contentUrl)["']"#, tag.groups[0]) {
            let u = clean(rx1(#"content=["']([^"']+)["']"#, tag.groups[0]) ?? "")
            if u.contains(".mp4") || u.contains(".m3u8") { out.append(SiteMediaCand(u, height(u), u.contains(".m3u8"))) }
        }
        for tag in rxAll(#"<source[^>]+>"#, html) {
            guard let src = rx1(#"src=["']([^"']+)["']"#, tag.groups[0]) else { continue }
            let u = clean(src)
            guard u.contains(".mp4") || u.contains(".m3u8") || u.contains("get_file") else { continue }
            let q = rx1(#"(?:size|res|label|title|data-res|data-quality)=["']([^"']+)["']"#, tag.groups[0]).map(height) ?? height(u)
            out.append(SiteMediaCand(u, q, u.contains(".m3u8")))
        }
        for m in rxAll(#"["']?(?:file|src|videoUrl|video_url|contentUrl|hls|hlsUrl|mp4|url)["']?\s*:\s*["']((?:https?:)?\\?/\\?/[^"']+?\.(?:mp4|m3u8)[^"']*)["']"#, html) {
            let u = clean(m.groups[1]); out.append(SiteMediaCand(u, height(u), u.contains(".m3u8")))
        }
        // بيانات الصفحة مكتوبة داخل خاصية: ‎&quot;mp4&quot;:[…&quot;https://cdn…mp4&quot;]‎
        if html.contains("&quot;mp4&quot;") {
            for m in rxAll(#"&quot;mp4&quot;.{0,60}?&quot;((?:https?:)?//[^&\s]{8,500}?\.mp4[^&\s]*)&quot;"#, html) { let u = clean(m.groups[1]); out.append(SiteMediaCand(u, height(u), false)) }
        }
        // مشغّل يبني ‎<source>‎ بسكربت: «123.mp4» جنب «123_360p.mp4» هو الأوضح
        for m in rxAll(#"setAttribute\(\s*["']src["']\s*,\s*["']((?:https?:)?//[^"']+?\.(?:mp4|m3u8)[^"']*)["']"#, html) {
            let u = clean(m.groups[1]), h = height(u)
            out.append(SiteMediaCand(u, h > 0 ? h : html.contains("p.mp4") ? 720 : 0, u.contains(".m3u8")))
        }
        if out.isEmpty, let m = rxFirst(#"https?:\\?/\\?/[^\s"'<>]+?\.m3u8(?:\?[^\s"'<>]*)?"#, html) { out.append(SiteMediaCand(clean(m.groups[0]), 0, true)) }
        var seen = Set<String>()
        return out.filter { seen.insert($0.url).inserted }
    }

    /// طلب فيديو سوّته الصفحة (في مشغّل الويب) → مرشّح، أو nil إذا مو الفيديو.
    public static func sniffed(_ url: String) -> SiteMediaCand? {
        let l = url.lowercased().components(separatedBy: "#")[0]
        let path = l.components(separatedBy: "?")[0]
        if bad(l) || !l.hasPrefix("http") { return nil }
        if path.hasSuffix(".m3u8") { return SiteMediaCand(url, height(path), true) }
        if path.hasSuffix(".mp4") || path.contains(".mp4/") || path.contains("/get_file/") { return SiteMediaCand(url, height(path), false) }
        return nil
    }

    /// أفضل ما حمّلته الصفحة: أول قائمة HLS (الرئيسية) وإلا أفضل mp4.
    public static func fromSniffed(_ cands: [SiteMediaCand]) -> SiteMediaCand? { cands.first(where: \.hls) ?? pick(cands) }
}

// MARK: الالتقاط الخفي (نفس منطق التلفزيون: tv/.../sites/Capture.kt)

/// وين انرصد الرابط: طلب شبكة من الصفحة، مصدر <video> نفسه، إعدادات المشغّل، HTML الصفحة الحيّة، أو المستخرج السريع.
public enum SiteCapSrc: String, Sendable { case net, video, config, html, extractor }
public enum SiteCapKind: String, Sendable { case hls, dash, file }
/// ليش ما فيه فيديو.
public enum SiteCaptureFail: String, Sendable { case blocked, challenge, noVideo, player, ageWall }

public struct SiteCaptured: Hashable, Sendable {
    public var url: String
    public var src: SiteCapSrc
    public var kind: SiteCapKind
    public var quality: Int
    /// الصفحة (أو إطار المشغّل) اللي طلبت الرابط — تروح Referer.
    public var referer: String
    /// مدة الـ<video> اللي يشغّل هالرابط (0 = مجهولة).
    public var dur: Double
    public var seq: Int
    public init(url: String, src: SiteCapSrc, kind: SiteCapKind, quality: Int = 0, referer: String = "", dur: Double = 0, seq: Int = 0) {
        self.url = url; self.src = src; self.kind = kind; self.quality = quality; self.referer = referer; self.dur = dur; self.seq = seq
    }
}

/// صفحة الموقع تنفتح بمتصفح مخفي، وكل رابط فيديو تلمسه ينرصد؛ هنا نختار اللي يشغّله مشغّل الآيفون.
public enum SiteCapture {
    public static let timeout: Double = 20
    public static let quick: Double = 3
    public static let settle: Double = 1.8
    public static let maxTries = 3

    public static func message(_ f: SiteCaptureFail) -> String {
        switch f {
        case .blocked: return "محجوب على شبكتك — شغّل الـ VPN وجرّب مرة ثانية"
        case .challenge: return "الموقع طلب تحقق — افتح صفحة الموقع وكمّل التحقق"
        case .noVideo: return "ما لقيت فيديو في الصفحة"
        case .player: return "الفيديو ما اشتغل بمشغّل الآيفون"
        case .ageWall: return "الموقع يطلب توثيق العمر بالهوية (قانون بلد سيرفر الـVPN) — غيّر السيرفر لبلد ثاني"
        }
    }

    static let adHosts = ["doubleclick", "googlesyndication", "googleads", "exoclick", "exosrv", "trafficjunky", "trafficstars", "tsyndicate",
                          "juicyads", "magsrv", "realsrv", "adnxs", "popads", "propeller", "adsterra", "adspyglass", "a-ads", "adtng",
                          "clickadu", "hilltopads", "ero-advertising", "plugrush", "adxpremium", "imasdk", "vast.", "adserver", "adsco.re"]
    static let adWords = ["preview", "thumb", "/tn/", "sprite", "teaser", "trailer", "/ads/", "/ad/", "advert", "vast", "vpaid", "preroll",
                          "pre-roll", "midroll", "banner", "promo", "creative", "_small.mp4", "/previews/", "videopreview", "intro.mp4",
                          "loading.mp4", "blank.mp4", "silence", "/sample", "storyboard"]

    public static func host(_ u: String) -> String {
        guard let r = u.range(of: "://") else { return "" }
        let h = u[r.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let bare = h.split(separator: "@", omittingEmptySubsequences: false).last ?? h
        return bare.prefix { $0 != ":" }.lowercased()
    }

    public static func isAd(_ u: String) -> Bool {
        let l = u.lowercased()
        let h = host(l)
        if adHosts.contains(where: { h.contains($0) }) { return true }
        let path = (URL(string: l)?.path ?? l).lowercased()
        return adWords.contains { path.contains($0) }
    }

    public static func kind(_ u: String) -> SiteCapKind? {
        let l = u.lowercased().components(separatedBy: "#")[0]
        guard l.hasPrefix("http") else { return nil }
        let path = l.components(separatedBy: "?")[0]
        let q = l.contains("?") ? l.components(separatedBy: "?").dropFirst().joined(separator: "?") : ""
        if path.hasSuffix(".m3u8") || path.contains(".m3u8/") || q.contains("format=m3u8") { return .hls }
        if path.hasSuffix(".mpd") { return .dash }
        if rx1(#"\.(mp4|m4v|webm|mov)(/|$)"#, path) != nil || path.contains("/get_file/") { return .file }
        return nil
    }

    static let heights: Set<Int> = [144, 240, 360, 480, 540, 576, 720, 1080, 1440, 2160]

    public static func height(_ u: String, label: String = "") -> Int {
        for s in [label, u.components(separatedBy: "?")[0]] where !s.isEmpty {
            for m in rxAll(#"(?i)(\d{3,4})p"#, s) { if let v = Int(m.groups[1]), heights.contains(v) { return v } }
            if rx1(#"(?i)\b(4k)\b"#, s) != nil { return 2160 }
            for m in rxAll(#"(?i)(?:^|[/_\-.=x]|hd)(\d{3,4})(?=[/_\-.]|$)"#, s).reversed() { if let v = Int(m.groups[1]), heights.contains(v) { return v } }
        }
        return 0
    }

    /// رابط رصده المتصفح → مرشّح، أو nil (إعلان، معاينة، صورة، مقطع HLS، مو فيديو).
    public static func candidate(_ url: String, _ src: SiteCapSrc, seq: Int = 0, referer: String = "", label: String = "") -> SiteCaptured? {
        let u = url.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
        guard u.count <= 4000, !isAd(u), let k = kind(u) else { return nil }
        return SiteCaptured(url: u, src: src, kind: k, quality: height(u, label: label), referer: referer, seq: seq)
    }

    /// أعلى = أفضل؛ ≤ 1080p، الـHLS الرئيسي ≈ 800، واللي يشغّله مشغّل الصفحة فعلًا يفوز.
    public static func score(_ c: SiteCaptured, all: [SiteCaptured] = []) -> Int {
        var s: Int
        if (1...SiteExtract.maxHeight).contains(c.quality) { s = c.quality + (c.kind == .file ? 1 : 0) }
        else if c.quality > SiteExtract.maxHeight { s = 200 }
        else { s = c.kind != .file ? 800 : 420 }
        if c.kind == .hls && c.quality == 0 {
            let l = c.url.lowercased()
            if l.contains("master") || l.contains("playlist") || l.contains("index.m3u8") { s += 40 }
            if let first = all.filter({ $0.kind == .hls }).min(by: { $0.seq < $1.seq }), first.url == c.url { s += 30 }
        }
        switch c.src {
        case .video: s += 60
        case .config, .html, .extractor: s += 25
        case .net: break
        }
        if c.dur > 0.5 && c.dur <= 45 { s -= 2000 }
        else if c.dur > 120 { s += c.src == .video ? 300 : 150 }
        return s
    }

    public static func rank(_ list: [SiteCaptured]) -> [SiteCaptured] {
        var order: [String] = []
        var merged: [String: SiteCaptured] = [:]
        for c in list {
            let key = c.url.components(separatedBy: "#")[0]
            if var old = merged[key] {
                if score(c) > score(old) { old.src = c.src }
                old.quality = max(old.quality, c.quality)
                if old.referer.isEmpty { old.referer = c.referer }
                old.dur = max(old.dur, c.dur)
                old.seq = min(old.seq, c.seq)
                merged[key] = old
            } else { merged[key] = c; order.append(key) }
        }
        let all = order.compactMap { merged[$0] }
        return all.enumerated().sorted { a, b in
            let sa = score(a.element, all: all), sb = score(b.element, all: all)
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }

    /// نوقف الحين؟ مشغّل الصفحة يشغّل فيديو طويل، أو رابط زين انتظر [settle].
    public static func ready(_ list: [SiteCaptured], sinceFirstGood: Double, elapsed: Double) -> Bool {
        if list.contains(where: { $0.dur > 60 && $0.src == .video }) { return true }
        let good = list.contains { $0.kind != .file || $0.quality > 0 || $0.src != .net || $0.dur > 60 }
        if good { return sinceFirstGood >= settle }
        return !list.isEmpty && elapsed >= 9
    }

    public static func classifyPage(title: String, text: String) -> SiteCaptureFail? {
        let t = (title + " " + String(text.prefix(3000))).lowercased()
        if ["just a moment", "cf-chl", "challenge-platform", "verify you are human", "are you a robot", "captcha",
            "checking your browser", "attention required", "ddos-guard"].contains(where: { t.contains($0) }) { return .challenge }
        if ["محجوب", "تم حجب", "غير متاح في بلدك", "الموقع المطلوب غير متاح", "access denied", "not available in your country",
            "blocked in your country", "unavailable in your region", "legal reasons"].contains(where: { t.contains($0) }) { return .blocked }
        // قوانين توثيق العمر في بلد سيرفر الـVPN: ما فيه فيديو بدون هوية
        if ["verify your age with", "age verification is required", "government-issued", "government issued id", "facial age estimation", "yoti", "verifymy",
            "allpasstrust", "go.cam", "not available in your state", "your state has", "age assurance", "elected officials", "verify your age before",
            "made the difficult decision", "suspend access", "age verification law"].contains(where: { t.contains($0) }) { return .ageWall }
        return nil
    }

    public static func looksLikeBlockHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h.hasSuffix(".gov.sa") || (h.hasSuffix(".sa") && (h.contains("block") || h.contains("filter"))) ||
            ["blocked", "block.", "filter", "netsweeper", "fortiguard", "websense"].contains { h.contains($0) }
    }

    /// صفحة بحث الموقع («تصفّح بنفسك») تنفتح صفحة، ما تنلتقط.
    public static func isBrowsePage(_ url: String) -> Bool {
        let u = url.lowercased().replacingOccurrences(of: "://www.", with: "://")
        for d in SiteCatalog.all {
            for t in [d.browse, d.search] where !t.isEmpty && !t.contains("/api") && !t.contains("webmasters") {
                let prefix = t.lowercased().replacingOccurrences(of: "://www.", with: "://").components(separatedBy: "{")[0]
                if prefix.count > 12 && u.hasPrefix(prefix) { return true }
            }
        }
        return false
    }

    /// لين فشلت نتيجة: لحد [max] نتايج غالبًا نفس العمل (قريبة بالدرجة والمدة)، من مواقع ثانية أول.
    public static func alternatives(_ h: SiteHit, in list: [SiteHit], max: Int = maxTries - 1) -> [SiteHit] {
        let floor = Swift.max(0.35, h.score - 0.2)
        let ok = list.filter { o in
            o.page != h.page && o.score >= floor &&
                (h.durSec <= 0 || o.durSec <= 0 || Double(abs(o.durSec - h.durSec)) / Double(h.durSec) < 0.35)
        }
        var out: [SiteHit] = []
        var sites: Set<String> = [h.siteId]
        for o in ok where out.count < max && sites.insert(o.siteId).inserted { out.append(o) }
        for o in ok where out.count < max && !out.contains(o) { out.append(o) }
        return out
    }
}
