import AppKit

struct SpotifyTrack: Equatable {
    var id: String
    var title: String
    var artist: String
    var artworkURL: URL?
}

/// Reads what Spotify is playing (via AppleScript) and downloads its cover art.
final class SpotifyNowPlaying {
    static let bundleID = "com.spotify.client"

    var onTrackChange: ((SpotifyTrack) -> Void)?
    var onArtwork: ((NSImage) -> Void)?
    private(set) var track: SpotifyTrack?

    private let script = NSAppleScript(source: """
        tell application "Spotify"
            if player state is stopped then return ""
            set t to current track
            return (id of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (artwork url of t)
        end tell
        """)

    init() {
        // Spotify broadcasts this on every play/pause/skip.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playbackChanged),
            name: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func playbackChanged(_ note: Notification) { refresh() }

    func togglePlayPause() {
        var error: NSDictionary?
        NSAppleScript(source: "tell application \"Spotify\" to playpause")?.executeAndReturnError(&error)
        if let error { NSLog("TouchBarWave: AppleScript error \(error)") }
    }

    func skip(_ direction: SkipDirection) {
        // Spotify's "previous track" restarts the song if it's a few seconds in, so rewind first to really go back.
        let source = switch direction {
        case .next: "tell application \"Spotify\" to next track"
        case .previous: "tell application \"Spotify\"\nset player position to 0\nprevious track\nend tell"
        }
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("TouchBarWave: AppleScript error \(error)") }
    }

    func refresh() {
        // Only talk to Spotify while it's running; `tell application` would otherwise launch it.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty else { return }
        var error: NSDictionary?
        guard let output = script?.executeAndReturnError(&error).stringValue, !output.isEmpty else {
            if let error { NSLog("TouchBarWave: AppleScript error \(error)") }
            return
        }
        let parts = output.components(separatedBy: "\n")
        guard parts.count >= 4 else { return }
        let next = SpotifyTrack(id: parts[0], title: parts[1], artist: parts[2], artworkURL: URL(string: parts[3]))
        guard next != track else { return }
        track = next
        onTrackChange?(next)

        guard let url = next.artworkURL else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                guard let self, self.track == next else { return }
                self.onArtwork?(image)
            }
        }.resume()
    }
}
