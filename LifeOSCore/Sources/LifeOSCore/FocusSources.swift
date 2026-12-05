import Foundation

// 专注“做什么”的来源（专注升级第一期）：期末总进度的块、远景项目没勾的步骤。
// 选了这两类来源时，专注记录那一行的备注末尾带一个标记（`FocusLink`），写明来源和“这块怎么样了”。
// App 永远不改 CourseOS 学期目录里的文件，期末总进度由 agent 之后读专注记录再改；
// 远景步骤：手机结束时选了“做完了”就直接勾上（`VisionStore.completeStep`，2026-12-05 用户同意），其他状态不碰项目文件。

// MARK: - 联动标记

/// 一段专注联动的来源：`〔期末：MATH 3406 › 第 12 型 标准正交基：做完了〕`，放在专注记录“备注”一格的末尾。
/// 没回答“这块怎么样了”时不写状态：`〔远景：LifeOS 全面升级 › 做选择器〕`。
public struct FocusLink: Equatable, Sendable, Codable, Hashable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        /// CourseOS 学期目录下 `期末总进度.md` 的一块
        case finals = "期末"
        /// `远景/项目/` 里一个项目没勾的一步
        case project = "远景"
    }

    /// 结束时回答的“这块怎么样了”
    public enum Progress: String, Sendable, Codable, CaseIterable {
        case untouched = "没动"
        case partial = "做了一部分"
        case done = "做完了"
    }

    public var kind: Kind
    /// 课名（期末）或项目标题（远景）
    public var group: String
    /// 块名（期末，表格第二列原文）或步骤文字（远景）
    public var item: String
    public var progress: Progress?

    public init(kind: Kind, group: String, item: String, progress: Progress? = nil) {
        self.kind = kind
        self.group = Self.sanitize(group)
        // 步骤原文以“：做完了”这类结尾时，把那个全角冒号换成半角，免得没选状态时被当成状态拆掉
        var it = Self.sanitize(item)
        for p in Progress.allCases where it.hasSuffix("：" + p.rawValue) {
            it = String(it.dropLast(p.rawValue.count + 1)) + ":" + p.rawValue
        }
        self.item = it
        self.progress = progress
    }

    static let open: Character = "〔"
    static let close: Character = "〕"
    static let separator = " › "

    /// 名字里出现标记用的符号时换掉，保证能原样解析回来
    static func sanitize(_ s: String) -> String {
        s.replacingOccurrences(of: "〔", with: "[").replacingOccurrences(of: "〕", with: "]")
            .replacingOccurrences(of: "›", with: ">").replacingOccurrences(of: "|", with: "／")
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// 写进文件的样子
    public var marker: String {
        "\(Self.open)\(kind.rawValue)：\(group)\(Self.separator)\(item)\(progress.map { "：\($0.rawValue)" } ?? "")\(Self.close)"
    }

    /// 界面上显示的“做什么”：`MATH 3406：第 12 型 …`
    public var label: String { "\(group)：\(item)" }

    /// 从备注里拆出标记（只认最后、且在末尾的那个）；没有标记就原样返回
    public static func split(note: String) -> (note: String, link: FocusLink?) {
        let t = note.trimmingCharacters(in: .whitespaces)
        guard t.last == close, let o = t.lastIndex(of: open) else { return (note, nil) }
        let inner = String(t[t.index(after: o)..<t.index(before: t.endIndex)])
        guard let kind = Kind.allCases.first(where: { inner.hasPrefix($0.rawValue + "：") }) else { return (note, nil) }
        var rest = String(inner.dropFirst(kind.rawValue.count + 1))
        var progress: Progress?
        for p in Progress.allCases where rest.hasSuffix("：" + p.rawValue) {
            progress = p
            rest = String(rest.dropLast(p.rawValue.count + 1))
            break
        }
        guard let r = rest.range(of: separator) else { return (note, nil) }
        let group = String(rest[..<r.lowerBound]), item = String(rest[r.upperBound...])
        guard !group.isEmpty, !item.isEmpty else { return (note, nil) }
        let before = String(t[..<o]).trimmingCharacters(in: .whitespaces)
        return (before, FocusLink(kind: kind, group: group, item: item, progress: progress))
    }

    /// 备注 + 标记，拼成“备注”那一格
    public static func join(note: String, link: FocusLink?) -> String {
        guard let link else { return note }
        return note.isEmpty ? link.marker : "\(note) \(link.marker)"
    }
}

// MARK: - 期末总进度（只读）

/// `期末总进度.md` 表格里的一块
public struct FinalsBlock: Equatable, Sendable, Identifiable {
    public enum Status: String, Sendable {
        case todo = "☐"
        case partial = "◐"
        case done = "☑"
    }

    public var id: String { "\(course)#\(index)" }
    /// 课名：`## ` 小标题去掉括号里的时间，比如 `MATH 3406`
    public var course: String
    /// 表格第二列原文（3406 是题型）
    public var name: String
    public var status: Status
    /// “估计”那一列原文（比如 `0.75 h`），没有就空
    public var estimate: String
    /// 在这门课表格里的第几行（同名块也不会撞 id）
    public var index: Int = 0
}

/// 一门课的块，☑ 的排在最后
public struct FinalsCourse: Equatable, Sendable, Identifiable {
    public var id: String { "\(index)#\(name)" }
    public var name: String
    /// 第几个小节（两个小节课名一样也不会撞 id）
    public var index: Int = 0
    public var blocks: [FinalsBlock]
}

