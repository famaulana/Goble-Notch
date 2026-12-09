# Recording the Goble Notch demo video

Demo mode fills every page with believable fake content so you can record a marketing video
without showing your own calendar, messages, clipboard or projects. Everything is in English
and uses an invented, international team (Priya, Lucas, Amara, Sofia, Kenji…). The song,
artist and lyrics are made up, and the album art is drawn in code.

Demo mode keeps everything in memory. It never writes to Calendar/Reminders, the clipboard
history, quick notes, iCloud sync or your settings. It never reads the real Notification
Center database, never starts the Agent Island server and never touches `~/.claude` or
`~/.codex`. **You don't need Full Disk Access in demo mode.** The notification cards are
fake, so nothing has to be read from Notification Center.

The parts that matter on camera stay real: Shake-to-Act, Compress/Convert, glass themes and
the camera mirror all work as normal.

## 1. Make the demo files

```bash
scripts/demo/make-demo-files.sh
```

This creates `~/Desktop/Goble Demo/` (about 50 MB):

| File | What it's for |
|---|---|
| `Beach-Sunset.png`, `Mountain-Lake.png` | 7–8 MB PNG "photos": shake one and drop it on Compress to show big savings |
| `City-Lights.jpg`, `Product-Shot-Final.jpg` | 4–5 MB JPEGs |
| `IMG_2048.HEIC` | HEIC from an "iPhone" (Convert → JPG) |
| `Screenshot 2026-12-09 at 10.24.11.png` | Looks like a macOS screenshot; also appears in the demo clipboard |
| `Sunset-Timelapse.mov` | 5 s 1080p video (Compress or Convert → MP4/GIF) |
| `Q4 Report.pdf` | 5-page PDF (Compress, PDF → PNG) |
| `Proposal.docx` | Word document |

The script is safe to run again: it only creates the files that are missing. To start from
scratch (for example after compressing during a take), run
`scripts/demo/make-demo-files.sh --force`. It recreates the files above and removes the
`-min` copies left in that folder. It never deletes anything else.

Make the files **before** you launch demo mode. The Shelf and Clipboard point at them, and
only files that exist are shown.

## 2. Start demo mode

Quit Goble Notch first: menu bar icon → Quit Goble Notch. Then run:

```bash
open -a "Goble Notch" --args -GobleDemo YES
```

The flag only lasts for that launch. It isn't saved anywhere.

The first time, macOS may ask whether Goble Notch can access files in your Desktop folder,
because the demo Shelf and Clipboard look in `~/Desktop/Goble Demo`. Click Allow, and do it
before you start recording. A locally built (ad-hoc signed) copy may ask again after each
rebuild.

What you get:

- **Now → Music:** "Paper Satellites" by Juniper Vale starts playing at launch, with the progress
  bar moving and synced lyrics following along. Play/Pause, Next, Previous and dragging the bar
  all work. At the end of a song it moves on to the next of three songs.
- **Now → Notifications:** three older notifications. A new card drops from the closed notch
  about **4 seconds after launch**. Press ⌃⌥⌘N for each next card.
- **Files → Shelf:** Q4 Report.pdf, Beach-Sunset.png, Proposal.docx and Sunset-Timelapse.mov.
- **Files → Clipboard:** a message, a URL, a hex colour, the screenshot, a code snippet, the
  PDF, an address and some meeting notes.
- **Today:** a busy day built around the time you launch demo mode, with a meeting starting
  within 15 minutes of launch (with a Join button), plus reminders. The day doesn't move along
  with the clock: relaunch shortly before each take, and record during the day. The week strip has events on other days
  too. Quick add, ticking reminders and adding reminders all work, in memory only.
- **Tools:** weather for Lisbon, live system stats, a launch-checklist note, recent colours, your
  pinned apps and the real camera mirror.
- **Agents:** a Claude Code session working on `lumen-checkout` (with a `code-reviewer` helper,
  and its status line changes every few seconds), a finished Codex session and an idle one.
  Press ⌃⌥⌘A to make Claude Code ask for permission to
  `git push origin feature/one-tap-checkout`. The notch opens on the request, and Allow/Deny work.
