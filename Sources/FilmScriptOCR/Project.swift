import AppKit
import CryptoKit
import Foundation
import Observation
import ScriptCore

/// What the person has decided about a script; saved so reopening the PDF picks up where they left off.
struct SavedState: Codable {
    /// Character renames, old name → new name (names without extensions like (V.O.)).
    var renames: [String: String] = [:]
    /// Suggestions marked "different people", as "FROM→TO".
    var keptSeparate: Set<String> = []
    /// Pages whose Fountain was edited by hand or re-read by AI (0-based page → Fountain).
    var pageEdits: [Int: String] = [:]
    /// Pages whose text came from the AI.
    var aiPages: Set<Int> = []
}

struct CastMember: Identifiable, Hashable {
    var name: String
    var count: Int
    var pages: [Int]
    var id: String { name }
}

@MainActor @Observable
final class Project {
    enum Phase: Equatable {
        case reading(done: Int, total: Int)
        case ready
        case failed(String)
    }

    let url: URL
    var phase: Phase = .reading(done: 0, total: 0)
    private(set) var doc: OCRDocument?
    private(set) var result: PipelineResult?
    private(set) var generated: [Int: String] = [:]
    private(set) var titleBlock: String?
    private(set) var cast: [CastMember] = []
    var state = SavedState() { didSet { save(); refreshCast() } }
    var aiBusy: Set<Int> = []
    var aiMessage: String?

    let renderer: PageRenderer
    private let folder: URL

    var name: String { url.deletingPathExtension().lastPathComponent }
    var pageCount: Int { doc?.pages.count ?? 0 }

    init(url: URL) {
        self.url = url
        renderer = PageRenderer(url: url)
        folder = Project.storageFolder(for: url)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
           let saved = try? JSONDecoder().decode(SavedState.self, from: data) {
            state = saved
        }
        Task { await load() }
    }

    // MARK: Loading

    /// Each PDF gets a folder in Application Support, keyed by its path, size and date, so the
    /// script's own folder is never written to and a changed PDF is read again.
    static func storageFolder(for url: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let date = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = SHA256.hash(data: Data("\(url.standardizedFileURL.path)|\(size)|\(Int(date))".utf8))
            .prefix(10).map { String(format: "%02x", $0) }.joined()
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Film Script OCR/Scripts/\(key)")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func load(reread: Bool = false) async {
        let cache = folder.appendingPathComponent("ocr.json")
        let url = self.url
        phase = .reading(done: 0, total: 0)
        // Stops App Nap slowing the OCR down when the window is in the background.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                             reason: "Reading script pages")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let doc = try await Task.detached(priority: .userInitiated) { () throws -> OCRDocument in
                if !reread, let data = try? Data(contentsOf: cache),
                   let cached = try? JSONDecoder().decode(OCRDocument.self, from: data) {
                    return cached
                }
                let doc = try PDFIngest.run(url: url, options: OCROptions()) { done, total in
                    Task { @MainActor [weak self] in self?.phase = .reading(done: done, total: total) }
                }
                if doc.failedPages.isEmpty { try? JSONEncoder().encode(doc).write(to: cache) }
                return doc
            }.value
            self.doc = doc
            await rebuild()
            phase = .ready
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    /// Runs the layout, assembly and cast check again (after a rename, for example). Takes well under a second.
    func rebuild() async {
        guard let doc else { return }
        let renames = resolvedRenames()
        let result = await Task.detached(priority: .userInitiated) { Pipeline.run(doc, renames: renames) }.value
        let split = FountainWriter.pages(result.elements)
        self.result = result
        generated = split.pages
        titleBlock = split.title
        refreshCast()
    }

    /// Follows chains (A→B, B→C) so every old name goes straight to its final name.
    private func resolvedRenames() -> [String: String] {
        var out: [String: String] = [:]
        for from in state.renames.keys {
            var to = from, steps = 0
            while let next = state.renames[to], next != to, steps < 20 { to = next; steps += 1 }
            if to != from { out[from] = to }
        }
        return out
    }

    private func save() {
        try? JSONEncoder().encode(state).write(to: folder.appendingPathComponent("state.json"))
    }

    // MARK: Pages

    func score(_ page: Int) -> PageScore? { result?.scores.first { $0.page == page } }

    func text(of page: Int) -> String { state.pageEdits[page] ?? generated[page] ?? "" }

    func isEdited(_ page: Int) -> Bool { state.pageEdits[page] != nil }

    func lines(on page: Int) -> [ClassifiedLine] { result?.lines.filter { $0.page == page } ?? [] }

    func needsReview(_ page: Int, threshold: Int) -> Bool {
        !isEdited(page) && (score(page)?.score ?? 100) < threshold
    }

    func setText(_ new: String, for page: Int) {
        guard new != text(of: page) else { return }
        state.pageEdits[page] = new
        state.aiPages.remove(page)
    }

    func revert(_ page: Int) {
        state.pageEdits[page] = nil
        state.aiPages.remove(page)
    }

    // MARK: Fountain

