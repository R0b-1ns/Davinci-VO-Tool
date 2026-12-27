import AVFoundation
import Testing
@testable import VOCore

/// Un micro qui rend une rampe : la valeur de chaque échantillon dit à quel instant il a été capté.
@Suite struct RunWriterTests {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false)!

    func buffer(from host: Double, seconds: Double) -> AVAudioPCMBuffer {
        let count = Int((seconds * 48000).rounded())
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        b.frameLength = AVAudioFrameCount(count)
        for i in 0..<count { b.floatChannelData![0][i] = Float((host + Double(i) / 48000) / 100) }
        return b
    }

    func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: b)
        return (0..<Int(b.frameLength)).map { b.floatChannelData![0][$0] }
    }

    @Test func firstSampleIsTheStartInstant() throws {
        let url = try temporaryFile()
        let run = try RunWriter(url: url, format: format, startHost: 10)
        run.append(buffer(from: 9.8, seconds: 0.1), host: 9.8)      // entièrement avant : jeté
        run.append(buffer(from: 9.95, seconds: 0.1), host: 9.95)    // à cheval : coupé
        try run.close()
        let read = try samples(url)
        #expect(read.count == 2400)
        #expect(abs(read[0] - 0.1) < 1e-5)
    }

    @Test func lateMicIsPaddedWithSilence() throws {
        let url = try temporaryFile()
        let run = try RunWriter(url: url, format: format, startHost: 10)
        run.append(buffer(from: 10.05, seconds: 0.1), host: 10.05)
        try run.close()
        let read = try samples(url)
        #expect(read.count == 7200)
        #expect(read[2399] == 0)
        #expect(read[2400] > 0.1)
    }

    @Test func gapsKeepTheVoiceInPlace() throws {
        let url = try temporaryFile()
        let run = try RunWriter(url: url, format: format, startHost: 10)
        run.append(buffer(from: 10, seconds: 0.1), host: 10)
        run.append(buffer(from: 10.3, seconds: 0.1), host: 10.3)
        try run.close()
        let read = try samples(url)
        #expect(read.count == 19200)
        #expect(read[10000] == 0)
        #expect(abs(read[14400] - 0.103) < 1e-5)
    }

    @Test func fileTimeFollowsTheClockBetweenBuffers() throws {
        let run = try RunWriter(url: temporaryFile(), format: format, startHost: 10)
        #expect(run.fileTime(at: 9.9) == 0)
        run.append(buffer(from: 10, seconds: 0.1), host: 10)
        #expect(abs(run.fileTime(at: 10.13) - 0.13) < 1e-6)
        #expect(abs(run.fileTime(at: 10.02) - 0.02) < 1e-6)
    }
}
