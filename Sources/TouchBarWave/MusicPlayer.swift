import AppKit

struct PlayerTrack: Equatable {
    var id: String
    var title: String
    var artist: String
}

/// One music app we follow (Spotify or Apple Music): what it's playing, its cover art, and play/pause/skip.
/// Everything goes through the app's AppleScript interface.
final class MusicPlayer {
    enum Kind: String {
        case spotify, appleMusic
    }

    let kind: Kind
    var onTrackChange: ((PlayerTrack) -> Void)?
    var onArtwork: ((NSImage) -> Void)?
    private(set) var track: PlayerTrack?
    private(set) var artwork: NSImage?

    var bundleID: String {
        switch kind {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        }
    }

    var displayName: String {
        switch kind {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        }
    }

    /// The name AppleScript knows the app by.
    private var scriptName: String {
        switch kind {
        case .spotify: "Spotify"
        case .appleMusic: "Music"
        }
    }

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private(set) lazy var icon: NSImage = {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "music.note", accessibilityDescription: displayName)!
    }()

    private lazy var nowPlayingScript: NSAppleScript? = switch kind {
    case .spotify:
        NSAppleScript(source: """
            tell application "Spotify"
                if player state is stopped then return {}
                set t to current track
                return {id of t, name of t, artist of t, artwork url of t}
            end tell
            """)
    case .appleMusic:
        // Streamed Apple Music songs are "URL tracks"; some have no persistent ID or artwork, hence the trys.
        NSAppleScript(source: """
            tell application "Music"
                if player state is stopped then return {}
                set t to current track
                set trackID to ""
                try
                    set trackID to persistent ID of t
                end try
                set artData to missing value
                try
                    set artData to raw data of artwork 1 of t
                end try
                return {trackID, name of t, artist of t, artData}
            end tell
            """)
    }

    init(kind: Kind) {
        self.kind = kind
        // Both apps broadcast one of these on every play/pause/skip.
        let notification = switch kind {
        case .spotify: "com.spotify.client.PlaybackStateChanged"
        case .appleMusic: "com.apple.Music.playerInfo"
        }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(playbackChanged),
            name: Notification.Name(notification),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    @objc private func playbackChanged(_ note: Notification) { refresh() }

    func togglePlayPause() {
        run("tell application \"\(scriptName)\" to playpause")
    }

    func skip(_ direction: SkipDirection) {
        switch (direction, kind) {
        case (.next, _):
            run("tell application \"\(scriptName)\" to next track")
        case (.previous, .spotify):
            // Spotify's "previous track" restarts the song if it's a few seconds in, so rewind first to really go back.
            run("tell application \"Spotify\"\nset player position to 0\nprevious track\nend tell")
        case (.previous, .appleMusic):
            // Music's "previous track" always goes to the previous song ("back track" is the one that restarts).
            run("tell application \"Music\" to previous track")
        }
    }

    /// Asks the app what's playing; fires `onTrackChange` (and later `onArtwork`) when the song changed.
    func refresh() {
        // Only talk to the app while it's running; `tell application` would otherwise launch it.
        guard isRunning else { return }
        var error: NSDictionary?
        guard let result = nowPlayingScript?.executeAndReturnError(&error), result.numberOfItems >= 4 else {
            if let error { NSLog("TouchBarWave: \(displayName) AppleScript error \(error)") }
            return
        }
        let title = result.atIndex(2)?.stringValue ?? ""
        let artist = result.atIndex(3)?.stringValue ?? ""
        let id = result.atIndex(1)?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? "\(title)|\(artist)"
        let next = PlayerTrack(id: id, title: title, artist: artist)
        guard next != track else { return }
        track = next
        artwork = nil
        onTrackChange?(next)

        switch kind {
        case .spotify:
            if let url = result.atIndex(4)?.stringValue.flatMap(URL.init(string:)) { loadArtwork(from: url, for: next) }
        case .appleMusic:
            if let data = result.atIndex(4)?.data, let image = NSImage(data: data) {
                deliver(image, for: next)
            } else {
                lookUpArtwork(for: next)
            }
        }
    }

    /// Re-sends the current song and cover, e.g. when this app becomes the one shown on the Touch Bar.
    func republish() {
        guard let track else { return }
        onTrackChange?(track)
        if let artwork { onArtwork?(artwork) }
    }

    // MARK: - Artwork

    private func deliver(_ image: NSImage, for requested: PlayerTrack) {
        guard track == requested else { return }
        artwork = image
        onArtwork?(image)
    }

    private func loadArtwork(from url: URL, for requested: PlayerTrack) {
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async { self?.deliver(image, for: requested) }
        }.resume()
    }

    /// Apple Music songs without embedded artwork: find the cover in Apple's public iTunes catalog by title and artist.
    private func lookUpArtwork(for requested: PlayerTrack) {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(requested.artist) \(requested.title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        URLSession.shared.dataTask(with: components.url!) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let small = (json["results"] as? [[String: Any]])?.first?["artworkUrl100"] as? String,
                  let url = URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
            else { return }
            self?.loadArtwork(from: url, for: requested)
        }.resume()
    }

    private func run(_ source: String) {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("TouchBarWave: \(displayName) AppleScript error \(error)") }
    }
}
