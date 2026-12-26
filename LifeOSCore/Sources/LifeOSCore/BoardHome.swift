import Foundation

// 看板首页（v0.5.0）：把项目卡、决策卡、推进图、长文合成“现在要干什么”。只读，纯计算。
// 待办的标记写在那一行里（`〔…〕`），没标的旧写法照样认，归到“其余”。格式见 docs/board-v2-格式.md。

/// 待办的大小
public enum TodoSize: String, CaseIterable, Sendable {
    case quick = "⚡"
    case short = "✍️"
    case deep = "🧠"
    case blocked = "⏳"

    public var label: String {
        switch self {
        case .quick: "一分钟内"
        case .short: "十分钟左右"
        case .deep: "要坐下来做"
        case .blocked: "现在还做不了"
        }
    }
}

/// 指到推进图的某一步：`登封上线#6`
public struct FlowRef: Hashable, Sendable {
    public var flow: String
    public var step: String
}

/// 项目卡 `## 要你做的` 里没勾的一行
public struct BoardTodo: Identifiable, Equatable, Sendable {
    public var id: String { "\(project)|\(ordinal)|\(raw)" }
    /// 在这张卡里是第几条（同一句话写了两遍时也分得开）
    public var ordinal = 0
    /// 去掉勾选框的原文
    public var raw: String
    public var project: String
    public var projectID: String
    public var size: TodoSize?
    /// 去掉标记和大小以后的 Markdown（链接还在）
    public var markdown: String
    /// 一眼看的标题和补充（纯文字，没有链接语法）
    public var title: String
    public var detail: String
    /// 时限；只写日期的算当天最后一刻，`deadlineHasTime` 为假
    public var deadline: Date?
    public var deadlineHasTime = false
    /// 写了时限可是看不懂，原样留着提示
    public var badDeadline: String?
    /// 标了“等你”或“挡着”
    public var waitsOnUser = false
    public var refs: [FlowRef] = []
    /// “挡着”写得不对的地方（没写编号、图里没有这一步），界面上提示
    public var refProblems: [String] = []
    public var minutes: Int?

    /// 花多久的说法：标了分钟用分钟，没标看大小
    public var effortLabel: String? {
        if let minutes { return "约 \(minutes) 分钟" }
        return size?.label
    }

    public static func parse(_ raw: String, project: String, projectID: String, calendar: Calendar = .current) -> BoardTodo {
        var t = BoardTodo(raw: raw, project: project, projectID: projectID, size: nil, markdown: "", title: "", detail: "")
        var rest = ""
        var cursor = raw.startIndex
        // 标记：`〔…〕`；认不出的（比如正文里本来就有的括号）原样留着
        while let open = raw[cursor...].firstIndex(of: "〔"), let close = raw[open...].firstIndex(of: "〕") {
            let inner = raw[raw.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            rest += raw[cursor..<open]
            if !t.apply(tag: inner, calendar: calendar) { rest += raw[open...close] }
            cursor = raw.index(after: close)
        }
        rest += raw[cursor...]
        rest = rest.trimmingCharacters(in: .whitespaces)
        for s in TodoSize.allCases {
            // ✍️ 带不带变体选择符都认
            let bare = s.rawValue.unicodeScalars.first.map { String(Character($0)) } ?? s.rawValue
            if let p = [s.rawValue, bare].first(where: { rest.hasPrefix($0) }) {
                t.size = s
                rest = String(rest.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        t.markdown = rest
        (t.title, t.detail) = PlainText.headline(rest)
        return t
    }

    /// 认一个标记；不认识返回 false
    private mutating func apply(tag: String, calendar: Calendar) -> Bool {
        if tag == "等你" { waitsOnUser = true; return true }
        if tag.hasPrefix("时限") {
            var v = tag.dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: " ：:"))
            for tail in ["之前", "前"] where v.hasSuffix(tail) { v = String(v.dropLast(tail.count)).trimmingCharacters(in: .whitespaces) }
            guard let d = DateText.parse(v, calendar: calendar) else { badDeadline = v; return true }
            deadlineHasTime = DateText.hasTime(v)
            deadline = deadlineHasTime ? d : calendar.date(byAdding: DateComponents(day: 1, second: -1), to: calendar.startOfDay(for: d))
            return true
        }
        if tag.hasPrefix("挡着") {
            waitsOnUser = true
            let v = tag.dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: " ：:"))
            for part in v.split(whereSeparator: { "、,，".contains($0) }) {
                guard let h = part.lastIndex(of: "#"), part.index(after: h) < part.endIndex else {
                    refProblems.append("“挡着 \(part.trimmingCharacters(in: .whitespaces))”没写是第几步")
                    continue
                }
                let f = part[..<h].trimmingCharacters(in: .whitespaces), s = part[part.index(after: h)...].trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { refs.append(FlowRef(flow: f.isEmpty ? (refs.last?.flow ?? "") : f, step: s)) }
            }
            if v.isEmpty { refProblems.append("“挡着”后面没写是哪张图的第几步") }
            return true
        }
        if tag.hasSuffix("分钟"), let n = Int(tag.dropLast(2).trimmingCharacters(in: .whitespaces)), n > 0, n < 10_000 { minutes = n; return true }
        return false
    }

