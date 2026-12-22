import Foundation

/// Reads numbers and lengths of time, written in digits or in words, in English and French.
enum InstantNumbers {
    /// The number `words` start with, and how many of them it takes up; nil if they start with none.
    /// The longest reading wins: “twenty five” is 25, “quatre-vingt-dix” is 90, “three point one four” is 3.14.
    static func read(_ words: ArraySlice<InstantWord>) -> (value: Decimal, count: Int)? {
        let keys = words.prefix(16).map(\.key)
        guard !keys.isEmpty else { return nil }
        if let first = digits(keys[0]) {
            // “1 000”, as French writes it.
            var written = keys[0]
            var count = 1
            if (1...3).contains(written.count), written.allSatisfy(\.isNumber) {
                while count < keys.count, keys[count].count == 3, keys[count].allSatisfy(\.isNumber), words[words.startIndex + count].gap == .none {
                    written += keys[count]
                    count += 1
                }
            }
            var value = count > 1 ? Decimal(string: written) ?? first : first
            // “5 million”
            if count < keys.count, let scale = bigScales[keys[count]] {
                value *= scale
                count += 1
            }
            return (value, count)
        }
        let candidates = [english(keys), french(keys)].compactMap { $0 }
        return candidates.max { $0.count < $1.count }
    }

