import Foundation

// 读 Markdown 时几处共用的小判断（界面的 MarkdownBlocks 和草案链接 DraftLinks 都用，规则一致）。

public enum MarkdownScan {
    /// 是不是 ``` 围栏行
    public static func isFence(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("```")
    }

    /// 成对的 ``` 代码块：每个元素是（开头那行, 结尾那行）的行号。
    /// 最后只剩一个没闭合的 ``` 时不算代码块（当普通文字），免得后面整篇都变成代码。
    public static func fencedBlocks(_ lines: [String]) -> [(open: Int, close: Int)] {
        var out: [(Int, Int)] = []
        var open: Int? = nil
        for (i, line) in lines.enumerated() where isFence(line) {
            if let o = open {
                out.append((o, i))
                open = nil
            } else {
                open = i
            }
        }
        return out
    }

    /// 行首缩进折算成几个空格：空格算 1、tab 算 4（Obsidian 默认用 tab 缩进列表）
    public static func indentWidth(_ line: String) -> Int {
        var n = 0
        for c in line {
            if c == " " { n += 1 } else if c == "\t" { n += 4 } else { break }
        }
        return n
    }

    /// 一行里的行内代码范围（含两边的反引号）。开头 n 个反引号要遇到正好 n 个反引号才闭合，配不上的反引号当普通字符。
    public static func inlineCodeSpans(in line: Substring) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var i = line.startIndex
        while i < line.endIndex {
            guard line[i] == "`" else { i = line.index(after: i); continue }
            let runEnd = line[i...].firstIndex { $0 != "`" } ?? line.endIndex
            let n = line.distance(from: i, to: runEnd)
            // 找下一个正好 n 个的反引号串
            var j = runEnd
            var closed: Range<String.Index>? = nil
            while j < line.endIndex {
                guard line[j] == "`" else { j = line.index(after: j); continue }
                let e = line[j...].firstIndex { $0 != "`" } ?? line.endIndex
                if line.distance(from: j, to: e) == n { closed = j..<e; break }
                j = e
            }
            if let closed {
                out.append(i..<closed.upperBound)
                i = closed.upperBound
            } else {
                i = runEnd
            }
        }
        return out
    }
}
