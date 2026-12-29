import Foundation

/// LifeOS vault 的读写。App 只写：事项文件的时间/状态字段、新建事项、收件箱追加/删除一行。
/// 正文（准备信息）由 agent 写，App 不改。
public struct VaultStore: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    public var itemsDir: URL { root.appendingPathComponent("事项") }
    public var notesDir: URL { root.appendingPathComponent("备忘") }
    public var inboxURL: URL { root.appendingPathComponent("收件箱.md") }
    public var journalURL: URL { root.appendingPathComponent(".lifeos/journal.md") }
    public var rulesURL: URL { root.appendingPathComponent(".lifeos/RULES.md") }

    /// 看起来像不像 LifeOS vault（有 事项/ 或 .lifeos/）
    public var looksValid: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: itemsDir.path) || fm.fileExists(atPath: root.appendingPathComponent(".lifeos").path)
    }

    // MARK: - 事项

    /// 读所有事项。重复事项的 Syncthing 冲突副本如果只差 `exceptions`，并进正本一起显示（见 `RecurrenceEdits.swift`）；
    /// 差别不止这些的副本照旧单独列出来，不藏。
    public func loadItems(calendar: Calendar = .current) -> [LifeItem] {
        var texts: [URL: String] = [:]
        let files = markdownFiles(in: itemsDir)
        for url in files { texts[url] = try? String(contentsOf: url, encoding: .utf8) }
        let merges = Self.mergeConflicts(texts, calendar: calendar)
        let hidden = Set(merges.values.flatMap { Array($0.absorbed.keys) + $0.kept })
        return files.compactMap { url in
            guard !hidden.contains(url), let text = merges[url]?.text ?? texts[url] else { return nil }
            var item = LifeItem.parse(text: text, fileURL: url, calendar: calendar)
            item?.unmergedCopies = merges[url]?.kept ?? []
            return item
        }
    }

    /// 新建事项文件，返回路径。重名时加序号，不覆盖已有文件。
    public func createItem(kind: LifeItem.Kind, title: String, start: Date, end: Date?, startHasTime: Bool,
                           location: String = "", repeatRule: RepeatRule? = nil, estimateHours: Double? = nil,
                           now: Date = Date(), calendar: Calendar = .current) throws -> URL {
        try FileManager.default.createDirectory(at: itemsDir, withIntermediateDirectories: true)
        let day = DateText.format(start, withTime: false, calendar: calendar)
        let safeTitle = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        var url = itemsDir.appendingPathComponent("\(day) \(safeTitle).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = itemsDir.appendingPathComponent("\(day) \(safeTitle) \(n).md")
            n += 1
        }
        var lines = ["---", "type: life-item", "kind: \(kind.rawValue)", "title: \(Frontmatter.quote(title))",
                     "start: \(DateText.format(start, withTime: startHasTime, calendar: calendar))"]
        if let end { lines.append("end: \(DateText.format(end, withTime: kind == .event && startHasTime, calendar: calendar))") }
        if kind == .event && !startHasTime { lines.append("all_day: true") }
        if !location.isEmpty { lines.append("location: \(Frontmatter.quote(location))") }
        if let repeatRule { lines.append("repeat: \(repeatRule.text)") }
        if let estimateHours { lines.append("estimate: \(Self.hoursText(estimateHours))") }
        lines += ["added_by: user", "created: \(DateText.format(now, withTime: false, calendar: calendar))", "---", ""]
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 改写事项的若干字段（nil = 删除该字段），正文不动。
    public func updateItem(at url: URL, set changes: [(String, String?)]) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        try Frontmatter.update(text, set: changes).write(to: url, atomically: true, encoding: .utf8)
    }

    /// 移到新时间：event 整体平移（保持时长），其他类型只改 start。
    public func move(_ item: LifeItem, to newStart: Date, calendar: Calendar = .current) throws {
        var changes: [(String, String?)] = [("start", DateText.format(newStart, withTime: item.startHasTime, calendar: calendar))]
        if let end = item.end {
            let newEnd = end.addingTimeInterval(newStart.timeIntervalSince(item.start))
            changes.append(("end", DateText.format(newEnd, withTime: item.kind == .event && item.startHasTime, calendar: calendar)))
        }
        try updateItem(at: item.fileURL, set: changes)
    }

    static func hoursText(_ h: Double) -> String {
        h == h.rounded() ? "\(Int(h))h" : String(format: "%.1fh", h)
    }

    // MARK: - 收件箱

    public func inboxLines() -> [String] {
        guard let text = try? String(contentsOf: inboxURL, encoding: .utf8) else { return [] }
        return Frontmatter.parse(text).body.components(separatedBy: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- ") else { return nil }
            let v = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
    }

    public func appendInbox(_ line: String) throws {
        let clean = line.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        var text = (try? String(contentsOf: inboxURL, encoding: .utf8)) ?? "---\ntype: life-inbox\n---\n# 收件箱\n\n"
        if !text.hasSuffix("\n") { text += "\n" }
        text += "- \(clean)\n"
        try text.write(to: inboxURL, atomically: true, encoding: .utf8)
    }

    /// 删除收件箱里第一条内容相同的行
    public func removeInbox(_ line: String) throws {
        let text = try String(contentsOf: inboxURL, encoding: .utf8)
        var lines = text.components(separatedBy: "\n")
        if let i = lines.firstIndex(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- ") && t.dropFirst(2).trimmingCharacters(in: .whitespaces) == line
        }) {
            lines.remove(at: i)
            try lines.joined(separator: "\n").write(to: inboxURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - 备忘

    public struct Note: Identifiable, Hashable, Sendable {
        public var id: String { url.path }
        public var url: URL
        public var title: String
        public var modified: Date
        public var preview: String
    }

    public func notes() -> [Note] {
        markdownFiles(in: notesDir).map { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let body = Frontmatter.parse(text).body
            let preview = body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }.prefix(3).joined(separator: " ")
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return Note(url: url, title: url.deletingPathExtension().lastPathComponent, modified: modified,
                        preview: String(preview.prefix(160)))
        }.sorted { $0.modified > $1.modified }
    }

    // MARK: - 工作日志

    public struct JournalEntry: Hashable, Sendable {
        public var heading: String
        public var lines: [String]
    }

    /// 最近几段 agent 日志（新的在前）
    public func recentJournal(limit: Int = 5) -> [JournalEntry] {
        guard let text = try? String(contentsOf: journalURL, encoding: .utf8) else { return [] }
        var entries: [JournalEntry] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                entries.append(JournalEntry(heading: String(line.dropFirst(3)), lines: []))
            } else if !entries.isEmpty, line.hasPrefix("- ") {
                entries[entries.count - 1].lines.append(String(line.dropFirst(2)))
            }
        }
        return Array(entries.suffix(limit).reversed())
    }

    private func markdownFiles(in dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.pathExtension == "md" }
    }
}
