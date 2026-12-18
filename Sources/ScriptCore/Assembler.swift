import Foundation

public enum Assembler {
    /// Turns classified lines into screenplay elements, joining wrapped lines so each speech,
    /// parenthetical and action paragraph is a single line. Rejoins speeches split across pages.
    /// Song lyrics (three or more ALL-CAPS lines in a speech) keep their line breaks.
    public static func assemble(_ lines: [ClassifiedLine]) -> (elements: [Element], flags: [PageFlag]) {
        var elements: [Element] = []
        var flags: [PageFlag] = []
        var cur: Element?
        var moreSeen = false
        var lastPage = -1
        var prev: ClassifiedLine?
        /// True while `cur` is dialogue or a parenthetical that had no character cue (kept as action).
        var orphan = false

        func flush() {
            if let c = cur { elements.append(finalize(c)) }
            cur = nil
            orphan = false
        }

        /// Dialogue-column text with no cue: kept as one action paragraph, flagged once.
        func addOrphan(_ l: ClassifiedLine, blank: Bool, what: String) {
            if orphan, !blank, var c = cur {
                c.text = TextUtil.join(c.text, l.text)
                cur = c
                return
            }
            flush()
            flags.append(PageFlag(page: l.page, message: "\(what) with no character cue: “\(snippet(l.text))”"))
            cur = Element(kind: .action, text: l.text, page: l.page)
            orphan = true
        }

        for l in lines {
            if l.kind == .clutter {
                let u = l.text.uppercased()
                // (MORE), or "cont." at the foot of the page: the speech continues on the next page.
                if TextUtil.matches(u, #"^\(?\s*MORE\s*[)}]?$"#) || (l.y0 > 0.8 && TextUtil.matches(u, #"CON[T\-]"#)) {
                    moreSeen = true
                }
                continue
            }
            if l.kind == .titlePage {
                elements.append(Element(kind: .titlePage, text: l.text, page: l.page, u: l.u))
                continue
            }
            let newPage = l.page != lastPage
            lastPage = l.page
            var blank = !newPage && l.gapBefore > 1.5

            // A gap inside a sentence usually means OCR missed a line (e.g. under a watermark).
            if let p = prev, !newPage, blank, p.kind == l.kind, l.kind == .action || l.kind == .dialogue,
               !TextUtil.endsTerminal(p.text), TextUtil.startsLowercase(l.text) {
                flags.append(PageFlag(page: l.page, message: "Possible missing line before “\(snippet(l.text))”"))
                blank = false
            } else if let p = prev, !newPage, l.gapBefore > 3.6, l.kind != .sceneHeading, p.kind != .sceneHeading {
                flags.append(PageFlag(page: l.page, message: "Unusually large gap before “\(snippet(l.text))”"))
            }

            switch l.kind {
            case .sceneHeading, .transition, .centered:
                flush()
                let kind: Element.Kind = l.kind == .sceneHeading ? .sceneHeading : (l.kind == .transition ? .transition : .centered)
                elements.append(Element(kind: kind, text: l.text, page: l.page))

            case .character:
                let cue = TextUtil.cleanCue(TextUtil.stripContd(l.text))
                if newPage, !l.dual, let c = cur, c.kind == .dialogue,
                   TextUtil.baseName(c.text) == TextUtil.baseName(cue),
                   moreSeen || !endsSpeech(c) {
                    // Same speaker continuing after a page break: drop the repeated cue.
                } else {
                    flush()
                    cur = Element(kind: .dialogue, text: cue,
                                  cueAlternatives: l.alternatives.map { TextUtil.cleanCue(TextUtil.stripContd($0)) },
                                  page: l.page, dual: l.dual)
                }

            case .parenthetical:
                if var c = cur, c.kind == .dialogue, !blank {
                    if case .parenthetical(let t)? = c.parts.last, !t.contains(")") {
                        c.parts[c.parts.count - 1] = .parenthetical(TextUtil.join(t, l.text))
                    } else {
                        c.parts.append(.parenthetical(l.text))
                    }
                    cur = c
                } else {
                    addOrphan(l, blank: blank, what: "Parenthetical")
                }

            case .dialogue where isLyricLine(l.text)
                && (cur?.kind == .lyrics || !(cur?.kind == .dialogue && (!blank || isLyricSoFar(cur)))):
                // Song lyrics with no character cue (a song title sits in the action instead).
                if var c = cur, c.kind == .lyrics {
                    if blank { c.parts.append(.lyrics([])) }
                    if case .lyrics(let ls)? = c.parts.last { c.parts[c.parts.count - 1] = .lyrics(ls + [l.text]) }
                    cur = c
                } else {
                    flush()
                    cur = Element(kind: .lyrics, text: "", parts: [.lyrics([l.text])], page: l.page)
                }

            case .dialogue:
                // Lyrics continue after the blank line between verses.
                let verse = blank && TextUtil.isAllCaps(l.text) && isLyricSoFar(cur)
                if var c = cur, c.kind == .dialogue, !blank || verse {
                    if !verse, case .speech(let t)? = c.parts.last {
                        // Lines are kept apart here and joined (or kept as lyrics) in finalize().
                        c.parts[c.parts.count - 1] = .speech(t + "\n" + l.text)
                    } else {
                        c.parts.append(.speech(l.text))
                    }
                    cur = c
                } else {
                    addOrphan(l, blank: blank, what: "Dialogue")
                }

            case .action:
                if var c = cur, c.kind == .action, !orphan,
                   (!newPage && !blank) || (newPage && !TextUtil.endsTerminal(c.text)) {
                    c.text = TextUtil.join(c.text, l.text)
                    cur = c
                } else {
                    flush()
                    cur = Element(kind: .action, text: l.text, page: l.page)
                }

            case .clutter, .titlePage:
                break
            }

            if newPage { moreSeen = false }
            prev = l
        }
        flush()
        return (elements, flags)
    }

