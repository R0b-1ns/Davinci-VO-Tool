import AVFoundation

/// Diagnostic : `VO --probe <UID> <secondes> <fichier>` écoute un micro et écrit ce qui a été capté.
enum Probe {
    static func runIfRequested() {
        let args = CommandLine.arguments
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
}
