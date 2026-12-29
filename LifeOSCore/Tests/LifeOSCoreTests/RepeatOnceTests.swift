import Testing
import Foundation
@testable import LifeOSCore

/// 重复事项“只这一次 / 整个系列”的边界：跨月跨年、夏令时、撞上系列里另一天、repeat_until、改系列、同步冲突。样本都是编的。
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()
private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }
private func text(_ date: Date) -> String { DateText.format(date, withTime: true, calendar: cal) }
private func range(_ a: String, _ b: String) -> DateInterval { DateInterval(start: d(a), end: d(b)) }
private func item(_ front: String) -> LifeItem {
    LifeItem.parse(text: "---\ntype: life-item\n\(front)\n---\n正文\n", fileURL: URL(fileURLWithPath: "/tmp/事项/样本.md"), calendar: cal)!
}
private func starts(_ i: LifeItem, _ a: String, _ b: String) -> [String] {
    Recurrence.occurrences(of: i, in: range(a, b), calendar: cal).map { text($0.start) }
}

@Suite struct RepeatOnceExpansionTests {
    @Test func acrossMonthAndYear() {
        let i = item("title: 样本\nstart: 2026-12-03 18:00\nrepeat: weekly:thu\nexceptions:\n  - date: 2026-12-31\n    start: 2027-01-02 09:30")
        #expect(starts(i, "2026-12-25", "2027-01-01") == [])
        #expect(starts(i, "2027-01-01", "2027-01-08") == ["2027-01-02 09:30", "2027-01-07 18:00"])
        // 每月 31 日：小月落在最后一天，例外也按那天对
        let m = item("title: 样本\nstart: 2026-10-31 10:00\nrepeat: monthly:31\nexceptions:\n  - date: 2026-11-30\n    start: 2026-12-01 10:00")
        #expect(starts(m, "2026-11-01", "2027-01-01") == ["2026-12-01 10:00", "2026-12-31 10:00"])
        // 每年一次的挪到上一年
        let y = item("title: 样本\nstart: 2025-01-01 10:00\nrepeat: yearly\nexceptions:\n  - date: 2027-01-01\n    start: 2026-12-30 10:00")
        #expect(starts(y, "2026-12-01", "2027-02-01") == ["2026-12-30 10:00"])
    }

    @Test func movedOntoAnotherOccurrenceKeepsBoth() {
        let i = item("title: 样本\nstart: 2026-11-02 18:00\nrepeat: weekly:mon,wed\nexceptions:\n  - date: 2026-11-02\n    start: 2026-11-04 18:00")
        let o = Recurrence.occurrences(of: i, in: range("2026-11-02", "2026-11-09"), calendar: cal)
        #expect(o.map { text($0.start) } == ["2026-11-04 18:00", "2026-11-04 18:00"])
        #expect(Set(o.map(\.id)).count == 2)
        // 只取消挪过来的那次，本来的不受影响
        #expect(o.filter(\.adjusted).map { text($0.seriesStart!) } == ["2026-11-02 18:00"])
    }

    @Test func repeatUntil() {
        let base = "title: 样本\nstart: 2026-11-02 18:00\nrepeat: weekly:mon\nrepeat_until: 2026-11-16\nexceptions:\n"
        // 最后一次挪到截止之后：照样出现；截止之后本来就没有的那次：不会冒出来
        let i = item(base + "  - date: 2026-11-16\n    start: 2026-11-20 18:00\n  - date: 2026-11-23\n    start: 2026-11-24 18:00")
        #expect(starts(i, "2026-11-10", "2026-12-31") == ["2026-11-20 18:00"])
        #expect(Recurrence.adjustments(of: i, calendar: cal).map(\.matches) == [true, false])
    }

