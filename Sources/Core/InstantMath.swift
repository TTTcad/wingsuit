import Foundation

/// A sum worked out on the Mac: what was understood of it, and what it comes to.
struct InstantSum: Equatable {
    /// As the answer shows it, such as “12 × 8” or “15% of 80”.
    let shown: String
    let value: Decimal
    /// False when the value was rounded, as for 10 ÷ 3.
    let isExact: Bool
    /// The sign of the money it is about, such as “$”.
    var currency: String?

    /// “12 × 8 = 96”, or with “≈” for a value that goes on and on.
    func text(_ format: InstantNumberFormat) -> String {
        let result = currency.map { format.money(value, $0) } ?? format.string(value)
        return "\(shown) \(isExact ? "=" : "≈") \(result)"
    }
}

/// Writes numbers the way the user's Mac does.
struct InstantNumberFormat {
    let locale: Locale
    let language: InstantLanguage

    /// `value` with its thousands apart, and at most ten digits after the point.
    func string(_ value: Decimal, digits: Int = 10) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = digits
        formatter.usesGroupingSeparator = true
        formatter.minusSign = "−"
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "\(value)"
    }

    /// “$8.10”, or “8,10 $” in French; whole amounts without cents.
    func money(_ value: Decimal, _ currency: String) -> String {
        var input = value, whole = Decimal()
        NSDecimalRound(&whole, &input, 0, .plain)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = whole == value ? 0 : 2
        formatter.maximumFractionDigits = 2
        let number = formatter.string(from: NSDecimalNumber(decimal: abs(value))) ?? "\(abs(value))"
        return (value < 0 ? "−" : "") + (language == .french ? "\(number)\u{00A0}\(currency)" : currency + number)
    }

    /// “15%”, or “15 %” in French.
    func percent(_ value: Decimal) -> String {
        string(value) + (language == .french ? "\u{00A0}%" : "%")
    }
}

/// Reads and works out sums, written or spoken: “12 times 8”, “15% of 80”, “(3 + 4) * 2”, “la racine carrée de 144”.
enum InstantMath {
    /// The sum `words` ask for, as a whole; nil if they are anything else. `isAsked`: they come after “what’s” or the
    /// like. Without that, only what is clearly a sum counts: “24/7” and “555-1234” are not.
    static func sum(_ words: ArraySlice<InstantWord>, in text: String, isAsked: Bool, format: InstantNumberFormat) -> InstantSum? {
        guard let (tokens, currency) = tokens(words, in: text, isAsked: isAsked), tokens.count >= 2, tokens.count <= 60 else { return nil }
        var parser = Parser(tokens: tokens)
        guard let node = parser.expression(), parser.isAtEnd, node.isWorthAsking, let isMoney = node.isMoney, let result = node.value(),
              abs(result.value) < Decimal(sign: .plus, exponent: 15, significand: 1) else { return nil }
        // Money goes to the cent.
        let (value, isShort) = rounded(result.value, decimals: isMoney ? 2 : nil)
        return InstantSum(shown: node.shown(format, currency: currency), value: value, isExact: result.isExact && isShort,
                          currency: isMoney ? currency : nil)
    }

    /// Which percent one number is of another: “20 is what percent of 80”.
    static func share(_ part: Decimal, of whole: Decimal, format: InstantNumberFormat) -> String? {
        guard whole != 0 else { return nil }
        let exact = part / whole * 100
        let (value, isShort) = rounded(exact, decimals: 2)
        let isExact = isShort && value * whole == part * 100
        let percent = format.percent(value)
        let numbers = (format.string(part), format.string(whole))
        switch format.language {
        case .english: return "\(numbers.0) is \(isExact ? "" : "about ")\(percent) of \(numbers.1)."
        case .french: return "\(numbers.0), c’est \(isExact ? "" : "environ ")\(percent) de \(numbers.1)."
        }
    }

    /// Values that go on are cut short: to four places, or four digits for small ones.
    static func rounded(_ value: Decimal, decimals: Int? = nil) -> (value: Decimal, isWhole: Bool) {
        var input = value, output = Decimal()
        let size = abs(NSDecimalNumber(decimal: value).doubleValue)
        // Short enough as it is.
        NSDecimalRound(&output, &input, decimals ?? 10, .plain)
        if output == value { return (output, true) }
        var places = decimals ?? 4
        if decimals == nil, size > 0, size < 1 { places = min(12, 3 - Int(floor(log10(size)))) }
        NSDecimalRound(&output, &input, places, .plain)
        return (output, false)
    }

    // MARK: Words

    fileprivate enum Token: Equatable {
        case number(Decimal)
        case money(Decimal)
        case plus, minus, times, divided, power
        case open, close
        case percent, of, off
        case squared, cubed
        case squareRoot, cubeRoot
        /// Half, a third, a quarter, or twice something.
        case part(String, Decimal, String)
    }

