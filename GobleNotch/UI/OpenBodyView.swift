import AppKit
import SwiftUI

/// Open state: header row, one page at a time (horizontal slide), page dots, side chevrons.
/// Only the visible page's view exists; others are not built.
struct OpenBodyView: View {
    let model: NotchViewModel
    let morph: Namespace.ID
    @Environment(AppEnvironment.self) private var env
    @State private var direction: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            HeaderRow(page: model.page, tabs: model.tabs(in: model.group)) { switchTab(to: $0) }
                .frame(height: Tokens.Size.headerHeight)
                .padding(.top, headerTop)

            ZStack {
                pageView(model.page)
                    .id(model.page)
                    .transition(.asymmetric(
                        insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: direction > 0 ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, Tokens.Open.contentTop)
            .padding(.bottom, Tokens.Open.contentBottom)
            .padding(.horizontal, Tokens.Open.sideInset)
            .clipped()
            // Chevrons live in the side insets, centred on the content (not on the whole body).
            .overlay(alignment: .leading) {
                SideChevron(side: .left) { step(-1) }.frame(width: Tokens.Open.sideInset)
            }
            .overlay(alignment: .trailing) {
                SideChevron(side: .right) { step(1) }.frame(width: Tokens.Open.sideInset)
            }

            PageDots(groups: model.groups, current: model.group) { go(to: $0) }
                .frame(height: Tokens.Size.pageDotsHeight)
                .padding(.bottom, Tokens.Open.dotsBottom)
        }
        .overlay {
            if let urls = model.pendingConvert {
                ConvertChooser(urls: urls, choose: { model.chooseConvert($0) }, cancel: { model.close() })
                    .padding(.top, headerTop)
                    .transition(.bud)
            }
        }
        .overlay {
            if model.showingHelp {
                HelpCard(page: model.page) { model.dismissHelp() }
                    .padding(.top, headerTop)
                    .transition(.bud)
            }
        }
        .background(SwipeCatcher { step($0) })
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if abs(v.translation.width) > 60 { step(v.translation.width < 0 ? 1 : -1) }
        })
    }

    /// Header sits right under the camera housing (or 8 pt from the top on the virtual notch).
    private var headerTop: CGFloat {
        model.geometry.hasNotch ? model.geometry.closedSize.height + Tokens.Open.headerGapBelowNotch
                                : Tokens.Open.headerTopNoNotch
    }

    private func step(_ delta: Int) {
        direction = CGFloat(delta)
        model.step(delta)
    }

    private func go(to target: PageGroup) {
        let groups = model.groups
        direction = (groups.firstIndex(of: target) ?? 0) >= (groups.firstIndex(of: model.group) ?? 0) ? 1 : -1
        model.select(group: target)
    }

    /// Tabs inside a group slide the same way as swipes (left tab → from the left).
    private func switchTab(to page: PageID) {
        let tabs = model.group.tabs
        direction = (tabs.firstIndex(of: page) ?? 0) >= (tabs.firstIndex(of: model.page) ?? 0) ? 1 : -1
        model.select(page)
    }

    @ViewBuilder
    private func pageView(_ page: PageID) -> some View {
        switch page {
        case .music: MusicPage(service: env.music, morph: morph)
        case .today: TodayPage(calendar: env.calendar, shelf: env.shelf)
        case .widgets: WidgetsPage(hub: env.widgets)
        case .shelf: ShelfPage(shelf: env.shelf)
        case .clipboard: ClipboardPage(history: env.clipboard, model: model)
        case .agents: AgentsPage(hub: env.agents)
        case .notifications: NotificationsPage(mirror: env.notifications)
        case .mirror: MirrorPage(service: env.mirror)
        case .apps: AppsPage(store: env.apps)
        case .play: PlayPage(engine: env.play)
        }
    }
}

/// Header on every page: left = page name, center = smart status (job / focus timer /
/// next meeting) + date + bold time, right = live indicator. Ticks only while open.
struct HeaderRow: View {
    let page: PageID
    var tabs: [PageID] = []
    var selectTab: (PageID) -> Void = { _ in }
    @Environment(AppEnvironment.self) private var env

