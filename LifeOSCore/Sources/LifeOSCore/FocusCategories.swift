import Foundation

// 专注分类（2026-12-20）：`健康/专注分类.md`（`type: focus-categories`），用户和总管一起维护，App 只读。
// - `## 分类`：嵌套的 Markdown 列表，最多三层（方向 › 具体 › 可选的细分）。
// - `## 旧名字对照`：表 `| 旧写法包含 | 归到 |`，以前随手写的“做什么”统计时归到哪一类（按“包含”匹配，从上往下第一条命中的算）。
// 手机专注选择器按它一层层点，选中的写成 `科研 › agentic judge › 读论文`；电脑版专注统计按它分类。
// 文件不存在或是空的 = 没有分类，选择器和以前一样。

/// 分类树里的一项
public struct FocusCategory: Equatable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var children: [FocusCategory]

    public init(name: String, children: [FocusCategory] = []) {
        self.name = name
        self.children = children
    }
}

/// 旧名字对照的一行
public struct FocusAlias: Equatable, Sendable {
    /// “做什么”里包含这段文字就算
    public var contains: String
    /// 归到的分类路径
    public var path: [String]
}

public struct FocusCategories: Equatable, Sendable {
    public var roots: [FocusCategory]
    public var aliases: [FocusAlias]

    public init(roots: [FocusCategory] = [], aliases: [FocusAlias] = []) {
        self.roots = roots
        self.aliases = aliases
    }

    public static let empty = FocusCategories()
    public static let relativePath = "健康/专注分类.md"
    /// 分层文字的分隔
    public static let separator = " › "
    /// 第三层自动多给的“停在第二层”
    public static let noDetail = "没细分"
    /// 统计里归不进任何一类的
    public static let unclassified = "未分类"
    /// 最多几层
    public static let maxDepth = 3

    public var isEmpty: Bool { roots.isEmpty }

    // MARK: - 读

    public static func load(vault: URL) -> FocusCategories {
        guard let text = try? String(contentsOf: vault.appendingPathComponent(relativePath), encoding: .utf8) else { return .empty }
        return parse(text)
    }

    public static func parse(_ text: String) -> FocusCategories {
        let body = Frontmatter.parse(text.replacingOccurrences(of: "\r\n", with: "\n")).body
        return FocusCategories(roots: parseTree(section("分类", in: body)), aliases: parseAliases(section("旧名字对照", in: body)))
    }