    /// 对一遍“挡着”指的步骤在不在；不在的写进 `refProblems`
    public func checked(against flows: [BoardFlow]) -> BoardTodo {
        var t = self
        for r in refs {
            guard let f = flows.first(where: { $0.name == r.flow }) else {
                t.refProblems.append(r.flow.isEmpty ? "“挡着 #\(r.step)”没写是哪张图" : "没有叫“\(r.flow)”的推进图")
                continue
            }
            if f.problem != nil { t.refProblems.append("推进图“\(r.flow)”读不了") }
            else if !f.steps.contains(where: { $0.id == r.step }) { t.refProblems.append("“\(r.flow)”里没有 \(r.step) 号") }
        }
        return t
    }

    /// 一张项目卡里没勾的待办（`- [ ] …`）
    public static func open(in project: BoardProject, calendar: Calendar = .current) -> [BoardTodo] {
        guard !project.isTodoSummary else { return [] }
        let lines = ProjectSection.lines("要你做的", in: project.body)
        return DispatchSections.listLines(lines).compactMap(DispatchSections.checkbox).filter { !$0.checked }
            .enumerated().map { i, box in
                var t = BoardTodo.parse(box.text, project: project.title, projectID: project.id, calendar: calendar)
                t.ordinal = i
                return t
            }
    }
}

