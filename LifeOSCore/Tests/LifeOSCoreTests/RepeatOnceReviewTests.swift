import Testing
import Foundation
@testable import LifeOSCore

/// 重复事项“只这一次 / 整个系列”第 1 轮审查退回的问题（样本都是编的）
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()
private func d(_ s: String) -> Date { DateText.parse(s, calendar: cal)! }
private func text(_ date: Date) -> String { DateText.format(date, withTime: true, calendar: cal) }

private final class Box {
    let store: VaultStore
    let url: URL
    var copy: URL { store.itemsDir.appendingPathComponent("样本.sync-conflict-20261103-101112-ABCDEFG.md") }
    init() throws {
        store = VaultStore(root: FileManager.default.temporaryDirectory.appendingPathComponent("lifeos-review-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: store.itemsDir, withIntermediateDirectories: true)
        url = store.itemsDir.appendingPathComponent("样本.md")
    }
    deinit { try? FileManager.default.removeItem(at: store.root) }
    func write(_ front: String, to u: URL? = nil) throws {
        try "---\ntitle: 样本\n\(front)\n---\n正文\n".write(to: u ?? url, atomically: true, encoding: .utf8)
    }
    var raw: String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
    var item: LifeItem { store.loadItems(calendar: cal).first { $0.fileURL.lastPathComponent == "样本.md" }! }
    func starts(_ a: String, _ b: String) -> [String] {
        Recurrence.occurrences(of: item, in: DateInterval(start: d(a), end: d(b)), calendar: cal).map { text($0.start) }
    }
}

@Suite struct RepeatOnceReviewTests {
    @Test func timeOnlyMoveKeepsDayOfMonth() throws {
        for rule in ["monthly:31", "monthly"] {
            let b = try Box()
            try b.write("start: 2026-10-31 18:00\nrepeat: \(rule)\nexceptions:\n  - date: 2026-12-31\n    skip: true")
            let w = try b.store.moveSeries(b.item, from: d("2026-11-30 18:00"), to: d("2026-11-30 19:00"), calendar: cal)
            #expect(b.raw.contains("start: 2026-10-31 19:00\nrepeat: \(rule)\n") && w.orphaned == 0)
            #expect(b.starts("2026-10-01", "2027-02-01") == ["2026-10-31 19:00", "2026-11-30 19:00", "2027-01-31 19:00"])
        }
    }

    @Test func monthlyMoveAddsNoExtraOccurrence() throws {
        let b = try Box()
        try b.write("start: 2026-10-20 18:00\nend: 2026-10-20 19:00\nrepeat: monthly:15\nrepeat_until: 2027-01-15")
        try b.store.moveSeries(b.item, from: d("2026-11-15 18:00"), to: d("2026-11-25 18:00"), calendar: cal)
        #expect(b.starts("2026-10-01", "2027-06-01") == ["2026-11-25 18:00", "2026-12-25 18:00", "2027-01-25 18:00"])
        #expect(b.item.duration == 3600)
        // 月底：截止日不能因为大小月差一天丢掉最后一次，也不能多出一次
        for (from, to) in [("2026-10-31 18:00", "2026-10-29 18:00"), ("2026-11-30 18:00", "2026-11-29 18:00")] {
            for until in ["2026-11-30", "2026-12-30"] {
                try b.write("start: 2026-10-31 18:00\nrepeat: monthly:31\nrepeat_until: \(until)")
                try b.store.moveSeries(b.item, from: d(from), to: d(to), calendar: cal)
                #expect(b.starts("2026-10-01", "2027-06-01") == ["2026-10-29 18:00", "2026-11-29 18:00"], "\(from) \(until)")
            }
        }
        // 跨月拖
        try b.write("start: 2026-02-15 18:00\nrepeat: monthly:15")
        try b.store.moveSeries(b.item, from: d("2026-11-15 18:00"), to: d("2026-12-03 18:00"), calendar: cal)
        #expect(b.starts("2026-01-01", "2026-05-01") == ["2026-03-03 18:00", "2026-04-03 18:00"])
    }

    @Test func changingStartCarriesExceptions() throws {
        // (规则, 旧开始, 新开始, 新规则, 例外, 应该挪到)
        let cases = [("weekly", "2026-11-01", "2026-11-02", "weekly", "2026-11-08", "2026-11-09"),
                     ("weekly", "2026-11-01", "2026-11-02", "weekly:mon", "2026-11-08", "2026-11-09"),
                     ("weekly:fri", "2026-11-06", "2026-11-09", "weekly:mon", "2026-11-13", "2026-11-16"),
                     // 只推迟系列开头、星期几没变：后面的次数还在原日子，例外不动
                     ("weekly:mon", "2026-11-02", "2026-11-09", "weekly:mon", "2026-11-16", "2026-11-16"),
                     ("monthly", "2026-10-31", "2026-11-01", "monthly", "2026-12-31", "2027-01-01"),
                     ("monthly:15", "2026-10-15", "2026-11-15", "monthly:15", "2026-12-15", "2026-12-15"),
                     ("yearly", "2024-12-31", "2025-01-01", "yearly", "2026-12-31", "2027-01-01"),
                     // 闰年：2 月到 3 月差的天数每年不同
                     ("yearly", "2024-02-10", "2024-03-10", "yearly", "2026-02-10", "2026-03-10")]
        for (rule, old, new, newRule, ex, want) in cases {
            let b = try Box()
            try b.write("start: \(old) 18:00\nrepeat: \(rule)\nexceptions:\n  - date: \(ex)\n    skip: true")
            let w = try b.store.updateSeries(b.item, set: [("start", "\(new) 18:00"), ("repeat", newRule)], calendar: cal)
            #expect(b.item.exceptions.map(\.date) == [d(want)] && w.orphaned == 0, "\(rule) \(old) → \(new)")
        }
    }

    @Test func conflictCopyIsKeptUnlessFullyMerged() throws {
        let head = "start: 2026-11-02 18:00\nrepeat: weekly:mon,wed\nexceptions:\n"
        let mine = head + "  - date: 2026-11-09\n    note: 正本"
        // 认不出的条目；同一次两边都改；多一句注释
        for extra in ["  - {date: 2026-11-16, skip: true}", "  - date: 2026-11-09\n    start: 2026-11-10 20:00\n    note: 副本", "  # 只在副本里的话\n  - date: 2026-11-09\n    note: 正本"] {
            let b = try Box()
            try b.write(mine)
            try b.write(head + extra + "\n  - date: 2026-11-11\n    skip: true", to: b.copy)
            #expect(b.store.loadItems(calendar: cal).count == 1)
            let w = try b.store.setException(RecurrenceException(date: d("2026-11-04"), skip: true), forSeriesDate: d("2026-11-04"), of: b.item, calendar: cal)
            #expect(w.absorbed.isEmpty, "\(extra)")
            #expect(b.item.exceptions.first { $0.date == d("2026-11-09") }?.note == "正本")
            #expect(b.item.exceptions.contains { $0.date == d("2026-11-11") && $0.skip })
            // 副本还在时恢复它带来的那次：不会又冒出来
            try b.store.setException(nil, forSeriesDate: d("2026-11-11"), of: b.item, calendar: cal)
            #expect(b.starts("2026-11-11", "2026-11-12") == ["2026-11-11 18:00"])
        }
        // 每条都一样或都并进来了：可以收走
        let b = try Box()
        try b.write(mine)
        try b.write(mine + "\n  - date: 2026-11-11\n    skip: true", to: b.copy)
        let w = try b.store.setException(nil, forSeriesDate: d("2026-11-04"), of: b.item, calendar: cal)
        #expect(w.absorbed.count == 1 && b.item.exceptions.count == 2)
    }

    @Test func restoringKeepsComments() throws {
        let b = try Box()
        try b.write("start: 2026-11-02 18:00\nrepeat: weekly:mon,wed\nexceptions:\n  - date: 2026-11-04\n    skip: true\n  # 下面这次约了人\n  - date: 2026-11-11   # 老地方\n    note: 甲\n")
        try b.store.setException(nil, forSeriesDate: d("2026-11-04"), of: b.item, calendar: cal)
        #expect(b.raw.contains("exceptions:\n  # 下面这次约了人\n  - date: 2026-11-11   # 老地方\n    note: 甲\n"))
        // 新加的一条插在注释前面，注释还贴着它说的那条；改那条时注释也在
        try b.store.setException(RecurrenceException(date: d("2026-11-09"), skip: true), forSeriesDate: d("2026-11-09"), of: b.item, calendar: cal)
        try b.store.setException(RecurrenceException(date: d("2026-11-11"), start: d("2026-11-11 20:00"), note: "乙"), forSeriesDate: d("2026-11-11"), of: b.item, calendar: cal)
        #expect(b.raw.contains("exceptions:\n  - date: 2026-11-09\n    skip: true\n  # 下面这次约了人\n  - date: 2026-11-11   # 老地方\n    note: 乙\n    start: 2026-11-11 20:00\n"))
    }

    @Test func untouchedFormChangesNothing() throws {
        for front in ["start: 2026-10-31\nend: 2026-11-02\nall_day: true", "start: 2026-10-20 18:00\nrepeat: monthly:15",
                      "start: 2026-11-02 18:00\nrepeat: weekly\ndone: true\nremind_days: 5", "kind: window\nstart: 2026-11-02\nend: 2026-11-05",
                      "start: 2026-11-02 18:00\nrepeat: every 2 weeks", "start: 2026-11-02 18:00\nall_day: true", "kind: deadline\nstart: 2026-11-02"] {
            let b = try Box()
            try b.write(front)
            let before = b.raw
            var form = ItemDraft(item: b.item, calendar: cal)
            try b.store.updateItem(at: b.url, set: form.changes(from: b.item, calendar: cal))
            #expect(b.raw == before, "\(front)")
            form.title = "新标题"
            try b.store.updateItem(at: b.url, set: form.changes(from: b.item, calendar: cal))
            #expect(b.raw == before.replacingOccurrences(of: "title: 样本", with: "title: 新标题"), "\(front)")
        }
    }

    @Test func formWritesOnlyWhatChanged() throws {
        func changed(_ front: String, _ edit: (inout ItemDraft) -> Void) throws -> [String] {
            let b = try Box()
            try b.write(front)
            var form = ItemDraft(item: b.item, calendar: cal)
            edit(&form)
            return form.changes(from: b.item, calendar: cal).map { "\($0.0)=\($0.1 ?? "删")" }
        }
        let trip = "start: 2026-10-31\nend: 2026-11-02\nall_day: true"
        #expect(try changed(trip) { $0.start = d("2026-11-01") } == ["start=2026-11-01", "end=2026-11-03"])
        #expect(try changed(trip) { $0.kind = .deadline } == ["kind=deadline", "end=删", "all_day=删"])
        // 15 号配 20 日开始：改开始不改几号；本来一致的跟着改
        #expect(try changed("start: 2026-10-20 18:00\nrepeat: monthly:15") { $0.start = d("2026-10-21 18:00"); $0.end = d("2026-10-21 19:00") } == ["start=2026-10-21 18:00"])
        #expect(try changed("start: 2026-10-15 18:00\nrepeat: monthly:15") { $0.start = d("2026-10-21 18:00"); $0.end = d("2026-10-21 19:00") } == ["start=2026-10-21 18:00", "repeat=monthly:21"])
        #expect(try changed("start: 2026-10-20 18:00\nend: 2026-10-20 19:00\nrepeat: daily\nrepeat_until: 2026-12-01") { $0.end = d("2026-10-20 20:00"); $0.hasUntil = false }
            == ["end=2026-10-20 20:00", "repeat_until=删"])
        #expect(try changed("start: 2026-10-20 18:00\nend: 2026-10-20 19:00") { $0.hasTime = false } == ["start=2026-10-20", "end=删", "all_day=true"])
    }

    @Test func undoPutsEverythingBackUnlessChangedSince() throws {
        let b = try Box()
        let trash = b.store.root.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let toTrash = { (u: URL) throws -> URL? in
            let to = trash.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: u, to: to)
            return to
        }
        let head = "start: 2026-11-02 18:00\nrepeat: weekly:mon"
        try b.write(head)
        try b.write(head + "\nexceptions:\n  - date: 2026-11-09\n    skip: true", to: b.copy)
        let before = b.raw
        func skip() throws -> SeriesWrite {
            try b.store.setException(RecurrenceException(date: d("2026-11-16"), skip: true), forSeriesDate: d("2026-11-16"), of: b.item, calendar: cal)
        }
        var w = try skip()
        var undo = try #require(VaultUndo(url: b.url, before: before))
        undo.add(VaultUndo.collect(w, trash: toTrash))
        #expect(!FileManager.default.fileExists(atPath: b.copy.path) && b.item.exceptions.count == 2)
        #expect(try undo.run())
        #expect(b.raw == before && FileManager.default.fileExists(atPath: b.copy.path) && b.item.exceptions.count == 1)
        // 写完以后别处又改过：不撤销、不覆盖
        w = try skip()
        undo = try #require(VaultUndo(url: b.url, before: before))
        try b.write(head + "\nlocation: 新地方")
        #expect(try !undo.run() && b.raw.contains("新地方"))
        // 副本在写完之后又变了：不收走
        try b.write(head, to: b.copy)
        #expect(VaultUndo.collect(w, trash: toTrash).isEmpty && FileManager.default.fileExists(atPath: b.copy.path))
    }

