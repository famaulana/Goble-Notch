import AppKit
import Observation
import SwiftUI

enum NotchPresentation: Equatable {
    case closed
    case open
    /// A file is being dragged toward the notch: show Keep / Compress / Convert zones inside it.
    case dropTarget
}

/// Drop zones inside the notch during drag mode (left = Keep, center = Compress, right = Convert).
enum NotchDropZone: CaseIterable, Equatable {
    case keep, compress, convert
}

/// State for ONE notch (one per screen). Publishes only on real changes so SwiftUI
/// re-renders as little as possible; @Observable tracks per property.
@Observable
@MainActor
final class NotchViewModel {
    private(set) var geometry: NotchGeometry
    private(set) var presentation: NotchPresentation = .closed
    private(set) var page: PageID
    /// Glass blur is shown; false while the open spring runs when deferGlassUntilSettled is on.
    private(set) var glassVisible = true
    /// Which notch drop zone the cursor is over in drag mode.
    var hoveredDropZone: NotchDropZone?
    /// Opened by a shortcut (e.g. ⌥⌘V clipboard): stays open when the cursor is elsewhere,
    /// takes keyboard focus, and closes on paste / Esc / click outside.
    private(set) var pinned = false
    /// Cursor is over the CLOSED notch (drives the small "breathe out" before it opens).
    private(set) var hoveringClosed = false
    /// The "?" help card for the current page is showing.
    private(set) var showingHelp = false
    /// Files dropped on Convert, waiting for the user to pick a format.
    private(set) var pendingConvert: [URL]?
    /// > 0 while a popover/picker opened from inside the notch is on screen: hovering that
    /// popover (which lies outside the body) must not close the notch underneath it.
    @ObservationIgnored private var holds = 0

    let env: AppEnvironment

    @ObservationIgnored var onInteractivityChange: ((Bool) -> Void)?
    /// true → make the panel key (keyboard goes to the notch); false → give focus back.
    @ObservationIgnored var onKeyFocusChange: ((Bool) -> Void)?
    /// Called after every presentation change (the controller re-hides after a shortcut
    /// opened the notch over a full-screen app).
    @ObservationIgnored var onPresentationChange: ((NotchPresentation) -> Void)?
    /// An app is full screen on this display: hover and file drags never open the notch.
    /// Shortcuts (open()/toggle()) are not gated; the controller shows the panel first.
    @ObservationIgnored var suppressed = false
    @ObservationIgnored private var openTask: Task<Void, Never>?
    // Hover intent (no accidental opens): see hover(at:).
    @ObservationIgnored private var lastMove: (p: CGPoint, t: TimeInterval)?
    @ObservationIgnored private var requireExit = false
    /// Faster than this the cursor is passing through the notch, not aiming at it.
    private static let passThroughSpeed: CGFloat = 900      // pt/s
    @ObservationIgnored private var closeTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var interactive = false
    /// After a page change shrinks the body (e.g. Mirror 300 → 236), keep hit-testing the
    /// old, taller area until the cursor is back inside the new one, so the notch doesn't
    /// close under a cursor that never moved.
    @ObservationIgnored private var stickyHeight: CGFloat = 0
    @ObservationIgnored private var lastStep = Date.distantPast
    /// The page whose feature is currently "running" (camera, stats sampling…). Kept equal
    /// to "the page on screen while open" by `syncActivePage()`, the ONLY place that calls
    /// pageWillAppear/pageDidDisappear, so the two can never drift apart.
    @ObservationIgnored private var activePage: PageID?

    init(geometry: NotchGeometry, env: AppEnvironment) {
        self.geometry = geometry
        self.env = env
        self.petBrain = MenuBarPetBrain()
        self.page = env.settings.enabledPages.contains(env.settings.lastPage)
            ? env.settings.lastPage : (env.settings.enabledPages.first ?? .music)
    }

    var isOpen: Bool { presentation == .open }

    /// The pet lives on the menu bar just LEFT of the closed notch (outside the black shape),
    /// walking left ↔ right while something is live and napping (still frame) when idle.
    /// Always on notch Macs (decided 30 Nov 2026); optional on the virtual notch.
    var showsPet: Bool { geometry.hasNotch || env.settings.petOnVirtualNotch }

    /// The menu-bar pet's behaviour (one per notch/screen).
    let petBrain: MenuBarPetBrain

    /// Closed shape width: notch + ears only when a feature owns them.
    var closedWidth: CGFloat { closedWidth(for: env.currentEar) }

