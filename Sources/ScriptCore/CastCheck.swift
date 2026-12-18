import Foundation

public struct CastReport: Sendable {
    public struct Entry: Sendable {
        public var name: String
        public var count: Int
        /// 0-based page indices.
        public var pages: [Int]
    }

    public struct Suggestion: Sendable {
        public var from: String
        public var to: String
        public var reason: String
        /// True when the change was made automatically; false when it needs a person to decide.
        public var applied: Bool
        public var occurrences: Int
    }

    public var entries: [Entry]
    public var suggestions: [Suggestion]
    public var cuesWithoutDialogue: [(name: String, page: Int)]
}

public enum CastCheck {
    /// Finds character-name misreadings and likely duplicates. Only changes a name automatically when
    /// the evidence is strong; everything else is returned as a suggestion.
    public static func analyze(_ elements: inout [Element]) -> CastReport {
        var suggestions: [CastReport.Suggestion] = []

        func counts() -> [String: Int] {
            var c: [String: Int] = [:]
            for e in elements where e.kind == .dialogue { c[TextUtil.baseName(e.text), default: 0] += 1 }
            return c
        }

        func rename(_ i: Int, to name: String) {
            let ext = TextUtil.extensions(elements[i].text)
            elements[i].text = ext.isEmpty ? name : name + " " + ext
        }

        // 1. Vision's second reading matches a known character: the safest automatic fix.
        var c = counts()
        var altFixes: [String: (to: String, n: Int)] = [:]
        for i in elements.indices where elements[i].kind == .dialogue {
            let name = TextUtil.baseName(elements[i].text)
            guard let n = c[name], n <= 2 else { continue }
            for alt in elements[i].cueAlternatives {
                let altName = TextUtil.baseName(alt)
                if altName != name, let ac = c[altName], ac >= 3 {
                    rename(i, to: altName)
                    altFixes[name, default: (altName, 0)].n += 1
                    break
                }
            }
        }
        for (from, fix) in altFixes {
            suggestions.append(.init(from: from, to: fix.to, reason: "Vision's alternative reading matches a known character",
                                     applied: true, occurrences: fix.n))
        }

        // 2. Rare names that look like a common name (OCR lookalikes or one or two letters off).
        c = counts()
        let names = c.keys.sorted { c[$0]! > c[$1]! }
        var renames: [String: String] = [:]
        for rare in names.reversed() {
            for common in names where common != rare && c[common]! >= 3 * c[rare]! {
                if hasDigit(rare) && hasDigit(common) { continue }   // GUARD #1 vs GUARD #2
                let a = lookalikeKey(rare), b = lookalikeKey(common)
                if a == b {
                    renames[rare] = common
                    suggestions.append(.init(from: rare, to: common, reason: "OCR lookalike letters",
                                             applied: true, occurrences: c[rare]!))
                    break
                }
                let limit = max(a.count, b.count) >= 7 ? 2 : 1
                if min(a.count, b.count) >= 3, Stats.levenshtein(a, b) <= limit, !differentPeople(rare, common) {
                    suggestions.append(.init(from: rare, to: common, reason: "Spelled almost the same",
                                             applied: false, occurrences: c[rare]!))
                    break
                }
            }
        }
        for i in elements.indices where elements[i].kind == .dialogue {
            if let to = renames[TextUtil.baseName(elements[i].text)] { rename(i, to: to) }
        }

        // 3. Names that might be the same person (BOND / JAMES BOND). Never merged automatically.
        c = counts()
        for a in c.keys {
            for b in c.keys where a != b && a.count >= 2 && !isGroup(a) && !isGroup(b)
                && (b.hasSuffix(" " + a) || b.hasPrefix(a + " ")) && mightBeSamePerson(short: a, long: b) {
                suggestions.append(.init(from: b, to: a, reason: "Might be the same character",
                                         applied: false, occurrences: c[b]!))
            }
        }

        let empty = elements.filter { $0.kind == .dialogue && $0.parts.isEmpty }.map { (TextUtil.baseName($0.text), $0.page) }
        return CastReport(entries: entries(elements), suggestions: suggestions, cuesWithoutDialogue: empty)
    }