    @Test func daylightSaving() {
        // 2027-03-14 美东跳过 02:00–03:00；2026-11-01 多一小时
        let i = item("title: 样本\nstart: 2027-03-01 18:00\nend: 2027-03-01 19:30\nrepeat: daily\nexceptions:\n"
            + "  - date: 2027-03-13\n    start: 2027-03-14 18:00\n  - date: 2027-03-15\n    start: 2027-03-14 02:30")
        let o = Recurrence.occurrences(of: i, in: range("2027-03-13", "2027-03-16"), calendar: cal)
        #expect(o.map { text($0.start) } == ["2027-03-14 03:30", "2027-03-14 18:00", "2027-03-14 18:00"])
        #expect(o.allSatisfy { $0.end!.timeIntervalSince($0.start) == 5400 })
        // 时间窗挪过夏令时：不多占一天、不少一天
        for (from, to, end) in [("2027-03-08", "2027-03-13", "2027-03-15 23:59"), ("2026-10-26", "2026-10-31", "2026-11-02 23:59")] {
            let last = cal.date(byAdding: .day, value: 2, to: d(from))!
            let w = item("kind: window\ntitle: 样本\nstart: \(from)\nend: \(DateText.format(last, withTime: false, calendar: cal))\nrepeat: monthly\nexceptions:\n  - date: \(from)\n    start: \(to)")
            let r = Recurrence.occurrences(of: w, in: range(from, end), calendar: cal)
            #expect(r.map { text($0.end!) } == [end])
        }
        // 多天的全天事项，系列跨到冬令时以后仍占满最后一天
        let a = item("title: 样本\nstart: 2026-10-31\nend: 2026-11-02\nall_day: true\nrepeat: yearly")
        #expect(Recurrence.occurrences(of: a, in: range("2026-11-02", "2026-11-03"), calendar: cal).map { text($0.end!) } == ["2026-11-02 00:00"])
    }

    @Test func longerEndReachesNextDay() {
        let i = item("title: 样本\nstart: 2026-11-02 20:00\nrepeat: weekly:mon\nexceptions:\n  - date: 2026-11-02\n    end: 2026-11-03 02:00")
        #expect(starts(i, "2026-11-03", "2026-11-04") == ["2026-11-02 20:00"])
    }

    @Test func remindersFollowTheOneChange() {
        let base = "title: 样本\nstart: 2026-11-02 18:00\nrepeat: weekly:mon\nrepeat_until: 2026-11-16\nremind: 1h"
        func fire(_ i: LifeItem) -> [String] {
            ReminderPlanner.triggers(items: [i], now: d("2026-11-03 08:00"), defaultEventMinutes: nil, calendar: cal).map { text($0.fireDate) }
        }
        #expect(fire(item(base)) == ["2026-11-09 17:00", "2026-11-16 17:00"])
        // 已经过去的 11-02 挪到以后、11-09 挪到另一天、11-16 取消
        let i = item(base + "\nexceptions:\n  - date: 2026-11-02\n    start: 2026-11-05 10:00\n  - date: 2026-11-09\n    start: 2026-11-12 20:00\n  - date: 2026-11-16\n    skip: true")
        #expect(fire(i) == ["2026-11-05 09:00", "2026-11-12 19:00"])
    }

    @Test func changesKeepsOnlyDifferences() {
        let i = item("title: 样本\nlocation: A\nstart: 2026-11-02 18:00\nend: 2026-11-02 19:00\nrepeat: weekly:mon")
        func change(_ s: String, _ e: String, title: String = "样本") -> RecurrenceException {
            RecurrenceException.changes(of: i, seriesStart: d("2026-11-09 18:00"), start: d(s), end: d(e), title: title, location: "A", note: " ", calendar: cal)
        }
        #expect(change("2026-11-09 18:00", "2026-11-09 19:00").isEmpty)
        let moved = change("2026-11-10 20:00", "2026-11-10 21:00")
        #expect(moved.start == d("2026-11-10 20:00") && moved.end == nil && moved.title == nil)
        #expect(change("2026-11-09 18:00", "2026-11-09 20:00").end == d("2026-11-09 20:00"))
    }
}

