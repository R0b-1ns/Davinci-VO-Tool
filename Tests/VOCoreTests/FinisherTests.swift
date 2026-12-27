import AVFoundation
import Testing
@testable import VOCore

/// Même suite que le client : les réponses simulées sont partagées, donc jamais en parallèle.
extension CleanvoiceClientTests {
    struct Setup {
        let dir: URL, store: SessionStore, finisher: Finisher
        var saved: SavedSession
        func stored() throws -> SavedSession { try #require(try store.latest()).1 }
    }

    /// Une prise de 2 s déjà enregistrée.
    func setup() throws -> Setup {
        let store = SessionStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var saved = SavedSession(session: Session(blocks: ["a"]), export: ExportResult(info: sampleInfo(), previewPath: "/x.mp4"))
        let dir = try store.create(saved, date: Date())
        let run = try WAVWriter(url: dir.appendingPathComponent("prise-001.wav"))
        try run.append([Float](repeating: 0.2, count: 96000)); try run.close()
        _ = saved.session.beginRun(at: nil, file: "prise-001.wav")
        _ = saved.session.advance(fileTime: 2, videoTime: 2)
        try store.save(saved, in: dir)
        return Setup(dir: dir, store: store, finisher: Finisher(dir: dir, firstDelay: .zero, interval: .zero), saved: saved)
    }

    func clean(_ s: Setup, _ replies: [(Int, String)], download: Data? = nil) async throws -> SavedSession {
        let c = client(replies)
        StubProtocol.download = download
        return try await s.finisher.clean(s.stored(), client: c) { try s.store.save($0, in: s.dir) }
    }
    var submitted: [(Int, String)] { [(200, signed), (200, ""), (200, #"{"id":"e1"}"#)] }
    func assembled(_ s: Setup) throws -> Data {
        let (saved, _) = try s.finisher.assemble(s.stored())
        return try Data(contentsOf: s.dir.appendingPathComponent(saved.assemblyFile!))
    }

    @Test func cleansOnceThenReusesTheFile() async throws {
        let s = try setup(), wav = try assembled(s)
        let saved = try await clean(s, submitted + [(200, done), (200, "")], download: wav)
        #expect(saved.cleanedFile != nil)
        #expect(try s.stored().cleanedFile == saved.cleanedFile)
        _ = try await clean(s, [])                  // rien n'est renvoyé
        #expect(StubProtocol.calls.isEmpty)
    }

    @Test func editIDIsSavedBeforeWaitingAndNeverPaidTwice() async throws {
        let s = try setup(), wav = try assembled(s)
        await #expect(throws: CleanvoiceError.invalidKey) { try await clean(s, submitted + [(401, "")]) }
        #expect(try s.stored().editID == "e1")
        let saved = try await clean(s, [(200, done), (200, "")], download: wav)
        #expect(StubProtocol.calls.map(\.method) == ["GET", "GET"])
        #expect(saved.cleanedFile != nil)
    }

    @Test func stoppingDuringTheUploadStillRecordsWhatWasPaid() async throws {
        let s = try setup()
        let task = Task { try await clean(s, submitted + [(200, done)]) }
        task.cancel()
        _ = await task.result
        #expect(try s.stored().editID == "e1")
    }

    @Test(arguments: [(200, #"{"status":"FAILURE"}"#), (404, "")])
    func deadEditIsForgotten(reply: (Int, String)) async throws {
        let s = try setup()
        await #expect(throws: CleanvoiceError.self) { try await clean(s, submitted + [reply]) }
        #expect(try s.stored().editID == nil)
    }

    @Test func newTakeNeedsANewCleaningInANewFile() async throws {
        var s = try setup()
        let first = try await clean(s, submitted + [(200, done), (200, "")], download: assembled(s))
        s.saved = first
        _ = s.saved.session.beginRun(at: 0, file: "prise-001.wav")
        _ = s.saved.session.advance(fileTime: 1.5, videoTime: 1.5)
        let (again, _) = try s.finisher.assemble(s.saved)
        #expect(again.editID == nil && again.cleanedFile == nil)
        #expect(again.assemblyFile != first.assemblyFile)
        #expect(FileManager.default.fileExists(atPath: s.dir.appendingPathComponent(first.cleanedFile!).path))
    }

    @Test func otherDurationIsRefused() async throws {
        let s = try setup(), other = try temporaryFile()
        let writer = try WAVWriter(url: other); try writer.append([Float](repeating: 0, count: 48000)); try writer.close()
        await #expect(throws: FinishError.durationChanged) {
            try await clean(s, submitted + [(200, done), (200, "")], download: Data(contentsOf: other))
        }
        #expect(try s.stored().cleanedFile == nil)
    }

    @Test func reexportKeepsAbsolutePositions() throws {
        let s = try setup()
        let new = ExportResult(info: sampleInfo(rangeStart: 90000), previewPath: "/y.mp4")   // In retiré, 240 images plus tôt
        let before = try Assembler.plan(s.saved.session, info: s.saved.export.info).clips
        let saved = s.finisher.reexported(s.saved, new)
        #expect(saved.export == new)
        #expect(try Assembler.plan(saved.session, info: new.info).clips == before)
    }

    @Test(arguments: [("50.0", "50.0"), ("25.0", "30.0")]) func reexportAtAnotherRateForgetsTheAssembly(fps: String, media: String) throws {
        let s = try setup()
        let (saved, _) = try s.finisher.assemble(s.saved)
        let new = ExportResult(info: sampleInfo(fps: fps, mediaFps: media), previewPath: "/y.mp4")
        #expect(s.finisher.reexported(saved, new).assembledTakes.isEmpty)
    }
}
