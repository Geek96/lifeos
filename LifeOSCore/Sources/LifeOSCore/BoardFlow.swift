import Foundation

// 看板的“推进图”（v0.5.0）：`派活/推进/<名>.json`，一张图画一个项目的一个阶段，由总管的脚本写，App 只读。
// 文件里只写事实（步骤、谁做、要等谁、做到哪、估多久、真实日期）；能不能开工、关键路径、可选步骤、后面几步等着，都在这里算，不手填。
// 坏数据不丢：能画的照画，问题列在 `issues`；整份读不了时 `BoardFlow.problem` 写明原因。格式见 docs/board-v2-格式.md。

/// 一步的状态（文件里写的）
public enum FlowState: String, CaseIterable, Sendable {
    case todo = "没开始"
    case doing = "在做"
    case done = "做完"
    case dropped = "不做了"
}

/// 谁做
public enum FlowOwner: Equatable, Sendable {
    case you
    case agent
    /// 没写或认不出，带着原文
    case unknown(String)

    public init(text: String) {
        switch text.trimmingCharacters(in: .whitespaces) {
        case "你", "用户", "我": self = .you
        case "后台", "总管", "Claude", "Gemini", "agent": self = .agent
        case let other: self = .unknown(other)
        }
    }

    public var label: String {
        switch self {
        case .you: "你"
        case .agent: "后台"
        case .unknown(let s): s.isEmpty ? "没写谁做" : s
        }
    }
}

public struct FlowStep: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var goal = ""
    public var owner: FlowOwner
    /// 注明是哪个 agent（可选，只显示）
    public var agent = ""
    /// 必须等的前置
    public var after: [String] = []
    /// 有更好、没有也行的前置（虚线，不拦路）
    public var better: [String] = []
    public var doneWhen = ""
    public var state: FlowState
    /// 估计要干多少分钟（不含等人）；没估 = nil
    public var estimate: Int?
    public var start: Date?
    public var end: Date?
    /// 真有期限才写
    public var due: Date?
    /// 直接标的“可选”（一般不用写，会自己算）
    public var markedOptional = false
    /// 相关文件的 vault 相对路径（可选）
    public var link = ""
    public var note = ""
    /// 文件里这一步有认不出的状态 / 谁做：不判“能开工”
    public var isBroken = false

    public init(id: String, title: String, owner: FlowOwner, after: [String] = [], better: [String] = [],
                state: FlowState = .todo, estimate: Int? = nil) {
        self.id = id
        self.title = title
        self.owner = owner
        self.after = after
        self.better = better
        self.state = state
        self.estimate = estimate
    }

    public var isFinished: Bool { state == .done || state == .dropped }
}

/// 图里的一处问题。`blocking` = 影响能不能开工 / 关键路径的判断
public struct FlowIssue: Equatable, Sendable {
    public var text: String
    public var blocking: Bool
    public init(_ text: String, blocking: Bool = true) {
        self.text = text
        self.blocking = blocking
    }
}

public struct BoardFlow: Identifiable, Equatable, Sendable {
    /// 文件名去掉 .json
    public var id: String { name }
    public var name: String
    public var title: String
    /// 对应项目卡的 title
    public var project = ""
    public var goal = ""
    /// 在用 / 收起 / 完成
    public var status = "在用"
    public var updated: Date?
    public var updatedText = ""
    public var note = ""
    public var steps: [FlowStep] = []
    /// 解析时发现的问题（坏字段、重号……）
    public var parseIssues: [FlowIssue] = []
    /// 整份读不了的原因；nil = 读得了
    public var problem: String?

    public init(name: String, title: String, steps: [FlowStep] = [], problem: String? = nil) {
        self.name = name
        self.title = title
        self.steps = steps
        self.problem = problem
    }

    public var isActive: Bool { status == "在用" }
    /// 一张图最多认这么多步（再多手机上没法看，也防坏文件）
    public static let maxSteps = 200

    // MARK: 解析

