import AppKit

/// What the Touch Bar shows after tapping the Spotify button:
/// a swipeable track card (cover art, title, artist) and the visualizer filling the rest.
/// Tapping the card plays/pauses; tapping the waveform closes it.
final class NowPlayingView: NSView {
    let visualizer: VisualizerView
    var onClose: (() -> Void)?
    var onPlayPause: (() -> Void)?
    var onSkip: ((SkipDirection) -> Void)?

    private let carousel = TrackCarouselView()

    init(visualizer: VisualizerView) {
        self.visualizer = visualizer
        super.init(frame: NSRect(x: 0, y: 0, width: 1085, height: 30))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        carousel.onTap = { [weak self] in self?.onPlayPause?() }
        carousel.onSkip = { [weak self] direction in self?.onSkip?(direction) }
        visualizer.onTap = { [weak self] in self?.onClose?() }
        // Frames are set by hand in layout(); Touch Bar controls fight Auto Layout size constraints.
        for view in [carousel, visualizer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 1085, height: 30) }

    override func layout() {
        super.layout()
        let h = bounds.height
        // Card = 28pt art + 14pt gap + 170pt of text.
        carousel.frame = NSRect(x: 4, y: 0, width: 212, height: h)
        let vx = carousel.frame.maxX + 10
        visualizer.frame = NSRect(x: vx, y: 0, width: max(0, bounds.width - vx), height: h)
    }

    func setTrack(title: String, artist: String) {
        carousel.setCurrent(title: title, artist: artist)
    }

    func setArtwork(_ image: NSImage?) { carousel.setCurrentArtwork(image) }

    func setAccentColor(_ color: NSColor) { carousel.accentColor = color }

    func setNeighbors(previous: TrackCardInfo?, next: TrackCardInfo?) {
        carousel.setNeighbors(previous: previous, next: next)
    }
}

/// Rounded cover art.
final class ArtworkView: NSView {
    var image: NSImage? {
        didSet { layer?.contents = image }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.contents = image }

    /// Ink ripple from the center, clipped to the rounded cover, plus a small press-and-bounce.
    /// Stays inside the cover so nothing gets cut off by the 30pt-tall Touch Bar.
    func ripple(color: NSColor) {
        guard let layer else { return }
        let size = max(bounds.width, bounds.height) * 1.5  // big enough to reach the corners
        let ink = CAShapeLayer()
        ink.path = CGPath(ellipseIn: CGRect(x: -size / 2, y: -size / 2, width: size, height: size), transform: nil)
        ink.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ink.fillColor = (color.blended(withFraction: 0.3, of: .white) ?? color).withAlphaComponent(0.6).cgColor
        ink.opacity = 0
        layer.addSublayer(ink)

        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.05
        grow.toValue = 1
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 0]
        fade.keyTimes = [0, 0.2, 1]
        let inkGroup = CAAnimationGroup()
        inkGroup.animations = [grow, fade]
        inkGroup.duration = 0.55
        inkGroup.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ink.add(inkGroup, forKey: "ink")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ink.removeFromSuperlayer() }

        // A view's layer scales from its corner, so scale around the center explicitly.
        func scaled(_ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(bounds.midX, bounds.midY, 0)
            t = CATransform3DScale(t, s, s, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -bounds.midX, -bounds.midY, 0))
        }
        let press = CAKeyframeAnimation(keyPath: "transform")
        press.values = [scaled(1), scaled(0.86), scaled(1.03), scaled(1)]
        press.keyTimes = [0, 0.3, 0.7, 1]
        press.duration = 0.35
        press.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(press, forKey: "press")
    }
}

/// Static two-line title/artist label; names too long for the box end in "…".
final class TrackLabelView: NSView {
    var title = "Spotify" { didSet { needsDisplay = true } }
    var artist = "" { didSet { needsDisplay = true } }

    private static func attributes(size: CGFloat, weight: NSFont.Weight, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private let titleAttributes = attributes(size: 13, weight: .semibold, color: .white)
    private let artistAttributes = attributes(size: 10, weight: .regular, color: NSColor(white: 0.85, alpha: 1))

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()

        let titleHeight = (title as NSString).size(withAttributes: titleAttributes).height
        let artistHeight = (artist as NSString).size(withAttributes: artistAttributes).height
        let artistY: CGFloat = 1
        let titleY = artist.isEmpty ? (bounds.height - titleHeight) / 2 : artistY + artistHeight - 2

        (title as NSString).draw(
            in: NSRect(x: 0, y: titleY, width: bounds.width, height: titleHeight), withAttributes: titleAttributes)
        if !artist.isEmpty {
            (artist as NSString).draw(
                in: NSRect(x: 0, y: artistY, width: bounds.width, height: artistHeight), withAttributes: artistAttributes)
        }
    }
}
