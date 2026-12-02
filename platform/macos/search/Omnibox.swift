import AppKit

@MainActor enum AddressCommand: String, CaseIterable {
    case settings, newTab, newPrivateTab, newSpace, bookmarks, history, downloads, passwords, toggleSidebar
    case reload, clearHistory, splitView, muteTab, pinTab, closeTab, reopenTab, findInPage

    var title: String {
        switch self {
        case .settings: return "Settings"
        case .newTab: return "New Tab"
        case .newPrivateTab: return "New Private Tab"
        case .newSpace: return "New Space"
        case .bookmarks: return "Bookmarks"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .passwords: return "Passwords"
        case .toggleSidebar: return "Toggle Sidebar"
        case .reload: return "Reload Page"
        case .clearHistory: return "Clear Browsing History"
        case .splitView: return "Toggle Split View"
        case .muteTab: return "Mute / Unmute Tab"
        case .pinTab: return "Pin / Unpin Tab"
        case .closeTab: return "Close Tab"
        case .reopenTab: return "Reopen Closed Tab"
        case .findInPage: return "Find in Page"
        }
    }

    var hint: String {
        switch self {
        case .settings: return "⌘,"
        case .newTab: return "⌘T"
        case .newPrivateTab: return "⇧⌘N"
        case .newSpace: return ""
        case .bookmarks: return "⌥⌘B"
        case .history: return "⌘Y"
        case .downloads: return "⌥⌘L"
        case .passwords: return ""
        case .toggleSidebar: return "⌘S"
        case .reload: return "⌘R"
        case .clearHistory: return ""
        case .splitView: return ""
        case .muteTab: return ""
        case .pinTab: return ""
        case .closeTab: return "⌘W"
        case .reopenTab: return "⇧⌘T"
        case .findInPage: return "⌘F"
        }
    }

    var aliases: [String] {
        switch self {
        case .settings: return ["settings", "preferences"]
        case .newTab: return ["new tab"]
        case .newPrivateTab: return ["new private tab", "private tab", "incognito"]
        case .newSpace: return ["new space", "create space"]
        case .bookmarks: return ["bookmarks"]
        case .history: return ["history"]
        case .downloads: return ["downloads"]
        case .passwords: return ["passwords"]
        case .toggleSidebar: return ["toggle sidebar", "sidebar", "hide sidebar", "show sidebar"]
        case .reload: return ["reload", "refresh"]
        case .clearHistory: return ["clear history", "delete history", "clear browsing data"]
        case .splitView: return ["split view", "toggle split view"]
        case .muteTab: return ["mute tab", "unmute tab", "mute"]
        case .pinTab: return ["pin tab", "unpin tab"]
        case .closeTab: return ["close tab"]
        case .reopenTab: return ["reopen tab", "reopen closed tab"]
        case .findInPage: return ["find in page", "find"]
        }
    }

    /// Exact alias match (honors `search.commands` flag directly).
    static func matching(_ typed: String) -> AddressCommand? {
        guard Store.settings.bool(forKey: "search.commands") else { return nil }
        let word = typed.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.first { $0.aliases.contains(word) }
    }

    /// Prefix & multi-word fuzzy action matcher for the omnibox command list.
    static func fuzzyMatches(_ typed: String, limit: Int) -> [(command: AddressCommand, exact: Bool, score: Int)] {
        guard Store.settings.object(forKey: "search.commands") as? Bool ?? true else { return [] }
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard query.count >= 2 else { return [] }
        let queryTokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !queryTokens.isEmpty else { return [] }

        var results: [(command: AddressCommand, exact: Bool, score: Int)] = []
        for cmd in allCases {
            var bestScore = 0
            var isExact = false
            let candidates = [cmd.title.lowercased()] + cmd.aliases
            for candidate in candidates {
                if candidate == query {
                    bestScore = max(bestScore, 100)
                    isExact = true
                } else if candidate.hasPrefix(query) && query.count >= 3 {
                    bestScore = max(bestScore, 75)
                } else if queryTokens.count >= 2 {
                    let words = candidate.split(whereSeparator: \.isWhitespace).map(String.init)
                    var matchedAll = true
                    var tokenScore = 0
                    for qt in queryTokens {
                        if words.contains(where: { $0.hasPrefix(qt) }) {
                            tokenScore += 30
                        } else if candidate.contains(qt) && qt.count >= 3 {
                            tokenScore += 18
                        } else {
                            matchedAll = false
                            break
                        }
                    }
                    if matchedAll { bestScore = max(bestScore, tokenScore) }
                }
            }
            if isExact || bestScore >= 55 {
                results.append((cmd, isExact, bestScore))
            }
        }
        results.sort { a, b in
            if a.exact != b.exact { return a.exact }
            if a.score != b.score { return a.score > b.score }
            return a.command.title.count < b.command.title.count
        }
        return Array(results.prefix(limit))
    }
}

