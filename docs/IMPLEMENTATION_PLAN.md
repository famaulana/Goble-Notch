# Goble Notch — Implementation Plan

Every feature has the **same priority**. There's no MVP order: once the shared foundation (Phase 0) is in, all thirteen feature tracks run in parallel. They use the same module contract, design tokens and motion. Each track is done when its acceptance list and perf budget pass.

Status legend: ✅ in the skeleton · 🟡 skeleton exists, needs finishing · ⬜ not started

---

## How every feature is built (the contract)

| Rule | Where |
|---|---|
| One `@Observable @MainActor` model per feature, conforming to `NotchFeature` | `Core/Feature.swift` |
| `start()` registers observers only: **no timers, no polling** (the one exception is Clipboard, see track 10) | each `*Service/*Store` |
| `pageWillAppear()` starts camera/fetch/animation; `pageDidDisappear()` stops **everything** it started | `NotchViewModel.setPresentation/select` calls these |
| A feature that wants the closed ears returns an `EarState` with its priority; the shell picks the highest | `AppEnvironment.currentEar` |
| Views read only tokens (`Tokens.*`), springs (`Animation.notch/.page/.zonePop/.bud/.notchQuick`), shared components | `DesignSystem/` |
| Heavy work goes off-main through `ConcurrencyLimiter` (2 jobs max) | `CompressionService.limiter` |
| Each page view is built only while visible (the pager holds one page) | `OpenBodyView.pageView` |
| Never add SwiftUI `.onDrop` inside the notch: drops go through the AppKit `NotchDropTargetView` | `NotchWindowController` |

**Adding a feature** = 1 model file + 1 page view + 1 line in `AppEnvironment` (property + `allFeatures`) + 1 case in `PageID` (if it has a page).

---

## Phase 0 — Shared foundation (blocks every track)

| Item | Status | Acceptance |
|---|---|---|
| XcodeGen project, arm64 by default (separate x86_64 Intel release build), macOS 14+, zero packages, size-report script | ✅ | `scripts/bootstrap.sh` opens Xcode; `scripts/size-report.sh` passes with a binary < 4 MB |
| Non-activating `NotchPanel`, fixed frame, click-through outside the shape | ✅ | Typing in TextEdit while hovering/clicking the notch never loses the caret |
| `NotchGeometry`: hardware notch + virtual pill, multi-display, screen-change rebuild | ✅ | Correct on a 14"/16" MBP, a MacBook Air M1, and an external display; survives lid close and plug/unplug |
| One `PointerMonitor` (hover, file drag, shake source) | ✅ | Only 1 global + 1 local monitor in the app (`grep addGlobalMonitor`; the Esc monitor exists only while bubbles show) |
| `NotchViewModel` state machine: closed / open / dropTarget, 180 ms close grace, hover delay | ✅ | No flicker when the cursor grazes the edge 20× fast |
| Design tokens, `NotchShape` (animatable, concave shoulders), smoked glass, anchor fade, lens glass, Metal rim shader | ✅ | Matches the mockup canvas side by side (screenshots in PR) |
| Motion system (one spring, Reduce Motion fallback), haptics | ✅ | Reduce Motion → no scale/bounce anywhere; Reduce Transparency → solid body |
| Ears + page pager + header + page dots + chevrons + trackpad swipe | ✅ | Swipe, dots, chevrons and drag all change page with a horizontal slide; body resizes only for Mirror |
| Settings window, launch at login, ⌥⌘Space hotkey, status item | ✅ | All settings persist across relaunch |
| **First compile + fix pass** | ✅ builds on macOS 27 Golden Gate (30 Nov 2026) | Builds warning-light on Xcode 26 (macOS 26 SDK) *and* Xcode 16 (the `#if compiler(>=6.2)` paths) |
| Unit tests: shake detector, action catalog, output naming, ear priority | ✅ | `⌘U` green |

---

## Parallel feature tracks

Each track lists **design**, **finish list**, **perf budget** and **acceptance**. Budgets add up to the global target: idle ≈ 0 % CPU, < 40 MB RAM, 120 Hz with zero hitches.

### 1. Shelf (+ AirDrop)
- **Design:** Shelf page = thumbnails in a row, name truncated in the middle, before → after size in green for action outputs; Today page right card = count · size, 4 stacked thumbs, Compress all / AirDrop. Ear: left = last thumbnail, right = count.
- **Done:** 🟡 `ShelfStore`, `ShelfPage`, QuickLook thumbs, drag out, AirDrop, context menu.
- **Finish:** persist the shelf across relaunch (bookmarks), multi-select + drag several out, "drag-out pill" floating glass (left zone) while dragging out, named shelves (later).
- **Budget:** thumbnails at 56 pt @2x only; 0 CPU idle.
- **Accept:** drop 20 files → all thumbs < 1 s; drag back into Mail/Finder works; AirDrop sheet appears.

