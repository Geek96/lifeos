import Foundation

// 派活（第一期）：用户在手机 / 电脑上写“活”（`派活/*.md`），Mac mini 上的 runner 干活、写报告（`派活/报告/<同名>.md`）。
// 格式以 vault 里 `远景/项目/甘特图提案/第一期规格.md` 为准，runner 和 App 共同遵守，改格式要两边一起改。
// 一个文件只有一个写的人：App 只写活文件（新建、`## 回复` / `## 批准` 追加一行、改 `state`），**永远不写报告文件**。

// MARK: - 字段取值

/// 紧急程度（三档）
public enum DispatchUrgency: String, CaseIterable, Sendable {
    case urgent = "急"
    case normal = "一般"
    case low = "不急"
}

/// 预算（三档）：超了 runner 就停下写报告
public enum DispatchBudget: String, CaseIterable, Sendable {
    case small = "小"
    case medium = "中"
    case large = "大"

    /// 大约多久（界面上的说明）
    public var hint: String {
        switch self {
        case .small: "≈15 分钟"
        case .medium: "≈45 分钟"
        case .large: "≈2 小时"
        }
    }
}

/// 第一期能接的项目（规格“项目表”）。文件里的 `project` 照原样读，不认识的也显示
public enum DispatchProject: String, CaseIterable, Sendable {
    case d20
    case lifeos
}

/// 显示的状态：用户 `state: 取消` 优先 → 已取消；`state: 已收` → 已收；否则报告的 `status`；没有报告 → 待接
public enum DispatchStatus: Equatable, Hashable, Sendable {
    case waiting          // 待接（还没有报告文件）
    case queued           // 排队
    case working          // 在做
    case reported         // 有报告
    case needsApproval    // 等你批
    case stuck            // 卡住了
    case failed           // 失败
    case cancelled        // 已取消（用户设的）
    case received         // 已收（用户设的）
    case other(String)    // 报告里写了规格外的状态，照原样显示

    /// 列表分组（上到下）
    public enum Group: Int, CaseIterable, Comparable, Sendable {
        case needsApproval, reported, working, waiting, closed

        public var title: String {
            switch self {
            case .needsApproval: "等你批"
            case .reported: "有报告"
            case .working: "在做 / 排队"
            case .waiting: "待接"
            case .closed: "已收 / 已取消"
            }
        }

        public static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }

    public init(reportStatus raw: String) {
        switch raw.trimmingCharacters(in: .whitespaces) {
        case "排队": self = .queued
        case "在做": self = .working
        case "有报告": self = .reported
        case "等你批": self = .needsApproval
        case "卡住了": self = .stuck
        case "失败": self = .failed
        case "", "待接": self = .waiting
        case let s: self = .other(s)
        }
    }

    public var label: String {
        switch self {
        case .waiting: "待接"
        case .queued: "排队"
        case .working: "在做"
        case .reported: "有报告"
        case .needsApproval: "等你批"
        case .stuck: "卡住了"
        case .failed: "失败"
        case .cancelled: "已取消"
        case .received: "已收"
        case .other(let s): s
        }
    }

    /// 卡住了 / 失败也要用户看一眼，和“有报告”放一起；规格外的状态当作还在跑
    public var group: Group {
        switch self {
        case .needsApproval: .needsApproval
        case .reported, .stuck, .failed: .reported
        case .queued, .working, .other: .working
        case .waiting: .waiting
        case .cancelled, .received: .closed
        }
    }
}

// MARK: - 活与报告

/// `## 批准` 里的一行（`- [ ] 文字` / `- [x] 文字`）
public struct DispatchApproval: Equatable, Hashable, Sendable {
    public var text: String
    public var checked: Bool
}

