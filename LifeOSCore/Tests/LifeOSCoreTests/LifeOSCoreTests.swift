import Testing
import Foundation
@testable import LifeOSCore

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }
private let file = URL(fileURLWithPath: "/tmp/事项/x.md")

@Suite struct FrontmatterTests {
    @Test func parsesAndUpdatesWithoutTouchingBody() {
        let text = "---\ntype: life-item\ntitle: \"看牙: 洗牙\"\nstart: 2026-10-20 14:00 # 下午\n---\n带上保险卡\n"
        let doc = Frontmatter.parse(text)
        #expect(doc.fields["title"] == "看牙: 洗牙")
        #expect(doc.fields["start"] == "2026-10-20 14:00")
        let out = Frontmatter.update(text, set: [("start", "2026-10-21 09:00"), ("done", "true"), ("title", nil)])
        #expect(out.contains("start: 2026-10-21 09:00"))
        #expect(out.contains("done: true\n---"))
        #expect(!out.contains("title:"))
        #expect(out.hasSuffix("---\n带上保险卡\n"))
    }
}

@Suite struct LifeItemTests {
    @Test func parsesKindsAndDefaults() {
        let e = LifeItem.parse(text: "---\nkind: event\ntitle: 吃饭\nstart: 2026-10-20 18:00\n---\n", fileURL: file, calendar: cal)!
        #expect(e.kind == .event && e.duration == 3600 && !e.allDay)
        let w = LifeItem.parse(text: "---\nkind: window\ntitle: 换护照\nstart: 2026-10-15\nend: 2026-10-31\nestimate: 90m\n---\n", fileURL: file, calendar: cal)!
        #expect(w.allDay && w.estimateHours == 1.5)
        #expect(cal.component(.day, from: w.end!) == 31 && cal.component(.hour, from: w.end!) == 23)
        #expect(LifeItem.parse(text: "---\ntype: life-inbox\n---\n", fileURL: file) == nil)
    }

    @Test func repeatRules() {
        #expect(RepeatRule.parse("weekly:mon,wed") == .weekly([2, 4]))
        #expect(RepeatRule.parse("monthly:31") == .monthly(31))
        #expect(RepeatRule.weekly([2, 4]).text == "weekly:mon,wed")
        #expect(RepeatRule.weekly([2, 4]).label == "每周一、三")
    }
}

@Suite struct RecurrenceTests {
    @Test func weeklyExpandsInRange() {
        let item = LifeItem(fileURL: file, kind: .event, title: "健身", start: d("2026-10-05 07:00"),
                            end: d("2026-10-05 08:00"), repeatRule: .weekly([2, 4]))
        let range = DateInterval(start: d("2026-10-12"), end: d("2026-10-19"))
        let occ = Recurrence.occurrences(of: item, in: range, calendar: cal)
        #expect(occ.map { cal.component(.day, from: $0.start) } == [12, 14])
        #expect(occ[0].end == d("2026-10-12 08:00"))
        #expect(Set(occ.map(\.id)).count == 2)
    }

    @Test func monthlyClampsToMonthEnd() {
        let item = LifeItem(fileURL: file, kind: .deadline, title: "房租", start: d("2026-10-31 12:00"), repeatRule: .monthly(31))
        let occ = Recurrence.occurrences(of: item, in: DateInterval(start: d("2026-11-01"), end: d("2026-12-01")), calendar: cal)
        #expect(occ.count == 1 && cal.component(.day, from: occ[0].start) == 30)
    }

    @Test func respectsRepeatUntilAndSingleItems() {
        let item = LifeItem(fileURL: file, kind: .event, title: "x", start: d("2026-10-01 09:00"),
                            repeatRule: .daily, repeatUntil: d("2026-10-03"))
        #expect(Recurrence.occurrences(of: item, in: DateInterval(start: d("2026-10-01"), end: d("2026-10-10")), calendar: cal).count == 3)
        let single = LifeItem(fileURL: file, kind: .window, title: "w", start: d("2026-10-01"), end: d("2026-10-20 23:59"))
        #expect(Recurrence.occurrences(of: single, in: DateInterval(start: d("2026-10-10"), end: d("2026-10-11")), calendar: cal).count == 1)
    }
}

/// 重复事项里只改 / 取消单独一次（frontmatter 的 `exceptions`）
@Suite struct RecurrenceExceptionTests {
    /// 每周一、三 18:00–19:00 训练，从 2026-10-05（周一）开始
    private func training(_ exceptions: String = "") -> LifeItem {
        let text = "---\ntype: life-item\nkind: event\ntitle: 训练\nstart: 2026-10-05 18:00\nend: 2026-10-05 19:00\n"
            + "location: 健身房\nrepeat: weekly:mon,wed\n" + exceptions + "---\n正文\n"
        return LifeItem.parse(text: text, fileURL: file, calendar: cal)!
    }
    private func week(_ start: String) -> DateInterval {
        DateInterval(start: d(start), end: cal.date(byAdding: .day, value: 7, to: d(start))!)
    }
    private func days(_ occ: [Occurrence]) -> [Int] { occ.map { cal.component(.day, from: $0.start) } }

    @Test func skipsOneOccurrence() {
        let item = training("exceptions:\n  - date: 2026-11-04      # 原本那一次的日期\n    skip: true\n")
        #expect(item.exceptions.count == 1 && item.exceptions[0].skip)
        let occ = Recurrence.occurrences(of: item, in: week("2026-11-02"), calendar: cal)
        #expect(days(occ) == [2])
        #expect(!occ[0].adjusted)
        // 其他周照常
        #expect(days(Recurrence.occurrences(of: item, in: week("2026-11-09"), calendar: cal)) == [9, 11])
    }

    @Test func movesTimeOnSameDay() {
        let item = training("exceptions:\n  - date: 2026-11-04\n    start: 2026-11-04 20:00\n    end: 2026-11-04 21:00\n")
        let occ = Recurrence.occurrences(of: item, in: week("2026-11-02"), calendar: cal)
        #expect(days(occ) == [2, 4])
        let moved = occ[1]
        #expect(moved.start == d("2026-11-04 20:00") && moved.end == d("2026-11-04 21:00"))
        #expect(moved.adjusted && moved.seriesStart == d("2026-11-04 18:00"))
        #expect(moved.id == item.id + "@2026-11-04")
        #expect(moved.adjustedSummary(calendar: cal) == "已调整（原 18:00）")
        #expect(!occ[0].adjusted && occ[0].start == d("2026-11-02 18:00"))
    }

    @Test func movesToAnotherDay() {
        // 只写 start：按原时长平移
        let item = training("exceptions:\n  - date: 2026-11-04\n    start: 2026-11-06 20:00\n")
        let wed = DateInterval(start: d("2026-11-04"), end: d("2026-11-05"))
        let fri = DateInterval(start: d("2026-11-06"), end: d("2026-11-07"))
        #expect(Recurrence.occurrences(of: item, in: wed, calendar: cal).isEmpty)
        let occ = Recurrence.occurrences(of: item, in: fri, calendar: cal)
        #expect(occ.count == 1 && occ[0].start == d("2026-11-06 20:00") && occ[0].end == d("2026-11-06 21:00"))
        #expect(occ[0].adjusted && occ[0].touches(day: d("2026-11-06"), calendar: cal))
        // 只写日期：时间沿用 18:00
        let dateOnly = training("exceptions:\n  - date: 2026-11-04\n    start: 2026-11-05\n")
        let thu = Recurrence.occurrences(of: dateOnly, in: DateInterval(start: d("2026-11-05"), end: d("2026-11-06")), calendar: cal)
        #expect(thu.count == 1 && thu[0].start == d("2026-11-05 18:00") && thu[0].end == d("2026-11-05 19:00"))
    }

    @Test func changesNoteLocationAndTitleOnly() {
        let item = training("exceptions:\n  - date: 2026-11-02\n    title: 训练（腿）\n    location: 学校体育馆\n    note: \"带护膝: 两副\"\n")
        let occ = Recurrence.occurrences(of: item, in: week("2026-11-02"), calendar: cal)
        #expect(days(occ) == [2, 4])
        let o = occ[0]
        #expect(o.title == "训练（腿）" && o.location == "学校体育馆" && o.subtitle == "学校体育馆")
        #expect(o.note == "带护膝: 两副" && o.adjusted)
        #expect(o.start == d("2026-11-02 18:00") && o.end == d("2026-11-02 19:00"))
        #expect(o.adjustedSummary(calendar: cal) == "已调整 · 带护膝: 两副")
        #expect(occ[1].title == "训练" && occ[1].location == "健身房" && occ[1].note.isEmpty && !occ[1].adjusted)
        // 原来的系列字段不变
        #expect(item.title == "训练" && item.location == "健身房" && item.body == "正文")
    }

    @Test func weekBoundaries() {
        // 下周一（11-09）挪到本周日（11-08）：算本周，不算下周
        let item = training("exceptions:\n  - date: 2026-11-09\n    start: 2026-11-08 10:00\n"
            + "  - date: 2026-11-04\n    start: 2026-11-10 18:00\n")
        // 本周 11-02（周一）… 11-09 0 点（不含）：周一原样，周三挪出去了，周日挪进来了
        let this = Recurrence.occurrences(of: item, in: DateInterval(start: d("2026-11-02"), end: d("2026-11-09")), calendar: cal)
        #expect(days(this) == [2, 8])
        #expect(this[1].seriesStart == d("2026-11-09 18:00"))
        // 下周：周一挪走了，周二是从上周三挪来的，周三照常
        let next = Recurrence.occurrences(of: item, in: DateInterval(start: d("2026-11-09"), end: d("2026-11-16")), calendar: cal)
        #expect(days(next) == [10, 11])
        #expect(next[0].adjusted && !next[1].adjusted)
        // 结果按时间排好
        #expect(next.map(\.start) == next.map(\.start).sorted())
    }

    @Test func noExceptionsIsUnchanged() {
        let plain = training()
        #expect(plain.exceptions.isEmpty)
        let range = DateInterval(start: d("2026-10-01"), end: d("2026-12-01"))
        let a = Recurrence.occurrences(of: plain, in: range, calendar: cal)
        #expect(a.count == 17 && a.allSatisfy { !$0.adjusted && $0.note.isEmpty && $0.title == "训练" })
        #expect(a.allSatisfy { $0.seriesStart == $0.start && $0.end == $0.start.addingTimeInterval(3600) })
        // 例外对不上任何一次（不是周一、三）或格式不对：等于没写
        let stray = training("exceptions:\n  - date: 2026-11-03\n    skip: true\n  - skip: true\n")
        #expect(stray.exceptions.count == 1)
        let b = Recurrence.occurrences(of: stray, in: range, calendar: cal)
        #expect(b.map(\.id) == a.map(\.id) && b.map(\.start) == a.map(\.start) && b.map(\.end) == a.map(\.end))
        // 不重复的事项不受 exceptions 影响
        let single = LifeItem.parse(text: "---\ntitle: 看牙\nstart: 2026-11-04 09:00\nexceptions:\n  - date: 2026-11-04\n    skip: true\n---\n",
                                    fileURL: file, calendar: cal)!
        let s = Recurrence.occurrences(of: single, in: week("2026-11-02"), calendar: cal)
        #expect(s.count == 1 && s[0].id == single.id && s[0].seriesStart == nil && !s[0].adjusted)
    }

    @Test func writesExceptionsBackToFrontmatter() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-exc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("训练.md")
        let original = "---\ntype: life-item\nkind: event\ntitle: 训练\nstart: 2026-10-05 18:00\nend: 2026-10-05 19:00\n"
            + "repeat: weekly:mon,wed\nadded_by: user\n---\n正文\n"
        try original.write(to: url, atomically: true, encoding: .utf8)
        let store = VaultStore(root: dir)
        func load() -> LifeItem { LifeItem.parse(text: try! String(contentsOf: url, encoding: .utf8), fileURL: url, calendar: cal)! }

        try store.setException(RecurrenceException(date: d("2026-11-04"), skip: true), forSeriesDate: d("2026-11-04 18:00"),
                               of: load(), calendar: cal)
        try store.setException(RecurrenceException(date: d("2026-11-02"), start: d("2026-11-02 20:00"), end: d("2026-11-02 21:00"),
                                                   note: "改到晚上"), forSeriesDate: d("2026-11-02"), of: load(), calendar: cal)
        var text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("exceptions:\n  - date: 2026-11-02\n    start: 2026-11-02 20:00\n    end: 2026-11-02 21:00\n    note: 改到晚上\n  - date: 2026-11-04\n    skip: true\n---\n正文\n"))
        #expect(load().exceptions.count == 2 && load().repeatRule == .weekly([2, 4]))
        // 改普通字段不碰列表；删掉列表里的一条，再删最后一条后字段整个消失
        try store.updateItem(at: url, set: [("added_by", "agent")])
        #expect(load().exceptions.count == 2)
        try store.setException(nil, forSeriesDate: d("2026-11-04"), of: load(), calendar: cal)
        #expect(load().exceptions.map(\.date) == [d("2026-11-02")])
        try store.setException(nil, forSeriesDate: d("2026-11-02"), of: load(), calendar: cal)
        text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == original.replacingOccurrences(of: "added_by: user", with: "added_by: agent"))
        // 用 update 删掉块状字段时，缩进行一起删
        let block = "---\na: 1\nexceptions:\n  - date: 2026-11-02\n    skip: true\nb: 2\n---\n"
        #expect(Frontmatter.update(block, set: [("exceptions", nil)]) == "---\na: 1\nb: 2\n---\n")
    }
}

@Suite struct ClassScheduleTests {
    @Test func parsesCommonFormats() {
        let a = ClassSchedule.parse("Tue/Thu 2:00–2:50pm")
        #expect(a == [ClassMeeting(weekdays: [3, 5], startMinute: 14 * 60, endMinute: 14 * 60 + 50, sections: [])])
        let b = ClassSchedule.parse("Mon/Wed 14:00–15:15")[0]
        #expect(b.weekdays == [2, 4] && b.startMinute == 840 && b.endMinute == 915)
        let c = ClassSchedule.parse("Tue/Thu 9:30–10:45am")[0]
        #expect(c.startMinute == 570)
        let e = ClassSchedule.parse("TR 11:00-12:15pm")[0]
        #expect(e.weekdays == [3, 5] && e.startMinute == 660 && e.endMinute == 735)
        #expect(ClassSchedule.parse("完全异步（无固定上课时间）").isEmpty)
    }

    @Test func picksSection() {
        let s = "MWF 9:30–10:20 (A/GR) · MWF 11:00–11:50 (B)"
        #expect(ClassSchedule.parse(s).count == 2)
        let mine = ClassSchedule.meetings(s, section: "B")
        #expect(mine.count == 1 && mine[0].startMinute == 660 && mine[0].weekdays == [2, 4, 6])
        #expect(ClassSchedule.meetings(s, section: nil).count == 2)
    }
}

@Suite struct CourseOSBridgeTests {
    let table = """
    | id | course | title | event_kind | when | estimated_workload | category | submitted | status |
    |---|---|---|---|---|---|---|---|---|
    | a | CS-1331 | Exam 02 | exam | 2026-10-14 | 6h | notice |  | pending |
    | b | CS-1331 | HW \\| 2 | due | 2026-10-14 20:00 | 4h | task | true | pending |
    | c | APPH | Cleanup | other | 2026-10-11 09:00 |  | optional |  | ignored |
    """

    @Test func parsesTable() {
        let rows = CourseOSBridge.parseTable(table, calendar: cal)
        #expect(rows.count == 3)
        #expect(rows[1].title == "HW | 2" && rows[1].done && rows[1].workloadHours == 4)
        #expect(!rows[0].hasTime && rows[2].ignored)
    }

    @Test func buildsOccurrencesRespectingLayers() {
        let snap = CourseOSSnapshot(
            semesterRoot: file,
            courses: [.init(id: "CS-1331", directory: "", schedule: "MWF 9:30–10:20 (A/GR) · MWF 11:00–11:50 (B)", location: "")],
            entries: CourseOSBridge.parseTable(table, calendar: cal), subtasks: [])
        var config = LifeConfig()
        config.courseos.sections = ["CS-1331": "B"]
        config.courseos.classesUntil = "2026-10-13"
        let range = DateInterval(start: d("2026-10-12"), end: d("2026-10-19"))
        let occ = CourseOSBridge.occurrences(snap, in: range, config: config, calendar: cal)
        let classes = occ.filter { $0.style == .classSession }
        #expect(classes.count == 1 && cal.component(.hour, from: classes[0].start) == 11)
        #expect(occ.contains { $0.style == .courseExam && $0.allDay })
        #expect(!occ.contains { $0.courseItemID == "c" })
        config.layers.courseDeadlines = false
        #expect(CourseOSBridge.occurrences(snap, in: range, config: config, calendar: cal).allSatisfy { $0.style == .classSession })
    }
}

