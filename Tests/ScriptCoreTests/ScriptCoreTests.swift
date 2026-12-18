import XCTest
@testable import ScriptCore

final class TextTests: XCTestCase {
    func testContdIsRemovedFromCues() {
        for cue in ["BOND (CONT'D)", "BOND (CONT’D)", "BOND (cont'd)", "BOND (CONTD)", "BOND (CONT.)",
                    "BOND (CONTINUING)", "BOND {CONT'D)", "BOND (C0NT'D)", "BOND (CONT"] {
            XCTAssertEqual(TextUtil.stripContd(cue), "BOND", cue)
        }
        XCTAssertEqual(TextUtil.stripContd("BOND (V.O.) (CONT'D)"), "BOND (V.O.)")
        XCTAssertEqual(TextUtil.stripContd("M (O.S.)"), "M (O.S.)")
    }

    func testJoiningWrappedLines() {
        XCTAssertEqual(TextUtil.join("If the fireworks are meant to", "impress me"), "If the fireworks are meant to impress me")
        XCTAssertEqual(TextUtil.join("a some-", "thing else"), "a something else")
        XCTAssertEqual(TextUtil.join("a well-", "known face"), "a well-known face")
        XCTAssertEqual(TextUtil.join("the second is--", "She ducks"), "the second is-- She ducks")
    }

    func testSceneHeadings() {
        XCTAssertTrue(TextUtil.isSceneHeading("INT. MODERN OFFICE -- NIGHT"))
        XCTAssertTrue(TextUtil.isSceneHeading("EXT, LE CHIFFRE'S YACHT - SUNSET"))
        XCTAssertTrue(TextUtil.isSceneHeading("INT./EXT. CAR - DAY"))
        XCTAssertFalse(TextUtil.isSceneHeading("INTERIOR DESIGN is his passion."))
    }

    func testDamagedWords() {
        XCTAssertEqual(TextUtil.suspiciousWords("Not wei1. He'11 fold лац"), ["wei1.", "He'11", "лац"])
        XCTAssertEqual(TextUtil.suspiciousWords("MI6 sent a Double-0 at 6pm on the 19th"), [])
    }
}

final class AssemblerTests: XCTestCase {
    func line(_ page: Int, _ kind: LineKind, _ text: String, gap: Double = 1) -> ClassifiedLine {
        ClassifiedLine(page: page, text: text, alternatives: [], kind: kind, columnConfidence: 1,
                       ocrConfidence: 1, gapBefore: gap, u: 0, y0: 0)
    }

    func testDialogueIsJoinedIntoOneLinePerPart() {
        let lines = [
            line(0, .character, "DRYDEN", gap: 0),
            line(0, .dialogue, "Kept you waiting, did she?"),
            line(0, .parenthetical, "(reads the answer in"),
            line(0, .parenthetical, "his face)"),
            line(0, .dialogue, "Well, never mind, the"),
            line(0, .dialogue, "second is--"),
        ]
        let (els, flags) = Assembler.assemble(lines)
        XCTAssertTrue(flags.isEmpty)
        XCTAssertEqual(els.count, 1)
        XCTAssertEqual(els[0].parts, [.speech("Kept you waiting, did she?"),
                                      .parenthetical("(reads the answer in his face)"),
                                      .speech("Well, never mind, the second is--")])
    }

    func testSpeechContinuesAcrossPageBreakAndContdIsDropped() {
        let lines = [
            line(0, .character, "BOND", gap: 0),
            line(0, .dialogue, "At least nobody will have to"),
            line(0, .clutter, "(MORE)"),
            line(1, .clutter, "CONTINUED:"),
            line(1, .character, "BOND (CONT'D)", gap: 0),
            line(1, .dialogue, "ask who to thank."),
        ]
        let (els, _) = Assembler.assemble(lines)
        XCTAssertEqual(els.count, 1)
        XCTAssertEqual(els[0].text, "BOND")
        XCTAssertEqual(els[0].parts, [.speech("At least nobody will have to ask who to thank.")])
    }