    public static func parse(data: Data, name: String, calendar: Calendar = .current) -> BoardFlow {
        func bad(_ why: String) -> BoardFlow { BoardFlow(name: name, title: name, problem: why) }
        guard data.count < 2_000_000 else { return bad("文件太大了，不像推进图") }
        guard !data.isEmpty else { return bad("文件是空的（可能还没同步完）") }
        let any: Any
        do { any = try JSONSerialization.jsonObject(with: data) } catch {
            return bad("不是完整的 JSON（可能还没同步完，或者写坏了）")
        }
        guard let root = any as? [String: Any] else { return bad("最外层应该是 { … }") }
        let version = root["version"] as? Int ?? 1
        guard version == 1 else { return bad("格式是第 \(version) 版，这个 App 只认第 1 版，更新 App 试试") }

        var flow = BoardFlow(name: name, title: text(root["title"]).nonEmpty ?? name)
        flow.project = text(root["project"])
        flow.goal = text(root["goal"])
        flow.status = text(root["status"]).nonEmpty ?? "在用"
        flow.note = text(root["note"])
        flow.updatedText = text(root["updated"])
        flow.updated = DateText.parse(flow.updatedText, calendar: calendar)
        guard let raw = root["steps"] else { flow.problem = "没有 steps（步骤）"; return flow }
        guard let list = raw as? [Any] else { flow.problem = "steps 应该是 [ … ]"; return flow }
        guard list.count <= maxSteps else { flow.problem = "有 \(list.count) 步，太多了，拆成几张图再画"; return flow }

        var seen = Set<String>()
        for (i, item) in list.enumerated() {
            guard let d = item as? [String: Any] else {
                flow.parseIssues.append(FlowIssue("第 \(i + 1) 个步骤不是 { … }，没画"))
                continue
            }
            let id = text(d["id"])
            guard !id.isEmpty else {
                flow.parseIssues.append(FlowIssue("第 \(i + 1) 个步骤没有编号，没画"))
                continue
            }
            guard seen.insert(id).inserted else {
                flow.parseIssues.append(FlowIssue("有两步都是 \(id) 号，只画了第一个"))
                continue
            }
            var s = FlowStep(id: id, title: text(d["title"]), owner: FlowOwner(text: text(d["who"])), state: .todo)
            if s.title.isEmpty {
                s.title = "第 \(id) 步"
                flow.parseIssues.append(FlowIssue("\(id) 号没写名字", blocking: false))
            }
            if case .unknown(let w) = s.owner {
                s.isBroken = true
                flow.parseIssues.append(FlowIssue(w.isEmpty ? "\(s.label) 没写谁做" : "\(s.label) 的“谁做”写的是“\(w)”，不认识"))
            }
            let state = text(d["state"])
            if let known = FlowState(rawValue: state) {
                s.state = known
            } else {
                s.isBroken = true
                flow.parseIssues.append(FlowIssue(state.isEmpty ? "\(s.label) 没写状态" : "\(s.label) 的状态“\(state)”不认识"))
            }
            s.goal = text(d["goal"])
            s.agent = text(d["agent"])
            s.doneWhen = text(d["doneWhen"])
            s.link = text(d["link"])
            s.note = text(d["note"])
            s.markedOptional = d["optional"] as? Bool ?? false
            for (key, path) in [("after", \FlowStep.after), ("better", \FlowStep.better)] {
                guard let v = d[key], !(v is NSNull) else { continue }
                guard let arr = v as? [Any] else {
                    s.isBroken = true
                    flow.parseIssues.append(FlowIssue("\(s.label) 的 \(key) 应该是编号的列表"))
                    continue
                }
                var ids: [String] = []
                for x in arr.map(text) where !x.isEmpty && !ids.contains(x) { ids.append(x) }
                s[keyPath: path] = ids
            }
            if let v = d["minutes"], !(v is NSNull) {
                if let n = v as? NSNumber, !(v is Bool && CFGetTypeID(n) == CFBooleanGetTypeID()),
                   n.doubleValue.isFinite, n.doubleValue > 0, n.doubleValue < 1_000_000 {
                    s.estimate = max(1, Int(n.doubleValue.rounded()))
                } else {
                    flow.parseIssues.append(FlowIssue("\(s.label) 的估时看不懂，当没估", blocking: false))
                }
            }
            for (key, path) in [("start", \FlowStep.start), ("end", \FlowStep.end), ("due", \FlowStep.due)] {
                let t = text(d[key])
                guard !t.isEmpty else { continue }
                if let date = DateText.parse(t, calendar: calendar) { s[keyPath: path] = date }
                else { flow.parseIssues.append(FlowIssue("\(s.label) 的日期“\(t)”看不懂，当没写", blocking: false)) }
            }
            if let a = s.start, let b = s.end, b < a {
                flow.parseIssues.append(FlowIssue("\(s.label) 的完成早于开始，时间图里不画", blocking: false))
                s.start = nil
                s.end = nil
            }
            flow.steps.append(s)
        }
        return flow
    }

