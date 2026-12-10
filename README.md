<div align="center">

# Lumen

[![License](https://img.shields.io/badge/LICENSE-MIT-5C9E31?style=for-the-badge)](LICENSE)
[![Built by](https://img.shields.io/badge/BUILT%20BY-JEAN%20GALEA-8A2BE2?style=for-the-badge)](https://github.com/jgalea)

**Turn an iPad into a monitor for any HDMI source.**

</div>

An iPad monitor for USB-C HDMI capture cards. Plug in a card, connect a console, camera or computer, and the picture fills the screen with its sound on the speakers.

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
- CRT effect (curvature, scanlines, phosphor mask, vignette) and an LCD grid effect for handhelds
- Dimming below the iPad's minimum brightness, and boosting into the screen's HDR headroom
- Saved looks, plus built-in Clean, Retro TV, Handheld LCD and Vivid
- Stats overlay: input and display frame rate, dropped frames, capture-to-screen delay
- Picture in Picture, to keep the picture floating over other apps
- Full-screen picture on an external display or AirPlay screen, with the controls on the iPad
- Split View, Slide Over and Stage Manager
- Hardware keyboard shortcuts (hold ⌘ to see them)
- Built-in test pattern

## Keyboard

| Key | Action |
|---|---|
| S | Screenshot |
| R | Start or stop recording |
| Space | Freeze frame |
| M | Mute |
| Z | Cycle scaling |
| I | Show stats |
| 0 | Reset zoom |
| P | Picture in Picture |
| ↑ ↓ | Brightness |
| ⌘ , | Settings |

## Building

Requires Xcode 16 or later and iPadOS 17. The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
xcodegen generate
open Lumen.xcodeproj
```

To build for a device, create `Config/Local.xcconfig` with your team: `DEVELOPMENT_TEAM = YOURTEAMID`.

To run without a capture card, launch with `-LumenDemo YES` for the test pattern. `-LumenPreset` takes a comma-separated list (`retro`, `lcd`, `aspect43`, `crop`, `mirror`, `zoom`, `stats`, `freeze`, `dim`, `fill`, `picture`, `neutral`, `pip`), and `-LumenRecordSeconds 3` records a short clip on launch.
