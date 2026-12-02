// Adapted from the supplied AllSearchFeatures.swift reference.
import Foundation

// Search a site from the address field, as in Arc (Settings › General):
// type the start of a site's name — "red", "yout", "chat" — and the list
// offers "Search Reddit"; Tab puts the site in the field as a small chip,
// and what is typed after it goes to that site's search. A short list of
// popular sites comes built in; a site you have been to that says where its
// search is (OpenSearch, as Chrome reads it) joins it by itself. Your own
// words ("yt cats", Settings › General › Site shortcuts) go on working
// as before, whether this is on or off.

struct SearchSite: Codable, Identifiable, Equatable {
    var id: String { host }
    let name: String
    /// The site, without its www.
    let host: String
    /// Where the words go: http or https, %s once (see Keyword.accepts).
    let template: String
    /// Other beginnings that name it: "yt" for YouTube, "so" for Stack Overflow.
    var aliases: [String] = []

    func url(for words: String) -> URL? { Engine.url(for: words, template: template) }
}

@MainActor
enum SiteSearch {
    /// Checked by hand on 28 Sep 2026, each opened with a word to find: the
    /// search comes back, or the site's sign-in or consent page does and
    /// goes on to it after (X, Claude, Google Maps).
    static var builtIn: [SearchSite] {
        [
            SearchSite(name: "Google", host: "google.com", template: "https://www.google.com/search?q=%s"),
            SearchSite(name: "Reddit", host: "reddit.com", template: "https://www.reddit.com/search/?q=%s"),
            SearchSite(name: "YouTube", host: "youtube.com", template: "https://www.youtube.com/results?search_query=%s", aliases: ["yt"]),
            SearchSite(name: "X", host: "x.com", template: "https://x.com/search?q=%s", aliases: ["twitter"]),
            SearchSite(name: "ChatGPT", host: "chatgpt.com", template: "https://chatgpt.com/?q=%s", aliases: ["gpt", "openai"]),
            SearchSite(name: "Claude", host: "claude.ai", template: "https://claude.ai/new?q=%s"),
            SearchSite(name: "Perplexity", host: "perplexity.ai", template: "https://www.perplexity.ai/search?q=%s"),
            SearchSite(name: "Wikipedia", host: "wikipedia.org",
                       template: "https://\(language).wikipedia.org/w/index.php?search=%s", aliases: ["wiki"]),
            SearchSite(name: "GitHub", host: "github.com", template: "https://github.com/search?q=%s", aliases: ["gh"]),
            SearchSite(name: "Stack Overflow", host: "stackoverflow.com", template: "https://stackoverflow.com/search?q=%s", aliases: ["so"]),
            SearchSite(name: "MDN", host: "developer.mozilla.org", template: "https://developer.mozilla.org/search?q=%s"),
            SearchSite(name: "npm", host: "npmjs.com", template: "https://www.npmjs.com/search?q=%s"),
            SearchSite(name: "Amazon", host: amazon, template: "https://www.\(amazon)/s?k=%s"),
            SearchSite(name: "Google Maps", host: "google.com/maps", template: "https://www.google.com/maps/search/%s", aliases: ["maps"]),
            SearchSite(name: "Google Drive", host: "drive.google.com", template: "https://drive.google.com/drive/search?q=%s", aliases: ["drive"]),
            SearchSite(name: "Gmail", host: "mail.google.com", template: "https://mail.google.com/mail/u/0/#search/%s", aliases: ["gmail"]),
            SearchSite(name: "Google Translate", host: "translate.google.com", template: "https://translate.google.com/?text=%s", aliases: ["translate"]),
            SearchSite(name: "IMDb", host: "imdb.com", template: "https://www.imdb.com/find/?q=%s"),
            SearchSite(name: "Spotify", host: "open.spotify.com", template: "https://open.spotify.com/search/%s"),
            SearchSite(name: "LinkedIn", host: "linkedin.com", template: "https://www.linkedin.com/search/results/all/?keywords=%s"),
            SearchSite(name: "eBay", host: "ebay.com", template: "https://www.ebay.com/sch/i.html?_nkw=%s"),
            SearchSite(name: "Pinterest", host: "pinterest.com", template: "https://www.pinterest.com/search/pins/?q=%s"),
            SearchSite(name: "Hacker News", host: "news.ycombinator.com", template: "https://hn.algolia.com/?q=%s", aliases: ["hn"]),
            SearchSite(name: "Notion", host: "notion.so", template: "https://www.notion.so/search?q=%s"),
            SearchSite(name: "Figma", host: "figma.com", template: "https://www.figma.com/files/search?q=%s"),
            SearchSite(name: "Figma Community", host: "figma.com/community",
                       template: "https://www.figma.com/community/search?resource_type=mixed&sort_by=relevancy&query=%s"),
            SearchSite(name: "App Store", host: "apps.apple.com", template: "https://www.apple.com/us/search/%s?src=serp"),
        ]
    }