    /// 字符串或数字都当文字（编号可以写 5 也可以写 "5"）
    private static func text(_ v: Any?) -> String {
        switch v {
        case let s as String: s.trimmingCharacters(in: .whitespacesAndNewlines)
        case let n as NSNumber: n.stringValue
        default: ""
        }
    }
}

extension FlowStep {
    /// 提示里用的叫法：`5 号“定收录标准”`
    public var label: String { "\(id) 号“\(title)”" }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - 计算

/// 一步现在的处境（由前置算出来的）
public enum FlowPhase: String, CaseIterable, Sendable {
    case yours = "轮到你"
    case agentReady = "后台能做"
    case doing = "正在做"
    case waiting = "在等前面"
    case broken = "写得有问题"
    case done = "做完"
    case dropped = "不做了"
}

/// 一张图算好的结果
public struct FlowAnalysis: Sendable {
    public let flow: BoardFlow
    public let steps: [FlowStep]
    public let issues: [FlowIssue]
    public let phases: [FlowPhase]
    /// 没有它也能到终点（可选），图上画虚线
    public let optional: [Bool]
    /// 每步在第几层（0 起）；绕圈时去掉往回的线再算
    public let layers: [Int]
    /// 关键路径：没做完的里面，估时加起来最长的一串（步骤下标，从前到后）。算不出是空
    public let criticalPath: [Int]
    /// 关键路径加起来的分钟
    public let criticalMinutes: Int
    /// 关键路径没标的原因（标了就是 nil）
    public let criticalNote: String?
    /// 标了关键路径，但要留个心眼的地方：别的路上有没估时的、有一条一样长的
    public let criticalCaveats: [String]
    /// 每步后面还有几步（没做完的）必须等它
    public let blockedCount: [Int]
    /// 绕成圈的那几步（下标）
    public let cycle: [Int]
    /// 要画的线：`hard` = 必须等；`back` = 绕圈时往回的那条
    public let edges: [Edge]

    public struct Edge: Hashable, Sendable {
        public var from: Int
        public var to: Int
        public var hard: Bool
        public var back: Bool
    }

    private let index: [String: Int]

