import Foundation

// 事项的定时提醒（v0.4.0，像 Apple 日历那样）：事项 frontmatter 的可选字段 `remind`。
// - `remind: 15m` / `1h` / `1d`：相对开始（deadline 相对截止时间）提前多久；`remind: 0` = 准点。
// - 多个用逗号：`remind: 1d, 15m`，也认 `remind: [1d, 15m]`。
// - `remind: none`（或 off / no / false / 不提醒）= 明确不提醒，手机设置里的“默认提前”也不套用。
// - 认不出的值跳过，不影响别的；一个都认不出 = 当没写。
// - 只有日期、没有时间的事项：按那天 09:00 往前算。
// - 重复事项按每一次发生的时间算（套用 `exceptions`：取消的那次不提醒，挪过的按挪后的时间）。
// 这里只有纯逻辑；手机的 `ReminderScheduler` 把结果排成本地通知（iOS 最多 64 个待发，只排最近的 60 个）。

public enum RemindSpec {
    /// 明确不提醒的写法
    static let offWords: Set<String> = ["none", "off", "no", "false", "不提醒", "关"]

    /// 解析 `remind` 的值 → 提前多少秒（去重、从大到小）。
    /// 返回 nil = 当没写（字段为空或一个都认不出）；返回空数组 = 明确不提醒。
    public static func parse(_ raw: String?) -> [TimeInterval]? {
        guard var t = raw?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if t.hasPrefix("["), t.hasSuffix("]") { t = String(t.dropFirst().dropLast()) }
        let parts = t.split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            .filter { !$0.isEmpty }
        if parts.count == 1, offWords.contains(parts[0].lowercased()) { return [] }
        var out: [TimeInterval] = []
        for p in parts {
            guard let s = offset(p), !out.contains(s) else { continue }
            out.append(s)
        }
        return out.isEmpty ? nil : out.sorted(by: >)
    }

    /// 一段：`0`、`15m`、`15min`、`1.5h`、`1d`、`1w`（也认 `分钟` / `小时` / `天` / `周`）。负数、没单位的非零数字不认。
    public static func offset(_ s: String) -> TimeInterval? {
        let t = s.lowercased().replacingOccurrences(of: " ", with: "")
        if t == "0" { return 0 }
        let units: [(String, TimeInterval)] = [
            ("minutes", 60), ("minute", 60), ("mins", 60), ("min", 60), ("分钟", 60), ("分", 60), ("m", 60),
            ("hours", 3600), ("hour", 3600), ("hrs", 3600), ("hr", 3600), ("小时", 3600), ("h", 3600),
            ("days", 86400), ("day", 86400), ("天", 86400), ("d", 86400),
            ("weeks", 7 * 86400), ("week", 7 * 86400), ("周", 7 * 86400), ("w", 7 * 86400),
        ]
        for (suffix, unit) in units where t.hasSuffix(suffix) {
            guard let n = Double(t.dropLast(suffix.count)), n >= 0, n.isFinite else { return nil }
            return (n * unit).rounded()
        }
        return nil
    }

    /// 界面上显示：`提前 1 天、15 分钟`，准点写“准点”
    public static func label(_ offsets: [TimeInterval]) -> String {
        guard !offsets.isEmpty else { return "不提醒" }
        let parts = offsets.map { s -> String in
            if s == 0 { return "准点" }
            func num(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
            if s.truncatingRemainder(dividingBy: 86400) == 0 { return "提前 \(num(s / 86400)) 天" }
            if s.truncatingRemainder(dividingBy: 3600) == 0 { return "提前 \(num(s / 3600)) 小时" }
            return "提前 \(num(s / 60)) 分钟"
        }
        return parts.joined(separator: "、")
    }
}

/// 一条要排的提醒
public struct ReminderTrigger: Hashable, Sendable, Identifiable {
    /// 通知的 identifier（带固定前缀，手机清旧通知时只清这些）
    public var id: String
    public var fireDate: Date
    public var title: String
    public var body: String
    /// 这一次事项的开始（deadline 是截止时间）
    public var occurrenceStart: Date
    public var itemID: String

    public init(id: String, fireDate: Date, title: String, body: String, occurrenceStart: Date, itemID: String) {
        self.id = id
        self.fireDate = fireDate
        self.title = title
        self.body = body
        self.occurrenceStart = occurrenceStart
        self.itemID = itemID
    }
}

public enum ReminderPlanner {
    /// 本 App 排的提醒通知 identifier 前缀
    public static let idPrefix = "lifeos.remind."
    /// iOS 最多 64 个待发通知，专注 / 休息的后备通知也要占位，所以只排 60 个
    public static let maxPending = 60
    /// 往后看多少天
    public static let horizonDays = 60
    /// 只有日期的事项按几点算
    public static let dateOnlyHour = 9
    /// 手机设置里“默认提前”可选的分钟数（0 = 关）
    public static let defaultEventChoices = [0, 5, 10, 15, 30]

