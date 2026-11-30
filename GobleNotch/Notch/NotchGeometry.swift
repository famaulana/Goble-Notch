import AppKit

/// Everything about where the notch sits on one screen. Pure value, rebuilt on screen change.
/// All rects are in global screen coordinates (origin bottom-left) unless noted.
struct NotchGeometry: Equatable {
    let screenID: CGDirectDisplayID
    let screenFrame: CGRect
    /// True when the screen has a hardware notch.
    let hasNotch: Bool
    /// Closed body: the hardware notch, or the virtual pill on non-notch screens.
    let closedSize: CGSize
    let menuBarHeight: CGFloat

    /// Fixed panel frame, sized ONCE for the tallest open page plus overshoot room.
    /// Never changes while animating (no per-frame setFrame).
    var panelFrame: CGRect {
        let w = Tokens.Size.openWidth + 2 * (Tokens.Radius.shoulder + Tokens.Size.overshootMargin)
        let h = Tokens.Size.maxOpenHeight + Tokens.Size.overshootMargin * 2
        return CGRect(x: screenFrame.midX - w / 2, y: screenFrame.maxY - h, width: w, height: h)
    }

    /// Closed notch plus ears; hovering here opens the notch.
    var closedHitRect: CGRect {
        let w = closedSize.width + 2 * Tokens.Size.earWidth
        let h = max(closedSize.height, menuBarHeight)
        return CGRect(x: screenFrame.midX - w / 2, y: screenFrame.maxY - h - 2, width: w, height: h + 2)
    }

    func openHitRect(height: CGFloat) -> CGRect {
        let w = Tokens.Size.openWidth
        return CGRect(x: screenFrame.midX - w / 2, y: screenFrame.maxY - height, width: w, height: height)
    }

    /// While dragging a file, entering this band below the notch turns it into a drop target.
    var dragActivationRect: CGRect {
        let w = Tokens.Size.openWidth + 80
        let h = Tokens.Size.openHeight + 40
        return CGRect(x: screenFrame.midX - w / 2, y: screenFrame.maxY - h, width: w, height: h)
    }

    /// Converts a global point to the panel's top-left-origin SwiftUI space.
    func localPoint(_ p: CGPoint) -> CGPoint {
        let f = panelFrame
        return CGPoint(x: p.x - f.minX, y: f.maxY - p.y)
    }

    @MainActor
    static func make(for screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let notchHeight = screen.safeAreaInsets.top
        // visibleFrame excludes the menu bar unless it auto-hides.
        let reserved = frame.maxY - screen.visibleFrame.maxY
        let menuBar = reserved > 0 ? reserved : NSStatusBar.system.thickness

        if notchHeight > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            return NotchGeometry(screenID: id, screenFrame: frame, hasNotch: true,
                                 closedSize: CGSize(width: width, height: notchHeight), menuBarHeight: menuBar)
        }
        // Virtual notch: a pill centered in the menu bar, same height as the menu bar.
        return NotchGeometry(screenID: id, screenFrame: frame, hasNotch: false,
                             closedSize: CGSize(width: Tokens.Size.virtualNotchWidth,
                                                height: max(menuBar, Tokens.Size.virtualNotchHeightFallback)),
                             menuBarHeight: menuBar)
    }
}
