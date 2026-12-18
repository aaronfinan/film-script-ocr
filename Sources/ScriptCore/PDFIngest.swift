import AppKit
import Foundation
import PDFKit
import Vision

public struct OCROptions: Sendable {
    public var dpi: Double = 300
    /// Vision's spelling correction. Helps ordinary words but can "fix" character names.
    public var languageCorrection = true
    /// Use the PDF's own text when a page has a text layer.
    public var useTextLayer = true
    /// 1-based, inclusive.
    public var pageRange: ClosedRange<Int>?
    public var maxConcurrentPages = 4
    /// Re-read large gaps on each page to catch lines Vision skipped.
    public var recoverGaps = true

    public init() {}
}

public enum OCRError: Error, CustomStringConvertible {
    case cannotOpen(URL)
    case renderFailed(Int)

    public var description: String {
        switch self {
        case .cannotOpen(let url): return "Could not open PDF: \(url.path)"
        case .renderFailed(let page): return "Could not render page \(page + 1)"
        }
    }
}

public enum PDFIngest {
    /// Reads every page: the text layer when there is one, otherwise Vision OCR. Pages run in parallel.
    public static func run(url: URL, options: OCROptions,
                           progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }) throws -> OCRDocument {
        guard let doc = PDFDocument(url: url) else { throw OCRError.cannotOpen(url) }
        let count = doc.pageCount
        var indices = Array(0..<count)
        if let r = options.pageRange {
            let lo = max(0, r.lowerBound - 1), hi = min(count - 1, r.upperBound - 1)
            indices = lo <= hi ? Array(lo...hi) : []
        }

        final class Box: @unchecked Sendable {
            var pages: [OCRPage?]
            var done = 0
            var error: Error?
            /// Set once the Neural Engine has failed for a page, so later pages go straight to the CPU.
            var preferCPU = false
            let lock = NSLock()
            init(_ n: Int) { pages = Array(repeating: nil, count: n) }
        }
        let box = Box(indices.count)
        // Vision's neural engine fails if too many requests run at once.
        let slots = DispatchSemaphore(value: options.maxConcurrentPages)

        DispatchQueue.concurrentPerform(iterations: indices.count) { i in
            let pageIndex = indices[i]
            slots.wait()
            defer { slots.signal() }
            do {
                // PDFKit isn't thread-safe, so each worker opens its own copy.
                guard let local = PDFDocument(url: url), let page = local.page(at: pageIndex) else {
                    throw OCRError.renderFailed(pageIndex)
                }
                // Vision's Neural Engine model sometimes fails to load under load ("e5rt" errors).
                // Retry, then fall back to the CPU, then record the page as failed rather than stopping.
                var read: OCRPage?
                box.lock.lock(); let preferCPU = box.preferCPU; box.lock.unlock()
                let ladder = preferCPU ? [true, true] : [false, false, true, true]
                for (attempt, cpuOnly) in ladder.enumerated() where read == nil {
                    if attempt > 0 { Thread.sleep(forTimeInterval: 0.6 * Double(attempt)) }
                    read = try? readPage(page, index: pageIndex, options: options, cpuOnly: cpuOnly)
                    if read != nil, cpuOnly, !preferCPU { box.lock.lock(); box.preferCPU = true; box.lock.unlock() }
                }
                let result = read ?? OCRPage(index: pageIndex, source: "failed", lines: [])
                box.lock.lock()
                box.pages[i] = result
                box.done += 1
                let done = box.done
                box.lock.unlock()
                progress(done, indices.count)
            } catch {
                box.lock.lock()
                if box.error == nil { box.error = error }
                box.lock.unlock()
            }
        }
        if let error = box.error { throw error }
        return OCRDocument(sourceFile: url.lastPathComponent, pages: box.pages.compactMap { $0 })
    }

    static func readPage(_ page: PDFPage, index: Int, options: OCROptions, cpuOnly: Bool = false) throws -> OCRPage {
        if options.useTextLayer, let lines = textLayerLines(page) {
            return OCRPage(index: index, source: "textlayer", lines: lines)
        }
        guard let image = render(page, dpi: options.dpi) else { throw OCRError.renderFailed(index) }
        var lines = try visionLines(image, languageCorrection: options.languageCorrection, cpuOnly: cpuOnly)
        if options.recoverGaps {
            lines += try recoverGaps(image, lines: lines, languageCorrection: options.languageCorrection, cpuOnly: cpuOnly)
        }
        return OCRPage(index: index, source: "vision", lines: lines)
    }

    /// Vision skips some lines: very short ones (a one-letter cue like "M") and ones under watermarks.
    /// Re-reads every unusually large vertical gap as an enlarged strip and returns any new lines found.
    static func recoverGaps(_ image: CGImage, lines: [OCRLine], languageCorrection: Bool, cpuOnly: Bool = false) throws -> [OCRLine] {
        let sorted = lines.sorted { $0.midY < $1.midY }
        let diffs = zip(sorted, sorted.dropFirst()).map { $1.midY - $0.midY }.filter { $0 > 0.008 && $0 < 0.03 }
        guard let spacing = Stats.median(diffs) else { return [] }

        var found: [OCRLine] = []
        let w = Double(image.width), h = Double(image.height)
        for (a, b) in zip(sorted, sorted.dropFirst()) where b.midY - a.midY > 2.3 * spacing {
            let top = a.y1 + 0.002, bottom = b.y0 - 0.002
            guard bottom - top > 0.6 * spacing else { continue }
            let rect = CGRect(x: 0, y: top * h, width: w, height: (bottom - top) * h).integral
            guard let strip = image.cropping(to: rect), let big = scaled(strip, by: 2) else { continue }
            for l in try visionLines(big, languageCorrection: languageCorrection, cpuOnly: cpuOnly) {
                let t = l.text.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty, l.confidence >= 0.3 else { continue }
                // Map strip coordinates back to the page.
                let y0 = top + l.y0 * (bottom - top), y1 = top + l.y1 * (bottom - top)
                let line = OCRLine(text: t, alternatives: l.alternatives, confidence: l.confidence,
                                   x0: l.x0, y0: y0, x1: l.x1, y1: y1)
                let overlaps = lines.contains { abs($0.midY - line.midY) < 0.4 * spacing && $0.x0 < line.x1 && line.x0 < $0.x1 }
                if !overlaps { found.append(line) }
            }
        }
        return found
    }

    static func scaled(_ image: CGImage, by factor: Int) -> CGImage? {
        let w = image.width * factor, h = image.height * factor
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// True when the page contains a large image, i.e. it's a scan. Scans sometimes carry an old,
    /// invisible OCR text layer whose order and positions are unreliable, so those get fresh OCR.
    static func isScannedPage(_ page: PDFPage) -> Bool {
        guard let cgPage = page.pageRef, let dict = cgPage.dictionary else { return false }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources), let resources else { return false }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return false }

        final class Found { var big = false }
        let found = Found()
        CGPDFDictionaryApplyBlock(xobjects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let sd = CGPDFStreamGetDictionary(stream) else { return true }
            var subtype: UnsafePointer<Int8>?
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            if CGPDFDictionaryGetName(sd, "Subtype", &subtype), let subtype, String(cString: subtype) == "Image",
               CGPDFDictionaryGetInteger(sd, "Width", &width), CGPDFDictionaryGetInteger(sd, "Height", &height),
               width * height >= 1_000_000 {
                found.big = true
                return false
            }
            return true
        }, nil)
        return found.big
    }

    /// Lines from the PDF's own text, if the page has a usable text layer.
    static func textLayerLines(_ page: PDFPage) -> [OCRLine]? {
        guard !isScannedPage(page) else { return nil }
        guard let s = page.string, s.trimmingCharacters(in: .whitespacesAndNewlines).count > 40 else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard let selection = page.selection(for: bounds) else { return nil }
        var out: [OCRLine] = []
        for lineSel in selection.selectionsByLine() {
            guard let t = lineSel.string?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
            let b = lineSel.bounds(for: page)
            out.append(OCRLine(
                text: t,
                x0: (b.minX - bounds.minX) / bounds.width,
                y0: 1 - (b.maxY - bounds.minY) / bounds.height,
                x1: (b.maxX - bounds.minX) / bounds.width,
                y1: 1 - (b.minY - bounds.minY) / bounds.height))
        }
        return out.isEmpty ? nil : out
    }

    /// Renders a page to a bitmap, respecting the page's rotation.
    static func render(_ page: PDFPage, dpi: Double) -> CGImage? {
        var b = page.bounds(for: .mediaBox)
        if page.rotation % 180 != 0 { b = CGRect(x: 0, y: 0, width: b.height, height: b.width) }
        let scale = dpi / 72
        let size = NSSize(width: b.width * scale, height: b.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    static func visionLines(_ image: CGImage, languageCorrection: Bool, cpuOnly: Bool = false) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languageCorrection
        request.recognitionLanguages = ["en-US"]
        if cpuOnly, let stages = try? request.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var out: [OCRLine] = []
        for obs in request.results ?? [] {
            let candidates = obs.topCandidates(3)
            guard let best = candidates.first else { continue }
            let bb = obs.boundingBox
            out.append(OCRLine(
                text: best.string,
                alternatives: candidates.dropFirst().map(\.string),
                confidence: Double(best.confidence),
                x0: bb.minX, y0: 1 - bb.maxY, x1: bb.maxX, y1: 1 - bb.minY))
        }
        return out
    }
}
