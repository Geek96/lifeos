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
    /// 先把反引号串都找出来，再按长度各自往后挪指针配对，整体线性（很多没配上的反引号也不会变慢）。
    public static func inlineCodeSpans(in line: Substring) -> [Range<String.Index>] {
        var runs: [(start: String.Index, end: String.Index, len: Int)] = []
        var i = line.startIndex
        while i < line.endIndex {
            guard line[i] == "`" else { i = line.index(after: i); continue }
            var e = i, n = 0
            while e < line.endIndex, line[e] == "`" { e = line.index(after: e); n += 1 }
            runs.append((i, e, n))
            i = e
        }
        var byLen: [Int: [Int]] = [:]
        for (k, r) in runs.enumerated() { byLen[r.len, default: []].append(k) }
        var pointer: [Int: Int] = [:]
        var out: [Range<String.Index>] = []
        var k = 0
        while k < runs.count {
            let len = runs[k].len
            let list = byLen[len]!
            var p = pointer[len] ?? 0
            while p < list.count, list[p] <= k { p += 1 }
            pointer[len] = p
            if p < list.count {
                let close = list[p]
                out.append(runs[k].start..<runs[close].end)
                k = close + 1
            } else {
                k += 1
            }
        }
        return out
    }
}