@Suite struct LifeConfigTests {
    @Test func semesterPathResolvesAbsoluteAndRelative() {
        let vault = URL(fileURLWithPath: "/Users/a/Desktop/SharedDocs/Obsidian/LifeOS")
        var link = LifeConfig.CourseOSLink()
        link.semester = ""
        #expect(link.resolvedSemesterURL(vault: vault) == nil)

        link.semester = "/Users/a/Desktop/SharedDocs/Obsidian/GT-semseters/2026Fall"
        #expect(link.resolvedSemesterURL(vault: vault)?.path == link.semester)

        // 兄弟目录：换一台电脑、换用户名也该解析到同样的相对位置
        link.semester = "../GT-semseters/2026Fall"
        let vaultOnOtherMac = URL(fileURLWithPath: "/Users/b/Desktop/SharedDocs/Obsidian/LifeOS")
        #expect(link.resolvedSemesterURL(vault: vaultOnOtherMac)?.path
                == "/Users/b/Desktop/SharedDocs/Obsidian/GT-semseters/2026Fall")
    }

    @Test func relativePathFindsCommonAncestor() {
        let vault = URL(fileURLWithPath: "/Users/a/Desktop/SharedDocs/Obsidian/LifeOS")
        let semester = URL(fileURLWithPath: "/Users/a/Desktop/SharedDocs/Obsidian/GT-semseters/2026Fall")
        #expect(LifeConfig.CourseOSLink.relativePath(from: vault, to: semester) == "../GT-semseters/2026Fall")

        // 没有共同上级（不同磁盘）就退回 nil，调用方存绝对路径
        let elsewhere = URL(fileURLWithPath: "/Volumes/External/GT-semseters/2026Fall")
        #expect(LifeConfig.CourseOSLink.relativePath(from: vault, to: elsewhere) == nil)
    }
}

@Suite struct InsightsTests {
    @Test func spreadsCourseworkBeforeDue() {
        let due = Occurrence(id: "x", style: .courseDue, title: "HW", start: d("2026-10-16 09:00"), workloadHours: 6)
        let loads = Insights.loads([due], calendar: cal)
        // 上午截止：不算当天，摊到 14、15 日
        #expect(loads[d("2026-10-15")]?.courseworkHours == 3)
        #expect(loads[d("2026-10-14")]?.courseworkHours == 3)
        #expect(loads[d("2026-10-16")] == nil)
    }

    @Test func hintsOverlapAndExamEve() {
        let dinner = Occurrence(id: "d", style: .event, title: "吃饭", start: d("2026-10-13 19:00"), end: d("2026-10-13 21:00"), itemID: "d")
        let review = Occurrence(id: "r", style: .event, title: "复习课", start: d("2026-10-13 20:00"), end: d("2026-10-13 22:00"))
        let exam = Occurrence(id: "e", style: .courseExam, title: "Exam 02", subtitle: "CS-1331", start: d("2026-10-14"), allDay: true)
        let hints = Insights.hints(for: dinner, among: [dinner, review, exam], loads: [:], calendar: cal)
        #expect(hints.count == 2)
        #expect(hints.contains { $0.text.contains("复习课") })
        #expect(hints.contains { $0.text.contains("第二天有考试") })
    }

    @Test func freeSlotsPreferLightDays() {
        let busy = Occurrence(id: "c", style: .classSession, title: "c", start: d("2026-10-15 09:00"), end: d("2026-10-15 20:30"))
        let loads = Insights.loads([busy], calendar: cal)
        let slots = Insights.freeSlots(from: d("2026-10-15 08:00"), until: d("2026-10-16"), hours: 1, among: [busy],
                                       loads: loads, calendar: cal)
        #expect(slots.count == 1)  // 15 日 20:30 之后只剩 30 分钟，不够
        #expect(slots[0].interval.start == d("2026-10-16 09:00"))
    }

    @Test func upcomingShowsOnlyWithinReminder() {
        let now = d("2026-10-15 10:00")
        let soon = LifeItem(fileURL: URL(fileURLWithPath: "/a"), kind: .deadline, title: "交税", start: d("2026-10-17 12:00"))
        let later = LifeItem(fileURL: URL(fileURLWithPath: "/b"), kind: .deadline, title: "退租", start: d("2026-11-30 12:00"))
        let done = LifeItem(fileURL: URL(fileURLWithPath: "/c"), kind: .deadline, title: "x", start: d("2026-10-16 12:00"), done: true)
        let ending = LifeItem(fileURL: URL(fileURLWithPath: "/d"), kind: .window, title: "买菜", start: d("2026-10-12"), end: d("2026-10-16 23:59"))
        let titles = Insights.upcoming([soon, later, done, ending], now: now, calendar: cal).map(\.title)
        #expect(titles == ["买菜", "交税"])
    }
}

@Suite struct VaultStoreTests {
    @Test func createMoveAndInbox() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultStore(root: root)
        let url = try store.createItem(kind: .event, title: "看牙", start: d("2026-10-20 14:00"),
                                       end: d("2026-10-20 15:00"), startHasTime: true, location: "Midtown", calendar: cal)
        let url2 = try store.createItem(kind: .event, title: "看牙", start: d("2026-10-20 16:00"), end: nil, startHasTime: true, calendar: cal)
        #expect(url != url2)
        let item = store.loadItems(calendar: cal).first { $0.fileURL.lastPathComponent == url.lastPathComponent }!
        try store.move(item, to: d("2026-10-21 09:00"), calendar: cal)
        let moved = store.loadItems(calendar: cal).first { $0.fileURL.lastPathComponent == url.lastPathComponent }!
        #expect(moved.start == d("2026-10-21 09:00") && moved.end == d("2026-10-21 10:00") && moved.location == "Midtown")

        try store.appendInbox("下周三前去银行改地址")
        try store.appendInbox("买牙膏")
        #expect(store.inboxLines() == ["下周三前去银行改地址", "买牙膏"])
        try store.removeInbox("买牙膏")
        #expect(store.inboxLines() == ["下周三前去银行改地址"])
    }
}

@Suite struct HealthTests {
    @Test func parsesTargetsAndMeals() {
        let targets = HealthStore.parseTargets("---\ntype: health-targets\nkcal: 2500\nprotein: 130 g\ncarbs: 330\nfat: 60\n---\n")!
        #expect(targets == Nutrition(kcal: 2500, protein: 130, carbs: 330, fat: 60))
        let text = """
        ---
        type: health-diet
        date: 2026-10-22
        ---
        # 2026-10-22 饮食

        | 时间 | 吃了什么 | 热量 | 蛋白质 | 碳水 | 脂肪 |
        |---|---|---|---|---|---|
        | 08:30 | 两个鸡蛋、一碗燕麦 | ~390 | 20 g | 45 | 14 |
        | 12:40 | Chick-fil-A 烤鸡块 12 块 |  |  |  |  |

        ## 建议
        | 不是 | 饮食表 |
        |---|---|
        | x | y |
        """
        let meals = HealthStore.parseMeals(text)
        #expect(meals.count == 2)
        #expect(meals[0].nutrition == Nutrition(kcal: 390, protein: 20, carbs: 45, fat: 14))
        #expect(!meals[1].isEstimated && meals[1].text == "Chick-fil-A 烤鸡块 12 块")
        let day = DietDay(date: d("2026-10-22"), meals: meals)
        #expect(day.total.kcal == 390 && day.pendingCount == 1)
    }

    @Test func periodsAndSummaries() {
        // 2026-10-29 是周四；和 App 一样周一起
        var cal = cal
        cal.firstWeekday = 2
        let week = HealthPeriod(scale: .week, anchor: d("2026-10-29"))
        let days = week.days(calendar: cal)
        #expect(days.count == 7 && cal.isDate(days[0], inSameDayAs: d("2026-10-26")))
        #expect(HealthPeriod(scale: .month, anchor: d("2026-10-29")).days(calendar: cal).count == 31)
        #expect(HealthPeriod(scale: .day, anchor: d("2026-10-29")).days(calendar: cal).count == 1)
        #expect(cal.isDate(week.stepped(-1, calendar: cal).days(calendar: cal)[0], inSameDayAs: d("2026-10-19")))
        let nov = HealthPeriod(scale: .month, anchor: d("2026-10-29")).stepped(1, calendar: cal)
        #expect(nov.days(calendar: cal).count == 30)

        var s = HealthSnapshot.empty
        s.sleep = [
            SleepNight(date: d("2026-10-27"), bedtime: "23:30", wake: "07:30", minutes: 480),
            SleepNight(date: d("2026-10-28"), bedtime: "00:30", wake: "08:30", minutes: 480),
            SleepNight(date: d("2026-10-30"), bedtime: nil, wake: "08:00", minutes: nil),
            SleepNight(date: d("2026-11-02"), bedtime: "01:00", wake: "09:00", minutes: 480),
        ]
        let sum = s.sleepSummary(in: week.interval(calendar: cal))
        #expect(sum.nights.count == 3 && sum.averageMinutes == 480)
        // 23:30 和 00:30 平均是 00:00，不是中午
        #expect(sum.averageBedtime == "00:00")
        #expect(sum.averageWake == "08:00")
        #expect(HealthSnapshot.bedtimeHour("00:30") == 24.5 && HealthSnapshot.bedtimeHour("23:30") == 23.5)

        let url = URL(fileURLWithPath: "/tmp/x.md")
        s.sessions = [
            HealthSession(fileURL: url, date: d("2026-10-26"), kind: .strength, title: "上肢", volume: 3000, note: ""),
            HealthSession(fileURL: url, date: d("2026-10-26"), kind: .run, title: "跑", distanceKm: 2, minutes: 14, note: ""),
            HealthSession(fileURL: url, date: d("2026-10-27"), kind: .strength, title: "下肢", volume: 5000, note: ""),
            HealthSession(fileURL: url, date: d("2026-10-20"), kind: .strength, title: "上周", volume: 999, note: ""),
        ]
        let f = s.fitnessSummary(in: week.interval(calendar: cal), calendar: cal)
        #expect(f.sessions.count == 3 && f.activeDays == 2 && f.strengthCount == 2 && f.runCount == 1)
        #expect(f.volume == 8000 && f.runKm == 2 && f.pace == 7)

        let avg = Nutrition.average([Nutrition(kcal: 2000, micros: ["sodium": 3000]), Nutrition(kcal: 3000)])
        #expect(avg?.kcal == 2500 && avg?.micros["sodium"] == 3000)
        #expect(Nutrition.average([]) == nil)
    }

