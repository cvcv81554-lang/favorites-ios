import XCTest
@testable import FavCore

/// «مقاطع الحسابات»: استخراج الحسابات، تحليل ردود X وانستقرام (بأشكالها الحقيقية، بأسماء مخترعة)، الصلاحية، والدمج، وطابور الفحص.
final class SocialTests: XCTestCase {

    // رد UserMedia من X: وحدة شبكة صور (moduleItems) + إدخال عادي، بالصيغتين القديمة (legacy.screen_name) والجديدة (core.screen_name).
    let xJSON = """
    {"data":{"user":{"result":{"timeline":{"timeline":{"instructions":[
      {"type":"TimelineAddToModule","moduleItems":[
        {"entryId":"profile-grid-0-tweet-111","item":{"itemContent":{"tweet_results":{"result":{"__typename":"Tweet","rest_id":"111",
          "core":{"user_results":{"result":{"core":{"screen_name":"JaneDoeXX"},"legacy":{},"relationship_perspectives":{"following":true}}}},
          "views":{"count":"5000"},"legacy":{"created_at":"Wed Dec 02 18:34:00 +0000 2026","full_text":"New video out now https://t.co/abc","id_str":"111","favorite_count":250,
            "extended_entities":{"media":[{"type":"video","id_str":"9111","media_url_https":"https://pbs.twimg.com/thumb/111.jpg","original_info":{"width":720,"height":1280},
              "video_info":{"duration_millis":15500,"variants":[
                {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/111/pl.m3u8"},
                {"bitrate":632000,"content_type":"video/mp4","url":"https://video.twimg.com/111/320x568/a.mp4"},
                {"bitrate":2176000,"content_type":"video/mp4","url":"https://video.twimg.com/111/720x1280/b.mp4"}]}}]}}}}}}},
        {"entryId":"profile-grid-0-tweet-222","item":{"itemContent":{"tweet_results":{"result":{"__typename":"TweetWithVisibilityResults","tweet":{"rest_id":"222",
          "core":{"user_results":{"result":{"legacy":{"screen_name":"janedoexx"}}}},
          "legacy":{"created_at":"Tue Dec 01 10:00:00 +0000 2026","full_text":"photo + gif","id_str":"222",
            "extended_entities":{"media":[{"type":"photo","media_url_https":"https://pbs.twimg.com/p.jpg"},
              {"type":"animated_gif","video_info":{"variants":[{"bitrate":0,"content_type":"video/mp4","url":"https://video.twimg.com/g.mp4"}]}}]}}}}}}}}
      ]},
      {"type":"TimelineAddEntries","entries":[
        {"entryId":"promoted-tweet-444","content":{"itemContent":{"promotedMetadata":{"advertiser_results":{}},"tweet_results":{"result":{"rest_id":"444",
          "core":{"user_results":{"result":{"legacy":{"screen_name":"AdBrand"}}}},
          "legacy":{"created_at":"Mon Nov 30 11:00:00 +0000 2026","full_text":"buy","id_str":"444",
            "extended_entities":{"media":[{"type":"video","video_info":{"variants":[{"bitrate":1,"content_type":"video/mp4","url":"https://video.twimg.com/444.mp4"}]}}]}}}}}}},
        {"entryId":"tweet-555","content":{"itemContent":{"tweet_results":{"result":{"rest_id":"555",
          "core":{"user_results":{"result":{"legacy":{"screen_name":"Reposter"}}}},
          "legacy":{"created_at":"Mon Nov 30 12:00:00 +0000 2026","full_text":"RT","id_str":"555","retweeted_status_result":{},
            "extended_entities":{"media":[{"type":"video","video_info":{"variants":[{"bitrate":1,"content_type":"video/mp4","url":"https://video.twimg.com/111/720x1280/b.mp4"}]}}]}}}}}}},
        {"entryId":"tweet-333","content":{"itemContent":{"tweet_results":{"result":{"rest_id":"333",
          "core":{"user_results":{"result":{"legacy":{"screen_name":"SomeoneElse"}}}},
          "legacy":{"created_at":"Mon Nov 30 10:00:00 +0000 2026","full_text":"not hers","id_str":"333",
            "extended_entities":{"media":[{"type":"video","id_str":"9333","video_info":{"variants":[{"bitrate":1,"content_type":"video/mp4","url":"https://video.twimg.com/333.mp4"}]}}]}}}}}}}
      ]}
    ]}}}}}}
    """

