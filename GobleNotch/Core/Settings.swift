import AppKit
import Foundation
import Observation
import SwiftUI

enum MotionLevel: String, CaseIterable, Codable {
    case off, subtle, full
    var title: String { switch self { case .off: "Off"; case .subtle: "Subtle"; case .full: "Full" } }
    /// Multiplier for the liquid pulse / hover breathe.
    var scale: CGFloat { switch self { case .off: 0; case .subtle: 0.5; case .full: 1 } }
}

enum WidgetCard: String, CaseIterable, Codable, Identifiable {
    case weather, system, notes, color
    var id: Self { self }
    var title: String { switch self { case .weather: "Weather"; case .system: "System"; case .notes: "Notes"; case .color: "Color picker" } }
    var symbol: String { switch self { case .weather: "cloud.sun"; case .system: "cpu"; case .notes: "note.text"; case .color: "eyedropper" } }
    var blurb: String {
        switch self {
        case .weather: "Now, high/low and the next 3 hours"
        case .system: "CPU, memory and network speed"
        case .notes: "A scratch note that saves itself"
        case .color: "Grab any colour on screen, copy its HEX"
        }
    }
}

enum TodaySide: String, CaseIterable, Codable {
    case reminders, shelf
    var title: String { self == .reminders ? "Reminders" : "Shelf summary" }
}

/// Things that can take over the closed notch's ears.
enum EarSource: String, CaseIterable, Codable, Identifiable {
    case compression, agent, notification, music, timer, meeting, shelf
    var id: Self { self }
    var title: String {
        switch self {
        case .compression: "File jobs (compress, convert)"
        case .agent: "AI agents (Agent Island)"
        case .notification: "New notifications from other apps"
        case .music: "Now playing"
        case .timer: "Focus timer"
        case .meeting: "Meeting in < 15 min"
        case .shelf: "Files on the shelf"
        }
    }
    init?(_ p: EarPriority) {
        switch p {
        case .compression: self = .compression
        case .agentAsk, .agentWorking: self = .agent
        case .notification: self = .notification
        case .music: self = .music
        case .timer: self = .timer
        case .meeting: self = .meeting
        case .shelf: self = .shelf
        case .idle: return nil
        }
    }
}

/// A recorded global shortcut.
struct Hotkey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt
    var key: String                         // display character, e.g. "V"

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }
    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + key
    }

    static let openNotch = Hotkey(keyCode: 49, modifiers: NSEvent.ModifierFlags([.option, .command]).rawValue, key: "Space")
    static let clipboard = Hotkey(keyCode: 9, modifiers: NSEvent.ModifierFlags([.option, .command]).rawValue, key: "V")
}

enum DisplayMode: String, CaseIterable, Codable {
    case builtInOnly, mainDisplay, allDisplays, cursorDisplay
}

enum NonNotchStyle: String, CaseIterable, Codable {
    case virtualPill, hotkeyOnly
}

/// All user settings in one @Observable store, persisted to UserDefaults on change.
@Observable
@MainActor
final class AppSettings {
    private let defaults = UserDefaults.standard

    // Notch
    var displayMode: DisplayMode { didSet { save(displayMode.rawValue, "displayMode") } }
    var nonNotchStyle: NonNotchStyle { didSet { save(nonNotchStyle.rawValue, "nonNotchStyle") } }
    var openOnHover: Bool { didSet { save(openOnHover, "openOnHover") } }
    /// Hide the notch on a display while an app is full screen there (movies, games, slides).
    var hideInFullScreen: Bool { didSet { save(hideInFullScreen, "hideInFullScreen") } }
    var hoverDelay: Double { didSet { save(hoverDelay, "hoverDelay") } }
    var enabledPages: [PageID] { didSet { save(enabledPages.map(\.rawValue), "enabledPages") } }
    var lastPage: PageID { didSet { save(lastPage.rawValue, "lastPage") } }
    /// "last" = reopen on the last page, otherwise a PageID raw value to always open on.
    var openPageMode: String { didSet { save(openPageMode, "openPageMode") } }
    /// Show a short tip card the first time each page is opened.
    var showHints: Bool { didSet { save(showHints, "showHints") } }
    var seenHelp: [String] { didSet { save(seenHelp, "seenHelp") } }

