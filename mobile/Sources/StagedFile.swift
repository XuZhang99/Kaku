import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

// Own temporary files for exactly the lifetime of a picker or transfer.
final class StagedFile: @unchecked Sendable {
    let url: URL
    let name: String
    let size: Int64
    static let maximum = 256 << 20

    static func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "kaku-transfer-" + UUID().uuidString)
    }

    init(importing source: URL, name: String? = nil) throws {
        guard source.isFileURL else { throw FileIssue("Choose a file on this device or in Files.") }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let count = values.fileSize, count <= Self.maximum else {
            throw FileIssue("Choose a regular file up to 256 MB.")
        }
        let target = Self.temporaryURL()
        do {
            try FileManager.default.copyItem(at: source, to: target)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            let copied = try target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard copied.isRegularFile == true, copied.isSymbolicLink != true, copied.fileSize == count else {
                throw FileIssue("The selected file changed while copying.")
            }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        url = target
        self.name = name ?? source.lastPathComponent
        size = Int64(count)
    }

    init(bytes: Data, name: String) throws {
        guard bytes.count <= Self.maximum else { throw FileIssue("Choose a file up to 256 MB.") }
        url = Self.temporaryURL()
        self.name = name
        size = Int64(bytes.count)
        try bytes.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    static func cleanupOrphans() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
        guard let urls = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for url in urls where url.lastPathComponent.hasPrefix("kaku-transfer-") || url.lastPathComponent.hasPrefix("kaku-export-") {
            try? fm.removeItem(at: url)
        }
    }
}

struct PhotoFile: Transferable {
    let file: StagedFile
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            PhotoFile(file: try StagedFile(importing: received.file))
        }
    }
}

final class ExportedFile: Identifiable {
    let directory: URL
    let url: URL

    init(staged: URL, name: String) throws {
        guard FileLocations.validName(name) else { throw FileIssue("Invalid filename.") }
        let fm = FileManager.default
        directory = fm.temporaryDirectory.appending(path: "kaku-export-" + UUID().uuidString, directoryHint: .isDirectory)
        url = directory.appendingPathComponent(name)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.protectionKey: FileProtectionType.complete])
        do {
            try fm.moveItem(at: staged, to: url)
            try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct ExportPicker: UIViewControllerRepresentable {
    let file: ExportedFile
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
    }
    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
}

struct TransferProgress: View {
    let bytes: Int64
    let total: Int64
    let cancel: () -> Void
    var body: some View {
        HStack(spacing: 16) {
            if total == 0 { ProgressView() }
            else {
                ProgressView(value: Double(bytes), total: Double(total)) {
                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " / " +
                         ByteCountFormatter.string(fromByteCount: total, countStyle: .file)).font(.caption.monospacedDigit())
                }
            }
            Spacer()
            Button("Cancel", role: .cancel, action: cancel)
        }
    }
}

// UIKit grants cross-app access only during performDrop. Start the load
// synchronously in the drop callback. The sheet can await the result later.
struct FileImport {
    private let files: AsyncThrowingStream<StagedFile, Error>

    init(_ provider: NSItemProvider) {
        files = AsyncThrowingStream { continuation in
            @Sendable func finish(_ result: Result<StagedFile, Error>) {
                continuation.yield(with: result)
                continuation.finish()
            }
            let identifier = provider.registeredTypeIdentifiers.first { id in
                guard let type = UTType(id) else { return false }
                return type.conforms(to: .data) && !type.conforms(to: .url) &&
                    type != .text && type != .image && type != .data
            }
            let progress: Progress
            if let identifier {
                let suggested = provider.suggestedName
                progress = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                    finish(Result {
                        guard let url else { throw error ?? FileIssue("This item could not be imported.") }
                        var name = suggested ?? url.lastPathComponent
                        if (name as NSString).pathExtension.isEmpty, let ext = UTType(identifier)?.preferredFilenameExtension {
                            name += "." + ext
                        }
                        return try StagedFile(importing: url, name: name)
                    })
                }
            } else if provider.canLoadObject(ofClass: UIImage.self) {
                progress = provider.loadObject(ofClass: UIImage.self) { value, error in
                    finish(Result {
                        guard let image = value as? UIImage, let png = image.pngData() else {
                            throw error ?? FileIssue("Could not read this image.")
                        }
                        return try StagedFile(bytes: png, name: "Image-\(UUID().uuidString.prefix(8)).png")
                    })
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    finish(Result {
                        let file = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                        guard let file, file.isFileURL else { throw error ?? FileIssue("Drop a file from Files.") }
                        return try StagedFile(importing: file)
                    })
                }
                return
            } else if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                let name = provider.suggestedName
                progress = provider.loadFileRepresentation(forTypeIdentifier: UTType.data.identifier) { url, error in
                    finish(Result {
                        guard let url else { throw error ?? FileIssue("This item could not be imported.") }
                        return try StagedFile(importing: url, name: name)
                    })
                }
            } else {
                continuation.finish(throwing: FileIssue("Choose an image or a file from Files."))
                return
            }
            continuation.onTermination = { if case .cancelled = $0 { progress.cancel() } }
        }
    }

    func receive() async throws -> StagedFile {
        var reader = files.makeAsyncIterator()
        guard let result = try await reader.next() else { throw FileIssue("The import was cancelled.") }
        return result
    }
}
