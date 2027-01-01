import SwiftUI

struct FileSettings: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab
    @State var value: FileLocations
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Upload folder", text: $value.uploadFolder)
                } header: { Text("Default upload folder") } footer: {
                    Text("Use ~ for your SSH home. A full host path also works.")
                }.listRowBackground(app.theme.surface)
                Section {
                    TextField("Host folder", text: $value.hostRoot)
                    TextField("Container folder", text: $value.containerRoot)
                    if !value.hostRoot.isEmpty && value.valid {
                        Text(value.hostRoot + " → " + value.containerRoot)
                            .font(.caption.monospaced()).foregroundStyle(app.theme.accent)
                    }
                    Button("Clear mapping") { value.hostRoot = ""; value.containerRoot = "" }
                } header: { Text("Container path mapping") } footer: {
                    Text("For an existing shared mount, enter both absolute paths. For example, /home/user/project on SSH can appear as /work inside a container. Inserted paths use the container side. File references are opened on the host side.")
                }.listRowBackground(app.theme.surface)
                if !value.favorites.isEmpty {
                    Section("Favorites") {
                        ForEach(value.favorites, id: \.self) { path in Text(path).font(.footnote.monospaced()) }
                            .onDelete { value.favorites.remove(atOffsets: $0) }
                    }.listRowBackground(app.theme.surface)
                }
                if let issue { Text(issue).foregroundStyle(app.theme.caution) }
            }
            .navigationTitle("Folders & paths").navigationBarTitleDisplayMode(.inline)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .scrollContentBackground(.hidden).background(app.theme.base)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do { try app.setLocations(value, for: tab); dismiss() }
                        catch { issue = error.localizedDescription }
                    }.disabled(!value.valid)
                }
            }
        }
    }
}
