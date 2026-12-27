import Foundation
import Testing
@testable import VOCore

@Suite struct ResolveBridgeTests {
    let infoJSON = """
    {"projectName":"P","timelineName":"T","timelineID":"id","fps":"25.0","mediaFps":"25.0","startFrame":90000,"endFrame":91500,"rangeStart":90240,"rangeEnd":90480}
    """

    /// Un script shell à la place de Python : il ignore ses arguments et répond `lines`.
    func bridge(_ lines: [String], exit code: Int = 0) throws -> ResolveBridge {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("fake.sh")
        let body = lines.map { "echo '\($0)'" }.joined(separator: "\n")
        try "cat > '\(dir.path)/stdin.json'\n\(body)\nexit \(code)\n".write(to: script, atomically: true, encoding: .utf8)
        return ResolveBridge(python: URL(fileURLWithPath: "/bin/sh"), script: script)
    }

    @Test func progressThenResult() async throws {
        let sut = try bridge([#"{"progress": 10}"#, #"{"progress": 100}"#,
                              #"{"ok": {"info": \#(infoJSON), "previewPath": "/tmp/é a.mp4"}}"#])
        let seen = Locked<[Int]>([])
        let result = try await sut.export(to: URL(fileURLWithPath: "/tmp")) { n in seen.update { $0.append(n) } }
        #expect(seen.value == [10, 100])
        #expect(result.previewPath == "/tmp/é a.mp4")
        #expect(result.info.rangeStart == 90240)
    }

    @Test func placeSendsTheKeysPythonReads() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("fake.sh")
        try """
        cat > '\(dir.path)/stdin.json'
        echo '{"ok": {"timelineID": "tl", "itemIDs": ["a"], "endFrame": 91550}}'
        """.write(to: script, atomically: true, encoding: .utf8)
        let clip = Clip(block: 0, sourceStart: 5, sourceFrames: 84, frames: 100, recordFrame: 90000, lane: 1)
        let placed = try await ResolveBridge(python: URL(fileURLWithPath: "/bin/sh"), script: script).place(
            PlaceRequest(file: "/x/vo.wav", clips: [clip], expected: sampleInfo(),
                         previous: Placed(timelineID: "tl", itemIDs: ["z"], endFrame: 91500), force: true))
        #expect(placed == Placed(timelineID: "tl", itemIDs: ["a"], endFrame: 91550))

        let sent = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("stdin.json"))) as? NSDictionary)
        #expect(sent["file"] as? String == "/x/vo.wav")
        #expect(sent["force"] as? Bool == true)
        #expect(sent["clips"] as? NSArray == [["block": 0, "sourceStart": 5, "sourceFrames": 84, "frames": 100, "recordFrame": 90000, "lane": 1]])
        #expect(sent["previous"] as? NSDictionary == ["timelineID": "tl", "itemIDs": ["z"], "endFrame": 91500])
        #expect((sent["expected"] as? NSDictionary)?["timelineID"] as? String == "tl")
    }

    @Test func cancellingAsksTheScriptToCleanUp() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let script = dir.appendingPathComponent("fake.sh")
        try """
        trap 'echo propre > "\(dir.path)/fin"; echo "{\\"error\\": \\"cancelled\\"}"; exit 0' TERM
        echo '{"progress": 1}'
        while true; do sleep 0.05; done
        """.write(to: script, atomically: true, encoding: .utf8)
        let sut = ResolveBridge(python: URL(fileURLWithPath: "/bin/sh"), script: script)
        let started = Locked(false)
        let task = Task { try await sut.export(to: dir) { _ in started.update { $0 = true } } }
        while !started.value { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: dir.path + "/fin") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(FileManager.default.fileExists(atPath: dir.path + "/fin"))
    }

    @Test func errorLineBecomesBridgeError() async throws {
        let sut = try bridge([#"{"error": "no_timeline", "detail": "rien"}"#])
        await #expect(throws: BridgeError(code: "no_timeline", detail: "rien")) { try await sut.info() }
    }

    @Test func garbageOutputBecomesBridgeError() async throws {
        let sut = try bridge(["pas du JSON"], exit: 1)
        let error = await #expect(throws: BridgeError.self) { try await sut.info() }
        #expect(error?.code == "unexpected")
    }

    @Test func missingPythonBecomesBridgeError() async throws {
        let sut = ResolveBridge(python: URL(fileURLWithPath: "/nope/python"), script: URL(fileURLWithPath: "/nope"))
        let error = await #expect(throws: BridgeError.self) { try await sut.info() }
        #expect(error?.code == "resolve_unavailable")
    }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func update(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