    static func isLyricLine(_ s: String) -> Bool {
        TextUtil.isAllCaps(s) && s.count <= 45 && s.split(separator: " ").count >= 2 && !TextUtil.isSceneHeading(s)
    }

    /// Joins each speech's lines into one, unless they're song lyrics.
    static func finalize(_ e: Element) -> Element {
        var e = e
        if e.kind == .lyrics {
            let lines = e.parts.flatMap { part -> [String] in if case .lyrics(let ls) = part { return ls } else { return [] } }
            // Too short to be a song without a singer: it's ALL-CAPS action or shouting.
            if lines.count < 4 { return Element(kind: .action, text: lines.dropFirst().reduce(lines.first ?? "") { TextUtil.join($0, $1) }, page: e.page) }
            return e
        }
        var inSong = false
        e.parts = e.parts.map { part in
            guard case .speech(let raw) = part else { return part }
            let lines = raw.components(separatedBy: "\n")
            // Once a song has started, later ALL-CAPS verses are lyrics however short.
            if isLyrics(lines) || (inSong && lines.allSatisfy { TextUtil.isAllCaps($0) }) {
                inSong = true
                return .lyrics(lines)
            }
            inSong = false
            return .speech(lines.dropFirst().reduce(lines[0]) { TextUtil.join($0, $1) })
        }
        return e
    }

    static func isLyrics(_ lines: [String]) -> Bool {
        lines.count >= 3 && lines.allSatisfy { TextUtil.isAllCaps($0) && $0.count <= 45 }
    }

    /// True when the current speech so far looks like song lyrics.
    static func isLyricSoFar(_ e: Element?) -> Bool {
        guard let e, e.kind == .dialogue, case .speech(let raw)? = e.parts.last else { return false }
        return isLyrics(raw.components(separatedBy: "\n"))
    }

    static func endsSpeech(_ e: Element) -> Bool {
        guard case .speech(let raw)? = e.parts.last else { return true }
        let t = raw.components(separatedBy: "\n").last ?? raw
        return TextUtil.endsTerminal(t) && !t.hasSuffix("--") && !t.hasSuffix("...")
    }

    static func snippet(_ s: String) -> String {
        s.count > 40 ? String(s.prefix(40)) + "…" : s
    }
}
