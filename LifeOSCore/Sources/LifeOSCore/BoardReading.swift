import Foundation

// 看板的“阅读”（v0.5.0）：`派活/草案/`（要你定的）和 `派活/长文/`（总结、调研、讲解）合在一起读。
// 分类：frontmatter `kind: 要你定 / 只看看`；没写时草案算“要你定”（status 是已看过 / 已通过 / 参考等的算“只看看”），长文算“只看看”。
// “读过”只记在本机（`ReadingMarks`，界面存 UserDefaults），不写 vault。

public enum ReadingKind: String, CaseIterable, Sendable {
    case decide = "要你定"
    case browse = "只看看"
}

public struct BoardArticle: Identifiable, Equatable, Sendable {
    public enum Source: String, Sendable { case draft = "草案", article = "长文" }

    /// `草案/文件名`、`长文/文件名`
    public var id: String { "\(source.rawValue)/\(doc.name)" }
    public var source: Source
    public var doc: BoardDraft
    public var kind: ReadingKind
    public var project: String
    public var minutes: Int
    /// 内容的指纹；改过以后“读过”自动失效
    public var fingerprint: String

    public static func make(_ doc: BoardDraft, source: Source, fields: [String: String]) -> BoardArticle {
        let kind: ReadingKind
        if let k = ReadingKind(rawValue: (fields["kind"] ?? "").trimmingCharacters(in: .whitespaces)) { kind = k }
        else if source == .draft {
            kind = ["已看过", "已通过", "已被替代", "参考", "底稿", "以后再定"].contains(doc.status) ? .browse : .decide
        } else { kind = .browse }
        return BoardArticle(source: source, doc: doc, kind: kind, project: (fields["project"] ?? "").trimmingCharacters(in: .whitespaces),
                            minutes: readingMinutes(doc.body), fingerprint: fingerprint(doc.title + "\n" + doc.body))
    }

    /// 大概几分钟读完：汉字一分钟 400 个，英文和数字按词一分钟 200 个；链接目标、图片不算。至少 1 分钟
    public static func readingMinutes(_ body: String) -> Int {
        var han = 0, words = 0
        for line in DraftLinks.normalizeNewlines(body).components(separatedBy: "\n") {
            if MarkdownImage.parse(line) != nil { continue }
            var inWord = false
            for u in PlainText.strip(line).unicodeScalars {
                let v = u.value
                if (0x3400...0x9FFF).contains(v) || (0x20000...0x3FFFF).contains(v) || (0x3040...0x30FF).contains(v) { han += 1; inWord = false }
                else if CharacterSet.alphanumerics.contains(u) { if !inWord { words += 1; inWord = true } }
                else { inWord = false }
            }
        }
        return max(1, Int((Double(han) / 400 + Double(words) / 200).rounded()))
    }

    /// FNV-1a，换设备、重启都一样
    static func fingerprint(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}

/// 本机的“读过”：id → 读的时候的指纹
public struct ReadingMarks: Equatable, Sendable {
    public var read: [String: String]
    public init(_ read: [String: String] = [:]) { self.read = read }

    public func isRead(_ a: BoardArticle) -> Bool { read[a.id] == a.fingerprint }
    /// 读过以后内容又改了
    public func changedSinceRead(_ a: BoardArticle) -> Bool { read[a.id].map { $0 != a.fingerprint } ?? false }
    public mutating func set(_ a: BoardArticle, read on: Bool) { read[a.id] = on ? a.fingerprint : nil }
}

/// 单独一行的图片：`![说明](路径)`、`![说明](<有空格的路径>)`
public struct MarkdownImage: Equatable, Sendable {
    public var alt: String
    public var target: String

    public static func parse(_ line: String) -> MarkdownImage? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("!["), t.hasSuffix(")"),
              let link = DraftLinks.linkTargets(in: t).first,
              t.index(after: link.range.upperBound) == t.endIndex else { return nil }
        let alt = t[t.index(t.startIndex, offsetBy: 2)..<t.index(link.range.lowerBound, offsetBy: -2)]
        let target = DraftLinks.cleanTarget(link.raw)
        return target.isEmpty ? nil : MarkdownImage(alt: String(alt), target: target)
    }

    /// 图片在哪：先按文档所在文件夹找，再按 vault 根找。解开软链接后必须还在 vault 里、是普通图片文件，否则 nil（网络图片也是 nil）
    public static func resolve(_ target: String, document: URL, vault: URL) -> URL? {
        guard !target.contains("://"), !target.hasPrefix("/"), !target.hasPrefix("~") else { return nil }
        let root = vault.standardizedFileURL.resolvingSymlinksInPath().path
        for base in [document.deletingLastPathComponent(), vault] {
            let url = base.appendingPathComponent(target).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root + "/"),
                  ["png", "jpg", "jpeg", "heic", "gif", "webp"].contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            return url
        }
        return nil
    }
}

extension BoardStore {
    public var articlesDir: URL { vault.appendingPathComponent("派活/长文") }

    /// 草案和长文，改得新的在前
    public func loadArticles() -> [BoardArticle] {
        let all = [(draftsDir, BoardArticle.Source.draft), (articlesDir, .article)].flatMap { dir, source in
            Self.markdownFiles(in: dir).compactMap { url -> BoardArticle? in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return BoardArticle.make(BoardDraft.parse(text: text, fileURL: url, modified: modified), source: source,
                                         fields: Frontmatter.parse(DraftLinks.normalizeNewlines(text)).fields)
            }
        }
        return all.sorted { $0.doc.modified != $1.doc.modified ? $0.doc.modified > $1.doc.modified : $0.id < $1.id }
    }
}
