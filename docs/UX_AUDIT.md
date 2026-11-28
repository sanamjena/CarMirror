# UI/UX audit

Audit of CarMirror's phone screens (Mirror tab, IPTV tab) and the CarPlay screen, done by reviewing
the code before the first device test. Every finding below was fixed in the same change.

Severity: 🔴 broken or misleading · 🟠 confusing or missing feedback · 🟡 polish

## Phone: Mirror tab

| # | Sev | Finding | Fix |
|---|---|---|---|
| M1 | 🟠 | The only action is a bare 80×80 system record icon with no label, so it's unclear what it does. | A full-width **Start sharing screen** button opens the system broadcast picker. |
| M2 | 🔴 | "Sharing screen" could stay on forever if the broadcast extension crashed, because the flag was never cleared. | Sharing counts as on only when a frame arrived in the last 5 s. Old frames are deleted when a broadcast starts. |
| M3 | 🟠 | No indication of whether CarPlay is connected, so the user can't tell why the car screen is empty. | A **Status** section shows CarPlay, screen sharing and location, each with a colour plus text. |
| M4 | 🟠 | "Allow location" always showed, even when allowed, and did nothing when permission was denied. | The button appears only when needed: **Allow location access**, or **Open Settings** if denied. The footer explains why it's needed. |
| M5 | 🟡 | Instructions were one dense paragraph. | Numbered **How to use** steps. |
| M6 | 🟡 | Nothing on the Mirror tab said that IPTV playback takes over the car screen. | The status footer says so while IPTV is playing. |

## Phone: IPTV tab

| # | Sev | Finding | Fix |
|---|---|---|---|
| I1 | 🟠 | The server field placeholder was long and got truncated. | Grouped **Server** and **Account** sections, a short placeholder, and help text in the footer. |
| I2 | 🟠 | The keyboard Return key did nothing, so the user had to dismiss it to reach Sign In. | Return moves to the next field, and **Go** submits the form. |
| I3 | 🟡 | The password field had no way to show the password, and long Xtream passwords are easy to mistype. | Show/hide password button. |
| I4 | 🟠 | Network errors showed raw system text ("The request timed out"). | Plain-language messages for offline, unreachable server, timeout, https failure and bad credentials. |
| I5 | 🔴 | After tapping a channel inside a category, nothing visible happened. The player only appeared on the IPTV home screen, so playback looked broken. | A **Now Playing bar** stays above the tab bar on every IPTV screen: title, state and Stop. Tapping it opens a full player sheet. |
| I6 | 🔴 | Streams that failed to play (offline, unsupported format) failed silently. | Playback has explicit Loading / Playing / Failed states, shown in the bar, the player sheet and on the car screen. |
| I7 | 🟠 | No sign of which channel was playing in the list. | A speaker icon on the current row, and a light haptic on tap. |
| I8 | 🟠 | `.mkv` and `.avi` movies were listed like any other and then failed. | They're labelled "MKV · may not play". |
| I9 | 🟠 | Load errors showed a red line with no way to recover, and empty categories showed a blank list. | Error state with **Try Again**, empty state, pull-to-refresh, and "No results" when searching. |
| I10 | 🟠 | **Sign Out** sat in the toolbar and fired immediately, wiping the saved login. | Moved to an Account section with confirmation. The section also shows the server and username in use. |
| I11 | 🟡 | Channel logos were read out by VoiceOver as unlabeled images. | Logos are hidden from VoiceOver. Rows and the Now Playing bar have proper labels. |

## Car screen (CarPlay)

| # | Sev | Finding | Fix |
|---|---|---|---|
| C1 | 🔴 | Video filled the whole window, including the area under the CarPlay sidebar, so part of the picture was hidden. | Video and messages are laid out inside the CarPlay safe area. |
| C2 | 🟠 | Status was a single line of white text that was hard to read at a glance. | Large SF Symbol, bold title, and a short detail line for every state. |
| C3 | 🟠 | A black screen while an IPTV stream buffered looked like a failure. | Shows "Loading *channel*…", then the video. |
| C4 | 🔴 | A stream that failed to play left a black screen. | Shows "Couldn't play *channel*" with the reason. |
| C5 | 🟠 | No way to stop IPTV from the car. | A **Stop** map button appears while IPTV is active. |
| C6 | 🟡 | No indication of what was playing. | The channel name shows for 4 s when playback starts. |
| C7 | 🟡 | "Paused while driving" didn't say that audio continues. | The detail line says audio keeps playing and video returns when parked. |

## Reliability issues found during the audit

| # | Sev | Finding | Fix |
|---|---|---|---|
| R1 | 🔴 | Passwords containing `/`, `?` or `#` produced broken stream URLs. | Path components are percent-encoded. |
| R2 | 🔴 | The app crashed at launch if the App Group was unavailable (for example in unsigned simulator builds). | Falls back to local storage instead of crashing. |
| R3 | 🟠 | Speed readings between "stopped" and "moving" kept the 3 s stop timer running, so creeping traffic could un-blank the screen. | The timer resets unless the car is really stopped. Covered by tests. |
