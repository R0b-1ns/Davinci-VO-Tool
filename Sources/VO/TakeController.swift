import AVFoundation
import VOCore

/// Fait démarrer la vidéo et l'enregistrement au même instant, puis donne l'heure dans chacun.
@MainActor
final class TakeController: ObservableObject {
    enum Failure: LocalizedError {
        case notListening, previewUnreadable
        var errorDescription: String? {
            switch self {
            case .notListening: "Le micro n'est pas prêt."
            case .previewUnreadable: "L'aperçu de la vidéo est illisible."
            }
        }
    }

    let player = AVPlayer()
    let recorder: Recorder
    private var run: (writer: RunWriter, startHost: Double, startVideo: Double)?

    var isRunning: Bool { run != nil }
    var writeFailure: Error? { run?.writer.failure }

    init(recorder: Recorder) {
        self.recorder = recorder
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause   // garde la dernière image
        // L'horloge machine sert de référence commune à la vidéo et au micro.
        player.sourceClock = CMClockGetHostTimeClock()
    }

    static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func load(_ url: URL) { player.replaceCurrentItem(with: AVPlayerItem(url: url)) }

    /// Secondes dans l'aperçu. Continue d'avancer après la dernière image.
    var videoTime: Double { videoTime(at: Self.now) }
    /// Secondes dans le WAV en cours.
    var fileTime: Double { fileTime(at: Self.now) }

    func videoTime(at host: Double) -> Double {
        guard let run else { return player.currentTime().seconds }
        return run.startVideo + max(0, host - run.startHost)
    }

    func fileTime(at host: Double) -> Double { run?.writer.fileTime(at: host) ?? 0 }

    func startRun(file: URL, videoTime: Double) async throws {
        guard let format = recorder.format else { throw Failure.notListening }
        let time = CMTime(seconds: videoTime, preferredTimescale: 90_000)
        for _ in 0..<100 where player.currentItem?.status == .unknown { try await Task.sleep(for: .milliseconds(50)) }
        guard player.currentItem?.status == .readyToPlay else { throw Failure.previewUnreadable }
        player.pause()
        await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        await player.preroll(atRate: 1)

        let start = Self.now + 0.2
        let writer = try RunWriter(url: file, format: format, startHost: start)
        run = (writer, start, videoTime)
        recorder.onBuffer = { writer.append($0, host: $1) }
        player.setRate(1, time: time, atHostTime: CMTime(seconds: start, preferredTimescale: 1_000_000_000))
    }

    /// Attend que tout le son jusqu'à maintenant soit écrit, puis ferme le fichier.
    func stopRun() async throws {
        guard let run else { return }
        let end = Self.now
        player.pause()
        for _ in 0..<50 where run.writer.writtenUntil < end && recorder.format != nil && run.writer.failure == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        recorder.onBuffer = nil
        self.run = nil
        if let failure = run.writer.failure { throw failure }
        try run.writer.close()
    }
}