    /// `## 名字` 那一节（到下一个 `## ` 为止），不去掉行首缩进
    static func section(_ name: String, in body: String) -> [String] {
        var inSection = false
        var out: [String] = []
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                if inSection { break }
                inSection = line.dropFirst(3).trimmingCharacters(in: .whitespaces).hasPrefix(name)
                continue
            }
            if inSection { out.append(line) }
        }
        return out
    }

    /// 嵌套列表 → 树。缩进比上一层深就是它的孩子（Tab 算 4 个空格），超过三层的忽略；`- ` `* ` `+ ` 都认。
    static func parseTree(_ lines: [String]) -> [FocusCategory] {
        // 先摊平成 (层级, 名字)
        var flat: [(level: Int, name: String)] = []
        var indents: [Int] = []    // 每一层的缩进
        for line in lines {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.count > 2, ["- ", "* ", "+ "].contains(String(t.prefix(2))) else { continue }
            let name = sanitize(String(t.dropFirst(2)))
            guard !name.isEmpty else { continue }
            // 退回到缩进比这一行浅的那一层，这一行就是它的孩子（同样深 = 兄弟）
            while let last = indents.last, indent <= last { indents.removeLast() }
            indents.append(indent)
            flat.append((indents.count - 1, name))
        }
        // 再按层级拼树
        func build(_ i: inout Int, level: Int) -> [FocusCategory] {
            var out: [FocusCategory] = []
            while i < flat.count, flat[i].level >= level {
                if flat[i].level > level {
                    // 跳级缩进（比如第一项就缩进了）：当成这一层
                    flat[i].level = level
                }
                let name = flat[i].name
                i += 1
                let kids = build(&i, level: level + 1)
                if level < maxDepth {
                    // 同名合并（孩子也逐层合并，免得孙层出现重名）
                    merge(FocusCategory(name: name, children: level + 1 < maxDepth ? kids : []), into: &out)
                }
            }
            return out
        }
        var i = 0
        return build(&i, level: 0)
    }

    /// 把一项并进列表：同名的合并孩子（递归），不同名的接在后面
    static func merge(_ c: FocusCategory, into list: inout [FocusCategory]) {
        guard let k = list.firstIndex(where: { $0.name == c.name }) else { list.append(c); return }
        for kid in c.children { merge(kid, into: &list[k].children) }
    }

    /// `| 旧写法包含 | 归到 |`：第一张表，按表头找列（找不到就第一、二列）
    static func parseAliases(_ lines: [String]) -> [FocusAlias] {
        guard let t = MarkdownTable.tables(in: lines.joined(separator: "\n")).first else { return [] }
        let iFrom = t.header.firstIndex { $0.contains("旧写法") || $0.contains("包含") } ?? 0
        let iTo = t.header.firstIndex { $0.contains("归到") } ?? 1
        return t.rows.compactMap { row in
            guard iFrom < row.count, iTo < row.count else { return nil }
            let from = row[iFrom].trimmingCharacters(in: .whitespaces)
            let path = splitPath(row[iTo])
            guard !from.isEmpty, !path.isEmpty else { return nil }
            return FocusAlias(contains: from, path: path)
        }
    }

    // MARK: - 选择器

    /// 名字里不能有分隔符和表格符号（和 `FocusLink.sanitize` 同样的规则）
    static func sanitize(_ s: String) -> String { FocusLink.sanitize(s) }

    /// 路径 → 写进“做什么”一格的文字：每段按 `FocusLink.sanitize` 洗过，用 ` › ` 连起来
    public static func label(_ path: [String]) -> String {
        path.map(sanitize).filter { !$0.isEmpty }.joined(separator: separator)
    }

    /// 所有能直接选的路径（按文件顺序）：没有孩子的项；有第三层的第二层本身（“没细分”）。有孩子的第一层不能直接选。
    public var selectablePaths: [[String]] {
        var out: [[String]] = []
        for a in roots {
            if a.children.isEmpty { out.append([a.name]); continue }
            for b in a.children {
                if b.children.isEmpty { out.append([a.name, b.name]); continue }
                for c in b.children { out.append([a.name, b.name, c.name]) }
                out.append([a.name, b.name])
            }
        }
        return out
    }

    /// 随手写的分类路径（事项的 `focus` 字段等）→ 规整后的“做什么”文字（` › ` 分隔、每段洗过）；空的返回 nil
    /// 手写时用 `>` 当分隔也认（`科研 > 读论文` = `科研 › 读论文`）
    public static func normalizedLabel(_ text: String) -> String? {
        let l = label(splitPath(text.replacingOccurrences(of: ">", with: "›")))
        return l.isEmpty ? nil : l
    }

    /// 这条路径在分类表里有没有（每一层都对得上）
    public func contains(path: [String]) -> Bool {
        guard !path.isEmpty else { return false }
        var list = roots
        for name in path {
            guard let n = list.first(where: { $0.name == name }) else { return false }
            list = n.children
        }
        return true
    }

    // MARK: - 统计

    /// 分层文字 → 路径（按 `›` 切开、去空白、去空段，最多三层）
    static func splitPath(_ s: String) -> [String] {
        Array(s.components(separatedBy: "›").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(maxDepth))
    }

    /// 一段专注归到哪一类：“做什么”里有 ` › ` 就按它切；否则按旧名字对照（包含、第一条命中）；再否则和第一层同名的算那一层；都不是就“未分类”
    public func classify(_ label: String) -> [String] {
        let t = label.trimmingCharacters(in: .whitespaces)
        if t.contains(Self.separator) {
            let p = Self.splitPath(t)
            if !p.isEmpty { return p }
        }
        if !t.isEmpty, let a = aliases.first(where: { t.contains($0.contains) }) { return a.path }
        // 只有一层的分类（比如没有孩子的“杂事”）选中后写的就是名字本身；旧名字对照没对上时按第一层同名算
        if !t.isEmpty, roots.contains(where: { $0.name == t }) { return [t] }
        return [Self.unclassified]
    }
}

