import SwiftUI
import UserNotifications

// Keep activity in the fixed-height header so a state change never resizes a PTY.
struct ActivityButton: View {
    @EnvironmentObject var app: Workspace
    var body: some View {
        if let tab = app.flagged.first ?? app.active, let report = tab.activity.report {
            Button { app.show(.activity) } label: {
                VStack(spacing: 1) {
                    Image(systemName: report.state.symbol)
                    if let value = report.progress {
                        Text(String(value) + "%").font(.caption2.monospacedDigit())
                    }
                }
                .foregroundStyle(report.state.attention ? app.theme.caution : app.theme.accent)
                .frame(width: 40, height: 46)
            }.accessibilityLabel(tab.title + " · " + report.label)
        }
    }
}

struct ActivityPanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var attentionOnly = false

    var body: some View {
        let tabs = app.sessions.filter { !attentionOnly || $0.activity.report?.state.attention == true }
        NavigationStack {
            List {
                Section {
                    Picker("Filter", selection: $attentionOnly) {
                        Text("All sessions").tag(false)
                        Text("Needs input or failed").tag(true)
                    }.pickerStyle(.segmented)
                }.listRowBackground(app.theme.surface)
                if tabs.isEmpty {
                    ContentUnavailableView(attentionOnly ? "Nothing needs attention" : "No SSH sessions",
                                           systemImage: attentionOnly ? "checkmark.circle" : "terminal",
                                           description: Text(attentionOnly ? "Switch to All sessions to see active tasks." :
                                                                "Open an SSH connection to track agent activity."))
                        .listRowBackground(app.theme.surface)
                }
                ForEach(tabs) { tab in
                    Section {
                        Button { app.visitActivity(tab) } label: {
                            SessionSummary(tab: tab)
                        }.buttonStyle(.plain)
                        HStack {
                            Button("Agent tools", systemImage: "text.bubble") {
                                app.select(tab)
                                app.show(.agents(tab))
                            }
                            Spacer()
                            if tab.activity.unread {
                                Button("Mark read") { app.clearAlert(tab) }
                            }
                        }.buttonStyle(.borderless).font(.subheadline)
                    }.listRowBackground(app.theme.surface)
                }
                ActivityPreferences()
            }
            .navigationTitle("Agent activity").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .scrollContentBackground(.hidden).background(app.theme.base)
        }
    }
}

private struct SessionSummary: View {
    @EnvironmentObject private var app: Workspace
    let tab: RemoteTab
    var body: some View {
        let info = tab.activity
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(tab.title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(tab.phase.rawValue).font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            if let report = info.report {
                HStack {
                    Label(report.label, systemImage: report.state.symbol)
                        .foregroundStyle(report.state.attention ? app.theme.caution : app.theme.positive)
                    Spacer()
                    if let name = report.application { Text(name) }
                }.font(.subheadline.weight(.medium))
                if let value = report.progress {
                    ProgressView(value: Double(value), total: 100) { Text("\(value)%").font(.caption) }
                }
                if let title = report.title { Text(title).lineLimit(2) }
                else if !info.title.isEmpty { Text(info.title).lineLimit(2) }
                if let text = report.message { Text(text).font(.footnote).lineLimit(5) }
                HStack {
                    Text(report.source.rawValue)
                    if let date = info.lastChange { Spacer(); Text(date, style: .relative) }
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                Text(info.title.isEmpty ? "No activity reported" : info.title).font(.subheadline)
                    .foregroundStyle(.secondary).lineLimit(2)
            }
            if let cwd = info.cwd { Text(cwd).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
        }.padding(.vertical, 4).contentShape(Rectangle())
    }
}

struct ActivityPreferences: View {
    @EnvironmentObject private var app: Workspace
    @State private var denied = false
    @State private var requesting = false
    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { app.agentAlerts }, set: { enabled in
                let center = UNUserNotificationCenter.current()
                if enabled {
                    requesting = true
                    Task {
                        defer { requesting = false }
                        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
                        app.agentAlerts = allowed
                        denied = !allowed
                    }
                } else {
                    app.agentAlerts = false
                    center.removeAllPendingNotificationRequests()
                    center.removeAllDeliveredNotifications()
                }
            })) { Label("Local notifications", setting: .notifications) }
            .disabled(requesting)
            if denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: url) { Label("Allow notifications in Settings", setting: .settings) }
            }
        } header: { Text("Activity alerts") } footer: {
            Text("Alerts use generic text when a task finishes, stops or asks for input. Kaku can receive updates only while iOS allows it to run. A remote program or tmux must pass status signals through. Screen-based estimates may be incomplete.")
        }.listRowBackground(app.theme.surface)
        .task {
            guard app.agentAlerts else { return }
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if settings.authorizationStatus == .denied {
                denied = true
                app.agentAlerts = false
            }
        }
    }
}