    public init(_ flow: BoardFlow) {
        self.flow = flow
        let steps = flow.steps
        self.steps = steps
        let n = steps.count
        let index = Dictionary(steps.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.index = index
        var issues = flow.parseIssues

        // 线：去掉指不到的；同一对又必须又可选时按必须
        var pre = [[Int]](repeating: [], count: n)
        var soft = [[Int]](repeating: [], count: n)
        var missing = [Bool](repeating: false, count: n)
        for (i, s) in steps.enumerated() {
            for a in s.after {
                if let j = index[a] { pre[i].append(j) }
                else { missing[i] = true; issues.append(FlowIssue("\(s.label) 要等 \(a) 号，但图里没有这一步")) }
            }
            for b in s.better {
                if let j = index[b] { if !pre[i].contains(j) { soft[i].append(j) } }
                else { issues.append(FlowIssue("\(s.label) 的可选前置 \(b) 号不在图里", blocking: false)) }
            }
        }

        // 找圈：不用递归的深搜，记下往回的线
        var next = [[(to: Int, hard: Bool)]](repeating: [], count: n)
        for i in 0..<n {
            for j in pre[i] { next[j].append((i, true)) }
            for j in soft[i] { next[j].append((i, false)) }
        }
        var color = [Int](repeating: 0, count: n)
        var back = Set<[Int]>()
        var cycle: [Int] = []
        var topo: [Int] = []
        for root in 0..<n where color[root] == 0 {
            var stack: [(node: Int, k: Int)] = [(root, 0)]
            color[root] = 1
            while let top = stack.last {
                if top.k < next[top.node].count {
                    stack[stack.count - 1].k += 1
                    let to = next[top.node][top.k].to
                    if color[to] == 0 {
                        color[to] = 1
                        stack.append((to, 0))
                    } else if color[to] == 1 {
                        back.insert([top.node, to])
                        if cycle.isEmpty, let p = stack.firstIndex(where: { $0.node == to }) { cycle = stack[p...].map(\.node) }
                    }
                } else {
                    color[top.node] = 2
                    topo.append(top.node)
                    stack.removeLast()
                }
            }
        }
        topo.reverse()
        self.cycle = cycle
        if !cycle.isEmpty {
            let names = (cycle + [cycle[0]]).map { steps[$0].id }.joined(separator: " → ")
            issues.append(FlowIssue(cycle.count == 1 ? "\(steps[cycle[0]].label) 写成了要等它自己" : "这几步绕成了圈，谁也开不了工：\(names)"))
        }
        var edges: [Edge] = []
        for i in 0..<n {
            edges += pre[i].map { Edge(from: $0, to: i, hard: true, back: back.contains([$0, i])) }
            edges += soft[i].map { Edge(from: $0, to: i, hard: false, back: back.contains([$0, i])) }
        }
        self.edges = edges

        // 层
        var layers = [Int](repeating: 0, count: n)
        for u in topo { for e in next[u] where !back.contains([u, e.to]) { layers[e.to] = max(layers[e.to], layers[u] + 1) } }
        self.layers = layers

        // 可选：终点 = 后面没有任何线、也没标可选的；顺着“必须”走不到终点的，就是没有也行
        var reaches = [Bool](repeating: false, count: n)
        for u in topo.reversed() {
            let out = next[u].filter { !back.contains([u, $0.to]) }
            // 后面那步“不做了”，前面没做完的就不用为它做了
            reaches[u] = (out.isEmpty && !steps[u].markedOptional)
                || out.contains { $0.hard && reaches[$0.to] && (steps[u].isFinished || steps[$0.to].state != .dropped) }
        }
        // 圈里的说不清，不标可选
        let optional = (0..<n).map { !reaches[$0] && !cycle.contains($0) }
        self.optional = optional
        for i in 0..<n where steps[i].markedOptional && reaches[i] {
            issues.append(FlowIssue("\(steps[i].label) 标了可选，可是后面有步骤必须等它，按必须算", blocking: false))
        }

        // 圈和圈后面的都不能判“能开工”（圈后面的本来就在等，状态自然是等）
        let inCycle = Set(cycle)
        phases = (0..<n).map { i in
            let s = steps[i]
            if s.isBroken || inCycle.contains(i) { return .broken }
            switch s.state {
            case .done: return .done
            case .dropped: return .dropped
            case .doing: return .doing
            case .todo:
                if missing[i] { return .broken }
                if !pre[i].allSatisfy({ steps[$0].isFinished && !steps[$0].isBroken }) { return .waiting }
                return s.owner == .you ? .yours : .agentReady
            }
        }
        for i in 0..<n where steps[i].state == .done {
            if let j = pre[i].first(where: { !steps[$0].isFinished }) {
                issues.append(FlowIssue("\(steps[i].label) 写着做完了，可它前面的 \(steps[j].label) 还没做完", blocking: false))
            }
        }

        // 后面还有几步等着（只算必须、没做完的）。遇到做完或不做了的就停：它后面的已经不等这一步了
        blockedCount = (0..<n).map { i in
            var seen = Set<Int>([i])
            var queue = [i]
            while let u = queue.popLast() {
                for e in next[u] where e.hard && !steps[e.to].isFinished && seen.insert(e.to).inserted { queue.append(e.to) }
            }
            return seen.count - 1
        }

        // 关键路径：没做完、不可选的步骤里最长的一串
        let open = (0..<n).filter { !steps[$0].isFinished && !optional[$0] }
        let estimated = open.filter { steps[$0].estimate != nil }
        var path: [Int] = []
        var total = 0
        var why: String?
        var caveats: [String] = []
        if n == 0 { why = "还没有步骤" }
        else if !cycle.isEmpty { why = "有步骤绕成了圈，关键路径算不出" }
        else if issues.contains(where: { $0.blocking }) { why = "图里有写得不对的地方，先不标关键路径" }
        else if open.isEmpty { why = "都做完了" }
        else if estimated.count * 5 < open.count * 4 { why = "还有 \(open.count - estimated.count) 步没估时间，先不标关键路径" }
        else {
            let openSet = Set(open)
            var best = [Int: Int]()
            var from = [Int: Int]()
            // 到这一步、一样是最长的走法有几条（只分“一条”和“不止一条”）
            var ways = [Int: Int]()
            for u in topo where openSet.contains(u) {
                var b = 0
                // 前面同样长时，取编号靠前的那条，结果固定
                for p in pre[u].sorted() where openSet.contains(p) && (best[p] ?? 0) > b { b = best[p]!; from[u] = p }
                best[u] = b + (steps[u].estimate ?? 0)
                ways[u] = b == 0 ? 1 : min(2, pre[u].filter { openSet.contains($0) && best[$0] == b }.reduce(0) { $0 + ways[$1]! })
            }
            if let last = open.max(by: { (best[$0] ?? 0, layers[$0], -$0) < (best[$1] ?? 0, layers[$1], -$1) }) {
                total = best[last] ?? 0
                var cur: Int? = last
                while let c = cur { path.append(c); cur = from[c] }
                path.reverse()
            }
            let missing = open.count - estimated.count
            if missing > 0 { caveats.append("有 \(missing) 步没估时，可能不准") }
            // 都估了时才说得清是不是一样长（没估的当 0，会把同一条路算成两条）
            else if open.filter({ best[$0] == total }).reduce(0, { $0 + ways[$1]! }) > 1 { caveats.append("还有一条一样长的，这里只标了一条") }
        }
        criticalPath = path
        criticalMinutes = total
        criticalNote = why
        criticalCaveats = caveats
        if n > 20 { issues.append(FlowIssue("这张图有 \(n) 步，超过 20 步不好看，建议拆开", blocking: false)) }
        self.issues = issues
    }

    public func step(_ id: String) -> Int? { index[id] }
    public var doneCount: Int { steps.filter(\.isFinished).count }
    public func indices(_ phase: FlowPhase) -> [Int] { phases.indices.filter { phases[$0] == phase } }
    public var criticalEdges: Set<[Int]> { Set(zip(criticalPath, criticalPath.dropFirst()).map { [$0, $1] }) }

    /// 还在等哪几步（必须等、没做完的）
    public func waitingFor(_ i: Int) -> [Int] {
        steps[i].after.compactMap { index[$0] }.filter { !steps[$0].isFinished }
    }

    /// 直接接在后面的步骤（必须等它的）
    public func followers(_ i: Int) -> [Int] {
        edges.filter { $0.from == i && $0.hard }.map(\.to)
    }

    /// 点一步时亮起来的：它自己、所有前因、所有后果
    public func related(to i: Int) -> Set<Int> {
        guard steps.indices.contains(i) else { return [] }
        var out: Set<Int> = [i]
        for forward in [true, false] {
            var seen: Set<Int> = [i]
            var queue = [i]
            while let u = queue.popLast() {
                for e in edges where (forward ? e.from : e.to) == u {
                    let v = forward ? e.to : e.from
                    if seen.insert(v).inserted { queue.append(v) }
                }
            }
            out.formUnion(seen)
        }
        return out
    }
}

// MARK: - 排版

/// 图的排版：第几行、横着在哪（点）。层太宽就折成几行；跨行的线走专门留的窄道，不压别的步骤。
public struct FlowLayout: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public var step: Int
        public var row: Int
        public var x: Double
        public var width: Double
    }
    public struct Point: Equatable, Sendable {
        public var row: Int
        public var x: Double
    }
    public struct Line: Equatable, Sendable {
        public var from: Int
        public var to: Int
        public var hard: Bool
        /// 从起点到终点经过的点（含两头）
        public var points: [Point]
    }