    /// Phrases, longest first, and what they stand for.
    private static let phrases: [([String], [Token])] = {
        let half = Token.part("half of", Decimal(string: "0.5")!, "la moitié de")
        let quarter = Token.part("a quarter of", Decimal(string: "0.25")!, "le quart de")
        let threeQuarters = Token.part("three quarters of", Decimal(string: "0.75")!, "les trois quarts de")
        let third = Token.part("a third of", Decimal(1) / 3, "le tiers de")
        let twoThirds = Token.part("two thirds of", Decimal(2) / 3, "les deux tiers de")
        let double = Token.part("twice", 2, "deux fois"), triple = Token.part("three times", 3, "trois fois")
        let table: [(String, [Token])] = [
            ("raised to the power of", [.power]), ("to the power of", [.power]), ("to the power", [.power]), ("multiplied by", [.times]),
            ("divided by", [.divided]), ("plus", [.plus]), ("minus", [.minus]), ("negative", [.minus]), ("take away", [.minus]),
            ("times", [.times]), ("over", [.divided]),
            ("x", [.times]), ("squared", [.squared]), ("cubed", [.cubed]), ("percent of", [.percent, .of]),
            ("per cent of", [.percent, .of]),
            ("percent off of", [.percent, .off]), ("percent off", [.percent, .off]), ("percent", [.percent]), ("per cent", [.percent]),
            ("percent tip on", [.percent, .of]), ("percent tax on", [.percent, .of]),
            ("square root of", [.squareRoot]), ("square root", [.squareRoot]), ("sqrt", [.squareRoot]),
            ("cube root of", [.cubeRoot]), ("cubic root of", [.cubeRoot]), ("root of", [.squareRoot]),
            ("half of", [half]), ("one half of", [half]), ("third of", [third]), ("one third of", [third]), ("two thirds of", [twoThirds]),
            ("quarter of", [quarter]), ("one quarter of", [quarter]), ("three quarters of", [threeQuarters]), ("double", [double]),
            ("twice", [double]),
            ("triple", [triple]),
            ("moins", [.minus]), ("fois", [.times]), ("multiplie par", [.times]), ("divise par", [.divided]), ("sur", [.divided]),
            ("au carre", [.squared]), ("au cube", [.cubed]), ("puissance", [.power]), ("exposant", [.power]), ("a la puissance", [.power]),
            ("pour cent de", [.percent, .of]), ("pourcent de", [.percent, .of]), ("percent de", [.percent, .of]),
            ("percent du", [.percent, .of]),
            ("pour cent", [.percent]), ("pourcent", [.percent]), ("percent de rabais sur", [.percent, .off]),
            ("pour cent de rabais sur", [.percent, .off]),
            ("percent de reduction sur", [.percent, .off]), ("pour cent de reduction sur", [.percent, .off]),
            ("racine carree de", [.squareRoot]), ("racine cubique de", [.cubeRoot]), ("racine de", [.squareRoot]),
            ("moitie de", [half]), ("tiers de", [third]), ("quart de", [quarter]), ("trois quarts de", [threeQuarters]),
            ("deux tiers de", [twoThirds]),
            ("double de", [double]), ("triple de", [triple]),
            ("+", [.plus]), ("-", [.minus]), ("*", [.times]), ("×", [.times]), ("÷", [.divided]), ("/", [.divided]), ("^", [.power]),
            ("(", [.open]), (")", [.close]), ("√", [.squareRoot]),
        ]
        return table.map { ($0.0.split(separator: " ").map(String.init), $0.1) }.sorted { $0.0.count > $1.0.count }
    }()

    /// Signs that make a sum of numbers without anyone asking for one.
    private static let clearSigns: Set<String> = [
        "+", "*", "×", "÷", "^", "√", "plus", "times", "multiplied", "divided", "minus", "percent", "squared", "cubed", "square",
        "cube", "cubic", "root", "x", "to", "raised",
        "half", "third", "two", "three", "deux", "trois", "double", "twice", "triple", "sqrt", "moins", "fois", "multiplie",
        "divise", "racine", "pourcent", "pour", "au", "a", "puissance", "exposant", "moitie", "tiers",
    ]
    /// What people write like a fraction and mean as a name.
    private static let notFractions: Set<String> = ["9/11", "24/7", "7/11", "4/20", "1/6", "7/7", "50/50"]
    private static let currencyWords = ["dollar": "$", "dollars": "$", "bucks": "$", "euro": "€", "euros": "€"]

