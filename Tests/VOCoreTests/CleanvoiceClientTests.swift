import Foundation
import Testing
@testable import VOCore

final class StubProtocol: URLProtocol {
    struct Call { let method, url: String; let headers: [String: String]; let body: Data }
    nonisolated(unsafe) static var calls: [Call] = []
    nonisolated(unsafe) static var replies: [(Int, String)] = []
    /// Contenu rendu par cdn.example.com, à la place du texte.
    nonisolated(unsafe) static var download: Data?

    static func session(_ replies: [(Int, String)]) -> URLSession {
        calls = []; self.replies = replies; download = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&chunk, maxLength: chunk.count), n > 0 { body.append(chunk, count: n) }
        }
        Self.calls.append(Call(method: request.httpMethod!, url: request.url!.absoluteString,
                               headers: request.allHTTPHeaderFields ?? [:], body: body))
        let (code, text) = Self.replies.isEmpty ? (500, "plus de réponse") : Self.replies.removeFirst()
        if code == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: request.url!.host == "cdn.example.com" ? Self.download ?? Data(text.utf8) : Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct CleanvoiceClientTests {
    let signed = #"{"signedUrl":"https://storage.example.com/x/vo.wav?signature=abc"}"#
    let done = #"{"task_id":"e1","status":"SUCCESS","result":{"download_url":"https://cdn.example.com/c.wav?s=1"}}"#

    func client(_ replies: [(Int, String)]) -> CleanvoiceClient {
        CleanvoiceClient(apiKey: "SECRET", session: StubProtocol.session(replies))
    }
    func wait(_ c: CleanvoiceClient) async throws -> URL {
        try await c.waitForResult(editID: "e1", firstDelay: .zero, interval: .zero)
    }

    @Test func submitSendsExactConfig() async throws {
        let wav = try temporaryFile(); try Data("SON".utf8).write(to: wav)
        let id = try await client([(200, signed), (200, ""), (200, #"{"id":"e1"}"#)]).submit(wav)
        #expect(id == "e1")
        let calls = StubProtocol.calls
        #expect(calls.map(\.method) == ["POST", "PUT", "POST"])
        #expect(calls.map(\.url) == ["https://api.cleanvoice.ai/v2/upload?filename=vo.wav",
                                     "https://storage.example.com/x/vo.wav?signature=abc",
                                     "https://api.cleanvoice.ai/v2/edits"])
        #expect(calls[1].body == Data("SON".utf8))
        let json = try JSONSerialization.jsonObject(with: calls[2].body) as? NSDictionary
        #expect(json == ["input": ["files": ["https://storage.example.com/x/vo.wav"],
                                   "config": ["remove_noise": true, "fillers": true, "mouth_sounds": true,
                                              "normalize": true, "muted": true, "export_format": "wav"]]])
    }

    @Test func keyIsSentOnlyToCleanvoiceAPI() async throws {
        let wav = try temporaryFile(); try Data("SON".utf8).write(to: wav)
        let c = client([(200, signed), (200, ""), (200, #"{"id":"e1"}"#), (200, done), (200, "PROPRE")])
        _ = try await c.submit(wav)
        let url = try await wait(c)
        let target = try temporaryFile("propre.wav")
        try await c.download(url, to: target)
        #expect(try Data(contentsOf: target) == Data("PROPRE".utf8))
        #expect(StubProtocol.calls.count == 5)
        for call in StubProtocol.calls {
            let hasKey = call.headers.contains { $0.value.contains("SECRET") }
            #expect(hasKey == call.url.hasPrefix("https://api.cleanvoice.ai/"), "\(call.url)")
        }
    }

    @Test func pollsUntilSuccess() async throws {
        let url = try await wait(client([(200, #"{"task_id":"e1","status":"PENDING"}"#),
                                         (200, #"{"task_id":"e1","status":"EDITING"}"#), (200, done)]))
        #expect(url.absoluteString == "https://cdn.example.com/c.wav?s=1")
        #expect(StubProtocol.calls.last?.url == "https://api.cleanvoice.ai/v2/edits/e1")
    }

    @Test func failureStatusThrows() async {
        await #expect(throws: CleanvoiceError.failed) { try await wait(client([(200, #"{"status":"FAILURE"}"#)])) }
    }

    @Test func unauthorizedIsInvalidKey() async throws {
        let wav = try temporaryFile(); try Data("SON".utf8).write(to: wav)
        await #expect(throws: CleanvoiceError.invalidKey) { try await client([(401, "")]).submit(wav) }
    }

    @Test func otherErrorsKeepTheServerMessage() async throws {
        let wav = try temporaryFile(); try Data("SON".utf8).write(to: wav)
        await #expect(throws: CleanvoiceError.http(402, "no credits")) { try await client([(402, "no credits")]).submit(wav) }
        await #expect(throws: CleanvoiceError.rateLimited) { try await client([(429, "")]).submit(wav) }
        await #expect(throws: CleanvoiceError.offline) { try await client([(0, "")]).submit(wav) }
    }

    @Test func transientPollErrorsAreRetried() async throws {
        _ = try await wait(client([(503, ""), (0, ""), (200, done)]))
        await #expect(throws: CleanvoiceError.http(503, "")) {
            try await wait(client(Array(repeating: (503, ""), count: 5) + [(200, done)]))
        }
    }

    @Test func emptyDownloadIsRefused() async throws {
        let target = try temporaryFile("propre.wav")
        await #expect(throws: (any Error).self) {
            try await client([(403, "expiré")]).download(URL(string: "https://cdn.example.com/c.wav")!, to: target)
        }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func keyIsCheckedBeforeBeingSaved() {
        #expect(CleanvoiceClient.cleanKey("  abc-DEF_123\n") == "abc-DEF_123")
        for bad in ["", " \n", "••••••••", "abc\ndef", "abc def", "clé", "abc\u{200B}def"] {
            #expect(CleanvoiceClient.cleanKey(bad) == nil, "\(bad.debugDescription)")
        }
    }

    /// Clé absente ou illisible : Cleanvoice répond 403, pas 401.
    @Test func missingKeyIsReportedAsAKeyProblem() async throws {
        let c = client([(403, #"{"detail":"Not authenticated"}"#)])
        await #expect(throws: CleanvoiceError.invalidKey) { try await c.waitForResult(editID: "x", firstDelay: .zero) }
        let other = client([(403, "expired")])
        await #expect(throws: CleanvoiceError.http(403, "expired")) { try await other.waitForResult(editID: "x", firstDelay: .zero) }
    }
}
