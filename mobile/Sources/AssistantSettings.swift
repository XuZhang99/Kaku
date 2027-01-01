import SwiftUI

extension Workspace {
    func apiToken(for config: AssistantConfig) throws -> String {
        guard let scope = config.scope else { throw AssistantError("Enter a valid service URL.") }
        if let sessionKey, sessionKey.scope == scope { return sessionKey.value }
        return try AssistantVault.token(scope) ?? ""
    }

    func saveAssistant(_ config: AssistantConfig, key: String, remember: Bool) throws {
        guard config.valid, let scope = config.scope else { throw AssistantError("Check your API endpoint and model name.") }
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = try token.isEmpty ? apiToken(for: config) : token
        guard resolved.utf8.count <= 8192, !resolved.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw AssistantError("Check the API key.")
        }
        if !resolved.isEmpty && remember {
            try AssistantVault.save(resolved, scope: scope)
            sessionKey = nil
        } else {
            if try AssistantVault.token(scope) != nil { try AssistantVault.remove(scope) }
            sessionKey = resolved.isEmpty ? nil : (scope, resolved)
        }
        config.save()
        assistantConfig = config
    }
}

struct AssistantSettings: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var app: Workspace
    @State private var config: AssistantConfig
    @State private var token = ""
    @State private var stored = false
    @State private var hasKey = false
    @State private var remember = false
    @State private var remove = false
    @State private var issue: String?

    init(app: Workspace) {
        self.app = app
        _config = State(initialValue: app.assistantConfig)
    }

    var body: some View {
        Form {
            Section("Service") {
                Button("Use DeepSeek defaults", systemImage: "sparkles") { config = AssistantConfig() }
                LabeledContent("Base URL") {
                    TextField("https://api.deepseek.com", text: $config.base)
                        .keyboardType(.URL).multilineTextAlignment(.trailing)
                }
                Picker("API format", selection: $config.format) {
                    ForEach(AssistantConfig.Format.allCases, id: \.self) { format in Text(format.rawValue).tag(format) }
                }
                if let endpoint = config.endpoint {
                    Text(endpoint.absoluteString).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Text("Enter an HTTPS base URL without a query, credentials or fragment. HTTP is allowed for loopback only.")
                        .font(.footnote).foregroundStyle(app.theme.caution)
                }
            }.listRowBackground(app.theme.surface)
            Section {
                if hasKey {
                    Label(stored ? "Saved in Keychain" : "Available until app exit", systemImage: "checkmark.circle")
                        .foregroundStyle(app.theme.positive)
                }
                SecureField(hasKey ? "New API key (optional)" : "API key", text: $token)
                    .privacySensitive().disabled(config.scope == nil)
                Toggle("Remember in Keychain", isOn: $remember)
                if hasKey {
                    Button("Remove this key", role: .destructive) { remove = true }
                }
            } header: { Text("Authentication") } footer: {
                Text("Keys are scoped to the exact endpoint. Changing the URL or format clears the entry field. Saving with Remember off keeps the current key in memory and removes its saved copy.")
            }.listRowBackground(app.theme.surface)
            Section {
                if config.isDeepSeek {
                    Picker("Model", selection: $config.model) {
                        Text("Flash").tag("deepseek-flash")
                        Text("Pro").tag("deepseek-v4-pro")
                        if !["deepseek-flash", "deepseek-v4-pro"].contains(config.model) { Text(config.model).tag(config.model) }
                    }.pickerStyle(.segmented)
                }
                TextField("Default model", text: $config.model)
                TextField("Chat model (optional)", text: $config.chatModel)
                if config.isDeepSeek { Toggle("Thinking mode", isOn: $config.thinking) }
                Toggle("Stream replies", isOn: $config.streaming)
                Toggle("Bypass system proxy", isOn: $config.direct)
            } header: { Text("Models & connection") } footer: {
                Text("Commands and quick fixes use the default model. Ask, Explain and Review use the chat model when set. Requests use the device network. Private IP endpoints bypass the system proxy.")
            }.listRowBackground(app.theme.surface)
            if let issue { Text(issue).foregroundStyle(app.theme.caution).listRowBackground(app.theme.surface) }
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(.hidden).background(app.theme.base)
        .navigationTitle("Assistant settings").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    do { try app.saveAssistant(config, key: token, remember: remember); token = ""; dismiss() }
                    catch { issue = error.localizedDescription }
                }.disabled(!config.valid)
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: config.scope) { _, _ in token = ""; refresh() }
        .confirmationDialog("Remove this endpoint’s API key?", isPresented: $remove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let scope = config.scope else { return }
                do {
                    try AssistantVault.remove(scope)
                    if app.sessionKey?.scope == scope { app.sessionKey = nil }
                    token = ""
                    refresh()
                } catch { issue = error.localizedDescription }
            }
        }
    }

    private func refresh() {
        stored = false
        hasKey = false
        remember = false
        issue = nil
        guard let scope = config.scope else { return }
        do {
            stored = try AssistantVault.token(scope) != nil
            hasKey = stored || app.sessionKey?.scope == scope
            remember = stored
        } catch { issue = error.localizedDescription }
    }
}