@Suite struct RepeatOnceFileTests {
    /// 临时 vault，用完删掉
    private func withVault(_ body: (VaultStore, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-once-\(UUID().uuidString)")
        let store = VaultStore(root: dir)
        try FileManager.default.createDirectory(at: store.itemsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(store, store.itemsDir.appendingPathComponent("样本.md"))
    }
    private func write(_ s: String, _ url: URL) throws { try s.write(to: url, atomically: true, encoding: .utf8) }
    private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    private let head = "---\ntype: life-item\ntitle: 样本\nstart: 2026-11-02 18:00\nend: 2026-11-02 19:00\nrepeat: weekly:mon,wed\n"

    @Test func onlyTouchesItsOwnEntry() throws {
        try withVault { store, url in
            // 手写的样子：顶格 `- `、注释、空行、App 不认识的字段
            let mine = "- date: 2026-11-04   # 那周出门\n  skip: true\n\n# 说明\n- date: 2026-11-11\n  start: 2026-11-12 20:00\n  mood: 好\n"
            try write(head + "exceptions:\n" + mine + "done: false\n---\n正文\n", url)
            let i = store.loadItems(calendar: cal)[0]
            #expect(i.exceptions.count == 2)
            try store.setException(RecurrenceException(date: d("2026-11-09"), note: "改到 #2 教室"), forSeriesDate: d("2026-11-09"), of: i, calendar: cal)
            #expect(try read(url) == head + "exceptions:\n" + mine.replacingOccurrences(of: "- date: 2026-11-11", with: "- date: 2026-11-09\n  note: \"改到 #2 教室\"\n- date: 2026-11-11")
                + "done: false\n---\n正文\n")
            #expect(store.loadItems(calendar: cal)[0].exceptions.first { $0.date == d("2026-11-09") }?.note == "改到 #2 教室")
            // 改有陌生字段的那条：陌生字段留着
            try store.setException(RecurrenceException(date: d("2026-11-11"), skip: true), forSeriesDate: d("2026-11-11"), of: i, calendar: cal)
            #expect(try read(url).contains("- date: 2026-11-11\n  skip: true\n  mood: 好\ndone: false"))
        }
    }

    @Test func refusesToOverwriteUnreadableList() throws {
        try withVault { store, url in
            let original = head + "exceptions: [{date: 2026-11-04, skip: true}]\n---\n"
            try write(original, url)
            let i = store.loadItems(calendar: cal)[0]
            #expect(throws: (any Error).self) {
                try store.setException(RecurrenceException(date: d("2026-11-09"), skip: true), forSeriesDate: d("2026-11-09"), of: i, calendar: cal)
            }
            #expect(try read(url) == original)
        }
    }

