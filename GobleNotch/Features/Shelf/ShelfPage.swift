import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Shelf page: files kept in the notch. Files drag back out to any app.
struct ShelfPage: View {
    let shelf: ShelfStore
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Open.sectionGap) {
            SectionBar(title: "Files",
                       detail: shelf.items.isEmpty ? nil : "\(shelf.items.count) · \(shelf.totalBytes.formattedBytes)") {
                if !shelf.items.isEmpty {
                    GlyphButton(systemName: "arrow.down.right.and.arrow.up.left", size: 24, glyphSize: 12,
                                label: "Compress all") {
                        env.actions.run(.compress, on: shelf.items.map(\.url), options: .init())
                    }
                    GlyphButton(systemName: "airplayaudio", size: 24, glyphSize: 12, label: "AirDrop all") {
                        shelf.airDrop(shelf.items.map(\.url))
                    }
                    GlyphButton(systemName: "xmark", size: 24, glyphSize: 11, label: "Clear shelf") { shelf.clear() }
                }
            }
            files
        }
    }

    @ViewBuilder
    private var files: some View {
        if shelf.items.isEmpty {
            EmptyState(symbol: "tray", text: "Drag files here to keep them")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Tokens.Spacing.m) {
                    ForEach(shelf.items) { item in ShelfTile(item: item, shelf: shelf) }
                }
                .padding(Tokens.Spacing.s)            // room for hover pop + remove badge
            }
            .scrollClipDisabled()
            .padding(.horizontal, -Tokens.Spacing.s)
        }
    }
}

struct ShelfTile: View {
    let item: ShelfItem
    let shelf: ShelfStore
    @Environment(AppEnvironment.self) private var env
    @State private var hovering = false

    var body: some View {
        VStack(spacing: Tokens.Spacing.xs) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumb = item.thumbnail {
                        Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable()
                    }
                }
                .frame(width: 56, height: 56)

                if hovering {
                    Button { shelf.remove(item) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                            .foregroundStyle(.white, .black.opacity(0.6))
                    }
                    .buttonStyle(.plain).offset(x: 6, y: -6)
                    .accessibilityLabel("Remove \(item.name)")
                }
            }
            Text(item.name).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.text)
                .lineLimit(1).truncationMode(.middle).frame(width: 76)
            if let original = item.originalBytes {
                Text("\(original.formattedBytes) → \(item.bytes.formattedBytes)")
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(Tokens.Color.accentGreen)
            }
        }
        .scaleEffect(hovering ? 1.04 : 1)
        .onHover { hovering = $0 }
        .animation(.notchQuick, value: hovering)
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
        .contextMenu {
            let url = item.url
            let kind = FileActionCatalog.kind(of: url)
            let targets = FileActionCatalog.convertTargets(for: [url])
            if [.image, .video, .pdf].contains(kind) {
                Button { env.actions.run(.compress, on: [url], options: .init()) } label: {
                    Label("Compress", systemImage: FileAction.compress.symbol)
                }
            }
            if !targets.isEmpty {
                Menu {
                    ForEach(targets, id: \.self) { f in
                        Button { env.actions.run(.convert(f), on: [url], options: .init()) } label: {
                            Label(f.title, systemImage: f.symbol)
                        }
                    }
                } label: { Label("Convert to", systemImage: "arrow.triangle.2.circlepath") }
            }
            // Everything else Shake-to-Act can do for this file type.
            let tools = FileActionCatalog.allActions(for: kind).filter { a in
                if case .convert = a { return false }
                return ![.compress, .shelf, .airDrop, .mergePDFs, .copyPath].contains(a)
            }
            if !tools.isEmpty {
                Divider()
                ForEach(tools, id: \.id) { a in
                    Button { env.actions.run(a, on: [url], options: .init()) } label: {
                        Label(a.menuTitle, systemImage: a.symbol)
                    }
                }
            }
            Divider()
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([url as NSURL]) } label: {
                Label("Copy File", systemImage: "doc.on.doc")
            }
            Button { env.actions.run(.copyPath, on: [url], options: .init()) } label: {
                Label("Copy Path", systemImage: "link")
            }
            Button("Show in Finder") { shelf.revealInFinder(item) }
            Button("AirDrop") { shelf.airDrop([item.url]) }
            Button("Remove") { shelf.remove(item) }
        }
    }
}
