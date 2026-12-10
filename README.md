# TouchBarWave

A live Spotify and Apple Music visualizer for the MacBook Pro Touch Bar.

![TouchBarWave on a MacBook Pro Touch Bar: album cover, song and artist, and a waveform colored from the album art, changing across three songs](docs/demo.gif)

Tap the album-art button in the control strip and the whole Touch Bar turns into a now-playing display: the album cover, the song and artist, and a glowing waveform that reacts to the music in real time, colored from the album art.

## Features

- **Spotify and Apple Music**: follows whichever app is playing and switches automatically
- **Live waveform**: a smooth, mirrored "silk ribbon" driven by a real-time FFT of the music app's audio (bass on the left, highs on the right)
- **Album-art colors**: up to six colors from the current cover spread across the waveform, including earthy tones like brown
- **Now playing**: cover art, song title and artist, updated on every track change
- **Always one tap away**: a button in the control strip shows the current cover, glowing in the album's color with the music
- **Tap to play/pause**: tap the song card for a ripple from the cover and play/pause
- **Swipe to skip**: drag the song card left/right to peek at the next/previous song (cover, title, artist) and let go to skip
- **Stays up across apps**: tap the waveform to close it and get the current app's Touch Bar back
- **Launch at login**: on by default, toggle it from the menu bar icon

## Requirements

- A MacBook Pro with a Touch Bar
- macOS 14.4 or later (uses Core Audio process taps)
- Xcode / Swift toolchain
- Spotify desktop app and/or Apple Music (the Music app)

## Install

1. Open **Terminal** (⌘ Space, type "Terminal", press Enter).

2. Install Apple's command-line developer tools (skip this if Xcode is already installed):

   ```sh
   xcode-select --install
   ```

   Click **Install** in the popup and wait for it to finish.

3. Download, build and launch TouchBarWave:

   ```sh
   git clone https://github.com/Sameed-Uddin/TouchBarWave.git
   cd TouchBarWave
   ./build.sh run
   ```

   This builds the app, installs it to `~/Applications/TouchBarWave.app` and launches it. It runs as a menu bar app (waveform icon) with no Dock icon, and starts automatically at login.

4. Allow the two permissions macOS asks for:

   - **System audio recording**: to listen to Spotify's and Apple Music's audio only (nothing is recorded or saved). If it opens System Settings instead, turn TouchBarWave on there and reopen the app.
   - **Automation → Spotify / Music**: to read the current song and cover art, and to play, pause and skip songs

5. Play a song in Spotify or Apple Music and tap the new button in the Touch Bar's control strip.

### Updating

```sh
cd TouchBarWave
git pull
./build.sh run
```

## Next / previous song previews (optional)

Swiping always skips songs, and swiping right always previews the previous song. To also *see* the next song on Spotify, connect the Spotify Web API (Apple Music doesn't share its Up Next queue with other apps, so its next-song preview shows a placeholder):

1. Create an app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard)
2. Set its Redirect URI to `http://127.0.0.1:8975/callback` and enable **Web API**
3. Click the menu bar icon → **Connect Spotify for Song Previews…**, paste the Client ID and sign in

## How it works

| Part | File |
| --- | --- |
| Captures only the music apps' audio with a Core Audio process tap | `Sources/TouchBarWave/PlayerAudioTap.swift` |
| FFT → log-spaced, auto-gained frequency bands (Accelerate/vDSP) | `Sources/TouchBarWave/SpectrumAnalyzer.swift` |
| Draws the waveform | `Sources/TouchBarWave/VisualizerView.swift` |
| Picks colors from the album art | `Sources/TouchBarWave/BarPalette.swift` |
| Song, cover, play/pause and skip for Spotify and Apple Music via AppleScript | `Sources/TouchBarWave/MusicPlayer.swift` |
| Cover + title layout | `Sources/TouchBarWave/NowPlayingView.swift` |
| Swipeable song card with next/previous peek | `Sources/TouchBarWave/TrackCarouselView.swift` |
| Next/previous song info (Web API, PKCE sign-in) | `Sources/TouchBarWave/SpotifyWebAPI.swift` |
| System-wide Touch Bar + control strip button | `Sources/TouchBarWave/TouchBarController.swift`, `Sources/TouchBarPrivate/` |

## Note

Showing a Touch Bar system-wide relies on private macOS APIs (`NSTouchBar` system modal, `DFRFoundation`), so this app can't be distributed through the Mac App Store.

## License

[MIT](LICENSE)