    @Test func movingSeriesCarriesExceptions() throws {
        try withVault { store, url in
            try write(head + "repeat_until: 2026-11-30\nexceptions:\n  - date: 2026-11-04   # 注释\n    skip: true\n  - date: 2026-11-09\n    start: 2026-11-14 10:00\n---\n", url)
            // 把 11-16（周一）拖到 11-17 19:00，整个系列
            let w = try store.moveSeries(store.loadItems(calendar: cal)[0], from: d("2026-11-16 18:00"), to: d("2026-11-17 19:00"), calendar: cal)
            #expect(w.orphaned == 0)
            let i = store.loadItems(calendar: cal)[0]
            #expect(i.repeatRule == .weekly([3, 5]))
            #expect(starts(i, "2026-11-01", "2026-12-31") == ["2026-11-03 19:00", "2026-11-12 19:00", "2026-11-14 10:00", "2026-11-17 19:00",
                                                              "2026-11-19 19:00", "2026-11-24 19:00", "2026-11-26 19:00", "2026-12-01 19:00"])
            #expect(try read(url).contains("  - date: 2026-11-05   # 注释\n    skip: true"))
        }
    }

    @Test func movingOtherRules() throws {
        try withVault { store, url in
            func moved(_ front: String, _ from: String, _ to: String) throws -> LifeItem {
                try write("---\ntitle: 样本\n\(front)\n---\n", url)
                try store.moveSeries(store.loadItems(calendar: cal)[0], from: d(from), to: d(to), calendar: cal)
                return store.loadItems(calendar: cal)[0]
            }
            // 每天：只改钟点；夏令时前后也是同一个钟点
            let day = try moved("start: 2026-10-20 18:00\nrepeat: daily\nexceptions:\n  - date: 2026-11-05\n    skip: true", "2026-11-04 18:00", "2026-11-05 20:00")
            #expect(text(day.start) == "2026-10-20 20:00" && day.exceptions[0].date == d("2026-11-05"))
            let month = try moved("start: 2026-10-31 18:00\nrepeat: monthly:31\nexceptions:\n  - date: 2026-12-31\n    skip: true", "2026-12-31 18:00", "2026-12-29 18:00")
            #expect(month.repeatRule == .monthly(29) && text(month.start) == "2026-10-29 18:00" && month.exceptions[0].date == d("2026-12-29"))
            let year = try moved("start: 2024-12-31 18:00\nrepeat: yearly", "2026-12-31 18:00", "2027-01-01 18:00")
            #expect(text(year.start) == "2025-01-01 18:00")
        }
    }

    @Test func editingSeriesTimeOrRule() throws {
        try withVault { store, url in
            let weekly = "---\ntitle: 样本\nstart: 2026-11-02 18:00\nrepeat: weekly:mon\nexceptions:\n  - date: 2026-11-09\n    note: 带书\n  - date: 2026-11-16\n    start: 2026-11-16 20:00\n---\n"
            // 只改钟点：没单独定时间的那次跟着走，单独定过时间的不动
            try write(weekly, url)
            #expect(try store.updateSeries(store.loadItems(calendar: cal)[0], set: [("start", "2026-11-02 08:00")], calendar: cal).orphaned == 0)
            #expect(starts(store.loadItems(calendar: cal)[0], "2026-11-09", "2026-11-23") == ["2026-11-09 08:00", "2026-11-16 20:00"])
            // 周一改成周二：例外跟到周二
            try write(weekly, url)
            #expect(try store.updateSeries(store.loadItems(calendar: cal)[0], set: [("repeat", "weekly:tue")], calendar: cal).orphaned == 0)
            #expect(store.loadItems(calendar: cal)[0].exceptions.map(\.date) == [d("2026-11-10"), d("2026-11-17")])
            // 改成每月：对不上的不删，报数
            try write(weekly, url)
            #expect(try store.updateSeries(store.loadItems(calendar: cal)[0], set: [("repeat", "monthly:2")], calendar: cal).orphaned == 2)
            #expect(store.loadItems(calendar: cal)[0].exceptions.count == 2)
        }
    }

    @Test func mergesConflictCopies() throws {
        try withVault { store, url in
            let copy = store.itemsDir.appendingPathComponent("样本.sync-conflict-20261103-101112-ABCDEFG.md")
            let tail = "---\n正文\n"
            // 正本取消 11-04、改了 11-09；另一台取消 11-09、11-11
            try write(head + "exceptions:\n  - date: 2026-11-04\n    skip: true\n  - date: 2026-11-09\n    note: 正本\n" + tail, url)
            try write(head + "exceptions:\n  - date: 2026-11-09\n    skip: true\n  - date: 2026-11-11\n    skip: true\n" + tail, copy)
            let items = store.loadItems(calendar: cal)
            #expect(items.count == 1 && items[0].fileURL.lastPathComponent == "样本.md")
            #expect(starts(items[0], "2026-11-02", "2026-11-16") == ["2026-11-02 18:00", "2026-11-09 18:00"])
            #expect(try !read(url).contains("2026-11-11"), "只读时不写文件")
            // 恢复只在副本里有的那次：并进正本、去掉那条，副本交给调用方收走
            let w = try store.setException(nil, forSeriesDate: d("2026-11-11"), of: items[0], calendar: cal)
            #expect(w.absorbed.map(\.lastPathComponent) == [copy.lastPathComponent])
            #expect(FileManager.default.fileExists(atPath: copy.path))
            #expect(try !read(url).contains("2026-11-11") && read(url).contains("note: 正本"))
            // 别的地方也不一样（标题）、不重复的事项：照旧都列出来，不藏
            try write(try read(url).replacingOccurrences(of: "title: 样本", with: "title: 另一个"), copy)
            #expect(store.loadItems(calendar: cal).count == 2)
            for u in [url, copy] { try write("---\ntitle: 单次\nstart: 2026-11-02 18:00\n---\n", u) }
            #expect(store.loadItems(calendar: cal).count == 2)
        }
    }
}