    /// `currentEar` walks every feature; callers that already have it pass it in.
    func closedWidth(for ear: EarState) -> CGFloat {
        let hasEars = ear.left != .none || ear.right != .none
        return geometry.closedSize.width + (hasEars ? 2 * Tokens.Closed.earWidth : 0)
    }

    /// Pet strip, in panel-local x (shared by the view and hit-testing).
    var petStripLocalX: CGFloat { petStripLocalX(closedWidth: closedWidth) }

    func petStripLocalX(closedWidth: CGFloat) -> CGFloat {
        geometry.panelFrame.width / 2 - closedWidth / 2 - Tokens.Closed.shoulder
            - Tokens.Pet.gapToNotch - Tokens.Pet.walkWidth
    }

    /// Hover zone of the CLOSED notch: exactly the visible shape (+4 pt), so it never
    /// overlaps the pet next to it.
    private var closedHitRect: CGRect { closedHitRect(closedWidth: closedWidth) }

    private func closedHitRect(closedWidth: CGFloat) -> CGRect {
        let g = geometry
        let w = closedWidth + 2 * (Tokens.Closed.shoulder + 4)
        let h = max(g.closedSize.height, g.menuBarHeight)
        return CGRect(x: g.screenFrame.midX - w / 2, y: g.screenFrame.maxY - h - 2, width: w, height: h + 2)
    }

    private func petStripRect(closedWidth: CGFloat) -> CGRect {
        let g = geometry
        let h = max(g.closedSize.height, g.menuBarHeight)
        return CGRect(x: g.panelFrame.minX + petStripLocalX(closedWidth: closedWidth), y: g.screenFrame.maxY - h,
                      width: Tokens.Pet.walkWidth, height: h)
    }

    func petTapped() {
        petBrain.pat()
        env.play.played()
    }
    /// Enabled pages. The Agents page only joins the swipe order with Pro, so the free
    /// app never shows a locked page while you swipe.
    var pages: [PageID] {
        let all = env.settings.enabledPages
        return env.pro.has(.agents) ? all : all.filter { $0 != .agents }
    }

    /// Swipe stops: groups with at least one enabled page, in a fixed order.
    var groups: [PageGroup] {
        let enabled = Set(pages)
        return PageGroup.allCases.filter { $0.tabs.contains(where: enabled.contains) }
    }

    var group: PageGroup { PageGroup.of(page) }

    /// Enabled tabs of a group (header tabs).
    func tabs(in group: PageGroup) -> [PageID] {
        let enabled = Set(pages)
        return group.tabs.filter(enabled.contains)
    }

    /// Last tab used in each group, so swiping back returns to it.
    @ObservationIgnored private var lastTab: [PageGroup: PageID] = [:]

    func select(group target: PageGroup) {
        let tabs = tabs(in: target)
        guard let first = tabs.first else { return }
        let remembered = lastTab[target].flatMap { tabs.contains($0) ? $0 : nil }
        select(remembered ?? first)
    }

    /// Height of the body for the current presentation.
    var bodyHeight: CGFloat {
        switch presentation {
        case .closed: geometry.closedSize.height
        case .open: page.height
        case .dropTarget: Tokens.Size.openHeight
        }
    }

    func updateGeometry(_ g: NotchGeometry) { if g != geometry { geometry = g } }

    // MARK: Pointer input (called by NotchWindowController)

    func pointer(_ event: PointerEvent) {
        switch event {
        case .moved(let p):
            hover(at: p)
        case .dragged(let p, let isFile):
            guard isFile, !suppressed else { return }
            if geometry.dragActivationRect.contains(p) {
                cancelClose()
                setPresentation(.dropTarget)
                hoveredDropZone = dropZone(at: p)
            } else if presentation == .dropTarget {
                scheduleClose()
            }
        case .released:
            if presentation == .dropTarget { scheduleClose() }
        case .down(let p):
            if pinned && !geometry.openHitRect(height: bodyHeight).contains(p) { close() }
        }
    }

