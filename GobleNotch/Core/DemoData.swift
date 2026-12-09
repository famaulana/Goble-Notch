import AppKit
import ApplicationServices
import ImageIO
import SwiftUI

/// Every piece of fake content shown in demo mode (Core/DemoMode.swift), in one place.
/// English, invented people and projects, an international team. The only real brands are
/// ordinary apps the notch already works with. Songs, artists and lyrics are made up;
/// album art is drawn in code.
@MainActor
enum DemoData {
    /// Created by scripts/demo/make-demo-files.sh.
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Goble Demo", isDirectory: true)
    }

    private static func demoFile(_ name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func installed(_ bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    // MARK: Settings (applied in memory; AppSettings doesn't save in demo mode)

    static func apply(to s: AppSettings) {
        s.enabledPages = PageID.allCases
        s.lastPage = .music
        s.openPageMode = "last"
        s.showHints = false
        s.earSources = EarSource.allCases
        s.notificationsEnabled = true
        s.notificationPeek = true
        s.notificationsExcluded = []
        s.agentsEnabled = true
        s.agentAutoOpen = true
        s.agentSounds = true
        s.showLyrics = true
        s.clipboardEnabled = true
        s.syncEnabled = false
        s.petHat = .party
        s.petSkin = .plain
        s.widgetCards = WidgetCard.allCases
        s.todaySide = .reminders
        s.presets = CompressionPreset.builtIns + [
            CompressionPreset(name: "Portfolio", symbol: "photo.on.rectangle", maxDimension: 2400, format: "webp", kinds: ["image"]),
        ]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        s.watchFolders = [
            WatchFolder(path: home + "/Desktop/Screenshots"),
            WatchFolder(path: home + "/Downloads/Client Exports", presetID: CompressionPreset.builtIns[1].id, replaceOriginal: false),
        ]
    }

    // MARK: Music

    struct Track {
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
        let colors: (UInt32, UInt32, UInt32)
        let lyrics: [String]
        /// First sung line and the gap between lines (even spacing keeps the data short).
        let firstLine: TimeInterval
        let lineGap: TimeInterval
    }

    /// Where the first track is when the app launches (mid-verse, so lyrics show at once).
    static let startPosition: TimeInterval = 36

    static let tracks: [Track] = [
        Track(title: "Paper Satellites", artist: "Juniper Vale", album: "Low Orbit", duration: 214,
              colors: (0xFF7A59, 0x8A4FB8, 0x1B1F4B),
              lyrics: [
                "Folded up a letter into something that could fly",
                "Sent it past the rooftops and the city's sleepy eye",
                "Every light's a window, every window a reply",
                "I keep a little signal burning for you in the sky",
                "Paper satellites, circling the night",
                "Carrying the words I never learned to say out right",
                "Paper satellites, small and burning bright",
                "If you look up now you'll see me passing into sight",
                "♪",
                "Coffee on the counter and a train I almost missed",
                "Writing down the places that we never got to list",
                "Half a dozen time zones and a postcard in my fist",
                "Gravity is patient, but it's losing to the wish",
                "Paper satellites, circling the night",
                "Carrying the words I never learned to say out right",
                "Paper satellites, small and burning bright",
                "If you look up now you'll see me passing into sight",
                "And if the wind should take them all away",
                "I'll fold another one today",
                "And another, and another",
                "Till the whole sky knows your name",
                "♪",
                "Paper satellites, circling the night",
                "Every little paper star is pointing where you are tonight",
                "Paper satellites, small and burning bright",
                "Oh, look up now",
                "I'm passing into sight",
                "♪",
              ],
              firstLine: 10, lineGap: 7),
        Track(title: "Golden Hour Static", artist: "The Marlowe Tides", album: "Coastline FM", duration: 192,
              colors: (0xFFD166, 0xF4845F, 0x2E3A8C),
              lyrics: [
                "Radio hums on the passenger side",
                "Every song sounds like the summer we tried",
                "Sun on the dashboard, salt in the air",
                "Nowhere to be and we're already there",
                "Golden hour static, turn it up loud",
                "Singing the wrong words, nobody's around",
                "Golden hour static, fading but fine",
                "Leave the map folded, we'll follow the line",
                "♪",
                "Postcards and pebbles, a ticket, a tune",
                "Chasing the light till it turns into moon",
                "Golden hour static, turn it up loud",
                "Singing the wrong words, nobody's around",
                "Golden hour static, fading but fine",
                "Leave the map folded, we'll follow the line",
                "Follow the line",
                "♪",
              ],
              firstLine: 8, lineGap: 9),
        Track(title: "Night Market", artist: "Aiko Lane", album: "Lanterns", duration: 228,
              colors: (0x06D6A0, 0x118AB2, 0x073B4C),
              lyrics: [
                "Paper lanterns swinging over Seventh Street",
                "Every stall a story, every song a beat",
                "You bought me something sweet I couldn't pronounce",
                "We laughed until the stars came out",
                "Meet me at the night market",
                "Where the lights don't ever sleep",
                "Meet me at the night market",
                "Bring the promises we keep",
                "♪",
                "Steam on the windows and a melody in Thai",
                "A violin, a vendor and a kite up in the sky",
                "Meet me at the night market",
                "Where the lights don't ever sleep",
                "Meet me at the night market",
                "Bring the promises we keep",
                "♪",
              ],
              firstLine: 12, lineGap: 12),
    ]

    static func lyrics(for title: String) -> Lyrics {
        guard let t = tracks.first(where: { $0.title == title }) else { return .notFound }
        return .synced(t.lyrics.enumerated().map { i, text in
            LyricLine(time: t.firstLine + Double(i) * t.lineGap, text: text == "♪" ? "♪ ♪ ♪" : text)
        })
    }

    /// Abstract album art: a gradient, a "sun" and a few rings, drawn per track.
    static func artwork(for track: Track) -> NSImage {
        let px = 320
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage() }
        func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: a)
        }
        let s = CGFloat(px)
        let g = CGGradient(colorsSpace: space, colors: [c(track.colors.0), c(track.colors.1), c(track.colors.2)] as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
        ctx.setFillColor(c(0xFFF4D6, 0.92))
        ctx.fillEllipse(in: CGRect(x: s * 0.3, y: s * 0.34, width: s * 0.4, height: s * 0.4))
        ctx.setLineWidth(s * 0.012)
        for i in 1...4 {
            ctx.setStrokeColor(c(0xFFFFFF, 0.5 - CGFloat(i) * 0.09))
            let r = s * (0.24 + CGFloat(i) * 0.08)
            ctx.strokeEllipse(in: CGRect(x: s / 2 - r, y: s * 0.54 - r, width: r * 2, height: r * 2))
        }
        ctx.setFillColor(c(track.colors.2, 0.85))
        ctx.fill(CGRect(x: 0, y: 0, width: s, height: s * 0.26))
        guard let cg = ctx.makeImage() else { return NSImage() }
        return NSImage(cgImage: cg, size: NSSize(width: 160, height: 160))
    }

    // MARK: Today

    struct Day {
        var week: [Date]
        var eventsByDay: [Date: [DayEvent]]
        var reminders: [ReminderItem]
    }

    /// A busy day built around "now", so there's always a meeting a few minutes away
    /// (with a Join button) and the week strip has dots on other days too.
    static func calendar(now: Date = .now) -> Day {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let week = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        // Next quarter hour.
        let q = 15.0 * 60
        let base = Date(timeIntervalSinceReferenceDate: (now.timeIntervalSinceReferenceDate / q).rounded(.up) * q)
        func at(_ minutes: Double, _ length: Double, _ title: String, _ hex: String, join: String? = nil) -> DayEvent {
            let start = base.addingTimeInterval(minutes * 60)
            return DayEvent(id: "demo-\(title)", title: title, start: start, end: start.addingTimeInterval(length * 60),
                            color: Color(hex: hex), isAllDay: false, joinURL: join.flatMap(URL.init(string:)))
        }
        var events: [DayEvent] = [
            DayEvent(id: "demo-launch-week", title: "Q4 launch week", start: today, end: today.addingTimeInterval(86_400),
                     color: Color(hex: "B388FF"), isAllDay: true, joinURL: nil),
            at(-195, 15, "Team stand-up", "0A84FF", join: "https://meet.google.com/demo-standup"),
            at(-150, 45, "Design review · Onboarding v2", "FF9F0A"),
            at(-75, 30, "1:1 with Sofia", "30D158"),
            at(0, 30, "Product sync with Priya & Lucas", "0A84FF", join: "https://meet.google.com/demo-product-sync"),
            at(60, 60, "Lunch with Amara", "FFD60A"),
            at(165, 30, "Customer call · Helsinki", "FF453A", join: "https://zoom.us/j/0000000000"),
            at(240, 90, "Focus: finish the Q4 report", "B388FF"),
        ]
        // A few things on the other days of the week.
        for (offset, title, hour) in [(-2, "Sprint planning", 10), (-1, "Dentist", 17), (1, "Flight to Lisbon", 8),
                                      (2, "Offsite prep", 14), (3, "Coffee with Kenji", 9)] {
            guard let day = cal.date(byAdding: .day, value: offset, to: today),
                  let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) else { continue }
            events.append(DayEvent(id: "demo-\(title)", title: title, start: start, end: start.addingTimeInterval(3600),
                                   color: Color(hex: "64D2FF"), isAllDay: false, joinURL: nil))
        }
        let byDay = Dictionary(grouping: events) { cal.startOfDay(for: $0.start) }
            .mapValues { $0.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) } }
        let reminders = [
            ("Send the Q4 report to Sofia", "FF9F0A"), ("Book flights to Lisbon", "0A84FF"),
            ("Review pull request #482", "30D158"), ("Order a birthday cake for Lucas", "FF375F"),
            ("Water the plants", "64D2FF"),
        ].enumerated().map { i, r in
            ReminderItem(id: "demo-reminder-\(i)", title: r.0, due: today.addingTimeInterval(18 * 3600),
                         color: Color(hex: r.1), done: i == 4)
        }
        return Day(week: week, eventsByDay: byDay, reminders: reminders)
    }

    // MARK: Clipboard

    static func clipboard(now: Date = .now) -> [ClipEntry] {
        var out: [ClipEntry] = [
            ClipEntry(kind: .text("Thanks Priya! Shipping the new onboarding flow tomorrow morning 🚀"), date: now.addingTimeInterval(-40)),
            ClipEntry(kind: .text("https://lumen.example/launch/q4-recap"), date: now.addingTimeInterval(-160)),
            ClipEntry(kind: .text("#5B8CFF"), date: now.addingTimeInterval(-300)),
        ]
        if let shot = demoFile("Screenshot 2026-12-09 at 10.24.11.png") {
            out.append(ClipEntry(kind: .image(shot), date: now.addingTimeInterval(-420), thumbnail: thumbnail(shot)))
        }
        out.append(ClipEntry(kind: .text("""
            func greet(_ name: String) -> String {
                "Hello, \\(name)! 👋"
            }
            """), date: now.addingTimeInterval(-600)))
        if let pdf = demoFile("Q4 Report.pdf") {
            out.append(ClipEntry(kind: .files([pdf]), date: now.addingTimeInterval(-900),
                                 thumbnail: NSWorkspace.shared.icon(forFile: pdf.path)))
        }
        out.append(ClipEntry(kind: .text("Rua Augusta 120, 1100-053 Lisbon, Portugal"), date: now.addingTimeInterval(-1300)))
        out.append(ClipEntry(kind: .text("Meeting notes: ship one-tap checkout on Thursday, Kenji owns the rollout."),
                             date: now.addingTimeInterval(-2000)))
        return out
    }

    private static func thumbnail(_ url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 220] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts).map { NSImage(cgImage: $0, size: .zero) }
    }

    // MARK: Shelf

    /// A few of the demo files (the big photos stay on the Desktop folder for Shake-to-Act).
    static var shelfFiles: [URL] {
        ["Q4 Report.pdf", "Beach-Sunset.png", "Proposal.docx", "Sunset-Timelapse.mov"].compactMap(demoFile)
    }

    // MARK: Notifications

    private static func note(_ id: Int64, _ bundle: String, _ app: String, _ title: String, _ subtitle: String,
                             _ body: String, _ ago: TimeInterval) -> MirroredNotification {
        MirroredNotification(id: id, bundleID: bundle, appName: app, title: title, subtitle: subtitle, body: body,
                             date: .now.addingTimeInterval(-ago))
    }

    /// Already in the list at launch.
    static func olderNotifications() -> [MirroredNotification] {
        [
            note(-3, "com.apple.mail", "Mail", "Kenji Watanabe", "Offsite agenda", "Draft attached. Shout if Thursday works for everyone.", 900),
            note(-2, "com.apple.iCal", "Calendar", "Design review · Onboarding v2", "", "Starting now", 2700),
            note(-1, "com.apple.MobileSMS", "Messages", "Lucas Moreau", "", "Running 5 min late, grab me a flat white? ☕️", 4200),
        ]
    }

    /// Delivered one by one: the first ~4 s after launch, then one per ⌃⌥⌘N.
    /// Apps that aren't installed on this Mac are skipped (their icon would be a plain bell).
    static func notificationSequence() -> [MirroredNotification] {
        let all = [
            note(1, "com.apple.MobileSMS", "Messages", "Amara Okafor", "", "Landed in Lisbon! Coffee at 4? 🛬", 0),
            note(2, "com.tinyspeck.slackmacgap", "Slack", "#design-crit", "Priya Nair", "Onboarding v2 is ready for review 🎉", 0),
            note(3, "net.whatsapp.WhatsApp", "WhatsApp", "Family", "Mum", "Photos from the weekend are up 📸", 0),
            note(4, "com.apple.mail", "Mail", "Sofia Lindqvist", "Q4 report: final numbers", "Looks great. Two small edits on page 3, then ship it.", 0),
            note(5, "com.apple.iCal", "Calendar", "Product sync with Priya & Lucas", "", "In 10 minutes · Google Meet", 0),
            note(6, "com.hnc.Discord", "Discord", "Kenji", "#game-night", "GG! Rematch tonight at 9?", 0),
            note(7, "com.spotify.client", "Spotify", "New release", "", "Juniper Vale just dropped “Low Orbit (Live)”", 0),
            note(8, "com.apple.reminders", "Reminders", "Book flights to Lisbon", "", "Due today", 0),
        ]
        let available = all.filter { installed($0.bundleID) }
        return available.count >= 3 ? available : all
    }

    // MARK: Agent Island

    static let claudeSessionID = "demo-claude-checkout"

    static func agentSessions() -> [AgentSession] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            AgentSession(id: claudeSessionID, agent: .claude, cwd: home + "/Projects/lumen-checkout", state: .working,
                         detail: "Running a command · npm test -- checkout", updated: .now,
                         helpers: ["demo-helper-review": "code-reviewer"]),
            AgentSession(id: "demo-codex-api", agent: .codex, cwd: home + "/Projects/atlas-api", state: .done,
                         detail: "Added rate limiting to /v1/orders and updated 12 tests.", updated: .now.addingTimeInterval(-240)),
            AgentSession(id: "demo-claude-site", agent: .claude, cwd: home + "/Projects/marketing-site", state: .idle,
                         detail: "Ready", updated: .now.addingTimeInterval(-1100)),
        ]
    }

    /// What the working Claude Code session says it's doing, in turn.
    static let agentSteps = [
        "Editing src/checkout/CartSummary.tsx",
        "Reading src/api/payments.ts",
        "Running a command · npm run lint",
        "Searching the web · idempotency keys for payment retries",
        "Editing src/checkout/OneTapButton.tsx",
        "Running a command · npm test -- checkout",
    ]

    /// The permission request raised with ⌃⌥⌘A.
    static let agentAskCommand = "git push origin feature/one-tap-checkout"

    // MARK: Hidden menu-bar icons

    static func hiddenMenuItems() -> [HiddenMenuItem] {
        let apps: [(String, String)] = [
            ("net.whatsapp.WhatsApp", "WhatsApp"), ("com.hnc.Discord", "Discord"), ("us.zoom.xos", "Zoom"),
            ("notion.id", "Notion"), ("com.tinyspeck.slackmacgap", "Slack"), ("com.spotify.client", "Spotify"),
            ("com.apple.Music", "Music"), ("com.apple.weather", "Weather"), ("com.apple.ScreenSharing", "Screen Sharing"),
        ]
        let placeholder = AXUIElementCreateApplication(getpid())
        return apps.compactMap { bundle, title in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
            return HiddenMenuItem(id: "demo-\(bundle)", pid: getpid(), title: title, frame: .zero,
                                  appIcon: NSWorkspace.shared.icon(forFile: url.path), element: placeholder)
        }
        .prefix(6).map { $0 }
    }

    // MARK: Widgets

    static func weather(fahrenheit: Bool) -> WeatherNow {
        func t(_ c: Double) -> Double { fahrenheit ? c * 9 / 5 + 32 : c }
        let hour = Calendar.current.dateInterval(of: .hour, for: .now)?.start ?? .now
        return WeatherNow(city: "Lisbon", temperature: t(19), feelsLike: t(18), high: t(21), low: t(13), code: 1, isDay: true,
                          hours: [(hour.addingTimeInterval(3600), t(20), 1), (hour.addingTimeInterval(7200), t(20), 2),
                                  (hour.addingTimeInterval(10_800), t(18), 3)],
                          fetched: .now)
    }

    static let quickNote = """
        Launch checklist
        • Final pass on the Q4 report
        • Export hero shots for the website
        • Ask Priya about onboarding copy
        • Book the Lisbon offsite ✈️
        """

    static let recentColors = ["5B8CFF", "FF6B6B", "FFD166", "06D6A0", "B388FF", "1B1F4B"]

    // MARK: Automations

    static let automationProcessed = 37
    static let automationSavedBytes: Int64 = 412_000_000
}
