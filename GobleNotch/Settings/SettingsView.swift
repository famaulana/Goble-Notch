import AppKit
import ServiceManagement
import SwiftUI

/// Settings window: sidebar of sections; every option has a one-line explanation under it.
struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var section: Section = SettingsView.lastSection
    /// The window's view tree is released on close; reopening returns to the same section.
    @MainActor private static var lastSection: Section = .general

    enum Section: String, CaseIterable, Identifiable {
        case general, pro, pages, look, ears, widgets, notifications, shake, files, automations, agents, clipboard, shortcuts, menuBar, permissions
        var id: Self { self }
        var title: String {
            switch self {
            case .general: "General"
            case .pro: ProStore.everythingFree ? "Sync" : "Goble Pro"   // everything free: only Sync is left
            case .automations: "Automations"
            case .agents: "Agent Island"
            case .notifications: "Notifications"
            case .pages: "Pages"
            case .look: "Look & Motion"
            case .ears: "Live Activities"
            case .widgets: "Widgets"
            case .shake: "Shake-to-Act"
            case .files: "Compression"
            case .clipboard: "Clipboard"
            case .shortcuts: "Shortcuts"
            case .menuBar: "Menu Bar"
            case .permissions: "Permissions"
            }
        }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .pro: ProStore.everythingFree ? "arrow.triangle.2.circlepath.icloud" : "sparkles"
            case .automations: "wand.and.stars"
            case .agents: "terminal"
            case .notifications: "bell.badge"
            case .pages: "rectangle.split.3x1"
            case .look: "paintbrush"
            case .ears: "capsule.tophalf.filled"
            case .widgets: "square.grid.2x2"
            case .shake: "hand.draw"
            case .files: "arrow.down.right.and.arrow.up.left"
            case .clipboard: "doc.on.clipboard"
            case .shortcuts: "command"
            case .menuBar: "menubar.rectangle"
            case .permissions: "hand.raised"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { s in
                Label(s.title, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Group {
                switch section {
                case .general: GeneralPane()
                case .pro: ProPane()
                case .automations: AutomationsPane()
                case .agents: AgentsPane()
                case .notifications: NotificationsPane()
                case .pages: PagesPane()
                case .look: LookPane()
                case .ears: EarsPane()
                case .widgets: WidgetsPane()
                case .shake: ShakePane()
                case .files: FilesPane()
                case .clipboard: ClipboardPane()
                case .shortcuts: ShortcutsPane()
                case .menuBar: MenuBarPane()
                case .permissions: PermissionsPane()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(section.title)
        }
        .frame(minWidth: 720, minHeight: 520)
        .onAppear(perform: takeRequestedSection)
        .onChange(of: env.requestedSettingsSection) { _, _ in takeRequestedSection() }
        .onChange(of: section) { _, new in Self.lastSection = new }
    }

    /// "See Goble Pro" and similar buttons ask for a section before opening the window.
    private func takeRequestedSection() {
        guard let wanted = env.requestedSettingsSection else { return }
        section = wanted
        env.requestedSettingsSection = nil
    }
}

/// Grey explanation line under a control.
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct UpdatesRow: View {
    @Bindable var updates: UpdateChecker

    var body: some View {
        LabeledContent("Version") { Text(UpdateChecker.currentVersion).monospacedDigit() }
        if UpdateChecker.repository == nil {
            Text("Update checks are off in this build (no repository set).").font(.caption).foregroundStyle(.secondary)
        } else {
            Toggle("Check for updates automatically", isOn: $updates.automatic)
            HStack {
                if let r = updates.available {
                    Label("Goble Notch \(r.version) is available", systemImage: "arrow.down.circle.fill").foregroundStyle(.blue)
                    Spacer()
                    Button("Download") { NSWorkspace.shared.open(r.page) }.buttonStyle(.borderedProminent)
                } else {
                    Text(updates.lastChecked.map { "Up to date · checked \($0.formatted(.relative(presentation: .named)))" }
                         ?? "Not checked yet").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(updates.checking ? "Checking…" : "Check Now") {
                        Task { await updates.check(userInitiated: true) }
                    }.disabled(updates.checking)
                }
            }
            Text("Once a day, Goble Notch asks GitHub for the latest release. Nothing about you is sent.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Goble Notch's own CPU and memory, refreshed every 2 s only while Settings is open.
private struct EnergyReadout: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let energy = EnergyMonitor.shared
            let cpu = energy.cpuPercent()
            LabeledContent("Goble Notch right now") {
                Text(String(format: "%.1f %% CPU · %@", cpu,
                            ByteCountFormatter.string(fromByteCount: EnergyMonitor.memoryFootprint(), countStyle: .memory)))
                    .monospacedDigit()
                    .foregroundStyle(cpu < 1 ? Color.secondary : Color.orange)
            }
            if energy.lowPower {
                Label("Low Power Mode is on: animations are paused", systemImage: "leaf")
                    .font(.caption).foregroundStyle(.green)
            }
        }
    }
}

private struct GeneralPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmReset = false

    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    }
            }
            Section {
                Toggle("Open when the cursor touches the notch", isOn: $s.openOnHover)
                Hint("Off: open only with the shortcut (\(s.notchHotkey.display)) or the menu bar icon.")
                if s.openOnHover {
                    LabeledContent("Hover delay") {
                        Slider(value: $s.hoverDelay, in: 0...0.6) { Text("") } minimumValueLabel: { Text("Fast") } maximumValueLabel: { Text("Slow") }
                            .frame(width: 220)
                    }
                    Hint("How long the cursor rests on the notch before it opens. Longer = fewer accidental opens. Passing quickly over the notch never opens it; pushing against the top edge opens it right away.")
                }
                Picker("Open on", selection: $s.openPageMode) {
                    Text("The last page I used").tag("last")
                    Divider()
                    ForEach(s.enabledPages) { p in Label(p.title, systemImage: p.symbol).tag(p.rawValue) }
                }
                Hint("Which page shows first when the notch opens.")
            } header: { Text("Opening") }

            Section {
                Picker("Show the notch on", selection: $s.displayMode) {
                    Text("Built-in display").tag(DisplayMode.builtInOnly)
                    Text("Main display").tag(DisplayMode.mainDisplay)
                    Text("All displays").tag(DisplayMode.allDisplays)
                }
                .onChange(of: s.displayMode) { _, _ in env.onDisplaySettingsChanged?() }
                Picker("On screens without a notch", selection: $s.nonNotchStyle) {
                    Text("Draw a virtual notch").tag(NonNotchStyle.virtualPill)
                    Text("Nothing, use the shortcut").tag(NonNotchStyle.hotkeyOnly)
                }
                .onChange(of: s.nonNotchStyle) { _, _ in env.onDisplaySettingsChanged?() }
                Hint("External monitors and older MacBooks have no notch; Goble Notch can draw a glass pill there instead.")
                Toggle("Hide in full screen (movies, games, presentations)", isOn: $s.hideInFullScreen)
                    .onChange(of: s.hideInFullScreen) { _, _ in env.onDisplaySettingsChanged?() }
                Hint("Only on the display with the full-screen app. \(s.notchHotkey.display) still opens it.")
            } header: { Text("Displays") }

            Section {
                UpdatesRow(updates: env.updates)
            } header: { Text("Updates") }

            Section {
                EnergyReadout()
                Hint("Measured live, so you can check it yourself. Idle should stay near 0 %. In Low Power Mode, or while the screen is locked, pets, waveforms and the liquid motion stand still and background checks pause.")
            } header: { Text("Battery") }

            Section {
                Toggle("Trackpad haptics", isOn: $s.hapticsEnabled)
                Hint("A light tap when you drag over a drop zone or finish an action.")
            }

            Section {
                Button("Reset all settings…", role: .destructive) { confirmReset = true }
                Hint("Puts every option back to default. Your shelf, clipboard history and notes are kept.")
            }
        }
        .confirmationDialog("Reset all Goble Notch settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { env.settings.resetAll(); env.onHotkeysChanged?(); env.onDisplaySettingsChanged?() }
        }
    }
}

