import Foundation

// 看板的“草案”栏（2026-12-19）：给用户看、改、拍板的规格 / 方案 / 调研报告，固定放 `派活/草案/*.md`，由总管 agent 写。
// App 只读：列出来、打开看全文；项目卡（和草案正文）里提到的 `派活/草案/xxx(.md)`、`[[xxx]]` 变成能点的链接。
// 跳过隐藏文件和 Syncthing 冲突副本；文件夹不存在 = 空。

public struct BoardDraft: Identifiable, Equatable, Sendable {
    /// 文件名去掉 .md（项目卡里的路径、`[[…]]` 都按它对）
    public var id: String { name }
    public var fileURL: URL
    public var name: String
    /// frontmatter `title`，没有就是文件名
    public var title: String
    /// frontmatter `status`（可能为空），显示成小标签
    public var status: String
    public var modified: Date
    public var body: String

    public static func parse(text: String, fileURL: URL, modified: Date) -> BoardDraft {
        let doc = Frontmatter.parse(text)
        let f = doc.fields
        let name = fileURL.deletingPathExtension().lastPathComponent
        let title = (f["title"] ?? "").trimmingCharacters(in: .whitespaces)
        return BoardDraft(
            fileURL: fileURL,
            name: name,
            title: title.isEmpty ? name : title,
            status: (f["status"] ?? "").trimmingCharacters(in: .whitespaces),
            modified: modified,
            body: doc.body.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// 改得新的在前；同一时间按标题
    public static func sorted(_ list: [BoardDraft]) -> [BoardDraft] {
        list.sorted { a, b in
            a.modified != b.modified ? a.modified > b.modified : a.title < b.title
        }
    }
}

extension BoardStore {
    public var draftsDir: URL { vault.appendingPathComponent("派活/草案") }

    /// 所有草案（改得新的在前）
    public func loadDrafts() -> [BoardDraft] {
        BoardDraft.sorted(Self.markdownFiles(in: draftsDir).compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return BoardDraft.parse(text: text, fileURL: url, modified: modified)
        })
    }
}

/// 文字里提到草案的地方：`派活/草案/名字` / `派活/草案/名字.md`（可以正好包在一对反引号里）、`[[名字]]` / `[[派活/草案/名字]]`。
/// 代码块、行内代码、已经是 Markdown 链接目标的路径不动。
public enum DraftLinks {
    public static let prefix = "派活/草案/"
    public static let scheme = "lifeos-draft"

    /// 点开某份草案用的链接（`lifeos-draft://open?name=…`）
    public static func url(for name: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "open"
        // 只留字母数字不编码：括号、空格都编掉，放进 Markdown 链接 `(…)` 里不会断
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")) else { return nil }
        c.percentEncodedQuery = "name=" + encoded
        return c.url
    }

    /// 从链接里取回草案名；不是草案链接返回 nil
    public static func name(from url: URL) -> String? {
        guard url.scheme == scheme,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return c.queryItems?.first(where: { $0.name == "name" })?.value
    }

    /// 一处提到：在原文里的范围（含包着的反引号 / 方括号）、对上的草案名
    struct Match {
        var range: Range<String.Index>
        var name: String
        /// 原文显示用（路径或 `[[…]]` 里的名字）
        var label: String
    }

