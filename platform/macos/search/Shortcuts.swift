import Foundation

/// Built-in `!bang` shortcuts (leading or trailing `!trigger`) and Quick Create commands (`new doc`, `new repo`, etc.).
enum BangShortcuts {
    struct Entry {
        let triggers: [String]
        let name: String
        let template: String
        let home: String
    }

    struct Match {
        let trigger: String
        let name: String
        let template: String
        let home: String
        let query: String
        let url: String
    }

    private static let builtIn: [Entry] = [
        Entry(triggers: ["g", "google"], name: "Google", template: "https://www.google.com/search?q=%s", home: "https://www.google.com/"),
        Entry(triggers: ["ddg"], name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s", home: "https://duckduckgo.com/"),
        Entry(triggers: ["bing", "b"], name: "Bing", template: "https://www.bing.com/search?q=%s", home: "https://www.bing.com/"),
        Entry(triggers: ["brave", "br"], name: "Brave Search", template: "https://search.brave.com/search?q=%s", home: "https://search.brave.com/"),
        Entry(triggers: ["k", "kagi"], name: "Kagi", template: "https://kagi.com/search?q=%s", home: "https://kagi.com/"),
        Entry(triggers: ["p", "pplx", "perplexity"], name: "Perplexity", template: "https://www.perplexity.ai/search?q=%s", home: "https://www.perplexity.ai/"),
        Entry(triggers: ["gpt", "cgpt", "chatgpt"], name: "ChatGPT", template: "https://chatgpt.com/?q=%s", home: "https://chatgpt.com/"),
        Entry(triggers: ["claude"], name: "Claude", template: "https://claude.ai/new?q=%s", home: "https://claude.ai/"),
        Entry(triggers: ["yt", "youtube"], name: "YouTube", template: "https://www.youtube.com/results?search_query=%s", home: "https://www.youtube.com/"),
        Entry(triggers: ["ytm"], name: "YouTube Music", template: "https://music.youtube.com/search?q=%s", home: "https://music.youtube.com/"),
        Entry(triggers: ["gh", "github"], name: "GitHub", template: "https://github.com/search?q=%s", home: "https://github.com/"),
        Entry(triggers: ["ghcode"], name: "GitHub Code", template: "https://github.com/search?type=code&q=%s", home: "https://github.com/"),
        Entry(triggers: ["w", "wiki", "wikipedia"], name: "Wikipedia", template: "https://en.wikipedia.org/w/index.php?search=%s", home: "https://en.wikipedia.org/"),
        Entry(triggers: ["r", "reddit"], name: "Reddit", template: "https://www.reddit.com/search/?q=%s", home: "https://www.reddit.com/"),
        Entry(triggers: ["so", "stackoverflow"], name: "Stack Overflow", template: "https://stackoverflow.com/search?q=%s", home: "https://stackoverflow.com/"),
        Entry(triggers: ["mdn"], name: "MDN", template: "https://developer.mozilla.org/en-US/search?q=%s", home: "https://developer.mozilla.org/"),
        Entry(triggers: ["npm"], name: "npm", template: "https://www.npmjs.com/search?q=%s", home: "https://www.npmjs.com/"),
        Entry(triggers: ["pypi"], name: "PyPI", template: "https://pypi.org/search/?q=%s", home: "https://pypi.org/"),
        Entry(triggers: ["crates"], name: "crates.io", template: "https://crates.io/search?q=%s", home: "https://crates.io/"),
        Entry(triggers: ["hn"], name: "Hacker News", template: "https://hn.algolia.com/?q=%s", home: "https://news.ycombinator.com/"),
        Entry(triggers: ["a", "amz", "amazon"], name: "Amazon", template: "https://www.amazon.com/s?k=%s", home: "https://www.amazon.com/"),
        Entry(triggers: ["maps", "gm", "gmaps"], name: "Google Maps", template: "https://www.google.com/maps/search/%s", home: "https://www.google.com/maps/"),
        Entry(triggers: ["gi", "gimg"], name: "Google Images", template: "https://www.google.com/search?tbm=isch&q=%s", home: "https://images.google.com/"),
        Entry(triggers: ["tr", "translate"], name: "Google Translate", template: "https://translate.google.com/?text=%s", home: "https://translate.google.com/"),
        Entry(triggers: ["drive"], name: "Google Drive", template: "https://drive.google.com/drive/search?q=%s", home: "https://drive.google.com/"),
        Entry(triggers: ["gmail"], name: "Gmail", template: "https://mail.google.com/mail/u/0/#search/%s", home: "https://mail.google.com/"),
        Entry(triggers: ["scholar", "gs"], name: "Google Scholar", template: "https://scholar.google.com/scholar?q=%s", home: "https://scholar.google.com/"),
        Entry(triggers: ["arxiv"], name: "arXiv", template: "https://arxiv.org/search/?query=%s&searchtype=all", home: "https://arxiv.org/"),
        Entry(triggers: ["imdb"], name: "IMDb", template: "https://www.imdb.com/find/?q=%s", home: "https://www.imdb.com/"),
        Entry(triggers: ["sp", "spotify"], name: "Spotify", template: "https://open.spotify.com/search/%s", home: "https://open.spotify.com/"),
        Entry(triggers: ["x", "tw", "twitter"], name: "X", template: "https://x.com/search?q=%s", home: "https://x.com/"),
        Entry(triggers: ["li", "linkedin"], name: "LinkedIn", template: "https://www.linkedin.com/search/results/all/?keywords=%s", home: "https://www.linkedin.com/"),
        Entry(triggers: ["ebay"], name: "eBay", template: "https://www.ebay.com/sch/i.html?_nkw=%s", home: "https://www.ebay.com/"),
        Entry(triggers: ["pin", "pinterest"], name: "Pinterest", template: "https://www.pinterest.com/search/pins/?q=%s", home: "https://www.pinterest.com/"),
        Entry(triggers: ["figma"], name: "Figma", template: "https://www.figma.com/files/search?q=%s", home: "https://www.figma.com/"),
        Entry(triggers: ["notion"], name: "Notion", template: "https://www.notion.so/search?q=%s", home: "https://www.notion.so/"),
        Entry(triggers: ["wa", "wolf"], name: "WolframAlpha", template: "https://www.wolframalpha.com/input?i=%s", home: "https://www.wolframalpha.com/"),
        Entry(triggers: ["arch"], name: "Arch Wiki", template: "https://wiki.archlinux.org/index.php?search=%s", home: "https://wiki.archlinux.org/"),
        Entry(triggers: ["brew"], name: "Homebrew", template: "https://formulae.brew.sh/formula/%s", home: "https://formulae.brew.sh/"),
        Entry(triggers: ["hf"], name: "Hugging Face", template: "https://huggingface.co/search/full-text?q=%s", home: "https://huggingface.co/"),
        Entry(triggers: ["apple"], name: "Apple", template: "https://www.apple.com/us/search/%s?src=serp", home: "https://www.apple.com/"),
        Entry(triggers: ["dict", "def"], name: "Wiktionary", template: "https://en.wiktionary.org/wiki/%s", home: "https://en.wiktionary.org/"),
    ]

    private static let lookup: [String: Entry] = {
        var map: [String: Entry] = [:]
        for entry in builtIn {
            for t in entry.triggers { map[t] = entry }
        }
        return map
    }()

    static func find(_ raw: String, keywords: [Keyword] = []) -> Match? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("!"), !trimmed.hasPrefix("?") else { return nil }
        let words = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return nil }
        let positions = words.count > 1 ? [0, words.count - 1] : [0]

