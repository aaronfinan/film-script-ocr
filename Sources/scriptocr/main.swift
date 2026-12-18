import Foundation
import ScriptCore

let usage = """
Usage: scriptocr <script.pdf> [options]

Turns a screenplay PDF into a Fountain file, plus a report with page scores and a cast check.

Options:
  -o, --output <file>       Fountain file to write (default: next to the PDF)
  --pages <a-b>             Only read these pages (1-based)
  --reocr                   Ignore the saved OCR result and read the PDF again
  --no-lang-correction      Turn off Vision's spelling correction
  --no-text-layer           Always OCR, even if the PDF has text
  --dump-lines              Also write a .lines.tsv file with every classified line (for tuning)
"""

var args = Array(CommandLine.arguments.dropFirst())
var input: URL?
var output: URL?
var options = OCROptions()
var reocr = false
var dumpLines = false

while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "-h", "--help":
        print(usage); exit(0)
    case "-o", "--output":
        guard !args.isEmpty else { print(usage); exit(1) }
        output = URL(fileURLWithPath: args.removeFirst())
    case "--pages":
        guard !args.isEmpty else { print(usage); exit(1) }
        let parts = args.removeFirst().split(separator: "-").compactMap { Int($0) }
        guard let lo = parts.first else { print(usage); exit(1) }
        options.pageRange = lo...(parts.count > 1 ? parts[1] : lo)
    case "--reocr": reocr = true
    case "--no-lang-correction": options.languageCorrection = false
    case "--no-text-layer": options.useTextLayer = false
    case "--dump-lines": dumpLines = true
    default:
        if a.hasPrefix("-") { print("Unknown option \(a)\n\n\(usage)"); exit(1) }
        input = URL(fileURLWithPath: a)
    }
}

guard let input else { print(usage); exit(1) }
let base = input.deletingPathExtension()
let fountainURL = output ?? base.appendingPathExtension("fountain")
let stem = fountainURL.deletingPathExtension()
var cacheName = base.lastPathComponent
if let r = options.pageRange { cacheName += ".p\(r.lowerBound)-\(r.upperBound)" }
if !options.languageCorrection { cacheName += ".nolc" }
if !options.useTextLayer { cacheName += ".notl" }
let cacheURL = base.deletingLastPathComponent().appendingPathComponent(cacheName + ".ocr.json")

do {
    let start = Date()
    let doc: OCRDocument
    if !reocr, let data = try? Data(contentsOf: cacheURL), let cached = try? JSONDecoder().decode(OCRDocument.self, from: data) {
        print("Using saved OCR result: \(cacheURL.lastPathComponent)")
        doc = cached
    } else {
        print("Reading \(input.lastPathComponent)…")
        doc = try PDFIngest.run(url: input, options: options) { done, total in
            if done % 10 == 0 || done == total {
                FileHandle.standardError.write("  \(done)/\(total) pages\n".data(using: .utf8)!)
            }
        }
        if doc.failedPages.isEmpty {
            try JSONEncoder().encode(doc).write(to: cacheURL)
        } else {
            print("Couldn't read pages \(doc.failedPages.map { String($0 + 1) }.joined(separator: ", ")); run again to retry them.")
        }
        print(String(format: "OCR took %.1fs", Date().timeIntervalSince(start)))
    }

    let result = Pipeline.run(doc)
    try result.fountain.write(to: fountainURL, atomically: true, encoding: .utf8)
    let reportURL = stem.appendingPathExtension("report.md")
    try result.report.write(to: reportURL, atomically: true, encoding: .utf8)

    if dumpLines {
        var tsv = "page\tkind\tu\tgap\tcolconf\tocrconf\ttext\n"
        for l in result.lines {
            tsv += "\(l.page + 1)\t\(l.kind.rawValue)\t\(String(format: "%.1f", l.u))\t\(String(format: "%.1f", l.gapBefore))\t\(String(format: "%.2f", l.columnConfidence))\t\(String(format: "%.2f", l.ocrConfidence))\t\(l.text)\n"
        }
        try tsv.write(to: stem.appendingPathExtension("lines.tsv"), atomically: true, encoding: .utf8)
    }

    let avg = result.scores.isEmpty ? 0 : result.scores.map(\.score).reduce(0, +) / result.scores.count
    let low = result.scores.filter { $0.score < 70 }.map { String($0.page + 1) }
    print("Wrote \(fountainURL.path)")
    print("Wrote \(reportURL.path)")
    print("Pages: \(result.scores.count), average score \(avg), below 70: \(low.isEmpty ? "none" : low.joined(separator: ", "))")
    print("Characters: \(result.cast.entries.count), name fixes: \(result.cast.suggestions.filter(\.applied).count), names to check: \(result.cast.suggestions.filter { !$0.applied }.count)")
    print(String(format: "Total time %.1fs", Date().timeIntervalSince(start)))
} catch {
    FileHandle.standardError.write("Error: \(error)\n".data(using: .utf8)!)
    exit(1)
}
