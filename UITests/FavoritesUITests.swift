import XCTest

/// جولة على المحاكي ببيانات تجريبية محايدة (‎-UITestDemo): لقطات شاشة لكل قسم + أزمنة فتح الملف والتمرير.
/// الأزمنة على المحاكي للمقارنة قبل/بعد فقط — ليست أرقام الجوال الحقيقي.
final class FavoritesUITests: XCTestCase {
    var app: XCUIApplication!
    var perf: [String] = []

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-UITestDemo"] + (name.contains("testPictureLook") ? ["-palette", "picture"] : []) + (name.contains("testEverySectionOpens") ? ["-UITestSections"] : [])
            + (name.contains("testListStaysPut") ? ["-UITestSections", "-UITestWaves", "-UITestOpen", "watch"] : [])
            + (name.contains("testLargeText") ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] : [])
        app.launch()
    }

    func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }
    func note(_ line: String) { perf.append(line) }
    func flushNotes() {
        let a = XCTAttachment(string: perf.joined(separator: "\n"))
        a.name = "perf"; a.lifetime = .keepAlways; add(a)
    }
    func ms(_ t0: Date) -> Int { Int(Date().timeIntervalSince(t0) * 1000) }

    func back() {
        let named = app.navigationBars.buttons["BackButton"].firstMatch
        let b = named.exists ? named : app.navigationBars.buttons.element(boundBy: 0)
        if b.exists && b.isHittable { b.tap() } else { app.swipeRight() }
    }

    func testHang() {
        let quiet = "recent,topRated,dreams,myTop,challenge,insight,toRate"
        let all: [(String, [String])] = [
            ("base", []),
            ("cont", ["-home_hidden", quiet + ",continueWatch"]),
            ("bare", ["-home_hidden", quiet + ",continueWatch,fresh,upcoming,missed,returned,memories,birthdays,suggestions,added,news,because,mixes,studioMonth"]),
            ("halfA", ["-home_hidden", quiet + ",continueWatch,fresh,upcoming,missed,returned,memories"]),
            ("halfB", ["-home_hidden", quiet + ",birthdays,suggestions,added,news,because,mixes,studioMonth"]),
            ("bar", ["-hangBar"]), ("day", ["-hangDay"]), ("still", ["-hangStill"]), ("spot", ["-hangSpot"]),
        ]
        for (n, extra) in all {
            for _ in 0..<2 {
                app.terminate()
                app.launchArguments = extra + ["-UITestDemo", "-hangName", n]
                app.launch()
                guard app.scrollViews["home.scroll"].waitForExistence(timeout: 120) else { note("\(n): no home"); continue }
                sleep(6)
                for _ in 0..<4 { let b = app.buttons["perf.auto"]; guard b.exists else { note("\(n): frozen"); break }; b.tap(); sleep(8) }
            }
        }
        flushNotes()
    }

    func testTour() {
        let t0 = Date()
        let home = app.scrollViews["home.scroll"]
        if !home.waitForExistence(timeout: 120) {
            // محاكي CI بطيء أحيانًا: إعادة تشغيل مرة واحدة قبل الحكم بالفشل
            note("home: not found on first launch, relaunching")
            app.terminate(); app.launch()
        }
        guard home.waitForExistence(timeout: 180) else { shot("00-no-home"); note("home: not found"); flushNotes(); return }
        note("launch_to_home_ms=\(ms(t0))")
        // الرفوف تنحسب في الخلفية: ننتظر الصفحة كاملة قبل اللقطة وقياس التمرير
        note("home_ready=\(app.staticTexts["اختيار اليوم"].waitForExistence(timeout: 30)) after_ms=\(ms(t0))")
        sleep(2)
        shot("01-home-top")
        // قياس من داخل التطبيق بلا لمس: سكون ثم تمرير (العيّنات في logs/sample-*)
        func probe(_ what: String, _ where_: String) {
            let b = app.buttons["perf.\(what)"]
            guard b.exists else { return }
            b.tap(); sleep(9)
            note("probe \(where_) \(what): " + (app.staticTexts["perf.label"].label.components(separatedBy: " | ").last { $0.contains("busy=") } ?? "-"))
        }
        probe("idle", "home"); probe("auto", "home")
        for _ in 0..<6 { home.swipeDown(velocity: .fast) }

        // التمرير في الرئيسية (+ تقطيع الإطارات من داخل التطبيق)
        if app.buttons["perf.reset"].exists { app.buttons["perf.reset"].tap() }
        var t = Date()
        for _ in 0..<5 { home.swipeUp(velocity: .fast) }
        note("home_scroll_5_swipes_ms=\(ms(t))")
        if app.buttons["perf.publish"].exists { app.buttons["perf.publish"].tap(); note("app_home_scroll: " + app.staticTexts["perf.label"].label) }
        shot("02-home-scrolled")
        for _ in 0..<6 { home.swipeDown(velocity: .fast) }

        // فتح ملف ممثلة (5 مرات)
        let cards = app.buttons.matching(identifier: "shelf.performer")
        var opens: [Int] = []
        for k in 0..<5 {
            var tries = 0
            // تحت شريط العنوان أو شريط التبويبات الضغطة تروح لزر ثاني (كانت تفتح «بحث» وتوقف الجولة)
            // الإطار قبل isHittable: هذا يفشل الاختبار لو العنصر خارج الشاشة (بطاقات الرف بعد الثالثة)
            func find() -> XCUIElement? {
                (0..<min(cards.count, 24)).map { cards.element(boundBy: $0) }.first { c in
                    guard c.exists else { return false }
                    let f = c.frame
                    return f.midY > 150 && f.midY < app.frame.height - 170 && f.minX >= 0 && f.maxX <= app.frame.width && c.isHittable
                }
            }
            var found = find()
            while found == nil && tries < 6 { home.swipeUp(velocity: .slow); tries += 1; found = find() }
            guard let card = found else { note("card \(k): not on screen"); continue }
            t = Date()
            card.tap()
            if app.scrollViews["performer.screen"].waitForExistence(timeout: 20) {
                opens.append(ms(t))
                if k == 0 {
                    sleep(2); shot("03-performer-top")
                    app.scrollViews["performer.screen"].swipeUp(); sleep(1); shot("04-performer-middle")
                    app.scrollViews["performer.screen"].swipeUp(); app.scrollViews["performer.screen"].swipeUp(); sleep(1); shot("05-performer-works")
                    let page = app.scrollViews["performer.screen"]
                    // نوقف أول ما تبان التبويبات: السحب لتحت من أول الصفحة يغلقها (حركة iOS مع انتقال التكبير)
                    let firstTab = app.buttons["performer.tab.1"]
                    for _ in 0..<6 where page.exists && !(firstTab.exists && firstTab.frame.minY > 120 && firstTab.isHittable) { page.swipeDown(velocity: .slow) }
                    sleep(1); shot("05a-performer-tabs")
                    for (i, n) in [(3, "photos"), (2, "career"), (0, "about"), (4, "accounts")] {
                        let tab = app.buttons["performer.tab.\(i)"]
                        if tab.exists && tab.frame.minY > 120 && tab.isHittable { tab.tap(); sleep(1); shot("05-tab-\(n)") } else { note("performer tab \(i) not reachable") }
                    }
                }
            } else { note("card \(k): performer screen did not appear") }
            back()
            _ = home.waitForExistence(timeout: 10)
            sleep(1)
        }
        note("open_profile_ms=\(opens.map(String.init).joined(separator: ","))")
        if app.staticTexts["perf.label"].exists { note("app_open: " + app.staticTexts["perf.label"].label) }
        if !opens.isEmpty { note("open_profile_avg_ms=\(opens.reduce(0, +) / opens.count)") }

        // اكتشف
        let tabs = app.tabBars.buttons
        if tabs["اكتشف"].exists {
            t = Date(); tabs["اكتشف"].tap()
            if app.scrollViews["discover.scroll"].waitForExistence(timeout: 20) { note("discover_open_ms=\(ms(t))") }
            sleep(2); shot("06-discover-top")
            app.scrollViews["discover.scroll"].swipeUp(); sleep(1); shot("07-discover-lanes")
        }
        // المكتبة / الأعمال / الاستديو / المزيد — زمن فتح كل تبويب (حتى يستجيب التطبيق)
        func openTab(_ name: String, _ shotName: String) {
            guard tabs[name].exists else { note("\(name): tab missing"); return }
            let t = Date(); tabs[name].tap()
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 15)
            note("tab_\(shotName)_ms=\(ms(t))")
            sleep(2); shot(shotName)
        }
        openTab("المكتبة", "08-library")
        if let list = [app.collectionViews.firstMatch, app.scrollViews.firstMatch].first(where: { $0.exists }) {
            if app.buttons["perf.reset"].exists { app.buttons["perf.reset"].tap() }
            let t = Date(); for _ in 0..<5 { list.swipeUp(velocity: .fast) }
            note("library_scroll_5_swipes_ms=\(ms(t))")
            if app.buttons["perf.publish"].exists { app.buttons["perf.publish"].tap(); note("app_library_scroll: " + app.staticTexts["perf.label"].label) }
        }
        probe("auto", "library")
        // «أقسام» في المكتبة ← الاستديو
        openTab("المكتبة", "08b-library-back")
        for _ in 0..<6 where !app.buttons["sections.open"].firstMatch.exists { app.swipeDown(velocity: .fast) }
        let entry = app.buttons["sections.open"].firstMatch
        if entry.waitForExistence(timeout: 5) {
            entry.tap(); sleep(2); shot("08c-library-sections")
            let gal = app.buttons["section.gallery"].firstMatch
            for _ in 0..<3 where !(gal.exists && gal.isHittable) { app.collectionViews.firstMatch.swipeUp() }
            let t = Date()
            if gal.exists && gal.isHittable {
                gal.tap()
                XCTAssertTrue(app.navigationBars["الاستديو"].waitForExistence(timeout: 20), "قسم من «أقسام» ما انفتح")
                note("gallery_open_ms=\(ms(t))"); sleep(2); shot("09b-studio"); back(); sleep(1)
            } else { XCTFail("section.gallery not reachable") }
        } else { XCTFail("sections button not found") }
        openTab("الأعمال", "09-works")
        probe("auto", "works")
        if app.buttons["works.stats"].exists { app.buttons["works.stats"].tap(); sleep(1); shot("09a-works-stats") }
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'الأحدث'")).firstMatch
        note("works_first_chip=\(chip.exists ? "\(chip.frame)" : "missing")")
        // صفحة العمل: أول صف تحت الفلاتر
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(3); shot("09d-work-top")
        if app.navigationBars.buttons.count > 0 { app.swipeUp(); sleep(1); shot("09e-work-middle"); app.swipeUp(); app.swipeUp(); sleep(1); shot("09f-work-end"); back(); sleep(1) }
        openTab("المزيد", "09c-more")
        probe("idle", "more"); probe("auto", "more")
        app.swipeUp(); sleep(1); shot("09d-more-middle")
        app.swipeUp(); app.swipeUp(); sleep(1); shot("09e-more-end")
        // الأخبار والمقاطع من الرئيسية
        if tabs["الرئيسية"].exists {
            tabs["الرئيسية"].tap()
            for _ in 0..<4 { home.swipeDown(velocity: .fast) }
            let news = app.buttons["الأخبار"].firstMatch
            var tries = 0
            while !(news.exists && news.isHittable) && tries < 3 { home.swipeUp(); tries += 1 }
            if news.exists && news.isHittable { news.tap(); _ = app.collectionViews["news.list"].waitForExistence(timeout: 10); sleep(2); shot("10-news"); back() }
            else { note("news: link not found") }
            sleep(1)
            // رحلة اكتشاف وملخص الشهر
            for _ in 0..<4 { home.swipeDown(velocity: .fast) }
            home.swipeUp(velocity: .slow); shot("02b-home-below")
            let journey = app.buttons["رحلة اكتشاف"].firstMatch
            // isHittable يفشل الاختبار لو العنصر خارج الشاشة (في صف أفقي) — نتحقق من الإطار بدلًا منه
            func onScreen(_ e: XCUIElement) -> Bool { e.exists && !e.frame.isEmpty && app.windows.firstMatch.frame.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) }
            if journey.waitForExistence(timeout: 5) && onScreen(journey) {
                journey.tap(); sleep(2)
                let first = app.collectionViews.cells.element(boundBy: 0)
                if first.waitForExistence(timeout: 5) { first.tap(); sleep(2); shot("12-journey-step1")
                    let opt = app.collectionViews.cells.element(boundBy: 3)
                    if opt.exists && opt.isHittable { opt.tap(); sleep(1); shot("13-journey-step2") }
                }
                back(); sleep(1)
            } else { note("journey: link not found") }
            let recap = app.buttons["ملخص الشهر"].firstMatch
            if recap.waitForExistence(timeout: 5) && onScreen(recap) { recap.tap(); sleep(2); shot("14-month-recap"); back(); sleep(1) }
            else { note("recap: link not found") }
            // البحث الشامل
            let search = app.buttons["home.search"].firstMatch
            if search.waitForExistence(timeout: 5) && search.isHittable {
                let t = Date(); search.tap()
                let field = app.searchFields.firstMatch
                if field.waitForExistence(timeout: 10) {
                    note("search_open_ms=\(ms(t))")
                    field.tap(); field.typeText("a")
                    let t2 = Date(); sleep(1); note("search_type_ms=\(ms(t2))")
                    sleep(1); shot("15-search")
                }
                back(); sleep(1)
            } else { note("search: button not found") }
            let reels = app.buttons["home.reels"].firstMatch
            if reels.waitForExistence(timeout: 5) && reels.isHittable { reels.tap(); sleep(4); shot("11-reels") }
        }
        flushNotes()
    }

    /// «من المواقع»: الأنواع، قائمة البطاقة ومعاينتها، كل المصادر، والإدارة.
    func watchSites() {
        app.swipeUp(); sleep(2); shot("21-watch-shelves"); app.swipeDown(); app.swipeDown()
        let tab = app.buttons["من المواقع"].firstMatch
        guard tab.waitForExistence(timeout: 10) else { return XCTFail("tab: sites") }
        for _ in 0..<4 where !tab.isHittable { app.buttons["ممثلاتي"].firstMatch.swipeLeft(); app.buttons["ممثلاتي"].firstMatch.swipeRight() }
        tab.tap(); sleep(4); shot("21-watch-sites")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'لقطة'")).firstMatch
        guard card.waitForExistence(timeout: 15) else { return XCTFail("sites: no card") }
        card.press(forDuration: 1.2); sleep(2); shot("21-watch-menu")
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'كل المصادر'")).firstMatch
        if all.exists { all.tap(); sleep(2); shot("21-watch-sources"); app.swipeDown(velocity: .fast) } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
        sleep(1)
        let kind = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'غير مؤكدة'")).firstMatch
        if kind.exists && kind.isHittable { kind.tap(); sleep(2); shot("21-watch-maybe") }
        sitesMore()
    }

    /// يسحب الصف الأفقي لين يبان العنصر. `isHittable` يفشّل الاختبار لو العنصر برا الشاشة، فنحكم بمكانه.
    private func reveal(_ e: XCUIElement) -> Bool {
        let w = app.windows.firstMatch.frame
        for _ in 0..<6 {
            let f = e.frame
            guard !f.isEmpty, f.midY > 0, f.midY < w.height else { return false }
            if f.minX >= 0 && f.maxX <= w.width { return true }
            let y = f.midY / w.height, from = f.minX < 0 ? 0.3 : 0.7, to = f.minX < 0 ? 0.8 : 0.2
            app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)))
            sleep(1)
        }
        return false
    }

    /// الوسوم، القنوات، «مثل هذا»، و«لمحات» (نتايج مخترعة بلا شبكة).
    private func sitesMore() {
        let full = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'كاملة'")).firstMatch
        if full.exists, reveal(full) { full.tap(); sleep(1) }
        let tags = app.buttons["الوسوم"].firstMatch
        if tags.waitForExistence(timeout: 5) {
            if reveal(tags) {
                tags.tap(); sleep(2)
                let t = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'رومانسي'")).firstMatch
                if t.exists { t.tap(); sleep(1) }
                shot("21-watch-tags"); app.buttons["تم"].firstMatch.tap(); sleep(2); shot("21-watch-tagged")
            }
        }
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'لقطة'")).firstMatch
        if card.waitForExistence(timeout: 5), reveal(card) {
            card.press(forDuration: 1.2); sleep(1)
            let like = app.buttons["مثل هذا"].firstMatch
            if like.exists { like.tap(); sleep(3); shot("21-watch-similar"); app.swipeDown(velocity: .fast); sleep(1) }
        }
        let look = app.buttons["لمحات"].firstMatch
        if look.exists, reveal(look) {
            look.tap(); sleep(6); shot("21-glimpse"); app.swipeUp(); sleep(4); shot("21-glimpse-next")
            app.buttons["إغلاق"].firstMatch.tap(); sleep(2)
        }
        let channels = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'القنوات'")).firstMatch
        if channels.exists, reveal(channels) { channels.tap(); sleep(3); shot("21-watch-channels"); app.buttons["تم"].firstMatch.tap(); sleep(1) }
    }

    /// ما بعد الشاشة الأولى للأقسام الجديدة.
    func additions(_ id: String) {
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        switch id {
        case "starmap":
            at(0.5, 0.45).tap(); sleep(1); shot("40-starmap-tap")
            app.pinch(withScale: 2, velocity: 2); sleep(2); shot("40-starmap-zoom")
            let list = app.buttons["قائمة"].firstMatch
            if list.exists { list.tap(); sleep(2); shot("40-starmap-list") } else { XCTFail("starmap list") }
        case "covers":
            app.buttons["افحص"].firstMatch.tap(); sleep(25); shot("40-covers-found")
            let poor = app.buttons["ضعيفة"].firstMatch
            if poor.exists { poor.tap(); sleep(3); shot("40-covers-weak") }
            let stop = app.buttons["وقّف"].firstMatch; if stop.exists { stop.tap() }
        case "looks":
            // تنحسب من كل الأعمال: على جهاز الفحص البطيء تاخذ وقت
            let look = app.collectionViews.cells.element(boundBy: 0)
            guard look.waitForExistence(timeout: 90) else { return XCTFail("looks: no list") }
            look.tap(); sleep(4); shot("40-looks-page")
            app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 0.8); sleep(2); shot("40-looks-later")
            back(); sleep(1)
        case "yearstory":
            let year = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'story.20'")).firstMatch
            guard year.waitForExistence(timeout: 10) else { return XCTFail("story: no year") }
            year.tap(); sleep(3); shot("40-story-1")
            for i in 2...8 where app.buttons["story.next"].exists || app.otherElements["story.next"].exists {
                at(0.2, 0.5).tap(); sleep(2); shot("40-story-\(i)")
                if i == 3 {
                    app.buttons["احفظ الصفحة كصورة"].firstMatch.tap(); sleep(3); shot("40-story-share")
                    app.buttons["إغلاق"].firstMatch.tap(); sleep(1)
                }
            }
            let x = app.buttons["إغلاق"].firstMatch; if x.exists { x.tap(); sleep(1) }
        default: break
        }
    }

    /// «يتغير مع الصورة»: الرئيسية وصفحة ممثلة وصفحة عمل بصبغة صورها.
    func testPictureLook() {
        guard app.scrollViews["home.scroll"].waitForExistence(timeout: 240) else { return XCTFail("home") }
        sleep(6); shot("40-picture-home")
        app.buttons["نجمة ثانية"].firstMatch.tap(); sleep(3); shot("40-picture-home-2")
        app.buttons["ملفها"].firstMatch.tap()
        if app.scrollViews["performer.screen"].waitForExistence(timeout: 20) { sleep(3); shot("40-picture-performer") } else { XCTFail("performer did not open") }
        back(); sleep(1)
        let latest = app.buttons["آخر عمل لها"].firstMatch
        _ = XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "exists == true AND isEnabled == true"), evaluatedWith: latest)], timeout: 40)
        latest.tap(); sleep(4); shot("40-picture-work")
        back(); sleep(1)
        app.tabBars.buttons["اكتشف"].tap(); sleep(3)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45)).tap(); sleep(3); shot("40-picture-candidate")
    }

    /// أكبر خط: الشاشات الأساسية ما تنقص ولا تتداخل.
    func testLargeText() {
        guard app.scrollViews["home.scroll"].waitForExistence(timeout: 240) else { return XCTFail("home") }
        let tabs = app.tabBars.buttons
        sleep(3)
        for (t, n) in [("الأعمال", "works"), ("اكتشف", "discover"), ("المكتبة", "library")] { tabs[t].tap(); sleep(3); shot("30-large-\(n)") }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.6)).tap()
        let page = app.scrollViews["performer.screen"]
        if page.waitForExistence(timeout: 20) { sleep(2); shot("30-large-performer"); page.swipeUp(); sleep(1); shot("30-large-performer-facts") } else { XCTFail("performer did not open") }
    }

    /// «من المواقع» ونتايج المواقع توصل متأخرة، ومواقع تشتغل لحالها بالنص: ينزل شوي، وبطاقته ما تتحرك ولا ترجعه الصفحة فوق.
    func testListStaysPut() {
        let tab = app.buttons["من المواقع"].firstMatch
        guard tab.waitForExistence(timeout: 240) else { return XCTFail("watch") }
        XCTAssertTrue(reveal(tab)); tab.tap()
        let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Light' OR label CONTAINS 'Blue Room' OR label CONTAINS 'Garden House' OR label CONTAINS 'Golden Hour'"))
        guard cards.firstMatch.waitForExistence(timeout: 90) else { shot("50-steady-none"); return XCTFail("no results") }
        shot("50-steady-start")
        let page = app.scrollViews["watch.scroll"]
        page.swipeUp(velocity: .slow); sleep(1); page.swipeUp(velocity: .slow); sleep(3)
        let h = app.frame.height
        func onScreen() -> [String: CGFloat] {
            var out: [String: CGFloat] = [:]
            for i in 0..<min(cards.count, 40) {
                let c = cards.element(boundBy: i)
                guard c.exists else { continue }
                let f = c.frame
                if f.minY > 230, f.maxY < h - 60 { out[c.label.components(separatedBy: "،").first ?? c.label] = f.minY }
            }
            return out
        }
        let before = onScreen()
        shot("50-steady-before")
        XCTAssertFalse(before.isEmpty, "no card to watch")
        for n in 1...3 {
            sleep(12)
            let now = onScreen()
            note("wave \(n): " + before.map { "\($0.key) \(Int($0.value))→\(now[$0.key].map { String(Int($0)) } ?? "gone")" }.sorted().joined(separator: " | "))
            for (k, y) in before { XCTAssertEqual(now[k] ?? -1, y, accuracy: 4, "\(k) moved after wave \(n)") }
        }
        shot("50-steady-after")
        let pill = app.buttons["list.fresh"].firstMatch
        note("pill=\(pill.exists)")
        if pill.exists { pill.tap(); sleep(3); shot("50-steady-resorted"); XCTAssertFalse(pill.exists) }
        flushNotes()
    }

    /// كل قسم في الفهرس ينفتح فعلًا (العدد والبيت الواحد يفحصهما SectionMapTests).
    func testEverySectionOpens() {
        let next = app.buttons["sections.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 240))
        var opened = 0
        for _ in 0..<120 {
            next.tap()
            if next.label.hasPrefix("done") { break }
            let shown = expectation(for: NSPredicate(format: "label ENDSWITH ':open'"), evaluatedWith: next)
            if XCTWaiter().wait(for: [shown], timeout: 25) == .completed {
                opened += 1; note(next.label)
                // لقطة لكل قسم: التصميم ينحكم بالعين
                let id = String(next.label.dropLast(5))
                do {
                    sleep(id == "watch" || id == "taste" ? 4 : 2); shot("20-\(id)")
                    if id == "watch" { _ = app.staticTexts["سهرة الليلة"].waitForExistence(timeout: 45); sleep(2); shot("21-watch-foryou"); watchSites() }
                    additions(id)
                    let stats = app.buttons["الإحصائيات والترتيبات"].firstMatch
                    if id == "rating", stats.exists { for _ in 0..<3 where !stats.isHittable { app.swipeUp() }; stats.tap(); sleep(4); shot("20-rating-stats") }
                }
            } else { XCTFail("ما انفتح: \(next.label)"); shot("section-\(opened)") }
        }
        XCTAssertEqual(next.label, "done:\(opened)")
        flushNotes()
    }
}
