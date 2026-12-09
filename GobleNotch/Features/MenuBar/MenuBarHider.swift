import AppKit
import ApplicationServices
import Observation
import SwiftUI

struct HiddenMenuItem: Identifiable, Equatable {
    let id: String
    let pid: pid_t
    let title: String
    let frame: CGRect
    let appIcon: NSImage?
    let element: AXUIElement

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.frame == b.frame }
}

/// Hides menu bar icons. Two layers, both in AppKit (no SwiftUI on the hot path):
///  1. Separator status item "‹": everything ⌘-dragged to its LEFT is pushed off-screen by
///     growing the separator to 10 000 pt when collapsed (Hidden Bar technique; no permissions).
///     macOS adds new status items at the far left, so on first use nothing is left of it:
///     clicking then shows a tip instead of silently doing nothing.
///     Click = hide/show · ⌥-click or right-click = hidden-icons glass bar.
///  2. Hidden-icons bar: lists extras that are off-screen or behind the notch via
///     Accessibility (AXExtrasMenuBar), shown in a smoked-glass bar under the notch's
///     right side. Clicking an entry expands, AXPresses the real item, then re-collapses.
@Observable
@MainActor
final class MenuBarHider: NotchFeature {
    private(set) var isCollapsed = false
    private(set) var accessibilityTrusted = AXIsProcessTrusted()
    private(set) var hiddenItems: [HiddenMenuItem] = []

    /// How icon hiding works on THIS Mac: Goble Notch's ‹ separator (macOS 14–26) or the
    /// system's own controls (macOS 27+, or if the separator turned out not to work here).
    enum HidingMode { case separator, system }
    private(set) var mode: HidingMode = (MenuBarHider.systemHandlesHiding
        || UserDefaults.standard.bool(forKey: "menuBar.separatorBroken")) ? .system : .separator

