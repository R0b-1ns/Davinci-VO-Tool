import AVFoundation
import Testing
@testable import VOCore

@Suite struct AssemblyTests {
    func session(marks: [Double], file: String = "1.wav") -> Session {
        var s = Session(blocks: marks.map { _ in "x" })
        _ = s.beginRun(at: nil, file: file)
        for t in marks { _ = s.advance(fileTime: t, videoTime: t) }
        return s
    }

    @Test func contiguousBlocksShareOneLane() throws {
        let plan = try Assembler.plan(session(marks: [3.337, 7.011, 9.7]), info: sampleInfo(fps: "23.976"))
        #expect(plan.clips.map(\.lane) == [0, 0, 0])
        for (a, b) in zip(plan.clips, plan.clips.dropFirst()) {
            #expect(a.recordFrame + a.frames == b.recordFrame)
            #expect(b.sourceStart - (a.sourceStart + a.frames) >= 12)   // 0,5 s
        }
    }

    @Test func overflowGoesToSecondLane() throws {
        var s = session(marks: [4, 9.5, 12])
        _ = s.beginRun(at: 1, file: "2.wav"); _ = s.advance(fileTime: 9, videoTime: 11)
        #expect(try Assembler.plan(s, info: sampleInfo()).clips.map(\.lane) == [0, 1, 0])
    }

    @Test func chainedOverflowsNeverOverlapInALane() throws {
        var s = session(marks: [4, 8, 12, 16])
        _ = s.beginRun(at: 1, file: "2.wav"); _ = s.advance(fileTime: 11, videoTime: 13)
        _ = s.beginRun(at: 2, file: "3.wav"); _ = s.advance(fileTime: 11, videoTime: 17)
        let clips = try Assembler.plan(s, info: sampleInfo()).clips
        #expect(clips.map(\.lane) == [0, 1, 2, 0])
    }

    @Test func recordFrameIncludesRangeStart() throws {
        let clips = try Assembler.plan(session(marks: [4, 6]), info: sampleInfo(rangeStart: 90240)).clips
        #expect(clips[1].recordFrame == 90340)
        #expect(clips[1].frames == 50)
    }

    @Test func blocksWithoutTakeAreSkipped() throws {
        var s = Session(blocks: ["a", "b", "c"])
        #expect(throws: AssemblyError.nothingRecorded) { try Assembler.plan(s, info: sampleInfo()) }
        _ = s.beginRun(at: 1, file: "1.wav"); s.interrupt(fileTime: 2, videoTime: 2)
        let plan = try Assembler.plan(s, info: sampleInfo())
        #expect(plan.clips.map(\.block) == [1])
        #expect(plan.takeIDs == s.takes.map(\.id))
    }

    @Test func unknownFrameRateIsRefused() {
        #expect(throws: AssemblyError.unknownFrameRate("abc")) { try Assembler.plan(session(marks: [2]), info: sampleInfo(fps: "abc")) }
    }

    /// Prise en rampe : la valeur donne l'instant d'origine, donc la position exacte.
    /// Resolve compte un WAV à la cadence du projet, qui n'est pas toujours celle de la timeline.
    @Test(arguments: [("25.0", "25.0"), ("29.97", "25.0"), ("23.976", "24.0"), ("25.0", "29.97")])
    func writtenAudioMatchesPlan(timeline: String, media: String) throws {
        let dir = try temporaryFile().deletingLastPathComponent()
        let run = try WAVWriter(url: dir.appendingPathComponent("1.wav"))
        try run.append((0..<48000 * 8).map { Float($0) / 48000 / 10 })
        try run.close()
        let s = session(marks: [2.51, 7.99]), info = sampleInfo(fps: timeline, mediaFps: media)
        let fps = FrameRate(resolve: timeline)!, mediaFps = FrameRate(resolve: media)!
        let plan = try Assembler.plan(s, info: info)
        let out = dir.appendingPathComponent("vo.wav")
        try Assembler.write(plan, session: s, runsDir: dir, info: info, to: out)

        let file = try AVAudioFile(forReading: out)
        #expect(abs(Double(file.length) / 48000 - plan.duration) < 0.001)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        for clip in plan.clips {
            let at = Int(((mediaFps.seconds(at: clip.sourceStart) + 0.4) * 48000).rounded())
            let expected = (fps.seconds(at: clip.recordFrame - 90240) + 0.4) / 10   // instant dans l'aperçu
            #expect(mediaFps.seconds(at: clip.sourceFrames) >= fps.seconds(at: clip.frames) - 1e-9)   // aucun mot coupé
            #expect(mediaFps.seconds(at: clip.sourceFrames - 1) < fps.seconds(at: clip.frames))
            #expect(abs(Double(buffer.floatChannelData![0][at]) - expected) < 1e-4)
        }
        let gap = Int(mediaFps.seconds(at: plan.clips[1].sourceStart - 3) * 48000)
        #expect(buffer.floatChannelData![0][gap] == 0)
    }

    @Test func writeReplacesAnEarlierAssembly() throws {
        let dir = try temporaryFile().deletingLastPathComponent()
        let run = try WAVWriter(url: dir.appendingPathComponent("1.wav")); try run.append([Float](repeating: 0.1, count: 96000)); try run.close()
        let s = session(marks: [2]), plan = try Assembler.plan(s, info: sampleInfo()), out = dir.appendingPathComponent("vo.wav")
        for _ in 0..<2 { try Assembler.write(plan, session: s, runsDir: dir, info: sampleInfo(), to: out) }
        #expect(try AVAudioFile(forReading: out).length > 0)
    }

    @Test func durationToleranceIsOneFrame() throws {
        let fps = FrameRate(resolve: "25")!
        func wav(_ samples: Int) throws -> URL {
            let url = try temporaryFile(); let w = try WAVWriter(url: url)
            try w.append([Float](repeating: 0, count: samples)); try w.close(); return url
        }
        let a = try wav(48000)
        #expect(try Assembler.durationMatches(a, wav(48000 - 1920), fps: fps))
        #expect(try !Assembler.durationMatches(a, wav(48000 + 3840), fps: fps))
    }

    @Test(arguments: [(10.0, 1), (60.0, 1), (61.0, 2)]) func billing(seconds: Double, minutes: Int) {
        #expect(Assembler.billedMinutes(seconds) == minutes)
    }
}