    // Look
    /// Turn off to render the open body solid black (cheapest GPU path).
    var glassEnabled: Bool { didSet { save(glassEnabled, "glassEnabled") } }
    /// Blur only after the open spring settles (fallback if Instruments shows hitches).
    var deferGlassUntilSettled: Bool { didSet { save(deferGlassUntilSettled, "deferGlass") } }
    var hapticsEnabled: Bool { didSet { save(hapticsEnabled, "haptics") } }
    var motionLevel: MotionLevel { didSet { save(motionLevel.rawValue, "motionLevel") } }
    /// Darkness of the smoked glass (0.2 = clear-ish, 0.7 = very dark).
    var glassTint: Double { didSet { save(glassTint, "glassTint") } }

    // Ears
    var earSources: [EarSource] { didSet { save(earSources.map(\.rawValue), "earSources") } }

    // Shortcuts
    var notchHotkey: Hotkey { didSet { saveCodable(notchHotkey, "notchHotkey") } }
    var clipboardHotkey: Hotkey { didSet { saveCodable(clipboardHotkey, "clipboardHotkey") } }

    // Shake-to-Act
    var shakeEnabled: Bool { didSet { save(shakeEnabled, "shakeEnabled") } }
    /// 0 = hard to trigger, 1 = very sensitive.
    var shakeSensitivity: Double { didSet { save(shakeSensitivity, "shakeSensitivity") } }
    var shakeExcludedBundleIDs: [String] { didSet { save(shakeExcludedBundleIDs, "shakeExcluded") } }
    /// FileAction ids hidden from the Shake-to-Act bubbles.
    var disabledShakeActions: [String] { didSet { save(disabledShakeActions, "disabledShakeActions") } }

    // Compression
    var jpegQuality: Double { didSet { save(jpegQuality, "jpegQuality") } }
    var aggressiveQuality: Double { didSet { save(aggressiveQuality, "aggressiveQuality") } }
    var maxImageDimension: Int { didSet { save(maxImageDimension, "maxImageDimension") } }
    /// Visual target for images (Best / Balanced / Smallest). ⌥ while dropping = Smallest.
    var compressionLevel: CompressionLevel { didSet { save(compressionLevel.rawValue, "compressionLevel") } }

    // Notifications mirror (off until the user turns it on: it needs Full Disk Access)
    var notificationsEnabled: Bool { didSet { save(notificationsEnabled, "notificationsEnabled") } }
    /// Bundle IDs whose notifications stay out of the notch.
    var notificationsExcluded: [String] { didSet { save(notificationsExcluded, "notificationsExcluded") } }
    /// Also show a small card under the closed notch (not just the icon in the ears).
    var notificationPeek: Bool { didSet { save(notificationPeek, "notificationPeek") } }

    // Clipboard
    var clipboardEnabled: Bool { didSet { save(clipboardEnabled, "clipboardEnabled") } }
    var clipboardLimit: Int { didSet { save(clipboardLimit, "clipboardLimit") } }

    // Menu bar
    var menuBarHidingEnabled: Bool { didSet { save(menuBarHidingEnabled, "menuBarHiding") } }

    // Play
    /// Notch Macs always show Pip napping under the notch. This only controls the
    /// virtual notch on Macs without one.
    var petOnVirtualNotch: Bool { didSet { save(petOnVirtualNotch, "petOnVirtualNotch") } }
    var petSpecies: PetSpecies { didSet { save(petSpecies.rawValue, "petSpecies") } }
    var petColorHex: String { didSet { save(petColorHex, "petColor") } }
    var petHat: PetHat { didSet { save(petHat.rawValue, "petHat") } }
    var petSkin: PetSkin { didSet { save(petSkin.rawValue, "petSkin") } }
    /// Hat and skin are Pip Wardrobe (Pro): they only show while Pro is on.
    var petLook: PetLook {
        let pro = isPro()
        let skin = pro && (petSkin != .gold || isSupporter()) ? petSkin : .plain   // golden Pip = Supporter
        return PetLook(species: petSpecies, color: Color(hex: petColorHex),
                       hat: pro ? petHat : .noHat, skin: skin)
    }

