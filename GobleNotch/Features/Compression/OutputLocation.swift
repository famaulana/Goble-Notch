import Foundation

/// Where outputs go: next to the original, never overwriting it.
enum OutputLocation {
    static func sibling(of url: URL, suffix: String, ext: String) -> URL {
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent + suffix
        var candidate = dir.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) || candidate == url {
            candidate = dir.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// Keeps `output` only if it's smaller than `original` (when asked). Returns the kept URL.
    static func finalize(_ output: URL, original: URL, onlyIfSmaller: Bool) -> URL? {
        guard onlyIfSmaller else { return output }
        let outSize = size(output), inSize = size(original)
        if outSize > 0 && outSize < inSize { return output }
        try? FileManager.default.removeItem(at: output)
        return nil
    }

    static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
