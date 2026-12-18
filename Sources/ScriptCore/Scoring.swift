import Foundation

public struct PageScore: Sendable {
    /// 0-based page index.
    public var page: Int
    /// 0...100.
    public var score: Int
    public var source: String
    public var lineCount: Int
    public var ocrConfidence: Double
    /// Share of lines that don't sit in a column.
    public var offColumn: Double
    /// Share of ordinary (lowercase) words found in the dictionary.
    public var dictionaryRate: Double
    public var flags: [String]
}

public enum Scoring {
    public static func score(doc: OCRDocument, lines: [ClassifiedLine], flags: [PageFlag]) -> [PageScore] {
        let byPage = Dictionary(grouping: lines.filter { $0.kind != .clutter }, by: \.page)
        let flagsByPage = Dictionary(grouping: flags, by: \.page)

        return doc.pages.map { p in
            let ls = byPage[p.index] ?? []
            let pageFlags = (flagsByPage[p.index] ?? []).map(\.message)
            guard !ls.isEmpty else {
                return PageScore(page: p.index, score: 0, source: p.source, lineCount: 0, ocrConfidence: 0,
                                 offColumn: 0, dictionaryRate: 0,
                                 flags: pageFlags + [p.source == "failed" ? "This page couldn't be read: open the script again to retry, or re-read it with AI" : "No text found"])
            }
            let confidence = ls.map(\.ocrConfidence).reduce(0, +) / Double(ls.count)
            let offColumn = Double(ls.filter { $0.columnConfidence < 0.6 && $0.kind != .transition }.count) / Double(ls.count)

            var words = 0, known = 0
            for l in ls {
                for w in l.text.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }) {
                    let word = String(w).trimmingCharacters(in: CharacterSet(charactersIn: "'’"))
                    guard word.count >= 3, word.first?.isLowercase == true else { continue }
                    words += 1
                    if WordList.contains(word) { known += 1 }
                }
            }
            let dictionaryRate = words >= 10 ? Double(known) / Double(words) : 1
            let suspicious = ls.flatMap { TextUtil.suspiciousWords($0.text) }
            var allFlags = pageFlags
            if !suspicious.isEmpty {
                allFlags.append("\(suspicious.count) damaged-looking word\(suspicious.count == 1 ? "" : "s"): \(suspicious.prefix(5).joined(separator: ", "))")
            }

            let raw = 100 * (0.3 * confidence + 0.4 * dictionaryRate + 0.3 * (1 - offColumn)) - 6 * Double(pageFlags.count) - min(30, 4 * Double(suspicious.count))
            return PageScore(page: p.index, score: Int(max(0, min(100, raw)).rounded()), source: p.source,
                             lineCount: ls.count, ocrConfidence: confidence, offColumn: offColumn,
                             dictionaryRate: dictionaryRate, flags: allFlags)
        }
    }
}