// MARK: - Pages

private struct PagesPane: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        @Bindable var s = env.settings
        Form {
            ForEach(PageGroup.allCases) { group in
                Section {
                    ForEach(group.tabs) { page in
                        HStack(spacing: 10) {
                            Image(systemName: page.symbol).frame(width: 20).foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(page.title)
                                Text(page.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { s.enabledPages.contains(page) },
                                set: { on in setEnabled(page, on) }))
                                .labelsHidden()
                                .disabled(s.enabledPages == [page])
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text(group.tabs.count > 1 ? "\(group.title) · tabs in one stop" : group.title)
                }
            }

            Section {
                Hint("Swipe left/right in the notch (or click the dots) to move between these stops. Stops with more than one page show small tabs at the top left. Switch off a page you don't use; a stop with nothing left disappears.")
            }

            Section {
                Toggle("Explain each page the first time I open it", isOn: $s.showHints)
                Button("Show all tips again") { s.seenHelp = [] }
                Hint("You can always press ? in the notch's top-right corner.")
            } header: { Text("Help") }
        }
    }

    private func setEnabled(_ page: PageID, _ on: Bool) {
        let s = env.settings
        if on {
            if !s.enabledPages.contains(page) { s.enabledPages.append(page) }
        } else if s.enabledPages.count > 1 {
            s.enabledPages.removeAll { $0 == page }
        }
    }
}