// MARK: - 统计：按分类汇总

/// 分类统计的一项（可以展开到下一层）
public struct FocusCategoryTotal: Equatable, Sendable, Identifiable {
    /// 训练记录那一支加前缀：专注里也可能写了“锻炼 › …”，两边路径会一样
    public var id: String { (fromWorkouts ? "训练记录:" : "") + path.joined(separator: FocusCategories.separator) }
    public var path: [String]
    public var name: String { path.last ?? "" }
    public var minutes: Double
    public var children: [FocusCategoryTotal]
    /// 来自训练记录（锻炼），不算专注时长
    public var fromWorkouts: Bool

    public init(path: [String], minutes: Double, children: [FocusCategoryTotal], fromWorkouts: Bool) {
        self.path = path
        self.minutes = minutes
        self.children = children
        self.fromWorkouts = fromWorkouts
    }
}

public struct FocusBreakdown: Equatable, Sendable {
    /// 第一层，专注的按分钟多到少，“未分类”排在专注的最后，锻炼放最后
    public var items: [FocusCategoryTotal]
    /// 这段时间专注一共多少分钟（不含锻炼，和其他地方的专注时长一致）
    public var focusMinutes: Double
    /// 训练记录导入的分钟
    public var workoutMinutes: Double

    public static let workoutCategory = "锻炼"

    /// 某条路径的分钟（和上周比用）；没有 = 0。`fromWorkouts` 分开专注里的“锻炼 › …”和训练记录那一支
    public func minutes(at path: [String], fromWorkouts: Bool = false) -> Double {
        var list = items.filter { $0.fromWorkouts == fromWorkouts }
        var found: FocusCategoryTotal?
        for (i, name) in path.enumerated() {
            guard let n = list.first(where: { $0.path[i] == name }) else { return 0 }
            found = n
            list = n.children
        }
        return found?.minutes ?? 0
    }