    private func hover(at p: CGPoint) {
        // lastMove must be updated on every move (also before the early exit) so the speed of
        // the next event is measured from here; the speed math itself only runs when needed.
        let now = ProcessInfo.processInfo.systemUptime
        let previous = lastMove
        lastMove = (p, now)
        if suppressed {
            cancelOpen()
            if hoveringClosed { hoveringClosed = false }
            if petBrain.cursorX != nil { petBrain.cursorX = nil }
            setInteractive(false)
            return
        }
        var speed: CGFloat {
            previous.map { last in
                let dt = max(now - last.t, 0.001)
                return hypot(p.x - last.p.x, p.y - last.p.y) / CGFloat(dt)
            } ?? 0
        }

        // Cheap exit for the 99 % of mouse moves nowhere near the top of this screen.
        if presentation == .closed, !hoveringClosed, petBrain.cursorX == nil, openTask == nil, !interactive,
           p.y < geometry.screenFrame.maxY - 60 || !geometry.screenFrame.insetBy(dx: 0, dy: -2).contains(p) {
            requireExit = false
            return
        }

        // Closed-shape width (walks all features via currentEar): once per event, closed only.
        let cw = presentation == .closed ? closedWidth : 0
        let inside: Bool
        switch presentation {
        case .closed:
            // Slightly larger once hovered, so a resting hand's wobble doesn't flicker it.
            let hit = closedHitRect(closedWidth: cw)
            inside = (hoveringClosed ? hit.insetBy(dx: -6, dy: -4) : hit).contains(p)
        case .open, .dropTarget:
            if geometry.openHitRect(height: bodyHeight).contains(p) {
                stickyHeight = 0
                inside = true
            } else {
                inside = geometry.openHitRect(height: max(bodyHeight, stickyHeight)).contains(p)
            }
        }
        // The pet next to the closed notch follows the cursor; clicks land only on the sprite.
        var overPetSprite = false
        if presentation == .closed && showsPet, case let strip = petStripRect(closedWidth: cw), strip.contains(p) {
            let local = p.x - strip.minX
            petBrain.cursorX = local
            overPetSprite = petBrain.hitsSprite(localX: local)
        } else if petBrain.cursorX != nil {
            petBrain.cursorX = nil
        }

        // Transparent panel margins stay click-through: accept mouse only over the shape
        // (or right on the pet, so it can be clicked).
        setInteractive((presentation != .closed && inside) || overPetSprite)
        let hc = presentation == .closed && inside
        if hc != hoveringClosed { withNotchAnimation(.notchQuick) { hoveringClosed = hc } }
        if pinned || holds > 0 { return }   // shortcut-opened or a popover is up: hover never closes it

        if inside {
            cancelClose()
            if presentation == .closed && env.settings.openOnHover {
                if requireExit {
                    // Just closed with the cursor still here: leave first, then it can open again.
                } else if p.y >= geometry.screenFrame.maxY - 1 {
                    cancelOpen(); open()          // pushed against the top edge = clear intent, open now
                } else if speed > Self.passThroughSpeed {
                    cancelOpen()                  // flying past: restart the dwell once it slows down
                } else {
                    scheduleOpen()                // rested here for `hoverDelay` → open
                }
            }
        } else {
            requireExit = false
            cancelOpen()
            if presentation != .closed { scheduleClose() }
        }
    }

    private func dropZone(at p: CGPoint) -> NotchDropZone? {
        let rect = geometry.openHitRect(height: Tokens.Size.openHeight)
        guard rect.contains(p) else { return nil }
        let third = rect.width / 3
        switch p.x - rect.minX {
        case ..<third: return .keep
        case ..<(2 * third): return .compress
        default: return .convert
        }
    }

    // MARK: Open / close

    func toggle() { presentation == .closed ? open() : close() }

    func open() {
        cancelOpen()
        setPresentation(.open)
    }

    /// Call with true when a popover opens from inside the notch, false when it closes.
    func hold(_ on: Bool) {
        holds = max(0, holds + (on ? 1 : -1))
        if holds > 0 { cancelClose() }
    }

    // MARK: Convert to…

    func askConvert(_ urls: [URL]) {
        pendingConvert = urls
        pinned = true                       // stays open while choosing; Esc / click outside cancels
        setPresentation(.open)
        showingHelp = false
    }

    func chooseConvert(_ format: ConvertFormat) {
        guard let urls = pendingConvert else { return }
        env.actions.run(.convert(format), on: urls, options: .init())
        close()
    }

    func close() {
        pendingConvert = nil
        holds = 0
        cancelOpen()
        // Closed by Esc/click/shortcut while the cursor sits on the notch: don't bounce back open.
        requireExit = closedHitRect.insetBy(dx: -6, dy: -4).contains(NSEvent.mouseLocation)
        if pinned {
            pinned = false
            onKeyFocusChange?(false)
        }
        setPresentation(.closed)
    }