    private static func tokens(_ words: ArraySlice<InstantWord>, in text: String, isAsked: Bool) -> (tokens: [Token], currency: String)? {
        var words = words
        var isClear = isAsked
        var currency = ""
        /// Two currencies don't go together.
        func isMoney(_ sign: String) -> Bool {
            if currency.isEmpty { currency = sign }
            return currency == sign
        }
        // “… =”, “… equals”
        if words.last?.key == "=" {
            words = words.dropLast()
            isClear = true
        }
        // “add 5 and 7”, “divide 10 by 4”: the sign comes first.
        if let turned = signFirst(words, in: text) { return (turned, currency) }

        var tokens: [Token] = []
        var index = words.startIndex
        while index < words.endIndex {
            let rest = words[index...]
            let word = rest[index]
            // “5 plus 3, times 2” may be 11 or 16.
            if word.gap >= .comma, index > words.startIndex { return nil }
            let match = phrases.first { phrase, _ in rest.count >= phrase.count && zip(rest, phrase).allSatisfy { $0.key == $1 } }
            if let (phrase, meaning) = match {
                // “What is 9/11”
                if phrase[0] == "/", !standsApart(word, in: text), let before = rest.startIndex > words.startIndex ? words[index - 1].key : nil,
                   index + 1 < words.endIndex, notFractions.contains("\(before)/\(words[index + 1].key)") { return nil }
                // “24/7”, “9-5”: only with spaces around, or once something says it is a sum. “10 sur 10” is a perfect score, and
                // “120 over 80” a blood pressure.
                if clearSigns.contains(phrase[0]) || (["/", "-"].contains(phrase[0]) && standsApart(word, in: text)) { isClear = true }
                tokens += meaning
                index += phrase.count
                continue
            }
            // “$45”, “45 $”, “45 dollars”
            if word.key == "$", let (value, count) = InstantNumbers.read(rest.dropFirst()) {
                guard isMoney(String(text[word.range])) else { return nil }
                tokens.append(.money(value))
                index += 1 + count
                continue
            }
            if let (value, count) = InstantNumbers.read(rest) {
                index += count
                if index < words.endIndex,
                   let sign = currencyWords[words[index].key] ?? (words[index].key == "$" ? String(text[words[index].range]) : nil) {
                    guard isMoney(sign) else { return nil }
                    tokens.append(.money(value))
                    index += 1
                } else {
                    tokens.append(.number(value))
                }
                continue
            }
            // “2 to the 10th power”, “3 to the fourth”
            if word.key == "to", rest.count >= 3, rest[index + 1].key == "the", let place = InstantNumbers.ordinal(rest[index + 2].key) {
                tokens += [.power, .number(Decimal(place))]
                index += 3
                if index < words.endIndex, words[index].key == "power" { index += 1 }
                isClear = true
                continue
            }
            // “the square root of”, “l’addition”
            guard ["the", "a", "la", "le", "l", "of", "and"].contains(word.key), word.key != "and" || tokens.isEmpty else { return nil }
            if word.key == "of" { tokens.append(.of) }
            index += 1
        }
        return isClear ? (tokens, currency) : nil
    }

    private static func signFirst(_ words: ArraySlice<InstantWord>, in text: String) -> [Token]? {
        guard let first = words.first?.key else { return nil }
        let signs: [String: (Token, Set<String>)] = [
            "add": (.plus, ["and", "to", "plus"]), "subtract": (.minus, ["from"]), "multiply": (.times, ["by", "and", "times"]),
            "divide": (.divided, ["by"]),
            "ajoute": (.plus, ["et", "a"]), "additionne": (.plus, ["et"]), "soustrais": (.minus, ["de"]),
            "multiplie": (.times, ["par"]), "divise": (.divided, ["par"]),
        ]
        guard let (sign, between) = signs[first], let (one, used) = InstantNumbers.read(words.dropFirst()) else { return nil }
        let rest = words.dropFirst(1 + used)
        guard let word = rest.first?.key, between.contains(word), let (other, usedToo) = InstantNumbers.read(rest.dropFirst()),
              rest.count == 1 + usedToo else { return nil }
        // “Subtract 3 from 10” is 10 - 3.
        return sign == .minus ? [.number(other), sign, .number(one)] : [.number(one), sign, .number(other)]
    }

    private static func standsApart(_ word: InstantWord, in text: String) -> Bool {
        guard word.range.lowerBound > text.startIndex, word.range.upperBound < text.endIndex else { return false }
        return text[text.index(before: word.range.lowerBound)].isWhitespace && text[word.range.upperBound].isWhitespace
    }

    // MARK: Working it out