    public var nodes: [Node] = []
    public var lines: [Line] = []
    public var rowCount = 0

    /// - Parameters:
    ///   - width: 能用的宽度
    ///   - minNode: 一步（圆点加名字）至少多宽；决定一行放几个
    ///   - maxPerRow: 一行最多几个
    public static func make(_ a: FlowAnalysis, width: Double, minNode: Double, maxNode: Double, lane: Double = 12, maxPerRow: Int = 8) -> FlowLayout {
        let n = a.steps.count
        guard n > 0, width > 0 else { return FlowLayout() }
        let capacity = max(1, min(maxPerRow, Int(width / max(minNode, 1))))
        let edges = a.edges.filter { !$0.back && $0.from != $0.to }

        // 1. 每层按“做完的在前、挨着自己的前置”排，太宽就平均折成几行
        let depth = (a.layers.max() ?? 0) + 1
        var order = [Double](repeating: 0, count: n)
        var rowOf = [Int](repeating: 0, count: n)
        var row = 0
        for l in 0..<depth {
            let members = (0..<n).filter { a.layers[$0] == l }
            guard !members.isEmpty else { continue }
            func bary(_ v: Int) -> Double {
                let ps = edges.filter { $0.to == v }.map { order[$0.from] }
                return ps.isEmpty ? 0.5 : ps.reduce(0, +) / Double(ps.count)
            }
            let keyed = members.map { (v: $0, done: a.steps[$0].isFinished ? 0 : 1, b: bary($0)) }
                .sorted { ($0.done, $0.b, $0.v) < ($1.done, $1.b, $1.v) }
            let rows = (keyed.count + capacity - 1) / capacity
            var k = 0
            for r in 0..<rows {
                let size = keyed.count / rows + (r < keyed.count % rows ? 1 : 0)
                let chunk = keyed[k..<(k + size)].sorted { ($0.b, $0.v) < ($1.b, $1.v) }
                for (p, item) in chunk.enumerated() {
                    rowOf[item.v] = row
                    order[item.v] = (Double(p) + 0.5) / Double(size)
                }
                k += size
                row += 1
            }
        }
        let rowCount = row

        // 2. 跨行的线：同一个终点（或同一个起点）的并成一条窄道
        enum Item: Hashable { case step(Int), lane(row: Int, key: Int) }
        var longIn = [Int: Int](), longOut = [Int: Int]()
        for e in edges where rowOf[e.to] - rowOf[e.from] > 1 { longIn[e.to, default: 0] += 1; longOut[e.from, default: 0] += 1 }
        var rows = [[Item]](repeating: [], count: rowCount)
        for v in 0..<n { rows[rowOf[v]].append(.step(v)) }
        var routes: [[Item]] = []
        var laneSeen = Set<Item>()
        for e in edges {
            var route: [Item] = [.step(e.from)]
            if rowOf[e.to] - rowOf[e.from] > 1 {
                let key = longIn[e.to]! >= longOut[e.from]! ? e.to : -1 - e.from
                for r in (rowOf[e.from] + 1)..<rowOf[e.to] {
                    let item = Item.lane(row: r, key: key)
                    if laneSeen.insert(item).inserted { rows[r].append(item) }
                    route.append(item)
                }
            }
            route.append(.step(e.to))
            routes.append(route)
        }

        // 3. 上下来回几遍，把每行按邻居的平均位置排，减少交叉
        var up = [Item: [Item]](), down = [Item: [Item]]()
        for r in routes { for (p, q) in zip(r, r.dropFirst()) { down[p, default: []].append(q); up[q, default: []].append(p) } }
        var pos = [Item: Double]()
        func place(_ r: Int) { for (i, it) in rows[r].enumerated() { pos[it] = (Double(i) + 0.5) / Double(rows[r].count) } }
        for r in 0..<rowCount {
            rows[r].sort { x, y in rank(x) < rank(y) }
            place(r)
        }
        func rank(_ i: Item) -> Double {
            switch i { case .step(let v): order[v]; case .lane(_, let k): k >= 0 ? order[k] : order[-1 - k] }
        }
        func sweep(_ range: [Int], _ near: [Item: [Item]]) {
            for r in range {
                let scored = rows[r].enumerated().map { (i, it) -> (Double, Int, Item) in
                    let ns = near[it] ?? []
                    return (ns.isEmpty ? pos[it]! : ns.reduce(0) { $0 + pos[$1]! } / Double(ns.count), i, it)
                }
                rows[r] = scored.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
                place(r)
            }
        }
        for _ in 0..<4 {
            sweep(Array(0..<rowCount), up)
            sweep(Array((0..<rowCount).reversed()), down)
        }
        sweep(Array(0..<rowCount), up)

        // 4. 横坐标：窄道给固定宽，步骤平分剩下的，余下的当间隔
        var out = FlowLayout()
        out.rowCount = rowCount
        var xs = [Item: Double]()
        for r in 0..<rowCount {
            let steps = rows[r].filter { if case .step = $0 { true } else { false } }.count
            let lanes = rows[r].count - steps
            let laneW = lanes == 0 ? 0 : min(lane, width * 0.4 / Double(lanes))
            let nodeW = steps == 0 ? 0 : min(maxNode, (width - Double(lanes) * laneW) / Double(steps))
            let gap = max(0, width - Double(steps) * nodeW - Double(lanes) * laneW) / Double(rows[r].count + 1)
            var x = gap
            for it in rows[r] {
                if case .step(let v) = it {
                    xs[it] = x + nodeW / 2
                    out.nodes.append(Node(step: v, row: r, x: x + nodeW / 2, width: nodeW))
                    x += nodeW + gap
                } else {
                    xs[it] = x + laneW / 2
                    x += laneW + gap
                }
            }
        }
        for (e, route) in zip(edges, routes) {
            let points = zip(route, rowOf[e.from]...).map { Point(row: $1, x: xs[$0]!) }
            out.lines.append(Line(from: e.from, to: e.to, hard: e.hard, points: points))
        }
        return out
    }
}

