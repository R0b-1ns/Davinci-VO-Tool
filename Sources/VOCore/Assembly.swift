import AVFoundation

/// Un bloc à poser.
public struct Clip: Codable, Equatable, Sendable {
    public let block: Int
    /// Portion du fichier assemblé, en images à la cadence du projet. Arrondie vers le haut : aucun mot coupé.
    public let sourceStart, sourceFrames: Int
    /// Durée en images de la timeline.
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
        let fps = try rate(info.fps), mediaFps = try rate(info.mediaFps)
        let takes = session.blocks.indices.compactMap(session.selectedTake)
        guard !takes.isEmpty else { throw AssemblyError.nothingRecorded }

        let overflows = session.overflows()
        var clips: [Clip] = [], laneEnds: [Int] = [Int.min], cursor = 0
        for take in takes {
            let start = fps.frame(at: take.videoStart), end = max(start + 1, fps.frame(at: take.videoEnd))
            var lane = 0
            if overflows.contains(take.block) {
                lane = laneEnds.indices.dropFirst().first { laneEnds[$0] <= start } ?? laneEnds.count
            }
            if lane == laneEnds.count { laneEnds.append(end) } else { laneEnds[lane] = end }
            let sourceFrames = ceilFrame(fps.seconds(at: end - start), mediaFps)
            clips.append(Clip(block: take.block, sourceStart: cursor, sourceFrames: sourceFrames, frames: end - start,
                              recordFrame: info.rangeStart + start, lane: lane))
            cursor += sourceFrames + ceilFrame(gap, mediaFps)
        }
        return Assembly(clips: clips, duration: mediaFps.seconds(at: cursor), takeIDs: takes.map(\.id))
    }

    /// Met les prises bout à bout. Chaque clip est calé à l'échantillon près sur son image de départ.
    public static func write(_ assembly: Assembly, session: Session, runsDir: URL, info: TimelineInfo, to url: URL) throws {
        let fps = try rate(info.fps), mediaFps = try rate(info.mediaFps)
        let takes = Dictionary(uniqueKeysWithValues: session.takes.map { ($0.id, $0) })
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try WAVWriter(url: temporary)
        for (clip, id) in zip(assembly.clips, assembly.takeIDs) {
            guard let take = takes[id] else { throw AssemblyError.nothingRecorded }
            try pad(writer, to: samples(clip.sourceStart, mediaFps))
            let frameOffset = fps.seconds(at: fps.frame(at: take.videoStart)) - take.videoStart
            try writer.append(read(runsDir.appendingPathComponent(take.file), from: take.fileStart + frameOffset, count: samples(clip.frames, fps)))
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

    private static func rate(_ text: String) throws -> FrameRate {
        guard let rate = FrameRate(resolve: text) else { throw AssemblyError.unknownFrameRate(text) }
        return rate
    }

    private static func ceilFrame(_ seconds: Double, _ rate: FrameRate) -> Int {
        Int((seconds * Double(rate.num) / Double(rate.den) - 1e-6).rounded(.up))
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
