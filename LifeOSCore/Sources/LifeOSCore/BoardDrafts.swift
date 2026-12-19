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

/// 文字里提到草案的地方：`派活/草案/名字` / `派活/草案/名字.md`（可以包在反引号里）、`[[名字]]`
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

    /// 找出所有对得上已有草案的地方。路径后面紧跟的文字也可能是文件名的一部分（文件名里有空格、括号），
    /// 所以不按标点切，而是拿已有草案的名字去比，取最长的那个。
    static func matches(in text: String, names: [String]) -> [Match] {
        let byLength = names.sorted { $0.count > $1.count }
        var out: [Match] = []
        var i = text.startIndex
        while i < text.endIndex {
            let rest = text[i...]
            if rest.hasPrefix(prefix) {
                let afterPrefix = text.index(i, offsetBy: prefix.count)
                if let name = byLength.first(where: { text[afterPrefix...].hasPrefix($0) }) {
                    var end = text.index(afterPrefix, offsetBy: name.count)
                    if text[end...].hasPrefix(".md") { end = text.index(end, offsetBy: 3) }
                    var start = i
                    // 包在一对反引号里时连反引号一起换掉，不然链接会被当成代码
                    if start > text.startIndex, end < text.endIndex,
                       text[text.index(before: start)] == "`", text[end] == "`" {
                        start = text.index(before: start)
                        end = text.index(after: end)
                    }
                    let label = String(text[i..<text.index(afterPrefix, offsetBy: name.count)])
                        + (text[text.index(afterPrefix, offsetBy: name.count)...].hasPrefix(".md") ? ".md" : "")
                    out.append(Match(range: start..<end, name: name, label: label))
                    i = end
                    continue
                }
            } else if rest.hasPrefix("[[") {
                let inner = text.index(i, offsetBy: 2)
                if let close = text.range(of: "]]", range: inner..<text.endIndex) {
                    // `[[名字|别名]]`、`[[名字#小节]]` 只取名字
                    let raw = String(text[inner..<close.lowerBound])
                    let target = raw.split(separator: "|", maxSplits: 1).first.map(String.init) ?? raw
                    let name = (target.split(separator: "#", maxSplits: 1).first.map(String.init) ?? target)
                        .trimmingCharacters(in: .whitespaces)
                    let label = raw.contains("|") ? String(raw.split(separator: "|", maxSplits: 1)[1]) : name
                    let bare = name.hasSuffix(".md") ? String(name.dropLast(3)) : name
                    if names.contains(bare) {
                        out.append(Match(range: i..<close.upperBound, name: bare, label: label))
                        i = close.upperBound
                        continue
                    }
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