/// 一份报告（`派活/报告/<同名>.md`，只有 runner 写）
public struct DispatchReport: Equatable, Sendable {
    public var fileURL: URL
    public var statusText: String
    public var round: Int?
    public var started: Date?
    public var finished: Date?
    public var minutes: Double?
    public var tokensIn: Int?
    public var tokensOut: Int?
    public var costUSD: Double?
    public var worktree: String?
    public var seenReply: Int?
    public var seenApprove: Int?
    /// 正文（不含 frontmatter），界面按 Markdown 显示
    public var body: String
    /// 文件全文（含 frontmatter），“分享 / 复制全文”用
    public var rawText: String
    /// 最后一个“需要你批”标题下的每一项（多轮时只取最新一轮）
    public var needsApproval: [String]
    public var modified: Date?

    public static func parse(text: String, fileURL: URL, modified: Date? = nil, calendar: Calendar = .current) -> DispatchReport? {
        let doc = Frontmatter.parse(text)
        let f = doc.fields
        guard f["type"] == nil || f["type"] == "agent-report" else { return nil }
        return DispatchReport(
            fileURL: fileURL,
            statusText: f["status"] ?? "",
            round: f["round"].flatMap { Int($0) },
            started: f["started"].flatMap { DateText.parse($0, calendar: calendar) },
            finished: f["finished"].flatMap { DateText.parse($0, calendar: calendar) },
            minutes: f["minutes"].flatMap { Double($0) },
            tokensIn: f["tokens_in"].flatMap { Int($0) },
            tokensOut: f["tokens_out"].flatMap { Int($0) },
            costUSD: f["cost_usd"].flatMap { Double($0) },
            worktree: f["worktree"].flatMap { $0.isEmpty ? nil : $0 },
            seenReply: f["seen_reply"].flatMap { Int($0) },
            seenApprove: f["seen_approve"].flatMap { Int($0) },
            body: doc.body,
            rawText: text,
            needsApproval: DispatchSections.approvalRequests(in: doc.body),
            modified: modified
        )
    }
}

/// 一个活（`派活/YYYY-MM-DD HHmm 标题.md`，只有用户写）
public struct DispatchTask: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public var fileURL: URL
    public var title: String
    /// `project` 原样（第一期只有 d20 / lifeos）
    public var project: String
    public var urgency: DispatchUrgency
    public var budget: DispatchBudget
    /// 用户写的 `state`：待接 / 取消 / 已收
    public var state: String
    public var created: Date?
    public var from: String
    /// `keep: true`：用户点了“留着”，runner 不自动归档
    public var keep: Bool
    /// `## 指令` 的内容（用户原话）
    public var instruction: String
    public var approvals: [DispatchApproval]
    /// `## 回复` 的每一行（去掉 `- `）
    public var replies: [String]
    public var modified: Date?
    /// 同名报告；还没有就是 nil
    public var report: DispatchReport?

    /// 文件名（不含 .md），报告就是 `报告/` 下的同名文件
    public var name: String { fileURL.deletingPathExtension().lastPathComponent }

    public var status: DispatchStatus {
        switch state.trimmingCharacters(in: .whitespaces) {
        case "取消": return .cancelled
        case "已收": return .received
        default: return report.map { DispatchStatus(reportStatus: $0.statusText) } ?? .waiting
        }
    }

    /// 列表里的“更新时间”：活文件和报告文件里改得晚的那个
    public var updated: Date? {
        [modified, report?.modified, created].compactMap { $0 }.max()
    }

    /// 这一项是不是已经在 `## 批准` 里打过勾了
    public func isApproved(_ item: String) -> Bool {
        let key = DispatchSections.normalize(item)
        return approvals.contains { $0.checked && DispatchSections.normalize($0.text) == key }
    }

    public static func parse(text: String, fileURL: URL, modified: Date? = nil, calendar: Calendar = .current) -> DispatchTask? {
        let doc = Frontmatter.parse(text)
        let f = doc.fields
        guard f["type"] == "agent-task" else { return nil }
        let sections = DispatchSections.split(doc.body)
        let approvals = DispatchSections.listLines(sections["批准"] ?? []).compactMap(DispatchSections.checkbox)
        let replies = DispatchSections.listLines(sections["回复"] ?? [])
        let instruction = (sections["指令"] ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
        return DispatchTask(
            fileURL: fileURL,
            title: f["title"].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle,
            project: f["project"] ?? "",
            urgency: f["urgency"].flatMap(DispatchUrgency.init(rawValue:)) ?? .normal,
            budget: f["budget"].flatMap(DispatchBudget.init(rawValue:)) ?? .medium,
            state: f["state"] ?? "待接",
            created: f["created"].flatMap { DateText.parse($0, calendar: calendar) },
            from: f["from"] ?? "",
            keep: Frontmatter.bool(f["keep"]) ?? false,
            instruction: instruction,
            approvals: approvals,
            replies: replies,
            modified: modified,
            report: nil
        )
    }
}

