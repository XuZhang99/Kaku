import SwiftUI

struct FileEditor: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab
    let item: TerminalReference
    var changed: (() -> Void)?
    @State private var path = ""
    @State private var version: String?
    @State private var original = ""
    @State private var text = ""
    @State private var loading = false
    @State private var editing = false
    @State private var showingSource = false
    @State private var link: TerminalReference?
    @State private var error: String?
    @State private var discard = false
    @State private var confirmSave = false
    @State private var confirmReload = false
    @State private var copyName = ""
    @State private var saveCopy = false
    @State private var uploading = false

    private var dirty: Bool { !text.utf8.elementsEqual(original.utf8) }
    private var valid: Bool { text.utf8.count <= 512 * 1024 && !text.utf8.contains(0) }
    private var filename: String { ((path.isEmpty ? item.value : path) as NSString).lastPathComponent }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error {
                    Text(error).font(.footnote).foregroundStyle(app.theme.caution)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                if loading { Spacer(); ProgressView("Opening file"); Spacer() }
                else if version == nil {
                    ContentUnavailableView {
                        Label("Preview unavailable", systemImage: "doc.text.magnifyingglass")
                    } actions: {
                        Button("Try again") { Task { await load() } }
                    }
                } else if editing {
                    HStack {
                        Text("\(text.utf8.count) bytes").foregroundStyle(valid ? Ink.secondary : app.theme.caution)
                        if dirty { Text("Modified").foregroundStyle(app.theme.caution) }
                        Spacer()
                        Button("Preview") {
                            showingSource = false
                            editing = false
                        }
                    }.font(.footnote).padding(12).background(app.theme.surface)
                    TextEditor(text: $text).font(.system(size: 14, design: .monospaced))
                        .accessibilityIdentifier("file.contents")
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .scrollContentBackground(.hidden).padding(.horizontal, 8)
                } else if let kind = DocumentKind(path: filename) {
                    Picker("View", selection: $showingSource) {
                        Text("Preview").tag(false)
                        Text("Source").tag(true)
                    }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 8)
                    if showingSource {
                        SourceView(text, line: item.line, column: item.column)
                    } else {
                        DocumentPreview(kind: kind, text: text, theme: app.theme) { url in
                            if app.settings.openLinks { link = TerminalReference.web(url.absoluteString, tab: tab) }
                        }
                    }
                } else {
                    SourceView(text, line: item.line, column: item.column)
                }
            }
            .background(app.theme.base)
            .navigationTitle(filename).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(dirty || uploading)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { if dirty { discard = true } else { dismiss() } }.disabled(uploading)
                }
                if version != nil {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if dirty {
                            Button("Save") { confirmSave = true }.disabled(!valid || uploading || tab.phase != .connected)
                        } else if !editing {
                            Button("Edit") { editing = true }
                        }
                        Menu {
                            if !editing { Button("Edit", systemImage: "pencil") { editing = true } }
                            Button("Save a copy", systemImage: "doc.on.doc") {
                                copyName = "Copy of " + filename
                                saveCopy = true
                            }.disabled(!valid)
                            Button("Reload from server", systemImage: "arrow.clockwise") {
                                if dirty { confirmReload = true } else { Task { await load() } }
                            }
                            Button("Copy text", systemImage: "doc.on.clipboard") { UIPasteboard.general.string = text }
                            Button("Copy remote path", systemImage: "link") { UIPasteboard.general.string = path }
                            ShareLink(item: text)
                        } label: { Image(systemName: "ellipsis.circle") }.disabled(uploading)
                    }
                }
            }
            .overlay { if uploading { ProgressView("Saving").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
            .task { if version == nil { await load() } }
            .sheet(item: $link) { ReferencePanel(item: $0) }
            .confirmationDialog("Discard unsaved edits?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard edits", role: .destructive) { dismiss() }
            }
            .confirmationDialog("Discard edits and reload the server copy?", isPresented: $confirmReload, titleVisibility: .visible) {
                Button("Reload", role: .destructive) { Task { await load() } }
            }
            .confirmationDialog("Replace the remote file?", isPresented: $confirmSave, titleVisibility: .visible) {
                Button("Save changes") { Task { await save(copy: nil) } }
            } message: { Text(tab.destination.label + "\n" + path) }
            .alert("Save a copy", isPresented: $saveCopy) {
                TextField("Filename", text: $copyName)
                Button("Save") { Task { await save(copy: copyName) } }.disabled(!FileLocations.validName(copyName))
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func load() async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let result = try await app.file("read", on: tab, path: path.isEmpty ? item.value : path)
            path = result.path ?? item.value
            version = result.revision
            original = String(decoding: result.data ?? Data(), as: UTF8.self)
            text = original
            editing = false
        } catch { self.error = error.localizedDescription }
    }

    private func save(copy: String?) async {
        guard !uploading, valid, version != nil else { return }
        error = nil
        uploading = true
        defer { uploading = false }
        let bytes = Data(text.utf8)
        do {
            let result = try await app.file(copy == nil ? "save" : "create", on: tab,
                                            path: copy == nil ? path : (path as NSString).deletingLastPathComponent,
                                            name: copy, data: bytes, revision: copy == nil ? version : nil)
            version = result.revision
            path = result.path ?? path
            original = String(decoding: bytes, as: UTF8.self)
            if !dirty { editing = false }
            changed?()
        } catch { self.error = error.localizedDescription }
    }
}