        for pos in positions {
            let word = words[pos]
            guard word.count >= 2, word.hasPrefix("!") else { continue }
            let trigger = String(word.dropFirst()).lowercased()
            let queryWords = words.enumerated().filter { $0.offset != pos }.map(\.element).joined(separator: " ")

            // Check user-defined site keywords first
            if let kw = keywords.first(where: { $0.keyword.lowercased() == trigger && Keyword.accepts($0.template) }) {
                let home = originOf(kw.template) ?? kw.template
                let url = queryWords.isEmpty ? home : (Engine.url(for: queryWords, template: kw.template)?.absoluteString ?? home)
                return Match(trigger: trigger, name: kw.name, template: kw.template, home: home, query: queryWords, url: url)
            }

            if let entry = lookup[trigger] {
                let url = queryWords.isEmpty ? entry.home : (Engine.url(for: queryWords, template: entry.template)?.absoluteString ?? entry.home)
                return Match(trigger: trigger, name: entry.name, template: entry.template, home: entry.home, query: queryWords, url: url)
            }
        }
        return nil
    }

    private static func originOf(_ template: String) -> String? {
        guard let url = URL(string: template.replacingOccurrences(of: "%s", with: "x")),
              let scheme = url.scheme, let host = url.host else { return nil }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)/"
    }
}