struct OmniboxVisit: Codable {
    var url: String
    var title: String
    var visits: Int
    var touched: TimeInterval
}

@MainActor enum OmniboxHistory {
    static var loaded: [String: [OmniboxVisit]] = [:]
    static var pending: [String: DispatchWorkItem] = [:]
    static func file(_ profile: String) -> URL { Store.file("omnibox-history-" + SlateSearchServices.profile(profile) + ".json") }

    static func all(_ profile: String) -> [OmniboxVisit] {
        if let value = loaded[profile] { return value }
        let values = (try? Data(contentsOf: file(profile))).flatMap { try? JSONDecoder().decode([OmniboxVisit].self, from: $0) } ?? []
        let valid = Array(values.filter { safeURL($0.url) != nil }.prefix(2000))
        loaded[profile] = valid
        return valid
    }

    static func visitedHosts(_ profile: String) -> Set<String> {
        var hosts: Set<String> = []
        for visit in all(profile) {
            if let host = URL(string: visit.url)?.host?.lowercased() {
                hosts.insert(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
            }
        }
        return hosts
    }

    static func safeURL(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""), parts.host?.isEmpty == false else { return nil }
        parts.user = nil; parts.password = nil
        return parts.url
    }

    private static func scheduleWrite(_ profile: String) {
        pending[profile]?.cancel()
        let snapshot = loaded[profile] ?? []
        let destination = file(profile)
        let task = DispatchWorkItem { if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: destination, options: .atomic) } }
        pending[profile] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
    }

    static func record(_ raw: String, title: String, profile: String, privateTab: Bool) {
        guard !privateTab, raw.count <= 8192, let url = safeURL(raw) else { return }
        var values = all(profile)
        let identity = OmniboxRules.identity(url)
        let old = values.first { URL(string: $0.url).map(OmniboxRules.identity) == identity }
        values.removeAll { URL(string: $0.url).map(OmniboxRules.identity) == identity }
        let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (old?.title ?? "") : title
        values.insert(OmniboxVisit(url: url.absoluteString, title: resolvedTitle, visits: min(1_000_000, (old?.visits ?? 0) + 1), touched: Date.timeIntervalSinceReferenceDate), at: 0)
        loaded[profile] = Array(values.prefix(2000))
        scheduleWrite(profile)
    }

    static func remove(_ raw: String, profile: String) {
        guard let url = safeURL(raw) else { return }
        let targetId = OmniboxRules.identity(url)
        var values = all(profile)
        let before = values.count
        values.removeAll { URL(string: $0.url).map(OmniboxRules.identity) == targetId }
        if values.count != before {
            loaded[profile] = values
            scheduleWrite(profile)
        }
    }

    static func removeBatch(_ urls: [String], profile: String) -> Int {
        let targets = Set(urls.compactMap { safeURL($0).map(OmniboxRules.identity) })
        guard !targets.isEmpty else { return 0 }
        var values = all(profile)
        let before = values.count
        values.removeAll { v in
            guard let u = URL(string: v.url) else { return false }
            return targets.contains(OmniboxRules.identity(u))
        }
        let removed = before - values.count
        if removed > 0 {
            loaded[profile] = values
            scheduleWrite(profile)
        }
        return removed
    }

    static func removeSince(_ secondsAgo: TimeInterval, profile: String) -> Int {
        guard secondsAgo > 0 else { return 0 }
        let cutoff = Date.timeIntervalSinceReferenceDate - secondsAgo
        var values = all(profile)
        let before = values.count
        values.removeAll { $0.touched >= cutoff }
        let removed = before - values.count
        if removed > 0 {
            loaded[profile] = values
            scheduleWrite(profile)
        }
        return removed
    }

    static func extractSearchQuery(from url: URL) -> String? {
        guard let hostRaw = url.host?.lowercased() else { return nil }
        let host = hostRaw.hasPrefix("www.") ? String(hostRaw.dropFirst(4)) : hostRaw
        let path = url.path.lowercased()
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func param(_ names: [String]) -> String? {
            for name in names {
                if let val = items.first(where: { $0.name.lowercased() == name })?.value {
                    let clean = val.replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { return clean }
                }
            }
            return nil
        }
        if (host.hasPrefix("google.") || host == "bing.com" || host == "search.brave.com" ||
            host == "kagi.com" || host == "ecosia.org" || host == "perplexity.ai" ||
            host == "github.com" || host == "reddit.com" || host == "stackoverflow.com" ||
            host == "developer.mozilla.org" || host == "npmjs.com" || host == "hn.algolia.com" ||
            host == "imdb.com") && (path.contains("search") || path.contains("find") || host == "hn.algolia.com") {
            return param(["q", "query"])
        }
        if host == "duckduckgo.com" || host == "qwant.com" || host == "chatgpt.com" {
            return param(["q"])
        }
        if host == "startpage.com" {
            return param(["query", "q"])
        }
        if host == "youtube.com" && path.contains("results") {
            return param(["search_query"])
        }
        if host.hasSuffix("wikipedia.org") && (path.contains("index.php") || path.contains("special:search")) {
            return param(["search"])
        }
        if host.hasPrefix("amazon.") && path.hasPrefix("/s") {
            return param(["k", "field-keywords"])
        }
        return nil
    }

    static func detailedRecords(profile: String) -> [[String: Any]] {
        return all(profile).compactMap { visit -> [String: Any]? in
            guard let url = safeURL(visit.url) else { return nil }
            let hostRaw = url.host?.lowercased() ?? ""
            let host = hostRaw.hasPrefix("www.") ? String(hostRaw.dropFirst(4)) : hostRaw
            let epochMs = Int64(Date(timeIntervalSinceReferenceDate: visit.touched).timeIntervalSince1970 * 1000.0)
            let searchQuery = extractSearchQuery(from: url)
            return [
                "url": url.absoluteString,
                "key": Address.withoutWWW(Address.editable(url)),
                "title": visit.title,
                "host": host,
                "visits": visit.visits,
                "timestampMs": epochMs,
                "isSearch": searchQuery != nil,
                "searchQuery": searchQuery ?? "",
            ]
        }
    }

    static func clear(_ profile: String) {
        pending[profile]?.cancel(); pending[profile] = nil; loaded[profile] = []
        try? FileManager.default.removeItem(at: file(profile))
        SlateSearchServices.shared.forgetSites(profile: profile)
    }
}