// MARK: - Look & Motion

private struct LookPane: View {
    @Environment(AppEnvironment.self) private var env

    static func motionHint(_ level: MotionLevel) -> String {
        switch level {
        case .off: "Plain spring open/close, no wobble or light ring."
        case .subtle: "A gentle droop and wobble when the notch opens."
        case .full: "Droplet wobble, a ring of refracted light from the camera, and a sheen along the rim."
        }
    }
    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                Toggle("Glass body", isOn: $s.glassEnabled)
                Hint("Off draws the open notch in solid black: the lightest on battery and GPU.")
                if s.glassEnabled {
                    LabeledContent("Glass darkness") {
                        Slider(value: $s.glassTint, in: 0.2...0.75) { Text("") } minimumValueLabel: { Text("Clear") } maximumValueLabel: { Text("Dark") }
                            .frame(width: 220)
                    }
                    Hint("How much of your wallpaper glows through the open notch.")
                    LabeledContent {
                        HStack(spacing: 8) {
                            ForEach(GlassTheme.allCases) { theme in
                                let locked = theme.isPro && !env.pro.has(.themes)
                                Button {
                                    if locked { env.openSettings(.pro) } else { s.glassTheme = theme }
                                } label: {
                                    Circle().fill(theme.swatch).frame(width: 20, height: 20)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: s.glassTheme == theme && !locked ? 2 : 0))
                                        .overlay { if locked { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.white) } }
                                }
                                .buttonStyle(.plain)
                                .help(theme.isPro && !ProStore.everythingFree ? "\(theme.title) (Pro)" : theme.title)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) { Text("Theme"); if !env.pro.has(.themes) { ProBadge() } }
                    }
                    Hint("A tint mixed into the glass. Smoke is the classic look.")
                    Toggle("Blur only after the open animation", isOn: $s.deferGlassUntilSettled)
                    Hint("Turn on if opening ever feels choppy on your Mac.")
                }
            } header: { Text("Glass") }

            Section {
                Picker("Liquid motion", selection: $s.motionLevel) {
                    ForEach(MotionLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Hint(Self.motionHint(s.motionLevel))
                Hint("Reduce Motion in System Settings always turns these off.")
            } header: { Text("Motion") }

            Section {
                PetPicker(settings: s)
                Toggle("Show the pet beside the virtual notch", isOn: $s.petOnVirtualNotch)
                Hint("On Macs with a notch the pet always lives just left of it. Hover it to play; click it to pet it.")
            } header: { Text("Pet") }
        }
    }
}

// MARK: - Live activities (ears)

private struct EarsPane: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                ForEach(EarSource.allCases) { src in
                    Toggle(src.title, isOn: Binding(
                        get: { s.earSources.contains(src) },
                        set: { on in
                            if on { s.earSources = EarSource.allCases.filter { s.earSources.contains($0) || $0 == src } }
                            else { s.earSources.removeAll { $0 == src } }
                        }))
                }
            } header: {
                Text("What can appear beside the closed notch")
            } footer: {
                Hint("When several are live, the one higher in this list wins (e.g. a compression shows over music). Turn one off and it never takes the ears; the pet stays.")
            }
        }
    }
}

// MARK: - Widgets

private struct WidgetsPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var order: [WidgetCard] = []

    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                List {
                    ForEach(order) { card in
                        HStack(spacing: 10) {
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                            Image(systemName: card.symbol).frame(width: 20).foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(card.title)
                                Text(card.blurb).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { s.widgetCards.contains(card) },
                                set: { on in
                                    if on { s.widgetCards = order.filter { s.widgetCards.contains($0) || $0 == card } }
                                    else { s.widgetCards.removeAll { $0 == card } }
                                }))
                                .labelsHidden()
                        }
                    }
                    .onMove { from, to in
                        order.move(fromOffsets: from, toOffset: to)
                        s.widgetCards = order.filter { s.widgetCards.contains($0) }
                    }
                }
                .frame(minHeight: 170)
            } header: { Text("Widgets page · drag to reorder") }

            Section {
                Picker("Right card on Today", selection: $s.todaySide) {
                    ForEach(TodaySide.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Hint("Today always shows your calendar on the left.")
            } header: { Text("Today page") }

            Section {
                TextField("City", text: $s.weatherCity, prompt: Text("Empty = use my location"))
                    .onSubmit { env.widgets.weather.refreshIfStale(force: true) }
                Toggle("Fahrenheit", isOn: $s.useFahrenheit)
                    .onChange(of: s.useFahrenheit) { _, _ in env.widgets.weather.refreshIfStale(force: true) }
                Hint("Weather comes from Open-Meteo (free, no account). Location is only used for weather.")
            } header: { Text("Weather") }
        }
        .onAppear {
            order = env.settings.widgetCards + WidgetCard.allCases.filter { !env.settings.widgetCards.contains($0) }
        }
    }
}

