import Foundation
import Testing
@testable import LifeOSCore

// 推进图总览：摘要、排序、折叠、前后张

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return c
}()
private func at(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }
private let now = at("2026-12-26 21:36")

private func step(_ id: Int, _ who: FlowOwner = .agent, _ state: FlowState = .todo, after: [Int] = []) -> FlowStep {
    FlowStep(id: "\(id)", title: "步\(id)", owner: who, after: after.map(String.init), state: state)
}
private func flow(_ name: String, _ steps: [FlowStep], updated: String? = nil, status: String = "在用", problem: String? = nil) -> BoardFlow {
    var f = BoardFlow(name: name, title: "图" + name, steps: steps, problem: problem)
    f.updated = updated.map(at)
    f.status = status
    return f
}
private func build(_ flows: [BoardFlow]) -> FlowOverview { FlowOverview.build(flows: flows, now: now, calendar: cal) }

@Suite struct BoardFlowOverviewTests {
    @Test func segmentsAddUpAndKeepOrder() {
        let a = FlowAnalysis(flow("a", [
            step(1, .agent, .done), step(2, .agent, .dropped), step(3, .you, .doing), step(4, .agent, .doing),
            step(5, .you), step(6), step(7, .agent, after: [6]), step(8, .agent, after: [99]),
        ]))
        #expect(a.segments == [.init(kind: .done, count: 2), .init(kind: .doingYou, count: 1), .init(kind: .doing, count: 1), .init(kind: .yours, count: 1),
                               .init(kind: .agentReady, count: 1), .init(kind: .broken, count: 1), .init(kind: .waiting, count: 1)])
        #expect(a.segments.reduce(0) { $0 + $1.count } == a.steps.count)
        #expect(FlowAnalysis(flow("空", [])).segments.isEmpty)
    }

    @Test func summaryNamesAndCounts() {
        let s = FlowSummary(flow("a", [step(1, .agent, .done), step(2, .agent, .doing), step(3, .you, .doing), step(4, .you), step(5, .you, after: [4])]))
        #expect(s.done == 1 && s.total == 5)
        #expect(s.yours == ["步4"])                 // 还在等的 5 号不算轮到你
        #expect(s.doing == ["步3", "步2"])          // 你在做的在前
        #expect(s.count(.waiting) == 1 && s.count(.agentReady) == 0)
        #expect(s.group == .yours && s.foldedWhy == nil && !s.hasBlockingIssue)
    }

    @Test func orderIsYoursThenDoingThenRestByUpdate() {
        let o = build([
            flow("别的新", [step(1)], updated: "2026-12-26 20:00"),
            flow("在做旧", [step(1, .agent, .doing)], updated: "2026-12-20"),
            flow("在做新", [step(1, .agent, .doing)], updated: "2026-12-25"),
            flow("轮到你旧", [step(1, .you)], updated: "2026-12-01"),
            flow("没写时间", [step(1, .you), step(2, .agent, .doing)]),
            flow("b同时", [step(1)], updated: "2026-12-10"),
            flow("a同时", [step(1)], updated: "2026-12-10"),
        ])
        #expect(o.open.map(\.name) == ["轮到你旧", "没写时间", "在做新", "在做旧", "别的新", "a同时", "b同时"])
        #expect(o.folded.isEmpty)
    }

    @Test func finishedAndShelvedAreFolded() {
        let o = build([
            flow("收起的", [step(1, .you)], updated: "2026-12-20", status: "收起"),
            flow("步骤都完了", [step(1, .agent, .done), step(2, .agent, .dropped)], updated: "2026-12-25"),
            flow("完成", [step(1)], updated: "2026-12-10", status: "完成"),
            flow("还没步骤", []),
        ])
        #expect(o.open.map(\.name) == ["还没步骤"])
        #expect(o.folded.map(\.name) == ["步骤都完了", "收起的", "完成"])
        #expect(o.folded.map(\.foldedWhy) == ["做完了", "收起", "完成"])
    }

    @Test func brokenFilesStayVisible() {
        let o = build([
            flow("读不了", [], status: "收起", problem: "文件是空的"),
            flow("指错了", [step(1, .agent, after: [9])], updated: "2026-12-25"),
        ])
        #expect(o.open.map(\.name) == ["指错了", "读不了"])
        #expect(o.open[0].hasBlockingIssue && o.open[0].count(.broken) == 1)
        #expect(o.open[1].problem == "文件是空的" && o.open[1].group == .other)
    }

    @Test func staleComesFromProjectCard() {
        let p = BoardProject.parse(text: "---\ntype: project-board\ntitle: P\nstatus: 进行中\n---\n## 进展记录\n- 2026-12-26 有新进展\n",
                                   fileURL: URL(fileURLWithPath: "/v/派活/项目/P.md"))!
        var old = flow("旧", [step(1)], updated: "2026-12-20"), fresh = flow("新", [step(1)], updated: "2026-12-26")
        old.project = "P"; fresh.project = "P"
        // 同一个项目两张图，各看各的
        let o = FlowOverview.build(flows: [fresh, old], projects: [p], now: now, calendar: cal)
        #expect(o.open.map(\.stale) == [false, true])
    }

    @Test func neighborsFollowTheListIncludingFolded() {
        let o = build([flow("一", [step(1, .you)]), flow("二", [step(1)]), flow("三", [step(1)], status: "收起")])
        #expect(o.neighbors(of: "一").previous == nil && o.neighbors(of: "一").next?.name == "二")
        #expect(o.neighbors(of: "二").previous?.name == "一" && o.neighbors(of: "二").next?.name == "三")
        #expect(o.neighbors(of: "三").next == nil)
        #expect(o.neighbors(of: "没有").previous == nil && o.neighbors(of: "没有").next == nil)
    }
}