    func testActionParagraphsAndBlankLines() {
        let lines = [
            line(0, .sceneHeading, "INT. MODERN OFFICE -- NIGHT", gap: 0),
            line(0, .action, "Glass desks, lit only by the", gap: 2),
            line(0, .action, "city below."),
            line(0, .action, "Harlow enters.", gap: 2),
        ]
        let (els, _) = Assembler.assemble(lines)
        XCTAssertEqual(els.map(\.text), ["INT. MODERN OFFICE -- NIGHT", "Glass desks, lit only by the city below.", "Harlow enters."])
    }

    func testCuelessDialogueIsFlaggedOnce() {
        let lines = [
            line(0, .action, "Bond waits.", gap: 0),
            line(0, .dialogue, "Or yourself! You walked", gap: 3),
            line(0, .dialogue, "into a bank vault!"),
        ]
        let (els, flags) = Assembler.assemble(lines)
        XCTAssertEqual(flags.count, 1)
        XCTAssertEqual(els.last?.text, "Or yourself! You walked into a bank vault!")
    }
}

final class FountainTests: XCTestCase {
    func testFountainOutput() {
        let els = [
            Element(kind: .sceneHeading, text: "INT. MODERN OFFICE -- NIGHT", page: 0),
            Element(kind: .action, text: "RESTROOM", page: 0),
            Element(kind: .action, text: "He reads *the* file_name.", page: 0),
            Element(kind: .dialogue, text: "McCOY (V.O.) (CONT'D)", parts: [.speech("Right.")], page: 0),
            Element(kind: .transition, text: "CUT TO:", page: 0),
            Element(kind: .transition, text: "FADE OUT.", page: 0),
        ]
        XCTAssertEqual(FountainWriter.write(els), """
        INT. MODERN OFFICE - NIGHT

        !RESTROOM

        He reads \\*the\\* file\\_name.

        @McCOY (V.O.)
        Right.

        CUT TO:

        >FADE OUT.

        """)
    }
}

final class CastTests: XCTestCase {
    func cue(_ name: String, alts: [String] = []) -> Element {
        Element(kind: .dialogue, text: name, cueAlternatives: alts, parts: [.speech("Hi.")], page: 0)
    }

    func testLookalikeAndAlternativeFixes() {
        var els: [Element] = Array(repeating: cue("DRYDEN"), count: 5)
        els.append(cue("DRY0EN"))
        els.append(cue("DRYDER", alts: ["DRYDEN"]))
        els.append(contentsOf: Array(repeating: cue("GUARD #1"), count: 4))
        els.append(cue("GUARD #2"))
        els.append(contentsOf: Array(repeating: cue("BOND"), count: 4))
        els.append(cue("JAMES BOND"))
        let report = CastCheck.analyze(&els)
        XCTAssertEqual(els.filter { $0.text == "DRYDEN" }.count, 7)
        XCTAssertEqual(els.filter { $0.text == "GUARD #2" }.count, 1, "numbered characters are never merged")
        XCTAssertEqual(els.filter { $0.text == "JAMES BOND" }.count, 1, "possible same person is only suggested")
        XCTAssertTrue(report.suggestions.contains { !$0.applied && $0.from == "JAMES BOND" && $0.to == "BOND" })
    }

    func testExtensionsSurviveRename() {
        var els = Array(repeating: cue("MATHIS"), count: 4) + [cue("MATH1S (V.O.)")]
        _ = CastCheck.analyze(&els)
        XCTAssertEqual(els.last?.text, "MATHIS (V.O.)")
    }
}

