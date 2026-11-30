import AppKit
import CoreImage.CIFilterBuiltins
import TouchBarPrivate

/// Owns the full-width "now playing" Touch Bar and the glowing Spotify button in the control strip that opens it.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    static let nowPlayingID = NSTouchBarItem.Identifier("dev.touchbarwave.nowplaying")
    static let trayID = NSTouchBarItem.Identifier("dev.touchbarwave.tray")

    let nowPlaying: NowPlayingView
    private let touchBar = NSTouchBar()
    private(set) var isPresented = false

    init(nowPlaying: NowPlayingView) {
        self.nowPlaying = nowPlaying
        super.init()
        touchBar.delegate = self
        touchBar.defaultItemIdentifiers = [Self.nowPlayingID]
        nowPlaying.onClose = { [weak self] in self?.minimize() }

        let tray = NSCustomTouchBarItem(identifier: Self.trayID)
        tray.view = GlowingIconButton(icon: Self.yellowIcon, target: self, action: #selector(present))
        TBAddSystemTrayItem(tray)
        TBSetControlStripPresence(Self.trayID, true)
        TBShowsCloseBoxWhenFrontMost(false)
    }

    func hideTray() {
        TBSetControlStripPresence(Self.trayID, false)
    }

    /// Puts the glowing button (back) in the control strip; macOS drops it when the bar is minimized.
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

    /// The Spotify icon with its green hue-shifted to yellow (the black parts stay black).
    static let yellowIcon: NSImage = {
        guard let tiff = spotifyIcon.tiffRepresentation, let input = CIImage(data: tiff) else { return spotifyIcon }
        let filter = CIFilter.hueAdjust()
        filter.inputImage = input
        filter.angle = -1.45
        guard let output = filter.outputImage,
              let cgImage = CIContext().createCGImage(output, from: output.extent)
        else { return spotifyIcon }
        return NSImage(cgImage: cgImage, size: spotifyIcon.size)
    }()
}

/// Control strip button: the (yellow) Spotify icon with a slowly pulsing yellow glow.
final class GlowingIconButton: NSButton {
    private let iconLayer = CALayer()

    init(icon: NSImage, target: AnyObject, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: 44, height: 30))
        title = ""
        isBordered = false
        self.target = target
        self.action = action
        wantsLayer = true
        widthAnchor.constraint(equalToConstant: 44).isActive = true

        iconLayer.contents = icon
        iconLayer.contentsGravity = .resizeAspect
        iconLayer.contentsScale = 2
        iconLayer.shadowColor = NSColor.systemYellow.cgColor
        iconLayer.shadowOffset = .zero
        iconLayer.shadowRadius = 6
        iconLayer.shadowOpacity = 0.3
        layer?.addSublayer(iconLayer)

        let glow = CABasicAnimation(keyPath: "shadowOpacity")
        glow.fromValue = 0.25
        glow.toValue = 1
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.94
        breathe.toValue = 1.04
        let pulse = CAAnimationGroup()
        pulse.animations = [glow, breathe]
        pulse.duration = 1.1
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.isRemovedOnCompletion = false
        iconLayer.add(pulse, forKey: "pulse")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let side: CGFloat = 22
        iconLayer.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }
}
