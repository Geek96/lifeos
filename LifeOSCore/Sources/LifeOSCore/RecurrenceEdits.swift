import Foundation

// 重复事项的写入：只改这一次（`exceptions`）、改整个系列、合并 Syncthing 冲突副本。
// 格式和取舍见 `docs/重复事项-单独一次.md`。

/// 写完以后的结果
public struct SeriesWrite: Sendable {
    /// 内容已经并进正本的冲突副本：调用方把它们移到废纸篓（这里不删任何文件）
    public var absorbed: [URL] = []
    /// 因为系列改了、从这次起对不上任何一次的例外有几条（还留在文件里，只是不起作用）
    public var orphaned = 0
}

/// 一条例外现在的情况（检查器“单独改过的”列表）
public struct SeriesAdjustment: Identifiable, Hashable, Sendable {
    public var id: Date { exception.date }
    public var exception: RecurrenceException
    /// 改后的那一次；取消了或对不上时是 nil
    public var occurrence: Occurrence?
    /// 系列里现在还有没有原本的这一次
    public var matches: Bool
}

extension Recurrence {
    /// 原本在某天的那一次现在的样子（套用例外）；取消了或系列里没有这天时是 nil
    public static func occurrence(of item: LifeItem, onSeriesDay day: Date, calendar: Calendar = .current) -> Occurrence? {
        guard let s = seriesStart(of: item, on: day, calendar: calendar) else { return nil }
        guard let e = item.exceptions.last(where: { calendar.isDate($0.date, inSameDayAs: day) }) else {
            return occurrence(of: item, at: s, calendar: calendar)
        }
        return e.skip ? nil : occurrence(of: item, at: s, applying: e, calendar: calendar)
    }

    /// 事项里所有单独改过的次数，按原本的日期排
    public static func adjustments(of item: LifeItem, calendar: Calendar = .current) -> [SeriesAdjustment] {
        guard item.repeatRule != nil else { return [] }
        var byDay: [Date: RecurrenceException] = [:]
        for e in item.exceptions { byDay[calendar.startOfDay(for: e.date)] = e }
        return byDay.values.filter { !$0.isEmpty }.sorted { $0.date < $1.date }.map { e in
            let s = seriesStart(of: item, on: e.date, calendar: calendar)
            return SeriesAdjustment(exception: e, occurrence: e.skip ? nil : s.map { occurrence(of: item, at: $0, applying: e, calendar: calendar) },
                                    matches: s != nil)
        }
    }
}

extension VaultStore {
    static let exceptionsKey = "exceptions"

    // MARK: - 只改这一次

    /// 写入（或替换）`exceptions` 里这一天的那条；传 nil 或空改动 = 删掉这条（恢复原样）。
    /// 重复规则、其他字段、其他几次的条目逐字节不动；这一条里 App 不认识的字段留着；同一天原有的多条并成一条。
    @discardableResult
    public func setException(_ exception: RecurrenceException?, forSeriesDate date: Date, of item: LifeItem,
                             calendar: Calendar = .current) throws -> SeriesWrite {
        let day = calendar.startOfDay(for: date)
        let withTime = item.startHasTime && item.kind != .window
        var (text, absorbed) = try mergedText(of: item, calendar: calendar)
        text = try Frontmatter.editList(text, key: Self.exceptionsKey) { entries in
            let isThis = { (e: Frontmatter.ListEntry) in Self.day(of: e, calendar) == day }
            var unknown: [(String, String)] = []
            for e in entries where isThis(e) {
                unknown += e.fields.filter { !Self.knownKeys.contains($0.key) }.sorted { $0.key < $1.key }
            }
            entries.removeAll(where: isThis)
            guard var e = exception, !e.isEmpty else { return }
            e.date = day
            Self.insert(.init(e.fields(withTime: withTime, calendar: calendar) + unknown), into: &entries, calendar)
        }
        try text.write(to: item.fileURL, atomically: true, encoding: .utf8)
        return SeriesWrite(absorbed: absorbed)
    }

    private static let knownKeys: Set<String> = ["date", "skip", "start", "end", "title", "location", "note"]

    private static func day(of e: Frontmatter.ListEntry, _ calendar: Calendar) -> Date? {
        e.fields["date"].flatMap { DateText.parse($0, calendar: calendar) }.map(calendar.startOfDay)
    }

    /// 按日期插进去，不动别的条目的顺序
    private static func insert(_ new: Frontmatter.ListEntry, into entries: inout [Frontmatter.ListEntry], _ calendar: Calendar) {
        let d = day(of: new, calendar) ?? .distantFuture
        let i = entries.firstIndex { (day(of: $0, calendar) ?? .distantPast) > d } ?? entries.endIndex
        entries.insert(new, at: i)
    }

