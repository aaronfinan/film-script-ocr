import Foundation

public enum Classifier {
    /// Merges line fragments, removes page clutter, calibrates the columns and labels every line.
    public static func classify(_ doc: OCRDocument) -> (lines: [ClassifiedLine], model: ColumnModel) {
        let charW = estimateCharWidth(doc.pages)
        let rawLineH = estimateLineHeight(doc.pages.map(\.lines))
        let merged = doc.pages.map { p in
            (page: p.index, lines: mergeFragments(p.lines, charW: charW,
                                                  dividers: dualDividers(p.lines, charW: charW, lineH: rawLineH)).compactMap { l -> OCRLine? in
                var l = l
                l.text = TextUtil.dropSpecks(l.text)
                return l.text.isEmpty ? nil : l
            })
        }
        let lineH = estimateLineHeight(merged.map(\.lines))
        let headers = runningHeaders(merged.map(\.lines))
        func clutter(_ l: OCRLine) -> Bool {
            isClutter(l) || (isInHeaderBand(l) && headers.contains(headerKey(l.text)))
        }

        // A first page with no scene headings is a title page.
        let titlePage: Int? = merged.first.flatMap { p in
            let content = p.lines.filter { !clutter($0) }
            let isTitle = !content.isEmpty && content.count <= 30 && !content.contains { TextUtil.isSceneHeading($0.text) }
            return isTitle ? p.page : nil
        }

        var items: [CalibrationItem] = []
        for p in merged where p.page != titlePage {
            for l in p.lines where !clutter(l) {
                items.append(CalibrationItem(page: p.page, x0: l.x0, y: l.midY, text: l.text))
            }
        }
        let model = Calibration.calibrate(items, charW: charW, lineH: lineH)
        let characterCol = model.center(of: .character)

        var out: [ClassifiedLine] = []
        for p in merged {
            func clutterLine(_ l: OCRLine) -> ClassifiedLine {
                ClassifiedLine(page: p.page, text: l.text, alternatives: [], kind: .clutter, columnConfidence: 1,
                               ocrConfidence: l.confidence, gapBefore: 0,
                               u: model.corrected(x0: l.x0, y: l.midY, page: p.page), y0: l.y0,
                               x0: l.x0, x1: l.x1, y1: l.y1)
            }
            let clutterLines = p.lines.filter(clutter)
            // Clutter from the top half goes before the page's content, the rest after (so "(MORE)" ends a page).
            out += clutterLines.filter { $0.y0 < 0.5 }.map(clutterLine)

            if p.page == titlePage {
                for l in p.lines where !clutter(l) {
                    out.append(ClassifiedLine(page: p.page, text: l.text, alternatives: [], kind: .titlePage,
                                              columnConfidence: 1, ocrConfidence: l.confidence, gapBefore: 0,
                                              u: l.x0 / charW, y0: l.y0, x0: l.x0, x1: l.x1, y1: l.y1))
                }
                out += clutterLines.filter { $0.y0 >= 0.5 }.map(clutterLine)
                continue
            }

            var pageOut: [ClassifiedLine] = []
            var prevY: [Int: Double] = [:]   // per stream: 0 normal and left side, 2 right side
            var lastStream = 0
            var parenOpen = false
            for entry in layout(p.lines.filter { !clutter($0) }, charW: charW, lineH: lineH) {
                let l = entry.line
                if entry.stream != lastStream {
                    parenOpen = false
                    if entry.stream == 0, lastStream == 2 { prevY[0] = max(prevY[0] ?? 0, prevY[2] ?? 0) }
                    lastStream = entry.stream
                }
                let u = model.corrected(x0: l.x0, y: l.midY, page: p.page)
                let near = model.nearest(u)
                // Any column the script uses consistently counts (e.g. an indent just for lyrics).
                let distance = model.allCenters.map { abs($0 - u) }.min() ?? 99
                var columnConfidence = max(0, min(1, 1 - (distance - 0.5) / 2.5))
                let text = l.text.trimmingCharacters(in: .whitespaces)

                var kind: LineKind
                if entry.stream != 0 {
                    // Side-by-side speeches: columns are shifted, so go by content.
                    columnConfidence = 1
                    if TextUtil.isSceneHeading(text) {
                        kind = .sceneHeading
                    } else if Calibration.isCueLike(text), !".!?".contains(text.last ?? " ") {
                        kind = .character
                    } else if parenOpen || text.hasPrefix("(") {
                        kind = .parenthetical
                    } else {
                        kind = .dialogue
                    }
                } else if TextUtil.isSceneHeading(text) {
                    kind = .sceneHeading
                } else if TextUtil.isTransition(text) {
                    kind = .transition
                } else if let c = characterCol, TextUtil.isAllCaps(text), u > c + 8 {
                    kind = .transition   // right-aligned caps
                } else if parenOpen, near?.kind == .parenthetical || near?.kind == .dialogue {
                    kind = .parenthetical
                } else {
                    switch near?.kind ?? .action {
                    case .character:
                        kind = Calibration.isCueLike(text) ? .character : .dialogue
                    case .parenthetical, .dialogue:
                        kind = text.hasPrefix("(") ? .parenthetical : .dialogue
                    default:
                        kind = .action
                    }
                }
                parenOpen = kind == .parenthetical && !text.contains(")")

                let key = entry.stream == 2 ? 2 : 0
                let gap = prevY[key].map { (l.y0 - $0) / lineH } ?? (entry.stream == 2 ? 2 : 0)
                prevY[key] = l.y0
                pageOut.append(ClassifiedLine(page: p.page, text: text, alternatives: l.alternatives, kind: kind,
                                              columnConfidence: columnConfidence, ocrConfidence: l.confidence,
                                              gapBefore: gap, u: u, y0: l.y0, dual: entry.dual,
                                              x0: l.x0, x1: l.x1, y1: l.y1))
            }

            // A short label ending in a colon above indented lines ("Chorus:", "Singing:") acts as a cue.
            for i in pageOut.indices.dropLast() where pageOut[i].kind == .action {
                let t = pageOut[i].text
                let next = pageOut[i + 1]
                if TextUtil.matches(t, #"^[A-Za-z][A-Za-z .'\-]{0,24}:$"#), !TextUtil.isTransition(t),
                   next.kind == .dialogue || next.kind == .parenthetical, next.gapBefore <= 2.5 {
                    pageOut[i].kind = .character
                    pageOut[i].text = String(t.dropLast()).uppercased()
                }
            }
            out += pageOut
            out += clutterLines.filter { $0.y0 >= 0.5 }.map(clutterLine)
        }
        return (out, model)
    }

    // MARK: - Side-by-side text

    /// Orders a page's lines for reading. Where two speeches sit side by side (dual dialogue, or one
    /// character talking over a column of others), the left side is read first, then the right.
    /// stream: 0 normal, 1 left side, 2 right side. dual: the right side's opening cue of true dual dialogue.
    static func layout(_ lines: [OCRLine], charW: Double, lineH: Double) -> [(line: OCRLine, stream: Int, dual: Bool)] {
        var rows: [[OCRLine]] = []
        for l in lines {
            if let r = rows.last, abs(l.y0 - r[0].y0) < 0.5 * lineH {
                rows[rows.count - 1].append(l)
            } else {
                rows.append([l])
            }
        }
        // The widest horizontal gap in a row, if it looks like two columns.
        func split(_ row: [OCRLine]) -> (left: OCRLine, right: OCRLine)? {
            let s = row.sorted { $0.x0 < $1.x0 }
            var best: (gap: Double, left: OCRLine, right: OCRLine)?
            for (a, b) in zip(s, s.dropFirst()) {
                let gap = (b.x0 - a.x1) / charW
                if gap >= 4, b.x0 / charW >= 40, gap > (best?.gap ?? 0) { best = (gap, a, b) }
            }
            return best.map { ($0.left, $0.right) }
        }

        var runs: [[[OCRLine]]] = []
        for row in rows {
            if let lastRow = runs.last?.last, row[0].y0 - lastRow[0].y0 <= 1.5 * lineH {
                runs[runs.count - 1].append(row)
            } else {
                runs.append([row])
            }
        }

        var out: [(line: OCRLine, stream: Int, dual: Bool)] = []
        for run in runs {
            let splits = run.compactMap(split)
            let cueSplits = splits.filter { Calibration.isCueLike($0.left.text) && Calibration.isCueLike($0.right.text) }
            if splits.count >= 2 || !cueSplits.isEmpty,
               let splitX = Stats.median(splits.map { ($0.left.x1 + $0.right.x0) / 2 }) {
                let all = run.flatMap { $0.sorted { $0.x0 < $1.x0 } }
                let left = all.filter { $0.x0 < splitX }
                let right = all.filter { $0.x0 >= splitX }
                if !left.isEmpty, !right.isEmpty {
                    let dual = cueSplits.first.map { $0.right == right[0] } ?? false
                    out += left.map { ($0, 1, false) }
                    out += right.enumerated().map { ($0.element, 2, dual && $0.offset == 0) }
                    continue
                }
            }
            out += run.flatMap { $0.sorted { $0.x0 < $1.x0 } }.map { ($0, 0, false) }
        }
        return out
    }

    // MARK: - Page clutter

    static func isMarginNumber(_ text: String) -> Bool {
        let s = text.replacingOccurrences(of: " ", with: "")
        return TextUtil.matches(s, #"^\*?\(?[0-9]{1,3}[A-Z]{0,2}\)?\.?\*?$"#)
            || TextUtil.matches(s, #"^\*+$"#)
    }

    static func isClutter(_ l: OCRLine) -> Bool {
        let s = TextUtil.collapseSpaces(l.text)
        let u = s.uppercased()
        // CONTINUED:, (CONTINUED), CONTINUED: (2), cont., 12 Cont., CON-.
        if TextUtil.matches(u, #"^(\d+[A-Z]?\s+)?\(?CON[T\-](INUED|'D)?\.?\)?\s*:?\s*(\(\s*\d+\s*\))?\s*:?(\s+\d+[A-Z]?)?$"#) { return true }
        if TextUtil.matches(u, #"^\(?\s*MORE\s*[)}]?$"#) { return true }
        if TextUtil.matches(u, #"^(\d+[A-Z]?\s+)?OMITTED(\s+\d+[A-Z]?)?$"#) { return true }
        if isMarginNumber(s) || TextUtil.isNoise(s) { return true }
        // Page headers and footers: revision dates, page numbers, draft stamps.
        if l.y0 < 0.075 || l.y0 > 0.94 {
            if TextUtil.matches(s, #"\d"#) || TextUtil.matches(u, #"REV|DRAFT|CONTINUED|PRODUCTION"#) { return true }
        }
        return false
    }

    static func isInHeaderBand(_ l: OCRLine) -> Bool { l.y0 < 0.12 || l.y0 > 0.9 }

    static func headerKey(_ s: String) -> String {
        TextUtil.collapseSpaces(String(s.lowercased().map { $0.isLetter ? $0 : " " }))
    }

    /// Text that repeats near the top or bottom of many pages, like "CHICKEN RUN - FINAL DRAFT June 1, 2000".
    static func runningHeaders(_ pages: [[OCRLine]]) -> Set<String> {
        var pagesWith: [String: Set<Int>] = [:]
        for (i, lines) in pages.enumerated() {
            for l in lines where isInHeaderBand(l) {
                let t = l.text
                let hasDigit = TextUtil.matches(t, #"\d"#)
                if TextUtil.isSceneHeading(t) || (Calibration.isCueLike(t) && !hasDigit) { continue }
                let key = headerKey(t)
                guard key.count >= 4, hasDigit || key.split(separator: " ").count >= 2 else { continue }
                pagesWith[key, default: []].insert(i)
            }
        }
        let needed = max(3, pages.count / 20)
        return Set(pagesWith.filter { $0.value.count >= needed }.keys)
    }

    // MARK: - Measurements

    static func estimateCharWidth(_ pages: [OCRPage]) -> Double {
        var widths: [Double] = []
        for p in pages {
            for l in p.lines where l.text.count >= 12 {
                widths.append(l.width / Double(l.text.count))
            }
        }
        return Stats.median(widths) ?? (1.0 / 85.0)
    }

    static func estimateLineHeight(_ pages: [[OCRLine]]) -> Double {
        var diffs: [Double] = []
        for lines in pages {
            let ys = lines.map(\.midY).sorted()
            for (a, b) in zip(ys, ys.dropFirst()) where b - a > 0.008 && b - a < 0.03 {
                diffs.append(b - a)
            }
        }
        return Stats.median(diffs) ?? (1.0 / 66.0)
    }

    /// Vision sometimes splits one printed line into pieces. Joins pieces on the same row that are
    /// close together, keeps pieces far apart (scene numbers, dual dialogue) separate, and drops margin numbers.
    /// Where two cues sit side by side (dual dialogue), the x position between the two speeches and
    /// the vertical range they cover, so fragments are never joined across it.
    struct Divider { var mid: Double; var top: Double; var bottom: Double }

    static func dualDividers(_ lines: [OCRLine], charW: Double, lineH: Double) -> [Divider] {
        let frags = lines.filter { !isMarginNumber($0.text) }.sorted { $0.y0 < $1.y0 }
        var out: [Divider] = []
        for (i, a) in frags.enumerated() {
            for b in frags[(i + 1)...] where abs(b.y0 - a.y0) < 0.5 * lineH {
                let (l, r) = a.x0 < b.x0 ? (a, b) : (b, a)
                guard (r.x0 - l.x1) / charW >= 6, r.x0 / charW >= 40,
                      Calibration.isCueLike(TextUtil.dropSpecks(l.text)), Calibration.isCueLike(TextUtil.dropSpecks(r.text)) else { continue }
                // The speeches run down until the first blank line.
                var bottom = r.y1
                for f in frags where f.y0 > bottom - 0.2 * lineH {
                    if f.y0 - bottom > 1.2 * lineH { break }
                    bottom = max(bottom, f.y1)
                }
                out.append(Divider(mid: (l.x1 + r.x0) / 2, top: l.y0 - 0.5 * lineH, bottom: bottom))
            }
        }
        return out
    }

    static func mergeFragments(_ lines: [OCRLine], charW: Double, dividers: [Divider] = []) -> [OCRLine] {
        let frags = lines.filter { !isMarginNumber($0.text) }.sorted { $0.midY < $1.midY }
        guard !frags.isEmpty else { return [] }
        let medianHeight = Stats.median(frags.map(\.height)) ?? 0.012

        var rows: [[OCRLine]] = []
        for f in frags {
            if let row = rows.last {
                let rowMid = row.map(\.midY).reduce(0, +) / Double(row.count)
                if abs(f.midY - rowMid) < 0.45 * medianHeight {
                    rows[rows.count - 1].append(f)
                    continue
                }
            }
            rows.append([f])
        }

        var out: [OCRLine] = []
        for row in rows {
            let sorted = row.sorted { $0.x0 < $1.x0 }
            var cur = sorted[0]
            for f in sorted.dropFirst() {
                // Inside dual dialogue, a gap wider than a word space near the middle separates the two speeches.
                let divided = dividers.contains { d in
                    f.midY > d.top && f.midY < d.bottom && cur.x0 < d.mid
                        && f.x0 >= d.mid - 8 * charW && f.x0 - cur.x1 >= 1.8 * charW
                }
                if f.x0 - cur.x1 < 5 * charW, !divided {
                    cur = OCRLine(text: cur.text + " " + f.text, alternatives: [],
                                  confidence: min(cur.confidence, f.confidence),
                                  x0: min(cur.x0, f.x0), y0: min(cur.y0, f.y0),
                                  x1: max(cur.x1, f.x1), y1: max(cur.y1, f.y1))
                } else {
                    out.append(cur)
                    cur = f
                }
            }
            out.append(cur)
        }
        return out
    }
}