    /// Wikipedia in the Mac's first language.
    private static var language: String {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).languageCode ?? "en" } ?? "en"
        return code.allSatisfy(\.isLetter) && code.count <= 3 ? code : "en"
    }

    /// Amazon's own shop for the Mac's region.
    private static var amazon: String {
        switch Locale.current.regionCode {
        case "FR": "amazon.fr"
        case "DE", "AT": "amazon.de"
        case "GB", "IE": "amazon.co.uk"
        case "IT": "amazon.it"
        case "ES": "amazon.es"
        case "NL": "amazon.nl"
        case "BE": "amazon.com.be"
        case "JP": "amazon.co.jp"
        case "CA": "amazon.ca"
        case "AU": "amazon.com.au"
        case "IN": "amazon.in"
        case "BR": "amazon.com.br"
        case "MX": "amazon.com.mx"
        default: "amazon.com"
        }
    }

    /// The site the words typed so far begin the name of, if any, two
    /// letters at least. A built-in one by the start of its name, its
    /// address or one of its other names; a learned one by the start of its
    /// address only — never by the name it gives itself, which could be
    /// anyone's ("Google", a bank's). Words with a space in them name only a
    /// site whose name has one: "google m" is Google Maps, "red panda" nothing.
    ///
    /// Which, when several begin that way: one the words name whole ("google",
    /// "yt"); else the one with the shortest name they begin — "goo" is Google,
    /// not Google Maps, which only "google m" or "maps" names — a built-in
    /// one before a learned one, and at a tie the one you go to most. A site
    /// you go to far more often still wins over a shorter name (`visits`:
    /// how often each has been visited, from the window's own history).
    /// `learnedToo`: the sites learned from visits are Personal's (see
    /// Profiles.swift); another profile's window is offered the built-in
    /// ones only, so no profile's field says where another has been.
    static func match(_ typed: String, learnedToo: Bool = true,
                      visits: ([SearchSite]) -> [String: Int] = { _ in [:] }) -> SearchSite? {
        let word = typed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard word.count >= 2, !word.contains("/") else { return nil }
        let spaced = word.contains(" ")
        func names(_ site: SearchSite) -> [String] {
            if spaced { return site.name.contains(" ") ? [site.name.lowercased()] : [] }
            let host = site.host.hasPrefix("www.") ? String(site.host.dropFirst(4)) : site.host
            return [site.name.lowercased().replacingOccurrences(of: " ", with: ""), host] + site.aliases
        }
        struct Found { let site: SearchSite; let length: Int; let whole: Bool; let builtIn: Bool }
        var found: [Found] = []
        for site in builtIn {
            let fits = names(site).filter { $0.hasPrefix(word) }
            guard let length = fits.map(\.count).min() else { continue }
            found.append(Found(site: site, length: length, whole: fits.contains(word), builtIn: true))
        }
        if learnedToo, !spaced {
            for site in learned where site.host.hasPrefix(word) {
                let label = site.host.split(separator: ".").first.map(String.init) ?? site.host
                // Measured by its whole address, so a built-in name as short
                // stays first; named whole by it or by its first part.
                found.append(Found(site: site, length: site.host.count,
                                   whole: word == site.host || word == label, builtIn: false))
            }
        }
        guard found.count > 1 else { return found.first?.site }
        let whole = found.filter(\.whole)
        let pool = whole.isEmpty ? found : whole
        // History is read only when it has something to decide.
        let seen = visits(pool.map(\.site))
        func count(_ one: Found) -> Int { seen[one.site.host] ?? 0 }
        let ranked = pool.sorted { a, b in
            if a.builtIn != b.builtIn { return a.builtIn }
            if a.length != b.length { return a.length < b.length }
            return count(a) > count(b)
        }
        guard let first = ranked.first else { return nil }
        // Ten visits at least, and three times the other's: a habit, not a
        // page seen once. Never over a site the words name whole.
        if whole.isEmpty, let busiest = ranked.max(by: { count($0) < count($1) }),
           count(busiest) >= 10, count(busiest) >= 3 * count(first) {
            return busiest.site
        }
        return first.site
    }

    /// Exact scope match for Space-triggered site search (e.g., `youtube.com `, `github.com `,
    /// `maps `, custom keywords, or any previously visited host using `site:<host>`).
    static func exactScope(_ typed: String, keywords: [Keyword], learnedToo: Bool = true, visitedHosts: Set<String> = []) -> SearchSite? {
        var norm = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !norm.isEmpty, !norm.contains(where: \.isWhitespace) else { return nil }
        if norm.hasPrefix("https://") { norm = String(norm.dropFirst(8)) }
        else if norm.hasPrefix("http://") { norm = String(norm.dropFirst(7)) }
        if norm.hasPrefix("www.") { norm = String(norm.dropFirst(4)) }
        if norm.hasSuffix("/") { norm.removeLast() }
        guard !norm.isEmpty else { return nil }

        // 1. User-defined keywords
        if let kw = keywords.first(where: { $0.keyword.lowercased() == norm && Keyword.accepts($0.template) }) {
            let host = Engine.bareHost(of: kw.template) ?? norm
            return SearchSite(name: kw.name, host: host, template: kw.template)
        }

        // 2. Built-in sites by exact host, alias, or site label (>= 3 chars)
        let hostOnly = norm.split(separator: "/").first.map(String.init) ?? norm
        for site in builtIn {
            let bareHost = bare(site.host)
            let parts = bareHost.split(separator: ".")
            let label = parts.count >= 2 ? String(parts[parts.count - 2]) : bareHost
            if site.host == norm || bareHost == hostOnly || site.aliases.contains(norm) ||
               (norm == hostOnly && norm.count >= 3 && parts.count == 2 && label == norm && norm != "google") {
                return site
            }
        }

        // 3. Learned OpenSearch sites
        if learnedToo {
            if let site = learned.first(where: { $0.host == hostOnly }) {
                return site
            }
        }

        // 4. Previously visited host fallback via default engine `site:<host>`
        if learnedToo, hostOnly.contains("."), visitedHosts.contains(hostOnly) {
            let defaultTemplate = SlateSearchServices.engine.template(custom: SlateSearchServices.custom)
            let siteQueryTemplate = defaultTemplate.replacingOccurrences(of: "%s", with: "site%3A\(hostOnly)+%s")
            if Keyword.accepts(siteQueryTemplate) {
                return SearchSite(name: hostOnly, host: hostOnly, template: siteQueryTemplate)
            }
        }
        return nil
    }

    // MARK: - learned from sites you visit (OpenSearch)

    private static var file: URL { Store.file("search-sites-" + profile + ".json") }
    static var profile = "default"
    private static var profiles: [String: [SearchSite]] = [:]
    private static var loaded: [SearchSite]? {
        get { profiles[profile] }
        set { profiles[profile] = newValue }
    }
    /// Never more than this many: the oldest go first.
    static let most = 40

    static var learned: [SearchSite] {
        if let loaded { return loaded }
        let read = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([SearchSite].self, from: $0) } ?? []
        // Named by their address, whatever an earlier build wrote.
        let kept = Array(read.suffix(most)).filter { Keyword.accepts($0.template) && sameSite($0.template, $0.host) }
            .map { SearchSite(name: $0.host, host: $0.host, template: $0.template) }
        loaded = kept
        return kept
    }

    /// What a page's `<link rel="search">` asks, in Search's own world: the
    /// description's address, only on the page's own site and over https.
    static let lookup = """
    (function () {
      var link = document.querySelector('link[rel~="search"][type="application/opensearchdescription+xml"][href]');
      return link ? link.href : null;
    })();
    """

    /// A site's own home page, open in an ordinary tab, has said where its
    /// search is: the description is read from that site — https only, 64 KB
    /// at most, without the browser's cookies — and the site joins the list.
    /// Nothing is ever fetched for a site not visited, in the background or
    /// from a private tab (see Browser, where this is called).
    static func learn(from page: URL, description: URL) {
        guard page.scheme == "https", description.scheme == "https", description.user == nil, description.password == nil,
              let host = siteHost(page.absoluteString), sameSite(description.absoluteString, host),
              !builtIn.contains(where: { Vault.registrable(bare($0.host)) == Vault.registrable(host) }),
              !learned.contains(where: { $0.host == host }) else { return }
        var request = URLRequest(url: description, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        // Redirected only within the site: nothing is read from one not visited.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        let currentProfile = profile
        let currentEpoch = epoch
        let session = URLSession(configuration: configuration, delegate: SameSiteRedirects(host: host), delegateQueue: .main)
        Task { @MainActor in
            defer { session.invalidateAndCancel() }
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      response.expectedContentLength <= 64 * 1024 else { return }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 64 * 1024, currentEpoch == epoch else { return }
                    data.append(byte)
                }
                guard let found = OpenSearch.parse(data), currentEpoch == epoch else { return }
                let previous = profile
                profile = currentProfile
                adopt(host: host, template: found.template)
                profile = previous
            } catch { }
        }
    }

    /// A learned site kept: named by its address, the only name it can't
    /// choose for itself, so the row and the chip say where the words go.
    /// (Its description's own name is left unread for that reason.)
    static func adopt(host: String, template: String) {
        guard Keyword.accepts(template), sameSite(template, host),
              !learned.contains(where: { $0.host == host }) else { return }
        var list = learned + [SearchSite(name: host, host: host, template: template)]
        if list.count > most { list.removeFirst(list.count - most) }
        loaded = list
        let snapshot = list
        Disk.write(file) { try? JSONEncoder().encode(snapshot) }
    }

    /// Forgotten, all of them: with the history (Browser.clearHistory).
    static var epoch = 0
    static func forget() {
        epoch += 1
        loaded = []
        try? FileManager.default.removeItem(at: file)
    }

    nonisolated private static func bare(_ host: String) -> String {
        let first = host.split(separator: "/").first.map(String.init) ?? host
        return first.hasPrefix("www.") ? String(first.dropFirst(4)) : first
    }

    /// An address's host, without its www — a template's with its %s filled.
    nonisolated private static func siteHost(_ address: String) -> String? {
        guard let url = URL(string: address.replacingOccurrences(of: "%s", with: "x")),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// `address` is on the same site as `host` — the same registrable
    /// domain, as the public suffix list has it, so foo.github.io can't name
    /// github.io — and so the words go where the page said they would.
    nonisolated static func sameSite(_ address: String, _ host: String) -> Bool {
        guard let other = siteHost(address) else { return false }
        let mine = bare(host)
        return other == mine || Vault.registrable(other) == Vault.registrable(mine)
    }
}

