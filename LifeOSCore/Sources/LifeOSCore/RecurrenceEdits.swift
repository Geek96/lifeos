import Foundation

// 重复事项的写入：只改这一次（`exceptions`）、改整个系列、合并 Syncthing 冲突副本。
// 格式和取舍见 `docs/重复事项-单独一次.md`。

/// 写完以后的结果
public struct SeriesWrite: Sendable {
    /// 内容已经全部并进正本的冲突副本 → 当时读到的内容。`VaultUndo.collect` 把它们移走（写入本身不删任何文件）
    var absorbedTexts: [URL: String] = [:]
    public var absorbed: [URL] { absorbedTexts.keys.sorted { $0.path < $1.path } }
    /// 有内容没并进正本、留着没动的冲突副本
    public var kept: [URL] = []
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
        var m = try merged(item, calendar: calendar)
        m.text = try Frontmatter.editList(m.text, key: Self.exceptionsKey) { list in
            var e = exception ?? RecurrenceException(date: day)
            e.date = day
            // 恢复原样 = 删掉这条。留着没并完的副本里还有这一次时，写一条只有 date 的占位，不然副本又把它带回来
            let keep = !e.isEmpty || m.keptDays.contains(day)
            let pairs = e.fields(withTime: withTime, calendar: calendar)
            let same = list.items.indices.filter { Self.day(of: list.items[$0], calendar) == day }
            // 同一天写了多条时生效的是最后一条
            for i in same.dropLast().reversed() { list.remove(at: i) }
            guard let i = same.last.map({ $0 - (same.count - 1) }) else {
                if keep { Self.insert(.init(pairs), into: &list, calendar) }
                return
            }
            if !keep {
                list.remove(at: i)
            } else if list.items[i].startsWithDate {
                list.items[i].update(pairs, known: Self.knownKeys)
            } else {
                let old = list.items[i]
                let unknown = old.fields.filter { !Self.knownKeys.contains($0.key) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
                list.items[i] = .init(pairs + unknown)
                list.items[i].leading = old.leading
            }
        }
        try m.text.write(to: item.fileURL, atomically: true, encoding: .utf8)
        return m.result()
    }

    private static let knownKeys: Set<String> = ["date", "skip", "start", "end", "title", "location", "note"]

    private static func day(of e: Frontmatter.ListEntry, _ calendar: Calendar) -> Date? {
        e.fields["date"].flatMap { DateText.parse($0, calendar: calendar) }.map(calendar.startOfDay)
    }

    /// 按日期插进去，不动别的条目的顺序
    private static func insert(_ new: Frontmatter.ListEntry, into list: inout Frontmatter.EntryList, _ calendar: Calendar) {
        let d = day(of: new, calendar) ?? .distantFuture
        let i = list.items.firstIndex { (day(of: $0, calendar) ?? .distantPast) > d } ?? list.items.endIndex
        list.items.insert(new, at: i)
    }

    // MARK: - 改整个系列

    /// 改重复事项的系列字段。例外的 `date` 跟着系列挪（每周一改到每周二，“11-02 那次取消”变成“11-03 那次取消”）；
    /// 例外自己写的 `start` / `end` 是用户定下的时刻，不动。挪了也对不上的留在文件里，数量在 `orphaned`。
    /// 怎么挪按新旧的开始和规则推（只有每周一天、每月、每年推得出来）。
    @discardableResult
    public func updateSeries(_ item: LifeItem, set changes: [(String, String?)],
                             calendar: Calendar = .current) throws -> SeriesWrite {
        try updateSeries(item, set: changes, calendar: calendar) { Self.inferredShift(from: $0, to: $1, calendar: calendar) }
    }

    /// 原来某一次的日子 → 现在的日子
    typealias DayMap = (Date) -> Date?