    /// Shortcut entry point: open straight onto a page, pinned, with keyboard focus.
    /// `takeFocus: false` (agent asking for permission) opens it without stealing the keyboard.
    func openPinned(on newPage: PageID, takeFocus: Bool = true) {
        if takeFocus && presentation == .open && page == newPage && pinned { close(); return }   // same shortcut again toggles
        cancelClose()
        select(newPage)
        pinned = true
        open()
        if takeFocus { onKeyFocusChange?(true) }
    }

    private func scheduleOpen() {
        guard openTask == nil else { return }
        let delay = env.settings.hoverDelay
        openTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.openTask = nil
            self.open()
        }
    }

    /// Cancel AND clear: a cancelled-but-kept task would block every later hover.
    private func cancelOpen() {
        openTask?.cancel()
        openTask = nil
    }

    private func scheduleClose() {
        guard closeTask == nil else { return }
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: Motion.closeGrace)
            guard !Task.isCancelled, let self else { return }
            self.closeTask = nil
            self.close()
        }
    }

    private func cancelClose() {
        closeTask?.cancel()
        closeTask = nil
    }

    private func setPresentation(_ new: NotchPresentation) {
        guard new != presentation else { return }
        let old = presentation
        // Deferred-glass fallback: black while the spring runs, blur after it settles.
        if env.settings.deferGlassUntilSettled, new == .open {
            glassVisible = false
            settleTask?.cancel()
            settleTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                self?.glassVisible = true
            }
        }
        // Fixed start page (Settings → General → Open on), unless a shortcut picked one.
        if old == .closed && new == .open && !pinned, let start = env.settings.openPage, start != page {
            page = start
        }
        withNotchAnimation(.notch) { presentation = new }
        if new == .closed { showingHelp = false }
        if new == .open { maybeShowFirstVisitHelp() }
        if new == .closed { hoveredDropZone = nil; stickyHeight = 0 }
        setInteractive(new != .closed)

        Log.notch.info("Presentation \(String(describing: old), privacy: .public) → \(String(describing: new), privacy: .public)")
        syncActivePage()
        env.notchDidChange(open: new != .closed)
        onPresentationChange?(new)
    }

    private func setInteractive(_ value: Bool) {
        guard value != interactive else { return }
        interactive = value
        onInteractivityChange?(value)
    }

    // MARK: Pages

    func select(_ newPage: PageID) {
        guard newPage != page else { return }
        if isOpen { stickyHeight = max(stickyHeight, page.height) }
        Log.notch.info("Page \(self.page.rawValue, privacy: .public) → \(newPage.rawValue, privacy: .public)")
        withNotchAnimation(.page) { page = newPage }
        lastTab[PageGroup.of(newPage)] = newPage
        env.settings.lastPage = newPage
        showingHelp = false
        syncActivePage()
        maybeShowFirstVisitHelp()
    }

    // MARK: Help

    func toggleHelp() {
        withNotchAnimation(.bud) { showingHelp.toggle() }
        markHelpSeen()
    }

    func dismissHelp() {
        guard showingHelp else { return }
        withNotchAnimation(.notchQuick) { showingHelp = false }
    }

    /// First time a page is shown, explain it once (Settings → Pages → "Show tips").
    private func maybeShowFirstVisitHelp() {
        guard env.settings.showHints, presentation == .open,
              !env.settings.seenHelp.contains(page.rawValue) else { return }
        markHelpSeen()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))      // after the open spring
            guard let self, self.presentation == .open else { return }
            withNotchAnimation(.bud) { self.showingHelp = true }
        }
    }

    private func markHelpSeen() {
        if !env.settings.seenHelp.contains(page.rawValue) { env.settings.seenHelp.append(page.rawValue) }
    }

    /// Single source of truth for page lifecycle: running page == visible page (or none).
    private func syncActivePage() {
        let want: PageID? = presentation == .open ? page : nil
        guard want != activePage else { return }
        if let old = activePage { env.feature(for: old)?.pageDidDisappear() }
        activePage = want
        if let new = want { env.feature(for: new)?.pageWillAppear() }
        Log.notch.info("Active page → \(want?.rawValue ?? "none", privacy: .public)")
    }

    func step(_ delta: Int) {
        // One page per gesture: trackpad swipe + drag can both fire for the same motion.
        guard Date.now.timeIntervalSince(lastStep) > 0.35 else { return }
        lastStep = .now
        let stops = groups
        guard let i = stops.firstIndex(of: group), !stops.isEmpty else { return }
        select(group: stops[(i + delta + stops.count) % stops.count])
    }
}
