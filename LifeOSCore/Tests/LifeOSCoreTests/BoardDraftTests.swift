import Testing
import Foundation
@testable import LifeOSCore

private func draft(_ name: String, title: String? = nil, status: String? = nil, modified: Date = Date(timeIntervalSince1970: 0)) -> BoardDraft {
    var fm = "---\n"
    if let title { fm += "title: \(title)\n" }
    if let status { fm += "status: \(status)\n" }
    fm += "---\n# 正文\n"
    return BoardDraft.parse(text: fm, fileURL: URL(fileURLWithPath: "/v/派活/草案/\(name).md"), modified: modified)
}

@Suite struct BoardDraftTests {
    @Test func titleFromFrontmatterOrFileName() {
        #expect(draft("A", title: "ReaderOS 规格（草案 v0.1）").title == "ReaderOS 规格（草案 v0.1）")
        #expect(draft("调研（12-19）").title == "调研（12-19）")
        #expect(draft("B", title: "  ").title == "B")
        let d = draft("A", title: "T", status: "待用户讨论")
        #expect(d.status == "待用户讨论")
        #expect(d.name == "A")
        #expect(d.body == "# 正文")
    }

    @Test func noFrontmatterKeepsWholeBody() {
        let d = BoardDraft.parse(text: "# 标题\n内容", fileURL: URL(fileURLWithPath: "/v/派活/草案/x.md"), modified: .distantPast)
        #expect(d.title == "x")
        #expect(d.status.isEmpty)
        #expect(d.body == "# 标题\n内容")
    }

    @Test func sortsNewestFirst() {
        let list = BoardDraft.sorted([
            draft("old", modified: Date(timeIntervalSince1970: 100)),
            draft("new", modified: Date(timeIntervalSince1970: 300)),
            draft("b", title: "乙", modified: Date(timeIntervalSince1970: 200)),
            draft("a", title: "甲", modified: Date(timeIntervalSince1970: 200)),
        ])
        // 新的在前；同一时间按标题（按 Swift 字符串比较）
        let tie = ["甲", "乙"].sorted().map { $0 == "甲" ? "a" : "b" }
        #expect(list.map(\.name) == ["new"] + tie + ["old"])
    }

