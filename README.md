<div align="center">

# 🚗 CarMirror

**Your iPhone screen and your IPTV channels on your car's CarPlay display, while parked.**

![Platform](https://img.shields.io/badge/platform-iOS%2016%2B-blue?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5-orange?logo=swift)
![CarPlay](https://img.shields.io/badge/CarPlay-navigation%20app-black)
![Status](https://img.shields.io/badge/status-builds%20%C2%B7%20untested%20on%20device-yellow)
![License](https://img.shields.io/badge/license-MIT-green)
[![Build](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml/badge.svg)](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml)

</div>

---

> [!WARNING]
> **For personal use only. This app is not eligible for the App Store.** CarPlay doesn't allow screen
> mirroring or video apps. CarMirror works by registering as a CarPlay *navigation* app, the only
> category allowed to draw its own pixels on the car screen. You need the
> [CarPlay navigation entitlement](https://developer.apple.com/contact/carplay/) from Apple to run it in a real car.

> [!NOTE]
> **Status: compiles, not yet tested on a device.** Every push is built in the cloud by
> [GitHub Actions](https://github.com/sanamjena/CarMirror/actions/workflows/build.yml) for both the
> iOS Simulator and real iPhones. The app hasn't been run on an iPhone or in a car yet, so expect
> some fixes at that stage.

## ✨ Features

| | |
|---|---|
| 📱 **Screen mirroring** | Shows your whole iPhone screen on the car display, including any app, YouTube and Safari. |
| 📺 **IPTV (Xtream Codes)** | Sign in with server URL, username and password, then browse Live TV, Movies and TV Series (seasons and episodes) by category, with search. |
| 🎬 **Native car playback** | IPTV plays straight on the car screen: sharper than the mirror, and no broadcast needed. |
| 👆 **Car-screen controls** | A **TV** button on the car screen opens Live TV, Movies, Series and For You. Tap to play; previous, play/pause, next and stop buttons control playback. |
| ✨ **Trakt suggestions** | Sign in to Trakt in Settings. **For You** shows your Trakt recommendations and watchlist, filtered to titles your IPTV provider actually has. |
| 🛑 **Parked-only lock** | Blanks the car screen above about 8 km/h, using GPS. If location access is denied, it stays blanked. |
| 🔐 **Keychain storage** | Your IPTV password stays in the iOS Keychain on the device and never leaves it. |

## 🧭 How it works

```mermaid
flowchart LR
    subgraph iPhone
        EXT["Broadcast Upload Extension<br/>(ReplayKit)<br/>capture → scale → JPEG ~15 fps"]
        APP["Main app<br/>Mirror + IPTV tabs"]
        PLAYER["Shared AVPlayer<br/>(Xtream stream)"]
    end
    subgraph Car["CarPlay display"]
        WIN["CPWindow<br/>MirrorViewController"]
    end
    EXT -- "App Group frame.jpg<br/>+ Darwin notification" --> WIN
    APP --> PLAYER
    PLAYER -- "AVPlayerLayer" --> WIN
    GPS["DrivingMonitor<br/>(GPS speed)"] -. "blank when moving" .-> WIN
```

1. **Capture:** a ReplayKit broadcast extension records the screen, drops frames to about 15 fps, scales them to 1280 px and encodes them as JPEG.
2. **Hand-off:** each frame goes into a shared App Group folder, and a Darwin notification wakes the main app.
3. **Display:** the main app's CarPlay scene sets an empty `CPMapTemplate` and draws frames, or IPTV video, full-screen in the `CPWindow`.
4. **Priority:** when IPTV is playing, it takes over from the mirror. When the car moves, everything is blanked; IPTV audio keeps playing.

## 📋 Requirements

- A Mac with **Xcode 15+** and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An **Apple Developer account** (paid) with the **CarPlay navigation entitlement** (`com.apple.developer.carplay-maps`)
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

1. Replace `com.example` with your own bundle ID prefix in **`project.yml`** and **`Shared/MirrorConfig.swift`**. Keep the App Group ID and extension ID matching in both places.
2. Set `DEVELOPMENT_TEAM` in `project.yml`, or pick your team in Xcode.
3. Run `xcodegen` again, then build and run the **CarMirror** scheme on your iPhone.
4. To test without a car: in the Simulator, open **I/O → External Displays → CarPlay**, or use Apple's standalone *CarPlay Simulator* from Additional Tools for Xcode.

## ☁️ Cloud builds (GitHub Actions)

Every push to `main`, every pull request, and any manual run (**Actions → Build → Run workflow**)
builds the app on a macOS runner with [`.github/workflows/build.yml`](.github/workflows/build.yml):

1. Installs XcodeGen and generates the Xcode project
2. Builds for the **iOS Simulator** (Debug)
3. Builds for **iOS devices** (Release, unsigned)
4. Packages and uploads **`CarMirror-unsigned-ipa`** (kept 14 days) plus the build logs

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
| `maxFPS` | `15` | Mirror frame rate. Higher looks smoother but uses more battery and heat. |
| `maxLongEdge` | `1280` | Frame resolution, in pixels on the long edge. |
| `jpegQuality` | `0.55` | JPEG quality, from 0 to 1. |
| `movingSpeed` | `2.2` m/s | Speed above which the car screen is blanked (about 8 km/h). |
| `appGroup` / `broadcastExtensionID` | `com.example…` | Must match your bundle IDs. |

## 🗂️ Project structure

```
CarMirror/
├── project.yml                     # XcodeGen spec: targets, Info.plist, entitlements
├── App/
│   ├── AppDelegate.swift
│   ├── CarPlaySceneDelegate.swift  # CarPlay navigation scene → CPWindow
│   ├── MirrorViewController.swift  # car screen: IPTV / mirror / status messages
│   ├── DrivingMonitor.swift        # GPS speed lock (fail-safe)
│   ├── PhoneUI.swift               # phone tabs: Mirror, IPTV, Settings
│   ├── SettingsView.swift          # IPTV account + Trakt sign-in
│   ├── Core/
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
├── Config/Trakt.xcconfig           # Trakt key build settings (+ optional Secrets.xcconfig)
├── BroadcastExtension/
│   └── SampleHandler.swift         # ReplayKit capture → JPEG frames
└── Shared/
    ├── MirrorConfig.swift          # tunables and IDs
    └── FrameChannel.swift          # App Group hand-off + Darwin notifications
```

## ⚠️ Limitations

- **No touch control of the mirrored screen:** iOS doesn't let one app send taps to others, so taps on the car screen
  can't control YouTube or the home screen. Car-screen touch works for CarMirror's own TV playback (see above).
- **CarPlay lists are capped** by the car, and can be shorter while driving. Long lists end with a "more on your iPhone" row.
- **DRM content** (Netflix, Disney+ and others) shows as black in the mirror.
- **Portrait apps** show black bars on wide car displays. Landscape apps fill the screen better.
- **Latency:** the mirror runs at about 15 fps with a small delay. Use IPTV playback for smooth video.
- **IPTV formats:** live TV needs HLS (`.m3u8`), which most providers offer. Movies in `.mkv` or `.avi` won't play in AVPlayer.
- **Plain http:** `NSAllowsArbitraryLoads` is on because many IPTV providers don't use https.

## 🛠️ Troubleshooting

| Problem | Fix |
|---|---|
| CarMirror doesn't appear on the CarPlay screen | Make sure the provisioning profile includes the CarPlay navigation entitlement. |
| Car screen says *"Start the broadcast…"* | Start the broadcast from the **Mirror** tab and choose **CarMirror** in the picker. |
| Car screen says *"Paused while driving"* while parked | Wait about 3 seconds after stopping. GPS speed needs a moment to settle. |
| App crashes at launch with an App Group error | The App Group ID in `MirrorConfig.swift` must match the entitlements of both targets. |
| IPTV login fails | Check the URL and port. Try `http://` instead of `https://`, and confirm your subscription is active. |
| A channel won't play | That provider may not offer HLS for the channel, or the movie may be `.mkv`. |

## 🔒 Privacy and safety

- Screen frames stay on the device: they pass between the extension and the app through local App Group storage and are never uploaded.
- Your IPTV password is stored in the Keychain with `ThisDeviceOnly` access.
- The parked-only lock is a convenience, **not a certified safety system**. Never watch video while driving, and follow your local laws.

## ⚖️ Disclaimer

CarMirror isn't affiliated with Apple, YouTube or any IPTV provider. Use the IPTV features only with
a subscription you are licensed to use.

## 📄 License

Released under the [MIT License](LICENSE).