// MARK: - Shake-to-Act

private struct ShakePane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var newID = ""

    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                Toggle("Shake the cursor while dragging files to show actions", isOn: $s.shakeEnabled)
                Hint("Drag a file anywhere, wiggle left-right a few times, drop it on a bubble. ⌥ = stronger, ⇧ = keep original.")
                LabeledContent("Sensitivity") {
                    Slider(value: $s.shakeSensitivity, in: 0...1) { Text("") } minimumValueLabel: { Text("Firm") } maximumValueLabel: { Text("Light") }
                        .frame(width: 220)
                }
            }
            ForEach(FileKind.allCases, id: \.self) { kind in
                Section {
                    ForEach(FileActionCatalog.allActions(for: kind)) { action in
                        let key = "\(kind)/\(action.id)"
                        Toggle(isOn: Binding(
                            get: { !s.disabledShakeActions.contains(key) },
                            set: { on in
                                if on { s.disabledShakeActions.removeAll { $0 == key } }
                                else { s.disabledShakeActions.append(key) }
                            })) {
                            Label(action.title, systemImage: action.symbol)
                        }
                    }
                } header: { Text("Bubbles for \(kind.title)") } footer: {
                    Hint("Up to 6 bubbles show, in this order.")
                }
            }
            Section {
                ForEach(s.shakeExcludedBundleIDs, id: \.self) { id in
                    HStack { Text(id); Spacer(); Button("Remove") { s.shakeExcludedBundleIDs.removeAll { $0 == id } } }
                }
                HStack {
                    TextField("App bundle ID", text: $newID, prompt: Text("e.g. com.figma.Desktop"))
                    Button("Add") { if !newID.isEmpty { s.shakeExcludedBundleIDs.append(newID); newID = "" } }
                }
            } header: { Text("Never in these apps") } footer: {
                Hint("Useful in design tools or games where you drag a lot.")
            }
        }
    }
}

// MARK: - Compression

private struct FilesPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var tools = ToolStatus.current()

    struct ToolStatus {
        var pngquant: Bool, oxipng: Bool, mozjpeg: Bool
        static func current() -> ToolStatus {
            ToolStatus(pngquant: ExternalTools.pngquant != nil, oxipng: ExternalTools.oxipng != nil,
                       mozjpeg: ExternalTools.mozjpeg != nil)
        }
        var all: Bool { pngquant && oxipng && mozjpeg }
    }

    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                Picker("Images", selection: $s.compressionLevel) {
                    ForEach(CompressionLevel.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Hint(s.compressionLevel.blurb)
                Hint("Each image is checked against the original so it keeps looking the same: JPEG/HEIC get the lowest quality you can't tell apart, and PNG becomes a smart 256-colour palette (TinyPNG's trick). Originals are never changed; results are kept only if smaller. Hold ⌥ while dropping for Smallest.")
                Stepper("Largest image side: \(s.maxImageDimension) px", value: $s.maxImageDimension, in: 1024...8192, step: 512)
                Hint("Bigger photos are scaled down to this.")
            } header: { Text("Compression") }

            Section {
                tool("pngquant", "Better PNG palettes", tools.pngquant)
                tool("oxipng", "Squeezes PNG files losslessly", tools.oxipng)
                tool("mozjpeg", "~10 % smaller JPEGs at the same quality", tools.mozjpeg)
                if !tools.all {
                    HStack {
                        Text(ExternalTools.installCommand).font(.system(.caption, design: .monospaced))
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(ExternalTools.installCommand, forType: .string)
                        }
                        Button("Check again") { tools = ToolStatus.current() }
                    }
                }
            } header: { Text("Optional boosters (Homebrew)") } footer: {
                Hint("Goble Notch works without these. When installed, it uses them automatically for even smaller files.")
            }
        }
    }

    private func tool(_ name: String, _ what: String, _ installed: Bool) -> some View {
        LabeledContent {
            Text(installed ? "Installed" : "Not installed").foregroundStyle(installed ? .green : .secondary)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(what).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Clipboard

private struct ClipboardPane: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                Toggle("Keep clipboard history", isOn: $s.clipboardEnabled)
                    .onChange(of: s.clipboardEnabled) { _, on in env.clipboard.setEnabled(on) }
                Hint("Text, images and files you copy. Passwords from password managers are never saved.")
                Stepper("Remember the last \(s.clipboardLimit) items", value: $s.clipboardLimit, in: 10...200, step: 10)
                    .onChange(of: s.clipboardLimit) { _, v in env.clipboard.limit = v }
                Button("Clear history", role: .destructive) { env.clipboard.clear() }
            } header: { Text("History") } footer: {
                Hint("Open it anywhere with \(s.clipboardHotkey.display). Pasting needs Accessibility (Menu Bar section).")
            }
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                LabeledContent("Open / close the notch") {
                    HotkeyRecorder(hotkey: $s.notchHotkey) { env.onHotkeysChanged?() }
                }
                LabeledContent("Clipboard history") {
                    HotkeyRecorder(hotkey: $s.clipboardHotkey) { env.onHotkeysChanged?() }
                }
            } footer: {
                Hint("Click a shortcut, then press the new keys (include ⌘, ⌥ or ⌃). Esc cancels.")
            }
        }
    }
}