/// 把一行 Markdown 变成一眼能看的文字
public enum PlainText {
    /// 链接只留文字，去掉加粗、行内代码的符号
    public static func strip(_ s: String) -> String {
        var out = ""
        var cursor = s.startIndex
        for t in DraftLinks.linkTargets(in: s) {
            // `[文字](目标)`：从目标往回找配对的 `[`
            guard t.range.lowerBound > s.startIndex else { continue }
            let paren = s.index(before: t.range.lowerBound)
            guard paren > cursor else { continue }
            let bracket = s.index(before: paren)
            guard let open = s[cursor..<bracket].lastIndex(of: "[") else { continue }
            var head = s[cursor..<open]
            if head.hasSuffix("!") { head = head.dropLast() }
            out += head + s[s.index(after: open)..<bracket]
            cursor = t.range.upperBound < s.endIndex ? s.index(after: t.range.upperBound) : s.endIndex
        }
        out += s[cursor...]
        return out.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 第一处停顿前当标题，后面当补充。括号里的停顿不算；太短的（不到 4 个字）并到下一处；
    /// 标题还是太长（超过 28 个字）就把括号里的话也挪到补充里；结尾孤零零的“，回”去掉
    public static func headline(_ markdown: String) -> (title: String, detail: String) {
        let s = strip(markdown)
        var title = s, detail = ""
        var depth = 0
        var firstParen: String.Index?
        for (count, i) in s.indices.enumerated() {
            let c = s[i]
            if "（(“《「".contains(c) {
                if depth == 0, count >= 4, firstParen == nil, c == "（" || c == "(" { firstParen = i }
                depth += 1
            } else if "）)”》」".contains(c) { depth = max(0, depth - 1) }
            else if depth == 0, count >= 4, "：；。".contains(c) {
                title = String(s[..<i])
                detail = s[s.index(after: i)...].trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if title.count > 28, let p = firstParen, p < s.index(s.startIndex, offsetBy: title.count) {
            detail = String(s[p...])
            title = String(s[..<p])
        }
        if title.hasSuffix("，回"), !detail.isEmpty { title.removeLast(2) }
        return (title.trimmingCharacters(in: .whitespaces), detail)
    }

    /// 第一句
    public static func firstSentence(_ markdown: String) -> String {
        let s = strip(markdown)
        guard let i = s.firstIndex(of: "。") else { return s }
        return String(s[..<i])
    }
}

/// 进展记录里的一条
public struct ProgressEntry: Equatable, Sendable {
    public var day: Date
    public var text: String

    /// `- 2026-12-26 下午 做了什么`；日期后面的“夜 / 下午 / 12:30”这类时间词不放进文字
    public static func parse(_ line: String, calendar: Calendar = .current) -> ProgressEntry? {
        guard let day = day(line, calendar: calendar) else { return nil }
        var rest = line.dropFirst(10)
        while true {
            rest = rest.drop { " ·：:，,".contains($0) }
            // 后面紧跟空格或标点的才是时间词（“晚饭后…”的“晚”不算）
            let word = rest.prefix { !" \t：，,·".contains($0) }
            guard Self.timeWords.contains(String(word)) || word.wholeMatch(of: Self.clock) != nil else { break }
            rest = rest.dropFirst(word.count)
        }
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : ProgressEntry(day: calendar.startOfDay(for: day), text: text)
    }

    private static let timeWords: Set<String> = ["凌晨", "清早", "早上", "上午", "中午", "下午", "傍晚", "晚上", "深夜", "晚", "夜"]
    nonisolated(unsafe) private static let clock = try! Regex(#"\d{1,2}:\d{2}"#)

    /// 行首的 `2026-12-26`。一张卡几百条，不走 DateFormatter（慢一个数量级）；不存在的日期（2026-02-30）返回 nil
    static func day(_ line: some StringProtocol, calendar: Calendar) -> Date? {
        let b = Array(line.utf8.prefix(10))
        guard b.count == 10, b[4] == 45, b[7] == 45 else { return nil }
        func number(_ r: Range<Int>) -> Int? {
            var n = 0
            for i in r { guard (48...57).contains(b[i]) else { return nil }; n = n * 10 + Int(b[i] - 48) }
            return n
        }
        guard let y = number(0..<4), let m = number(5..<7), let d = number(8..<10), (1...12).contains(m), (1...31).contains(d) else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)), gregorian.component(.day, from: date) == d else { return nil }
        return date
    }

    /// 一张卡 `## 进展记录` 里的所有条目，按文件里的顺序（新的在上）
    public static func all(in project: BoardProject, calendar: Calendar = .current) -> [ProgressEntry] {
        // 只要顶格的 `- `，缩进的是上一条的补充
        ProjectSection.lines("进展记录", in: project.body)
            .filter { $0.hasPrefix("- ") }
            .compactMap { parse(String($0.dropFirst(2)).trimmingCharacters(in: .whitespaces), calendar: calendar) }
    }
}

/// 首页“项目”里的一行
public struct ProjectPulse: Identifiable, Equatable, Sendable {
    public var id: String { project.id }
    public var project: BoardProject
    /// 最新一句；没有进展记录时用 summary
    public var latest: String
    public var latestDay: Date?
    /// 最近 7 天（旧的在前，最后一个是今天）哪天有进展
    public var days: [Bool]
    /// 对应的在用的推进图
    public var flowName: String?
    public var flowDone = 0
    public var flowTotal = 0
    /// 卡片有新进展、图却三天以上没更新
    public var flowStale = false

    public var isMoving: Bool { days.contains(true) }

    public static func make(_ p: BoardProject, flows: [BoardFlow], now: Date, calendar: Calendar) -> ProjectPulse {
        let entries = ProgressEntry.all(in: p, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        // 日期写到以后的不算最新
        let past = entries.filter { $0.day <= today }
        // 同一天取文件里靠上的（新的写在上面）
        let latest = past.enumerated().max { ($0.element.day, -$0.offset) < ($1.element.day, -$1.offset) }?.element
        let on = Set(past.map(\.day))
        let days = (0..<7).reversed().map { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { on.contains(calendar.startOfDay(for: $0)) } ?? false
        }
        var out = ProjectPulse(project: p, latest: latest.map { PlainText.firstSentence($0.text) } ?? PlainText.strip(p.summary),
                               latestDay: latest?.day, days: days)
        if let f = flows.first(where: { $0.project == p.title && $0.isActive && $0.problem == nil && !$0.steps.isEmpty }) {
            out.flowName = f.name
            out.flowDone = f.steps.filter(\.isFinished).count
            out.flowTotal = f.steps.count
            if let l = latest?.day, let u = f.updated {
                out.flowStale = (calendar.dateComponents([.day], from: calendar.startOfDay(for: u), to: l).day ?? 0) >= 3
            }
        }
        return out
    }
}

/// “等你一句话”里的一条
public struct WaitingEntry: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case todo(BoardTodo)
        case decision(BoardDecision)
        /// 推进图里轮到你的一步（没有别的待办说到它时才列）
        case step(flow: String, id: String)
    }
    public var id: String
    public var source: Source
    public var title: String
    public var detail: String
    public var project: String
    public var effort: String?
    /// 后面几步等着它
    public var blocks: Int
}

public struct BoardHome: Equatable, Sendable {
    /// 有时限、还没过的，最近的在前；最多 `timedLimit` 条
    public var timed: [BoardTodo] = []
    /// 过了时限还没勾掉的
    public var expired: [BoardTodo] = []
    /// 时限写得看不懂的，单独露出来让人改
    public var unclear: [BoardTodo] = []
    /// 等你一句话的前几件
    public var waiting: [WaitingEntry] = []
    /// 等你一句话、首页先不展开的（待办、决策卡、轮到你的步骤都可能在里面）
    public var waitingMore: [WaitingEntry] = []
    /// 其余，按项目分组（放不下的有时限的也在这里，排最前）
    public var rest: [BoardTodo] = []
    public var moving: [ProjectPulse] = []
    public var quiet: [ProjectPulse] = []

