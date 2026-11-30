import Accelerate
import Foundation

/// Turns raw samples into smoothed, auto-gained frequency bands.
final class SpectrumAnalyzer {
    let fftSize = 4096
    let bandCount: Int

    private(set) var bands: [Float]
    private(set) var level: Float = 0

    private let fft: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var peakDb: Float = -30

    init(bandCount: Int) {
        self.bandCount = bandCount
        bands = [Float](repeating: 0, count: bandCount)
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(fftSize))), radix: .radix2, ofType: DSPSplitComplex.self)!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: fftSize, isHalfWindow: false)
        windowed = [Float](repeating: 0, count: fftSize)
        real = [Float](repeating: 0, count: fftSize / 2)
        imag = [Float](repeating: 0, count: fftSize / 2)
        power = [Float](repeating: 0, count: fftSize / 2)
    }

    func process(_ samples: [Float], sampleRate: Double) {
        precondition(samples.count == fftSize)
        level = vDSP.rootMeanSquare(samples)
        updateBands(samples, sampleRate: sampleRate)
    }

    private func updateBands(_ samples: [Float], sampleRate: Double) {
        vDSP.multiply(samples, window, result: &windowed)
        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                fft.forward(input: split, output: &split)
                vDSP.squareMagnitudes(split, result: &power)
            }
        }

        // Log-spaced bands from 40 Hz to 16 kHz, like a classic spectrum analyzer.
        let binHz = sampleRate / Double(fftSize)
        let minHz = 50.0, maxHz = min(16_000.0, sampleRate / 2)
        var frameMaxDb: Float = -120
        var dbs = [Float](repeating: -120, count: bandCount)
        for b in 0..<bandCount {
            let lo = minHz * pow(maxHz / minHz, Double(b) / Double(bandCount))
            let hi = minHz * pow(maxHz / minHz, Double(b + 1) / Double(bandCount))
            let loBin = max(1, Int(lo / binHz))
            let hiBin = min(power.count - 1, max(loBin, Int(hi / binHz)))
            var sum: Float = 0
            for bin in loBin...hiBin { sum += power[bin] }
            let avg = sum / Float(hiBin - loBin + 1)
            // Tilt up the highs a bit so the right side of the bar isn't always flat.
            let tilt = Float(b) / Float(bandCount) * 20
            dbs[b] = 10 * log10(avg + 1e-12) + tilt
            frameMaxDb = max(frameMaxDb, dbs[b])
        }

        // Auto-gain: follow the loudest band, then show the top 50 dB below it.
        peakDb = frameMaxDb > peakDb ? frameMaxDb : peakDb - 0.15
        let range: Float = 50
        let silent = level < 0.0005
        for b in 0..<bandCount {
            let target = silent ? 0 : max(0, min(1, (dbs[b] - (peakDb - range)) / range))
            let shaped = target * target
            // Fast attack, slow release.
            bands[b] += (shaped - bands[b]) * (shaped > bands[b] ? 0.65 : 0.18)
        }
    }

    func decay() {
        for b in bands.indices { bands[b] *= 0.85 }
        level = 0
    }
}
