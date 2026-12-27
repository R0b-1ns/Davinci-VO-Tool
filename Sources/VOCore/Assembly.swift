import AVFoundation

/// Un bloc à poser. Tout est compté en images de la timeline.
public struct Clip: Codable, Equatable, Sendable {
    public let block: Int
    /// Début dans le fichier assemblé.
    public let sourceStart: Int
    public let frames: Int
    /// Image absolue de la timeline.
    public let recordFrame: Int
    /// 0 : piste VO. 1 et plus : blocs qui débordent.
    public let lane: Int
}

public struct Assembly: Equatable, Sendable {
    public let clips: [Clip]
    public let duration: Double
    public let takeIDs: [UUID]
}

public enum AssemblyError: LocalizedError, Equatable {
    case nothingRecorded
    case unknownFrameRate(String)

    public var errorDescription: String? {
        switch self {
        case .nothingRecorded: "Aucun bloc n'est enregistré."
        case .unknownFrameRate(let text): "Cadence de timeline non prise en charge : \(text)."
        }
    }
}

public enum Assembler {
    private static let gap = 0.5

    public static func plan(_ session: Session, info: TimelineInfo) throws -> Assembly {
        guard let fps = FrameRate(resolve: info.fps) else { throw AssemblyError.unknownFrameRate(info.fps) }
        let takes = session.blocks.indices.compactMap(session.selectedTake)
        guard !takes.isEmpty else { throw AssemblyError.nothingRecorded }

        let overflows = session.overflows()
        let gapFrames = Int((gap * Double(fps.num) / Double(fps.den)).rounded(.up))
        var clips: [Clip] = [], laneEnds: [Int] = [Int.min], cursor = 0
        for take in takes {
            let start = fps.frame(at: take.videoStart), end = max(start + 1, fps.frame(at: take.videoEnd))
            var lane = 0
            if overflows.contains(take.block) {
                lane = laneEnds.indices.dropFirst().first { laneEnds[$0] <= start } ?? laneEnds.count
            }
            if lane == laneEnds.count { laneEnds.append(end) } else { laneEnds[lane] = end }
            clips.append(Clip(block: take.block, sourceStart: cursor, frames: end - start,
                              recordFrame: info.rangeStart + start, lane: lane))
            cursor += end - start + gapFrames
        }
        return Assembly(clips: clips, duration: fps.seconds(at: cursor), takeIDs: takes.map(\.id))
    }

    /// Met les prises bout à bout. Chaque clip est calé à l'échantillon près sur son image de départ.
    public static func write(_ assembly: Assembly, session: Session, runsDir: URL, fps: FrameRate, to url: URL) throws {
        let takes = Dictionary(uniqueKeysWithValues: session.takes.map { ($0.id, $0) })
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try WAVWriter(url: temporary)
        for (clip, id) in zip(assembly.clips, assembly.takeIDs) {
            guard let take = takes[id] else { throw AssemblyError.nothingRecorded }
            try pad(writer, to: samples(clip.sourceStart, fps))
            let frameOffset = fps.seconds(at: fps.frame(at: take.videoStart)) - take.videoStart
            let count = samples(clip.sourceStart + clip.frames, fps) - samples(clip.sourceStart, fps)
            try writer.append(read(runsDir.appendingPathComponent(take.file), from: take.fileStart + frameOffset, count: count))
        }
        try pad(writer, to: Int((assembly.duration * Double(WAVWriter.sampleRate)).rounded()))
        try writer.close()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }

    /// Écart d'une image au plus.
    public static func durationMatches(_ a: URL, _ b: URL, fps: FrameRate) throws -> Bool {
        try abs(duration(a) - duration(b)) <= fps.seconds(at: 1) + 1e-6
    }

    public static func billedMinutes(_ seconds: Double) -> Int { max(1, Int((seconds / 60).rounded(.up))) }

    private static func duration(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        return Double(file.length) / file.fileFormat.sampleRate
    }

    private static func samples(_ frame: Int, _ fps: FrameRate) -> Int {
        Int((fps.seconds(at: frame) * Double(WAVWriter.sampleRate)).rounded())
    }

    private static func pad(_ writer: WAVWriter, to count: Int) throws {
        if count > writer.sampleCount { try writer.append([Float](repeating: 0, count: count - writer.sampleCount)) }
    }

    /// Hors du fichier, c'est du silence.
    private static func read(_ url: URL, from seconds: Double, count: Int) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let start = Int((seconds * Double(WAVWriter.sampleRate)).rounded())
        let first = max(0, start), last = min(Int(file.length), start + count)
        var result = [Float](repeating: 0, count: count)
        guard last > first else { return result }
        file.framePosition = AVAudioFramePosition(first)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(last - first))!
        try file.read(into: buffer, frameCount: AVAudioFrameCount(last - first))
        for i in 0..<Int(buffer.frameLength) { result[first - start + i] = buffer.floatChannelData![0][i] }
        return result
    }
}