    // رد ريلز انستقرام (clips connection) + منشور لحساب آخر + صورة بلا فيديو.
    let igJSON = """
    {"data":{"xdt_api__v1__clips__user__connection_v2":{"edges":[
      {"node":{"media":{"code":"ABC123","pk":"9001","product_type":"clips","taken_at":1764700000,"video_duration":12.4,
        "user":{"username":"jane.doe","friendship_status":{"following":true}},"like_count":900,"play_count":30000,"caption":{"text":"  Behind the scenes  "},
        "image_versions2":{"candidates":[{"url":"https://scontent.cdninstagram.com/s.jpg","width":360,"height":640},{"url":"https://scontent.cdninstagram.com/l.jpg","width":1080,"height":1920}]},
        "video_versions":[{"url":"https://scontent.cdninstagram.com/v_low.mp4?oe=7FFFFFFF","width":480,"height":854},
                          {"url":"https://scontent.cdninstagram.com/v_hi.mp4?oe=7FFFFFFF","width":720,"height":1280}]}}},
      {"node":{"media":{"code":"OTHER1","product_type":"clips","taken_at":1764600000,"user":{"username":"another.one"},
        "video_versions":[{"url":"https://scontent.cdninstagram.com/o.mp4","width":720,"height":1280}]}}},
      {"node":{"media":{"code":"AD1","product_type":"clips","taken_at":1764650000,"ad_id":"777","user":{"username":"jane.doe"},
        "video_versions":[{"url":"https://scontent.cdninstagram.com/ad.mp4","width":720,"height":1280}]}}},
      {"node":{"media":{"code":"PHOTO1","taken_at":1764500000,"user":{"username":"jane.doe"},"caption":null,"video_versions":null}}}
    ]}}}
    """

    func testParseX() {
        let c = parseXMedia(Data(xJSON.utf8), handle: "JaneDoeXX")
        XCTAssertEqual(c.count, 1, "الصورة والـGIF وتغريدة الحساب الآخر تُستبعد")
        XCTAssertEqual(c[0].key, "soc:x:9111")
        XCTAssertEqual(c[0].video, "https://video.twimg.com/111/720x1280/b.mp4", "أعلى جودة MP4، لا m3u8")
        XCTAssertEqual(c[0].text, "New video out now", "رابط t.co يُحذف")
        XCTAssertEqual(c[0].link, "https://x.com/JaneDoeXX/status/111")
        XCTAssertEqual(c[0].day, "2026-12-02")
        XCTAssertEqual(c[0].dur, 15.5, accuracy: 0.01)
        XCTAssertEqual(c[0].h, 1280)
        XCTAssertEqual(c[0].poster, "https://pbs.twimg.com/thumb/111.jpg")
        XCTAssertEqual(c[0].likes, 250); XCTAssertEqual(c[0].views, 5000)
    }

