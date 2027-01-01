import SwiftUI
import SwiftTerm

extension Workspace {
    func assistant(_ intent: AssistantIntent = .chat, context: String? = nil, tab: RemoteTab?) {
        if let tab, !sessions.contains(where: { $0 === tab }) { return }
        select(tab)
        let chat = tab?.assistant ?? localAssistant
        if !chat.generating, let context {
            chat.prepare(intent, context: context)
        } else if !chat.generating, intent != .chat { chat.intent = intent }
        show(.assistant(tab))
    }
}

struct AssistantPanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab?
    @Bindable var chat: AssistantChat
    @State private var settings = false
    @State private var clearing = false
    @State private var plan: AssistantPlan?
    @State private var proposed: ProposedCommand?
    @State private var editContext = false
    @State private var needsKey = false
    @FocusState private var focused: Bool
    private var terminal: TerminalView { tab?.terminal ?? app.console }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal")
                    Text(tab?.title ?? "Local").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button { settings = true } label: {
                        HStack(spacing: 4) {
                            Text(app.assistantConfig.modelName(fast: chat.intent.fast)).lineLimit(1)
                            Image(systemName: "chevron.down")
                        }
                    }
                }.font(.caption.monospaced()).padding(.horizontal, 16).frame(height: 34).background(app.theme.surface)
                conversation
                if let problem = chat.problem {
                    Text(problem).font(.footnote).foregroundStyle(app.theme.caution).padding(.horizontal).padding(.vertical, 6)
                }
                if needsKey {
                    Button("Set up DeepSeek API key", systemImage: "key") { settings = true }
                        .font(.subheadline.weight(.semibold)).padding(.vertical, 10)
                }
                composer
            }
            .background(app.theme.base)
            .navigationTitle("Kaku Assistant").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button("Assistant settings", systemImage: "gearshape") { settings = true }
                        if let tab {
                            Button("Git diff", systemImage: "arrow.left.arrow.right") { app.show(.diff(tab)) }
                                .disabled(tab.phase != .connected || chat.generating)
                        }
                        Button("Clear chat & draft", systemImage: "trash", role: .destructive) { clearing = true }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Assistant actions")
                }
            }
            .sheet(isPresented: $settings, onDismiss: checkKey) {
                NavigationStack {
                    AssistantSettings(app: app)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { settings = false } } }
                }
            }
            .sheet(item: $plan) { request in AssistantReview(plan: request, chat: chat) }
            .sheet(item: $proposed) { command in CommandReview(tab: tab, proposed: command, text: command.text) }
            .sheet(isPresented: $editContext) { ContextEditor(text: $chat.context) }
            .confirmationDialog("Clear this conversation and draft?", isPresented: $clearing, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { chat.clear() }
            }
            .onAppear(perform: checkKey)
        }
    }

    private func checkKey() {
        needsKey = app.assistantConfig.isDeepSeek && ((try? app.apiToken(for: app.assistantConfig)) ?? "").isEmpty
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if chat.messages.isEmpty && !chat.generating {
                        if chat.context.isEmpty { welcome }
                        else {
                            Label(chat.intent.prompt, systemImage: chat.intent == .review ? "arrow.left.arrow.right" : "sparkles")
                                .font(.headline)
                            Text("Attached text").font(.caption.weight(.semibold)).foregroundStyle(app.theme.accent)
                            Text(chat.context).font(.footnote.monospaced()).lineLimit(12).textSelection(.enabled)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(app.theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    ForEach(chat.messages) { message in
                        if message.role == "user" {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("You").font(.caption.weight(.semibold)).foregroundStyle(app.theme.accent)
                                Text(message.text).lineLimit(8).textSelection(.enabled)
                                if let attachment = message.attachment {
                                    DisclosureGroup("Attached text") {
                                        Text(attachment).font(.footnote.monospaced()).textSelection(.enabled)
                                    }.font(.footnote)
                                }
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(app.theme.selected, in: RoundedRectangle(cornerRadius: 12))
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                AssistantMarkdown(text: message.text, allowPlainCommand: message.id == chat.messages.last?.id && chat.lastIntent.fast) { text in
                                    proposed = ProposedCommand(text: text, attempt: tab?.attempt)
                                }
                                Button("Copy reply", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                                    .font(.footnote)
                            }
                        }
                    }
                    if chat.generating {
                        HStack {
                            ProgressView()
                            Text("Waiting for a complete reply…").font(.caption).foregroundStyle(.secondary)
                        }
                        if !chat.partial.isEmpty { Text(chat.partial).textSelection(.enabled) }
                    }
                    Color.clear.frame(height: 1).id("last")
                }.padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.messages.count) { _, _ in proxy.scrollTo("last", anchor: .bottom) }
            .onChange(of: chat.partial) { _, _ in proxy.scrollTo("last", anchor: .bottom) }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "sparkles").font(.largeTitle).foregroundStyle(app.theme.accent)
            Text("Ask about this session").font(.title3.bold())
            Text("Describe a task or attach selected output. Review the request before sending it to your model service.")
                .font(.subheadline).foregroundStyle(.secondary)
            action("Generate a shell command", icon: "chevron.left.forwardslash.chevron.right") {
                chat.intent = .command
                focused = true
            }
            if let text = terminal.getSelection(), !text.isEmpty {
                action("Explain selection", icon: "text.quote") { chat.prepare(.explain, context: text) }
            }
            if let tab {
                action(tab.activity.lastFailure == nil ? "Diagnose recent output" : "Fix last failed command", icon: "wrench.and.screwdriver") {
                    chat.prepare(.fix, context: failureContext(tab))
                }
                action("Inspect Git diff", icon: "arrow.left.arrow.right") { app.show(.diff(tab)) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon).font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(app.theme.surface, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func failureContext(_ tab: RemoteTab) -> String {
        if let failure = tab.activity.lastFailure, let code = tab.activity.exitCode {
            return "Exit status \(code)\n" + failure
        }
        return tab.terminal.recentOutput()
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Action", selection: $chat.intent) {
                ForEach(AssistantIntent.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.segmented).disabled(chat.generating)
            if !chat.context.isEmpty {
                HStack {
                    Button("Edit attachment · \(chat.context.utf8.count) B", systemImage: "paperclip") { editContext = true }
                    Spacer()
                    Button { chat.context = "" } label: { Image(systemName: "xmark.circle") }.accessibilityLabel("Remove attachment")
                }.font(.footnote).disabled(chat.generating)
            }
            TextField(chat.intent == .chat ? "Ask or type # to generate a command" : chat.intent.prompt, text: $chat.draft, axis: .vertical)
                .lineLimit(2...5).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(10).background(app.theme.base, in: RoundedRectangle(cornerRadius: 12))
                .focused($focused).disabled(chat.generating)
            HStack {
                Menu {
                    if let text = terminal.getSelection(), !text.isEmpty {
                        Button("Selection") { chat.prepare(chat.intent, context: text) }
                    }
                    Button("Recent terminal output") { chat.prepare(chat.intent, context: terminal.recentOutput()) }
                    if let tab {
                        Button("Last failure") { chat.prepare(.fix, context: failureContext(tab)) }
                            .disabled(tab.activity.lastFailure == nil)
                        Button("Git diff") { app.show(.diff(tab)) }.disabled(tab.phase != .connected)
                    }
                    Button("Add text manually") { editContext = true }
                    Toggle("Include recent chat", isOn: $chat.useHistory)
                } label: {
                    Image(systemName: "plus.circle").font(.title2).frame(width: 38, height: 42)
                }.accessibilityLabel("Attach context").disabled(chat.generating)
                Text(chat.useHistory ? "Recent chat on" : "One request").foregroundStyle(.secondary).font(.caption)
                Spacer()
                if chat.generating {
                    Button("Stop", systemImage: "stop.circle", role: .destructive) { chat.cancel() }
                } else {
                    Button("Review", systemImage: "arrow.up.circle.fill") {
                        do {
                            focused = false
                            if needsKey { settings = true; return }
                            chat.problem = nil
                            plan = try chat.review(config: app.assistantConfig)
                        } catch { chat.problem = error.localizedDescription }
                    }
                    .buttonStyle(.borderedProminent).foregroundStyle(app.theme.onAccent)
                    .disabled(chat.context.isEmpty && chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(12).background(app.theme.surface)
    }
}

private struct ContextEditor: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Remove credentials and private details before sending. Only this attachment will be included.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextEditor(text: $text).font(.footnote.monospaced()).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().scrollContentBackground(.hidden)
                Text("\(text.utf8.count) / 65,536 bytes").font(.caption).foregroundStyle(text.utf8.count > 65536 ? app.theme.caution : Ink.secondary)
            }.padding().background(app.theme.base)
            .navigationTitle("Attachment").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct AssistantReview: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let plan: AssistantPlan
    let chat: AssistantChat
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Send to") {
                    Text(plan.config.scope ?? "").font(.footnote.monospaced()).textSelection(.enabled)
                    LabeledContent("Model", value: plan.model)
                    LabeledContent("Action", value: plan.intent.rawValue)
                }.listRowBackground(app.theme.surface)
                Section {
                    DisclosureGroup("Assistant instructions") { Text(plan.intent.instruction).font(.footnote) }
                    if !plan.history.isEmpty {
                        DisclosureGroup("Recent chat · \(plan.history.count) messages") {
                            ForEach(plan.history) { message in
                                Text(message.text).font(.footnote).textSelection(.enabled)
                                if let attachment = message.attachment { Text(attachment).font(.caption.monospaced()).textSelection(.enabled) }
                            }
                        }
                    }
                    Text(plan.question).font(.subheadline).textSelection(.enabled)
                    if !plan.context.isEmpty {
                        Text("Attachment").font(.caption.weight(.semibold)).foregroundStyle(app.theme.accent)
                        Text(plan.context).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                } header: { Text("Request preview") } footer: {
                    Text("Some common credentials are masked automatically. Check for anything private before sending. Your model provider may store requests or charge for usage.")
                }.listRowBackground(app.theme.surface)
                if let issue { Text(issue).foregroundStyle(app.theme.caution).listRowBackground(app.theme.surface) }
            }
            .navigationTitle("Review request").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(app.theme.base)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        do {
                            guard plan.config == app.assistantConfig, !chat.generating else { throw AssistantError("Review the new settings first.") }
                            let token = try app.apiToken(for: plan.config)
                            if token.isEmpty && plan.config.isDeepSeek { throw AssistantError("Set your DeepSeek API key in Settings.") }
                            chat.submit(plan, token: token)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }
                }
            }
        }
    }
}