    // Goble Pro
    /// Set by AppEnvironment; reads the observable ProStore, so views refresh when Pro changes.
    @ObservationIgnored var isPro: () -> Bool = { ProStore.everythingFree }
    @ObservationIgnored var isSupporter: () -> Bool = { ProStore.everythingFree }
    var glassTheme: GlassTheme { didSet { save(glassTheme.rawValue, "glassTheme") } }
    var effectiveGlassTheme: GlassTheme { isPro() ? glassTheme : .smoke }
    var showLyrics: Bool { didSet { save(showLyrics, "showLyrics") } }
    var agentsEnabled: Bool { didSet { save(agentsEnabled, "agentsEnabled") } }
    /// Open the notch on the Agents page when an agent asks for permission.
    var agentAutoOpen: Bool { didSet { save(agentAutoOpen, "agentAutoOpen") } }
    /// After this many seconds without an answer in the notch, the agent asks in its terminal.
    var agentWaitSeconds: Double { didSet { save(agentWaitSeconds, "agentWaitSeconds") } }
    var agentSounds: Bool { didSet { save(agentSounds, "agentSounds") } }
    var presets: [CompressionPreset] { didSet { saveCodable(presets, "presets") } }
    var watchFolders: [WatchFolder] { didSet { saveCodable(watchFolders, "watchFolders") } }
    var syncEnabled: Bool { didSet { save(syncEnabled, "syncEnabled") } }

    // Widgets
    /// Empty = use the Mac's location.
    var weatherCity: String { didSet { save(weatherCity, "weatherCity") } }
    var useFahrenheit: Bool { didSet { save(useFahrenheit, "useFahrenheit") } }
    var widgetCards: [WidgetCard] { didSet { save(widgetCards.map(\.rawValue), "widgetCards") } }
    var todaySide: TodaySide { didSet { save(todaySide.rawValue, "todaySide") } }

    // Focus timer
    var lastFocusMinutes: Int { didSet { save(lastFocusMinutes, "focusMinutes") } }

