<p align="center">
  <img src="docs/assets/icon-1024.png" width="128" alt="Goble Notch icon: Goble, a honey-yellow pixel pet, under the notch">
</p>

<h1 align="center">Goble Notch</h1>

<p align="center">
  <b>Click it. Shake it. <i>Done.</i></b><br>
  <sub>Klik. Goyang. Beres.</sub>
</p>

<p align="center">
  A little pet lives in your MacBook notch. It keeps your files, shrinks them, converts them,<br>
  plays your music, shows your day and pastes from your clipboard, all while it naps.
</p>

<p align="center">
  <a href="https://github.com/famaulana/Goble-Notch/releases/latest"><img src="https://img.shields.io/github/v/release/famaulana/Goble-Notch?style=flat-square&label=download&color=FFC848&cacheSeconds=600" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-supported-111?style=flat-square" alt="Apple Silicon &amp; Intel">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/famaulana/Goble-Notch?style=flat-square&color=5AA0FF&cacheSeconds=3600" alt="License GPL-3.0"></a>
  <a href="https://github.com/famaulana/Goble-Notch/stargazers"><img src="https://img.shields.io/github/stars/famaulana/Goble-Notch?style=flat-square&color=50DC96&cacheSeconds=600" alt="GitHub stars"></a>
  <a href="https://trakteer.id/famaulana/gift"><img src="https://img.shields.io/badge/%E2%98%95%20Trakteer-support-BE1E2D?style=flat-square" alt="Support on Trakteer"></a>
</p>

<p align="center">
  <a href="https://github.com/famaulana/Goble-Notch/releases/latest"><b>⬇︎ Download</b></a> ·
  <a href="https://goble-notch.famaulana.com/">Website</a> ·
  <a href="#how-to-use-it">How to use it</a> ·
  <a href="#support-the-project">Support ☕</a><br>
  <sub>Free &amp; open source · ~0 % CPU when idle · zero dependencies</sub>
</p>

<p align="center">
  <a href="https://trakteer.id/famaulana/gift" target="_blank"><img src="docs/assets/support-trakteer.svg" height="48" alt="Treat me on Trakteer"></a>
</p>

---

## What is it?

The notch on your MacBook is dead space. Goble Notch turns it into a small toolbox that opens when you rest the cursor on it, and gets out of the way when you don't.

It does the job of several menu-bar utilities in one native app: a file shelf, an image compressor, a converter, a menu-bar icon hider, a camera mirror and a clipboard manager. Its face is **Goble**, a pixel pet that walks beside the notch, follows your cursor and naps when there's nothing to do.

No notch? It draws a glass "virtual notch" in your menu bar instead.

> *The name:* **Gh**ups (the maker) + w**obble** (the shake gesture, the wobbling glass, the wobbling pet). And yes, the pet gobbles your files.

## At a glance

