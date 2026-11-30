# Goble Notch — Performance Rules

Target: **idle ≈ 0 % CPU, < 40 MB RAM, 120 Hz animation with zero hitches, binary < 4 MB, zero third-party dependencies.**

## 1. UI architecture: AppKit for windows, SwiftUI for content
| Rule | Code |
|---|---|
| Window = `NSPanel` `[.borderless, .nonactivatingPanel]`, never steals focus | `Notch/NotchPanel.swift` |
| Content = SwiftUI in `NSHostingView`, `sizingOptions = []` | `NotchHostingView` |
| `acceptsFirstMouse = true` → one click works while the panel isn't key | `NotchHostingView` |
| Plain `NSApplication` entry point, no SwiftUI `App` scene | `App/AppDelegate.swift` |
| Panel is fixed at the tallest open size; only the shape inside animates. **No per-frame `setFrame`.** Transparent margins are click-through via `ignoresMouseEvents`, toggled only on change | `NotchGeometry.panelFrame`, `NotchViewModel.setInteractive` |
| One global + one local mouse monitor for the whole app (hover, drag, shake) | `Notch/PointerMonitor.swift` |
| `@Observable` everywhere (per-property tracking), state published only on real change | all models |

## 2. Background work
| Rule | Code |
|---|---|
| Heavy work off-main, max 2 jobs (`ConcurrencyLimiter`) | `FileActionRunner.run` |
| Images: ImageIO only, `ShouldCache = false`, decode at target size via `CreateThumbnailAtIndex`; never `NSImage` for processing | `ImageCompressor` |
| Video: `AVAssetExportSession` HEVC → Media Engine | `VideoCompressor` |
| PDF: PDFKit `saveImagesAsJPEG` / `optimizeImagesForScreen` | `PDFCompressor` |
| OCR / cut-out: Vision on-device | `VisionTools` |
| Thumbnails: `QLThumbnailGenerator` at display size | `ShelfItem.loadThumbnail` |
| Outputs kept only if smaller; originals never overwritten | `OutputLocation` |
| Encoders that aren't system frameworks (pngquant, ffmpeg) → XPC helper | plan, track 2 |

## 3. 120 Hz animation with glass
- One spring family (`Animation.notch` etc.), interruptible.
- `NotchShape` is animatable → morph, never crossfade.
- **Glass rule (revised 30 Nov 2026):** the blur is drawn by SwiftUI *in* the animated `NotchShape` (`.glassEffect(in:)` on macOS 26+, `.ultraThinMaterial` before). The earlier AppKit blur view + SwiftUI mask could stay Mirror-tall after the body shrank. Check Animation Hitches after this change; if the open spring hitches, turn on `deferGlassUntilSettled`. The black anchor fade is a cheap gradient on top.
- Fallback if Instruments shows hitches: `deferGlassUntilSettled` (black while the spring runs, blur after).
- ≤ ~6 glass views on screen at once; lens shader only while bubbles are visible.
- `hasShadow = false` on panels; shadows only on small fixed-size floating pieces.
- Page content is built only while open and visible; closed = one shape + tiny ears.
- 180 ms close grace prevents flicker.

## 4. Size & build
`LSUIElement = YES` · arm64 only · Release: whole-module, `-O` (or `-Osize`), thin LTO, dead-code stripping, strip all, dSYM separate, reflection metadata off · zero SPM packages (adding one needs a written reason + `scripts/size-report.sh`).

## 5. Per-feature rules
| Feature | Rule |
|---|---|
| Mirror | Session starts on appear, **stops on disappear** (camera light off when the notch closes); preview layer, never frames through SwiftUI; mic meter throttled to 15 Hz |
| Music | Distributed notifications (event-driven); position extrapolated, not polled; waveform paused when not playing |
| Calendar | Fetch on open (≤ 1/min) + `EKEventStoreChanged`; one scheduled wake-up for the meeting ear |
| Play | Canvas + `TimelineView` ≤ 30 fps, paused when hidden; the closed-notch chin shows a **still frame** |
| Apps | Icons cached once at 32 pt; `shortcuts list` read lazily |
| Menu bar | AppKit only; AX scan only when the bar opens |
| Shake-to-Act | Uses the shared `PointerMonitor`; panel created once and reused |
| Clipboard | The only periodic check: `changeCount` every 0.75 s with 0.5 s leeway (OS coalesces it), thumbnails only in memory |

## 6. Profiling checklist (every release)
1. **Activity Monitor**, idle 5 min (notch closed, Pip napping): CPU ≈ 0.0 %, Energy Impact ~0, memory < 40 MB.
2. **Instruments → Animation Hitches**: open/close 20× fast on every page; target zero hitches.
3. **Instruments → Time Profiler** while compressing 10 photos + 1 video: main thread < 5 %.
4. **Instruments → Allocations** on a 48 MP photo: peak + < 100 MB.
5. **Focus:** type in TextEdit, hover and drop on the notch → the caret stays in TextEdit.
6. **Camera:** open/close Mirror 20× → light always off after close.
7. `scripts/size-report.sh` passes; `otool -L` lists only system libraries.
