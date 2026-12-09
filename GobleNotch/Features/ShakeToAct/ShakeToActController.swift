import AppKit
import Observation
import SwiftUI

@Observable
@MainActor
final class ShakeZonesModel {
    var actions: [FileAction] = []
    var hovered: Int?
    var visible = false
    var fileCount = 0
}

/// Signature interaction: shake the cursor while dragging files anywhere → lens bubbles
/// pop up next to the cursor; drop on one to run it.
/// Uses the shared PointerMonitor (no second monitor), a pure ShakeDetector, and one
/// non-activating panel that registers as a drag destination.
@MainActor
final class ShakeToActController {
    weak var env: AppEnvironment?
    private var detector = ShakeDetector(config: .from(sensitivity: 0.5))
    private let model = ShakeZonesModel()
    private var panel: FloatingGlassPanel?
    private var bubbleCenters: [CGPoint] = []   // screen coords
    private var escMonitor: Any?

    static let spacing: CGFloat = 16
    static let hintHeight: CGFloat = 44

    func start() {
        env?.pointer.subscribe { [weak self] event in self?.handle(event) }
    }

    private func handle(_ event: PointerEvent) {
        if case .moved = event { return }        // plain moves (the vast majority) are never used here
        guard let env, env.settings.shakeEnabled else { return }
        switch event {
        case .down:
            detector = ShakeDetector(config: .from(sensitivity: env.settings.shakeSensitivity))
        case .dragged(let p, let isFile):
            guard isFile else { return }
            if model.visible {
                updateHover(p)
            } else if detector.feed(x: p.x, time: ProcessInfo.processInfo.systemUptime), !isExcludedApp() {
                show(at: p)
            }
        case .released:
            // Drop lands in the panel's drop target first; if it missed every bubble, just hide.
            if model.visible { DispatchQueue.main.async { [weak self] in self?.hide() } }
            detector.reset()
        case .moved:
            break
        }
    }

    private func isExcludedApp() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return env?.settings.shakeExcludedBundleIDs.contains(id) ?? false
    }

    // MARK: Panel

    private func show(at cursor: CGPoint) {
        guard let env else { return }
        let urls = env.pointer.currentDragURLs()
        guard !urls.isEmpty else { return }
        let actions = FileActionCatalog.actions(for: urls, disabled: Set(env.settings.disabledShakeActions),
                                                presets: env.pro.has(.automations) ? env.settings.presets : [])
        guard !actions.isEmpty else { return }
        model.actions = actions
        model.fileCount = urls.count
        model.hovered = nil

        let n = CGFloat(actions.count)
        let d = Tokens.Size.lensBubble
        let size = CGSize(width: n * d + (n - 1) * Self.spacing + 60,
                          height: d + Self.hintHeight + 40 + ShakeZonesView.arcLift)
        let panel = self.panel ?? makePanel()
        panel.setContentSize(size)

        // Place above the cursor, clamped to the screen.
        let screen = NSScreen.screens.first { $0.frame.contains(cursor) }?.visibleFrame ?? .zero
        var origin = CGPoint(x: cursor.x - size.width / 2, y: cursor.y + 36)
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        if origin.y + size.height > screen.maxY { origin.y = cursor.y - size.height - 36 }
        panel.present(at: origin)

        // Bubble centers in screen coords (mirror the layout in ShakeZonesView).
        let startX = origin.x + 30 + d / 2
        bubbleCenters = (0..<actions.count).map { i in
            let lift = ShakeZonesView.lift(index: i, count: actions.count)
            return CGPoint(x: startX + CGFloat(i) * (d + Self.spacing),
                           y: origin.y + size.height - 20 - ShakeZonesView.arcLift - d / 2 + lift)
        }

        withNotchAnimation(.zonePop) { model.visible = true }
        installEsc()
    }

    private func updateHover(_ p: CGPoint) {
        let r = Tokens.Size.lensBubble / 2 + 6
        let hit = bubbleCenters.firstIndex { hypot($0.x - p.x, $0.y - p.y) <= r }
        if hit != model.hovered {
            model.hovered = hit
            if hit != nil { Haptics.zoneEntered(enabled: env?.settings.hapticsEnabled ?? true) }
        }
    }

    private func hide() {
        guard model.visible else { return }
        withNotchAnimation(.notchQuick) { model.visible = false }
        removeEsc()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !self.model.visible else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func drop(urls: [URL], modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let i = model.hovered, model.actions.indices.contains(i) else { return false }
        env?.actions.run(model.actions[i], on: urls, options: ActionOptions(modifiers: modifiers))
        hide()
        return true
    }

    private func makePanel() -> FloatingGlassPanel {
        let panel = FloatingGlassPanel(size: CGSize(width: 600, height: 200))
        let target = NotchDropTargetView(frame: CGRect(origin: .zero, size: panel.frame.size))
        target.autoresizingMask = [.width, .height]
        target.onDrop = { [weak self] urls, mods in self?.drop(urls: urls, modifiers: mods) ?? false }
        let host = NotchHostingView(rootView: ShakeZonesView(model: model))
        host.frame = target.bounds
        host.autoresizingMask = [.width, .height]
        target.addSubview(host)
        panel.contentView = target
        self.panel = panel
        return panel
    }

    /// Esc needs a global key monitor, which needs Accessibility. Without it, dropping
    /// anywhere outside the bubbles cancels.
    private func installEsc() {
        guard escMonitor == nil, AXIsProcessTrusted() else { return }
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == 53 { MainActor.assumeIsolated { self?.hide() } }
        }
    }

    private func removeEsc() {
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }
}

struct ShakeZonesView: View {
    let model: ShakeZonesModel
    static let arcLift: CGFloat = 18

    /// Gentle arc: middle bubbles sit higher.
    static func lift(index: Int, count: Int) -> CGFloat {
        guard count > 1 else { return 0 }
        let t = CGFloat(index) / CGFloat(count - 1) * 2 - 1   // -1 … 1
        return arcLift * (1 - t * t)
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: ShakeToActController.spacing) {
                ForEach(Array(model.actions.enumerated()), id: \.offset) { i, action in
                    DropZoneBubble(symbol: action.symbol, title: action.title, hovered: model.hovered == i)
                        .offset(y: -Self.lift(index: i, count: model.actions.count))
                        .scaleEffect(model.visible ? 1 : 0.3)
                        .opacity(model.visible ? 1 : 0)
                        .animation(.zonePop.delay(Double(i) * Motion.bubbleStagger), value: model.visible)
                }
            }
            .padding(.top, Self.arcLift + 20)
            ModifierHints()
                .padding(.horizontal, 14).frame(height: 28)
                .smokedGlass(in: Capsule())
                .opacity(model.visible ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }
}