    func testFeedsAllAccountsNoAds() {
        let x = parseXMedia(Data(xJSON.utf8), handle: nil)
        XCTAssertEqual(Set(x.map(\.key)), ["soc:x:9111", "soc:x:9333"], "الرئيسية: كل الحسابات، بلا إعلان مموّل ولا إعادة نشر")
        XCTAssertEqual(x.first { $0.key == "soc:x:9333" }?.handle, "SomeoneElse")
        XCTAssertEqual(x.first { $0.key == "soc:x:9333" }?.link, "https://x.com/SomeoneElse/status/333")
        let ig = parseIGMedia(Data(igJSON.utf8), handle: nil)
        XCTAssertEqual(Set(ig.map(\.key)), ["soc:ig:ABC123", "soc:ig:OTHER1"], "الإعلان يُستبعد")
        XCTAssertEqual(x.first { $0.key == "soc:x:9111" }?.following, true)
        XCTAssertNil(x.first { $0.key == "soc:x:9333" }?.following)
        XCTAssertEqual(ig.first { $0.key == "soc:ig:ABC123" }?.following, true)
        let all = x + ig
        XCTAssertEqual(Set(socialVisible(all, show: [.x, .ig], followingOnly: []).map(\.key)).count, 4)
        XCTAssertEqual(Set(socialVisible(all, show: [.x], followingOnly: []).map(\.key)), ["soc:x:9111", "soc:x:9333"], "X بس")
        XCTAssertEqual(Set(socialVisible(all, show: [.x, .ig], followingOnly: [.x]).map(\.key)), ["soc:x:9111", "soc:ig:ABC123", "soc:ig:OTHER1"], "X: المتابَعون بس، انستقرام: الكل")
        let reload = SocialClip(key: "soc:x:9111", platform: .x, handle: "JaneDoeXX", video: "https://video.twimg.com/n.mp4", ts: 1)
        XCTAssertEqual(mergeClips(x, [reload]).first { $0.key == "soc:x:9111" }?.following, true, "التحديث لا يمسح حالة المتابعة")
        XCTAssertEqual(SocialClip(x[0].json)?.following, x[0].following)
        let o = socialOrder([SocialClip(key: "1", platform: .x, handle: "a", video: "v1", ts: 30), SocialClip(key: "2", platform: .x, handle: "a", video: "v2", ts: 20),
                             SocialClip(key: "3", platform: .ig, handle: "b", video: "v3", ts: 10)])
        XCTAssertEqual(o.map(\.key), ["1", "3", "2"], "الأحدث أولًا بلا تتالي نفس الحساب")
    }

