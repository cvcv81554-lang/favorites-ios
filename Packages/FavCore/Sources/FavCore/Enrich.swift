import Foundation

// «تعبئة المعلومات»: يكمّل الناقص عن الممثلة من مواقع البيانات العامة (IAFD وFreeOnes وBabepedia وWikidata).
// هنا المنطق بس (بلا شبكة): قراءة ما أعطته الصفحة، التأكد إنها هي، الدمج، ومتى نعيد. الجلب في App/Enrich.swift.
// قواعد: ما نكتب فوق شي موجود، ما نضيف شي بلا مصدر، وإذا شكّينا إنها هي نتخطى. بوابة +18 قبل أي استخدام.

public enum EnrichSource: String, CaseIterable, Sendable {
    case iafd, freeones, babepedia, wikidata
    /// ترتيب الثقة عند التعادل = ترتيب الحالات.
    public var name: String { switch self { case .iafd: "IAFD"; case .freeones: "FreeOnes"; case .babepedia: "Babepedia"; case .wikidata: "Wikidata" } }
    public var host: String { switch self { case .iafd: "iafd.com"; case .freeones: "freeones.com"; case .babepedia: "babepedia.com"; case .wikidata: "wikidata.org" } }
    /// يحتاج متصفح (الصفحة ما تنقرا بطلب عادي).
    public var viaPage: Bool { self != .wikidata }
}

/// صفحة وحدة من مصدر واحد بعد التنظيف. [facts] بصيغة StashDB (نفس مفاتيح attr_cache).
public struct EnrichRecord: Equatable, Sendable {
    public var source: EnrichSource, url: String, viaLink: Bool
    public var name = "", aliases: [String] = [], birth = "", bio = "", photo = ""
    public var facts: JSONObject = [:]
    public var titles: [JSONObject] = []
    public init(source: EnrichSource, url: String, viaLink: Bool) { self.source = source; self.url = url; self.viaLink = viaLink }
}

// MARK: - تنظيف القيم

private let monthNames = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12]
private func groups(_ p: String, _ s: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
}

