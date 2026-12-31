import Foundation

// 推进图的总览：每张图一份摘要、怎么排、哪些折起来。纯计算；处境都用 FlowAnalysis 算好的，不另算一套。

/// 进度条的一段。做完、在做、轮到谁……和图里的圆点同一套说法
public struct FlowSegment: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case done = "做完"
        /// 你正在做的（状态写了“在做”、谁做是你）
        case doingYou = "你在做"
        case doing = "后台在做"
        case yours = "轮到你"
        case agentReady = "后台能做"
        case broken = "有问题"
        case waiting = "在等前面"
    }
    public var kind: Kind
    public var count: Int
}

extension FlowAnalysis {
    /// 进度条从左到右的几段，只留有步骤的；加起来等于总步数（“不做了”的算在做完里，和 `doneCount` 一致）
    public var segments: [FlowSegment] {
        let kinds = steps.indices.map { i -> FlowSegment.Kind in
            switch phases[i] {
            case .done, .dropped: .done
            case .doing: steps[i].owner == .you ? .doingYou : .doing
            case .yours: .yours
            case .agentReady: .agentReady
            case .broken: .broken
            case .waiting: .waiting
            }
        }
        return FlowSegment.Kind.allCases.compactMap { k in
            let n = kinds.filter { $0 == k }.count
            return n > 0 ? FlowSegment(kind: k, count: n) : nil
        }
    }
}

/// 总览里的一张卡
public struct FlowSummary: Identifiable, Equatable, Sendable {
    /// 排在哪一组，小的在前
    public enum Group: Int, Comparable, Sendable {
        case yours, doing, other, folded
        public static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: String { name }
    public var name: String
    public var title: String
    public var goal: String
    public var group: Group
    /// 折起来的原因：做完了 / 收起 / 文件里写的别的状态；没折是 nil
    public var foldedWhy: String?
    public var segments: [FlowSegment]
    public var done: Int
    public var total: Int
    /// 轮到你的步骤名（文件里的顺序）
    public var yours: [String]
    /// 正在做的步骤名，你在做的在前
    public var doing: [String]
    public var updated: Date?
    /// 项目卡有新进展，图好几天没更新
    public var stale: Bool
    /// 整张画不出来的原因
    public var problem: String?
    /// 图里有写得不对、影响判断的地方
    public var hasBlockingIssue: Bool

    public func count(_ kind: FlowSegment.Kind) -> Int { segments.first { $0.kind == kind }?.count ?? 0 }

    public init(_ flow: BoardFlow, stale: Bool = false) {
        let a = FlowAnalysis(flow)
        name = flow.name
        title = flow.title
        goal = flow.goal
        segments = a.segments
        done = a.doneCount
        total = a.steps.count
        yours = a.indices(.yours).map { a.steps[$0].title }
        let active = a.indices(.doing)
        doing = (active.filter { a.steps[$0].owner == .you } + active.filter { a.steps[$0].owner != .you }).map { a.steps[$0].title }
        updated = flow.updated
        self.stale = stale
        problem = flow.problem
        hasBlockingIssue = a.issues.contains(where: \.blocking)
        // 读不了的不折：折起来就没人发现它坏了
        if flow.problem != nil { foldedWhy = nil }
        else if total > 0, done == total { foldedWhy = "做完了" }
        else { foldedWhy = flow.isActive ? nil : flow.status }
        group = foldedWhy != nil ? .folded : !yours.isEmpty ? .yours : !doing.isEmpty ? .doing : .other
    }
}

public struct FlowOverview: Equatable, Sendable {
    /// 摆在外面的：轮到你的 → 有在做的 → 别的；同一组里更新晚的在前
    public var open: [FlowSummary] = []
    /// 做完的、收起的
    public var folded: [FlowSummary] = []
    /// 上一张 / 下一张按这个顺序走
    public var all: [FlowSummary] { open + folded }

    public static func build(flows: [BoardFlow], projects: [BoardProject] = [], now: Date, calendar: Calendar) -> FlowOverview {
        let list = flows.map { f in
            FlowSummary(f, stale: projects.contains { $0.title == f.project && ProjectPulse.make($0, flows: [f], now: now, calendar: calendar).flowStale })
        }
        .sorted { a, b in
            if a.group != b.group { return a.group < b.group }
            let x = a.updated ?? .distantPast, y = b.updated ?? .distantPast
            return x != y ? x > y : a.name < b.name
        }
        return FlowOverview(open: list.filter { $0.group != .folded }, folded: list.filter { $0.group == .folded })
    }

    /// 前后各是哪张；到头是 nil
    public func neighbors(of name: String) -> (previous: FlowSummary?, next: FlowSummary?) {
        let list = all
        guard let i = list.firstIndex(where: { $0.name == name }) else { return (nil, nil) }
        return (i > 0 ? list[i - 1] : nil, i + 1 < list.count ? list[i + 1] : nil)
    }
}
