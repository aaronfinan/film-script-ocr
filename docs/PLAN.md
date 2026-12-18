# film-script-ocr: plan

A lightweight native macOS app. Drag in a screenplay PDF (scanned or digital) and get a clean `.fountain` file. Each page gets a confidence score so you know which pages to check. OCR runs locally with Apple Vision by default. Optionally, low-confidence pages can be sent to an online AI model using API keys from Settings.

## Core idea

Screenplays have a small, fixed set of indent levels. Work out those columns from each script, then classify each line by its column, its content and what comes before it. No AI is needed for the common case.

Page 4 of the Casino Royale sample (Apple Vision, positions converted to inches on an 8.5" page):

| Element | Measured | Standard |
|---|---|---|
| Action / scene heading | 1.53" | 1.5" |
| Dialogue | 2.55" | 2.5" |
| Parenthetical | 2.98" | ~3.0" |
| Character | 3.66" | ~3.7" |

## Pipeline (`ScriptCore` Swift package)

1. **Read the PDF** (PDFKit). Use the page's own text if it has a real text layer; otherwise render at 300 dpi and straighten it.
2. **OCR** with Vision, pages in parallel. Keep each line's position, confidence and Vision's alternative readings. Compare `VNRecognizeTextRequest` with the newer document-recognition API.
3. **Calibrate columns** for each script:
   - Group the left edges of all lines in the script; each peak is a column.
   - Name the columns by their content: INT./EXT. lines mark action, short ALL‑CAPS lines mark character cues, "(" marks parentheticals, and the column after cues is dialogue.
   - Measure in Courier character widths so scan size doesn't matter.
   - Correct each page's shift and tilt.
4. **Remove page clutter:** scene numbers, page headers and numbers, revision asterisks, `CONTINUED:`, `(MORE)`.
5. **Classify** each line by column, line order, and right edge or centre (transitions, centred text, dual dialogue). Each line gets a confidence score.
6. **Join lines:** one line per speech, parenthetical and action paragraph, including speeches that continue over a page break. Blank lines in the scan are kept as paragraph breaks.
   - `--` stays as a dash.
   - A word split with `-` at a line end is rejoined only if the result is a real word.
7. **Cast and location check** (see below).
8. **Write Fountain** with the right markers: `!` forced action, `.` forced scene heading, `@` character names with lowercase letters, `>` transitions, `>centred<`, `^` dual dialogue, and escaping for `*`, `_`, `[[`, `/*`.

### Character cue rules
- **Remove `(CONT'D)` and its variants** (`(CONT’D)`, `(cont'd)`, `(CONTD)`, `(CONT.)`, `(CONTINUING)`) from all cues. Script apps add it back automatically.
- Keep real extensions: `(V.O.)`, `(O.S.)`, `(O.C.)`, `(PRE-LAP)`, `(INTO PHONE)` and so on.
- The repeated cue at the top of a page after `(MORE)` is removed, and the speech is joined to its first half.

## Cast check (before export)

- Collect every cue and ignore extensions when comparing. Record how many times each name appears and on which pages.
- **Find misreadings.** Treat letters that look alike in Courier as equal (`0/O`, `1/I/l`, `rn/m`, `5/S`, `8/B`), and compare names one or two letters apart. A rare name next to a common one is probably a misreading.
- **Use Vision's alternative readings.** If one exactly matches a known cast name, accept it automatically; this is the safest fix.
- **Check against action text.** Capitalised introductions ("Call him FISHER") and later normal-case mentions support the right spelling.
- **Fix punctuation and spacing** differences (`MRS MACREADY` / `MRS. MACREADY`).
- **Only suggest, never merge automatically,** names that may be the same person: `BOND` / `JAMES BOND`, `LUCY` / `YOUNG LUCY`, `MAN` / `LE CHIFFRE`. Never merge numbered names (`GUARD #1` / `GUARD #2`).
- **Flag likely mistakes:** a "cue" with no dialogue after it is probably misclassified action, and dialogue with no cue above it means a cue was probably missed.
- **Optional known cast list** (pasted in) used as the correct spellings.
- **Review table:** name, count, first page, suggestion, and crops of the scan for each appearance. Actions: merge, rename, mark separate, not a character. Decisions are saved with the project.
- **Scene headings** get the same check: near-duplicate locations and inconsistent time-of-day labels.

## Page confidence score

Made up of:
- Vision's average confidence and the confidence of the worst lines.
- The share of lines outside any column.
- The share of dictionary words.
- Likely missing lines. Courier is 6 lines per inch, so a gap that doesn't fit that spacing suggests a line went unread.
- Structure checks, such as a cue with no dialogue.

The app shows one colour per page and lets you see what lowered the score.

## Known hard cases

- **Scan quality:** tilt and rotation, two pages side by side, low dpi, faxes, phone photos, hole punches, show-through, watermarks and stamps, highlighter, handwriting, grey revision pages.
- **Page clutter:** A‑scenes (`12A`), `OMITTED`, title, cast and credit pages.
- **Formatting:** dual dialogue, ALL‑CAPS action lines (`BOOM.`), inserts, letters and texts, montages, intercuts, mixed-case names (`McCLANE`), sitcom and stage-play formats, fonts other than Courier.
- **OCR errors:** Courier letters that look alike, spelling correction changing names, one line split into two pieces, lines missing under watermarks.

## App (SwiftUI)

- Drop zone, then a progress bar, then a grid of page thumbnails coloured by confidence.
- **Page view:** the scan with coloured boxes for each element type, next to the editable Fountain for that page, with uncertain and possibly missing lines highlighted.
- **Cast and Locations tabs** before export. Export warns about unresolved suggestions but doesn't block.
- **Settings:** API keys (Claude, OpenAI or Gemini) stored in the Keychain, plus the confidence threshold.
- **AI re-run** for one page or all pages below the threshold. Sends the page image and the end of the previous page, and gets back Fountain. Shows the estimated cost and a privacy note first, then a comparison with the local result.
- Saves a project file so a script never has to be OCR'd twice.

## Phases

0. **Prototype:** a Swift command-line tool that turns Casino Royale into Fountain. Measure accuracy on a synthetic test set: clean text-layer scripts rendered to images with noise, tilt and a watermark added, so the correct answer is known.
1. **`ScriptCore` package:** the pipeline and cast check, with tests against sample pages and expected Fountain.
2. **App shell:** drag and drop, page grid, export.
3. **Review:** page view, and the Cast and Locations tabs.
4. **AI fallback:** Settings, Keychain, providers, per-page re-runs.
5. **Polish:** sandboxing, icon, project files; later `.fdx` export and other formats.

## Housekeeping

- Put the project on git once phase 0 and 1 work well.
- Never commit scripts (PDFs), output files, API keys or service-account JSON.

## Prototype results (18 Dec 2026)

Tested on four scanned scripts. Scores are the average page score out of 100; all OCR is local.

| Script | Pages | OCR time | Avg score | Pages < 70 | Notes |
|---|---|---|---|---|---|
| Casino Royale | 113 | ~21s | 83 | 12 | Heavy diagonal watermark; damaged lines are flagged |
| Chicken Run | 93 | ~49s* | 96 | 0 | Dual dialogue, running header, songs |
| Alien | 112 | ~17s | 94 | 0 | `cont.` / `12 Cont.` page markers |
| Willy Wonka | 128 | ~24s | 89 | 6 | Old invisible OCR layer (ignored); non-standard indents; many songs; two-column scenes |

\* first run includes Vision's one-off model load.

Handled now: per-script column calibration (Wonka's columns are 0.3–0.6" off the standard and still calibrate), re-reading big gaps to recover skipped lines (e.g. one-letter cues like "M"), dual dialogue (`^`) and one-speaker-over-many two-column scenes, running headers, `cont.` markers, `Chorus:` labels, lyrics (`~`, verse breaks kept), title pages, stray marks on cues, scanned pages with a bad old text layer.

Still open:
- Tables and lists in two columns (e.g. Alien's crew roster) come out jumbled.
- Lines lost under watermarks aren't always detected (Casino Royale page 4 still scores 82).
- No synthetic accuracy test yet.

## Mac app (18 Dec 2026)

Built as a SwiftUI target in the same package (`Sources/FilmScriptOCR`), packaged by `scripts/build-app.sh` (ad-hoc signed, opens PDFs).

Done: drag and drop, progress, page grid and list with scores and a review filter, page view with line-type overlay and per-page Fountain editor, Cast tab (merge / keep separate / rename, auto-fixes, cues without dialogue), Fountain preview, export with a names-unchecked warning, report export, Settings with Keychain API keys (Anthropic Claude, OpenAI GPT, Google Gemini) and review threshold, AI re-read per page or for all low pages, saved state per script.

OCR robustness: Vision's Neural Engine model sometimes fails to load ("e5rt" error), seen once in the app. Pages now retry, then fall back to CPU-only Vision (and later pages go straight to the CPU); a page that still fails is marked and scored 0 instead of stopping the script, and the result isn't cached so reopening retries.

Not yet: AI pages aren't checked by the cast check's suggestions (their cues are counted in the cast table); a speech carried across a page the AI read may be split in two; no undo for automatic name fixes (rename instead); not notarised, so on another Mac it needs right-click → Open the first time.
