# TouchBarWave

A live Spotify visualizer for the MacBook Pro Touch Bar.

Tap the glowing yellow Spotify button in the control strip and the whole Touch Bar turns into a now-playing display: the album cover, the song and artist, and a glowing waveform that reacts to the music in real time, colored from the album art.

## Features

- **Live waveform**: a smooth, mirrored "silk ribbon" driven by a real-time FFT of Spotify's audio (bass on the left, highs on the right)
- **Album-art colors**: the waveform's gradient is picked from the two most vivid colors of the current cover
- **Now playing**: cover art, song title and artist, updated on every track change
- **Always one tap away**: a pulsing yellow Spotify button lives in the control strip in every app
- **Stays up across apps**: tap the waveform or cover to close it and get the current app's Touch Bar back

## Requirements

- A MacBook Pro with a Touch Bar
- macOS 14.4 or later (uses Core Audio process taps)
- Xcode / Swift toolchain
- Spotify desktop app

## Build & run

```sh
./build.sh run
```

This builds `build/TouchBarWave.app` and launches it. It runs as a menu bar app (waveform icon) with no Dock icon.

On first launch macOS asks for two permissions:

1. **System audio recording**: to listen to Spotify's audio only (nothing is recorded or saved)
2. **Automation → Spotify**: to read the current song name and cover art

## How it works

| Part | File |
| --- | --- |
| Captures only Spotify's audio with a Core Audio process tap | `Sources/TouchBarWave/SpotifyAudioTap.swift` |
| FFT → log-spaced, auto-gained frequency bands (Accelerate/vDSP) | `Sources/TouchBarWave/SpectrumAnalyzer.swift` |
| Draws the waveform | `Sources/TouchBarWave/VisualizerView.swift` |
| Picks colors from the album art | `Sources/TouchBarWave/BarPalette.swift` |
| Song title, artist and cover via AppleScript | `Sources/TouchBarWave/SpotifyNowPlaying.swift` |
| Cover + title layout | `Sources/TouchBarWave/NowPlayingView.swift` |
| System-wide Touch Bar + control strip button | `Sources/TouchBarWave/TouchBarController.swift`, `Sources/TouchBarPrivate/` |

## Note

Showing a Touch Bar system-wide relies on private macOS APIs (`NSTouchBar` system modal, `DFRFoundation`), so this app can't be distributed through the Mac App Store.
