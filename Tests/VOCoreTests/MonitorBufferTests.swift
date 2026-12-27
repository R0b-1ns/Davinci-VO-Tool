import AVFoundation
import Testing
@testable import VOCore

struct MonitorBufferTests {
    private func chunk(_ values: [Float], channels: Int = 1, interleaved: Bool = true) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: AVAudioChannelCount(channels), interleaved: interleaved)!
        let frames = values.count / channels
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for (i, value) in values.enumerated() {
            if interleaved { buffer.floatChannelData![0][i] = value } else { buffer.floatChannelData![i % channels][i / channels] = value }
        }
        return buffer
    }

    private func pull(_ monitor: MonitorBuffer, _ count: Int) -> [Float] {
        var out = [Float](repeating: 9, count: count)
        out.withUnsafeMutableBufferPointer { monitor.pull(into: $0) }
        return out
    }

    @Test func waitsForAReserveThenPlaysInOrder() {
        let monitor = MonitorBuffer()
        #expect(pull(monitor, 4) == [0, 0, 0, 0])
        monitor.push(chunk([1, 2, 3, 4]))
        #expect(pull(monitor, 4) == [0, 0, 0, 0])   // un seul paquet : pas encore de réserve
        monitor.push(chunk([5, 6, 7, 8]))
        #expect(pull(monitor, 4) == [1, 2, 3, 4])
        monitor.push(chunk([9, 10, 11, 12]))
        #expect(pull(monitor, 4) == [5, 6, 7, 8])
    }

    @Test func anEmptyReserveGivesSilenceNotOldSound() {
        let monitor = MonitorBuffer()
        monitor.push(chunk([1, 2]))
        monitor.push(chunk([3, 4]))
        #expect(pull(monitor, 2) == [1, 2])
        #expect(pull(monitor, 4) == [3, 4, 0, 0])
        #expect(pull(monitor, 2) == [0, 0])
    }

    /// Deux horloges différentes : le retard ne doit pas s'accumuler.
    @Test func delayStaysBounded() {
        let monitor = MonitorBuffer()
        for n in 0..<1000 {
            monitor.push(chunk([Float](repeating: Float(n), count: 512)))
            _ = pull(monitor, 500)
        }
        #expect(pull(monitor, 1)[0] >= 994)
    }

    @Test(arguments: [true, false]) func stereoIsMixedToMono(interleaved: Bool) {
        let monitor = MonitorBuffer()
        monitor.push(chunk([1, 0, 0.5, 0.5], channels: 2, interleaved: interleaved))
        monitor.push(chunk([0, 0, 0, 0], channels: 2, interleaved: interleaved))
        #expect(pull(monitor, 2) == [0.5, 0.5])
    }
}
