import AVFoundation
import AppKit
import CoreLocation
import EventKit
import SwiftUI

/// Every permission in one place. Nothing is asked at launch: each feature asks the first
/// time you use it, and Goble Notch works fully without any of them (that feature just waits).
/// Statuses refresh every 2 s while this pane is open, so a switch flipped in System
/// Settings shows up here without relaunching.
struct PermissionsPane: View {
    @Environment(AppEnvironment.self) private var env
    /// One manager for status reads (was two new ones per 2 s tick). Created on first show.
    @MainActor private static let locationManager = CLLocationManager()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let location = Self.locationManager.authorizationStatus
            Form {
                Section {
                    row("Accessibility", "accessibility",
                        why: "Paste straight from Clipboard history and list hidden menu-bar icons.",
                        granted: AXIsProcessTrusted(), undecided: true,
                        ask: { env.menuBar.requestAccessibility() }, pane: "Privacy_Accessibility")
                    row("Calendars & Reminders", "calendar",
                        why: "Today page: your events, Join links and to-dos.",
                        granted: EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                        undecided: EKEventStore.authorizationStatus(for: .event) == .notDetermined,
                        ask: { env.calendar.requestAccess() }, pane: "Privacy_Calendars")
                    row("Camera", "camera",
                        why: "Mirror page. The light turns off as soon as you leave the page.",
                        granted: AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                        undecided: AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined,
                        ask: { Task { _ = await AVCaptureDevice.requestAccess(for: .video) } }, pane: "Privacy_Camera")
                    row("Location", "location",
                        why: "Local weather. Optional: you can type a city in Settings → Widgets instead.",
                        granted: ![.notDetermined, .denied, .restricted].contains(location),
                        undecided: location == .notDetermined,
                        ask: nil, pane: "Privacy_LocationServices")
                    row("Full Disk Access", "bell.badge",
                        why: "Only for showing other apps' notifications in the notch (Settings → Notifications). Read-only.",
                        granted: env.notifications.status == .running ? true : (env.settings.notificationsEnabled ? false : nil),
                        undecided: false, ask: nil, pane: "Privacy_AllFiles")
                    row("Automation (Music, Spotify)", "music.note",
                        why: "Play/pause, skip and cover art. macOS asks the first time you press a control.",
                        granted: nil, undecided: false, ask: nil, pane: "Privacy_Automation")
                } footer: {
                    Text("Goble Notch never asks at startup. Each feature asks the first time you open it, and everything else keeps working if you say no. Nothing leaves your Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    /// `granted == nil` → status can't be read (Automation), show only "Open Settings".
    @ViewBuilder
    private func row(_ title: String, _ symbol: String, why: String, granted: Bool?, undecided: Bool,
                     ask: (() -> Void)?, pane: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(why).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch granted {
            case true?:
                Label("Allowed", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon)
                    .foregroundStyle(.green).font(.callout)
            case false? where undecided && ask != nil:
                Button("Allow…") { ask?() }
            default:
                Button("Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
