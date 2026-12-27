import Foundation

/// WAV mono 48 kHz 24 bits. L'en-tête est tenu à jour : le fichier reste lisible si l'app s'arrête net.
public final class WAVWriter {
    public static let sampleRate = 48_000
    private static let bytesPerSample = 3

    public private(set) var sampleCount = 0
    private let handle: FileHandle
    private var samplesInHeader = 0

    /// Refuse un fichier existant : une prise n'est jamais écrasée.
    public init(url: URL) throws {
        try Self.header(samples: 0).write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
    }

    public func append(_ samples: [Float]) throws {
        var data = Data(capacity: samples.count * Self.bytesPerSample)
        for sample in samples {
            let value = Int32((max(-1, min(1, sample)) * 8_388_607).rounded())
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(truncatingIfNeeded: value >> 8))
            data.append(UInt8(truncatingIfNeeded: value >> 16))
        }
        try handle.write(contentsOf: data)
        sampleCount += samples.count
        if sampleCount - samplesInHeader >= Self.sampleRate { try updateHeader() }
    }

    public func close() throws {
        try updateHeader()
        try handle.close()
    }

    /// Après un arrêt brutal, l'en-tête a jusqu'à une seconde de retard sur le son écrit.
    public static func repair(_ url: URL) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let current = try handle.read(upToCount: 44) ?? Data()
        let samples = (Int(try handle.seekToEnd()) - 44) / bytesPerSample
        let expected = header(samples: max(0, samples))
        // Seulement nos fichiers : même en-tête, tailles mises à part.
        guard current.count == 44, current[8..<40] == expected[8..<40], current != expected else { return }
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: expected)
    }

    private func updateHeader() throws {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(samples: sampleCount))
        try handle.seekToEnd()
        samplesInHeader = sampleCount
    }

    private static func header(samples: Int) -> Data {
        let size = UInt32(samples * bytesPerSample)
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8); add(36 + size); data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(UInt32(sampleRate)); add(UInt32(sampleRate * bytesPerSample))
        add(UInt16(bytesPerSample)); add(UInt16(24))
        data.append(contentsOf: "data".utf8); add(size)
        return data
    }
}
