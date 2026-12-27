import AVFoundation

/// Convertit le son du micro en mono 48 kHz, au fil de l'eau.
public final class AudioConverter48 {
    private let mono: AVAudioFormat
    private let converter: AVAudioConverter?   // nil si le micro est déjà à 48 kHz

    public init(from format: AVAudioFormat) throws {
        guard format.commonFormat == .pcmFormatFloat32,
              let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
              let output = AVAudioFormat(standardFormatWithSampleRate: Double(WAVWriter.sampleRate), channels: 1)
        else { throw CocoaError(.featureUnsupported) }
        self.mono = mono
        if format.sampleRate == output.sampleRate {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: mono, to: output) else { throw CocoaError(.featureUnsupported) }
            self.converter = converter
        }
    }

    public func convert(_ buffer: AVAudioPCMBuffer) throws -> [Float] { try convert(mono: Self.downmix(buffer)) }

    public func finish() throws -> [Float] { try run(nil) }

    static func downmix(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let data = buffer.floatChannelData else { return [] }
        let channels = Int(buffer.format.channelCount), stride = buffer.stride
        return (0..<Int(buffer.frameLength)).map { frame in
            var sum: Float = 0
            for channel in 0..<channels { sum += data[channel][frame * stride] }
            return sum / Float(channels)
        }
    }

    func convert(mono samples: [Float]) throws -> [Float] {
        guard converter != nil else { return samples }
        guard !samples.isEmpty else { return [] }
        let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return try run(buffer)
    }

    /// `nil` vide ce qui reste dans le convertisseur.
    private func run(_ input: AVAudioPCMBuffer?) throws -> [Float] {
        guard let converter else { return [] }
        var result: [Float] = []
        var pending = input
        while true {
            let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 8192)!
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if let next = pending { pending = nil; state.pointee = .haveData; return next }
                state.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            }
            if let error { throw error }
            result += UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            if status != .haveData { return result }
        }
    }
}