    @Test func recipesShoppingAndPrep() throws {
        let text = """
        ---
        type: recipe
        name: 孜然猪肉土豆卷
        meal: 备餐
        batch: 8
        kcal: 850
        protein: 34
        carbs: 80
        fat: 38
        sodium: 650
        ---
        # 孜然猪肉土豆卷

        ## 材料
        | 材料 | 一份用量 | 在哪买 |
        |---|---|---|
        | 卷饼皮 | 1 张 | 超市 |
        | 猪绞肉 | 1/4 包（4 oz） | Weee |
        | 土豆 | 100 g | 超市 |
        | 孜然粉 | 适量 | 家里有 |
        | 青椒 | 适量 | 超市 |

        ## 做法
        1. 米饭晾凉
        2、肉先炒

        ## 变化
        换成鸡肉碎更瘦。
        """
        let url = URL(fileURLWithPath: "/tmp/食谱/孜然猪肉土豆卷.md")
        let r = try #require(HealthStore.parseRecipe(text, url: url))
        #expect(r.name == "孜然猪肉土豆卷" && r.meal == "备餐" && r.batch == 8)
        #expect(r.nutrition?.kcal == 850 && r.nutrition?.micros["sodium"] == 650)
        #expect(r.ingredients.count == 5 && r.ingredients[1].quantity?.value == 0.25 && r.ingredients[1].quantity?.unit == "包")
        #expect(r.steps == ["米饭晾凉", "肉先炒"] && r.notes.contains("鸡肉碎"))
        #expect(HealthStore.parseRecipe("---\ntype: note\n---\n", url: url) == nil)

        var other = r
        other.name = "西红柿炒蛋卷"
        other.ingredients = [Ingredient(name: "土豆", amount: "50 g", store: "超市"), Ingredient(name: "鸡蛋", amount: "2 个", store: "超市")]
        let items = ShoppingList.items(for: [(r, 4), (other, 2)])
        #expect(items.map(\.text).contains("土豆 500 g（孜然猪肉土豆卷 ×4、西红柿炒蛋卷 ×2）"))
        #expect(items.map(\.text).contains("猪绞肉 1 包（孜然猪肉土豆卷 ×4）"))
        #expect(items.map(\.text).contains("青椒 适量（孜然猪肉土豆卷 ×4）"))
        #expect(!items.contains { $0.text.hasPrefix("孜然粉") })
        #expect(Set(items.map(\.store)) == ["超市", "Weee"])

        var list = ShoppingList.adding(items, to: nil)
        list = ShoppingList.adding([ShoppingItem(store: "Amazon", text: "链条油", done: false)] + items, to: list)
        var parsed = ShoppingList.parse(list)
        #expect(parsed.count == items.count + 1)
        list = ShoppingList.toggling(parsed.first { $0.text.hasPrefix("土豆") }!, in: list)
        parsed = ShoppingList.parse(list)
        #expect(parsed.first { $0.text.hasPrefix("土豆") }?.done == true)
        list = ShoppingList.clearingDone(list)
        parsed = ShoppingList.parse(list)
        #expect(!parsed.contains { $0.text.hasPrefix("土豆") } && parsed.contains { $0.store == "Amazon" })
        // 段清空了标题也删
        for i in parsed where i.store == "Weee" { list = ShoppingList.toggling(i, in: list) }
        #expect(!ShoppingList.clearingDone(list).contains("## Weee"))

        let fridge = PrepBatch(made: d("2026-11-01"), name: "孜然猪肉土豆卷", count: 4, left: 4, place: "冷藏",
                               useBy: PrepBatch.defaultUseBy(made: d("2026-11-01"), place: "冷藏", calendar: cal))
        var freezer = fridge
        freezer.place = "冷冻"
        freezer.useBy = PrepBatch.defaultUseBy(made: d("2026-11-01"), place: "冷冻", calendar: cal)
        var prep = MealPrep.adding(fridge, to: nil, calendar: cal)
        prep = MealPrep.adding(freezer, to: prep, calendar: cal)
        var batches = MealPrep.parse(prep, calendar: cal)
        #expect(batches.count == 2 && batches[0].useBy == d("2026-11-04") && batches[1].useBy == d("2026-12-31"))
        prep = MealPrep.settingLeft(batches[0], to: 3, in: prep, calendar: cal)
        batches = MealPrep.parse(prep, calendar: cal)
        #expect(batches[0].left == 3 && batches[1].left == 4)

        // 吃一份：按表头把营养填进饮食表
        let row = HealthStore.mealRow(header: HealthStore.tableColumns, time: "12:30", text: "孜然猪肉土豆卷 ×1", nutrition: r.nutrition)
        #expect(row == "| 12:30 | 孜然猪肉土豆卷 ×1 | 850 | 34 | 80 | 38 | 650 |  |  |  |  |  |  |  |")
        #expect(HealthStore.parseMeals("| 时间 | 吃了什么 | 热量 | 蛋白质 | 碳水 | 脂肪 | 钠 |\n|---|---|---|---|---|---|---|\n" + row)
            .first?.nutrition?.micros["sodium"] == 650)
    }

    @Test func cumulativeMonthSpending() {
        func e(_ day: String, _ amount: Double, _ kind: LedgerEntry.Kind = .expense) -> LedgerEntry {
            LedgerEntry(id: day + "\(amount)", date: d(day), text: "", category: "吃", amount: amount, kind: kind, account: "")
        }
        let f = FinanceSnapshot(entries: [e("2026-10-02", 10), e("2026-10-02", 5), e("2026-10-05", 20), e("2026-10-06", 99, .income),
                                          e("2026-09-30", 7)], accounts: [], subscriptions: [], budget: ["吃": 300, "玩": 50])
        let all = f.cumulativeSpending(inMonthOf: d("2026-10-15"), calendar: cal)
        #expect(all.count == 31 && all[0].total == 0 && all[1].total == 15 && all[4].total == 35 && all[30].total == 35)
        #expect(f.cumulativeSpending(inMonthOf: d("2026-10-15"), through: d("2026-10-05"), calendar: cal).count == 5)
        #expect(f.totalBudget == 350)
    }

    @Test func weightsPlanAndSleepComparison() throws {
        let text = """
        ---
        type: health-weight
        ---
        | 日期 | 体重（lb） | 备注 |
        |---|---|---|
        | 2026-10-22 | 144 lb（65.3 kg） | 起点 |
        | 2026-10-29 | 65.8 kg | |
        | 2026-11-05 | 146.2 | |
        | 不是日期 | 1 | |
        """
        let w = HealthStore.parseWeights(text, calendar: cal)
        #expect(w.count == 3 && w[0].lb == 144 && w[0].note == "起点")
        #expect(abs(w[1].lb - 145.06) < 0.01)
        #expect(HealthStore.parseWeightInput("65.8 kg").map { abs($0 - 145.06) < 0.01 } == true)
        #expect(HealthStore.parseWeightInput("145磅") == 145 && HealthStore.parseWeightInput("重") == nil)

        let plan = HealthStore.parseWeightPlan("---\nsince: 2026-10-29\nweight_gain_min: 0.5\nweight_gain_max: 1\n---\n", calendar: cal)
        #expect(plan?.minKgPerMonth == 0.5 && plan?.maxKgPerMonth == 1)
        var s = HealthSnapshot.empty
        s.weights = w
        s.weightPlan = plan
        // 起点：目标生效那天（含）之前最近一次
        #expect(s.weightBaseline?.date == d("2026-10-29"))
        let band = plan!.band(from: s.weightBaseline!, at: d("2026-10-29").addingTimeInterval(30.44 * 86400))
        #expect(abs(band.low - (w[1].lb + 0.5 / WeightEntry.kgPerLb)) < 0.01 && abs(band.high - (w[1].lb + 1 / WeightEntry.kgPerLb)) < 0.01)
        #expect(s.weightChange(days: 7, until: d("2026-11-05"), calendar: cal).map { abs($0 - 1.14) < 0.01 } == true)
        #expect(HealthStore.parseWeightPlan("---\nweight_gain_min: -0.5\nweight_gain_max: -1\n---\n", calendar: cal)?.minKgPerMonth == -0.5)

        // 体重写入：同一天替换、按日期插入
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vault) }
        let store = HealthStore(vault: vault)
        #expect(try store.recordWeight(day: d("2026-11-05"), value: "146", calendar: cal) == nil)
        try store.recordWeight(day: d("2026-10-29"), value: "65.8 kg", calendar: cal)
        try store.recordWeight(day: d("2026-11-05"), value: "146.4", calendar: cal)
        #expect(store.loadWeights(calendar: cal).map(\.lb) == [145.1, 146.4])
        #expect(throws: HealthStore.WeightEntryError.badWeight("很重")) { try store.recordWeight(day: d("2026-11-06"), value: "很重", calendar: cal) }

        let nights = [
            SleepNight(date: d("2026-10-27"), bedtime: nil, wake: nil, minutes: 420),  // 10/26 练了
            SleepNight(date: d("2026-10-28"), bedtime: nil, wake: nil, minutes: 480),  // 10/27 练了
            SleepNight(date: d("2026-10-29"), bedtime: nil, wake: nil, minutes: 540),  // 10/28 没练；这天考试
            SleepNight(date: d("2026-10-30"), bedtime: nil, wake: "08:00", minutes: nil),
        ]
        let c = SleepComparison.compute(nights, trainingDays: [d("2026-10-26"), d("2026-10-27")],
                                        examDays: [d("2026-10-29")], calendar: cal)
        #expect(c.afterTraining == 450 && c.afterTrainingCount == 2)
        #expect(c.afterRest == 540 && c.afterRestCount == 1)
        #expect(c.beforeExam == 540 && c.beforeExamCount == 1)
    }

    @Test func completeDaysAndTargetsAtTheTime() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vault) }
        let store = HealthStore(vault: vault)
        let fm = FileManager.default
        try fm.createDirectory(at: store.dietDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: store.targetHistoryDir, withIntermediateDirectories: true)
        try "---\ntype: health-targets\nkcal: 2800\nprotein: 130\nsince: 2026-10-29\n---\n"
            .write(to: store.targetsURL, atomically: true, encoding: .utf8)
        try "---\ntype: health-targets\nkcal: 2500\nprotein: 130\nsince: 2026-10-22\n---\n"
            .write(to: store.targetHistoryDir.appendingPathComponent("2026-10-22.md"), atomically: true, encoding: .utf8)
        func day(_ date: String, complete: String? = nil, kcal: Int?) throws {
            let flag = complete.map { "complete: \($0)\n" } ?? ""
            let row = kcal.map { "| 12:00 | 饭 | \($0) | 30 | 1 | 1 |" } ?? "| 12:00 | 饭 |  |  |  |  |"
            try "---\ntype: health-diet\ndate: \(date)\n\(flag)---\n| 时间 | 吃了什么 | 热量 | 蛋白质 | 碳水 | 脂肪 |\n|---|---|---|---|---|---|\n\(row)\n"
                .write(to: store.dietURL(d(date), calendar: cal), atomically: true, encoding: .utf8)
        }
        try day("2026-10-26", kcal: 2400)                     // 没写 = 过去的日子算记全
        try day("2026-10-27", complete: "false", kcal: 900)   // 只记了一半
        try day("2026-10-28", kcal: nil)                      // 只有待估算的，不算
        try day("2026-10-29", kcal: 1200)                     // 今天还在吃，不算
        try day("2026-10-30", complete: "true", kcal: 2600)   // 写了记全，就算（哪怕是“今天”）

        let s = store.load(calendar: cal)
        let today = d("2026-10-29")
        #expect(s.completeDays(last: 7, until: today, today: today, calendar: cal).map(\.total.kcal) == [2400])
        #expect(s.day(d("2026-10-30"), calendar: cal).isComplete(today: d("2026-10-30"), calendar: cal))

        #expect(s.targetHistory.map(\.targets.kcal) == [2500, 2800])
        #expect(s.targets(on: d("2026-10-28"), calendar: cal)?.kcal == 2500)
        #expect(s.targets(on: d("2026-10-29"), calendar: cal)?.kcal == 2800)
        // 比最早一份还早：用最早那份
        #expect(s.targets(on: d("2026-10-01"), calendar: cal)?.kcal == 2500)
        // 没有历史：退回现在的目标
        var bare = HealthSnapshot.empty
        bare.targets = Nutrition(kcal: 2000)
        #expect(bare.targets(on: today, calendar: cal)?.kcal == 2000)
    }

    @Test func appendsRowAfterTableAndCreatesFile() {
        let text = "---\ntype: health-diet\n---\n\(HealthStore.tableHeader)\n| 08:30 | 鸡蛋 | 150 | 12 | 1 | 10 |\n\n## 建议\n多吃蛋白\n"
        let out = HealthStore.insertRow("| 12:00 | 鸡块 |  |  |  |  |", into: text)
        #expect(out.contains("| 08:30 | 鸡蛋 | 150 | 12 | 1 | 10 |\n| 12:00 | 鸡块 |  |  |  |  |\n\n## 建议"))
        let fresh = HealthStore.newDayFile(d("2026-10-22"), calendar: cal, firstRow: "| 09:00 | 燕麦 |  |  |  |  |")
        #expect(HealthStore.parseMeals(fresh).count == 1)
        #expect(Frontmatter.parse(fresh).fields["date"] == "2026-10-22")
    }

    @Test func parsesTestsInFileOrderAndTrainingTable() {
        let t = HealthStore.parseTest("---\ntype: health-test\ndate: 2026-10-22\ntitle: 起点\nweight: 65 kg\npushups: 25\nmile:\n---\n",
                                      fileURL: file, calendar: cal)!
        #expect(t.fields.map(\.key) == ["weight", "pushups"])
        let body = "## 报名\n文字\n\n## 练什么（前 4 周）\n| 动作 | 组×次 |\n|---|---|\n| 卧推 | 3×8 |\n| 肩推 | 3×10 |\n\n## 时间\n…"
        let plan = TrainingPlan.firstTable(in: body)!
        #expect(plan.heading.hasPrefix("练什么") && plan.rows.count == 2 && plan.rows[0] == ["卧推", "3×8"])
        let item = LifeItem.parse(text: "---\ntitle: 力量\nstart: 2026-10-23 12:00\nplugin: Health\n---\n", fileURL: file, calendar: cal)!
        #expect(item.plugin == "health")
        let weeks = [["10/22 那一周", "2 km"], ["10/27 那一周", "2.5 km"], ["11/3 那一周", "3 km"]]
        #expect(TrainingPlan.rows(weeks, for: d("2026-10-29 11:00"), calendar: cal) == [["10/27 那一周", "2.5 km"]])
        #expect(TrainingPlan.rows(weeks, for: d("2026-10-22 11:00"), calendar: cal) == [["10/22 那一周", "2 km"]])
        #expect(TrainingPlan.rows(plan.rows, for: d("2026-10-29"), calendar: cal) == plan.rows)
    }

    @Test func configPluginsDefaultOff() throws {
        let old = try JSONDecoder().decode(LifeConfig.self, from: Data("{\"layers\":{\"classes\":true,\"courseDeadlines\":true,\"courseOptional\":false}}".utf8))
        #expect(old.plugins.health == false)
        let on = try JSONDecoder().decode(LifeConfig.self, from: Data("{\"plugins\":{\"health\":true}}".utf8))
        #expect(on.plugins.health && !on.plugins.things && !on.plugins.finance)
    }

    @Test func bodySessionsAndWeekStats() {
        let body = HealthStore.parseBody("---\ntype: health-body\nupdated: 2026-10-22\nheight: 175 cm\nweight: 65 kg\nbench: 65 lb×8\n---\n", calendar: cal)
        #expect(body.fields.map(\.key) == ["height", "weight", "bench"] && HealthBody.group("bench") == "力量")
        let run = HealthStore.parseSession("---\ntype: health-session\ndate: 2026-10-22\nkind: run\ntitle: 轻松跑\ndistance: 2.1 km\nduration: 13:20\n---\n感觉不错\n",
                                           fileURL: file, calendar: cal)!
        #expect(run.distanceKm == 2.1 && abs(run.pace! - (13 + 1.0/3) / 2.1) < 1e-9 && run.note == "感觉不错")
        let lift = HealthStore.parseSession("---\ntype: health-session\ndate: 2026-10-28\nkind: strength\n---\n| 动作 | 重量 | 组×次 |\n|---|---|---|\n| 卧推 | 65 lb | 3×8 |\n| 俯卧撑 |  | 2×15 |\n",
                                            fileURL: file, calendar: cal)!
        #expect(lift.volume == 1560.0)
        let weeks = WeekStats.compute([run, lift], calendar: cal)
        #expect(weeks.count == 2 && weeks[0].runKm == 2.1 && weeks[1].volume == 1560 && weeks[1].pace == nil)
        #expect(HealthFormat.minutesText(6.5) == "6:30")
    }
}

@Suite struct ThingsTests {
    private let root = URL(fileURLWithPath: "/tmp/物品")

    @Test func intervalsAndConsumables() {
        #expect(Interval.parse("45天") == Interval(value: 45, unit: .day))
        #expect(Interval.parse("2w") == Interval(value: 2, unit: .weekOfYear))
        #expect(Interval.parse("每 500 km") == nil)
        let text = "---\ntype: thing\nname: 洗衣液\ncategory: 耗材\nlasts: 45天\nrestocked: 2026-10-01\nprice: 12.99 USD\n---\n"
        let t = Thing.parse(text: text, fileURL: root.appendingPathComponent("洗衣液.md"), root: root, calendar: cal)!
        #expect(t.isConsumable && t.price == 12.99 && t.currency == "USD")
        #expect(DateText.format(t.nextRestock(calendar: cal)!, withTime: false, calendar: cal) == "2026-11-15")
        let occ = ThingCalendar.occurrences([t], in: DateInterval(start: d("2026-11-01"), duration: 30 * 86400), calendar: cal)
        #expect(occ.count == 1 && occ[0].style == .window && occ[0].title == "补货：洗衣液")
    }

    @Test func detailedMaintenance() {
        let text = """
        ---
        type: thing
        name: 自行车
        category: 交通
        maintenance: detailed
        photo: 照片/bike.jpg
        return_until: 2026-11-05
        ---
        ## 规格
        | 部件 | 型号 |
        |---|---|
        | 轮胎 | 700×28c |

        ## 保养计划
        | 项目 | 间隔 | 上次 | 备注 |
        |---|---|---|---|
        | 链条上油 | 每 2 周 | 2026-10-10 | |
        | 换刹车片 | 每 500 km | | 看磨损 |

        ## 保养记录
        | 日期 | 做了什么 | 里程 | 花费 | 在哪做 |
        |---|---|---|---|---|
        | 2026-09-01 | 买车时调校 | 0 | 0 | 店里 |
        | 2026-10-10 | 链条上油 | 120 km | 8 | 自己 |
        """
        let t = Thing.parse(text: text, fileURL: root.appendingPathComponent("自行车.md"), root: root, calendar: cal)!
        #expect(t.detailed && t.photo?.lastPathComponent == "bike.jpg" && t.specs == [["轮胎", "700×28c"]])
        let tasks = t.maintenanceTasks(calendar: cal)
        #expect(tasks.count == 2 && DateText.format(tasks[0].next!, withTime: false, calendar: cal) == "2026-10-24")
        #expect(tasks[1].next == nil && tasks[1].everyText == "每 500 km")
        let log = t.maintenanceLog(calendar: cal)
        #expect(log.first?.what == "链条上油" && log.compactMap(\.cost).reduce(0, +) == 8)
        let occ = ThingCalendar.occurrences([t], in: DateInterval(start: d("2026-10-15"), duration: 30 * 86400), calendar: cal)
        #expect(Set(occ.map(\.title)) == ["退货截止：自行车", "保养：自行车 · 链条上油"])
    }
}


@Suite struct FinanceTests {
    @Test func ledgerAccountsSubscriptions() {
        let ledger = """
        ---
        type: ledger
        month: 2026-10
        ---
        | 日期 | 说明 | 类别 | 金额 | 收支 | 账户 |
        |---|---|---|---|---|---|
        | 2026-10-22 | Chick-fil-A | 餐饮 | 12.47 | 支出 | 借记卡 |
        | 2026-10-20 | Kroger | 买菜 | $35.10 |  | 借记卡 |
        | 2026-10-01 | 家里打的生活费 | 生活费 | 1500 | 收入 | 借记卡 |
        """
        let es = FinanceStore.parseLedger(ledger, fileID: "2026-10.md", calendar: cal)
        #expect(es.count == 3 && es[1].kind == .expense && es[1].amount == 35.10 && es[2].kind == .income)
        let snap = FinanceSnapshot(entries: es, accounts: [], subscriptions: [], budget: [:])
        let cats = snap.spendingByCategory(inMonthOf: d("2026-10-15"), calendar: cal)
        #expect(cats.first?.category == "买菜" && cats.count == 2)
        let months = snap.monthlyTotals(endingAt: d("2026-10-15"), months: 3, calendar: cal)
        #expect(months.count == 3 && months[2].income == 1500 && months[0].expense == 0)

        let accounts = FinanceStore.parseAccounts("| 账户 | 类型 | 余额 | 更新日期 |\n|---|---|---|---|\n| 借记卡 | 支票 | 2,340.55 | 2026-10-22 |\n| 信用卡 | 信用 | -210 | 2026-10-22 |\n", calendar: cal)
        #expect(accounts.count == 2 && accounts[0].balance == 2340.55 && accounts[1].balance == -210)

        let subs = FinanceStore.parseSubscriptions("| 名称 | 金额 | 周期 | 下次扣款 | 账户 | 类别 |\n|---|---|---|---|---|---|\n| Claude | 20 | 每月 | 2026-11-05 | 信用卡 | 订阅 |\n| iCloud | 35.88 | 每年 | 2027-03-01 | 信用卡 | |\n", calendar: cal)
        #expect(subs.count == 2 && subs[0].monthly == 20 && abs(subs[1].monthly! - 2.99) < 0.001)
        let charges = subs[0].charges(in: DateInterval(start: d("2026-10-01"), end: d("2027-01-01")), calendar: cal)
        #expect(charges.map { DateText.format($0, withTime: false, calendar: cal) } == ["2026-10-05", "2026-11-05", "2026-12-05"])
        #expect(FinanceStore.parseBudget("| 类别 | 每月 |\n|---|---|\n| 餐饮 | 400 |\n") == ["餐饮": 400])
    }
}

@Suite struct TravelTests {
    private let root = URL(fileURLWithPath: "/tmp/出行")

