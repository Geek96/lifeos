import Foundation

// 看板（2026-12-17）：手机“执行 → 看板”读的两种文件，都由 Mac 上的总管 agent 写。
// - `派活/项目/*.md`（`type: project-board`）：每个在跟的项目一张卡，frontmatter 是现状，正文是进展记录。
// - `派活/决策/*.md`（`type: decision`）：要用户拍板的一件事。手机只在 `## 你的决定` 下追加一行回复，
//   不改 frontmatter（`state` 由 agent 改成 已定）。
// 都跳过 Syncthing 冲突副本；文件夹不存在 = 空。

/// 项目状态，按这个顺序排
public enum BoardStatus: String, CaseIterable, Comparable, Sendable {
    case waiting = "等你"
    case blocked = "卡住"
    case active = "进行中"
    case paused = "暂停"
    case done = "完成"

    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (a: BoardStatus, b: BoardStatus) -> Bool { a.rank < b.rank }

    /// 认不出的状态当“进行中”
    public init(text: String) {
        self = BoardStatus(rawValue: text.trimmingCharacters(in: .whitespaces)) ?? .active
    }
}

public struct BoardProject: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public var fileURL: URL
    public var title: String
    public var status: BoardStatus
    public var summary: String
    public var next: String
    public var owner: String
    /// 原样的 `updated` 文字（显示用）
    public var updated: String
    public var order: Int?
    public var body: String
    /// 挂在哪个愿景下（frontmatter 可选的 `vision: "[[读 PhD]]"`，2026-12-20 起），去掉 `[[ ]]` 和引号后的愿景标题；没写是空。
    /// 只有电脑版用（看板按愿景分组、远景页列相关项目），手机看板不看它。
    public var vision: String = ""

    /// `board-todo` 生成的“要你做的”汇总卡（内容都来自别的项目卡，首页直接读项目卡，不再列它）
    public var isTodoSummary: Bool { fileURL.deletingPathExtension().lastPathComponent == "要你做的" }

    public static func parse(text: String, fileURL: URL) -> BoardProject? {
        let doc = Frontmatter.parse(text)
        let f = doc.fields
        guard f["type"] == "project-board" else { return nil }
        return BoardProject(
            fileURL: fileURL,
            title: f["title"].flatMap { $0.isEmpty ? nil : $0 } ?? fileURL.deletingPathExtension().lastPathComponent,
            status: BoardStatus(text: f["status"] ?? ""),
            summary: f["summary"] ?? "",
            next: f["next"] ?? "",
            owner: f["owner"] ?? "",
            updated: f["updated"] ?? "",
            order: f["order"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) },
            body: doc.body.trimmingCharacters(in: .whitespacesAndNewlines),
            vision: VisionProject.link(f["vision"] ?? "").trimmingCharacters(in: .whitespaces)
        )
    }

    /// 电脑版看板按愿景分组：先按 `visionOrder`（远景页愿景的顺序）列有项目的愿景，
    /// 再列写了但愿景文件里没有的名字（按名字排），最后是没写的（`vision` 为 nil，界面上叫“未归类”）。组里保持传进来的顺序。
    public static func groupedByVision(_ list: [BoardProject], visionOrder: [String]) -> [(vision: String?, projects: [BoardProject])] {
        var groups: [(vision: String?, projects: [BoardProject])] = []
        let named = Dictionary(grouping: list.filter { !$0.vision.isEmpty }, by: \.vision)
        var used = Set<String>()
        for v in visionOrder where used.insert(v).inserted {
            if let ps = named[v] { groups.append((v, ps)) }
        }
        for v in named.keys.filter({ !used.contains($0) }).sorted() {
            groups.append((v, named[v] ?? []))
        }
        let unfiled = list.filter { $0.vision.isEmpty }
        if !unfiled.isEmpty { groups.append((nil, unfiled)) }
        return groups
    }

    /// 挂在某个愿景下的项目（远景页“相关项目”用）
    public static func projects(_ list: [BoardProject], of visionTitle: String) -> [BoardProject] {
        list.filter { !$0.vision.isEmpty && $0.vision == visionTitle }
    }

    /// 状态顺序 → order（没写的排后面）→ 标题
    public static func sorted(_ list: [BoardProject]) -> [BoardProject] {
        list.sorted {
            ($0.status.rank, $0.order ?? Int.max, $0.title) < ($1.status.rank, $1.order ?? Int.max, $1.title)
        }
    }
}

/// 决定要花多少功夫：⚡ 十秒 / ✍️ 两分钟 / 🧠 一段专注
public enum DecisionEffort: Int, CaseIterable, Comparable, Sendable {
    case quick, short, deep

    public var icon: String {
        switch self { case .quick: "⚡"; case .short: "✍️"; case .deep: "🧠" }
    }

    public var hint: String {
        switch self { case .quick: "十秒"; case .short: "两分钟"; case .deep: "一段专注" }
    }

    public static func < (a: DecisionEffort, b: DecisionEffort) -> Bool { a.rawValue < b.rawValue }

    /// 认 emoji（带不带变体选择符都行）或中文；认不出当 ✍️
    public init(text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.contains("⚡") || t.contains("十秒") { self = .quick }
        else if t.contains("🧠") || t.contains("专注") { self = .deep }
        else { self = .short }
    }
}

