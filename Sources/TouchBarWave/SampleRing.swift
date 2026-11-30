import CoreAudio
import Foundation

/// Mono ring buffer filled from the Core Audio IO thread and read by the UI timer.
final class SampleRing {
    private var buffer: [Float]
    private var writeIndex = 0
    private let lock = NSLock()

    init(capacity: Int) {
        buffer = [Float](repeating: 0, count: capacity)
    }

    /// Mixes every channel of every buffer down to mono and appends it.
    func write(_ list: UnsafeMutableAudioBufferListPointer) {
        guard let first = list.first, first.mNumberChannels > 0, let firstData = first.mData else { return }
        let firstChannels = Int(first.mNumberChannels)
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / firstChannels
        guard frames > 0 else { return }

        lock.lock()
        defer { lock.unlock() }

        let totalChannels = list.reduce(0) { $0 + Int($1.mNumberChannels) }
        let scale = 1 / Float(totalChannels)
        let capacity = buffer.count
        let firstSamples = firstData.assumingMemoryBound(to: Float.self)

        for frame in 0..<frames {
            var sum: Float = 0
            for ch in 0..<firstChannels { sum += firstSamples[frame * firstChannels + ch] }
            for other in list.dropFirst() {
                guard let data = other.mData else { continue }
                let channels = Int(other.mNumberChannels)
                let samples = data.assumingMemoryBound(to: Float.self)
                for ch in 0..<channels { sum += samples[frame * channels + ch] }
            }
            buffer[writeIndex] = sum * scale
            writeIndex = (writeIndex + 1) % capacity
        }
    }

    /// Copies the most recent `out.count` samples, oldest first.
    func copyLatest(into out: inout [Float]) {
        lock.lock()
        defer { lock.unlock() }
        let capacity = buffer.count
        let count = min(out.count, capacity)
        var read = (writeIndex - count + capacity) % capacity
        for i in 0..<count {
            out[i] = buffer[read]
            read = (read + 1) % capacity
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        for i in buffer.indices { buffer[i] = 0 }
    }
}
