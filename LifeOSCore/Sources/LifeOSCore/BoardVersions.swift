import Foundation

// 看板的“版本”栏（2026-12-19）：每个自家 App 一张卡，`派活/版本/{App名}.md`（`type: app-version`），由总管 agent 写。
// frontmatter：title、version（最新版，GitHub main 上的）、updated、可选 repo / platforms / installed_mac / installed_phone / summary / order；
// 正文 `## 版本记录` 下每版一个 `### v0.6.3 · 2026-12-19`，下面列表是这版的更新，最新的在最上面。
// App 只读；跳过隐藏文件和 Syncthing 冲突副本；文件夹不存在 = 空。

/// 版本号：`主.次.补丁…` 加可选的 `-预发布`（前面可以带 v），整体要符合 `^\d+(\.\d+)*(-.+)?$`，数字只认 ASCII（中文、全角数字不算）。
/// 比较按语义化版本（SemVer）：数字段逐段比（0.10.0 > 0.9.9），段数不同时缺的当 0（1.2 == 1.2.0）；
/// 数字一样时带预发布后缀的比正式版小（1.0.0-beta < 1.0.0），两个都带时按点分开逐段比（数字段按数字、数字段 < 文字段、段少的小）。
public struct VersionNumber: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    /// `-` 后面的预发布后缀（没有为 nil）
    public let prerelease: String?
    /// 原文（去掉前面的 v）
    public let text: String

    public init?(_ raw: String) {
        var t = raw.trimmingCharacters(in: .whitespaces)
        if let f = t.first, f == "v" || f == "V", t.dropFirst().first.map(Self.isDigit) == true { t.removeFirst() }
        let core: Substring
        var pre: String? = nil
        if let dash = t.firstIndex(of: "-") {
            core = t[..<dash]
            let p = t[t.index(after: dash)...]
            guard !p.isEmpty else { return nil }
            pre = String(p)
        } else {
            core = t[...]
        }
        let segs = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !segs.isEmpty, segs.allSatisfy({ !$0.isEmpty && $0.allSatisfy(Self.isDigit) }) else { return nil }
        let parts = segs.compactMap { Int($0) }
        guard parts.count == segs.count else { return nil }
        self.parts = parts
        self.prerelease = pre
        self.text = t
    }

    static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    public var description: String { text }

    public static func == (a: VersionNumber, b: VersionNumber) -> Bool { compare(a, b) == 0 }
    public static func < (a: VersionNumber, b: VersionNumber) -> Bool { compare(a, b) < 0 }

    static func compare(_ a: VersionNumber, _ b: VersionNumber) -> Int {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        switch (a.prerelease, b.prerelease) {
        case (nil, nil): return 0
        case (nil, _): return 1
        case (_, nil): return -1
        case let (pa?, pb?): return comparePrerelease(pa, pb)
        }
    }

    /// SemVer 的预发布比较：按点分段；都是数字按数字比，数字段 < 文字段，文字段按字典序；前面都一样时段少的小
    static func comparePrerelease(_ a: String, _ b: String) -> Int {
        let xs = a.split(separator: ".", omittingEmptySubsequences: false)
        let ys = b.split(separator: ".", omittingEmptySubsequences: false)
        for (x, y) in zip(xs, ys) where x != y {
            let nx = x.allSatisfy(isDigit) ? Int(x) : nil
            let ny = y.allSatisfy(isDigit) ? Int(y) : nil
            switch (nx, ny) {
            case let (n?, m?): if n != m { return n < m ? -1 : 1 }
            case (_?, nil): return -1
            case (nil, _?): return 1
            case (nil, nil): return x < y ? -1 : 1
            }
        }
        return xs.count == ys.count ? 0 : (xs.count < ys.count ? -1 : 1)
    }
}

/// 版本记录里的一版
public struct AppVersionEntry: Equatable, Sendable {
    /// 版本号原文（去掉 v；标题只写了日期时为空）
    public var version: String
    /// 标题里版本号后面的文字（一般是日期），原样
    public var date: String
    /// 这一版下面的顶层列表项（去掉 `- `）
    public var items: [String]

    /// `### v0.6.3 · 2026-12-19` → ("0.6.3", "2026-12-19")；也认 `- 2026-12-19`、`（2026-12-19）`、`：2026-12-19`、只写版本号。
    /// 只写日期的 `### 2026-12-17` → ("", "2026-12-17")。不是 `###`、第一个词既不是版本号也不是日期的返回 nil。
    public static func parseHeading(_ line: String) -> (version: String, date: String)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("### ") else { return nil }
        let rest = t.dropFirst(4).trimmingCharacters(in: .whitespaces)
        let token = String(rest.prefix { !$0.isWhitespace && !"·（(|—,，:：".contains($0) })
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·-—|:：,，（）()"))
        // 日期在前：`2026-12-17` 也长得像“2026 加预发布后缀”，先当日期认
        if isDate(token) {
            return ("", rest.trimmingCharacters(in: separators))
        }
        guard let v = VersionNumber(token) else { return nil }
        let date = rest.dropFirst(token.count).trimmingCharacters(in: separators)
        return (v.text, date)
    }

    /// `YYYY-MM-DD`（ASCII 数字）
    static func isDate(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.map(\.count) == [4, 2, 2]
            && parts.allSatisfy { $0.allSatisfy(VersionNumber.isDigit) }
    }
}