final class CalibrationTests: XCTestCase {
    func testFindsColumnsOnShiftedPages() {
        // Three pages, each shifted differently, with the standard screenplay indents (in characters).
        var items: [CalibrationItem] = []
        let charW = 1.0 / 85
        for (page, shift) in [(0, 0.0), (1, 1.5), (2, -1.0)] {
            for i in 0..<20 {
                let y = Double(i) / 20
                items.append(.init(page: page, x0: (15 + shift) * charW, y: y, text: i == 0 ? "INT. HOUSE - DAY" : "He waits by the door."))
                items.append(.init(page: page, x0: (25 + shift) * charW, y: y, text: "I don't think so."))
                if i % 2 == 0 { items.append(.init(page: page, x0: (37 + shift) * charW, y: y, text: "BOND")) }
                if i % 4 == 0 { items.append(.init(page: page, x0: (31 + shift) * charW, y: y, text: "(beat)")) }
            }
        }
        let model = Calibration.calibrate(items, charW: charW, lineH: 1.0 / 66)
        XCTAssertEqual(model.center(of: .action) ?? 0, 15, accuracy: 0.6)
        XCTAssertEqual(model.center(of: .dialogue) ?? 0, 25, accuracy: 0.6)
        XCTAssertEqual(model.center(of: .parenthetical) ?? 0, 31, accuracy: 0.6)
        XCTAssertEqual(model.center(of: .character) ?? 0, 37, accuracy: 0.6)
        XCTAssertEqual(model.pageFits[1]?.a ?? 0, 1.5, accuracy: 0.6)
    }
}

final class LayoutTests: XCTestCase {
    let charW = 1.0 / 85, lineH = 1.0 / 66

    func frag(_ text: String, x: Double, row: Int) -> OCRLine {
        let y = 0.2 + Double(row) * lineH
        return OCRLine(text: text, x0: x * charW, y0: y, x1: (x + Double(text.count)) * charW, y1: y + 0.6 * lineH)
    }

    func testDualDialogueIsSplitIntoTwoSpeeches() {
        // Two cues side by side with close-set speeches under them (as in a real script).
        let raw = [
            frag("GINGER", x: 25, row: 0), frag("ROCKY", x: 63, row: 0),
            frag("So since you are here, there's", x: 17.5, row: 1), frag("I'm glad you came back since I", x: 50.5, row: 1),
            frag("one thing I.", x: 17.5, row: 2), frag("honestly think I should say", x: 50.5, row: 2),
            frag("this..", x: 50.5, row: 3),
        ]
        let dividers = Classifier.dualDividers(raw, charW: charW, lineH: lineH)
        XCTAssertEqual(dividers.count, 1)
        let merged = Classifier.mergeFragments(raw, charW: charW, dividers: dividers)
        XCTAssertEqual(merged.count, 7, "nothing is joined across the two speeches")
        let order = Classifier.layout(merged, charW: charW, lineH: lineH)
        XCTAssertEqual(order.map(\.line.text), ["GINGER", "So since you are here, there's", "one thing I.",
                                                "ROCKY", "I'm glad you came back since I", "honestly think I should say", "this.."])
        XCTAssertEqual(order.filter(\.dual).map(\.line.text), ["ROCKY"])
    }

    func testOrdinaryWideGapIsNotTreatedAsTwoColumns() {
        let raw = [frag("corridors. As it passes, Jo races ahead.", x: 15.5, row: 0), frag("Launches", x: 59.5, row: 0)]
        XCTAssertTrue(Classifier.dualDividers(raw, charW: charW, lineH: lineH).isEmpty)
        XCTAssertEqual(Classifier.mergeFragments(raw, charW: charW).count, 1)
    }

    func testContinuedMarkersAreClutter() {
        for t in ["CONTINUED:", "(CONTINUED)", "CONTINUED: (2)", "cont.", "12 Cont.", "17 Con-.", "(MORE)", "(MORE}"] {
            XCTAssertTrue(Classifier.isClutter(OCRLine(text: t, x0: 0.5, y0: 0.5, x1: 0.6, y1: 0.51)), t)
        }
        XCTAssertFalse(Classifier.isClutter(OCRLine(text: "AIR TRAFFIC CONTROLLER", x0: 0.4, y0: 0.5, x1: 0.6, y1: 0.51)))
    }

    func testRunningHeadersAreFound() {
        let pages = (0..<10).map { i in
            [OCRLine(text: "THE LONG NIGHT - FINAL DRAFT June 1, 2000", x0: 0.3, y0: 0.08, x1: 0.7, y1: 0.09),
             OCRLine(text: "BOND", x0: 0.4, y0: 0.1, x1: 0.45, y1: 0.11),
             OCRLine(text: "Line \(i) of the page.", x0: 0.18, y0: 0.5, x1: 0.5, y1: 0.51)]
        }
        let headers = Classifier.runningHeaders(pages)
        XCTAssertTrue(headers.contains(Classifier.headerKey("THE LONG NIGHT - FINAL DRAFT June 1, 2000")))
        XCTAssertFalse(headers.contains(Classifier.headerKey("BOND")))
    }
}