@MainActor enum OmniboxRules {
    static func identity(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.user = nil; parts.password = nil
        parts.host = parts.host?.lowercased()
        if let host = parts.host, host.hasPrefix("www.") { parts.host = String(host.dropFirst(4)) }
        if parts.path == "/" { parts.path = "" }
        return parts.string ?? url.absoluteString
    }

    static func canonicalKey(_ raw: String) -> String {
        guard let url = URL(string: raw) else { return raw.lowercased() }
        return identity(url).lowercased()
    }

    static func walk(_ index: Int, count: Int, step: Int) -> Int {
        guard count > 0 else { return -1 }
        if index < 0 { return step > 0 ? 0 : count - 1 }
        let next = index + step
        return (0..<count).contains(next) ? next : -1
    }

    static func walkWrapping(_ index: Int, count: Int, step: Int) -> Int {
        guard count > 0 else { return -1 }
        if index < 0 { return step > 0 ? 0 : count - 1 }
        return ((index + step) % count + count) % count
    }

    static func offer(_ visit: OmniboxVisit, kind: String) -> [String: String]? {
        guard let url = OmniboxHistory.safeURL(visit.url) else { return nil }
        return ["key": Address.editable(url), "title": visit.title, "url": url.absoluteString, "kind": kind]
    }

    static func score(_ item: [String: String], query: String) -> Double? {
        let key = Address.withoutWWW(item["key"] ?? "").lowercased()
        let title = (item["title"] ?? "").lowercased()
        let host = URL(string: item["url"] ?? "")?.host?.lowercased() ?? ""
        if key.hasPrefix(query) { return 6 }
        if host.split(separator: ".").dropFirst().joined(separator: ".").hasPrefix(query) { return 3 }
        if query.count >= 2, host.contains(query) { return 2 }
        if query.count >= 2, title.contains(query) { return 1 }
        if query.count >= 3, key.contains(query) { return 0.5 }
        return nil
    }

