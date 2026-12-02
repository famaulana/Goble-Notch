import SwiftUI

/// Agents page (Goble Pro): a permission request takes the whole page; otherwise the
/// most recent sessions, newest first.
struct AgentsPage: View {
    let hub: AgentHub
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if !env.pro.has(.agents) {
            ProLockedView(feature: .agents)
        } else if !env.settings.agentsEnabled {
            VStack(spacing: Tokens.Spacing.s) {
                EmptyState(symbol: "terminal", text: "Agent Island is off")
                    .frame(maxHeight: 70)
                Button("Turn on in Settings") { env.openSettings(.agents) }
                    .buttonStyle(.plain).font(Tokens.Typography.caption.weight(.semibold))
                    .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 24)
                    .background(Capsule().fill(Tokens.Color.accentBlue))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let ask = hub.asks.first {
            AskCard(ask: ask, more: hub.asks.count - 1, hub: hub)
        } else if hub.sessions.isEmpty {
            EmptyState(symbol: "terminal", text: "No agents yet. Start Claude Code or Codex in a terminal.")
        } else {
            ScrollView {
                VStack(spacing: Tokens.Spacing.xs) {
                    ForEach(hub.sessions.prefix(6)) { SessionRow(session: $0) }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct AskCard: View {
    let ask: AgentAsk
    let more: Int
    let hub: AgentHub

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            HStack(spacing: Tokens.Spacing.s) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Tokens.Color.meetingDot)
                Text("\(ask.agent.title) wants to \(ask.tool)")
                    .font(Tokens.Typography.title).foregroundStyle(Tokens.Color.text).lineLimit(1)
                Spacer(minLength: 0)
                if !ask.project.isEmpty {
                    Text(ask.project).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                }
                if more > 0 {
                    Text("+\(more)").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
                }
            }
            Text(ask.summary.isEmpty ? "No details" : ask.summary)
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Tokens.Color.text)
                .lineLimit(3).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Tokens.Spacing.s)
                .glassCard()
                .textSelection(.enabled)
            HStack(spacing: Tokens.Spacing.s) {
                pill("Deny", fill: Tokens.Color.cardFill, text: Tokens.Color.text) { hub.deny(ask) }
                pill("In terminal", fill: Tokens.Color.cardFill, text: Tokens.Color.textSecondary) { hub.answerInTerminal(ask) }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("\(max(0, Int(ctx.date.timeIntervalSince(ask.asked))))s")
                        .font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.textTertiary)
                }
                pill("Allow", fill: Tokens.Color.accentGreen, text: .black) { hub.allow(ask) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func pill(_ title: String, fill: Color, text: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Tokens.Typography.caption.weight(.semibold)).foregroundStyle(text)
                .padding(.horizontal, 14).frame(height: 26)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(PressScaleStyle())
    }
}

private struct SessionRow: View {
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            main
            // Background helper agents (subagents) of this session, one line each.
            ForEach(session.helpers.sorted { $0.value < $1.value }, id: \.key) { helper in
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tokens.Color.textTertiary)
                    Text(helper.value).font(Tokens.Typography.caption.weight(.semibold)).foregroundStyle(Tokens.Color.text)
                    StateChip(state: .working)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 30)
                .frame(height: 18)
            }
        }
    }

    private var main: some View {
        HStack(spacing: Tokens.Spacing.s) {
            Image(systemName: session.agent.symbol)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.Color.text)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Tokens.Color.cardFill))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(session.project).font(Tokens.Typography.body.weight(.semibold))
                        .foregroundStyle(Tokens.Color.text).lineLimit(1)
                    StateChip(state: session.state)
                }
                Text(session.detail).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            Text(session.updated, style: .relative).font(Tokens.Typography.timecode)
                .foregroundStyle(Tokens.Color.textTertiary).lineLimit(1).fixedSize()
        }
        .frame(height: 36)
    }
}

private struct StateChip: View {
    let state: AgentSession.State

    private var text: String {
        switch state {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: "Done"
        case .idle: "Idle"
        }
    }

    private var color: Color {
        switch state {
        case .working: Tokens.Color.accentBlue
        case .needsYou: Tokens.Color.meetingDot
        case .done: Tokens.Color.accentGreen
        case .idle: Tokens.Color.textTertiary
        }
    }

    var body: some View {
        Text(text).font(.system(size: 9, weight: .bold)).foregroundStyle(color)
            .padding(.horizontal, 6).frame(height: 15)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}
