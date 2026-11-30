import SwiftUI

/// Single source of truth for the look in design-glass-layout.md.
/// Change values here, never as literals in views.
enum Tokens {
    enum Color {
        /// Closed notch + ears: pure black so it fuses with the camera housing.
        static let anchor = SwiftUI.Color.black
        static let text = SwiftUI.Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255)
        static let textSecondary = SwiftUI.Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)
        static let textTertiary = SwiftUI.Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)

        /// Smoked glass tint (rgba(14,14,22,.42)) and the darker top (rgba(8,8,14,.6)).
        static let smokedTint = SwiftUI.Color(red: 14 / 255, green: 14 / 255, blue: 22 / 255).opacity(0.42)
        static let smokedTintTop = SwiftUI.Color(red: 8 / 255, green: 8 / 255, blue: 14 / 255).opacity(0.6)
        /// Solid fallback when Reduce Transparency is on or glass is disabled.
        static let solidBody = SwiftUI.Color(red: 10 / 255, green: 10 / 255, blue: 14 / 255)

        static let accentGreen = SwiftUI.Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255) // progress ring
        static let accentBlue = SwiftUI.Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)  // today / selected / hovered zone
        static let accentPink = SwiftUI.Color(red: 0xFF / 255, green: 0x37 / 255, blue: 0xC7 / 255)  // lens hover glow
        static let meetingDot = SwiftUI.Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)

        /// Glass-on-glass inner card (Today page).
        static let cardFill = SwiftUI.Color.white.opacity(0.07)
        static let cardRing = SwiftUI.Color.white.opacity(0.08)
        static let cardHighlight = SwiftUI.Color.white.opacity(0.16)
        static let hoverCircle = SwiftUI.Color.white.opacity(0.10)
    }

    enum Size {
        static let openWidth: CGFloat = 600
        static let openHeight: CGFloat = 236
        static let openHeightTall: CGFloat = 300  // Mirror needs a taller preview
        static let maxOpenHeight: CGFloat = 300   // panel is sized for the tallest page, once

        static let earWidth: CGFloat = Closed.earWidth
        static let virtualNotchWidth: CGFloat = 190
        static let virtualNotchHeightFallback: CGFloat = 24

        static let headerHeight: CGFloat = Open.headerHeight
        static let pageDotsHeight: CGFloat = Open.dotsHeight
        static let contentInset: CGFloat = Open.sideInset

        static let lensBubble: CGFloat = 92
        static let lensMaxOnScreen = 6

        /// Extra transparent margin around the shape so springs can overshoot without clipping.
        static let overshootMargin: CGFloat = 24
    }

    enum Radius {
        static let closedBottom: CGFloat = Closed.bottomRadius
        static let openBottom: CGFloat = 32
        static let shoulder: CGFloat = 10       // concave shoulder where the shape meets the screen edge
        static let card: CGFloat = 16
        static let floatingPill: CGFloat = 22
    }

    /// 4-pt spacing scale. Every padding/gap in the app is one of these.
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    /// Closed notch. Height is ALWAYS the hardware notch height (or menu-bar height on
    /// the virtual pill); nothing spans the full width below it. Only Pip's chin dips under.
    enum Closed {
        /// Width added on each side when a feature owns the ears (includes the corner).
        static let earWidth: CGFloat = 64
        /// Ear content → outer edge of the shape (clears the bottom corner radius).
        static let earOuterInset: CGFloat = 14
        /// Ear content → hardware notch edge (camera housing).
        static let earInnerInset: CGFloat = Spacing.s
        /// Album art / thumbnail in an ear.
        static let earGlyph: CGFloat = 18
        static let earGlyphRadius: CGFloat = 4
        static let earFont = Font.system(size: 11, weight: .semibold).monospacedDigit()
        static let bottomRadius: CGFloat = 10
        static let shoulder: CGFloat = 6

        /// Pip's chin: a small tab under the centre only.
        static let chinWidth: CGFloat = 36
        static let chinHeight: CGFloat = 13
        static let chinRadius: CGFloat = 6.5
        /// Concave fillet where the chin meets the notch's bottom edge.
        static let chinFillet: CGFloat = 4
        static let petSize: CGFloat = 10
    }

    /// The pet beside the closed notch: on the menu bar, LEFT of the notch shape, outside it.
    enum Pet {
        /// Sprite height on the menu bar (view is 1.35× tall for hop/"z" headroom).
        static let menuBarSize: CGFloat = 21      // sprite height; 1.5 pt per pixel
        /// Strip it walks in, left of the shape.
        static let walkWidth: CGFloat = 84
        /// Gap between the strip and the notch shape's outer edge.
        static let gapToNotch: CGFloat = Spacing.s
        /// Play page size.
        static let pageSize: CGFloat = 56        // 4 pt per pixel
    }

    /// Open body layout (600 × 236).
    ///   notch height + 2 → header 30 → content (sideInset 24, rows gap 12) → dots 14 + 10 bottom
    enum Open {
        static let headerGapBelowNotch: CGFloat = Spacing.xxs
        static let headerTopNoNotch: CGFloat = Spacing.s
        static let headerHeight: CGFloat = 30
        static let sideInset: CGFloat = Spacing.xl
        static let rowGap: CGFloat = Spacing.m
        static let dotsHeight: CGFloat = 14
        static let dotsBottom: CGFloat = Spacing.s
        /// Chevrons fill the side insets, vertically centred on the content area.
        static let chevronWidth: CGFloat = 20

        // Vertical rhythm of a page: header → 8 → content → 6 → dots.
        static let contentTop: CGFloat = Spacing.s
        static let contentBottom: CGFloat = 6

        /// Every page's top row (section label + actions): fixed height so pages line up.
        static let sectionBarHeight: CGFloat = 24
        /// Label row → content below it.
        static let sectionGap: CGFloat = Spacing.s
        /// Between cards / tiles / list rows.
        static let cardGap: CGFloat = Spacing.s
        static let tileGap: CGFloat = Spacing.m
        static let cardPadding: CGFloat = Spacing.m
        static let rowHeight: CGFloat = 28
        /// Minimum clickable area for any icon control (the visible circle can be smaller).
        static let minHit: CGFloat = 28
    }

    enum Glass {
        static let blurRadius: CGFloat = 38       // 36–40 pt
        static let saturation: CGFloat = 1.6
        static let solidTop: CGFloat = 30         // pure black band under the menu bar
        static let fadeEnd: CGFloat = 100         // fully glass by here
        static let edgeMaxOpacity: Double = 0.35
        static let topHighlightOpacity: Double = 0.28
        static let lensCenterTint: Double = 0.03
    }

    enum Typography {
        static let pageTitle = Font.system(size: 13, weight: .semibold)
        static let headerDate = Font.system(size: 12, weight: .medium).monospacedDigit()
        static let headerTime = Font.system(size: 13, weight: .bold).monospacedDigit()
        static let title = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13, weight: .regular)
        static let caption = Font.system(size: 11, weight: .medium)
        static let sectionLabel = Font.system(size: 10, weight: .semibold) // "THIS WEEK", "SHELF"
        static let timecode = Font.system(size: 11, weight: .medium).monospacedDigit()
    }
}
