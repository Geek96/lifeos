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

    @Test func parseNormalizesCRLF() {
        let d = BoardDraft.parse(text: "---\r\ntitle: 标题\r\nstatus: 草案\r\n---\r\n# 正文\r\n", fileURL: URL(fileURLWithPath: "/v/派活/草案/x.md"), modified: .distantPast)
        #expect(d.title == "标题")
        #expect(d.status == "草案")
        #expect(d.body == "# 正文")
    }

    // MARK: - 草案链接：只认标准 Markdown 链接

    @Test func parsesDraftLinkTargets() {
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/a.md") == "a")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/a") == "a")
        #expect(DraftLinks.draftName(fromTarget: "<派活/草案/xx yy.md>") == "xx yy")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/ReaderOS-科研工作台-垂直切片规格（草案）.md") == "ReaderOS-科研工作台-垂直切片规格（草案）")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/计划(v2).md") == "计划(v2)")
        #expect(DraftLinks.draftName(fromTarget: "%E6%B4%BE%E6%B4%BB/%E8%8D%89%E6%A1%88/xx%20yy.md") == "xx yy")
        #expect(DraftLinks.draftName(fromTarget: "./派活/草案/a.md") == "a")
        // 不是草案
        #expect(DraftLinks.draftName(fromTarget: "https://example.com/派活/草案/a.md") == nil)
        #expect(DraftLinks.draftName(fromTarget: "派活/报告/a.md") == nil)
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/") == nil)
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/子文件夹/a.md") == nil)
    }

    @Test func findsTargetsInStandardLinks() {
        let text = """
        - 规格：[垂直切片规格](派活/草案/ReaderOS-科研工作台-垂直切片规格（草案）.md)，[另一份](<派活/草案/xx yy.md>)
        - [括号](派活/草案/计划(v2).md) 和 [网页](https://example.com/a_(b))
        """
        let raws = DraftLinks.linkTargets(in: text).map(\.raw)
        #expect(raws == ["派活/草案/ReaderOS-科研工作台-垂直切片规格（草案）.md", "<派活/草案/xx yy.md>", "派活/草案/计划(v2).md", "https://example.com/a_(b)"])
        let drafts = [draft("ReaderOS-科研工作台-垂直切片规格（草案）"), draft("xx yy"), draft("计划(v2)"), draft("没提到")]
        #expect(DraftLinks.referenced(in: text, drafts: drafts).map(\.name) == ["ReaderOS-科研工作台-垂直切片规格（草案）", "xx yy", "计划(v2)"])
    }

    @Test func freeTextAndWikiLinksAreNotRecognized() {
        let drafts = [draft("a")]
        let text = "派活/草案/a.md、`派活/草案/a.md`、[[a]]、[[派活/草案/a]]"
        #expect(DraftLinks.referenced(in: text, drafts: drafts).isEmpty)
        #expect(DraftLinks.rewriteTargets(text) == text)
    }

    @Test func linksInCodeDoNotCount() {
        let drafts = [draft("a")]
        let text = "```\n[a](派活/草案/a.md)\n```\n行内 `[a](派活/草案/a.md)`"
        #expect(DraftLinks.referenced(in: text, drafts: drafts).isEmpty)
        #expect(DraftLinks.rewriteTargets(text) == text)
        // 没闭合的 ``` 不算代码块
        #expect(DraftLinks.referenced(in: "```\n[a](派活/草案/a.md)", drafts: drafts).map(\.name) == ["a"])
    }

    @Test func missingDraftIsNotReferencedButStillOpensInApp() throws {
        // “提到的草案”只列存在的；链接照样换成 App 内链接，点了由看板显示“没找到这份草案”
        #expect(DraftLinks.referenced(in: "[旧](派活/草案/删掉了.md)", drafts: [draft("a")]).isEmpty)
        let out = DraftLinks.rewriteTargets("[旧](派活/草案/删掉了.md)")
        let attr = try AttributedString(markdown: out, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let url = try #require(attr.runs.compactMap(\.link).first)
        #expect(DraftLinks.name(from: url) == "删掉了")
    }

    @Test func rewriteChangesOnlyDraftTargets() throws {
        let text = "看[垂直切片规格](派活/草案/规格（草案）.md)和[规格](<派活/草案/xx yy.md>)，**加粗** 派活/草案/a 原样，[网页](https://example.com/x)。"
        let out = DraftLinks.rewriteTargets(text)
        #expect(out == "看[垂直切片规格](\(DraftLinks.url(for: "规格（草案）")!.absoluteString))和[规格](\(DraftLinks.url(for: "xx yy")!.absoluteString))，**加粗** 派活/草案/a 原样，[网页](https://example.com/x)。")
        // 渲染出来：链接文字不变，两个草案链接 + 一个网页链接都能点
        let attr = try AttributedString(markdown: out, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        #expect(String(attr.characters) == "看垂直切片规格和规格，加粗 派活/草案/a 原样，网页。")
        let links = attr.runs.compactMap(\.link)
        #expect(links.compactMap(DraftLinks.name(from:)) == ["规格（草案）", "xx yy"])
        #expect(links.last?.absoluteString == "https://example.com/x")
        // 没有草案链接时一个字不改
        let plain = "[网页](https://example.com) 和 派活/草案/a.md"
        #expect(DraftLinks.rewriteTargets(plain) == plain)
    }

    @Test func bodyIsNotRewrittenOnParse() {
        let text = "---\ntitle: T\n---\n见 [规格](派活/草案/a.md) 和 [[a]]"
        let d = BoardDraft.parse(text: text, fileURL: URL(fileURLWithPath: "/v/派活/草案/x.md"), modified: .distantPast)
        #expect(d.body == "见 [规格](派活/草案/a.md) 和 [[a]]")
        let p = BoardProject.parse(text: "---\ntype: project-board\n---\n## 进展记录\n- [规格](派活/草案/a.md)", fileURL: URL(fileURLWithPath: "/v/派活/项目/p.md"))
        #expect(p?.body == "## 进展记录\n- [规格](派活/草案/a.md)")
    }

    @Test func manyUnclosedLinksAreFast() {
        let text = String(repeating: "](x ", count: 20_000)
        let clock = ContinuousClock()
        #expect(clock.measure { _ = DraftLinks.rewriteTargets(text) } < .seconds(2))
    }

    @Test func titleAnchorAndQueryAreNotPartOfName() {
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/x.md \"标题\"") == "x")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/x.md '标题'") == "x")
        #expect(DraftLinks.draftName(fromTarget: "<派活/草案/有 空格.md> \"t\"") == "有 空格")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/x.md#节") == "x")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/x.md?a=1") == "x")
        #expect(DraftLinks.draftName(fromTarget: "派活/草案/计划 (2).md") == "计划 (2)")
    }
}

