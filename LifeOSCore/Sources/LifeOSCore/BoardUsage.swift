import Foundation

// 看板的“数据”（v0.5.0）：读 `派活/数据/用量.json`（Mac mini 上的脚本 Scripts/board/usage.py 生成，只有汇总数字，没有任务描述和对话）。
// 没有的数据就是 nil / 缺那一天，界面写“没记”，**不当成 0**。格式见 docs/board-v2-格式.md。

public struct BoardUsage: Equatable, Sendable {
    public struct ClaudeDay: Equatable, Sendable {
        public var day: Date
        /// 加权 token：输入 + 1.25×写缓存 + 0.1×读缓存 + 5×输出
        public var weighted: Double
        public var projects: [String: Double]
    }
    public struct GeminiDay: Equatable, Sendable {
        public var day: Date
        public var calls: Int
        public var ok: Int
    }
    /// 额度快照：某一刻看到的百分比。每周和 5 小时可能是不同时候看到的，各带各的时间
    public struct Quota: Equatable, Sendable {
        public struct Window: Equatable, Sendable {
            public var percent: Double
            public var resets: Date?
            public var at: Date
        }
        public var week: Window?
        public var fiveHour: Window?
    }
    /// 手记账的一行（Tripo、Flow……）
    public struct LedgerEntry: Equatable, Sendable {
        public var day: Date
        public var resource: String
        public var amount: Double?
        public var balance: Double?
        public var project: String
        public var warning: Bool
    }
    public struct City: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var total: Int
        public var visited: Int
        public var covers: Int
        /// 档案状态 → 几处（听说 / 功课 / 到过 / 完整……）
        public var states: [String: Int]
    }

    public var generated: Date?
    public var machine = ""
    /// 分天用的时区（日期按它算）
    public var timeZone: TimeZone
    public var claudeThrough: Date?
    public var claude: [ClaudeDay]?
    public var quota: Quota?
    public var geminiThrough: Date?
    public var gemini: [GeminiDay]?
    public var ledgerThrough: Date?
    public var ledger: [LedgerEntry]?
    public var citiesAt: Date?
    public var cities: [City]?

    public enum Loaded: Equatable, Sendable {
        /// 还没有这个文件
        case missing
        /// 有，但读不了
        case broken(String)
        case ok(BoardUsage)

        public var value: BoardUsage? { if case .ok(let u) = self { u } else { nil } }
    }

    /// - Parameter fallback: 文件没写时区、或写错时用的（看板的时区）
    public static func parse(_ data: Data, fallback: TimeZone = .current) -> Loaded {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .broken("用量.json 读不了（可能还没同步完）")
        }
        let version = root["version"] as? Int ?? 1
        guard version == 1 else { return .broken("用量.json 是第 \(version) 版，这个 App 只认第 1 版") }
        let zone = (root["timezone"] as? String).flatMap(TimeZone.init(identifier:)) ?? fallback
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        func date(_ v: Any?) -> Date? { (v as? String).flatMap { DateText.parse($0, calendar: cal) } }
        func number(_ v: Any?) -> Double? {
            guard let d = (v as? NSNumber)?.doubleValue, d.isFinite, d >= 0 else { return nil }
            return d
        }
        func count(_ v: Any?) -> Int? { number(v).flatMap { $0 < 1e12 ? Int($0) : nil } }
        func rows(_ v: Any?) -> [[String: Any]]? { (v as? [Any])?.compactMap { $0 as? [String: Any] } }

        var u = BoardUsage(timeZone: zone)
        u.generated = date(root["generated"])
        u.machine = root["machine"] as? String ?? ""
        if let c = root["claude"] as? [String: Any] {
            u.claudeThrough = date(c["through"])
            u.claude = rows(c["days"])?.compactMap { d in
                guard let day = date(d["date"]), let w = number(d["weighted"]) else { return nil }
                let ps = (d["projects"] as? [String: Any] ?? [:]).compactMapValues { number($0) }
                return ClaudeDay(day: day, weighted: w, projects: ps)
            }.sorted { $0.day < $1.day }
        }
        if let q = root["quota"] as? [String: Any] {
            func window(_ name: String) -> Quota.Window? {
                guard let p = number(q[name + "Percent"]), let at = date(q[name + "At"]) ?? date(q["at"]) else { return nil }
                return Quota.Window(percent: p, resets: date(q[name + "Resets"]), at: at)
            }
            let quota = Quota(week: window("week"), fiveHour: window("fiveHour"))
            if quota.week != nil || quota.fiveHour != nil { u.quota = quota }
        }
        if let g = root["gemini"] as? [String: Any] {
            u.geminiThrough = date(g["through"])
            u.gemini = rows(g["days"])?.compactMap { d in
                guard let day = date(d["date"]), let n = count(d["calls"]), let ok = count(d["ok"]) else { return nil }
                return GeminiDay(day: day, calls: n, ok: min(ok, n))
            }.sorted { $0.day < $1.day }
        }
        if let l = root["ledger"] as? [String: Any] {
            u.ledgerThrough = date(l["through"])
            u.ledger = rows(l["entries"])?.compactMap { d in
                guard let day = date(d["date"]), let r = d["resource"] as? String, !r.isEmpty else { return nil }
                return LedgerEntry(day: day, resource: r, amount: number(d["amount"]), balance: number(d["balance"]),
                                   project: d["project"] as? String ?? "", warning: d["warning"] as? Bool ?? false)
            }
        }
        if let s = root["shanshilu"] as? [String: Any] {
            u.citiesAt = date(s["at"])
            u.cities = rows(s["cities"])?.compactMap { d in
                guard let name = d["name"] as? String, let total = count(d["total"]), total > 0 else { return nil }
                return City(name: name, total: total, visited: min(count(d["visited"]) ?? 0, total), covers: min(count(d["covers"]) ?? 0, total),
                            states: (d["states"] as? [String: Any] ?? [:]).compactMapValues { count($0) })
            }.sorted { ($1.total, $0.name) < ($0.total, $1.name) }
        }
        return .ok(u)
    }

    public var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    // MARK: 本周对上周

    /// 最近 7 天（含今天）和它前面 7 天，逐天对上
    public func week(now: Date) -> UsageWeek { UsageWeek(now: now, calendar: calendar) }

    public func claudeComparison(now: Date) -> WeekComparison? {
        claude.map { days in
            WeekComparison(week(now: now), values: Dictionary(days.map { ($0.day, $0.weighted) }, uniquingKeysWith: +))
        }
    }

    public func geminiComparison(now: Date) -> WeekComparison? {
        gemini.map { days in
            WeekComparison(week(now: now), values: Dictionary(days.map { ($0.day, Double($0.calls)) }, uniquingKeysWith: +))
        }
    }

    /// 本周（最近 7 天）各项目用了多少，多的在前；第 `limit` 名以后并成“其他”
    public func claudeProjects(now: Date, limit: Int = 7) -> [(name: String, value: Double)] {
        let days = Set(week(now: now).current)
        var sum: [String: Double] = [:]
        for d in claude ?? [] where days.contains(d.day) { sum.merge(d.projects, uniquingKeysWith: +) }
        let ranked = sum.filter { $0.value > 0 && $0.key != "其他" }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        var out = ranked.prefix(limit).map { (name: $0.key, value: $0.value) }
        let other = ranked.dropFirst(limit).reduce(sum["其他"] ?? 0) { $0 + $1.value }
        if other > 0 { out.append((name: "其他", value: other)) }
        return out
    }

    /// 最近 7 天 Gemini 的成功率；一次没调用 = nil
    public func geminiSuccess(now: Date) -> (ok: Int, calls: Int)? {
        let days = Set(week(now: now).current)
        let hit = (gemini ?? []).filter { days.contains($0.day) }
        let n = hit.reduce(0) { $0 + $1.calls }
        return n > 0 ? (hit.reduce(0) { $0 + $1.ok }, n) : nil
    }

    /// 手记账按资源合起来：最近 7 天用了多少、最后记的余额
    public func ledgerSummaries(now: Date) -> [LedgerSummary] {
        let days = Set(week(now: now).current)
        var order: [String] = []
        var by: [String: [LedgerEntry]] = [:]
        for e in ledger ?? [] {
            if by[e.resource] == nil { order.append(e.resource) }
            by[e.resource, default: []].append(e)
        }
        return order.map { r in
            let list = by[r]!.enumerated().sorted { ($0.element.day, $0.offset) < ($1.element.day, $1.offset) }.map(\.element)
            let week = list.filter { days.contains(calendar.startOfDay(for: $0.day)) }
            let amounts = week.compactMap(\.amount)
            var projects: [String: Double] = [:]
            for e in week { if let a = e.amount { projects[e.project.isEmpty ? "没写项目" : e.project, default: 0] += a } }
            let lastBalance = list.last { $0.balance != nil }
            return LedgerSummary(resource: r, weekAmount: amounts.isEmpty ? nil : amounts.reduce(0, +), balance: lastBalance?.balance,
                                 balanceDay: lastBalance?.day, lastDay: list.last!.day, warnings: week.filter(\.warning).count,
                                 projects: projects.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { .init(name: $0.key, amount: $0.value) })
        }
    }
}

