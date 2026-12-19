import SwiftUI
import LifeOSCore

/// 正文显示：普通行按行内 Markdown 渲染（标题加粗、列表加圆点），`| … |` 表格画成真正的表格，``` 围起来的画成等宽代码块。
/// `largeHeadings` 打开时（读长文档用，比如看板的草案）`#` 标题单独成块、按级别放大。
/// 文字里的 Markdown 链接能点，点了走环境里的 `openURL`。指向 `派活/草案/` 的标准链接在这里（入口处）把目标换成 `lifeos-draft://`，
/// 只改链接目标、不碰其他文字（`DraftLinks.rewriteTargets`），看板用 `openURL` 拦下来打开草案。
struct MarkdownBlocks: View {
    let text: String
    var largeHeadings = false

    enum Block {
        case text(String)
        case table(MarkdownTable.Table)
        case heading(Int, String)
        case code(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(Array(Self.split(DraftLinks.rewriteTargets(text), headings: largeHeadings).enumerated()), id: \.offset) { i, block in
                switch block {
                case .text(let s): Text(Self.inline(s)).textSelection(.enabled)
                case .table(let t): MarkdownTableView(table: t)
                case .heading(let level, let s):
                    Text(Self.inline(s))
                        .font(Self.headingFont(level))
                        .padding(.top, i == 0 ? 0 : (level <= 2 ? Theme.Space.m : Theme.Space.xs))
                        .textSelection(.enabled)
                case .code(let s):
                    // 不套横向滚动：手机 List 里和离屏截图都画得出来，长行自动折行
                    Text(s).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Theme.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
                }
            }
        }
    }

    static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .title2.bold()
        case 2: .title3.bold()
        default: .headline
        }
    }

    /// 连续的 `|` 行是一张表（第二行得是分隔行），``` 之间原样当代码，其余按段落归在一起；
    /// `headings` 时 `#` 开头的行单独成标题块
    static func split(_ text: String, headings: Bool = false) -> [Block] {
        var out: [Block] = []
        var prose: [String] = []
        var rows: [String] = []
        var code: [String]? = nil
        let lines = text.components(separatedBy: "\n")
        // 只认成对的 ```：只剩一个没闭合的当普通文字（不然后面整篇都变成代码）
        let fences = MarkdownScan.fencedBlocks(lines)
        let opens = Set(fences.map(\.open))
        let closes = Set(fences.map(\.close))
        func flushProse() {
            let s = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !s.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.text(s)) }
            prose = []
        }
        func flushRows() {
            guard !rows.isEmpty else { return }
            if let t = MarkdownTable.tables(in: rows.joined(separator: "\n")).first {
                flushProse()
                out.append(.table(t))
            } else {
                prose += rows
            }
            rows = []
        }
        for (n, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if var body = code {
                if closes.contains(n) {
                    out.append(.code(body.joined(separator: "\n")))
                    code = nil
                } else {
                    body.append(line)
                    code = body
                }
                continue
            }
            if opens.contains(n) {
                flushRows()
                flushProse()
                code = []
            } else if t.hasPrefix("|") {
                rows.append(line)
            } else if headings, t.hasPrefix("#"), let h = heading(t) {
                flushRows()
                flushProse()
                out.append(.heading(h.0, h.1))
            } else {
                flushRows()
                prose.append(line)
            }
        }
        flushRows()
        flushProse()
        return out
    }

    /// `## 标题` → (2, "标题")；`#标签` 这种不算
    static func heading(_ t: String) -> (Int, String)? {
        let level = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let rest = t.dropFirst(level)
        guard rest.first == " " else { return nil }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    static func inline(_ s: String) -> AttributedString {
        let lines = s.components(separatedBy: "\n").map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            // 嵌套列表保留缩进（tab 按 4 个空格算，显示时每 2 格缩进两个空格）
            let indent = String(repeating: "  ", count: MarkdownScan.indentWidth(line) / 2)
            if t.hasPrefix("#") { return "**" + t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces) + "**" }
            if t.hasPrefix("- ") || t.hasPrefix("* ") { return indent + "• " + t.dropFirst(2) }
            if t.hasPrefix("> ") { return "_" + t.dropFirst(2) + "_" }
            return line
        }
        let text = lines.joined(separator: "\n")
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

struct MarkdownTableView: View {
    let table: MarkdownTable.Table

    private var columns: Int { max(table.header.count, table.rows.map(\.count).max() ?? 0) }

    /// 补齐空格子，让每行列数一样
    private func cells(_ row: [String]) -> [String] { row + Array(repeating: "", count: max(0, columns - row.count)) }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
                ForEach(Array(cells(table.header).enumerated()), id: \.offset) { _, h in
                    Text(MarkdownBlocks.inline(h)).fontWeight(.semibold).foregroundStyle(.secondary)
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(table.rows.enumerated()), id: \.offset) { i, row in
                GridRow {
                    ForEach(Array(cells(row).enumerated()), id: \.offset) { _, c in
                        Text(MarkdownBlocks.inline(c)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if i < table.rows.count - 1 {
                    Divider().opacity(0.5).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .textSelection(.enabled)
        .padding(Theme.Space.s)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Theme.Radius.small))
    }
}
