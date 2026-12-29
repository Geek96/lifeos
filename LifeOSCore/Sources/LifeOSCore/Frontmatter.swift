import Foundation

/// 极简 frontmatter：顶层 `key: value` 单行字段，外加一种块状列表（`list(_:key:)`，事项的 `exceptions` 用）。
/// 改写时只动目标行，其他内容逐字节保留。
public enum Frontmatter {
    public struct Document: Sendable {
        public var fields: [String: String]
        public var body: String
    }

    public static func parse(_ text: String) -> Document {
        let lines = text.components(separatedBy: "\n")
        guard let range = blockRange(lines) else { return Document(fields: [:], body: text) }
        var fields: [String: String] = [:]
        for line in lines[(range.lowerBound + 1)..<range.upperBound] {
            guard let (k, v) = keyValue(line) else { continue }
            fields[k] = v
        }
        let body = lines[(range.upperBound + 1)...].joined(separator: "\n")
        return Document(fields: fields, body: body)
    }

    /// 改写/新增/删除若干字段（值为 nil = 删除该行）。没有 frontmatter 时在开头新建。
    public static func update(_ text: String, set changes: [(String, String?)]) -> String {
        var lines = text.components(separatedBy: "\n")
        if blockRange(lines) == nil {
            lines = ["---", "---"] + lines
        }
        for (key, value) in changes {
            guard let range = blockRange(lines) else { break }
            let inner = (range.lowerBound + 1)..<range.upperBound
            if let i = inner.first(where: { keyValue(lines[$0])?.0 == key }) {
                // 原来是块状值（下面跟着缩进行）时，连同缩进行一起换掉
                let n = continuationCount(lines, after: i, before: range.upperBound)
                lines.removeSubrange((i + 1)..<(i + 1 + n))
                if let value { lines[i] = "\(key): \(quote(value))" } else { lines.remove(at: i) }
            } else if let value {
                lines.insert("\(key): \(quote(value))", at: range.upperBound)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 块状列表里的一项：原样的几行 + 读出来的字段。没改过的项写回去时一个字都不变（手写的注释、不认识的字段都留着）。
    struct ListEntry {
        var fields: [String: String]
        fileprivate(set) var lines: [String]
        /// 这一项上面的注释和空行（说的是这一项，跟着它走）
        var leading: [String] = []
        /// 新写的项，写进文件时按列表现有的缩进排
        fileprivate var isNew = false

        fileprivate init(lines: [String]) {
            self.lines = lines
            fields = [:]
            for (i, line) in lines.enumerated() {
                var t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if i == 0 { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
                guard !t.isEmpty, !t.hasPrefix("#"), let (k, v) = keyValue(t) else { continue }
                fields[k] = v
            }
        }

        /// 按给的顺序写 `key: value`
        init(_ pairs: [(String, String)]) {
            lines = pairs.enumerated().map { ($0.offset == 0 ? "- " : "  ") + "\($0.element.0): \(quote($0.element.1))" }
            fields = Dictionary(pairs, uniquingKeysWith: { $1 })
            isNew = true
        }

        /// 只换某个字段的值，行里别的东西（注释）不动。值是带引号转义的、找不到原文时整行重写
        mutating func replaceValue(of key: String, with value: String) {
            guard let i = line(of: key), fields[key] != value else { return }
            if let old = fields[key], !old.isEmpty, let colon = lines[i].firstIndex(of: ":"),
               let r = lines[i].range(of: old, range: colon..<lines[i].endIndex), quote(value) == value {
                lines[i].replaceSubrange(r, with: value)
            } else if let colon = lines[i].firstIndex(of: ":") {
                lines[i] = lines[i][...colon] + " " + quote(value)
            }
            fields[key] = value
        }

        /// 改成这些字段：没变的行（和行尾注释）原样留着，`known` 里不再需要的删掉，不认识的不动
        mutating func update(_ pairs: [(String, String)], known: Set<String>) {
            for key in fields.keys where known.contains(key) && !pairs.contains(where: { $0.0 == key }) {
                if let i = line(of: key), i > 0 { lines.remove(at: i); fields[key] = nil }
            }
            let indent = lines[0].prefix { $0 == " " || $0 == "\t" } + "  "
            for (key, value) in pairs {
                if line(of: key) != nil {
                    replaceValue(of: key, with: value)
                } else {
                    lines.append(isNew ? "  \(key): \(quote(value))" : "\(indent)\(key): \(quote(value))")
                    fields[key] = value
                }
            }
        }

        /// 第一个字段是不是 `date`（写在 `- ` 后面的那个）
        var startsWithDate: Bool { line(of: "date") == 0 }

        private func line(of key: String) -> Int? {
            lines.indices.first { i in
                var t = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
                if i == 0 { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
                return !t.hasPrefix("#") && keyValue(t)?.0 == key
            }
        }

        /// 去掉缩进、空行后的内容（含注释），比较两项是不是一模一样
        var content: [String] { Frontmatter.trimmed(lines) }
    }

    /// 一个块状列表：各项，加上最后一项后面的注释
    struct EntryList {
        var items: [ListEntry] = []
        var tail: [String] = []

        /// 删掉一项；它上面的注释留给下一项（没有下一项就留在末尾）
        mutating func remove(at i: Int) {
            let leading = items.remove(at: i).leading
            if i < items.count { items[i].leading = leading + items[i].leading } else { tail = leading + tail }
        }

        /// 所有注释（去掉缩进）
        var comments: [String] { Frontmatter.trimmed(items.flatMap(\.leading) + tail) }
    }

    fileprivate static func trimmed(_ lines: [String]) -> [String] {
        lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    struct UnreadableList: LocalizedError {
        let key: String
        var errorDescription: String? { "\(key) 的写法认不出，没有改动文件" }
    }

    /// 读块状列表：
    /// ```
    /// exceptions:
    ///   - date: 2026-11-03
    ///     skip: true
    /// ```
    /// 每个 `- ` 开始一项，项里是 `key: value`；`- ` 前面不缩进也认。没有这个字段 = 空数组。
    public static func list(_ text: String, key: String) -> [[String: String]] {
        entries(text, key: key).items.map(\.fields)
    }

    static func entries(_ text: String, key: String) -> EntryList {
        let lines = text.components(separatedBy: "\n")
        guard let block = listBlock(lines, key: key) else { return EntryList() }
        return split(Array(lines[(block.lowerBound + 1)..<block.upperBound]))
    }

    /// 改块状列表：只动改过的项，其他项和注释逐字节保留；什么都不剩 = 删掉这个字段。
    /// 字段写成了认不出的样子（比如 `[{…}]` 写在一行里）时抛错，不覆盖用户写的东西。
    static func editList(_ text: String, key: String, _ edit: (inout EntryList) -> Void) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let block = listBlock(lines, key: key)
        var list = EntryList()
        if let block {
            let inline = keyValue(lines[block.lowerBound])?.1 ?? ""
            list = split(Array(lines[(block.lowerBound + 1)..<block.upperBound]))
            // 一个 `- ` 都没有、却有不是注释的内容
            let stray = list.comments.contains { !$0.hasPrefix("#") }
            guard ["", "[]", "null", "~"].contains(inline) || inline.hasPrefix("#"), !stray else { throw UnreadableList(key: key) }
        }
        let indent = list.items.first.map { String($0.lines[0].prefix { $0 == " " || $0 == "\t" }) } ?? "  "
        edit(&list)
        let body = list.items.flatMap { e in e.leading + (e.isNew ? e.lines.map { indent + $0 } : e.lines) } + list.tail
        let empty = list.items.isEmpty && list.comments.isEmpty
        if let block {
            // 本来就是 `exceptions:` 开头的那行原样留着（可能有注释）；`[]` 之类换掉
            let inline = keyValue(lines[block.lowerBound])?.1 ?? ""
            let first = inline.isEmpty || inline.hasPrefix("#") ? lines[block.lowerBound] : "\(key):"
            lines.replaceSubrange(block, with: empty ? [] : [first] + body)
        } else if !empty {
            if blockRange(lines) == nil { lines = ["---", "---"] + lines }
            guard let range = blockRange(lines) else { return text }
            lines.insert(contentsOf: ["\(key):"] + body, at: range.upperBound)
        }
        return lines.joined(separator: "\n")
    }

    /// 字段那一行到它最后一行内容（行号区间，含字段行）
    private static func listBlock(_ lines: [String], key: String) -> Range<Int>? {
        guard let range = blockRange(lines),
              let i = ((range.lowerBound + 1)..<range.upperBound).first(where: { keyValue(lines[$0])?.0 == key }) else { return nil }
        return i..<(i + 1 + continuationCount(lines, after: i, before: range.upperBound))
    }

    /// 按 `- ` 切成一项一项；两项之间的注释和空行归下一项
    private static func split(_ lines: [String]) -> EntryList {
        var list = EntryList(), current: [String] = [], pending: [String] = [], leading: [String] = []
        func close() {
            guard !current.isEmpty else { return }
            var e = ListEntry(lines: current)
            e.leading = leading
            list.items.append(e)
        }
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("- ") || t == "-" {
                close()
                (current, leading, pending) = ([line], pending, [])
            } else if t.isEmpty || t.hasPrefix("#") || current.isEmpty {
                pending.append(line)
            } else {
                current += pending + [line]
                pending = []
            }
        }
        close()
        list.tail = pending
        return list
    }

    /// 第 i 行之后属于它的行（块状值的内容）有几行：缩进行；字段后面没写值时，顶格的 `- ` 也算。
    /// 夹在中间的空行和顶格注释算进去，末尾的不算。
    private static func continuationCount(_ lines: [String], after i: Int, before end: Int) -> Int {
        let value = keyValue(lines[i])?.1 ?? ""
        let isBlock = value.isEmpty || value.hasPrefix("#")
        var n = 0, j = i + 1
        while j < end {
            let l = lines[j], t = l.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, l.hasPrefix(" ") || l.hasPrefix("\t") || (isBlock && (t.hasPrefix("- ") || t == "-")) {
                n = j - i
            } else if !(isBlock && (t.isEmpty || t.hasPrefix("#"))) {
                break
            }
            j += 1
        }
        return n
    }

    public static func bool(_ s: String?) -> Bool? {
        switch s?.lowercased() { case "true", "yes": return true; case "false", "no": return false; default: return nil }
    }

    /// 需要时加引号（含冒号+空格、“空格#”、# 开头等会让 YAML 误读的值）
    static func quote(_ v: String) -> String {
        let v = v.replacingOccurrences(of: "\n", with: " ")
        let risky = v.contains(": ") || v.contains(" #") || v.hasSuffix(":") || v.hasPrefix("- ") || v.hasPrefix("#") || v.hasPrefix("[") || v.hasPrefix("{")
            || v.hasPrefix("\"") || v.hasPrefix("'") || v.hasPrefix("@") || v.hasPrefix("*")
        guard risky else { return v }
        return "\"" + v.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// 第一行 --- 到下一个 --- 的行号区间
    private static func blockRange(_ lines: [String]) -> ClosedRange<Int>? {
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else { return nil }
        guard let close = lines.indices.dropFirst().first(where: {
            lines[$0].trimmingCharacters(in: .whitespacesAndNewlines) == "---"
        }) else { return nil }
        return 0...close
    }

    private static func keyValue(_ line: String) -> (String, String)? {
        guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else { return nil }
        let key = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !key.contains(" ") else { return nil }
        var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉行尾注释（引号外的 " #"）
        if !value.hasPrefix("\""), !value.hasPrefix("'"), let hash = value.range(of: " #") {
            value = value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        if value.count >= 2, (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        return (key, value)
    }
}
