# CarMirror

Personal-use iOS app that mirrors the iPhone screen onto a CarPlay display, **only while parked**.

> ⚠️ Not App Store eligible. CarPlay doesn't allow screen mirroring; this works by registering as a
> CarPlay *navigation* app (the only category allowed to draw custom pixels) and needs the
> `com.apple.developer.carplay-maps` entitlement from Apple.

## How it works

```
Broadcast Upload Extension (ReplayKit)  --App Group frame.jpg + Darwin notify-->  Main app CarPlay scene (CPWindow)
captures screen, scales, JPEG ~15 fps                                             shows latest frame, blanks when moving
```

- `BroadcastExtension/SampleHandler.swift`: captures, throttles, scales and encodes frames
- `Shared/FrameChannel.swift`: App Group frame and state hand-off plus Darwin notifications
- `App/CarPlaySceneDelegate.swift`: CarPlay navigation scene with an empty `CPMapTemplate`
- `App/MirrorViewController.swift`: renders frames and status messages on the car screen
- `App/DrivingMonitor.swift`: GPS speed lock (blanks above ~8 km/h; no permission = blanked)
- `App/PhoneUI.swift`: phone UI with Mirror and IPTV tabs
- `App/IPTV/XtreamClient.swift`: Xtream Codes `player_api.php` client (login, Live TV, Movies)
- `App/IPTV/CredentialStore.swift`: stores the server URL, username and password in the Keychain
- `App/IPTV/PlaybackCenter.swift`: one shared AVPlayer, shown on the phone and the car screen
- `App/IPTV/IPTVViews.swift`: login form, categories, searchable channel/movie lists

## Setup

1. Request the CarPlay navigation entitlement: https://developer.apple.com/contact/carplay/
2. `brew install xcodegen && xcodegen` in this folder, then open `CarMirror.xcodeproj`.
3. Replace `com.example` in `project.yml` and `Shared/MirrorConfig.swift` with your own bundle ID prefix, and set `DEVELOPMENT_TEAM`.
4. Test in Xcode with **I/O → External Displays → CarPlay**, or with the standalone CarPlay Simulator.

## IPTV (Xtream Codes)

In the IPTV tab, enter your provider's server URL, username and password. Pick a channel or movie
and it plays on the phone and, when parked, natively on the car screen (sharper than the mirror,
with no broadcast needed). Live TV is requested as HLS (`.m3u8`). Movies in `.mkv`/`.avi` won't play
in AVPlayer. `NSAllowsArbitraryLoads` is on because many providers use plain http.

## YouTube

The mirror shows whatever is on the phone screen, so the YouTube app (or YouTube in Safari) works
through the Mirror tab. CarMirror doesn't embed or modify YouTube.

## Limitations

- View-only: no touch control from the car screen.
- DRM content (Netflix, etc.) shows black.
- A portrait phone screen is pillarboxed on a wide car display.
- Roughly 15 fps, with some delay.
