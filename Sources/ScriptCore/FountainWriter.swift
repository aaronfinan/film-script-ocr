import Foundation

public enum FountainWriter {
    public static func write(_ elements: [Element]) -> String {
        let title = elements.filter { $0.kind == .titlePage }
        return ((title.isEmpty ? [] : [titlePage(title)]) + blocks(elements)).joined(separator: "\n\n") + "\n"
    }

    /// The title page block, and the Fountain for each page (keyed by 0-based page index; an element
    /// belongs to the page it starts on). Lets the app replace one page's text at a time.
    public static func pages(_ elements: [Element]) -> (title: String?, pages: [Int: String]) {
        let title = elements.filter { $0.kind == .titlePage }
        let byPage = Dictionary(grouping: elements.filter { $0.kind != .titlePage }, by: \.page)
        return (title.isEmpty ? nil : titlePage(title), byPage.mapValues { blocks($0).joined(separator: "\n\n") })
    }

    static func blocks(_ elements: [Element]) -> [String] {
        var blocks: [String] = []
        for e in elements {
            switch e.kind {
            case .titlePage:
                continue

            case .lyrics:
                var lines: [String] = []
                for part in e.parts {
                    guard case .lyrics(let ls) = part, !ls.isEmpty else { continue }
                    if !lines.isEmpty { lines.append("~") }
                    lines += ls.map { "~" + escape(TextUtil.collapseSpaces($0)) }
                }
                blocks.append(lines.joined(separator: "\n"))

            case .sceneHeading:
                var t = TextUtil.collapseSpaces(e.text).replacingOccurrences(of: " -- ", with: " - ")
                if !TextUtil.isSceneHeading(t) { t = "." + t }
                blocks.append(t)

            case .action:
                var t = escape(TextUtil.collapseSpaces(e.text))
                // ALL-CAPS action would be read as a character cue; some leading characters have meanings in Fountain.
                if TextUtil.isAllCaps(t) || needsForcedAction(t) { t = "!" + t }
                blocks.append(t)

            case .dialogue:
                var cue = TextUtil.collapseSpaces(TextUtil.stripContd(e.text))
                if TextUtil.hasLowercase(TextUtil.baseName(cue)) { cue = "@" + cue }
                if e.dual { cue += " ^" }
                var lines = [cue]
                var lastWasLyrics = false
                for part in e.parts {
                    switch part {
                    case .parenthetical(let t): lines.append(escape(TextUtil.collapseSpaces(t)))
                    case .speech(let t): lines.append(escape(TextUtil.collapseSpaces(t)))
                    case .lyrics(let ls):
                        if lastWasLyrics { lines.append("~") }   // break between verses
                        lines += ls.map { "~" + escape(TextUtil.collapseSpaces($0)) }
                    }
                    if case .lyrics = part { lastWasLyrics = true } else { lastWasLyrics = false }
                }
                if lines.count == 1 {
                    // A cue with nothing under it: keep the text, as action.
                    blocks.append("!" + TextUtil.collapseSpaces(e.text))
                } else {
                    blocks.append(lines.joined(separator: "\n"))
                }

            case .transition:
                let t = TextUtil.collapseSpaces(e.text)
                blocks.append(TextUtil.isAllCaps(t) && t.hasSuffix("TO:") ? t : ">" + t)

            case .centered:
                blocks.append(">" + TextUtil.collapseSpaces(e.text) + "<")
            }
        }
        return blocks
    }

    /// Fountain's title page block, read from the first page's lines.
    static func titlePage(_ lines: [Element]) -> String {
        let texts = lines.map { TextUtil.collapseSpaces($0.text) }
        var credits: [(credit: String, author: String)] = []
        var dates: [String] = [], contact: [String] = [], notes: [String] = []
        let datePattern = #"\d{1,2}/\d{1,2}/\d{2,4}|\b(19|20)\d\d\b|(?i)\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d"#
        var i = 1
        while i < texts.count {
            let t = texts[i], lower = t.lowercased()
            let next = i + 1 < texts.count ? texts[i + 1] : nil
            // "Screenplay" / "by" / name, or "Story by" / name; "and" / name joins the next writer on.
            var credit: String?, at = i
            if let next, next.lowercased() == "by", i + 2 < texts.count {
                credit = "\(t) by"; at = i + 2
            } else if lower == "by" || lower.hasSuffix(" by"), next != nil {
                credit = t; at = i + 1
            }
            if let credit {
                var author = texts[at]
                at += 1
                while at + 1 < texts.count, ["and", "&"].contains(texts[at].lowercased()) {
                    author += " and " + texts[at + 1]; at += 2
                }
                credits.append((credit, author)); i = at; continue
            }
            if TextUtil.matches(t, datePattern) {
                dates.append(t)
            } else if lines[i].u < 20, i > texts.count / 2 {
                contact.append(t)   // address block, bottom left
            } else {
                notes.append(t)
            }
            i += 1
        }
        let title = (texts.first ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
        var out = ["Title: " + title]
        // The main credit is the screenplay's, not "Story by" or "Based on…".
        let main = credits.firstIndex { c in
            let l = c.credit.lowercased()
            return !l.contains("story") && !l.contains("based") && !l.contains("novel")
        } ?? 0
        if !credits.isEmpty {
            out.append("Credit: " + credits[main].credit)
            out.append("Author: " + credits[main].author)
            let others = credits.indices.filter { $0 != main }.map { "\(credits[$0].credit) \(credits[$0].author)" }
            if !others.isEmpty { out.append("Source: " + others.joined(separator: ", ")) }
        }
        if !dates.isEmpty { out.append("Draft date: " + dates.joined(separator: ", ")) }
        func multi(_ key: String, _ values: [String]) {
            guard !values.isEmpty else { return }
            out.append(key + ":")
            out += values.map { "    " + $0 }
        }
        multi("Contact", contact)
        multi("Notes", notes)
        return out.joined(separator: "\n")
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "_", with: "\\_")
            .replacingOccurrences(of: "[[", with: "\\[\\[")
    }

    static func needsForcedAction(_ s: String) -> Bool {
        guard let first = s.first else { return false }
        return ".@>~=#!".contains(first) || TextUtil.isSceneHeading(s) || TextUtil.isTransition(s)
    }
}
