# Third-party notices

CarMirror (developer: Sanam Jena) includes code adapted from the projects below. Their licenses
require keeping these notices.

## DashMirror

<https://github.com/developer2013/dashmirror>

Used for the H.264 screen mirror and "Touch in the car":

- Adapted to Swift 5 and iOS 16:
  - `Shared/MirrorProtocol.swift`
  - `Shared/MirrorEncoder.swift`
  - `Shared/MirrorSender.swift`
  - `BroadcastExtension/SampleHandler.swift`
  - `App/Mirror/MirrorReceiver.swift`
  - `App/Mirror/MirrorPipeline.swift`
  - `App/Mirror/MirrorVideoView.swift`
  - `App/Touch/TouchForwarder.swift`
  - `App/Touch/TouchForwardView.swift`
  - `App/Touch/RemotePairingPort.swift`
- Taken unchanged, apart from the pairing client name and English summary comments:
  - `TouchBridge/` (Rust library)
- Adapted build scripts and settings:
  - `scripts/build-touchbridge.sh`
  - `scripts/make-pairing-file.sh`
  - `Config/TouchBridge.xcconfig`
- The approach behind the CarPlay video window: `App/CarPlayWindowSceneDelegate.swift` and
  `Config/CarMirror-video.entitlements`.

```
MIT License

Copyright (c) 2026 DashMirror contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

The app icon (Design/AppIcon/mobile-casting.svg and the AppIcon*.png files rendered from it) is a Nucleo icon
(https://nucleoapp.com/), Copyright © Nucleo. It is not covered by the license above; redistribution of the icon
is prohibited. See the notice in Design/AppIcon/mobile-casting.svg.
```

## idevice

<https://github.com/jkcoxson/idevice>

TouchBridge depends on idevice (pulled in by Cargo, not copied into this repository). Parts of
`TouchBridge/src/lib.rs` are adapted from idevice's `ffi/src/tunnel_provider.rs`,
`tools/src/coredevice_stream.rs` and `tools/src/hid.rs`:
Copyright 2026 Jackson Coxson, MIT License.

## cafari-lite

<https://github.com/rPlayAI/cafari-lite>

Found the CarPlay window scene role (`UIWindowSceneSessionRoleCarPlay`) that video mode uses.
No code from it is included.