    // MARK: - 改整个系列

    /// 改重复事项的系列字段。例外的 `date` 跟着系列挪（每周一改到每周二，“11-02 那次取消”变成“11-03 那次取消”）；
    /// 例外自己写的 `start` / `end` 是用户定下的时刻，不动。挪了也对不上的留在文件里，数量在 `orphaned`。
    /// `shiftDays` 不传时按新旧规则推（只有每周一天、每月、每年推得出来）。
    @discardableResult
    public func updateSeries(_ item: LifeItem, set changes: [(String, String?)], shiftDays: Int? = nil,
                             calendar: Calendar = .current) throws -> SeriesWrite {
        var (text, absorbed) = try mergedText(of: item, calendar: calendar)
        let before = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) ?? item
        text = Frontmatter.update(text, set: changes)
        var orphaned = 0
        if !before.exceptions.isEmpty, let after = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) {
            let n = shiftDays ?? Self.inferredShift(from: before, to: after, calendar: calendar)
            func hits(_ i: LifeItem, _ d: Date) -> Bool { Recurrence.seriesStart(of: i, on: d, calendar: calendar) != nil }
            if n != 0, after.repeatRule != nil {
                text = try Frontmatter.editList(text, key: Self.exceptionsKey) { entries in
                    for i in entries.indices {
                        guard let d = Self.day(of: entries[i], calendar), hits(before, d),
                              let moved = calendar.date(byAdding: .day, value: n, to: d), hits(after, moved) else { continue }
                        entries[i].replaceValue(of: "date", with: DateText.format(moved, withTime: false, calendar: calendar))
                    }
                }
            }
            func inert(_ i: LifeItem) -> Int { i.exceptions.filter { !$0.isEmpty && !hits(i, $0.date) }.count }
            let final = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) ?? after
            orphaned = max(0, inert(final) - inert(before))
        }
        try text.write(to: item.fileURL, atomically: true, encoding: .utf8)
        return SeriesWrite(absorbed: absorbed, orphaned: orphaned)
    }

    /// 把整个系列挪一下：`occurrenceStart` 是被拖的那一次原本的开始，`newStart` 是拖到哪。
    /// 每天重复的只改钟点；每周的星期几、每月几号、每年哪天跟着挪，`repeat_until` 也挪同样的天数（次数不变）。
    @discardableResult
    public func moveSeries(_ item: LifeItem, from occurrenceStart: Date, to newStart: Date,
                           calendar: Calendar = .current) throws -> SeriesWrite {
        guard let rule = item.repeatRule else { try move(item, to: newStart, calendar: calendar); return SeriesWrite() }
        let day0 = calendar.startOfDay(for: occurrenceStart), day1 = calendar.startOfDay(for: newStart)
        var n = calendar.dateComponents([.day], from: day0, to: day1).day ?? 0
        let was = calendar.dateComponents([.year, .month], from: day0)
        let new = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: newStart)
        var first = calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: item.start)) ?? item.start
        var newRule = rule
        switch rule {
        case .daily:
            n = 0
            first = calendar.startOfDay(for: item.start)
        case .weekly(let days):
            newRule = .weekly(Set(days.map { (($0 - 1 + n) % 7 + 7) % 7 + 1 }))
        case .monthly(let d):
            if d > 0 { newRule = .monthly(new.day ?? d) }
            // 同一个月里挪：系列开头那个月也落在同一个日子（月底不够就取最后一天）
            if was.year == new.year, was.month == new.month, let day = new.day,
               let month = calendar.dateInterval(of: .month, for: item.start),
               let len = calendar.range(of: .day, in: .month, for: item.start)?.count {
                first = calendar.date(byAdding: .day, value: min(day, len) - 1, to: month.start) ?? first
            }
        case .yearly:
            let y = calendar.component(.year, from: item.start) + (new.year ?? 0) - (was.year ?? 0)
            first = calendar.date(from: DateComponents(year: y, month: new.month, day: new.day)) ?? first
        }
        let start = item.startHasTime
            ? calendar.date(bySettingHour: new.hour ?? 0, minute: new.minute ?? 0, second: 0, of: first) ?? first : first
        let timed = item.kind == .event && item.startHasTime
        var changes: [(String, String?)] = [("start", DateText.format(start, withTime: item.startHasTime, calendar: calendar))]
        if let end = item.end {
            let e = timed && !item.allDay ? end.addingTimeInterval(start.timeIntervalSince(item.start))
                : Recurrence.shiftedByDays(end, from: item.start, to: start, calendar)
            changes.append(("end", DateText.format(e, withTime: timed, calendar: calendar)))
        }
        if newRule != rule { changes.append(("repeat", newRule.text)) }
        if n != 0, let until = item.repeatUntil, let u = calendar.date(byAdding: .day, value: n, to: until) {
            changes.append(("repeat_until", DateText.format(u, withTime: false, calendar: calendar)))
        }
        return try updateSeries(item, set: changes, shiftDays: n, calendar: calendar)
    }

    /// 编辑表单改了规则时，每一次挪了几天（同一周 / 同一月 / 同一年里比）；推不出来就是 0
    static func inferredShift(from old: LifeItem, to new: LifeItem, calendar: Calendar) -> Int {
        func one(_ i: LifeItem, _ days: Set<Int>) -> Int? {
            days.count > 1 ? nil : days.first ?? calendar.component(.weekday, from: i.start)
        }
        switch (old.repeatRule, new.repeatRule) {
        case (.weekly(let a)?, .weekly(let b)?):
            guard let x = one(old, a), let y = one(new, b) else { return 0 }
            return (y + 5) % 7 - (x + 5) % 7
        case (.monthly(let a)?, .monthly(let b)?):
            let day = { (i: LifeItem, d: Int) in d > 0 ? d : calendar.component(.day, from: i.start) }
            return day(new, b) - day(old, a)
        case (.yearly?, .yearly?):
            let year = calendar.component(.year, from: old.start)
            let c = calendar.dateComponents([.month, .day], from: new.start)
            guard let d = calendar.date(from: DateComponents(year: year, month: c.month, day: c.day)) else { return 0 }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: old.start), to: d).day ?? 0
        default: return 0
        }
    }

    // MARK: - Syncthing 冲突副本

    /// `训练.sync-conflict-20261229-101112-ABCDEFG.md` → `训练.md`；不是冲突副本返回 nil
    static func conflictOriginal(_ url: URL) -> URL? {
        let name = url.lastPathComponent
        guard let r = name.range(of: #"\.sync-conflict-\d{8}-\d{6}-[A-Z0-9]{7}"#, options: .regularExpression) else { return nil }
        return url.deletingLastPathComponent().appendingPathComponent(name.replacingCharacters(in: r, with: ""))
    }

    /// 两台设备同时改了不同的次数时：副本和正本除了 `exceptions` 都一样，就把副本多出来的条目并进正本的文字里。
    /// 同一次两边都改了，以正本为准（Syncthing 把后改的留作正本）。返回并好的正本文字、被并掉的副本。
    static func mergeConflicts(_ texts: [URL: String], calendar: Calendar) -> (merged: [URL: String], absorbed: Set<URL>) {
        var merged: [URL: String] = [:], absorbed = Set<URL>()
        // 副本名里带时间，新的先并
        for copy in texts.keys.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard let main = conflictOriginal(copy), let mainText = merged[main] ?? texts[main], let copyText = texts[copy],
                  let rule = Frontmatter.parse(mainText).fields["repeat"], RepeatRule.parse(rule) != nil,
                  let a = try? Frontmatter.editList(mainText, key: exceptionsKey, { $0 = [] }),
                  let b = try? Frontmatter.editList(copyText, key: exceptionsKey, { $0 = [] }), a == b else { continue }
            let extra = Frontmatter.entries(copyText, key: exceptionsKey)
            let result = try? Frontmatter.editList(mainText, key: exceptionsKey) { entries in
                let have = Set(entries.compactMap { day(of: $0, calendar) })
                for e in extra {
                    guard let d = day(of: e, calendar), !have.contains(d) else { continue }
                    insert(e, into: &entries, calendar)
                }
            }
            guard let result else { continue }
            merged[main] = result
            absorbed.insert(copy)
        }
        return (merged, absorbed)
    }

    /// 从磁盘读正本，并进能并的冲突副本
    private func mergedText(of item: LifeItem, calendar: Calendar) throws -> (String, [URL]) {
        let url = item.fileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        var texts = [url: text]
        for copy in conflictCopies(of: url) { texts[copy] = try? String(contentsOf: copy, encoding: .utf8) }
        let (merged, absorbed) = Self.mergeConflicts(texts, calendar: calendar)
        return (merged[url] ?? text, absorbed.sorted { $0.path < $1.path })
    }

    private func conflictCopies(of url: URL) -> [URL] {
        let dir = url.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.map { dir.appendingPathComponent($0) }
            .filter { Self.conflictOriginal($0)?.lastPathComponent == url.lastPathComponent }
            .map { copy in dir.appendingPathComponent(copy.lastPathComponent) }
    }

    /// 已经并进正本显示的冲突副本（删整个系列时要一起收走，不然副本会冒出来）
    public func absorbedCopies(of item: LifeItem, calendar: Calendar = .current) -> [URL] {
        (try? mergedText(of: item, calendar: calendar).1) ?? []
    }
}
