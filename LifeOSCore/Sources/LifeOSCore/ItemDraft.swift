import Foundation

/// 编辑事项表单里的内容（电脑版 `ItemEditorSheet`），以及保存时该改哪些字段
public struct ItemDraft: Equatable, Sendable {
    public enum Repeat: String, CaseIterable, Identifiable, Sendable {
        case none = "不重复", daily = "每天", weekly = "每周", monthly = "每月", yearly = "每年"
        public var id: String { rawValue }
    }
    public var kind: LifeItem.Kind = .event
    public var title = ""
    public var start = Date()
    public var end = Date()
    public var hasTime = true
    public var location = ""
    public var repeats = Repeat.none
    public var weekdays: Set<Int> = []
    public var hasUntil = false
    public var until = Date()
    public var estimate = 1.0
    public var remindDays = 3

    public init() {}

    public init(item: LifeItem, calendar: Calendar = .current) {
        kind = item.kind
        title = item.title
        start = item.start
        end = item.end ?? item.start.addingTimeInterval(3600)
        hasTime = item.startHasTime && !(item.kind == .event && item.allDay)
        location = item.location
        remindDays = item.remindDays
        estimate = item.estimateHours ?? 1
        if let u = item.repeatUntil { hasUntil = true; until = u }
        switch item.repeatRule {
        case .none: repeats = .none
        case .daily: repeats = .daily
        case .weekly(let d): repeats = .weekly; weekdays = d
        case .monthly: repeats = .monthly
        case .yearly: repeats = .yearly
        }
    }

    public func repeatRule(calendar: Calendar = .current) -> RepeatRule? {
        switch repeats {
        case .none: return nil
        case .daily: return .daily
        case .weekly: return .weekly(weekdays.isEmpty ? [calendar.component(.weekday, from: start)] : weekdays)
        case .monthly: return .monthly(calendar.component(.day, from: start))
        case .yearly: return .yearly
        }
    }

    /// 保存时要改的字段。**没改过的一个都不写**：文件里有、表单表达不了的写法（多天全天的 end、monthly:15 配 20 日开始、认不出的重复规则）原样留着。
    public func changes(from item: LifeItem, calendar cal: Calendar = .current) -> [(String, String?)] {
        let was = ItemDraft(item: item, calendar: cal)
        var out: [(String, String?)] = []
        let kindChanged = kind != was.kind
        let timed = kind != .window && hasTime, wasTimed = was.kind != .window && was.hasTime
        let sameDay = cal.isDate(start, inSameDayAs: was.start)
        if kindChanged { out.append(("kind", kind.rawValue)) }
        if title != was.title { out.append(("title", title)) }

        let startChanged = timed != wasTimed || (timed ? start != was.start : !sameDay)
        if startChanged { out.append(("start", DateText.format(timed ? start : cal.startOfDay(for: start), withTime: timed, calendar: cal))) }
        let shape = kindChanged || timed != wasTimed
        switch kind {
        case .deadline:
            if kindChanged, item.end != nil { out.append(("end", nil)) }
        case .window:
            if shape || startChanged || !cal.isDate(end, inSameDayAs: was.end) {
                out.append(("end", DateText.format(end, withTime: false, calendar: cal)))
            }
        case .event where timed:
            // 没写 end 的按默认一小时：时长没动就还是不写
            let sameLength = end.timeIntervalSince(start) == was.end.timeIntervalSince(was.start)
            if shape || (item.end == nil ? !sameLength : startChanged || end != was.end) {
                out.append(("end", DateText.format(end, withTime: true, calendar: cal)))
            }
        case .event:
            // 全天：表单不显示结束。跨了几天的挪开始时保持天数；从有时刻改来的，满 24 小时才算跨天（22:00 到次日 02:00 是一天）
            if let old = item.end, startChanged || shape {
                let from = wasTimed ? start : item.start, e = wasTimed ? end : old
                let multi = !cal.isDate(e, inSameDayAs: from) && (wasTimed ? e.timeIntervalSince(from) >= 86400 : e > from)
                let moved = Recurrence.shiftedByDays(e, from: from, to: start, cal)
                out.append(("end", multi ? DateText.format(moved, withTime: false, calendar: cal) : nil))
            }
        }
        let allDay = kind == .event && !timed, wasAllDay = was.kind == .event && !wasTimed
        if allDay != wasAllDay { out.append(("all_day", allDay ? "true" : nil)) }

        if location != was.location { out.append(("location", location.isEmpty ? nil : location)) }
        out += repeatChanges(from: item, was, calendar: cal)
        if kind == .deadline ? remindDays != was.remindDays : kindChanged && was.kind == .deadline {
            out.append(("remind_days", kind == .deadline && remindDays != 3 ? "\(remindDays)" : nil))
        }
        if kind == .window ? kindChanged || estimate != was.estimate : kindChanged && was.kind == .window {
            out.append(("estimate", kind == .window ? VaultStore.hoursText(estimate) : nil))
        }
        if kindChanged, kind == .event { out.append(("done", nil)) }
        return out
    }

    private func repeatChanges(from item: LifeItem, _ was: ItemDraft, calendar cal: Calendar) -> [(String, String?)] {
        var out: [(String, String?)] = []
        if repeats != was.repeats || (repeats == .weekly && weekdays != was.weekdays) {
            out.append(("repeat", repeatRule(calendar: cal)?.text))
        } else if case .monthly(let d)? = item.repeatRule, d > 0, d == cal.component(.day, from: was.start),
                  cal.component(.day, from: start) != d {
            // 每月几号原来就是开始那天：开始改了跟着改；本来就不一样的不动
            out.append(("repeat", repeatRule(calendar: cal)?.text))
        }
        let on = repeats != .none && hasUntil, wasOn = was.repeats != .none && was.hasUntil
        if on != wasOn || (on && !cal.isDate(until, inSameDayAs: was.until)) {
            out.append(("repeat_until", on ? DateText.format(until, withTime: false, calendar: cal) : nil))
        }
        return out
    }
}
