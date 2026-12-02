import Foundation

/// Evaluates arithmetic expressions and unit conversions inline for the omnibox.
enum OmniboxCalculator {
    struct Result: Equatable {
        let expression: String
        let value: Double
        let display: String
    }

    private enum Token {
        case num(Double)
        case op(String)
        case id(String)
    }

    private static let constants: [String: Double] = [
        "pi": .pi,
        "π": .pi,
        "e": M_E,
        "tau": 2.0 * .pi,
        "τ": 2.0 * .pi,
    ]

    private static let functionNames: Set<String> = [
        "sqrt", "cbrt", "abs", "sin", "cos", "tan",
        "asin", "acos", "atan", "sinh", "cosh", "tanh",
        "ln", "log", "log2", "log10", "exp",
        "floor", "ceil", "round", "min", "max", "pow",
    ]

    private static let operatorAliases: [String: String] = [
        "×": "*",
        "·": "*",
        "÷": "/",
        "−": "-",
        "–": "-",
        "**": "^",
    ]

    private struct UnitDef {
        let dim: String
        let factor: Double
        let label: String
    }

    private static let units: [String: UnitDef] = {
        var map: [String: UnitDef] = [:]
        func add(_ dim: String, _ factor: Double, _ label: String, _ names: String...) {
            let def = UnitDef(dim: dim, factor: factor, label: label)
            map[label.lowercased()] = def
            for n in names { map[n.lowercased()] = def }
        }
        // Length (base: meter)
        add("length", 1, "m", "meter", "meters", "metre", "metres")
        add("length", 1000, "km", "kilometer", "kilometers", "kilometre", "kilometres")
        add("length", 0.01, "cm", "centimeter", "centimeters", "centimetre", "centimetres")
        add("length", 0.001, "mm", "millimeter", "millimeters", "millimetre", "millimetres")
        add("length", 1609.344, "mi", "mile", "miles")
        add("length", 0.9144, "yd", "yard", "yards")
        add("length", 0.3048, "ft", "foot", "feet")
        add("length", 0.0254, "in", "inch", "inches")
        add("length", 1852, "nmi", "nautical mile", "nautical miles")
        // Mass (base: kilogram)
        add("mass", 1, "kg", "kilogram", "kilograms", "kilo", "kilos")
        add("mass", 0.001, "g", "gram", "grams")
        add("mass", 1e-6, "mg", "milligram", "milligrams")
        add("mass", 0.45359237, "lb", "lbs", "pound", "pounds")
        add("mass", 0.028349523125, "oz", "ounce", "ounces")
        add("mass", 6.35029318, "st", "stone", "stones")
        add("mass", 1000, "t", "tonne", "tonnes")
        // Volume (base: liter)
        add("volume", 1, "l", "liter", "liters", "litre", "litres")
        add("volume", 0.001, "ml", "milliliter", "milliliters", "millilitre", "millilitres")
        add("volume", 3.785411784, "gal", "gallon", "gallons")
        add("volume", 0.946352946, "qt", "quart", "quarts")
        add("volume", 0.473176473, "pt", "pint", "pints")
        add("volume", 0.2365882365, "cup", "cups")
        add("volume", 0.0295735295625, "fl oz", "floz")
        add("volume", 0.01478676478125, "tbsp", "tablespoon", "tablespoons")
        add("volume", 0.00492892159375, "tsp", "teaspoon", "teaspoons")
        // Time (base: second)
        add("time", 0.001, "ms", "millisecond", "milliseconds")
        add("time", 1, "s", "sec", "secs", "second", "seconds")
        add("time", 60, "min", "mins", "minute", "minutes")
        add("time", 3600, "h", "hr", "hrs", "hour", "hours")
        add("time", 86400, "days", "day", "d")
        add("time", 604800, "weeks", "week", "wk")
        add("time", 31556952, "years", "year", "yr")
        // Data (base: byte)
        add("data", 0.125, "bits", "bit")
        add("data", 1, "bytes", "byte", "B")
        add("data", 1e3, "KB", "kilobyte", "kilobytes")
        add("data", 1e6, "MB", "megabyte", "megabytes")
        add("data", 1e9, "GB", "gigabyte", "gigabytes")
        add("data", 1e12, "TB", "terabyte", "terabytes")
        add("data", 1024, "KiB")
        add("data", 1024 * 1024, "MiB")
        add("data", 1024 * 1024 * 1024, "GiB")
        add("data", 1024 * 1024 * 1024 * 1024, "TiB")
        // Speed (base: m/s)
        add("speed", 1, "m/s")
        add("speed", 1000.0 / 3600.0, "km/h", "kph", "kmh")
        add("speed", 1609.344 / 3600.0, "mph")
        add("speed", 1852.0 / 3600.0, "knots", "knot", "kn")
        return map
    }()

