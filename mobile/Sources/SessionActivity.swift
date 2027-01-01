import SwiftUI
import SwiftTerm
import UserNotifications

@Observable final class SessionActivity {
    var report: ProgramStatus?
    var title = ""
    var cwd: String?
    var hint: String?
    var lastChange: Date?
    var lastAlert = Date.distantPast
    var unread = false
    var inspection: Task<Void, Never>?
    var commandStart: Int?
    var lastFailure: String?
    var exitCode: Int?

    func reset() {
        inspection?.cancel()
        inspection = nil
        report = nil
        title = ""
        hint = nil
        lastChange = nil
        unread = false
        cwd = nil
        commandStart = nil
        lastFailure = nil
        exitCode = nil
    }
}

extension TerminalView {
    // Read only the live screen. An old permission prompt in scrollback must
    // not look like a request for input when the user scrolls back to it.
    func recentOutput(lines: Int = 30, since: Int? = nil, through: Int? = nil) -> String {
        let grid = getTerminal()
        let end = through ?? (grid.buffer.firstLiveRow + grid.rows - 1)
        let start = max(since ?? grid.buffer.firstLiveRow, end - lines + 1)
        guard start <= end else { return "" }
        var result = ""
        for row in start...end {
            guard let line = grid.getScrollInvariantLine(row: row) else { continue }
            if !line.isWrapped && !result.isEmpty { result += "\n" }
            result += line.translateToString(trimRight: true, skipNullCellsFollowingWide: true)
        }
        return String(result.trimmingCharacters(in: .whitespacesAndNewlines).suffix(8192))
    }
}

extension Workspace: UNUserNotificationCenterDelegate {
    var flagged: [RemoteTab] {
        sessions.filter { $0.activity.unread && $0.activity.report?.state.attention == true }
    }

    func installNotifications() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async { [weak self] in
            defer { completionHandler() }
            guard let self else { return }
            if let tab = self.tab(id) { self.visitActivity(tab) }
            else { self.show(.activity) }
        }
    }

    func clearAlert(_ tab: RemoteTab) {
        tab.activity.unread = false
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [tab.id])
        center.removeDeliveredNotifications(withIdentifiers: [tab.id])
    }

    func visitActivity(_ tab: RemoteTab) {
        clearAlert(tab)
        sheet = nil
        select(tab)
    }

    func endActivity(_ tab: RemoteTab) {
        clearAlert(tab)
        tab.activity.inspection?.cancel()
        tab.activity.inspection = nil
        tab.activity.report = nil
        tab.activity.hint = nil
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        guard let tab = sessions.first(where: { $0.terminal === source }) else { return }
        let safe = ProgramStatus.clean(title)
        tab.activity.title = safe
        if safe.lowercased().contains("claude code") { tab.activity.hint = "claude-code" }
        else if safe.lowercased().contains("codex") { tab.activity.hint = "codex" }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let tab = sessions.first(where: { $0.terminal === source }) else { return }
        tab.activity.cwd = nil
        guard let directory, directory.utf8.count <= 8192, let url = URLComponents(string: directory),
              url.scheme == "file", url.path.hasPrefix("/"), url.path.utf8.count <= 4096, url.user == nil,
              url.password == nil, url.query == nil, url.fragment == nil,
              ProgramStatus.clean(url.path, maxLength: 4096) == url.path else { return }
        tab.activity.cwd = url.path
    }

    func shellMark(_ source: TerminalView, _ mark: String) {
        guard let tab = sessions.first(where: { $0.terminal === source }), !source.getTerminal().isCurrentBufferAlternate else { return }
        let grid = source.getTerminal()
        let row = grid.buffer.firstLiveRow + grid.buffer.y
        let fields = mark.components(separatedBy: ";")
        let info = tab.activity
        switch fields.first {
        case "C":
            info.commandStart = max(0, row - 1)
            info.exitCode = nil
            info.lastFailure = nil
        case "D":
            defer { info.commandStart = nil }
            if let report = info.report, report.source == .screen || report.source == .bell {
                reportActivity(source, ProgramStatus(state: .clear, source: report.source))
            }
            info.hint = nil
            guard fields.count > 1, let status = Int(fields[1]), (0...255).contains(status) else { return }
            info.exitCode = status
            if status != 0, let start = info.commandStart {
                info.lastFailure = source.recentOutput(lines: 60, since: start, through: row)
            } else { info.lastFailure = nil }
        default: break
        }
    }

    func inspectLater(_ tab: RemoteTab) {
        let activity = tab.activity
        guard activity.inspection == nil, activity.report?.source != .program, activity.report?.source != .progress else { return }
        activity.inspection = Task { @MainActor [weak self, weak tab] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            guard let self, let tab else { return }
            let state = tab.activity
            state.inspection = nil
            guard tab.phase == .connected, state.report?.source != .program, state.report?.source != .progress else { return }
            let content = tab.terminal.recentOutput()
            if let inferred = ProgramStatus.infer(content, title: state.title, hint: state.hint, prior: state.report?.state) {
                state.hint = inferred.app
                self.reportActivity(tab.terminal, inferred)
            }
        }
    }

    func bell(source: TerminalView) {
        guard let tab = sessions.first(where: { $0.terminal === source }) else { return }
        let info = tab.activity
        guard info.report?.source != .program, info.report?.source != .progress, info.report?.state.attention != true else { return }
        reportActivity(source, ProgramStatus(state: .blocked, source: .bell, app: info.hint))
    }

    func reportActivity(_ source: TerminalView, _ status: ProgramStatus) {
        guard let tab = sessions.first(where: { $0.terminal === source }) else { return }
        let info = tab.activity
        if info.report?.source == .program, status.source != .program { return }
        if status.state == .clear {
            if info.report?.source == status.source || status.source == .program {
                clearAlert(tab)
                info.report = nil
                info.lastChange = nil
                info.hint = nil
            }
            return
        }
        let previous = info.report
        guard previous != status else { return }
        info.report = status
        if let app = status.app { info.hint = app }
        guard previous?.state != status.state || previous?.source != status.source else { return }
        info.lastChange = Date()
        if info.unread { clearAlert(tab) }
        guard status.state.attention || status.state == .done else { return }
        info.unread = true
        // Coalesce rapid terminal transitions. A remote title or message must
        // never be copied to a lock-screen notification.
        guard Date().timeIntervalSince(info.lastAlert) > 5 else { return }
        info.lastAlert = Date()
        if foreground {
            if settings.haptics {
                UINotificationFeedbackGenerator().notificationOccurred(
                    status.state == .done ? .success : status.state == .error ? .error : .warning)
            }
        } else if agentAlerts {
            let content = UNMutableNotificationContent()
            content.title = "Kaku"
            content.body = status.state == .done ? "A task finished." :
                status.state == .error ? "A session reported an error." : "A session needs your attention."
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: tab.id, content: content, trigger: nil))
        }
    }
}
