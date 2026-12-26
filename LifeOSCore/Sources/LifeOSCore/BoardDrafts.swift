import Foundation

// 看板的“草案”栏（2026-12-19）：给用户看、改、拍板的规格 / 方案 / 调研报告，固定放 `派活/草案/*.md`，由总管 agent 写。
// App 只读：列出来、打开看全文；项目卡（和草案正文）里**标准 Markdown 链接** `[标题](派活/草案/xxx.md)` 点了在 App 里打开。
// 不猜自由文本里的路径，也不认 `[[…]]`（12-19 定：写法由总管约束，见 AGENTS.md）。
// 跳过隐藏文件和 Syncthing 冲突副本；文件夹不存在 = 空。
// 2026-12-20 起也认 `派活/资料/…`（会议记录、调研笔记等参考资料，可以在子文件夹里），点了同样在 App 里打开（`DraftLinks.referencePath`）。

public struct BoardDraft: Identifiable, Equatable, Sendable {
    /// 文件名去掉 .md（标准链接的目标按它对）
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

    public var referencesDir: URL { vault.appendingPathComponent(DraftLinks.referencePrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) }

    /// 读 `派活/资料/` 下的一份资料（`relativePath` 是 vault 里的相对路径，比如 `派活/资料/甘特图提案/第一期规格.md`）。
    /// 路径不安全（`..`、隐藏文件夹、绝对路径）、解开软链接后跑出 `派活/资料/`、不是普通 .md 文件、冲突副本，都返回 nil。
    public func loadReference(_ relativePath: String) -> BoardDraft? {
        guard DraftLinks.isSafeReferencePath(relativePath) else { return nil }
        let url = vault.appendingPathComponent(relativePath)
        let base = referencesDir.standardizedFileURL.resolvingSymlinksInPath().path
        let real = url.standardizedFileURL.resolvingSymlinksInPath()
        guard real.path.hasPrefix(base + "/"), !DispatchStore.isConflictCopy(real),
              let v = try? real.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
              v.isRegularFile == true,
              let text = try? String(contentsOf: real, encoding: .utf8) else { return nil }
        return BoardDraft.parse(text: text, fileURL: url, modified: v.contentModificationDate ?? .distantPast)
    }
}

/// 草案链接（2026-12-19 定稿）：只认标准 Markdown 链接 `[标题](派活/草案/文件名.md)`，不在自由文本里猜路径、不认 `[[…]]`。
/// 目标带不带 `.md` 都行，可以写成 `<…>`（路径里有空格时），可以有中文、括号，也可以是百分号编码过的。
/// 正文原样交给渲染器；渲染器入口用 `rewriteTargets` 只把这类链接的**目标**换成 `lifeos-draft://open?name=…`（不然中文、空格、括号的相对路径点不了），
/// 看板用 `openURL` 拦下来在 App 里打开草案。代码块和行内代码里的链接不算。
public enum DraftLinks {
    public static let prefix = "派活/草案/"
    /// 参考资料（2026-12-20）：可以有子文件夹
    public static let referencePrefix = "派活/资料/"
    /// 长文（v0.5.0）：和草案一样，一层，不认子文件夹
    public static let articlePrefix = "派活/长文/"
    public static let scheme = "lifeos-draft"

    /// 点开某份草案用的链接（`lifeos-draft://open?name=…`）
    public static func url(for name: String) -> URL? { url(name, key: "name") }

    /// 点开某篇长文用的链接（`lifeos-draft://open?article=…`）
    public static func url(forArticle name: String) -> URL? { url(name, key: "article") }

    /// 从链接里取回长文名；不是长文链接返回 nil
    public static func articleName(from url: URL) -> String? {
        guard url.scheme == scheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return c.queryItems?.first(where: { $0.name == "article" })?.value
    }

    private static func url(_ name: String, key: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "open"
        // 只留字母数字不编码：括号、空格都编掉，放进 Markdown 链接 `(…)` 里不会断
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")) else { return nil }
        c.percentEncodedQuery = key + "=" + encoded
        return c.url
    }

    /// 从链接里取回草案名；不是草案链接返回 nil
    public static func name(from url: URL) -> String? {
        guard url.scheme == scheme,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        return c.queryItems?.first(where: { $0.name == "name" })?.value
    }