### 2. Compression & conversion engine
- **Design:** Compressing → left ear file icon, right ear ring + %; header ring + green % live indicator; toast "Saved 12.4 MB".
- **Done:** 🟡 ImageIO (JPEG/HEIC/WebP/AVIF, downscale, EXIF orientation), AVFoundation (HEVC, MP4, mute, 2×, GIF), PDFKit (compress, merge), Vision (OCR → clipboard, subject cut-out), `ditto` zip, "only keep if smaller", never overwrite.
- **Smart image engine (30 Nov 2026, TinyPNG-style):** `SmartImage` + `Quantizer` + `PNGWriter`. PNG → 256-colour median-cut palette + damped Floyd–Steinberg dithering, alpha kept via tRNS, own indexed-PNG encoder (ImageIO can't write palette PNGs with alpha); kept only if SSIM stays ≥ target, else lossless re-encode. JPEG/HEIC → binary search for the lowest quality whose SSIM ≥ target on a 1024 px proxy, then one full-size encode, metadata stripped. Levels: Best (SSIM 0.992) / Balanced (0.982, default) / Smallest (0.968, also ⌥). Optional Homebrew boosters used automatically when installed: pngquant (GPL, separate process), oxipng (MIT), mozjpeg cjpeg (BSD-style).
- **Convert to… (30 Nov 2026):** `Converter` + `ConvertFormat`. Images → JPG / PNG / HEIC / WebP / TIFF / PDF (several images → one PDF); PDF → PNG / JPG (every page, 200 dpi; multi-page → a folder) / TXT; video → MP4 / MOV / GIF / M4A (audio only); audio → M4A / WAV; text documents (txt, rtf, doc, docx, odt, html) ↔ TXT / RTF / HTML / DOCX via `textutil`, and → PDF. Offered from the notch's **Convert** zone (a format picker appears when there's more than one choice), Shake-to-Act bubbles (toggle per type in Settings), and Shelf right-click → Convert to. JPG flattens transparency onto white.
- **Finish:** target-size presets ("< 10 MB for WhatsApp", "1080 px for Instagram") by binary-searching quality; cancel a job from the ear; PNG quantization (pngquant-class) inside an **XPC helper** if size wins justify it; WebP/AVIF encode availability check per macOS version (falls back with a toast).
- **Budget:** main thread < 5 % while compressing 10 photos + 1 video; peak memory +100 MB max on a 48 MP photo.
- **Accept:** profiling checklist §6 items 3–4 pass; originals are byte-identical afterwards.

### 3. Shake-to-Act (signature)
- **Design:** clear lens bubbles 92 pt in a gentle arc above the cursor, staggered pop (`zonePop`), hovered = blue tint + pink glow at the bottom inner edge + 1.12× + haptic, modifier hint capsule (⌥ / ⇧ / Esc). Max 6 bubbles.
- **Done:** 🟡 `ShakeDetector` (tested), context-aware `FileActionCatalog`, `ShakeToActController` with drop-target panel, hover hit-testing, Esc (with Accessibility), per-app exclusion.
- **Finish:** ghost-copy trail behind the cursor (3 fading thumbnails, only while shaking); user presets as extra bubbles; "drag toward the notch opens the same zones inside the notch" is done (`NotchDropModeView`). Tune thresholds with 5 people.
- **Lens refraction note:** bending *other apps'* pixels is only possible with the system `.glassEffect(.clear)` on macOS 26. The Metal `lensRim` shader can only distort our own layer, so it does the rim + colour fringe. macOS 14/15 get the frosted fallback (as decided).
- **Budget:** shader runs only while bubbles are visible; panel created once and reused.
- **Accept:** 0 false triggers in 50 normal drags (window moves, text drags, Finder rubber-band); shake triggers ≥ 9/10 on purpose.