    fileprivate indirect enum Node {
        case number(Decimal)
        case money(Decimal)
        case group(Node)
        case negative(Node)
        case plus(Node, Node), minus(Node, Node), times(Node, Node), divided(Node, Node), power(Node, Node)
        case percentOf(Decimal, Node), percentOff(Decimal, Node)
        /// “100 + 15%”: that much of it more, or less.
        case plusPercent(Node, Decimal), minusPercent(Node, Decimal)
        case percent(Decimal)
        case squareRoot(Node), cubeRoot(Node)
        case part(String, Decimal, String, Node)

        /// More than a number on its own.
        var isWorthAsking: Bool {
            switch self {
            case .number, .money, .percent: return false
            case .group(let inner), .negative(let inner): return inner.isWorthAsking
            default: return true
            }
        }

        /// Whether what comes out is money; nil when it makes no sense, as dollars times dollars.
        var isMoney: Bool? {
            switch self {
            case .number, .percent: return false
            case .money: return true
            case .group(let inner), .negative(let inner), .percentOf(_, let inner), .percentOff(_, let inner),
                 .plusPercent(let inner, _), .minusPercent(let inner, _),
                 .part(_, _, _, let inner): return inner.isMoney
            // “$20 + 5” is about dollars too.
            case .plus(let a, let b), .minus(let a, let b):
                guard let a = a.isMoney, let b = b.isMoney else { return nil }
                return a || b
            case .times(let a, let b):
                guard let a = a.isMoney, let b = b.isMoney, !(a && b) else { return nil }
                return a || b
            case .divided(let a, let b):
                guard let a = a.isMoney, let b = b.isMoney, a || !b else { return nil }
                return a && !b
            case .power(let a, let b):
                guard a.isMoney == false, b.isMoney == false else { return nil }
                return false
            case .squareRoot(let inner), .cubeRoot(let inner): return inner.isMoney == false ? false : nil
            }
        }

        /// A percentage of nothing in particular: “10% + 5%” may mean one thing or another.
        private var isBarePercent: Bool {
            if case .percent = self { return true }
            return false
        }

        /// Nil when there is no answer, as after dividing by zero.
        func value() -> (value: Decimal, isExact: Bool)? {
            func both(_ one: Node, _ other: Node, _ work: (Decimal, Decimal) -> (Decimal, Bool)?) -> (value: Decimal, isExact: Bool)? {
                guard let a = one.value(), let b = other.value(), let (value, isExact) = work(a.value, b.value), value.isFinite else { return nil }
                return (value, isExact && a.isExact && b.isExact)
            }
            switch self {
            case .percentOf(_, let whole) where whole.isBarePercent, .percentOff(_, let whole) where whole.isBarePercent,
                 .plusPercent(let whole, _) where whole.isBarePercent, .minusPercent(let whole, _) where whole.isBarePercent: return nil
            case .plus(let a, let b) where a.isBarePercent || b.isBarePercent,
                 .minus(let a, let b) where a.isBarePercent || b.isBarePercent: return nil
            case .number(let value), .money(let value): return (value, true)
            case .group(let inner): return inner.value()
            case .negative(let inner): return inner.value().map { (-$0.value, $0.isExact) }
            case .plus(let a, let b): return both(a, b) { ($0 + $1, true) }
            case .minus(let a, let b): return both(a, b) { ($0 - $1, true) }
            case .times(let a, let b): return both(a, b) { ($0 * $1, true) }
            case .divided(let a, let b):
                return both(a, b) { a, b in
                    guard b != 0 else { return nil }
                    let quotient = a / b
                    return (quotient, quotient * b == a)
                }
            case .power(let a, let b): return both(a, b, InstantMath.power)
            case .percentOf(let percent, let whole): return whole.value().map { ($0.value * percent / 100, $0.isExact) }
            case .percentOff(let percent, let whole): return whole.value().map { ($0.value * (100 - percent) / 100, $0.isExact) }
            case .plusPercent(let whole, let percent): return whole.value().map { ($0.value * (100 + percent) / 100, $0.isExact) }
            case .minusPercent(let whole, let percent): return whole.value().map { ($0.value * (100 - percent) / 100, $0.isExact) }
            case .percent(let percent): return (percent / 100, true)
            case .squareRoot(let inner):
                guard let (value, isExact) = inner.value(), value >= 0 else { return nil }
                let root = InstantMath.root(value, 2)
                return (root.0, root.1 && isExact)
            case .cubeRoot(let inner):
                guard let (value, isExact) = inner.value() else { return nil }
                let root = value < 0 ? InstantMath.root(-value, 3) : InstantMath.root(value, 3)
                return (value < 0 ? -root.0 : root.0, root.1 && isExact)
            case .part(_, let share, _, let whole):
                guard let (value, isExact) = whole.value() else { return nil }
                // A third is no decimal: worked out by dividing, 60 gives 20.
                if share > Decimal(string: "0.3")!, share < Decimal(string: "0.34")! {
                    return (value / 3, value / 3 * 3 == value && isExact)
                }
                if share > Decimal(string: "0.6")!, share < Decimal(string: "0.7")! {
                    return (value * 2 / 3, value * 2 / 3 * 3 == value * 2 && isExact)
                }
                return (value * share, isExact)
            }
        }

        func shown(_ format: InstantNumberFormat, currency: String) -> String {
            let isFrench = format.language == .french
            /// The parts are written the same way.
            func shown(_ node: Node) -> String { node.shown(format, currency: currency) }
            switch self {
            case .money(let value): return format.money(value, currency)
            case .number(let value): return value < 0 ? "(\(format.string(value)))" : format.string(value)
            case .group(let inner): return "(\(shown(inner)))"
            case .negative(let inner): return "−\(shown(inner))"
            case .plus(let a, let b): return "\(shown(a)) + \(shown(b))"
            case .minus(let a, let b): return "\(shown(a)) − \(shown(b))"
            case .times(let a, let b): return "\(shown(a)) × \(shown(b))"
            case .divided(let a, let b): return "\(shown(a)) ÷ \(shown(b))"
            case .power(let a, let b):
                if case .number(let value) = b {
                    if value == 2 { return shown(a) + "²" }
                    if value == 3 { return shown(a) + "³" }
                }
                return "\(shown(a))^\(shown(b))"
            case .percentOf(let percent, let whole):
                return "\(format.percent(percent)) \(isFrench ? "de" : "of") \(shown(whole))"
            case .percentOff(let percent, let whole):
                return "\(format.percent(percent)) \(isFrench ? "de rabais sur" : "off") \(shown(whole))"
            case .plusPercent(let whole, let percent): return "\(shown(whole)) + \(format.percent(percent))"
            case .minusPercent(let whole, let percent): return "\(shown(whole)) − \(format.percent(percent))"
            case .percent(let percent): return format.percent(percent)
            case .squareRoot(let inner): return "√" + shown(inner)
            case .cubeRoot(let inner): return "∛" + shown(inner)
            case .part(let english, _, let french, let whole): return "\(isFrench ? french : english) \(shown(whole))"
            }
        }
    }

