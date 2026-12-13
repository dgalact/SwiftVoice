import Foundation

/// Rewrites Russian and Ukrainian numbers spoken as words into digits:
/// "двести тридцать пять" → "235", "двадцати пяти тысяч" → "25000",
/// "две тысячи двадцать шестой" → "2026-й", "двадцать пятое мая" → "25 мая",
/// "20 тысяч пятьсот" (Whisper) → "20500".
///
/// Parakeet v3 writes numbers as words, and FluidAudio's inverse text
/// normalization has no Russian or Ukrainian. This is a small rule-based
/// converter, deliberately conservative — when in doubt the words stay:
/// - a lone 0–9 stays a word unless a unit follows ("пять процентов" →
///   "5 процентов"); a lone "один"/"одна" always stays ("на одном этаже");
/// - a lone "тысяча"/"миллион" stays a word ("тысячи людей"), and only the
///   singular "тысяча"/"тысячу" can start a number ("тысяч пять" is an estimate);
/// - an ordinal is converted only as the singular end of a compound number
///   ("двадцать пятый" → "25-й"); "первый", "двадцать первых" stay words;
/// - two numbers next to each other ("два три дня", "две-три тысячи",
///   "двадцать двадцать") stay words: they are a range or a list;
/// - words in capitals ("СТО") and a lone "сорока" (magpie) stay words;
/// - words joined by anything but spaces (comma, hyphen) are separate numbers.
enum NumberNormalizer {
    static func normalize(_ text: String) -> String {
        let tokens = tokenize(text)
        guard tokens.contains(where: startsNumber) else { return text }

        // Pass 1: find the number phrases.
        var segments: [Segment] = []
        var index = 0
        while index < tokens.count {
            guard startsNumber(tokens[index]) else {
                index += 1
                continue
            }
            // "20 тысяч пятьсот": digits written by the recognizer start the number.
            var seed: Seed?
            if index > 0, lexicon[key(tokens[index].text)]?.1 == .multiplier {
                seed = trailingDigits(tokens[index - 1].text)
            }
            let phrase = parsePhrase(tokens, from: index, seed: seed?.value)
            segments.append(Segment(start: index, phrase: phrase, seed: seed))
            index = phrase.endIndex
        }

        // Pass 2: numbers right next to each other are a range or a list.
        var keepWords = Array(repeating: false, count: segments.count)
        for k in segments.indices.dropLast() {
            let gapIndex = segments[k].phrase.endIndex
            if gapIndex + 1 == segments[k + 1].start, isJoiner(tokens[gapIndex].text) {
                keepWords[k] = true
                keepWords[k + 1] = true
            }
        }

        // Pass 3: write the text.
        var output = ""
        var cursor = 0
        for (k, segment) in segments.enumerated() {
            for i in cursor..<segment.start { output += tokens[i].text }
            let phrase = segment.phrase
            let nextWord = phrase.endIndex + 1 < tokens.count
                && tokens[phrase.endIndex].text.allSatisfy(\.isWhitespace)
                ? tokens[phrase.endIndex + 1] : nil
            if !keepWords[k], shouldConvert(phrase, start: segment.start, tokens: tokens, nextWord: nextWord) {
                if let seed = segment.seed, phrase.usedSeed {
                    output.removeLast(seed.length)
                }
                output += String(phrase.value)
                if let suffix = phrase.ordinalSuffix {
                    // A date takes no suffix: "25 мая", not "25-е мая".
                    let isDate = nextWord.map { months.contains(key($0.text)) } ?? false
                    if !isDate { output += "-" + suffix }
                }
            } else {
                output += tokens[segment.start..<phrase.endIndex].map(\.text).joined()
            }
            cursor = phrase.endIndex
        }
        for i in cursor..<tokens.count { output += tokens[i].text }
        return output
    }

    // MARK: - Parsing

    private struct Token {
        var text: String
        var isWord: Bool
    }

    private struct Seed {
        var value: Int
        /// Characters of the digits and the spaces after them, to remove when merged.
        var length: Int
    }

    private struct Segment {
        var start: Int
        var phrase: Phrase
        var seed: Seed?
    }

    private struct Phrase {
        var value: Int
        /// Index of the token after the last number word.
        var endIndex: Int
        /// 0 when even the first word did not fit ("тысяч" cannot start a number).
        var wordCount: Int
        var lastKind: Kind
        /// Set when the phrase ends with an ordinal: "й" for "двадцать пятый".
        var ordinalSuffix: String?
        var usedSeed: Bool
        var firstWord: String
    }

