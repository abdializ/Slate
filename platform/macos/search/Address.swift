import Foundation

/// Parses and normalizes address-bar input into navigable URLs, paste actions, and display strings.
enum Address {
    /// Schemes Slate navigates directly. Other explicit schemes are refused here.
    private static let ours: Set<String> = ["http", "https", "file", "about", "data", "slate"]

    private static let localTLDs: Set<String> = ["local", "localhost", "test", "internal", "lan", "home.arpa"]

    private static let jsPrefixRegex = try? NSRegularExpression(
        pattern: #"^[\u0000-\u0020\u007f]*javascript:"#,
        options: [.caseInsensitive]
    )

    /// Only committed navigation checks the disk; suggestions and dropped text never do.
    static func file(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (text.hasPrefix("/") && !text.hasPrefix("//")) || text.hasPrefix("~/") else { return nil }
        let path = (text as NSString).expandingTildeInPath
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func withoutJavaScriptScheme(_ text: String) -> String {
        guard let regex = jsPrefixRegex else { return text }
        var out = text
        while true {
            let range = NSRange(out.startIndex..., in: out)
            guard let match = regex.firstMatch(in: out, range: range),
                  let swiftRange = Range(match.range, in: out) else { break }
            out.removeSubrange(swiftRange)
        }
        return out
    }

    static func sanitizePaste(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return " " }
        let hasInlineSpaces = trimmed.contains { $0 == " " || $0 == "\t" }
        let joined: String
        if trimmed.contains(where: \.isNewline) {
            let parts = trimmed.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            joined = parts.joined(separator: hasInlineSpaces ? " " : "")
        } else {
            joined = trimmed
        }
        return withoutJavaScriptScheme(joined).trimmingCharacters(in: .whitespaces)
    }

