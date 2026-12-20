import Testing
import Foundation
@testable import LifeOSCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    c.firstWeekday = 2
    return c
}()

private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }

private func item(_ name: String, _ fields: String) -> LifeItem {
    LifeItem.parse(text: "---\ntype: life-item\n\(fields)\n---\n", fileURL: URL(fileURLWithPath: "/tmp/事项/\(name).md"), calendar: cal)!
}

@Suite struct RemindSpecTests {
    @Test func parsesUnitsAndLists() {
        #expect(RemindSpec.parse("15m") == [900])
        #expect(RemindSpec.parse("1h") == [3600])
        #expect(RemindSpec.parse("1d") == [86400])
        #expect(RemindSpec.parse("0") == [0])
        #expect(RemindSpec.parse("1d, 15m") == [86400, 900])
        #expect(RemindSpec.parse("[1d, 15m]") == [86400, 900])
        #expect(RemindSpec.parse("15m, 1d, 15m") == [86400, 900])     // 去重、从大到小
        #expect(RemindSpec.parse("1.5h") == [5400])
        #expect(RemindSpec.parse("30min") == [1800])
        #expect(RemindSpec.parse("2 小时") == [7200])
    }

    @Test func ignoresGarbageWithoutCrashing() {
        #expect(RemindSpec.parse(nil) == nil)
        #expect(RemindSpec.parse("") == nil)
        #expect(RemindSpec.parse("soon") == nil)
        #expect(RemindSpec.parse("15") == nil)              // 没单位的非零数字不认
        #expect(RemindSpec.parse("-5m") == nil)
        #expect(RemindSpec.parse("abc, 10m, xh") == [600])  // 认不出的跳过，认得出的留下
        #expect(RemindSpec.parse("[]") == nil)
    }

    @Test func offMeansExplicitlyNone() {
        #expect(RemindSpec.parse("none") == [])
        #expect(RemindSpec.parse("off") == [])
        #expect(RemindSpec.parse("不提醒") == [])
    }

    @Test func labelReadsNaturally() {
        #expect(RemindSpec.label([86400, 900, 0]) == "提前 1 天、提前 15 分钟、准点")
        #expect(RemindSpec.label([5400]) == "提前 90 分钟")
        #expect(RemindSpec.label([]) == "不提醒")
    }

    @Test func lifeItemParsesRemindAndFocus() {
        let e = item("a", "kind: event\ntitle: 读论文\nstart: 2026-12-22 09:30\nremind: 1d, 15m\nfocus: 科研 ›  agentic judge › 读论文")
        #expect(e.reminders == [86400, 900])
        #expect(e.focus == "科研 ›  agentic judge › 读论文")
        let plain = item("b", "kind: event\ntitle: 吃饭\nstart: 2026-12-22 18:00")
        #expect(plain.reminders == nil)
        #expect(plain.focus.isEmpty)
        let bad = item("c", "kind: event\ntitle: 乱写\nstart: 2026-12-22 18:00\nremind: 早点")
        #expect(bad.reminders == nil)
    }
}

@Suite struct ReminderPlannerTests {
    let now = d("2026-12-20 12:00")