public struct LedgerSummary: Equatable, Sendable, Identifiable {
    public struct Part: Equatable, Sendable { public var name: String; public var amount: Double }
    public var id: String { resource }
    public var resource: String
    /// 最近 7 天记的合计；这 7 天没记 = nil
    public var weekAmount: Double?
    public var balance: Double?
    public var balanceDay: Date?
    public var lastDay: Date
    public var warnings: Int
    public var projects: [Part]
}

/// 最近 7 天和再前 7 天
public struct UsageWeek: Equatable, Sendable {
    /// 旧的在前，最后一个是今天
    public var current: [Date]
    public var previous: [Date]

    public init(now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        func days(_ from: Int) -> [Date] { (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - from, to: today) } }
        current = days(6)
        previous = days(13)
    }
}

public struct WeekComparison: Equatable, Sendable {
    public struct Day: Equatable, Sendable, Identifiable {
        public var id: Date { day }
        public var day: Date
        public var previousDay: Date
        /// nil = 没记
        public var value: Double?
        public var previous: Double?
    }
    public var days: [Day]
    /// 一天都没记 = nil
    public var total: Double?
    public var previousTotal: Double?

    public init(_ week: UsageWeek, values: [Date: Double]) {
        days = zip(week.current, week.previous).map { Day(day: $0, previousDay: $1, value: values[$0], previous: values[$1]) }
        let a = days.compactMap(\.value), b = days.compactMap(\.previous)
        total = a.isEmpty ? nil : a.reduce(0, +)
        previousTotal = b.isEmpty ? nil : b.reduce(0, +)
    }

