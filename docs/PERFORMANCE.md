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
`LSUIElement = YES` · arm64 by default; Intel ships as a separate x86_64-only DMG (`GobleNotch-<v>-Intel.dmg`), so neither download carries the other slice (archived binary in the 1.1.0 DMGs: arm64 2.75 MB / 2 749 008 B, x86_64 2.81 MB / 2 812 816 B, both well under the 4 MB budget) · Release: whole-module, `-Osize`, thin LTO, dead-code stripping, strip all, dSYM separate, reflection metadata **kept** (SwiftUI needs it) · zero SPM packages (adding one needs a written reason + `scripts/size-report.sh`).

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

## 7. Lightweight pass (Dec 2026)
Same features and behaviour; less work at launch, fewer wake-ups, smaller footprint.

- **Launch:** `AppEnvironment.start()` starts only the pointer monitor; AppDelegate then builds the notch panels and status item. Feature start-up (EventKit, Notification Center probe, Agent server, automations, sync, app list, Shake-to-Act, update checker) runs one main-queue turn later. `NSUpdateDynamicServices()` is deferred the same way (the services provider is still set synchronously).
- **Lazy objects:** `EKEventStore` (created on first fetch/access request; `EKEventStoreChanged` observed only once Calendar or Reminders access exists, refetch debounced 1 s), `AVCaptureSession` (first Mirror use), `CLLocationManager` (first location need), and the Widgets models (weather, stats, notes file read, colour picker). The weather auth callback only refetches on a transition to "authorized" while a location request is pending or the Widgets page is open, so there is no weather/location fetch at launch.
- **Off main:** the Notification Center DB probe (`maxRecordID`) runs once per candidate path on a utility task; a generation token drops stale results.
- **Wake-ups/CPU:** the clipboard timer isn't created when the clipboard is off; the header status (`SmartStatus`) ticks once a second only for the focus timer or the final hour before a meeting, otherwise it renders once; Shake-to-Act ignores plain mouse moves; `currentEar` (walks every feature) is computed once per frame in `NotchRootView` and once per hover event.
- **Memory:** System Now Playing artwork is decoded straight to a ≤ 320 px ImageIO thumbnail; `downsampled(to:)` draws with CoreGraphics into a 2× bitmap (no `lockFocus`); lyrics memory cache is an LRU of 20 (disk cache unchanged); the Settings window's view tree is released on close (section and frame restored on reopen); the Permissions pane reuses one `CLLocationManager`; `NSDataDetector` for meeting links is built once.
- **Size (Release, arm64):** binary 2 989 080 → 2 678 232 B (−10.4 %), `__TEXT` 2 523 136 → 2 211 840 B, bundle 3 400 → 3 096 KB. `-dead_strip_dylibs` was tried and dropped: it removed nothing (53 load commands either way).
