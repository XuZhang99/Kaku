import SwiftUI

@available(iOS 18, *)
private struct DocumentSizing: PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        // Ask for the largest sheet in this window, including after rotation
        // or resizing. Keep the system's safe areas and pull-down gesture.
        .infinity
    }
}

extension View {
    /// Both terminal links and the nested Remote files sheet open the same reader.
    @ViewBuilder func documentSheet<Item: Identifiable, Panel: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
        file: @escaping (Item) -> TerminalReference?, @ViewBuilder content: @escaping (Item) -> Panel
    ) -> some View {
        let expand: (Item) -> Bool = { value in
            guard let ref = file(value) else { return false }
            return DocumentKind(path: ref.value) != nil
        }
        if UIDevice.current.userInterfaceIdiom != .pad {
            sheet(item: item, onDismiss: onDismiss, content: content)
        } else if #available(iOS 18, *) {
            sheet(item: item, onDismiss: onDismiss) { value in
                if expand(value) { content(value).presentationSizing(DocumentSizing()) }
                else { content(value) }
            }
        } else {
            // iPadOS 17 has no presentationSizing. Ignore a late dismissal
            // from the previous presenter when switching to File reference.
            let route: (Bool) -> Binding<Item?> = { fullScreen in
                Binding(get: { item.wrappedValue.flatMap { expand($0) == fullScreen ? $0 : nil } },
                        set: { next in
                            if let current = item.wrappedValue, expand(current) == fullScreen { item.wrappedValue = next }
                        })
            }
            sheet(item: route(false), onDismiss: onDismiss, content: content)
                .fullScreenCover(item: route(true), onDismiss: onDismiss, content: content)
        }
    }
}

struct FileEditor: View {
    @EnvironmentObject private var app: Workspace
    let tab: RemoteTab
    let item: TerminalReference
    var changed: (() -> Void)?

    var body: some View {
        FileContent(app: app, tab: tab, item: item, theme: app.theme,
                    connected: tab.phase == .connected, changed: changed)
            .equatable()
    }
}

// A new peer or terminal update shouldn't rebuild an open menu, interrupt a
// segmented control mid-tap or tokenize the entire file again. Compare snapshots
// of the display inputs, since app and tab are mutable reference types.
private struct FileContent: View, Equatable {
    @Environment(\.dismiss) private var dismiss
    let app: Workspace
    let tab: RemoteTab
    let item: TerminalReference
    let theme: Theme
    let connected: Bool
    let changed: (() -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.app === rhs.app && lhs.tab === rhs.tab && lhs.item.id == rhs.item.id &&
            lhs.theme.id == rhs.theme.id && lhs.connected == rhs.connected
    }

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
                    Text(error).font(.footnote).foregroundStyle(theme.caution)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                if loading { Spacer(); ProgressView("Opening file"); Spacer() }
                else if version == nil {
                    ContentUnavailableView {
                        Label("Preview unavailable", systemImage: "doc.text.magnifyingglass")
                    } actions: {
                        Button("Try again") { Task { await load() } }
                        if item.sftpPath != nil {
                            Button("File reference") { app.show(.reference(item)) }
                        }
                    }
                } else if editing {
                    HStack {
                        Text("\(text.utf8.count) bytes").foregroundStyle(valid ? Ink.secondary : theme.caution)
                        if dirty { Text("Modified").foregroundStyle(theme.caution) }
                        Spacer()
                        Button("Preview") {
                            showingSource = false
                            editing = false
                        }
                    }.font(.footnote).padding(12).background(theme.surface)
                    TextEditor(text: $text).font(.system(size: 14, design: .monospaced))
                        .accessibilityIdentifier("file.contents")
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .scrollContentBackground(.hidden).padding(.horizontal, 8)
                } else if let kind = DocumentKind(path: filename) {
                    DocumentControls(kind: kind, showingSource: $showingSource).id(kind)
                    if showingSource {
                        SourceView(text, theme: theme, line: item.line, column: item.column)
                    } else {
                        DocumentPreview(kind: kind, text: text, theme: theme) { url in
                            if app.settings.openLinks { link = TerminalReference.web(url.absoluteString, tab: tab) }
                        }
                        .id(kind) // Saving a copy can switch between Markdown and HTML.
                    }
                } else {
                    SourceView(text, theme: theme, line: item.line, column: item.column)
                }
            }
            .background(theme.base)
            .navigationTitle(filename).navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(dirty || uploading)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { if dirty { discard = true } else { dismiss() } }.disabled(uploading)
                }
                if version != nil {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if dirty {
                            Button("Save") { confirmSave = true }.disabled(!valid || uploading || !connected)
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
                            if item.sftpPath != nil {
                                Button("File reference", systemImage: "doc.text.magnifyingglass") {
                                    app.show(.reference(item))
                                }.disabled(dirty)
                            }
                            ShareLink(item: text)
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("File actions").disabled(uploading)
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
            let target = path.isEmpty ? item.sftpPath ?? item.value : path
            let result = try await app.file("read", on: tab, path: target)
            path = result.path ?? target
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

private struct DocumentControls: View {
    let kind: DocumentKind
    @Binding var showingSource: Bool
    @State private var previewInfo = false

    var body: some View {
        HStack {
            DocumentMode(kind: kind, showingSource: $showingSource)
                .frame(maxWidth: .infinity)
            if kind == .html {
                Button("About static preview", systemImage: "info.circle") { previewInfo = true }
                    .labelStyle(.iconOnly).frame(minWidth: 32, minHeight: 32)
                    .popover(isPresented: $previewInfo) {
                        Text("Kaku displays this HTML file with its embedded styles and images. Scripts and external resources are blocked.")
                            .font(.callout).padding().frame(idealWidth: 270)
                            .presentationCompactAdaptation(.popover)
                    }
            }
        }
        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 400 : .infinity)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

// SwiftUI's segmented Picker can reapply its old selection between touch-down
// and touch-up when live SSH output invalidates the workspace. Let UIKit finish
// tracking, and only change the selected segment for an actual mode change.
private struct DocumentMode: UIViewRepresentable {
    let kind: DocumentKind
    @Binding var showingSource: Bool

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: [kind == .html ? "Static preview" : "Preview", "Source"])
        control.addAction(UIAction { action in
            guard let control = action.sender as? UISegmentedControl else { return }
            showingSource = control.selectedSegmentIndex == 1
        }, for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        let index = showingSource ? 1 : 0
        if !control.isTracking, control.selectedSegmentIndex != index {
            control.selectedSegmentIndex = index
        }
    }
}
