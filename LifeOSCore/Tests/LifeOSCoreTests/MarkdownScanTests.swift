import Testing
@testable import LifeOSCore

@Suite struct MarkdownScanTests {
    @Test func pairsFencesAndIgnoresUnclosed() {
        let lines = ["a", "```", "code", "```", "b", "```swift", "x", "```", "```", "没闭合"]
        let blocks = MarkdownScan.fencedBlocks(lines)
        #expect(blocks.map(\.open) == [1, 5])
        #expect(blocks.map(\.close) == [3, 7])
        #expect(MarkdownScan.fencedBlocks(["```", "整篇", "都不该是代码"]).isEmpty)
    }

    @Test func tabCountsAsFourSpaces() {
        #expect(MarkdownScan.indentWidth("- a") == 0)
        #expect(MarkdownScan.indentWidth("  - a") == 2)
        #expect(MarkdownScan.indentWidth("\t- a") == 4)
        #expect(MarkdownScan.indentWidth("\t\t- a") == 8)
        #expect(MarkdownScan.indentWidth(" \t- a") == 5)
    }

    @Test func inlineCodeSpans() {
        let line = "a `x` b ``y ` z`` c ` 没配上"
        let spans = MarkdownScan.inlineCodeSpans(in: line[...]).map { String(line[$0]) }
        #expect(spans == ["`x`", "``y ` z``"])
    }

    @Test func manyUnclosedBackticksAreFast() {
        let line = String(repeating: "` x ``", count: 20_000)
        let clock = ContinuousClock()
        var spans: [Range<String.Index>] = []
        #expect(clock.measure { spans = MarkdownScan.inlineCodeSpans(in: line[...]) } < .seconds(1))
        #expect(!spans.isEmpty)
    }
}
