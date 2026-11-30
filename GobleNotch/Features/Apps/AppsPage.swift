import SwiftUI

struct AppsPage: View {
    let store: AppShortcutsStore

    private let columns = Array(repeating: GridItem(.fixed(64), spacing: Tokens.Spacing.s), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Open.sectionGap) {
            SectionBar(title: "Apps", detail: store.apps.isEmpty ? nil : "\(store.apps.count)") {
                GlyphButton(systemName: "plus", size: 24, glyphSize: 12, label: "Pin an app") { store.addViaPanel() }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Spacing.s) {
                ForEach(store.apps) { app in AppTile(app: app, store: store) }
            }
            if !store.shortcuts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Tokens.Spacing.s) {
                        Image(systemName: "square.2.layers.3d").foregroundStyle(Tokens.Color.textSecondary)
                            .help("Apple Shortcuts")
                        ForEach(store.shortcuts, id: \.self) { name in
                            Button(name) { store.runShortcut(name) }
                                .buttonStyle(.plain)
                                .font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
                                .padding(.horizontal, Tokens.Spacing.m - 2).frame(height: 24)
                                .background(Capsule().fill(Tokens.Color.cardFill))
                        }
                    }
                }
            }
        }
    }
}

private struct AppTile: View {
    let app: AppShortcut
    let store: AppShortcutsStore
    @State private var hovering = false

    var body: some View {
        Button { store.launch(app) } label: {
            VStack(spacing: 4) {
                Image(nsImage: store.icon(for: app)).resizable().frame(width: 36, height: 36)
                    .scaleEffect(hovering ? 1.12 : 1)
                Text(app.name).font(.system(size: 10, weight: .medium)).lineLimit(1)
                    .foregroundStyle(hovering ? Tokens.Color.text : Tokens.Color.textSecondary)
            }
            .frame(width: 64, height: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.zonePop, value: hovering)
        .contextMenu { Button("Remove") { store.remove(app) } }
        .accessibilityLabel("Open \(app.name)")
    }
}
