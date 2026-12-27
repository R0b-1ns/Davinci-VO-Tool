import Foundation

/// Un passage dit pour un bloc : où il est dans le WAV, et où il tombe dans l'aperçu.
public struct Take: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let block: Int
    public let file: String
    public let fileStart, duration: Double
    public fileprivate(set) var videoStart: Double
    /// Faux si la prise a été interrompue avant la fin du bloc.
    public let complete: Bool

    public var videoEnd: Double { videoStart + duration }
}

public struct RunPlan: Equatable, Sendable {
    public let block: Int
    public let blockStart, playFrom: Double
    /// Vrai pour refaire un seul bloc déjà complet : Espace arrête.
    public let single: Bool
}

public enum RunStep { case continueRun, stopRun, ignored }

/// Règles des blocs et des prises. Aucune prise n'est jamais retirée.
public struct Session: Codable, Sendable {
    public static let runUp = 2.0
    /// En dessous, c'est une double pression, pas un bloc.
    static let minimumTake = 0.3

    public var blocks: [String]
    public private(set) var takes: [Take] = []
    public private(set) var currentBlock = 0
    private var run: Run?

    private struct Run {
        let file: String
        let single: Bool
        var fileStart, videoStart: Double
    }
    private enum CodingKeys: CodingKey { case blocks, takes, currentBlock }

    public init(blocks: [String]) { self.blocks = blocks }

    /// Dernière prise complète, sinon dernière prise interrompue.
    public func selectedTake(for block: Int) -> Take? {
        takes.last { $0.block == block && $0.complete } ?? takes.last { $0.block == block }
    }

    private func isDone(_ block: Int) -> Bool { selectedTake(for: block)?.complete == true }

    public mutating func beginRun(at block: Int?, file: String) -> RunPlan {
        if let block { currentBlock = block }
        let previousEnd = stride(from: currentBlock - 1, through: 0, by: -1).compactMap { selectedTake(for: $0)?.videoEnd }.first
        let start = max(0, selectedTake(for: currentBlock)?.videoStart ?? previousEnd ?? 0)
        let plan = RunPlan(block: currentBlock, blockStart: start, playFrom: max(0, start - Self.runUp), single: isDone(currentBlock))
        run = Run(file: file, single: plan.single, fileStart: start - plan.playFrom, videoStart: start)
        return plan
    }

    /// Espace.
    public mutating func advance(fileTime: Double, videoTime: Double) -> RunStep {
        guard let run, record(fileTime: fileTime, videoTime: videoTime, complete: true) else { return .ignored }
        let next = currentBlock + 1
        if run.single || next >= blocks.count || isDone(next) {
            self.run = nil
            currentBlock = blocks.indices.first { !isDone($0) } ?? currentBlock
            return .stopRun
        }
        currentBlock = next
        self.run?.fileStart = fileTime
        self.run?.videoStart = videoTime
        return .continueRun
    }

    /// R. À faire suivre de `beginRun(at: nil)`.
    public mutating func restartBlock(fileTime: Double, videoTime: Double) {
        interrupt(fileTime: fileTime, videoTime: videoTime)
    }

    /// Échap ou micro débranché.
    public mutating func interrupt(fileTime: Double, videoTime: Double) {
        _ = record(fileTime: fileTime, videoTime: videoTime, complete: false)
        run = nil
    }

    /// La durée vient de la vidéo : deux blocs qui se suivent se touchent exactement.
    private mutating func record(fileTime: Double, videoTime: Double, complete: Bool) -> Bool {
        guard let run, fileTime - run.fileStart >= Self.minimumTake else { return false }
        takes.append(Take(id: UUID(), block: currentBlock, file: run.file, fileStart: run.fileStart,
                          duration: videoTime - run.videoStart, videoStart: run.videoStart, complete: complete))
        return true
    }

    /// Blocs dont la prise retenue déborde sur le bloc suivant.
    public func overflows() -> Set<Int> {
        let selected = blocks.indices.compactMap(selectedTake)
        return Set(zip(selected, selected.dropFirst()).filter { $0.videoEnd > $1.videoStart + 1e-6 }.map(\.0.block))
    }

    /// Après un nouvel export : garde la position absolue de chaque prise dans la timeline.
    public mutating func rebase(bySeconds seconds: Double) {
        for index in takes.indices { takes[index].videoStart += seconds }
    }
}
