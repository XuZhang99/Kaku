import SwiftUI
import SwiftTerm

final class KakuTerminal: TerminalView, UIGestureRecognizerDelegate {
    weak var owner: Workspace?
    private var processingOutput = false
    private var pinchStart = 0
    private var copyDelay: Task<Void, Never>?

    lazy var selectionFeedback: (CGPoint) -> Void = {
        if #available(iOS 17.5, *) {
            let impact = UIImpactFeedbackGenerator(style: .light, view: self)
            return { impact.impactOccurred(at: $0) }
        }
        let impact = UIImpactFeedbackGenerator(style: .light)
        return { _ in impact.impactOccurred() }
    }()

    func attach(_ workspace: Workspace) {
        owner = workspace
        terminalDelegate = workspace
        workspace.settings.apply(self)
        let grid = getTerminal()
        grid.registerOscHandler(code: AgentBrowser.osc) { [weak self, weak workspace] bytes in
            guard let self, self.processingOutput else { return }
            workspace?.requestBrowser(source: self, bytes: bytes)
        }
        grid.registerOscHandler(code: 7501) { [weak self, weak workspace] bytes in
            guard let self, let workspace, self !== workspace.console else { return }
            if bytes.elementsEqual([63]) {
                self.getTerminal().sendResponse(text: "\u{1b}]7501;?\u{1b}\\")
            } else if let report = ProgramStatus.parse(bytes) {
                workspace.reportActivity(self, report)
            }
        }
        grid.integrationObserver = { [weak self, weak workspace] code, bytes in
            guard let self, let workspace, bytes.count <= 2048,
                  let raw = String(bytes: bytes, encoding: .utf8) else { return }
            if code == 9, let report = ProgramStatus.progressReport(raw) {
                workspace.reportActivity(self, report)
            } else if code == 133 { workspace.shellMark(self, raw) }
        }
        isApplicationKey = { [weak workspace] key in
            guard let workspace else { return false }
            if key.keyCode == .keyboardLeftGUI || key.keyCode == .keyboardRightGUI { return true }
            return HardwareShortcuts.isLocal(key.charactersIgnoringModifiers, modifiers: key.modifierFlags, in: workspace)
        }
        handleContentTap = { [weak self, weak workspace] col, row in
            guard let self, let workspace else { return false }
            return workspace.handleTap(source: self, column: col, row: row)
        }
        onLongPressSelection = { [weak self] point in
            guard let self, self.owner?.settings.haptics == true else { return }
            self.selectionFeedback(point)
        }
        let zoom = UIPinchGestureRecognizer(target: self, action: #selector(magnify(_:)))
        zoom.delegate = self
        addGestureRecognizer(zoom)
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(switchTab(_:)))
            swipe.direction = direction
            swipe.numberOfTouchesRequired = 2
            swipe.delegate = self
            addGestureRecognizer(swipe)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer === panGestureRecognizer
    }

    @objc private func magnify(_ gesture: UIPinchGestureRecognizer) {
        guard let owner, owner.settings.pinch else { return }
        if gesture.state == .began { pinchStart = owner.settings.fontSize }
        if gesture.state == .ended && pinchStart > 0 {
            let size = min(32, max(9, Int((CGFloat(pinchStart) * gesture.scale).rounded())))
            if size != owner.settings.fontSize { owner.settings.fontSize = size }
            pinchStart = 0
        }
    }

    @objc private func switchTab(_ gesture: UISwipeGestureRecognizer) {
        guard let owner, owner.settings.swipe, gesture.state == .ended else { return }
        owner.cycle(gesture.direction == .left ? 1 : -1)
    }

    func feedHost(_ bytes: Data) {
        processingOutput = true
        defer { processingOutput = false }
        feed(byteArray: ArraySlice(bytes))
    }

    override func send(source: Terminal, data: ArraySlice<UInt8>) {
        if processingOutput { owner?.respond(self, data: data) }
        else { super.send(source: source, data: data) }
    }

    // Register on the input responder too. A raw-mode TUI (including a
    // Kitty keyboard client) must not consume the app's Command shortcuts.
    override var keyCommands: [UIKeyCommand]? {
        guard let owner, owner.terminal === self, owner.sheet == nil, owner.closing == nil else { return super.keyCommands }
        return (super.keyCommands ?? []) + HardwareShortcuts.commands(in: owner, action: #selector(runShortcut(_:)))
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(runShortcut(_:)) {
            guard let owner else { return false }
            return owner.terminal === self && owner.sheet == nil && owner.closing == nil
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc private func runShortcut(_ item: UIKeyCommand) {
        guard let owner, owner.terminal === self else { return }
        HardwareShortcuts.run(item, in: owner)
    }

    override func becomeFirstResponder() -> Bool {
        if let owner {
            owner.focus(self)
            if owner.active != nil && owner.active?.phase != .connected { return false }
        }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        stopMouseMomentum()
        let success = super.resignFirstResponder()
        if success { owner?.shortcutReceiver?.refresh() }
        return success
    }

    override func selectionChanged(source: Terminal) {
        super.selectionChanged(source: source)
        copyDelay?.cancel()
        copyDelay = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled, let owner, owner.terminal === self else { return }
            owner.selectionActive = self.hasActiveSelection
            guard owner.settings.copySelection, !owner.searching, self.hasActiveSelection else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard owner.terminal === self, !owner.searching, self.hasActiveSelection,
                  let text = self.getSelection(), !text.isEmpty else { return }
            UIPasteboard.general.string = text
        }
    }
}

extension Workspace {
    func configure(_ view: TerminalView) {
        (view as? KakuTerminal)?.attach(self)
    }

    func adjustFont(_ increment: Int) {
        settings.fontSize = increment == 0 ? TerminalPreferences.standardSize : max(9, min(32, settings.fontSize + increment))
    }

    func focus(_ view: TerminalView) {
        if view === terminal { return }
        if view === console { select(nil) }
        else if let tab = sessions.first(where: { $0.terminal === view }) { select(tab) }
    }

    func cycle(_ offset: Int) {
        let count = sessions.count + 1
        let index = (sessions.firstIndex(where: { $0 === active }) ?? -1) + 1
        go(to: (index + offset + count) % count)
    }

    func go(to index: Int) {
        if index == 0 { select(nil) }
        else if sessions.indices.contains(index - 1) { select(sessions[index - 1]) }
    }

    func show(_ panel: Screen) {
        if case .snippets = panel { snippetKeyboardTarget = terminal.isFirstResponder ? terminal : nil }
        _ = terminal.resignFirstResponder()
        sheet = panel
    }

    func resumeSnippetKeyboard() {
        defer { snippetKeyboardTarget = nil }
        guard let target = snippetKeyboardTarget, target === terminal, sheet == nil,
              !searching, foreground, target.window != nil else { return }
        _ = target.becomeFirstResponder()
    }

    func beginSearch() {
        sheet = nil
        _ = terminal.resignFirstResponder()
        control = false
        searching = true
    }

    func stopSearch() {
        if searching { terminal.clearSearch() }
        searching = false
    }

    func composeSelection() {
        guard let tab = active, let text = terminal.getSelection(), !text.isEmpty else { return }
        let separator = tab.draft.isEmpty ? "" : "\n"
        tab.draft += separator + text
        show(.agents(tab))
    }
}

struct FindState {
    var query = ""
    var exactCase = false
    var regex = false
    var message = ""

    mutating func search(in view: TerminalView, forward: Bool = true, restart: Bool = false) {
        if restart { view.clearSearch() }
        guard !query.isEmpty else { message = ""; return }
        if query.utf8.count > 512 { message = "Too long"; return }
        if regex, (try? NSRegularExpression(pattern: query)) == nil { message = "Invalid regex"; return }
        let options = SearchOptions(caseSensitive: exactCase, regex: regex)
        let found = forward ? view.findNext(query, options: options) : view.findPrevious(query, options: options)
        guard found else { message = "No matches"; return }
        let result = view.searchMatchSummary(query, options: options)
        let amount = "\(result.total)" + (result.total == 1000 ? "+" : "")
        message = result.index > 0 ? "\(result.index)/\(amount)" : amount
    }
}

struct FindBar: View {
    @EnvironmentObject var app: Workspace
    @State private var find = FindState()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Menu {
                Toggle("Match case", isOn: $find.exactCase)
                Toggle("Regular expression", isOn: $find.regex)
            } label: {
                Image(systemName: "magnifyingglass").frame(width: 36, height: 44)
                    .foregroundStyle(find.exactCase || find.regex ? app.theme.positive : app.theme.accent)
            }.accessibilityLabel("Search options")
            TextField(find.regex ? "Regex" : "Find in terminal", text: $find.query)
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focused)
                .submitLabel(.search).onSubmit { find.search(in: app.terminal) }
                .onChange(of: find.query) { _, _ in find.message = "" }
            Text(find.message).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            Button { find.search(in: app.terminal, forward: false) } label: {
                Image(systemName: "chevron.up").frame(width: 36, height: 44)
            }.accessibilityLabel("Previous match")
            Button { find.search(in: app.terminal) } label: {
                Image(systemName: "chevron.down").frame(width: 36, height: 44)
            }.accessibilityLabel("Next match")
            Button { app.stopSearch() } label: {
                Image(systemName: "xmark").frame(width: 36, height: 44)
            }.accessibilityLabel("Close search").keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 6).background(app.theme.surface)
        .onAppear {
            if let selection = app.terminal.getSelection(), selection.count <= 128, !selection.contains("\n") {
                find.query = selection
            }
            focused = true
        }
        .task(id: [find.query, String(find.regex), String(find.exactCase)]) {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            find.search(in: app.terminal, restart: true)
        }
    }
}

struct SelectionBar: View {
    @EnvironmentObject var app: Workspace
    var body: some View {
        HStack(spacing: 12) {
            Button("Copy", systemImage: "doc.on.doc") { app.terminal.copy(nil) }
            if let text = app.terminal.getSelection(), !text.isEmpty {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share selection")
                Button { app.show(.saveSelection(text)) } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right").frame(minWidth: 32, minHeight: 44)
                }.accessibilityLabel("Save as snippet")
                if app.active != nil {
                    Button("Agent", systemImage: "text.bubble") { app.composeSelection() }
                }
            }
            Spacer()
            Button("Clear", systemImage: "xmark.circle") { app.terminal.clearSelection() }
                .labelStyle(.iconOnly).accessibilityLabel("Clear selection")
        }.font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            .frame(minHeight: 44).padding(.horizontal, 12).background(app.theme.surface)
    }
}
