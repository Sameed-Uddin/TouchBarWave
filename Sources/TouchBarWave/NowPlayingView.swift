import AppKit

/// What the Touch Bar shows after tapping the Spotify button:
/// cover art, the song title with the artist under it, and the visualizer filling the rest.
/// Tapping the cover art or the waveform closes it.
final class NowPlayingView: NSView {
    let visualizer: VisualizerView
    var onClose: (() -> Void)?

    private let art = ArtworkView()
    private let trackLabel = TrackLabelView()

    init(visualizer: VisualizerView) {
        self.visualizer = visualizer
        super.init(frame: NSRect(x: 0, y: 0, width: 1085, height: 30))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        art.onTap = { [weak self] in self?.onClose?() }
        visualizer.onTap = { [weak self] in self?.onClose?() }
        // Frames are set by hand in layout(); Touch Bar controls fight Auto Layout size constraints.
        for view in [art, trackLabel, visualizer] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 1085, height: 30) }

    override func layout() {
        super.layout()
        let h = bounds.height
        art.frame = NSRect(x: 4, y: (h - 28) / 2, width: 28, height: 28)
        trackLabel.frame = NSRect(x: art.frame.maxX + 14, y: 0, width: 170, height: h)
        let vx = trackLabel.frame.maxX + 10
        visualizer.frame = NSRect(x: vx, y: 0, width: max(0, bounds.width - vx), height: h)
    }

    func setTrack(title: String, artist: String) {
        trackLabel.title = title
        trackLabel.artist = artist
    }

    func setArtwork(_ image: NSImage?) { art.image = image }
}

/// Rounded cover art that closes the bar when tapped.
final class ArtworkView: NSView {
    var image: NSImage? {
        didSet { layer?.contents = image }
    }
    var onTap: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.contents = image }

    override func touchesEnded(with event: NSEvent) { onTap?() }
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
