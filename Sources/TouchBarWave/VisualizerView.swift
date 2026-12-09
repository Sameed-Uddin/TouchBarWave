import AppKit

/// A single glowing "silk ribbon" waveform: the spectrum drawn as one smooth shape mirrored around the center line,
/// bass on the left, highs on the right, tapering to points at both ends, filled with the album-art gradient.
final class VisualizerView: NSView {
    /// Colors come from the current album cover.
    var palette = BarPalette.spotify {
        didSet { needsDisplay = true }
    }

    var onTap: (() -> Void)?

    private var levels: [CGFloat] = []
    private let pointCount = 56

    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func touchesEnded(with event: NSEvent) { onTap?() }

    func update(bands: [Float]) {
        levels = resample(bands)
        needsDisplay = true
    }

    /// Squeezes the bands onto the ribbon's control points, blurs neighbours together and tapers the ends.
    private func resample(_ bands: [Float]) -> [CGFloat] {
        guard bands.count > 1 else { return [] }
        var points = (0..<pointCount).map { i -> CGFloat in
            let position = Double(i) / Double(pointCount - 1) * Double(bands.count - 1)
            let lo = Int(position), hi = min(lo + 1, bands.count - 1)
            let t = Float(position - Double(lo))
            return CGFloat(bands[lo] * (1 - t) + bands[hi] * t)
        }
        for _ in 0..<2 {
            points = points.indices.map { i in
                let prev = points[max(0, i - 1)], next = points[min(points.count - 1, i + 1)]
                return prev * 0.25 + points[i] * 0.5 + next * 0.25
            }
        }
        return points.enumerated().map { i, value in
            let x = CGFloat(i) / CGFloat(pointCount - 1)
            return value * sin(x * .pi)  // 0 at both ends, full height in the middle
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard levels.count > 1 else { return }

        let mid = bounds.midY
        let amplitude = bounds.height / 2 - 2
        let stepX = bounds.width / CGFloat(levels.count - 1)
        // A hairline even in silence, so the bar never looks empty.
        let top = levels.enumerated().map { i, v in NSPoint(x: CGFloat(i) * stepX, y: mid + max(0.75, v * amplitude)) }
        let bottom = top.map { NSPoint(x: $0.x, y: 2 * mid - $0.y) }

        let ribbon = NSBezierPath()
        ribbon.move(to: top[0])
        addSmoothCurve(through: top, to: ribbon)
        ribbon.line(to: bottom.last!)
        addSmoothCurve(through: bottom.reversed(), to: ribbon)
        ribbon.close()

        // All the cover's colors spread across the ribbon, softening slightly at the tips.
        let colors = palette.ribbon
        let gradient = NSGradient(colors: [colors.first!.withAlphaComponent(0.85)] + colors + [colors.last!.withAlphaComponent(0.85)])
        // Edges: the same colors, a touch lighter so the outline stays crisp against the body.
        // (Converted to RGB first: grey colors have no hue and AppKit throws if asked for one.)
        let edgeGradient = NSGradient(colors: colors.map {
            let c = $0.usingColorSpace(.sRGB) ?? $0
            return NSColor(hue: c.hueComponent, saturation: max(0, c.saturationComponent - 0.12), brightness: 1, alpha: 1)
        })

        // 1. Soft glow behind the ribbon.
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = palette.high
        glow.shadowBlurRadius = 12
        glow.set()
        palette.low.setFill()
        ribbon.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 2. Gradient body.
        gradient?.draw(in: ribbon, angle: 0)

        // 3. Crisp edges following the same color gradient.
        let edge = NSBezierPath()
        edge.move(to: top[0])
        addSmoothCurve(through: top, to: edge)
        edge.move(to: bottom[0])
        addSmoothCurve(through: bottom, to: edge)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        context.addPath(edge.cgPath)
        context.setLineWidth(1)
        context.replacePathWithStrokedPath()
        context.clip()
        edgeGradient?.draw(in: bounds, angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Catmull-Rom spline through `points` (the path must already be at points[0]).
    private func addSmoothCurve<C: Collection>(through points: C, to path: NSBezierPath) where C.Element == NSPoint {
        let p = Array(points)
        for i in 0..<(p.count - 1) {
            let p0 = p[max(0, i - 1)], p1 = p[i], p2 = p[i + 1], p3 = p[min(p.count - 1, i + 2)]
            let c1 = NSPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = NSPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
    }
}
