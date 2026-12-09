import AppKit

struct TrackCardInfo {
    var title: String
    var artist: String
    var artwork: NSImage?
}

enum SkipDirection {
    case next, previous
}

/// Cover art + title + artist as one card. Drag it left to peek at the next song, right for the previous one;
/// let go past the threshold to skip, or before it to snap back. A plain tap ripples the cover and calls `onTap`.
final class TrackCarouselView: NSView {
    var onTap: (() -> Void)?
    var onSkip: ((SkipDirection) -> Void)?
    /// Ripple color; follows the album art.
    var accentColor: NSColor = .white

    private(set) var current = TrackCardInfo(title: "Nothing playing", artist: "", artwork: nil)
    private var next: TrackCardInfo?
    private var previous: TrackCardInfo?

    private let currentCard = TrackCardView()
    private let peekCard = TrackCardView()
    private let gap: CGFloat = 16
    private var offset: CGFloat = 0 {
        didSet { needsLayout = true }
    }
    private var peekDirection: SkipDirection?
    private var touchStartX: CGFloat?
    private var moved = false
    private var animation: Timer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        clipsToBounds = true
        addSubview(peekCard)
        addSubview(currentCard)
        peekCard.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func setCurrent(title: String, artist: String) {
        current.title = title
        current.artist = artist
        currentCard.show(current)
    }

    func setCurrentArtwork(_ image: NSImage?) {
        current.artwork = image
        currentCard.show(current)
    }

    func setNeighbors(previous: TrackCardInfo?, next: TrackCardInfo?) {
        self.previous = previous
        self.next = next
        peekDirection = nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        currentCard.frame = bounds.offsetBy(dx: offset, dy: 0)
        let direction: SkipDirection? = offset < 0 ? .next : offset > 0 ? .previous : nil
        peekCard.isHidden = direction == nil
        guard let direction else { return }
        if direction != peekDirection {
            peekDirection = direction
            peekCard.show(info(for: direction))
        }
        let shift = (bounds.width + gap) * (direction == .next ? 1 : -1)
        peekCard.frame = bounds.offsetBy(dx: shift + offset, dy: 0)
    }

    /// Real track info when known (play history, or the Spotify Web API), otherwise a "Next/Previous song" placeholder.
    private func info(for direction: SkipDirection) -> TrackCardInfo {
        switch direction {
        case .next:
            next ?? TrackCardInfo(title: "Next song", artist: "", artwork: Self.placeholder("forward.end.fill"))
        case .previous:
            previous ?? TrackCardInfo(title: "Previous song", artist: "", artwork: Self.placeholder("backward.end.fill"))
        }
    }

    // MARK: - Touches

    override func touchesBegan(with event: NSEvent) {
        guard let touch = event.touches(matching: .began, in: self).first else { return }
        animation?.invalidate()
        touchStartX = touch.location(in: self).x - offset
        moved = false
    }

    override func touchesMoved(with event: NSEvent) {
        guard let start = touchStartX, let touch = event.touches(matching: .moved, in: self).first else { return }
        let dx = touch.location(in: self).x - start
        if abs(dx) > 6 { moved = true }
        guard moved else { return }
        let limit = bounds.width + gap
        offset = max(-limit, min(limit, dx))
    }

    override func touchesEnded(with event: NSEvent) {
        guard touchStartX != nil else { return }
        touchStartX = nil
        guard moved else {
            offset = 0
            currentCard.ripple(color: accentColor)
            onTap?()
            return
        }
        let threshold = bounds.width * 0.35
        if offset < -threshold {
            commit(.next)
        } else if offset > threshold {
            commit(.previous)
        } else {
            animate(to: 0)
        }
    }

    override func touchesCancelled(with event: NSEvent) {
        touchStartX = nil
        animate(to: 0)
    }

    private func commit(_ direction: SkipDirection) {
        let target = (bounds.width + gap) * (direction == .next ? -1 : 1)
        animate(to: target) { [weak self] in
            guard let self else { return }
            // The peeked card becomes the current one right away; the player's own update follows a moment later.
            let old = current
            current = info(for: direction)
            switch direction {
            case .next: (previous, next) = (old, nil)
            case .previous: (previous, next) = (nil, old)
            }
            currentCard.show(current)
            peekDirection = nil
            offset = 0
            onSkip?(direction)
        }
    }

    private func animate(to target: CGFloat, duration: CFTimeInterval = 0.2, completion: (() -> Void)? = nil) {
        animation?.invalidate()
        let start = offset
        let began = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            let t = min(1, (CACurrentMediaTime() - began) / duration)
            let eased = 1 - pow(1 - t, 3)
            offset = start + (target - start) * CGFloat(eased)
            if t >= 1 {
                timer.invalidate()
                completion?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = timer
    }

    private static func placeholder(_ symbol: String) -> NSImage {
        NSImage(size: NSSize(width: 56, height: 56), flipped: false) { rect in
            NSColor(white: 0.18, alpha: 1).setFill()
            rect.fill()
            let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                let size = image.size
                image.draw(in: NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }
            return true
        }
    }
}

/// One card: rounded cover art with the title and artist next to it.
final class TrackCardView: NSView {
    private let art = ArtworkView()
    private let label = TrackLabelView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        addSubview(art)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func ripple(color: NSColor) { art.ripple(color: color) }

    func show(_ info: TrackCardInfo) {
        art.image = info.artwork
        label.title = info.title
        label.artist = info.artist
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        art.frame = NSRect(x: 0, y: (h - 28) / 2, width: 28, height: 28)
        let labelX = art.frame.maxX + 14
        label.frame = NSRect(x: labelX, y: 0, width: max(0, bounds.width - labelX), height: h)
    }
}