    @Test func loadSkipsConflictCopiesHiddenAndOtherFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("派活/草案")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        func write(_ name: String, _ text: String, modified: TimeInterval) throws {
            let url = dir.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path)
        }
        try write("规格（草案）.md", "---\ntitle: 规格\nstatus: 草案\n---\n内容", modified: 1000)
        try write("调研（12-19）.md", "调研内容", modified: 2000)
        try write("规格（草案）.sync-conflict-20261219-120000-ABCDEFG.md", "冲突", modified: 3000)
        try write(".隐藏.md", "隐藏", modified: 4000)
        try write("附件.txt", "不是 md", modified: 5000)

        let drafts = BoardStore(vault: root).loadDrafts()
        #expect(drafts.map(\.name) == ["调研（12-19）", "规格（草案）"])
        #expect(drafts.map(\.title) == ["调研（12-19）", "规格"])
        #expect(drafts[1].status == "草案")
    }

    @Test func missingFolderIsEmpty() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nodrafts-\(UUID().uuidString)")
        #expect(BoardStore(vault: root).loadDrafts().isEmpty)
    }

    @Test func findsDraftPathsInProjectCard() {
        let drafts = [draft("ReaderOS-workspace-竞品调研（12-19）"), draft("ReaderOS-科研工作台-垂直切片规格（草案）"), draft("没提到")]
        let body = """
        ## 进展记录
        - 2026-12-19 竞品调研合并版：派活/草案/ReaderOS-workspace-竞品调研（12-19）.md
        - 2026-12-19 规格：`派活/草案/ReaderOS-科研工作台-垂直切片规格（草案）`，等你看
        - 2026-12-19 草案放在 `派活/草案/`（待用户确认）
        - 2026-12-19 又提一次 派活/草案/ReaderOS-workspace-竞品调研（12-19）
        - 不存在的：派活/草案/别的.md
        """
        let refs = DraftLinks.referenced(in: body, drafts: drafts)
        #expect(refs.map(\.name) == ["ReaderOS-workspace-竞品调研（12-19）", "ReaderOS-科研工作台-垂直切片规格（草案）"])
    }

    @Test func prefersLongestName() {
        let drafts = [draft("计划"), draft("计划 第二版")]
        #expect(DraftLinks.referenced(in: "见 派活/草案/计划 第二版.md", drafts: drafts).map(\.name) == ["计划 第二版"])
        #expect(DraftLinks.referenced(in: "见 派活/草案/计划。", drafts: drafts).map(\.name) == ["计划"])
    }

    @Test func wikiLinks() {
        let drafts = [draft("调研（12-19）")]
        #expect(DraftLinks.referenced(in: "依据 [[调研（12-19）]] 和 [[别的]]", drafts: drafts).map(\.name) == ["调研（12-19）"])
        #expect(DraftLinks.referenced(in: "[[调研（12-19）#结论|调研]]", drafts: drafts).map(\.name) == ["调研（12-19）"])
    }

    @Test func linkifyReplacesWithOpenableLinks() throws {
        let drafts = [draft("规格（草案）")]
        let out = DraftLinks.linkify("- 看 `派活/草案/规格（草案）.md` 再说", drafts: drafts)
        #expect(!out.contains("`"))
        #expect(out.hasPrefix("- 看 [派活/草案/规格（草案）.md](lifeos-draft://open?name="))
        #expect(out.hasSuffix(") 再说"))
        // 链接能被 Markdown 解析出来，且能取回草案名
        let attr = try AttributedString(markdown: out, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let url = try #require(attr.runs.compactMap(\.link).first)
        #expect(DraftLinks.name(from: url) == "规格（草案）")
        #expect(String(attr.characters).contains("派活/草案/规格（草案）.md"))
        // 没提到的原样
        #expect(DraftLinks.linkify("没有路径", drafts: drafts) == "没有路径")
        #expect(DraftLinks.name(from: URL(string: "https://example.com")!) == nil)
    }

    // MARK: - 审查第一轮：linkify 要看 Markdown 上下文

    @Test func leavesExistingLinksAlone() {
        let drafts = [draft("a")]
        let text = "看[这份](派活/草案/a.md)，或者 [别的](<派活/草案/a>)"
        #expect(DraftLinks.linkify(text, drafts: drafts) == text)
        #expect(DraftLinks.referenced(in: "[这份](派活/草案/a.md)", drafts: drafts).isEmpty)
    }

    @Test func skipsFencedCodeBlocks() {
        let drafts = [draft("a")]
        let text = "前面\n```\ncat 派活/草案/a.md\n```\n后面 派活/草案/a"
        let out = DraftLinks.linkify(text, drafts: drafts)
        #expect(out.contains("cat 派活/草案/a.md\n```"))
        #expect(out.hasSuffix("后面 [派活/草案/a](lifeos-draft://open?name=a)"))
        // 没闭合的 ``` 不算代码块，后面照常换
        let open = DraftLinks.linkify("```\n派活/草案/a", drafts: drafts)
        #expect(open.contains("lifeos-draft://"))
    }

    @Test func skipsLongerInlineCode() {
        let drafts = [draft("a")]
        let text = "跑 `ls 派活/草案/a.md | wc` 看看"
        #expect(DraftLinks.linkify(text, drafts: drafts) == text)
        // 双反引号的行内代码也跳过
        let double = "跑 ``派活/草案/a`` 看看"
        #expect(DraftLinks.linkify(double, drafts: drafts) == double)
        // 正好只包着一个路径的，照样换成链接（连反引号一起换）
        #expect(DraftLinks.linkify("看 `派活/草案/a.md`", drafts: drafts) == "看 [派活/草案/a.md](lifeos-draft://open?name=a)")
    }

    @Test func requiresBoundaryAfterName() {
        let drafts = [draft("a")]
        #expect(DraftLinks.linkify("派活/草案/abd", drafts: drafts) == "派活/草案/abd")
        #expect(DraftLinks.linkify("派活/草案/a.mdx", drafts: drafts) == "派活/草案/a.mdx")
        // 边界：结尾、空白、中英文标点
        #expect(DraftLinks.referenced(in: "派活/草案/a", drafts: drafts).count == 1)
        #expect(DraftLinks.referenced(in: "派活/草案/a，再说", drafts: drafts).count == 1)
        #expect(DraftLinks.referenced(in: "派活/草案/a. Next", drafts: drafts).count == 1)
        #expect(DraftLinks.referenced(in: "（派活/草案/a.md）", drafts: drafts).count == 1)
        // 长名字对不上边界时退回短的
        let two = [draft("a"), draft("ab")]
        #expect(DraftLinks.referenced(in: "派活/草案/abc 和 派活/草案/a 。", drafts: two).map(\.name) == ["a"])
    }

    @Test func wikiLinkWithPrefix() {
        let drafts = [draft("a")]
        #expect(DraftLinks.linkify("见 [[派活/草案/a]]", drafts: drafts) == "见 [a](lifeos-draft://open?name=a)")
        #expect(DraftLinks.linkify("见 [[派活/草案/a.md|这份]]", drafts: drafts) == "见 [这份](lifeos-draft://open?name=a)")
        // 对不上的 [[…]] 原样留着，里面的路径不单独换
        #expect(DraftLinks.linkify("[[派活/草案/b]]", drafts: drafts) == "[[派活/草案/b]]")
    }

    @Test func loadSkipsSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-link-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("派活/草案")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("外面.md")
        try "外面的文件".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("链接.md"), withDestinationURL: outside)
        try "正常".write(to: dir.appendingPathComponent("正常.md"), atomically: true, encoding: .utf8)
        #expect(BoardStore(vault: root).loadDrafts().map(\.name) == ["正常"])
    }

    // MARK: - 审查第二轮

    @Test func pathInsideExistingLinkTextIsUntouched() {
        let drafts = [draft("a")]
        for text in [
            "[派活/草案/a.md](派活/草案/a.md)",
            "[`派活/草案/a.md`](派活/草案/a.md)",
            "[看 派活/草案/a](https://example.com/x)",
            "[看 [嵌套] 派活/草案/a](https://example.com/(x))",
        ] {
            #expect(DraftLinks.linkify(text, drafts: drafts) == text, "\(text)")
        }
    }

    @Test func referenceLinksAndAutolinksAreUntouched() {
        let drafts = [draft("a")]
        for text in [
            "[派活/草案/a][ref]",
            "[ref]: 派活/草案/a.md",
            "   [ref]: <派活/草案/a.md> \"标题\"",
            "<file:///v/派活/草案/a.md>",
            "<https://example.com/派活/草案/a>",
        ] {
            #expect(DraftLinks.linkify(text, drafts: drafts) == text, "\(text)")
        }
        // 链接外面的照常换
        #expect(DraftLinks.linkify("[看](https://x.y) 派活/草案/a", drafts: drafts)
                == "[看](https://x.y) [派活/草案/a](lifeos-draft://open?name=a)")
    }

    @Test func fileNameJoinersAreNotBoundaries() {
        let drafts = [draft("a")]
        for text in ["派活/草案/a-v2.md", "派活/草案/a_old", "派活/草案/a/附件.png", "派活/草案/a.txt",
                     "派活/草案/a+b", "派活/草案/a~1", "派活/草案/a.md.bak"] {
            #expect(DraftLinks.referenced(in: text, drafts: drafts).isEmpty, "\(text)")
        }
        for text in ["派活/草案/a.", "派活/草案/a。", "派活/草案/a.md。", "派活/草案/a.)", "看 派活/草案/a，"] {
            #expect(DraftLinks.referenced(in: text, drafts: drafts).count == 1, "\(text)")
        }
    }

    @Test func plainParenthesesStillLink() {
        let drafts = [draft("a")]
        #expect(DraftLinks.linkify("(派活/草案/a)", drafts: drafts) == "([派活/草案/a](lifeos-draft://open?name=a))")
        #expect(DraftLinks.linkify("（派活/草案/a.md）", drafts: drafts) == "（[派活/草案/a.md](lifeos-draft://open?name=a)）")
    }

    @Test func wikiAliasAndEscaping() {
        let drafts = [draft("a"), draft(#"b\c"#)]
        #expect(DraftLinks.linkify("[[a|]]", drafts: drafts) == "[a](lifeos-draft://open?name=a)")
        #expect(DraftLinks.linkify("[[a| ]]", drafts: drafts) == "[a](lifeos-draft://open?name=a)")
        let out = DraftLinks.linkify(#"[[a|x\y]]"#, drafts: drafts)
        #expect(out.hasPrefix(#"[x\\y]("#))
        // 转义后 Markdown 显示回原样的反斜杠
        let attr = try? AttributedString(markdown: out, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        #expect(attr.map { String($0.characters) } == #"x\y"#)
        // `]]` 只在同一行里找
        #expect(DraftLinks.linkify("[[a\n]] 派活/草案/a", drafts: [draft("a")]).hasSuffix("[派活/草案/a](lifeos-draft://open?name=a)"))
    }

    @Test func normalizesCRLF() {
        let drafts = [draft("a")]
        #expect(DraftLinks.linkify("x\r\n```\r\n派活/草案/a\r\n```\r\n", drafts: drafts) == "x\n```\n派活/草案/a\n```\n")
        let d = BoardDraft.parse(text: "---\r\ntitle: 标题\r\nstatus: 草案\r\n---\r\n# 正文\r\n", fileURL: URL(fileURLWithPath: "/v/派活/草案/x.md"), modified: .distantPast)
        #expect(d.title == "标题")
        #expect(d.status == "草案")
        #expect(d.body == "# 正文")
    }

    @Test func manyUnclosedWikiOpenersAreFast() {
        let text = String(repeating: "[[x ", count: 20_000) + " 派活/草案/a"
        let clock = ContinuousClock()
        var out = ""
        let elapsed = clock.measure { out = DraftLinks.linkify(text, drafts: [draft("a")]) }
        #expect(elapsed < .seconds(1), "\(elapsed)")
        #expect(out.hasSuffix("[派活/草案/a](lifeos-draft://open?name=a)"))
        // 很多没配上的单个方括号也不能变慢
        let brackets = String(repeating: "[x ", count: 20_000)
        #expect(clock.measure { _ = DraftLinks.linkify(brackets, drafts: [draft("a")]) } < .seconds(1))
    }
}