    @Test func multiDayTripParsesAndToggles() throws {
        let text = """
        ---
        type: trip
        title: 感恩节佛罗里达
        route: Atlanta → Orlando → Miami
        start: 2026-11-25
        end: 2026-11-28
        status: 规划中
        ---
        # 感恩节佛罗里达

        ## 每天
        ### 第 1 天 · 2026-11-25 · Orlando
        | 时间 | 安排 | 地点 | 备注 |
        |---|---|---|---|
        | 08:00–15:00 | 开车去 Orlando | I-75 | |
        | 晚上 | 吃饭 | | |

        ### 第 2 天 · 2026-11-26 · Orlando
        | 时间 | 安排 | 地点 | 备注 |
        |---|---|---|---|
        | 10:00 | 主题公园 | | |

        ## 住宿
        | 入住 | 退房 | 城市 | 名称 | 地址 | 确认号 | 价格 | 免费取消截止 |
        |---|---|---|---|---|---|---|---|
        | 2026-11-25 | 2026-11-27 | Orlando | 某酒店 | | | $240 | 2026-11-20 |

        ## 要带
        - [ ] 驾照
        - [x] 充电器

        ## 期限
        | 截止 | 要做的事 |
        |---|---|
        | 2026-11-10 | 订酒店 |

        ## 预算
        | 项目 | 预计 | 实际 |
        |---|---|---|
        | 住宿 | 240 | |
        | 油费 | 80 | 75 |
        """
        let trip = Trip.parse(text: text, fileURL: root.appendingPathComponent("t.md"), root: root, calendar: cal)!
        #expect(trip.dayCount(calendar: cal) == 4 && trip.days.count == 2 && trip.days[0].city == "Orlando")
        #expect(trip.days[0].items[0].start != nil && trip.days[0].items[0].end != nil && trip.days[0].items[1].start == nil)
        #expect(trip.lodging.first?.name == "某酒店" && trip.lodging.first?.freeCancelUntil != nil)
        #expect(trip.deadlines.count == 1 && trip.budget.count == 2 && trip.budget[1].actual == 75)
        #expect(trip.packing.map(\.done) == [false, true])
        let lines = text.components(separatedBy: "\n")
        #expect(lines[trip.packing[0].line].hasSuffix("驾照"))

        let occ = TravelCalendar.occurrences([trip], in: DateInterval(start: d("2026-11-01"), end: d("2026-12-01")), calendar: cal)
        #expect(occ.contains { $0.title == "出行：感恩节佛罗里达" && $0.allDay })
        #expect(occ.contains { $0.title == "开车去 Orlando" } && occ.contains { $0.title == "订酒店" && $0.style == .deadline })
        #expect(occ.contains { $0.title == "免费取消截止：某酒店" })

        // 勾选只改那一行
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("t.md")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let onDisk = Trip.parse(text: text, fileURL: url, root: dir, calendar: cal)!
        try TravelStore(vault: dir).togglePacking(onDisk.packing[0], in: onDisk)
        let after = try String(contentsOf: url, encoding: .utf8)
        #expect(after.contains("- [x] 驾照") && after.replacingOccurrences(of: "- [x] 驾照", with: "- [ ] 驾照") == text)
    }
}

@Suite struct TripShareTests {
    private let text = """
    ---
    type: trip
    title: 测试之旅
    route: Atlanta → Orlando
    start: 2026-11-25
    end: 2026-11-26
    with: 小明
    ---
    ## 每天
    ### 第 1 天 · 2026-11-25 · Orlando
    | 时间 | 安排 | 地点 | 备注 |
    |---|---|---|---|
    | 10:00–12:00 | 逛 <公园> | Lake Eola | |

    ## 交通
    | 日期 | 时间 | 方式 | 从 | 到 | 订单 / 备注 |
    |---|---|---|---|---|---|
    | 2026-11-25 | 08:00 | 开车 | Atlanta | Orlando | 订单 ABC123 |

    ## 住宿
    | 入住 | 退房 | 城市 | 名称 | 地址 | 确认号 | 价格 | 免费取消截止 |
    |---|---|---|---|---|---|---|---|
    | 2026-11-25 | 2026-11-26 | Orlando | 湖边酒店 | 1 Lake St | CONF99 | $120 | |

    ## 地点与须知
    - **Lake Eola**：全天开放

    ## 要带
    - [ ] 驾照

    ## 期限
    | 截止 | 要做的事 |
    |---|---|
    | 2026-11-10 | 订酒店 |
    """

    @Test func privacyFilterAndFormats() {
        let trip = Trip.parse(text: text, fileURL: URL(fileURLWithPath: "/tmp/出行/t.md"), root: URL(fileURLWithPath: "/tmp/出行"), calendar: cal)!
        let plain = TripShare.text(trip, calendar: cal)
        #expect(plain.contains("【测试之旅】") && plain.contains("10:00–12:00  逛 <公园>（Lake Eola）") && plain.contains("住：湖边酒店"))
        #expect(!plain.contains("CONF99") && !plain.contains("1 Lake St") && !plain.contains("ABC123") && !plain.contains("驾照") && !plain.contains("$120"))
        #expect(plain.contains("- Lake Eola：全天开放"))
        let all = TripShare.text(trip, options: .init(prices: true, privateDetails: true, packing: true), calendar: cal)
        #expect(all.contains("CONF99") && all.contains("1 Lake St") && all.contains("ABC123") && all.contains("☐ 驾照") && all.contains("$120"))

        let ics = TripShare.ics(trip, calendar: cal)
        #expect(ics.components(separatedBy: "BEGIN:VEVENT").count - 1 == 3)
        #expect(ics.contains("DTSTART;VALUE=DATE:20261125") && ics.contains("DTEND;VALUE=DATE:20261127"))
        #expect(ics.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        #expect(!ics.contains("CONF99"))

        let html = TripShare.html(trip, calendar: cal)
        #expect(html.contains("逛 &lt;公园&gt;") && !html.contains("CONF99") && html.contains("<title>测试之旅</title>"))
    }
}

@Suite struct MicronutrientTests {
    @Test func microColumnsByHeaderAndTargets() {
        let text = """
        ---
        type: health-diet
        date: 2026-10-22
        ---
        | 时间 | 吃了什么 | 热量 | 蛋白质 | 碳水 | 脂肪 | 钠 | 添加糖 | 纤维 | 维D |
        |---|---|---|---|---|---|---|---|---|---|
        | 12:00 | 三明治 | 420 | 29 | 41 | 18 | 1400 | 6 | 1 | 0 |
        | 18:00 | 面 | 455 | 14 | 96 | 2 | 1100 |  | 3.5 | |
        | 20:00 | App 里记的 |  |  |  |  |  |  |  |  |
        """
        let meals = HealthStore.parseMeals(text)
        #expect(meals.count == 3 && meals[2].nutrition == nil)
        let total = DietDay(date: d("2026-10-22"), meals: meals).total
        #expect(total.micros["sodium"] == 2500 && total.micros["fiber"] == 4.5 && total.micros["sugar"] == 6 && total.micros["vitamin_d"] == 0)
        let t = HealthStore.parseTargets("---\nkcal: 2500\nprotein: 130\nsodium: 2300\nfiber: 38\nvitamin_d: 15\n---\n")!
        #expect(t.micros == ["sodium": 2300, "fiber": 38, "vitamin_d": 15])
        #expect(Micronutrient.forHeader("添加糖")?.key == "sugar" && Micronutrient.forHeader("维生素C")?.key == "vitamin_c")
        #expect(HealthStore.tableHeader.hasPrefix("| 时间 | 吃了什么 | 热量 | 蛋白质 | 碳水 | 脂肪 | 钠 |"))
    }
}

@Suite struct WishlistTests {
    @Test func wishlistQuickAddAndMatch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ThingStore(vault: dir)
        #expect(try store.appendWish("充电宝", now: d("2026-10-22"), calendar: cal) == nil)
        try store.appendWish("机械键盘", now: d("2026-10-23"), calendar: cal)
        let wishes = store.loadWishlist(calendar: cal)
        #expect(wishes.map(\.name) == ["充电宝", "机械键盘"] && wishes.allSatisfy(\.isOpen))
        let url = try store.quickAdd("剪刀，厨房第二个抽屉", now: d("2026-10-22"), calendar: cal)
        let url2 = try store.quickAdd("剪刀", calendar: cal)
        #expect(url.lastPathComponent == "剪刀.md" && url2.lastPathComponent == "剪刀 2.md")
        let things = store.load(calendar: cal)
        #expect(things.count == 2 && things.contains { $0.location == "厨房第二个抽屉" })
        let anker = Thing.parse(text: "---\ntype: thing\nname: 充电宝 Anker 25000mAh\n---\n", fileURL: dir.appendingPathComponent("a.md"), root: dir, calendar: cal)!
        let mac = Thing.parse(text: "---\ntype: thing\nname: MacBook Pro 14\n---\n", fileURL: dir.appendingPathComponent("m.md"), root: dir, calendar: cal)!
        #expect(ThingMatch.similar(to: "充电宝", in: [anker, mac]).map(\.name) == ["充电宝 Anker 25000mAh"])
        #expect(Set(ThingMatch.similar(to: "macbook 充电器", in: [anker, mac]).map(\.name)) == ["MacBook Pro 14", "充电宝 Anker 25000mAh"])
        #expect(ThingMatch.similar(to: "机械键盘", in: [anker, mac]).isEmpty)
    }
}


@Suite struct VisionTests {
    private func span(_ s: String) -> (String, String)? {
        FuzzyTime.parse(s, calendar: cal).map {
            (DateText.format($0.start, withTime: false, calendar: cal), DateText.format($0.end, withTime: false, calendar: cal))
        }
    }

    @Test func fuzzyTimes() {
        #expect(span("2026-12-15")! == ("2026-12-15", "2026-12-16"))
        #expect(span("2026-12")! == ("2026-12-01", "2027-01-01"))
        #expect(span("2026-12 中旬")! == ("2026-12-11", "2026-12-21"))
        #expect(span("2027-01下旬")! == ("2027-01-21", "2027-02-01"))
        #expect(span("2027年3月")! == ("2027-03-01", "2027-04-01"))
        #expect(span("2027 夏")! == ("2027-06-01", "2027-09-01"))
        #expect(span("2028秋")! == ("2028-09-01", "2028-12-01"))
        #expect(span("2027 冬")! == ("2027-12-01", "2028-03-01"))
        #expect(span("2028")! == ("2028-01-01", "2029-01-01"))
        #expect(span("寒假前") == nil && span("") == nil)
        #expect(FuzzyTime.exactDay("2026-11-21", calendar: cal) != nil && FuzzyTime.exactDay("2026-11", calendar: cal) == nil)
    }

    @Test func parsesTimelineAndListVisions() {
        let root = URL(fileURLWithPath: "/tmp/远景")
        let phd = Vision.parse(text: """
        ---
        type: vision
        title: 读 PhD
        shape: timeline
        start: 2026-10
        target: 2028 秋
        tags: 学业、研究
        ---
        > 做 agent 研究的 PhD

        ## 时间甬道
        | 时间 | checkpoint | 结果 | 一句话 |
        |---|---|---|---|
        | 2026-10 下旬 | 第一次见老师 | 到了 | 题目定了 |
        | 2027-01 下旬 | workshop 投稿 | | |
        | 寒假前 | 读完 10 篇 | | |
        """, fileURL: root.appendingPathComponent("愿景/读 PhD.md"), root: root, calendar: cal)!
        #expect(phd.summary == "做 agent 研究的 PhD" && phd.shape == .timeline && phd.tags == ["学业", "研究"])
        #expect(phd.checkpoints.map(\.result) == [.reached, .none, .none] && phd.checkpoints[2].interval == nil)
        let s = phd.span(calendar: cal)!
        #expect(DateText.format(s.start, withTime: false, calendar: cal) == "2026-10-01" && DateText.format(s.end, withTime: false, calendar: cal) == "2028-12-01")
        #expect(phd.nextCheckpoint(now: d("2026-10-22"))?.text == "workshop 投稿")

        let travel = Vision.parse(text: """
        ---
        type: vision
        title: 旅行与摄影
        shape: list
        ---
        ## 清单
        | 地方 | 状态 | 标签 | 时间 | 照片 | 备注 |
        |---|---|---|---|---|---|
        | Westside Park | 去过 | 美国、Atlanta · 公园 | 2026-10-24 | 照片/a.jpg、照片/b.jpg | |
        | Stone Mountain | 想去 | 美国, Atlanta | | | 和同学 |
        """, fileURL: root.appendingPathComponent("愿景/旅行.md"), root: root, calendar: cal)!
        #expect(travel.shape == .list && travel.places.map(\.visited) == [true, false])
        #expect(travel.places[0].tags == ["美国", "Atlanta", "公园"] && travel.places[0].photos.map(\.lastPathComponent) == ["a.jpg", "b.jpg"])
        #expect(travel.places[1].note == "和同学")
    }

    @Test func projectStepsProgressToggleAndCalendar() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VisionStore(vault: dir)
        try FileManager.default.createDirectory(at: store.projectsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: store.ideasDir, withIntermediateDirectories: true)
        let url = store.projectsDir.appendingPathComponent("EarlyEval.md")
        try """
        ---
        type: project
        title: EarlyEval workshop 论文
        vision: "[[读 PhD]]"
        status: 进行中
        target: 2027-01 下旬
        ---
        > 投出一篇 workshop 论文

        ## 步骤
        - [x] 读 EarlyEval 和 PPI
        - [ ] 写一页 pitch · 2026-10-25
        - [ ] 见老师 · 2026-10-28 15:00
        - [ ] 跑第一个实验

        ## 进展记录
        - 2026-10-22 定了路线 B
        """.write(to: url, atomically: true, encoding: .utf8)
        try "---\ntype: idea\ntitle: 拍一部纪录片\ncategory: 创作\ncreated: 2026-10-22\n---\n关于 GT 国际生的一天。\n".write(
            to: store.ideasDir.appendingPathComponent("纪录片.md"), atomically: true, encoding: .utf8)

        var snap = store.load(calendar: cal)
        var p = snap.projects[0]
        #expect(p.vision == "读 PhD" && p.goal == "投出一篇 workshop 论文" && p.steps.count == 4)
        #expect(p.doneCount == 1 && p.progress == 0.25 && p.nextStep?.text == "写一页 pitch")
        #expect(p.steps[2].hasTime && p.steps[1].date != nil && p.steps[3].date == nil)
        #expect(p.log.first?.date == "2026-10-22" && p.log.first?.text == "定了路线 B")
        #expect(snap.unfiledProjects.count == 1)
        #expect(snap.ideas.first?.category == "创作" && snap.ideas.first?.excerpt == "关于 GT 国际生的一天。")

        let week = DateInterval(start: d("2026-10-24"), end: d("2026-10-31"))
        let occ = VisionCalendar.occurrences(snap, in: week, calendar: cal)
        #expect(occ.map(\.title) == ["写一页 pitch", "见老师"] && occ[0].allDay && !occ[1].allDay)