    static func completion(_ typed: String, offers: [[String: String]]) -> String? {
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace), !offers.contains(where: { $0["kind"] == "command" }) else { return nil }
        let places = offers.filter { ["visited", "seed"].contains($0["kind"] ?? "") } + offers.filter { $0["kind"] == "bookmark" }
        if typed.count == 1, places.first?["kind"] != "visited" { return nil }
        for item in typed.count == 1 ? Array(places.prefix(1)) : places {
            guard let raw = item["url"], let url = URL(string: raw), let key = item["key"] else { continue }
            var candidates = [(key, identity(url))]
            if key.lowercased().hasPrefix("www."), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host, host.lowercased().hasPrefix("www.") {
                parts.host = String(host.dropFirst(4))
                if let bare = parts.url { candidates.append((String(key.dropFirst(4)), identity(bare))) }
            }
            for (candidate, target) in candidates {
                guard candidate.count >= typed.count, String(candidate.prefix(typed.count)).caseInsensitiveCompare(typed) == .orderedSame else { continue }
                if typed.count == 1, candidate.contains("/") || candidate.contains("?") || candidate.contains("#") { continue }
                let suffix = String(candidate.dropFirst(typed.count))
                guard !suffix.isEmpty, let back = Address.url(from: typed + suffix), identity(back) == target else { continue }
                return suffix
            }
        }
        return nil
    }

    // MARK: - Multi-token Page Scoring & Visited-Only Inline Completion

    struct PageCandidate {
        let url: String
        let origin: String
        let shown: String      // without scheme & www., trailing slash stripped on root
        let shownLower: String
        let host: String       // without www.
        let hostLower: String
        let title: String
        let titleLower: String
        let titleWords: String // " word1 word2"
        let shownWords: String // " seg1 seg2"
        let key: String
        var visits: Int
        var touched: TimeInterval
        var bookmarked: Bool
        var tabId: String?
    }

    struct RankedPage {
        let candidate: PageCandidate
        let matchScore: Double
        let totalScore: Double
    }

    static func wordBag(_ text: String) -> String {
        var out = " "
        var inWord = false
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                inWord = true
            } else if inWord {
                out.append(" ")
                inWord = false
            }
        }
        return out
    }

    static func makeCandidate(url raw: String, title: String, visits: Int, touched: TimeInterval, bookmarked: Bool, tabId: String?) -> PageCandidate? {
        guard let url = OmniboxHistory.safeURL(raw), let hostRaw = url.host, !hostRaw.isEmpty else { return nil }
        let scheme = url.scheme?.lowercased() ?? "https"
        let port = url.port.map { ":\($0)" } ?? ""
        let origin = "\(scheme)://\(hostRaw.lowercased())\(port)"
        let hostBare = Address.withoutWWW(hostRaw) + port
        let editable = Address.withoutWWW(Address.editable(url))
        let shown = editable.hasSuffix("/") && url.path == "/" && url.query == nil && url.fragment == nil ? String(editable.dropLast()) : editable
        let shownLower = shown.lowercased()
        let titleClean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLower = titleClean.lowercased()
        return PageCandidate(
            url: url.absoluteString,
            origin: origin,
            shown: shown,
            shownLower: shownLower,
            host: hostBare,
            hostLower: hostBare.lowercased(),
            title: titleClean,
            titleLower: titleLower,
            titleWords: wordBag(titleLower),
            shownWords: wordBag(shownLower),
            key: identity(url).lowercased(),
            visits: visits,
            touched: touched,
            bookmarked: bookmarked,
            tabId: tabId
        )
    }

    static func multiTokenScore(_ c: PageCandidate, q: String, tokens: [String]) -> Double {
        let oneWord = tokens.count == 1
        let hasDotOrSlash = q.contains(".") || q.contains("/")
        if oneWord {
            let si = c.shownLower.range(of: q)
            let ti = c.titleLower.range(of: q)
            if si == nil && ti == nil { return 0 }
            var s = 0.0
            if let si {
                if si.lowerBound == c.shownLower.startIndex { s = 100 }
                else if !hasDotOrSlash && (c.shownLower.contains("." + q) || c.shownLower.contains("/" + q)) { s = 60 }
                else if q.count >= 2 { s = 30 }
            }
            if let ti {
                if ti.lowerBound == c.titleLower.startIndex { s += 40 }
                else if q.count >= 2 || c.titleWords.contains(" " + q) { s += 20 }
            }
            return s
        } else {
            // Fast reject on longest token
            guard let needle = tokens.max(by: { $0.count < $1.count }),
                  c.shownLower.contains(needle) || c.titleLower.contains(needle) else { return 0 }
            var s = 0.0
            if let ti = c.titleLower.range(of: q) {
                s += ti.lowerBound == c.titleLower.startIndex ? 40 : 20
            }
            if s > 0 { return s }
            for token in tokens {
                let spaced = " " + token
                if c.titleWords.contains(spaced) { s += 15 }
                else if c.shownWords.contains(spaced) { s += 10 }
                else if token.count >= 3 && (c.titleLower.contains(token) || c.shownLower.contains(token)) { s += 5 }
                else { return 0 }
            }
            return s
        }
    }

    /// Visited-only inline completion target: host prefix first, or path prefix when typed contains `/`.
    static func inlineTarget(for candidate: PageCandidate, bareLower: String) -> (text: String, url: String)? {
        guard candidate.visits > 0 else { return nil }
        if candidate.hostLower.hasPrefix(bareLower), candidate.hostLower.count > bareLower.count {
            return (candidate.host, candidate.origin + "/")
        }
        if bareLower.contains("/"),
           !candidate.shown.contains("?"), !candidate.shown.contains("#"),
           candidate.shownLower.hasPrefix(bareLower),
           candidate.shownLower.count > bareLower.count {
            return (candidate.shown, candidate.url)
        }
        return nil
    }

    static func rowDict(for c: PageCandidate) -> [String: String] {
        var dict: [String: String] = [
            "key": c.shown,
            "title": c.title,
            "url": c.url,
            "kind": c.tabId != nil ? "open" : (c.bookmarked ? "bookmark" : "visited"),
        ]
        if let tabId = c.tabId { dict["tabId"] = tabId }
        if c.visits > 0 { dict["visited"] = "1" }
        if c.bookmarked { dict["bookmarked"] = "1" }
        return dict
    }
}

