import Foundation

public struct TimelineInfo: Codable, Equatable, Sendable {
    public let projectName, timelineName, timelineID, fps: String
    /// Cadence du projet : Resolve l'utilise pour compter les images d'un WAV.
    public let mediaFps: String
    /// Images absolues de la timeline.
    public let startFrame, endFrame: Int
    /// Plage exportée : In/Out, ou toute la timeline.
    public let rangeStart, rangeEnd: Int
}

public struct ExportResult: Codable, Equatable, Sendable {
    public let info: TimelineInfo
    public let previewPath: String

    public init(info: TimelineInfo, previewPath: String) {
        self.info = info
        self.previewPath = previewPath
    }
}

public struct PlaceRequest: Codable, Sendable {
    public let file: String
    public let clips: [Clip]
    public let expected: TimelineInfo
    public let previous: Placed?
    /// Accepte une durée ou une cadence changée, jamais une autre timeline.
    public let force: Bool

    public init(file: String, clips: [Clip], expected: TimelineInfo, previous: Placed?, force: Bool) {
        self.file = file
        self.clips = clips
        self.expected = expected
        self.previous = previous
        self.force = force
    }
}

public struct BridgeError: Error, Equatable {
    public let code: String
    public let detail: String

    public init(code: String, detail: String) {
        self.code = code
        self.detail = detail
    }
}

/// Lance `resolve_bridge.py` avec le Python fourni par Resolve.
public final class ResolveBridge: Sendable {
    public static let resolvePython = URL(fileURLWithPath:
        "/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Applications/ResolvePython")

    private let python: URL
    private let script: URL

    public init(python: URL = ResolveBridge.resolvePython, script: URL) {
        self.python = python
        self.script = script
    }

    public func info() async throws -> TimelineInfo {
        try await run("info", input: [String: String]())
    }

    public func export(to dir: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> ExportResult {
        try await run("export", input: ["targetDir": dir.path], progress: progress)
    }

    public func place(_ request: PlaceRequest) async throws -> Placed {
        try await run("place", input: request)
    }

    private struct Message<Result: Decodable>: Decodable {
        let progress: Int?
        let ok: Result?
        let error: String?
        let detail: String?
    }

    private func run<Input: Encodable, Result: Decodable>(
        _ command: String, input: Input, progress: (@Sendable (Int) -> Void)? = nil
    ) async throws -> Result {
        let process = Process()
        process.executableURL = python
        process.arguments = [script.path, command]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let payload = try JSONEncoder().encode(input)
        do {
            try process.run()
        } catch {
            throw BridgeError(code: "resolve_unavailable", detail: error.localizedDescription)
        }
        try? stdin.fileHandleForWriting.write(contentsOf: payload)
        try? stdin.fileHandleForWriting.close()

        // Annuler demande au script de s'arrêter ; il répond une fois les réglages de Resolve remis.
        return try await withTaskCancellationHandler {
            var last = ""
            for try await line in stdout.fileHandleForReading.bytes.lines {
                last = line
                guard let message = try? JSONDecoder().decode(Message<Result>.self, from: Data(line.utf8)) else { continue }
                if let value = message.progress { progress?(value) }
                if let code = message.error { throw BridgeError(code: code, detail: message.detail ?? "") }
                if let result = message.ok { return result }
            }
            throw BridgeError(code: "unexpected", detail: last)
        } onCancel: {
            process.terminate()
        }
    }
}