// 2026-12-20：`派活/资料/…`（可以在子文件夹里）的标准链接也在 App 里打开
@Suite struct BoardReferenceLinkTests {
    @Test func referencePathFromTarget() {
        #expect(DraftLinks.referencePath(fromTarget: "派活/资料/甘特图提案/第一期规格.md") == "派活/资料/甘特图提案/第一期规格.md")
        #expect(DraftLinks.referencePath(fromTarget: "<派活/资料/2026-12-16 张老师 meeting 记录.md>") == "派活/资料/2026-12-16 张老师 meeting 记录.md")
        #expect(DraftLinks.referencePath(fromTarget: "派活/资料/调研（12-05）") == "派活/资料/调研（12-05）.md")
        #expect(DraftLinks.referencePath(fromTarget: "./派活/资料/a.md#小节 \"标题\"") == "派活/资料/a.md")
        let encoded = "派活/资料/甘特图提案/第一期规格.md".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
        #expect(DraftLinks.referencePath(fromTarget: encoded) == "派活/资料/甘特图提案/第一期规格.md")
        // 草案不算资料，资料也不算草案
        #expect(DraftLinks.referencePath(fromTarget: "派活/草案/a.md") == nil)
        #expect(DraftLinks.draftName(fromTarget: "派活/资料/a.md") == nil)
    }

    @Test func referencePathSafety() {
        for bad in ["派活/资料/../项目/d20.md", "派活/资料/sub/../../x.md", "派活/资料/.hidden/x.md", "派活/资料/.x.md",
                    "派活/资料//x.md", "派活/资料/", "派活/资料/a\\b.md", "/派活/资料/x.md", "派活/资料/%2E%2E/x.md"] {
            #expect(DraftLinks.referencePath(fromTarget: bad) == nil, "\(bad)")
        }
        #expect(!DraftLinks.isSafeReferencePath("派活/资料/x.txt"))
        #expect(DraftLinks.isSafeReferencePath("派活/资料/a/b/c.md"))
    }

    @Test func urlRoundTripAndRewrite() throws {
        let path = "派活/资料/甘特图提案/第一期规格 (v1).md"
        let url = try #require(DraftLinks.url(forReference: path))
        #expect(url.scheme == DraftLinks.scheme)
        #expect(DraftLinks.referencePath(from: url) == path)
        #expect(DraftLinks.name(from: url) == nil)
        #expect(DraftLinks.url(forReference: "派活/资料/../x.md") == nil)
        // 草案链接取不出资料路径
        #expect(DraftLinks.referencePath(from: DraftLinks.url(for: "x")!) == nil)

        let text = "看 [规格](派活/资料/甘特图提案/第一期规格.md) 和 [草案](派活/草案/A.md)，`[代码](派活/资料/x.md)`，[坏](派活/资料/../x.md)"
        let out = DraftLinks.rewriteTargets(text)
        let refURL = DraftLinks.url(forReference: "派活/资料/甘特图提案/第一期规格.md")!.absoluteString
        #expect(out.contains("[规格](\(refURL))"))
        #expect(out.contains("[草案](\(DraftLinks.url(for: "A")!.absoluteString))"))
        #expect(out.contains("`[代码](派活/资料/x.md)`"))
        #expect(out.contains("[坏](派活/资料/../x.md)"))
        // 自由文本里的路径不认
        #expect(DraftLinks.rewriteTargets("派活/资料/x.md") == "派活/资料/x.md")
    }

    @Test func loadReferenceStaysInsideFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("refs-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("派活/资料/甘特图提案")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try "---\ntitle: 第一期规格\n---\n# 规格".write(to: dir.appendingPathComponent("第一期规格.md"), atomically: true, encoding: .utf8)
        try "秘密".write(to: root.appendingPathComponent("外面.md"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(at: root.appendingPathComponent("派活/资料/链接.md"), withDestinationURL: root.appendingPathComponent("外面.md"))
        try fm.createDirectory(at: root.appendingPathComponent("派活/资料/文件夹.md"), withIntermediateDirectories: true)

        let store = BoardStore(vault: root)
        let d = try #require(store.loadReference("派活/资料/甘特图提案/第一期规格.md"))
        #expect(d.title == "第一期规格")
        #expect(d.body == "# 规格")
        #expect(store.loadReference("派活/资料/甘特图提案/没有.md") == nil)
        #expect(store.loadReference("派活/资料/链接.md") == nil)      // 软链接指到外面
        #expect(store.loadReference("派活/资料/文件夹.md") == nil)    // 不是文件
        #expect(store.loadReference("派活/资料/../外面.md") == nil)
    }
}