    /// Whole powers are worked out exactly, as far as the digits go.
    fileprivate static func power(_ base: Decimal, _ exponent: Decimal) -> (Decimal, Bool)? {
        let whole = NSDecimalNumber(decimal: exponent).intValue
        if Decimal(whole) == exponent, abs(whole) <= 400 {
            if base == 0 { return whole > 0 ? (0, true) : nil }
            var value = Decimal(1)
            for _ in 0..<abs(whole) {
                value *= base
                guard value.isFinite, abs(value) < Decimal(sign: .plus, exponent: 37, significand: 1) else { return nil }
            }
            guard whole < 0 else { return (value, true) }
            guard value != 0 else { return nil }
            let turned = 1 / value
            return (turned, turned * value == 1)
        }
        let result = pow(NSDecimalNumber(decimal: base).doubleValue, NSDecimalNumber(decimal: exponent).doubleValue)
        guard result.isFinite, abs(result) < 1e15 else { return nil }
        return (tidy(result), false)
    }

    fileprivate static func root(_ value: Decimal, _ degree: Int) -> (Decimal, Bool) {
        let number = NSDecimalNumber(decimal: value).doubleValue
        let found = tidy(degree == 2 ? number.squareRoot() : cbrt(number))
        // The root of 144 is 12 exactly, whatever the arithmetic makes of it.
        var product = Decimal(1)
        for _ in 0..<degree { product *= found }
        return (found, product == value)
    }

    /// To twelve digits: what lies past them is only the arithmetic's.
    private static func tidy(_ value: Double) -> Decimal {
        Decimal(string: String(format: "%.12g", value), locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(value)
    }

    private struct Parser {
        let tokens: [Token]
        var index = 0
        var isAtEnd: Bool { index == tokens.count }

        init(tokens: [Token]) { self.tokens = tokens }

        private func peek(_ ahead: Int = 0) -> Token? { index + ahead < tokens.count ? tokens[index + ahead] : nil }

        private mutating func take(_ token: Token) -> Bool {
            guard peek() == token else { return false }
            index += 1
            return true
        }

        mutating func expression() -> Node? {
            guard var left = term() else { return nil }
            while let sign = peek(), sign == .plus || sign == .minus {
                index += 1
                // “100 + 15%”
                if case .number(let percent)? = peek(), peek(1) == .percent, peek(2) != .of, peek(2) != .off {
                    index += 2
                    left = sign == .plus ? .plusPercent(left, percent) : .minusPercent(left, percent)
                    continue
                }
                guard let right = term() else { return nil }
                left = sign == .plus ? .plus(left, right) : .minus(left, right)
            }
            return left
        }

        private mutating func term() -> Node? {
            guard var left = factor() else { return nil }
            while let sign = peek(), sign == .times || sign == .divided {
                index += 1
                guard let right = factor() else { return nil }
                left = sign == .times ? .times(left, right) : .divided(left, right)
            }
            return left
        }

        private mutating func factor() -> Node? {
            if take(.minus) { return factor().map { .negative($0) } }
            guard var base = primary() else { return nil }
            while true {
                if take(.squared) { base = .power(base, .number(2)) } else if take(.cubed) { base = .power(base, .number(3)) } else { break }
            }
            if take(.power) {
                guard let exponent = factor() else { return nil }
                return .power(base, exponent)
            }
            return base
        }

        private mutating func primary() -> Node? {
            guard let token = peek() else { return nil }
            index += 1
            switch token {
            case .money(let value): return .money(value)
            case .number(let value):
                guard take(.percent) else { return .number(value) }
                if take(.of) { return factor().map { .percentOf(value, $0) } }
                if take(.off) { return factor().map { .percentOff(value, $0) } }
                return .percent(value)
            case .open:
                guard let inner = expression(), take(.close) else { return nil }
                return .group(inner)
            case .squareRoot:
                _ = take(.of)
                return factor().map { .squareRoot($0) }
            case .cubeRoot:
                _ = take(.of)
                return factor().map { .cubeRoot($0) }
            case .part(let english, let share, let french):
                return factor().map { .part(english, share, french, $0) }
            default:
                return nil
            }
        }
    }
}

// MARK: - Units

/// A length, a weight or the like, in another unit.
struct InstantConversion: Equatable {
    /// How many of a unit, as they were said: “5 foot 10” is five feet, and ten inches.
    struct Amount: Equatable {
        let whole: Decimal
        let inches: Decimal

        init(_ whole: Decimal, inches: Decimal = 0) {
            self.whole = whole
            self.inches = inches
        }
    }

    let from: InstantUnit
    let to: InstantUnit
    let amount: Amount

    /// Nil when one can't be made of the other. `region`: see `InstantUnit.read`.
    init?(_ amount: Amount, from: InstantUnit, to: InstantUnit, region: String) {
        // Ounces of something measured by volume are fluid ounces: “how many ounces are in a cup”.
        let from = from.id == "oz" && to.kind == .volume ? InstantUnit.fluidOunce(region: region) ?? from : from
        let to = to.id == "oz" && from.kind == .volume ? InstantUnit.fluidOunce(region: region) ?? to : to
        guard from.kind == to.kind, from != to else { return nil }
        self.from = from
        self.to = to
        self.amount = amount
    }

    /// The result as it comes out, before it is rounded.
    private var converted: Double {
        let value = NSDecimalNumber(decimal: amount.whole).doubleValue + NSDecimalNumber(decimal: amount.inches).doubleValue / 12
        return (value * from.factor + from.offset - to.offset) / to.factor
    }