    /// 是前 7 天的几倍；上周没记或是 0 = nil
    public var ratio: Double? {
        guard let total, let previousTotal, previousTotal > 0 else { return nil }
        return total / previousTotal
    }

    public var isEmpty: Bool { total == nil && previousTotal == nil }
}

public enum UsageText {
    /// 52121_0000 → “5.21 亿”，894_0000 → “894 万”
    public static func tokens(_ v: Double) -> String {
        if v >= 1e8 { return String(format: "%.2f 亿", v / 1e8) }
        if v >= 1e4 { return "\(Int((v / 1e4).rounded())) 万" }
        return "\(Int(v.rounded()))"
    }

    /// 9.7 → “是前 7 天的 9.7 倍”，0.62 → “是前 7 天的 62%”，差不多 → “和前 7 天差不多”
    public static func ratio(_ r: Double) -> String {
        if r >= 0.95, r <= 1.05 { return "和前 7 天差不多" }
        return r >= 1.5 ? String(format: "是前 7 天的 %.1f 倍", r) : "是前 7 天的 \(Int((r * 100).rounded()))%"
    }
}

extension BoardStore {
    public var usageURL: URL { vault.appendingPathComponent("派活/数据/用量.json") }

    public func loadUsage(fallback: TimeZone = .current) -> BoardUsage.Loaded {
        guard FileManager.default.fileExists(atPath: usageURL.path) else { return .missing }
        guard let data = try? Data(contentsOf: usageURL) else { return .broken("用量.json 打不开（可能还没下载到这台设备）") }
        return BoardUsage.parse(data, fallback: fallback)
    }
}

// MARK: - 专注、训练（读健康记录，不在用量.json 里）

public enum HabitWeeks {
    /// 最近 7 天对上 7 天的专注分钟（没有记录的那天 = 没记）
    public static func focus(_ sessions: [FocusSession], now: Date, calendar: Calendar) -> WeekComparison {
        var by: [Date: Double] = [:]
        for s in sessions where s.kind == .focus { by[calendar.startOfDay(for: s.start), default: 0] += s.minutes }
        return WeekComparison(UsageWeek(now: now, calendar: calendar), values: by)
    }

    /// 最近几周每周练了几次（旧的在前；每格是连着 7 天，最后一格到今天）。那 7 天没有记录 = nil
    public static func workouts(_ dates: [Date], weeks: Int = 8, now: Date, calendar: Calendar) -> [(start: Date, count: Int?)] {
        let today = calendar.startOfDay(for: now)
        return (0..<weeks).reversed().compactMap { w in
            guard let start = calendar.date(byAdding: .day, value: -(w * 7 + 6), to: today),
                  let end = calendar.date(byAdding: .day, value: 7, to: start) else { return nil }
            let n = dates.filter { $0 >= start && $0 < end }.count
            return (start, n > 0 ? n : nil)
        }
    }
}