    /// 某个事项用哪些提前量：写了 `remind` 用它；没写时，带时刻的约定（event）用 `defaultEventMinutes`（nil / 0 = 关）
    public static func offsets(for item: LifeItem, defaultEventMinutes: Int?) -> [TimeInterval] {
        if let r = item.reminders { return r }
        guard item.kind == .event, item.startHasTime, !item.allDay,
              let m = defaultEventMinutes, m > 0 else { return [] }
        return [TimeInterval(m * 60)]
    }

    /// 提醒往前算的起点：带时刻的用这一次的开始；只有日期的用那天 09:00
    public static func anchor(of occurrenceStart: Date, item: LifeItem, calendar: Calendar) -> Date {
        guard !item.startHasTime else { return occurrenceStart }
        return calendar.date(bySettingHour: dateOnlyHour, minute: 0, second: 0, of: occurrenceStart) ?? occurrenceStart
    }

    /// 提前量 → 响的时刻。整天、整周的按日历往前推（跨夏令时仍是“前一天同一时刻”），其他按秒
    public static func fireDate(anchor: Date, offset: TimeInterval, calendar: Calendar) -> Date {
        if offset > 0, offset.truncatingRemainder(dividingBy: 86400) == 0,
           let d = calendar.date(byAdding: .day, value: -Int(offset / 86400), to: anchor) {
            return d
        }
        return anchor.addingTimeInterval(-offset)
    }

    /// 算出 `now` 之后、`horizonDays` 天之内要响的所有提醒，按时间排好，截到 `limit` 个。办好了（`done`）的事项不提醒。
    public static func triggers(items: [LifeItem], now: Date, defaultEventMinutes: Int?,
                                horizonDays: Int = horizonDays, limit: Int = maxPending,
                                calendar: Calendar = .current) -> [ReminderTrigger] {
        guard let horizon = calendar.date(byAdding: .day, value: horizonDays, to: now),
              // 起点放宽到昨天 0 点：只有日期的事项在区间判断里按 0 点 / 1 点结束，从 now 起算会把今天 09:00 的那次筛掉
              let from = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return [] }
        var out: [ReminderTrigger] = []
        for item in items where !item.done {
            let offsets = offsets(for: item, defaultEventMinutes: defaultEventMinutes)
            guard let maxOffset = offsets.max() else { continue }
            // 终点加上这个事项最大的提前量（多一天余量给夏令时、09:00 锚点），响的时刻再按 horizon 筛
            let end = horizon.addingTimeInterval(maxOffset + 2 * 86400)
            for o in Recurrence.occurrences(of: item, in: DateInterval(start: from, end: end), calendar: calendar) {
                let a = anchor(of: o.start, item: item, calendar: calendar)
                guard a > now else { continue }
                let body = bodyText(o, item: item, calendar: calendar)
                for s in offsets {
                    let fire = fireDate(anchor: a, offset: s, calendar: calendar)
                    guard fire > now, fire <= horizon else { continue }
                    out.append(ReminderTrigger(id: idPrefix + o.id + "#" + String(Int(s)), fireDate: fire,
                                               title: o.title, body: body, occurrenceStart: o.start, itemID: item.id))
                }
            }
        }
        out.sort { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
        return Array(out.prefix(max(limit, 0)))
    }

    /// 通知正文：时间（有地点加上）。约定 `12月22日 周一 09:30–12:00`；期限 `截止 12月22日 周一 23:59`；时间窗 `12月22日 – 12月24日`
    public static func bodyText(_ o: Occurrence, item: LifeItem, calendar: Calendar) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = calendar.timeZone
        df.calendar = calendar
        func f(_ d: Date, _ fmt: String) -> String { df.dateFormat = fmt; return df.string(from: d) }
        let day = "M月d日 EEE"
        let time: String
        switch item.kind {
        case .event:
            if !item.startHasTime || o.allDay {
                time = f(o.start, day) + " 全天"
            } else if let e = o.end, e > o.start {
                time = f(o.start, day + " HH:mm") + "–" + (calendar.isDate(e, inSameDayAs: o.start) ? f(e, "HH:mm") : f(e, day + " HH:mm"))
            } else {
                time = f(o.start, day + " HH:mm")
            }
        case .deadline:
            time = "截止 " + f(o.start, item.startHasTime ? day + " HH:mm" : day)
        case .window:
            if let e = o.end, !calendar.isDate(e, inSameDayAs: o.start) {
                time = f(o.start, "M月d日") + " – " + f(e, "M月d日")
            } else {
                time = f(o.start, day)
            }
        }
        return o.location.isEmpty ? time : time + " · " + o.location
    }
}