// MARK: - 正文分节

/// `## 标题` 分节、列表行、勾选框。活和报告共用
public enum DispatchSections {
    /// 按 `## ` 标题切开：标题文字 → 下面的行（同名标题取第一个）
    static func split(_ body: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        var current: String?
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                let h = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                current = out[h] == nil ? h : nil
                if let current { out[current] = [] }
            } else if let current {
                out[current, default: []].append(line)
            }
        }
        return out
    }

    /// 列表行（`- ` 开头）去掉 `- `，空行和别的行不算
    static func listLines(_ lines: [String]) -> [String] {
        lines.compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- ") else { return nil }
            let v = t.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
    }

    /// `[ ] 文字` / `[x] 文字` → 勾选；不是勾选框的行不算
    static func checkbox(_ line: String) -> DispatchApproval? {
        let lower = line.lowercased()
        for (prefix, checked) in [("[ ]", false), ("[x]", true)] where lower.hasPrefix(prefix) {
            let text = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : DispatchApproval(text: text, checked: checked)
        }
        return nil
    }

    /// 比较两行是不是同一件事：去掉首尾空白、合并连续空白
    static func normalize(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 报告里最后一个“需要你批”标题（`##` 或更深）下的列表项，到下一个标题为止。
    /// 写成勾选框的去掉框；“无 / 没有 / （无）”这类不算
    static func approvalRequests(in body: String) -> [String] {
        let lines = body.components(separatedBy: "\n")
        guard let start = lines.lastIndex(where: { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("#") else { return false }
            return t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces).hasPrefix("需要你批")
        }) else { return [] }
        var items: [String] = []
        for line in lines[(start + 1)...] {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { break }
            guard var v = listLines([line]).first else { continue }
            if let box = checkbox(v) { v = box.text }
            let bare = v.trimmingCharacters(in: CharacterSet(charactersIn: "（）() 。."))
            if ["无", "没有", "暂无", "不需要", "none", "n/a"].contains(bare.lowercased()) { continue }
            items.append(v)
        }
        return items
    }

    /// 在 `## heading` 这一节的最后一个非空行后面插入一行；没有这一节就在文末新建。返回新全文
    static func append(_ line: String, toSection heading: String, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let marker = "## \(heading)"
        // 标题行必须顶格（指令里转义过的 ` ## ` 不算）
        // 跳过 frontmatter 再找标题
        var bodyStart = 0
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let close = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == "---" }) {
            bodyStart = close + 1
        }
        if let h = lines.indices.first(where: {
            $0 >= bodyStart && lines[$0].hasPrefix("## ") && lines[$0].dropFirst(3).trimmingCharacters(in: .whitespaces) == heading
        }) {
            let end = lines.indices.first(where: { $0 > h && lines[$0].hasPrefix("## ") }) ?? lines.count
            var insertAt = h + 1
            for i in (h + 1)..<end where !lines[i].trimmingCharacters(in: .whitespaces).isEmpty { insertAt = i + 1 }
            lines.insert(line, at: insertAt)
            // 下一节紧贴着的话空一行
            if insertAt + 1 < lines.count, lines[insertAt + 1].hasPrefix("## ") { lines.insert("", at: insertAt + 1) }
            return lines.joined(separator: "\n")
        }
        var out = text
        while out.hasSuffix("\n\n") { out.removeLast() }
        if !out.hasSuffix("\n") { out += "\n" }
        return out + "\n\(marker)\n\(line)\n"
    }
}