    /// 点开某份资料用的链接（`lifeos-draft://open?path=…`，path 是 vault 里的相对路径，带 .md）
    public static func url(forReference path: String) -> URL? {
        guard isSafeReferencePath(path) else { return nil }
        var c = URLComponents()
        c.scheme = scheme
        c.host = "open"
        guard let encoded = path.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")) else { return nil }
        c.percentEncodedQuery = "path=" + encoded
        return c.url
    }

    /// 从链接里取回资料的相对路径；不是资料链接、或路径不安全返回 nil
    public static func referencePath(from url: URL) -> String? {
        guard url.scheme == scheme,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let p = c.queryItems?.first(where: { $0.name == "path" })?.value,
              isSafeReferencePath(p) else { return nil }
        return p
    }

    /// 链接目标去掉 title、尖括号、`./`、`#小节`、`?参数`，再百分号解码
    static func cleanTarget(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        // 去掉链接 title：`x.md "标题"`、`x.md '标题'`、`x.md (标题)`、`<x.md> "标题"`
        if let r = t.range(of: #"\s+("[^"]*"|'[^']*'|\([^)]*\))$"#, options: .regularExpression) { t.removeSubrange(r) }
        if t.hasPrefix("<"), t.hasSuffix(">") { t = String(t.dropFirst().dropLast()) }
        if t.hasPrefix("./") { t.removeFirst(2) }
        // `#小节`、`?参数` 不是文件名的一部分（解码前截，`%23` 仍算名字里的字）
        if let cut = t.firstIndex(where: { $0 == "#" || $0 == "?" }) { t = String(t[..<cut]) }
        if let decoded = t.removingPercentEncoding { t = decoded }
        return t
    }

    /// 链接目标 → 资料的相对路径（补上 .md）：`派活/资料/x.md`、`派活/资料/子文件夹/x`、`<…>`、百分号编码过的都认；
    /// 不在 `派活/资料/` 下面或路径不安全的返回 nil
    public static func referencePath(fromTarget raw: String) -> String? {
        var t = cleanTarget(raw)
        guard t.hasPrefix(referencePrefix) else { return nil }
        if !t.hasSuffix(".md") { t += ".md" }
        return isSafeReferencePath(t) ? t : nil
    }

    /// 路径安全：以 `派活/资料/` 开头，每一段都不能是空的、`.`、`..` 或以 `.` 开头（隐藏），不能有反斜杠、控制字符，以 .md 结尾
    public static func isSafeReferencePath(_ path: String) -> Bool {
        guard path.hasPrefix(referencePrefix), path.hasSuffix(".md"),
              !path.contains("\\"), !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        let parts = path.dropFirst(referencePrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { p in !p.isEmpty && !p.hasPrefix(".") && p != ".md" }
    }

    /// 链接目标 → 草案名：`派活/草案/名字(.md)`、`<派活/草案/名字.md>`、百分号编码过的都认；
    /// 不在 `派活/草案/` 下面、或在它的子文件夹里的返回 nil
    public static func draftName(fromTarget raw: String) -> String? { fileName(fromTarget: raw, under: prefix) }

    /// 链接目标 → 长文名，规则同草案
    public static func articleName(fromTarget raw: String) -> String? { fileName(fromTarget: raw, under: articlePrefix) }

    private static func fileName(fromTarget raw: String, under prefix: String) -> String? {
        let t = cleanTarget(raw)
        guard t.hasPrefix(prefix) else { return nil }
        var name = String(t.dropFirst(prefix.count))
        if name.hasSuffix(".md") { name.removeLast(3) }
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return name
    }

    /// 一处标准链接 `[文字](目标)` 的目标：在原文里的范围（`(` 和 `)` 之间）
    struct Target {
        var range: Range<String.Index>
        var raw: String
    }

    /// 文字里所有标准链接的目标（成对 ``` 代码块、行内代码里的不算）。
    /// 目标按圆括号平衡找到对应的 `)`（路径里可以有括号）；写成 `<…>` 的找到 `>` 为止（可以有空格）。只在同一行里找。
    static func linkTargets(in text: String) -> [Target] {
        let lines = text.components(separatedBy: "\n")
        let fenced = Set(MarkdownScan.fencedBlocks(lines).flatMap { Array($0.open...$0.close) })
        var out: [Target] = []
        var lineStart = text.startIndex
        for (n, line) in lines.enumerated() {
            let lineEnd = text.index(lineStart, offsetBy: line.count)
            defer { lineStart = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd }
            guard !fenced.contains(n), line.contains("](") else { continue }
            out += targets(inLine: text, lineStart..<lineEnd)
        }
        return out
    }

    /// 一行里的链接目标。圆括号先用栈一遍配好对、`>` 的位置先记下，所以整体线性（很多没配上的 `](` 也不慢）
    private static func targets(inLine text: String, _ r: Range<String.Index>) -> [Target] {
        var idx: [String.Index] = []
        var chars: [Character] = []
        var i = r.lowerBound
        while i < r.upperBound { idx.append(i); chars.append(text[i]); i = text.index(after: i) }
        let n = chars.count
        func at(_ k: Int) -> String.Index { k < n ? idx[k] : r.upperBound }
        // 行内代码里的不算
        var inCode = [Bool](repeating: false, count: n)
        var codeI = 0
        let code = MarkdownScan.inlineCodeSpans(in: text[r])
        for k in 0..<n {
            while codeI < code.count, code[codeI].upperBound <= idx[k] { codeI += 1 }
            inCode[k] = codeI < code.count && code[codeI].contains(idx[k])
        }
        var closeOf = [Int](repeating: -1, count: n)
        var stack: [Int] = []
        for k in 0..<n where !inCode[k] {
            if chars[k] == "(" { stack.append(k) }
            else if chars[k] == ")", let o = stack.popLast() { closeOf[o] = k }
        }
        var nextGT = [Int](repeating: -1, count: n + 1)
        var last = -1
        for k in stride(from: n - 1, through: 0, by: -1) {
            if chars[k] == ">" { last = k }
            nextGT[k] = last
        }
        var out: [Target] = []
        var k = 0
        while k + 1 < n {
            guard !inCode[k], chars[k] == "]", chars[k + 1] == "(" else { k += 1; continue }
            let open = k + 2
            var end = -1
            if open < n, chars[open] == "<" {
                let gt = nextGT[open]
                if gt >= 0, gt + 1 < n, chars[gt + 1] == ")" { end = gt + 1 }
            } else {
                end = closeOf[k + 1]
            }
            if end >= 0 {
                out.append(Target(range: at(open)..<at(end), raw: String(text[at(open)..<at(end)])))
                k = end + 1
            } else {
                k = open
            }
        }
        return out
    }

    /// 文字里用标准链接提到的草案（按出现顺序、去重），只返回存在的
    public static func referenced(in text: String, drafts: [BoardDraft]) -> [BoardDraft] {
        let byName = Dictionary(drafts.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return linkTargets(in: normalizeNewlines(text)).compactMap { t in
            guard let name = draftName(fromTarget: t.raw), seen.insert(name).inserted else { return nil }
            return byName[name]
        }
    }

    /// 一个链接目标在 App 里打开用的 URL：草案 → `?name=`，资料 → `?path=`；都不是返回 nil
    static func appURL(forTarget raw: String) -> URL? {
        if let name = draftName(fromTarget: raw) { return url(for: name) }
        if let name = articleName(fromTarget: raw) { return url(forArticle: name) }
        if let path = referencePath(fromTarget: raw) { return url(forReference: path) }
        return nil
    }

    /// 渲染前用：只把指向草案（和 `派活/资料/`）的链接**目标**换成 `lifeos-draft://open?…`，链接文字和其他内容一个字不动。
    /// 不管草案在不在都换（点了由看板决定打开还是提示“没找到”）；其他链接原样。
    public static func rewriteTargets(_ text: String) -> String {
        let text = normalizeNewlines(text)
        let targets = linkTargets(in: text).filter { appURL(forTarget: $0.raw) != nil }
        guard !targets.isEmpty else { return text }
        var out = ""
        var cursor = text.startIndex
        for t in targets {
            guard let url = appURL(forTarget: t.raw) else { continue }
            out += text[cursor..<t.range.lowerBound]
            out += url.absoluteString
            cursor = t.range.upperBound
        }
        out += text[cursor...]
        return out
    }

    /// 统一换行（`\r\n` / `\r` → `\n`）
    static func normalizeNewlines(_ s: String) -> String {
        // `\r\n` 在 Swift 里是一个字符，所以按 Unicode 标量看有没有 `\r`
        s.unicodeScalars.contains("\r") ? s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") : s
    }
}