    /// A number in digits: “30”, “3.5”, “1,000”, or “3,5” as French writes it. Not a time such as “10:30”. Three digits after
    /// a comma are thousands here: where the comma is the decimal mark, see `withPoint`.
    static func digits(_ word: String) -> Decimal? {
        guard let first = word.first, first.isASCII, first.isNumber, word.count <= 20,
              word.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }) else { return nil }
        let points = word.filter { $0 == "." }.count
        let commas = word.split(separator: ",", omittingEmptySubsequences: false)
        guard points <= 1 else { return nil }
        if commas.count > 1 {
            // Thousands come in threes: “1,234,567”. A single comma with anything else after it is a decimal one.
            let whole = commas.dropFirst().enumerated().allSatisfy { index, part in
                let digits = index == commas.count - 2 ? part.prefix { $0 != "." } : part
                return digits.count == 3 && digits.allSatisfy(\.isNumber)
            }
            if whole, (1...3).contains(commas[0].count), commas[0] != "0" { return Decimal(string: word.replacingOccurrences(of: ",", with: "")) }
            guard commas.count == 2, points == 0, !commas[1].isEmpty else { return nil }
            return Decimal(string: word.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
        }
        return Decimal(string: word, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// “1,125” with a point for its comma, for where the comma is the decimal mark: “1.125”. Nil for a number that can be read
    /// only one way, such as “3,5” and “1,234,567”.
    static func withPoint(_ word: String) -> String? {
        let parts = word.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...3).contains(parts[0].count), parts[1].count == 3,
              parts.allSatisfy({ part in part.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        return parts.joined(separator: ".")
    }

    /// “First”, “2nd”, “troisième”: which one, from 1 on.
    static func ordinal(_ key: String) -> Int? {
        if let known = ordinals[key] { return known }
        for ending in ["st", "nd", "rd", "th", "er", "ere", "e", "eme", "ieme", "nde"] where key.hasSuffix(ending) {
            if let number = Int(key.dropLast(ending.count)), number > 0, number < 1000 { return number }
        }
        return nil
    }

    private static let ordinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
        "premier": 1, "premiere": 1, "deuxieme": 2, "seconde": 2, "troisieme": 3, "quatrieme": 4, "cinquieme": 5, "sixieme": 6,
        "septieme": 7, "huitieme": 8, "neuvieme": 9, "dixieme": 10,
    ]

    private static let bigScales: [String: Decimal] = [
        "thousand": 1000, "million": 1_000_000, "billion": 1_000_000_000, "trillion": 1_000_000_000_000,
        "mille": 1000, "millions": 1_000_000, "milliard": 1_000_000_000, "milliards": 1_000_000_000,
    ]

    // MARK: English

    private static let englishSmall: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
        "nineteen": 19,
    ]
    private static let englishTens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    private static func english(_ keys: [String]) -> (value: Decimal, count: Int)? {
        /// Below a hundred.
        func small(_ index: Int) -> (Int, Int)? {
            guard index < keys.count else { return nil }
            if let tens = englishTens[keys[index]] {
                if index + 1 < keys.count, let ones = englishSmall[keys[index + 1]], (1...9).contains(ones) { return (tens + ones, 2) }
                return (tens, 1)
            }
            return englishSmall[keys[index]].map { ($0, 1) }
        }
        /// Below a thousand: “two hundred and five”, “a hundred”.
        func group(_ index: Int) -> (Int, Int)? {
            var hundreds = 0, count = 0
            if index < keys.count, keys[index] == "hundred" {
                (hundreds, count) = (1, 1)
            } else if index + 1 < keys.count, keys[index] == "a", keys[index + 1] == "hundred" {
                (hundreds, count) = (1, 2)
            } else if let (first, used) = small(index) {
                guard index + used < keys.count, keys[index + used] == "hundred", (1...19).contains(first) else { return (first, used) }
                (hundreds, count) = (first, used + 1)
            } else {
                return nil
            }
            if let (rest, used) = small(index + count) { return (hundreds * 100 + rest, count + used) }
            if index + count < keys.count, keys[index + count] == "and", let (rest, used) = small(index + count + 1) {
                return (hundreds * 100 + rest, count + 1 + used)
            }
            return (hundreds * 100, count)
        }

        var total = Decimal(0), index = 0
        if keys.count > 1, keys[0] == "a", ["thousand", "million", "billion"].contains(keys[1]), let scale = bigScales[keys[1]] {
            total = scale
            index = 2
        }
        while let (value, used) = group(index) {
            let after = index + used
            if after < keys.count, let scale = bigScales[keys[after]] {
                total += Decimal(value) * scale
                index = after + 1
                // “two thousand and five”
                if index < keys.count, keys[index] == "and", group(index + 1) != nil { index += 1 }
                continue
            }
            total += Decimal(value)
            index = after
            break
        }
        guard index > 0 else { return nil }
        return withDecimals(total, keys, index, mark: "point") { englishSmall[$0].flatMap { $0 < 10 ? $0 : nil } }
    }

    // MARK: French

    private static let frenchSmall: [String: Int] = [
        "zero": 0, "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9, "dix": 10,
        "onze": 11, "douze": 12, "treize": 13, "quatorze": 14, "quinze": 15, "seize": 16,
    ]
    private static let frenchTens: [String: Int] = [
        "vingt": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60, "septante": 70, "huitante": 80, "octante": 80,
        "nonante": 90,
    ]

    private static func french(_ keys: [String]) -> (value: Decimal, count: Int)? {
        func at(_ index: Int) -> String { index < keys.count ? keys[index] : "" }
        /// From 1 to 19: “dix-sept” is two words.
        func teen(_ index: Int) -> (Int, Int)? {
            guard let value = frenchSmall[at(index)] else { return nil }
            if value == 10, let ones = frenchSmall[at(index + 1)], (7...9).contains(ones) { return (10 + ones, 2) }
            return (value, 1)
        }
        /// Below a hundred: “quatre-vingt-dix-sept”, “soixante et onze”.
        func small(_ index: Int) -> (Int, Int)? {
            if at(index) == "quatre", ["vingt", "vingts"].contains(at(index + 1)) {
                if let (rest, used) = teen(index + 2), rest > 0 { return (80 + rest, 2 + used) }
                return (80, 2)
            }
            if let tens = frenchTens[at(index)] {
                let isSixty = tens == 60
                let and = at(index + 1) == "et" ? 1 : 0
                if let (rest, used) = teen(index + 1 + and), rest > 0, isSixty ? rest < 20 : rest < 10,
                   and == 0 || rest == 1 || rest == 11 { return (tens + rest, 1 + and + used) }
                return (tens, 1)
            }
            return teen(index)
        }
        func group(_ index: Int) -> (Int, Int)? {
            var hundreds = 0, count = 0
            if ["cent", "cents"].contains(at(index)) {
                (hundreds, count) = (1, 1)
            } else if let (first, used) = small(index) {
                guard ["cent", "cents"].contains(at(index + used)), (2...9).contains(first) else { return (first, used) }
                (hundreds, count) = (first, used + 1)
            } else {
                return nil
            }
            if let (rest, used) = small(index + count), rest > 0 { return (hundreds * 100 + rest, count + used) }
            return (hundreds * 100, count)
        }

        var total = Decimal(0), index = 0
        while true {
            // “mille” stands on its own for a thousand.
            if at(index) == "mille" {
                total += 1000
                index += 1
                continue
            }
            guard let (value, used) = group(index) else { break }
            let after = index + used
            if after < keys.count, let scale = bigScales[keys[after]] {
                total += Decimal(value) * scale
                index = after + 1
                continue
            }
            total += Decimal(value)
            index = after
            break
        }
        guard index > 0 else { return nil }
        // “trois virgule quatorze” is 3.14.
        if at(index) == "virgule", let (rest, used) = small(index + 1) {
            let digits = String(rest)
            if let value = Decimal(string: "\(total).\(digits)", locale: Locale(identifier: "en_US_POSIX")) { return (value, index + 1 + used) }
        }
        return (total, index)
    }

    /// “Point one four” after a number: a digit for each word, or digits.
    private static func withDecimals(_ whole: Decimal, _ keys: [String], _ index: Int, mark: String,
                                     digit: (String) -> Int?) -> (value: Decimal, count: Int) {
        guard index + 1 < keys.count, keys[index] == mark else { return (whole, index) }
        var written = "", next = index + 1
        while next < keys.count, written.count < 12 {
            if let value = digit(keys[next]) {
                written += String(value)
            } else if keys[next].allSatisfy({ $0.isASCII && $0.isNumber }) {
                written += keys[next]
            } else {
                break
            }
            next += 1
        }
        guard !written.isEmpty, let value = Decimal(string: "\(whole).\(written)", locale: Locale(identifier: "en_US_POSIX")) else {
            return (whole, index)
        }
        return (value, next)
    }

    // MARK: Lengths of time

    private static let unitSeconds: [String: Double] = [
        "s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1, "seconde": 1, "secondes": 1,
        "min": 60, "mins": 60, "mn": 60, "minute": 60, "minutes": 60,
        "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600, "heure": 3600, "heures": 3600,
    ]

    /// The length of time `words` start with, in seconds, and how many of them it takes up: “5 minutes”, “an hour and a half”,
    /// “1 hour 30 minutes”, “2h30”, “half an hour”, “une demi-heure”, “trois quarts d’heure”.
    static func duration(_ words: ArraySlice<InstantWord>) -> (seconds: Double, count: Int)? {
        let keys = words.prefix(16).map(\.key)
        func at(_ index: Int) -> String { index >= 0 && index < keys.count ? keys[index] : "" }
        func matches(_ phrase: [String], at index: Int) -> Bool { keys.dropFirst(index).starts(with: phrase) }

        // Lengths that go by a name.
        let named: [([String], Double)] = [
            (["half", "an", "hour"], 1800), (["a", "half", "hour"], 1800), (["half", "a", "hour"], 1800), (["half", "hour"], 1800),
            (["a", "quarter", "of", "an", "hour"], 900), (["quarter", "of", "an", "hour"], 900), (["a", "quarter", "hour"], 900),
            (["three", "quarters", "of", "an", "hour"], 2700), (["half", "a", "minute"], 30), (["a", "half", "minute"], 30),
            (["une", "demi", "heure"], 1800), (["demi", "heure"], 1800), (["une", "demie", "heure"], 1800),
            (["un", "quart", "d", "heure"], 900), (["quart", "d", "heure"], 900), (["trois", "quarts", "d", "heure"], 2700),
            (["une", "demi", "minute"], 30), (["a", "couple", "of", "minutes"], 120), (["a", "minute", "and", "a", "half"], 90),
        ]
        if let (phrase, seconds) = named.first(where: { matches($0.0, at: 0) }) { return (seconds, phrase.count) }

        var total = 0.0, index = 0, lastUnit = Double.infinity
        while index < keys.count {
            // “… and 30 minutes”
            var start = index
            if index > 0, ["and", "et"].contains(at(index)) { start += 1 }
            var amount: Double, used: Int
            if ["a", "an"].contains(at(start)), unitSeconds[at(start + 1)] != nil, at(start + 1).count > 1 {
                (amount, used) = (1, 1)
            } else if let (value, count) = read(words.dropFirst(start)) {
                (amount, used) = (NSDecimalNumber(decimal: value).doubleValue, count)
            } else {
                break
            }
            // “two and a half hours”
            if matches(["and", "a", "half"], at: start + used), unitSeconds[at(start + used + 3)] != nil {
                amount += 0.5
                used += 3
            }
            guard let unit = unitSeconds[at(start + used)] else {
                // “2 h 30”: the minutes go without saying.
                if index > 0, start == index, lastUnit == 3600, amount < 60, amount == amount.rounded() {
                    total += amount * 60
                    index = start + used
                }
                break
            }
            // From long to short: “30 minutes 1 hour” is no length anyone says.
            guard unit < lastUnit, amount >= 0, amount < 100_000 else { break }
            total += amount * unit
            lastUnit = unit
            index = start + used + 1
            if matches(["and", "a", "half"], at: index) {
                total += unit / 2
                index += 3
                break
            }
            if matches(["et", "demie"], at: index) || matches(["et", "demi"], at: index) {
                total += unit / 2
                index += 2
                break
            }
            if unit == 3600, matches(["et", "quart"], at: index) {
                total += 900
                index += 2
                break
            }
        }
        guard index > 0, total > 0 else { return nil }
        return (total, index)
    }
}
