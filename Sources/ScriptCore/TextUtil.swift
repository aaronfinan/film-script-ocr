import Foundation

enum TextUtil {
    static func matches(_ s: String, _ pattern: String, caseInsensitive: Bool = false) -> Bool {
        var opts: String.CompareOptions = [.regularExpression]
        if caseInsensitive { opts.insert(.caseInsensitive) }
        return s.range(of: pattern, options: opts) != nil
    }

    static func replacing(_ s: String, _ pattern: String, with r: String, caseInsensitive: Bool = false) -> String {
        var opts: String.CompareOptions = [.regularExpression]
        if caseInsensitive { opts.insert(.caseInsensitive) }
        return s.replacingOccurrences(of: pattern, with: r, options: opts)
    }

    static func collapseSpaces(_ s: String) -> String {
        replacing(s, #"\s+"#, with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func hasLetters(_ s: String) -> Bool { s.rangeOfCharacter(from: .letters) != nil }

    static func hasLowercase(_ s: String) -> Bool { s.rangeOfCharacter(from: .lowercaseLetters) != nil }

    static func isAllCaps(_ s: String) -> Bool { hasLetters(s) && !hasLowercase(s) }

    /// Share of letters that are uppercase.
    static func upperRatio(_ s: String) -> Double {
        let letters = s.filter { $0.isLetter }
        guard !letters.isEmpty else { return 0 }
        return Double(letters.filter { $0.isUppercase }.count) / Double(letters.count)
    }

    static func isSceneHeading(_ s: String) -> Bool {
        matches(s.trimmingCharacters(in: .whitespaces),
                #"^(INT|EXT|EST|I/E|INT\.?\s*/\s*EXT|EXT\.?\s*/\s*INT)(\.|,|\s|/)"#)
    }

    static let transitionPhrases: Set<String> = [
        "FADE OUT.", "FADE OUT", "FADE TO BLACK.", "CUT TO BLACK.",
        "SMASH TO BLACK.", "THE END", "THE END.", "BACK TO SCENE", "BACK TO SCENE.",
    ]

    static func isTransition(_ s: String) -> Bool {
        let t = collapseSpaces(s)
        guard isAllCaps(t) else { return false }
        if t.hasSuffix(" TO:") { return true }
        return transitionPhrases.contains(t)
    }

    /// Removes (CONT'D) and its variants: script apps add these back automatically.
    static func stripContd(_ cue: String) -> String {
        let s = replacing(cue, #"[({]\s*C[O0]NT[^)}]{0,10}([)}]|$)"#, with: "", caseInsensitive: true)
        // Garbled forms where the opening bracket was misread: "MATHIS ACONTID)"
        return collapseSpaces(replacing(s, #"\s\S?C[O0]NT\S{0,4}\)$"#, with: "", caseInsensitive: true))
    }

    /// Removes stray marks around a cue: bullets, asterisks, dots and specks from the scan.
    static func cleanCue(_ cue: String) -> String {
        let tokens = cue.split(separator: " ").filter { t in t.contains { $0.isLetter || $0.isNumber || $0 == "(" || $0 == ")" } }
        var s = tokens.joined(separator: " ")
        while let f = s.first, !(f.isLetter || f.isNumber || f == "(") { s.removeFirst() }
        while let l = s.last, !(l.isLetter || l.isNumber || l == ")") { s.removeLast() }
        return collapseSpaces(s)
    }

    /// Removes tokens that are only scan specks ("•", "°", "*") from a line.
    static func dropSpecks(_ s: String) -> String {
        collapseSpaces(s.split(separator: " ").filter { t in
            !t.allSatisfy { "•·°*|¦^_".contains($0) }
        }.joined(separator: " "))
    }

    /// The character name without any extensions such as (V.O.).
    static func baseName(_ cue: String) -> String {
        collapseSpaces(replacing(cue, #"\([^)]*\)?"#, with: ""))
    }

    /// The extensions of a cue, e.g. "(V.O.)", joined by spaces.
    static func extensions(_ cue: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\([^)]*\)"#) else { return "" }
        let ns = cue as NSString
        return re.matches(in: cue, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
            .joined(separator: " ")
    }

    /// Words that look like OCR damage: letters from other scripts, or digits mixed into a word.
    static func suspiciousWords(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init).filter { w in
            let core = w.trimmingCharacters(in: .punctuationCharacters)
            guard !core.isEmpty else { return false }
            if core.unicodeScalars.contains(where: { $0.properties.isAlphabetic && !latin.contains($0) }) { return true }
            let hasDigit = core.contains { $0.isNumber }, hasLetter = core.contains { $0.isLetter }
            if hasDigit && hasLetter && hasLowercase(core) {
                // 1st, 2nd, 19th, 6pm, 1960s, 90s are fine
                return !matches(core.lowercased(), #"^\d+(st|nd|rd|th|s|am|pm|mm|km|m)$"#)
            }
            return false
        }
    }

    static let latin: CharacterSet = {
        var c = CharacterSet(charactersIn: "a"..."z")
        c.formUnion(CharacterSet(charactersIn: "A"..."Z"))
        c.formUnion(CharacterSet(charactersIn: "éèêëàâäçñöôüûùîïÉÈÀÇ"))
        return c
    }()

    /// True when a line has no Latin letters or digits at all (watermark specks, stray symbols).
    static func isNoise(_ s: String) -> Bool {
        !s.unicodeScalars.contains { latin.contains($0) || CharacterSet.decimalDigits.contains($0) }
    }

    static func endsTerminal(_ s: String) -> Bool {
        guard let c = s.trimmingCharacters(in: .whitespaces).last else { return true }
        return ".!?:;\"')”’—-…".contains(c)
    }

    static func startsLowercase(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).first?.isLowercase ?? false
    }

    /// Joins two wrapped lines of the same element into one.
    static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces)
        let b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        // A word split with a hyphen at the end of a line ("some-" / "thing").
        if a.hasSuffix("-"), !a.hasSuffix("--"),
           let lastWord = a.split(separator: " ").last, lastWord.count > 2,
           let first = b.first, first.isLetter {
            let left = String(lastWord.dropLast()).trimmingCharacters(in: .punctuationCharacters)
            let right = String(b.split(separator: " ").first ?? "").trimmingCharacters(in: .punctuationCharacters)
            if first.isLowercase, WordList.contains((left + right).lowercased()) {
                return String(a.dropLast()) + b
            }
            return a + b
        }
        return a + " " + b
    }
}

/// A small English word list from macOS, with simple suffix handling.
enum WordList {
    static let words: Set<String> = {
        guard let s = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return [] }
        return Set(s.split(separator: "\n").map { $0.lowercased() })
    }()

    /// Ordinary words only (the list's capitalised entries are names like "James").
    static let common: Set<String> = {
        guard let s = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return [] }
        return Set(s.split(separator: "\n").filter { $0.first?.isLowercase == true }.map(String.init))
    }()

    static func isCommon(_ word: String) -> Bool {
        let w = word.lowercased()
        return common.contains(w) || (w.hasSuffix("s") && common.contains(String(w.dropLast())))
    }

    static func contains(_ word: String) -> Bool {
        let w = word.lowercased()
        if words.contains(w) { return true }
        for suffix in ["'s", "’s", "s", "es", "ed", "d", "ing", "ly", "er", "est"] where w.hasSuffix(suffix) && w.count > suffix.count + 2 {
            let stem = String(w.dropLast(suffix.count))
            if words.contains(stem) || words.contains(stem + "e") { return true }
            // doubled consonant: "stopped" -> "stop"
            if let last = stem.last, stem.dropLast().last == last, words.contains(String(stem.dropLast())) { return true }
        }
        return false
    }
}

enum Stats {
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let m = s.count / 2
        return s.count % 2 == 0 ? (s[m - 1] + s[m]) / 2 : s[m]
    }

    /// Least-squares fit y = a + b x.
    static func linearFit(_ xs: [Double], _ ys: [Double]) -> (a: Double, b: Double) {
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n
        let my = ys.reduce(0, +) / n
        var sxy = 0.0, sxx = 0.0
        for (x, y) in zip(xs, ys) { sxy += (x - mx) * (y - my); sxx += (x - mx) * (x - mx) }
        let b = sxx > 0 ? sxy / sxx : 0
        return (my - b * mx, b)
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