final class LyricsAndTitleTests: XCTestCase {
    func line(_ kind: LineKind, _ text: String, gap: Double = 1, u: Double = 0) -> ClassifiedLine {
        ClassifiedLine(page: 1, text: text, alternatives: [], kind: kind, columnConfidence: 1,
                       ocrConfidence: 1, gapBefore: gap, u: u, y0: 0)
    }

    func testSongKeepsLineBreaksAndVerses() {
        let lines = [
            line(.character, "CHORUS", gap: 0),
            line(.dialogue, "WHO WILL LIGHT THE LANTERNS,"), line(.dialogue, "WHO WILL SING THE SONG,"),
            line(.dialogue, "WHO WILL WALK THE HARBOUR"),
            line(.dialogue, "THE NIGHT IS LONG", gap: 2), line(.dialogue, "BUT MORNING COMES ALONG"),
        ]
        let fountain = FountainWriter.write(Assembler.assemble(lines).elements)
        XCTAssertEqual(fountain, """
        CHORUS
        ~WHO WILL LIGHT THE LANTERNS,
        ~WHO WILL SING THE SONG,
        ~WHO WILL WALK THE HARBOUR
        ~
        ~THE NIGHT IS LONG
        ~BUT MORNING COMES ALONG

        """)
    }

    func testShoutedDialogueIsNotLyrics() {
        let lines = [
            line(.character, "M", gap: 0),
            line(.dialogue, "JO. PICK UP THE WRETCHED PHONE AND"), line(.dialogue, "TELL ME WHAT ON EARTH IS GOING ON"),
        ]
        XCTAssertEqual(FountainWriter.write(Assembler.assemble(lines).elements),
                       "M\nJO. PICK UP THE WRETCHED PHONE AND TELL ME WHAT ON EARTH IS GOING ON\n")
    }

    func testTitlePage() {
        let texts = ["THE LONG NIGHT", "Original Story", "by", "Sam Rivers and Ada Moss", "Screenplay", "by",
                     "Jo Bell", "Final Draft", "6/1/2000"]
        let els = texts.map { Element(kind: .titlePage, text: $0, page: 0, u: 40) }
        XCTAssertEqual(FountainWriter.titlePage(els), """
        Title: THE LONG NIGHT
        Credit: Screenplay by
        Author: Jo Bell
        Source: Original Story by Sam Rivers and Ada Moss
        Draft date: 6/1/2000
        Notes:
            Final Draft
        """)
    }
}

final class CastRuleTests: XCTestCase {
    func testDifferentPeopleAreNotSuggested() {
        XCTAssertTrue(CastCheck.differentPeople("MR. GLOOP", "MRS. GLOOP"))
        XCTAssertTrue(CastCheck.differentPeople("SMALL MAN", "TALL MAN"))
        XCTAssertFalse(CastCheck.differentPeople("DEACER", "DEALER"))
        XCTAssertTrue(CastCheck.mightBeSamePerson(short: "WONKA", long: "MR. WONKA"))
        XCTAssertTrue(CastCheck.mightBeSamePerson(short: "BILL", long: "MR. BILL"))
        XCTAssertFalse(CastCheck.mightBeSamePerson(short: "MAN", long: "TALL MAN"))
        XCTAssertFalse(CastCheck.mightBeSamePerson(short: "INTERVIEWER", long: "1ST INTERVIEWER"))
    }

    func testCueCleaning() {
        XCTAssertEqual(TextUtil.cleanCue(TextUtil.stripContd("GINGER • (cont 'd)")), "GINGER")
        XCTAssertEqual(TextUtil.cleanCue("• RIPLEY *"), "RIPLEY")
        XCTAssertEqual(TextUtil.cleanCue(TextUtil.stripContd("MATHIS ACONTID)")), "MATHIS")
        XCTAssertEqual(TextUtil.cleanCue("BOND (V.O.)"), "BOND (V.O.)")
    }
}
