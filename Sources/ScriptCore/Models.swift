import Foundation

/// One line of text found on a page. Coordinates are normalised to 0...1 with the origin at the top left.
public struct OCRLine: Codable, Sendable, Equatable {
    public var text: String
    /// Other readings Vision offered for this line, best first (empty for merged or text-layer lines).
    public var alternatives: [String]
    public var confidence: Double
    public var x0: Double
    public var y0: Double
    public var x1: Double
    public var y1: Double

    public init(text: String, alternatives: [String] = [], confidence: Double = 1,
                x0: Double, y0: Double, x1: Double, y1: Double) {
        self.text = text
        self.alternatives = alternatives
        self.confidence = confidence
        self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1
    }

    public var midY: Double { (y0 + y1) / 2 }
    public var height: Double { y1 - y0 }
    public var width: Double { x1 - x0 }
}

public struct OCRPage: Codable, Sendable {
    /// 0-based page index in the PDF.
    public var index: Int
    /// "vision" or "textlayer".
    public var source: String
    public var lines: [OCRLine]

    public init(index: Int, source: String, lines: [OCRLine]) {
        self.index = index; self.source = source; self.lines = lines
    }
}

public struct OCRDocument: Codable, Sendable {
    public var sourceFile: String
    public var pages: [OCRPage]
    /// Pages Vision couldn't read even after retrying; a document with any shouldn't be cached.
    public var failedPages: [Int] { pages.filter { $0.source == "failed" }.map(\.index) }

    public init(sourceFile: String, pages: [OCRPage]) {
        self.sourceFile = sourceFile; self.pages = pages
    }
}

public enum LineKind: String, Codable, Sendable {
    case sceneHeading, action, character, parenthetical, dialogue, transition, centered, clutter, titlePage
}

/// A line after column calibration and classification.
public struct ClassifiedLine: Sendable {
    public var page: Int
    public var text: String
    public var alternatives: [String]
    public var kind: LineKind
    /// How close the line sits to its column, 0...1.
    public var columnConfidence: Double
    public var ocrConfidence: Double
    /// Vertical distance from the previous content line on the same page, in line heights (0 for the first line on a page).
    public var gapBefore: Double
    /// Corrected left edge, in character widths from the page's left edge.
    public var u: Double
    public var y0: Double
    /// The right-hand speaker of dual dialogue (two speeches side by side).
    public var dual: Bool = false
    /// The line's box on the page (normalised, top-left origin), for drawing overlays.
    public var x0: Double = 0
    public var x1: Double = 0
    public var y1: Double = 0
}

public enum DialoguePart: Sendable, Equatable {
    case parenthetical(String)
    case speech(String)
    /// Song lyrics: line breaks are kept.
    case lyrics([String])
}

/// A screenplay element ready to be written as Fountain.
public struct Element: Sendable {
    public enum Kind: String, Sendable { case sceneHeading, action, dialogue, transition, centered, titlePage, lyrics }
    public var kind: Kind
    /// The heading, action or transition text; for dialogue, the character cue.
    public var text: String
    public var cueAlternatives: [String] = []
    public var parts: [DialoguePart] = []
    /// 0-based page the element starts on.
    public var page: Int
    /// Written with Fountain's dual-dialogue marker (^).
    public var dual = false
    /// Left edge in character widths (used to read title pages).
    public var u: Double = 0

    public init(kind: Kind, text: String, cueAlternatives: [String] = [], parts: [DialoguePart] = [], page: Int,
                dual: Bool = false, u: Double = 0) {
        self.kind = kind; self.text = text; self.cueAlternatives = cueAlternatives; self.parts = parts; self.page = page
        self.dual = dual; self.u = u
    }
}

public struct PageFlag: Sendable {
    /// 0-based page index.
    public var page: Int
    public var message: String
}
