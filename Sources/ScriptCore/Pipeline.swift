import Foundation

public struct PipelineResult: Sendable {
    public var fountain: String
    public var report: String
    public var scores: [PageScore]
    public var cast: CastReport
    public var lines: [ClassifiedLine]
    public var model: ColumnModel
    public var elements: [Element]
}

public enum Pipeline {
    /// - Parameter renames: character-name decisions made by a person, applied after the automatic cast check.
    public static func run(_ doc: OCRDocument, renames: [String: String] = [:]) -> PipelineResult {
        let (lines, model) = Classifier.classify(doc)
        var (elements, flags) = Assembler.assemble(lines)
        var cast = CastCheck.analyze(&elements)
        if !renames.isEmpty {
            CastCheck.applyRenames(renames, to: &elements)
            cast.entries = CastCheck.entries(elements)
        }
        let fountain = FountainWriter.write(elements)
        let scores = Scoring.score(doc: doc, lines: lines, flags: flags)
        let report = Report.markdown(doc: doc, model: model, scores: scores, cast: cast)
        return PipelineResult(fountain: fountain, report: report, scores: scores, cast: cast,
                              lines: lines, model: model, elements: elements)
    }
}

enum Report {
    static func markdown(doc: OCRDocument, model: ColumnModel, scores: [PageScore], cast: CastReport) -> String {
        var s = "# \(doc.sourceFile)\n\n"
        let avg = scores.isEmpty ? 0 : scores.map(\.score).reduce(0, +) / scores.count
        let sources = Dictionary(grouping: scores, by: \.source).map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
        s += "Pages: \(scores.count) (\(sources)). Average score: \(avg).\n\n"

        s += "## Columns found\n\n| Column | Position (inches) | Lines |\n|---|---|---|\n"
        for c in model.columns.sorted(by: { $0.center < $1.center }) {
            let inches = c.center * model.charW * 8.5
            s += "| \(c.kind.rawValue) | \(String(format: "%.2f", inches)) | \(c.count) |\n"
        }

        s += "\n## Pages (lowest scores first)\n\n| Page | Score | Lines | OCR conf. | Off column | Dictionary | Notes |\n|---|---|---|---|---|---|---|\n"
        for p in scores.sorted(by: { $0.score < $1.score }) {
            s += "| \(p.page + 1) | \(p.score) | \(p.lineCount) | \(pct(p.ocrConfidence)) | \(pct(p.offColumn)) | \(pct(p.dictionaryRate)) | \(p.flags.joined(separator: "<br>")) |\n"
        }

        s += "\n## Cast (\(cast.entries.count) names)\n\n| Name | Cues | First page |\n|---|---|---|\n"
        for e in cast.entries {
            s += "| \(e.name) | \(e.count) | \((e.pages.first ?? 0) + 1) |\n"
        }

        let applied = cast.suggestions.filter(\.applied)
        let open = cast.suggestions.filter { !$0.applied }
        s += "\n## Name fixes made automatically\n\n"
        s += applied.isEmpty ? "None.\n" : applied.map { "- \($0.from) → \($0.to) (\($0.occurrences)×): \($0.reason)" }.joined(separator: "\n") + "\n"
        s += "\n## Names to check\n\n"
        s += open.isEmpty ? "None.\n" : open.map { "- \($0.from) (\($0.occurrences)×) and \($0.to): \($0.reason)" }.joined(separator: "\n") + "\n"
        if !cast.cuesWithoutDialogue.isEmpty {
            s += "\n## Cues with no dialogue (probably action read as a cue)\n\n"
            s += cast.cuesWithoutDialogue.map { "- \($0.name), page \($0.page + 1)" }.joined(separator: "\n") + "\n"
        }

        let allFlags = scores.flatMap { p in p.flags.map { "- Page \(p.page + 1): \($0)" } }
        s += "\n## All flags (\(allFlags.count))\n\n" + (allFlags.isEmpty ? "None." : allFlags.joined(separator: "\n")) + "\n"
        return s
    }

    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}