    /// 开始换了日子、又推迟或提前了不止一个周期：例外只挪周期内的差
    @Test(arguments: [
        // 规则, 旧开始, 新开始, 新规则, 例外, 应该到
        ("weekly", "2026-11-02", "2026-11-10", "weekly", "2026-11-16", "2026-11-17"),
        ("weekly", "2026-09-07", "2026-12-01", "weekly", "2026-12-14", "2026-12-15"),
        ("weekly:mon", "2026-09-07", "2026-12-01", "weekly:tue", "2026-12-14", "2026-12-15"),
        ("weekly", "2026-11-01", "2026-11-02", "weekly", "2026-11-08", "2026-11-09"),
        ("weekly", "2026-11-01", "2026-11-16", "weekly", "2026-11-22", "2026-11-23"),
        ("weekly", "2026-11-02", "2026-11-01", "weekly", "2026-11-16", "2026-11-15"),
        ("weekly", "2026-11-10", "2026-10-26", "weekly", "2026-11-17", "2026-11-16"),
        ("monthly:15", "2026-10-15", "2026-11-20", "monthly:20", "2026-12-15", "2026-12-20"),
        ("monthly", "2026-10-15", "2027-01-20", "monthly", "2027-02-15", "2027-02-20"),
        ("monthly:20", "2026-11-20", "2026-08-15", "monthly:15", "2026-12-20", "2026-12-15"),
        ("monthly", "2026-10-31", "2026-12-01", "monthly", "2026-12-31", "2027-01-01"),
        ("monthly", "2026-11-01", "2026-10-31", "monthly", "2026-12-01", "2026-11-30"),
        ("monthly:31", "2026-10-31", "2026-10-29", "monthly:29", "2026-11-30", "2026-11-29"),
        ("yearly", "2024-02-10", "2026-03-10", "yearly", "2027-02-10", "2027-03-10"),
        ("yearly", "2024-12-31", "2026-01-01", "yearly", "2026-12-31", "2027-01-01"),
        ("yearly", "2025-03-10", "2023-02-10", "yearly", "2027-03-10", "2027-02-10"),
        ("yearly", "2025-01-01", "2024-12-31", "yearly", "2027-01-01", "2026-12-31"),
    ])
    func shiftsWithinOnePeriod(_ c: (String, String, String, String, String, String)) throws {
        let b = try Box()
        try b.write("start: \(c.1) 18:00\nrepeat: \(c.0)\nexceptions:\n  - date: \(c.4)\n    skip: true")
        let w = try b.store.updateSeries(b.item, set: [("start", "\(c.2) 18:00"), ("repeat", c.3)], calendar: cal)
        #expect(b.item.exceptions.map { text($0.date) } == ["\(c.5) 00:00"] && w.orphaned == 0)
    }

    @Test func draggingMonthlyAcrossMonthsCarriesExceptions() throws {
        let b = try Box()
        try b.write("start: 2026-10-15 18:00\nrepeat: monthly:15\nexceptions:\n  - date: 2026-12-15\n    skip: true\n  - date: 2027-02-15\n    note: 甲")
        let w = try b.store.moveSeries(b.item, from: d("2026-11-15 18:00"), to: d("2026-12-03 18:00"), calendar: cal)
        #expect(b.item.exceptions.map(\.date) == [d("2027-01-03"), d("2027-03-03")] && w.orphaned == 0)
    }

    @Test func overnightEventToAllDayStaysOneDay() throws {
        func end(_ start: String, _ e: String) throws -> String?? {
            let b = try Box()
            try b.write("start: \(start)\nend: \(e)")
            var form = ItemDraft(item: b.item, calendar: cal)
            form.hasTime = false
            return form.changes(from: b.item, calendar: cal).first { $0.0 == "end" }.map(\.1)
        }
        #expect(try end("2026-11-02 22:00", "2026-11-03 02:00") == .some(nil))
        #expect(try end("2026-11-02 10:00", "2026-11-04 18:00") == .some("2026-11-04"))
    }
}