    static func classifyPaste(_ text: String) -> (kind: String, value: String)? {
        let cleaned = withoutJavaScriptScheme(text.trimmingCharacters(in: .whitespacesAndNewlines)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let hasSpace = cleaned.contains(where: \.isWhitespace)
        if !hasSpace, let url = url(from: cleaned), let scheme = url.scheme?.lowercased(), scheme != "about", scheme != "data" {
            return ("go", (reachable(url) ?? url).absoluteString)
        }
        if hasSpace, let spaced = spacedAddress(cleaned), spaced.certain, let url = url(from: spaced.escaped) {
            return ("go", (reachable(url) ?? url).absoluteString)
        }
        let collapsed = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return ("search", String(collapsed.prefix(2000)))
    }

    /// Ctrl+Enter helper: wraps a single bare word as https://www.<word>.com/
    static func wrapDotCom(_ typed: String) -> URL? {
        let word = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty,
              !word.contains(where: \.isWhitespace),
              !word.contains("."), !word.contains("/"), !word.contains(":"),
              !word.contains("?"), !word.contains("#"), !word.contains("@"),
              !word.hasPrefix("-"), !word.hasSuffix("-"),
              word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
        else { return nil }
        return URL(string: "https://www.\(word.lowercased()).com/")
    }

    static func spacedAddress(_ raw: String) -> (escaped: String, certain: Bool)? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.contains(" "), !input.contains(where: { $0.isNewline || $0 == "\t" }) else { return nil }
        guard let splitIdx = input.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }),
              splitIdx > input.startIndex else { return nil }
        let authority = String(input[..<splitIdx])
        guard !authority.contains(" ") else { return nil }
        let rest = String(input[splitIdx...])
        guard !rest.hasPrefix("/ ") else { return nil }
        let (host, port) = splitAuthority(authority)
        guard let host else { return nil }
        let lowerHost = host.lowercased()
        guard !ours.contains(lowerHost), lowerHost != "javascript" else { return nil }
        let isLocal = isLocalHost(lowerHost)
        let dotted = lowerHost.contains(".") && !lowerHost.allSatisfy({ $0.isNumber || $0 == "." })
        guard dotted || isLocal || port != nil else { return nil }
        let isWiki = (lowerHost == "wikipedia.org" || lowerHost.hasSuffix(".wikipedia.org")) && rest.hasPrefix("/wiki/")
        let hasQueryParam = rest.range(of: #"^[^\s?#]*\?(?:[^\s#]*&)?[^\s#&=]+="#, options: .regularExpression) != nil
        let certain = isLocal || isWiki || hasQueryParam
        return (input.replacingOccurrences(of: " ", with: "%20"), certain)
    }

    static func url(from typed: String) -> URL? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let text: String
        if trimmed.contains(where: \.isWhitespace) {
            if let spaced = spacedAddress(trimmed), spaced.certain {
                text = spaced.escaped
            } else {
                return nil
            }
        } else {
            text = trimmed
        }

        // Written with a scheme, it is taken at its word.
        if let split = text.range(of: "://") {
            let scheme = text[..<split.lowerBound].lowercased()
            guard ours.contains(scheme) else { return nil }
            return URL(string: text)
        }
        if text.lowercased().hasPrefix("about:") || text.lowercased().hasPrefix("data:") {
            return URL(string: text)
        }

        // Everything else has to look like a host before it gets a scheme put in front of it.
        let headEnd = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? text.endIndex
        let head = String(text[..<headEnd])
        let rest = String(text[headEnd...])
        guard !head.contains("@") else { return nil } // email address

        // IPv6 literal, e.g. [::1]:3000
        if head.hasPrefix("[") {
            guard head.contains("]") else { return nil }
            return URL(string: "http://" + text)
        }

        let (rawHost, port) = splitAuthority(head)
        guard let rawHost else { return nil }
        let host = rawHost.lowercased()

        // Explicit single-label host with port (myserver:8080), trailing slash (intranet/), or >=2 URL parts (foo/bar?x=1)
        if looksLikeHost(host) {
            let local = isLocalHost(host)
            return URL(string: (local ? "http://" : "https://") + text)
        }

        // Single-label local/intranet host check (reject pure numeric like "10:30" and explicit schemes like "mailto:foo")
        if isSingleLabel(host) && !host.allSatisfy(\.isNumber) {
            let pathPart = String(rest.prefix { $0 != "?" && $0 != "#" })
            let hasQuery = rest.contains("?") && (rest.split(separator: "?", maxSplits: 1).last?.prefix { $0 != "#" }.isEmpty == false)
            let hasFragment = rest.contains("#") && (rest.split(separator: "#", maxSplits: 1).last?.isEmpty == false)
            let parts = (port != nil ? 1 : 0) + (!pathPart.isEmpty ? 1 : 0) + (hasQuery ? 1 : 0) + (hasFragment ? 1 : 0)
            if port != nil || pathPart.hasSuffix("/") || parts > 1 {
                return URL(string: "http://" + text)
            }
        }

        return nil
    }

    private static func splitAuthority(_ head: String) -> (host: String?, port: Int?) {
        guard !head.isEmpty else { return (nil, nil) }
        if let colon = head.lastIndex(of: ":") {
            let portStr = String(head[head.index(after: colon)...])
            if !portStr.isEmpty, portStr.count <= 5, let portNum = Int(portStr), (1...65535).contains(portNum) {
                let hostPart = String(head[..<colon])
                return (hostPart.isEmpty ? nil : hostPart, portNum)
            }
            // Non-port colon (e.g. mailto:foo or invalid port)
            return (nil, nil)
        }
        return (head, nil)
    }

    static func isLocalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host.hasPrefix("[") { return true }
        if !host.contains(".") { return true }
        if privateRange(host) { return true }
        for suffix in localTLDs {
            if host.hasSuffix("." + suffix) { return true }
        }
        return false
    }

    private static func privateRange(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4 else { return false }
        return octets[0] == 10
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 172 && (16...31).contains(octets[1]))
    }

    static func reachable(_ url: URL) -> URL? {
        guard url.host == "0.0.0.0", ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.host = "localhost"
        return parts.url
    }

    private static func isSingleLabel(_ label: String) -> Bool {
        !label.isEmpty
            && !label.hasPrefix("-")
            && !label.hasSuffix("-")
            && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private static func looksLikeHost(_ host: String) -> Bool {
        if host == "localhost" { return true }

        let numbers = host.split(separator: ".", omittingEmptySubsequences: false)
        if numbers.count == 4, numbers.allSatisfy({ UInt8($0) != nil }) { return true }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        guard labels.allSatisfy({ isSingleLabel(String($0)) }) else { return false }

        let tld = String(labels[labels.count - 1])
        if tld.hasPrefix("xn--") && tld.count > 4 { return true }
        return tld.count >= 2 && tld.allSatisfy { $0.isLetter }
    }

    static func editable(_ page: URL) -> String {
        let full = page.absoluteString
        guard let scheme = page.scheme, full.lowercased().hasPrefix(scheme.lowercased() + "://") else { return full }
        if scheme.lowercased() == "slate" { return full }
        let short = String(full.dropFirst(scheme.count + 3))
        var candidates = [short]
        if page.path == "/", page.query == nil, page.fragment == nil, short.hasSuffix("/") {
            candidates.insert(String(short.dropLast()), at: 0)
        }
        for candidate in candidates {
            guard let back = url(from: candidate) else { continue }
            if back.absoluteString == full || back.absoluteString + "/" == full { return candidate }
        }
        return full
    }

    static func withoutWWW(_ address: String) -> String {
        address.lowercased().hasPrefix("www.") ? String(address.dropFirst(4)) : address
    }

    static func pretty(_ url: URL) -> String {
        guard let host = url.host else { return url.absoluteString }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path
        return path.isEmpty || path == "/" ? bare : bare + path
    }
}