    /// Every character name with its number of cues and pages, most frequent first.
    public static func entries(_ elements: [Element]) -> [CastReport.Entry] {
        var counts: [String: Int] = [:]
        var pages: [String: Set<Int>] = [:]
        for e in elements where e.kind == .dialogue {
            let name = TextUtil.baseName(e.text)
            counts[name, default: 0] += 1
            pages[name, default: []].insert(e.page)
        }
        return counts.map { CastReport.Entry(name: $0.key, count: $0.value, pages: (pages[$0.key] ?? []).sorted()) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    /// Renames characters everywhere (keeping extensions like (V.O.)). Keys and values are names without extensions.
    public static func applyRenames(_ renames: [String: String], to elements: inout [Element]) {
        guard !renames.isEmpty else { return }
        for i in elements.indices where elements[i].kind == .dialogue {
            if let to = renames[TextUtil.baseName(elements[i].text)] {
                let ext = TextUtil.extensions(elements[i].text)
                elements[i].text = ext.isEmpty ? to : to + " " + ext
            }
        }
    }

    /// The character name a cue line was read as, the same way the cast check sees it.
    public static func cueName(_ line: String) -> String {
        TextUtil.baseName(TextUtil.cleanCue(TextUtil.stripContd(line)))
    }

    static let honorifics: Set<String> = ["MR", "MRS", "MS", "MISS", "DR", "SIR", "LADY", "LORD", "YOUNG", "OLD", "LITTLE", "BIG"]

    /// Names that differ by a whole real word are different people: MR. GLOOP / MRS. GLOOP, SMALL MAN / TALL MAN.
    static func differentPeople(_ a: String, _ b: String) -> Bool {
        let wa = a.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters).uppercased() }
        let wb = b.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters).uppercased() }
        guard wa.count == wb.count else { return false }
        for (x, y) in zip(wa, wb) where x != y {
            let xKnown = honorifics.contains(x) || WordList.contains(x.lowercased())
            let yKnown = honorifics.contains(y) || WordList.contains(y.lowercased())
            if !(xKnown && yKnown) || (x.count > 3 && Stats.levenshtein(x, y) == 1 && !honorifics.contains(x)) { return false }
        }
        return true
    }

    /// Cues for more than one speaker: "ROCKY / GINGER", "MIKE, VERUCA, VIOLET".
    static func isGroup(_ s: String) -> Bool {
        s.contains("/") || s.contains("&") || s.contains(" AND ") || s.contains(",")
    }

    /// WONKA / MR. WONKA and BILL / MR. BILL might be one person; MAN / TALL MAN and
    /// INTERVIEWER / 1ST INTERVIEWER are generic descriptions, so they aren't suggested.
    static func mightBeSamePerson(short: String, long: String) -> Bool {
        let words: (String) -> [String] = { $0.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters).uppercased() } }
        let extra = Set(words(long)).subtracting(words(short))
        if !extra.isEmpty, extra.allSatisfy({ honorifics.contains($0) && !["YOUNG", "OLD", "LITTLE", "BIG"].contains($0) }) { return true }
        if extra.contains(where: { $0.contains { $0.isNumber } }) { return false }
        // Generic descriptions are made of ordinary words: MAN / TALL MAN, BOY / LITTLE BOY.
        let generic = words(short).allSatisfy(WordList.isCommon) && extra.allSatisfy(WordList.isCommon)
        return !generic
    }

    static func hasDigit(_ s: String) -> Bool { s.rangeOfCharacter(from: .decimalDigits) != nil }

    /// Maps letters Courier OCR commonly confuses to one form, so DRYOEN and DRY0EN compare equal.
    static func lookalikeKey(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "rn", with: "m")
        let map: [Character: Character] = ["l": "I", "|": "I", "1": "I", "0": "O", "5": "S", "8": "B"]
        t = String(t.map { map[$0] ?? $0 }).uppercased()
        t = t.replacingOccurrences(of: "D", with: "O")   // D/O is the most common Courier caps confusion
        t = t.filter { !".'’`,".contains($0) }
        return TextUtil.collapseSpaces(t)
    }
}
