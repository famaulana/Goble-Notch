import SwiftUI

/// Widgets page: Weather · System · Notes · Color picker, as four glass-on-glass cards.
struct WidgetsPage: View {
    let hub: WidgetsHub
    @Environment(AppEnvironment.self) private var env

    /// Cards and their order come from Settings → Widgets. Notes stretches to fill.
    var body: some View {
        let cards = env.settings.widgetCards
        HStack(spacing: Tokens.Open.cardGap) {
            if cards.isEmpty {
                EmptyState(symbol: "square.grid.2x2", text: "Turn widgets on in Settings → Widgets")
            }
            ForEach(cards) { card in
                switch card {
                case .weather: WeatherCard(weather: hub.weather).frame(width: cards.count <= 2 ? nil : 150)
                case .system: SystemCard(stats: hub.stats).frame(width: cards.count <= 2 ? nil : 128)
                case .notes: NotesCard(notes: hub.notes).frame(maxWidth: .infinity)
                case .color: ColorCard(store: hub.colors).frame(width: cards.count <= 2 ? nil : 112)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: Weather

private struct WeatherCard: View {
    let weather: WeatherService
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            if let w = weather.now {
                let d = WeatherService.describe(w.code, isDay: w.isDay)
                HStack(spacing: Tokens.Spacing.xs) {
                    Text(w.city).font(Tokens.Typography.sectionLabel).textCase(.uppercase).tracking(0.6)
                        .foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "location.fill").font(.system(size: 8)).foregroundStyle(Tokens.Color.textTertiary)
                }
                HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.xs) {
                    Image(systemName: d.symbol).symbolRenderingMode(.multicolor).font(.system(size: 20))
                    Text("\(Int(w.temperature.rounded()))°").font(.system(size: 26, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Tokens.Color.text)
                }
                Text("\(d.text) · H \(Int(w.high.rounded()))° L \(Int(w.low.rounded()))°")
                    .font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(Array(w.hours.enumerated()), id: \.offset) { _, h in
                        VStack(spacing: 2) {
                            Text(h.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)))
                                .font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(Tokens.Color.textTertiary)
                            Image(systemName: WeatherService.describe(h.code, isDay: w.isDay).symbol)
                                .symbolRenderingMode(.multicolor).font(.system(size: 11))
                            Text("\(Int(h.temp.rounded()))°").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(Tokens.Color.text)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                SectionLabel(text: "Weather")
                Text(weather.status).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(Tokens.Open.cardPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
        .contentShape(Rectangle())
        .onTapGesture { weather.refreshIfStale(force: true) }
        .help("Click to refresh")
    }
}

// MARK: System

private struct SystemCard: View {
    let stats: SystemStats

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionLabel(text: "System")
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("CPU").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    Spacer()
                    Text("\(Int(stats.cpu * 100))%").font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.text)
                }
                Sparkline(values: stats.cpuHistory).frame(height: 16)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Memory").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    Spacer()
                    Text(String(format: "%.1f GB", stats.memoryUsed / 1_073_741_824))
                        .font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.text)
                }
                Meter(value: stats.memoryUsed / max(stats.memoryTotal, 1))
            }
            HStack(spacing: Tokens.Spacing.s) {
                Label(Self.rate(stats.downPerSec), systemImage: "arrow.down")
                Label(Self.rate(stats.upPerSec), systemImage: "arrow.up")
            }
            .labelStyle(.titleAndIcon)
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(Tokens.Color.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(Tokens.Open.cardPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }

    static func rate(_ bps: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s"
    }
}

private struct Sparkline: View {
    let values: [Double]
    var body: some View {
        Canvas { gc, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(29)
            var p = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: size.width - CGFloat(values.count - 1 - i) * step,
                                 y: size.height * (1 - CGFloat(min(max(v, 0), 1))))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            gc.stroke(p, with: .color(Tokens.Color.accentGreen), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

private struct Meter: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(value > 0.85 ? Color.orange : Tokens.Color.accentBlue)
                    .frame(width: g.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .frame(height: 5)
        .animation(.notchQuick, value: value)
    }
}

// MARK: Notes

private struct NotesCard: View {
    @Bindable var notes: NotesStore
    @Environment(NotchViewModel.self) private var notch
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            SectionLabel(text: "Notes")
            ZStack(alignment: .topLeading) {
                if notes.text.isEmpty {
                    Text("Jot something down…").font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Color.textTertiary).padding(.top, 1).padding(.leading, Tokens.Spacing.xs + 1)  // aligns with TextEditor's inset
                }
                TextEditor(text: $notes.text)
                    .font(Tokens.Typography.body)
                    .foregroundStyle(Tokens.Color.text)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
            }
        }
        .padding(Tokens.Open.cardPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
        .onChange(of: focused) { _, f in notch.hold(f) }
        .onDisappear { if focused { notch.hold(false) } }
    }
}

// MARK: Color picker

private struct ColorCard: View {
    let store: ColorPickerStore
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionLabel(text: "Color")
            Button {
                store.pick { hex in env.showToast("Copied #\(hex)") }
            } label: {
                HStack(spacing: Tokens.Spacing.xs) {
                    Image(systemName: "eyedropper").font(.system(size: 11, weight: .semibold))
                    Text("Pick").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(Capsule().fill(Tokens.Color.accentBlue))
            }
            .buttonStyle(PressScaleStyle())
            .help("Pick any colour on screen; its HEX is copied")

            if let first = store.recent.first {
                Button { store.copy(first); env.showToast("Copied #\(first)") } label: {
                    HStack(spacing: Tokens.Spacing.xs) {
                        RoundedRectangle(cornerRadius: 4).fill(Color(hex: first)).frame(width: 16, height: 16)
                        Text("#\(first)").font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Tokens.Color.text)
                    }
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(14), spacing: 5), count: 5), spacing: 5) {
                ForEach(store.recent.dropFirst(), id: \.self) { hex in
                    Button { store.copy(hex); env.showToast("Copied #\(hex)") } label: {
                        RoundedRectangle(cornerRadius: 3).fill(Color(hex: hex)).frame(width: 14, height: 14)
                    }
                    .buttonStyle(PressScaleStyle())
                    .help("#\(hex)")
                    .accessibilityLabel("Copy #\(hex)")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Tokens.Open.cardPadding)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .glassCard()
    }
}
