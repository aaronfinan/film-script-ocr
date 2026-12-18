# film-script-ocr

A lightweight native macOS app that turns screenplay PDFs (scanned or digital) into clean Fountain files. OCR runs locally with Apple Vision, every page gets a confidence score, and there's a check of the character names before export. Low-confidence pages can optionally be sent to an online AI model.

Status: working Mac app (phases 2–4 of [docs/PLAN.md](docs/PLAN.md)), plus a command-line tool.

## Download

Get the latest build from [Releases](https://github.com/aaronfinan/film-script-ocr/releases). Unzip it and drag **Film Script OCR** to Applications. It isn't notarised by Apple, so the first time, right-click it and choose **Open**. Needs macOS 14 or later on Apple silicon.

## The app

```bash
scripts/build-app.sh            # builds "build/Film Script OCR.app"
scripts/build-app.sh --install  # also copies it to /Applications
```

Drop a script PDF on the window (or the Dock icon, or File → Open). Then:

- **Pages**: every page with its score. Red pages are under the review threshold (70 by default, set in Settings). Open a page to see the scan with each line coloured by what it was read as, the problems found, and the page's Fountain, which you can edit.
- **Cast**: every character with their number of cues and pages. Possible misspellings and duplicates are listed first: Merge or mark them Different people. Rename any character from the table.
- **Fountain**: the whole file as it will be exported. Export with ⌘E; you're warned first if names are still unchecked.
- **AI for hard pages**: add an Anthropic, OpenAI or Google API key in Settings (kept in your Keychain). Then use Re-read with AI on a page, or the toolbar button for every page under the threshold. Only those page images are sent. Any page can be reverted.

Your decisions (renames, edits, AI pages) and the OCR result are saved in `~/Library/Application Support/Film Script OCR/`, so reopening a script is instant and picks up where you left off. Nothing is written next to the PDF unless you export.

## Command-line tool

```bash
swift build -c release
.build/release/scriptocr path/to/script.pdf
```

It writes, next to the PDF:

- `script.fountain`: the screenplay
- `script.report.md`: the columns found, a score for every page with notes, the cast list, name fixes made and names to check
- `script.ocr.json`: the saved OCR result, so later runs skip OCR (use `--reocr` to read the PDF again)

Run `scriptocr --help` for the options. `--dump-lines` writes every classified line to a `.lines.tsv` file, which helps with tuning.

Run the tests with `swift test`.

## Layout

- `Sources/ScriptCore/` the engine: PDF reading and Vision OCR, column calibration, classification, line joining, cast check, scoring, Fountain writer
- `Sources/FilmScriptOCR/` the Mac app (SwiftUI)
- `Sources/scriptocr/` the command-line tool
- `scripts/` app build script and icon
- `Tests/` unit tests
- `docs/` plans and notes
- `fixtures/scans/` sample scripts for local testing (not committed)

## Releases

Every push to `main` is built, tested and published as a release by `.github/workflows/release.yml`, which runs `scripts/release.sh`. The version is `0.1.<number of commits>`. You can run `scripts/release.sh` yourself (with the GitHub CLI signed in) to release the pushed tip of `main` from your own Mac.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE.md): free for personal and other non-commercial use. Commercial use isn't allowed.