    public static let timedLimit = 5
    public static let waitingLimit = 5

    /// 一共几件急的或等你的（左栏的数字）：有时限的、时限没写清的、等你一句话的，包括没展开的
    public var attentionCount: Int { timed.count + unclear.count + waiting.count + waitingMore.count + rest.filter { $0.deadline != nil }.count }

    public static func build(projects: [BoardProject], decisions: [BoardDecision], flows: [BoardFlow],
                             now: Date, calendar: Calendar = .current) -> BoardHome {
        var home = BoardHome()
        let todos = projects.flatMap { BoardTodo.open(in: $0, calendar: calendar) }.map { $0.checked(against: flows) }
        home.unclear = todos.filter { $0.deadline == nil && $0.badDeadline != nil }
        let withDeadline = todos.filter { $0.deadline != nil }.enumerated()
            .sorted { ($0.element.deadline!, $0.offset) < ($1.element.deadline!, $1.offset) }.map(\.element)
        let ahead = withDeadline.filter { $0.deadline! >= now }
        home.expired = withDeadline.filter { $0.deadline! < now }
        home.timed = Array(ahead.prefix(timedLimit))

        let active = flows.filter { $0.isActive && $0.problem == nil }.map(FlowAnalysis.init)
        let byName = Dictionary(active.map { ($0.flow.name, $0) }, uniquingKeysWith: { a, _ in a })
        var covered = Set<FlowRef>()
        /// 说到的步骤后面有几步等着：说的是“你”的那步，数它后面的；说的是被挡住的那步，连它自己算上
        func blocks(_ t: BoardTodo) -> Int {
            t.refs.map { r -> Int in
                // 可选的步骤不挡事
                guard let a = byName[r.flow], let i = a.step(r.step), !a.steps[i].isFinished, !a.optional[i] else { return 0 }
                return a.steps[i].owner == .you ? a.blockedCount[i] : a.blockedCount[i] + 1
            }.max() ?? 0
        }
        for t in todos {
            for r in t.refs {
                covered.insert(r)
                guard let a = byName[r.flow], let i = a.step(r.step) else { continue }
                // 写的是被挡住的那步时，它前面轮到你的那步就不再单列
                for p in a.waitingFor(i) where a.phases[p] == .yours { covered.insert(FlowRef(flow: r.flow, step: a.steps[p].id)) }
            }
        }

        let shown = Set((home.timed + home.unclear).map(\.id))
        var waiting: [WaitingEntry] = todos
            .filter { $0.waitsOnUser && $0.size != .blocked && !shown.contains($0.id) && ($0.deadline.map { $0 >= now } ?? true) }
            .map { WaitingEntry(id: "todo:" + $0.id, source: .todo($0), title: $0.title, detail: $0.detail, project: $0.project,
                                effort: $0.effortLabel, blocks: blocks($0)) }
        waiting += decisions.filter { $0.isPending && !$0.isAnswered }.map {
            WaitingEntry(id: "decision:" + $0.id, source: .decision($0), title: $0.title,
                         detail: PlainText.firstSentence((DispatchSections.split($0.body)["总管建议"] ?? []).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""),
                         project: $0.project, effort: $0.effort.hint, blocks: 0)
        }
        for a in active {
            for i in a.indices(.yours) where !a.optional[i] && !covered.contains(FlowRef(flow: a.flow.name, step: a.steps[i].id)) {
                let s = a.steps[i]
                waiting.append(WaitingEntry(id: "step:\(a.flow.name)#\(s.id)", source: .step(flow: a.flow.name, id: s.id), title: s.title,
                                            detail: s.goal, project: a.flow.title, effort: s.estimate.map { "约 \(StepDuration.text($0))" }, blocks: a.blockedCount[i]))
            }
        }
        // 挡得多的在前，其余保持原来的顺序
        waiting = waiting.enumerated().sorted { ($1.element.blocks, $0.offset) < ($0.element.blocks, $1.offset) }.map(\.element)
        home.waiting = Array(waiting.prefix(waitingLimit))
        home.waitingMore = Array(waiting.dropFirst(waitingLimit))

        // 上面没有的待办都在“其余”，一条不丢
        let used = shown.union(home.expired.map(\.id))
            .union(waiting.compactMap { if case .todo(let t) = $0.source { t.id } else { nil } })
        home.rest = ahead.filter { !used.contains($0.id) } + todos.filter { $0.deadline == nil && !used.contains($0.id) }

        let pulses = projects.filter { !$0.isTodoSummary && $0.status != .done }
            .map { ProjectPulse.make($0, flows: flows, now: now, calendar: calendar) }
        // 最近动过的在前，同一天保持项目卡的顺序
        home.moving = pulses.filter(\.isMoving).enumerated()
            .sorted { ($1.element.latestDay ?? .distantPast, $0.offset) < ($0.element.latestDay ?? .distantPast, $1.offset) }.map(\.element)
        home.quiet = pulses.filter { !$0.isMoving }
        return home
    }

