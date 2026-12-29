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

        /// 只换某个字段的值，行里别的东西（注释）不动
        mutating func replaceValue(of key: String, with value: String) {
            guard let old = fields[key], !old.isEmpty else { return }
            for i in lines.indices {
                var t = lines[i].trimmingCharacters(in: .whitespaces)
                if i == 0 { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
                guard keyValue(t)?.0 == key, let colon = lines[i].firstIndex(of: ":"),
                      let r = lines[i].range(of: old, range: colon..<lines[i].endIndex) else { continue }
                lines[i].replaceSubrange(r, with: value)
                fields[key] = value
                return
            }
        }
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
        entries(text, key: key).map(\.fields)
    }

    static func entries(_ text: String, key: String) -> [ListEntry] {
        let lines = text.components(separatedBy: "\n")
        guard let block = listBlock(lines, key: key) else { return [] }
        return split(Array(lines[(block.lowerBound + 1)..<block.upperBound])).entries
    }

    /// 改块状列表：只动改过的项，其他项逐字节保留；改成空的 = 删掉这个字段。
    /// 字段写成了认不出的样子（比如 `[{…}]` 写在一行里）时抛错，不覆盖用户写的东西。
    static func editList(_ text: String, key: String, _ edit: (inout [ListEntry]) -> Void) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let block = listBlock(lines, key: key)
        var head: [String] = [], entries: [ListEntry] = []
        if let block {
            let inline = keyValue(lines[block.lowerBound])?.1 ?? ""
            (head, entries) = split(Array(lines[(block.lowerBound + 1)..<block.upperBound]))
            let strayHead = head.contains { let t = $0.trimmingCharacters(in: .whitespacesAndNewlines); return !t.isEmpty && !t.hasPrefix("#") }
            guard ["", "[]", "null", "~"].contains(inline) || inline.hasPrefix("#"), !strayHead else { throw UnreadableList(key: key) }
        }
        let indent = entries.first.map { String($0.lines[0].prefix { $0 == " " || $0 == "\t" }) } ?? "  "
        edit(&entries)
        let body = entries.flatMap { e in e.isNew ? e.lines.map { indent + $0 } : e.lines }
        if let block {
            // 本来就是 `exceptions:` 开头的那行原样留着（可能有注释）；`[]` 之类换掉
            let inline = keyValue(lines[block.lowerBound])?.1 ?? ""
            let first = inline.isEmpty || inline.hasPrefix("#") ? lines[block.lowerBound] : "\(key):"
            lines.replaceSubrange(block, with: entries.isEmpty ? [] : [first] + head + body)
        } else if !entries.isEmpty {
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

    /// 按 `- ` 切成一项一项；第一个 `- ` 之前的行（注释）单独放
    private static func split(_ lines: [String]) -> (head: [String], entries: [ListEntry]) {
        var head: [String] = [], groups: [[String]] = []
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("- ") || t == "-" { groups.append([line]) }
            else if groups.isEmpty { head.append(line) }
            else { groups[groups.count - 1].append(line) }
        }
        return (head, groups.map(ListEntry.init(lines:)))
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