    private enum Kind: Equatable {
        case zero
        case unit
        case teen
        case ten
        case hundred
        case multiplier
    }

    /// Words and everything between them. An apostrophe belongs to a word only
    /// between two letters ("п'ять"), not as a quote around it ("'сто'").
    private static func tokenize(_ text: String) -> [Token] {
        let characters = Array(text)
        var tokens: [Token] = []
        var current = ""
        var currentIsWord = false
        for (i, character) in characters.enumerated() {
            var isWordCharacter = character.isLetter
            if apostrophes.contains(character) {
                isWordCharacter = i > 0 && i + 1 < characters.count
                    && characters[i - 1].isLetter && characters[i + 1].isLetter
            }
            if current.isEmpty {
                currentIsWord = isWordCharacter
            } else if isWordCharacter != currentIsWord {
                tokens.append(Token(text: current, isWord: currentIsWord))
                current = ""
                currentIsWord = isWordCharacter
            }
            current.append(character)
        }
        if !current.isEmpty {
            tokens.append(Token(text: current, isWord: currentIsWord))
        }
        return tokens
    }

    /// "СТО" (car service), "ДВА" in a heading: words in capitals are left alone.
    private static func isAllCaps(_ word: String) -> Bool {
        word.count >= 2 && word == word.uppercased() && word != word.lowercased()
    }

    private static func startsNumber(_ token: Token) -> Bool {
        guard token.isWord, !isAllCaps(token.text) else { return false }
        let word = key(token.text)
        return lexicon[word] != nil && !compoundOnly.contains(word)
    }

    /// Digits at the end of the text before a number word: "около 20 " → 20.
    private static func trailingDigits(_ text: String) -> Seed? {
        guard let match = text.firstMatch(of: /(?:^|[^\d.,:\/])(\d{1,3})( +)$/) else { return nil }
        guard let value = Int(match.1) else { return nil }
        return Seed(value: value, length: match.1.count + match.2.count)
    }

    private static func isJoiner(_ gap: String) -> Bool {
        let trimmed = gap.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "-" || trimmed == "–" || trimmed == "—"
    }

    private static func parsePhrase(_ tokens: [Token], from start: Int, seed: Int?) -> Phrase {
        var total = 0
        var group = seed ?? 0
        var lastMultiplier = Int.max
        // A seed is a whole group already: only a multiplier can follow it.
        var hasHundreds = seed != nil, hasTens = seed != nil, hasTeens = seed != nil, hasUnits = seed != nil
        var endIndex = start
        var wordCount = 0
        var lastKind = Kind.unit
        var ordinalSuffix: String?
        var index = start

        while index < tokens.count {
            let token = tokens[index]
            guard token.isWord, !isAllCaps(token.text) else { break }
            // Words must be joined by plain spaces.
            if wordCount > 0 {
                let gap = tokens[index - 1]
                guard index - 1 == endIndex, !gap.isWord, gap.text.allSatisfy({ $0 == " " }) else { break }
            }
            let value: Int
            let kind: Kind
            let word = key(token.text)
            if let cardinal = lexicon[word], wordCount > 0 || !compoundOnly.contains(word) {
                (value, kind) = cardinal
            } else if wordCount > 0, let ordinal = ordinal(word), !ordinal.isPlural {
                // An ordinal can only end a compound number: "двадцать пятый".
                (value, kind) = (ordinal.value, ordinal.kind)
                ordinalSuffix = ordinal.suffix
            } else {
                break
            }

            var accepted = true
            switch kind {
            case .zero:
                accepted = wordCount == 0 && seed == nil
            case .hundred:
                accepted = !hasHundreds && !hasTens && !hasTeens && !hasUnits
                if accepted { group += value; hasHundreds = true }
            case .ten:
                accepted = !hasTens && !hasTeens && !hasUnits
                if accepted { group += value; hasTens = true }
            case .teen:
                accepted = !hasTens && !hasTeens && !hasUnits
                if accepted { group += value; hasTeens = true }
            case .unit:
                accepted = !hasTeens && !hasUnits
                if accepted { group += value; hasUnits = true }
            case .multiplier:
                if value >= lastMultiplier {
                    accepted = false
                } else if group == 0 {
                    // Only the singular stands for "one thousand": "тысяча сто" is 1100,
                    // "миллион тысяча" is 1001000, but "тысяч пять" is "about 5000".
                    accepted = implicitOne.contains(word) && (wordCount == 0 || lastKind == .multiplier)
                    if accepted { group = 1 }
                }
                if accepted {
                    total += group * value
                    group = 0
                    lastMultiplier = value
                    hasHundreds = false; hasTens = false; hasTeens = false; hasUnits = false
                }
            }
            guard accepted else {
                ordinalSuffix = nil
                break
            }

            wordCount += 1
            lastKind = kind
            endIndex = index + 1
            index += 2
            if kind == .zero || ordinalSuffix != nil { break }
        }

        return Phrase(
            value: total + group,
            endIndex: max(endIndex, start + 1),
            wordCount: wordCount,
            lastKind: lastKind,
            ordinalSuffix: ordinalSuffix,
            usedSeed: seed != nil && wordCount >= 2,
            firstWord: key(tokens[start].text)
        )
    }

