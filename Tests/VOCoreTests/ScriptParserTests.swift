import Foundation
import Testing
@testable import VOCore

@Suite struct ScriptParserTests {
    @Test func blankLineSeparatesBlocks() { #expect(ScriptParser.blocks(from: "Un\nsuite\n\nDeux") == ["Un\nsuite", "Deux"]) }
    @Test func windowsLineEndsAndSpaces() { #expect(ScriptParser.blocks(from: "Un\r\n\r\nDeux\r\n \t\r\n\r\n") == ["Un", "Deux"]) }
    @Test func emptyTextHasNoBlock() { #expect(ScriptParser.blocks(from: "  \n\n") == []) }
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
