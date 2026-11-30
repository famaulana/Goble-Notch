import SwiftUI

struct PlayPage: View {
    let engine: PlayEngine
    @Environment(AppEnvironment.self) private var env
    @Environment(NotchViewModel.self) private var notch
    @State private var customizing = false

    var body: some View {
        VStack(spacing: Tokens.Open.sectionGap) {
            HStack(spacing: Tokens.Spacing.s) {
                Picker("", selection: Binding(get: { engine.mode }, set: { engine.mode = $0 })) {
                    ForEach(PlayEngine.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 250).controlSize(.small)
                Spacer(minLength: Tokens.Spacing.s)
                if engine.mode == .pet {
                    Need(symbol: "fork.knife", value: engine.fullness)
                    Need(symbol: "heart.fill", value: engine.happiness)
                    GlyphButton(systemName: "carrot.fill", size: 24, glyphSize: 12, label: "Feed") { engine.feed() }
                    GlyphButton(systemName: "hand.raised.fill", size: 24, glyphSize: 12, label: "Pet") { engine.pet() }
                    GlyphButton(systemName: "paintpalette.fill", size: 24, glyphSize: 12, label: "Choose pet & colour") {
                        customizing.toggle()
                    }
                    .popover(isPresented: $customizing, arrowEdge: .bottom) {
                        PetPicker(settings: env.settings).preferredColorScheme(.dark)
                    }
                    .onChange(of: customizing) { _, open in notch.hold(open) }
                } else {
                    Text("Best \(engine.highScore(for: engine.mode))").font(Tokens.Typography.timecode)
                        .foregroundStyle(Tokens.Color.textSecondary)
                }
            }
            .frame(height: Tokens.Open.sectionBarHeight)
            switch engine.mode {
            case .pet:
                PetPlayground(engine: engine, look: env.settings.petLook)
            case .runner:
                RunnerGameView(look: env.settings.petLook) { engine.report(score: $0, for: .runner) }
            case .catcher, .hop:
                if !env.pro.has(.games) {
                    ProLockedView(feature: .games)
                } else if engine.mode == .catcher {
                    CatchGameView(look: env.settings.petLook) { engine.report(score: $0, for: .catcher) }
                } else {
                    HopGameView(look: env.settings.petLook) { engine.report(score: $0, for: .hop) }
                }
            }
        }
    }
}

private struct Need: View {
    let symbol: String
    let value: Double
    var body: some View {
        HStack(spacing: Tokens.Spacing.xs) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(Tokens.Color.textSecondary)
            Capsule().fill(.white.opacity(0.15)).frame(width: 36, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(value > 0.3 ? Tokens.Color.accentGreen : .orange).frame(width: 36 * value, height: 4)
                }
        }
    }
}

/// Pip runs, click (or tap the trackpad) to jump over blocks. 30 fps, runs only while visible.
struct RunnerGameView: View {
    var look: PetLook
    let onGameOver: (Int) -> Void
    @State private var game = RunnerGame()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / Motion.spriteFPS, paused: !game.running)) { ctx in
            Canvas { gc, size in
                game.look = look
                game.step(to: ctx.date, size: size)
                game.draw(&gc, size)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if game.running { game.jump() } else { game.restart() }
        }
        .onChange(of: game.lastScore) { _, s in if let s { onGameOver(s) } }
        .onDisappear { game.running = false }
        .accessibilityLabel("Runner game. Click to jump.")
    }
}

/// Game state lives outside SwiftUI's diffing: only `running`/`lastScore` are observed.
@Observable
@MainActor
final class RunnerGame {
    var running = false
    var lastScore: Int?

    @ObservationIgnored private var y: CGFloat = 0
    @ObservationIgnored private var vy: CGFloat = 0
    @ObservationIgnored private var obstacles: [CGFloat] = []
    @ObservationIgnored private var lastDate: Date?
    @ObservationIgnored private var distance: CGFloat = 0
    @ObservationIgnored private var speed: CGFloat = 180
    @ObservationIgnored var look: PetLook = .default

    var score: Int { Int(distance / 20) }

    func restart() {
        y = 0; vy = 0; obstacles = [460]; distance = 0; speed = 180; lastDate = nil; lastScore = nil
        running = true
    }

    func jump() { if y == 0 { vy = 360 } }

    func step(to date: Date, size: CGSize) {
        guard running else { return }
        let dt = CGFloat(min(date.timeIntervalSince(lastDate ?? date), 1 / 15))
        lastDate = date
        vy -= 1100 * dt
        y = max(0, y + vy * dt)
        if y == 0 { vy = 0 }
        speed += 6 * dt
        distance += speed * dt
        obstacles = obstacles.map { $0 - speed * dt }.filter { $0 > -20 }
        if (obstacles.last ?? 0) < size.width - CGFloat.random(in: 160...300) { obstacles.append(size.width + 10) }
        // Collision: Pip at x 40…64, obstacle 14 wide, 22 tall
        if obstacles.contains(where: { $0 < 64 && $0 + 14 > 40 }) && y < 22 {
            running = false
            lastScore = score
        }
    }