    private static func shouldConvert(_ phrase: Phrase, start: Int, tokens: [Token], nextWord: Token?) -> Bool {
        guard phrase.wordCount > 0 else { return false }
        if phrase.ordinalSuffix != nil { return true }
        // An ordinal that does not fit the number ("двадцать двадцатый", "двадцать первых"):
        // keep the words.
        if let nextWord, nextWord.isWord, ordinal(key(nextWord.text)) != nil {
            return false
        }
        guard phrase.wordCount == 1 else { return true }
        // "20 тысяч" with nothing after it stays as written.
        if phrase.lastKind == .multiplier { return false }
        if phrase.firstWord == "сорока" { return false }
        // "один из них", "на одном этаже": a lone one is rarely a count.
        if phrase.value == 1 { return false }
        if phrase.value < 10 {
            guard let nextWord, nextWord.isWord else { return false }
            return unitWords.contains(key(nextWord.text))
        }
        return true
    }

    // MARK: - Lexicon

    private static let apostrophes: Set<Character> = ["'", "’", "ʼ", "`"]

    /// Lowercased, "ё" → "е", every apostrophe → "'".
    private static func key(_ word: String) -> String {
        var result = word.lowercased().replacingOccurrences(of: "ё", with: "е")
        for apostrophe in apostrophes where apostrophe != "'" {
            result = result.replacingOccurrences(of: String(apostrophe), with: "'")
        }
        return result
    }

    /// Number forms that are also common words, accepted only inside a compound
    /// number: "с двадцатью семью" (7), but not "с семью" (family).
    private static let compoundOnly: Set<String> = ["семью"]

    /// Singular multiplier forms that mean "one thousand / one million" on their own.
    private static let implicitOne: Set<String> = [
        "тысяча", "тысячу", "тысяче", "тысячей", "тысячею",
        "миллион", "миллиону", "миллионом", "миллионе",
        "миллиард", "миллиарду", "миллиардом", "миллиарде",
        "тисяча", "тисячу", "тисячею",
        "мільйон", "мільйону", "мільйоном", "мільйоні",
        "мільярд", "мільярду", "мільярдом", "мільярді",
    ]

