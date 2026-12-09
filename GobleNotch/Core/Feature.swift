import AppKit
import SwiftUI

/// The pages of the open notch. They are grouped into swipe stops with header tabs
/// (`PageGroup` below, which also sets the tab order).
enum PageID: String, CaseIterable, Identifiable, Codable {
    case music, today, notifications, widgets, shelf, clipboard, agents, mirror, apps, play

    var id: Self { self }

    var title: String {
        switch self {
        case .music: "Music"
        case .today: "Today"
        case .widgets: "Widgets"
        case .shelf: "Shelf"
        case .clipboard: "Clipboard"
        case .agents: "Agents"
        case .notifications: "Notifications"
        case .mirror: "Mirror"
        case .apps: "Apps"
        case .play: "Play"
        }
    }

    var symbol: String {
        switch self {
        case .music: "music.note"
        case .today: "calendar"
        case .widgets: "square.grid.2x2"
        case .shelf: "tray.full"
        case .clipboard: "doc.on.clipboard"
        case .agents: "terminal"
        case .notifications: "bell"
        case .mirror: "person.crop.square"
        case .apps: "app.badge"
        case .play: "pawprint"
        }
    }

    /// One line: what this page is for (help card, Settings → Pages).
    var summary: String {
        switch self {
        case .music: "Control what's playing: Apple Music, Spotify, YouTube Music and more."
        case .today: "Your day at a glance: calendar and reminders."
        case .widgets: "Weather, system load, a scratch note and a colour picker."
        case .shelf: "A temporary place to keep files while you work."
        case .clipboard: "Everything you copied recently, images included."
        case .agents: ProStore.everythingFree
            ? "Agent Island: Claude Code and Codex sessions, and their permission requests."
            : "Agent Island (Pro): Claude Code and Codex sessions, and their permission requests."
        case .notifications: "Notifications from your other apps, in the notch instead of banners."
        case .mirror: "A quick camera and mic check before a call."
        case .apps: "Your favourite apps and Shortcuts, one click away."
        case .play: "Your desk pet and mini games."
        }
    }

    /// How to use it (help card).
    var tips: [String] {
        switch self {
        case .music: [
            "Drag the progress bar to jump in the song.",
            "While music plays, the album art sits in the left ear and your pet wanders.",
            "For YouTube Music or browsers: brew install media-control, then restart Goble Notch.",
        ]
        case .today: [
            "Tap a day to see its events. Click an event to open it in Calendar.",
            "A green Join button appears for Zoom, Meet and Teams meetings.",
            "Press + and type “Lunch with Andi tomorrow 12”: it becomes an event.",
            "Tick a reminder to complete it.",
        ]
        case .widgets: [
            "Click the weather card to refresh it.",
            "Pick grabs any colour on screen and copies its HEX code.",
            "Choose and reorder cards in Settings → Widgets.",
        ]
        case .shelf: [
            "Drag files onto the notch and drop them on Keep.",
            "Drag them back out into any app when you need them.",
            "Shake the cursor while dragging a file anywhere for quick actions.",
            "Hold ⌥ while dropping on Compress for stronger compression.",
            "Drop on Convert (or right-click a file here) to turn PNG→JPG, PDF→PNG, video→MP4/GIF and more.",
        ]
        case .clipboard: [
            "Press your clipboard shortcut (⌥⌘V by default) anywhere to open this page.",
            "←/→ or 1–9 to pick, ↩ to paste into the app you were in.",
            "Copies from password managers are never saved.",
        ]
        case .notifications: [
            "Turn it on in Settings → Notifications (it needs Full Disk Access to read Notification Center).",
            "Click a notification to open its app; ✕ removes it from this list.",
            "Want no more macOS banners? Turn on Do Not Disturb: notifications still show up here.",
        ]
        case .agents: [
            "Turn it on in Settings → Agent Island; it connects Claude Code and Codex for you.",
            "When an agent asks to run something, Allow or Deny it right here.",
            "Not sure? “In terminal” hands the question back to the agent's terminal.",
            "You'll hear a chime when an agent finishes.",
        ]
        case .mirror: [
            "The camera turns off as soon as you leave this page.",
            "The Mirror switch flips the image left ↔ right.",
            "Pick another camera (e.g. your iPhone) from the menu.",
        ]
        case .apps: [
            "Click + to pin an app. Right-click an app to remove it.",
            "The chips underneath run your Apple Shortcuts.",
        ]
        case .play: [
            "Click to throw the ball, or drag and release to throw harder.",
            "🥕 feeds, ✋ pets. You can also click the pet.",
            ProStore.everythingFree ? "🎨 changes the pet, its colour, its hat and its skin."
                : "🎨 changes the pet and its colour (and, with Pro, its hat and skin).",
            ProStore.everythingFree ? "Three games: Runner, Catch and Hop."
                : "Runner is free. Catch and Hop come with Goble Pro.",
        ]
        }
    }

    /// Body height for this page. The body only resizes when this differs between pages.
    var height: CGFloat {
        switch self {
        case .mirror: Tokens.Size.openHeightTall
        default: Tokens.Size.openHeight
        }
    }
}

/// What you swipe between. Related pages share one stop and switch with small tabs in the
/// header, so the notch has 5 swipe stops instead of 10 (6 with Agent Island).
/// Feature lifecycles still run per PageID: only the visible tab's feature is active.
enum PageGroup: String, CaseIterable, Identifiable {
    case now, files, today, tools, agents, play

    var id: Self { self }

    var title: String {
        switch self {
        case .now: "Now"
        case .files: "Files"
        case .today: "Today"
        case .tools: "Tools"
        case .agents: "Agents"
        case .play: "Play"
        }
    }

    /// Pages in this stop, in tab order.
    var tabs: [PageID] {
        switch self {
        case .now: [.music, .notifications]
        case .files: [.shelf, .clipboard]
        case .today: [.today]
        case .tools: [.widgets, .apps, .mirror]
        case .agents: [.agents]
        case .play: [.play]
        }
    }

    static func of(_ page: PageID) -> PageGroup {
        allCases.first { $0.tabs.contains(page) } ?? .now
    }
}

/// Ear priority when the notch is closed:
/// compression > agent asking > music > agent working > focus timer > meeting < 15 min > shelf > idle.
enum EarPriority: Int, Comparable {
    case idle = 0, shelf, meeting, timer, agentWorking, music, notification, agentAsk, compression
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// What one ear shows. Value type, so the closed notch never holds a view tree per feature.
enum EarGlyph: Equatable {
    case none
    case image(NSImage)           // album art, file thumbnail
    case symbol(String)           // SF Symbol name
    case dot(Color)               // meeting dot
    case waveform(playing: Bool)
    case progress(Double)         // 0...1 ring + percent
    case text(String)             // "in 8 min", "3"
}

struct EarState: Equatable {
    var priority: EarPriority
    var left: EarGlyph
    var right: EarGlyph
}

/// Lifecycle every feature module follows. Nothing heavy runs until a page is visible.
///
/// - `start()`            app launch. Register observers only; no polling, no timers.
/// - `pageWillAppear()`   notch opened on this feature's page. Start camera, fetch, animate.
/// - `pageDidDisappear()` page hidden or notch closed. Stop everything started above.
@MainActor
protocol NotchFeature: AnyObject {
    var page: PageID? { get }
    /// Non-nil while the feature wants to own the closed-notch ears.
    var ear: EarState? { get }
    func start()
    func pageWillAppear()
    func pageDidDisappear()
}

extension NotchFeature {
    var ear: EarState? { nil }
    func start() {}
    func pageWillAppear() {}
    func pageDidDisappear() {}
}
