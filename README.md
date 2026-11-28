# Medi

[![CI](https://github.com/wyarniko/medi/actions/workflows/ci.yml/badge.svg)](https://github.com/wyarniko/medi/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/wyarniko/medi)](https://github.com/wyarniko/medi/releases/latest)
[![License: Unlicense](https://img.shields.io/badge/license-Unlicense-blue)](LICENSE)

**[⬇ Download the latest release](https://github.com/wyarniko/medi/releases/latest)** · [All releases](https://github.com/wyarniko/medi/releases)

A macOS menu bar app that turns the edges of your trackpad into controls.
It works on the built-in trackpad and on Magic Trackpads, including ones connected later.

<p align="center">
  <img src="docs/images/gestures.gif" width="640" alt="Animated illustration of Medi's gestures: sliding along the right edge changes volume, the left edge brightness, the top edge keyboard light, a swipe on the bottom edge skips a track, and a double-tap in a corner opens Mission Control">
</p>

<p align="center">
  <img src="docs/images/panel.png" width="320" alt="Medi menu bar panel: trackpad diagram with volume and brightness levels, corner actions, edge toggles and feel settings">
  &nbsp;
  <img src="docs/images/settings.png" width="320" alt="Medi settings: swap sides, active area, required key, pointer hold, precise sliding, appearance, open at login and connected trackpads">
</p>

| Where | Gesture | Does |
|---|---|---|
| Right edge | slide up / down | Volume, with the native macOS display |
| Left edge | slide up / down | Brightness of the display under the pointer (built-in, Apple display, or any DDC/CI monitor) |
| Top edge | slide sideways | Keyboard backlight (own HUD) |
| Bottom edge | slide left / right | **Seek mode:** scrub the playing video or song smoothly; a slow finger moves by seconds, a quick flick by minutes |
| Bottom edge | swipe left / right | **Tracks mode:** previous / next track |
| Bottom edge | double-tap | Play / pause (optional) |
| Corners | double-tap | Assignable: Mission Control, Mute, Lock Screen, Screenshot, Open App… |

Other features:
- A haptic tick per step, on the trackpad you touch.
- Hold ⇧⌥ while sliding (or turn on *Precise sliding*) for quarter steps.
- The pointer stays put while you slide.
- Active area, Swap sides, Require fn/⌥, light/dark appearance, Open at login.

## Seek mode

Pick *Seek* for the bottom edge in the panel. Medi sets the player's position directly over Apple events, so scrubbing is continuous instead of the 5–10 s jumps players bind to ← →.

- **Chrome, Arc, Brave, Edge, Vivaldi, Yandex:** turn on *View › Developer › Allow JavaScript from Apple Events* once.
- **Safari:** turn on *Develop › Allow JavaScript from Apple Events* (show the Develop menu in Settings › Advanced first).
- **QuickTime Player, VLC, Music, Spotify:** nothing to set up.
- The first scrub in each app asks you to let Medi control it (Privacy & Security › Automation).
- Anything else (Firefox, Zen, IINA, and Netflix, which breaks if anything else seeks it) gets ← → presses, one per step.
- Spotify and Music in the background are scrubbed only while playing, and only once Medi is allowed to control them.

## Requirements

- macOS 13 Ventura or later, Apple silicon or Intel.
- DDC/CI brightness for third-party monitors needs an Apple silicon Mac.

## Install

1. Download **[Medi.zip](https://github.com/wyarniko/medi/releases/latest/download/Medi.zip)** from the [latest release](https://github.com/wyarniko/medi/releases/latest).
2. Unzip it and move `Medi.app` to Applications.
3. Open Medi. It isn't notarized, so macOS says it can't verify the developer: click **Done**, then go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway** next to Medi.
4. Allow Medi in **System Settings › Privacy & Security › Accessibility**.
   macOS only lets apps post volume and brightness keys, and hold the pointer, with this permission.

After an update, macOS may ask for the Accessibility permission again: remove the old Medi entry from the list and enable the new one.

## Build from source

Needs Xcode or the Xcode Command Line Tools (Swift 5.9+).

```bash
git clone https://github.com/wyarniko/medi.git
cd medi
make test          # run the gesture engine tests
make cert          # optional, once, from Terminal.app: stable signing identity (see below)
make               # build, sign, copy to ~/Applications and launch
```

`make help` lists the other tasks. The scripts call `xcrun swift`, so they use the Xcode toolchain even if another `swift` is on your `PATH`.

On first launch, allow Medi in **System Settings › Privacy & Security › Accessibility**.
If the permission gets stuck after a rebuild, run `make permissions` and enable Medi again.

### Why the signing certificate

macOS ties the Accessibility permission to the code signature.
- An ad-hoc signed build gets a new identity on every rebuild, so you have to grant the permission again each time.
- `make cert` (`scripts/make-signing-cert.sh`) creates a self-signed "Medi Local Signing" identity in your login keychain, so the permission survives rebuilds. The certificate never leaves your Mac.
- The first signing asks for your keychain password; choose *Always Allow*.
- To remove it later: Keychain Access › login › My Certificates.

Without the certificate the build is ad-hoc signed and still works.

## How it works

```
Sources/CMultitouch   C shim: loads the private MultitouchSupport.framework via dlopen
Sources/MediCore      EdgeGestureEngine — pure gesture state machine (unit tested)
Sources/Medi          App: devices, actions, event tap, pointer hold, SwiftUI panel
Tests/MediCoreTests   Engine tests on synthetic frames, for both trackpad sizes
scripts/              build-app.sh, make-signing-cert.sh, make-icon.swift, make-demo-gif.swift
```

- Touches come from `MultitouchSupport` per device and are converted to millimetres, so edge widths match on trackpads of different sizes.
- Devices are re-enumerated on IOKit hot-plug (`AppleMultitouchDevice`) and after wake.
- Volume and built-in brightness are posted as system-defined media key events. External monitors: Apple displays through DisplayServices, others through DDC/CI (`IOAVService` I²C, Apple silicon), with Medi's own HUD.
- The keyboard backlight goes through CoreBrightness `KeyboardBrightnessClient`.
- Haptics use `MTActuator` on the touched device.

> **Private APIs.** Medi relies on undocumented macOS frameworks (MultitouchSupport, DisplayServices, CoreBrightness, login). They are loaded at runtime, so a macOS update can break a feature without warning. For the same reason Medi can't be distributed through the App Store.

## Logs

```bash
make logs
```

You should see one `Device …` line per trackpad on launch, and `Slide …` / `Skip …` lines while you use the edges.

## Manual test checklist

Run it on both the built-in trackpad and a Magic Trackpad.

- [ ] Right edge up/down: volume display, 16 steps. With ⇧⌥ held: quarter steps.
- [ ] Left edge: brightness display; with the pointer on an external monitor, its brightness changes instead.
- [ ] Top edge sideways: keyboard backlight HUD in the top-right corner.
- [ ] Bottom edge swipe in Tracks mode: track skips in Music/Spotify.
- [ ] Bottom edge in Seek mode: a YouTube video in Chrome, Arc and Safari scrubs smoothly, with a time HUD; slow = fine, quick = far.
- [ ] Seek in QuickTime, Music and Spotify (background, while playing); Zen/Firefox/IINA fall back to ← → jumps.
- [ ] Double-tap top-left: Mission Control. Double-tap top-right: mute.
- [ ] A haptic tick per step, on the trackpad being touched.
- [ ] The pointer does not move while sliding.
- [ ] Normal clicks, scrolling and taps near the edges still work.
- [ ] Turn the Magic Trackpad off and on: it reappears in Settings › Trackpads and works.
- [ ] Sleep and wake the Mac: gestures still work.

## Contributing

Issues and pull requests are welcome. Please run `make test` before opening a pull request, and go through the manual checklist for changes to input handling.

Releases are built by CI: pushing a tag such as `v1.2.3` runs the tests, builds a universal `Medi.app` and publishes it on the Releases page.

## License

Public domain — [The Unlicense](LICENSE). Use it however you like, no attribution needed.