    private static let lexicon: [String: (Int, Kind)] = {
        var table: [String: (Int, Kind)] = [:]
        func add(_ value: Int, _ kind: Kind, _ forms: String) {
            for form in forms.split(separator: " ") {
                table[key(String(form))] = (value, kind)
            }
        }

        // Russian
        add(0, .zero, "ноль нуль ноля нуля нолю нулю нолем нулем")
        add(1, .unit, "один одна одно одного одной одному одним одном одну одною")
        add(2, .unit, "два две двух двум двумя")
        add(3, .unit, "три трех трем тремя")
        add(4, .unit, "четыре четырех четырем четырьмя")
        add(5, .unit, "пять пяти пятью")
        add(6, .unit, "шесть шести шестью")
        add(7, .unit, "семь семи семью")
        add(8, .unit, "восемь восьми восемью восьмью")
        add(9, .unit, "девять девяти девятью")
        add(10, .teen, "десять десяти десятью")
        for (value, stem) in [
            (11, "одиннадцат"), (12, "двенадцат"), (13, "тринадцат"), (14, "четырнадцат"), (15, "пятнадцат"),
            (16, "шестнадцат"), (17, "семнадцат"), (18, "восемнадцат"), (19, "девятнадцат"),
        ] {
            add(value, .teen, "\(stem)ь \(stem)и \(stem)ью")
        }
        add(20, .ten, "двадцать двадцати двадцатью")
        add(30, .ten, "тридцать тридцати тридцатью")
        add(40, .ten, "сорок сорока")
        add(50, .ten, "пятьдесят пятидесяти пятьюдесятью")
        add(60, .ten, "шестьдесят шестидесяти шестьюдесятью")
        add(70, .ten, "семьдесят семидесяти семьюдесятью")
        add(80, .ten, "восемьдесят восьмидесяти восемьюдесятью")
        add(90, .ten, "девяносто девяноста")
        add(100, .hundred, "сто ста")
        add(200, .hundred, "двести двухсот двумстам двумястами двухстах")
        add(300, .hundred, "триста трехсот тремстам тремястами трехстах")
        add(400, .hundred, "четыреста четырехсот четыремстам четырьмястами четырехстах")
        add(500, .hundred, "пятьсот пятисот пятистам пятьюстами пятистах")
        add(600, .hundred, "шестьсот шестисот шестистам шестьюстами шестистах")
        add(700, .hundred, "семьсот семисот семистам семьюстами семистах")
        add(800, .hundred, "восемьсот восьмисот восьмистам восемьюстами восьмьюстами восьмистах")
        add(900, .hundred, "девятьсот девятисот девятистам девятьюстами девятистах")
        add(1_000, .multiplier, "тысяча тысячи тысяче тысячу тысячей тысячею тысяч тысячам тысячами тысячах")
        add(1_000_000, .multiplier, "миллион миллиона миллиону миллионом миллионе миллионы миллионов миллионам миллионами миллионах")
        add(1_000_000_000, .multiplier, "миллиард миллиарда миллиарду миллиардом миллиарде миллиарды миллиардов миллиардам миллиардами миллиардах")

        // Ukrainian ("сьома" is left out: it is far more often the ordinal "seventh").
        add(0, .zero, "нуль нуля нулю нулем")
        add(1, .unit, "один одна одне одного одної одному одній одним одною одну")
        add(2, .unit, "два дві двох двом двома")
        add(3, .unit, "три трьох трьом трьома")
        add(4, .unit, "чотири чотирьох чотирьом чотирма")
        add(5, .unit, "п'ять п'яти п'ятьох п'ятьом п'ятьма п'ятьома")
        add(6, .unit, "шість шести шістьох шістьом шістьма шістьома")
        add(7, .unit, "сім семи сімох сімом сімома")
        add(8, .unit, "вісім восьми вісьмох вісьмом вісьма вісьмома")
        add(9, .unit, "дев'ять дев'яти дев'ятьох дев'ятьом дев'ятьма дев'ятьома")
        add(10, .teen, "десять десяти десятьох десятьом десятьма десятьома")
        for (value, stem) in [
            (11, "одинадцят"), (12, "дванадцят"), (13, "тринадцят"), (14, "чотирнадцят"), (15, "п'ятнадцят"),
            (16, "шістнадцят"), (17, "сімнадцят"), (18, "вісімнадцят"), (19, "дев'ятнадцят"),
            (20, "двадцят"), (30, "тридцят"),
        ] {
            add(value, value < 20 ? .teen : .ten, "\(stem)ь \(stem)и \(stem)ьох \(stem)ьом \(stem)ьма \(stem)ьома")
        }
        add(40, .ten, "сорок сорока")
        for (value, stem) in [(50, "п'ятдесят"), (60, "шістдесят"), (70, "сімдесят"), (80, "вісімдесят")] {
            add(value, .ten, "\(stem) \(stem)и \(stem)ьох \(stem)ьом \(stem)ьма \(stem)ьома")
        }
        add(60, .ten, "шістдесяти шестидесяти")
        add(70, .ten, "сімдесяти семидесяти")
        add(80, .ten, "вісімдесяти восьмидесяти")
        add(90, .ten, "дев'яносто дев'яноста")
        add(100, .hundred, "сто ста")
        add(200, .hundred, "двісті двохсот двомстам двомастами двохстах")
        add(300, .hundred, "триста трьохсот трьомстам трьомастами трьохстах")
        add(400, .hundred, "чотириста чотирьохсот чотирьомстам чотирмастами чотирьохстах")
        add(500, .hundred, "п'ятсот п'ятисот п'ятистам п'ятьмастами п'ятистах")
        add(600, .hundred, "шістсот шестисот шестистам шістьмастами шестистах")
        add(700, .hundred, "сімсот семисот семистам сьомастами семистах")
        add(800, .hundred, "вісімсот восьмисот восьмистам вісьмастами восьмистах")
        add(900, .hundred, "дев'ятсот дев'ятисот дев'ятистам дев'ятьмастами дев'ятистах")
        add(1_000, .multiplier, "тисяча тисячі тисячу тисячею тисяч тисячам тисячами тисячах")
        add(1_000_000, .multiplier, "мільйон мільйона мільйону мільйоном мільйоні мільйони мільйонів мільйонам мільйонами мільйонах")
        add(1_000_000_000, .multiplier, "мільярд мільярда мільярду мільярдом мільярді мільярди мільярдів мільярдам мільярдами мільярдах")
        return table
    }()

