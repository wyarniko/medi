# Medi

Menu bar app for macOS 13+ that turns the edges of the trackpad into controls.
It works on the built-in trackpad and on Magic Trackpads, including ones connected later.

| Where | Gesture | Does |
|---|---|---|
| Right edge | slide up / down | Volume, with the native macOS display |
| Left edge | slide up / down | Brightness of the display under the pointer (built-in, Apple display, or any DDC/CI monitor) |
| Top edge | slide sideways | Keyboard backlight (own HUD) |
| Bottom edge | swipe left / right | Previous / next track |
| Corners | double-tap | Assignable: Mission Control, Mute, Lock Screen, Open App… |

Other features:
- Haptic tick per step, on the trackpad you touch.
- ⇧⌥ while sliding (or *Precise sliding*) for quarter steps.
- The pointer stays put while you slide.
- Active area, Swap sides, Require fn/⌥, light/dark appearance, Open at login.

## Build

`swift` on this Mac's PATH is python-swiftclient, so always go through `xcrun`:

```bash
make test          # gesture engine tests
make cert          # once, from Terminal.app: stable signing identity (see below)
make               # build, sign, copy to ~/Applications, launch (`make help` lists the rest)
```

On first launch, allow Medi in **System Settings › Privacy & Security › Accessibility**.
macOS only lets apps post volume and brightness keys, and hold the pointer, with this permission.

Why the certificate: macOS ties the Accessibility permission to the code signature.
- An ad-hoc signed build gets a new identity on every rebuild, so the permission has to be granted again each time.
- `make-signing-cert.sh` creates a self-signed "Medi Local Signing" identity in the login keychain, so the permission survives rebuilds.
- The first signing asks for the keychain password; choose *Always Allow*.
- To remove it later: Keychain Access › login › My Certificates.

## Layout

```
Sources/CMultitouch   C shim: loads private MultitouchSupport.framework via dlopen
Sources/MediCore      EdgeGestureEngine — pure gesture state machine (tested)
Sources/Medi          App: devices, actions, event tap, pointer hold, SwiftUI panel
Tests/MediCoreTests   Engine tests on synthetic frames, both trackpad sizes
scripts/              build-app.sh, make-signing-cert.sh, make-icon.swift
```

How it works:
- Touches come from `MultitouchSupport` per device, converted to millimetres, so edge widths match on trackpads of different sizes.
- Devices are re-enumerated on IOKit hot-plug (`AppleMultitouchDevice`) and after wake.
- Volume and built-in brightness are posted as system-defined media key events. External monitors: Apple displays through DisplayServices, others through DDC/CI (`IOAVService` I²C, Apple silicon), with Medi's own HUD.
- Keyboard light goes through CoreBrightness `KeyboardBrightnessClient`.
- Haptics use `MTActuator` on the touched device.

## Logs

```bash
make logs
```

You should see one `Device …` line per trackpad on launch, and `Slide …` / `Skip …` lines while you use the edges.

## Manual checklist (do it on both trackpads)

- [ ] Right edge up/down: volume display, 16 steps. With ⇧⌥ held: quarter steps.
- [ ] Left edge: brightness display; with the pointer on the external monitor, its brightness changes instead.
- [ ] Top edge sideways: keyboard light HUD top-right.
- [ ] Bottom edge swipe: track skips in Music/Spotify.
- [ ] Double-tap top-left: Mission Control. Double-tap top-right: mute.
- [ ] A haptic tick per step, on the trackpad being touched.
- [ ] The pointer does not move while sliding.
- [ ] Normal clicks, scrolling and taps near the edges still work.
- [ ] Turn the Magic Trackpad off and on: it reappears in Settings › Trackpads and works.
- [ ] Sleep and wake the Mac: gestures still work.
