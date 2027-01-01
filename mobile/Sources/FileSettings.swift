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
                    Label { TextField("Upload folder", text: $value.uploadFolder) } icon: { SettingsIcon.upload }
                } header: { Text("Default upload folder") } footer: {
                    Text("Use ~ for your SSH home. A full host path also works.")
                }.listRowBackground(app.theme.surface)
                Section {
                    Label { TextField("Host folder", text: $value.hostRoot) } icon: { SettingsIcon.folder }
                    Label { TextField("Container folder", text: $value.containerRoot) } icon: { SettingsIcon.container }
                    if !value.hostRoot.isEmpty && value.valid {
                        Label(value.hostRoot + " → " + value.containerRoot, setting: .swipe)
                            .font(.caption.monospaced()).foregroundStyle(app.theme.accent)
                    }
                    Button { value.hostRoot = ""; value.containerRoot = "" } label: {
                        Label("Clear mapping", setting: .reset)
                    }
                } header: { Text("Container path mapping") } footer: {
                    Text("For an existing shared mount, enter both absolute paths. For example, /home/user/project on SSH can appear as /work inside a container. Inserted paths use the container side. File references are opened on the host side.")
                }.listRowBackground(app.theme.surface)
                if !value.favorites.isEmpty {
                    Section("Favorites") {
                        ForEach(value.favorites, id: \.self) { path in Label(path, setting: .favorite).font(.footnote.monospaced()) }
                            .onDelete { value.favorites.remove(atOffsets: $0) }
                    }.listRowBackground(app.theme.surface)
                }
                if let issue {
                    Label(issue, setting: .warning).foregroundStyle(app.theme.caution).tint(app.theme.caution)
                }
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
        .tint(app.theme.accent)
        .preferredColorScheme(app.theme.scheme)
    }
}
