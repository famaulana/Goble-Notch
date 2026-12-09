# Changelog

## 1.0.0 — 2026-11-30

First release. Apple Silicon, macOS 14+.

**Built to avoid what makes people uninstall notch apps**
- Battery: idle ≈ 0 % CPU. No polling loops; pets, waveform and liquid motion stop in Low Power Mode; background checks pause while the screen is locked or asleep. Settings → General shows Goble Notch's live CPU and memory so you can check.
- No accidental opens: the cursor has to rest on the notch (0.2 s, adjustable); fast passes are ignored; a slightly larger hover area once hovered absorbs hand wobble; it won't bounce back open after you close it; pushing against the top edge opens it instantly.
- Menu-bar icons hidden behind the notch: one click shows them in a bar under the notch.
- Music already playing when Goble Notch starts is picked up (Apple Music, Spotify, and other players via media-control), and so is a player opened later. After sleep the music state is read again, and the media-control helper never stops retrying.
- Clipboard images are capped: newest 20, 150 MB on disk, 40 MB per copy, downscaled above 6000 px. Leftover files are cleared at launch.
- Updates: checks GitHub Releases once a day (can be turned off), with one-click Download.
- Permissions: nothing is asked at launch, and each feature asks the first time you use it. A Permissions page shows every status, and Accessibility is detected without a relaunch.
- Free and open source. Note: the 1.0.0 DMG is not signed or notarized. On first launch use System Settings → Privacy & Security → Open Anyway (macOS 15+), or right-click → Open (macOS 14).

**Notch**
- Liquid Glass notch that opens on hover or ⌥⌘Space, with a liquid open/close motion and 8 swipeable pages: Music, Today, Widgets, Shelf, Clipboard, Mirror, Apps, Play.
- Live "ears" on the closed notch (compression progress, music, focus timer, next meeting, shelf count).
- Hides itself during Mission Control. Works on Macs without a notch.

**Files**
- Shelf: drop files on the notch to keep them, then drag them out anywhere, AirDrop them, or open them.
- Shake-to-Act: shake a dragged file to get actions for its type.
- TinyPNG-style compression (SSIM-targeted JPEG/HEIC, 256-colour PNG quantization), plus video and PDF compression. Uses pngquant/oxipng/mozjpeg if they're installed.
- Convert to…: images ↔ JPG/PNG/HEIC/WebP/TIFF/PDF, PDF → PNG/JPG/TXT, video → MP4/MOV/GIF/M4A, audio → M4A/WAV, documents → PDF/DOCX/TXT/RTF/HTML. HEIC photos are rotated correctly and keep their colour; a file is never "converted" to the format it already is.
- Finder right-click actions (Services): Compress, Convert…, Convert to JPG/PNG/MP4, Make PDF, Remove Background, Copy Text, Merge PDFs, Add to Shelf.

**Everyday**
- Music: Apple Music, Spotify, and any other player (browser, YouTube Music) via the optional `media-control` helper.
- Today: calendar events with Join links, reminders, quick-add in plain language.
- Widgets: weather, system stats, notes, colour picker.
- Clipboard history (⌥⌘V) that hides after you paste.
- Mirror (camera preview), app shortcuts, focus timer.
- Menu-bar icon hiding (macOS 14–26), with a guided setup on macOS 27.

**Play**
- Pixel pets in the style of vscode-pets (7 species, 10 colours) that walk on the menu bar and follow your cursor; fetch, feed and pat them.

**Settings**
- Per-page reordering, motion level, glass tint, live activity sources, widget cards, Shake-to-Act actions per file type, compression level, rebindable shortcuts, launch at login.
