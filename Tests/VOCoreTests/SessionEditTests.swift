import Foundation
import Testing
@testable import VOCore

/// Modifier le texte d'une session déjà enregistrée.
@Suite struct SessionEditTests {
    private let a = "Bonjour à tous et bienvenue", b = "On ouvre la timeline du projet", c = "Merci et à bientôt"

    /// Prises : a 0–4, b 4–9, c 9–12.
    private func recorded() -> Session {
        var s = Session(blocks: [a, b, c])
        _ = s.beginRun(at: nil, file: "1.wav")
        for t in [4.0, 9, 12] { _ = s.advance(fileTime: t, videoTime: t) }
        return s
    }
    private func starts(_ s: Session) -> [Double?] { s.blocks.indices.map { s.selectedTake(for: $0)?.videoStart } }
    private func changed(_ s: Session) -> [Int] { s.blocks.indices.filter(s.textChanged) }

    @Test func sameTextChangesNothing() {
        var s = recorded()
        s.edit(blocks: [a, b, c])
        #expect(starts(s) == [0, 4, 9])
        #expect(changed(s) == [])
    }

    @Test func rewordedBlockKeepsItsTakeAndIsFlagged() {
        var s = recorded()
        s.edit(blocks: [a, "On ouvre la timeline de la vidéo", c])
        #expect(starts(s) == [0, 4, 9])
        #expect(changed(s) == [1])
        _ = s.beginRun(at: 1, file: "2.wav")
        _ = s.advance(fileTime: 7, videoTime: 9)
        #expect(changed(s) == [])   // refait avec le nouveau texte
        s.edit(blocks: [a, b, c])
        #expect(changed(s) == [1])
    }

    @Test func insertedBlockIsToDoAndOthersFollow() {
        var s = recorded()
        s.edit(blocks: [a, "Avant tout, sauvegarde", b, c])
        #expect(starts(s) == [0, nil, 4, 9])
        #expect(changed(s) == [])
    }

    @Test func insertionNextToARewordedBlock() {
        var s = recorded()
        s.edit(blocks: [a, "Avant tout, sauvegarde", "On ouvre la timeline de la vidéo", c])
        #expect(starts(s) == [0, nil, 4, 9])
        #expect(changed(s) == [2])
    }

    @Test func removedBlockKeepsItsTakeForLater() {
        var s = recorded()
        s.edit(blocks: [a, c])
        #expect(starts(s) == [0, 9])
        #expect(s.takes.count == 3)
        s.edit(blocks: [a, b, c])
        #expect(starts(s) == [0, 4, 9])
    }

    @Test func movedBlockKeepsItsTake() {
        var s = recorded()
        s.edit(blocks: [c, a, b])
        #expect(starts(s) == [9, 0, 4])
    }

    @Test func aDifferentTextIsToDo() {
        var s = recorded()
        s.edit(blocks: [a, "Rien de commun ici", c])
        #expect(starts(s) == [0, nil, 9])
    }

    @Test func currentBlockStaysValid() {
        var s = recorded()
        _ = s.beginRun(at: 2, file: "2.wav")
        s.interrupt(fileTime: 3, videoTime: 10)
        s.edit(blocks: ["Avant tout, sauvegarde", a, b, c])
        #expect(s.currentBlock == 3)
        s.edit(blocks: [a])
        #expect(s.currentBlock == 0)
    }

    /// Les sessions enregistrées avant cette version n'ont pas le texte des prises.
    @Test func oldSessionsStillOpen() throws {
        let json = #"{"blocks":["\#(a)","\#(b)"],"currentBlock":1,"takes":[{"id":"882D0445-EE83-45E0-8F94-4B23633B3206","block":0,"file":"1.wav","fileStart":0,"duration":4,"videoStart":0,"complete":true}]}"#
        var s = try JSONDecoder().decode(Session.self, from: Data(json.utf8))
        #expect(changed(s) == [])
        s.edit(blocks: ["Bonjour à tous et bonne année", b])
        #expect(starts(s) == [0, nil])
        #expect(changed(s) == [0])
        let again = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        #expect(changed(again) == [0])
    }
}
