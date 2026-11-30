<div align="center">

# 🚗 CarMirror

**Your iPhone screen and your IPTV channels on your car's CarPlay display, while parked.**

![Platform](https://img.shields.io/badge/platform-iOS%2016%2B-blue?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5-orange?logo=swift)
![CarPlay](https://img.shields.io/badge/CarPlay-navigation%20or%20video-black)
![Status](https://img.shields.io/badge/status-builds%20%C2%B7%20untested%20on%20device-yellow)
![License](https://img.shields.io/badge/license-MIT-green)
[![Build](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml/badge.svg)](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml)

</div>

---

> [!WARNING]
> **For personal use only. This app is not eligible for the App Store.** CarPlay doesn't allow screen
> mirroring. By default CarMirror registers as a CarPlay *navigation* app, the only template category
> allowed to draw its own pixels on the car screen; an optional *video* mode uses an undocumented CarPlay
> window instead (see [CarPlay modes](#-carplay-modes)). Either way you need CarPlay entitlements
> [from Apple](https://developer.apple.com/contact/carplay/) to run it in a real car.

> [!NOTE]
> **Status: compiles, not yet tested on a device.** Every push is built in the cloud by
> [GitHub Actions](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml) for both the
> iOS Simulator and real iPhones. The app hasn't been run on an iPhone or in a car yet, so expect
> some fixes at that stage.

## ✨ Features

| | |
|---|---|
| 📱 **Screen mirroring** | Shows your whole iPhone screen on the car display, including any app, YouTube and Safari. Hardware H.264 at the car display's resolution, 30 fps. |
| 📺 **IPTV (Xtream Codes)** | Sign in with server URL, username and password, then browse Live TV, Movies and TV Series (seasons and episodes) by category, with search. |
| 🎬 **Native car playback** | IPTV plays straight on the car screen: sharper than the mirror, and no broadcast needed. |
| 👆 **Car-screen controls** | A **TV** button on the car screen opens Live TV, Movies, Series and For You. Tap to play; previous, play/pause, next and stop buttons control playback. |
| 🖐️ **Touch in the car** *(experimental)* | In video mode, tap the car screen and the app in front on the iPhone reacts as if you touched the iPhone. Off by default, with a setup of its own. |
| ✨ **Trakt suggestions** | Sign in to Trakt in Settings. **For You** shows your Trakt recommendations and watchlist, filtered to titles your IPTV provider actually has. |
| 🛑 **Parked-only lock** | Blanks the car screen above about 8 km/h, using GPS. If location access is denied, it stays blanked. |
| 🔐 **Keychain storage** | Your IPTV password stays in the iOS Keychain on the device and never leaves it. |

## 🧭 How it works

```mermaid
flowchart LR
    subgraph iPhone
        EXT["Broadcast Upload Extension<br/>(ReplayKit)<br/>capture → scale → H.264 30 fps"]
        APP["Main app<br/>Mirror + IPTV tabs"]
        PLAYER["Shared AVPlayer<br/>(Xtream stream)"]
    end
    subgraph Car["CarPlay display"]
        WIN["Car window<br/>MirrorViewController"]
    end
    EXT -- "Unix socket in the App Group<br/>(hardware decode)" --> WIN
    APP --> PLAYER
    PLAYER -- "AVPlayerLayer" --> WIN
    GPS["DrivingMonitor<br/>(GPS speed)"] -. "blank when moving" .-> WIN
```

1. **Capture:** a ReplayKit broadcast extension records the screen, scales it to the car display's size and encodes it as H.264 in hardware, at 30 fps.
2. **Hand-off:** the frames go over a Unix socket in the shared App Group folder to the main app, which decodes them in hardware.
3. **Display:** in navigation mode the app's CarPlay scene sets an empty `CPMapTemplate` and draws the mirror, or IPTV video, in the `CPWindow`; in video mode it draws into a plain CarPlay window.
4. **Priority:** when IPTV is playing, it takes over from the mirror. When the car moves, everything is blanked; IPTV audio keeps playing.

## 📋 Requirements

- A Mac with **Xcode 15+** and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An **Apple Developer account** (paid) with CarPlay entitlements: **navigation** (`com.apple.developer.carplay-maps`) for the default mode, or **video and audio** (`carplay-video` and `carplay-audio`) for [video mode](#-carplay-modes)
- An iPhone on **iOS 16+**, and a CarPlay car or head unit, or Xcode's CarPlay Simulator

## 🚀 Getting started

```bash
git clone https://github.com/sanamjena/CarMirror.git
cd CarMirror
brew install xcodegen
xcodegen            # generates CarMirror.xcodeproj
open CarMirror.xcodeproj
```

Then:

1. Replace `com.example` with your own bundle ID prefix in **`project.yml`**, **`Shared/MirrorConfig.swift`** and the App Group in **`Config/CarMirror-*.entitlements`**. Keep the App Group ID and extension ID matching everywhere.
2. Set `DEVELOPMENT_TEAM` in `project.yml`, or pick your team in Xcode.
3. Run `xcodegen` again, then build and run the **CarMirror** scheme on your iPhone.
4. To test without a car: in the Simulator, open **I/O → External Displays → CarPlay**, or use Apple's standalone *CarPlay Simulator* from Additional Tools for Xcode.

## 🚘 CarPlay modes

CarMirror can talk to the car in two ways. You pick one at build time with `CARPLAY_MODE` in
`Config/Secrets.xcconfig` (git-ignored; defaults are in [`Config/Build.xcconfig`](Config/Build.xcconfig)).

| | **navigation** (default) | **video** |
|---|---|---|
| CarPlay entitlements from Apple | `carplay-maps` | `carplay-video` **and** `carplay-audio` |
| Works in | any CarPlay car | cars where iOS shows CarPlay's video window; may not appear at all in some cars |
| Mirror and IPTV on the car screen | ✅ | ✅ |
| TV menu and previous / play / next / stop buttons on the car | ✅ | ❌ (they need CarPlay templates) |
| Touch in the car | ❌ CarPlay doesn't pass taps to a navigation app | ✅ (experimental, see below) |

Video mode uses a CarPlay window role that UIKit exports but Apple doesn't document
(`UIWindowSceneSessionRoleCarPlay`), found by [rPlayAI/cafari-lite](https://github.com/rPlayAI/cafari-lite) and
used by [DashMirror](https://github.com/developer2013/dashmirror). Apple can change or remove it in any iOS release,
and removed comparable apps from the App Store in October 2026. With `carplay-video` alone the app never appears in
the car, with no error; it needs both entitlements.

To build video mode, put this in `Config/Secrets.xcconfig`, run `xcodegen`, and let Xcode fetch a fresh provisioning
profile (an old one fails with *"Entitlements … not found"*):

```
CARPLAY_MODE = video
```

## 🖐️ Touch in the car (experimental)

**Video mode only, off by default, only while parked.** Tap or swipe on the car screen and the app in front on the
iPhone reacts as if you touched the iPhone. One finger. The touch layer only exists while the mirror is shown, so the
driving lock switches touch off together with the picture.

How: no public API lets one app send taps to another. TouchBridge (a Rust library in `TouchBridge/`, from DashMirror)
connects through the free [LocalDevVPN](https://apps.apple.com/app/localdevvpn/id6755608044) app back into the same
iPhone, opens the developer services Xcode uses (with a pairing file), starts the screen stream iOS requires, and
sends touchscreen reports. While it runs, the iPhone shows its screen-sharing indicator.

> [!CAUTION]
> **The pairing file is a key.** Whoever has it gets full developer access to your iPhone, also over the same Wi-Fi:
> install apps, read the screen, tap. Never commit it or send it to anyone. To revoke it, remove the Mac's entry under
> **Settings › Privacy & Security › Developer Mode**. The whole path is undocumented and Apple can close it with any
> update; on iOS 27.2 some people report it failing with other tools.

What you need, on top of video mode:

- **Developer Mode** on the iPhone (Settings › Privacy & Security).
- [rustup](https://rustup.rs) with the `aarch64-apple-ios` target, to build TouchBridge.
- [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) on the Mac, for the pairing file and the Developer Disk Image.
- **LocalDevVPN** on the iPhone. iOS runs one VPN at a time, so another VPN is off while it's on.
- **The iPhone on Wi-Fi, or mobile data off.** Wireless CarPlay already puts the iPhone on the car's Wi-Fi.

Setup:

1. Build TouchBridge and switch it on:
   ```bash
   scripts/build-touchbridge.sh
   echo '#include? "TouchBridge.xcconfig"' >> Config/Secrets.xcconfig
   xcodegen
   ```
   Then build and run CarMirror on the iPhone. Simulator builds, and builds without that line, contain an empty stub.
2. Connect the iPhone by cable, unlock it, and pair it with pymobiledevice3 once. This also mounts the Developer Disk Image:
   ```bash
   pip install pymobiledevice3
   pymobiledevice3 mounter auto-mount
   pymobiledevice3 developer core-device get-device-info
   ```
3. Copy the pairing file into CarMirror: `scripts/make-pairing-file.sh`
4. On the iPhone: install LocalDevVPN and connect it.
5. In CarMirror: **Settings › Touch in the car › Forward taps to the iPhone**. Allow **Local Network** when iOS asks.
   The status turns **Ready** after about a second.

After every iPhone restart, mount the Developer Disk Image again from a Mac (`pymobiledevice3 mounter auto-mount`).
A lost connection is retried automatically: right away when the app comes back, otherwise after 3, 5, 10, 20, then
every 30 seconds.

## ☁️ Cloud builds (GitHub Actions)

Every push to `main`, every pull request, and any manual run (**Actions → Build → Run workflow**)
builds the app on a macOS runner with [`.github/workflows/build.yml`](.github/workflows/build.yml):

1. Installs XcodeGen and generates the Xcode project
2. Runs the **unit and UI tests** on an iPhone simulator
3. Builds for **iOS devices** in navigation mode (Release, unsigned) and uploads **`CarMirror-unsigned-ipa`**
4. In parallel, builds **TouchBridge** with Rust and the app in **video mode with Touch in the car**, checks the result,
   and uploads **`CarMirror-video-touch-unsigned-ipa`**

Both IPAs are kept for 14 days, plus the build logs.

To download the IPA, open the latest successful
[Build run](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml) and look under **Artifacts**.

> [!IMPORTANT]
> The IPA is **unsigned**. Tools like Sideloadly or AltStore can sign it so it installs on your
> phone, but they **can't add the CarPlay entitlement**. Without it, the app works on the phone but
> doesn't show up on the car screen. For CarPlay, sign it yourself in Xcode with a provisioning
> profile that includes `com.apple.developer.carplay-maps`.

## 📖 Usage

### Mirror your screen
1. Open **CarMirror** on the phone and allow location access. The parked-only lock needs it.
2. On the **Mirror** tab, tap the broadcast button, choose **CarMirror** and tap **Start Broadcast**.
3. Open **CarMirror** on the CarPlay screen. Anything you open on the phone, YouTube included, appears on the car display.

### Watch IPTV
1. Go to the **IPTV** tab and enter your provider's **server URL**, **username** and **password**.
   The URL can be written as `host:8080`, `http://host:8080/` or `.../player_api.php`.
2. Browse **Live TV**, **Movies** or **Series**, then tap a channel, movie or episode. It plays on the phone and on the car screen.
   A series opens to its seasons and episodes.
3. Tap **Stop** to go back to mirroring. To remove your saved login, use **Settings → Sign Out of IPTV**.

### Control playback from the car screen
- Tap **TV** at the top of the CarPlay screen to open the menu: **For You** (with Trakt), **Live TV**, **Movies**, **Series**.
- Pick a category, then a channel, movie or episode. It starts playing and the car screen returns to the video.
- While something plays, the buttons on the car screen are **previous**, **play/pause**, **next** and **stop**.
  Next and previous move through the list you picked from, and through every episode of a series.
- While driving, the menus and buttons still work but the video stays paused; you hear the audio, as with radio.

### Get suggestions from Trakt
1. Open **Settings → Sign in with Trakt**. CarMirror shows a short code.
2. Tap **Open Trakt** (or go to trakt.tv/activate on any device), sign in and enter the code. CarMirror finishes signing in by itself.
3. Open **IPTV → For You**, or **TV → For You** on the car screen. Only titles your provider has are listed:
   matched by TMDB ID when the provider sends one, otherwise by title and year.

## 🔑 Trakt setup (one time, for whoever builds the app)

Trakt only lets registered apps sign users in, so the build needs CarMirror's own Trakt API keys. You never type them in the app.

1. Create an app at [trakt.tv/oauth/applications](https://trakt.tv/oauth/applications/new). Use any name, and set
   **Redirect uri** to `urn:ietf:wg:oauth:2.0:oob`. It then shows a **Client ID** and a **Client Secret**.
2. Give them to the build:
   - **Cloud builds:** in the GitHub repo, go to **Settings → Secrets and variables → Actions** and add the
     repository secrets `TRAKT_CLIENT_ID` and `TRAKT_CLIENT_SECRET`.
   - **Building in Xcode:** create `Config/Secrets.xcconfig` (git ignores it) containing:
     ```
     TRAKT_CLIENT_ID = your-client-id
     TRAKT_CLIENT_SECRET = your-client-secret
     ```
   Without them the app still works; Settings just says Trakt isn't set up.

> [!NOTE]
> The keys end up inside the built app, as with any app that signs in to Trakt from the device.
> That's fine for a personal app; don't share the IPA if you want to keep them private.

## ⚙️ Configuration

All tunables live in [`Shared/MirrorConfig.swift`](Shared/MirrorConfig.swift):

| Setting | Default | What it does |
|---|---|---|
| `frameRate` | `30` | Mirror frame rate. Up to 60 looks smoother but uses more battery and heat. |
| `bitrate` | `8000000` | H.264 bitrate in bits per second. The picture is always scaled to the car display's size. |
| `movingSpeed` | `2.2` m/s | Speed above which the car screen is blanked (about 8 km/h). |
| `appGroup` / `broadcastExtensionID` | `com.example…` | Must match your bundle IDs. |

## 🗂️ Project structure

```
CarMirror/
├── project.yml                     # XcodeGen spec: targets, Info.plist, entitlements
├── App/
│   ├── AppDelegate.swift
│   ├── CarPlaySceneDelegate.swift  # navigation mode: CarPlay scene, TV menu, playback buttons
│   ├── CarPlayWindowSceneDelegate.swift # video mode: plain CarPlay window with touch
│   ├── MirrorViewController.swift  # car screen: IPTV / mirror / status messages / touch layer
│   ├── DrivingMonitor.swift        # GPS speed lock (fail-safe)
│   ├── PhoneUI.swift               # phone tabs: Mirror, IPTV, Settings
│   ├── SettingsView.swift          # IPTV account + Trakt sign-in
│   ├── Mirror/                     # H.264: socket receiver, decoder pipeline, hub, video view
│   ├── Touch/                      # Touch in the car: forwarder, touch layer, port lookup
│   ├── Core/
│   │   ├── CarPlayMode.swift       # navigation or video, from the build
│   │   ├── CarMenu.swift           # car-screen TV menu rows and actions (unit-tested)
│   │   ├── CarScreenState.swift    # what the car screen shows (unit-tested)
│   │   ├── SpeedGate.swift         # moving vs parked from GPS speed
│   │   └── KeychainStore.swift     # Keychain storage for the Trakt session
│   ├── IPTV/
│   │   ├── XtreamClient.swift      # player_api.php: auth, categories, streams, series
│   │   ├── CredentialStore.swift   # Keychain storage for the IPTV login
│   │   ├── PlaybackCenter.swift    # shared AVPlayer + queue (phone + car)
│   │   ├── IPTVViews.swift         # login, categories, lists, series, Now Playing
│   │   └── ForYouView.swift        # Trakt suggestions on the phone
│   └── Trakt/
│       ├── TraktClient.swift       # Trakt API: device sign-in, recommendations, watchlist
│       ├── TraktAccount.swift      # signed-in session, token refresh
│       └── Suggestions.swift       # match Trakt titles to the IPTV catalog
├── Config/
│   ├── Build.xcconfig              # CarPlay mode, entitlements, Trakt keys (+ optional Secrets.xcconfig)
│   ├── CarMirror-*.entitlements    # one per CarPlay mode
│   └── TouchBridge.xcconfig        # links TouchBridge into device builds
├── TouchBridge/                    # Rust library for Touch in the car (from DashMirror)
├── scripts/                        # build-touchbridge.sh, make-pairing-file.sh
├── BroadcastExtension/
│   └── SampleHandler.swift         # ReplayKit capture → H.264 → socket
└── Shared/
    ├── MirrorProtocol.swift        # wire format + Unix socket helpers
    ├── MirrorEncoder.swift         # hardware H.264 encoder
    ├── MirrorSender.swift          # extension side of the socket
    ├── MirrorConfig.swift          # tunables and IDs
    └── FrameChannel.swift          # "broadcast running" flag + Darwin notifications
```

## ⚠️ Limitations

- **Touch control of the mirrored screen** works only in video mode, with the experimental
  **Touch in the car** setup (see that section above). In navigation mode, car-screen touch works only for
  CarMirror's own TV menu and buttons.
- **CarPlay lists are capped** by the car, and can be shorter while driving. Long lists end with a "more on your iPhone" row.
- **DRM content** (Netflix, Disney+ and others) shows as black in the mirror.
- **Portrait apps** show black bars on wide car displays. Landscape apps fill the screen better.
- **Latency:** capture, encoding and the hand-over add a small delay; end-to-end latency hasn't been measured yet.
- **IPTV formats:** live TV needs HLS (`.m3u8`), which most providers offer. Movies in `.mkv` or `.avi` won't play in AVPlayer.
- **Plain http:** `NSAllowsArbitraryLoads` is on because many IPTV providers don't use https.

## 🛠️ Troubleshooting

| Problem | Fix |
|---|---|
| CarMirror doesn't appear on the CarPlay screen | Make sure the provisioning profile includes the entitlements for your [CarPlay mode](#-carplay-modes). Video mode needs both video and audio; with video alone the app never appears. |
| Car screen says *"Start the broadcast…"* | Start the broadcast from the **Mirror** tab and choose **CarMirror** in the picker. |
| Car screen says *"Paused while driving"* while parked | Wait about 3 seconds after stopping. GPS speed needs a moment to settle. |
| The Mirror tab never shows sharing as on | The App Group ID in `MirrorConfig.swift` must match the entitlements of both targets; the video socket lives in it. |
| Touch status shows an error | The message says which step failed. Usually: LocalDevVPN is off, the Developer Disk Image needs mounting again after a restart, or the pairing file needs recreating. |
| IPTV login fails | Check the URL and port. Try `http://` instead of `https://`, and confirm your subscription is active. |
| A channel won't play | That provider may not offer HLS for the channel, or the movie may be `.mkv`. |

## 🔒 Privacy and safety

- Screen frames stay on the device: they pass between the extension and the app over a local Unix socket and are never uploaded.
- Touch in the car connects only to the iPhone itself. Its pairing file is moved out of Documents into protected app storage, excluded from backups.
- Your IPTV password is stored in the Keychain with `ThisDeviceOnly` access.
- The parked-only lock is a convenience, **not a certified safety system**. Never watch video while driving, and follow your local laws.

## ⚖️ Disclaimer

CarMirror isn't affiliated with Apple, YouTube or any IPTV provider. Use the IPTV features only with
a subscription you are licensed to use.

## 📄 License

Released under the [MIT License](LICENSE). Parts are adapted from DashMirror and idevice (both MIT);
see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
