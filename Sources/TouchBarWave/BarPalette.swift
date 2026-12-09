import AppKit

/// Colors taken from the album art. `ribbon` is spread left-to-right across the waveform;
/// `low` (the cover's dominant color) and `high` (its strongest other color) are used for the glow and accents.
struct BarPalette {
    var low: NSColor
    var high: NSColor
    var ribbon: [NSColor]

    init(low: NSColor, high: NSColor, ribbon: [NSColor]? = nil) {
        self.low = low
        self.high = high
        // With just two colors, keep the dominant one at both ends and the other in the middle.
        self.ribbon = ribbon ?? [low, high, low]
    }

    static let spotifyGreen = NSColor(srgbRed: 0.11, green: 0.73, blue: 0.33, alpha: 1)
    static let spotify = BarPalette(low: spotifyGreen, high: NSColor(srgbRed: 0.20, green: 0.85, blue: 0.95, alpha: 1))

    /// Picks up to six distinct colors from the cover art: bright ones boosted to pop on the black Touch Bar,
    /// dark/earthy ones (brown, maroon…) lifted just enough to show while keeping their character.
    static func from(_ image: NSImage) -> BarPalette {
        let side = 32
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return .spotify }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()

        // Bucket colorful pixels by hue and by tone: dark/earthy (brown, maroon, olive, navy) vs. bright.
        // Weighted by saturation, with darkness only mildly penalized so browns can compete with brighter colors.
        let hueBuckets = 12
        var weight = [CGFloat](repeating: 0, count: hueBuckets * 2)
        var hue = weight, sat = weight, bri = weight
        var vividWeight: CGFloat = 0
        for y in 0..<side {
            for x in 0..<side {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let s = c.saturationComponent, b = c.brightnessComponent
                let dark = b < 0.6
                // Bright colors count even when pale (light lavender); dark ones need real color, or they're just shadow.
                guard b > 0.15, s > (dark ? 0.25 : 0.12) else { continue }
                let w = s * (0.5 + 0.5 * b)
                if s > 0.25 { vividWeight += w }
                let i = min(hueBuckets - 1, Int(c.hueComponent * CGFloat(hueBuckets))) + (dark ? 0 : hueBuckets)
                weight[i] += w
                hue[i] += c.hueComponent * w
                sat[i] += s * w
                bri[i] += b * w
            }
        }

        func isDark(_ i: Int) -> Bool { i < hueBuckets }

        // A dark tone that's still strongly saturated is just the shadow side of a vivid color (shaded red, anti-aliased
        // edges), so fold it into the bright version of that hue. Only muted dark tones (brown, olive) stay separate.
        for h in 0..<hueBuckets where weight[h] > 0 && weight[h + hueBuckets] > 0 && sat[h] / weight[h] >= 0.75 {
            weight[h + hueBuckets] += weight[h]
            hue[h + hueBuckets] += hue[h]
            sat[h + hueBuckets] += sat[h]
            weight[h] = 0
            hue[h] = 0
            sat[h] = 0
            bri[h] = 0
        }

        func color(_ i: Int) -> NSColor {
            let h = hue[i] / weight[i], s = sat[i] / weight[i], b = bri[i] / weight[i]
            if isDark(i) {
                // Lift dark colors enough to read on the black bar, but keep them earthy (brown stays brown, not orange).
                return NSColor(hue: h, saturation: min(0.9, max(0.45, s)), brightness: min(0.85, max(0.55, b * 1.4)), alpha: 1)
            }
            return NSColor(hue: h, saturation: max(0.8, s), brightness: 1, alpha: 1)
        }

        // Covers without any properly colorful pixels (black-and-white, or grey with a faint tint): go silver.
        guard let primary = weight.indices.max(by: { weight[$0] < weight[$1] }), vividWeight > 8 else {
            return BarPalette(low: NSColor(srgbRed: 0.78, green: 0.78, blue: 0.78, alpha: 1), high: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        }

        func hueDistance(_ a: Int, _ b: Int) -> Int {
            let d = abs(a % hueBuckets - b % hueBuckets)
            return min(d, hueBuckets - d)
        }
        // Strongest buckets first. A new color must differ in hue from every picked one, except that a dark and a
        // bright version of the same hue (brown + orange) may both appear when the dark one is a real part of the cover.
        var picked: [Int] = []
        for i in weight.indices.sorted(by: { weight[$0] > weight[$1] }) {
            guard picked.count < 6, weight[i] > weight[primary] * 0.1 else { break }
            let distinct = picked.allSatisfy { p in
                hueDistance(p, i) >= 2 || (isDark(p) != isDark(i) && weight[i] > weight[primary] * 0.3)
            }
            if distinct { picked.append(i) }
        }

        let low = color(primary)
        guard picked.count > 1 else {
            // Single-color covers: a second shade instead of mixing in white. Bright colors get a neighbouring hue
            // (red → red-orange); dark/earthy ones a lighter version of themselves (shifting brown's hue makes olive).
            let neighbour = isDark(primary)
                ? NSColor(hue: low.hueComponent, saturation: max(0.35, low.saturationComponent - 0.1),
                          brightness: min(1, low.brightnessComponent + 0.2), alpha: 1)
                : NSColor(hue: (low.hueComponent + 0.05).truncatingRemainder(dividingBy: 1),
                          saturation: max(0.7, low.saturationComponent - 0.1), brightness: 1, alpha: 1)
            return BarPalette(low: low, high: neighbour)
        }
        let high = color(picked[1])
        guard picked.count > 2 else { return BarPalette(low: low, high: high) }
        return BarPalette(low: low, high: high, ribbon: smoothOrder(picked.map(color)))
    }

    /// Orders colors around the hue wheel, starting just after the biggest hue gap,
    /// so neighbours on the ribbon blend into each other instead of jumping across the wheel.
    private static func smoothOrder(_ colors: [NSColor]) -> [NSColor] {
        let sorted = colors.sorted { $0.hueComponent < $1.hueComponent }
        var widestGap: CGFloat = -1
        var start = 0
        for i in sorted.indices {
            let next = sorted[(i + 1) % sorted.count].hueComponent + (i == sorted.count - 1 ? 1 : 0)
            let gap = next - sorted[i].hueComponent
            if gap > widestGap {
                widestGap = gap
                start = (i + 1) % sorted.count
            }
        }
        return Array(sorted[start...] + sorted[..<start])
    }
}