    /// "macOS 27 Golden Gate", "macOS 26 Tahoe"…
    static var osName: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let names = [14: "Sonoma", 15: "Sequoia", 26: "Tahoe", 27: "Golden Gate"]
        return "macOS \(v.majorVersion)" + (names[v.majorVersion].map { " " + $0 } ?? "")
    }

    @ObservationIgnored private var separator: NSStatusItem?
    @ObservationIgnored private let clickTarget = ActionTarget()
    @ObservationIgnored private var barPanel: FloatingGlassPanel?
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private var tip: NSPopover?

    var page: PageID? { nil }

    /// macOS 27 Golden Gate draws the whole menu bar as ONE window and adds its own overflow
    /// arrow + System Settings → Menu Bar toggles. The separator-length trick (and Ice /
    /// Hidden Bar / Bartender's approaches) no longer hides anything there, so on 27+ we
    /// don't install the separator and defer to the system controls.
    static var systemHandlesHiding: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    /// Opens System Settings at the Menu Bar pane (falls back to the Control Center pane).
    func openSystemMenuBarSettings() {
        // Since Tahoe the "Menu Bar" pane keeps the old Control Center pane ID.
        if let u = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    static let expandedLength: CGFloat = 12
    static let collapsedLength: CGFloat = 10_000

    /// Call after Goble Notch's own status item exists so the separator sits to its left.
    func attach(anchor: NSStatusItem) {
        guard mode == .separator else {
            Log.feature.info("Menu bar: \(Self.osName, privacy: .public) → system hiding, separator not installed")
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: Self.expandedLength)
        item.autosaveName = "GobleSeparator"
        item.button?.image = NSImage(systemSymbolName: "chevron.compact.left", accessibilityDescription: "Hidden icons")
        clickTarget.handler = { [weak self] in self?.separatorClicked() }
        item.button?.target = clickTarget
        item.button?.action = #selector(ActionTarget.fire)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "Click: hide/show icons left of ‹ · ⌥-click: hidden icons bar"
        separator = item
    }

    func configure(settings: AppSettings) {
        self.settings = settings
        separator?.isVisible = settings.menuBarHidingEnabled
    }

    private func separatorClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.option) == true {
            toggleBar()
            return
        }
        // Always act; the left-of-‹ count is only logged (it's unreliable across macOS versions).
        Log.feature.info("Menu bar: \(self.itemsLeftOfSeparator(), privacy: .public) item(s) left of ‹, collapsing=\(!self.isCollapsed, privacy: .public)")
        setCollapsed(!isCollapsed)
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        separator?.length = collapsed ? Self.collapsedLength : Self.expandedLength
        separator?.button?.image = NSImage(systemSymbolName: collapsed ? "chevron.compact.right" : "chevron.compact.left",
                                           accessibilityDescription: "Hidden icons")
        guard collapsed else { return }
        // Some macOS versions cap status-item width. If the separator didn't grow, say so.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            let w = self?.separator?.button?.window?.frame.width ?? 0
            Log.feature.info("Menu bar: separator width after collapse = \(w, privacy: .public)")
            guard let self, w < 500 else { return }
            // The separator trick doesn't work on this Mac: remember it and switch to the
            // system's own controls (Settings → Menu Bar shows the matching tutorial).
            self.setCollapsed(false)
            UserDefaults.standard.set(true, forKey: "menuBar.separatorBroken")
            self.showTip("Hiding with ‹ doesn't work on \(Self.osName).\nOpen Goble Notch Settings → Menu Bar to see how to do it with macOS's own controls.")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                self?.separator?.isVisible = false
                self?.mode = .system
            }
        }
    }

    /// Counts other apps' menu-bar icons to the left of ‹ using window bounds only
    /// (CGWindowList bounds/layer need no Screen Recording permission).
    private func itemsLeftOfSeparator() -> Int {
        guard let sep = separator?.button?.window?.frame else { return 0 }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        return windows.filter { w in
            guard (w[kCGWindowLayer as String] as? Int) == statusLayer,
                  (w[kCGWindowOwnerPID as String] as? Int32) != getpid(),
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return false }
            return b.maxX <= sep.minX + 1
        }.count
    }

    private func showTip(_ text: String) {
        guard let button = separator?.button else { return }
        tip?.close()
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(rootView:
            Text(text).font(.system(size: 12)).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 240).padding(Tokens.Spacing.m))
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        tip = pop
    }

    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityTrusted = AXIsProcessTrustedWithOptions(opts)
        watchForAccessibilityGrant()
    }

    @ObservationIgnored private var axWatch: Task<Void, Never>?

    /// macOS doesn't tell apps when you flip the Accessibility switch, which is why other
    /// apps need a relaunch ("stuck onboarding"). Check once a second for 3 minutes instead.
    private func watchForAccessibilityGrant() {
        guard !accessibilityTrusted, axWatch == nil else { return }
        axWatch = Task { [weak self] in
            for _ in 0..<180 {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    self.accessibilityTrusted = true
                    Log.feature.info("Accessibility granted, no relaunch needed")
                    break
                }
            }
            self?.axWatch = nil
        }
    }

    // MARK: Hidden-icons bar

    func toggleBar() {
        if let barPanel, barPanel.isVisible { barPanel.orderOut(nil); return }
        refreshHiddenItems()
        guard let screen = NSScreen.main else { return }
        let width = max(160, CGFloat(hiddenItems.count) * 40 + 24)
        let panel = barPanel ?? FloatingGlassPanel(size: CGSize(width: width, height: 48))
        panel.setContentSize(CGSize(width: width, height: 48))
        panel.host(HiddenItemsBar(hider: self))
        // Under the notch's right side.
        let x = screen.frame.midX + 20
        let y = screen.frame.maxY - (screen.frame.maxY - screen.visibleFrame.maxY) - 56
        panel.present(at: CGPoint(x: min(x, screen.frame.maxX - width - 8), y: y))
        barPanel = panel
    }

    func refreshHiddenItems() {
        // Demo mode: a believable row of app icons; Accessibility isn't queried.
        if DemoMode.isEnabled {
            accessibilityTrusted = true
            hiddenItems = DemoData.hiddenMenuItems()
            return
        }
        accessibilityTrusted = AXIsProcessTrusted()
        guard accessibilityTrusted, let screen = NSScreen.main else { hiddenItems = []; return }
        let notchRect = notchRect(on: screen)
        var result: [HiddenMenuItem] = []
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var bar: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &bar) == .success,
                  let barElement = bar else { continue }
            var children: CFTypeRef?
            AXUIElementCopyAttributeValue(barElement as! AXUIElement, kAXChildrenAttribute as CFString, &children)
            for (i, child) in ((children as? [AXUIElement]) ?? []).enumerated() {
                let frame = Self.frame(of: child)
                // AX uses top-left origin; convert to check visibility.
                let onScreen = frame.minX >= screen.frame.minX && frame.maxX <= screen.frame.maxX
                let behindNotch = notchRect.map { frame.intersects($0) } ?? false
                guard !onScreen || behindNotch else { continue }
                result.append(HiddenMenuItem(id: "\(app.processIdentifier)-\(i)", pid: app.processIdentifier,
                                           title: Self.title(of: child) ?? app.localizedName ?? "Item",
                                           frame: frame, appIcon: app.icon, element: child))
            }
        }
        hiddenItems = result
    }

    func activate(_ item: HiddenMenuItem) {
        guard !DemoMode.isEnabled else { barPanel?.orderOut(nil); return }
        let wasCollapsed = isCollapsed
        if wasCollapsed { setCollapsed(false) }
        barPanel?.orderOut(nil)
        Task {
            try? await Task.sleep(for: .milliseconds(120))   // let the item lay out on screen
            AXUIElementPerformAction(item.element, kAXPressAction as CFString)
            if wasCollapsed {
                try? await Task.sleep(for: .seconds(8))       // TODO: re-collapse on menu close (AXMenuClosed observer)
                setCollapsed(true)
            }
        }
    }

    private func notchRect(on screen: NSScreen) -> CGRect? {
        guard screen.safeAreaInsets.top > 0, let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea else { return nil }
        // Top-left-origin rect to match AX coordinates.
        return CGRect(x: screen.frame.minX + l.width, y: 0, width: screen.frame.width - l.width - r.width,
                      height: screen.safeAreaInsets.top)
    }

    private static func frame(of e: AXUIElement) -> CGRect {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        var pos = CGPoint.zero, size = CGSize.zero
        if AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &posRef) == .success, let v = posRef {
            AXValueGetValue(v as! AXValue, .cgPoint, &pos)
        }
        if AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &sizeRef) == .success, let v = sizeRef {
            AXValueGetValue(v as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: pos, size: size)
    }

    private static func title(of e: AXUIElement) -> String? {
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success, let s = v as? String, !s.isEmpty { return s }
        }
        return nil
    }
}

/// Smoked-glass bar of hidden icons. Uses the owning app's icon because reading the
/// real menu-bar glyph needs Screen Recording (see plan: optional upgrade).
struct HiddenItemsBar: View {
    let hider: MenuBarHider

    var body: some View {
        HStack(spacing: 4) {
            if !hider.accessibilityTrusted {
                Button("Allow Accessibility to list hidden icons") { hider.requestAccessibility() }
                    .buttonStyle(.plain).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
            } else if hider.hiddenItems.isEmpty {
                Text("No hidden icons").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
            } else {
                ForEach(hider.hiddenItems) { item in
                    Button { hider.activate(item) } label: {
                        Image(nsImage: item.appIcon ?? NSImage()).resizable().frame(width: 20, height: 20)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(item.title)
                    .accessibilityLabel(item.title)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .smokedGlass(in: RoundedRectangle(cornerRadius: Tokens.Radius.floatingPill, style: .continuous))
        .padding(4)
        .preferredColorScheme(.dark)
    }
}

/// Bridges an AppKit target/action to a Swift closure (MenuBarHider isn't an NSObject).
@MainActor
final class ActionTarget: NSObject {
    var handler: (@MainActor () -> Void)?
    @objc func fire() { handler?() }
}
