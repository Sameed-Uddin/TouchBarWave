import Accelerate
import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let ring = SampleRing(capacity: 8192)
    private lazy var tap = SpotifyAudioTap(ring: ring)
    private let analyzer = SpectrumAnalyzer(bandCount: 72)
    private let visualizer = VisualizerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 30))
    private lazy var nowPlayingView = NowPlayingView(visualizer: visualizer)
    private lazy var touchBar = TouchBarController(nowPlaying: nowPlayingView)
    private let nowPlaying = SpotifyNowPlaying()
    private let webAPI = SpotifyWebAPI()

    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var connectItem: NSMenuItem!
    private var samples: [Float] = []

    private var playing = false
    private var spotifyFrontmost = false
    private var spotifyRunning = false
    private var lastError: String?
    private var neighborsTask: Task<Void, Never>?
    /// Songs played this session (oldest first), so swiping right can preview the previous song without the Web API.
    private var history: [(id: String, card: TrackCardInfo)] = []
    private var currentEntry: (id: String, card: TrackCardInfo)?
    private var secondsSinceNeighbors = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        samples = [Float](repeating: 0, count: analyzer.fftSize)
        nowPlayingView.setArtwork(TouchBarController.spotifyIcon)
        _ = touchBar

        nowPlaying.onTrackChange = { [weak self] track in
            guard let self else { return }
            nowPlayingView.setTrack(title: track.title, artist: track.artist)
            recordHistory(track)
            refreshNeighbors()
        }
        nowPlaying.onArtwork = { [weak self] image in
            guard let self else { return }
            nowPlayingView.setArtwork(image)
            let palette = BarPalette.from(image)
            visualizer.palette = palette
            nowPlayingView.setAccentColor(palette.high)
            touchBar.trayButton.setArtwork(image)
            touchBar.trayButton.setGlowColor(palette.high)
            currentEntry?.card.artwork = image
        }
        nowPlayingView.onPlayPause = { [weak self] in
            self?.nowPlaying.togglePlayPause()
        }
        nowPlayingView.onSkip = { [weak self] direction in
            self?.nowPlaying.skip(direction)
        }
        webAPI.onConnectionChange = { [weak self] connected in
            guard let self else { return }
            refreshMenu()
            refreshNeighbors()
            if !connected, webAPI.clientID != nil { showConnectionFailed() }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.frontmostAppChanged() } }

        enableLaunchAtLoginOnFirstRun()
        buildMenu()

        let render = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderFrame() }
        }
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watchSpotify() }
        }
        RunLoop.main.add(render, forMode: .common)
        RunLoop.main.add(watch, forMode: .common)
        watchSpotify()
        frontmostAppChanged()
        if CommandLine.arguments.contains("--show") { showNow() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        tap.stop()
        touchBar.minimize()
        touchBar.hideTray()
    }

    // MARK: - Spotify tracking

    /// Once opened, the bar stays up across app switches until the waveform or cover art is tapped.
    private func frontmostAppChanged() {
        spotifyFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == SpotifyNowPlaying.bundleID
        if spotifyFrontmost {
            nowPlaying.refresh()
        }
    }

    /// The glowing button is always in the control strip; quitting Spotify closes the bar.
    private func spotifyRunningChanged(_ running: Bool) {
        guard running != spotifyRunning else { return }
        spotifyRunning = running
        if !running, touchBar.isPresented { touchBar.minimize() }
    }

    private func watchSpotify() {
        let processes = SpotifyAudioTap.spotifyProcesses()
        if processes != tap.tappedProcesses {
            do {
                try tap.start(processes: processes)
                lastError = nil
            } catch {
                lastError = "\(error)"
                NSLog("TouchBarWave: \(error)")
            }
        }
        playing = SpotifyAudioTap.isPlaying(processes)
        touchBar.trayButton.setPlaying(playing)
        if playing, nowPlaying.track == nil { nowPlaying.refresh() }
        if !touchBar.isPresented { touchBar.showTray() }
        spotifyRunningChanged(!NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyNowPlaying.bundleID).isEmpty)

        // The queue can change without the song changing (e.g. "Add to queue"), so re-check it now and then.
        secondsSinceNeighbors += 1
        if touchBar.isPresented, secondsSinceNeighbors >= 15 { refreshNeighbors() }
        refreshMenu()
    }

    private func recordHistory(_ track: SpotifyTrack) {
        if history.last?.id == track.id {
            // Went back a song: it's current again, so it's no longer "previous".
            history.removeLast()
        } else if let currentEntry, currentEntry.id != track.id {
            history.append(currentEntry)
            if history.count > 50 { history.removeFirst() }
        }
        currentEntry = (track.id, TrackCardInfo(title: track.title, artist: track.artist, artwork: nil))
    }

    /// Previous song comes from our own history; the next song needs the Spotify Web API (the queue isn't exposed locally).
    private func refreshNeighbors() {
        secondsSinceNeighbors = 0
        neighborsTask?.cancel()
        let localPrevious = history.last?.card
        nowPlayingView.setNeighbors(previous: localPrevious, next: nil)
        guard webAPI.isConnected else { return }
        let currentURI = nowPlaying.track?.id
        neighborsTask = Task { [weak self] in
            guard let self else { return }
            let (previous, next) = await webAPI.neighbors(of: currentURI)
            let nextCard = await card(for: next)
            let previousCard = localPrevious == nil ? await card(for: previous) : localPrevious
            guard !Task.isCancelled else { return }
            nowPlayingView.setNeighbors(previous: previousCard, next: nextCard)
        }
    }

    private func card(for track: WebTrack?) async -> TrackCardInfo? {
        guard let track else { return nil }
        let artwork: NSImage? = if let url = track.artworkURL { await webAPI.image(at: url) } else { nil }
        return TrackCardInfo(title: track.title, artist: track.artist, artwork: artwork)
    }

    private func renderFrame() {
        if playing { ring.copyLatest(into: &samples) }
        // The control strip button glows with the music even while the full bar is closed.
        touchBar.trayButton.setLevel(playing ? vDSP.rootMeanSquare(samples[(samples.count - 2048)...]) : 0)

        guard touchBar.isPresented else { return }
        if playing {
            analyzer.process(samples, sampleRate: tap.sampleRate)
        } else {
            analyzer.decay()
        }
        visualizer.update(bands: analyzer.bands)
    }

    // MARK: - Launch at login

    private func enableLaunchAtLoginOnFirstRun() {
        guard !UserDefaults.standard.bool(forKey: "loginItemConfigured") else { return }
        try? SMAppService.mainApp.register()
        UserDefaults.standard.set(true, forKey: "loginItemConfigured")
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("TouchBarWave: launch at login: \(error)")
        }
        refreshMenu()
    }

    // MARK: - Spotify Web API connection

    @objc private func toggleSpotifyConnection() {
        if webAPI.isConnected {
            webAPI.disconnect()
            return
        }
        let alert = NSAlert()
        alert.messageText = "Connect Spotify for song previews"
        alert.informativeText = """
            To see the next / previous song while swiping:

            1. Go to developer.spotify.com/dashboard and create an app (any name).
            2. Set its Redirect URI to:  \(SpotifyWebAPI.redirectURI)
            3. Tick "Web API", save, and paste the app's Client ID below.
            """
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "Client ID"
        field.stringValue = webAPI.clientID ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let clientID = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else { return }
        webAPI.connect(clientID: clientID)
    }

    private func showConnectionFailed() {
        let alert = NSAlert()
        alert.messageText = "Couldn't connect to Spotify"
        alert.informativeText = "Check the Client ID and that the app's Redirect URI is exactly \(SpotifyWebAPI.redirectURI), then try again."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Menu bar

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "TouchBarWave")

        let menu = NSMenu()
        statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let show = NSMenuItem(title: "Show on Touch Bar", action: #selector(showNow), keyEquivalent: "s")
        show.target = self
        menu.addItem(show)
        connectItem = NSMenuItem(title: "", action: #selector(toggleSpotifyConnection), keyEquivalent: "")
        connectItem.target = self
        menu.addItem(connectItem)
        loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        refreshMenu()
    }

    private func refreshMenu() {
        guard statusLine != nil else { return }
        if let lastError {
            statusLine.title = "Error: \(lastError)"
        } else if tap.tappedProcesses.isEmpty {
            statusLine.title = "Spotify isn't running"
        } else {
            statusLine.title = playing ? "Spotify is playing ♪" : "Spotify is paused"
        }
        connectItem.title = webAPI.isConnected ? "Disconnect Spotify Song Previews" : "Connect Spotify for Song Previews…"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func showNow() {
        nowPlaying.refresh()
        touchBar.present()
    }
}
