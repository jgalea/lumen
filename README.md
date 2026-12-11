<div align="center">

# Lumen

[![License](https://img.shields.io/badge/LICENSE-MIT-5C9E31?style=for-the-badge)](LICENSE)
[![Built by](https://img.shields.io/badge/BUILT%20BY-JEAN%20GALEA-8A2BE2?style=for-the-badge)](https://github.com/jgalea)

**Turn an iPad or a Mac into a monitor for any HDMI source.**

</div>

An iPad and Mac monitor for USB-C HDMI capture cards. Plug in a card, connect a console, camera or computer, and the picture fills the screen with its sound on the speakers.

## Features

- Finds the card automatically and reconnects when it's replugged
- Choice of the card's resolution and frame rate
- Audio passthrough with volume, a level meter and an A/V sync delay
- Screenshots and video recording (HEVC, with the card's audio) saved to Photos
- Fit, Fill, Stretch and Pixel Perfect scaling, aspect-ratio override and overscan crop
- Removes black bars automatically, so a 4:3 game sent in a 16:9 signal fills the screen
- Pinch to zoom, drag to pan, double-tap to reset
- Freeze frame, mirror and upside-down
- MetalFX upscaling to the screen's resolution
- Picture adjustment: brightness, contrast, saturation, hue and gamma
- CRT effect (curvature, scanlines, vignette, and aperture grille, slot or shadow mask), composite video softness, and an LCD grid effect with handheld colours
- Dimming below the iPad's minimum brightness, and boosting into the screen's HDR headroom
- Saved looks, plus built-in Clean, Retro TV, Handheld LCD, Vivid, Arcade CRT, Living Room TV and Colour Handheld
- Camera tools: focus peaking, zebras, false colour, a luma waveform, frame guides (2.39:1, 1.85:1, 4:3, 1:1, 9:16, centre cross, thirds, safe areas), anamorphic de-squeeze and 3D LUTs (.cube) for monitoring
- Stats overlay: input and display frame rate, dropped frames, capture-to-screen delay
- Picture in Picture, to keep the picture floating over other apps
- Full-screen picture on an external display or AirPlay screen, with the controls on the iPad
- Split View, Slide Over and Stage Manager
- Hardware keyboard shortcuts (hold ⌘ to see them)
- Game Mode: skips upscaling and the audio delay and picks the capture format with the least delay
- Troubleshooting help when the card is connected but sends no picture
- Built-in test pattern

## On the Mac

The Mac app is a native macOS app built from the same code. The window is just the picture: it keeps the picture's shape as you resize it, the controls appear when the pointer moves over it, and double-clicking goes full screen. Float on Top keeps the window above other apps, in place of Picture in Picture. The View and Capture menus carry every control, with the same single-key shortcuts, and the Capture menu picks between cards and cameras when there's more than one. Screenshots go to Pictures/Lumen and recordings to Movies/Lumen. Lumen Pro is one purchase for both.

## Lumen Pro

The monitor itself is free. A one-time Lumen Pro purchase adds the CRT, composite and LCD effects, every built-in look, saved looks, recording, Picture in Picture, external display output and the camera tools.

## Keyboard

| Key | Action |
|---|---|
| S | Screenshot |
| R | Start or stop recording |
| Space | Freeze frame |
| M | Mute |
| Z | Cycle scaling |
| I | Show stats |
| G | Game Mode |
| 0 | Reset zoom |
| P | Picture in Picture (Float on Top on the Mac) |
| ↑ ↓ | Brightness |
| ⌘ , | Settings |

## Building

Requires Xcode 16 or later, and iPadOS 17 or macOS 14. The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
xcodegen generate
open Lumen.xcodeproj
```

The `Lumen` scheme builds the iPad app and `LumenMac` the Mac app, from the same sources.

To build for a device, create `Config/Local.xcconfig` with your team: `DEVELOPMENT_TEAM = YOURTEAMID`.

To run without a capture card, launch with `-LumenDemo YES` for the test pattern. `-LumenPreset` takes a comma-separated list (`retro`, `lcd`, `aspect43`, `crop`, `mirror`, `zoom`, `stats`, `game`, `freeze`, `dim`, `fill`, `picture`, `neutral`, `aperture`, `slot`, `shadow`, `composite`, `handheldcolors`, `arcade`, `livingroom`, `colourhandheld`, `pip`, `peaking`, `zebras`, `falsecolor`, `waveform`, `guides`, `desqueeze`, `lut`), `-LumenLUTFile /path/to/file.cube` imports a LUT for the `lut` preset, and `-LumenRecordSeconds 3` records a short clip on launch. Debug builds take `-LumenPro YES` to unlock Pro without a purchase, `-LumenLandscape YES` to turn to landscape when the app runs full screen, `-LumenLogStats YES` to print the capture status and delay once a second, `-LumenDrawHidden YES` to keep drawing while the Mac app is hidden, for window captures in automated tests, and, for latency runs on the Mac, `-LumenScreen 1` to move the window to another screen (by its index in `NSScreen.screens`), `-LumenFullScreen YES` to go full screen with the controls kept hidden, and `-LumenQuitAfter 20` to leave full screen and quit after that many seconds. With `-LumenLogStats YES` the stats are logged even while the readout is off. On the Mac, the `pip` preset turns on Float on Top. Running from Xcode uses `Config/Lumen.storekit`, so purchases work in the simulator without App Store Connect.