    @Test func eventFiresBeforeStartWithTimeAndLocation() {
        let e = item("a", "kind: event\ntitle: 看牙\nstart: 2026-12-22 14:00\nend: 2026-12-22 15:00\nlocation: Midtown Dental\nremind: 1d, 15m")
        let t = ReminderPlanner.triggers(items: [e], now: now, defaultEventMinutes: nil, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2026-12-21 14:00"), d("2026-12-22 13:45")])
        #expect(t[0].title == "看牙")
        #expect(t[0].body == "12月22日 周二 14:00–15:00 · Midtown Dental")
        #expect(t[0].id.hasPrefix(ReminderPlanner.idPrefix))
        #expect(Set(t.map(\.id)).count == 2)
    }

    @Test func deadlineIsRelativeToDueTime() {
        let dl = item("b", "kind: deadline\ntitle: 交房租\nstart: 2026-12-25 23:59\nremind: 1d")
        let t = ReminderPlanner.triggers(items: [dl], now: now, defaultEventMinutes: 15, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2026-12-24 23:59")])
        #expect(t[0].body == "截止 12月25日 周五 23:59")
    }

    @Test func dateOnlyAnchorsAtNineAM() {
        let w = item("c", "kind: window\ntitle: 换护照\nstart: 2026-12-23\nend: 2026-12-26\nremind: 1h, 0")
        let t = ReminderPlanner.triggers(items: [w], now: now, defaultEventMinutes: nil, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2026-12-23 08:00"), d("2026-12-23 09:00")])
        #expect(t[0].body == "12月23日 – 12月26日")
        let dl = item("d", "kind: deadline\ntitle: 退课\nstart: 2026-12-24\nremind: 1d")
        #expect(ReminderPlanner.triggers(items: [dl], now: now, defaultEventMinutes: nil, calendar: cal).map(\.fireDate) == [d("2026-12-23 09:00")])
    }

    @Test func pastTriggersAreSkipped() {
        // 开始在 12:10，提前 15 分钟 = 11:55 已经过了；准点的还在
        let e = item("e", "kind: event\ntitle: 开会\nstart: 2026-12-20 12:10\nremind: 15m, 0")
        let t = ReminderPlanner.triggers(items: [e], now: now, defaultEventMinutes: nil, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2026-12-20 12:10")])
        let past = item("f", "kind: event\ntitle: 昨天\nstart: 2026-12-19 10:00\nremind: 0")
        #expect(ReminderPlanner.triggers(items: [past], now: now, defaultEventMinutes: nil, calendar: cal).isEmpty)
    }

    @Test func repeatingItemsUseEachOccurrenceAndExceptions() {
        let r = item("g", """
        kind: event
        title: 跑步
        start: 2026-11-02 07:00
        repeat: weekly:mon,wed
        remind: 10m
        exceptions:
          - date: 2026-12-21
            skip: true
          - date: 2026-12-23
            start: 2026-12-23 18:00
        """)
        let t = ReminderPlanner.triggers(items: [r], now: now, defaultEventMinutes: nil, limit: 3, calendar: cal)
        // 12-21 取消；12-23 挪到晚上；下一次 12-28
        #expect(t.map(\.fireDate) == [d("2026-12-23 17:50"), d("2026-12-28 06:50"), d("2026-12-30 06:50")])
    }

    @Test func defaultAppliesOnlyToTimedEventsWithoutRemind() {
        let timed = item("h", "kind: event\ntitle: 吃饭\nstart: 2026-12-21 18:00")
        let allDay = item("i", "kind: event\ntitle: 生日\nstart: 2026-12-21")
        let dl = item("j", "kind: deadline\ntitle: 截止\nstart: 2026-12-21 18:00")
        let off = item("k", "kind: event\ntitle: 不要提醒\nstart: 2026-12-21 19:00\nremind: none")
        let own = item("l", "kind: event\ntitle: 自己写了\nstart: 2026-12-21 20:00\nremind: 1h")
        let done = item("m", "kind: event\ntitle: 办好了\nstart: 2026-12-21 21:00\nremind: 1h\ndone: true")
        let all = [timed, allDay, dl, off, own, done]
        #expect(ReminderPlanner.triggers(items: all, now: now, defaultEventMinutes: nil, calendar: cal).map(\.title) == ["自己写了"])
        #expect(ReminderPlanner.triggers(items: all, now: now, defaultEventMinutes: 0, calendar: cal).map(\.title) == ["自己写了"])
        let t = ReminderPlanner.triggers(items: all, now: now, defaultEventMinutes: 30, calendar: cal)
        #expect(t.map(\.title) == ["吃饭", "自己写了"])
        #expect(t[0].fireDate == d("2026-12-21 17:30"))
    }

    @Test func dateOnlyItemsStillFireTodayAfterMidnight() {
        // 审查【挡】：过了 0 点 / 1 点，只有日期的今天那一次不能被筛掉
        let morning = d("2026-12-21 08:00")
        let dl = item("u", "kind: deadline\ntitle: 交表\nstart: 2026-12-21\nremind: 0")
        let ev = item("v", "kind: event\ntitle: 生日\nstart: 2026-12-21\nremind: 0")
        let daily = item("w", "kind: event\ntitle: 每天\nstart: 2026-12-01\nrepeat: daily\nremind: 0")
        for it in [dl, ev, daily] {
            let t = ReminderPlanner.triggers(items: [it], now: morning, defaultEventMinutes: nil, calendar: cal)
            #expect(t.first?.fireDate == d("2026-12-21 09:00"), "\(it.title)")
        }
    }

    @Test func horizonCountsFireTimeNotStart() {
        // 第 62 天的事项提前 1 周 = 第 55 天响，要排上；第 70 天准点的不排
        let far = item("x", "kind: event\ntitle: 远的\nstart: 2027-02-20 10:00\nremind: 1w")
        let farther = item("y", "kind: event\ntitle: 更远\nstart: 2027-03-01 10:00\nremind: 0")
        let t = ReminderPlanner.triggers(items: [far, farther], now: now, defaultEventMinutes: nil, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2027-02-13 10:00")])
    }

    @Test func wholeDaysKeepWallClockAcrossDST() {
        // 2027-03-14 美东开始夏令时：提前 1 天仍是前一天 09:00，不是 08:00
        let e = item("z", "kind: event\ntitle: 夏令时\nstart: 2027-03-14 09:00\nremind: 1d, 1h")
        let t = ReminderPlanner.triggers(items: [e], now: d("2027-03-10 12:00"), defaultEventMinutes: nil, calendar: cal)
        #expect(t.map(\.fireDate) == [d("2027-03-13 09:00"), d("2027-03-14 08:00")])
    }

    @Test func capsAtSixtyNearestFirst() {
        let daily = item("n", "kind: event\ntitle: 吃药\nstart: 2026-12-01 08:00\nrepeat: daily\nremind: 0, 5m")
        let t = ReminderPlanner.triggers(items: [daily], now: now, defaultEventMinutes: nil, calendar: cal)
        #expect(t.count == ReminderPlanner.maxPending)
        #expect(t.first?.fireDate == d("2026-12-21 07:55"))
        #expect(t == t.sorted { $0.fireDate < $1.fireDate })
        // 60 个 = 30 天，每天两个
        #expect(t.last?.fireDate == d("2027-01-19 08:00"))
    }
}

@Suite struct FocusItemChoiceTests {
    let categories = FocusCategories.parse("""
    ## 分类
    - 科研
      - agentic judge
        - 读论文
      - 其他科研
    - 杂事
    """)

    @Test func itemWithFocusWritesCategoryPath() {
        let withFocus = item("p", "kind: event\ntitle: 研究：MT-Bench 第三遍\nstart: 2026-12-22 09:30\nfocus: 科研 › agentic judge › 读论文")
        let plain = item("q", "kind: event\ntitle: 买菜\nstart: 2026-12-22 15:00")
        let single = item("r", "kind: event\ntitle: 收拾屋子\nstart: 2026-12-22 16:00\nfocus: 杂事")
        let range = DateInterval(start: d("2026-12-22 00:00"), end: d("2026-12-23 00:00"))
        let occ = [withFocus, plain, single].flatMap { Recurrence.occurrences(of: $0, in: range, calendar: cal) }
        let choices = FocusItemChoice.build(occ, items: [withFocus, plain, single])
        #expect(choices.map(\.title) == ["研究：MT-Bench 第三遍", "买菜", "收拾屋子"])
        #expect(choices[0].label == "科研 › agentic judge › 读论文")
        #expect(choices[0].category == "科研 › agentic judge › 读论文")
        #expect(choices[1].label == "买菜")
        #expect(choices[1].category == nil)
        // 选中后产生的“做什么”文字能被分类正确归类
        #expect(categories.classify(choices[0].label) == ["科研", "agentic judge", "读论文"])
        #expect(categories.classify(choices[2].label) == ["杂事"])
        #expect(categories.classify(choices[1].label) == [FocusCategories.unclassified])
    }

    @Test func arrowSeparatorUnknownPathAndDedupe() {
        let gt = item("aa", "kind: event\ntitle: 读\nstart: 2026-12-22 09:30\nfocus: 科研 > agentic judge > 读论文")
        #expect(gt.focusLabel() == "科研 › agentic judge › 读论文")
        let unknown = item("ab", "kind: event\ntitle: 新方向\nstart: 2026-12-22 10:00\nfocus: 科研 › 新课题")
        // 同标题、不同分类的两件都留下；同标题同分类的只留一件
        let a1 = item("ac", "kind: event\ntitle: 读书\nstart: 2026-12-22 11:00\nfocus: 杂事")
        let a2 = item("ad", "kind: event\ntitle: 读书\nstart: 2026-12-22 12:00\nfocus: 科研 › 其他科研")
        let a3 = item("ae", "kind: event\ntitle: 读书\nstart: 2026-12-22 13:00\nfocus: 杂事")
        let all = [gt, unknown, a1, a2, a3]
        let range = DateInterval(start: d("2026-12-22 00:00"), end: d("2026-12-23 00:00"))
        let occ = all.flatMap { Recurrence.occurrences(of: $0, in: range, calendar: cal) }.sorted { $0.start < $1.start }
        let c = FocusItemChoice.build(occ, items: all, categories: categories)
        #expect(c.map(\.label) == ["科研 › agentic judge › 读论文", "科研 › 新课题", "杂事", "科研 › 其他科研"])
        #expect(c.map(\.notInCategories) == [false, true, false, false])
        // 没有分类表时不标
        #expect(FocusItemChoice.build(occ, items: all).allSatisfy { !$0.notInCategories })
    }

    @Test func focusTextIsNormalized() {
        let messy = item("s", "kind: event\ntitle: x\nstart: 2026-12-22 09:30\nfocus: 科研›agentic judge ›  读论文")
        #expect(messy.focusLabel() == "科研 › agentic judge › 读论文")
        #expect(categories.classify(messy.focusLabel()) == ["科研", "agentic judge", "读论文"])
        let blank = item("t", "kind: event\ntitle: 标题\nstart: 2026-12-22 09:30\nfocus: ›")
        #expect(blank.focusLabel() == "标题")
    }
}
