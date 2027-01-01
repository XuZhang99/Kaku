import SwiftUI

struct SnippetFailure: Identifiable {
    let id = UUID()
    let message: String
    let copy: String?

    init(_ error: Error, copy: String? = nil) {
        message = error.localizedDescription
        self.copy = copy
    }
}

extension View {
    func snippetAlert(_ failure: Binding<SnippetFailure?>) -> some View {
        alert(item: failure) { issue in
            if let text = issue.copy {
                return Alert(title: Text("Could not insert snippet"), message: Text(issue.message),
                             primaryButton: .default(Text("Copy code")) { UIPasteboard.general.string = text },
                             secondaryButton: .cancel())
            }
            return Alert(title: Text("Could not update snippets"), message: Text(issue.message))
        }
    }
}

struct SnippetLibrary: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let inserting: Bool
    @State private var query = ""
    @State private var searching = false
    @State private var editing: CodeSnippet?
    @State private var pendingInsert: CodeSnippet?
    @State private var deleting: CodeSnippet?
    @State private var failure: SnippetFailure?

    private func open(_ item: CodeSnippet) {
        guard inserting else { editing = item; return }
        do {
            try app.insertSnippet(item)
            dismiss()
        } catch {
            failure = SnippetFailure(error, copy: item.text)
        }
    }

    private func togglePin(_ item: CodeSnippet) {
        var copy = item
        copy.pinned.toggle()
        do { try app.saveSnippet(copy) }
        catch { failure = SnippetFailure(error) }
    }

    private func row(_ item: CodeSnippet) -> some View {
        HStack(spacing: 8) {
            Button { open(item) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if item.pinned {
                            Image(systemName: "pin").font(.caption).foregroundStyle(app.theme.accent)
                        }
                        Text(item.label).font(.headline).lineLimit(1)
                    }
                    Text(verbatim: item.text).font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((inserting ? "Insert " : "Edit ") + item.label)
            .accessibilityHint(item.pinned ? "Pinned to shortcut bar" : "")
            Menu {
                Button("Edit", systemImage: "pencil") { editing = item }
                Button(item.pinned ? "Unpin" : "Pin to shortcut bar", systemImage: item.pinned ? "pin.slash" : "pin") {
                    togglePin(item)
                }
                Button("Copy code", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.text }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Options for " + item.label)
            .id(item.label)
        }
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
            Button("Edit", systemImage: "pencil") { editing = item }.tint(app.theme.accent)
        }
    }

    var body: some View {
        let matches = app.snippets.filter { $0.matches(query) }
        Group {
            if app.snippetLoadFailed {
                ContentUnavailableView {
                    Label("Cannot read snippets", systemImage: "exclamationmark.triangle")
                } actions: { Button("Try again") { app.loadSnippets() } }
            } else if app.snippets.isEmpty {
                ContentUnavailableView {
                    Label("No snippets yet", systemImage: TerminalCommand.snippets.symbol)
                } description: {
                    Text("Save a command or a block of code, then tap it to insert at the cursor.")
                } actions: {
                    Button("New snippet", systemImage: "plus") { editing = CodeSnippet() }
                        .buttonStyle(.borderedProminent).foregroundStyle(app.theme.onAccent)
                }
            } else {
                List {
                    Section {
                        ForEach(matches) { item in row(item) }
                    } header: {
                        if inserting { Text("Insert into " + (app.active?.title ?? "Local")) }
                        else { Text("Tap a snippet to edit") }
                    } footer: {
                        if inserting { Text("Inserts at the cursor without pressing Return.") }
                        else { Text("Pinned snippets also appear in the shortcut bar.") }
                    }.listRowBackground(app.theme.surface)
                }
                .scrollContentBackground(.hidden)
                .overlay { if matches.isEmpty { ContentUnavailableView.search(text: query) } }
                .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Search names and code")
            }
        }
        .background(app.theme.base)
        .onChange(of: editing?.id) { _, id in
            if id != nil { searching = false }
        }
        .navigationTitle("Code snippets").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if inserting {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Add snippet", systemImage: "plus") { editing = CodeSnippet() }
                    .disabled(app.snippetLoadFailed)
            }
        }
        .sheet(item: $editing, onDismiss: {
            guard let item = pendingInsert else { return }
            pendingInsert = nil
            open(item)
        }) { item in
            SnippetEditor(item, inserting: inserting) { saved, insert in
                query = ""
                if insert { pendingInsert = saved }
            }
        }
        .snippetAlert($failure)
        .confirmationDialog("Delete this snippet?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { item in
            Button("Delete " + item.label, role: .destructive) {
                do { try app.deleteSnippet(item) }
                catch { failure = SnippetFailure(error) }
            }
        }
    }
}

