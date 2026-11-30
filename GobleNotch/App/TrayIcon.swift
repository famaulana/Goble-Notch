import AppKit

/// Menu-bar icon: Goble, the pixel pet from the app icon, mouth open, ready to gobble.
/// Drawn in code as a template image, so macOS tints it for light/dark menu bars and the
/// highlighted state, and it stays pixel-crisp at every scale.
enum TrayIcon {
    // 13 × 11 pixels. X = body, . = empty (eyes and mouth are holes the menu bar shows through).
    private static let pixels = [
        "....XXXXX....",
        "..XXXXXXXXX..",
        ".XXXXXXXXXXX.",
        ".XX.XXXXX.XX.",
        "XXX.XXXXX.XXX",
        "XXXXXXXXXXXXX",
        "XXXX.....XXXX",
        "XXXX.....XXXX",
        "XXXXX...XXXXX",
        ".XXXXXXXXXXX.",
        "..XXXXXXXXX..",
    ]

    static func image(pointSize: CGFloat = 1.4) -> NSImage {
        let cols = pixels[0].count, rows = pixels.count
        let size = NSSize(width: CGFloat(cols) * pointSize, height: CGFloat(rows) * pointSize)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            for (y, row) in pixels.enumerated() {
                for (x, ch) in row.enumerated() where ch == "X" {
                    NSRect(x: CGFloat(x) * pointSize, y: CGFloat(y) * pointSize,
                           width: pointSize, height: pointSize).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Goble Notch"
        return image
    }
}