@MainActor @objc public final class SlateOmniboxServices: NSObject {
    /// Legacy offer list kept for existing callers and unit tests.
    @objc public static func offers(for typed: String, bookmarks: [[String: String]], imported: [[String: String]], profile: String, privateTab: Bool) -> [[String: String]] {
        let query = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        func ranked(_ source: [[String: String]]) -> [[String: String]] {
            source.enumerated().compactMap { index, row -> (Int, Double, [String: String])? in
                OmniboxRules.score(row, query: query).map { (index, $0, row) }
            }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.map { $0.2 }
        }
        let kept = ranked(bookmarks.compactMap { record -> [String: String]? in
            guard let raw = record["url"], let url = OmniboxHistory.safeURL(raw) else { return nil }
            return ["url": url.absoluteString, "key": Address.editable(url), "title": record["title"] ?? "", "kind": "bookmark"]
        })
        var visited: [[String: String]] = []
        if !privateTab {
            let now = Date.timeIntervalSinceReferenceDate
            let visits = OmniboxHistory.all(profile).sorted {
                func weight(_ visit: OmniboxVisit) -> Double { log(Double(visit.visits) + 1) + 5 / (1 + max(0, now - visit.touched) / 86400) }
                return weight($0) > weight($1)
            }
            visited += visits.compactMap { OmniboxRules.offer($0, kind: "visited") }
            visited += imported.compactMap { record in
                guard let url = record["url"] else { return nil }
                return OmniboxRules.offer(OmniboxVisit(url: url, title: record["title"] ?? "", visits: 0, touched: 0), kind: "visited")
            }
        }
        visited += SiteSearch.builtIn.filter { !$0.host.contains("/") }.compactMap { site in
            guard let url = URL(string: "https://" + site.host) else { return nil }
            return ["url": url.absoluteString, "key": Address.editable(url), "title": "", "kind": "seed"]
        }
        visited = ranked(visited)
        var list: [[String: String]] = [], seen: Set<String> = []
        func identity(_ row: [String: String]) -> String { URL(string: row["url"] ?? "").map(OmniboxRules.identity) ?? "" }
        func add(_ row: [String: String]) { if list.count < 3, seen.insert(identity(row)).inserted { list.append(row) } }
        let front = visited.first.map(identity)
        for item in kept {
            if list.count == 2, let front, !seen.contains(front), identity(item) != front { break }
            add(item)
        }
        visited.forEach(add)
        let resolved = SlateSearchServices.resolve(typed, committed: false, siteTemplate: nil)
        if resolved["kind"] == "search", let url = resolved["url"] {
            let name = Keyword.match(typed, in: SlateSearchServices.keywords)?.0.name ?? SlateSearchServices.engineName
            list.append(["key": typed, "title": name, "url": url, "kind": "search"])
        }
        if let command = AddressCommand.matching(typed) {
            list.insert(["key": command.aliases[0].localizedCapitalized, "title": "", "kind": "command", "command": command.rawValue], at: 0)
        }
        return list
    }

    /// Full omnibox suggestion engine: returns `["items": [[String: String]], "completion": String]`.
    @objc public static func suggestions(
        for raw: String,
        bookmarks: [[String: String]],
        imported: [[String: String]],
        openTabs: [[String: String]],
        currentTabId: String?,
        currentUrl: String?,
        remote: [String],
        scopeHost: String?,
        scopeName: String?,
        scopeTemplate: String?,
        profile: String,
        privateTab: Bool,
        preventInline: Bool
    ) -> [String: Any] {
        let limit = 8
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ["items": [[String: String]](), "completion": ""] }

        let engineName = SlateSearchServices.engineName
        let defaultTemplate = SlateSearchServices.engine.template(custom: SlateSearchServices.custom)
        func makeSearchURL(_ text: String, template: String = defaultTemplate) -> String {
            Engine.url(for: text, template: template)?.absoluteString ?? ""
        }

        // Helper for deduplicated row output
        var items: [[String: String]] = []
        var seenKeys: Set<String> = []
        func rowKey(_ row: [String: String]) -> String {
            let kind = row["kind"] ?? ""
            switch kind {
            case "open", "visited", "bookmark", "seed", "url":
                return "page:" + OmniboxRules.canonicalKey(row["url"] ?? "")
            case "search", "suggested", "bang":
                return "search:" + (row["url"] ?? row["key"] ?? "").lowercased()
            case "calc":
                return "calc:" + (row["title"] ?? "")
            case "command":
                return "cmd:" + (row["command"] ?? "")
            case "create":
                return "create:" + (row["url"] ?? "")
            default:
                return kind + ":" + (row["url"] ?? row["key"] ?? "")
            }
        }
        func push(_ row: [String: String]) {
            guard items.count < limit else { return }
            let k = rowKey(row)
            guard seenKeys.insert(k).inserted else { return }
            items.append(row)
        }