    /// Nil when what comes out is no number to show.
    func result() -> Decimal? {
        let converted = converted
        guard converted.isFinite, abs(converted) < 1e15 else { return nil }
        // Three places after the point, or three digits for small ones: more says nothing about a cup or a mile.
        let size = abs(converted)
        let places = size >= 100 ? 1 : size >= 1 || size == 0 ? 2 : min(9, 3 - Int(floor(log10(size))))
        let posix = Locale(identifier: "en_US_POSIX")
        var input = Decimal(string: String(format: "%.12g", converted), locale: posix) ?? Decimal(converted), output = Decimal()
        NSDecimalRound(&output, &input, places, .plain)
        return output
    }

    /// “5 miles is 8.05 kilometers.”
    func text(_ format: InstantNumberFormat) -> String? {
        guard let result = result() else { return nil }
        var start = from.shown(amount.whole, format), end = to.shown(result, format)
        if amount.inches != 0, let inch = InstantUnit.named("in") {
            start += (format.language == .french ? " et " : " ") + inch.shown(amount.inches, format)
        }
        // Someone's height, say: feet and inches are what people think in.
        if to.id == "ft", ["mm", "cm", "m"].contains(from.id), (1..<10).contains(converted) {
            let inches = Int((converted * 12).rounded())
            end += " (\(inches / 12)′\u{00A0}\(inches % 12)″)"
        }
        switch format.language {
        case .english: return "\(start) is \(end)."
        case .french: return "\(start), c’est \(end)."
        }
    }
}

struct InstantUnit: Equatable {
    enum Kind: String { case length, weight, volume, temperature, speed, area, time, data, energy, pressure, angle }

    let id: String
    let kind: Kind
    /// How many of the kind's basic unit one is, and where its zero is: a degree Fahrenheit is 5/9 of a kelvin, from 255.37.
    let factor: Double
    var offset = 0.0
    /// One of them, and several: in English, then in French.
    let one: String, many: String, oneInFrench: String, manyInFrench: String

    func shown(_ amount: Decimal, _ format: InstantNumberFormat) -> String {
        // Degrees and the like stand close to their number.
        let isSymbol = one.hasPrefix("°")
        let number = format.string(amount)
        if isSymbol { return number + (format.language == .french ? "\u{00A0}" : "") + one }
        switch format.language {
        case .english: return "\(number) \(abs(amount) == 1 ? one : many)"
        // French counts from two: “1,5 mètre”.
        case .french: return "\(number) \(abs(amount) < 2 ? oneInFrench : manyInFrench)"
        }
    }

    /// The unit `words` start with, and how many of them it takes up; the longest name wins. `region`: a pint or a gallon
    /// isn't the same everywhere.
    static func read(_ words: ArraySlice<InstantWord>, region: String) -> (unit: InstantUnit, count: Int)? {
        for count in stride(from: min(4, words.count), through: 1, by: -1) {
            let key = words.prefix(count).map(\.key).joined(separator: " ")
            guard let id = byName[key] else { continue }
            if imperialRegions.contains(region), let imperial = byID[id + " uk"] { return (imperial, count) }
            return byID[id].map { ($0, count) }
        }
        return nil
    }

    /// By its identifier in the table below.
    static func named(_ id: String) -> InstantUnit? { byID[id] }

    static func fluidOunce(region: String) -> InstantUnit? { byID[imperialRegions.contains(region) ? "floz uk" : "floz"] }

    private static let imperialRegions: Set<String> = ["GB", "IE"]

    private static let byID: [String: InstantUnit] = Dictionary(uniqueKeysWithValues: table.map { ($0.0.id, $0.0) })
    private static let byName: [String: String] = {
        var names: [String: String] = [:]
        for (unit, all) in table where !unit.id.hasSuffix(" uk") {
            for name in all.split(separator: "|") where names[String(name)] == nil { names[String(name)] = unit.id }
        }
        return names
    }()

    private static func unit(_ kind: Kind, _ id: String, _ factor: Double, _ english: String, _ french: String, offset: Double = 0) -> InstantUnit {
        let inEnglish = english.split(separator: "|").map(String.init), inFrench = french.split(separator: "|").map(String.init)
        return InstantUnit(id: id, kind: kind, factor: factor, offset: offset, one: inEnglish[0], many: inEnglish.last ?? inEnglish[0],
                           oneInFrench: inFrench[0], manyInFrench: inFrench.last ?? inFrench[0])
    }

