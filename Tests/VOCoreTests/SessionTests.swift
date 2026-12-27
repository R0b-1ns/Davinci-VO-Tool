import Foundation
import Testing
@testable import VOCore

@Suite struct SessionTests {
    /// Trois blocs enregistrés d'une traite : 0–4, 4–9,5 et 9,5–12.
    func recorded() -> Session {
        var s = Session(blocks: ["a", "b", "c"])
        _ = s.beginRun(at: nil, file: "1.wav")
        for t in [4.0, 9.5, 12] { _ = s.advance(fileTime: t, videoTime: t) }
        return s
    }

    @Test func advanceMakesContiguousTakes() {
        var s = Session(blocks: ["a", "b", "c"])
        #expect(s.beginRun(at: nil, file: "1.wav") == RunPlan(block: 0, blockStart: 0, playFrom: 0, single: false))
        #expect(s.advance(fileTime: 4, videoTime: 4) == .continueRun)
        #expect(s.currentBlock == 1)
        #expect(s.advance(fileTime: 9.5, videoTime: 9.5) == .continueRun)
        #expect(s.advance(fileTime: 12, videoTime: 12) == .stopRun)
        #expect(s.takes.map(\.videoStart) == [0, 4, 9.5])
        #expect(s.takes.map(\.fileStart) == [0, 4, 9.5])
        #expect(s.takes.map(\.duration) == [4, 5.5, 2.5])
        #expect(s.takes.map(\.complete) == [true, true, true])
        #expect(s.overflows().isEmpty)
    }

    @Test func retakeOfOldBlockStopsOnSpace() {
        var s = recorded()
        #expect(s.beginRun(at: 1, file: "2.wav") == RunPlan(block: 1, blockStart: 4, playFrom: 2, single: true))
        #expect(s.advance(fileTime: 7, videoTime: 9) == .stopRun)
        #expect(s.selectedTake(for: 1)?.file == "2.wav")
        #expect(s.selectedTake(for: 0)?.file == "1.wav")
        #expect(s.selectedTake(for: 2)?.file == "1.wav")
    }

    @Test func retakeExcludesRunUp() {
        var s = recorded()
        _ = s.beginRun(at: 1, file: "2.wav")
        _ = s.advance(fileTime: 7, videoTime: 9)
        let take = s.selectedTake(for: 1)
        #expect(take?.fileStart == 2 && take?.videoStart == 4 && take?.duration == 5)
    }

    @Test func spaceIsIgnoredDuringRunUp() {
        var s = recorded()
        _ = s.beginRun(at: 1, file: "2.wav")
        #expect(s.advance(fileTime: 1.5, videoTime: 3.5) == .ignored)
        #expect(s.takes.count == 3)
    }

    @Test func interruptedTakeNeverReplacesComplete() {
        var s = recorded()
        _ = s.beginRun(at: 1, file: "2.wav")
        s.interrupt(fileTime: 5, videoTime: 7)
        #expect(s.takes.count == 4)
        #expect(s.selectedTake(for: 1)?.file == "1.wav")
    }

    @Test func interruptedTakeUsedWhenAlone() {
        var s = Session(blocks: ["a", "b"])
        _ = s.beginRun(at: nil, file: "1.wav")
        s.interrupt(fileTime: 3, videoTime: 3)
        #expect(s.selectedTake(for: 0)?.duration == 3)
        #expect(s.selectedTake(for: 0)?.complete == false)
        #expect(s.selectedTake(for: 1) == nil)
    }

    @Test func resumeAfterInterruptStartsAtCurrentBlock() {
        var s = Session(blocks: ["a", "b", "c"])
        _ = s.beginRun(at: nil, file: "1.wav")
        _ = s.advance(fileTime: 5, videoTime: 5)
        s.interrupt(fileTime: 8, videoTime: 8)
        #expect(s.beginRun(at: nil, file: "2.wav") == RunPlan(block: 1, blockStart: 5, playFrom: 3, single: false))
        #expect(s.advance(fileTime: 6, videoTime: 9) == .continueRun)
        #expect(s.selectedTake(for: 1)?.file == "2.wav")
    }

    @Test func untouchedBlockStartsWhereThePreviousEnds() {
        var s = Session(blocks: ["a", "b", "c"])
        _ = s.beginRun(at: nil, file: "1.wav")
        _ = s.advance(fileTime: 5, videoTime: 5)
        s.interrupt(fileTime: 5.1, videoTime: 5.1)   // rien dit : pas de prise
        #expect(s.takes.count == 1)
        #expect(s.beginRun(at: 2, file: "2.wav").blockStart == 5)
    }

    @Test func restartKeepsTheSameStart() {
        var s = Session(blocks: ["a", "b"])
        _ = s.beginRun(at: nil, file: "1.wav")
        _ = s.advance(fileTime: 5, videoTime: 5)
        s.restartBlock(fileTime: 7, videoTime: 7)
        #expect(s.beginRun(at: nil, file: "2.wav") == RunPlan(block: 1, blockStart: 5, playFrom: 3, single: false))
        #expect(s.advance(fileTime: 6, videoTime: 9) == .stopRun)
        #expect(s.selectedTake(for: 1)?.duration == 4)
    }

    @Test func doubleSpaceIsIgnored() {
        var s = Session(blocks: ["a", "b", "c"])
        _ = s.beginRun(at: nil, file: "1.wav")
        _ = s.advance(fileTime: 4, videoTime: 4)
        #expect(s.advance(fileTime: 4.1, videoTime: 4.1) == .ignored)
        #expect(s.takes.count == 1)
        #expect(s.currentBlock == 1)
    }

    @Test func spaceStopsBeforeAlreadyRecordedBlock() {
        var s = Session(blocks: ["a", "b", "c"])
        _ = s.beginRun(at: 1, file: "1.wav")
        _ = s.advance(fileTime: 3, videoTime: 3)
        s.interrupt(fileTime: 3.1, videoTime: 3.1)
        _ = s.beginRun(at: 0, file: "2.wav")
        #expect(s.advance(fileTime: 2, videoTime: 2) == .stopRun)
        #expect(s.selectedTake(for: 1)?.file == "1.wav")
        #expect(s.currentBlock == 2)   // premier bloc encore à faire
    }

    @Test func longRetakeOverflows() {
        var s = recorded()
        _ = s.beginRun(at: 1, file: "2.wav")
        _ = s.advance(fileTime: 9, videoTime: 11)
        #expect(s.overflows() == [1])
    }

    @Test func rebaseKeepsAbsolutePositions() {
        var s = recorded()
        s.rebase(bySeconds: 2)
        #expect(s.takes.map(\.videoStart) == [2, 6, 11.5])
        #expect(s.takes.map(\.fileStart) == [0, 4, 9.5])
    }

    @Test func takesAreNeverRemoved() {
        var s = recorded()
        let first = s.takes
        _ = s.beginRun(at: 0, file: "2.wav"); _ = s.advance(fileTime: 3, videoTime: 3)
        _ = s.beginRun(at: 0, file: "3.wav"); s.interrupt(fileTime: 3, videoTime: 3)
        #expect(Array(s.takes.prefix(3)) == first)
        #expect(s.takes.count == 5)
    }

    @Test func callsOutsideARunDoNothing() {
        var s = Session(blocks: ["a"])
        #expect(s.advance(fileTime: 4, videoTime: 4) == .ignored)
        s.interrupt(fileTime: 4, videoTime: 4)
        #expect(s.takes.isEmpty)
    }
}
