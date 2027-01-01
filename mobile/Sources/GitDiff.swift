import SwiftUI

struct GitComparison {
    let folder: String
    let scope: GitDiff.Scope
    let text: String
    let truncated: Bool
    let date = Date()
    var attachment: String {
        let preview = String(decoding: text.utf8.prefix(64000), as: UTF8.self)
        return preview + (truncated || preview != text ? "\n[Diff truncated]" : "")
    }
}

extension Workspace {
    @MainActor func compare(_ tab: RemoteTab, folder: String, scope: GitDiff.Scope) async throws -> GitComparison {
        let attempt = tab.attempt
        let result = try await file("diff", on: tab, path: folder, name: scope.key)
        try Task.checkCancellation()
        guard attempt == tab.attempt, tab.phase == .connected else { throw FileIssue("Reload the diff after reconnecting.") }
        let comparison = GitComparison(folder: folder, scope: scope,
                                       text: String(decoding: result.data ?? Data(), as: UTF8.self),
                                       truncated: result.truncated ?? false)
        tab.comparison = comparison
        return comparison
    }
}

struct GitDiff: View {
    enum Scope: String, CaseIterable {
        case unstaged = "Unstaged", staged = "Staged", head = "vs HEAD"
        var key: String {
            switch self {
            case .unstaged: return "unstaged"
            case .staged: return "staged"
            case .head: return "head"
            }
        }
    }
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab
    @State private var folder: String
    @State private var scope: Scope
    private var current: GitComparison? {
        guard let value = tab.comparison, value.folder == folder, value.scope == scope else { return nil }
        return value
    }
    private var diff: String? { current?.text }
    private var truncated: Bool { current?.truncated ?? false }
    private var loaded: Bool { current != nil }
    @State private var busy = false
    @State private var issue: String?
    @State private var task: Task<Void, Never>?

    init(tab: RemoteTab) {
        self.tab = tab
        _folder = State(initialValue: tab.comparison?.folder ?? "")
        _scope = State(initialValue: tab.comparison?.scope ?? .unstaged)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(tab.destination.label, systemImage: "externaldrive.connected.to.line.below")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("SSH project directory", text: $folder).textInputAutocapitalization(.never)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled().font(.footnote.monospaced())
                        .onChange(of: folder) { _, _ in reset() }
                    Picker("Comparison", selection: $scope) {
                        ForEach(Scope.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                    }.pickerStyle(.segmented).onChange(of: scope) { _, _ in reset() }
                }.padding().disabled(busy)
                HStack {
                    if busy {
                        ProgressView()
                        Button("Cancel") { task?.cancel() }
                    } else {
                        Button(loaded ? "Refresh" : "Load diff", systemImage: "arrow.clockwise") { load() }
                            .disabled(tab.phase != .connected || !FileLocations.valid(folder))
                    }
                    if let current { Text(current.date, style: .time).font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    if let diff, !diff.isEmpty {
                        ShareLink(item: diff) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share diff")
                        Button("Review", systemImage: "sparkles") {
                            if let current { app.assistant(.review, context: current.attachment, tab: tab) }
                        }.buttonStyle(.borderedProminent).foregroundStyle(app.theme.onAccent)
                            .disabled(tab.assistant.generating)
                    }
                }.padding(.horizontal).padding(.bottom, 10)
                if let issue { Text(issue).font(.footnote).foregroundStyle(app.theme.caution).padding(.horizontal) }
                if let diff, !diff.isEmpty {
                    if truncated || diff.utf8.count > 64000 {
                        Text(truncated ? "Displaying the first 512 KB. Review includes up to 64 KB." :
                                "Review includes the first 64 KB. Edit the attachment to narrow it down.")
                            .font(.footnote).foregroundStyle(app.theme.caution).padding(.horizontal)
                    }
                    SourceView(diff, diff: true)
                } else {
                    ContentUnavailableView(loaded ? "No changes" : "Compare tracked files", systemImage: "arrow.left.arrow.right",
                        description: Text(loaded ? "Try a different comparison." : "Load a read-only Git diff on the SSH host. Review opens a draft in Assistant. Nothing goes to the model until you send it."))
                }
            }
            .background(app.theme.base)
            .navigationTitle("Git diff").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onAppear {
                if folder.isEmpty {
                    let start = tab.activity.cwd ?? tab.project.folder
                    folder = start.isEmpty ? "~" : app.locations(tab).forHost(start)
                }
            }
            .onDisappear { task?.cancel() }
        }
    }

    private func reset() {
        issue = nil
    }

    private func load() {
        guard !busy else { return }
        reset()
        tab.comparison = nil
        busy = true
        task = Task { @MainActor in
            defer { busy = false; task = nil }
            do {
                _ = try await app.compare(tab, folder: folder, scope: scope)
            } catch is CancellationError {}
            catch { issue = error.localizedDescription }
        }
    }
}
