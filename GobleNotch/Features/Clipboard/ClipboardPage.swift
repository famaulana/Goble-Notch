import SwiftUI

/// Clipboard page (its own page). Opened by ⌥⌘V like Win+V:
///   ← → or 1–9 to pick · Return / ⌘V / click to paste into the previous app · Esc to close.
/// After pasting, the notch hides by itself.
struct ClipboardPage: View {
    let history: ClipboardHistory
    let model: NotchViewModel
    @State private var selection = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            SectionBar(title: "Recent", detail: history.entries.isEmpty ? nil : "\(history.entries.count)") {
                Text("←→ pick · ↩ paste · esc close").font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Color.textTertiary)
                if !history.entries.isEmpty {
                    GlyphButton(systemName: "trash", size: 24, glyphSize: 11, label: "Clear history") { history.clear() }
                }
            }
            if history.entries.isEmpty {
                EmptyState(symbol: "doc.on.clipboard", text: "Copied text, images and files show up here")
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: Tokens.Open.tileGap) {
                            ForEach(Array(history.entries.enumerated()), id: \.element.id) { i, entry in
                                ClipTile(entry: entry, index: i, selected: i == selection)
                                    .id(entry.id)
                                    .onTapGesture { paste(i) }
                                    .onHover { if $0 { selection = i } }
                                    .contextMenu {
                                        Button("Paste") { paste(i) }
                                        Button("Copy only") { history.copy(entry) }
                                        Button("Remove") { history.remove(entry) }
                                    }
                            }
                        }
                        // Room for the 2 pt selection ring + 1.04× pop on every side.
                        .padding(.horizontal, Tokens.Spacing.s)
                        .padding(.vertical, Tokens.Spacing.s)
                    }
                    .scrollClipDisabled()
                    .padding(.horizontal, -Tokens.Spacing.s)   // keep tiles aligned with the label above
                    .onChange(of: selection) { _, i in
                        guard history.entries.indices.contains(i) else { return }
                        withAnimation(.notchQuick) { proxy.scrollTo(history.entries[i].id, anchor: .center) }
                    }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { selection = 0; focused = true }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .onKeyPress(.return) { paste(selection); return .handled }
        .onKeyPress(.escape) { model.close(); return .handled }
        .onKeyPress(characters: .alphanumerics) { press in
            if press.modifiers.contains(.command), press.characters == "v" { paste(selection); return .handled }
            if let n = Int(press.characters), (1...9).contains(n) { paste(n - 1); return .handled }
            return .ignored
        }
    }

    private func move(_ d: Int) -> KeyPress.Result {
        guard !history.entries.isEmpty else { return .ignored }
        selection = min(max(selection + d, 0), history.entries.count - 1)
        return .handled
    }

    private func paste(_ i: Int) {
        guard history.entries.indices.contains(i) else { return }
        history.paste(history.entries[i], closing: model)
    }
}

private struct ClipTile: View {
    let entry: ClipEntry
    let index: Int
    let selected: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch entry.kind {
                case .text(let s):
                    Text(s).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
                        .lineLimit(5).frame(width: 110, height: 76, alignment: .topLeading)
                case .image, .files:
                    Image(nsImage: entry.thumbnail ?? NSImage()).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 110, height: 76)
                }
            }
            .padding(Tokens.Spacing.s)
            if index < 9 {
                Text("\(index + 1)").font(.system(size: 9, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Tokens.Color.textSecondary)
                    .padding(Tokens.Spacing.xs)
            }
        }
        .glassCard()
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
            .strokeBorder(Tokens.Color.accentBlue, lineWidth: selected ? 2 : 0))
        .scaleEffect(selected ? 1.04 : 1)
        .animation(.zonePop, value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Paste")
    }
}
