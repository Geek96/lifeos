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
        let doc = Frontmatter.parse(DraftLinks.normalizeNewlines(text))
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

    /// 文件名里常见、不算分隔的字符：`a-v2`、`a_old`、`a/附件`、`a+b`、`a~1` 都不是草案 a
    static let nameJoiners: Set<Character> = ["-", "_", "/", "+", "~"]

    /// 会出现在文件名里的字符（字母、数字、`-`、`_`）：`.` 后面跟着它就是扩展名（`a.txt`），不算边界
    static func isFileNameChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "-" || c == "_"
    }

    /// `text[i]` 是不是名字后面的边界：文本结束、空白、反引号、标点或符号；
    /// 但 `-` `_` `/` `+` `~` 不算，`.` 只有后面是结尾、空白或非文件名字符时才算（`a.` 算，`a.txt` 不算）
    static func isBoundary(in text: String, at i: String.Index) -> Bool {
        guard i < text.endIndex else { return true }
        let c = text[i]
        if c.isWhitespace || c == "`" { return true }
        if nameJoiners.contains(c) { return false }
        if c == "." {
            let next = text.index(after: i)
            return next == text.endIndex || text[next].isWhitespace || !isFileNameChar(text[next])
        }
        return c.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) || CharacterSet.symbols.contains($0) }
    }

    /// `afterPrefix` 开始对上哪个草案名：从长到短试，名字后面（或 `.md` 后面）得是边界。返回名字和整段路径的结尾
    static func matchName(in text: String, at afterPrefix: String.Index, byLength: [String]) -> (name: String, end: String.Index, hasMD: Bool)? {
        for name in byLength where text[afterPrefix...].hasPrefix(name) {
            let nameEnd = text.index(afterPrefix, offsetBy: name.count)
            if text[nameEnd...].hasPrefix(".md") {
                let mdEnd = text.index(nameEnd, offsetBy: 3)
                if isBoundary(in: text, at: mdEnd) { return (name, mdEnd, true) }
                continue   // `.mdx`、`.md.bak` 之类：这个名字不算
            }
            if isBoundary(in: text, at: nameEnd) { return (name, nameEnd, false) }
        }
        return nil
    }

    /// 不该动的地方：成对 ``` 代码块（连围栏行）、行内代码、已有的链接（`[文字](目标)` 整个、`[文字][引用]`、`<自动链接>`、`[引用]: …` 定义行）。
    /// 例外：只有一对反引号、里面正好是一个草案路径、又不在已有链接里的（`` `派活/草案/a.md` ``）不跳过，换成链接时连反引号一起换。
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
        for (n, r) in lineRanges.enumerated() where !inFence.contains(n) {
            // 引用定义 `[x]: 目标` 整行不动
            if isReferenceDefinition(lines[n]) { out.append(r); continue }
            let spans = MarkdownScan.inlineCodeSpans(in: text[r])
            let links = linkRanges(in: text, line: r, codeSpans: spans)
            out += links
            for span in spans where !(isBarePath(text[span], names: names) && !links.contains(where: { $0.overlaps(span) })) {
                out.append(span)
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// `[x]: …`（行首最多 3 个空格）
    static func isReferenceDefinition(_ line: String) -> Bool {
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 3 else { return false }
        let t = line.dropFirst(indent)
        guard t.first == "[", !t.hasPrefix("[["), let close = t.firstIndex(of: "]") else { return false }
        return t[t.index(after: close)...].hasPrefix(":") && close > t.index(after: t.startIndex)
    }

    /// 一行里已有的链接范围：`[文字](目标)`、`[文字][引用]`（方括号按平衡配对，跳过行内代码和 `\[`）、`<不含空格的自动链接>`。
    /// 用栈一遍扫完，不会因为很多没配上的括号变成平方级。
    static func linkRanges(in text: String, line: Range<String.Index>, codeSpans: [Range<String.Index>]) -> [Range<String.Index>] {
        var idx: [String.Index] = []
        var chars: [Character] = []
        var inCode: [Bool] = []
        var spanI = 0
        var i = line.lowerBound
        while i < line.upperBound {
            while spanI < codeSpans.count, codeSpans[spanI].upperBound <= i { spanI += 1 }
            inCode.append(spanI < codeSpans.count && codeSpans[spanI].contains(i))
            idx.append(i)
            chars.append(text[i])
            i = text.index(after: i)
        }
        let n = chars.count
        func indexAt(_ k: Int) -> String.Index { k < n ? idx[k] : line.upperBound }
        // 方括号和圆括号各自配对（被 `\` 转义的、在行内代码里的不算）
        var closeOfBracket = [Int: Int](), closeOfParen = [Int: Int]()
        var bracketStack: [Int] = [], parenStack: [Int] = []
        for k in 0..<n where !inCode[k] && !(k > 0 && chars[k - 1] == "\\") {
            switch chars[k] {
            case "[": bracketStack.append(k)
            case "]": if let o = bracketStack.popLast() { closeOfBracket[o] = k }
            case "(": parenStack.append(k)
            case ")": if let o = parenStack.popLast() { closeOfParen[o] = k }
            default: break
            }
        }
        var out: [Range<String.Index>] = []
        var k = 0
        while k < n {
            if inCode[k] { k += 1; continue }
            if chars[k] == "[", !(k > 0 && chars[k - 1] == "["), !(k + 1 < n && chars[k + 1] == "["),
               let close = closeOfBracket[k], close + 1 < n {
                let after = close + 1
                if chars[after] == "(", let pc = closeOfParen[after] {
                    out.append(indexAt(k)..<indexAt(pc + 1)); k = pc + 1; continue
                }
                if chars[after] == "[", let rc = closeOfBracket[after] {
                    out.append(indexAt(k)..<indexAt(rc + 1)); k = rc + 1; continue
                }
            }
            if chars[k] == "<" {
                // `<…>` 中间没有空白、有 `:` 或 `/` 才当自动链接
                var e = k + 1
                while e < n, chars[e] != ">", !chars[e].isWhitespace, chars[e] != "<" { e += 1 }
                if e < n, chars[e] == ">", e > k + 1, chars[(k + 1)..<e].contains(where: { $0 == ":" || $0 == "/" }) {
                    out.append(indexAt(k)..<indexAt(e + 1)); k = e + 1; continue
                }
            }
            k += 1
        }
        return out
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

    /// 统一换行（`\r\n` / `\r` → `\n`）
    static func normalizeNewlines(_ s: String) -> String {
        // `\r\n` 在 Swift 里是一个字符，所以按 Unicode 标量看有没有 `\r`
        s.unicodeScalars.contains("\r") ? s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : s
    }

    /// 找出所有对得上已有草案的地方。路径后面紧跟的文字也可能是文件名的一部分（文件名里有空格、括号），
    /// 所以不按标点切，而是拿已有草案的名字从长到短去比，名字后面得是边界。
    /// 跳过：代码块和行内代码、已有链接（含文字部分）、前面紧挨着 `](` / `](<` 的。`text` 要先统一成 `\n` 换行。
    static func matches(in text: String, names: [String]) -> [Match] {
        let byLength = names.sorted { $0.count > $1.count }
        let nameSet = Set(names)
        let skips = protectedRanges(in: text, names: nameSet)
        // 每个 `]]` 和换行的位置，按顺序；找 `[[` 的闭合时只往后挪指针（整体线性）
        var closers: [String.Index] = []
        var newlines: [String.Index] = []
        do {
            var j = text.startIndex
            while j < text.endIndex {
                let c = text[j]
                if c == "\n" { newlines.append(j) }
                let next = text.index(after: j)
                if c == "]", next < text.endIndex, text[next] == "]" { closers.append(j) }
                j = next
            }
        }
        var closerI = 0, newlineI = 0
        var skipIndex = 0
        var out: [Match] = []
        var i = text.startIndex
        while i < text.endIndex {
            // 跳过代码、已有链接
            while skipIndex < skips.count, skips[skipIndex].upperBound <= i { skipIndex += 1 }
            if skipIndex < skips.count, skips[skipIndex].contains(i) {
                i = skips[skipIndex].upperBound
                continue
            }
            let rest = text[i...]
            if rest.hasPrefix(prefix) {
                let before = text[..<i]
                let isLinkTarget = before.hasSuffix("](") || before.hasSuffix("](<")
                let afterPrefix = text.index(i, offsetBy: prefix.count)
                if !isLinkTarget, let hit = matchName(in: text, at: afterPrefix, byLength: byLength) {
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
                while closerI < closers.count, closers[closerI] < inner { closerI += 1 }
                while newlineI < newlines.count, newlines[newlineI] < i { newlineI += 1 }
                let lineEnd = newlineI < newlines.count ? newlines[newlineI] : text.endIndex
                // 只在这一行里找 `]]`
                if closerI < closers.count, closers[closerI] < lineEnd {
                    let closeLower = closers[closerI]
                    let closeUpper = text.index(closeLower, offsetBy: 2)
                    // `[[名字|别名]]`、`[[名字#小节]]` 只取名字；带 `派活/草案/` 前缀的先剥掉
                    let raw = String(text[inner..<closeLower])
                    let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                    let target = parts.first.map(String.init) ?? raw
                    var name = (target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? target)
                        .trimmingCharacters(in: .whitespaces)
                    if name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
                    if name.hasSuffix(".md") { name.removeLast(3) }
                    if nameSet.contains(name) {
                        let alias = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
                        out.append(Match(range: i..<closeUpper, name: name, label: alias.isEmpty ? name : alias))
                    }
                    // 对不上的 `[[…]]` 整个原样留着，里面的路径也不再单独换
                    i = closeUpper
                    continue
                }
                i = inner
                continue
            }
            i = text.index(after: i)
        }
        return out
    }

    /// 文字里提到的草案（按出现顺序、去重），只返回存在的
    public static func referenced(in text: String, drafts: [BoardDraft]) -> [BoardDraft] {
        let byName = Dictionary(drafts.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return matches(in: normalizeNewlines(text), names: Array(byName.keys)).compactMap { m in
            guard seen.insert(m.name).inserted else { return nil }
            return byName[m.name]
        }
    }

    /// 把提到草案的地方换成 Markdown 链接 `[原文](lifeos-draft://open?name=…)`，其余原样（换行统一成 `\n`）
    public static func linkify(_ text: String, drafts: [BoardDraft]) -> String {
        let text = normalizeNewlines(text)
        let ms = matches(in: text, names: drafts.map(\.name))
        guard !ms.isEmpty else { return text }
        var out = ""
        var cursor = text.startIndex
        for m in ms {
            out += text[cursor..<m.range.lowerBound]
            if let url = url(for: m.name) {
                // 显示文字里的 `\` 转义，方括号换成全角，免得把链接语法弄断
                let label = m.label.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "[", with: "［").replacingOccurrences(of: "]", with: "］")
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