- **Play:** Pip wearing a party hat. Every hat and skin in the wardrobe is available.
- **Hidden menu-bar icons:** menu bar icon → Show Hidden Icons shows a row of app icons. Only
  apps installed on this Mac appear. Clicking one just closes the bar.
- **Settings → Automations:** sample watch folders and presets, "37 files · saved 412 MB".

Tip: with demo mode on, any change you make in Settings (theme, pet, pages…) lasts until
you quit and is never saved.

## 3. Trigger keys

| Keys | What happens |
|---|---|
| ⌥⌘Space | Open/close the notch (the normal shortcut, unless you changed it) |
| ⌥⌘V | Open the Clipboard page (the normal shortcut) |
| ⌃⌥⌘N | Next notification card (demo mode only) |
| ⌃⌥⌘A | Claude Code asks for permission (demo mode only) |

## 4. Suggested shot list (60–90 s)

1. **Closed notch, 0–8 s.** Start recording, then launch demo mode, or relaunch it just before
   this shot. Album art and a waveform sit in the ears. About 4 s in, a Messages card buds out
   under the notch. Press ⌃⌥⌘N once more for a second card.
2. **Now, 8–20 s.** Hover the notch. Music shows art, the title and lyrics moving line by line.
   Pause and play, then skip to the next song. Swipe to Notifications.
3. **Files, 20–40 s.** Show the Shelf, then the Clipboard. Open `~/Desktop/Goble Demo` in Finder,
   drag `Beach-Sunset.png`, shake the cursor, and drop it on **Compress**. The ears show
   progress and a toast shows how much was saved. Hold ⌥ while dropping for stronger
   compression.
4. **Today, 40–50 s.** Show the busy day, the Join button on the next meeting and the reminders.
   Tick a reminder.
5. **Tools, 50–62 s.** Show the weather, system and note cards, then the Mirror tab. The camera
   turns on here, so frame yourself or point it at something neutral.
6. **Play, 62–72 s.** Pip in its hat. Throw the ball, feed it, open the wardrobe. Play a few
   seconds of Runner or Catch.
7. **Agent Island, 72–85 s.** Close the notch. Press ⌃⌥⌘A. The notch opens with "Claude Code
   wants to run a command". Click **Allow**, and the session goes back to working.

## 5. Recording tips

- **Do Not Disturb:** turn on a Focus in Control Center so real banners don't appear on camera.
  Demo cards still show, because they don't come from Notification Center.
- **Hide desktop icons:** `defaults write com.apple.finder CreateDesktop false; killall Finder`.
  Undo it afterwards with `defaults write com.apple.finder CreateDesktop true; killall Finder`.
  The demo files stay reachable from a Finder window.
- **Clean menu bar:** quit apps you don't need. Hide the rest with Goble Notch's ‹ separator,
  or on macOS 27, with System Settings → Menu Bar.
- **Wallpaper:** pick a calm, dark one so the glass reads well.
- **Recording:** press ⇧⌘5, choose "Record Entire Screen" (or a selected portion around the
  notch), then Options → turn on "Show Mouse Clicks" if you want them. Press ⇧⌘5 again or click
  the stop button in the menu bar to finish. To record with the notch in shot, record the built-in
  display.
- **Cursor:** move slowly and pause on each page for a second. Shake gestures read best with
  three or four quick side-to-side moves.
- **Re-takes:** quit and relaunch with `-GobleDemo YES` to reset everything. The music starts
  over, the first notification fires again and the agent session goes back to working. Run
  `scripts/demo/make-demo-files.sh --force` if you want fresh, uncompressed files.

## 6. Turn it off

Quit Goble Notch (menu bar icon → Quit Goble Notch), then open it normally from Applications
or Launchpad, without `--args`. Your real calendar, clipboard, notes, notifications and
agents come back exactly as they were, because demo mode never changed them.

You can delete `~/Desktop/Goble Demo` once you're done.
