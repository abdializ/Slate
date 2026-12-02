import AppKit
import WebKit

@main struct SearchTests {
    @MainActor static var checks = 0
    @MainActor static func check(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { fputs("FAIL: \(message)\n", stderr); exit(1) }
    }
    @MainActor static func pause(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
    @MainActor static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let suite = "slate.search.tests." + UUID().uuidString
        Store.settings = UserDefaults(suiteName: suite)!
        Store.directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            Store.settings.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: Store.directory)
        }
        for (input, expected) in [
            ("example.com", "https://example.com"), ("localhost:8090/foo", "http://localhost:8090/foo"),
            ("192.168.2.3", "http://192.168.2.3"), ("172.31.2.3", "http://172.31.2.3"),
            ("172.32.2.3", "https://172.32.2.3"), ("printer.local", "http://printer.local"),
            ("[::1]:4000", "http://[::1]:4000"), ("LOCALHOST:3000", "http://LOCALHOST:3000"),
            ("0.0.0.0:8000/x?q=y#z", "http://localhost:8000/x?q=y#z")
        ] { check(SlateSearchServices.resolve(input, committed: true, siteTemplate: nil)["url"] == expected, input) }
        for text in ["hello", "a@b.com", "v1.2.3", "-bad.com", "bad..com"] { check(Address.url(from: text) == nil, "not a host: " + text) }
        for scheme in ["javascript:alert(1)", "mailto:a@b.com", "custom://open", "vbscript:hi"] {
            check(SlateSearchServices.resolve(scheme, committed: true, siteTemplate: nil)["kind"] == "invalid", "refuse " + scheme)
        }
        for page in ["https://example.com/", "http://example.com/", "http://localhost:90/a?q=b#c", "https://example.com:99/a?q=x#y"] {
            let url = URL(string: page)!
            check(Address.url(from: Address.editable(url))?.absoluteString == url.absoluteString || Address.url(from: Address.editable(url))?.absoluteString.appending("/") == url.absoluteString, "editable roundtrip " + page)
        }
        let local = Store.file("a file.html")
        try! Data("hello".utf8).write(to: local)
        check(SlateSearchServices.resolve(local.path, committed: true, siteTemplate: nil)["url"] == local.absoluteString, "typed file spaces")
        check(SlateSearchServices.resolve(Store.directory.path, committed: true, siteTemplate: nil)["kind"] == "invalid", "no directory navigation")
        for engine in Engine.allCases where engine != .custom {
            check(Engine.accepts(engine.template(custom: "")), "engine template " + engine.title)
            check(Engine.url(for: "a+b / café &?", template: engine.template(custom: ""))!.absoluteString.contains("a%2Bb%20%2F%20caf%C3%A9%20%26%3F"), "engine encoding " + engine.title)
        }
        for bad in ["https://%s.example.com/search", "https://%s@example.com/", "javascript:%s", "https://a.com/%s?x=%s", "https://a.com/", "https://%s.example.com/SEARCHWORDSGOHERE"] { check(!Keyword.accepts(bad), "bad keyword template: " + bad) }
        check(Engine.url(for: "cats", template: "https://SEARCHWORDSGOHERE.example.com/search?q=%s")?.host == "SEARCHWORDSGOHERE.example.com", "literal marker cannot change host")
        let shortcut = Keyword(keyword: "yt", template: "https://www.youtube.com/results?search_query=%s")
        SlateSearchServices.keywords = [shortcut]
        check(SlateSearchServices.resolve("YT cats & dogs", committed: true, siteTemplate: nil)["url"] == "https://www.youtube.com/results?search_query=cats%20%26%20dogs", "keyword resolution")
        check(Keyword.problem(word: "yT", template: shortcut.template, among: [shortcut]) != nil, "duplicate keyword")
        Store.settings.set("duckduckgo", forKey: "search.engine")
        check(SlateSearchServices.resolve("two words", committed: true, siteTemplate: nil)["url"] == "https://duckduckgo.com/?q=two%20words", "selected engine")
        check(SlateSearchServices.resolve("two words", committed: true, siteTemplate: "https://reddit.com/search?q=%s")["url"] == "https://reddit.com/search?q=two%20words", "site overrides engine")
        for bad in ["https://a.com/x", "/tmp/key", "~/Documents/file", "../file", "find a@b.com", "mysecret123456", "123-456-789", "line\nbreak", String(repeating: "x", count: 81)] { check(!EngineSuggest.sendable(bad), "private input: " + bad) }
        for text in ["coffee", "best coffee near me", "café", "red pandas"] { check(EngineSuggest.sendable(text), "plain words: " + text) }
        let data = Data(#"["coffee",["coffee"," coffee beans ","COFFEE BEANS",5,"coffee shops"]]"#.utf8)
        check(EngineSuggest.parse(data, asked: "coffee") == ["coffee beans", "coffee shops"], "suggestion filtering")
        check(SiteSearch.match("yt")?.name == "YouTube", "site alias")
        check(SiteSearch.match("google m")?.name == "Google Maps", "multiword site")
        check(SiteSearch.match("red panda") == nil, "don't capture ordinary search")
        check(SiteSearch.match("g") == nil, "minimum site prefix")
        SiteSearch.profile = "first"
        SiteSearch.adopt(host: "example.com", template: "https://example.com/?q=%s")
        check(SiteSearch.learned.count == 1 && SiteSearch.learned[0].name == "example.com", "learned site named by host")
        SiteSearch.adopt(host: "bad.com", template: "https://evil.com/?q=%s")
        check(SiteSearch.learned.count == 1, "reject cross-site template")
        check(SlateSearchServices.shared.site(for: "example", profile: "first", privateTab: true) == nil, "private tabs don't reveal learned sites")
        SiteSearch.profile = "second"
        check(SiteSearch.learned.isEmpty, "learned sites isolated by profile")
        SiteSearch.profile = "first"
        SiteSearch.forget()
        check(SiteSearch.learned.isEmpty, "forget learned sites")
        let xml = Data(#"<OpenSearchDescription><ShortName>Not trusted</ShortName><Url type="text/html" template="https://example.com/search?q={searchTerms}&amp;lang={language?}"/></OpenSearchDescription>"#.utf8)
        check(OpenSearch.parse(xml)?.template == "https://example.com/search?q=%s&lang=", "OpenSearch optional parameters")
        check(OpenSearch.parse(Data(#"<a><Url type="text/html" method="POST" template="https://a.com/{searchTerms}"/></a>"#.utf8)) == nil, "OpenSearch GET only")
        if CommandLine.arguments.count > 1 {
            let base = CommandLine.arguments[1]
            Store.settings.set(base + "/suggest?q=%s", forKey: "suggest.testURL")
            let service = SlateSearchServices()
            var replies: [[String]] = []
            service.suggest("private words", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(0.2)
            check(replies.isEmpty, "suggestions off by default")
            Store.settings.set(true, forKey: "search.suggestions")
            service.suggest("private words", privateTab: true, siteActive: false) { replies.append($0) }
            service.suggest("/tmp/key", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(0.2)
            check(replies.isEmpty, "private/path suggestion gate")
            service.suggest("coff", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(0.03)
            service.suggest("coffee", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(0.5)
            check(replies == [["coffee beans"]], "debounce and latest reply")
            Store.settings.set(base + "/redirect?q=%s", forKey: "suggest.testURL")
            service.suggest("coffee", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(0.5)
            check(replies.count == 1, "redirect refused")
            Store.settings.set(base + "/slow?q=%s", forKey: "suggest.testURL")
            service.suggest("coffee", privateTab: false, siteActive: false) { replies.append($0) }
            await pause(1.2)
            check(replies.count == 1, "slow reply discarded")
            service.stop()
        }
        omniboxTests()
        await pageFindTests()
        print("PASS: \(checks) search checks")
    }
    @MainActor static func omniboxTests() {
        let profile = "omnibox-test"
        Store.settings.set(false, forKey: "search.commands")
        check(AddressCommand.matching("settings") == nil, "commands off by default")
        Store.settings.set(true, forKey: "search.commands")
        check(AddressCommand.matching(" Preferences ") == .settings, "whole command alias")
        check(AddressCommand.matching("settings for gmail") == nil && AddressCommand.matching("sett") == nil, "commands never capture prefixes or searches")
        for command in AddressCommand.allCases { for alias in command.aliases { check(AddressCommand.matching(alias) == command, "command alias " + alias) } }
        OmniboxHistory.record("https://alpha.com/", title: "Alpha home", profile: profile, privateTab: false)
        OmniboxHistory.record("https://secret.example/", title: "Private", profile: profile, privateTab: true)
        check(OmniboxHistory.all(profile).count == 1, "private visits never stored")
        check(OmniboxHistory.all("another-profile").isEmpty, "history isolated by profile")
        let bookmarks = [1,2,3].map { ["url": "https://kept\($0).com/", "title": "Alpha bookmark \($0)"] }
        let offers = SlateOmniboxServices.offers(for: "alpha", bookmarks: bookmarks, imported: [], profile: profile, privateTab: false)
        check(offers.count == 4 && offers[0]["kind"] == "bookmark" && offers[1]["kind"] == "bookmark" && offers[2]["url"] == "https://alpha.com/" && offers.last?["kind"] == "search", "bookmarks first, one history front door retained, search last")
        check(SlateOmniboxServices.completion(for: "alpha", offers: offers) == ".com", "history completion precedes bookmark completion")
        let duplicate = SlateOmniboxServices.offers(for: "alpha", bookmarks: [["url":"https://alpha.com", "title":"Alpha saved"]], imported: [], profile: profile, privateTab: false)
        check(duplicate.filter { $0["url"]?.hasPrefix("https://alpha.com") == true }.count == 1 && duplicate.first?["kind"] == "bookmark", "same place is one bookmarked row")
        let hidden = SlateOmniboxServices.offers(for: "alpha", bookmarks: [], imported: [], profile: profile, privateTab: true)
        check(!hidden.contains { $0["kind"] == "visited" }, "private suggestions never reveal history")
        let seed = SlateOmniboxServices.offers(for: "g", bookmarks: [], imported: [], profile: "empty", privateTab: false)
        check(SlateOmniboxServices.completion(for: "g", offers: seed) == nil, "one letter never autocompletes an unvisited seed")
        let oneLetter = SlateOmniboxServices.offers(for: "a", bookmarks: [], imported: [], profile: profile, privateTab: false)
        check(SlateOmniboxServices.completion(for: "a", offers: oneLetter) == "lpha.com", "one letter completes a visited front door")
        OmniboxHistory.record("https://history.com/", title: "History site", profile: profile, privateTab: false)
        let command = SlateOmniboxServices.offers(for: "history", bookmarks: [], imported: [], profile: profile, privateTab: false)
        check(command.first?["kind"] == "command" && SlateOmniboxServices.completion(for: "history", offers: command) == nil, "command on top suppresses a misleading address ending")
        check(SlateSearchServices.editable("https://name:password@example.com/path").contains("password") == false, "credentials absent from editable address")
        check(SlateOmniboxServices.nextSelection(-1, count: 3, step: 1) == 0 && SlateOmniboxServices.nextSelection(2, count: 3, step: 1) == -1 && SlateOmniboxServices.nextSelection(0, count: 3, step: -1) == -1 && SlateOmniboxServices.nextSelection(-1, count: 3, step: -1) == 2, "arrows walk off the list to no selection")
        OmniboxHistory.clear(profile)
        check(OmniboxHistory.all(profile).isEmpty && !FileManager.default.fileExists(atPath: OmniboxHistory.file(profile).path), "clear forgets history and cancels pending writes")
        Store.settings.set(false, forKey: "search.commands")
        advancedOmniboxTests()
    }
    @MainActor static func advancedOmniboxTests() {
        let profile = "omnibox-adv-test"
        defer { OmniboxHistory.clear(profile) }
        Store.settings.set("google", forKey: "search.engine")
        Store.settings.set("website", forKey: "search.preference")
        Store.settings.set(true, forKey: "search.commands")

        // 1. Extended URL heuristics, paste sanitization & classification, Ctrl+Enter wrap
        check(SlateSearchServices.resolve("myserver:8080", committed: true, siteTemplate: nil)["url"] == "http://myserver:8080", "single-label host:port")
        check(SlateSearchServices.resolve("intranet/", committed: true, siteTemplate: nil)["url"] == "http://intranet/", "single-label trailing slash")
        check(SlateSearchServices.resolve("app.test", committed: true, siteTemplate: nil)["url"] == "http://app.test", ".test local HTTP")
        check(SlateSearchServices.resolve("10:30", committed: true, siteTemplate: nil)["kind"] == "search", "time expression is search")
        check(SlateSearchServices.sanitizePaste("javascript:alert(1)") == "alert(1)", "strip javascript: on paste")
        check(SlateSearchServices.sanitizePaste("https://example.com/\npath/to/page") == "https://example.com/path/to/page", "join wrapped URL lines")
        check(SlateSearchServices.classifyPaste("https://github.com/openai")?["kind"] == "go", "classify URL paste as go")
        check(SlateSearchServices.classifyPaste("best espresso beans")?["kind"] == "search", "classify prose paste as search")
        check(SlateSearchServices.wrapDotCom("github") == "https://www.github.com/", "Ctrl+Enter wraps bare word")
        check(SlateSearchServices.wrapDotCom("github.com") == nil, "Ctrl+Enter ignores dotted host")

        // 2. Forced search `?query`
        let forced = SlateSearchServices.resolve("?example.com", committed: true, siteTemplate: nil)
        check(forced["kind"] == "search" && forced["url"]?.contains("example.com") == true, "leading ? forces search")
        let forcedSug = SlateOmniboxServices.suggestions(
            for: "?github.com", bookmarks: [], imported: [], openTabs: [],
            currentTabId: nil, currentUrl: nil, remote: ["github.com status"],
            scopeHost: nil, scopeName: nil, scopeTemplate: nil,
            profile: profile, privateTab: false, preventInline: false
        )
        let forcedItems = forcedSug["items"] as? [[String: String]] ?? []
        check(forcedItems.first?["kind"] == "search" && forcedItems.count == 2 && (forcedSug["completion"] as? String) == "", "?query returns search + remote, no inline")

        // 3. `!bang` shortcuts (leading, trailing, bare home)
        let bangLead = SlateSearchServices.resolve("!yt lo-fi beats", committed: true, siteTemplate: nil)
        check(bangLead["kind"] == "search" && bangLead["url"]?.contains("youtube.com/results") == true, "leading !yt bang")
        let bangTrail = SlateSearchServices.resolve("swift async !gh", committed: true, siteTemplate: nil)
        check(bangTrail["kind"] == "search" && bangTrail["url"]?.contains("github.com/search") == true, "trailing !gh bang")
        let bangHome = SlateSearchServices.resolve("!w", committed: true, siteTemplate: nil)
        check(bangHome["kind"] == "url" && bangHome["url"] == "https://en.wikipedia.org/", "bare !w goes to home")

        // 4. Inline calculator & unit converter
        check(OmniboxCalculator.calculate("2 + 3 * 4")?.display == "14", "operator precedence")
        check(OmniboxCalculator.calculate("15% of 240")?.display == "36", "percentage of")
        check(OmniboxCalculator.calculate("0.1 + 0.2")?.display == "0.3", "float noise rounding")
        check(OmniboxCalculator.calculate("5!")?.display == "120", "factorial")
        check(OmniboxCalculator.calculate("sqrt(144)")?.display == "12", "function call")
        check(OmniboxCalculator.calculate("100 c to f")?.display == "212 °F", "temperature conversion")
        check(OmniboxCalculator.calculate("10 km to mi")?.display.hasPrefix("6.2137") == true, "length conversion")
        check(OmniboxCalculator.calculate("2026-11-28") == nil, "date not evaluated")
        check(OmniboxCalculator.calculate("1.2.3") == nil, "version not evaluated")

        // 5. Quick Create
        let qcSug = SlateOmniboxServices.suggestions(
            for: "new doc", bookmarks: [], imported: [], openTabs: [],
            currentTabId: nil, currentUrl: nil, remote: [],
            scopeHost: nil, scopeName: nil, scopeTemplate: nil,
            profile: profile, privateTab: false, preventInline: false
        )
        let qcItems = qcSug["items"] as? [[String: String]] ?? []
        check(qcItems.first?["kind"] == "create" && qcItems.first?["url"] == "https://docs.new", "new doc surfaces docs.new as row 0")

        // 6. Visited-only inline completion, preventInline, multi-token match, open tabs & deleteHistory
        OmniboxHistory.record("https://github.com/openai/codex", title: "OpenAI Codex Repo", profile: profile, privateTab: false)
        let openTabs = [["id": "42", "title": "GitHub", "url": "https://github.com/"]]
        let visitedRes = SlateOmniboxServices.suggestions(
            for: "GIT", bookmarks: [], imported: [], openTabs: openTabs,
            currentTabId: "1", currentUrl: nil, remote: [],
            scopeHost: nil, scopeName: nil, scopeTemplate: nil,
            profile: profile, privateTab: false, preventInline: false
        )
        let visitedItems = visitedRes["items"] as? [[String: String]] ?? []
        check((visitedRes["completion"] as? String) == "hub.com", "visited host inline completion preserves typed case")
        check(visitedItems.first?["kind"] == "open" && visitedItems.first?["tabId"] == "42", "inline target upgrades to Switch to Tab when open")

        // Suppressed inline after backspace/paste switches row 0 to verbatim search
        let suppressed = SlateOmniboxServices.suggestions(
            for: "git", bookmarks: [], imported: [], openTabs: [],
            currentTabId: "1", currentUrl: nil, remote: [],
            scopeHost: nil, scopeName: nil, scopeTemplate: nil,
            profile: profile, privateTab: false, preventInline: true
        )
        let supItems = suppressed["items"] as? [[String: String]] ?? []
        check((suppressed["completion"] as? String) == "" && supItems.first?["kind"] == "search", "preventInline suppresses completion and defaults to verbatim search")

        // Multi-token match finds deep visited page
        let multi = SlateOmniboxServices.suggestions(
            for: "openai codex", bookmarks: [], imported: [], openTabs: [],
            currentTabId: "1", currentUrl: nil, remote: [],
            scopeHost: nil, scopeName: nil, scopeTemplate: nil,
            profile: profile, privateTab: false, preventInline: false
        )
        let multiItems = multi["items"] as? [[String: String]] ?? []
        check(multiItems.contains(where: { $0["url"] == "https://github.com/openai/codex" }), "multi-token query matches visited page")

        // Space-triggered exact scope
        let scope = SlateSearchServices.shared.exactSiteScope(for: "youtube.com", profile: profile, privateTab: false)
        check(scope?["name"] == "YouTube", "exactSiteScope matches youtube.com")

        // Delete history removes URL cleanly
        SlateOmniboxServices.deleteHistory("https://github.com/openai/codex", profile: profile)
        check(OmniboxHistory.all(profile).isEmpty, "deleteHistory removes specific visited entry")

        // Wrap-around selection walk
        check(SlateOmniboxServices.walkWrapping(2, count: 3, step: 1) == 0 && SlateOmniboxServices.walkWrapping(0, count: 3, step: -1) == 2, "wrap-around selection walk")

        // 7. slate://history URL & granular history deletion (individual, batch, time ranges, search extraction)
        check(SlateSearchServices.resolve("slate://history", committed: true, siteTemplate: nil)["url"] == "slate://history", "slate://history resolves")
        check(SlateSearchServices.resolve("about:history", committed: true, siteTemplate: nil)["url"] == "slate://history", "about:history maps to slate://history")
        check(SlateSearchServices.editable("slate://history") == "slate://history", "editable keeps slate://history")

        OmniboxHistory.clear(profile)
        let nowRef = Date.timeIntervalSinceReferenceDate
        OmniboxHistory.loaded[profile] = [
            OmniboxVisit(url: "https://www.google.com/search?q=swift+history", title: "swift history - Google Search", visits: 1, touched: nowRef - 1800), // 30m ago
            OmniboxVisit(url: "https://example.com/recent", title: "Recent Site", visits: 2, touched: nowRef - 5400), // 1.5h ago
            OmniboxVisit(url: "https://example.com/week", title: "Last Week Site", visits: 1, touched: nowRef - 86400 * 5), // 5d ago
            OmniboxVisit(url: "https://example.com/old", title: "Old Site", visits: 1, touched: nowRef - 86400 * 40), // 40d ago
        ]
        let detailed = SlateOmniboxServices.historyRecords(profile: profile)
        check(detailed.count == 4 && (detailed[0]["isSearch"] as? Bool) == true && (detailed[0]["searchQuery"] as? String) == "swift history", "search query extracted in history records")
        check(SlateOmniboxServices.deleteHistorySince(3600, profile: profile) == 1 && OmniboxHistory.all(profile).count == 3, "delete last 1 hour removes only 30m-old entry")
        check(SlateOmniboxServices.deleteHistorySince(86400 * 7, profile: profile) == 2 && OmniboxHistory.all(profile).count == 1, "delete last 7 days removes 1.5h and 5d entries, keeps 40d entry")
        check(SlateOmniboxServices.deleteHistoryBatch(["https://example.com/old"], profile: profile) == 1 && OmniboxHistory.all(profile).isEmpty, "batch delete removes selected entries")
        Store.settings.set(false, forKey: "search.commands")
    }
    @MainActor static func pageFindTests() async {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let host = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = web
        host.isReleasedWhenClosed = false
        web.loadHTMLString("""
        <html><body><p id="phrase">hello <b>world</b></p><p id="words">cat cats Cat café cafe\u{301}</p>
        <div hidden>hello world cat</div><script>var secret='hello world cat';</script>
        <input value="cat"><input type="password" value="cat"><textarea>cat</textarea>
        <iframe srcdoc="<p>frame cat</p>"></iframe><p id="dynamic">other</p></body></html>
        """, baseURL: URL(string: "https://fixture.example"))
        for _ in 0..<100 { await pause(0.05); if !web.isLoading, (try? await js(web, "document.readyState")) as? String == "complete" { break } }
        let finder = PageFind()
        var generation: UInt64 = 0
        func find(_ query: String, _ matchCase: Bool = false, _ whole: Bool = false, _ steps: Int = 0) async -> PageFind.Result {
            generation += 1
            return await finder.update(on: web, query: query, matchCase: matchCase, wholeWords: whole, steps: steps, generation: generation)
        }
        _ = try? await js(web, "document.originalHTML=document.body.innerHTML; let original=document.createRange(); original.selectNodeContents(document.getElementById('dynamic')); getSelection().removeAllRanges(); getSelection().addRange(original)")
        var result = await find("hello world")
        check(result.count == 1 && result.index == 1, "cross-inline phrase excludes hidden/script")
        check((try? await js(web, "document.body.innerHTML === document.originalHTML")) as? Bool == true, "Find leaves DOM text nodes intact")
        check((try? await js(web, "typeof window.__searchPageFindState_v2")) as? String == "undefined", "Find state isolated from page")
        generation += 1
        _ = await finder.clear(on: web, generation: generation)
        check((try? await js(web, "getSelection().toString()")) as? String == "other", "original selection restored")
        _ = try? await js(web, "getSelection().removeAllRanges(); window.RegExp=function(){throw Error('page world')}")
        result = await find("cat", false, true)
        check(result.count == 5, "whole words includes visible controls and same-origin frame, excludes passwords and page monkey patches")
        result = await find("cat", true, true)
        check(result.count == 4, "match case")
        result = await find("cafe")
        check(result.count == 2, "accent folding and decomposed Unicode")
        _ = try? await js(web, "document.getElementById('dynamic').textContent='new needle'")
        result = await find("new needle")
        check(result.count == 1, "mutation rebuild")
        result = await find("needle", false, false, 1)
        check(result.index == 1, "next wraps")
        _ = try? await js(web, "document.body.innerHTML='<p>'+('token '.repeat(1005))+'</p>'")
        result = await find("token")
        check(result.count == 1000 && result.more, "incremental count limit")
        result = await find("token", false, false, -1)
        check(result.count == 1005 && result.index == 1005, "previous traverses to last match")
        let stale = await finder.update(on: web, query: "wrong", matchCase: false, wholeWords: false, steps: 0, generation: 1)
        check(stale.stale, "stale generation refused")
        generation += 1
        _ = await finder.clear(on: web, generation: generation)
        check((try? await js(web, "getSelection().toString()")) as? String == "", "clear removes current highlight selection")
        host.close()
    }
    @MainActor static func js(_ web: WKWebView, _ source: String) async throws -> Any {
        try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(source) { value, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: value ?? NSNull()) }
            }
        }
    }
}