// MARK: - 时间（甘特图）

/// 时间图的一行：只有文件里真写了日期的步骤才有
public struct FlowBar: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// 开始、完成都有
        case span
        /// 开始了还没完：画到今天
        case ongoing
        /// 只知道哪天做完
        case finishedOn
        /// 只知道哪天开始（没在做、也没做完：计划的开始）
        case planned
        /// 只有期限
        case dueOnly
    }
    public var id: Int { step }
    public var step: Int
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var due: Date?
}

extension FlowAnalysis {
    /// 有日期的步骤，按开始排；没日期的一律不编
    public func bars(now: Date) -> [FlowBar] {
        steps.indices.compactMap { i -> FlowBar? in
            let s = steps[i]
            switch (s.start, s.end) {
            case (let a?, let b?): return FlowBar(step: i, kind: .span, start: a, end: b, due: s.due)
            case (let a?, nil):
                if s.state == .doing { return FlowBar(step: i, kind: .ongoing, start: a, end: max(a, now), due: s.due) }
                return FlowBar(step: i, kind: .planned, start: a, end: a, due: s.due)
            case (nil, let b?): return FlowBar(step: i, kind: .finishedOn, start: b, end: b, due: s.due)
            case (nil, nil): return s.due.map { FlowBar(step: i, kind: .dueOnly, start: $0, end: $0, due: $0) }
            }
        }
        .sorted { ($0.start, $0.end, $0.step) < ($1.start, $1.end, $1.step) }
    }

    public func undated(now: Date) -> [Int] {
        let dated = Set(bars(now: now).map(\.step))
        return steps.indices.filter { !dated.contains($0) }
    }
}

extension BoardStore {
    public var flowsDir: URL { vault.appendingPathComponent("派活/推进") }

    /// 所有推进图（在用的在前，再按更新时间新的在前）。读不了的也返回，`problem` 写着原因
    public func loadFlows(calendar: Calendar = .current) -> [BoardFlow] {
        Self.files(in: flowsDir, ext: "json").map { url in
            let name = url.deletingPathExtension().lastPathComponent
            guard let data = try? Data(contentsOf: url) else { return BoardFlow(name: name, title: name, problem: "文件打不开（可能还没下载到这台设备）") }
            return BoardFlow.parse(data: data, name: name, calendar: calendar)
        }
        .sorted { a, b in
            if a.isActive != b.isActive { return a.isActive }
            let x = a.updated ?? .distantPast, y = b.updated ?? .distantPast
            return x != y ? x > y : a.name < b.name
        }
    }
}