/// An OpenSearch description: its short name, and the address its HTML
/// results come from, with the words as %s. Anything it asks for besides
/// the words — a page number, a language — is left out if optional, and the
/// description refused if not.
enum OpenSearch {
    static func parse(_ data: Data) -> (name: String, template: String)? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), var template = reader.template else { return nil }
        template = template.replacingOccurrences(of: "{searchTerms}", with: "%s")
        // Optional parameters, {name?}, go; any other left means a value
        // this can't supply.
        template = template.replacingOccurrences(of: #"\{[^{}]*\?\}"#, with: "", options: .regularExpression)
        guard !template.contains("{"), template.components(separatedBy: "%s").count == 2 else { return nil }
        return (reader.name, template)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var name = ""
        var template: String?
        private var inName = false

        func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let local = element.split(separator: ":").last.map(String.init) ?? element
            if local == "ShortName" { inName = true }
            if local == "Url", template == nil,
               (attributes["type"] ?? "").lowercased() == "text/html",
               (attributes["method"] ?? "get").lowercased() == "get",
               let found = attributes["template"] {
                template = found
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inName { name += string }
        }

        func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
            let local = element.split(separator: ":").last.map(String.init) ?? element
            if local == "ShortName" { inName = false }
        }
    }
}

/// A description's fetch, redirected only within the site it was asked of.
private final class SameSiteRedirects: NSObject, URLSessionTaskDelegate {
    let host: String
    init(host: String) { self.host = host }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let next = request.url
        let allowed = next?.scheme == "https" && next?.user == nil && next?.password == nil && next.map { url in
            SiteSearch.sameSite(url.absoluteString, host)
        } == true
        completionHandler(allowed ? request : nil)
    }
}