### 4. Music (Now Playing)
- **Design:** Music page = 96 pt art (morphs from the left ear with `matchedGeometryEffect`), title, artist · album, scrubber with times, ⏮ ⏯ ⏭. Ear: left art, right waveform.
- **Done:** 🟡 Event-driven Apple Music + Spotify via distributed notifications, artwork via AppleScript, controls, seek, extrapolated position (no polling).
- **Finish:** *other players* (Safari/Chrome/YouTube, Podcasts): macOS 15.4+ blocks MediaRemote for third parties. Ship a `NowPlayingSource` adapter based on the MediaRemoteAdapter approach (helper run via `/usr/bin/perl`, as Boring Notch does). Check its license first. Also: volume, AirPlay route button, album-colour tint on the glass.
- **Budget:** waveform `TimelineView` paused when not playing; artwork downsampled to 160 px.
- **Accept:** play/pause from Music and Spotify reflects in < 300 ms; CPU 0 % while paused.

### 5. Calendar (Today page)
- **Design:** "This week" strip with today in a blue circle and event dots, next event with calendar colour bar and "in 22 min"; meeting ear = orange dot + "in 8 min" when < 15 min.
- **Done:** 🟡 EventKit full access, cached fetch (≤ 1/min) + `EKEventStoreChanged`, single scheduled wake-up for the meeting ear. **Interactive (30 Nov 2026):** tap a day → its events; click an event → opens in Calendar; **Join** button for Zoom / Meet / Teams / Webex links found in URL, location or notes; **quick add** in plain words ("Lunch with Andi tomorrow 12", parsed by NSDataDetector); **Reminders card** (due today/overdue, tick to complete, quick add). Text fields hold the notch open while focused.
- **Finish:** edit/delete from the notch, multiple calendars filter, reminders due-time chips.
- **Budget:** no fetch on hover, only on open/change.
- **Accept:** new event in Calendar.app appears without reopening; ear appears exactly at T-15.

### 6. Mirror (+ mic check)
- **Design:** taller page (300 pt); rounded preview 300×170, mic meter 12 segments, camera picker, mirror toggle; live indicator = green dot while the camera is on.
- **Done:** 🟡 `AVCaptureSession` start on appear / stop on disappear (race-guarded), preview layer (no frames through SwiftUI), mic RMS meter throttled to 15 Hz.
- **Finish:** zoom/framing slider, light check (exposure warning), notch-click quick mirror, "Snap" still.
- **Budget:** camera light off within 0.5 s of closing; `.medium` preset.
- **Accept:** open → close 20× never leaves the camera light on.

### 7. Apps & Shortcuts
- **Design:** 7-column icon grid, labels, springy hover, + tile; Shortcuts chips row.
- **Done:** 🟡 pinned apps (persisted), icon cache at 32 pt, launch, add via open panel, remove; `shortcuts list/run`.
- **Finish:** drag to reorder, per-app hotkeys, "recent apps" row (optional).
- **Budget:** icons loaded once; `shortcuts list` only the first time the page opens.
- **Accept:** launching from the notch never steals focus from the notch until the app opens.

### 8. Play (Pip + mini game)
- **Design (updated 30 Nov 2026):** the pet lives on the menu bar **left of the closed notch, outside the black shape** (no chin under the notch). Idle → still napping frame next to the notch; something live → walks left ↔ right in an 84 pt strip, facing its direction; hidden while the notch is open. **Always on notch Macs**, optional on the virtual notch. **Original pixel-art pets in desk-pet style** (16×14 px sprites as text, crisp at 1.5 pt/px on the menu bar and 4 pt/px on the Play page): **7 species** (Pip, Cat, Dog, Fox, Bunny, Chick, Frog), **10 palette colours + any colour**. Picked on the Play page (🎨) or Settings → Look. The sprites are drawn from scratch, not copied from vscode-pets, whose art has no stated license. The canvas keeps headroom so jumps/ears/"z" are never clipped. Play page = **playground with throw-the-ball**: click to toss or drag-release to throw; the ball has gravity, bounces and friction; the pet chases it, carries it back and celebrates (fetch counter). Plus feed / pet, needs bars, and the "Runner" mini game with the same sprite.
- **Done:** 🟡 `PlayEngine` (timestamp-based needs, no timers), `PixelPet` (sprite sheets + cached paths), `PetSpriteView` (menu bar, still frame when idle), `PetPlayground` + `FetchWorld` (ball physics + chase/carry brain), `PetPicker`, `RunnerGame`.
- **Finish:** Pip reacts to events (cheers when compression saves space, peeks when a file is dragged), more toys (frisbee, yarn), multiple pets at once, skins.
- **Budget:** idle pet = static frame (0 % CPU); awake menu-bar pet ≤ 15 fps only while music/compression/timer is live; full animation only on the visible Play page.
- **Accept:** Activity Monitor shows 0.0 % for 5 min with the notch closed and Pip napping.