        let before = try store.toggleStep(p.steps[1], in: p)
        #expect(before.contains("- [ ] 写一页 pitch · 2026-10-25"))
        snap = store.load(calendar: cal)
        p = snap.projects[0]
        #expect(p.doneCount == 2 && p.steps[1].done && p.steps[1].text == "写一页 pitch")
        // 文件被改过（这一行内容变了）就拒绝，不乱写
        var stale = p.steps[3]
        stale.text = "别的事"
        #expect(throws: (any Error).self) { try store.toggleStep(stale, in: p) }
    }

    @Test func pluginFlagDefaultsOff() throws {
        let c = try JSONDecoder().decode(LifeConfig.Plugins.self, from: Data(#"{"travel": true}"#.utf8))
        #expect(c.travel && !c.vision)
    }
}

@Suite struct UndatedTripTests {
    @Test func undatedTripParsesAndStaysOffCalendar() {
        let root = URL(fileURLWithPath: "/tmp/出行")
        let trip = Trip.parse(text: """
        ---
        type: trip
        title: Stone Mountain
        status: 想法
        ---
        ## 每天
        ### 第 1 天 · 待定
        | 时间 | 安排 | 地点 | 备注 |
        |---|---|---|---|
        | 10:00 | 爬山 | Stone Mountain | |
        """, fileURL: root.appendingPathComponent("Stone Mountain.md"), root: root, calendar: cal)!
        #expect(!trip.dated && trip.days.count == 1 && trip.days[0].date == nil && trip.days[0].items[0].start == nil)
        #expect(TripShare.dateRange(trip, calendar: cal) == "日期未定")
        let year = DateInterval(start: d("2026-01-01"), end: d("2027-01-01"))
        #expect(TravelCalendar.occurrences([trip], in: year, calendar: cal).isEmpty)
        #expect(!TripShare.ics(trip, options: .init(), calendar: cal).contains("DTSTART;VALUE=DATE"))
    }

    @Test func placeLinksToTrip() {
        let root = URL(fileURLWithPath: "/tmp/远景")
        let v = Vision.parse(text: """
        ---
        type: vision
        title: 旅行
        shape: list
        ---
        ## 清单
        | 地方 | 状态 | 标签 | 时间 | 照片 | 行程 | 备注 |
        |---|---|---|---|---|---|---|
        | Stone Mountain | 想去 | 美国 | | | [[Stone Mountain]] | |
        | Emory | 想去 | 美国 | | | | |
        """, fileURL: root.appendingPathComponent("愿景/旅行.md"), root: root, calendar: cal)!
        #expect(v.places.map(\.trip) == ["Stone Mountain", ""])
    }
}

@Suite struct FitnessTests {
    private let url = URL(fileURLWithPath: "/tmp/健康/动作/卧推.md")

    @Test func exerciseRecordsBestsAndHint() {
        let ex = Exercise.parse(text: """
        ---
        type: exercise
        name: 卧推
        name_en: Barbell Bench Press
        primary: chest
        secondary: front-deltoids, triceps
        day: 周三 推
        target: 3×8
        step: 5
        ---
        ## 记录
        | 日期 | 重量 | 次数 | 组数 | 备注 |
        |---|---|---|---|---|
        | 2026-10-28 | 65 | 8 | 3 | |
        | 2026-11-04 | 70 | 7 | 3 | 最后一组 7 个 |
        | 2026-11-06 | 70 | 6 | 3 | |
        """, fileURL: url, calendar: cal)!
        #expect(ex.primary == ["chest"] && ex.secondary == ["front-deltoids", "triceps"] && ex.records.count == 3)
        #expect(ex.targetSetsReps!.sets == 3 && ex.targetSetsReps!.reps == 8)
        let bests = ex.weeklyBests(calendar: cal)
        #expect(bests.count == 2 && bests[1].record.reps == 7)
        #expect(ex.nextHint?.contains("保持 70 lb") == true)
        // 做满了就加量
        var full = ex
        full.records = [ex.records[0]]
        #expect(full.nextHint?.contains("下次试 70 lb") == true)
        #expect(ex.records[0].estimated1RM.map { abs($0 - 65 * (1 + 8.0 / 30)) < 0.001 } == true)
    }

    @Test func timedTargetAndCoverage() {
        let plank = Exercise.parse(text: "---\ntype: exercise\nname: 平板支撑\nkind: timed\nprimary: abs\nsecondary: obliques\ntarget: 3×30 秒\n---\n",
                                   fileURL: url, calendar: cal)!
        #expect(plank.kind == .timed && plank.targetSetsReps!.reps == 30)
        let cov = MuscleCoverage.compute([plank])
        #expect(cov["abs"]!.primary.count == 1 && cov["obliques"]!.secondary.count == 1 && !cov["chest"]!.trained)
    }

    @Test func weekPlanParses() {
        let plan = WeekPlan.parse("""
        ## 学期一周
        | 星期 | 时间 | 内容 | 动作 |
        |---|---|---|---|
        | 周一 | 12:00–13:00 | 力量 · 背 | 高位下拉、坐姿划船 |
        | 周日 | — | 休息 | |

        - 每天拉伸
        """)
        #expect(plan.days.count == 2 && plan.days[0].exercises == ["高位下拉", "坐姿划船"] && plan.days[1].exercises.isEmpty)
        #expect(plan.notes == "- 每天拉伸" && WeekPlan.index(of: "周日") == 7)
    }

    @Test func bodyMapCoversCatalog() {
        let keys = Set((BodyMapData.anterior + BodyMapData.posterior).map(\.muscle))
        #expect(Muscle.all.allSatisfy { keys.contains($0.key) })
    }
}

@Suite struct SleepTests {
    @Test func parsesTableAndComputesAcrossMidnight() {
        let text = """
        ---
        type: health-sleep
        month: 2026-10
        ---
        # 2026-10 睡眠

        | 日期 | 入睡 | 起床 | 时长 |
        |---|---|---|---|
        | 2026-10-26 | 01:30 | 12:00 | |
        | 2026-10-27 | 23:40 | 07:10 | |
        | 2026-10-28 | | 08:00 | |
        | 2026-10-29 | 00:10 | 08:00 | 7:30 |
        """
        let nights = HealthStore.parseSleep(text, calendar: cal)
        #expect(nights.count == 4)
        #expect(nights[0].minutes == 630)
        #expect(nights[1].minutes == 450)
        #expect(nights[2].bedtime == nil && nights[2].wake == "08:00" && nights[2].minutes == nil)
        // 写了时长就用写的，不重算
        #expect(nights[3].minutes == 450)
        #expect(cal.isDate(nights[1].date, inSameDayAs: d("2026-10-27")))
    }

    @Test func averagesOnlyNightsWithDuration() {
        var s = HealthSnapshot.empty
        s.sleep = [
            SleepNight(date: d("2026-10-20"), bedtime: nil, wake: nil, minutes: 600),
            SleepNight(date: d("2026-10-26"), bedtime: "01:30", wake: "12:00", minutes: 420),
            SleepNight(date: d("2026-10-27"), bedtime: nil, wake: "08:00", minutes: nil),
            SleepNight(date: d("2026-10-28"), bedtime: "23:00", wake: "07:00", minutes: 480),
        ]
        #expect(s.averageSleep(days: 7, until: d("2026-10-28"), calendar: cal) == 450)
        #expect(s.sleep(on: d("2026-10-27"), calendar: cal)?.wake == "08:00")
        #expect(HealthFormat.sleepText(450) == "7 小时 30 分")
        #expect(HealthStore.durationMinutes("7.5h") == 450)
        #expect(HealthStore.durationMinutes("450 min") == 450)
    }

    @Test func recordsNightsInDateOrderAndReplacesSameDay() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vault) }
        let store = HealthStore(vault: vault)

        // 新建文件
        #expect(try store.recordSleep(wakeDay: d("2026-10-29"), bedtime: "0:10", wake: "0750", calendar: cal) == nil)
        // 插到前面、只给起床、同一天再记一次就替换
        try store.recordSleep(wakeDay: d("2026-10-27"), bedtime: nil, wake: "8:00", calendar: cal)
        try store.recordSleep(wakeDay: d("2026-10-28"), bedtime: "23：40", wake: "07:10", calendar: cal)
        let before = try store.recordSleep(wakeDay: d("2026-10-28"), bedtime: "23:30", wake: "07:10", calendar: cal)
        #expect(before?.contains("23:40") == true)

        let text = try String(contentsOf: store.sleepURL(d("2026-10-28"), calendar: cal), encoding: .utf8)
        #expect(text.hasPrefix("---\ntype: health-sleep\nmonth: 2026-10\n---"))
        let nights = HealthStore.parseSleep(text, calendar: cal)
        #expect(nights.map { DateText.format($0.date, withTime: false, calendar: cal) } == ["2026-10-27", "2026-10-28", "2026-10-29"])
        #expect(nights[0].bedtime == nil && nights[0].minutes == nil)
        #expect(nights[1].bedtime == "23:30" && nights[1].minutes == 460)
        #expect(nights[2].wake == "07:50" && nights[2].minutes == 460)
        #expect(text.contains("| 2026-10-29 | 00:10 | 07:50 | 7:40 |"))

        #expect(throws: HealthStore.SleepEntryError.empty) {
            try store.recordSleep(wakeDay: d("2026-10-30"), bedtime: " ", wake: nil, calendar: cal)
        }
        #expect(throws: HealthStore.SleepEntryError.badTime("晚上")) {
            try store.recordSleep(wakeDay: d("2026-10-30"), bedtime: "晚上", wake: "08:00", calendar: cal)
        }
    }
}

/// 购物清单的勾选写回（电脑版和手机版共用 `ShoppingList.toggle`）
@Suite struct ShoppingToggleTests {
    static let sample = "---\r\ntype: shopping-list\r\n---\r\n# 购物清单\r\n\r\n## 超市\r\n- [ ] 土豆 500 g（孜然猪肉土豆卷 ×4）\r\n  - [ ] 鸡蛋 12 个\r\n- [x] 牛奶 1 gal\r\n\r\n## Weee\r\n- [ ] 土豆 500 g（孜然猪肉土豆卷 ×4）\r\n- [X] 米 2 lb\r\n备注：- [ ] 这一行不是勾选项\r\n"

    /// 新建一个只有购物清单的临时目录（模拟 vault）
    private func makeVault(_ text: String) throws -> (dir: URL, file: URL, scratch: URL) {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("shop-\(UUID().uuidString)")
        let dir = base.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("购物清单.md")
        try Data(text.utf8).write(to: file)
        return (dir, file, base.appendingPathComponent("scratch"))
    }

    private func differingLines(_ a: [UInt8], _ b: [UInt8]) -> [Int] {
        let la = a.split(separator: 0x0A, omittingEmptySubsequences: false)
        let lb = b.split(separator: 0x0A, omittingEmptySubsequences: false)
        #expect(la.count == lb.count)
        return la.indices.filter { la[$0] != lb[$0] }
    }

    @Test func parseKeepsSectionsAndDuplicates() {
        let items = ShoppingList.parse(Self.sample)
        #expect(items.map(\.store) == ["超市", "超市", "超市", "Weee", "Weee"])
        #expect(items.map(\.text) == ["土豆 500 g（孜然猪肉土豆卷 ×4）", "鸡蛋 12 个", "牛奶 1 gal", "土豆 500 g（孜然猪肉土豆卷 ×4）", "米 2 lb"])
        #expect(items.map(\.done) == [false, false, true, false, true])
        // 两段里的土豆是两项，id 不同
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test func roundTripOnDisk() throws {
        let v = try makeVault(Self.sample)
        let original = [UInt8](try Data(contentsOf: v.file))
        let egg = try #require(ShoppingList.parse(Self.sample).first { $0.text.hasPrefix("鸡蛋") })
        #expect(try ShoppingList.toggle(egg, at: v.file, scratch: v.scratch))
        let once = try String(contentsOf: v.file, encoding: .utf8)
        let ticked = try #require(ShoppingList.parse(once).first { $0.text.hasPrefix("鸡蛋") })
        #expect(ticked.done)
        #expect(try ShoppingList.toggle(ticked, at: v.file, scratch: v.scratch))
        #expect([UInt8](try Data(contentsOf: v.file)) == original)
        // vault 里只剩原来那个文件，临时目录也是空的
        #expect(try FileManager.default.contentsOfDirectory(atPath: v.dir.path) == ["购物清单.md"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: v.scratch.path).isEmpty)
    }

    @Test func onlyTheCheckboxByteChanges() throws {
        let bytes = Array(Self.sample.utf8)
        for item in ShoppingList.parse(Self.sample) {
            let out = try #require(ShoppingList.toggledBytes(item, in: bytes))
            #expect(out.count == bytes.count)
            let diff = bytes.indices.filter { bytes[$0] != out[$0] }
            #expect(diff.count == 1)
            #expect(differingLines(bytes, out).count == 1)
            // 改的是勾选框里那个字符
            let i = try #require(diff.first)
            #expect(bytes[i - 1] == UInt8(ascii: "[") && out[i + 1] == UInt8(ascii: "]"))
            #expect(out[i] == (item.done ? UInt8(ascii: " ") : UInt8(ascii: "x")))
        }
        // 大写 X 取消时变空格
        let rice = try #require(ShoppingList.parse(Self.sample).first { $0.text == "米 2 lb" })
        let out = try #require(ShoppingList.toggledBytes(rice, in: bytes))
        #expect(String(decoding: out, as: UTF8.self).contains("- [ ] 米 2 lb\r\n"))
    }

    @Test func noWriteWhenLineMissingOrChanged() throws {
        let v = try makeVault(Self.sample)
        let before = try Data(contentsOf: v.file)
        let modified = try FileManager.default.attributesOfItem(atPath: v.file.path)[.modificationDate] as? Date
        // 1. 文字对不上（电脑上改了这一项）
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "超市", text: "土豆 400 g", done: false), at: v.file, scratch: v.scratch))
        // 2. 段对不上
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "Amazon", text: "鸡蛋 12 个", done: false), at: v.file, scratch: v.scratch))
        // 3. 勾选状态和看到的不一样（电脑上已经勾了）
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "超市", text: "牛奶 1 gal", done: false), at: v.file, scratch: v.scratch))
        // 4. 重名序号超出（那一行被删了）
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "Weee", text: "土豆 500 g（孜然猪肉土豆卷 ×4）", done: false, occurrence: 1),
                                         at: v.file, scratch: v.scratch))
        // 5. 不是勾选项的行
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "Weee", text: "这一行不是勾选项", done: false), at: v.file, scratch: v.scratch))
        #expect(try Data(contentsOf: v.file) == before)
        #expect(try FileManager.default.attributesOfItem(atPath: v.file.path)[.modificationDate] as? Date == modified)
        // 6. 文件不在：不新建
        let gone = v.dir.appendingPathComponent("没有.md")
        #expect(try !ShoppingList.toggle(ShoppingItem(store: "超市", text: "鸡蛋 12 个", done: false), at: gone, scratch: v.scratch))
        #expect(!FileManager.default.fileExists(atPath: gone.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: v.dir.path) == ["购物清单.md"])
    }

    @Test func duplicatesHitTheRightLine() throws {
        // 同一段里两行一模一样，另一段里也有同名的
        let text = "## 超市\n- [ ] 鸡蛋 12 个\n- [ ] 香蕉\n- [ ] 鸡蛋 12 个\n\n## Weee\n- [ ] 鸡蛋 12 个\n"
        let items = ShoppingList.parse(text)
        let eggs = items.filter { $0.text == "鸡蛋 12 个" }
        #expect(eggs.map(\.store) == ["超市", "超市", "Weee"] && eggs.map(\.occurrence) == [0, 1, 0])
        let bytes = Array(text.utf8)
        // 勾超市第二个鸡蛋 → 只改第 4 行（下标 3）
        let second = try #require(ShoppingList.toggledBytes(eggs[1], in: bytes))
        #expect(differingLines(bytes, second) == [3])
        // 勾 Weee 的鸡蛋 → 只改第 7 行（下标 6）
        let weee = try #require(ShoppingList.toggledBytes(eggs[2], in: bytes))
        #expect(differingLines(bytes, weee) == [6])
        // 勾了第二个以后，第一个的序号不变，还能单独勾 / 取消
        let reparsed = ShoppingList.parse(String(decoding: second, as: UTF8.self))
        #expect(reparsed.filter { $0.text == "鸡蛋 12 个" }.map(\.done) == [false, true, false])
        let first = try #require(reparsed.first { $0.store == "超市" && $0.text == "鸡蛋 12 个" && $0.occurrence == 0 })
        let both = try #require(ShoppingList.toggledBytes(first, in: second))
        #expect(differingLines(second, both) == [1])
        let back = try #require(ShoppingList.parse(String(decoding: both, as: UTF8.self)).first { $0.occurrence == 1 && $0.store == "超市" && $0.text == "鸡蛋 12 个" })
        #expect(differingLines(both, try #require(ShoppingList.toggledBytes(back, in: both))) == [3])
    }
}