    /// `shift`：给出改前、改后的事项，返回例外的日子怎么挪；nil = 不挪
    private func updateSeries(_ item: LifeItem, set changes: [(String, String?)], calendar: Calendar,
                              shift: (LifeItem, LifeItem) -> DayMap?) throws -> SeriesWrite {
        var m = try merged(item, calendar: calendar)
        var text = m.text
        let before = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) ?? item
        text = Frontmatter.update(text, set: changes)
        var orphaned = 0
        if !before.exceptions.isEmpty, let after = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) {
            let map = shift(before, after)
            func hits(_ i: LifeItem, _ d: Date) -> Bool { Recurrence.seriesStart(of: i, on: d, calendar: calendar) != nil }
            if let map, after.repeatRule != nil {
                text = try Frontmatter.editList(text, key: Self.exceptionsKey) { list in
                    for i in list.items.indices {
                        guard let d = Self.day(of: list.items[i], calendar), hits(before, d),
                              let moved = map(d), hits(after, moved) else { continue }
                        list.items[i].replaceValue(of: "date", with: DateText.format(moved, withTime: false, calendar: calendar))
                    }
                }
            }
            func inert(_ i: LifeItem) -> Int { i.exceptions.filter { !$0.isEmpty && !hits(i, $0.date) }.count }
            let final = LifeItem.parse(text: text, fileURL: item.fileURL, calendar: calendar) ?? after
            orphaned = max(0, inert(final) - inert(before))
        }
        m.text = text
        try text.write(to: item.fileURL, atomically: true, encoding: .utf8)
        return m.result(orphaned: orphaned)
    }

    /// 把整个系列挪一下：`occurrenceStart` 是被拖的那一次原本的开始，`newStart` 是拖到哪。
    /// 每天重复的只改钟点；每周的星期几、每月几号、每年哪天跟着挪，`repeat_until` 也挪同样的天数（次数不变）。
    @discardableResult
    public func moveSeries(_ item: LifeItem, from occurrenceStart: Date, to newStart: Date,
                           calendar: Calendar = .current) throws -> SeriesWrite {
        guard let rule = item.repeatRule else { try move(item, to: newStart, calendar: calendar); return SeriesWrite() }
        let day0 = calendar.startOfDay(for: occurrenceStart), day1 = calendar.startOfDay(for: newStart)
        let new = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: newStart)
        // 每天重复的只改钟点；只拖了钟点的不动日子
        let n = rule == .daily ? 0 : calendar.dateComponents([.day], from: day0, to: day1).day ?? 0
        var newRule = rule
        var map = Self.byDays(n, calendar)
        if n != 0 {
            switch rule {
            case .daily: break
            case .weekly(let days): newRule = .weekly(Set(days.map { (($0 - 1 + n) % 7 + 7) % 7 + 1 }))
            case .monthly(let d):
                let target = new.day ?? 1
                map = Self.byMonths(Self.monthIndex(day1, calendar) - Self.monthIndex(day0, calendar), day: target, calendar)
                let firstDay = map(item.start).map { calendar.component(.day, from: $0) }
                newRule = d > 0 || firstDay != target ? .monthly(target) : rule
            case .yearly:
                map = Self.byYears((new.year ?? 0) - calendar.component(.year, from: day0), month: new.month, day: new.day, calendar)
            }
        }
        // `start` 可以早于第一次（start 20 日、monthly:15）：从真正的第一次挪，不然中间会多出一次
        var open = item
        open.repeatUntil = nil
        let day = { (a: Date, b: Date) in Recurrence.starts(of: open, in: DateInterval(start: a, end: max(a, b)), calendar: calendar) }
        let firstReal = calendar.date(byAdding: .day, value: 62, to: item.start).flatMap { day(item.start, $0).first } ?? item.start
        let first = n == 0 ? calendar.startOfDay(for: item.start) : map(firstReal) ?? calendar.startOfDay(for: item.start)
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
        if n != 0, let until = item.repeatUntil {
            // 最后一次还是最后一次：截止日放在挪完的最后一次那天（大小月、闰年直接加天数会多一次或少一次）
            let end = Recurrence.endOfDay(until, calendar)
            let last = calendar.date(byAdding: .day, value: -400, to: until)
                .flatMap { day(max($0, item.start), end).last { $0 <= end } }.flatMap(map)
            if let u = last ?? calendar.date(byAdding: .day, value: n, to: until) {
                changes.append(("repeat_until", DateText.format(u, withTime: false, calendar: calendar)))
            }
        }
        return try updateSeries(item, set: changes, calendar: calendar) { _, _ in n == 0 ? nil : map }
    }

    private static func byDays(_ n: Int, _ calendar: Calendar) -> DayMap {
        { calendar.date(byAdding: .day, value: n, to: calendar.startOfDay(for: $0)) }
    }

    /// 往后 `months` 个月的 `day` 号（月底不够取最后一天）
    private static func byMonths(_ months: Int, day: Int, _ calendar: Calendar) -> DayMap {
        { x in
            guard let first = calendar.dateInterval(of: .month, for: x)?.start,
                  let m = calendar.date(byAdding: .month, value: months, to: first),
                  let len = calendar.range(of: .day, in: .month, for: m)?.count else { return nil }
            return calendar.date(byAdding: .day, value: min(day, len) - 1, to: m)
        }
    }

    private static func byYears(_ years: Int, month: Int?, day: Int?, _ calendar: Calendar) -> DayMap {
        { calendar.date(from: DateComponents(year: calendar.component(.year, from: $0) + years, month: month, day: day)) }
    }

    private static func monthIndex(_ d: Date, _ calendar: Calendar) -> Int {
        calendar.component(.year, from: d) * 12 + calendar.component(.month, from: d)
    }

    /// 编辑表单改了开始或规则时，每一次怎么挪；nil = 不挪或推不出来。
    /// 落在星期几 / 几号没变 = 只是系列从别的日子开始，后面的次数还在原处，例外不动。
    /// 变了：看开始挪了多少，**去掉整周期**（推迟 8 天的每周事项，每一次只挪 1 天）；开始对不上规则时在同一周 / 同一月里比。
    static func inferredShift(from old: LifeItem, to new: LifeItem, calendar: Calendar) -> DayMap? {
        let a = calendar.startOfDay(for: old.start), b = calendar.startOfDay(for: new.start)
        let whole = calendar.dateComponents([.year, .month], from: a, to: b)
        func component(_ c: Calendar.Component, _ d: Date) -> Int { calendar.component(c, from: d) }
        switch (old.repeatRule, new.repeatRule) {
        case (.weekly(let p)?, .weekly(let q)?):
            guard p.count <= 1, q.count <= 1 else { return nil }
            let x = p.first ?? component(.weekday, a), y = q.first ?? component(.weekday, b)
            let diff = (y + 5) % 7 - (x + 5) % 7
            guard diff != 0 else { return nil }
            let moved = (calendar.dateComponents([.day], from: a, to: b).day ?? 0) % 7
            return byDays((moved - diff) % 7 == 0 ? moved : diff, calendar)
        case (.monthly(let p)?, .monthly(let q)?):
            let x = p > 0 ? p : component(.day, a), y = q > 0 ? q : component(.day, b)
            guard x != y else { return nil }
            let onRule = x == component(.day, a) && y == component(.day, b)
            let months = monthIndex(b, calendar) - monthIndex(a, calendar) - (whole.year ?? 0) * 12 - (whole.month ?? 0)
            return byMonths(onRule ? months : 0, day: y, calendar)
        case (.yearly?, .yearly?):
            let month = component(.month, b), day = component(.day, b)
            guard component(.month, a) != month || component(.day, a) != day else { return nil }
            return byYears(component(.year, b) - component(.year, a) - (whole.year ?? 0), month: month, day: day, calendar)
        default: return nil
        }
    }

    // MARK: - Syncthing 冲突副本

    /// `训练.sync-conflict-20261229-101112-ABCDEFG.md` → `训练.md`；不是冲突副本返回 nil
    static func conflictOriginal(_ url: URL) -> URL? {
        let name = url.lastPathComponent
        guard let r = name.range(of: #"\.sync-conflict-\d{8}-\d{6}-[A-Z0-9]{7}"#, options: .regularExpression) else { return nil }
        return url.deletingLastPathComponent().appendingPathComponent(name.replacingCharacters(in: r, with: ""))
    }

    struct Merge {
        /// 并好的正本文字
        var text: String
        /// 每一条都并进来了、或和正本一模一样的副本 → 副本内容
        var absorbed: [URL: String] = [:]
        /// 还有内容没并进来的副本（同一次两边都改了、有认不出的条目、有正本没有的注释）
        var kept: [URL] = []
        /// 留着的副本里写到的日子
        var keptDays = Set<Date>()

        func result(orphaned: Int = 0) -> SeriesWrite {
            SeriesWrite(absorbedTexts: absorbed, kept: kept, orphaned: orphaned)
        }
    }

    /// 两台设备同时改了不同的次数时：副本和正本除了 `exceptions` 都一样，就把副本多出来的条目并进正本的文字里。
    /// 同一次两边都改了，以正本为准（Syncthing 把后改的留作正本），副本留着。差别不止 `exceptions` 的副本不管。返回按正本分的结果。
    static func mergeConflicts(_ texts: [URL: String], calendar: Calendar) -> [URL: Merge] {
        var result: [URL: Merge] = [:]
        // 副本名里带时间，新的先并
        for copy in texts.keys.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            guard let main = conflictOriginal(copy), let original = texts[main], let copyText = texts[copy],
                  let rule = Frontmatter.parse(original).fields["repeat"], RepeatRule.parse(rule) != nil,
                  Frontmatter.update(original, set: [(exceptionsKey, nil)]) == Frontmatter.update(copyText, set: [(exceptionsKey, nil)])
            else { continue }
            var m = result[main] ?? Merge(text: original)
            // 副本的列表整个认不出（写成一行）时也算没并完
            var complete = (try? Frontmatter.editList(copyText, key: exceptionsKey) { _ in }) != nil
            let extra = Frontmatter.entries(copyText, key: exceptionsKey)
            let text = try? Frontmatter.editList(m.text, key: exceptionsKey) { list in
                let mine = list.items
                for e in extra.items {
                    if mine.contains(where: { $0.content == e.content }) { continue }
                    guard let d = day(of: e, calendar), !mine.contains(where: { day(of: $0, calendar) == d }) else { complete = false; continue }
                    insert(e, into: &list, calendar)
                }
                if !Set(extra.comments).isSubset(of: list.comments) { complete = false }
            }
            if let text { m.text = text } else { complete = false }
            if complete {
                m.absorbed[copy] = copyText
            } else {
                m.kept.append(copy)
                m.keptDays.formUnion(extra.items.compactMap { day(of: $0, calendar) })
            }
            result[main] = m
        }
        return result
    }

    /// 从磁盘读正本，并进能并的冲突副本
    private func merged(_ item: LifeItem, calendar: Calendar) throws -> Merge {
        let url = item.fileURL
        let text = try String(contentsOf: url, encoding: .utf8)
        var texts = [url: text]
        let dir = url.deletingLastPathComponent()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
            let copy = dir.appendingPathComponent(name)
            guard Self.conflictOriginal(copy)?.lastPathComponent == url.lastPathComponent else { continue }
            texts[copy] = try? String(contentsOf: copy, encoding: .utf8)
        }
        return Self.mergeConflicts(texts, calendar: calendar)[url] ?? Merge(text: text)
    }

    /// 删整个系列之前问一下有哪些冲突副本：并完的要一起收走，不然会冒出来；没并完的留着
    public func conflicts(of item: LifeItem, calendar: Calendar = .current) -> SeriesWrite {
        (try? merged(item, calendar: calendar).result()) ?? SeriesWrite()
    }
}

