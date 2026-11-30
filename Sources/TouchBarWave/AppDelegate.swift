import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let ring = SampleRing(capacity: 8192)
    private lazy var tap = SpotifyAudioTap(ring: ring)
    private let analyzer = SpectrumAnalyzer(bandCount: 72)
    private let visualizer = VisualizerView(frame: NSRect(x: 0, y: 0, width: 1000, height: 30))
    private lazy var nowPlayingView = NowPlayingView(visualizer: visualizer)
    private lazy var touchBar = TouchBarController(nowPlaying: nowPlayingView)
    private let nowPlaying = SpotifyNowPlaying()

    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var samples: [Float] = []

    private var playing = false
    private var spotifyFrontmost = false
    private var spotifyRunning = false
    private var lastError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        samples = [Float](repeating: 0, count: analyzer.fftSize)
        nowPlayingView.setArtwork(TouchBarController.spotifyIcon)
        _ = touchBar

        nowPlaying.onTrackChange = { [weak self] track in
            guard let self else { return }
            nowPlayingView.setTrack(title: track.title, artist: track.artist)
        }
        nowPlaying.onArtwork = { [weak self] image in
            guard let self else { return }
            nowPlayingView.setArtwork(image)
            visualizer.palette = BarPalette.from(image)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.frontmostAppChanged() }

        buildMenu()

        let render = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.renderFrame() }
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.watchSpotify() }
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
        if !touchBar.isPresented { touchBar.showTray() }
        spotifyRunningChanged(!NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyNowPlaying.bundleID).isEmpty)
        refreshMenu()
    }

    private func renderFrame() {
        guard touchBar.isPresented else { return }
        if playing {
            ring.copyLatest(into: &samples)
            analyzer.process(samples, sampleRate: tap.sampleRate)
        } else {
            analyzer.decay()
        }
        visualizer.update(bands: analyzer.bands)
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
    }

    @objc private func showNow() {
        nowPlaying.refresh()
        touchBar.present()
    }
}
