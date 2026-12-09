import SwiftUI

/// Root of each notch panel. The panel is fixed-size; everything here animates inside it.
///
/// Layering (top-anchored, centered):
///   1. Smoked glass, created ONCE at full open size, masked by the animated NotchShape.
///   2. Anchor fade: solid black → glass. Fully black when closed, so the closed notch
///      fuses with the camera housing.
///   3. 1 px glass edge (open only).
///   4. Content for the current presentation: ears / open page / drop zones.
struct NotchRootView: View {
    let model: NotchViewModel
    @Environment(AppEnvironment.self) private var env
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var morph
    @State private var pulse: LiquidPulse?
    @State private var pulseRunning = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 120, paused: !pulseRunning)) { ctx in
            let lv = (reduceMotion ? nil : pulse)?.values(at: ctx.date, scale: env.settings.motionLevel.scale)
                ?? LiquidPulse.Values()
            root(lv)
        }
        .onChange(of: model.presentation) { _, new in startPulse(new == .closed ? .close : .open) }
        .onChange(of: env.currentEar.priority) { old, new in
            if model.presentation == .closed && new > old { startPulse(.ears) }
        }
    }

    private func startPulse(_ kind: LiquidPulse.Kind) {
        guard !reduceMotion, env.settings.motionLevel != .off, !EnergyMonitor.shared.lowPower else { return }
        let p = LiquidPulse(kind: kind, start: .now)
        pulse = p
        pulseRunning = true
        Task {
            try? await Task.sleep(for: .seconds(LiquidPulse.duration + 0.05))
            if pulse == p { pulseRunning = false }      // a newer pulse keeps it running
        }
    }

    /// Agent Island (Pro) shown on the menu-bar pet: honey glow while an agent works,
    /// orange glow + "!" when one is waiting for your answer.
    private var agentSignal: PetAgentSignal {
        guard env.pro.has(.agents), env.agents.running else { return .none }
        if !env.agents.asks.isEmpty { return .asking }
        return env.agents.sessions.contains { $0.state == .working } ? .working : .none
    }

    /// Smoked glass darkness + theme tint from Settings → Look (themes other than Smoke are Pro).
    private var smokedTint: Color {
        env.settings.effectiveGlassTheme.tint.opacity(env.settings.glassTint)
    }

    @ViewBuilder
    private func root(_ lv: LiquidPulse.Values) -> some View {
        let g = model.geometry
        // Walks every feature: compute once per frame and hand it to everything below.
        let ear = env.currentEar
        let earsWidth = earsWidth(for: ear)
        let shape = currentShape(earsWidth: earsWidth).sagging(lv.sag)
        let open = model.presentation != .closed

        ZStack(alignment: .top) {
            glassBody(shape)
                .frame(width: g.panelFrame.width, height: Tokens.Size.maxOpenHeight, alignment: .top)

            AnchorFade(openness: open ? 1 : 0, height: model.bodyHeight)
                .frame(width: g.panelFrame.width, height: Tokens.Size.maxOpenHeight)
                .mask(alignment: .top) { shape.frame(height: Tokens.Size.maxOpenHeight, alignment: .top) }

            GlassEdge(shape: shape, sheen: lv.sheen)
                .frame(width: g.panelFrame.width, height: Tokens.Size.maxOpenHeight)
                .opacity(open ? 1 : 0)
                .allowsHitTesting(false)

            content
                .frame(width: open ? Tokens.Size.openWidth : earsWidth,
                       height: open ? model.bodyHeight : closedHeight, alignment: .top)
                .clipped()
                // Content rides the drop: follows the sag a little and settles from 98 %.
                // (Transforms only: a shader can't rasterize the AppKit-backed controls inside.)
                .offset(y: lv.sag * 0.3)
                .scaleEffect(lv.ripple > 0 && lv.ripple < 1 ? 0.98 + 0.02 * lv.ripple : 1, anchor: .top)

            // Refraction ring of light spreading from the camera, clipped to the body.
            if lv.ripple > 0 && lv.ripple < 1 {
                LiquidRing(progress: lv.ripple)
                    .frame(width: g.panelFrame.width, height: Tokens.Size.maxOpenHeight)
                    .mask(alignment: .top) { shape.frame(height: Tokens.Size.maxOpenHeight, alignment: .top) }
                    .allowsHitTesting(false)
            }
        }
        .frame(width: g.panelFrame.width, height: g.panelFrame.height, alignment: .top)
        .overlay(alignment: .topLeading) { menuBarPet(ear) }
        .overlay(alignment: .top) { toast }
        .overlay(alignment: .top) { notificationPeek }
        .notchAnimation(.notch, value: model.presentation)
        .notchAnimation(.notch, value: model.bodyHeight)
        .notchAnimation(.notch, value: ear.priority)
        .preferredColorScheme(.dark)
        .environment(model)   // pages can hold the notch open while a popover is shown
    }

    // MARK: Shape

    private func earsWidth(for ear: EarState) -> CGFloat {
        let hasEars = ear.left != .none || ear.right != .none
        return model.geometry.closedSize.width + (hasEars ? 2 * Tokens.Size.earWidth : 0)
    }

    /// Closed content area = exactly the notch height. Nothing hangs below it.
    private var closedHeight: CGFloat { model.geometry.closedSize.height }

    private func currentShape(earsWidth: CGFloat) -> NotchShape {
        switch model.presentation {
        case .closed:
            // Anticipation: the closed notch "breathes" out a little while the cursor is on it.
            .closed(width: earsWidth + (model.hoveringClosed ? 10 * env.settings.motionLevel.scale : 0),
                    height: model.geometry.closedSize.height + (model.hoveringClosed ? 3 * env.settings.motionLevel.scale : 0),
                    chin: false)
        case .open: .open(height: model.page.height)
        case .dropTarget: .open(height: Tokens.Size.openHeight)
        }
    }

    // MARK: Pet beside the notch

    /// Walk strip just left of the shape's outer edge (incl. its top shoulder), vertically
    /// centred on the menu bar. Moves outward with the ears via the same spring; hidden while open.
    @ViewBuilder
    private func menuBarPet(_ ear: EarState) -> some View {
        if model.showsPet {
            let g = model.geometry
            // Only things that are actively happening make the pet wander (not "files on the shelf").
            let live = ear.priority >= .timer
            let h = PetSpriteView.height(for: Tokens.Pet.menuBarSize)
            MenuBarPetView(brain: model.petBrain, look: env.settings.petLook, live: live, agent: agentSignal)
                .frame(width: Tokens.Pet.walkWidth, height: h)
                .contentShape(Rectangle())
                .onTapGesture { model.petTapped() }
                .offset(x: model.petStripLocalX(closedWidth: model.closedWidth(for: ear)), y: max(0, (g.closedSize.height - h) / 2))
                .opacity(model.presentation == .closed ? 1 : 0)
                .animation(.notchQuick, value: model.presentation)
                .allowsHitTesting(model.presentation == .closed)
        }
    }

    // MARK: Layers

    @ViewBuilder
    /// The blur is drawn by SwiftUI IN the animated shape (no AppKit view + mask), so it can
    /// never get out of sync with the shape — e.g. staying Mirror-tall after leaving Mirror.
    private func glassBody(_ shape: NotchShape) -> some View {
        let useGlass = env.settings.glassEnabled && !reduceTransparency && model.glassVisible
        return ZStack(alignment: .top) {
            if useGlass {
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(smokedTint), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(smokedTint)
                }
                #else
                shape.fill(.ultraThinMaterial)
                shape.fill(smokedTint)
                #endif
            } else {
                shape.fill(Tokens.Color.solidBody)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.presentation {
        case .closed:
            ClosedEarsView(model: model, morph: morph)
                .transition(.contentSwap)
        case .open:
            OpenBodyView(model: model, morph: morph)
                .transition(.contentSwap)
        case .dropTarget:
            NotchDropModeView(model: model)
                .transition(.contentSwap)
        }
    }

    /// A new notification from another app, budding out under the closed notch for a few
    /// seconds (the ears show its icon + title at the same time). Read-only: hover the
    /// notch to open the Notifications page.
    @ViewBuilder
    private var notificationPeek: some View {
        if model.presentation == .closed, env.toast == nil, env.settings.notificationPeek,
           env.settings.earSources.contains(.notification), let n = env.notifications.flash {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: env.notifications.icon(for: n.bundleID))
                    .resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(n.appName).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
                        Spacer(minLength: 0)
                        Text("now").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
                    }
                    Text([n.title, n.subtitle].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Tokens.Typography.body.weight(.semibold)).foregroundStyle(Tokens.Color.text).lineLimit(1)
                    if !n.body.isEmpty {
                        Text(n.body).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(width: 340)
            .smokedGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .offset(y: model.bodyHeight + 8)
            .transition(.bud)
            .id(n.id)
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let text = env.toast {
            Text(text)
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Color.text)
                .padding(.horizontal, 14).frame(height: 30)
                .smokedGlass(in: Capsule())
                .offset(y: model.bodyHeight + 8)
                .transition(.bud)
        }
    }
}

extension AnyTransition {
    /// Content fades in slightly after the shape starts morphing and leaves fast,
    /// so the shape morph reads as the motion (no crossfade of the shape itself).
    static var contentSwap: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                .animation(.easeOut(duration: 0.22).delay(0.08)),
            removal: .opacity.animation(.easeIn(duration: 0.08)))
    }

    /// Floating glass budding out of the notch.
    static var bud: AnyTransition {
        .asymmetric(
            insertion: .scale(scale: 0.4, anchor: .top).combined(with: .opacity).animation(.bud),
            removal: .scale(scale: 0.6, anchor: .top).combined(with: .opacity).animation(.notchQuick))
    }
}
