import AppKit

/// Two colors the bars blend between: `low` for quiet bands, `high` for loud ones.
struct BarPalette {
    var low: NSColor
    var high: NSColor

    static let spotifyGreen = NSColor(srgbRed: 0.11, green: 0.73, blue: 0.33, alpha: 1)
    static let spotify = BarPalette(low: spotifyGreen, high: NSColor(srgbRed: 0.20, green: 0.85, blue: 0.95, alpha: 1))

    /// Picks the two most vivid hues from the cover art and brightens them so they pop on the black Touch Bar.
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

        // Bucket vivid pixels by hue, weighted by how saturated and bright they are.
        let bucketCount = 12
        var weight = [CGFloat](repeating: 0, count: bucketCount)
        var hue = [CGFloat](repeating: 0, count: bucketCount)
        var sat = [CGFloat](repeating: 0, count: bucketCount)
        var bri = [CGFloat](repeating: 0, count: bucketCount)
        for y in 0..<side {
            for x in 0..<side {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let s = c.saturationComponent, b = c.brightnessComponent
                guard s > 0.25, b > 0.25 else { continue }
                let w = s * b
                let i = min(bucketCount - 1, Int(c.hueComponent * CGFloat(bucketCount)))
                weight[i] += w
                hue[i] += c.hueComponent * w
                sat[i] += s * w
                bri[i] += b * w
            }
        }

        func color(_ i: Int) -> NSColor {
            NSColor(
                hue: hue[i] / weight[i],
                saturation: max(0.8, sat[i] / weight[i]),
                brightness: 1,
                alpha: 1
            )
        }

        guard let primary = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[primary] > 8 else {
            // Black-and-white cover: go silver.
            return BarPalette(low: NSColor(white: 0.78, alpha: 1), high: .white)
        }
        let secondary = weight.indices
            .filter { i in
                let d = abs(i - primary)
                return min(d, bucketCount - d) >= 2 && weight[i] > weight[primary] * 0.15
            }
            .max(by: { weight[$0] < weight[$1] })

        let low = color(primary)
        // Single-color covers: a neighbouring hue of the same color instead of mixing in white, so it stays vivid.
        let high = secondary.map(color) ?? NSColor(
            hue: (low.hueComponent + 0.05).truncatingRemainder(dividingBy: 1),
            saturation: max(0.7, low.saturationComponent - 0.1),
            brightness: 1,
            alpha: 1
        )
        return BarPalette(low: low, high: high)
    }
}