    private static let table: [(InstantUnit, String)] = [
        // In meters.
        (unit(.length, "mm", 0.001, "millimeter|millimeters", "millimètre|millimètres"),
         "mm|millimeter|millimeters|millimetre|millimetres"),
        (unit(.length, "cm", 0.01, "centimeter|centimeters", "centimètre|centimètres"), "cm|centimeter|centimeters|centimetre|centimetres"),
        (unit(.length, "m", 1, "meter|meters", "mètre|mètres"), "m|meter|meters|metre|metres"),
        (unit(.length, "km", 1000, "kilometer|kilometers", "kilomètre|kilomètres"), "km|kms|kilometer|kilometers|kilometre|kilometres"),
        (unit(.length, "in", 0.0254, "inch|inches", "pouce|pouces"), "inch|inches|in|pouce|pouces|po"),
        (unit(.length, "ft", 0.3048, "foot|feet", "pied|pieds"), "ft|foot|feet|pied|pieds"),
        (unit(.length, "yd", 0.9144, "yard|yards", "verge|verges"), "yd|yds|yard|yards|verge|verges"),
        (unit(.length, "mi", 1609.344, "mile|miles", "mille|milles"), "mi|mile|miles|milles"),
        (unit(.length, "nmi", 1852, "nautical mile|nautical miles", "mille marin|milles marins"),
         "nautical mile|nautical miles|mille marin|milles marins|nmi"),
        // In kilograms.
        (unit(.weight, "mg", 0.000_001, "milligram|milligrams", "milligramme|milligrammes"),
         "mg|milligram|milligrams|milligramme|milligrammes"),
        (unit(.weight, "g", 0.001, "gram|grams", "gramme|grammes"), "g|gram|grams|gramme|grammes"),
        (unit(.weight, "kg", 1, "kilogram|kilograms", "kilogramme|kilogrammes"),
         "kg|kgs|kilo|kilos|kilogram|kilograms|kilogramme|kilogrammes"),
        (unit(.weight, "t", 1000, "metric ton|metric tons", "tonne|tonnes"), "tonne|tonnes|metric ton|metric tons"),
        (unit(.weight, "oz", 0.028_349_523_125, "ounce|ounces", "once|onces"), "oz|ounce|ounces|once|onces"),
        (unit(.weight, "lb", 0.453_592_37, "pound|pounds", "livre|livres"), "lb|lbs|pound|pounds|livre|livres"),
        (unit(.weight, "st", 6.350_293_18, "stone|stone", "stone|stones"), "stone|stones"),
        (unit(.weight, "ton", 907.184_74, "US ton|US tons", "tonne américaine|tonnes américaines"),
         "ton|tons|us ton|us tons|short ton|short tons"),
        // In liters.
        (unit(.volume, "ml", 0.001, "milliliter|milliliters", "millilitre|millilitres"),
         "ml|milliliter|milliliters|millilitre|millilitres"),
        (unit(.volume, "cl", 0.01, "centiliter|centiliters", "centilitre|centilitres"), "cl|centiliter|centiliters|centilitre|centilitres"),
        (unit(.volume, "dl", 0.1, "deciliter|deciliters", "décilitre|décilitres"), "dl|deciliter|deciliters|decilitre|decilitres"),
        (unit(.volume, "l", 1, "liter|liters", "litre|litres"), "l|liter|liters|litre|litres"),
        (unit(.volume, "m3", 1000, "cubic meter|cubic meters", "mètre cube|mètres cubes"),
         "cubic meter|cubic meters|cubic metre|cubic metres|metre cube|metres cubes"),
        (unit(.volume, "tsp", 0.004_928_921_593_75, "teaspoon|teaspoons", "cuillère à thé|cuillères à thé"),
         "tsp|teaspoon|teaspoons|cuillere a the|cuilleres a the|cuillere a cafe|cuilleres a cafe"),
        (unit(.volume, "tbsp", 0.014_786_764_781_25, "tablespoon|tablespoons", "cuillère à soupe|cuillères à soupe"),
         "tbsp|tablespoon|tablespoons|cuillere a soupe|cuilleres a soupe"),
        (unit(.volume, "floz", 0.029_573_529_562_5, "fluid ounce|fluid ounces", "once liquide|onces liquides"),
         "fl oz|fluid ounce|fluid ounces|once liquide|onces liquides"),
        (unit(.volume, "cup", 0.236_588_236_5, "cup|cups", "tasse|tasses"), "cup|cups|tasse|tasses"),
        (unit(.volume, "pint", 0.473_176_473, "pint|pints", "pinte|pintes"), "pt|pint|pints|pinte|pintes"),
        (unit(.volume, "quart", 0.946_352_946, "quart|quarts", "quart|quarts"), "qt|quart|quarts"),
        (unit(.volume, "gallon", 3.785_411_784, "gallon|gallons", "gallon|gallons"), "gal|gallon|gallons"),
        (unit(.volume, "floz uk", 0.028_413_062_5, "fluid ounce|fluid ounces", "once liquide|onces liquides"), ""),
        (unit(.volume, "pint uk", 0.568_261_25, "pint|pints", "pinte|pintes"), ""),
        (unit(.volume, "quart uk", 1.136_522_5, "quart|quarts", "quart|quarts"), ""),
        (unit(.volume, "gallon uk", 4.546_09, "gallon|gallons", "gallon|gallons"), ""),
        // In kelvins.
        (unit(.temperature, "c", 1, "°C", "°C", offset: 273.15),
         "c|celsius|degrees celsius|degree celsius|degrees c|centigrade|degrees centigrade|degres celsius|degre celsius|degres c"),
        (unit(.temperature, "f", 5.0 / 9, "°F", "°F", offset: 459.67 * 5 / 9),
         "f|fahrenheit|degrees fahrenheit|degree fahrenheit|degrees f|degres fahrenheit|degre fahrenheit|degres f|farenheit"),
        (unit(.temperature, "k", 1, "kelvin|kelvins", "kelvin|kelvins"), "kelvin|kelvins"),
        // In meters per second.
        (unit(.speed, "kmh", 1 / 3.6, "kilometer per hour|kilometers per hour", "kilomètre à l’heure|kilomètres à l’heure"),
         "km h|kmh|kph|km / h|kilometers per hour|kilometer per hour|kilometres per hour|kilometre per hour|kilometres heure|kilometre heure|kilometres a l heure|kilometres par heure"),
        (unit(.speed, "mph", 0.447_04, "mile per hour|miles per hour", "mille à l’heure|milles à l’heure"),
         "mph|miles per hour|mile per hour|miles an hour|mi / h|milles a l heure"),
        (unit(.speed, "ms", 1, "meter per second|meters per second", "mètre par seconde|mètres par seconde"),
         "m / s|meters per second|meter per second|metres per second|metre per second|metres par seconde|metre par seconde"),
        (unit(.speed, "knot", 0.514_444_444_444, "knot|knots", "nœud|nœuds"), "knot|knots|noeud|noeuds"),
        // In square meters.
        (unit(.area, "m2", 1, "square meter|square meters", "mètre carré|mètres carrés"),
         "m squared|square meter|square meters|square metre|square metres|sq m|metre carre|metres carres"),
        (unit(.area, "km2", 1_000_000, "square kilometer|square kilometers", "kilomètre carré|kilomètres carrés"),
         "km squared|square kilometer|square kilometers|square kilometre|square kilometres|sq km|kilometre carre|kilometres carres"),
        (unit(.area, "ft2", 0.092_903_04, "square foot|square feet", "pied carré|pieds carrés"),
         "ft squared|square foot|square feet|sq ft|sqft|pied carre|pieds carres"),
        (unit(.area, "mi2", 2_589_988.110_336, "square mile|square miles", "mille carré|milles carrés"),
         "square mile|square miles|sq mi|mille carre|milles carres"),
        (unit(.area, "acre", 4046.856_422_4, "acre|acres", "acre|acres"), "acre|acres"),
        (unit(.area, "ha", 10_000, "hectare|hectares", "hectare|hectares"), "ha|hectare|hectares"),
        // In seconds.
        (unit(.time, "s", 1, "second|seconds", "seconde|secondes"), "s|sec|secs|second|seconds|seconde|secondes"),
        (unit(.time, "min", 60, "minute|minutes", "minute|minutes"), "min|mins|mn|minute|minutes"),
        (unit(.time, "h", 3600, "hour|hours", "heure|heures"), "h|hr|hrs|hour|hours|heure|heures"),
        (unit(.time, "d", 86_400, "day|days", "jour|jours"), "day|days|jour|jours"),
        (unit(.time, "wk", 604_800, "week|weeks", "semaine|semaines"), "week|weeks|wk|wks|semaine|semaines"),
        // In bytes.
        (unit(.data, "b", 1, "byte|bytes", "octet|octets"), "byte|bytes|octet|octets"),
        (unit(.data, "kb", 1e3, "kilobyte|kilobytes", "kilooctet|kilooctets"), "kb|kilobyte|kilobytes|ko|kilooctet|kilooctets"),
        (unit(.data, "mb", 1e6, "megabyte|megabytes", "mégaoctet|mégaoctets"), "mb|megabyte|megabytes|meg|megs|mo|megaoctet|megaoctets"),
        (unit(.data, "gb", 1e9, "gigabyte|gigabytes", "gigaoctet|gigaoctets"), "gb|gig|gigs|gigabyte|gigabytes|go|gigaoctet|gigaoctets"),
        (unit(.data, "tb", 1e12, "terabyte|terabytes", "téraoctet|téraoctets"), "tb|terabyte|terabytes|to|teraoctet|teraoctets"),
        // In joules.
        (unit(.energy, "j", 1, "joule|joules", "joule|joules"), "j|joule|joules"),
        (unit(.energy, "kj", 1000, "kilojoule|kilojoules", "kilojoule|kilojoules"), "kj|kilojoule|kilojoules"),
        // What food labels call a calorie is a thousand of those in physics: the word alone may be either, and is for Claude.
        (unit(.energy, "cal", 4.184, "cal", "cal"), "cal"),
        (unit(.energy, "kcal", 4184, "kcal", "kcal"), "kcal|kilocalorie|kilocalories|food calorie|food calories"),
        (unit(.energy, "kwh", 3_600_000, "kilowatt-hour|kilowatt-hours", "kilowattheure|kilowattheures"),
         "kwh|kilowatt hour|kilowatt hours|kilowattheure|kilowattheures"),
        // In pascals.
        (unit(.pressure, "kpa", 1000, "kilopascal|kilopascals", "kilopascal|kilopascals"), "kpa|kilopascal|kilopascals"),
        (unit(.pressure, "psi", 6894.757_293_168, "psi", "psi"), "psi|pounds per square inch"),
        (unit(.pressure, "bar", 100_000, "bar|bars", "bar|bars"), "bar|bars"),
        (unit(.pressure, "atm", 101_325, "atmosphere|atmospheres", "atmosphère|atmosphères"), "atm|atmosphere|atmospheres"),
        // In radians.
        (unit(.angle, "deg", Double.pi / 180, "degree|degrees", "degré|degrés"), "degrees|degree|deg|degre|degres"),
        (unit(.angle, "rad", 1, "radian|radians", "radian|radians"), "rad|radian|radians"),
    ]
}
