import AppKit
import SwiftUI

/// Music page: art (morphs from the left ear), title, artist · album, scrubber, controls.
/// The scrubber ticks via TimelineView only while playing and the page is visible.
struct MusicPage: View {
    let service: NowPlayingService
    let morph: Namespace.ID
    @Environment(AppEnvironment.self) private var env

    private var lyricsOn: Bool { env.settings.showLyrics }

    var body: some View {
        if let np = service.nowPlaying {
            HStack(spacing: Tokens.Spacing.l) {
                artwork(np)
                VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                    HStack(alignment: .top, spacing: Tokens.Spacing.s) {
                        if lyricsOn {
                            Text([np.title, np.artist].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Tokens.Typography.body.weight(.semibold)).foregroundStyle(Tokens.Color.textSecondary)
                                .lineLimit(1)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(np.title).font(Tokens.Typography.title).foregroundStyle(Tokens.Color.text).lineLimit(1)
                                Text([np.artist, np.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(Tokens.Typography.body).foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        GlyphButton(systemName: lyricsOn ? "quote.bubble.fill" : "quote.bubble", size: 24, glyphSize: 11,
                                    label: lyricsOn ? "Hide lyrics" : "Show lyrics") {
                            withNotchAnimation(.notchQuick) { env.settings.showLyrics.toggle() }
                        }
                    }
                    if lyricsOn {
                        if env.pro.has(.lyrics) {
                            LyricsView(np: np, lyrics: env.lyrics)
                                .frame(height: 62)
                                .task(id: np.title + np.artist) { await env.lyrics.load(for: np) }
                        } else {
                            ProLockedView(feature: .lyrics, compact: true).frame(height: 62)
                        }
                    } else {
                        Scrubber(np: np) { service.seek(to: $0) }
                    }
                    HStack(spacing: Tokens.Spacing.xl) {
                        GlyphButton(systemName: "backward.fill", label: "Previous") { service.previous() }
                        GlyphButton(systemName: np.isPlaying ? "pause.fill" : "play.fill", size: lyricsOn ? 32 : 38,
                                    glyphSize: lyricsOn ? 17 : 20, label: np.isPlaying ? "Pause" : "Play") { service.playPause() }
                        GlyphButton(systemName: "forward.fill", label: "Next") { service.next() }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            // Vertically centred in the content area; same side insets as every page.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if service.hasSystemSource {
            EmptyState(symbol: "music.note", text: "Play something: Music, Spotify, YouTube Music…")
        } else {
            VStack(spacing: Tokens.Spacing.s) {
                EmptyState(symbol: "music.note", text: "Play something in Music or Spotify")
                HStack(spacing: Tokens.Spacing.s) {
                    Text("For YouTube Music & browsers:").font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Color.textSecondary)
                    Text("brew install media-control").font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Tokens.Color.text)
                    GlyphButton(systemName: "doc.on.doc", size: 22, glyphSize: 10, label: "Copy command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("brew install media-control", forType: .string)
                    }
                }
                Text("then restart Goble Notch").font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
            }
        }
    }

    private func artwork(_ np: NowPlaying) -> some View {
        Group {
            if let art = np.artwork {
                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(Tokens.Color.cardFill)
                    .overlay(Image(systemName: "music.note").foregroundStyle(Tokens.Color.textSecondary))
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .matchedGeometryEffect(id: "ear.left.image", in: morph)
        .scaleEffect(np.isPlaying ? 1 : 0.94)
        .animation(.notch, value: np.isPlaying)
    }
}

private struct Scrubber: View {
    let np: NowPlaying
    let seek: (TimeInterval) -> Void
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: !np.isPlaying)) { ctx in
            let pos = dragValue ?? np.currentPosition(at: ctx.date)
            HStack(spacing: 8) {
                Text(format(pos)).font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.textSecondary)
                GeometryReader { geo in
                    let f = np.duration > 0 ? pos / np.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(Tokens.Color.text).frame(width: geo.size.width * f)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in dragValue = max(0, min(1, v.location.x / geo.size.width)) * np.duration }
                        .onEnded { _ in if let d = dragValue { seek(d) }; dragValue = nil })
                }
                .frame(height: 14)
                Text("-" + format(max(0, np.duration - pos))).font(Tokens.Typography.timecode)
                    .foregroundStyle(Tokens.Color.textSecondary)
            }
        }
    }

    private func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Three lines: the one before (dim), the one being sung (bright), the next (dim).
/// Ticks 4×/s only while playing and visible.
private struct LyricsView: View {
    let np: NowPlaying
    let lyrics: LyricsService

    var body: some View {
        switch lyrics.lyrics {
        case .loading:
            message("Finding lyrics…")
        case .notFound:
            message("No lyrics found for this song")
        case .instrumental:
            message("♪ Instrumental")
        case .plain(let text):
            ScrollView { Text(text).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading) }
                .scrollIndicators(.never)
        case .synced(let lines):
            TimelineView(.animation(minimumInterval: 0.25, paused: !np.isPlaying)) { ctx in
                // Lyrics run a hair early, the way karaoke apps do, so you can read ahead.
                let i = LyricsService.index(in: lines, at: np.currentPosition(at: ctx.date) + 0.3)
                VStack(alignment: .leading, spacing: 3) {
                    line(i.flatMap { $0 > 0 ? lines[$0 - 1].text : nil }, current: false)
                    line(i.map { lines[$0].text } ?? "♪", current: true)
                    line(lines[safe: (i ?? -1) + 1]?.text, current: false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .animation(.notchQuick, value: i)
            }
        }
    }

    private func line(_ text: String?, current: Bool) -> some View {
        Text(text.map { $0.isEmpty ? "♪" : $0 } ?? " ")
            .font(current ? Tokens.Typography.title : Tokens.Typography.caption)
            .foregroundStyle(current ? Tokens.Color.text : Tokens.Color.textTertiary)
            .lineLimit(1).truncationMode(.tail)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
