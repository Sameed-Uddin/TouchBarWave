import Accelerate
import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let ring = SampleRing(capacity: 8192)
    private lazy var tap = PlayerAudioTap(ring: ring)
    private let analyzer = SpectrumAnalyzer(bandCount: 72)
    private let visualizer = VisualizerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 30))
    private lazy var nowPlayingView = NowPlayingView(visualizer: visualizer)
    private lazy var touchBar = TouchBarController(nowPlaying: nowPlayingView)
    private let players = [MusicPlayer(kind: .spotify), MusicPlayer(kind: .appleMusic)]
    /// The app whose song is shown: whichever is playing, else the last one that played.
    private lazy var active: MusicPlayer = {
        let saved = UserDefaults.standard.string(forKey: "activePlayer").flatMap(MusicPlayer.Kind.init(rawValue:))
        return players.first { $0.kind == saved } ?? players[0]
    }()
    private let webAPI = SpotifyWebAPI()

    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var connectItem: NSMenuItem!
    private var samples: [Float] = []

    private var playing = false
    private var anyPlayerRunning = false
    private var lastError: String?
    private var neighborsTask: Task<Void, Never>?
    /// Songs played this session (oldest first), so swiping right can preview the previous song without the Web API.
    private var history: [(id: String, card: TrackCardInfo)] = []
    private var currentEntry: (id: String, card: TrackCardInfo)?
    private var secondsSinceNeighbors = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        samples = [Float](repeating: 0, count: analyzer.fftSize)
        nowPlayingView.setArtwork(active.icon)
        touchBar.willPresent = { [weak self] in self?.launchPlayerIfNeeded() }

        for player in players {
            // Each app reports its own songs; only the active one drives the Touch Bar.
            player.onTrackChange = { [weak self, unowned player] track in
                guard let self, player === active else { return }
                showTrack(track)
            }
            player.onArtwork = { [weak self, unowned player] image in
                guard let self, player === active else { return }
                showArtwork(image)
            }
        }
        nowPlayingView.onPlayPause = { [weak self] in
            self?.active.togglePlayPause()
        }
        nowPlayingView.onSkip = { [weak self] direction in
            self?.active.skip(direction)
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
            MainActor.assumeIsolated { self?.watchPlayers() }
        }
        RunLoop.main.add(render, forMode: .common)
        RunLoop.main.add(watch, forMode: .common)
        watchPlayers()
        frontmostAppChanged()
        if CommandLine.arguments.contains("--show") { showNow() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        tap.stop()
        touchBar.minimize()
        touchBar.hideTray()
    }

    // MARK: - Player tracking

    /// Once opened, the bar stays up across app switches until the waveform is tapped.
    private func frontmostAppChanged() {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        players.first { $0.bundleID == front }?.refresh()
    }

    private func watchPlayers() {
        // One tap covers every music app, so the waveform follows whichever is making sound.
        let processes = players.flatMap { PlayerAudioTap.processes(bundleID: $0.bundleID) }.sorted()
        if processes != tap.tappedProcesses {
            do {
                try tap.start(processes: processes)
                lastError = nil
            } catch {
                lastError = "\(error)"
                NSLog("TouchBarWave: \(error)")
            }
        }

        // Switch to an app as soon as it starts playing while the shown one is silent.
        let audible = players.filter { PlayerAudioTap.isPlaying(PlayerAudioTap.processes(bundleID: $0.bundleID)) }
        if !audible.contains(where: { $0 === active }), let newcomer = audible.first {
            setActive(newcomer)
        }
        playing = !audible.isEmpty
        touchBar.trayButton.setPlaying(playing)
        if playing, active.track == nil { active.refresh() }
        if !touchBar.isPresented { touchBar.showTray() }

        // Quitting every music app closes the bar.
        let running = players.contains { $0.isRunning }
        if running != anyPlayerRunning {
            anyPlayerRunning = running
            if !running, touchBar.isPresented { touchBar.minimize() }
        }

        // The queue can change without the song changing (e.g. "Add to queue"), so re-check it now and then.
        secondsSinceNeighbors += 1
        if touchBar.isPresented, secondsSinceNeighbors >= 15 { refreshNeighbors() }
        refreshMenu()
    }

    private func setActive(_ player: MusicPlayer) {
        active = player
        UserDefaults.standard.set(player.kind.rawValue, forKey: "activePlayer")
        nowPlayingView.setArtwork(player.icon)
        player.refresh()
        player.republish()
    }

    private func showTrack(_ track: PlayerTrack) {
        nowPlayingView.setTrack(title: track.title, artist: track.artist)
        recordHistory(track)
        refreshNeighbors()
    }

    private func showArtwork(_ image: NSImage) {
        nowPlayingView.setArtwork(image)
        let palette = BarPalette.from(image)
        visualizer.palette = palette
        nowPlayingView.setAccentColor(palette.high)
        touchBar.trayButton.setArtwork(image)
        touchBar.trayButton.setGlowColor(palette.high)
        currentEntry?.card.artwork = image
    }

    /// Tapping the button with no music app open launches the last one used.
    private func launchPlayerIfNeeded() {
        guard !players.contains(where: { $0.isRunning }),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: active.bundleID)
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func recordHistory(_ track: PlayerTrack) {
        if history.last?.id == track.id {
            // Went back a song: it's current again, so it's no longer "previous".
            history.removeLast()
        } else if let currentEntry, currentEntry.id != track.id {
            history.append(currentEntry)
            if history.count > 50 { history.removeFirst() }
        }
        currentEntry = (track.id, TrackCardInfo(title: track.title, artist: track.artist, artwork: nil))
    }

    /// Previous song comes from our own history. The next song needs the Spotify Web API: neither app exposes
    /// its queue locally, and Apple Music has no equivalent without a paid developer account.
    private func refreshNeighbors() {
        secondsSinceNeighbors = 0
        neighborsTask?.cancel()
        let localPrevious = history.last?.card
        nowPlayingView.setNeighbors(previous: localPrevious, next: nil)
        guard active.kind == .spotify, webAPI.isConnected else { return }
        let currentURI = active.track?.id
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
        } else if !players.contains(where: { $0.isRunning }) {
            statusLine.title = "Spotify and Apple Music aren't running"
        } else {
            statusLine.title = playing ? "\(active.displayName) is playing ♪" : "\(active.displayName) is paused"
        }
        connectItem.title = webAPI.isConnected ? "Disconnect Spotify Song Previews" : "Connect Spotify for Song Previews…"
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func showNow() {
        active.refresh()
        touchBar.present()
    }
}
