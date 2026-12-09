import SwiftUI

/// Shown in place of a Pro feature when Pro is off. A live hint of the feature, one quiet
/// button, no nagging. Free features never show this.
struct ProLockedView: View {
    let feature: ProFeature
    var compact = false
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(spacing: compact ? Tokens.Spacing.xs : Tokens.Spacing.s) {
            HStack(spacing: Tokens.Spacing.s) {
                Image(systemName: feature.symbol)
                    .font(.system(size: compact ? 13 : 16, weight: .semibold))
                    .foregroundStyle(ProBadge.honey)
                Text(feature.title).font(compact ? Tokens.Typography.body.weight(.semibold) : Tokens.Typography.title)
                    .foregroundStyle(Tokens.Color.text)
                ProBadge()
            }
            if !compact {
                Text(feature.blurb).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    .multilineTextAlignment(.center).frame(maxWidth: 380)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ProActionButton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "Try Pro free for 14 days" while the trial is unused, otherwise "See Goble Pro".
/// Hidden while `ProStore.everythingFree` is on.
struct ProActionButton: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if !ProStore.everythingFree { button }
    }

    private var button: some View {
        Button {
            if env.pro.canStartTrial {
                env.pro.startTrial()
                env.proStatusChanged()
                env.showToast("Pro trial started · 14 days, everything unlocked")
            } else {
                env.openSettings(.pro)
            }
        } label: {
            Text(env.pro.canStartTrial ? "Try Pro free for 14 days" : "See Goble Pro")
                .font(Tokens.Typography.caption.weight(.semibold))
                .foregroundStyle(Color(red: 0.1, green: 0.07, blue: 0.02))
                .padding(.horizontal, 12).frame(height: 24)
                .background(Capsule().fill(ProBadge.honey))
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// Small honey "PRO" pill. Draws nothing while `ProStore.everythingFree` is on.
struct ProBadge: View {
    static let honey = Color(red: 1, green: 0.784, blue: 0.282)     // #FFC848, the brand honey
    var body: some View {
        if !ProStore.everythingFree { pill }
    }

    private var pill: some View {
        Text("PRO").font(.system(size: 8, weight: .heavy)).tracking(0.5)
            .foregroundStyle(Color(red: 0.1, green: 0.07, blue: 0.02))
            .padding(.horizontal, 5).frame(height: 13)
            .background(Capsule().fill(Self.honey))
            .accessibilityLabel("Pro")
    }
}

/// Wraps a Pro-only control: works normally with Pro, otherwise shows the lock and
/// sends a click to the Pro settings.
struct ProGate<Content: View>: View {
    let feature: ProFeature
    @ViewBuilder var content: Content
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if ProStore.everythingFree || env.pro.has(feature) {
            content
        } else {
            content.disabled(true).opacity(0.45)
                .overlay(alignment: .topTrailing) { ProBadge().offset(x: 4, y: -4) }
                .contentShape(Rectangle())
                .onTapGesture { env.openSettings(.pro) }
        }
    }
}
