import Testing
import Foundation
@testable import LifeOSCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }

/// 临时 vault：`派活/` 和 `派活/报告/`
private func tempVault() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("dispatch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("派活/报告"), withIntermediateDirectories: true)
    return root
}

private let sampleTask = """
---
type: agent-task
title: 把战斗日志做了
project: d20
urgency: 急
budget: 小
state: 待接
created: 2026-12-07 15:30
from: phone
---
## 指令
把战斗日志做了，
放在右下角。

## 批准
- [x] 合并 dispatch 到 main

## 回复
- 12-07 16:40 照这个继续，但颜色淡一点
"""

private let sampleReport = """
---
type: agent-report
task: "[[2026-12-07 1530 把战斗日志做了]]"
status: 等你批
round: 2
started: 2026-12-07 15:32
finished: 2026-12-07 16:11
minutes: 39
tokens_in: 812000
tokens_out: 21000
worktree: ~/Desktop/d20-wt-log
seen_reply: 1
seen_approve: 0
---
## 一句话
做好了。
## 做了什么
- 加了日志面板
## 需要你批
- 合并 old 到 main
## 建议下一步
- 试玩

## 第 2 轮（12-07 17:05）
### 需要你批
- [ ] 合并 dispatch 到 main
- git push origin dispatch
- 无
"""

@Suite struct DispatchParseTests {
    @Test func parsesTaskSections() {
        let url = URL(fileURLWithPath: "/v/派活/2026-12-07 1530 把战斗日志做了.md")
        let t = DispatchTask.parse(text: sampleTask, fileURL: url, calendar: cal)!
        #expect(t.title == "把战斗日志做了" && t.project == "d20")
        #expect(t.urgency == .urgent && t.budget == .small && t.state == "待接" && t.from == "phone")
        #expect(t.created == d("2026-12-07 15:30"))
        #expect(t.instruction == "把战斗日志做了，\n放在右下角。")
        #expect(t.approvals == [DispatchApproval(text: "合并 dispatch 到 main", checked: true)])
        #expect(t.replies == ["12-07 16:40 照这个继续，但颜色淡一点"])
        #expect(t.status == .waiting)
        #expect(DispatchTask.parse(text: "---\ntype: life-item\n---\n", fileURL: url) == nil)
    }

    @Test func parsesReportAndLatestApprovalRequests() {
        let url = URL(fileURLWithPath: "/v/派活/报告/x.md")
        let r = DispatchReport.parse(text: sampleReport, fileURL: url, calendar: cal)!
        #expect(r.statusText == "等你批" && r.round == 2 && r.minutes == 39)
        #expect(r.tokensIn == 812000 && r.tokensOut == 21000 && r.costUSD == nil)
        #expect(r.seenReply == 1 && r.seenApprove == 0 && r.worktree == "~/Desktop/d20-wt-log")
        // 多轮时只取最后一个“需要你批”，勾选框去掉，“无”不算
        #expect(r.needsApproval == ["合并 dispatch 到 main", "git push origin dispatch"])
        #expect(r.body.hasPrefix("## 一句话"))
    }

    @Test func displayStatusFollowsSpec() {
        let url = URL(fileURLWithPath: "/v/派活/a.md")
        var t = DispatchTask.parse(text: sampleTask, fileURL: url, calendar: cal)!
        #expect(t.status == .waiting && t.status.group == .waiting)
        t.report = DispatchReport.parse(text: sampleReport, fileURL: url, calendar: cal)
        #expect(t.status == .needsApproval && t.status.group == .needsApproval)
        t.state = "已收"
        #expect(t.status == .received && t.status.group == .closed)
        t.state = "取消"
        #expect(t.status == .cancelled && t.status.label == "已取消")
        #expect(DispatchStatus(reportStatus: "卡住了").group == .reported)
        #expect(DispatchStatus(reportStatus: "排队").group == .working)
        #expect(DispatchStatus(reportStatus: "奇怪") == .other("奇怪"))
        // 已经批过的项
        #expect(t.isApproved("合并  dispatch 到 main") && !t.isApproved("git push origin dispatch"))
    }
}

