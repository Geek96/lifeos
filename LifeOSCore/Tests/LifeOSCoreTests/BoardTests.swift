import Testing
import Foundation
@testable import LifeOSCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }

private func tempVault() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("派活/项目"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("派活/决策"), withIntermediateDirectories: true)
    return root
}

private func project(_ title: String, _ status: String, order: Int? = nil) -> String {
    """
    ---
    type: project-board
    title: \(title)
    status: \(status)        # one of: 等你 / 卡住 / 进行中 / 暂停 / 完成
    summary: 一句话现状
    next: 下一步
    owner: 总管
    updated: 2026-12-17 08:50
    \(order.map { "order: \($0)" } ?? "")
    ---
    ## 进展记录
    - 2026-12-17 一句话

    """
}

private let sampleDecision = """
---
type: decision
title: 删 d20 测试分支
project: d20
effort: ⚡
state: 等你
created: 2026-12-17 08:50
report: 派活/报告/xxx.md
---
## 背景
测试分支没用了。

## 总管建议
删掉。

## 你的决定

"""

@Suite struct BoardTests {
    @Test func parsesProjectFrontmatter() throws {
        let p = try #require(BoardProject.parse(text: project("d20", "卡住", order: 3), fileURL: URL(fileURLWithPath: "/v/派活/项目/d20.md")))
        #expect(p.title == "d20")
        #expect(p.status == .blocked)     // 行尾注释去掉
        #expect(p.summary == "一句话现状")
        #expect(p.next == "下一步")
        #expect(p.owner == "总管")
        #expect(p.updated == "2026-12-17 08:50")
        #expect(p.order == 3)
        #expect(p.body.hasPrefix("## 进展记录"))
        #expect(BoardProject.parse(text: "---\ntype: agent-task\n---\n", fileURL: URL(fileURLWithPath: "/x.md")) == nil)
    }

    @Test func parsesDecision() throws {
        let x = try #require(BoardDecision.parse(text: sampleDecision, fileURL: URL(fileURLWithPath: "/v/派活/决策/a.md"), calendar: cal))
        #expect(x.title == "删 d20 测试分支")
        #expect(x.effort == .quick)
        #expect(x.isPending)
        #expect(!x.isAnswered)
        #expect(x.report == "派活/报告/xxx.md")
        #expect(x.created == d("2026-12-17 08:50"))
        #expect(DecisionEffort(text: "✍️") == .short)
        #expect(DecisionEffort(text: "✍") == .short)
        #expect(DecisionEffort(text: "🧠") == .deep)
    }

    @Test func sortsProjectsByStatusThenOrder() {
        let u = URL(fileURLWithPath: "/x.md")
        let list = [
            BoardProject.parse(text: project("完成的", "完成"), fileURL: u)!,
            BoardProject.parse(text: project("b", "进行中", order: 2), fileURL: u)!,
            BoardProject.parse(text: project("a", "进行中"), fileURL: u)!,
            BoardProject.parse(text: project("c", "进行中", order: 1), fileURL: u)!,
            BoardProject.parse(text: project("等", "等你"), fileURL: u)!,
            BoardProject.parse(text: project("停", "暂停"), fileURL: u)!,
            BoardProject.parse(text: project("卡", "卡住"), fileURL: u)!,
        ]
        #expect(BoardProject.sorted(list).map(\.title) == ["等", "卡", "c", "b", "a", "停", "完成的"])
    }

    @Test func sortsDecisionsByEffortThenCreated() {
        func dec(_ t: String, _ e: String, _ c: String) -> BoardDecision {
            BoardDecision.parse(text: "---\ntype: decision\ntitle: \(t)\neffort: \(e)\ncreated: \(c)\n---\n",
                                fileURL: URL(fileURLWithPath: "/\(t).md"), calendar: cal)!
        }
        let list = [dec("深", "🧠", "2026-12-01 08:00"), dec("写晚", "✍️", "2026-12-17 09:00"),
                    dec("写早", "✍️", "2026-12-16 09:00"), dec("快", "⚡", "2026-12-17 10:00")]
        #expect(BoardDecision.sorted(list).map(\.title) == ["快", "写早", "写晚", "深"])
    }

    @Test func appendsUnderExistingHeading() {
        let out = BoardStore.appendAnswer("- ✓ 同意（12-17 09:01）", to: sampleDecision)
        #expect(out == sampleDecision.replacingOccurrences(of: "## 你的决定\n", with: "## 你的决定\n- ✓ 同意（12-17 09:01）\n"))
        // 再回一次接在后面，前面的不动
        let again = BoardStore.appendAnswer("- 💬 改成周五（12-17 09:05）", to: out)
        #expect(again.hasPrefix(sampleDecision.components(separatedBy: "## 你的决定")[0]))
        #expect(again.hasSuffix("## 你的决定\n- ✓ 同意（12-17 09:01）\n- 💬 改成周五（12-17 09:05）\n"))
        let x = BoardDecision.parse(text: again, fileURL: URL(fileURLWithPath: "/a.md"))!
        #expect(x.answers.count == 2)
        #expect(x.isAnswered)
    }