    var fountain: String {
        var blocks = titleBlock.map { [$0] } ?? []
        for p in 0..<pageCount {
            let t = text(of: p).trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { blocks.append(t) }
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    // MARK: Cast

    /// Built from the finished per-page Fountain, so hand-edited and AI pages count too.
    private func refreshCast() {
        var counts: [String: Int] = [:]
        var pages: [String: Set<Int>] = [:]
        for p in 0..<pageCount {
            for name in FountainCues.names(in: text(of: p)) {
                counts[name, default: 0] += 1
                pages[name, default: []].insert(p)
            }
        }
        cast = counts.map { CastMember(name: $0.key, count: $0.value, pages: (pages[$0.key] ?? []).sorted()) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    var autoFixes: [CastReport.Suggestion] { result?.cast.suggestions.filter(\.applied) ?? [] }

    /// Suggestions still waiting for a decision.
    var openSuggestions: [CastReport.Suggestion] {
        let names = Set(cast.map(\.name))
        return (result?.cast.suggestions ?? []).filter {
            !$0.applied && !state.keptSeparate.contains("\($0.from)→\($0.to)")
                && names.contains($0.from) && names.contains($0.to)
        }
        .sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }

    func rename(_ from: String, to: String) {
        let to = to.trimmingCharacters(in: .whitespaces).uppercased()
        guard !to.isEmpty, to != from else { return }
        state.renames[from] = to
        // Hand-edited and AI pages don't come from the pipeline, so rename their cues directly.
        for (p, text) in state.pageEdits { state.pageEdits[p] = FountainCues.rename(text, from: from, to: to) }
        Task { await rebuild() }
    }

    func keepSeparate(_ s: CastReport.Suggestion) {
        state.keptSeparate.insert("\(s.from)→\(s.to)")
    }

    // MARK: AI

    func readWithAI(pages: [Int], settings: AISettings) async {
        guard let key = Keychain.get(settings.provider.rawValue), !key.isEmpty else {
            aiMessage = "Add an API key in Settings first."
            return
        }
        aiMessage = nil
        let names = cast.prefix(80).map(\.name)
        var failures: [String] = []
        // Two pages at a time keeps within the providers' rate limits.
        let renderer = self.renderer
        let addTask = { (group: inout TaskGroup<(Int, Result<String, Error>)>, p: Int, previous: String) in
            group.addTask {
                do {
                    guard let jpeg = await renderer.jpeg(page: p) else { throw AIError.message("Couldn't render the page.") }
                    let text = try await AIPageReader.read(jpeg: jpeg, provider: settings.provider, model: settings.model,
                                                           key: key, castNames: names, previousPage: previous)
                    return (p, .success(text))
                } catch {
                    return (p, .failure(error))
                }
            }
        }
        await withTaskGroup(of: (Int, Result<String, Error>).self) { group in
            var queue = pages[...]
            for _ in 0..<2 {
                guard let p = queue.popFirst() else { break }
                aiBusy.insert(p)
                addTask(&group, p, p > 0 ? String(text(of: p - 1).suffix(400)) : "")
            }
            for await (p, outcome) in group {
                aiBusy.remove(p)
                switch outcome {
                case .success(let text):
                    state.pageEdits[p] = text
                    state.aiPages.insert(p)
                case .failure(let error):
                    failures.append("Page \(p + 1): \(error.localizedDescription)")
                }
                if let n = queue.popFirst() {
                    aiBusy.insert(n)
                    addTask(&group, n, n > 0 ? String(text(of: n - 1).suffix(400)) : "")
                }
            }
        }
        if !failures.isEmpty { aiMessage = failures.prefix(3).joined(separator: "\n") }
    }
}

/// Finds and renames character cues in Fountain text.
enum FountainCues {
    static func isCue(_ lines: [Substring], _ i: Int) -> Bool {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, i + 1 < lines.count,
              !lines[i + 1].trimmingCharacters(in: .whitespaces).isEmpty,
              i == 0 || lines[i - 1].trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if line.hasPrefix("@") { return true }
        if let first = line.first, "!.>~#=[".contains(first) { return false }
        if line.hasSuffix("TO:") { return false }
        let upper = line.uppercased()
        for p in ["INT.", "EXT.", "INT ", "EXT ", "EST.", "I/E", "INT/", "EXT/"] where upper.hasPrefix(p) { return false }
        let letters = line.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        let head = line.split(separator: "(").first.map(String.init) ?? line
        return head == head.uppercased()
    }

    static func names(in text: String) -> [String] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.indices.filter { isCue(lines, $0) }.map { name(of: lines[$0]) }.filter { !$0.isEmpty }
    }

    static func name(of line: Substring) -> String {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("@") { s.removeFirst() }
        if s.hasSuffix("^") { s.removeLast() }
        return CastCheck.cueName(s.trimmingCharacters(in: .whitespaces))
    }

    static func rename(_ text: String, from: String, to: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for i in lines.indices where isCue(lines, i) && name(of: lines[i]) == from {
            let line = String(lines[i])
            if let range = line.range(of: from) { lines[i] = Substring(line.replacingCharacters(in: range, with: to)) }
        }
        return lines.joined(separator: "\n")
    }
}