        func remoteRows(for text: String, template: String, name: String) -> [[String: String]] {
            var seen: Set<String> = [text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
            var out: [[String: String]] = []
            for word in remote {
                let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, seen.insert(clean.lowercased()).inserted else { continue }
                let u = makeSearchURL(clean, template: template)
                guard !u.isEmpty else { continue }
                out.append(["key": clean, "title": name, "url": u, "kind": "suggested"])
                if out.count >= 4 { break }
            }
            return out
        }

        let inScope = (scopeTemplate != nil && !(scopeTemplate?.isEmpty ?? true))

        // 1. Force Search (`?query`)
        if !inScope && query.hasPrefix("?") {
            let text = String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return ["items": [[String: String]](), "completion": ""] }
            let url = makeSearchURL(text)
            if !url.isEmpty {
                push(["key": text, "title": engineName, "url": url, "kind": "search"])
                for r in remoteRows(for: text, template: defaultTemplate, name: engineName) { push(r) }
            }
            return ["items": items, "completion": ""]
        }

        // 2. `!bang` shortcuts (leading or trailing)
        if !inScope, let bang = BangShortcuts.find(query, keywords: SlateSearchServices.keywords) {
            if bang.query.isEmpty {
                push(["key": Address.withoutWWW(URL(string: bang.home)?.host ?? bang.name), "title": bang.name, "url": bang.home, "kind": "url"])
                return ["items": items, "completion": ""]
            }
            push(["key": bang.query, "title": bang.name, "url": bang.url, "kind": "bang", "badge": "!\(bang.trigger)"])
            // Also include matching history/tabs on that site below the bang row
            let bangHost = Address.withoutWWW(URL(string: bang.home)?.host?.lowercased() ?? "")
            if !bangHost.isEmpty {
                let sub = suggestions(
                    for: bang.query, bookmarks: bookmarks, imported: imported, openTabs: openTabs,
                    currentTabId: currentTabId, currentUrl: currentUrl, remote: [],
                    scopeHost: bangHost, scopeName: bang.name, scopeTemplate: bang.template,
                    profile: profile, privateTab: privateTab, preventInline: true
                )
                if let subItems = sub["items"] as? [[String: String]] {
                    for row in subItems.dropFirst() { push(row) }
                }
            }
            return ["items": items, "completion": ""]
        }

        // 3. Build unified candidate pool (history + imported + bookmarks + open tabs)
        var byKey: [String: OmniboxRules.PageCandidate] = [:]
        if !privateTab {
            for v in OmniboxHistory.all(profile) {
                if let c = OmniboxRules.makeCandidate(url: v.url, title: v.title, visits: max(1, v.visits), touched: v.touched, bookmarked: false, tabId: nil) {
                    byKey[c.key] = c
                }
            }
            for rec in imported {
                guard let u = rec["url"] else { continue }
                if let c = OmniboxRules.makeCandidate(url: u, title: rec["title"] ?? "", visits: 1, touched: 0, bookmarked: false, tabId: nil), byKey[c.key] == nil {
                    byKey[c.key] = c
                }
            }
        }
        for rec in bookmarks {
            guard let u = rec["url"] else { continue }
            if let c = OmniboxRules.makeCandidate(url: u, title: rec["title"] ?? "", visits: 0, touched: 0, bookmarked: true, tabId: nil) {
                if var existing = byKey[c.key] {
                    existing.bookmarked = true
                    if existing.title.isEmpty && !c.title.isEmpty {
                        byKey[c.key] = OmniboxRules.makeCandidate(url: existing.url, title: c.title, visits: existing.visits, touched: existing.touched, bookmarked: true, tabId: existing.tabId)
                    } else {
                        byKey[c.key] = existing
                    }
                } else {
                    byKey[c.key] = c
                }
            }
        }
        for tab in openTabs {
            guard let id = tab["id"], !id.isEmpty, id != currentTabId, let u = tab["url"], !u.isEmpty else { continue }
            if let c = OmniboxRules.makeCandidate(url: u, title: tab["title"] ?? "", visits: 0, touched: Date.timeIntervalSinceReferenceDate, bookmarked: false, tabId: id) {
                if var existing = byKey[c.key] {
                    existing.tabId = id
                    if existing.title.isEmpty && !c.title.isEmpty {
                        byKey[c.key] = OmniboxRules.makeCandidate(url: existing.url, title: c.title, visits: existing.visits, touched: existing.touched, bookmarked: existing.bookmarked, tabId: id)
                    } else {
                        byKey[c.key] = existing
                    }
                } else {
                    byKey[c.key] = c
                }
            }
        }