// MARK: - 读写

public struct DispatchStore: Sendable {
    public enum DispatchError: Error, LocalizedError {
        case notATaskFile
        case taskMissing
        case emptyText

        public var errorDescription: String? {
            switch self {
            case .notATaskFile: "只能写派活文件，不写报告"
            case .taskMissing: "这个活的文件不见了（电脑上可能删了或改了名）"
            case .emptyText: "没有内容"
            }
        }
    }

    public let vault: URL

    public init(vault: URL) { self.vault = vault }

    public var dir: URL { vault.appendingPathComponent("派活") }
    public var reportsDir: URL { dir.appendingPathComponent("报告") }

    public func reportURL(for task: URL) -> URL {
        reportsDir.appendingPathComponent(task.lastPathComponent)
    }

    /// 读所有活（只读 `派活/` 这一层），配上同名报告；新的在前。Syncthing 的冲突副本不算
    public func load(calendar: Calendar = .current) -> [DispatchTask] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension == "md" && !Self.isConflictCopy($0) }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  var task = DispatchTask.parse(text: text, fileURL: url, modified: Self.modified(url), calendar: calendar)
            else { return nil }
            let r = reportURL(for: url)
            if let rt = try? String(contentsOf: r, encoding: .utf8) {
                task.report = DispatchReport.parse(text: rt, fileURL: r, modified: Self.modified(r), calendar: calendar)
            }
            return task
        }.sorted { ($0.created ?? .distantPast, $0.name) > ($1.created ?? .distantPast, $1.name) }
    }

    /// 新建一个活。文件名 `YYYY-MM-DD HHmm 标题.md`（标题取指令第一行），重名加 ` 2`，不覆盖已有文件。返回新文件
    @discardableResult
    public func create(project: String, instruction: String, urgency: DispatchUrgency = .normal, budget: DispatchBudget = .medium,
                       from: String = "phone", now: Date = Date(), calendar: Calendar = .current,
                       scratch: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let body = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw DispatchError.emptyText }
        let title = Self.title(from: body)
        let stamp = Self.stamp(now, calendar: calendar)
        let text = Self.markdown(title: title, project: project, urgency: urgency, budget: budget,
                                 created: DateText.format(now, withTime: true, calendar: calendar), from: from, instruction: body)
        let fileTitle = Self.safeFileName(title)
        for n in 1...50 {
            let url = dir.appendingPathComponent("\(stamp) \(fileTitle)\(n == 1 ? "" : " \(n)").md")
            if FileManager.default.fileExists(atPath: url.path) { continue }
            // 写的那一刻再确认一次不存在（同步可能刚带来同名文件）
            if try SafeFileWrite.update(url, scratch: scratch, { $0 == nil ? text : nil }) { return url }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// 在 `## 回复` 追加一行：`- MM-dd HH:mm 原话`（多行合成一行）
    public func reply(_ task: URL, text: String, now: Date = Date(), calendar: Calendar = .current,
                      scratch: URL = FileManager.default.temporaryDirectory) throws {
        let clean = Self.oneLine(text)
        guard !clean.isEmpty else { throw DispatchError.emptyText }
        let line = "- \(Self.shortStamp(now, calendar: calendar)) \(clean)"
        try edit(task, scratch: scratch) { DispatchSections.append(line, toSection: "回复", in: $0) }
    }

    /// 批准报告“需要你批”里的一项：在 `## 批准` 追加 `- [x] 原文`。已经勾过同样的一行就不写，返回 false
    @discardableResult
    public func approve(_ task: URL, item: String, scratch: URL = FileManager.default.temporaryDirectory) throws -> Bool {
        let clean = Self.oneLine(item)
        guard !clean.isEmpty else { throw DispatchError.emptyText }
        var wrote = false
        try edit(task, scratch: scratch) { text in
            let doc = Frontmatter.parse(text)
            let done = DispatchSections.listLines(DispatchSections.split(doc.body)["批准"] ?? [])
                .compactMap(DispatchSections.checkbox)
                .contains { $0.checked && DispatchSections.normalize($0.text) == DispatchSections.normalize(clean) }
            if done { return nil }
            wrote = true
            return DispatchSections.append("- [x] \(clean)", toSection: "批准", in: text)
        }
        return wrote
    }

    /// 改 `state`（用户能设的：待接 / 取消 / 已收），别的不动
    public func setState(_ task: URL, _ state: String, scratch: URL = FileManager.default.temporaryDirectory) throws {
        try edit(task, scratch: scratch) { Frontmatter.update($0, set: [("state", state)]) }
    }

    /// “留着”：`keep: true`；取消就删掉这一行（不写 `keep: false`）
    public func setKeep(_ task: URL, _ keep: Bool, scratch: URL = FileManager.default.temporaryDirectory) throws {
        try edit(task, scratch: scratch) { Frontmatter.update($0, set: [("keep", keep ? "true" : nil)]) }
    }

    /// 读 → 改 → 原子换掉；只接受 `派活/` 这一层的活文件，报告和别处的文件一律拒绝
    private func edit(_ task: URL, scratch: URL, _ transform: (String) throws -> String?) throws {
        guard isTaskFile(task) else { throw DispatchError.notATaskFile }
        var missing = false
        try SafeFileWrite.update(task, scratch: scratch) { before in
            guard let before else { missing = true; return nil }
            return try transform(before)
        }
        if missing { throw DispatchError.taskMissing }
    }

    /// 是不是 `派活/` 下面直接的 .md（不是 `报告/` 里的）
    public func isTaskFile(_ url: URL) -> Bool {
        url.pathExtension == "md"
            && url.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path
    }

    // MARK: 文字工具

    static func markdown(title: String, project: String, urgency: DispatchUrgency, budget: DispatchBudget,
                         created: String, from: String, instruction: String) -> String {
        // 指令里以 `## ` 开头的行前面加个空格，免得被当成新的一节
        let safe = instruction.components(separatedBy: "\n")
            .map { $0.hasPrefix("## ") || $0 == "##" ? " " + $0 : $0 }.joined(separator: "\n")
        return [
            "---",
            "type: agent-task",
            "title: \"" + title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"",  // 一律加引号：防 # 截断和 YAML 特殊开头
            "project: \(project)",
            "urgency: \(urgency.rawValue)",
            "budget: \(budget.rawValue)",
            "state: 待接",
            "created: \(created)",
            "from: \(from)",
            "---",
            "## 指令",
            safe,
            "",
            "## 批准",
            "",
            "## 回复",
            "",
        ].joined(separator: "\n")
    }

    /// 标题：指令第一行，最多 24 个字
    static func title(from instruction: String) -> String {
        let first = instruction.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? "派活"
        return first.count > 24 ? String(first.prefix(24)) + "…" : first
    }

    /// 文件名里不能有的字符换掉（/ : 和 Obsidian 链接用不了的 # ^ [ ] |），去掉末尾的点
    static func safeFileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\n\r\t")
        var s = title.unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined()
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix(".") || s.hasSuffix("…") { s.removeLast() }
        return s.isEmpty ? "派活" : s
    }

    static func oneLine(_ s: String) -> String {
        s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// `2026-12-07 1530`
    static func stamp(_ d: Date, calendar: Calendar) -> String {
        format(d, "yyyy-MM-dd HHmm", calendar: calendar)
    }

    /// `12-07 16:40`（回复行）
    static func shortStamp(_ d: Date, calendar: Calendar) -> String {
        format(d, "MM-dd HH:mm", calendar: calendar)
    }

    private static func format(_ d: Date, _ pattern: String, calendar: Calendar) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone
        df.dateFormat = pattern
        return df.string(from: d)
    }

    static func isConflictCopy(_ url: URL) -> Bool {
        url.lastPathComponent.contains(".sync-conflict-")
    }

    private static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
