import AppKit
import SwiftUI

/// Settings → Notifications: show other apps' notifications in the notch.
struct NotificationsPane: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var s = env.settings
        let mirror = env.notifications
        Form {
            Section {
                Toggle("Show notifications in the notch", isOn: $s.notificationsEnabled)
                    .onChange(of: s.notificationsEnabled) { _, _ in mirror.reconcile() }
                Hint("New notifications appear in the closed notch for a few seconds and stay on the Notifications page. Goble only reads them, on this Mac; nothing is saved or sent anywhere.")
                Toggle("Show a preview card under the notch", isOn: $s.notificationPeek)
                Hint("Off: only the app icon and title in the notch's sides.")
                switch mirror.status {
                case .running:
                    Label("Working", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .needsAccess:
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Needs Full Disk Access", systemImage: "lock.shield").foregroundStyle(.orange)
                        Text("macOS keeps notifications in a protected place. Open Full Disk Access, press + (or drag Goble Notch from the Finder window into the list), turn it on, then come back and press Check again.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Open Full Disk Access…") {
                                open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                            }
                            Button("Show Goble Notch in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                            }
                            Button("Check again") { mirror.reconcile() }
                        }
                    }
                case .off:
                    EmptyView()
                }
            }

            Section {
                Text("macOS doesn't let apps hide other apps' banners, but you can turn them off and still get everything in the notch:")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Label("Turn on **Do Not Disturb** (Control Center → Focus). Banners and sounds stop; notifications still arrive here.",
                      systemImage: "moon.fill")
                Label("Or, per app: System Settings → Notifications → the app → Alert style **None**, keeping **Show in Notification Center** on.",
                      systemImage: "app.badge")
                HStack {
                    Button("Open Notification settings…") {
                        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
                    }
                    Button("Open Focus settings…") {
                        open("x-apple.systempreferences:com.apple.Focus-Settings.extension")
                    }
                }
            } header: { Text("Stop the macOS banners") }

            if !mirror.seenApps.isEmpty {
                Section {
                    ForEach(mirror.seenApps.sorted { $0.value < $1.value }, id: \.key) { app in
                        Toggle(isOn: Binding(
                            get: { !s.notificationsExcluded.contains(app.key) },
                            set: { on in
                                if on { s.notificationsExcluded.removeAll { $0 == app.key } }
                                else if !s.notificationsExcluded.contains(app.key) { s.notificationsExcluded.append(app.key) }
                            })) {
                            HStack(spacing: 8) {
                                Image(nsImage: mirror.icon(for: app.key)).resizable().frame(width: 18, height: 18)
                                Text(app.value)
                            }
                        }
                    }
                } header: { Text("Apps") } footer: {
                    Hint("Apps appear here after their first notification. Turn one off to keep it out of the notch.")
                }
            }
        }
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }
}
