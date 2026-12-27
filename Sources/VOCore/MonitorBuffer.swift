import AVFoundation

/// Petite réserve entre le micro et le casque, qui n'ont pas la même horloge. Mono.
public final class MonitorBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: 1 << 16)
    private var read = 0, count = 0, lastPush = 0
    private var playing = false

    public init() {}

    public func push(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        let interleaved = buffer.format.isInterleaved
        guard frames > 0, frames <= ring.count / 4 else { return }
        lock.lock()
        defer { lock.unlock() }
        if count + frames > ring.count { count = 0; playing = false }   // personne n'écoute
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels { sum += interleaved ? data[0][frame * channels + channel] : data[channel][frame] }
            ring[(read + count) % ring.count] = sum / Float(channels)
            count += 1
        }
        lastPush = frames
    }

    /// Complète par du silence s'il n'y a pas assez de son.
    public func pull(into output: UnsafeMutableBufferPointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        let reserve = output.count + lastPush
        if !playing { playing = lastPush > 0 && count >= reserve }
        guard playing else { output.update(repeating: 0); return }
        if count > 2 * reserve { drop(count - reserve) }
        let available = min(count, output.count)
        for i in 0..<available { output[i] = ring[(read + i) % ring.count] }
        for i in available..<output.count { output[i] = 0 }
        drop(available)
        if available < output.count { playing = false }
    }

    private func drop(_ frames: Int) {
        read = (read + frames) % ring.count
        count -= frames
    }
}