    /// Ordinal stems with their value; longer stems are tried first ("пятидесят" before "пят").
    /// Only up to hundreds: "тысячная" after a number is a fraction ("три тысячных").
    private static let ordinalStems: [(stem: String, value: Int, kind: Kind)] = {
        let stems: [(String, Int, Kind)] = [
            // Russian
            ("перв", 1, .unit), ("втор", 2, .unit), ("трет", 3, .unit), ("четверт", 4, .unit),
            ("пят", 5, .unit), ("шест", 6, .unit), ("седьм", 7, .unit), ("восьм", 8, .unit),
            ("девят", 9, .unit), ("десят", 10, .teen),
            ("одиннадцат", 11, .teen), ("двенадцат", 12, .teen), ("тринадцат", 13, .teen),
            ("четырнадцат", 14, .teen), ("пятнадцат", 15, .teen), ("шестнадцат", 16, .teen),
            ("семнадцат", 17, .teen), ("восемнадцат", 18, .teen), ("девятнадцат", 19, .teen),
            ("двадцат", 20, .ten), ("тридцат", 30, .ten), ("сороков", 40, .ten),
            ("пятидесят", 50, .ten), ("шестидесят", 60, .ten), ("семидесят", 70, .ten),
            ("восьмидесят", 80, .ten), ("девяност", 90, .ten),
            ("сот", 100, .hundred), ("двухсот", 200, .hundred), ("трехсот", 300, .hundred),
            ("четырехсот", 400, .hundred), ("пятисот", 500, .hundred), ("шестисот", 600, .hundred),
            ("семисот", 700, .hundred), ("восьмисот", 800, .hundred), ("девятисот", 900, .hundred),
            // Ukrainian ("другий" is left out: it collides with the Russian "другу", "друга")
            ("перш", 1, .unit), ("шост", 6, .unit), ("сьом", 7, .unit),
            ("п'ят", 5, .unit), ("дев'ят", 9, .unit),
            ("одинадцят", 11, .teen), ("дванадцят", 12, .teen), ("тринадцят", 13, .teen),
            ("чотирнадцят", 14, .teen), ("п'ятнадцят", 15, .teen), ("шістнадцят", 16, .teen),
            ("сімнадцят", 17, .teen), ("вісімнадцят", 18, .teen), ("дев'ятнадцят", 19, .teen),
            ("двадцят", 20, .ten), ("тридцят", 30, .ten), ("п'ятдесят", 50, .ten),
            ("шістдесят", 60, .ten), ("сімдесят", 70, .ten), ("вісімдесят", 80, .ten),
            ("дев'яност", 90, .ten),
            ("двохсот", 200, .hundred), ("трьохсот", 300, .hundred), ("чотирьохсот", 400, .hundred),
            ("п'ятисот", 500, .hundred), ("дев'ятисот", 900, .hundred),
        ]
        return stems
            .map { (stem: $0.0, value: $0.1, kind: $0.2) }
            .sorted { $0.stem.count > $1.stem.count }
    }()

    /// Ordinal ending → the short suffix written after the digits ("пятого" → "5-го").
    private static let ordinalSuffixes: [String: String] = [
        // Russian
        "ый": "й", "ий": "й", "ой": "й", "ая": "я", "яя": "я", "ое": "е", "ее": "е",
        "ого": "го", "его": "го", "ому": "му", "ему": "му", "ым": "м", "им": "м",
        "ом": "м", "ем": "м", "ую": "ю", "юю": "ю", "ых": "х", "их": "х",
        "ыми": "ми", "ими": "ми", "ые": "е", "ие": "е",
        "ья": "я", "ье": "е", "ьей": "й", "ьего": "го", "ьему": "му", "ьим": "м", "ьем": "м",
        "ью": "ю", "ьи": "и", "ьих": "х", "ьими": "ми",
        // Ukrainian
        "ій": "й", "а": "а", "я": "я", "е": "е", "є": "є", "ього": "го", "ьому": "му",
        "ім": "м", "ої": "ї", "ою": "ю", "ьої": "ї", "ьою": "ю", "у": "у", "ю": "ю",
        "іх": "х", "іми": "ми", "і": "і",
    ]

