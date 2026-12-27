import Foundation
import Testing
@testable import VOCore

@Suite struct ResolveBridgeTests {
    let infoJSON = """
    {"projectName":"P","timelineName":"T","timelineID":"id","fps":"25.0","startFrame":90000,"endFrame":91500,"rangeStart":90240,"rangeEnd":90480}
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
