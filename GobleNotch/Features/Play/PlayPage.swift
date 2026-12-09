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

/// Pet customisation: a live preview on top, then one tab at a time (Pet · Hat · Skin),
/// every choice the same tile so the grid lines up. Hats and skins are Pip Wardrobe (Pro).
struct PetPicker: View {
    @Bindable var settings: AppSettings
    @Environment(AppEnvironment.self) private var env
    @State private var tab: Tab = .pet

    enum Tab: String, CaseIterable, Identifiable {
        case pet = "Pet", hat = "Hat", skin = "Skin"
        var id: Self { self }
    }

    private static let columns = Array(repeating: GridItem(.fixed(PickerTileSize.width), spacing: Tokens.Spacing.s), count: 4)
    private var pro: Bool { env.pro.has(.wardrobe) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            header
            Group {
                switch tab {
                case .pet: petTab
                case .hat: hatTab
                case .skin: skinTab
                }
            }
            .frame(height: 244, alignment: .top)         // same height on every tab: no jumping
        }
        .padding(Tokens.Spacing.l)
        .frame(width: 4 * PickerTileSize.width + 3 * Tokens.Spacing.s + 2 * Tokens.Spacing.l)
    }

    // MARK: Header: your pet as it looks now + tabs

    private var header: some View {
        HStack(spacing: Tokens.Spacing.m) {
            PetSpriteView(state: .idle, size: 30, look: currentLook, animated: false)
                .frame(width: 56, height: 46)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Tokens.Color.cardFill))
            VStack(alignment: .leading, spacing: 6) {
                Text(settings.petSpecies.title).font(Tokens.Typography.title).foregroundStyle(Tokens.Color.text)
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            }
        }
    }

    /// Preview shows the hat and skin you picked even before Pro, so you can see them.
    private var currentLook: PetLook {
        PetLook(species: settings.petSpecies, color: Color(hex: settings.petColorHex),
                hat: settings.petHat, skin: settings.petSkin)
    }

    // MARK: Tabs

    private var petTab: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Tokens.Spacing.s) {
                ForEach(PetSpecies.allCases) { species in
                    PickerTile(title: species.title, selected: settings.petSpecies == species) {
                        settings.petSpecies = species
                    } preview: {
                        PetSpriteView(state: .idle, size: 20, look: speciesLook(species), animated: false)
                    }
                }
            }
            SectionLabel(text: "Colour")
            HStack(spacing: Tokens.Spacing.s) {
                ForEach(PetLook.palette, id: \.hex) { swatch in
                    Button { settings.petColorHex = swatch.hex } label: {
                        Circle().fill(Color(hex: swatch.hex)).frame(width: 18, height: 18)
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
        }
    }

    private var hatTab: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Tokens.Spacing.s) {
                ForEach(PetHat.allCases) { hat in
                    PickerTile(title: hat.shortTitle, selected: settings.petHat == hat, dimmed: !pro,
                               help: hat.season.map { "\(hat.title) · \($0)" } ?? hat.title) {
                        if pro { settings.petHat = hat } else { showPro() }
                    } preview: {
                        PetSpriteView(state: .idle, size: 20, look: look(hat: hat, skin: settings.petSkin), animated: false)
                    }
                }
            }
            if !pro { proNote }
        }
    }

    private var skinTab: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Tokens.Spacing.s) {
                ForEach(PetSkin.allCases) { skin in
                    let allowed = pro && (skin != .gold || env.pro.isSupporter)
                    PickerTile(title: skin.shortTitle, selected: settings.petSkin == skin, dimmed: !allowed,
                               help: skin.title) {
                        if allowed { settings.petSkin = skin } else { showPro() }
                    } preview: {
                        PetSpriteView(state: .idle, size: 20, look: look(hat: settings.petHat, skin: skin), animated: false)
                    }
                }
            }
            if !ProStore.everythingFree {
                Text("Golden is a thank-you for Supporters.").font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Color.textTertiary)
            }
            if !pro { proNote }
        }
    }

    private var proNote: some View {
        HStack(spacing: Tokens.Spacing.s) {
            ProBadge()
            Text("Hats and skins come with Goble Pro.").font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Color.textSecondary)
            Spacer(minLength: 0)
            ProActionButton()
        }
    }

    // MARK: Helpers

    private func speciesLook(_ species: PetSpecies) -> PetLook {
        PetLook(species: species, color: Color(hex: settings.petColorHex))
    }

    private func look(hat: PetHat, skin: PetSkin) -> PetLook {
        PetLook(species: settings.petSpecies, color: Color(hex: settings.petColorHex), hat: hat, skin: skin)
    }

    private func showPro() { env.openSettings(.pro) }
}

/// One choice in the pet picker: preview on top, a short name under it, blue ring when chosen.
private enum PickerTileSize { static let width: CGFloat = 72 }

private struct PickerTile<Preview: View>: View {

    let title: String
    let selected: Bool
    var dimmed = false
    var help: String? = nil
    let action: () -> Void
    @ViewBuilder var preview: Preview

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                preview.frame(height: 30)
                Text(title).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: PickerTileSize.width, height: 60)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Tokens.Color.accentBlue.opacity(0.25) : Tokens.Color.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Tokens.Color.accentBlue : .clear, lineWidth: 1.5))
            .opacity(dimmed ? 0.55 : 1)
        }
        .buttonStyle(PressScaleStyle())
        .help(help ?? title)
        .accessibilityLabel(help ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