struct SnippetEditor: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    private let original: CodeSnippet
    private let inserting: Bool
    private let onSave: (CodeSnippet, Bool) -> Void
    @State private var draft: CodeSnippet
    @State private var discard = false
    @State private var failure: SnippetFailure?

    init(_ item: CodeSnippet, inserting: Bool = false, onSave: @escaping (CodeSnippet, Bool) -> Void = { _, _ in }) {
        original = item
        _draft = State(initialValue: item)
        self.inserting = inserting
        self.onSave = onSave
    }

    private func save(insert: Bool = false) {
        do {
            try app.saveSnippet(draft)
            onSave(draft.normalized, insert)
            dismiss()
        } catch { failure = SnippetFailure(error) }
    }

    var body: some View {
        let item = draft.normalized
        let existing = app.snippets.contains { $0.id == draft.id }
        let problem = item.problem
        let supportsPaste = !item.requiresBrackets || app.active?.terminal.getTerminal().bracketedPasteMode == true
        NavigationStack {
            Form {
                Section {
                    Label { TextField("Snippet name", text: $draft.label) } icon: { SettingsIcon.label }
                    Toggle(isOn: $draft.pinned) { Label("Pin to shortcut bar", setting: .pin) }
                }.listRowBackground(app.theme.surface)
                Section {
                    CodeInput(text: $draft.text, theme: app.theme).frame(minHeight: 180)
                } header: {
                    HStack {
                        Label("Code", setting: .snippet)
                        Spacer()
                        Text("\(item.text.utf8.count) / 32,768 bytes").monospacedDigit()
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem, problem != .empty, problem != .name || !draft.label.isEmpty {
                            Text(problem.rawValue).foregroundStyle(app.theme.caution)
                        }
                        Text("Saved on this device. Avoid passwords and private keys.")
                        if !supportsPaste {
                            Text("Save this snippet to insert it later in a session that supports bracketed paste.")
                        }
                    }
                }.listRowBackground(app.theme.surface)
                if inserting {
                    Section {
                        Button {
                            save(insert: true)
                        } label: {
                            Label("Save and insert", setting: .insert)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .disabled(problem != nil || !supportsPaste)
                    } footer: {
                        if supportsPaste { Text("Inserts into \(app.active?.title ?? "Local") without pressing Return.") }
                    }.listRowBackground(app.theme.surface)
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle(existing ? "Edit snippet" : "New snippet").navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(draft != original)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if draft == original { dismiss() } else { discard = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(problem != nil)
                }
            }
            .confirmationDialog("Discard changes?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
            .snippetAlert($failure)
        }
        .tint(app.theme.accent).preferredColorScheme(app.theme.scheme)
    }
}

// Code must retain literal quotes, hyphens, indentation and non-ASCII input.
private struct CodeInput: UIViewRepresentable {
    @Binding var text: String
    let theme: Theme

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.accessibilityLabel = "Snippet code"
        view.accessibilityIdentifier = "snippet.code"
        view.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.keyboardDismissMode = .interactive
        let bar = UIToolbar()
        var items = ["Tab", "'", "\"", "\u{60}"].map { key in
            UIBarButtonItem(title: key, primaryAction: UIAction { [weak view] _ in
                view?.insertText(key == "Tab" ? "\t" : key)
            })
        }
        items.append(.flexibleSpace())
        items.append(UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak view] _ in
            view?.resignFirstResponder()
        }))
        bar.items = items
        bar.sizeToFit()
        view.inputAccessoryView = bar
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text && view.markedTextRange == nil { view.text = text }
        view.textColor = .label
        view.tintColor = UIColor(theme.accent)
    }
}
