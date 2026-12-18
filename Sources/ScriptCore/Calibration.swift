import Foundation

/// The indent columns found in one script, and each page's shift and tilt relative to them.
public struct ColumnModel: Sendable {
    public struct PageFit: Sendable {
        /// Offset in character widths at the top of the page.
        public var a: Double
        /// Change in offset from the top of the page to the bottom (tilt), in character widths.
        public var b: Double
    }

    public struct Column: Sendable {
        public var kind: LineKind
        /// Left edge, in character widths from the page's left edge.
        public var center: Double
        public var count: Int
    }

    /// Width of one character as a fraction of the page width.
    public var charW: Double
    /// Line spacing as a fraction of the page height.
    public var lineH: Double
    public var columns: [Column]
    /// Every column found, named or not.
    public var allCenters: [Double]
    public var pageFits: [Int: PageFit]

    public func corrected(x0: Double, y: Double, page: Int) -> Double {
        let fit = pageFits[page] ?? PageFit(a: 0, b: 0)
        return x0 / charW - (fit.a + fit.b * y)
    }

    public func center(of kind: LineKind) -> Double? {
        columns.first { $0.kind == kind }?.center
    }

    /// The nearest named column, and the distance to it in character widths.
    public func nearest(_ u: Double) -> (kind: LineKind, distance: Double)? {
        columns.min { abs($0.center - u) < abs($1.center - u) }.map { ($0.kind, abs($0.center - u)) }
    }
}

struct CalibrationItem {
    var page: Int
    var x0: Double
    var y: Double
    var text: String
}

enum Calibration {
    struct Cluster {
        var center: Double
        var members: [Int]
    }

    /// Finds the columns as peaks in a smoothed histogram of left edges (in character widths).
    /// Each value joins the nearest peak if it's within `reach` of it; the rest are left out.
    /// Peaks closer than `minSeparation` are treated as one.
    static func cluster(_ values: [(value: Double, index: Int)], minCount: Int,
                        binWidth: Double = 0.5, minSeparation: Double = 2.5, reach: Double = 2.0) -> [Cluster] {
        guard let lo = values.map(\.value).min(), let hi = values.map(\.value).max() else { return [] }
        let n = Int(((hi - lo) / binWidth).rounded(.up)) + 1
        var hist = [Double](repeating: 0, count: n)
        for v in values { hist[min(n - 1, Int((v.value - lo) / binWidth))] += 1 }
        let kernel: [Double] = [1, 2, 3, 2, 1]
        var smooth = [Double](repeating: 0, count: n)
        for i in 0..<n {
            for (k, w) in kernel.enumerated() {
                let j = i + k - 2
                if j >= 0 && j < n { smooth[i] += w * hist[j] }
            }
        }
        smooth = smooth.map { $0 / 9 }

        // Local maxima, strongest first, dropping any too close to a stronger one.
        let window = Int(minSeparation / binWidth)
        var candidates: [(pos: Double, height: Double)] = []
        for i in 0..<n where smooth[i] >= Double(minCount) / 3 {
            let a = max(0, i - window), b = min(n - 1, i + window)
            if smooth[a...b].max() == smooth[i] {
                candidates.append((lo + (Double(i) + 0.5) * binWidth, smooth[i]))
            }
        }
        var peaks: [Double] = []
        for c in candidates.sorted(by: { $0.height > $1.height })
        where !peaks.contains(where: { abs($0 - c.pos) < minSeparation }) {
            peaks.append(c.pos)
        }

        var members = [[(value: Double, index: Int)]](repeating: [], count: peaks.count)
        for v in values {
            guard let best = peaks.indices.min(by: { abs(peaks[$0] - v.value) < abs(peaks[$1] - v.value) }),
                  abs(peaks[best] - v.value) <= reach else { continue }
            members[best].append(v)
        }
        return peaks.indices
            .filter { members[$0].count >= minCount }
            .map { Cluster(center: Stats.median(members[$0].map(\.value)) ?? peaks[$0], members: members[$0].map(\.index)) }
            .sorted { $0.center < $1.center }
    }

    static func nearest(_ u: Double, _ centers: [Double]) -> Double {
        centers.min { abs($0 - u) < abs($1 - u) } ?? u
    }