| | Feature | In one line |
|---|---|---|
| 🗂 | [**Shelf**](#-shelf-keep-files-for-later) | Drop files on the notch, drag them out later. |
| 🗜 | [**Compress**](#-compress-smaller-files-same-look) | TinyPNG-style: much smaller, looks the same. |
| 🔁 | [**Convert**](#-convert-any-format-to-the-one-you-need) | HEIC → JPG, PNG → PDF, video → MP4/GIF, and more. |
| 👋 | [**Shake-to-Act**](#-shake-to-act-the-signature-move) | Shake a dragged file → actions pop up right where your cursor is. |
| 🖱 | [**Finder right-click**](#-finder-right-click) | The same tools under Quick Actions. |
| 🎵 | [**Music**](#-music) | Cover art and controls for Apple Music, Spotify, YouTube Music. |
| 🔔 | [**Notifications**](#-notifications) | Other apps' notifications as a glass card under the notch. |
| 📅 | [**Today**](#-today) | Events with Join buttons, reminders, add an event by typing. |
| 🧩 | [**Widgets**](#-widgets) | Weather, system load, a scratch note, a colour picker. |
| 📋 | [**Clipboard**](#-clipboard-history) | ⌥⌘V → pick something you copied earlier → it pastes. |
| 🪞 | [**Mirror**](#-mirror) | Check your face and mic before a call. |
| 🚀 | [**Apps**](#-apps--shortcuts) | Pinned apps and Apple Shortcuts. |
| 🙈 | [**Hidden icons**](#-menu-bar-icons-behind-the-notch) | Rescue menu-bar icons stuck behind the notch. |
| 🐾 | [**Play**](#-play-your-pet) | 7 pets × 10 colours, throw the ball, feed, pat. |
| ⏱ | [**Focus timer**](#-focus-timer) | Start a session from the header; the time left sits in the closed notch. |

---

## Install

1. Download the DMG for your Mac from [Releases](https://github.com/famaulana/Goble-Notch/releases/latest):
   - **Apple Silicon** (M1 or newer): **`GobleNotch-x.y.z.dmg`**
   - **Intel**: **`GobleNotch-x.y.z-Intel.dmg`**

   Not sure? Apple menu → **About This Mac**. A "Chip" line (M1, M2 …) means Apple Silicon; "Processor … Intel" means Intel.
2. Open it and drag **Goble Notch** into **Applications**.
3. Open it. Look for the little pixel face in your menu bar; there's no Dock icon.

> **"Goble Notch can't be opened"?** Builds that aren't notarized yet show this warning. Right-click the app → **Open** → **Open**. You only need to do this once.

**You need:** an Apple Silicon or Intel Mac with macOS 14 Sonoma or later. Everything works on both, Goble Pro included. Intel Macs have no notch, so they get the virtual notch. The Liquid Glass look needs macOS 26; older versions get frosted glass.

**Tip:** turn on *Settings → General → Launch at login* so it's always there.

---

## How to use it

### The basics

- **Open:** rest the cursor on the notch for a moment, or press **⌥⌘Space** from anywhere. Pushing the cursor against the very top edge opens it instantly.
- **Close:** move the cursor away or click outside it. Opened with the shortcut? Press it again.
- **Move around:** the notch has five swipe stops: **Now** (Music | Notifications), **Files** (Shelf | Clipboard), **Today**, **Tools** (Widgets | Apps | Mirror) and **Play** (plus **Agents** with Pro). Swipe with two fingers on the open notch, or click the arrows at its sides; the dots at the bottom show where you are. Inside a stop, click the **tabs in the header** to switch (a blue dot marks new notifications or shelf files). Each stop remembers its last tab.
- **Get help on a page:** press the **?** in the header. Each page explains itself the first time you open it.
- **Settings:** click the menu-bar face → **Settings…**

When the notch is closed, its two sides (the **ears**) show what's happening right now. Only one thing shows at a time, in this order:

> compression progress → the song that's playing → your focus timer → a meeting starting soon → files on the shelf → your pet napping

Moving the cursor quickly over the notch never opens it; it opens only when you rest there. Prefer clicking? Turn off *Settings → General → Open on hover* and use **⌥⌘Space** or the menu-bar icon.

---

### 🗂 Shelf: keep files for later

A temporary pocket for files while you work: collect from one place, drop into another.

1. Drag any file toward the notch. It opens into three drop zones: **Keep · Compress · Convert**.
2. Drop on **Keep**. The file now sits on the **Shelf** page.
3. Later, drag it from the shelf into Mail, Slack, Finder or anywhere else.

On the shelf, **double-click** a file to open it, or **right-click** it for *Compress, Convert to ▸, Remove Background, Copy Text, Copy File, Show in Finder, AirDrop*. Results of every action land on the shelf too, with a **before → after** size in green.

### 🗜 Compress: smaller files, same look

Drop images, videos or PDFs on **Compress**. Goble Notch shrinks them as far as it can **while checking that the result still looks the same** (it measures visual similarity, called SSIM), the way TinyPNG does.

- **PNG:** reduced to a smart 256-colour palette with dithering; transparency is kept.
- **JPG / HEIC:** finds the lowest quality you can't see a difference at.
- **Video:** re-encoded to efficient HEVC. **PDF:** images inside are slimmed.
- Hold **⌥** while dropping for the **smallest** setting.
- Choose *Best / Balanced / Smallest* in *Settings → Compression*.
- Your **original is never touched**: the smaller copy is saved next to it, and a file is only kept if it actually got smaller.

Want even smaller images? `brew install pngquant oxipng mozjpeg` and Goble Notch uses them automatically.

### 🔁 Convert: any format to the one you need

Drop on **Convert** and pick the format. If there's only one sensible choice, it converts straight away (a HEIC photo becomes a JPG).

| From | To |
|---|---|
| Images (HEIC, PNG, JPG, WebP, TIFF, GIF…) | JPG · PNG · HEIC · WebP · TIFF · PDF |
| Several images | **one PDF**, a page each, in the order you dropped them |
| PDF | PNG / JPG (every page) · TXT |
| Video | MP4 · MOV · GIF · M4A (audio only) |
| Audio | M4A · WAV |
| Word / text / RTF / HTML | PDF · DOCX · TXT · RTF · HTML |

iPhone photos come out **the right way up**, with their colours and photo details kept. JPGs get a white background where the image was transparent. You're never offered the format a file already is.

### 👋 Shake-to-Act: the signature move

You don't have to go to the notch at all:

1. **Click** and drag any file, anywhere: in Finder, on your desktop, from a browser.
2. **Shake** the cursor left-right a few times.
3. Glass bubbles bloom around your cursor with actions **for that kind of file**. Drop on one. **Done.**

| File | Bubbles |
|---|---|
| Image | Compress, To JPG, To PNG, Downscale 50 %, Cut out (remove background), Text (OCR)… |
| Video | Compress, To MP4, To GIF, Mute, 2× speed… |
| PDF | Compress, To PNG, To JPG, Merge (several PDFs), Text… |
| Audio / documents | Convert options, Zip, AirDrop… |

Press **Esc** or drop outside the bubbles to cancel. Choose which bubbles appear for each file type in *Settings → Shake-to-Act*.

### 🖱 Finder right-click

Select files in Finder → right-click → **Quick Actions** (or **Services**):

*Compress with Goble Notch · Convert with Goble Notch… · Convert to JPG / PNG / MP4 · Make PDF · Remove Background · Copy Text · Merge PDFs · Add to Goble Notch Shelf*

macOS only lists the actions that fit the selected files. Not showing up? Turn them on in *System Settings → Keyboard → Keyboard Shortcuts → Services → Files and Folders*.

### 🎵 Music

Shows the song, artist, cover art and a progress bar you can drag, with play/pause, previous and next.

- **Apple Music** and **Spotify** work out of the box. The first time you press a button, macOS asks whether Goble Notch may control the app.
- **YouTube Music, Safari, Chrome and any other player:** run `brew install media-control` once, then restart Goble Notch.
- While music plays, the cover sits in the left ear, a little waveform dances in the right, and your pet goes for a walk.

### 🔔 Notifications

Notifications from your other apps (WhatsApp, Slack, Mail, Reminders…) show as a glass card under the closed notch, and the latest ones wait on the **Notifications** tab of the **Now** stop. Click one to open its app.

- Needs **Full Disk Access**, because macOS keeps notifications in a database only it can read otherwise. Goble Notch only **reads** it: nothing is saved or sent anywhere.
- Turn on **Do Not Disturb** to stop the macOS banners and get notifications only in the notch.
- Choose which apps may show, one by one, in *Settings → Notifications*.

### 📅 Today

Your day at a glance: a week strip, today's events and your reminders.

- Click a day to see its events; click an event to open it in Calendar.
- Meetings with Zoom, Google Meet or Teams links get a green **Join** button.
- Press **+** and just type, e.g. *"Lunch with Andi tomorrow 12"*: it becomes an event.
- Tick a reminder to complete it.
- Shortly before a meeting, the closed notch shows a countdown ("in 8m").

The first visit asks for Calendar access; nothing appears until you allow it.

### 🧩 Widgets

Weather · CPU, memory and network · a scratch note that saves itself · a colour picker (**Pick** grabs any colour on screen and copies its HEX).

Choose which cards show, their order, °C/°F and your city in *Settings → Widgets*. Weather uses your location only if you allow it; otherwise type a city.

### 📋 Clipboard history

Everything you copied recently: text, images and files.

1. Press **⌥⌘V** anywhere.
2. Use **← →** or **1–9** to pick, then press **↩**.
3. The notch closes and the item is **pasted into the app you were in**.

To paste automatically, Goble Notch needs **Accessibility** permission (it asks once; without it the item is copied and you press ⌘V yourself). Password-manager copies are never saved. To keep memory low it stores up to 20 images and skips very large ones. You can change the shortcut, the history length, or turn the clipboard off in *Settings*.

### 🪞 Mirror

A quick camera check before a call, with a mic level meter.

- The **Mirror** switch flips the image like a real mirror.
- Pick another camera (an iPhone via Continuity Camera, for example) from the menu.
- The camera turns **off the moment you leave the page**.

### 🚀 Apps & Shortcuts

Click **+ Pin an app** to add apps; click one to launch it, right-click to remove it. The chips below run your **Apple Shortcuts**.

### 🙈 Menu-bar icons behind the notch

On a MacBook with lots of menu-bar icons, some end up **hidden behind the notch**, and you can't click them.

- **macOS 14–26:** Goble Notch adds a small **‹** to your menu bar. Icons to its left get tucked away; click **‹** to collapse or expand them. **⌥-click** or **right-click** it (or use *menu-bar face → Show Hidden Icons*) to open a glass bar under the notch with every hidden icon, ready to click.
- **macOS 27 and later:** Apple changed how the menu bar works, so no app can hide icons this way anymore. *Settings → Menu Bar* shows you, step by step, how to do it with macOS's own controls.

Listing icons in the bar needs **Accessibility** permission.

### 🐾 Play: your pet

Goble walks beside the notch in the menu bar. It **follows your cursor**, naps when nothing's happening, wanders while music plays, and enjoys a click.

On the **Play** page:
- **Click** to throw the ball, or **drag and release** to throw it harder. Your pet chases it and brings it back.
- **🥕** feeds it, **✋** pats it (hearts!).
- **🎨** picks the animal (**blob, cat, dog, fox, bunny, chick, frog**) and one of **10 colours**.
- There's also a little **runner** game; the high score is saved.

Pets go still in Low Power Mode and while the screen is locked, so they never cost you battery.

### ⏱ Focus timer

Click the status pill at the left of the header → choose **5, 15, 25 or 50 minutes**. The time left drains on the closed notch. Add 5 minutes or stop from the same menu.

---

## Goble Pro

**Everything you can do by hand stays free, forever.** Unlimited compress and convert, Shelf, Clipboard, Music, Today, Widgets, Mirror, Apps, menu-bar hiding, your pet and the Runner game never move behind a paywall. Pro adds *new* superpowers on top, for a one-time price.

| | |
|---|---|
| 🤖 **Agent Island** | Claude Code and Codex in the notch. See what each session is doing, **Allow / Deny** permission requests without switching to the terminal, and hear a chime when an agent finishes. Uses Claude Code's official hooks and Codex's `notify`; everything stays on `127.0.0.1`. |
| 🪄 **Automations** | Saved presets (**Under 10 MB**, **Instagram 1080**, **Web WebP**, your own) as Shake-to-Act bubbles, **watch folders** that compress new screenshots for you, and a **Compress Files** action in the Shortcuts app. |
| 🎤 **Synced lyrics** | Lyrics that follow the song on the Music page, from the free and open [LRCLIB](https://lrclib.net). |
| 🎩 **Pip Wardrobe** | Hats (peci, Merah Putih, Santa, crown, party hat…) and skins (Ghost, Starry, and Golden for Supporters). |
| 🎮 **More games** | **Catch** and **Hop** join Runner on the Play page. |
| 🎨 **Glass themes** | Honey, Ocean, Rose, Forest, Grape and Midnight tints. |
| ☁️ **Sync** | Pet, theme, bubbles and presets follow you to every Mac through iCloud Drive. |

| Plan | Price | Macs |
|---|---|---|
| **Free** | $0 | all of them |
| **Pro** | **$12** (launch: $9 with code **GOBLEPRO**, first two weeks) | 2 |
| **Supporter** | $29 · golden Pip + your name in the credits | 5 |

One-time, no subscription, includes every 1.x and 2.x update. **Try every Pro feature free for 14 days**: no account, no card. When the trial ends, everything free keeps working and you get one quiet note, never a nag. Pay by card through Creem; **QRIS (Rupiah) is coming soon**. Buy in *Settings → Goble Pro* (**Buy Pro** or **Become a Supporter**) or on the website.

Activation checks your key once; the signed licence is then verified on your Mac. It renews quietly online every 30 days and works offline in between, with 14 extra days of grace if the server can't be reached. Lost your key? **Email my key** resends it. All your Macs taken? **Free my Macs** frees them with a code sent to your email. Building from source? Debug builds have Pro on, and you're welcome to use it. Pro exists for people who want the signed app and want to fund the work.

---

## Settings worth knowing

| Section | What you can change |
|---|---|
| **General** | Launch at login, open on hover + delay, which page opens first, displays (built-in / main / all, virtual notch on screens without one), hide in full screen, haptics, **updates**, **live CPU & memory readout** |
| **Goble Pro** | Trial, licence key, Buy Pro / Become a Supporter, what's included, sync between Macs |
| **Pages** | Show or hide pages, listed by swipe stop |
| **Look & Motion** | Glass darkness and theme, how lively the motion is (or off), your pet, colour and wardrobe |
| **Live Activities** | What may show in the closed notch's ears |
| **Notifications** | On/off, which apps may show in the notch |
| **Widgets** | Cards, order, city, °C / °F |
| **Shake-to-Act** | Which bubbles appear for each file type, sensitivity |
| **Compression** | Best / Balanced / Smallest, optional Homebrew boosters |
| **Automations** *(Pro)* | Presets and watch folders |
| **Agent Island** *(Pro)* | Connect Claude Code / Codex, wait time, sounds |
| **Clipboard** | On/off, history length |
| **Shortcuts** | Record your own shortcuts |
| **Menu Bar** | Hidden-icons setup for your macOS version |
| **Permissions** | Every permission, why it's needed, and its status |

## Light by design

Most people delete notch apps within a week because of **battery drain**. Goble Notch is built the other way round:

- **~0 % CPU when idle.** Event-driven: no polling for notifications, music or the calendar. The only periodic check is the clipboard (every 0.75 s, coalesced by macOS, off when you turn the clipboard off).
- **Pauses itself.** In Low Power Mode the animations stop, and while the screen is locked or asleep the background checks stop too.
- **See for yourself.** *Settings → General → Battery* shows Goble Notch's live CPU and memory use.
- **Native and small.** It's written in Swift with Apple frameworks only, has zero third-party dependencies, and the app binary stays under 4 MB.

## Permissions & privacy

Nothing is asked at startup. Each feature asks the **first time you use it**, and everything else keeps working if you say no.

| Permission | Used for |
|---|---|
| Accessibility | Pasting from clipboard history, listing hidden menu-bar icons |
| Calendars & Reminders | The Today page |
| Camera & Microphone | The Mirror page (off as soon as you leave it) |
| Location | Local weather (optional: type a city instead) |
| Automation | Controlling Apple Music / Spotify |
| Full Disk Access | Notifications in the notch (read-only; nothing is saved or sent) |

**Everything runs on your Mac.** Compression, conversion, OCR and background removal use Apple's built-in frameworks. There's no account, no analytics and no tracking. The only network requests are weather (Open-Meteo), Spotify cover art, a once-a-day check of this repository for a new version (you can turn it off), and, with Goble Pro, the licence server (activation and a renewal about once a month).

## Shortcuts

| Do this | To |
|---|---|
| Rest the cursor on the notch | Open |
| **⌥⌘Space** | Open / close |
| **⌥⌘V** | Clipboard history |
| Two-finger swipe / side arrows | Move between stops |
| Header tabs | Switch inside a stop (e.g. Shelf ↔ Clipboard) |
| Shake while dragging a file | Shake-to-Act bubbles |
| Hold **⌥** while dropping on Compress | Smallest files |
| **← → / 1–9**, then **↩** (Clipboard) | Pick and paste |

Change them in *Settings → Shortcuts*.

## FAQ

**Does it work on Macs without a notch?** Yes. It draws a glass "virtual notch" in the menu bar, or you can hide it and use **⌥⌘Space**.

**Intel Macs?** Yes, on macOS 14 or later, Goble Pro included. Intel Macs have no notch, so Goble draws its virtual notch. Intel has a separate download: **`GobleNotch-x.y.z-Intel.dmg`**. Each DMG holds only its own architecture, which keeps both small.

**Music isn't showing.** Apple Music and Spotify need no setup (allow the control prompt once). For anything else, `brew install media-control` and restart Goble Notch.

**The Finder actions are missing.** See [Finder right-click](#-finder-right-click), or run `/System/Library/CoreServices/pbs -flush` and relaunch Finder.

**How do I update?** The app checks once a day and tells you. You can also click *Settings → General → Check Now*.

**Is it really free?** Yes, and open source under GPL-3.0. Everything you can do by hand is free forever. [Goble Pro](#goble-pro) only adds new extras (agents in the notch, automations, lyrics, wardrobe, games, themes, sync). If it saves you time, see below. ☕

**Does Agent Island change my Claude Code setup?** It adds a few entries to `~/.claude/settings.json` (a backup is saved next to it the first time) and removes exactly those when you disconnect. If Goble Notch isn't running, the hook does nothing and Claude Code behaves as usual. If you don't answer in the notch in time (45 s by default), the question goes back to the terminal.

---

## Support the project

Goble Notch is made by one person, [Ghups](https://github.com/famaulana), in Indonesia, in spare time. It's free and will stay that way. If it saves you a few clicks a day, [Goble Pro](#goble-pro) is the best way to support it, or:

<p align="center">
  <a href="https://trakteer.id/famaulana/gift" target="_blank"><img src="docs/assets/support-trakteer.svg" height="56" alt="Treat me on Trakteer"></a>
</p>

<p align="center">
  ⭐ <a href="https://github.com/famaulana/Goble-Notch">Star this repo</a> &nbsp;·&nbsp;
  🐛 <a href="https://github.com/famaulana/Goble-Notch/issues">Report a bug</a> &nbsp;·&nbsp;
  💡 <a href="https://github.com/famaulana/Goble-Notch/issues/new">Suggest a feature</a>
</p>

Telling a friend helps just as much. 🙏

---

## For developers

### Build from source

You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/famaulana/Goble-Notch.git
cd Goble-Notch
scripts/bootstrap.sh          # installs XcodeGen if needed, generates the project, opens Xcode
```
Pick your signing team on the **GobleNotch** target and press ⌘R. Run `xcodegen generate` again after adding source files.

```bash
xcodebuild -project GobleNotch.xcodeproj -scheme GobleNotch -destination 'platform=macOS' test
scripts/size-report.sh        # binary < 4 MB, system libraries only
TEAM_ID=… NOTARY_PROFILE=… scripts/release.sh   # signed + notarized DMG in dist/ (ALLOW_ADHOC=1 for a private ad-hoc build)
```

### App icon & social preview

The app icon, the menu-bar face and the social preview all use the same 13 × 11 pixel pet and brand colours (honey `#FFC848` on smoked glass). They're generated, not drawn by hand:

```bash
pip3 install pillow
python3 scripts/assets/make_icon.py     # AppIcon.appiconset + docs/assets/icon*.png
python3 scripts/assets/make_social.py   # docs/assets/social-preview.png (1280 × 640)
```
If you change the pet, change the grid in `scripts/assets/make_icon.py` **and** `GobleNotch/App/TrayIcon.swift`. Upload the social preview in *GitHub → Settings → General → Social preview*.

### Project layout
```
project.yml          XcodeGen spec: every build setting lives here
Config/              Info.plist (menu-bar app, Finder actions), entitlements
GobleNotch/
  App/               AppDelegate, composition root, hotkeys, Finder services, tray icon
  Core/              feature contract, settings, energy monitor, update checker, logging
  Notch/             panel, geometry, pointer + shake detection, view model, multi-screen
  DesignSystem/      tokens, motion, notch shape, glass, components
  UI/                closed ears, open body (header, pager), drop zones
  Core/Pro/          Goble Pro: licence + trial (ProStore), iCloud Drive sync
  Features/          Shelf · Compression · ShakeToAct · Music · Notifications · Calendar ·
                     Widgets · Clipboard · Mirror · Apps · Play · MenuBar · Focus ·
                     Agents (Pro) · Automations (Pro)
  Settings/          Settings window, permissions
GobleNotchTests/     unit tests
docs/                implementation plan, design system, performance rules
scripts/             bootstrap, release, size report, icon generator, Pro licence keys
server/license-worker/  Cloudflare Worker that checks Pro keys (see its README)
```

### Contributing

Issues and pull requests are welcome. For bugs, please include your macOS version, your Mac model and the steps to reproduce. Ground rules: **no third-party dependencies**, **no new timers or polling loops** (the clipboard check is the one exception), and one spring animation everywhere. See [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md) and [`docs/DESIGN_SYSTEM.md`](docs/DESIGN_SYSTEM.md).

## License

[GPL-3.0](LICENSE) © 2026 Farhan Agung Maulana.
The pets are original pixel art inspired by the style of [vscode-pets](https://github.com/tonybaloney/vscode-pets); no artwork is copied from it.