    @Test func appendsHeadingWhenMissing() {
        let text = "---\ntype: decision\ntitle: t\n---\n## 背景\n一句\n"
        let out = BoardStore.appendAnswer("- ✗ 不要（12-17 09:01）", to: text)
        #expect(out == text + "\n## 你的决定\n- ✗ 不要（12-17 09:01）\n")
    }

    @Test func storeSkipsConflictCopiesAndMissingFolders() throws {
        let empty = BoardStore(vault: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)"))
        #expect(empty.loadProjects().isEmpty)
        #expect(empty.loadDecisions().isEmpty)

        let root = try tempVault()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BoardStore(vault: root)
        try project("d20", "进行中").write(to: store.projectsDir.appendingPathComponent("d20.md"), atomically: true, encoding: .utf8)
        try project("d20", "卡住").write(to: store.projectsDir.appendingPathComponent("d20.sync-conflict-20261217-ABC.md"),
                                       atomically: true, encoding: .utf8)
        let decURL = store.decisionsDir.appendingPathComponent("删分支.md")
        try sampleDecision.write(to: decURL, atomically: true, encoding: .utf8)
        try sampleDecision.write(to: store.decisionsDir.appendingPathComponent("删分支.sync-conflict-1.md"), atomically: true, encoding: .utf8)
        #expect(store.loadProjects().count == 1)
        #expect(store.loadProjects().first?.status == .active)
        #expect(store.loadDecisions(calendar: cal).count == 1)

        try store.answer(decURL, .change("  改成\n周五 "), now: d("2026-12-17 09:01"), calendar: cal,
                         scratch: root.appendingPathComponent(".tmp"))
        let after = try String(contentsOf: decURL, encoding: .utf8)
        #expect(after.hasSuffix("## 你的决定\n- 💬 改成 周五（12-17 09:01）\n"))
        #expect(after.contains("state: 等你"))   // frontmatter 不动
        // 冲突副本、别的文件夹都拒绝
        #expect(throws: BoardStore.BoardError.self) {
            try store.answer(store.decisionsDir.appendingPathComponent("删分支.sync-conflict-1.md"), .agree)
        }
        #expect(throws: BoardStore.BoardError.self) {
            try store.answer(store.projectsDir.appendingPathComponent("d20.md"), .agree)
        }
        #expect(throws: BoardStore.BoardError.self) {
            try store.answer(store.decisionsDir.appendingPathComponent("不存在.md"), .agree, scratch: root.appendingPathComponent(".tmp"))
        }
    }
}

// 2026-12-20：看板卡可选的 `vision` 字段（挂哪个愿景）
@Suite struct BoardVisionTests {
    private func card(_ title: String, vision: String?) -> BoardProject {
        var t = "---\ntype: project-board\ntitle: \(title)\nstatus: 进行中\n"
        if let vision { t += "vision: \(vision)\n" }
        t += "---\n"
        return BoardProject.parse(text: t, fileURL: URL(fileURLWithPath: "/v/派活/项目/\(title).md"))!
    }

    @Test func parsesVisionField() {
        #expect(card("A", vision: "\"[[读 PhD]]\"").vision == "读 PhD")
        #expect(card("B", vision: "[[读 PhD|PhD]]").vision == "读 PhD")
        #expect(card("C", vision: "读 PhD").vision == "读 PhD")
        #expect(card("D", vision: "'[[软件核心软件逆向工程化]]'").vision == "软件核心软件逆向工程化")
        #expect(card("E", vision: nil).vision == "")
        #expect(card("F", vision: "\"\"").vision == "")
    }

    @Test func groupsByVisionOrderThenUnknownThenUnfiled() {
        let list = [card("a", vision: nil), card("b", vision: "[[乙]]"), card("c", vision: "[[不存在]]"),
                    card("d", vision: "[[甲]]"), card("e", vision: "[[乙]]")]
        let groups = BoardProject.groupedByVision(list, visionOrder: ["甲", "乙", "丙"])
        #expect(groups.map(\.vision) == ["甲", "乙", "不存在", nil])
        #expect(groups.map { $0.projects.map(\.title) } == [["d"], ["b", "e"], ["c"], ["a"]])
        #expect(BoardProject.groupedByVision([], visionOrder: ["甲"]).isEmpty)
        #expect(BoardProject.projects(list, of: "乙").map(\.title) == ["b", "e"])
        #expect(BoardProject.projects(list, of: "").isEmpty)
    }
}
