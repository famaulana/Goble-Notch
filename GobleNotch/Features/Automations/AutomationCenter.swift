import AppKit
import Observation

/// Watch folders (Goble Pro → Automations). A kqueue source per folder wakes only when
/// the folder changes: no polling, no timers. New images, videos and PDFs get the folder's
/// preset (or plain Compress), shown in the ears like any other job.
@Observable
@MainActor
final class AutomationCenter {
    weak var env: AppEnvironment?
    /// Total saved by watch folders this session (Settings shows it).
    private(set) var savedBytes: Int64 = 0
    private(set) var processed = 0

    @ObservationIgnored private var sources: [UUID: DispatchSourceFileSystemObject] = [:]
    @ObservationIgnored private var known: [UUID: Set<String>] = [:]
    @ObservationIgnored private var pending: [UUID: Task<Void, Never>] = [:]
    /// Files Goble wrote itself: never processed again.
    @ObservationIgnored private var produced: Set<String> = []

    var isWatching: Bool { !sources.isEmpty }

    /// Start/stop watchers to match Settings + Pro. Call after any change to either.
    func reconcile() {
        for (_, source) in sources { source.cancel() }
        sources = [:]
        pending.values.forEach { $0.cancel() }
        pending = [:]
        // Demo mode: sample watch folders show in Settings, but nothing is watched or moved.
        if DemoMode.isEnabled {
            processed = DemoData.automationProcessed
            savedBytes = DemoData.automationSavedBytes
            return
        }
        guard let env, env.pro.has(.automations) else { return }
        for folder in env.settings.watchFolders where folder.enabled {
            watch(folder)
        }
    }

    private func watch(_ folder: WatchFolder) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { Log.compression.error("Watch folder unavailable: \(folder.path, privacy: .public)"); return }
        known[folder.id] = listing(folder.url)
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        let id = folder.id
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.changed(id) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        sources[folder.id] = source
    }

    /// Writers (screenshots, downloads) touch the folder several times: settle first.
    private func changed(_ id: UUID) {
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.scan(id)
        }
    }

    private func scan(_ id: UUID) {
        guard let folder = env?.settings.watchFolders.first(where: { $0.id == id }) else { return }
        let now = listing(folder.url)
        let new = now.subtracting(known[id] ?? [])
        known[id] = now
        for name in new.sorted() where !produced.contains(name) && !looksLikeOutput(name, folder) {
            let url = folder.url.appendingPathComponent(name)
            let kind = FileActionCatalog.kind(of: url)
            guard kind == .image || kind == .video || kind == .pdf else { continue }
            process(url, in: folder)
        }
    }

    private func listing(_ dir: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return Set(names.filter { !$0.hasPrefix(".") })
    }

    /// Our own "-min" / preset copies must not trigger another round.
    private func looksLikeOutput(_ name: String, _ folder: WatchFolder) -> Bool {
        let base = (name as NSString).deletingPathExtension
        if base.hasSuffix("-min") { return true }
        let presets = env?.settings.presets ?? []
        return presets.contains { base.hasSuffix($0.suffix) }
    }

    private func process(_ url: URL, in folder: WatchFolder) {
        guard let env else { return }
        let preset = folder.presetID.flatMap { id in env.settings.presets.first { $0.id == id } }
        let action: FileAction = preset.map(FileAction.preset) ?? .compress
        let settings = CompressionSettings(quality: env.settings.jpegQuality,
                                           maxDimension: env.settings.maxImageDimension,
                                           level: env.settings.compressionLevel)
        let service = env.compression
        let job = service.begin(url)
        Task { [weak self] in
            // Let the writer finish (a size that stops changing).
            var last: Int64 = -1
            for _ in 0..<10 {
                let size = OutputLocation.size(url)
                if size > 0 && size == last { break }
                last = size
                try? await Task.sleep(for: .milliseconds(700))
            }
            let before = OutputLocation.size(url)
            let progress: @Sendable (Double) -> Void = { v in Task { @MainActor in job.progress = v } }
            let output = try? await service.limiter.run {
                try await FileActionRunner.perform(action, url: url, settings: settings, service: service, progress: progress)
            }
            service.finish(job)
            guard let self, let output else { return }
            self.finish(original: url, output: output, before: before, folder: folder)
        }
    }

    private func finish(original: URL, output: URL, before: Int64, folder: WatchFolder) {
        var kept = output
        if folder.replaceOriginal {
            produced.insert(original.lastPathComponent)
            try? FileManager.default.trashItem(at: original, resultingItemURL: nil)
            // Same type → take over the original's name, so links and habits keep working.
            if output.pathExtension.lowercased() == original.pathExtension.lowercased(),
               (try? FileManager.default.moveItem(at: output, to: original)) != nil {
                kept = original
            }
        }
        produced.insert(kept.lastPathComponent)
        known[folder.id, default: []].insert(kept.lastPathComponent)
        let saved = max(0, before - OutputLocation.size(kept))
        savedBytes += saved
        processed += 1
        env?.showToast(saved > 0 ? "Auto-compressed \(original.lastPathComponent) · saved \(saved.formattedBytes)"
                                 : "Auto-processed \(original.lastPathComponent)")
    }
}
