import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// AVFoundation only → hardware HEVC/H.264 encoders on the Media Engine, low CPU.
enum VideoCompressor {
    static func compress(_ url: URL, aggressive: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let preset = aggressive ? AVAssetExportPreset1280x720 : AVAssetExportPresetHEVCHighestQuality
        return try await export(AVURLAsset(url: url), preset: preset, original: url, suffix: "-min",
                                type: .mp4, onlyIfSmaller: true, progress: progress)
    }

    static func toMP4(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        try await export(AVURLAsset(url: url), preset: AVAssetExportPresetHighestQuality, original: url,
                         suffix: "", type: .mp4, onlyIfSmaller: false, progress: progress)
    }

    /// One export at a given AVAssetExportSession preset (Automations presets walk down a ladder of these).
    static func export(_ url: URL, preset: String, suffix: String,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        try await export(AVURLAsset(url: url), preset: preset, original: url, suffix: suffix,
                         type: .mp4, onlyIfSmaller: false, progress: progress)
    }

    /// Drop every audio track.
    static func mute(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let asset = AVURLAsset(url: url)
        let comp = AVMutableComposition()
        let duration = try await asset.load(.duration)
        for track in try await asset.loadTracks(withMediaType: .video) {
            let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            try t?.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: .zero)
            t?.preferredTransform = try await track.load(.preferredTransform)
        }
        return try await export(comp, preset: AVAssetExportPresetPassthrough, original: url, suffix: "-muted",
                                type: .mov, onlyIfSmaller: false, progress: progress)
    }

    /// Speed up by `factor` (2 = twice as fast). Audio is dropped (pitch would be wrong).
    static func speedUp(_ url: URL, factor: Double, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let asset = AVURLAsset(url: url)
        let comp = AVMutableComposition()
        let duration = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        for track in try await asset.loadTracks(withMediaType: .video) {
            let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            try t?.insertTimeRange(range, of: track, at: .zero)
            t?.preferredTransform = try await track.load(.preferredTransform)
        }
        comp.scaleTimeRange(range, toDuration: CMTimeMultiplyByFloat64(duration, multiplier: 1 / factor))
        return try await export(comp, preset: AVAssetExportPresetHEVCHighestQuality, original: url,
                                suffix: "-\(Int(factor))x", type: .mp4, onlyIfSmaller: false, progress: progress)
    }

    /// Video → animated GIF at 12 fps, max 480 px wide.
    static func toGIF(_ url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        let fps = 12.0
        let count = max(1, min(Int(seconds * fps), 360))   // cap at 30 s worth of frames
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero

        let out = OutputLocation.sibling(of: url, suffix: "", ext: "gif")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        for i in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            let (image, _) = try await gen.image(at: time)
            CGImageDestinationAddImage(dest, image, frameProps)
            progress(Double(i + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    private static func export(_ asset: AVAsset, preset: String, original: URL, suffix: String,
                               type: AVFileType, onlyIfSmaller: Bool,
                               progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw CocoaError(.featureUnsupported)
        }
        let out = OutputLocation.sibling(of: original, suffix: suffix, ext: type == .mp4 ? "mp4" : "mov")
        session.outputURL = out
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true

        // Progress: sample 4×/s only while exporting (no global timers).
        let poll = Task.detached {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { poll.cancel() }
        await session.export()
        if let error = session.error { throw error }
        progress(1)
        return OutputLocation.finalize(out, original: original, onlyIfSmaller: onlyIfSmaller)
    }
}