    func draw(_ gc: inout GraphicsContext, _ size: CGSize) {
        let ground = size.height - 8
        gc.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: 1)), with: .color(.white.opacity(0.2)))
        for x in obstacles {
            gc.fill(Path(roundedRect: CGRect(x: x, y: ground - 22, width: 14, height: 22), cornerRadius: 3),
                    with: .color(.white.opacity(0.75)))
        }
        // Pet sprite (2 pt per pixel), running frames while alive.
        let px: CGFloat = 2
        let frame: PixelPet.Frame = !running ? .sit : (y > 0 ? .walkA : (Int(distance / 18) % 2 == 0 ? .walkA : .walkB))
        PixelPet.draw(&gc, look: look, frame: frame, eyesClosed: false,
                      origin: CGPoint(x: 36, y: ground - CGFloat(PixelPet.height) * px - y), pixel: px, facingLeft: false)
        gc.draw(Text("\(score)").font(Tokens.Typography.timecode).foregroundColor(Tokens.Color.text),
                at: CGPoint(x: size.width - 24, y: 12))
        if !running {
            gc.draw(Text(lastScore == nil ? "Click to start" : "Game over · click to retry")
                .font(Tokens.Typography.caption).foregroundColor(Tokens.Color.textSecondary),
                    at: CGPoint(x: size.width / 2, y: size.height / 2 - 10))
        }
    }
}

/// Species grid (live mini previews) + colour palette + any colour.
struct PetPicker: View {
    @Bindable var settings: AppSettings
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionLabel(text: "Pet")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: Tokens.Spacing.s), count: 3),
                      spacing: Tokens.Spacing.s) {
                ForEach(PetSpecies.allCases) { species in
                    Button { settings.petSpecies = species } label: {
                        VStack(spacing: Tokens.Spacing.xs) {
                            PetSpriteView(state: .idle, size: 20,
                                          look: PetLook(species: species, color: settings.petLook.color),
                                          animated: false)
                            Text(species.title).font(Tokens.Typography.caption)
                        }
                        .frame(width: 64, height: 66)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(settings.petSpecies == species ? Tokens.Color.accentBlue.opacity(0.25) : Tokens.Color.cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(settings.petSpecies == species ? Tokens.Color.accentBlue : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityAddTraits(settings.petSpecies == species ? .isSelected : [])
                }
            }
            SectionLabel(text: "Colour")
            HStack(spacing: Tokens.Spacing.s) {
                ForEach(PetLook.palette, id: \.hex) { swatch in
                    Button { settings.petColorHex = swatch.hex } label: {
                        Circle().fill(Color(hex: swatch.hex)).frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.white, lineWidth: settings.petColorHex == swatch.hex ? 2 : 0))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(swatch.name)
                }
                ColorPicker("", selection: Binding(
                    get: { Color(hex: settings.petColorHex) },
                    set: { settings.petColorHex = $0.hexString }), supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityLabel("Custom colour")
            }
            Wardrobe(settings: settings, pro: env.pro.has(.wardrobe), supporter: env.pro.isSupporter) { env.openSettings(.pro) }
        }
        .padding(Tokens.Spacing.l)
    }
}

/// Pip Wardrobe (Goble Pro): hats and skins, previewed on the current pet.
private struct Wardrobe: View {
    @Bindable var settings: AppSettings
    let pro: Bool
    let supporter: Bool
    let showPro: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            HStack(spacing: 6) {
                SectionLabel(text: "Wardrobe")
                if !pro { ProBadge() }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: Tokens.Spacing.xs), count: 5),
                      spacing: Tokens.Spacing.xs) {
                ForEach(PetHat.allCases) { hat in
                    tile(selected: settings.petHat == hat, help: hat.season.map { "\(hat.title) · \($0)" } ?? hat.title) {
                        settings.petHat = hat
                    } preview: {
                        PetSpriteView(state: .idle, size: 18, look: preview(hat: hat, skin: settings.petSkin), animated: false)
                    }
                }
            }
            HStack(spacing: Tokens.Spacing.xs) {
                ForEach(PetSkin.allCases) { skin in
                    let allowed = skin != .gold || supporter
                    tile(selected: settings.petSkin == skin, help: skin.title) {
                        if allowed { settings.petSkin = skin } else { showPro() }
                    } preview: {
                        PetSpriteView(state: .idle, size: 18, look: preview(hat: .noHat, skin: skin), animated: false)
                    }
                }
            }
        }
    }

    private func preview(hat: PetHat, skin: PetSkin) -> PetLook {
        PetLook(species: settings.petSpecies, color: Color(hex: settings.petColorHex), hat: hat, skin: skin)
    }

    private func tile<P: View>(selected: Bool, help: String, choose: @escaping () -> Void,
                               @ViewBuilder preview: () -> P) -> some View {
        Button { pro ? choose() : showPro() } label: {
            preview()
                .frame(width: 44, height: 40)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected && pro ? Tokens.Color.accentBlue.opacity(0.25) : Tokens.Color.cardFill))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected && pro ? Tokens.Color.accentBlue : .clear, lineWidth: 1.5))
                .opacity(pro ? 1 : 0.6)
        }
        .buttonStyle(PressScaleStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}
