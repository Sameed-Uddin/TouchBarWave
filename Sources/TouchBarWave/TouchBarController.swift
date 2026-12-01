import AppKit
import TouchBarPrivate

/// Owns the full-width "now playing" Touch Bar and the album-art button in the control strip that opens it.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let nowPlayingID = NSTouchBarItem.Identifier("dev.touchbarwave.nowplaying")
    static let trayID = NSTouchBarItem.Identifier("dev.touchbarwave.tray")

    let nowPlaying: NowPlayingView
    let trayButton = NowPlayingTrayButton()
    private let touchBar = NSTouchBar()
    private(set) var isPresented = false

    init(nowPlaying: NowPlayingView) {
        self.nowPlaying = nowPlaying
        super.init()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [Self.nowPlayingID]
        nowPlaying.onClose = { [weak self] in self?.minimize() }

        let tray = NSCustomTouchBarItem(identifier: Self.trayID)
        trayButton.target = self
        trayButton.action = #selector(present)
        tray.view = trayButton
        TBAddSystemTrayItem(tray)
        TBSetControlStripPresence(Self.trayID, true)
        TBShowsCloseBoxWhenFrontMost(false)
    }

    func hideTray() {
        TBSetControlStripPresence(Self.trayID, false)
    }

    /// Puts the button (back) in the control strip; macOS drops it when the bar is minimized.
    func showTray() {
        TBSetControlStripPresence(Self.trayID, true)
    }

    @objc func present() {
        // Tapping the button with Spotify closed opens it; track info arrives once it starts playing.
        if NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyNowPlaying.bundleID).isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyNowPlaying.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        TBPresentSystemModal(touchBar, Self.trayID)
        isPresented = true
    }

    func minimize() {
        TBMinimizeSystemModal(touchBar)
        isPresented = false
        showTray()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showTray() }
    }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == Self.nowPlayingID else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = nowPlaying
        return item
    }

    static let spotifyIcon: NSImage = {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyNowPlaying.bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "music.note", accessibilityDescription: "Spotify")!
    }()
}

/// Control strip button. While music plays it shows the current cover with a glow in the album's color
/// that breathes with the music's loudness; otherwise a plain white waveform icon.
final class NowPlayingTrayButton: NSButton {
    private let side: CGFloat = 24
    private let cornerRadius: CGFloat = 5

    private let glowLayer = CALayer()     // carries the shadow (can't clip)
    private let artLayer = CALayer()      // the cover, clipped to rounded corners
    private let borderLayer = CALayer()   // hairline so dark covers don't melt into the black bar
    private let iconLayer = CALayer()     // waveform icon when idle

    private var artwork: NSImage?
    private var isPlaying = false
    private var peak: Float = 0.001
    private var glow: CGFloat = 0
    private var lastAppliedGlow: CGFloat = -1

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 30))
        title = ""
        isBordered = false
        wantsLayer = true
        widthAnchor.constraint(equalToConstant: 44).isActive = true

        glowLayer.shadowOffset = .zero
        glowLayer.shadowOpacity = 0
        glowLayer.shadowColor = NSColor.white.cgColor

        artLayer.cornerRadius = cornerRadius
        artLayer.cornerCurve = .continuous
        artLayer.masksToBounds = true
        artLayer.contentsGravity = .resizeAspectFill
        artLayer.minificationFilter = .trilinear
        artLayer.contentsScale = 2
        artLayer.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor

        borderLayer.cornerRadius = cornerRadius
        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 0.5
        borderLayer.borderColor = NSColor(white: 1, alpha: 0.18).cgColor

        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = 2
        iconLayer.contents = Self.waveformIcon.layerContents(forContentsScale: 2)

        glowLayer.addSublayer(artLayer)
        glowLayer.addSublayer(borderLayer)
        layer?.addSublayer(glowLayer)
        layer?.addSublayer(iconLayer)
        applyState(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        glowLayer.frame = frame
        glowLayer.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        artLayer.frame = glowLayer.bounds
        borderLayer.frame = glowLayer.bounds
        iconLayer.frame = frame.insetBy(dx: 2, dy: 2)
        CATransaction.commit()
    }

    func setArtwork(_ image: NSImage?) {
        artwork = image
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.35
        artLayer.add(fade, forKey: "contents")
        artLayer.contents = image.flatMap { Self.thumbnail($0, points: side) }
        applyState(animated: true)
    }

    func setGlowColor(_ color: NSColor) {
        glowLayer.shadowColor = color.cgColor
    }

    func setPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        applyState(animated: true)
    }

    /// Feed the current RMS loudness (~60×/s). Normalized against a slowly falling peak, then smoothed.
    func setLevel(_ rms: Float) {
        peak = max(rms, peak * 0.997, 0.001)
        let target: CGFloat = isPlaying && artwork != nil ? CGFloat(min(1, rms / peak)) : 0
        glow += (target - glow) * (target > glow ? 0.45 : 0.1)
        guard abs(glow - lastAppliedGlow) > 0.01 else { return }
        lastAppliedGlow = glow
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shaped = pow(glow, 1.4)
        glowLayer.shadowOpacity = Float(0.15 + 0.85 * shaped)
        glowLayer.shadowRadius = 2.5 + 5 * shaped
        CATransaction.commit()
    }

    /// Cover while playing; waveform icon when paused or nothing is loaded.
    private func applyState(animated: Bool) {
        let showArt = isPlaying && artwork != nil
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.3 : 0)
        CATransaction.setDisableActions(!animated)
        glowLayer.opacity = showArt ? 1 : 0
        iconLayer.opacity = showArt ? 0 : 1
        if !showArt { glowLayer.shadowOpacity = 0 }
        CATransaction.commit()
        if !showArt { glow = 0; lastAppliedGlow = -1 }
    }

    /// Redraws the cover at exactly the Touch Bar's pixel size (@2x) with high-quality resampling, so it stays crisp.
    private static func thumbnail(_ image: NSImage, points: CGFloat) -> CGImage? {
        let pixels = Int(points * 2)
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(
                  data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        // Aspect-fill into the square.
        let scale = max(CGFloat(pixels) / CGFloat(source.width), CGFloat(pixels) / CGFloat(source.height))
        let w = CGFloat(source.width) * scale, h = CGFloat(source.height) * scale
        context.draw(source, in: CGRect(x: (CGFloat(pixels) - w) / 2, y: (CGFloat(pixels) - h) / 2, width: w, height: h))
        return context.makeImage()
    }

    private static let waveformIcon: NSImage = {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            .applying(.init(paletteColors: [.white]))
        let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Now playing")!
            .withSymbolConfiguration(config)!
        let size = NSSize(width: 20, height: 20)
        return NSImage(size: size, flipped: false) { rect in
            let s = symbol.size
            symbol.draw(in: NSRect(x: (rect.width - s.width) / 2, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            return true
        }
    }()
}
