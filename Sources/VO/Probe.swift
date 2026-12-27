// Absent de l'app installée : sinon, n'importe quel programme pourrait enregistrer avec l'autorisation micro de VO.
#if VO_PROBE
import AVFoundation

/// Diagnostic : `VO --probe <UID> <secondes> <fichier>` écoute un micro et écrit ce qui a été capté.
enum Probe {
    @MainActor static func runIfRequested() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--sync-probe"), args.count > i + 4 {
            runSync(uid: args[i + 1], video: args[i + 2], wav: args[i + 3], speakers: args[i + 4])
        }
        guard let i = args.firstIndex(of: "--probe"), args.count > i + 3, let seconds = Double(args[i + 2]) else { return }
        let recorder = Recorder()
        let lock = NSLock()
        var frames = 0, peak: Float = 0, rate = 0.0, dropped = false
        recorder.onBuffer = { buffer, _ in
            lock.withLock {
                frames += Int(buffer.frameLength)
                rate = buffer.format.sampleRate
                for n in 0..<Int(buffer.frameLength) { peak = max(peak, abs(buffer.floatChannelData![0][n])) }
            }
        }
        recorder.onDisconnect = { dropped = true }
        var report: String
        do {
            let begin = Date()
            try recorder.start(inputUID: args[i + 1])
            let opening = Date().timeIntervalSince(begin)
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
            recorder.stop()
            report = lock.withLock {
                String(format: "capte %.2f s sur %.2f, crete %.4f, %g Hz, ouverture %.2f s, coupure %@",
                       rate > 0 ? Double(frames) / rate : 0, seconds, peak, rate, opening, dropped ? "oui" : "non")
            }
        } catch { report = "erreur : \(error.localizedDescription)" }
        try? report.write(toFile: args[i + 3], atomically: true, encoding: .utf8)
        exit(0)
    }

    /// `VO --sync-probe <UID micro> <vidéo> <wav> <UID haut-parleurs>` : joue la vidéo et enregistre 58 s.
    @MainActor private static func runSync(uid: String, video: String, wav: String, speakers: String) {
        let recorder = Recorder()
        let take = TakeController(recorder: recorder)
        var done = false
        Task { @MainActor in
            do {
                try recorder.start(inputUID: uid)
                take.player.audioOutputDeviceUniqueID = speakers
                take.load(URL(fileURLWithPath: video))
                try await take.startRun(file: URL(fileURLWithPath: wav), videoTime: 0)
                try await Task.sleep(for: .seconds(58))
                let expected = take.videoTime, actual = take.player.currentTime().seconds, file = take.fileTime
                try await take.stopRun()
                try "video attendue \(expected), lue \(actual), fichier \(file)".write(toFile: wav + ".txt", atomically: true, encoding: .utf8)
            } catch { try? "erreur : \(error)".write(toFile: wav + ".txt", atomically: true, encoding: .utf8) }
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        exit(0)
    }
}
#endif
