import SwiftUI

struct FileBrowser: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab
    let initialPath: String?
    @State private var directory = ""
    @State private var address = ""
    @State private var entries: [RemoteItem] = []
    @State private var query = ""
    @State private var dotfiles = false
    @State private var busy = false
    @State private var issue: String?
    @State private var loadID = UUID()
    @State private var naming: Naming?
    @State private var newName = ""
    @State private var preview: TerminalReference?
    @State private var exporting: ExportedFile?
    @State private var uploading: UploadContext?
    @State private var configure = false
    @State private var transfer: Task<Void, Never>?
    @State private var received: Int64 = 0
    @State private var expected: Int64 = 0
    @State private var attempt = ""

    struct Naming: Identifiable {
        let title: String
        let kind: String
        let path: String
        var id: String { kind + path }
    }
    private var prefs: FileLocations { app.locations(tab) }
    private var favorite: Bool { prefs.favorites.contains(directory) }
    private var locked: Bool { transfer != nil || busy || tab.phase != .connected }
    private var filtered: [RemoteItem] {
        entries.filter { (dotfiles || !$0.name.hasPrefix(".")) && (query.isEmpty || $0.name.localizedStandardContains(query)) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                location
                if let transfer {
                    TransferProgress(bytes: received, total: expected) { transfer.cancel() }
                        .padding(12).background(app.theme.surface)
                }
                if let issue {
                    Text(issue).font(.footnote).foregroundStyle(app.theme.caution)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                list
            }
            .background(app.theme.base)
            .navigationTitle("Remote files").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(transfer != nil) }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { uploading = UploadContext(tab: tab, folder: directory) } label: { Image(systemName: "arrow.up.doc") }
                        .disabled(locked || directory.isEmpty).accessibilityLabel("Upload")
                    browserMenu
                }
            }
            .searchable(text: $query, prompt: "Filter files")
            .interactiveDismissDisabled(transfer != nil)
            .documentSheet(item: $preview, file: { $0 }) { item in
                FileEditor(tab: tab, item: item, changed: { reload() })
            }
            .sheet(item: $uploading) { context in UploadPanel(context: context, changed: { reload() }) }
            .sheet(item: $exporting) { file in ExportPicker(file: file) }
            .sheet(isPresented: $configure) { FileSettings(tab: tab, value: prefs) }
            .alert(naming?.title ?? "Name", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { action in
                TextField("Name", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save") {
                    let name = newName
                    Task { await apply(action, name: name) }
                }.disabled(!FileLocations.validName(newName))
                Button("Cancel", role: .cancel) {}
            }
            .task {
                if directory.isEmpty {
                    let current = tab.activity.cwd ?? tab.project.folder
                    let target = initialPath ?? (current.isEmpty ? "~" : prefs.forHost(current))
                    address = target
                    await load(target)
                }
            }
            .onDisappear { transfer?.cancel() }
        }
    }

    private var location: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "lock.fill")
                Text(tab.destination.label).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(tab.phase == .connected ? "SFTP" : tab.phase.rawValue)
            }.font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { go((directory as NSString).deletingLastPathComponent) } label: {
                    Image(systemName: "arrow.up").frame(width: 28, height: 42)
                }.disabled(locked || directory == "/" || directory.isEmpty).accessibilityLabel("Parent folder")
                TextField("Remote directory", text: $address)
                    .font(.footnote.monospaced()).textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go).onSubmit { go(address) }
                Button { go(address) } label: {
                    Image(systemName: directory == address ? "arrow.clockwise" : "arrow.right.circle")
                        .frame(width: 30, height: 42)
                }.disabled(locked || !FileLocations.valid(address)).accessibilityLabel("Open directory")
                Button { toggleFavorite() } label: {
                    Image(systemName: favorite ? "star.fill" : "star").frame(width: 30, height: 42)
                }.disabled(locked || directory.isEmpty).accessibilityLabel(favorite ? "Remove favorite" : "Add favorite")
            }
        }.padding(.horizontal, 14).padding(.top, 8).background(app.theme.surface)
    }

    private var browserMenu: some View {
        Menu {
            Button("Home directory", systemImage: "house") { go("~") }
            if let cwd = tab.activity.cwd { Button("Terminal directory", systemImage: "terminal") { go(prefs.forHost(cwd)) } }
            if !prefs.favorites.isEmpty {
                Menu("Favorites", systemImage: "star") {
                    ForEach(prefs.favorites, id: \.self) { folder in Button(folder) { go(folder) } }
                }
            }
            Toggle("Show hidden files", isOn: $dotfiles)
            if !directory.isEmpty {
                Button("New folder", systemImage: "folder.badge.plus") { ask("New folder", kind: "mkdir", path: directory) }
                Button("New text file", systemImage: "doc.badge.plus") { ask("New text file", kind: "create", path: directory) }
                Button("Use for uploads", systemImage: "arrow.up.folder") {
                    var next = prefs
                    next.uploadFolder = directory
                    saveLocations(next)
                }
            }
            Button("Folders & container paths", systemImage: "gearshape") { configure = true }
        } label: { Image(systemName: "ellipsis.circle") }
        .disabled(locked).accessibilityLabel("File actions")
    }

    private var list: some View {
        let visible = filtered
        return List {
            ForEach(visible) { entry in
                let path = FileLocations.child(entry.name, in: directory)
                HStack {
                    Button { open(entry, path: path) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.symbol).font(.title3).foregroundStyle(app.theme.accent).frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.name).font(.subheadline.monospaced()).lineLimit(1).truncationMode(.middle)
                                HStack {
                                    if !entry.folder { Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)) }
                                    if entry.date > 0 { Text(Date(timeIntervalSince1970: TimeInterval(entry.date)), style: .date) }
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Menu { actions(entry, path: path) } label: {
                        Image(systemName: "ellipsis").frame(width: 38, height: 42).contentShape(Rectangle())
                    }.accessibilityLabel("Actions for " + entry.name)
                }
                .disabled(locked)
                .contextMenu { actions(entry, path: path) }
            }.listRowBackground(app.theme.surface)
        }
        .scrollContentBackground(.hidden)
        .refreshable { if !locked { await load(directory.isEmpty ? "~" : directory) } }
        .overlay {
            if busy { ProgressView().padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
            else if visible.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No visible files" : "No matches", systemImage: "folder",
                                       description: Text("Enter a directory above or open a favorite."))
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private func actions(_ entry: RemoteItem, path: String) -> some View {
        if entry.regular {
            Button("View or edit", systemImage: "doc.text") { open(entry, path: path) }
            Button("Download to Files", systemImage: "arrow.down.doc") { download(entry, path: path) }
        }
        if entry.folder { Button("Open folder", systemImage: "folder") { go(path) } }
        Button("Copy path", systemImage: "doc.on.doc") { UIPasteboard.general.string = path }
        Button("Insert path", systemImage: "text.insert") {
            if app.insertPath(path, tab: tab, attempt: attempt) { dismiss() }
            else { issue = "The session changed. Reopen the directory to insert this path." }
        }.disabled(tab !== app.active)
        Button("Rename", systemImage: "pencil") { ask("Rename", kind: "rename", path: path, name: entry.name) }
    }

    private func open(_ item: RemoteItem, path: String) {
        if item.folder { go(path) }
        else if item.regular { preview = TerminalReference(value: path, tab: tab) }
        else { issue = "Links and special files cannot be previewed. Open the target by path." }
    }

    private func go(_ path: String) {
        guard !locked, FileLocations.valid(path) else { return }
        Task { await load(path) }
    }

    private func reload() { Task { await load(directory) } }

    private func load(_ target: String) async {
        let id = UUID()
        loadID = id
        busy = true
        issue = nil
        defer { if loadID == id { busy = false } }
        do {
            let result = try await app.file("list", on: tab, path: target)
            guard id == loadID else { return }
            if directory != result.path { query = "" }
            directory = result.path ?? target
            address = directory
            attempt = tab.attempt
            entries = (result.entries ?? []).sorted {
                if $0.folder != $1.folder { return $0.folder }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        } catch {
            if loadID == id { issue = error.localizedDescription; address = directory.isEmpty ? target : directory }
        }
    }

    private func ask(_ title: String, kind: String, path: String, name: String = "") {
        newName = name
        naming = Naming(title: title, kind: kind, path: path)
    }

    private func apply(_ operation: Naming, name: String) async {
        guard !locked else { return }
        busy = true
        issue = nil
        defer { busy = false }
        do {
            let result = try await app.file(operation.kind, on: tab, path: operation.path, name: name)
            await load(directory)
            if operation.kind == "create", let path = result.path { preview = TerminalReference(value: path, tab: tab) }
        } catch { issue = error.localizedDescription }
    }

    private func toggleFavorite() {
        var next = prefs
        if favorite { next.favorites.removeAll { $0 == directory } }
        else { next.favorites.insert(directory, at: 0) }
        saveLocations(next)
    }

    private func saveLocations(_ value: FileLocations) {
        do { try app.setLocations(value, for: tab) }
        catch { issue = error.localizedDescription }
    }

    private func download(_ item: RemoteItem, path: String) {
        guard !locked else { return }
        received = 0
        expected = item.size
        issue = nil
        transfer = Task { @MainActor in
            let local = StagedFile.temporaryURL()
            defer { transfer = nil; try? FileManager.default.removeItem(at: local) }
            do {
                _ = try await app.file("download", on: tab, path: path, temp: local) { n, count in
                    received = n
                    expected = count
                }
                exporting = try ExportedFile(staged: local, name: item.name)
            } catch is CancellationError { issue = "Download cancelled." }
            catch { issue = error.localizedDescription }
        }
    }
}