    /// Layout: date + time are pinned to the exact centre of the body (= under the camera),
    /// whatever their width. The smart-status chip hangs off their LEFT edge and the page
    /// name / live indicator sit at the sides, so nothing can push the clock around.
    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                if tabs.count > 1 {
                    GroupTabs(tabs: tabs, current: page, select: selectTab)
                } else {
                    Text(page.title).font(Tokens.Typography.pageTitle).foregroundStyle(Tokens.Color.text)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: Tokens.Spacing.s) {
                    LiveIndicator()
                    HelpButton()
                }
            }

            TimelineView(.everyMinute) { ctx in
                HStack(spacing: Tokens.Spacing.s) {
                    Text(HeaderClock.date(ctx.date))
                        .font(Tokens.Typography.headerDate).foregroundStyle(Tokens.Color.textSecondary)
                    Text(HeaderClock.time(ctx.date))
                        .font(Tokens.Typography.headerTime).foregroundStyle(Tokens.Color.text)
                }
                .fixedSize()
            }
            .overlay(alignment: .leading) {
                SmartStatus()
                    .fixedSize()
                    // Its trailing edge sits 8 pt left of the date's leading edge.
                    .alignmentGuide(.leading) { $0[.trailing] + Tokens.Spacing.s }
            }
        }
        .padding(.horizontal, Tokens.Open.sideInset)
    }
}

/// What's live right now, in one glyph: music waveform, camera dot, or compression %.
struct LiveIndicator: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        if env.mirror.isRunning {
            Circle().fill(Tokens.Color.accentGreen).frame(width: 7, height: 7)
                .accessibilityLabel("Camera on")
        } else if env.music.nowPlaying?.isPlaying == true {
            WaveformGlyph(playing: true)
        }
    }
}

/// Two-finger horizontal trackpad swipe → page step. Local scroll monitor exists only
/// while the open body is on screen.
struct SwipeCatcher: NSViewRepresentable {
    let onStep: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        context.coordinator.install(onStep)
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.remove() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        private var monitor: Any?
        private var accumulated: CGFloat = 0
        private var firedThisGesture = false

        func install(_ onStep: @escaping (Int) -> Void) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, event.window is NotchPanel else { return }
                    if event.phase == .began { self.accumulated = 0; self.firedThisGesture = false }
                    guard event.momentumPhase == [], !self.firedThisGesture,
                          abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
                    self.accumulated += event.scrollingDeltaX
                    if abs(self.accumulated) > 50 {
                        onStep(self.accumulated < 0 ? 1 : -1)   // one page per gesture
                        self.firedThisGesture = true
                    }
                }
                return event
            }
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// Header clock: "Mon 30 Nov" + "21:20". Fixed patterns so regional settings can't turn it
/// into "Mon, 30 Nov 2026 21.20"; still follows the user's 12/24-hour choice.
enum HeaderClock {
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEdMMM")   // localized names, no year
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        let uses24h = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("H") ?? true
        f.dateFormat = uses24h ? "HH:mm" : "h:mm a"
        return f
    }()

    static func date(_ d: Date) -> String { dateFormatter.string(from: d).replacingOccurrences(of: ",", with: "") }
    static func time(_ d: Date) -> String { timeFormatter.string(from: d) }
}

/// "?" in the header: explains the current page.
struct HelpButton: View {
    @Environment(NotchViewModel.self) private var notch
    var body: some View {
        GlyphButton(systemName: notch.showingHelp ? "xmark.circle.fill" : "questionmark.circle",
                    size: 22, glyphSize: 12, label: notch.showingHelp ? "Close help" : "What is this page?") {
            notch.toggleHelp()
        }
    }
}

