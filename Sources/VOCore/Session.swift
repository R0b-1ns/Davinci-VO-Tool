import Foundation

/// Un passage dit pour un bloc : où il est dans le WAV, et où il tombe dans l'aperçu.
public struct Take: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// -1 : son bloc n'est plus dans le texte.
    public fileprivate(set) var block: Int
    public let file: String
    public let fileStart, duration: Double
    public fileprivate(set) var videoStart: Double
    /// Faux si la prise a été interrompue avant la fin du bloc.
    public let complete: Bool
    /// Texte du bloc quand il a été dit. Absent des anciennes sessions.
    public fileprivate(set) var text: String?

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

    public private(set) var blocks: [String]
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
                          duration: videoTime - run.videoStart, videoStart: run.videoStart, complete: complete,
                          text: blocks[currentBlock]))
        return true
    }

    /// Blocs dont la prise retenue déborde sur le bloc suivant.
    public func overflows() -> Set<Int> {
        let selected = blocks.indices.compactMap(selectedTake)
        return Set(zip(selected, selected.dropFirst()).filter { $0.videoEnd > $1.videoStart + 1e-6 }.map(\.0.block))
    }

    public mutating func select(_ block: Int) { currentBlock = block }

    /// La prise retenue dit autre chose que le texte actuel.
    public func textChanged(_ block: Int) -> Bool {
        guard let text = selectedTake(for: block)?.text else { return false }
        return text != blocks[block]
    }

    /// Change le texte, hors prise. Chaque prise suit son bloc, même reformulé ; aucune n'est retirée.
    public mutating func edit(blocks new: [String]) {
        let moved = Self.match(blocks, new)
        for index in takes.indices where takes[index].block >= 0 {
            takes[index].text = takes[index].text ?? blocks[takes[index].block]
            takes[index].block = moved[takes[index].block] ?? -1
        }
        // Bloc déplacé ou remis : ses prises reviennent.
        let taken = Set(moved.values)
        for index in takes.indices where takes[index].block < 0 {
            takes[index].block = new.indices.first { !taken.contains($0) && new[$0] == takes[index].text } ?? -1
        }
        let current = moved[currentBlock]
        blocks = new
        currentBlock = current ?? new.indices.first { !isDone($0) } ?? 0
    }

    /// Ancien bloc → nouveau bloc, dans l'ordre, en gardant le plus de mots communs.
    private static func match(_ old: [String], _ new: [String]) -> [Int: Int] {
        let oldWords = old.map(words), newWords = new.map(words)
        var score = [[Double]](repeating: [Double](repeating: 0, count: new.count + 1), count: old.count + 1)
        var pair = score
        for i in old.indices.reversed() {
            for j in new.indices.reversed() {
                let common = Double(2 * oldWords[i].intersection(newWords[j]).count) / Double(max(1, oldWords[i].count + newWords[j].count))
                // Un texte identique passe avant tout ; trop peu de mots communs, c'est un autre bloc.
                pair[i][j] = old[i] == new[j] ? 2 : common >= 0.3 ? common : 0
                score[i][j] = max(score[i + 1][j], score[i][j + 1], pair[i][j] + score[i + 1][j + 1])
            }
        }
        var result: [Int: Int] = [:], i = 0, j = 0
        while i < old.count, j < new.count {
            if pair[i][j] > 0, score[i][j] == pair[i][j] + score[i + 1][j + 1] { result[i] = j; i += 1; j += 1 }
            else if score[i][j] == score[i + 1][j] { i += 1 } else { j += 1 }
        }
        return result
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    /// Après un nouvel export : garde la position absolue de chaque prise dans la timeline.
    public mutating func rebase(bySeconds seconds: Double) {
        for index in takes.indices { takes[index].videoStart += seconds }
    }
}
