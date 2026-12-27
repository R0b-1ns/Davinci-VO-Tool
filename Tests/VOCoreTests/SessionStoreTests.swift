import Foundation
import Testing
@testable import VOCore

func sampleInfo(project: String = "Projet", fps: String = "25.0", mediaFps: String? = nil, rangeStart: Int = 90240) -> TimelineInfo {
    TimelineInfo(projectName: project, timelineName: "T", timelineID: "tl", fps: fps, mediaFps: mediaFps ?? fps,
                 startFrame: 90000, endFrame: 91500, rangeStart: rangeStart, rangeEnd: 91500)
}

@Suite struct SessionStoreTests {
    let store = SessionStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func saved(project: String = "Projet", blocks: [String] = ["a"]) -> SavedSession {
        SavedSession(session: Session(blocks: blocks), export: ExportResult(info: sampleInfo(project: project), previewPath: "/x.mp4"))
    }

    @Test func roundTrip() throws {
        var s = saved(blocks: ["a", "b"])
        _ = s.session.beginRun(at: nil, file: "prise-001.wav")
        _ = s.session.advance(fileTime: 3, videoTime: 3)
        s.editID = "e1"; s.assembledTakes = s.session.takes.map(\.id)
        s.placed = Placed(timelineID: "tl", itemIDs: ["i1"], endFrame: 91500)
        let dir = try store.create(s, date: date)
        let (foundDir, found) = try #require(try store.latest())
        #expect(foundDir.standardizedFileURL == dir.standardizedFileURL)
        #expect(found.session.takes == s.session.takes)
        #expect(found.session.currentBlock == 1)
        #expect(found.export == s.export)
        #expect(found.editID == "e1" && found.assembledTakes == s.assembledTakes && found.placed == s.placed)
    }

    @Test func latestIsMostRecentAndSkipsDamaged() throws {
        _ = try store.create(saved(blocks: ["vieux"]), date: date)
        _ = try store.create(saved(project: "Autre", blocks: ["bon"]), date: date.addingTimeInterval(60))
        let broken = try store.create(saved(blocks: ["abîmé"]), date: date.addingTimeInterval(120))
        try Data("{".utf8).write(to: broken.appendingPathComponent("session.json"))
        #expect(try store.latest()?.1.session.blocks == ["bon"])
    }

    @Test func noSession() throws { #expect(try store.latest() == nil) }

    @Test(arguments: ["Pub / Été: v2", "..", ".caché", ""])
    func projectNameGivesOneFolder(name: String) throws {
        let dir = try store.create(saved(project: name), date: date).standardizedFileURL
        #expect(dir.deletingLastPathComponent().deletingLastPathComponent().path == store.root.standardizedFileURL.path)
        #expect(try store.latest() != nil)
    }

    @Test func sameSecondGivesTwoFolders() throws {
        #expect(try store.create(saved(), date: date) != store.create(saved(), date: date))
    }

    @Test func runFilesNeverCollide() throws {
        let dir = try store.create(saved(), date: date)
        #expect(store.newRunFile(in: dir).lastPathComponent == "prise-001.wav")
        try Data().write(to: dir.appendingPathComponent("prise-001.wav"))
        try Data().write(to: dir.appendingPathComponent("prise-002.wav"))
        #expect(store.newRunFile(in: dir).lastPathComponent == "prise-003.wav")
    }
}
