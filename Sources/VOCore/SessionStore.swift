import Foundation

/// VO déjà posée par l'app : sert à retrouver sa propre piste.
public struct Placed: Codable, Equatable, Sendable {
    public let timelineID: String
    public let itemIDs: [String]
    /// Fin du montage après la pose : une VO longue peut l'avoir allongé.
    public let endFrame: Int
    public init(timelineID: String, itemIDs: [String], endFrame: Int) {
        self.timelineID = timelineID
        self.itemIDs = itemIDs
        self.endFrame = endFrame
    }
}

public struct SavedSession: Codable, Sendable {
    public var session: Session
    public var export: ExportResult
    /// Traitement Cleanvoice déjà payé pour `assembledTakes`.
    public var editID: String?
    public var assemblyFile: String?
    public var cleanedFile: String?
    public var assembledTakes: [UUID] = []
    public var placed: Placed?

    public init(session: Session, export: ExportResult) {
        self.session = session
        self.export = export
    }
}

public final class SessionStore: Sendable {
    private static let fileName = "session.json"
    public let root: URL

    public init(root: URL) { self.root = root }

    public func create(_ saved: SavedSession, date: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let project = root.appendingPathComponent(Self.folderName(saved.export.info.projectName), isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let name = formatter.string(from: date)
        var dir = project.appendingPathComponent(name, isDirectory: true)
        var number = 2
        while FileManager.default.fileExists(atPath: dir.path) {
            dir = project.appendingPathComponent("\(name) (\(number))", isDirectory: true)
            number += 1
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try save(saved, in: dir)
        return dir
    }

    public func save(_ saved: SavedSession, in dir: URL) throws {
        try JSONEncoder().encode(saved).write(to: dir.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// Session la plus récente encore lisible.
    public func latest() throws -> (URL, SavedSession)? {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path) else { return nil }
        let sessions = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .flatMap { (try? manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for dir in sessions {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(Self.fileName)),
                  let saved = try? JSONDecoder().decode(SavedSession.self, from: data) else { continue }
            return (dir, saved)
        }
        return nil
    }

    public func newRunFile(in dir: URL) -> URL {
        var number = 1
        while true {
            let url = dir.appendingPathComponent(String(format: "prise-%03d.wav", number))
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    private static func folderName(_ project: String) -> String {
        let name = project.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return name.isEmpty ? "Sans nom" : name
    }
}