    init() {
        let d = UserDefaults.standard
        displayMode = DisplayMode(rawValue: d.string(forKey: "displayMode") ?? "") ?? .builtInOnly
        nonNotchStyle = NonNotchStyle(rawValue: d.string(forKey: "nonNotchStyle") ?? "") ?? .virtualPill
        openOnHover = d.object(forKey: "openOnHover") as? Bool ?? true
        hideInFullScreen = d.object(forKey: "hideInFullScreen") as? Bool ?? true
        hoverDelay = d.object(forKey: "hoverDelay") as? Double ?? 0.2   // dwell before opening (accidental-hover guard)
        var pages = (d.stringArray(forKey: "enabledPages")?.compactMap(PageID.init)) ?? PageID.allCases
        // Migration: Widgets page added after Today.
        if !d.bool(forKey: "migratedWidgetsPage") {
            if !pages.contains(.widgets) {
                pages.insert(.widgets, at: (pages.firstIndex(of: .today).map { $0 + 1 }) ?? pages.endIndex)
            }
            d.set(true, forKey: "migratedWidgetsPage")
        }
        // Migration: Clipboard became its own page.
        if !d.bool(forKey: "migratedClipboardPage") {
            if !pages.contains(.clipboard) {
                pages.insert(.clipboard, at: (pages.firstIndex(of: .shelf).map { $0 + 1 }) ?? pages.endIndex)
            }
            d.set(true, forKey: "migratedClipboardPage")
        }
        // Migration: Agents page (Goble Pro) added after Clipboard.
        if !d.bool(forKey: "migratedAgentsPage") {
            if !pages.contains(.agents) {
                pages.insert(.agents, at: (pages.firstIndex(of: .clipboard).map { $0 + 1 }) ?? pages.endIndex)
            }
            d.set(true, forKey: "migratedAgentsPage")
        }
        // Migration: Notifications page added after Today.
        if !d.bool(forKey: "migratedNotificationsPage") {
            if !pages.contains(.notifications) {
                pages.insert(.notifications, at: (pages.firstIndex(of: .today).map { $0 + 1 }) ?? pages.endIndex)
            }
            d.set(true, forKey: "migratedNotificationsPage")
        }
        enabledPages = pages
        lastPage = PageID(rawValue: d.string(forKey: "lastPage") ?? "") ?? .music
        glassEnabled = d.object(forKey: "glassEnabled") as? Bool ?? true
        deferGlassUntilSettled = d.object(forKey: "deferGlass") as? Bool ?? false
        hapticsEnabled = d.object(forKey: "haptics") as? Bool ?? true
        shakeEnabled = d.object(forKey: "shakeEnabled") as? Bool ?? true
        shakeSensitivity = d.object(forKey: "shakeSensitivity") as? Double ?? 0.5
        shakeExcludedBundleIDs = d.stringArray(forKey: "shakeExcluded") ?? []
        jpegQuality = d.object(forKey: "jpegQuality") as? Double ?? 0.78
        aggressiveQuality = d.object(forKey: "aggressiveQuality") as? Double ?? 0.55
        maxImageDimension = d.object(forKey: "maxImageDimension") as? Int ?? 4096
        compressionLevel = CompressionLevel(rawValue: d.string(forKey: "compressionLevel") ?? "") ?? .balanced
        clipboardEnabled = d.object(forKey: "clipboardEnabled") as? Bool ?? true
        clipboardLimit = d.object(forKey: "clipboardLimit") as? Int ?? 50
        menuBarHidingEnabled = d.object(forKey: "menuBarHiding") as? Bool ?? false
        petOnVirtualNotch = d.object(forKey: "petOnVirtualNotch") as? Bool ?? true
        petSpecies = PetSpecies(rawValue: d.string(forKey: "petSpecies") ?? "") ?? .blob
        petColorHex = d.string(forKey: "petColor") ?? "8DEDCC"
        petHat = PetHat(rawValue: d.string(forKey: "petHat") ?? "") ?? .noHat
        petSkin = PetSkin(rawValue: d.string(forKey: "petSkin") ?? "") ?? .plain
        glassTheme = GlassTheme(rawValue: d.string(forKey: "glassTheme") ?? "") ?? .smoke
        showLyrics = d.object(forKey: "showLyrics") as? Bool ?? true
        agentsEnabled = d.object(forKey: "agentsEnabled") as? Bool ?? false
        agentAutoOpen = d.object(forKey: "agentAutoOpen") as? Bool ?? true
        agentWaitSeconds = d.object(forKey: "agentWaitSeconds") as? Double ?? 45
        agentSounds = d.object(forKey: "agentSounds") as? Bool ?? true
        presets = Self.loadCodable(d, "presets") ?? CompressionPreset.builtIns
        watchFolders = Self.loadCodable(d, "watchFolders") ?? []
        syncEnabled = d.object(forKey: "syncEnabled") as? Bool ?? false
        notificationsEnabled = d.object(forKey: "notificationsEnabled") as? Bool ?? false
        notificationsExcluded = d.stringArray(forKey: "notificationsExcluded") ?? []
        notificationPeek = d.object(forKey: "notificationPeek") as? Bool ?? true
        lastFocusMinutes = d.object(forKey: "focusMinutes") as? Int ?? 25
        weatherCity = d.string(forKey: "weatherCity") ?? ""
        useFahrenheit = d.object(forKey: "useFahrenheit") as? Bool ?? (Locale.current.measurementSystem == .us)
        openPageMode = d.string(forKey: "openPageMode") ?? "last"
        showHints = d.object(forKey: "showHints") as? Bool ?? true
        seenHelp = d.stringArray(forKey: "seenHelp") ?? []
        motionLevel = MotionLevel(rawValue: d.string(forKey: "motionLevel") ?? "") ?? .full
        glassTint = d.object(forKey: "glassTint") as? Double ?? 0.42
        var ears = d.stringArray(forKey: "earSources")?.compactMap(EarSource.init(rawValue:)) ?? EarSource.allCases
        // Migration: Agent Island added a new ear source (on by default; it only shows with Pro).
        if !d.bool(forKey: "migratedAgentEar") {
            if !ears.contains(.agent) { ears.insert(.agent, at: ears.firstIndex(of: .music) ?? ears.endIndex) }
            d.set(true, forKey: "migratedAgentEar")
        }
        if !d.bool(forKey: "migratedNotificationEar") {
            if !ears.contains(.notification) { ears.insert(.notification, at: ears.firstIndex(of: .music) ?? ears.endIndex) }
            d.set(true, forKey: "migratedNotificationEar")
        }
        earSources = ears
        notchHotkey = Self.loadCodable(d, "notchHotkey") ?? .openNotch
        clipboardHotkey = Self.loadCodable(d, "clipboardHotkey") ?? .clipboard
        disabledShakeActions = d.stringArray(forKey: "disabledShakeActions") ?? []
        widgetCards = d.stringArray(forKey: "widgetCards")?.compactMap(WidgetCard.init(rawValue:)) ?? WidgetCard.allCases
        todaySide = TodaySide(rawValue: d.string(forKey: "todaySide") ?? "") ?? .reminders
    }

