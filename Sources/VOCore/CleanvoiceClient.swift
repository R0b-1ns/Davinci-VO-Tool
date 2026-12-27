import Foundation

public enum CleanvoiceError: LocalizedError, Equatable {
    case invalidKey, rateLimited, failed, offline
    case http(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidKey: "Cleanvoice refuse la clé. Clique sur « Changer de clé », puis recolle-la."
        case .rateLimited: "Trop de demandes à Cleanvoice. Attends une minute, puis réessaie."
        case .failed: "Cleanvoice n'a pas réussi à traiter le son."
        case .offline: "Cleanvoice est injoignable. Vérifie ta connexion."
        case .http(let code, let message): "Cleanvoice a répondu une erreur \(code). \(message.prefix(300))"
        }
    }
}

public final class CleanvoiceClient: Sendable {
    private static let base = URL(string: "https://api.cleanvoice.ai/v2/")!
    private static let maxPollFailures = 5

    private let apiKey: String
    private let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    /// La clé telle qu'elle sera envoyée, ou nil si ce n'en est pas une : « •••• » copié, plusieurs lignes…
    /// Un en-tête HTTP qui en contient disparaît sans erreur.
    public static func cleanKey(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else { return nil }
        return key
    }

    private struct Upload: Decodable { let signedUrl: String }
    private struct Edit: Decodable { let id: String }
    private struct Status: Decodable {
        struct Result: Decodable { let download_url: String? }
        let status: String
        let result: Result?
    }
    private struct Request: Encodable {
        struct Input: Encodable { let files: [String]; let config = Config() }
        struct Config: Encodable {
            let remove_noise = true, fillers = true, mouth_sounds = true, normalize = true
            /// Rend muet au lieu de couper : la durée ne change pas.
            let muted = true
            let export_format = "wav"
        }
        let input: Input
    }

    /// Envoie le WAV et lance le traitement. C'est l'appel facturé.
    public func submit(_ wav: URL) async throws -> String {
        let upload: Upload = try await api("POST", "upload?filename=vo.wav")
        guard var target = URLComponents(string: upload.signedUrl), let signedURL = target.url else {
            throw CleanvoiceError.http(200, "Adresse d'envoi illisible.")
        }
        var put = URLRequest(url: signedURL)
        put.httpMethod = "PUT"
        put.setValue("audio/wav", forHTTPHeaderField: "Content-Type")
        _ = try await send { try await self.session.upload(for: put, fromFile: wav) }

        target.query = nil
        let body = try JSONEncoder().encode(Request(input: .init(files: [target.string ?? ""])))
        let edit: Edit = try await api("POST", "edits", body: body)
        return edit.id
    }

    public func waitForResult(
        editID: String, firstDelay: Duration = .seconds(30), interval: Duration = .seconds(10)
    ) async throws -> URL {
        try await Task.sleep(for: firstDelay)
        var failures = 0
        while true {
            do {
                let status: Status = try await api("GET", "edits/\(editID)")
                failures = 0
                if status.status == "FAILURE" { throw CleanvoiceError.failed }
                if status.status == "SUCCESS" {
                    guard let text = status.result?.download_url, let url = URL(string: text) else { throw CleanvoiceError.failed }
                    return url
                }
            } catch let error as CleanvoiceError {
                switch error {
                case .failed, .invalidKey: throw error
                case .http(let code, _) where (400..<500).contains(code): throw error
                default:
                    failures += 1
                    if failures >= Self.maxPollFailures { throw error }
                }
            }
            try await Task.sleep(for: interval)
        }
    }

    public func download(_ url: URL, to file: URL) async throws {
        let data = try await send { try await self.session.data(from: url) }
        try data.write(to: file, options: .atomic)
    }

    /// Seul endroit où la clé est jointe, et toujours vers api.cleanvoice.ai.
    private func api<Response: Decodable>(_ method: String, _ path: String, body: Data? = nil) async throws -> Response {
        var request = URLRequest(url: URL(string: path, relativeTo: Self.base)!.absoluteURL)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data = try await send { [request] in try await self.session.data(for: request) }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw CleanvoiceError.http(200, "Réponse inattendue : \(String(decoding: data, as: UTF8.self))")
        }
    }

    private func send(_ call: () async throws -> (Data, URLResponse)) async throws -> Data {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await call()
        } catch let error as URLError where error.code != .cancelled {
            throw CleanvoiceError.offline
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401: throw CleanvoiceError.invalidKey
        case 403 where String(decoding: data, as: UTF8.self).contains("Not authenticated"): throw CleanvoiceError.invalidKey
        case 429: throw CleanvoiceError.rateLimited
        default: throw CleanvoiceError.http(code, String(decoding: data, as: UTF8.self))
        }
    }
}
