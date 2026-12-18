import AppKit
import Observation
import ScriptCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct FilmScriptOCRApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var app = AppState.shared

    var body: some Scene {
        Window("Film Script OCR", id: "main") {
            ContentView()
                .environment(app)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1320, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Script…") { app.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(after: .saveItem) {
                Button("Export Fountain…") { app.requestExport() }
                    .keyboardShortcut("e")
                    .disabled(app.project?.phase != .ready)
                Button("Export Report…") { app.exportReport() }
                    .disabled(app.project?.phase != .ready)
            }
        }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Files dropped on the Dock icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: { $0.pathExtension.lowercased() == "pdf" }) {
            Task { @MainActor in AppState.shared.open(url) }
        }
    }
}

@MainActor @Observable
final class AppState {
    static let shared = AppState()
    var project: Project?
    var exportWarning = false

    func open(_ url: URL) {
        project = Project(url: url)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.message = "Choose a screenplay PDF"
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    /// Names still to check are shown first, as the Fountain can't be fixed easily afterwards.
    func requestExport() {
        guard let project, project.phase == .ready else { return }
        if project.openSuggestions.isEmpty { exportFountain() } else { exportWarning = true }
    }

    func exportFountain() {
        guard let project else { return }
        save(project.fountain, name: project.name + ".fountain", type: UTType(filenameExtension: "fountain") ?? .plainText,
             folder: project.url.deletingLastPathComponent())
    }

    func exportReport() {
        guard let project, let report = project.result?.report else { return }
        save(report, name: project.name + " report.md", type: UTType(filenameExtension: "md") ?? .plainText,
             folder: project.url.deletingLastPathComponent())
    }

    private func save(_ text: String, name: String, type: UTType, folder: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.directoryURL = folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
    }
}

struct ContentView: View {
    @Environment(AppState.self) private var app
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var app = app
        Group {
            if let project = app.project {
                switch project.phase {
                case .ready:
                    ProjectView(project: project)
                case .reading(let done, let total):
                    ReadingView(name: project.name, done: done, total: total)
                case .failed(let message):
                    DropZone(targeted: dropTargeted, error: "Couldn't read \(project.name): \(message)")
                }
            } else {
                DropZone(targeted: dropTargeted, error: nil)
            }
        }
        .navigationTitle(app.project?.name ?? "Film Script OCR")
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "pdf" else { return }
                Task { @MainActor in AppState.shared.open(url) }
            }
            return true
        }
        .alert("Some character names still need checking", isPresented: $app.exportWarning) {
            Button("Export Anyway") { app.exportFountain() }
            Button("Check Names", role: .cancel) { NotificationCenter.default.post(name: .showCast, object: nil) }
        } message: {
            Text("\(app.project?.openSuggestions.count ?? 0) possible misspellings or duplicates are in the Cast tab. Script apps treat each spelling as a different character.")
        }
    }
}

extension Notification.Name {
    static let showCast = Notification.Name("showCast")
}

struct DropZone: View {
    var targeted: Bool
    var error: String?

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "doc.text.viewfinder")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
            Text("Drop a script PDF here").font(.title2.weight(.medium))
            Text("Pages are read on this Mac with Apple Vision. Nothing is sent anywhere unless you choose to re-read a page with AI.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button("Choose PDF…") { AppState.shared.openPanel() }.controlSize(.large)
            if let error { Text(error).foregroundStyle(.red).font(.callout).frame(maxWidth: 480) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.3),
                              style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(24)
        )
    }
}

struct ReadingView: View {
    var name: String
    var done: Int
    var total: Int