    private enum TempScale { case c, f, k }

    private static let temperatures: [String: TempScale] = [
        "c": .c, "°c": .c, "celsius": .c,
        "f": .f, "°f": .f, "fahrenheit": .f,
        "k": .k, "kelvin": .k,
    ]

    private static let conversionRegex: NSRegularExpression? = {
        let keys = (Array(units.keys) + Array(temperatures.keys))
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\s*") }
            .joined(separator: "|")
        return try? NSRegularExpression(
            pattern: #"^(.+?)\s*("# + keys + #")\s+(?:to|in|into|as|=|->|→)\s+("# + keys + #")$"#,
            options: [.caseInsensitive]
        )
    }()

    private static let dateRegex = try? NSRegularExpression(pattern: #"^\d{4}-\d{1,2}-\d{1,2}$"#)
    private static let versionRegex = try? NSRegularExpression(pattern: #"^\d+(\.\d+){2,}$"#)
    private static let commaNumberRegex = try? NSRegularExpression(pattern: #"(\d),(?=\d{3}(?!\d))"#)
    private static let hasFuncCallRegex = try? NSRegularExpression(pattern: #"[a-z]\s*\("#, options: [.caseInsensitive])
    private static let hasOperatorRegex = try? NSRegularExpression(
        pattern: #"[\w).πτ]\s*(\*\*|[-+*/^%×·÷−–]|mod|of|x)\s*[\d(.a-zπτ]|[!%°]\s*$"#,
        options: [.caseInsensitive]
    )
    private static let hasKnownFuncRegex = try? NSRegularExpression(
        pattern: #"\b("# + functionNames.joined(separator: "|") + #")\s*\("#,
        options: [.caseInsensitive]
    )
    private static let hasNumericOrConstRegex = try? NSRegularExpression(
        pattern: #"[\dπτ]|\b(pi|e|tau)\b"#,
        options: [.caseInsensitive]
    )

    static func calculate(_ raw: String) -> Result? {
        var expression = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if expression.hasPrefix("=") {
            expression = String(expression.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if let eq = expression.range(of: #"\s*=\s*\??$"#, options: .regularExpression) {
            expression = String(expression[..<eq.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        guard !expression.isEmpty, expression.count <= 200 else { return nil }
        let fullRange = NSRange(expression.startIndex..., in: expression)
        guard hasNumericOrConstRegex?.firstMatch(in: expression, range: fullRange) != nil else { return nil }
        if dateRegex?.firstMatch(in: expression, range: fullRange) != nil { return nil }
        if versionRegex?.firstMatch(in: expression, range: fullRange) != nil { return nil }

        if let converted = convert(expression) {
            let display = "\(formatNumber(converted.value, digits: 9)) \(converted.unit)"
            return Result(expression: expression, value: converted.value, display: display)
        }

        let hasOp = hasOperatorRegex?.firstMatch(in: expression, range: fullRange) != nil
        let hasFn = hasKnownFuncRegex?.firstMatch(in: expression, range: fullRange) != nil
        guard hasOp || hasFn else { return nil }

        guard let value = evaluate(expression) else { return nil }
        return Result(expression: expression, value: value, display: formatNumber(value, digits: 12))
    }

    static func evaluate(_ expression: String) -> Double? {
        let range = NSRange(expression.startIndex..., in: expression)
        let source: String
        if hasFuncCallRegex?.firstMatch(in: expression, range: range) != nil {
            source = expression
        } else if let comma = commaNumberRegex {
            source = comma.stringByReplacingMatches(in: expression, range: range, withTemplate: "$1")
        } else {
            source = expression
        }
        guard let tokens = tokenize(source), !tokens.isEmpty else { return nil }
        let parser = Parser(tokens)
        guard let value = parser.parse(), value.isFinite else { return nil }
        return value
    }

    private static func convert(_ input: String) -> (value: Double, unit: String)? {
        guard let regex = conversionRegex else { return nil }
        let range = NSRange(input.startIndex..., in: input)
        guard let match = regex.firstMatch(in: input, range: range),
              let r1 = Range(match.range(at: 1), in: input),
              let r2 = Range(match.range(at: 2), in: input),
              let r3 = Range(match.range(at: 3), in: input),
              let amount = evaluate(String(input[r1]))
        else { return nil }
        let from = input[r2].lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let to = input[r3].lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let tFrom = temperatures[from], let tTo = temperatures[to] {
            let c: Double
            switch tFrom {
            case .c: c = amount
            case .f: c = (amount - 32.0) * 5.0 / 9.0
            case .k: c = amount - 273.15
            }
            let out: Double
            let label: String
            switch tTo {
            case .c: out = c; label = "°C"
            case .f: out = c * 9.0 / 5.0 + 32.0; label = "°F"
            case .k: out = c + 273.15; label = "K"
            }
            return out.isFinite ? (out, label) : nil
        }
        guard let a = units[from], let b = units[to], a.dim == b.dim else { return nil }
        let out = (amount * a.factor) / b.factor
        return out.isFinite ? (out, b.label) : nil
    }

    private static func tokenize(_ source: String) -> [Token]? {
        var tokens: [Token] = []
        let chars = Array(source)
        var i = 0
        let n = chars.count
        while i < n {
            let ch = chars[i]
            if ch.isWhitespace { i += 1; continue }
            if ch.isNumber || (ch == "." && i + 1 < n && chars[i + 1].isNumber) {
                let start = i
                while i < n && chars[i].isNumber { i += 1 }
                if i < n && chars[i] == "." {
                    i += 1
                    while i < n && chars[i].isNumber { i += 1 }
                }
                if i < n && (chars[i] == "e" || chars[i] == "E") {
                    var j = i + 1
                    if j < n && (chars[j] == "+" || chars[j] == "-") { j += 1 }
                    if j < n && chars[j].isNumber {
                        i = j
                        while i < n && chars[i].isNumber { i += 1 }
                    }
                }
                guard let val = Double(String(chars[start..<i])) else { return nil }
                tokens.append(.num(val))
                continue
            }
            if ch == "*", i + 1 < n, chars[i + 1] == "*" {
                tokens.append(.op("^"))
                i += 2
                continue
            }
            let single = String(ch)
            if "-+*/^%!(),×·÷−–°".contains(ch) {
                tokens.append(.op(operatorAliases[single] ?? single))
                i += 1
                continue
            }
            if ch == "π" || ch == "τ" {
                tokens.append(.id(single))
                i += 1
                continue
            }
            if ch.isASCII && ch.isLetter {
                let start = i
                while i < n && chars[i].isASCII && (chars[i].isLetter || chars[i].isNumber) { i += 1 }
                tokens.append(.id(String(chars[start..<i]).lowercased()))
                continue
            }
            return nil
        }
        return tokens
    }

    private static func formatNumber(_ value: Double, digits: Int) -> String {
        if value == 0 { return "0" }
        let absVal = abs(value)
        if absVal >= 1e15 || absVal < 1e-9 {
            let formatted = String(format: "%.\(max(1, digits - 1))e", value)
            if let eRange = formatted.range(of: "e") {
                var mantissa = String(formatted[..<eRange.lowerBound])
                if mantissa.contains(".") {
                    while mantissa.hasSuffix("0") { mantissa.removeLast() }
                    if mantissa.hasSuffix(".") { mantissa.removeLast() }
                }
                return mantissa + formatted[eRange.lowerBound...]
            }
            return formatted
        }
        // Round to `digits` significant figures to strip IEEE-754 noise (e.g. 0.1 + 0.2 = 0.3)
        let roundedStr = String(format: "%.\(digits)g", value)
        guard let rounded = Double(roundedStr), rounded.isFinite else { return roundedStr }
        if rounded == 0 { return "0" }
        let intVal = rounded.rounded()
        if abs(rounded - intVal) < 1e-12 && abs(intVal) < 1e15 {
            return String(format: "%.0f", intVal)
        }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumSignificantDigits = digits
        formatter.maximumFractionDigits = digits
        return formatter.string(from: NSNumber(value: rounded)) ?? roundedStr
    }

    private final class Parser {
        private var i = 0
        private let tokens: [Token]
        private var failed = false

        init(_ tokens: [Token]) { self.tokens = tokens }

        func parse() -> Double? {
            let value = expr()
            guard !failed, i == tokens.count, value.isFinite else { return nil }
            return value
        }

        private func peek(_ offset: Int = 0) -> Token? {
            let idx = i + offset
            return idx < tokens.count ? tokens[idx] : nil
        }

        private func isOp(_ v: String, _ offset: Int = 0) -> Bool {
            if case .op(let s) = peek(offset) { return s == v }
            return false
        }

        private func isId(_ v: String, _ offset: Int = 0) -> Bool {
            if case .id(let s) = peek(offset) { return s == v }
            return false
        }

        private func startsPrimary(_ offset: Int = 0) -> Bool {
            guard let t = peek(offset) else { return false }
            switch t {
            case .num: return true
            case .op(let s): return s == "("
            case .id(let s): return constants[s] != nil || functionNames.contains(s)
            }
        }

        private func expr() -> Double {
            var value = term()
            while !failed && (isOp("+") || isOp("-")) {
                let isPlus = isOp("+")
                i += 1
                let rhs = term()
                value = isPlus ? value + rhs : value - rhs
            }
            return value
        }

        private func term() -> Double {
            var value = unary()
            while !failed {
                if isOp("*") || isOp("/") || isId("mod") || isId("of") || isId("x") {
                    let t = tokens[i]
                    i += 1
                    let rhs = unary()
                    if case .op("/") = t { value /= rhs }
                    else if case .id("mod") = t { value = value.truncatingRemainder(dividingBy: rhs) }
                    else { value *= rhs }
                } else if isOp("%") && startsPrimary(1) {
                    i += 1
                    value = value.truncatingRemainder(dividingBy: unary())
                } else if let next = peek(), !isNum(next), startsPrimary() {
                    value *= unary()
                } else {
                    break
                }
            }
            return value
        }

        private func isNum(_ token: Token) -> Bool {
            if case .num = token { return true }
            return false
        }

        private func unary() -> Double {
            if isOp("-") { i += 1; return -unary() }
            if isOp("+") { i += 1; return unary() }
            return power()
        }

        private func power() -> Double {
            let base = postfix()
            if !failed && isOp("^") {
                i += 1
                return Foundation.pow(base, unary())
            }
            return base
        }

        private func postfix() -> Double {
            var value = primary()
            while !failed {
                if isOp("!") {
                    i += 1
                    value = factorial(value)
                } else if isOp("%") && !startsPrimary(1) {
                    i += 1
                    value /= 100.0
                } else if isOp("°") || isId("deg") || isId("degrees") {
                    i += 1
                    value *= .pi / 180.0
                } else {
                    break
                }
            }
            return value
        }

        private func primary() -> Double {
            guard i < tokens.count else { failed = true; return .nan }
            let t = tokens[i]
            i += 1
            switch t {
            case .num(let v): return v
            case .op("("):
                let v = expr()
                guard isOp(")") else { failed = true; return .nan }
                i += 1
                return v
            case .id(let name):
                if let c = constants[name] { return c }
                if functionNames.contains(name) {
                    guard isOp("(") else { failed = true; return .nan }
                    i += 1
                    var args = [expr()]
                    while !failed && isOp(",") {
                        i += 1
                        args.append(expr())
                    }
                    guard !failed, isOp(")") else { failed = true; return .nan }
                    i += 1
                    return applyFunction(name, args)
                }
                failed = true
                return .nan
            default:
                failed = true
                return .nan
            }
        }

        private func factorial(_ n: Double) -> Double {
            guard n.isFinite, n >= 0, n <= 170, floor(n) == n else { return .nan }
            var out = 1.0
            let limit = Int(n)
            if limit >= 2 {
                for k in 2...limit { out *= Double(k) }
            }
            return out
        }

        private func applyFunction(_ name: String, _ args: [Double]) -> Double {
            guard let x = args.first else { failed = true; return .nan }
            switch name {
            case "sqrt": return Foundation.sqrt(x)
            case "cbrt": return Foundation.cbrt(x)
            case "abs": return Swift.abs(x)
            case "sin": return Foundation.sin(x)
            case "cos": return Foundation.cos(x)
            case "tan": return Foundation.tan(x)
            case "asin": return Foundation.asin(x)
            case "acos": return Foundation.acos(x)
            case "atan": return Foundation.atan(x)
            case "sinh": return Foundation.sinh(x)
            case "cosh": return Foundation.cosh(x)
            case "tanh": return Foundation.tanh(x)
            case "ln": return Foundation.log(x)
            case "log":
                if args.count >= 2 { return Foundation.log(x) / Foundation.log(args[1]) }
                return Foundation.log10(x)
            case "log2": return Foundation.log2(x)
            case "log10": return Foundation.log10(x)
            case "exp": return Foundation.exp(x)
            case "floor": return Foundation.floor(x)
            case "ceil": return Foundation.ceil(x)
            case "round": return Foundation.round(x)
            case "min": return args.min() ?? .nan
            case "max": return args.max() ?? .nan
            case "pow":
                guard args.count >= 2 else { failed = true; return .nan }
                return Foundation.pow(x, args[1])
            default:
                failed = true
                return .nan
            }
        }
    }
}