/// Click → press keys → saved. Needs at least one of ⌘ ⌥ ⌃.
struct HotkeyRecorder: View {
    @Binding var hotkey: Hotkey
    var onChange: () -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press keys…" : hotkey.display) { recording ? stop() : start() }
            .font(.system(.body, design: .rounded).weight(.semibold))
            .frame(minWidth: 110)
            .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }                      // Esc
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.intersection([.command, .option, .control]).isEmpty else { NSSound.beep(); return nil }
            let key = e.keyCode == 49 ? "Space" : (e.charactersIgnoringModifiers ?? "?").uppercased()
            hotkey = Hotkey(keyCode: UInt32(e.keyCode), modifiers: mods.rawValue, key: key)
            onChange()
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Menu bar

private struct MenuBarPane: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        @Bindable var s = env.settings
        Form {
            Section {
                MenuBarTutorial(mode: env.menuBar.mode, openSystemSettings: env.menuBar.openSystemMenuBarSettings)
            } header: {
                Text("Hiding icons on \(MenuBarHider.osName)")
            }
            if env.menuBar.mode == .separator {
                Toggle("Hide menu bar icons with ‹", isOn: $s.menuBarHidingEnabled)
                    .onChange(of: s.menuBarHidingEnabled) { _, _ in env.menuBar.configure(settings: env.settings) }
            }
            Section {
                LabeledContent("Accessibility") {
                    if env.menuBar.accessibilityTrusted { Text("Allowed").foregroundStyle(.green) }
                    else { Button("Allow…") { env.menuBar.requestAccessibility() } }
                }
                Hint("Needed for the hidden-icons bar, pasting from Clipboard, and cancelling Shake-to-Act with Esc.")
            } header: { Text("Permission") }
        }
    }
}

struct MenuBarTutorial: View {
    let mode: MenuBarHider.HidingMode
    let openSystemSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            switch mode {
            case .separator:
                step(1, "Turn on **Hide menu bar icons with ‹** below. A **‹** appears in the menu bar.")
                step(2, "Hold **⌘** and drag the icons you want to hide to the **left of ‹**.")
                step(3, "Click **‹** to hide them. Click **›** to bring them back.")
                step(4, "On a Mac with a notch, **⌥-click ‹** to open a glass bar with icons stuck behind the notch.")
            case .system:
                Text("Apple changed how the menu bar works on this version, so Goble Notch (and apps like Ice, Hidden Bar and Bartender) can't hide icons here. macOS can do it itself:")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                step(1, "Open **System Settings** and search for **Menu Bar**.")
                step(2, "Switch off the apps you don't want in the menu bar.")
                step(3, "Hold **⌘** and drag icons to reorder them, or drag one out of the menu bar to remove it.")
                step(4, "Icons that don't fit beside the notch go behind the **arrow** macOS shows next to the notch.")
                Button("Open System Settings", action: openSystemSettings)
            }
        }
        .padding(.vertical, Tokens.Spacing.xs)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
            Text("\(n)").font(.caption.weight(.bold)).monospacedDigit()
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
