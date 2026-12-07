# Changelog

## 1.1.0 — 2026-12-07

**Goble Pro**, notifications in the notch, five swipe stops, and a lighter app.

**Nothing that was free changed.** Everything you can do by hand stays free, forever. Goble Pro adds new extras on top: one-time $12 (launch price $9 with code GOBLEPRO for the first two weeks), 2 Macs, with a 14-day trial that needs no account. Supporter ($29) covers 5 Macs and adds a golden Pip and your name in the credits.

**Goble Pro**
- **Agent Island**: a new Agents page and ears for Claude Code (official hooks) and Codex (`notify`). See each session's project and state, Allow / Deny permission requests from the notch, or hand them back to the terminal; a chime when an agent finishes. Local only (127.0.0.1, per-install token). Unanswered requests go back to the terminal after 45 s (adjustable).
- **Automations**: presets (Under 10 MB, Instagram, Web, Email 5 MB, or your own: target size, long edge, format) as Shake-to-Act bubbles; watch folders that compress new images, videos and PDFs (one click for the Screenshots folder), optionally replacing the original; "Compress Files with Goble Notch" in the Shortcuts app.
- **Synced lyrics** on the Music page from LRCLIB (free, open, no account). Cached on disk.
- **Pip Wardrobe**: 9 hats (incl. peci and Merah Putih) and 3 skins (Ghost, Starry, and Golden for Supporters).
- **More games**: Catch and Hop, with their own high scores.
- **Glass themes**: Honey, Ocean, Rose, Forest, Grape, Midnight.
- **Sync**: settings, pet, theme, bubbles and presets through iCloud Drive.
- Settings → Goble Pro: trial, licence key, "Become a Supporter", "Move to another Mac". Payments by card through Creem; QRIS (Rupiah) via Mayar is coming soon.
- Licence: checked once at activation, then verified offline. It renews quietly online every 30 days and keeps working offline in between, with 14 days of grace if the server can't be reached. Lost your key? "Email my key" resends it; all seats taken? "Free my Macs" frees them with a code sent to your email.

**New for everyone (free)**
- **Notifications in the notch**: other apps' notifications (WhatsApp, Slack, Mail, Reminders…) show as a glass card under the closed notch and on a new Notifications page; click one to open its app. Turn on Do Not Disturb to stop the macOS banners and get them only in the notch. Needs Full Disk Access (read-only; nothing is saved or sent). Per-app on/off in Settings → Notifications.
- **Simpler notch: 5 swipe stops with header tabs**: instead of 10 pages in a row, the notch now has five stops: **Now** (Music | Notifications), **Files** (Shelf | Clipboard), **Today**, **Tools** (Widgets | Apps | Mirror) and **Play**; **Agents** joins as a sixth stop with Pro. Swipe or use the dots to move between stops, and use the tabs in the header to switch inside one (the chosen tab shows icon and name, the others icon only; a blue dot marks new notifications or shelf files). Each stop remembers its last tab. Settings → Pages now lists pages by stop (manual reordering is gone).
- **New pet picker**: live preview with Pet · Hat · Skin tabs and one tile style.
- **Hides in full screen**: the notch gets out of the way when a movie, game or presentation is full screen on that display (other displays keep it); ⌥⌘Space still opens it. Settings → General → Hide in full screen.

**Agent Island details**
- Requests read in plain words ("wants to run a command · npm test", "edit a file · path"); multiple-choice questions go straight to the terminal.
- Each session shows what it's doing right now, and each background helper agent gets its own line; "Finished" waits for the last helper.
- The menu-bar pet glows honey while an agent works, and orange with a "!" when one is waiting for you.

**Faster and lighter**
- Lighter launch: the notch and menu-bar icon come first; weather, calendar, camera and widgets are created only when you use them, and there's no weather location lookup at launch.
- Fewer wake-ups: the header status ticks every second only during a focus timer or in the hour before a meeting; the Notification Center check runs in the background.
- Less memory: album art is kept as a small thumbnail, the lyrics cache holds 20 songs, and the Settings window is released when you close it (its position and section come back next time).
- Smaller app: built with -Osize, binary 2.99 → 2.68 MB.
- Fix: the clipboard no longer deletes images still in its history when it turns back on.

**Also**
- The Agents page only joins the page dots with Pro, so the free app never shows a locked page.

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
- Free and open source. The 1.0.0 DMG was ad-hoc signed, not notarized (right-click → Open the first time).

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