    /// Page the notch opens on: the last one, or a fixed page if chosen (and enabled).
    var openPage: PageID? {
        guard openPageMode != "last", let p = PageID(rawValue: openPageMode), enabledPages.contains(p) else { return nil }
        return p
    }

    /// Restore every setting to its default (keeps the shelf, clipboard and notes).
    func resetAll() {
        for key in ["displayMode", "nonNotchStyle", "openOnHover", "hideInFullScreen", "hoverDelay", "enabledPages", "openPageMode", "showHints",
                    "seenHelp", "glassEnabled", "deferGlass", "haptics", "motionLevel", "glassTint", "earSources",
                    "notchHotkey", "clipboardHotkey", "shakeEnabled", "shakeSensitivity", "shakeExcluded",
                    "disabledShakeActions", "compressionLevel", "jpegQuality", "aggressiveQuality", "maxImageDimension", "clipboardEnabled",
                    "clipboardLimit", "menuBarHiding", "petOnVirtualNotch", "petSpecies", "petColor", "weatherCity",
                    "useFahrenheit", "widgetCards", "todaySide", "petHat", "petSkin", "glassTheme", "showLyrics",
                    "agentAutoOpen", "agentWaitSeconds", "agentSounds"] where !DemoMode.isEnabled {
            defaults.removeObject(forKey: key)
        }
        let fresh = AppSettings()
        displayMode = fresh.displayMode; nonNotchStyle = fresh.nonNotchStyle; openOnHover = fresh.openOnHover
        hideInFullScreen = fresh.hideInFullScreen
        hoverDelay = fresh.hoverDelay; enabledPages = PageID.allCases; openPageMode = fresh.openPageMode
        showHints = fresh.showHints; seenHelp = []; glassEnabled = fresh.glassEnabled
        deferGlassUntilSettled = fresh.deferGlassUntilSettled; hapticsEnabled = fresh.hapticsEnabled
        motionLevel = fresh.motionLevel; glassTint = fresh.glassTint; earSources = fresh.earSources
        notchHotkey = fresh.notchHotkey; clipboardHotkey = fresh.clipboardHotkey; shakeEnabled = fresh.shakeEnabled
        shakeSensitivity = fresh.shakeSensitivity; shakeExcludedBundleIDs = []; disabledShakeActions = []
        jpegQuality = fresh.jpegQuality; aggressiveQuality = fresh.aggressiveQuality; maxImageDimension = fresh.maxImageDimension
        compressionLevel = fresh.compressionLevel
        clipboardEnabled = fresh.clipboardEnabled; clipboardLimit = fresh.clipboardLimit
        menuBarHidingEnabled = fresh.menuBarHidingEnabled; petOnVirtualNotch = fresh.petOnVirtualNotch
        petSpecies = fresh.petSpecies; petColorHex = fresh.petColorHex; weatherCity = ""; useFahrenheit = fresh.useFahrenheit
        widgetCards = WidgetCard.allCases; todaySide = .reminders
        petHat = .noHat; petSkin = .plain; glassTheme = .smoke; showLyrics = true
        agentAutoOpen = true; agentWaitSeconds = 45; agentSounds = true
    }

    /// Demo mode (Core/DemoMode.swift) changes settings in memory only: nothing is saved.
    private func save(_ value: Any, _ key: String) {
        guard !DemoMode.isEnabled else { return }
        defaults.set(value, forKey: key)
    }

    private func saveCodable<T: Encodable>(_ value: T, _ key: String) {
        guard !DemoMode.isEnabled else { return }
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func loadCodable<T: Decodable>(_ d: UserDefaults, _ key: String) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