    static func calibrate(_ items: [CalibrationItem], charW: Double, lineH: Double) -> ColumnModel {
        let raw = items.map { $0.x0 / charW }
        let minCount = max(3, items.count / 150)
        let byPage = Dictionary(grouping: items.indices, by: { items[$0].page })

        // 1. First guess at the action column: the leftmost column with a decent share of lines.
        let initial = cluster(raw.enumerated().map { ($1, $0) }, minCount: minCount)
        let total = Double(items.count)
        let actionGuess = initial.first { Double($0.members.count) >= 0.05 * total }?.center
            ?? initial.first?.center ?? 0

        // 2. Each page's shift: line its own leftmost column up with the action column.
        var fits: [Int: ColumnModel.PageFit] = [:]
        for (page, idxs) in byPage {
            let own = cluster(idxs.map { (raw[$0], $0) }, minCount: 3)
            if let left = own.first(where: { abs($0.center - actionGuess) < 6 }) {
                fits[page] = .init(a: left.center - actionGuess, b: 0)
            } else {
                fits[page] = .init(a: 0, b: 0)
            }
        }

        func corrected(_ i: Int) -> Double {
            let f = fits[items[i].page]!
            return raw[i] - (f.a + f.b * items[i].y)
        }

        // 3. Refine: find the columns, then fit each page's shift and tilt against them.
        for _ in 0..<3 {
            let centers = cluster(items.indices.map { (corrected($0), $0) }, minCount: minCount).map(\.center)
            guard !centers.isEmpty else { break }
            for (page, idxs) in byPage {
                var ys: [Double] = [], offsets: [Double] = []
                for i in idxs {
                    let u = corrected(i)
                    let r = u - nearest(u, centers)
                    if abs(r) < 1.5 {
                        ys.append(items[i].y)
                        offsets.append(raw[i] - (u - r))
                    }
                }
                guard offsets.count >= 3 else { continue }
                let spread = (ys.max() ?? 0) - (ys.min() ?? 0)
                if offsets.count >= 10, spread > 0.4 {
                    let fit = Stats.linearFit(ys, offsets)
                    fits[page] = abs(fit.b) <= 3 ? .init(a: fit.a, b: fit.b) : .init(a: Stats.median(offsets) ?? 0, b: 0)
                } else {
                    fits[page] = .init(a: Stats.median(offsets) ?? 0, b: 0)
                }
            }
        }

        // 4. Final columns, named by what's in them.
        let final = cluster(items.indices.map { (corrected($0), $0) }, minCount: minCount)
        let columns = label(final, items: items)
        return ColumnModel(charW: charW, lineH: lineH, columns: columns,
                           allCenters: final.map(\.center), pageFits: fits)
    }

    static func isCueLike(_ text: String) -> Bool {
        let base = TextUtil.baseName(TextUtil.stripContd(text))
        return TextUtil.upperRatio(base) >= 0.8 && TextUtil.hasLetters(base)
            && base.count <= 40 && base.split(separator: " ").count <= 5
            && !TextUtil.isSceneHeading(text) && !TextUtil.isTransition(text)
    }

    static func label(_ clusters: [Cluster], items: [CalibrationItem]) -> [ColumnModel.Column] {
        struct Features {
            var center: Double, n: Int, headings: Int, cues: Int, parens: Int
        }
        let feats = clusters.map { c -> Features in
            let texts = c.members.map { items[$0].text }
            return Features(center: c.center, n: texts.count,
                            headings: texts.filter(TextUtil.isSceneHeading).count,
                            cues: texts.filter(isCueLike).count,
                            parens: texts.filter { $0.hasPrefix("(") }.count)
        }
        guard !feats.isEmpty else { return [] }
        let total = feats.reduce(0) { $0 + $1.n }

        var out: [ColumnModel.Column] = []
        // Action: the column holding the scene headings, else the leftmost substantial column.
        let action: Features
        if let h = feats.max(by: { $0.headings < $1.headings }), h.headings >= 2 {
            action = h
        } else {
            action = feats.first { Double($0.n) >= 0.05 * Double(total) } ?? feats[0]
        }
        out.append(.init(kind: .action, center: action.center, count: action.n))

        // Character: right of action, mostly short ALL-CAPS lines.
        let character = feats
            .filter { $0.center > action.center + 3 && Double($0.cues) / Double($0.n) >= 0.6 }
            .max { $0.cues < $1.cues }
        if let c = character { out.append(.init(kind: .character, center: c.center, count: c.n)) }

        // Parenthetical: mostly lines starting with "(".
        let paren = feats
            .filter { $0.center != character?.center && $0.center > action.center + 2 && Double($0.parens) / Double($0.n) >= 0.4 }
            .max { $0.parens < $1.parens }
        if let p = paren { out.append(.init(kind: .parenthetical, center: p.center, count: p.n)) }

        // Dialogue: the biggest remaining column between action and character.
        let upper = character?.center ?? .infinity
        let dialogue = feats
            .filter { $0.center > action.center + 2 && $0.center < upper - 2 && $0.center != paren?.center }
            .max { $0.n < $1.n }
        if let d = dialogue { out.append(.init(kind: .dialogue, center: d.center, count: d.n)) }

        return out
    }
}