### 9. Menu bar hiding
> **Status (30 Nov 2026, tested on macOS 27 Golden Gate):** macOS 27 renders the whole menu bar as one window and adds a native overflow arrow + System Settings → Menu Bar toggles. The separator trick (and Ice / Hidden Bar / Bartender) no longer hides anything there. Goble Notch now **skips the separator on macOS 27+** and links to the system setting; the separator still works on 14–26. Next: test whether the AX-based "Show Hidden Icons" glass bar can still list and press items on 27; otherwise this track becomes "macOS 14–26 only".

- **Design:** ‹ separator; on notch Macs, the hidden-icons smoked-glass bar drops under the notch's right side; on non-notch Macs the virtual pill is glass all the way.
- **Done:** 🟡 separator collapse (Hidden Bar technique, no permissions), AX enumeration of `AXExtrasMenuBar` items that are off-screen or behind the notch, bar with app icons, AXPress to open.
- **Finish:** real item glyphs in the bar (needs Screen Recording; optional), re-collapse on menu close (AX observer instead of the 8 s timeout), "always hidden" section, search. **Highest-risk track:** test on macOS 26 Tahoe first; study Ice/Thaw (GPL-3.0, so read for approach, don't copy code).
- **Budget:** AX scan only when the bar opens.
- **Accept:** icons behind the notch on a 14" MBP are reachable in ≤ 2 clicks.

### 10. Clipboard history (Win+V style, with images)
- **Design (decided 30 Nov 2026):** its **own page** (after Shelf). **⌥⌘V** opens the notch straight onto it, *pinned* (doesn't close on hover-out) with keyboard focus: ←/→ or 1–9 pick, Return / ⌘V / click pastes into the app you were in, and the notch **hides by itself after pasting**. Esc, clicking outside, or ⌥⌘V again also close it. Glass-on-glass tiles with a blue selection ring.
- **Done:** 🟡 own page + ⌥⌘V pinned open + keyboard + auto-paste (posts ⌘V with Accessibility; without it, copies and shows "press ⌘V") + auto-hide; change-count check every 0.75 s with 0.5 s leeway (NSPasteboard has no notification; this is the standard, near-free approach), skips password-manager types, images saved to Caches as PNG with 128 px thumbs, limit + clear.
- **Finish:** type-to-search, pin items, customizable shortcut, smart detection (colour, JSON, JWT, links, mask API keys, as DropCove does).
- **Budget:** memory = thumbnails only.
- **Accept:** copying a password from 1Password never appears in history.

### 11. Smart status + Focus timer (header slot)
- **Design (decided 30 Nov 2026, instead of battery, which macOS already shows):** the header's status slot shows the one most useful live thing: running job (green ring + %) → focus timer (blue ring draining + time left) → next meeting within 60 min (orange ring filling + "in 22m") → otherwise a quiet timer glyph. Click it for focus presets 5/15/25/50 min, +5 min, Stop. While a timer runs and the notch is closed, the ears show ⏱ + "12m" (priority: below music, above meeting). Finish: Glass sound + haptic + toast.
- **Done:** 🟡 `FocusTimer` (one sleep to the next visible change, no ticking timer), `SmartStatus`.
- **Finish:** pause/resume, Do Not Disturb (Focus mode) toggle while running via Shortcuts, daily focus total on the Today page.
- **Budget:** header ticks 1/s only while the notch is open; ear text updates once a minute (per second only in the last minute).
- **Accept:** a 25 min timer ends within ±1 s; 0 % CPU while closed apart from the minute updates.

### 12. Widgets page (added 30 Nov 2026)
- **Design:** a page after Today with four glass cards: **Weather** (city, now, H/L, next 3 hours; Open-Meteo, free, no key; city from Settings or one CoreLocation fix) · **System** (CPU % + 30 s sparkline, memory used, network ↓/↑) · **Notes** (scratchpad, autosaved) · **Color picker** (system loupe, HEX copied, 6 recent swatches).
- **Done:** 🟡 `WidgetsHub` (page lifecycle), `WeatherService`, `SystemStats` (Mach host stats + getifaddrs), `NotesStore`, `ColorPickerStore`, `WidgetsPage`.
- **Budget:** weather fetched only on page open and when older than 30 min; system stats sampled 1×/s **only while the page is visible**; notes saved with a 0.5 s debounce.
- **Next candidates from competitors we don't have yet:** volume/brightness HUD replacement (Boring Notch, Alcove), notification mirroring (Boring Notch, Alcove), web shortcuts (NotchNest), charging live activity in the ears.

### 13. Clarity & customization (added 30 Nov 2026)
- **Help:** every icon button has a hover tooltip; **?** in the header opens a help card for the current page (what it's for + 2–4 how-to tips); the card also appears **once, the first time** each page is opened (Settings → Pages → toggle / "Show all tips again").
- **Settings window** rebuilt as a sidebar with 10 sections; every option has a one-line explanation:
  - General: hover open + delay, **Open on** (last page or a fixed page), displays, non-notch mode, haptics, **Reset all**
  - Pages: **drag to reorder**, switch pages off, page descriptions, tips on/off
  - Look & Motion: glass on/off, **glass darkness**, **Liquid motion Off / Subtle / Full**, blur-after-open, pet picker
  - Live Activities: choose what may take the ears (jobs, music, timer, meeting, shelf), priority = list order
  - Widgets: **choose + reorder cards**, Today's right card (Reminders / Shelf summary), weather city / °F
  - Shake-to-Act: sensitivity, **per-file-type bubble toggles**, excluded apps
  - Compression, Clipboard, **Shortcuts (record your own keys)**, Menu Bar (OS-specific tutorial)

---

## Plugins (idea, to discuss later)
Your idea: per-app **plugins** the user downloads, which may install packages from Homebrew (or elsewhere) that Goble Notch then uses. **Apple Music is the built-in default.**
- The code seam exists: `NowPlayingProvider` (Music). Apple Music is built in; Spotify is bundled for now and is the first candidate to become a plugin.
- The same pattern would fit compression encoders (pngquant / ffmpeg via brew → XPC helper), extra Shake-to-Act actions and mini games.
- Open questions for that talk: plugin format (signed bundle vs script manifest), sandboxing/trust for brew-installed binaries, where the catalogue lives, update flow.

---

## Phase 2 — Integration & polish (all tracks together)

1. **Ear arbitration** under real load: compression + music + meeting at once shows compression; finishing it falls back smoothly.
2. **Morph polish:** ear → page `matchedGeometryEffect` for album art; glass droplet merge/split for toasts with `GlassEffectContainer` + `glassEffectID` (macOS 26).
3. **Animation hitches:** Instruments → Animation Hitches, open/close 20× fast on every page. If hitches → turn on `deferGlassUntilSettled` by default on M1.
4. **Accessibility:** VoiceOver labels on every control (done for most), keyboard: ←/→ pages, Esc closes.
5. **Onboarding:** first-run sheet asking for permissions *only when a feature needs them* (Calendar, Camera, Accessibility, Automation).

## Phase 3 — Release
- Developer ID signing + notarization (`xcrun notarytool`), Sparkle-free updates (simple JSON check, or add Sparkle with a written reason as the one dependency).
- Profiling checklist (docs/PERFORMANCE.md §6) on every release.
- Test matrix: notch MBP + non-notch Mac (or clamshell + external) × macOS 14 and 26.

---

## Decisions
**Made (30 Nov 2026)**
1. Pet: always visible on notch Macs, on the menu bar left of the notch; optional on the virtual notch; user picks species + colour.
2. Clipboard: its own page, ⌥⌘V opens it, hides after paste.
3. Header status: no battery (macOS has it) → Smart status + Focus timer (track 11).
4. Other players: handled by the future plugin system; Apple Music built in (see Plugins).

5. **Open source, with possible micro-payments for specific features** (30 Nov 2026). Direction: *open core*. The app is open source; paid features ship as separate closed plugins through the plugin system. The exact license is still to pick (see "Licensing" below).

**Still open**
6. Plugin system design (see Plugins).
7. Core license: MPL-2.0 (leaning) vs GPL-3.0 vs MIT.

## Licensing notes (open core + paid plugins)
- **Keep the core clean-room.** Don't copy code from Boring Notch (GPL-3.0 now, earlier CC BY-NC-ND) or Ice/Thaw (GPL-3.0). Reading them for ideas is fine. The current skeleton contains none of their code.
- **MPL-2.0 (leaning):** copyleft only per file. Changes to Goble Notch's own files must stay open, but closed paid plugins can sit next to them legally. Forks can't quietly close the core.
- **GPL-3.0:** strongest protection against closed clones. Paid in-process plugins become a legal grey area; they'd need to run as separate processes (XPC/helper). Contributors' code is GPL too, so selling would need a CLA.
- **MIT/Apache-2.0:** simplest, but anyone can fork it and sell a closed version.
- Whatever the license: a CLA or DCO for outside contributors, if paid builds may ever include their code.
- Paid plugins: signed bundles, licence key check offline-first; a merchant of record such as Paddle or Lemon Squeezy handles tax and payouts.
