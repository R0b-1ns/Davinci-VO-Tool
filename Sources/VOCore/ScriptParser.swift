import Foundation

public enum ScriptParser {
    /// Une ligne vide sépare deux blocs. Un texte minuté est aussi coupé à chaque phrase, sans ses minutages.
    public static func blocks(from text: String) -> [String] {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let isTimed = isTimed(lines)
        var blocks: [[String]] = [[]]
        for line in lines {
            if line.isEmpty { blocks.append([]); continue }
            guard isTimed else { blocks[blocks.count - 1].append(line); continue }
            let spoken = withoutTimecode(line) ?? line
            guard !spoken.isEmpty else { continue }
            if startsSentence(spoken, after: blocks[blocks.count - 1].last) { blocks.append([]) }
            blocks[blocks.count - 1].append(spoken)
        }
        return blocks.filter { !$0.isEmpty }.map { $0.joined(separator: isTimed ? " " : "\n") }
    }

    /// Au moins deux minutages, dont la première ligne et une ligne sur deux : sinon ce sont des heures à dire.
    private static func isTimed(_ lines: [String]) -> Bool {
        let filled = lines.filter { !$0.isEmpty }
        let timed = filled.filter { withoutTimecode($0) != nil }.count
        return timed >= 2 && timed * 2 >= filled.count && withoutTimecode(filled[0]) != nil
    }

    /// Le reste de la ligne après « 00:04 », « 1:02:03 » ou « [00:04.500] », ou nil sans minutage.
    private static func withoutTimecode(_ line: String) -> String? {
        guard let range = line.range(of: #"^[\[(]?(\d{1,2}:)?\d{1,2}:\d{2}([.,]\d{1,3})?[\])]?(\s+|$)"#, options: .regularExpression) else { return nil }
        return String(line[range.upperBound...])
    }

    /// Majuscule, ou phrase d'avant terminée. Des points de suspension ne terminent rien.
    private static func startsSentence(_ line: String, after previous: String?) -> Bool {
        guard let previous else { return false }
        if line.first(where: \.isLetter).map({ $0.isUppercase }) == true, line.first?.isNumber != true { return true }
        return previous.last.map { ".!?".contains($0) } == true && !previous.hasSuffix("..")
    }

    /// UTF-8, UTF-16 avec marque, sinon l'encodage Windows des anciens `.txt`.
    public static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: data.dropFirst(3), encoding: .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }
}