    /// 拿来比较的两段时间：这段时间还没过完（`now` 在里面）时，只算到今天为止，上一段也只取同样多的天数（上一段不够就到它结束）；
    /// 已经过完或还没开始的，两段都是完整的。`partialDays` 是只比前几天时的天数，完整比较是 nil。
    public static func comparison(period: HealthPeriod, now: Date, calendar: Calendar)
        -> (current: DateInterval, previous: DateInterval, partialDays: Int?) {
        let cur = period.interval(calendar: calendar)
        let prev = period.stepped(-1, calendar: calendar).interval(calendar: calendar)
        guard cur.containsHalfOpen(now),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)), tomorrow < cur.end,
              let days = calendar.dateComponents([.day], from: cur.start, to: tomorrow).day,
              let prevEnd = calendar.date(byAdding: .day, value: days, to: prev.start) else { return (cur, prev, nil) }
        return (DateInterval(start: cur.start, end: tomorrow), DateInterval(start: prev.start, end: min(prevEnd, prev.end)), days)
    }

    /// 训练记录的种类 → 第二层名字
    public static func workoutKindName(_ kind: HealthSession.Kind) -> String {
        switch kind {
        case .run: "跑步"
        case .strength: "力量"
        case .other: "其他"
        }
    }

    /// 汇总 `interval` 里的专注（休息行跳过）和训练记录（有 `duration` 的才算，按 `date` 那天）
    public static func build(focus: [FocusSession], workouts: [HealthSession], in interval: DateInterval,
                             categories: FocusCategories) -> FocusBreakdown {
        var tree = Node()
        var focusMinutes = 0.0
        for s in focus where s.kind == .focus && interval.containsHalfOpen(s.start) {
            tree.add(categories.classify(s.label), s.minutes)
            focusMinutes += s.minutes
        }
        var workoutTree = Node()
        var workoutMinutes = 0.0
        for w in workouts where interval.containsHalfOpen(w.date) {
            guard let m = w.minutes, m > 0 else { continue }
            workoutTree.add([workoutCategory, workoutKindName(w.kind)], m)
            workoutMinutes += m
        }
        var items = tree.totals(prefix: [], workouts: false)
        // 专注里也有人写了“锻炼 › …”的，照常算专注；训练记录单独一项放最后
        let unc = items.filter { $0.path == [FocusCategories.unclassified] }
        items = items.filter { $0.path != [FocusCategories.unclassified] } + unc
        items += workoutTree.totals(prefix: [], workouts: true)
        return FocusBreakdown(items: items, focusMinutes: focusMinutes, workoutMinutes: workoutMinutes)
    }

    /// 汇总用的树
    struct Node {
        var minutes = 0.0
        var order: [String] = []
        var children: [String: Node] = [:]

        mutating func add(_ path: [String], _ m: Double) {
            minutes += m
            guard let first = path.first else { return }
            if children[first] == nil { order.append(first); children[first] = Node() }
            children[first]?.add(Array(path.dropFirst()), m)
        }

        func totals(prefix: [String], workouts: Bool) -> [FocusCategoryTotal] {
            order.compactMap { name in
                guard let n = children[name] else { return nil }
                let p = prefix + [name]
                return FocusCategoryTotal(path: p, minutes: n.minutes, children: n.totals(prefix: p, workouts: workouts), fromWorkouts: workouts)
            }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.name < $1.name }
        }
    }
}

// MARK: - 专注选择器：今天的事项（v0.4.0）

/// 专注选择器“今天的事项”里的一项：显示事项标题；写了 `focus` 的事项，选中后“做什么”写分类路径
public struct FocusItemChoice: Equatable, Sendable, Identifiable {
    public var id: String { title + "#" + label }
    /// 行里显示的（这一次的标题）
    public var title: String
    /// 选中后写进“做什么”的：有 `focus` 是规整过的分类路径，没有就是标题
    public var label: String
    /// 有 `focus` 时显示在标题下面的小字（就是 `label`）；没有为 nil
    public var category: String?
    /// 写了 `focus`，但分类表里没有这条路径（照样记，界面上小字标出来）；没有分类表时不标
    public var notInCategories: Bool

    public init(title: String, label: String, category: String? = nil, notInCategories: Bool = false) {
        self.title = title
        self.label = label
        self.category = category
        self.notInCategories = notInCategories
    }

    /// 今天的出现 → 选择器里的项：课（上课时间块）和办好了的不要，按（标题，记成的文字）去重（先出现的留下）。
    /// 生活事项按 `itemID` 找到文件，读它的 `focus`；其他图层（课程截止、物品、出行…）没有 `focus`，照旧用标题。
    public static func build(_ occurrences: [Occurrence], items: [LifeItem],
                             categories: FocusCategories = .empty) -> [FocusItemChoice] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        var out: [FocusItemChoice] = []
        for o in occurrences where o.style != .classSession && !o.done {
            let choice: FocusItemChoice
            if let id = o.itemID, let item = byID[id], let cat = FocusCategories.normalizedLabel(item.focus) {
                let known = categories.isEmpty || categories.contains(path: FocusCategories.splitPath(cat))
                choice = FocusItemChoice(title: o.title, label: cat, category: cat, notInCategories: !known)
            } else {
                choice = FocusItemChoice(title: o.title, label: o.title)
            }
            guard seen.insert(choice.id).inserted else { continue }
            out.append(choice)
        }
        return out
    }
}
