import Foundation

// 看板按哪个时区看日期（0.5.0 审查后定）：看板里写的日期和时刻，都按**用户所在地**的时区理解，不按看的那台设备。
// 时区写在 `派活/看板.json` 的 `{"timezone": "Asia/Shanghai"}`，用户换地方时由总管改；没有这个文件或写错，退回设备时区。
// 用量.json 例外：它写明了自己按哪个时区分的天，显示也按那个，不再换算。

public struct BoardClock: Equatable, Sendable {
    public var calendar: Calendar
    /// 看板.json 有问题时的说明；没有这个文件不算问题
    public var problem: String?

    public init(calendar: Calendar, problem: String? = nil) {
        self.calendar = calendar
        self.problem = problem
    }

    /// - Parameter data: 看板.json 的内容；nil = 没有这个文件
    public static func parse(_ data: Data?, device: Calendar = .current) -> BoardClock {
        guard let data else { return BoardClock(calendar: device) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return BoardClock(calendar: device, problem: "看板.json 读不了，日期先按这台设备的时区算")
        }
        // 只认“洲/城市”这种写法：TimeZone 连 “EST”“GMT+8” 也收，换季时会错
        guard let name = root["timezone"] as? String, name.contains("/"), let zone = TimeZone(identifier: name) else {
            return BoardClock(calendar: device, problem: "看板.json 里的时区看不懂，日期先按这台设备的时区算")
        }
        var c = device
        c.timeZone = zone
        return BoardClock(calendar: c)
    }
}

extension BoardStore {
    public var settingsURL: URL { vault.appendingPathComponent("派活/看板.json") }

    public func loadClock(device: Calendar = .current) -> BoardClock {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return BoardClock(calendar: device) }
        // 有文件但打不开（没下载下来），也要说一声
        return BoardClock.parse((try? Data(contentsOf: settingsURL)) ?? Data(), device: device)
    }
}

/// 看板上日期的说法。都要给日历，按它的时区写，不看设备
public enum BoardFmt {
    public static func string(_ d: Date, _ format: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f.string(from: d)
    }

    /// 12月26日
    public static func date(_ d: Date, _ calendar: Calendar) -> String { string(d, "M月d日", calendar) }

    private static func relative(_ d: Date, now: Date, calendar: Calendar) -> String? {
        if calendar.isDate(d, inSameDayAs: now) { return "今天" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return "昨天" }
        return nil
    }

    /// 数据到什么时候：今天、昨天不写日期
    public static func stamp(_ d: Date, now: Date, calendar: Calendar) -> String {
        (relative(d, now: now, calendar: calendar) ?? date(d, calendar)) + " " + string(d, "H:mm", calendar)
    }

    public static func day(_ d: Date, now: Date, calendar: Calendar) -> String {
        relative(d, now: now, calendar: calendar) ?? date(d, calendar)
    }

    /// 时限：大字（今晚 / 明天 / 周二 / 12-31）和小字（时刻 / 日期）
    public static func deadline(_ d: Date, hasTime: Bool, now: Date, calendar: Calendar) -> (big: String, small: String, soon: Bool) {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0
        let time = hasTime ? string(d, "H:mm", calendar) + " 前" : "当天"
        let short = string(d, "M-d", calendar)
        // 过没过按时刻算，不只看哪天：今天早上的时限到了下午就是过了
        if d < now { return (days == 0 ? "今天" : short, hasTime ? string(d, "H:mm", calendar) + " 过了" : "过了", false) }
        switch days {
        case 0: return (hasTime && calendar.component(.hour, from: d) >= 18 ? "今晚" : "今天", time, true)
        case 1: return ("明天", time, true)
        case 2...6: return (string(d, "EEE", calendar), short + (hasTime ? string(d, " H:mm", calendar) : " 前"), false)
        default: return (short, hasTime ? time : "前", false)
        }
    }

    /// 时区怎么叫：北京时间，其他用系统的中文名（北美东部时间）
    public static func zoneName(_ zone: TimeZone) -> String {
        if ["Asia/Shanghai", "Asia/Chongqing", "Asia/Harbin", "Asia/Urumqi"].contains(zone.identifier) { return zone.identifier == "Asia/Urumqi" ? "新疆时间" : "北京时间" }
        return zone.localizedName(for: .generic, locale: Locale(identifier: "zh_CN")) ?? zone.identifier
    }

    /// 和设备此刻的钟点对不上时要注明的话；一样就是 nil
    public static func zoneNote(_ zone: TimeZone, device: TimeZone, now: Date) -> String? {
        zone.secondsFromGMT(for: now) == device.secondsFromGMT(for: now) ? nil : "按\(zoneName(zone))"
    }
}