@Suite struct PodcastTests {
    private func makeLibrary() throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("podcast-\(UUID().uuidString)")
        let show = root.appendingPathComponent("HIST2112")
        try fm.createDirectory(at: show, withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("_工具"), withIntermediateDirectories: true)
        for name in ["课堂10-B.m4a", "课堂07-A.m4a", "课堂07-A.md", "podcast.xml", "_草稿.m4a"] {
            try Data().write(to: show.appendingPathComponent(name))
        }
        try Data().write(to: root.appendingPathComponent("_工具/x.m4a"))
        let feed = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" version="2.0"><channel><title>讲书</title>
        <item><title>HIST2112 · 第七讲 New Deal</title><description>罗斯福新政</description>
        <enclosure url="http://mac.local:8765/HIST2112/%E8%AF%BE%E5%A0%8207-A.m4a" length="1" type="audio/x-m4a" />
        <pubDate>Sun, 01 Nov 2026 21:34:16 -0500</pubDate><itunes:duration>01:00:18</itunes:duration></item>
        </channel></rss>
        """
        try Data(feed.utf8).write(to: root.appendingPathComponent("podcast.xml"))
        return root
    }

    @Test func scansShowsSkipsUnderscoreAndReadsFeed() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let shows = PodcastLibrary.scan(root)
        #expect(shows.map(\.id) == ["HIST2112"])
        let eps = shows[0].episodes
        #expect(eps.map(\.id) == ["HIST2112/课堂07-A.m4a", "HIST2112/课堂10-B.m4a"])
        #expect(eps[0].title == "第七讲 New Deal")
        #expect(eps[0].summary == "罗斯福新政")
        #expect(eps[0].duration == 3618)
        #expect(eps[0].published != nil)
        #expect(eps[0].notesURL?.lastPathComponent == "课堂07-A.md")
        #expect(eps[1].title == "课堂10-B")
        #expect(eps[1].notesURL == nil)
    }

    @Test func pickingShowFolderItselfWorks() throws {
        let root = try makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let shows = PodcastLibrary.scan(root.appendingPathComponent("HIST2112"))
        #expect(shows.count == 1 && shows[0].episodes.count == 2)
    }

    @Test func durationsAndProgress() {
        #expect(PodcastLibrary.parseDuration("27:22") == 1642)
        #expect(PodcastLibrary.parseDuration("90") == 90)
        #expect(PodcastLibrary.parseDuration("a:b") == nil)
        let p = PodcastProgress(position: 30, duration: 120)
        #expect(p.fraction == 0.25 && p.inProgress)
        #expect(!PodcastProgress(position: 30, played: true).inProgress)
    }

    @Test func pluginFlagDefaultsOff() throws {
        let c = try JSONDecoder().decode(LifeConfig.self, from: Data("{\"plugins\":{\"podcast\":true}}".utf8))
        #expect(c.plugins.podcast && !c.plugins.health)
        #expect(!LifeConfig().plugins.podcast)
    }
}

@Suite struct PodcastChapterTests {
    let chapters = [PodcastChapter(title: "开场", start: 0), PodcastChapter(title: "第一块", start: 60),
                    PodcastChapter(title: "第二块", start: 200)]

    @Test func whichChapter() {
        #expect(PodcastChapter.index(at: 0, in: chapters) == 0)
        #expect(PodcastChapter.index(at: 59, in: chapters) == 0)
        #expect(PodcastChapter.index(at: 59.8, in: chapters) == 1)   // 刚跳到第一块
        #expect(PodcastChapter.index(at: 500, in: chapters) == 2)
        #expect(PodcastChapter.index(at: 10, in: []) == nil)
    }

    @Test func nextAndPrevious() {
        #expect(PodcastChapter.nextStart(from: 30, in: chapters) == 60)
        #expect(PodcastChapter.nextStart(from: 250, in: chapters) == nil)
        #expect(PodcastChapter.previousStart(from: 100, in: chapters) == 60)   // 放了一会儿：回到本章开头
        #expect(PodcastChapter.previousStart(from: 61, in: chapters) == 0)     // 刚开头：到上一章
        #expect(PodcastChapter.previousStart(from: 1, in: chapters) == 0)
    }

    @Test func notesBlocks() {
        let raw = "---\n书名: 研究论文\n---\n\n# 第一集\n\n**乙：** 开始。\n\n## 第一块 问题\n\n**甲：** 第一段\n接着一行。\n\n（停 4 秒）\n"
        let b = PodcastNotes.parse(raw)
        #expect(b.map(\.level) == [1, 0, 2, 0, 0])
        #expect(b[2].text == "第一块 问题")
        #expect(b[3].text == "**甲：** 第一段\n接着一行。")
        #expect(b.map(\.id) == [0, 1, 2, 3, 4])
        let ch = [PodcastChapter(title: "开场", start: 0), PodcastChapter(title: "第一块 问题", start: 61)]
        #expect(PodcastNotes.chapter(for: b[2], in: ch)?.start == 61)
        #expect(PodcastNotes.chapter(for: b[0], in: ch) == nil)
    }

    @Test func quizAnswersHidden() {
        let raw = """
        ## 正文

        （停 4 秒）

        **甲：** 正文里的停顿后面不算答案。

        ## 快问快答自测

        **乙：** 第一题？

        （停 4 秒）

        **甲：** 答案一。

        接着补充一段。

        **乙：** 第二题？

        （停 4 秒）

        **甲：** 答案二。
        """
        let b = PodcastNotes.parse(raw)
        #expect(PodcastNotes.isPause(b[1]))
        #expect(!PodcastNotes.isPause(b[2]))
        // 第一题两段答案（6、7）同组，第二题答案（10）一组；正文里的不算
        #expect(PodcastNotes.quizAnswers(in: b) == [6: 6, 7: 6, 10: 10])
    }
}

@Suite struct PodcastFollowTests {
    let raw = """
    # 第一集

    **乙：** 开场一句。

    ## 第一块

    **甲：** 第一段，*强调*一下
    接着一行。

    （停 4 秒）

    **甲：** 第二段。

    ## 第二块

    第三段 English words here.
    """

    @Test func timingKeyMatchesSynth() {
        // synth.py：去掉“**甲：**”、*_`> 和换行，取前 20 个字
        #expect(PodcastNotes.timingKey("**甲：** 第一段，*强调*一下\n接着一行。") == "第一段，强调一下接着一行。")
        #expect(PodcastNotes.timingKey(String(repeating: "字", count: 30)).count == 20)
    }

    @Test func exactTimingUsedWhenCountsMatch() {
        let b = PodcastNotes.parse(raw)
        let timing = PodcastTiming(paras: [
            .init(start: 0, text: "开场一句。"), .init(start: 5, text: "第一段，强调一下接着一行。"),
            .init(start: 14, text: "第二段。"), .init(start: 20, text: "第三段 English words he"),
        ])
        let (cues, exact) = PodcastNotes.cues(blocks: b, timing: timing, chapters: [], duration: 30)
        #expect(exact)
        #expect(cues.map(\.block) == [1, 3, 5, 7])
        #expect(PodcastNotes.block(at: 0, in: cues) == 1)
        #expect(PodcastNotes.block(at: 13.7, in: cues) == 3)
        #expect(PodcastNotes.block(at: 14, in: cues) == 5)
        #expect(PodcastNotes.block(at: 99, in: cues) == 7)
        // 段数对不上（讲稿改过）就改用估算
        let short = PodcastTiming(paras: Array(timing.paras.prefix(3)))
        #expect(!PodcastNotes.cues(blocks: b, timing: short, chapters: [], duration: 30).exact)
    }

    @Test func estimateAnchorsOnChapters() {
        let b = PodcastNotes.parse(raw)
        let ch = [PodcastChapter(title: "开场", start: 0), PodcastChapter(title: "第一块", start: 4),
                  PodcastChapter(title: "第二块", start: 30)]
        let (cues, exact) = PodcastNotes.cues(blocks: b, timing: nil, chapters: ch, duration: 40)
        #expect(!exact)
        #expect(cues.map(\.block) == [1, 3, 5, 7])
        #expect(cues[0].start == 0)
        #expect(cues[1].start == 4)        // 章节开头是准的
        #expect(cues[2].start > 4 + 4)     // 停顿行的 4 秒算进去
        #expect(cues[2].start < 30)
        #expect(cues[3].start == 30)
        #expect(PodcastNotes.cues(blocks: [], timing: nil, chapters: ch, duration: 40).cues.isEmpty)
    }
}

/// 讲稿跟随来回跳的复现和修复：交界处的抖动、seek 前后的旧读数、倍速、乱序的时间
@Suite struct PodcastFollowerTests {
    // 四段：0、10、14、14.5（很短的一段）、30
    let cues: [PodcastNotes.Cue] = [.init(block: 1, start: 0), .init(block: 3, start: 10),
                                    .init(block: 5, start: 14), .init(block: 6, start: 14.5),
                                    .init(block: 8, start: 30)]

    /// 每次都重算（旧做法）时，交界附近读数前后抖一点，高亮就来回跳
    @Test func statelessLookupFlickersAtBoundary() {
        let noisy: [TimeInterval] = [9.7, 9.85, 9.75, 9.9, 9.78, 10.1, 9.95, 10.3]
        let ids = noisy.map { PodcastNotes.block(at: $0, in: cues)! }
        let changes = zip(ids, ids.dropFirst()).filter { $0 != $1 }.count
        #expect(changes >= 4)   // 复现：1 ↔ 3 来回好几次
        var f = PodcastFollower(cues: cues)
        let followed = noisy.map { f.update($0)! }
        #expect(zip(followed, followed.dropFirst()).filter { $0 != $1 }.count == 1)   // 只换一次
        #expect(followed.last == 3)
    }

    @Test func monotonicPlaybackAdvancesEveryParagraph() {
        var f = PodcastFollower(cues: cues)
        var seen: [Int] = []
        var t = 0.0
        while t < 40 {   // 0.5 秒一次回调，加一点噪声（±0.15 秒）
            let noise = (t.truncatingRemainder(dividingBy: 1.5) < 0.75 ? 0.15 : -0.15)
            if let b = f.update(t + noise), seen.last != b { seen.append(b) }
            t += 0.5
        }
        #expect(seen == [1, 3, 5, 6, 8])   // 每段按顺序出现一次，不回头
    }

    @Test func seekBackwardAndForwardSwitchImmediately() {
        var f = PodcastFollower(cues: cues)
        #expect(f.update(31) == 8)
        #expect(f.update(31 - 15) == 6)    // 后退 15 秒
        #expect(f.update(16.5) == 6)
        #expect(f.update(1) == 1)          // 拖回开头
        #expect(f.update(31) == 8)         // 快进 30 秒
        #expect(f.update(28.5) == 6)       // 往回 2.5 秒：超过容差，照换
    }

    @Test func rateChangeOnlyMakesTimeFaster() {
        // 倍速改的是每秒走多少音频时间，位置仍然只往前走：2 倍速每次回调走 1 秒
        var f = PodcastFollower(cues: cues)
        var seen: [Int] = []
        for i in 0...40 { if let b = f.update(Double(i) + 0.5), seen.last != b { seen.append(b) } }
        #expect(seen == [1, 3, 6, 8])   // 14.5 那段在两次回调之间念完就跳过，不回头
    }

    @Test func outOfOrderCuesAreMadeMonotonic() {
        // timing 写坏（中间一个时间比前面早）：二分查找在乱序数组上会乱跳；整理后只往前走
        let bad: [PodcastNotes.Cue] = [.init(block: 0, start: 0), .init(block: 1, start: 20),
                                       .init(block: 2, start: 5), .init(block: 3, start: 30)]
        var f = PodcastFollower(cues: bad)
        #expect(f.cues.map(\.start) == [0, 20, 20, 30])
        var seen: [Int] = []
        for t in stride(from: 0.0, through: 40, by: 0.5) { if let b = f.update(t), seen.last != b { seen.append(b) } }
        #expect(seen == [0, 2, 3])
    }

    @Test func replaceKeepsCurrentBlock() {
        var f = PodcastFollower(cues: cues)
        f.update(14.2)
        #expect(f.block == 5)
        f.replace(cues: cues.map { .init(block: $0.block, start: $0.start + 0.5) })
        #expect(f.block == 5)
        #expect(f.update(14.1) == 5)       // 新时间表里 14.1 还在 3 那段（差 0.4 秒），小幅回退不换
        #expect(PodcastFollower(cues: []).block == nil)
    }

    @Test func seekFilterDropsStaleReadingsUntilSeekLands() {
        var s = PodcastSeekFilter()
        let t0 = Date(timeIntervalSince1970: 1000)
        #expect(s.accept(100, now: t0) == 100)
        let id = s.begin(20, now: t0)
        // seek 还没完成：周期回调读到的还是 100 附近的旧时间，不公布
        #expect(s.accept(100.4, now: t0.addingTimeInterval(0.1)) == nil)
        #expect(s.accept(20.3, now: t0.addingTimeInterval(0.3)) == 20.3)   // 到了
        #expect(s.accept(100.9, now: t0.addingTimeInterval(0.4)) == 100.9) // 之后照常
        // 连着 seek 两次：只认最后一次的完成
        let a = s.begin(50, now: t0), b = s.begin(80, now: t0)
        s.finish(a)
        #expect(s.accept(50.2, now: t0.addingTimeInterval(0.1)) == nil)
        s.finish(b)
        #expect(s.accept(50.2, now: t0.addingTimeInterval(0.2)) == 50.2)
        // 一直没完成：超时以后照常接受
        _ = s.begin(10, now: t0)
        #expect(s.accept(300, now: t0.addingTimeInterval(2.5)) == 300)
        _ = id
    }
}

@Suite struct PhoneRecordTests {
    private func tempVault() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func focusAppendCreatesThenAppendsAndParses() throws {
        let vault = tempVault()
        let store = FocusStore(vault: vault)
        try store.append(FocusSession(start: d("2026-11-05 21:10"), end: d("2026-11-05 21:35"), minutes: 25,
                                      label: "线代：HW8", leaves: 2, leaveMinutes: 3, note: "写完 5B | 最后一题"), calendar: cal)
        try store.append(FocusSession(start: d("2026-11-05 23:50"), end: d("2026-11-06 00:40"), minutes: 50,
                                      label: "HIST 复习"), calendar: cal)
        let text = try String(contentsOf: store.url(d("2026-11-05"), calendar: cal), encoding: .utf8)
        #expect(text.hasPrefix("---\ntype: health-focus\ndate: 2026-11-05\n---"))
        #expect(text.contains("| 21:10 | 21:35 | 25 | 线代：HW8 | 2 次 / 3 分钟 | 写完 5B ／ 最后一题 |"))
        let all = store.load(calendar: cal)
        #expect(all.count == 2)
        #expect(all[0].leaves == 2 && all[0].leaveMinutes == 3)
        #expect(all[1].end == d("2026-11-06 00:40"))
        #expect(FocusSummary.minutes(on: d("2026-11-05"), in: all, calendar: cal) == 75)
    }

    @Test func workoutRowsGroupEqualSets() {
        let sets = [LoggedSet(exercise: "卧推", weight: 95, reps: 9, rest: 150), LoggedSet(exercise: "卧推", weight: 95, reps: 9, rest: 160),
                    LoggedSet(exercise: "卧推", weight: 95, reps: 7), LoggedSet(exercise: "俯卧撑", weight: nil, reps: 15)]
        #expect(WorkoutLog.rows(sets) == ["| 卧推 | 95 | 2×9 |", "| 卧推 | 95 | 1×7 |", "| 俯卧撑 | 自重 | 1×15 |"])
        let md = WorkoutLog.markdown(title: "力量 · 上肢 A", date: d("2026-11-06"), start: d("2026-11-06 12:00"),
                                     end: d("2026-11-06 12:55"), sets: sets, note: "", calendar: cal)
        let s = HealthStore.parseSession(md, fileURL: file, calendar: cal)
        #expect(s?.kind == .strength)
        #expect(s?.volume == 2375.0)
        #expect(md.contains("组间平均休息 155 秒"))
    }

    @Test func writeSessionNeverOverwrites() throws {
        let store = HealthStore(vault: tempVault())
        let a = try store.writeSession(title: "力量", fileTitle: "上肢A", date: d("2026-11-06"), start: d("2026-11-06 12:00"),
                                       end: d("2026-11-06 13:00"), sets: [], note: "", calendar: cal)
        let b = try store.writeSession(title: "力量", fileTitle: "上肢A", date: d("2026-11-06"), start: d("2026-11-06 18:00"),
                                       end: d("2026-11-06 19:00"), sets: [], note: "", calendar: cal)
        #expect(a.lastPathComponent == "2026-11-06 上肢A.md")
        #expect(b.lastPathComponent == "2026-11-06 上肢A 2.md")
    }

    @Test func sleepInferenceMergesShortWakeUps() {
        let ev = [d("2026-11-05 22:10"), d("2026-11-05 23:40"), d("2026-11-06 01:30"), d("2026-11-06 01:35"),
                  d("2026-11-06 03:05"), d("2026-11-06 03:12")]
        // 22:10–23:40 在学习没碰手机，不算；1 点半和 3 点各看了一眼手机，8 点起床
        let n = SleepInference.lastNight(events: ev, now: d("2026-11-06 08:02"), calendar: cal)
        #expect(n?.bed == d("2026-11-05 23:40"))
        #expect(SleepInference.lastNight(events: [d("2026-11-06 00:30"), d("2026-11-06 02:00"), d("2026-11-06 02:05")],
                                         now: d("2026-11-06 07:00"), calendar: cal)?.bed == d("2026-11-06 00:30"))
        #expect(n?.wake == d("2026-11-06 08:02"))
        // 5 点前不推
        #expect(SleepInference.lastNight(events: ev, now: d("2026-11-06 04:30"), calendar: cal) == nil)
        // 白天几个小时没碰手机不算
        #expect(SleepInference.lastNight(events: [d("2026-11-05 21:00"), d("2026-11-06 07:00"), d("2026-11-06 07:05")],
                                         now: d("2026-11-06 15:00"), calendar: cal)?.wake == d("2026-11-06 07:00"))
    }

    @Test func inferredSleepNeverReplacesExistingRow() throws {
        let store = HealthStore(vault: tempVault())
        try store.recordSleep(wakeDay: d("2026-11-06"), bedtime: "01:00", wake: "08:00", calendar: cal)
        #expect(try !store.addInferredSleep(bed: d("2026-11-05 23:40"), wake: d("2026-11-06 08:02"), calendar: cal))
        #expect(try store.addInferredSleep(bed: d("2026-11-04 23:30"), wake: d("2026-11-05 07:30"), calendar: cal))
        let nights = store.loadSleep(calendar: cal)
        #expect(nights.map(\.bedtime) == ["23:30", "01:00"])
        #expect(nights.first?.minutes == 480)
    }
}

@Suite struct CardsTests {
    private func tempVault() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// 固定种子的随机数，测试可重复
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private func pool(commons: Int = 6, rares: Int = 3, epics: Int = 2, legends: Int = 1) -> CardPool {
        var cards: [CollectibleCard] = []
        for (r, n) in [(CardRarity.common, commons), (.rare, rares), (.epic, epics), (.legend, legends)] {
            for i in 0..<n {
                cards.append(CollectibleCard(id: "\(r.rawValue)\(i)", name: "\(r.label)\(i)", nameEn: "", set: "A", rarity: r,
                                             facts: [], story: "", fun: "", image: "x.jpg"))
            }
        }
        return CardPool(id: "p", name: "池", nameEn: "", style: .poster, order: 1, credit: "", cards: cards, folder: file)
    }

    @Test func tenPullGuaranteesEpicAndPrefersNewCards() {
        var rng = Seeded(state: 7)
        for _ in 0..<30 {
            let draws = CardDrawer.draw(count: 10, from: pool(), snapshot: .empty, rng: &rng)
            #expect(draws.count == 10)
            #expect(draws.contains { $0.rarity >= .epic })
            #expect(draws.reduce(0) { $0 + $1.cost } == CardDrawer.tenCost)
            // 同一稀有度没抽完之前不重复
            for r in CardRarity.allCases {
                let got = draws.filter { $0.rarity == r }
                let total = pool().cards.filter { $0.rarity == r }.count
                #expect(Set(got.map(\.card)).count == min(got.count, total))
            }
            #expect(draws.allSatisfy { $0.isNew == ($0.refund == 0) })
        }
    }

    @Test func pityAfterNineCommons() {
        var rng = Seeded(state: 1)
        let nine = (0..<9).map { _ in CardDraw(time: d("2026-11-06"), pool: "p", card: "common0", rarity: .common, isNew: false,
                                                 cost: 20, refund: 5, free: false) }
        let snap = CardsSnapshot(pools: [], ledger: [], draws: nine, since: nil)
        for _ in 0..<20 {
            #expect(CardDrawer.draw(count: 1, from: pool(), snapshot: snap, rng: &rng)[0].rarity >= .rare)
        }
    }

    @Test func duplicatesRefundAndMissingRarityFallsBack() {
        var rng = Seeded(state: 3)
        let p = pool(commons: 1, rares: 0, epics: 0, legends: 0)
        let draws = CardDrawer.draw(count: 10, from: p, snapshot: .empty, rng: &rng)
        #expect(draws.allSatisfy { $0.rarity == .common })
        #expect(draws.filter(\.isNew).count == 1)
        #expect(draws.dropFirst().allSatisfy { $0.refund == CardRarity.common.refund })
    }

    @Test func ledgerAndDrawsRoundTripAndBalance() throws {
        let vault = tempVault()
        let store = CardsStore(vault: vault)
        let e = [PointsEntry(date: d("2026-11-05"), text: "蛋白质达标", points: 3, key: "diet-protein:2026-11-05"),
                 PointsEntry(date: d("2026-11-05"), text: "练了一次：力量 | 上肢", points: 5, key: "train:a.md")]
        #expect(try store.appendPoints(e, start: d("2026-11-02"), calendar: cal) == 2)
        // 同一件事不会记两次
        #expect(try store.appendPoints(e + [PointsEntry(date: d("2026-11-06"), text: "记了睡眠", points: 1, key: "sleep:2026-11-06")],
                                       start: d("2026-11-02"), calendar: cal) == 1)
        let p = pool()
        try store.appendDraws([CardDraw(time: d("2026-11-06 10:00"), pool: "p", card: "rare0", rarity: .rare, isNew: true, cost: 0, refund: 0, free: true),
                               CardDraw(time: d("2026-11-06 10:01"), pool: "p", card: "rare0", rarity: .rare, isNew: false, cost: 20, refund: 10, free: false)],
                              pools: [p], calendar: cal)
        let snap = store.load(calendar: cal)
        #expect(snap.since == d("2026-11-02"))
        #expect(snap.ledger.count == 3 && snap.earned == 9)
        #expect(snap.ledger[1].text == "练了一次：力量 ／ 上肢")
        #expect(snap.draws.count == 2 && snap.draws[0].free && !snap.draws[1].isNew)
        #expect(snap.balance == 9 - 20 + 10)
        #expect(snap.owned["p/rare0"] == 2)
        // 11/02 是周一：11/08 周日送一抽，已经用掉一次
        #expect(snap.freeDraws(now: d("2026-11-08 09:00"), calendar: cal) == 0)
        #expect(snap.freeDraws(now: d("2026-11-15 09:00"), calendar: cal) == 1)
    }

    @Test func pointsFromRecords() {
        var health = HealthSnapshot.empty
        health.targets = Nutrition(kcal: 2800, protein: 140)
        let n = { (k: Double, p: Double) in Nutrition(kcal: k, protein: p) }
        health.days = [
            DietDay(date: d("2026-11-03"), meals: [Meal(id: 0, time: "12:00", text: "a", nutrition: n(2900, 150))]),
            DietDay(date: d("2026-11-04"), meals: [Meal(id: 0, time: "12:00", text: "a", nutrition: n(2000, 100))], complete: false),
        ]
        health.sessions = (3...6).map { i in
            HealthSession(fileURL: URL(fileURLWithPath: "/v/训练记录/2026-11-0\(i).md"), date: d("2026-11-0\(i) 12:00"), kind: .strength,
                          title: "力量", distanceKm: nil, minutes: nil, volume: nil, table: nil, note: "")
        }
        health.sleep = [SleepNight(date: d("2026-11-04"), bedtime: "23:30", wake: "07:00", minutes: 450),
                        SleepNight(date: d("2026-11-05"), bedtime: "01:00", wake: "06:30", minutes: 330)]
        let focus = [FocusSession(start: d("2026-11-05 09:00"), end: d("2026-11-05 17:00"), minutes: 7.5 * 60, label: "x")]
        let a = CardPoints.awards(health: health, focus: focus, vision: .empty, trips: [], since: d("2026-11-02"),
                                  now: d("2026-11-10 10:00"), calendar: cal)
        let keys = Set(a.map(\.key))
        #expect(keys.isSuperset(of: ["diet-complete:2026-11-03", "diet-protein:2026-11-03", "diet-kcal:2026-11-03",
                                     "sleep:2026-11-04", "sleep7:2026-11-04", "sleep:2026-11-05", "focus:2026-11-05:6",
                                     "train:2026-11-03.md", "week:2026-11-02:train"]))
        #expect(!keys.contains("diet-complete:2026-11-04"))
        #expect(!keys.contains("diet-protein:2026-11-04"))
        #expect(!keys.contains("sleep7:2026-11-05"))
        #expect(!keys.contains("focus:2026-11-05:7"))
        #expect(!keys.contains("week:2026-11-02:focus"))
        // 这周（11/09 起）还没过完，不算周奖励
        #expect(!keys.contains { $0.hasPrefix("week:2026-11-09") })
        #expect(a.filter { $0.key.hasPrefix("focus:") }.reduce(0) { $0 + $1.points } == 12)
    }
}

@Suite struct FocusAwayTests {
    private let t0 = d("2026-11-06 16:20")
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    /// 在 LifeOS 里直接锁屏放桌上：锁屏通知晚 10 秒来，解锁回来，不算离开
    @Test func lockOnDeskIsNotLeaving() {
        var a = FocusAway()
        a.leave(at: at(0))
        for s in stride(from: 1.0, through: 9, by: 1) { a.check(at: at(s), locked: false) }
        for s in stride(from: 10.0, through: 900, by: 1) { a.check(at: at(s), locked: true) }
        a.unlock(at: at(900))
        #expect(a.back(at: at(901)) == .ignored)
    }

    /// 切到别的 App 用了 2 分钟，再锁屏：只算锁屏前那 2 分钟
    @Test func otherAppThenLockCountsOnlyTheAppTime() {
        var a = FocusAway()
        a.leave(at: at(0))
        for s in stride(from: 1.0, through: 129, by: 1) { a.check(at: at(s), locked: false) }
        a.lock(at: at(130))  // 真正锁在 120 秒
        for s in stride(from: 131.0, through: 600, by: 1) { a.check(at: at(s), locked: true) }
        #expect(a.back(at: at(601)) == .left(seconds: 120))
    }

    /// 短于 15 秒不算
    @Test func shortAwayIgnored() {
        var a = FocusAway()
        a.leave(at: at(0))
        for s in stride(from: 1.0, through: 10, by: 1) { a.check(at: at(s), locked: false) }
        #expect(a.back(at: at(10)) == .ignored)
    }

    /// App 中间被挂起（检查断了），分不清，不记
    @Test func suspendedIsNotCounted() {
        var a = FocusAway()
        a.leave(at: at(0))
        a.check(at: at(1), locked: false)
        a.check(at: at(1200), locked: false)
        #expect(a.back(at: at(1201)) == .suspended)
        var b = FocusAway()
        b.leave(at: at(0))
        #expect(b.back(at: at(1200)) == .suspended)
    }

    /// 锁屏通知比进后台还早算（往前推 10 秒）时，不早于进后台那一刻
    @Test func lockNeverBeforeLeaving() {
        var a = FocusAway()
        a.leave(at: at(0))
        a.check(at: at(1), locked: false)
        a.check(at: at(2), locked: true)
        a.check(at: at(3), locked: false)
        #expect(a.back(at: at(4)) == .ignored)
        #expect(!a.isAway)
    }
}

@Suite struct FocusSourceTests {
    private let finals = """
    ---
    type: finals-progress
    ---
    # 期末总进度（12/5 → 12/16）