        // Normalize query for matching
        var bare = query
        if bare.lowercased().hasPrefix("https://") && bare.count > 8 { bare = String(bare.dropFirst(8)) }
        else if bare.lowercased().hasPrefix("http://") && bare.count > 7 { bare = String(bare.dropFirst(7)) }
        let qLower = bare.lowercased()
        let tokens = qLower.split(whereSeparator: \.isWhitespace).map(String.init)
        let oneWord = tokens.count == 1
        let hasTrailingSpace = raw.last?.isWhitespace == true
        let noInline = preventInline || (oneWord && hasTrailingSpace)
        let allowsInline = !inScope && oneWord && !noInline

        let currentKey = currentUrl.flatMap { URL(string: $0).map { OmniboxRules.identity($0).lowercased() } }
        let now = Date.timeIntervalSinceReferenceDate

        var ranked: [OmniboxRules.RankedPage] = []
        var rankedTabs: [OmniboxRules.RankedPage] = []
        var onSiteRanked: [OmniboxRules.RankedPage] = []
        var bestInline: OmniboxRules.RankedPage? = nil
        let scopeHostLower = scopeHost?.lowercased() ?? ""

        for candidate in byKey.values {
            let m = OmniboxRules.multiTokenScore(candidate, q: qLower, tokens: tokens)
            guard m > 0 else { continue }
            let derank = (currentKey != nil && candidate.key == currentKey) ? 80.0 : 0.0
            let ageDays: Double
            if candidate.touched > 0 {
                ageDays = min(30.0, max(0.0, (now - candidate.touched) / 86400.0))
            } else {
                ageDays = 10.0
            }
            let visitScore = log(Double(candidate.visits) + 1.0) * 8.0
            let bookmarkScore = candidate.bookmarked ? 20.0 : 0.0
            let tabScore = candidate.tabId != nil ? 6.0 : 0.0
            let total = m + visitScore - ageDays + bookmarkScore + tabScore - derank
            let entry = OmniboxRules.RankedPage(candidate: candidate, matchScore: m, totalScore: total)
            ranked.append(entry)
            if candidate.tabId != nil { rankedTabs.append(entry) }
            if inScope && !scopeHostLower.isEmpty {
                let hostWithoutPort = candidate.hostLower.split(separator: ":").first.map(String.init) ?? candidate.hostLower
                if hostWithoutPort == scopeHostLower || hostWithoutPort.hasSuffix("." + scopeHostLower) {
                    onSiteRanked.append(entry)
                }
            }
            if allowsInline && candidate.visits > 0 && OmniboxRules.inlineTarget(for: candidate, bareLower: qLower) != nil {
                if bestInline == nil || total > bestInline!.totalScore {
                    bestInline = entry
                }
            }
        }

        ranked.sort { $0.totalScore > $1.totalScore }
        rankedTabs.sort { $0.matchScore != $1.matchScore ? $0.matchScore > $1.matchScore : $0.totalScore > $1.totalScore }
        onSiteRanked.sort { $0.totalScore > $1.totalScore }

        // 4. Scoped Site Search mode
        if inScope, let tmpl = scopeTemplate {
            let name = scopeName ?? scopeHost ?? engineName
            let u = makeSearchURL(query, template: tmpl)
            if !u.isEmpty {
                push(["key": query, "title": name, "url": u, "kind": "search"])
            }
            for r in remoteRows(for: query, template: tmpl, name: name) { push(r) }
            for entry in onSiteRanked.prefix(4) { push(OmniboxRules.rowDict(for: entry.candidate)) }
            return ["items": items, "completion": ""]
        }

        // 5. Normal omnibox mode: combine search, calc, quick create, actions, inline, open tabs, history, remote
        let keywordMatch = Keyword.match(query, in: SlateSearchServices.keywords)
        let searchRow: [String: String]
        if let (kw, words) = keywordMatch, let u = Engine.url(for: words, template: kw.template)?.absoluteString {
            searchRow = ["key": words, "title": kw.name, "url": u, "kind": "search"]
        } else {
            searchRow = ["key": query, "title": engineName, "url": makeSearchURL(query), "kind": "search"]
        }

        let calc = OmniboxCalculator.calculate(query)
        let creates = QuickCreate.match(raw)
        let actions = AddressCommand.fuzzyMatches(query, limit: query.count >= 4 ? 4 : 2)
        let typedURL = keywordMatch == nil ? Address.url(from: query) : nil
        let guessedSpaced = (typedURL == nil && keywordMatch == nil) ? Address.spacedAddress(query).flatMap { !$0.certain ? Address.url(from: $0.escaped) : nil } : nil

        func knownOrTabRow(for url: URL) -> [String: String] {
            let reachableURL = Address.reachable(url) ?? url
            let key = OmniboxRules.identity(reachableURL).lowercased()
            if let existing = byKey[key] {
                return OmniboxRules.rowDict(for: existing)
            }
            return ["key": Address.withoutWWW(Address.editable(reachableURL)), "title": "", "url": reachableURL.absoluteString, "kind": "url"]
        }