/// Help card for a page: what it's for + how to use it. Click anywhere to dismiss.
struct HelpCard: View {
    let page: PageID
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                HStack(spacing: Tokens.Spacing.s) {
                    Image(systemName: page.symbol).font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Tokens.Color.accentBlue)
                    Text(page.title).font(Tokens.Typography.title).foregroundStyle(Tokens.Color.text)
                    Spacer()
                    Button("Got it", action: dismiss)
                        .buttonStyle(.plain).font(Tokens.Typography.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(Capsule().fill(Tokens.Color.accentBlue))
                }
                Text(page.summary).font(Tokens.Typography.body).foregroundStyle(Tokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(page.tips, id: \.self) { tip in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(Tokens.Color.accentBlue).frame(width: 4, height: 4).offset(y: -2)
                            Text(tip).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(Tokens.Spacing.m)
            .frame(width: 440)
            .smokedGlass(in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.openBottom, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(page.title) help")
    }
}

/// "Convert to…" picker shown after dropping files on the Convert zone.
struct ConvertChooser: View {
    let urls: [URL]
    let choose: (ConvertFormat) -> Void
    let cancel: () -> Void

    var body: some View {
        let targets = FileActionCatalog.convertTargets(for: urls)
        ZStack {
            Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Tokens.Color.accentBlue)
                    Text(urls.count == 1 ? "Convert \(urls[0].lastPathComponent) to…" : "Convert \(urls.count) files to…")
                        .font(Tokens.Typography.title).foregroundStyle(Tokens.Color.text).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Cancel", action: cancel).buttonStyle(.plain)
                        .font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                }
                HStack(spacing: Tokens.Spacing.s) {
                    ForEach(targets, id: \.self) { f in
                        Button { choose(f) } label: {
                            VStack(spacing: 6) {
                                Image(systemName: f.symbol).font(.system(size: 18, weight: .medium))
                                Text(f.title).font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(Tokens.Color.text)
                            .frame(width: 64, height: 58)
                            .glassCard()
                        }
                        .buttonStyle(PressScaleStyle())
                        .help(hint(f))
                    }
                }
                Text(footnote(targets)).font(.system(size: 10)).foregroundStyle(Tokens.Color.textTertiary)
            }
            .padding(Tokens.Spacing.m)
            .smokedGlass(in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        }
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.openBottom, style: .continuous))
        .onExitCommand(perform: cancel)
    }

    private var isPDF: Bool { FileActionCatalog.kind(of: urls[0]) == .pdf }
    private var source: ConvertFormat? {
        let s = Set(urls.map(ConvertFormat.of)); return s.count == 1 ? s.first! : nil
    }

    private func hint(_ f: ConvertFormat) -> String {
        switch f {
        case .pdf where urls.count > 1: "All images into one PDF, a page each"
        case .png where isPDF, .jpg where isPDF: "Every page as an image (200 dpi)"
        case .jpg where source == .heic: "Opens everywhere: best for sharing iPhone photos"
        case .png where source == .heic: "Lossless copy, rotation fixed"
        case .jpg where !isPDF: "Smaller file, no transparency (filled white)"
        case .png where !isPDF: "Lossless, keeps transparency"
        case .m4a: "Keep only the audio"
        case .gif: "Animated GIF, 12 fps"
        default: "Save a \(f.title) copy next to the original"
        }
    }

    private func footnote(_ t: [ConvertFormat]) -> String {
        t.isEmpty ? "These files can't be converted together." : "Originals are kept. Results appear on the Shelf."
    }
}

/// Header tabs for a group with several pages: the chosen tab shows its icon + name,
/// the others only their icon (so three tabs still fit left of the clock).
struct GroupTabs: View {
    let tabs: [PageID]
    let current: PageID
    let select: (PageID) -> Void
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                let on = tab == current
                Button { select(tab) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol).font(.system(size: 11, weight: .semibold))
                        if on { Text(tab.title).font(Tokens.Typography.caption.weight(.semibold)).lineLimit(1) }
                    }
                    .foregroundStyle(on ? Tokens.Color.text : Tokens.Color.textSecondary)
                    .padding(.horizontal, on ? 9 : 7).frame(height: 24)
                    .background(Capsule().fill(on ? Tokens.Color.hoverCircle : .clear))
                    .overlay(alignment: .topTrailing) {
                        if !on && hasNews(tab) {
                            Circle().fill(Tokens.Color.accentBlue).frame(width: 6, height: 6).offset(x: -3, y: 3)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(.notchQuick, value: current)
    }

    /// A small dot on a tab that has something new for you.
    private func hasNews(_ tab: PageID) -> Bool {
        switch tab {
        case .notifications: !env.notifications.items.isEmpty
        case .clipboard: false
        case .shelf: !env.shelf.items.isEmpty
        default: false
        }
    }
}