enum QuickCreate {
    struct Item {
        let id: String
        let title: String
        let url: String
        let aliases: [String]
        let site: String
    }

    static let all: [Item] = [
        Item(id: "doc", title: "New Google Doc", url: "https://docs.new", aliases: ["doc", "docs", "document", "google doc", "gdoc"], site: "docs.google.com"),
        Item(id: "sheet", title: "New Google Sheet", url: "https://sheets.new", aliases: ["sheet", "sheets", "spreadsheet", "google sheet"], site: "sheets.google.com"),
        Item(id: "slides", title: "New Google Slides", url: "https://slides.new", aliases: ["slides", "slide", "presentation", "deck", "google slides"], site: "slides.google.com"),
        Item(id: "form", title: "New Google Form", url: "https://forms.new", aliases: ["form", "forms", "survey", "google form"], site: "forms.google.com"),
        Item(id: "meeting", title: "New Google Calendar Event", url: "https://meeting.new", aliases: ["meeting", "event", "calendar", "invite"], site: "calendar.google.com"),
        Item(id: "meet", title: "New Google Meet", url: "https://meet.new", aliases: ["meet", "call", "video call", "google meet"], site: "meet.google.com"),
        Item(id: "notion", title: "New Notion Page", url: "https://notion.new", aliases: ["notion", "note", "page", "notion page"], site: "notion.so"),
        Item(id: "linear", title: "New Linear Issue", url: "https://linear.new", aliases: ["linear", "issue", "ticket", "linear issue"], site: "linear.app"),
        Item(id: "jira", title: "New Jira Issue", url: "https://jira.new", aliases: ["jira", "ticket", "issue", "jira issue"], site: "atlassian.com"),
        Item(id: "confluence", title: "New Confluence Page", url: "https://confluence.new", aliases: ["wiki", "confluence", "confluence page"], site: "atlassian.com"),
        Item(id: "gist", title: "New GitHub Gist", url: "https://gist.new", aliases: ["gist", "snippet", "github gist"], site: "github.com"),
        Item(id: "repo", title: "New GitHub Repository", url: "https://repo.new", aliases: ["repo", "repository", "github repo"], site: "github.com"),
        Item(id: "figma", title: "New Figma Design", url: "https://figma.new", aliases: ["figma", "design", "figma design"], site: "figma.com"),
        Item(id: "figjam", title: "New FigJam Board", url: "https://figjam.new", aliases: ["figjam", "whiteboard", "board"], site: "figma.com"),
        Item(id: "word", title: "New Word Document", url: "https://word.new", aliases: ["word", "word document"], site: "word.cloud.microsoft"),
        Item(id: "excel", title: "New Excel Workbook", url: "https://excel.new", aliases: ["excel", "workbook"], site: "excel.cloud.microsoft"),
        Item(id: "powerpoint", title: "New PowerPoint Presentation", url: "https://powerpoint.new", aliases: ["powerpoint", "ppt"], site: "powerpoint.cloud.microsoft"),
    ]

    static func match(_ raw: String, limit: Int = 3) -> [Item] {
        let trimmed = raw.drop(while: \.isWhitespace)
        let lower = trimmed.lowercased()
        let restRaw: Substring
        if lower.hasPrefix("new ") || lower.hasPrefix("new\t") {
            restRaw = trimmed.dropFirst(4)
        } else if lower.hasPrefix("create ") || lower.hasPrefix("create\t") {
            restRaw = trimmed.dropFirst(7)
        } else {
            return []
        }
        let rest = restRaw.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        if rest.isEmpty { return Array(all.prefix(limit)) }
        let ranked = all.enumerated().compactMap { idx, item -> (Int, Int, Item)? in
            if item.aliases.contains(rest) { return (0, idx, item) }
            if item.aliases.contains(where: { $0.hasPrefix(rest) }) { return (1, idx, item) }
            return nil
        }.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return Array(ranked.prefix(limit).map(\.2))
    }
}
