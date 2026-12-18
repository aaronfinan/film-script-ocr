import AppKit
import ScriptCore
import SwiftUI

struct CastView: View {
    let project: Project
    var showPage: (Int) -> Void
    @State private var selection: CastMember.ID?
    @State private var renaming: CastMember?
    @State private var newName = ""

    var body: some View {
        VSplitView {
            checks
                .frame(minHeight: 160, idealHeight: 280)
            table
                .frame(minHeight: 200)
        }
        .sheet(item: $renaming) { member in
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename \(member.name)").font(.headline)
                Text("Changes all \(member.count) cues. Extensions like (V.O.) are kept. Use an existing name to merge.")
                    .font(.callout).foregroundStyle(.secondary)
                TextField("New name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { commitRename(member) }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { renaming = nil }.keyboardShortcut(.cancelAction)
                    Button("Rename") { commitRename(member) }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 380)
        }
    }

    func commitRename(_ member: CastMember) {
        project.rename(member.name, to: newName)
        renaming = nil
    }

    func count(_ name: String) -> Int { project.cast.first { $0.name == name }?.count ?? 0 }

    var checks: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if project.openSuggestions.isEmpty {
                    Label("No character names left to check.", systemImage: "checkmark.circle")
                        .foregroundStyle(.green).font(.headline)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Names to check").font(.headline)
                        Text("Script apps treat each spelling as a different character. Merge the ones that are the same person.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        ForEach(Array(project.openSuggestions.enumerated()), id: \.offset) { _, s in
                            GridRow {
                                Text("\(s.from)").fontWeight(.medium) + Text("  \(count(s.from))×").foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                Text("\(s.to)").fontWeight(.medium) + Text("  \(count(s.to))×").foregroundStyle(.secondary)
                                Text(s.reason).font(.callout).foregroundStyle(.secondary)
                                HStack {
                                    Button("Merge") { project.rename(s.from, to: s.to) }
                                    Button("Different people") { project.keepSeparate(s) }
                                    if let p = project.cast.first(where: { $0.name == s.from })?.pages.first {
                                        Button("Page \(p + 1)") { showPage(p) }.buttonStyle(.link)
                                    }
                                }
                            }
                        }
                    }
                }
                if !project.autoFixes.isEmpty {
                    DisclosureGroup("Fixed automatically (\(project.autoFixes.count))") {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(project.autoFixes.enumerated()), id: \.offset) { _, s in
                                Text("\(s.from) → \(s.to)  (\(s.occurrences)×): \(s.reason)").font(.callout)
                            }
                            Text("To undo one, rename the character in the list below.").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.top, 4)
                    }
                }
                if let empty = project.result?.cast.cuesWithoutDialogue, !empty.isEmpty {
                    DisclosureGroup("Cues with no dialogue under them (\(empty.count))") {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(empty.enumerated()), id: \.offset) { _, e in
                                Button("\(e.name), page \(e.page + 1)") { showPage(e.page) }.buttonStyle(.link)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(project.cast.count) characters").font(.headline)
                Spacer()
                Button("Rename…") {
                    if let m = project.cast.first(where: { $0.id == selection }) { newName = m.name; renaming = m }
                }
                .disabled(selection == nil)
            }
            .padding(10)
            Table(project.cast, selection: $selection) {
                TableColumn("Character", value: \.name)
                TableColumn("Cues") { m in Text("\(m.count)").monospacedDigit() }
                    .width(60)
                TableColumn("Pages") { m in
                    Text(m.pages.prefix(14).map { String($0 + 1) }.joined(separator: ", ") + (m.pages.count > 14 ? " …" : ""))
                        .foregroundStyle(.secondary)
                }
            }
            .contextMenu(forSelectionType: CastMember.ID.self) { ids in
                if let id = ids.first, let m = project.cast.first(where: { $0.id == id }) {
                    Button("Rename…") { newName = m.name; renaming = m }
                    if let p = m.pages.first { Button("Show page \(p + 1)") { showPage(p) } }
                }
            } primaryAction: { ids in
                if let id = ids.first, let m = project.cast.first(where: { $0.id == id }) { newName = m.name; renaming = m }
            }
        }
    }
}

struct FountainView: View {
    let project: Project

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("The Fountain file as it will be exported. Edit pages in the Pages tab.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(project.fountain, forType: .string)
                }
                Button("Export…") { AppState.shared.requestExport() }
            }
            .padding(10)
            Divider()
            ReadOnlyText(text: project.fountain)
        }
    }
}

/// NSTextView handles a whole script far faster than SwiftUI's Text.
struct ReadOnlyText: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.isSelectable = true
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textContainerInset = NSSize(width: 16, height: 12)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        if tv.string != text { tv.string = text }
    }
}

struct SettingsView: View {
    @AppStorage("aiProvider") private var providerRaw = AIProvider.anthropic.rawValue
    @AppStorage("reviewThreshold") private var threshold = 70
    @State private var keyField = ""
    @State private var hasKey = false
    @State private var model = ""

    var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .anthropic }

    var body: some View {
        Form {
            Section("Pages to review") {
                Stepper("Flag pages scoring under \(threshold)", value: $threshold, in: 30...95, step: 5)
            }
            Section {
                Picker("Provider", selection: $providerRaw) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0.rawValue) }
                }
                TextField("Model", text: $model, prompt: Text(provider.defaultModel))
                    .onChange(of: model) { _, new in UserDefaults.standard.set(new, forKey: "aiModel.\(provider.rawValue)") }
                if hasKey {
                    HStack {
                        Label("API key saved in your Keychain", systemImage: "key.fill").foregroundStyle(.green)
                        Spacer()
                        Button("Remove") { Keychain.delete(provider.rawValue); refresh() }
                    }
                } else {
                    HStack {
                        SecureField("API key", text: $keyField)
                        Button("Save") {
                            Keychain.set(keyField.trimmingCharacters(in: .whitespacesAndNewlines), for: provider.rawValue)
                            keyField = ""
                            refresh()
                        }
                        .disabled(keyField.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text(provider.keyHelp).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("AI for hard pages")
            } footer: {
                Text("Only pages you choose are sent, as images, when you click Re-read with AI. Everything else stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear(perform: refresh)
        .onChange(of: providerRaw) { _, _ in refresh() }
    }

    func refresh() {
        hasKey = Keychain.get(provider.rawValue) != nil
        model = UserDefaults.standard.string(forKey: "aiModel.\(provider.rawValue)") ?? ""
    }
}
