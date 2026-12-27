import AVFoundation

/// Écrit un enregistrement dont l'échantillon 0 correspond exactement à `startHost` (horloge machine, en secondes).
public final class RunWriter: @unchecked Sendable {
    /// En dessous, c'est l'imprécision normale des horodatages, pas un trou.
    private static let gapTolerance = 0.02

    private let lock = NSLock()
    private let writer: WAVWriter
    private let converter: AudioConverter48
    private let rate: Double
    private let startHost: Double
    /// Dernier point connu : instant machine <-> seconde dans le fichier.
    private var anchorHost: Double
    private var anchorFile = 0.0
    private var storedFailure: Error?

    public init(url: URL, format: AVAudioFormat, startHost: Double) throws {
        writer = try WAVWriter(url: url)
        converter = try AudioConverter48(from: format)
        rate = format.sampleRate
        self.startHost = startHost
        anchorHost = startHost
    }

    /// Première erreur d'écriture, par exemple un disque plein.
    public var failure: Error? { lock.withLock { storedFailure } }

    /// Dernier instant dont le son est dans le fichier.
    public var writtenUntil: Double { lock.withLock { anchorHost } }

    /// `host` : instant où le premier échantillon a été capté.
    public func append(_ buffer: AVAudioPCMBuffer, host: Double) {
        lock.withLock {
            guard storedFailure == nil else { return }
            var samples = AudioConverter48.downmix(buffer)
            let end = host + Double(samples.count) / rate
            guard end > startHost else { return }
            if host < startHost {
                samples.removeFirst(min(samples.count, Int(((startHost - host) * rate).rounded())))
            } else {
                let isFirst = anchorFile == 0
                let gap = host - anchorHost
                if gap > (isFirst ? 0 : Self.gapTolerance) {
                    samples.insert(contentsOf: repeatElement(0, count: Int((gap * rate).rounded())), at: 0)
                }
            }
            do {
                try writer.append(converter.convert(mono: samples))
                anchorFile += Double(samples.count) / rate
                anchorHost = end
            } catch { storedFailure = error }
        }
    }

    public func fileTime(at host: Double) -> Double {
        lock.withLock { max(0, anchorFile + host - anchorHost) }
    }

    public func close() throws {
        try lock.withLock {
            let tail = Result { try writer.append(converter.finish()) }
            try writer.close()   // même disque plein : l'en-tête doit couvrir tout le son écrit
            try tail.get()
        }
    }
}
