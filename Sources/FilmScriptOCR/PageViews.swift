import AppKit
import ScriptCore
import SwiftUI

/// A page image, drawn in the background.
struct PageImage: View {
    let project: Project
    var page: Int
    var width: CGFloat
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            } else {
                Rectangle().fill(Color.secondary.opacity(0.08))
            }
        }
        .aspectRatio(8.5 / 11, contentMode: .fit)
        .task(id: "\(page)-\(Int(width))") {
            image = await project.renderer.image(page: page, width: width)
        }
    }
}

struct PageGrid: View {
    let project: Project
    @Binding var selection: Int?
    var threshold: Int

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18)], spacing: 18) {
                ForEach(0..<project.pageCount, id: \.self) { p in
                    Button { selection = p } label: {
                        VStack(spacing: 6) {
                            PageImage(project: project, page: p, width: 300)
                                .overlay(alignment: .topTrailing) {
                                    if let s = project.score(p) {
                                        ScoreBadge(score: s.score, threshold: threshold)
                                            .opacity(project.isEdited(p) ? 0.4 : 1).padding(6)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 2).strokeBorder(
                                        project.needsReview(p, threshold: threshold) ? Color.red.opacity(0.7) : Color.secondary.opacity(0.25),
                                        lineWidth: project.needsReview(p, threshold: threshold) ? 2 : 1)
                                )
                                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                            HStack(spacing: 4) {
                                Text("\(p + 1)").font(.caption).monospacedDigit()
                                if project.state.aiPages.contains(p) { Image(systemName: "sparkles").font(.caption2).foregroundStyle(.purple) }
                                else if project.isEdited(p) { Image(systemName: "pencil").font(.caption2).foregroundStyle(.blue) }
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
    }
}

extension LineKind {
    var color: Color {
        switch self {
        case .sceneHeading: .blue
        case .character: .purple
        case .dialogue: .green
        case .parenthetical: .teal
        case .action: .gray
        case .transition: .orange
        case .centered: .indigo
        case .clutter: .red
        case .titlePage: .brown
        }
    }

    var label: String {
        switch self {
        case .sceneHeading: "Scene heading"
        case .character: "Character"
        case .dialogue: "Dialogue"
        case .parenthetical: "Parenthetical"
        case .action: "Action"
        case .transition: "Transition"
        case .centered: "Centred"
        case .clutter: "Removed"
        case .titlePage: "Title page"
        }
    }
}

struct PageDetail: View {
    let project: Project
    var page: Int
    var threshold: Int
    @AppStorage("showOverlay") private var showOverlay = true
    @State private var draft = ""
    @State private var confirmAI = false

    var score: PageScore? { project.score(page) }

    var body: some View {
        HSplitView {
            // The scan, with what each line was read as.
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Show line types", isOn: $showOverlay).toggleStyle(.switch).controlSize(.small)
                    if showOverlay { ScrollView(.horizontal, showsIndicators: false) { legend } }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                ScrollView([.vertical]) {
                    PageImage(project: project, page: page, width: 1400)
                        .overlay { if showOverlay { overlay } }
                        .padding(12)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
            .frame(minWidth: 380)

            // The Fountain for this page, editable.
            VStack(alignment: .leading, spacing: 10) {
                header
                if let flags = score?.flags, !flags.isEmpty, !project.isEdited(page) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(flags, id: \.self) { f in
                            Label(f, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                        }
                    }
                }
                TextEditor(text: $draft)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
                    .onChange(of: draft) { _, new in
                        if new != project.text(of: page) { project.setText(new, for: page) }
                    }
                Text("Fountain for this page. Edits are kept and go into the export.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(minWidth: 360)
        }
        .onAppear { draft = project.text(of: page) }
        .onChange(of: project.state.pageEdits[page]) { _, _ in
            let t = project.text(of: page)
            if t != draft { draft = t }
        }
        .confirmationDialog("Re-read page \(page + 1) with AI?", isPresented: $confirmAI) {
            Button("Send page \(page + 1)") {
                Task { await project.readWithAI(pages: [page], settings: .current) }
            }
        } message: {
            let s = AISettings.current
            Text("An image of this page goes to \(s.provider.title) (\(s.model)). Its text replaces this page's Fountain; you can revert.")
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
            Text("Page \(page + 1)").font(.title3.weight(.semibold)).fixedSize()
            if let s = score { ScoreBadge(score: s.score, threshold: threshold) }
            if project.state.aiPages.contains(page) {
                Label("Read by AI", systemImage: "sparkles").font(.caption).foregroundStyle(.purple).fixedSize()
            } else if project.isEdited(page) {
                Label("Edited", systemImage: "pencil").font(.caption).foregroundStyle(.blue).fixedSize()
            }
            Spacer()
            if project.aiBusy.contains(page) {
                ProgressView().controlSize(.small)
            } else {
                Button { confirmAI = true } label: { Label("Re-read with AI", systemImage: "sparkles").fixedSize() }
                    .disabled(!project.aiBusy.isEmpty)
            }
            Button("Revert") { project.revert(page) }
                .disabled(!project.isEdited(page))
                .help("Go back to this app's own reading of the page")
        }
        if let s = score {
            Text("OCR confidence \(Int(s.ocrConfidence * 100))% · dictionary words \(Int(s.dictionaryRate * 100))% · lines on a column \(Int((1 - s.offColumn) * 100))%")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        }
    }

    var legend: some View {
        HStack(spacing: 8) {
            ForEach([LineKind.sceneHeading, .character, .parenthetical, .dialogue, .action, .transition, .clutter], id: \.self) { k in
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(k.color.opacity(0.5)).frame(width: 10, height: 10)
                    Text(k.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
            }
        }
    }

    var overlay: some View {
        let lines = project.lines(on: page)
        return GeometryReader { geo in
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                let w = max(l.x1 - l.x0, 0.01) * geo.size.width
                let h = max(l.y1 - l.y0, 0.008) * geo.size.height
                RoundedRectangle(cornerRadius: 2)
                    .fill(l.kind.color.opacity(l.kind == .clutter ? 0.12 : 0.18))
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(l.kind.color.opacity(0.7), lineWidth: 1))
                    .frame(width: w + 4, height: h + 4)
                    .position(x: (l.x0 + l.x1) / 2 * geo.size.width, y: (l.y0 + l.y1) / 2 * geo.size.height)
                    .help("\(l.kind.label): \(l.text)")
            }
        }
    }
}