/// «August 8, 1994 (32…)»، «9th of July 1991»، «09/07/1991» (يوم/شهر)، «1991-07-09»، «+1991-07-09T…» ⇒ yyyy-mm-dd كامل فقط، وإلا "".
public func enrichDate(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    var y = 0, m = 0, d = 0
    if let g = groups(#"^\+?(\d{4})-(\d{2})-(\d{2})"#, s) { y = Int(g[1])!; m = Int(g[2])!; d = Int(g[3])! }
    else if let g = groups(#"^([A-Za-z]{3,9})\.? (\d{1,2}),? (\d{4})"#, s), let mo = monthNames[String(g[1].lowercased().prefix(3))] { y = Int(g[3])!; m = mo; d = Int(g[2])! }
    else if let g = groups(#"^(?:[A-Za-z]+ )?(\d{1,2})(?:st|nd|rd|th)?(?: of)? ([A-Za-z]{3,9}),? (\d{4})"#, s), let mo = monthNames[String(g[2].lowercased().prefix(3))] { y = Int(g[3])!; m = mo; d = Int(g[1])! }
    else if let g = groups(#"^(\d{1,2})/(\d{1,2})/(\d{4})$"#, s) { y = Int(g[3])!; m = Int(g[2])!; d = Int(g[1])! }
    guard y > 1900, (1...12).contains(m), d >= 1, d <= daysIn(year: y, month: m) else { return "" }
    return String(format: "%04d-%02d-%02d", y, m, d)
}

private let emptyWords: Set<String> = ["", "none", "no data", "unknown", "n/a", "no", "no tattoos", "no piercings", "no known aliases", "various"]
private func clean(_ v: JSONValue?) -> String {
    let s = (v?.text ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return emptyWords.contains(s.lowercased()) ? "" : s
}
private func pick(_ v: String, _ map: [(String, String)]) -> String? { let l = v.lowercased(); return map.first { l.contains($0.0) }?.1 }

/// ما أعطته الصفحة (نصوص خام) ⇒ سجل نظيف. القيمة اللي ما نفهمها تُترك، ما نخمّنها.
public func enrichRecord(_ source: EnrichSource, url: String, viaLink: Bool, raw: JSONObject, now: Date = Date()) -> EnrichRecord? {
    var r = EnrichRecord(source: source, url: url, viaLink: viaLink)
    r.name = clean(raw["name"])
    guard !r.name.isEmpty, r.name.count < 80 else { return nil }
    var seen: Set<String> = [norm(r.name)]
    for a in raw["aliases"]?.array ?? [] {
        let x = clean(a).replacingOccurrences(of: #"^(?i)(?:also known as|a\.?k\.?a\b\.?)\s*:?\s*|\s*\(.*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if x.count >= 3, x.count <= 50, !x.lowercased().contains(" or "), seen.insert(norm(x)).inserted { r.aliases.append(x) }
    }
    r.birth = enrichDate(clean(raw["birth"]))
    r.bio = String(clean(raw["bio"]).prefix(3000))
    if r.bio.count < 60 { r.bio = "" }
    r.photo = raw["photo"]?.string ?? ""
    let year = gregorian.component(.year, from: now)
    func int(_ k: String, _ pattern: String, _ ok: ClosedRange<Int>) -> Int? { groups(pattern, clean(raw[k])).flatMap { Int($0[1]) }.flatMap { ok.contains($0) ? $0 : nil } }
    if let v = pick(clean(raw["ethnicity"]), [("middle", "MIDDLE_EASTERN"), ("mixed", "MIXED"), ("multi", "MIXED"), ("caucasian", "CAUCASIAN"), ("white", "CAUCASIAN"), ("latin", "LATIN"), ("hispanic", "LATIN"), ("black", "BLACK"), ("ebony", "BLACK"), ("indian", "INDIAN"), ("asian", "ASIAN")]) { r.facts["ethnicity"] = .string(v) }
    // «Brown/Blonde»: أكثر من لون = ما نعرف أيها الحالي
    let hair = clean(raw["hair"]); if !hair.contains("/"), !hair.contains(","), let v = pick(hair, [("auburn", "AUBURN"), ("blond", "BLONDE"), ("brun", "BRUNETTE"), ("brown", "BRUNETTE"), ("black", "BLACK"), ("red", "RED"), ("grey", "GREY"), ("gray", "GREY")]) { r.facts["hair_color"] = .string(v) }
    let eyes = clean(raw["eyes"]); if !eyes.contains("/"), let v = pick(eyes, [("hazel", "HAZEL"), ("blue", "BLUE"), ("brown", "BROWN"), ("green", "GREEN"), ("grey", "GREY"), ("gray", "GREY")]) { r.facts["eye_color"] = .string(v) }
    if let h = int("height", #"(\d{3})(?:\.\d+)?\s*cm"#, 135...205) { r.facts["height"] = .int(Int64(h)) }
    let cc = clean(raw["country"]).uppercased(); if matches(cc, #"^[A-Z]{2}$"#) { r.facts["country"] = .string(cc) } else if let c = isoCountry(clean(raw["country"])) { r.facts["country"] = .string(c) }
    if let g = groups(#"\b(\d{2})\s*([A-K]{1,3})\b"#, clean(raw["cup"])) ?? groups(#"^(\d{2})([A-K]{1,3})\b"#, clean(raw["measurements"])), let b = Int(g[1]), (26...50).contains(b) {
        r.facts["band_size"] = .int(Int64(b)); r.facts["cup_size"] = .string(g[2].uppercased())
    }
    if let g = groups(#"\d{2}[A-Z]{0,3}\s*[-–/]\s*(\d{2})\s*[-–/]\s*(\d{2})"#, clean(raw["measurements"])), let w = Int(g[1]), let h = Int(g[2]), (17...50).contains(w), (25...60).contains(h) {   // بالبوصة مثل StashDB
        r.facts["waist_size"] = .int(Int64(w)); r.facts["hip_size"] = .int(Int64(h))
    }
    if let v = pick(clean(raw["breast"]), [("fake", "FAKE"), ("enhanced", "FAKE"), ("augmented", "FAKE"), ("natural", "NATURAL"), ("real", "NATURAL")]) { r.facts["breast_type"] = .string(v) }
    // سنوات النشاط: النهاية لا تُؤخذ إلا إذا مضى عليها أكثر من سنتين (قائمة متأخرة في التحديث ما تعني إنها اعتزلت)
    let years = clean(raw["years"])
    if let g = groups(#"((?:19|20)\d{2})(?:\D+((?:19|20)\d{2}))?"#, years), let a = Int(g[1]), (1950...year).contains(a) {
        r.facts["career_start_year"] = .int(Int64(a))
        if let b = Int(g[2]), b >= a, b <= year - 3, !matches(years.lowercased(), "present|active") { r.facts["career_end_year"] = .int(Int64(b)) }
    }
    for k in ["tattoos", "piercings"] { let t = clean(raw[k]); if t.count > 2 { r.facts[k] = .array([.object(["location": .string(String(t.prefix(160)))])]) } }
    for t in (raw["titles"]?.array ?? []).prefix(600) {
        guard let o = t.object else { continue }
        let title = clean(o["t"]).replacingOccurrences(of: #"\s*\((?:19|20)\d{2}\)$"#, with: "", options: .regularExpression), y = clean(o["y"])
        guard title.count > 1, let yy = Int(y), (1950...year).contains(yy) else { continue }
        r.titles.append(["t": .string(title), "y": .string(y), "s": .string(clean(o["s"])), "src": .string(source.rawValue)])
    }
    return r
}

/// اسم دولة بالإنجليزي ⇒ رمزها.
public func isoCountry(_ name: String) -> String? {
    let n = name.lowercased().trimmingCharacters(in: .whitespaces)
    guard n.count > 2 else { return nil }
    if let x = ["united states of america": "US", "usa": "US", "england": "GB", "scotland": "GB", "wales": "GB", "great britain": "GB", "czech republic": "CZ", "russian federation": "RU"][n] { return x }
    return isoByName[n]
}
private let isoByName: [String: String] = {
    let en = Locale(identifier: "en_US")
    return Dictionary(Locale.Region.isoRegions.filter { $0.identifier.count == 2 }.compactMap { r in en.localizedString(forRegionCode: r.identifier).map { ($0.lowercased(), r.identifier) } }, uniquingKeysWith: { a, _ in a })
}()

// MARK: - هل هي نفسها؟

/// صارم: الخطأ يخلط ممثلتين. لازم ميلاد يطابق (كامل، أو السنة مع رابطها من StashDB)، والاسم من أسمائها.
public func enrichAccepts(_ p: Performer, _ r: EnrichRecord, now: Date = Date()) -> Bool {
    if p.isMinor { return false }
    let v = recordVerdict(p, name: r.name, aliases: r.aliases.joined(separator: ","), birth: r.birth, now: now)
    guard v.ok else { return false }
    let shared = !namesOf(p.name, p.aliases).isDisjoint(with: namesOf(r.name, r.aliases.joined(separator: ",")))
    let mine = fullDate(p.birth)
    if !mine.isEmpty, mine == r.birth { return shared || r.viaLink }
    if r.birth.isEmpty { return r.viaLink && shared }          // بلا ميلاد في الصفحة: الرابط الموثّق والاسم معًا
    return shared && r.viaLink                                  // سنة فقط عندنا، والسنة متوافقة (recordVerdict)
}

// MARK: - الدمج

/// القيمة لكل حقل ناقص: اللي عليها أكثر المصادر، والتعادل للأوثق. [have] = الموجود (ما يُمس).
public func enrichMerge(_ records: [EnrichRecord], have: JSONObject, off: Set<String> = []) -> (facts: JSONObject, src: [String: String]) {
    let l = records.sorted { EnrichSource.allCases.firstIndex(of: $0.source)! < EnrichSource.allCases.firstIndex(of: $1.source)! }
    var facts: JSONObject = [:], src: [String: String] = [:]
    func missing(_ k: String) -> Bool { guard let e = have[k], !e.isNull else { return true }; if let a = e.array { return a.isEmpty }; return e.text.trimmingCharacters(in: .whitespaces).isEmpty || e.string == "NA" }
    func near(_ a: JSONValue, _ b: JSONValue) -> Bool { if a == b { return true }; guard let x = a.number, let y = b.number else { return false }; return abs(x - y) <= 2 }
    // القياسات مجموعة وحدة: ما نخلط رقم من مصدر برقم من مصدر ثاني
    let sizes = ["band_size", "cup_size", "waist_size", "hip_size"]
    if sizes.allSatisfy(missing), !off.contains("cup_size"), let r = l.first(where: { $0.facts["cup_size"] != nil }) ?? l.first(where: { $0.facts["waist_size"] != nil }) {
        for k in sizes { if let v = r.facts[k] { facts[k] = v; src[k] = r.source.name } }
    }
    for k in Set(l.flatMap { $0.facts.keys }).subtracting(sizes).sorted() where missing(k) && !off.contains(k) {
        let c = l.compactMap { r in r.facts[k].map { (r, $0) } }
        guard let best = c.max(by: { a, b in c.filter { near($0.1, a.1) }.count < c.filter { near($0.1, b.1) }.count }) else { continue }
        let top = c.filter { near($0.1, best.1) }.count
        guard let win = c.first(where: { x in c.filter { near($0.1, x.1) }.count == top }) else { continue }
        facts[k] = win.1; src[k] = win.0.source.name
    }
    // نهاية المسيرة وحدها بلا بداية متوافقة ما تعني شي
    if let e = facts["career_end_year"]?.number, let s = (facts["career_start_year"] ?? have["career_start_year"])?.number, e < s { facts["career_end_year"] = nil; src["career_end_year"] = nil }
    return (facts, src)
}

/// أسماء جديدة تستاهل الإضافة: كلمتين وأكثر، ومو من أسمائها، وبلا اسم ممثلة ثانية في مكتبتك. حتى 12.
public func enrichAliases(_ p: Performer, _ records: [EnrichRecord], taken: Set<String>, removed: Set<String> = []) -> [String] {
    var have = namesOf(p.name, p.aliases), out: [String] = []
    for r in records { for a in [r.name] + r.aliases {
        let n = norm(a)
        guard n.split(separator: " ").count >= 2, !a.contains(","), !taken.contains(n), !removed.contains(n), have.insert(n).inserted else { continue }
        out.append(a)
        if out.count == 12 { return out }
    } }
    return out
}

/// أسماء كل الممثلات غيرها (لمنع إضافة اسم يخص وحدة ثانية).
public func enrichTaken(_ all: [Performer], except id: String) -> Set<String> { all.reduce(into: Set<String>()) { s, p in if p.id != id { s.formUnion(namesOf(p.name, p.aliases)) } } }

// MARK: - الروابط والأسماء والمواعيد

/// صفحاتها في المصادر من سجلها في StashDB (أدق من البحث بالاسم).
public func enrichLinks(_ stash: JSONObject?) -> [EnrichSource: String] {
    var out: [EnrichSource: String] = [:]
    for u in stash?["urls"]?.array ?? [] {
        guard let s = u["url"]?.string, let c = URLComponents(string: s), var h = c.host?.lowercased() else { continue }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        let path = c.path.lowercased()
        for e in EnrichSource.allCases where out[e] == nil && h == e.host {
            switch e {
            case .iafd: if path.hasPrefix("/person.rme") { out[e] = "https://www.iafd.com" + c.path + (c.percentEncodedQuery.map { "?" + $0 } ?? "") }
            case .freeones: if let slug = path.split(separator: "/").first, slug.count > 2, !slug.contains(".") { out[e] = "https://www.freeones.com/\(slug)/bio" }
            case .babepedia: if path.hasPrefix("/babe/") { out[e] = "https://www.babepedia.com" + c.percentEncodedPath }
            case .wikidata: if let g = groups(#"/(Q\d+)$"#, c.path) { out[e] = "https://www.wikidata.org/wiki/" + g[1].uppercased() }
            }
        }
    }
    return out
}

/// صفحة البحث (أو صفحتها المتوقعة) بالاسم.
public func enrichSearchURL(_ s: EnrichSource, _ name: String) -> String {
    var ok = CharacterSet.alphanumerics; ok.insert(charactersIn: "-._")
    let q = name.addingPercentEncoding(withAllowedCharacters: ok) ?? name
    switch s {
    case .iafd: return "https://www.iafd.com/results.asp?searchtype=comprehensive&searchstring=\(q)"
    case .freeones: return "https://www.freeones.com/?s=\(q)"
    case .babepedia: return "https://www.babepedia.com/babe/" + (name.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: ok) ?? name)
    case .wikidata: return "https://www.wikidata.org/w/api.php?action=wbsearchentities&format=json&language=en&limit=5&search=\(q)"
    }
}

/// من نتايج البحث: صفحة اسمها اسمها بالضبط (أو اسم بديل لها)، حتى صفحتين.
public func enrichPick(_ p: Performer, _ results: [JSONValue], source: EnrichSource) -> [String] {
    let names = namesOf(p.name, p.aliases)
    var seen: Set<String> = []
    return Array(results.compactMap { r -> String? in
        guard let u = r["u"]?.string, let h = URLComponents(string: u)?.host?.lowercased(), h == source.host || h.hasSuffix("." + source.host), names.contains(norm(r["n"]?.text ?? "")), seen.insert(u).inserted else { return nil }
        return u
    }.prefix(2))
}

public enum EnrichState: String, Sendable { case ok, none, other, fail, wall }

/// متى نعيد نفس المصدر: لقيناها ⇒ 60 يوم، ما لقيناها أو طلعت غيرها ⇒ 30، تعذّر ⇒ يوم، طلب تحقق ⇒ 3 أيام.
public func enrichDue(_ st: JSONValue?, now: Double) -> Bool {
    guard let at = st?["at"]?.number, let s = EnrichState(rawValue: st?["st"]?.string ?? "") else { return true }
    let days: Double = switch s { case .ok: 60; case .none, .other: 30; case .fail: 1; case .wall: 3 }
    return now - at > days * 86_400
}

// MARK: - Wikidata (واجهة رسمية مفتوحة)

public func wikidataRecord(_ entity: JSONValue, id: String, viaLink: Bool) -> EnrichRecord? {
    let c = entity["claims"]
    func values(_ p: String) -> [JSONValue] { (c?[p]?.array ?? []).filter { $0["rank"]?.string != "deprecated" }.compactMap { $0["mainsnak"]?["datavalue"]?["value"] } }
    func ids(_ p: String) -> [String] { values(p).compactMap { $0["id"]?.string } }
    // لازم مهنتها ممثلة أفلام كبار (Q488111)، عشان ما ناخذ شخص ثاني بنفس الاسم
    guard ids("P106").contains("Q488111") else { return nil }
    var raw: JSONObject = ["name": entity["labels"]?["en"]?["value"] ?? entity["labels"]?["mul"]?["value"] ?? .null]
    raw["aliases"] = .array((entity["aliases"]?["en"]?.array ?? []).compactMap { $0["value"] })
    if let b = values("P569").first, b["precision"]?.int == 11 { raw["birth"] = b["time"] }
    if let h = values("P2048").first, let a = h["amount"]?.text, let n = Double(a), let unit = h["unit"]?.string {
        let cm = unit.hasSuffix("Q174728") ? n : unit.hasSuffix("Q11573") ? n * 100 : 0
        if cm > 0 { raw["height"] = .string("\(Int(cm.rounded())) cm") }
    }
    let country = ["Q30": "US", "Q145": "GB", "Q16": "CA", "Q142": "FR", "Q183": "DE", "Q38": "IT", "Q29": "ES", "Q36": "PL", "Q213": "CZ", "Q28": "HU", "Q159": "RU", "Q212": "UA", "Q155": "BR", "Q408": "AU", "Q218": "RO", "Q214": "SK", "Q34": "SE", "Q55": "NL", "Q739": "CO", "Q717": "VE", "Q414": "AR", "Q96": "MX", "Q241": "CU", "Q211": "LV", "Q37": "LT", "Q191": "EE", "Q184": "BY", "Q224": "HR", "Q403": "RS", "Q41": "GR", "Q45": "PT", "Q40": "AT", "Q39": "CH", "Q31": "BE", "Q33": "FI", "Q35": "DK", "Q20": "NO", "Q219": "BG", "Q217": "MD"]
    let cs = ids("P27").compactMap { country[$0] }; if cs.count == 1 { raw["country"] = .string(cs[0]) }
    if let y = values("P2031").first?["time"]?.string { raw["years"] = .string(String(y.dropFirst().prefix(4))) }
    return enrichRecord(.wikidata, url: "https://www.wikidata.org/wiki/\(id)", viaLink: viaLink, raw: raw)
}

// MARK: - قراءة الصفحات (تعمل داخل متصفح مخفي في الجوال)

/// كل سكربت يعيد {s: "ok"|"none"|"list"|"wall"|"wait", …}. نقرأ ما تعرضه الصفحة فقط، ولا نضغط شيئًا فيها.
public enum EnrichScripts {
    static let head = """
    (function(){
    function T(e){return e?(e.textContent||'').replace(/\\s+/g,' ').trim():''}
    function Q(s,r){return Array.prototype.slice.call((r||document).querySelectorAll(s))}
    function wall(){return /just a moment|attention required|access denied|verify you are human|are you a robot|security check/i.test(document.title||'')||!!document.querySelector('#challenge-form,#challenge-running,iframe[src*="challenges.cloudflare"],iframe[src*="captcha"]')}
    function out(o){return JSON.stringify(o)}
    var done=document.readyState!=='loading';
    """
    static let tail = "if(wall())return out({s:'wall'});return out({s:done&&document.readyState==='complete'?'none':'wait'});})()"

    public static func page(_ s: EnrichSource) -> String {
        let body: String
        switch s {
        case .iafd: body = """
            var hs=Q('p.bioheading');
            if(hs.length>2&&document.querySelector('h1')){
              var m={};hs.forEach(function(h){var n=h.nextElementSibling;if(n)m[T(h).toLowerCase()]=n});
              var g=function(){for(var i=0;i<arguments.length;i++)if(m[arguments[i]])return T(m[arguments[i]]);return ''};
              var ak=m['performer aka']||m['aka'];
              var al=ak?(ak.innerText||ak.textContent||'').split(/\\n+/).map(function(x){return x.trim()}).filter(Boolean):[];
              var ti=Q('#perftab table tr, table#personal tr, table tr').map(function(r){var a=r.querySelector('a[href*="title.rme"]');if(!a)return null;
                var c=Q('td',r),y='',st='';for(var i=0;i<c.length;i++){if(!y&&/^(19|20)\\d\\d$/.test(T(c[i]))){y=T(c[i]);st=c[i+1]?T(c[i+1]):''}}
                return {t:T(a),y:y,s:st}}).filter(Boolean);
              var im=document.querySelector('#headshot img');
              return out({s:'ok',name:T(document.querySelector('h1')),aliases:al,birth:g('birthday','date of birth'),ethnicity:g('ethnicity'),height:g('height'),
                measurements:g('measurements'),hair:g('hair color','hair colors'),eyes:g('eye color'),years:g('years active','years active as performer'),
                tattoos:g('tattoos'),piercings:g('piercings'),photo:im?im.src:'',titles:ti,url:location.href});
            }
            var rs=Q('#tblFem a[href*="person.rme"]').map(function(a){return {n:T(a),u:a.href}}).filter(function(x){return x.n});
            if(rs.length)return out({s:'list',list:rs.slice(0,60)});
            """
        case .freeones: body = """
            var fs=Q('[data-field-key][data-field-value]');
            if(fs.length>3){
              var m={};fs.forEach(function(f){var v=f.getAttribute('data-field-value');if(v&&v!=='N/A')m[f.getAttribute('data-field-key')]=v});
              var inch=function(v){var c=/^(\\d+)\\s*cm$/.exec((v||'').trim());return c?String(Math.round(c[1]/2.54)):(v||'').trim()};
              var br=(m['bra']||'').trim(),w=inch(m['measurements.waist']),h=inch(m['measurements.hip']);
              return out({s:'ok',name:m['name']||T(document.querySelector('h1')).replace(/ bio$/i,''),aliases:(m['aliases']||'').split(/[,|]/),birth:m['dateOfBirth']||'',country:m['country']||'',
                ethnicity:m['ethnicity']||'',hair:m['hairColor']||'',eyes:m['eyeColor']||'',height:/cm/.test(m['height']||'')?m['height']:(m['height']?m['height']+' cm':''),
                cup:br,measurements:w&&h?(br.replace(/\\D.*$/,'')||'34')+'-'+w+'-'+h:'',breast:m['boobs']||'',years:(m['careerStart']||'')+(m['careerStatus']==='active'?' present':''),
                tattoos:m['tattooLocations']||'',piercings:m['piercingLocations']||'',url:location.href});
            }
            var rs=Q('[data-type="performer"] a[href]').map(function(a){var i=a.querySelector('img');return {n:(i&&i.alt)||T(a),u:a.href.replace(/[?#].*$/,'').replace(/\\/(feed|bio)?\\/?$/,'')+'/bio'}}).filter(function(x){return x.n});
            if(rs.length)return out({s:'list',list:rs.slice(0,60)});
            """
        case .babepedia: body = """
            var nm=document.querySelector('#babename');
            if(nm){
              var m={},fl='';Q('span').forEach(function(l){var k=T(l).replace(/:$/,'').toLowerCase(),n=l.nextElementSibling;if(n&&k&&k.length<30&&n.tagName==='SPAN'&&!(k in m)){m[k]=T(n);
                if(k==='nationality'){var f=n.querySelector('[class*="fi-"]');if(f)fl=(/fi-([a-z]{2})/.exec(f.className)||[])[1]||''}}});
              var ak=document.querySelector('#aka'),im=document.querySelector('#profbox2 a.img, #profimg a'),i2=document.querySelector('#profimg img');
              return out({s:'ok',name:T(nm),aliases:ak?T(ak).split(/ - | \\/ |, /):[],birth:(m['born']||'').replace(/^[A-Za-z]+day /,''),country:fl,ethnicity:m['ethnicity']||'',hair:m['hair color']||'',eyes:m['eye color']||'',
                height:m['height']||'',measurements:m['measurements']||'',cup:m['bra/cup size']||'',breast:m['boobs']||'',years:m['years active']||'',tattoos:m['tattoos']||'',piercings:m['piercings']||'',
                bio:T(document.querySelector('#biotext')),photo:im&&/\\.(jpe?g|png|webp)/i.test(im.href)?im.href:(i2?i2.src:''),url:location.href});
            }
            """
        case .wikidata: body = ""
        }
        return head + body + tail
    }
}