@Suite struct DispatchStoreTests {
    @Test func createsTaskFileInSpecFormat() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "lifeos", instruction: "  整理远景/项目: 甘特图\n第二行  ", urgency: .low, budget: .large,
                                   now: d("2026-12-07 15:30"), calendar: cal)
        #expect(url.lastPathComponent == "2026-12-07 1530 整理远景-项目- 甘特图.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("type: agent-task\n"))
        #expect(text.contains("title: \"整理远景/项目: 甘特图\"\n"))
        #expect(text.contains("project: lifeos\nurgency: 不急\nbudget: 大\nstate: 待接\ncreated: 2026-12-07 15:30\nfrom: phone\n---\n"))
        #expect(text.contains("## 指令\n整理远景/项目: 甘特图\n第二行\n\n## 批准\n\n## 回复\n"))
        // 同一分钟同样的话：不覆盖，加 2
        let again = try store.create(project: "lifeos", instruction: "整理远景/项目: 甘特图", now: d("2026-12-07 15:30"), calendar: cal)
        #expect(again.lastPathComponent == "2026-12-07 1530 整理远景-项目- 甘特图 2.md")
        let all = store.load(calendar: cal)
        #expect(all.count == 2 && all.allSatisfy { $0.status == .waiting })
        #expect(all.first { $0.fileURL.lastPathComponent == url.lastPathComponent }?.instruction == "整理远景/项目: 甘特图\n第二行")
        #expect(throws: DispatchStore.DispatchError.self) { try store.create(project: "d20", instruction: "  \n ") }
    }

    @Test func appendsRepliesAndApprovalsInTheirSections() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "d20", instruction: "做个日志", now: d("2026-12-07 15:30"), calendar: cal)
        try store.reply(url, text: "照这个继续", now: d("2026-12-07 16:40"), calendar: cal)
        try store.reply(url, text: "颜色\n淡一点", now: d("2026-12-07 16:45"), calendar: cal)
        #expect(try store.approve(url, item: "合并 dispatch 到 main"))
        #expect(try !store.approve(url, item: " 合并 dispatch  到 main "))  // 已经勾过，不重复
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("## 批准\n- [x] 合并 dispatch 到 main\n\n## 回复\n- 12-07 16:40 照这个继续\n- 12-07 16:45 颜色 淡一点\n"))
        let t = store.load(calendar: cal)[0]
        #expect(t.replies.count == 2 && t.approvals.count == 1 && t.instruction == "做个日志")
    }

    @Test func appendCreatesMissingSectionAndKeepsOtherText() {
        let text = "---\ntype: agent-task\n---\n## 指令\n做\n\n## 批准\n- [x] a\n## 备注\n不动\n"
        let out = DispatchSections.append("- [x] b", toSection: "批准", in: text)
        #expect(out == "---\ntype: agent-task\n---\n## 指令\n做\n\n## 批准\n- [x] a\n- [x] b\n\n## 备注\n不动\n")
        let added = DispatchSections.append("- 12-07 16:40 好", toSection: "回复", in: out)
        #expect(added.hasSuffix("## 备注\n不动\n\n## 回复\n- 12-07 16:40 好\n"))
    }

    @Test func setsStateAndReadsReport() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "d20", instruction: "做个日志", now: d("2026-12-07 15:30"), calendar: cal)
        try sampleReport.write(to: store.reportURL(for: url), atomically: true, encoding: .utf8)
        #expect(store.load(calendar: cal)[0].status == .needsApproval)
        try store.setState(url, "已收")
        #expect(store.load(calendar: cal)[0].status == .received)
        try store.setState(url, "取消")
        let t = store.load(calendar: cal)[0]
        #expect(t.status == .cancelled && t.state == "取消")
        #expect(try String(contentsOf: url, encoding: .utf8).components(separatedBy: "state:").count == 2)
        // 留着：写 keep: true，再点一次删掉这一行
        #expect(!t.keep)
        try store.setKeep(url, true)
        #expect(store.load(calendar: cal)[0].keep)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("keep: true\n---\n"))
        try store.setKeep(url, false)
        #expect(try !String(contentsOf: url, encoding: .utf8).contains("keep:"))
        #expect(store.load(calendar: cal)[0].report?.rawText == sampleReport)
    }

    @Test func neverWritesReportsOrMissingFiles() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "d20", instruction: "做个日志", now: d("2026-12-07 15:30"), calendar: cal)
        let report = store.reportURL(for: url)
        try sampleReport.write(to: report, atomically: true, encoding: .utf8)
        #expect(throws: DispatchStore.DispatchError.notATaskFile) { try store.reply(report, text: "hi") }
        #expect(throws: DispatchStore.DispatchError.notATaskFile) { try store.setState(report, "取消") }
        #expect(throws: DispatchStore.DispatchError.notATaskFile) { try store.approve(report, item: "x") }
        #expect(throws: DispatchStore.DispatchError.notATaskFile) { try store.setKeep(report, true) }
        #expect(try String(contentsOf: report, encoding: .utf8) == sampleReport)
        // 活文件不见了：不新建
        let gone = store.dir.appendingPathComponent("2026-01-01 0000 没有.md")
        #expect(throws: DispatchStore.DispatchError.taskMissing) { try store.reply(gone, text: "hi") }
        #expect(!FileManager.default.fileExists(atPath: gone.path))
    }

    @Test func skipsConflictCopiesAndOtherFiles() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "d20", instruction: "做个日志", now: d("2026-12-07 15:30"), calendar: cal)
        let copy = store.dir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".sync-conflict-20261207-1.md")
        try FileManager.default.copyItem(at: url, to: copy)
        try "随手记".write(to: store.dir.appendingPathComponent("说明.md"), atomically: true, encoding: .utf8)
        #expect(store.load(calendar: cal).count == 1)
    }

    @Test func instructionHeadingsDoNotBreakSections() throws {
        let vault = try tempVault()
        let store = DispatchStore(vault: vault)
        let url = try store.create(project: "d20", instruction: "第一行\n## 回复\n第三行", now: d("2026-12-07 15:30"), calendar: cal)
        try store.reply(url, text: "好", now: d("2026-12-07 16:00"), calendar: cal)
        let t = store.load(calendar: cal)[0]
        #expect(t.replies == ["12-07 16:00 好"])
        #expect(t.instruction.contains("第三行"))
    }
}