public struct AppVersionCard: Identifiable, Equatable, Sendable {
    public var id: String { fileURL.path }
    public var fileURL: URL
    public var title: String
    /// 最新版本号原文（可能为空）
    public var version: String
    public var updated: String
    public var repo: String
    public var platforms: String
    public var installedMac: String
    public var installedPhone: String
    public var summary: String
    public var order: Int?
    /// 版本记录（文件里的顺序，最新的在上）
    public var entries: [AppVersionEntry]
    public var body: String

    public static func parse(text: String, fileURL: URL) -> AppVersionCard? {
        let doc = Frontmatter.parse(DraftLinks.normalizeNewlines(text))
        let f = doc.fields
        guard f["type"] == "app-version" else { return nil }
        func field(_ k: String) -> String { (f[k] ?? "").trimmingCharacters(in: .whitespaces) }
        var version = field("version")
        // 只有 v 后面跟数字时才去掉 v（`very` 之类原样）
        if let f = version.first, f == "v" || f == "V", version.dropFirst().first.map(VersionNumber.isDigit) == true { version.removeFirst() }
        return AppVersionCard(
            fileURL: fileURL,
            title: field("title").isEmpty ? fileURL.deletingPathExtension().lastPathComponent : field("title"),
            version: version,
            updated: field("updated"),
            repo: field("repo"),
            platforms: field("platforms"),
            installedMac: field("installed_mac"),
            installedPhone: field("installed_phone"),
            summary: field("summary"),
            order: Int(field("order")),
            entries: entries(in: doc.body),
            body: doc.body.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// `## 版本记录` 一节里的每版（没有这一节就看整篇正文的 `###`）
    static func entries(in body: String) -> [AppVersionEntry] {
        let lines = body.components(separatedBy: "\n")
        var scope = lines
        if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## 版本记录" }) {
            let after = lines[(start + 1)...]
            let end = after.firstIndex { l in
                let t = l.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("## ") || t == "##" || (t.hasPrefix("# ") && !t.hasPrefix("##"))
            } ?? lines.endIndex
            scope = Array(lines[(start + 1)..<end])
        }
        var out: [AppVersionEntry] = []
        for line in scope {
            if let h = AppVersionEntry.parseHeading(line) {
                out.append(AppVersionEntry(version: h.version, date: h.date, items: []))
            } else if !out.isEmpty, line.hasPrefix("- ") || line.hasPrefix("* ") {
                // 只算顶层列表项（行首没有缩进）
                let item = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty { out[out.count - 1].items.append(item) }
            }
        }
        return out
    }

    /// 最新那一版：版本记录里和 `version` 对上的那条，对不上就取最上面一条
    public var latestEntry: AppVersionEntry? {
        if let v = VersionNumber(version), let hit = entries.first(where: { VersionNumber($0.version) == v }) { return hit }
        return entries.first
    }

    /// 卡片上显示的版本号：frontmatter 的 version，没写就用最上面那条记录里第一个写了版本号的
    public var displayVersion: String { version.isEmpty ? (entries.first { !$0.version.isEmpty }?.version ?? "") : version }

    /// 界面上显示的版本：认得出的版本号前面加 v，认不出的（比如“未定版本”）原样，没有就空
    public var versionLabel: String {
        let v = displayVersion
        return VersionNumber(v) != nil ? "v" + v : v
    }

    /// 卡片上显示的日期：最新那一版标题里的日期，没有就用 updated
    public var displayDate: String {
        if let d = latestEntry?.date, !d.isEmpty { return d }
        return updated
    }

    /// 最新那一版的前几条更新
    public func topUpdates(_ n: Int = 3) -> [String] { Array((latestEntry?.items ?? []).prefix(n)) }

    /// 装的比最新版旧的设备：(设备名, 装的版本)。没写、写的认不出、不比最新旧的都不算
    public var outdatedInstalls: [(device: String, installed: String)] {
        guard let latest = VersionNumber(displayVersion) else { return [] }
        return [("Mac", installedMac), ("手机", installedPhone)].compactMap { device, raw in
            guard let v = VersionNumber(raw), v < latest else { return nil }
            return (device, v.text)
        }
    }

    /// order（没写的排后面）→ 标题
    public static func sorted(_ list: [AppVersionCard]) -> [AppVersionCard] {
        list.sorted { ($0.order ?? Int.max, $0.title) < ($1.order ?? Int.max, $1.title) }
    }
}

extension BoardStore {
    public var versionsDir: URL { vault.appendingPathComponent("派活/版本") }

    /// 所有 App 的版本卡（按 order、标题排好）
    public func loadVersions() -> [AppVersionCard] {
        AppVersionCard.sorted(Self.markdownFiles(in: versionsDir).compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).flatMap { AppVersionCard.parse(text: $0, fileURL: url) }
        })
    }
}
