import Foundation
import PDFKit

enum PDFCompressor {
    static func compress(_ url: URL, progress: @Sendable (Double) -> Void) async throws -> URL? {
        guard let doc = PDFDocument(url: url) else { throw CocoaError(.fileReadCorruptFile) }
        progress(0.2)
        let out = OutputLocation.sibling(of: url, suffix: "-min", ext: "pdf")
        let ok = doc.write(to: out, withOptions: [
            .saveImagesAsJPEGOption: true,
            .optimizeImagesForScreenOption: true,
        ])
        guard ok else { throw CocoaError(.fileWriteUnknown) }
        progress(1)
        return OutputLocation.finalize(out, original: url, onlyIfSmaller: true)
    }

    /// Merge several PDFs (in the order given) into one.
    static func merge(_ urls: [URL], progress: @Sendable (Double) -> Void) async throws -> URL? {
        guard let first = urls.first else { return nil }
        let merged = PDFDocument()
        for (i, url) in urls.enumerated() {
            try Task.checkCancellation()
            guard let doc = PDFDocument(url: url) else { continue }
            for p in 0..<doc.pageCount {
                if let page = doc.page(at: p) { merged.insert(page, at: merged.pageCount) }
            }
            progress(Double(i + 1) / Double(urls.count))
        }
        let out = OutputLocation.sibling(of: first, suffix: "-merged", ext: "pdf")
        guard merged.write(to: out) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
}