    ## 总览

    | 考试 | 时间 | 已完成 | 估计总量 | 进度 |
    |---|---|---|---|---|
    | CS 1331 | 12/11 | 0 / 9.5 h | 6 块 | 0% |

    ## CS 1331（12/11 11:20）
    详细日程：[[x|y]]

    | 状态 | 块 | 估计 | 用哪页 |
    |---|---|---|---|
    | ☐ | 补课讲义 Part A（链表 / 栈） | 1.5 h | 01 补课讲义 |
    | ☑ | 手写代码练习 10 题 | 2 h | 手写代码练习 |
    | ◐ | 限时模拟卷 + 订正 | 2 h | 限时模拟卷 |

    ## MATH 3406（12/11 14:40）

    | 状态 | 题型 | 估计 |
    |---|---|---|
    | ☑ | 第 11 型 内积恒等式 / 不等式 | 0.75 h |
    | ◐ | 第 12 型 标准正交基、Parseval / Bessel | 0.75 h |

    ## 完成记录
    - 2026-12-05 14:02 · 3406 第 15 型 ☑ · 一句话
    """

    @Test func parsesFinalsProgressWithDoneLast() {
        let courses = FinalsProgress.parse(finals)
        #expect(courses.map(\.name) == ["CS 1331", "MATH 3406"])
        #expect(courses[0].blocks.map(\.name) == ["补课讲义 Part A（链表 / 栈）", "限时模拟卷 + 订正", "手写代码练习 10 题"])
        #expect(courses[0].blocks.map(\.status) == [.todo, .partial, .done])
        #expect(courses[0].blocks[0].estimate == "1.5 h")
        #expect(courses[1].blocks.first?.name == "第 12 型 标准正交基、Parseval / Bessel")
        #expect(courses[1].blocks.last?.status == .done)
        #expect(FinalsProgress.parse("# 没有表\n\n## 课\n文字").isEmpty)
    }

    @Test func loadsFinalsFromSemesterFolderOrEmpty() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(FinalsProgress.load(semester: dir).isEmpty)
        try finals.write(to: dir.appendingPathComponent("期末总进度.md"), atomically: true, encoding: .utf8)
        #expect(FinalsProgress.load(semester: dir).count == 2)
        // `_exports/` 里的优先（手机本来就同步 `_exports/`）
        let exports = dir.appendingPathComponent("_exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        try "## 只有一门\n\n| 状态 | 块 |\n|---|---|\n| ☐ | 一块 |\n".write(to: exports.appendingPathComponent("期末总进度.md"), atomically: true, encoding: .utf8)
        #expect(FinalsProgress.load(semester: dir).count == 1)
    }

    @Test func linkMarkerRoundTrips() {
        let a = FocusLink(kind: .finals, group: "MATH 3406", item: "第 12 型 标准正交基、Parseval / Bessel", progress: .partial)
        #expect(a.marker == "〔期末：MATH 3406 › 第 12 型 标准正交基、Parseval / Bessel：做了一部分〕")
        #expect(FocusLink.split(note: "卡在 Bessel " + a.marker) == ("卡在 Bessel", a))
        let b = FocusLink(kind: .project, group: "LifeOS 全面升级", item: "做〔选择器〕：先 › 后")
        #expect(b.item == "做[选择器]：先 > 后")
        #expect(FocusLink.split(note: b.marker) == ("", b))
        // 不是标记的原样留着
        #expect(FocusLink.split(note: "看了〔某书〕").link == nil)
        #expect(FocusLink.split(note: "看了〔某书〕").note == "看了〔某书〕")
        #expect(FocusLink.split(note: "〔期末：没有分隔〕").link == nil)
        // 步骤原文以“：做完了”结尾、又没选状态：不能被当成状态
        let c = FocusLink(kind: .project, group: "P", item: "先问清楚：做完了")
        #expect(FocusLink.split(note: c.marker).link == c)
        #expect(FocusLink.split(note: c.marker).link?.progress == nil)
        // 名字里有标记符号：选择器给的 label 就是 link.label
        let d = FocusLink(kind: .finals, group: "A›B", item: "x|y")
        #expect(d.label == "A>B：x／y")
    }

    @Test func focusRowsCarryLinkAndOldRowsStillRead() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-test-\(UUID().uuidString)")
        let store = FocusStore(vault: vault)
        let link = FocusLink(kind: .finals, group: "CS 1331", item: "限时模拟卷 + 订正", progress: .done)
        try store.append(FocusSession(start: d("2026-12-05 20:00"), end: d("2026-12-05 20:45"), minutes: 45,
                                      label: link.label, note: "错 2 | 题", link: link), calendar: cal)
        try store.append(FocusSession(start: d("2026-12-05 21:00"), end: d("2026-12-05 21:25"), minutes: 25,
                                      label: "随便", link: FocusLink(kind: .project, group: "LifeOS", item: "第一步")), calendar: cal)
        // 旧格式的行（没有标记）
        let url = store.url(d("2026-12-05"), calendar: cal)
        var text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("| 错 2 ／ 题 〔期末：CS 1331 › 限时模拟卷 + 订正：做完了〕 |"))
        text += "| 22:00 | 22:30 | 30 | 旧的一行 |  | 写完了 |\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        let all = store.load(calendar: cal)
        #expect(all.count == 3)
        #expect(all[0].link == link && all[0].note == "错 2 ／ 题")
        #expect(all[1].link?.kind == .project && all[1].link?.progress == nil && all[1].note.isEmpty)
        #expect(all[2].link == nil && all[2].note == "写完了")
    }

    @Test func restRowsAreMarkedAndKeptOutOfFocusTotals() throws {
        let vault = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-test-\(UUID().uuidString)")
        let store = FocusStore(vault: vault)
        // 先休息（不用先专注），再专注，再休息（没选做什么）
        try store.append(.rest(start: d("2026-12-05 19:00"), end: d("2026-12-05 19:15"), label: "讲书"), calendar: cal)
        try store.append(FocusSession(start: d("2026-12-05 19:20"), end: d("2026-12-05 20:05"), minutes: 45, label: "线代"), calendar: cal)
        try store.append(.rest(start: d("2026-12-05 20:05"), end: d("2026-12-05 20:15"), label: ""), calendar: cal)
        // 专注的“做什么”恰好以标记开头，也不能被读成休息
        try store.append(FocusSession(start: d("2026-12-05 21:00"), end: d("2026-12-05 21:25"), minutes: 25, label: "〔休息〕不是休息"), calendar: cal)
        let url = store.url(d("2026-12-05"), calendar: cal)
        var text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("| 19:00 | 19:15 | 15 | 〔休息〕讲书 |  |  |"))
        #expect(text.contains("| 20:05 | 20:15 | 10 | 〔休息〕 |  |  |"))
        #expect(text.contains("| [休息〕不是休息 |"))
        // 一张表、一个表头
        #expect(text.components(separatedBy: "| 开始 |").count == 2)
        // 旧行照常读
        text += "| 22:00 | 22:30 | 30 | 旧的一行 |  | 写完了 |\n"
        try text.write(to: url, atomically: true, encoding: .utf8)

        let focus = store.load(calendar: cal)
        #expect(focus.map(\.label) == ["线代", "[休息〕不是休息", "旧的一行"])
        #expect(focus.allSatisfy { $0.kind == .focus })
        let rests = store.loadRests(calendar: cal)
        #expect(rests.map(\.label) == ["讲书", ""])
        #expect(rests.map(\.minutes) == [15, 10])
        #expect(rests.allSatisfy { $0.isRest && $0.link == nil })
        let all = store.loadAll(calendar: cal)
        #expect(all.count == 5)
        // 电脑版和积分用的统计：休息不算专注
        #expect(FocusSummary.minutes(on: d("2026-12-05"), in: all, calendar: cal) == 100)
        #expect(FocusSummary.minutes(on: d("2026-12-05"), in: focus, calendar: cal) == 100)
        #expect(FocusSummary.restMinutes(on: d("2026-12-05"), in: all, calendar: cal) == 25)
        #expect(!FocusSummary.byLabel(on: d("2026-12-05"), in: all, calendar: cal).contains { $0.label == "讲书" })
        // 收藏积分：只按专注算（100 分钟 → 满 1 小时）
        let a = CardPoints.awards(health: .empty, focus: focus, vision: .empty, trips: [], since: d("2026-12-01"),
                                  now: d("2026-12-06 12:00"), calendar: cal)
        #expect(a.filter { $0.key.hasPrefix("focus:2026-12-05") }.count == 1)
        // 休息行 id 和同一时刻同名的专注不撞
        #expect(FocusSession.rest(start: d("2026-12-05 19:00"), end: d("2026-12-05 19:05"), label: "x").id
                != FocusSession(start: d("2026-12-05 19:00"), end: d("2026-12-05 19:05"), minutes: 5, label: "x").id)
    }

    @Test func openStepsSkipClosedAndDone() {
        let text = """
        ---
        type: project
        title: P
        ---
        ## 步骤
        - [x] 做完的
        - [ ] 没做的 · 2026-12-10
        """
        let open = VisionProject.parse(text: text, fileURL: file, calendar: cal)!
        var closed = open
        closed.status = "做完了"
        let snap = VisionSnapshot(visions: [], projects: [open, closed], ideas: [])
        #expect(snap.openSteps.count == 1)
        #expect(snap.openSteps[0].steps.map(\.text) == ["没做的"])
    }
}

/// 手机专注结束选“做完了”时勾上远景步骤（2026-12-05）
@Suite struct FocusCompleteStepTests {
    private func vault(_ projects: [String: String]) throws -> (VisionStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VisionStore(vault: dir)
        try FileManager.default.createDirectory(at: store.projectsDir, withIntermediateDirectories: true)
        for (name, text) in projects {
            try text.write(to: store.projectsDir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return (store, dir.appendingPathComponent("scratch"))
    }

    private let text = "---\ntype: project\ntitle: LifeOS 全面升级\n---\n## 步骤\n- [x] 做选择器\n  - [ ] 勾〔步骤〕：做完了 · 2026-12-06   \n- [ ] 写测试\n\n## 进展记录\n- [ ] 写测试\n"

    private func link(_ item: String, _ p: FocusLink.Progress? = .done, group: String = "LifeOS 全面升级") -> FocusLink {
        FocusLink(kind: .project, group: group, item: item, progress: p)
    }

    @Test func checkboxChangesOnlyOneCharacter() {
        #expect(StepCheckbox.set("  - [ ] 写 · 2026-12-06  ", done: true) == "  - [x] 写 · 2026-12-06  ")
        #expect(StepCheckbox.set("\t- [X] 写", done: false) == "\t- [ ] 写")
        #expect(StepCheckbox.set("- 不是勾选", done: true) == nil)
    }

    @Test func ticksOnlyThatStepByteForByte() throws {
        let (store, scratch) = try vault(["a.md": text])
        let url = store.projectsDir.appendingPathComponent("a.md")
        // 标记里的步骤文字被规整过（〔〕→[]、结尾“：做完了”→“:做完了”），照样对得上；行尾日期和空格原样
        let l = link("勾〔步骤〕：做完了")
        #expect(try store.completeStep(l, calendar: cal, scratch: scratch) == .ticked)
        let after = try String(contentsOf: url, encoding: .utf8)
        #expect(after == text.replacingOccurrences(of: "  - [ ] 勾〔步骤〕", with: "  - [x] 勾〔步骤〕"))
        // 已经勾了：不重复写
        #expect(try store.completeStep(l, calendar: cal, scratch: scratch) == .alreadyDone)
        #expect(try String(contentsOf: url, encoding: .utf8) == after)
        // “写测试”只认步骤一节里的那一行，进展记录里的同名行不动
        #expect(try store.completeStep(link("写测试"), calendar: cal, scratch: scratch) == .ticked)
        #expect(try String(contentsOf: url, encoding: .utf8).hasSuffix("- [x] 写测试\n\n## 进展记录\n- [ ] 写测试\n"))
    }

    @Test func otherProgressAndFinalsNeverWrite() throws {
        let (store, scratch) = try vault(["a.md": text])
        let url = store.projectsDir.appendingPathComponent("a.md")
        for p in [nil, FocusLink.Progress.untouched, .partial] {
            #expect(try store.completeStep(link("写测试", p), calendar: cal, scratch: scratch) == nil)
        }
        let finals = FocusLink(kind: .finals, group: "LifeOS 全面升级", item: "写测试", progress: .done)
        #expect(try store.completeStep(finals, calendar: cal, scratch: scratch) == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    @Test func notFoundDoesNotWrite() throws {
        let (store, scratch) = try vault(["a.md": text])
        let url = store.projectsDir.appendingPathComponent("a.md")
        #expect(try store.completeStep(link("电脑上改了名的步骤"), calendar: cal, scratch: scratch) == .notFound)
        #expect(try store.completeStep(link("写测试", group: "别的项目"), calendar: cal, scratch: scratch) == .notFound)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
        // 项目文件夹不存在也不新建
        let (empty, s2) = try vault([:])
        try FileManager.default.removeItem(at: empty.projectsDir)
        #expect(try empty.completeStep(link("写测试"), calendar: cal, scratch: s2) == .notFound)
        #expect(!FileManager.default.fileExists(atPath: empty.projectsDir.path))
    }

    @Test func sameNameSteps() throws {
        // 同名的一个勾了一个没勾：可能联动的那步刚在电脑上勾了，保守起见不写
        let one = "---\ntype: project\ntitle: P\n---\n## 步骤\n- [x] 复习\n- [ ] 复习 · 2026-12-08\n"
        // 两个都没勾：不知道是哪一步，不写
        let two = "---\ntype: project\ntitle: Q\n---\n## 步骤\n- [ ] 复习\n- [ ] 复习\n"
        let (store, scratch) = try vault(["p.md": one, "q.md": two])
        #expect(try store.completeStep(link("复习", group: "P"), calendar: cal, scratch: scratch) == .ambiguous)
        #expect(try String(contentsOf: store.projectsDir.appendingPathComponent("p.md"), encoding: .utf8) == one)
        // 规整后撞名（〔A〕和 [A]）也算同名
        let three = "---\ntype: project\ntitle: R〔1〕\n---\n## 步骤\n- [x] 写〔A〕\n- [ ] 写[A]\n"
        let (s3, sc3) = try vault(["r.md": three])
        #expect(try s3.completeStep(link("写〔A〕", group: "R〔1〕"), calendar: cal, scratch: sc3) == .ambiguous)
        #expect(try String(contentsOf: s3.projectsDir.appendingPathComponent("r.md"), encoding: .utf8) == three)
        // 标题里带〔〕也能找到项目
        let four = "---\ntype: project\ntitle: R〔1〕\n---\n## 步骤\n- [ ] 写〔A〕\n"
        let (s4, sc4) = try vault(["r.md": four])
        #expect(try s4.completeStep(link("写〔A〕", group: "R〔1〕"), calendar: cal, scratch: sc4) == .ticked)
        #expect(try store.completeStep(link("复习", group: "Q"), calendar: cal, scratch: scratch) == .ambiguous)
        #expect(try String(contentsOf: store.projectsDir.appendingPathComponent("q.md"), encoding: .utf8) == two)
        // 两个项目同名：也不写
        let (dup, s2) = try vault(["p.md": one, "p2.md": one])
        #expect(try dup.completeStep(link("复习", group: "P"), calendar: cal, scratch: s2) == .ambiguous)
        #expect(try String(contentsOf: dup.projectsDir.appendingPathComponent("p.md"), encoding: .utf8) == one)
        #expect(try String(contentsOf: dup.projectsDir.appendingPathComponent("p2.md"), encoding: .utf8) == one)
    }
}

@Suite struct AudioSessionRulesTests {
    private let mixed = AudioSessionState(isPlayback: true, mixesWithOthers: true, longFormPolicy: false)
    private let longForm = AudioSessionState(isPlayback: true, mixesWithOthers: false, longFormPolicy: true)

    /// 12-08 的 bug：开着专注 / 休息计时放听书，计时那边把会话改成混音 → 锁屏没控制、和音乐 App 一起响
    @Test func cueNeverMixesWhilePodcastActive() {
        #expect(AudioSessionRules.cuePlan(duck: false, podcastActive: true) == nil)
        #expect(AudioSessionRules.cuePlan(duck: true, podcastActive: true) == nil)
    }

    @Test func cueKeepsTimerBehaviourWhenPodcastIdle() {
        #expect(AudioSessionRules.cuePlan(duck: false, podcastActive: false) == .mix)
        #expect(AudioSessionRules.cuePlan(duck: true, podcastActive: false) == .mixDuck)
    }

    @Test func longFormDetection() {
        #expect(AudioSessionRules.isLongForm(longForm))
        #expect(!AudioSessionRules.isLongForm(mixed))
        // 策略对了但还带着混音也不算（只看类别和策略会漏掉）
        #expect(!AudioSessionRules.isLongForm(AudioSessionState(isPlayback: true, mixesWithOthers: true, longFormPolicy: true)))
        #expect(!AudioSessionRules.isLongForm(AudioSessionState(isPlayback: false, mixesWithOthers: false, longFormPolicy: true)))
    }

    @Test func repairOnlyWhenPodcastActiveAndSessionWrong() {
        #expect(AudioSessionRules.needsRepair(podcastActive: true, state: mixed))
        #expect(!AudioSessionRules.needsRepair(podcastActive: true, state: longForm))
        #expect(!AudioSessionRules.needsRepair(podcastActive: false, state: mixed))  // 没在放：计时的混音保持
    }
}

@Suite struct PodcastIntentTests {
    private let t0 = Date(timeIntervalSince1970: 1000)

    private func playing() -> PodcastIntent {
        var i = PodcastIntent()
        i.handle(.play(now: t0))
        return i
    }

    @Test func activeRightAfterPlayEvenIfPlayerStillPaused() {
        let i = playing()
        // 刚按播放、播放器状态还没跟上：立即算在放
        #expect(i.isActive(hasEpisode: true, playerPaused: true, now: t0.addingTimeInterval(0.5)))
        #expect(i.isActive(hasEpisode: true, playerPaused: false, now: t0.addingTimeInterval(600)))
        #expect(!i.isActive(hasEpisode: false, playerPaused: false, now: t0))
    }

    @Test func userPauseStopsIntent() {
        var i = playing()
        let r1 = i.handle(.pause)
        #expect(r1)
        #expect(!i.isActive(hasEpisode: true, playerPaused: false, now: t0))
        let r2 = i.handle(.pause)
        #expect(!r2)  // 已经停了：不再报“刚停”
    }

    /// 审查【挡】：耳机断开等被动停止不走 pause()，意图不能一直算在放，否则之后开专注静音会在独占会话里启动、打断音乐
    @Test func routeLostStopsIntent() {
        var i = playing()
        let r3 = i.handle(.routeLost)
        #expect(r3)
        #expect(!i.wantsPlaying)
        #expect(!i.isActive(hasEpisode: true, playerPaused: true, now: t0.addingTimeInterval(60)))
    }

    @Test func passivelyPausedPlayerIsNotActiveAfterGrace() {
        var i = playing()
        // 【挡】的守卫：没有任何通知、播放器自己停了（比如文件加载失败）：过了宽限期就不算在放
        #expect(!i.isActive(hasEpisode: true, playerPaused: true, now: t0.addingTimeInterval(PodcastIntent.grace + 0.1)))
        let inGrace = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(1)))
        #expect(!inGrace)  // 宽限期内不报
        let first = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(3)))
        #expect(first)  // isActive 刚变 false：报一次“刚停”
        let again = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(4)))
        #expect(!again)  // 只报一次
        #expect(i.wantsPlaying)  // tick 不改意图
        #expect(!i.isActive(hasEpisode: true, playerPaused: true, now: t0.addingTimeInterval(4)))
        let pausedAfter = i.handle(.pause)
        #expect(!pausedAfter)  // 已经报过，不重复
    }

    /// 第二轮建议 1：tick 比打断通知先到也不能丢掉“打断前在放”，来电挂断后要接着放
    @Test func tickBeforeInterruptionStillResumes() {
        var i = playing()
        _ = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(PodcastIntent.grace + 1)))
        let began = i.handle(.interruptionBegan)
        #expect(!began)  // tick 已经报过“刚停”
        let resume = i.interruptionEnded(shouldResume: true)
        #expect(resume)
    }

    @Test func passiveStopReportedAgainAfterPlayingResumes() {
        var i = playing()
        _ = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(3)))
        _ = i.handle(.tick(playerPaused: false, now: t0.addingTimeInterval(4)))  // 又放起来了
        let second = i.handle(.tick(playerPaused: true, now: t0.addingTimeInterval(5)))
        #expect(second)
    }

    @Test func tickWhilePlayingKeepsIntent() {
        var i = playing()
        let r6 = i.handle(.tick(playerPaused: false, now: t0.addingTimeInterval(300)))
        #expect(!r6)
        #expect(i.wantsPlaying)
    }

    /// 建议 4：打断结束只把打断前在放的接着放，用户自己暂停的不放起来
    @Test func interruptionResumesOnlyIfWasPlaying() {
        var i = playing()
        let r7 = i.handle(.interruptionBegan)
        #expect(r7)
        #expect(!i.wantsPlaying)
        let r8 = i.interruptionEnded(shouldResume: true)
        #expect(r8)

        var paused = playing()
        paused.handle(.pause)
        paused.handle(.interruptionBegan)
        let r9 = paused.interruptionEnded(shouldResume: true)
        #expect(!r9)

        var noResume = playing()
        noResume.handle(.interruptionBegan)
        let r10 = noResume.interruptionEnded(shouldResume: false)
        #expect(!r10)
    }

    @Test func pauseDuringInterruptionCancelsAutoResume() {
        var i = playing()
        i.handle(.interruptionBegan)
        i.handle(.pause)
        let r11 = i.interruptionEnded(shouldResume: true)
        #expect(!r11)
    }

    @Test func doubleInterruptionBeganKeepsResumeFlag() {
        var i = playing()
        i.handle(.interruptionBegan)
        i.handle(.interruptionBegan)
        let r12 = i.interruptionEnded(shouldResume: true)
        #expect(r12)
    }

    @Test func finishedKeepsIntentOnlyWhenNextEpisodeFollows() {
        var a = playing()
        let r13 = a.handle(.finished(hasNext: true))
        #expect(!r13)
        #expect(a.wantsPlaying)
        var b = playing()
        let r14 = b.handle(.finished(hasNext: false))
        #expect(r14)
        var c = playing()
        let r15 = c.handle(.sleepFired)
        #expect(r15)
    }

    /// 建议 3 的守卫：每种停下都要报“刚停”，App 才会让计时回到混音
    @Test func everyStopReportsTransition() {
        for e: PodcastIntent.Event in [.pause, .stop, .interruptionBegan, .routeLost, .passiveStop, .sleepFired, .finished(hasNext: false)] {
            var i = playing()
            let stopped = i.handle(e)
            #expect(stopped, "\(e)")
        }
    }

    @Test func repairBackoffGrows() {
        #expect(AudioSessionRules.repairBackoff(failures: 0) == 5)
        #expect(AudioSessionRules.repairBackoff(failures: 1) == 30)
        #expect(AudioSessionRules.repairBackoff(failures: 2) == 120)
        #expect(AudioSessionRules.repairBackoff(failures: 9) == 120)
    }
}
