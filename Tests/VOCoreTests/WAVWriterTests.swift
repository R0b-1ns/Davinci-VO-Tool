import AVFoundation
import Testing
@testable import VOCore

func temporaryFile(_ name: String = "a.wav") throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(name)
}

@Suite struct WAVWriterTests {
    @Test func writesMono48k24Bit() throws {
        let url = try temporaryFile()
        let writer = try WAVWriter(url: url)
        try writer.append([0, 0.5, -0.5, 1, -1, 2])
        try writer.close()
        #expect(writer.sampleCount == 6)

        let file = try AVAudioFile(forReading: url)
        #expect(file.fileFormat.sampleRate == 48000)
        #expect(file.fileFormat.channelCount == 1)
        #expect(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int == 24)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16)!
        try file.read(into: buffer)
        let read = (0..<Int(buffer.frameLength)).map { buffer.floatChannelData![0][$0] }
        #expect(read.count == 6)
        for (a, b) in zip(read, [0, 0.5, -0.5, 1, -1, 1] as [Float]) { #expect(abs(a - b) < 1e-5) }
    }

    @Test func readableWithoutClose() throws {
        let url = try temporaryFile()
        let writer = try WAVWriter(url: url)
        for _ in 0..<25 { try writer.append([Float](repeating: 0.1, count: 4800)) }
        #expect(try AVAudioFile(forReading: url).length >= 96000)
        withExtendedLifetime(writer) {}
    }

    /// L'app a été tuée : l'en-tête a jusqu'à une seconde de retard sur le son écrit.
    @Test func repairRecoversTheLastSecond() throws {
        let url = try temporaryFile()
        let writer = try WAVWriter(url: url)
        for _ in 0..<19 { try writer.append([Float](repeating: 0.1, count: 4800)) }
        #expect(try AVAudioFile(forReading: url).length < 91200)
        try WAVWriter.repair(url)
        #expect(try AVAudioFile(forReading: url).length == 91200)
        withExtendedLifetime(writer) {}
    }

    @Test func repairLeavesOtherFilesAlone() throws {
        let url = try temporaryFile()
        try Data("pas un wav".utf8).write(to: url)
        try WAVWriter.repair(url)
        #expect(try Data(contentsOf: url) == Data("pas un wav".utf8))
    }

    @Test func refusesToOverwrite() throws {
        let url = try temporaryFile()
        try Data("prise".utf8).write(to: url)
        #expect(throws: (any Error).self) { try WAVWriter(url: url) }
        #expect(try Data(contentsOf: url) == Data("prise".utf8))
    }
}

@Suite struct AudioConverter48Tests {
    @Test(arguments: [(24000.0, 1), (44100.0, 2), (48000.0, 1)])
    func convertsToMono48k(rate: Double, channels: Int) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                   channels: AVAudioChannelCount(channels), interleaved: true)!
        let converter = try AudioConverter48(from: format)
        var output: [Float] = []
        var sent = 0
        while sent < Int(rate) {
            let count = min(480, Int(rate) - sent)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            let data = buffer.floatChannelData![0]
            for i in 0..<count * channels {
                data[i] = 0.5 * Float(sin(2 * .pi * 440 * Double(sent + i / channels) / rate))
            }
            output += try converter.convert(buffer)
            sent += count
        }
        output += try converter.finish()
        #expect(abs(output.count - 48000) <= 48)
        let peak = output.map(abs).max() ?? 0
        #expect(abs(peak - 0.5) < 0.03)
        // Même signal, pas de décalage : comparé au sinus attendu, hors bords.
        let error = (1000..<47000).map { abs(output[$0] - 0.5 * Float(sin(2 * .pi * 440 * Double($0) / 48000))) }.max()!
        #expect(error < 0.03)
    }
}