public struct BoardDecision: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public var fileURL: URL
    public var title: String
    public var project: String
    public var effort: DecisionEffort
    public var state: String
    public var created: Date?
    /// vault 里的相对路径（可选）
    public var report: String?
    public var body: String
    /// `## 你的决定` 下已有的回复
    public var answers: [String]

    /// 还要用户决定（`state: 等你`）
    public var isPending: Bool { state == "等你" }
    /// 已经回过，等总管处理
    public var isAnswered: Bool { !answers.isEmpty }

    public static func parse(text: String, fileURL: URL, calendar: Calendar = .current) -> BoardDecision? {
        let doc = Frontmatter.parse(text)
        let f = doc.fields
        guard f["type"] == "decision" else { return nil }
        let answers = DispatchSections.listLines(DispatchSections.split(doc.body)["你的决定"] ?? [])
        return BoardDecision(
            fileURL: fileURL,
            title: f["title"].flatMap { $0.isEmpty ? nil : $0 } ?? fileURL.deletingPathExtension().lastPathComponent,
            project: f["project"] ?? "",
            effort: DecisionEffort(text: f["effort"] ?? ""),
            state: (f["state"] ?? "等你").trimmingCharacters(in: .whitespaces),
            created: f["created"].flatMap { DateText.parse($0, calendar: calendar) },
            report: f["report"].flatMap { $0.isEmpty ? nil : $0 },
            body: doc.body.trimmingCharacters(in: .whitespacesAndNewlines),
            answers: answers
        )
    }

    /// 功夫小的在前，同样的按创建时间（早的在前），再按标题
    public static func sorted(_ list: [BoardDecision]) -> [BoardDecision] {
        list.sorted {
            ($0.effort.rawValue, $0.created ?? .distantFuture, $0.title) < ($1.effort.rawValue, $1.created ?? .distantFuture, $1.title)
        }
    }
}

/// 用户的回复
public enum DecisionAnswer: Equatable, Sendable {
    case agree
    case reject
    case change(String)

    /// `- ✓ 同意（12-17 09:01）` / `- ✗ 不要（…）` / `- 💬 原话（…）`
    public func line(stamp: String) -> String {
        switch self {
        case .agree: "- ✓ 同意（\(stamp)）"
        case .reject: "- ✗ 不要（\(stamp)）"
        case .change(let text): "- 💬 \(DispatchStore.oneLine(text))（\(stamp)）"
        }
    }
}

public struct BoardStore: Sendable {
    public enum BoardError: Error, LocalizedError {
        case notADecisionFile
        case decisionMissing
        case emptyText

        public var errorDescription: String? {
            switch self {
            case .notADecisionFile: "只能写决策文件"
            case .decisionMissing: "这张决策卡不见了（电脑上可能处理掉了）"
            case .emptyText: "没有内容"
            }
        }
    }

    public let vault: URL
    public init(vault: URL) { self.vault = vault }

    public var projectsDir: URL { vault.appendingPathComponent("派活/项目") }
    public var decisionsDir: URL { vault.appendingPathComponent("派活/决策") }

    public func loadProjects() -> [BoardProject] {
        BoardProject.sorted(Self.markdownFiles(in: projectsDir).compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).flatMap { BoardProject.parse(text: $0, fileURL: url) }
        })
    }

    /// 所有决策卡（含已定的），已排好序
    public func loadDecisions(calendar: Calendar = .current) -> [BoardDecision] {
        BoardDecision.sorted(Self.markdownFiles(in: decisionsDir).compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).flatMap { BoardDecision.parse(text: $0, fileURL: url, calendar: calendar) }
        })
    }

    /// 决策卡里 `report` 指的报告文件（存在才返回）
    public func reportURL(for decision: BoardDecision) -> URL? {
        guard let rel = decision.report?.trimmingCharacters(in: .whitespaces), !rel.isEmpty, !rel.contains("..") else { return nil }
        let url = vault.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 在 `## 你的决定` 下追加一行（没有这一节就在文末新建）；其他内容逐字节保留，不改 frontmatter
    public func answer(_ decision: URL, _ answer: DecisionAnswer, now: Date = Date(), calendar: Calendar = .current,
                       scratch: URL = FileManager.default.temporaryDirectory) throws {
        guard isDecisionFile(decision) else { throw BoardError.notADecisionFile }
        if case .change(let t) = answer, DispatchStore.oneLine(t).isEmpty { throw BoardError.emptyText }
        let line = answer.line(stamp: DispatchStore.shortStamp(now, calendar: calendar))
        var missing = false
        try SafeFileWrite.update(decision, scratch: scratch) { before in
            guard let before else { missing = true; return nil }
            return Self.appendAnswer(line, to: before)
        }
        if missing { throw BoardError.decisionMissing }
    }

    /// 纯文字版的追加（测试用）
    static func appendAnswer(_ line: String, to text: String) -> String {
        DispatchSections.append(line, toSection: "你的决定", in: text)
    }

    /// 是不是 `派活/决策/` 下面直接的 .md，且不是冲突副本
    public func isDecisionFile(_ url: URL) -> Bool {
        url.pathExtension == "md" && !DispatchStore.isConflictCopy(url)
            && url.deletingLastPathComponent().standardizedFileURL.path == decisionsDir.standardizedFileURL.path
    }

    /// 一层 .md，跳过隐藏文件、软链接和 Syncthing 冲突副本；文件夹不存在 = 空
    static func markdownFiles(in dir: URL) -> [URL] { files(in: dir, ext: "md") }

    static func files(in dir: URL, ext: String) -> [URL] {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        // 跳过软链接（可能指到文件夹外面）和不是普通文件的
        return files.filter { url in
            guard url.pathExtension == ext, !DispatchStore.isConflictCopy(url),
                  let v = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return v.isSymbolicLink != true && v.isRegularFile == true
        }
    }
}
