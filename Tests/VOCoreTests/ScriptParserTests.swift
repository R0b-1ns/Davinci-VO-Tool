import Foundation
import Testing
@testable import VOCore

@Suite struct ScriptParserTests {
    @Test func blankLineSeparatesBlocks() { #expect(ScriptParser.blocks(from: "Un\nsuite\n\nDeux") == ["Un\nsuite", "Deux"]) }
    @Test func windowsLineEndsAndSpaces() { #expect(ScriptParser.blocks(from: "Un\r\n\r\nDeux\r\n \t\r\n\r\n") == ["Un", "Deux"]) }
    @Test func emptyTextHasNoBlock() { #expect(ScriptParser.blocks(from: "  \n\n") == []) }
    @Test func timecodedLinesBecomeSentences() {
        let text = "00:00  Hier matin\n00:01  on est partis\n00:03  Le bateau était là\n00:05  Mais...\n00:06  où est le capitaine ?\n00:08  il dort !\n1:00:09  20 minutes plus tard\n1:00:10  On part"
        #expect(ScriptParser.blocks(from: text) == [
            "Hier matin on est partis", "Le bateau était là", "Mais... où est le capitaine ?", "il dort !", "20 minutes plus tard", "On part",
        ])
    }
    @Test func timecodesAloneOrInBrackets() {
        #expect(ScriptParser.blocks(from: "0:00\nUn début\n0:02\net sa suite\n0:04\nUne fin") == ["Un début et sa suite", "Une fin"])
        #expect(ScriptParser.blocks(from: "[00:00.500] Un\n[00:02,250] deux\n\n(00:04) trois") == ["Un deux", "trois"])
    }
    @Test func ordinaryTextKeepsItsTimes() {
        #expect(ScriptParser.blocks(from: "10:30 au port\nOn attend\n\n12:00 on part\nEnfin\nVoilà") == ["10:30 au port\nOn attend", "12:00 on part\nEnfin\nVoilà"])
        #expect(ScriptParser.blocks(from: "10:30 au port") == ["10:30 au port"])
    }
    @Test func decodesCommonEncodings() {
        #expect(ScriptParser.decode(Data([0xE9, 0x74, 0xE9])) == "été")
        #expect(ScriptParser.decode(Data("été".utf8)) == "été")
        #expect(ScriptParser.decode(Data([0xEF, 0xBB, 0xBF]) + Data("été".utf8)) == "été")
        #expect(ScriptParser.decode(Data([0xFF, 0xFE, 0xE9, 0x00, 0x74, 0x00])) == "ét")
        #expect(ScriptParser.decode(Data([0xFE, 0xFF, 0x00, 0xE9, 0x00, 0x74])) == "ét")
    }
}

@Suite struct FrameRateTests {
    @Test(arguments: [("23.976", 24000, 1001), ("23.98", 24000, 1001), ("24.0", 24, 1), ("25.0", 25, 1), ("25", 25, 1),
                      ("29.97", 30000, 1001), ("29.97 DF", 30000, 1001), ("30", 30, 1), ("59.94", 60000, 1001), ("60.0", 60, 1)])
    func parses(text: String, num: Int, den: Int) {
        let rate = FrameRate(resolve: text)
        #expect(rate?.num == num && rate?.den == den)
    }
    @Test(arguments: ["abc", "", "0", "-25"]) func rejects(text: String) { #expect(FrameRate(resolve: text) == nil) }
    @Test(arguments: ["23.976", "24", "25", "29.97", "30", "50", "59.94", "60"])
    func roundTrips(text: String) {
        let rate = FrameRate(resolve: text)!
        for frame in [0, 1, 1000, 107_892] { #expect(rate.frame(at: rate.seconds(at: frame)) == frame) }
    }
}