    var body: some View {
        VStack(spacing: 14) {
            Text("Reading \(name)").font(.title3.weight(.medium))
            if total > 0 {
                ProgressView(value: Double(done), total: Double(total)).frame(width: 320)
                Text("\(done) of \(total) pages").font(.callout).monospacedDigit().foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Project

enum Tab: String, CaseIterable, Identifiable {
    case pages = "Pages", cast = "Cast", fountain = "Fountain"
    var id: String { rawValue }
}

struct ProjectView: View {
    let project: Project
    @State private var tab: Tab = .pages
    @State private var selection: Int?
    @State private var confirmAI = false
    @AppStorage("reviewThreshold") private var threshold = 70

    var lowPages: [Int] { (0..<project.pageCount).filter { project.needsReview($0, threshold: threshold) } }

    var body: some View {
        NavigationSplitView {
            PageList(project: project, selection: $selection, threshold: threshold)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            switch tab {
            case .pages:
                if let selection {
                    PageDetail(project: project, page: selection, threshold: threshold)
                        .id(selection)
                } else {
                    PageGrid(project: project, selection: $selection, threshold: threshold)
                }
            case .cast:
                CastView(project: project) { page in selection = page; tab = .pages }
            case .fountain:
                FountainView(project: project)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases) { t in
                        if t == .cast, !project.openSuggestions.isEmpty {
                            Text("Cast (\(project.openSuggestions.count))").tag(t)
                        } else {
                            Text(t.rawValue).tag(t)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !project.aiBusy.isEmpty {
                    ProgressView().controlSize(.small)
                    Text("AI: \(project.aiBusy.count) left").font(.callout).foregroundStyle(.secondary)
                }
                Button {
                    confirmAI = true
                } label: {
                    Label("Re-read \(lowPages.count) with AI", systemImage: "sparkles")
                }
                .help("Send the pages scoring under \(threshold) to the AI set in Settings")
                .disabled(lowPages.isEmpty || !project.aiBusy.isEmpty)
                Button { AppState.shared.requestExport() } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .help("Save the Fountain file")
            }
        }
        .confirmationDialog("Re-read \(lowPages.count) pages with AI?", isPresented: $confirmAI) {
            Button("Send \(lowPages.count) pages") {
                let pages = lowPages
                Task { await project.readWithAI(pages: pages, settings: .current) }
            }
        } message: {
            let s = AISettings.current
            Text("Images of pages \(PageList.describe(lowPages)) go to \(s.provider.title) (\(s.model)). Their text replaces this app's reading of those pages; you can revert any page.")
        }
        .alert("AI", isPresented: Binding(get: { project.aiMessage != nil }, set: { if !$0 { project.aiMessage = nil } })) {
            Button("OK") {}
            if project.aiMessage?.contains("Settings") == true {
                SettingsLink { Text("Open Settings") }
            }
        } message: {
            Text(project.aiMessage ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showCast)) { _ in tab = .cast }
        .onAppear { selection = nil }
    }
}

struct ScoreBadge: View {
    var score: Int
    var threshold: Int

    static func color(_ score: Int, threshold: Int) -> Color {
        score < threshold ? .red : score < 85 ? .orange : .green
    }

    var body: some View {
        Text("\(score)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white)
            .frame(minWidth: 26)
            .padding(.vertical, 2).padding(.horizontal, 4)
            .background(Capsule().fill(ScoreBadge.color(score, threshold: threshold)))
    }
}

struct PageList: View {
    let project: Project
    @Binding var selection: Int?
    var threshold: Int
    @State private var onlyReview = false

    static func describe(_ pages: [Int]) -> String {
        let shown = pages.prefix(12).map { String($0 + 1) }.joined(separator: ", ")
        return pages.count > 12 ? shown + " and \(pages.count - 12) more" : shown
    }

    var pages: [Int] {
        let all = Array(0..<project.pageCount)
        return onlyReview ? all.filter { project.needsReview($0, threshold: threshold) } : all
    }

    var average: Int {
        let s = project.result?.scores.map(\.score) ?? []
        return s.isEmpty ? 0 : s.reduce(0, +) / s.count
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(project.pageCount) pages").font(.headline)
                    Spacer()
                    Text("Average").font(.caption).foregroundStyle(.secondary)
                    ScoreBadge(score: average, threshold: threshold)
                }
                Picker("Show", selection: $onlyReview) {
                    Text("All").tag(false)
                    Text("Needs review (\((0..<project.pageCount).filter { project.needsReview($0, threshold: threshold) }.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(10)
            Divider()
            List(selection: $selection) {
                Label("All pages", systemImage: "square.grid.2x2")
                    .tag(Optional<Int>.none)
                ForEach(pages, id: \.self) { p in
                    PageRow(project: project, page: p, threshold: threshold).tag(Optional(p))
                }
            }
        }
    }
}

struct PageRow: View {
    let project: Project
    var page: Int
    var threshold: Int

    var body: some View {
        HStack(spacing: 8) {
            Text("Page \(page + 1)").monospacedDigit()
            if project.state.aiPages.contains(page) {
                Image(systemName: "sparkles").foregroundStyle(.purple).help("Read by AI")
            } else if project.isEdited(page) {
                Image(systemName: "pencil").foregroundStyle(.blue).help("Edited")
            }
            if project.aiBusy.contains(page) { ProgressView().controlSize(.mini) }
            Spacer()
            if let s = project.score(page) {
                if !s.flags.isEmpty {
                    Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                        .help(s.flags.joined(separator: "\n"))
                }
                ScoreBadge(score: s.score, threshold: threshold).opacity(project.isEdited(page) ? 0.4 : 1)
            }
        }
    }
}