public enum FinalsProgress {
    public static let fileName = "期末总进度.md"

    /// 先读学期目录 `_exports/期末总进度.md`（手机本来就同步 `_exports/`），没有再读学期根目录下的；都没有返回空
    public static func load(semester: URL) -> [FinalsCourse] {
        for url in candidates(semester: semester) {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return parse(text) }
        }
        return []
    }

    static func candidates(semester: URL) -> [URL] {
        [semester.appendingPathComponent("_exports").appendingPathComponent(fileName),
         semester.appendingPathComponent(fileName)]
    }

    /// 每个 `## ` 小节里第一列是状态（☐ / ◐ / ☑）的表格；“总览”这类没有状态列的小节跳过
    public static func parse(_ text: String) -> [FinalsCourse] {
        let body = Frontmatter.parse(text).body
        var out: [FinalsCourse] = []
        var heading: String?
        var lines: [String] = []
        func flush() {
            defer { lines = [] }
            guard let heading else { return }
            let course = courseName(heading)
            var blocks: [FinalsBlock] = []
            for t in MarkdownTable.tables(in: lines.joined(separator: "\n")) where t.header.first?.contains("状态") == true {
                let est = t.header.firstIndex { $0.contains("估计") }
                for row in t.rows where row.count >= 2 {
                    guard let status = statusOf(row[0]) else { continue }
                    let name = row[1].trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { continue }
                    blocks.append(FinalsBlock(course: course, name: name, status: status,
                                              estimate: est.flatMap { $0 < row.count ? row[$0] : nil } ?? "", index: blocks.count))
                }
            }
            guard !blocks.isEmpty else { return }
            // 没做完的在前（保持原顺序），☑ 放最后
            let ordered = blocks.filter { $0.status != .done } + blocks.filter { $0.status == .done }
            out.append(FinalsCourse(name: course, index: out.count, blocks: ordered))
        }
        for line in body.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                flush()
                heading = String(line.dropFirst(3))
            } else if line.hasPrefix("# ") {
                flush()
                heading = nil
            } else {
                lines.append(line)
            }
        }
        flush()
        return out
    }

    /// `MATH 3406（12/11 14:40）` → `MATH 3406`
    static func courseName(_ heading: String) -> String {
        let t = heading.trimmingCharacters(in: .whitespaces)
        let cut = t.firstIndex { $0 == "（" || $0 == "(" } ?? t.endIndex
        let name = t[..<cut].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? t : name
    }

    static func statusOf(_ cell: String) -> FinalsBlock.Status? {
        let t = cell.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("☑") || t.hasPrefix("✅") { return .done }
        if t.hasPrefix("◐") { return .partial }
        if t.hasPrefix("☐") { return .todo }
        return nil
    }
}

// MARK: - 远景项目没勾的步骤

public extension VisionSnapshot {
    /// 还在做的项目（没做完、没放下）里没勾的步骤，项目按原顺序；没有没勾步骤的项目不列
    var openSteps: [(project: VisionProject, steps: [ProjectStep])] {
        projects.filter { !$0.isClosed }.compactMap { p in
            let open = p.steps.filter { !$0.done }
            return open.isEmpty ? nil : (p, open)
        }
    }
}

// MARK: - 专注结束时勾上远景步骤

public extension FocusLink {
    /// 步骤原文按标记里的写法规整后是不是这一个（标记里的文字换过 〔〕›| 等符号）
    func isItem(_ text: String) -> Bool {
        FocusLink(kind: kind, group: group, item: text).item == item
    }

    func isGroup(_ title: String) -> Bool {
        Self.sanitize(title) == group
    }
}

public extension VisionStore {
    /// 手机专注结束：联动的是远景步骤、并且选了“做完了”，就在项目文件里把那一步勾上。
    /// 其他情况（期末、没选、没动、做了一部分）返回 nil，什么都不碰——期末总进度永远不在 App 里写。
    /// 经 `SafeFileWrite.update`：协调器里从磁盘重读，按项目标题 + 步骤原文 + 没勾找那一行，只改勾选框一个字符；
    /// 找不到 / 已经勾了 / 同名步骤或项目不止一个就不写，返回原因。项目文件不存在不会新建。
    func completeStep(_ link: FocusLink, calendar: Calendar = .current,
                      scratch: URL = FileManager.default.temporaryDirectory) throws -> ProjectStepTick.Outcome? {
        guard link.kind == .project, link.progress == .done else { return nil }
        let files = HealthStore.markdownFiles(in: projectsDir).filter { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let p = VisionProject.parse(text: text, fileURL: url, calendar: calendar) else { return false }
            return link.isGroup(p.title)
        }
        guard !files.isEmpty else { return .notFound }
        guard files.count == 1 else { return .ambiguous }
        var outcome = ProjectStepTick.Outcome.notFound
        try SafeFileWrite.update(files[0], scratch: scratch) { before in
            // 重读后再核对一遍是不是这个项目（标题在电脑上改过就不写）
            guard let before, let p = VisionProject.parse(text: before, fileURL: files[0], calendar: calendar),
                  link.isGroup(p.title) else { return nil }
            let r = ProjectStepTick.tick(before, calendar: calendar) { link.isItem($0) }
            outcome = r.outcome
            return r.text
        }
        return outcome
    }
}