    /// Plural endings: "двадцать первых" means "the first twenty", not "21st".
    private static let pluralOrdinalEndings: Set<String> = [
        "ых", "их", "ыми", "ими", "ые", "ие", "ьи", "ьих", "ьими", "іх", "іми", "і",
    ]

    private static func ordinal(_ word: String) -> (value: Int, kind: Kind, suffix: String, isPlural: Bool)? {
        if lexicon[word] != nil { return nil }
        for entry in ordinalStems where word.hasPrefix(entry.stem) {
            let ending = String(word.dropFirst(entry.stem.count))
            if let suffix = ordinalSuffixes[ending] {
                return (entry.value, entry.kind, suffix, pluralOrdinalEndings.contains(ending))
            }
        }
        return nil
    }

    private static let months: Set<String> = [
        "января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа",
        "сентября", "октября", "ноября", "декабря",
        "січня", "лютого", "березня", "квітня", "травня", "червня", "липня", "серпня",
        "вересня", "жовтня", "листопада", "грудня",
    ]

    /// Units that make a lone 2–9 worth writing as a digit: "5 процентов", "3 гигабайта".
    /// Exact word forms: a prefix would catch "поверхность", "центр", "портрет".
    private static let unitWords: Set<String> = {
        var words: Set<String> = []
        func add(_ stem: String, _ endings: String) {
            for ending in endings.split(separator: ",", omittingEmptySubsequences: false) {
                words.insert(stem + ending.trimmingCharacters(in: .whitespaces))
            }
        }
        // Russian
        add("процент", ",а,ов"); add("рубл", "ь,я,ей"); add("гривн", "а,ы"); add("гривен", "")
        add("доллар", ",а,ов"); add("евро", ""); add("цент", ",а,ов"); add("копе", "йка,йки,ек")
        add("секунд", "а,ы,у,"); add("минут", "а,ы,у,"); add("час", ",а,ов"); add("сут", "ки,ок")
        add("д", "ень,ня,ней"); add("недел", "я,и,ю,ь"); add("месяц", ",а,ев"); add("год", ",а"); add("лет", "")
        for stem in ["миллиметр", "сантиметр", "метр", "километр", "литр", "бит", "байт", "килобайт",
                     "мегабайт", "гигабайт", "терабайт", "мегабит", "гигабит", "кадр", "порт", "шкаф"] {
            add(stem, ",а,ов")
        }
        add("грамм", ",а,ов"); add("килограмм", ",а,ов"); add("тонн", "а,ы,")
        for stem in ["герц", "килогерц", "мегагерц", "гигагерц"] { add(stem, ",а,ев") }
        add("вольт", ",а"); add("ватт", ",а"); add("киловатт", ",а"); add("ампер", ",а")
        add("градус", ",а,ов"); add("штук", "а,и,"); add("этаж", ",а,ей"); add("пиксел", "ь,я,ей")
        add("раз", ",а")
        // Ukrainian
        add("відсот", "ок,ки,ків"); add("грив", "ня,ні,ень"); add("долар", ",и,ів")
        add("секунд", "и"); add("хвилин", "а,и,у,"); add("годин", "а,и,у,"); add("до", "ба,би,бу"); add("діб", "")
        add("д", "ні,нів"); add("тиж", "день,ні,нів"); add("місяц", "ь,і,ів"); add("р", "ік,оки,оків,оку")
        for stem in ["метр", "кілометр", "грам", "кілограм", "байт", "гігабайт", "мегабайт", "терабайт",
                     "біт", "гігабіт", "кадр", "градус", "порт"] {
            add(stem, ",и,ів")
        }
        add("ват", ",и"); add("кіловат", ",и"); add("поверх", "и,ів"); add("шаф", "а,и,")
        add("піксел", "ь,і,ів"); add("раз", "и,ів")
        return words
    }()
}
