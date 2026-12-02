import SwiftUI

/// Notifications page: the newest first. Click one to open its app.
struct NotificationsPage: View {
    let mirror: NotificationMirror
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Open.sectionGap) {
            SectionBar(title: "Notifications", detail: mirror.items.isEmpty ? nil : "\(mirror.items.count)") {
                if !mirror.items.isEmpty {
                    GlyphButton(systemName: "trash", size: 24, glyphSize: 11, label: "Clear all") { mirror.clear() }
                }
                GlyphButton(systemName: "gearshape", size: 24, glyphSize: 11, label: "Notification settings") {
                    env.openSettings(.notifications)
                }
            }
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch mirror.status {
        case .off:
            setup(symbol: "bell.badge", text: "Show your other apps' notifications here instead of banners.",
                  button: "Turn on")
        case .needsAccess:
            setup(symbol: "lock.shield", text: "Goble needs Full Disk Access to read Notification Center.",
                  button: "Allow access")
        case .running where mirror.items.isEmpty:
            EmptyState(symbol: "bell", text: "No new notifications")
        case .running:
            ScrollView {
                VStack(spacing: Tokens.Spacing.xs) {
                    ForEach(mirror.items) { NotificationRow(item: $0, mirror: mirror) }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func setup(symbol: String, text: String, button: String) -> some View {
        VStack(spacing: Tokens.Spacing.s) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(Tokens.Color.textSecondary)
            Text(text).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                .multilineTextAlignment(.center)
            Button(button) { env.openSettings(.notifications) }
                .buttonStyle(.plain).font(Tokens.Typography.caption.weight(.semibold))
                .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 24)
                .background(Capsule().fill(Tokens.Color.accentBlue))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct NotificationRow: View {
    let item: MirroredNotification
    let mirror: NotificationMirror
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s) {
            Image(nsImage: mirror.icon(for: item.bundleID))
                .resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.appName).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
                    Text(item.date, style: .relative).font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Color.textTertiary)
                    Spacer(minLength: 0)
                }
                Text([item.title, item.subtitle].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Tokens.Typography.body.weight(.semibold)).foregroundStyle(Tokens.Color.text).lineLimit(1)
                if !item.body.isEmpty {
                    Text(item.body).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                        .lineLimit(2)
                }
            }
            if hovering {
                GlyphButton(systemName: "xmark", size: 22, glyphSize: 9, label: "Remove") { mirror.remove(item) }
            }
        }
        .padding(.horizontal, Tokens.Spacing.s).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(hovering ? Tokens.Color.cardFill : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { mirror.open(item) }
        .help("Open \(item.appName)")
    }
}
