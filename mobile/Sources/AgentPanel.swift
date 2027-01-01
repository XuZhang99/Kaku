import SwiftUI
import SwiftTerm

struct AgentPanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @Bindable var tab: RemoteTab

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    Picker("CLI", selection: $tab.agent) {
                        ForEach(AgentInput.allCases, id: \.self) { agent in Text(agent.rawValue).tag(agent) }
                    }.pickerStyle(.segmented)
                    HStack {
                        Text(tab.destination.label).lineLimit(1)
                        Spacer()
                        Text("Insert only · No Return")
                    }.font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("All agent activity", systemImage: "waveform") { app.show(.activity) }
                        Spacer()
                        Button("Upload", systemImage: "paperclip") { app.show(.upload(UploadContext(tab: tab))) }
                            .disabled(tab.phase != .connected)
                    }.font(.subheadline)
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Forward browser requests", systemImage: "safari", isOn: Binding(
                            get: { tab.browser != nil },
                            set: { tab.browser = $0 ? AgentBrowser() : nil }
                        )).font(.subheadline).disabled(!app.settings.openLinks)
                        Group {
                            if !app.settings.openLinks {
                                Text("Enable Open links & paths in Settings first.")
                            } else if tab.browser != nil {
                                Text("Commands below use a temporary helper on the server. Confirm each link on this device.")
                            } else {
                                Text("Tap links to open them here. Turn this on before launching a CLI that opens a browser itself.")
                            }
                        }.font(.footnote).foregroundStyle(.secondary)
                    }
                    group("In the remote shell", tab.agent.commands, columns: 1)
                    group("Inside " + tab.agent.rawValue, tab.agent.shortcuts, columns: 2)
                    HStack {
                        Text("Prompt draft").font(.headline)
                        Spacer()
                        Button("Insert draft") { insert(tab.draft, draft: true) }
                            .buttonStyle(.borderedProminent).foregroundStyle(app.theme.onAccent).disabled(!valid || tab.phase != .connected)
                    }
                    TextEditor(text: $tab.draft)
                        .font(.system(.body, design: .monospaced)).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().scrollContentBackground(.hidden).padding(8)
                        .frame(minHeight: 130).background(app.theme.surface, in: RoundedRectangle(cornerRadius: 12))
                    if tab.phase != .connected {
                        Text("Reconnect before inserting. Your draft stays with this session.").foregroundStyle(app.theme.caution)
                    } else if !tab.draft.isEmpty && !valid {
                        if tab.draft.contains("\n"), !tab.terminal.getTerminal().bracketedPasteMode {
                            Text("This terminal has not enabled bracketed paste. Join lines before inserting.")
                                .font(.footnote).foregroundStyle(app.theme.caution)
                            Button("Join lines in draft") {
                                tab.draft = tab.draft.components(separatedBy: .newlines).joined(separator: " ")
                            }
                        } else {
                            Text("Use up to 32 KB of plain text without control characters.")
                                .font(.footnote).foregroundStyle(app.theme.caution)
                        }
                    }
                    Text("The CLI must be installed on the remote host. Insertions leave Return to you. Closing this panel keeps your draft.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(20)
            }.background(app.theme.base).scrollDismissesKeyboard(.interactively)
                .navigationTitle("Agent tools").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
    }

    private var valid: Bool {
        AgentInput.encode(tab.draft, bracketed: tab.terminal.getTerminal().bracketedPasteMode) != nil
    }
    private func insert(_ text: String, draft: Bool = false) {
        if app.insertAgent(text, into: tab, draft: draft) { dismiss() }
    }
    private func group(_ title: String, _ entries: [String], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns), spacing: 8) {
                ForEach(entries, id: \.self) { text in
                    Button { insert(text) } label: {
                        HStack {
                            Text(text).font(.system(.subheadline, design: .monospaced))
                            Spacer()
                            Image(systemName: "arrow.down.left").font(.caption)
                        }.padding(.horizontal, 13).frame(minHeight: 44).background(app.theme.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }.disabled(tab.phase != .connected)
        }
    }
}

extension Workspace {
    @discardableResult
    func insertAgent(_ text: String, into tab: RemoteTab, draft: Bool = false) -> Bool {
        let launch = !draft && tab.agent.commands.contains(text)
        let prefix = launch && settings.openLinks ? tab.browser?.launchPrefix ?? "" : ""
        guard insert(prefix + text, into: tab) else { return false }
        if draft { tab.draft = "" }
        else if launch { tab.activity.hint = tab.agent == .codex ? "codex" : "claude-code" }
        return true
    }
}
