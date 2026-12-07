import AppKit
import SwiftUI

/// Plain NSApplication entry point (no SwiftUI App scene → smaller, faster launch).
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let env = AppEnvironment()
    private lazy var screens = ScreenManager(env: env)
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    /// Where the Settings window was when closed, so a rebuilt window reopens in place.
    private var settingsFrame: NSRect?
    private var hotkey: GlobalHotkey?
    private var clipboardHotkey: GlobalHotkey?
    private lazy var finderServices = FinderServices(env: env, screens: screens)

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        env.start()          // pointer monitor now; feature start-up deferred one main-queue turn
        screens.start()
        env.onDisplaySettingsChanged = { [weak self] in self?.screens.rebuild() }
        installStatusItem()
        finderServices.register()
        registerHotkeys()
        env.onHotkeysChanged = { [weak self] in self?.registerHotkeys() }
        env.onOpenSettings = { [weak self] in self?.openSettings() }
        env.onAgentNeedsYou = { [weak self] in self?.screens.showAgents() }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = TrayIcon.image()
        item.button?.toolTip = "Goble Notch"
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Notch", action: #selector(toggleNotch), keyEquivalent: "")
        menu.addItem(withTitle: "Show Hidden Icons", action: #selector(showHiddenIcons), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Goble Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in menu.items { i.target = i.action == #selector(NSApplication.terminate(_:)) ? nil : self }
        item.menu = menu
        statusItem = item
        env.menuBar.attach(anchor: item)
        env.menuBar.configure(settings: env.settings)
    }

    /// (Re)register the global shortcuts from Settings → Shortcuts.
    private func registerHotkeys() {
        hotkey?.unregister()
        clipboardHotkey?.unregister()
        let s = env.settings
        hotkey = GlobalHotkey(keyCode: s.notchHotkey.keyCode, modifiers: s.notchHotkey.flags) { [weak self] in
            self?.screens.toggleUnderCursor()
        }
        clipboardHotkey = GlobalHotkey(keyCode: s.clipboardHotkey.keyCode, modifiers: s.clipboardHotkey.flags) { [weak self] in
            self?.screens.showClipboard()
        }
    }

    @objc private func toggleNotch() { screens.toggleUnderCursor() }
    @objc private func showHiddenIcons() { env.menuBar.toggleBar() }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 560),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
            w.title = "Goble Notch Settings"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().environment(env))
            w.delegate = self
            if let settingsFrame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(settingsFrame) }) {
                w.setFrame(settingsFrame, display: false)
            } else { w.center() }
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Settings is rarely open: drop its whole view tree on close; openSettings rebuilds it.
    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === settingsWindow else { return }
        settingsFrame = w.frame
        settingsWindow = nil
        // Tear the hosting view down after the close finishes (not inside AppKit's callout).
        DispatchQueue.main.async { w.contentView = nil; w.delegate = nil }
    }
}