    /// “其余”按项目分组，保持出现的顺序
    public var restGroups: [(project: String, todos: [BoardTodo])] {
        var order: [String] = []
        var by: [String: [BoardTodo]] = [:]
        for t in rest {
            if by[t.project] == nil { order.append(t.project) }
            by[t.project, default: []].append(t)
        }
        return order.map { ($0, by[$0]!) }
    }
}

public enum StepDuration {
    /// 12 → “12 分钟”，90 → “1.5 小时”，180 → “3 小时”
    public static func text(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let h = (Double(minutes) / 6).rounded() / 10
        return h == h.rounded() ? "\(Int(h)) 小时" : String(format: "%.1f 小时", h)
    }
}

extension AppVersionCard {
    /// 版本卡归到哪个项目：标题一样的优先；否则项目标题以 App 名开头、后面跟空格或括号（“LifeOS 手机 App”“山石录（访古）”）。
    /// “山石录进度”这种不算
    public func project(in projects: [BoardProject]) -> BoardProject? {
        if let p = projects.first(where: { $0.title == title }) { return p }
        return projects.first { p in
            guard !title.isEmpty, p.title.hasPrefix(title), let c = p.title.dropFirst(title.count).first else { return false }
            return " （(：:·".contains(c)
        }
    }
}

/// 项目卡正文按 `## ` 切成几节（代码块里的不算标题），顺序不变，一行不丢
public struct ProjectSection: Equatable, Sendable {
    /// 第一个标题前面的内容标题是空
    public var title: String
    public var lines: [String]