/// 一次写入的撤销：把文件内容写回改动前，把收走的冲突副本放回去。
public struct VaultUndo: Sendable {
    let url: URL
    let before: String
    /// 写完时文件的样子；撤销前对不上，说明别的设备或 agent 又改过
    let after: String
    /// （现在在哪，原来在哪）
    var moved: [(URL, URL)] = []

    /// 写完以后调用。`before` 是写之前读到的内容；读不到（文件不在了）返回 nil = 不能撤销
    public init?(url: URL, before: String?) {
        guard let before, let after = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        (self.url, self.before, self.after) = (url, before, after)
    }

    /// 把已经并完的副本移走，返回（移到了哪，原来在哪）。`trash` 移走一个文件并返回它的新位置。
    /// 读完以后又变过的副本不移；移不动的留在原处（内容正本里已经有了）。
    public static func collect(_ w: SeriesWrite, trash: (URL) throws -> URL?) -> [(URL, URL)] {
        w.absorbed.compactMap { url in
            guard let now = try? String(contentsOf: url, encoding: .utf8), now == w.absorbedTexts[url],
                  let to = try? trash(url) else { return nil }
            return (to, url)
        }
    }

    public mutating func add(_ moved: [(URL, URL)]) { self.moved += moved }

    /// 放回收走的副本
    public static func putBack(_ moved: [(URL, URL)]) {
        for (from, to) in moved { try? FileManager.default.moveItem(at: from, to: to) }
    }

    /// 返回 false = 文件后来又改过，什么都没动（不拿旧内容盖掉新的）
    public func run() throws -> Bool {
        guard try String(contentsOf: url, encoding: .utf8) == after else { return false }
        try before.write(to: url, atomically: true, encoding: .utf8)
        Self.putBack(moved)
        return true
    }
}