    func testParseIG() {
        let c = parseIGMedia(Data(igJSON.utf8), handle: "Jane.Doe")
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].key, "soc:ig:ABC123")
        XCTAssertTrue(c[0].video.contains("v_hi.mp4"))
        XCTAssertEqual(c[0].poster, "https://scontent.cdninstagram.com/l.jpg")
        XCTAssertEqual(c[0].text, "Behind the scenes")
        XCTAssertEqual(c[0].link, "https://www.instagram.com/reel/ABC123/")
        XCTAssertEqual(c[0].dur, 12.4, accuracy: 0.01)
        XCTAssertEqual(c[0].likes, 900); XCTAssertEqual(c[0].views, 30000)
    }

    func testPayloads() {
        let prefixed = "for (;;);" + igJSON
        XCTAssertEqual(socialClips([prefixed], platform: .ig, handle: "jane.doe").count, 1, "بادئة انستقرام تُزال")
        let streamed = "{\"a\":1}\n" + igJSON.replacingOccurrences(of: "\n", with: "")
        XCTAssertEqual(socialPayloads(streamed).count, 2, "رد متدفق سطرًا سطرًا")
        XCTAssertEqual(socialClips([xJSON, xJSON], platform: .x, handle: "JaneDoeXX").count, 1, "بلا تكرار")
    }

    func testGarbageIsEmpty() {
        XCTAssertTrue(parseXMedia(Data("<html>".utf8), handle: "a").isEmpty)
        XCTAssertTrue(parseIGMedia(Data("{}".utf8), handle: "a").isEmpty)
    }

    func testHandles() {
        XCTAssertEqual(socialHandle(fromURL: "https://twitter.com/JaneDoeXX")?.1, "JaneDoeXX")
        XCTAssertEqual(socialHandle(fromURL: "https://x.com/JaneDoeXX/")?.0, .x)
        XCTAssertEqual(socialHandle(fromURL: "https://www.instagram.com/jane.doe/")?.1, "jane.doe")
        XCTAssertEqual(socialHandle(fromURL: "https://m.instagram.com/jane.doe")?.0, .ig)
        XCTAssertNil(socialHandle(fromURL: "https://x.com/i/status/1"))
        XCTAssertNil(socialHandle(fromURL: "https://www.instagram.com/p/ABC/"))
        XCTAssertNil(socialHandle(fromURL: "https://onlyfans.com/jane"))

        let p = Performer(["birth": "1990-01-01", "id": "1", "name": "Jane Doe", "fav": true,
                           "accounts": [["p": "x", "v": "@JaneDoeXX"], ["p": "instagram", "v": "jane.doe"], ["p": "onlyfans", "v": "jane"]],
                           "links": [["n": "Twitter", "u": "https://twitter.com/janedoexx"], ["n": "Instagram", "u": "https://instagram.com/jane.doe2"]]])
        let h = socialHandles(p)
        XCTAssertEqual(h.map { "\($0.0.rawValue):\($0.1)" }, ["x:JaneDoeXX", "ig:jane.doe", "ig:jane.doe2"], "ما أضفته أولًا، والمكرر (بحالة أحرف مختلفة) يُحذف")
    }

    func testFromSourcesAndNameMatch() {
        let stash: JSONObject = ["urls": [["url": "https://twitter.com/JaneDoeXX", "site": ["name": "Twitter"]], ["url": "https://onlyfans.com/jane", "site": ["name": "OnlyFans"]]]]
        let tpdb: JSONObject = ["extras": ["links": ["Instagram": "http://instagram.com/jane.doe", "Twitter": "twitter.com/janedoexx"]], "bio": "Follow me on twitter.com and more"]
        XCTAssertEqual(socialFromSources(stash: stash, tpdb: tpdb).map { "\($0.0.rawValue):\($0.1)" }, ["x:JaneDoeXX", "ig:jane.doe"], "http وبلا بادئة مقبولة، والمكرر يُحذف")
        let p = Performer(["id": "1", "name": "Jane Doe", "birth": "1995-03-04", "social": [["p": "ig", "h": "jane.doe"]]])
        XCTAssertEqual(socialHandles(p).map(\.1), ["jane.doe"])
        let a = Candidate(source: "stash", id: "a", name: "Jane Doe", birth: "1995-03-04")
        let b = Candidate(source: "stash", id: "b", name: "Jane Doe", birth: "1990-01-01")
        let c = Candidate(source: "stash", id: "c", name: "Janet Doel")
        XCTAssertEqual(pickByName(p, [a, b, c])?.id, "a", "الميلاد يحسم بين المتشابهين")
        XCTAssertNil(pickByName(p, [b, c]), "ميلاد متعارض ⇒ لا مطابقة")
        let q = Performer(["birth": "1990-01-01", "id": "2", "name": "Jane Doe"])
        XCTAssertNil(pickByName(q, [a, b]), "اسمان متطابقان بلا ميلاد للتمييز ⇒ لا تخمين")
    }

    func testExpiryAndMerge() {
        let now = 1_764_700_000.0
        XCTAssertEqual(clipExpiry("https://a/v.mp4?x=1&oe=6930A000"), Double(0x6930A000))
        XCTAssertNil(clipExpiry("https://video.twimg.com/a.mp4"))
        let old = SocialClip(key: "soc:ig:A", platform: .ig, handle: "h", video: "https://a/v.mp4?oe=\(String(Int(now) + 600, radix: 16))", ts: 10)
        let fresh = SocialClip(key: "soc:ig:A", platform: .ig, handle: "h", video: "https://a/v.mp4?oe=\(String(Int(now) + 86400, radix: 16))", ts: 10)
        let x1 = SocialClip(key: "soc:x:1", platform: .x, handle: "h", video: "https://video.twimg.com/1.mp4", ts: 30)
        let x2 = SocialClip(key: "soc:x:2", platform: .x, handle: "h", video: "https://video.twimg.com/2.mp4", ts: 20)
        XCTAssertFalse(clipAlive(old, now: now), "ينتهي بعد أقل من ساعة")
        XCTAssertEqual(mergeClips([old, x2], [], now: now).map(\.key), ["soc:x:2"], "المنتهي يُحذف")
        XCTAssertEqual(mergeClips([old, x2], [fresh, x1], now: now).map(\.key), ["soc:x:1", "soc:x:2", "soc:ig:A"], "الجديد يجدد الرابط، والأحدث أولًا")
        XCTAssertEqual(mergeClips([x1, x2], [], keep: 1, now: now).count, 1)
        XCTAssertEqual(SocialClip(x1.json), x1, "حفظ واسترجاع بلا فقد")
    }

    func testQueue() {
        let now = 1_000_000.0
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "A", "fav": true, "rating": 3, "accounts": [["p": "x", "v": "aaa"]]])
        let b = Performer(["birth": "1990-01-01", "id": "b", "name": "B", "fav": true, "rating": 5, "accounts": [["p": "x", "v": "bbb"], ["p": "instagram", "v": "bbb.ig"]]])
        let c = Performer(["birth": "1990-01-01", "id": "c", "name": "C", "fav": false, "accounts": [["p": "x", "v": "ccc"]]])
        let minor = Performer(["id": "m", "name": "M", "fav": true, "birth": "2015-01-01", "accounts": [["p": "x", "v": "mmm"]]])
        let q = socialQueue([a, b, c, minor], checked: ["x:aaa": now - 7 * 3600, "x:bbb": now - 3600], platforms: [.x, .ig], now: now)
        XCTAssertEqual(q.map(\.stateKey), ["ig:bbb.ig", "x:ccc", "x:aaa"], "كل المكتبة عدا القاصر؛ المفحوص قبل ساعة ينتظر؛ لم يُفحص قط أولًا والمفضلة قبل غيرها")
        XCTAssertEqual(socialQueue([a, b], checked: [:], platforms: [.x], now: now).map(\.handle), ["bbb", "aaa"], "الأعلى تقييمًا أولًا")
        XCTAssertEqual(socialQueue([a, b], checked: [:], platforms: [.x], now: now, limit: 1).count, 1)
    }

    // MARK: الترتيب

    func clip(_ k: String, _ h: String, ts: Double, fo: Bool? = nil, likes: Int = 0) -> SocialClip {
        var c = SocialClip(key: k, platform: .x, handle: h, video: "https://video.twimg.com/\(k).mp4", ts: ts); c.following = fo; c.likes = likes; return c
    }

    func testRankUnseenFirstAndFatigue() {
        let now = 2_000_000_000.0
        let a = SocialCandidate(clip: clip("a", "u1", ts: now - 3600), whoId: "soc:x:u1")
        let b = SocialCandidate(clip: clip("b", "u2", ts: now - 7200), whoId: "soc:x:u2")
        let c = SocialCandidate(clip: clip("c", "u3", ts: now - 86400 * 3), whoId: "soc:x:u3")
        var sig = ReelSignals()
        sig.clips["a"] = ["n": 1, "w": 1, "v": now - 600]          // شاهدته قبل 10 دقائق
        let r = rankSocial([a, b, c], sig: sig, now: now)
        XCTAssertEqual(r.map(\.cand.clip.key), ["b", "c", "a"], "ما لم تره أولًا، والمشاهد للتو آخرًا")
        XCTAssertTrue(r.last!.seen)
        sig.clips["c"] = ["h": 1]
        XCTAssertFalse(rankSocial([a, b, c], sig: sig, now: now).contains { $0.cand.clip.key == "c" }, "«غير مهتم» لا يعود")
        sig.aff["pf:soc:x:u2"] = -2
        XCTAssertFalse(rankSocial([a, b, c], sig: sig, now: now).contains { $0.cand.clip.key == "b" }, "حساب حظرته لا يظهر")
    }

    func testRankAffinityDiversityAndBalance() {
        let now = 2_000_000_000.0
        var cands: [SocialCandidate] = []
        for i in 0..<5 { cands.append(SocialCandidate(clip: clip("loved\(i)", "loved", ts: now - Double(i) * 60, fo: true), whoId: "soc:x:loved")) }
        for i in 0..<5 { cands.append(SocialCandidate(clip: clip("other\(i)", "other\(i)", ts: now - 3600 - Double(i) * 60, fo: false), whoId: "soc:x:other\(i)")) }
        var sig = ReelSignals(); sig.aff["pf:soc:x:loved"] = 1.5
        let r = rankSocial(cands, sig: sig, now: now, seed: 1, explore: 0)
        XCTAssertEqual(r.count, 10)
        XCTAssertEqual(r.first?.cand.whoId, "soc:x:loved", "الحساب الذي تحبه يتصدر")
        XCTAssertTrue(r.first!.why.contains("@loved"))
        for i in 1..<r.count { XCTAssertFalse(r[i].cand.whoId == "soc:x:loved" && r[i - 1].cand.whoId == "soc:x:loved", "لا يتتالى نفس الحساب") }
        let firstSix = r.prefix(6).map { $0.cand.clip.following == true }
        XCTAssertGreaterThanOrEqual(firstSix.filter { $0 }.count, 2); XCTAssertGreaterThanOrEqual(firstSix.filter { !$0 }.count, 2)
        XCTAssertEqual(rankSocial(cands, sig: sig, now: now, seed: 7).map(\.cand.clip.key), rankSocial(cands, sig: sig, now: now, seed: 7).map(\.cand.clip.key), "ثابت لنفس البذرة")
        XCTAssertEqual(Set(rankSocial(cands, sig: sig, now: now, seed: 7).map(\.cand.clip.key)).count, 10, "الاستكشاف لا يضيّع ولا يكرر")
    }

    // MARK: RedGIFs و Bluesky

    let rgJSON = """
    {"page":1,"pages":3,"total":120,"gifs":[
      {"id":"BrightHappyFox","createDate":1764700000,"duration":14.5,"hasAudio":true,"width":1080,"height":1920,"likes":3200,"views":91000,"type":1,
       "userName":"janedoe","tags":["Tag One","Tag Two"],
       "urls":{"sd":"https://media.redgifs.com/BrightHappyFox-mobile.mp4?expires=1764900000&signature=abc&for=x","hd":"https://media.redgifs.com/BrightHappyFox.mp4?expires=1764900000&signature=def&for=x",
               "poster":"https://media.redgifs.com/BrightHappyFox-poster.jpg","thumbnail":"https://media.redgifs.com/BrightHappyFox-mobile.jpg"}},
      {"id":"StillImage","createDate":1764600000,"type":2,"userName":"janedoe","urls":{"hd":"https://media.redgifs.com/StillImage.jpg"}},
      {"id":"OtherOne","createDate":1764650000,"type":1,"userName":"someone","urls":{"hd":"https://media.redgifs.com/OtherOne.mp4"}}
    ],"users":[{"username":"janedoe","profileImageUrl":"https://userpic.redgifs.com/a/b/janedoe.png"}]}
    """

    // بشكل رد getAuthorFeed الحقيقي (مختصر): فيديو، فيديو مع اقتباس (recordWithMedia)، ومنشور بلا فيديو.
    let bskyJSON = """
    {"feed":[
      {"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/3n2opitysuc2j","cid":"bafyrei1",
        "author":{"did":"did:plc:abc","handle":"jane.bsky.social","displayName":"Jane","avatar":"https://cdn.bsky.app/img/avatar/plain/did:plc:abc/x","viewer":{"following":"at://did:plc:me/app.bsky.graph.follow/1"}},
        "record":{"$type":"app.bsky.feed.post","createdAt":"2026-11-19T18:33:36.814Z","text":"hello"},
        "embed":{"cid":"bafkvid1","playlist":"https://video.bsky.app/watch/did%3Aplc%3Aabc/bafkvid1/playlist.m3u8","thumbnail":"https://video.bsky.app/watch/did%3Aplc%3Aabc/bafkvid1/thumbnail.jpg",
                 "aspectRatio":{"height":1620,"width":1080},"$type":"app.bsky.embed.video#view"},"likeCount":1860}},
      {"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/3zzz","cid":"bafyrei2","author":{"handle":"jane.bsky.social"},
        "record":{"createdAt":"2026-11-18T10:00:00Z","text":"quote"},
        "embed":{"$type":"app.bsky.embed.recordWithMedia#view","media":{"$type":"app.bsky.embed.video#view","cid":"bafkvid2","playlist":"https://video.bsky.app/watch/x/bafkvid2/playlist.m3u8"}}}},
      {"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/3yyy","author":{"handle":"jane.bsky.social"},"record":{"text":"no video"}}}
    ]}
    """

    func testRedGifs() {
        let c = parseRedGifs(Data(rgJSON.utf8), handle: "JaneDoe")
        XCTAssertEqual(c.map(\.key), ["soc:rg:brighthappyfox"], "الصورة والحساب الآخر يُستبعدان")
        XCTAssertTrue(c[0].video.contains("BrightHappyFox.mp4"), "HD أولًا")
        XCTAssertEqual(c[0].avatar, "https://userpic.redgifs.com/a/b/janedoe.png")
        XCTAssertEqual(c[0].likes, 3200); XCTAssertEqual(c[0].views, 91000)
        XCTAssertEqual(c[0].text, "#Tag One #Tag Two")
        XCTAssertEqual(c[0].link, "https://www.redgifs.com/watch/brighthappyfox")
        XCTAssertEqual(clipExpiry(c[0].video), 1764900000)
        XCTAssertFalse(clipAlive(c[0], now: 1764900000 - 600), "رابط RedGIFs موقّع ينتهي")
        XCTAssertEqual(parseRedGifs(Data(rgJSON.utf8), handle: nil).count, 2, "الرائج: كل الحسابات")
    }

    func testBluesky() {
        let c = parseBluesky(Data(bskyJSON.utf8), handle: "jane.bsky.social")
        XCTAssertEqual(c.map(\.key), ["soc:bsky:bafkvid1", "soc:bsky:bafkvid2"])
        XCTAssertTrue(c[0].video.hasSuffix("playlist.m3u8"))
        XCTAssertEqual(c[0].link, "https://bsky.app/profile/jane.bsky.social/post/3n2opitysuc2j")
        XCTAssertEqual(c[0].following, true, "viewer.following ⇒ تتابعها")
        XCTAssertNil(c[1].following)
        XCTAssertEqual(c[0].likes, 1860); XCTAssertEqual(c[0].h, 1620)
        XCTAssertEqual(c[0].day, "2026-11-19"); XCTAssertEqual(c[1].day, "2026-11-18")
        XCTAssertEqual(parseBluesky(Data(bskyJSON.utf8), handle: nil, following: true).allSatisfy { $0.following == true }, true)
        XCTAssertEqual(socialHandle(fromURL: "https://bsky.app/profile/jane.bsky.social")?.0, .bsky)
        XCTAssertEqual(socialHandle(fromURL: "https://www.redgifs.com/users/janedoe")?.1, "janedoe")
        XCTAssertNil(socialHandle(fromURL: "https://www.redgifs.com/watch/abc"))
        XCTAssertEqual(SocialPlatform.allCases.count, 4)
    }

    // MARK: المكرر، الكلمات المخفية، الجديد

    func testDedupeMuteStories() {
        func c(_ k: String, _ pl: SocialPlatform, _ h: String, dur: Double, likes: Int = 0, video: String? = nil) -> SocialClip {
            var x = SocialClip(key: k, platform: pl, handle: h, video: video ?? "https://v/\(k).mp4", text: "hello Beach day", ts: 100, dur: dur); x.likes = likes; return x
        }
        let a = SocialCandidate(clip: c("soc:x:1", .x, "jane", dur: 12, likes: 10), whoId: "p1", inLibrary: true)
        let b = SocialCandidate(clip: c("soc:rg:z", .rg, "janedoe", dur: 12.4, likes: 900), whoId: "p1", inLibrary: true)
        let d = SocialCandidate(clip: c("soc:bsky:q", .bsky, "jane.bsky", dur: 0, video: "https://v/p.m3u8"), whoId: "p1", inLibrary: true)
        let e = SocialCandidate(clip: c("soc:x:2", .x, "jane", dur: 30), whoId: "p1", inLibrary: true)
        let hashes: [String: UInt64] = ["soc:x:1": 0b1111_0000, "soc:rg:z": 0b1111_0001, "soc:bsky:q": 0b1111_0011, "soc:x:2": 0xFFFF_0000_FFFF]
        let kept = dedupeSocial([a, b, d, e], hashes: hashes).map(\.clip.key)
        XCTAssertEqual(Set(kept), ["soc:rg:z", "soc:x:2"], "نفس الفيديو على 3 منصات ⇒ واحد (MP4 الأكثر إعجابًا)، والمختلف يبقى")
        XCTAssertTrue(socialMuted(a.clip, words: ["beach"]))
        XCTAssertFalse(socialMuted(a.clip, words: ["  ", "forest"]))
        var sig = ReelSignals(); sig.clips["soc:x:2"] = ["n": 1]
        let other = SocialCandidate(clip: c("soc:x:9", .x, "other", dur: 5), whoId: "soc:x:other")
        let st = socialStories([a, b, e, other], sig: sig)
        XCTAssertEqual(st.map(\.whoId), ["p1", "soc:x:other"], "مكتبتك أولًا")
        XCTAssertEqual(st[0].unseen, 2, "المشاهد لا يُعد")
    }
}