    public static func split(_ body: String) -> [ProjectSection] {
        let lines = DraftLinks.normalizeNewlines(body).components(separatedBy: "\n")
        let fenced = Set(MarkdownScan.fencedBlocks(lines).flatMap { Array($0.open...$0.close) })
        var out = [ProjectSection(title: "", lines: [])]
        for (i, line) in lines.enumerated() {
            if line.hasPrefix("## "), !fenced.contains(i) {
                out.append(ProjectSection(title: line.dropFirst(3).trimmingCharacters(in: .whitespaces), lines: []))
            } else {
                out[out.count - 1].lines.append(line)
            }
        }
        return out.filter { !$0.title.isEmpty || $0.lines.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    }

    /// 某一节的行（同名取第一个）；代码块里的不算
    static func lines(_ title: String, in body: String) -> [String] {
        guard let s = split(body).first(where: { $0.title == title }) else { return [] }
        let fenced = Set(MarkdownScan.fencedBlocks(s.lines).flatMap { Array($0.open...$0.close) })
        return s.lines.enumerated().filter { !fenced.contains($0.offset) }.map(\.element)
    }

    /// 进展记录：最新那天往前三天的（最多 `limit` 条），和更早的。缩进的补充跟着它上面那条走；没日期的留在前一半
    public func recentProgress(days: Int = 3, limit: Int = 12, calendar: Calendar = .current) -> (recent: [String], older: [String]) {
        func day(_ l: String) -> Date? { l.hasPrefix("- ") ? ProgressEntry.day(l.dropFirst(2), calendar: calendar) : nil }
        guard let newest = lines.compactMap(day).max(), let cut = calendar.date(byAdding: .day, value: -(days - 1), to: newest) else { return (lines, []) }
        var recent: [String] = [], older: [String] = []
        var old = false
        var count = 0
        for l in lines {
            if l.hasPrefix("- ") { count += 1 }
            if let d = day(l) { old = d < cut || count > limit }
            if old { older.append(l) } else { recent.append(l) }
        }
        return (recent, older)
    }
}