    /// 名字后面必须是边界：文本结束、空白、反引号、中英文标点或符号（不然 `派活/草案/abd` 会被当成草案 a）
    static func isBoundary(_ c: Character) -> Bool {
        if c.isWhitespace || c == "`" { return true }
        return c.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) }
    }

    /// `afterPrefix` 开始对上哪个草案名：从长到短试，名字后面（或 `.md` 后面）得是边界。返回名字和整段路径的结尾
    static func matchName(in text: String, at afterPrefix: String.Index, byLength: [String]) -> (name: String, end: String.Index, hasMD: Bool)? {
        for name in byLength where text[afterPrefix...].hasPrefix(name) {
            let nameEnd = text.index(afterPrefix, offsetBy: name.count)
            if text[nameEnd...].hasPrefix(".md") {
                let mdEnd = text.index(nameEnd, offsetBy: 3)
                if mdEnd == text.endIndex || isBoundary(text[mdEnd]) { return (name, mdEnd, true) }
                continue   // `.mdx` 之类：这个名字不算
            }
            if nameEnd == text.endIndex || isBoundary(text[nameEnd]) { return (name, nameEnd, false) }
        }
        return nil
    }

    /// 不该动的地方：成对 ``` 代码块（连围栏行）、行内代码。
    /// 例外：只有一对反引号、里面正好是一个草案路径的（`` `派活/草案/a.md` ``）不跳过，换成链接时连反引号一起换。
    static func protectedRanges(in text: String, names: Set<String>) -> [Range<String.Index>] {
        // 每行的范围（不含换行）
        var lineRanges: [Range<String.Index>] = []
        var start = text.startIndex
        while true {
            let end = text[start...].firstIndex(of: "\n") ?? text.endIndex
            lineRanges.append(start..<end)
            if end == text.endIndex { break }
            start = text.index(after: end)
        }
        let lines = lineRanges.map { String(text[$0]) }
        var out: [Range<String.Index>] = []
        var inFence = Set<Int>()
        for b in MarkdownScan.fencedBlocks(lines) {
            out.append(lineRanges[b.open].lowerBound..<lineRanges[b.close].upperBound)
            inFence.formUnion(b.open...b.close)
        }
        for (i, r) in lineRanges.enumerated() where !inFence.contains(i) {
            for span in MarkdownScan.inlineCodeSpans(in: text[r]) {
                if isBarePath(text[span], names: names) { continue }
                out.append(span)
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// `` `派活/草案/名字(.md)` ``：一对单反引号里正好是一个已有草案的路径
    static func isBarePath(_ span: Substring, names: Set<String>) -> Bool {
        guard span.count > 2, span.hasPrefix("`"), span.hasSuffix("`"), !span.dropFirst().dropLast().contains("`") else { return false }
        var inner = String(span.dropFirst().dropLast())
        guard inner.hasPrefix(prefix) else { return false }
        inner.removeFirst(prefix.count)
        if inner.hasSuffix(".md") { inner.removeLast(3) }
        return names.contains(inner)
    }

    /// 找出所有对得上已有草案的地方。路径后面紧跟的文字也可能是文件名的一部分（文件名里有空格、括号），
    /// 所以不按标点切，而是拿已有草案的名字从长到短去比，名字后面得是边界。
    /// 跳过：代码块和行内代码、已经是链接目标的（前一个字符是 `(`，包括 `](`）。
    static func matches(in text: String, names: [String]) -> [Match] {
        let byLength = names.sorted { $0.count > $1.count }
        let nameSet = Set(names)
        let skips = protectedRanges(in: text, names: nameSet)
        var skipIndex = 0
        var out: [Match] = []
        var i = text.startIndex
        while i < text.endIndex {
            // 跳过代码
            while skipIndex < skips.count, skips[skipIndex].upperBound <= i { skipIndex += 1 }
            if skipIndex < skips.count, skips[skipIndex].contains(i) {
                i = skips[skipIndex].upperBound
                continue
            }
            let rest = text[i...]
            if rest.hasPrefix(prefix) {
                // 已经是链接目标：`](派活/草案/…)`、`(派活/草案/…)`，或尖括号写法 `](<派活/草案/…>)`
                let before = text[..<i]
                let precededByParen = before.hasSuffix("(") || before.hasSuffix("(<")
                let afterPrefix = text.index(i, offsetBy: prefix.count)
                if !precededByParen, let hit = matchName(in: text, at: afterPrefix, byLength: byLength) {
                    var start = i
                    var end = hit.end
                    // 正好包在一对反引号里时连反引号一起换掉，不然链接会被当成代码
                    if start > text.startIndex, end < text.endIndex,
                       text[text.index(before: start)] == "`", text[end] == "`" {
                        start = text.index(before: start)
                        end = text.index(after: end)
                    }
                    out.append(Match(range: start..<end, name: hit.name, label: String(text[i..<hit.end])))
                    i = end
                    continue
                }
                i = afterPrefix
                continue
            } else if rest.hasPrefix("[[") {
                let inner = text.index(i, offsetBy: 2)
                if let close = text.range(of: "]]", range: inner..<text.endIndex),
                   !text[inner..<close.lowerBound].contains("\n") {
                    // `[[名字|别名]]`、`[[名字#小节]]` 只取名字；带 `派活/草案/` 前缀的先剥掉
                    let raw = String(text[inner..<close.lowerBound])
                    let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                    let target = parts.first.map(String.init) ?? raw
                    var name = (target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? target)
                        .trimmingCharacters(in: .whitespaces)
                    if name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
                    if name.hasSuffix(".md") { name.removeLast(3) }
                    if nameSet.contains(name) {
                        let label = parts.count == 2 ? String(parts[1]) : name
                        out.append(Match(range: i..<close.upperBound, name: name, label: label))
                    }
                    // 对不上的 `[[…]]` 整个原样留着，里面的路径也不再单独换
                    i = close.upperBound
                    continue
                }
            }
            i = text.index(after: i)
        }
        return out
    }

    /// 文字里提到的草案（按出现顺序、去重），只返回存在的
    public static func referenced(in text: String, drafts: [BoardDraft]) -> [BoardDraft] {
        let byName = Dictionary(drafts.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return matches(in: text, names: Array(byName.keys)).compactMap { m in
            guard seen.insert(m.name).inserted else { return nil }
            return byName[m.name]
        }
    }

    /// 把提到草案的地方换成 Markdown 链接 `[原文](lifeos-draft://open?name=…)`，其余原样
    public static func linkify(_ text: String, drafts: [BoardDraft]) -> String {
        let ms = matches(in: text, names: drafts.map(\.name))
        guard !ms.isEmpty else { return text }
        var out = ""
        var cursor = text.startIndex
        for m in ms {
            out += text[cursor..<m.range.lowerBound]
            if let url = url(for: m.name) {
                let label = m.label.replacingOccurrences(of: "[", with: "［").replacingOccurrences(of: "]", with: "］")
                out += "[\(label)](\(url.absoluteString))"
            } else {
                out += text[m.range]
            }
            cursor = m.range.upperBound
        }
        out += text[cursor...]
        return out
    }
}