        var completionSuffix = ""
        var inlineRow: [String: String]? = nil
        if let bestInline, let target = OmniboxRules.inlineTarget(for: bestInline.candidate, bareLower: qLower) {
            let suffix = String(target.text.dropFirst(bare.count))
            if !suffix.isEmpty, let targetURL = URL(string: target.url) {
                completionSuffix = suffix
                inlineRow = knownOrTabRow(for: targetURL)
            }
        }

        let websiteFirst = SlateSearchServices.websiteFirst
        let hasQuickCreateArg = !creates.isEmpty && query.range(of: #"^\S+\s+\S"#, options: .regularExpression) != nil

        // Choose Row 0 (Default Enter row)
        let firstRow: [String: String]
        if hasQuickCreateArg, let c = creates.first {
            firstRow = ["key": c.title, "title": c.site, "url": c.url, "kind": "create"]
        } else if let topAction = actions.first, topAction.exact {
            firstRow = ["key": topAction.command.title, "title": topAction.command.hint, "kind": "command", "command": topAction.command.rawValue]
        } else if let inlineRow, !completionSuffix.isEmpty {
            firstRow = inlineRow
        } else if let typedURL {
            firstRow = knownOrTabRow(for: typedURL)
        } else if keywordMatch == nil && guessedSpaced == nil && websiteFirst,
                  let best = ranked.first, best.matchScore >= 40,
                  (!noInline || qLower == best.candidate.shownLower || qLower == best.candidate.hostLower) {
            firstRow = OmniboxRules.rowDict(for: best.candidate)
        } else {
            firstRow = searchRow
        }

        push(firstRow)
        if !(searchRow["url"]?.isEmpty ?? true) { push(searchRow) }
        if let guessedSpaced { push(knownOrTabRow(for: guessedSpaced)) }

        if let calc {
            push(["key": calc.display, "title": calc.expression, "url": makeSearchURL(calc.expression), "kind": "calc", "value": calc.display])
        }

        for a in actions {
            push(["key": a.command.title, "title": a.command.hint, "kind": "command", "command": a.command.rawValue])
        }

        for c in creates {
            push(["key": c.title, "title": c.site, "url": c.url, "kind": "create"])
        }

        // Top 3 pages + up to 2 leading open tabs (Switch to Tab)
        var lead: [OmniboxRules.RankedPage] = []
        var leadKeys: Set<String> = []
        for entry in ranked {
            if lead.count >= 3 { break }
            if leadKeys.insert(entry.candidate.key).inserted { lead.append(entry) }
        }
        let bar = lead.count == 3 ? lead[2].matchScore : 0
        for tabEntry in rankedTabs {
            if lead.count >= 5 { break }
            if tabEntry.matchScore >= bar && leadKeys.insert(tabEntry.candidate.key).inserted {
                lead.append(tabEntry)
            }
        }
        for entry in lead { push(OmniboxRules.rowDict(for: entry.candidate)) }

        // Remote search suggestions (up to 4)
        for r in remoteRows(for: query, template: defaultTemplate, name: engineName) { push(r) }

        // Trailing ranked pages up to limit
        for entry in ranked where !leadKeys.contains(entry.candidate.key) {
            push(OmniboxRules.rowDict(for: entry.candidate))
        }

        return ["items": items, "completion": completionSuffix]
    }

    @objc public static func command(for typed: String) -> String? { AddressCommand.matching(typed)?.rawValue }
    @objc public static func nextSelection(_ current: Int, count: Int, step: Int) -> Int { OmniboxRules.walk(current, count: count, step: step) }
    @objc public static func walkWrapping(_ current: Int, count: Int, step: Int) -> Int { OmniboxRules.walkWrapping(current, count: count, step: step) }
    @objc public static func completion(for typed: String, offers: [[String: String]]) -> String? { OmniboxRules.completion(typed, offers: offers) }
    @objc public static func record(_ url: String, title: String, profile: String, privateTab: Bool) { OmniboxHistory.record(url, title: title, profile: profile, privateTab: privateTab) }
    @objc public static func deleteHistory(_ url: String, profile: String) { OmniboxHistory.remove(url, profile: profile) }
    @objc public static func deleteHistoryBatch(_ urls: [String], profile: String) -> Int { OmniboxHistory.removeBatch(urls, profile: profile) }
    @objc public static func deleteHistorySince(_ secondsAgo: Double, profile: String) -> Int { OmniboxHistory.removeSince(secondsAgo, profile: profile) }
    @objc public static func historyRecords(profile: String) -> [[String: Any]] { OmniboxHistory.detailedRecords(profile: profile) }
    @objc public static func history(profile: String) -> [[String: String]] { OmniboxHistory.all(profile).compactMap { OmniboxRules.offer($0, kind: "visited") } }
    @objc public static func clearHistory(profile: String) { OmniboxHistory.clear(profile) }
}
