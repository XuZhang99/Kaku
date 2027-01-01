import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct UploadContext: Identifiable {
    var id = UUID()
    let tab: RemoteTab
    var folder: String?
    var incoming: FileImport?
}

struct UploadPanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let context: UploadContext
    var changed: (() -> Void)?
    @State private var staged: StagedFile?
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var name = ""
    @State private var path = ""
    @State private var reading = false
    @State private var upload: Task<Void, Never>?
    @State private var issue: String?
    @State private var bytes: Int64 = 0
    @State private var total: Int64 = 0
    @State private var remote: String?
    @State private var attempt = ""
    @State private var insertAfter = false
    private var tab: RemoteTab { context.tab }
    private var locked: Bool { reading || upload != nil }
    private var target: String { FileLocations.child(name, in: path) }

    var body: some View {
        NavigationStack {
            Form {
                if let remote {
                    Section("Uploaded to " + tab.destination.label) {
                        Label("Upload complete", systemImage: "checkmark.circle").foregroundStyle(app.theme.positive)
                        Text(remote).font(.footnote.monospaced()).textSelection(.enabled)
                        Text("Terminal path").font(.caption).foregroundStyle(.secondary)
                        Text(ShellPath.quote(app.locations(tab).forTerminal(remote))).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Insert path", systemImage: "text.insert") { insert(remote) }
                            .disabled(tab !== app.active || tab.attempt != attempt || tab.phase != .connected)
                        Button("Copy path", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = app.locations(tab).forTerminal(remote)
                        }
                    }.listRowBackground(app.theme.surface)
                } else {
                    sources.disabled(locked).listRowBackground(app.theme.surface)
                    if reading { ProgressView("Preparing file").listRowBackground(app.theme.surface) }
                    if let staged {
                        Section {
                            TextField("Remote filename", text: $name)
                            LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: staged.size, countStyle: .file))
                            TextField("Destination folder", text: $path)
                            if !app.locations(tab).favorites.isEmpty {
                                Menu("Favorite folders") {
                                    ForEach(app.locations(tab).favorites, id: \.self) { folder in
                                        Button(folder) { path = folder }
                                    }
                                }
                            }
                        } header: { Text(tab.destination.label) } footer: {
                            Text("Choose a new filename. Existing files are never replaced by uploads.")
                        }.disabled(locked).listRowBackground(app.theme.surface)
                        Section {
                            Toggle("Insert path after upload", isOn: $insertAfter)
                                .disabled(locked || app.active !== tab)
                            if insertAfter {
                                Text(ShellPath.quote(app.locations(tab).forTerminal(target))).font(.caption.monospaced())
                            }
                            if let upload {
                                TransferProgress(bytes: bytes, total: total) { upload.cancel() }
                            } else {
                                Button("Upload", systemImage: "arrow.up.circle") { startUpload(staged) }
                                    .disabled(!FileLocations.validName(name) || !FileLocations.valid(path) ||
                                              tab.phase != .connected || reading)
                            }
                        } footer: {
                            Text("Insertion uses the path returned by the server. Kaku never presses Return.")
                        }.listRowBackground(app.theme.surface)
                    }
                }
                if let issue {
                    Text(issue).foregroundStyle(app.theme.caution).listRowBackground(app.theme.surface)
                }
            }
            .navigationTitle("Upload").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(app.theme.base)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .interactiveDismissDisabled(locked)
            .toolbar { Button("Done") { dismiss() }.disabled(locked) }
            .task {
                path = context.folder ?? app.locations(tab).uploadFolder
                if let incoming = context.incoming { await prepare { try await incoming.receive() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                Task {
                    await prepare { try await Task.detached { try StagedFile(importing: url) }.value }
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    await prepare {
                        guard let value = try await item.loadTransferable(type: PhotoFile.self) else {
                            throw FileIssue("Choose a compatible image.")
                        }
                        return value.file
                    }
                    photo = nil
                }
            }
            .onDisappear { upload?.cancel() }
        }
    }

    private var sources: some View {
        Section {
            Button("Choose from Files", systemImage: "folder") { picking = true }
            PhotosPicker(selection: $photo, matching: .images) { Label("Choose photo or screenshot", systemImage: "photo") }
            Button("Paste image", systemImage: "doc.on.clipboard") {
                guard let source = UIPasteboard.general.itemProviders.first(where: {
                    $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) || $0.canLoadObject(ofClass: UIImage.self)
                }) else {
                    issue = "Copy an image first."
                    return
                }
                let image = FileImport(source)
                Task { await prepare { try await image.receive() } }
            }
        } header: { Text("File or image") } footer: {
            Text("Up to 256 MB. Files, including any embedded metadata, are sent only after you tap Upload.")
        }
    }

    private func prepare(_ load: () async throws -> StagedFile) async {
        guard !locked else { return }
        reading = true
        staged = nil
        issue = nil
        defer { reading = false }
        do {
            let file = try await load()
            name = file.name
            staged = file
        } catch { issue = error.localizedDescription }
    }

    private func startUpload(_ file: StagedFile) {
        guard !locked, tab.phase == .connected else { return }
        issue = nil
        total = file.size
        bytes = 0
        attempt = tab.attempt
        upload = Task { @MainActor in
            defer { upload = nil }
            do {
                let result = try await app.file("upload", on: tab, path: path, name: name, temp: file.url) { n, count in
                    bytes = n
                    total = count
                }
                guard let actual = result.path else { throw FileIssue("No path returned by the server.") }
                changed?()
                remote = actual
                staged = nil
                if insertAfter { insert(actual) }
            } catch is CancellationError { issue = "Upload cancelled. Refresh the directory to check the server." }
            catch { issue = error.localizedDescription }
        }
    }

    private func insert(_ path: String) {
        guard app.insertPath(path, tab: tab, attempt: attempt) else {
            issue = "The session changed. Copy the path into the correct terminal."
            return
        }
        app.sheet = nil
    }
}
