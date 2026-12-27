import Foundation

public enum FinishError: LocalizedError {
    case durationChanged

    public var errorDescription: String? {
        "Le fichier rendu par Cleanvoice n'a pas la même durée : la voix serait décalée. Il n'a pas été posé."
    }
}

/// De la session au fichier prêt à poser. Chaque étape finie est sauvée : réessayer ne repaie jamais.
public struct Finisher: Sendable {
    private let dir: URL
    private let firstDelay, interval: Duration

    public init(dir: URL, firstDelay: Duration = .seconds(30), interval: Duration = .seconds(10)) {
        self.dir = dir
        self.firstDelay = firstDelay
        self.interval = interval
    }

    /// Réutilise l'assemblage des mêmes prises, sinon en écrit un nouveau.
    /// Jamais dans l'ancien fichier : une VO déjà posée peut encore s'en servir.
    public func assemble(_ saved: SavedSession) throws -> (SavedSession, Assembly) {
        let plan = try Assembler.plan(saved.session, info: saved.export.info)
        if saved.assembledTakes == plan.takeIDs, let file = saved.assemblyFile, exists(file) { return (saved, plan) }

        var number = 1
        while exists(Self.name(number)) { number += 1 }
        try Assembler.write(plan, session: saved.session, runsDir: dir, info: saved.export.info, to: url(Self.name(number)))
        var saved = saved
        saved.assemblyFile = Self.name(number)
        saved.assembledTakes = plan.takeIDs
        saved.editID = nil
        saved.cleanedFile = nil
        return (saved, plan)
    }

    /// `save` est appelé après chaque étape à ne pas refaire.
    public func clean(
        _ original: SavedSession, client: CleanvoiceClient, save: @escaping @MainActor (SavedSession) throws -> Void
    ) async throws -> SavedSession {
        var (saved, _) = try assemble(original)
        try await save(saved)
        if let file = saved.cleanedFile, exists(file) { return saved }
        guard let assembly = saved.assemblyFile, let fps = FrameRate(resolve: saved.export.info.fps) else { return saved }

        let resuming = saved.editID != nil
        let editID: String
        if let known = saved.editID { editID = known } else {
            // Tâche à part : annuler n'interrompt pas l'envoi, sinon il serait facturé sans être noté.
            let start = saved, file = url(assembly)
            editID = try await Task {
                let id = try await client.submit(file)
                var sent = start
                sent.editID = id
                try await save(sent)
                return id
            }.value
            saved.editID = editID
        }

        let result: URL
        do {
            result = try await client.waitForResult(editID: editID, firstDelay: resuming ? .zero : firstDelay, interval: interval)
        } catch let error as CleanvoiceError where error.editIsLost {
            saved.editID = nil
            try await save(saved)
            throw error
        }
        let cleaned = assembly.replacingOccurrences(of: ".wav", with: "-nettoyee.wav")
        try await client.download(result, to: url(cleaned))
        guard try Assembler.durationMatches(url(assembly), url(cleaned), fps: fps) else { throw FinishError.durationChanged }
        saved.cleanedFile = cleaned
        try await save(saved)
        return saved
    }

    /// Nouvel aperçu du même montage : les prises gardent leur place depuis le début de la timeline.
    public func reexported(_ saved: SavedSession, _ export: ExportResult) -> SavedSession {
        var result = saved
        let old = saved.export.info, new = export.info
        if let fps = FrameRate(resolve: old.fps) {
            result.session.rebase(bySeconds: fps.seconds(at: old.rangeStart - old.startFrame)
                - (FrameRate(resolve: new.fps) ?? fps).seconds(at: new.rangeStart - new.startFrame))
        }
        result.export = export
        // L'assemblage est calé sur les images : une autre cadence demande de le refaire.
        if old.fps != new.fps || old.mediaFps != new.mediaFps { result.assembledTakes = [] }
        return result
    }

    private static func name(_ number: Int) -> String { String(format: "vo-%03d.wav", number) }
    private func url(_ name: String) -> URL { dir.appendingPathComponent(name) }
    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }
}

private extension CleanvoiceError {
    /// Attendre encore ne servirait à rien : il faudra un nouvel envoi.
    var editIsLost: Bool {
        switch self {
        case .failed, .http(404, _), .http(410, _): true
        default: false
        }
    }
}
