import Foundation

/// 听（`plugins.podcast`）：手机上的播客播放器。音频不在 vault 里，是用户在手机上另选的一个文件夹
/// （比如 Möbius Sync 同步过来的 `讲书/`）。这里只负责扫描文件夹、读订阅源里的标题和简介、算收听进度；
/// 播放和进度存储在手机 App 里（进度存在手机本地，不写任何文件）。
///
/// 文件夹约定（和 `讲书/README.md` 一致）：
/// - 选的文件夹下面每个子文件夹是一个节目，里面的音频文件是一集；选的文件夹本身有音频时，它自己也算一个节目
/// - 以 `.` 或 `_` 开头的文件夹和文件不算
/// - 和音频同名的 `.md` 是这一集的讲稿
/// - 节目文件夹或选的文件夹里的 `podcast.xml`（RSS）提供标题、简介、时长；没有就用文件名
public struct PodcastEpisode: Identifiable, Hashable, Sendable {
    /// `节目文件夹名/文件名`，进度按它存
    public var id: String
    public var showID: String
    public var title: String
    public var fileURL: URL
    /// 同名 `.md` 讲稿（没有就是 nil）
    public var notesURL: URL?
    /// 同名 `.timing.json`：`synth.py` 写的每段开始时间，讲稿“跟随”用（没有就是 nil，App 按章节估算）
    public var timingURL: URL?
    public var summary: String?
    public var published: Date?
    /// 订阅源里写的时长（秒）；没写时播放后由 App 记下实际时长
    public var duration: TimeInterval?
}

public struct PodcastShow: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var folder: URL
    /// 按文件名排（`localizedStandardCompare`，01、02…10 的顺序对）
    public var episodes: [PodcastEpisode]
}

/// 一集的收听进度（存在手机本地）
public struct PodcastProgress: Codable, Equatable, Sendable {
    public var position: TimeInterval
    public var duration: TimeInterval?
    public var played: Bool
    public var updated: Date

    public init(position: TimeInterval = 0, duration: TimeInterval? = nil, played: Bool = false, updated: Date = Date()) {
        self.position = position
        self.duration = duration
        self.played = played
        self.updated = updated
    }

    /// 0…1；不知道时长时为 nil
    public var fraction: Double? {
        guard let duration, duration > 0 else { return nil }
        return min(max(position / duration, 0), 1)
    }

    /// 听了一部分、还没听完
    public var inProgress: Bool { !played && position >= 5 }

    /// 离结尾不到这么多秒就算听完（片尾不用硬听完）
    public static let finishMargin: TimeInterval = 20
}

/// 一集里的一章：讲书的 m4a 由 `synth.py` 按讲稿的 `## ` 小标题写入章节，App 用 AVFoundation 读出来
public struct PodcastChapter: Hashable, Sendable {
    public var title: String
    /// 开始时间（秒）
    public var start: TimeInterval

    public init(title: String, start: TimeInterval) {
        self.title = title
        self.start = start
    }

    /// 这个位置在第几章；没有章节时为 nil。差一点点就到下一章时（刚跳过去、还没走到）也算下一章
    public static func index(at t: TimeInterval, in chapters: [PodcastChapter]) -> Int? {
        guard !chapters.isEmpty else { return nil }
        return chapters.lastIndex { $0.start <= t + 0.5 } ?? 0
    }

    /// 下一章的开始时间；已经是最后一章时为 nil
    public static func nextStart(from t: TimeInterval, in chapters: [PodcastChapter]) -> TimeInterval? {
        guard let i = index(at: t, in: chapters), i + 1 < chapters.count else { return nil }
        return chapters[i + 1].start
    }

    /// “上一章”：这一章已经放了 3 秒以上就回到这一章开头，否则到上一章开头（和音乐 App 的上一首一样）
    public static func previousStart(from t: TimeInterval, in chapters: [PodcastChapter]) -> TimeInterval? {
        guard let i = index(at: t, in: chapters) else { return nil }
        if i == 0 || t - chapters[i].start > 3 { return chapters[i].start }
        return chapters[i - 1].start
    }
}

/// 讲稿（和音频同名的 .md）按段落切开，手机上一段一段显示，好记住看到哪一段、小标题能跳到对应的章节
public enum PodcastNotes {
    public struct Block: Identifiable, Hashable, Sendable {
        /// 第几段（从 0 开始），记阅读位置用
        public var id: Int
        /// 标题级别：`# ` 是 1、`## ` 是 2；普通段落是 0
        public var level: Int
        /// 标题去掉 `#` 后的文字；普通段落原样保留（行内 markdown 交给界面渲染）
        public var text: String
    }

    public static func parse(_ raw: String) -> [Block] {
        var body = raw.replacingOccurrences(of: "\r\n", with: "\n")
        // 去掉开头的 frontmatter
        if body.hasPrefix("---\n"), let end = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 4)..<body.endIndex) {
            body = String(body[end.upperBound...])
            if let nl = body.firstIndex(of: "\n") { body = String(body[body.index(after: nl)...]) } else { body = "" }
        }
        var out: [Block] = []
        for chunk in body.components(separatedBy: "\n").split(whereSeparator: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let text = chunk.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let hashes = text.prefix { $0 == "#" }.count
            if hashes > 0, text.dropFirst(hashes).first == " " {
                out.append(Block(id: out.count, level: hashes, text: text.dropFirst(hashes).trimmingCharacters(in: .whitespaces)))
            } else {
                out.append(Block(id: out.count, level: 0, text: text))
            }
        }
        return out
    }

    /// 讲稿里给听众想答案的停顿行，比如“（停 4 秒）”（`synth.py` 不念，只留空白）
    public static func isPause(_ block: Block) -> Bool {
        block.level == 0 && block.text.hasPrefix("（停") && block.text.hasSuffix("秒）")
    }

    /// 自测的答案：小标题带“自测”或“快问快答”的那一节里，停顿行后面、到下一个“**乙：**”提问之前的段落。
    /// 返回 答案那段的 id → 这一题第一段答案的 id（同一题的几段一起显示 / 隐藏）
    public static func quizAnswers(in blocks: [Block]) -> [Int: Int] {
        var out: [Int: Int] = [:]
        var inQuiz = false
        var group: Int?
        for b in blocks {
            if b.level > 0 {
                inQuiz = b.text.contains("自测") || b.text.contains("快问快答")
                group = nil
            } else if !inQuiz {
                continue
            } else if isPause(b) {
                group = b.id + 1
            } else if b.text.hasPrefix("**乙：**") {
                group = nil
            } else if let g = group {
                out[b.id] = g
            }
        }
        return out
    }

    /// 和这个小标题同名的章节（`synth.py` 用 `## ` 后面的文字当章节名）
    public static func chapter(for block: Block, in chapters: [PodcastChapter]) -> PodcastChapter? {
        guard block.level >= 2 else { return nil }
        return chapters.first { $0.title == block.text }
    }
}

/// `synth.py` 合成时写的 `.timing.json`：念出来的每一段（不算标题和停顿行）第一句开始的秒数，按讲稿顺序
public struct PodcastTiming: Decodable, Sendable {
    public struct Para: Decodable, Sendable {
        public var start: TimeInterval
        /// 这一段去掉“**甲：**”和 markdown 符号后的前 20 个字，核对用
        public var text: String
    }
    public var paras: [Para]

    public init(paras: [Para]) { self.paras = paras }

    public static func load(_ url: URL?) -> PodcastTiming? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PodcastTiming.self, from: data)
    }
}

/// 讲稿“跟随”：算出每段在音频里从第几秒开始，播放时找到正在念的那段
public extension PodcastNotes {
    /// 一段（`block` 是 `Block.id`）在音频里开始的秒数
    struct Cue: Hashable, Sendable {
        public var block: Int
        public var start: TimeInterval
    }

    /// 会被念出来的段落：普通段落，不算停顿行（和 `synth.py` 一致：`#` 标题不念）
    static func isSpoken(_ b: Block) -> Bool { b.level == 0 && !isPause(b) }

    /// “（停 4 秒）”里的秒数
    static func pauseSeconds(_ b: Block) -> TimeInterval {
        let digits = b.text.filter { $0.isNumber || $0 == "." }
        return TimeInterval(digits) ?? 0
    }

    /// 和 `synth.py` 写进 timing 的核对文字一样：去掉开头的“**甲：**”、`*_`>` 和换行，取前 20 个字
    static func timingKey(_ text: String) -> String {
        var t = text
        if t.hasPrefix("**"), let r = t.range(of: #"^\*\*(.+?)[：:]\*\*\s*"#, options: .regularExpression) {
            t.removeSubrange(r)
        }
        t = t.replacingOccurrences(of: #"[*_`>\n]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(String.UnicodeScalarView(t.unicodeScalars.prefix(20)))
    }

    /// 每段的开始时间（按顺序）。有 timing、段数对得上、核对文字大多一样，就用它；
    /// 否则按章节估算：章节开头的时间是准的（m4a 里写的），章节里面按字数分，停顿行按它写的秒数。
    static func cues(blocks: [Block], timing: PodcastTiming?, chapters: [PodcastChapter], duration: TimeInterval) -> (cues: [Cue], exact: Bool) {
        let spoken = blocks.filter(isSpoken)
        if let timing, timing.paras.count == spoken.count, !spoken.isEmpty {
            let same = zip(spoken, timing.paras).filter { timingKey($0.text) == $1.text }.count
            // 九成以上一致，且最后一段也对得上（中间删一段、后面加一段这种错位，最后一段一般对不上）
            if same * 10 >= spoken.count * 9, let last = spoken.last, timingKey(last.text) == timing.paras.last?.text {
                return (zip(spoken, timing.paras).map { Cue(block: $0.id, start: $1.start) }, true)
            }
        }
        return (estimate(blocks: blocks, chapters: chapters, duration: duration), false)
    }

    /// 估算：每段的“念多久”按字数（中文约 4.6 字 / 秒，英文单词约 0.35 秒）加段间停顿，再按章节区间拉伸到对得上
    static func estimate(blocks: [Block], chapters: [PodcastChapter], duration: TimeInterval) -> [Cue] {
        enum Item { case speech(Int, Double), pause(Double) }
        var items: [Item] = []
        var anchors: [(item: Int, time: TimeInterval)] = []
        var pendingChapter: TimeInterval?
        for b in blocks {
            if b.level > 0 {
                if let c = chapter(for: b, in: chapters) { pendingChapter = c.start }
            } else if isPause(b) {
                items.append(.pause(pauseSeconds(b)))
            } else {
                if let t = pendingChapter { anchors.append((items.count, t)); pendingChapter = nil }
                items.append(.speech(b.id, nominalSeconds(timingKeyFull(b.text)) + 0.6))
            }
        }
        guard items.contains(where: { if case .speech = $0 { true } else { false } }) else { return [] }
        if anchors.first?.item != 0 { anchors.insert((0, 0), at: 0) }
        // 章节时间必须往后走；乱序的锚点丢掉
        var clean: [(item: Int, time: TimeInterval)] = []
        for a in anchors where clean.last.map({ a.item > $0.item && a.time > $0.time }) ?? true { clean.append(a) }

        var out: [Cue] = []
        for (k, a) in clean.enumerated() {
            let endItem = k + 1 < clean.count ? clean[k + 1].item : items.count
            let endTime: TimeInterval? = k + 1 < clean.count ? clean[k + 1].time : (duration > a.time ? duration : nil)
            let slice = items[a.item..<endItem]
            var speech = 0.0, pause = 0.0
            for it in slice {
                switch it { case .speech(_, let s): speech += s; case .pause(let p): pause += p }
            }
            let scale = endTime.map { speech > 0 ? max(0.1, ($0 - a.time - pause) / speech) : 1 } ?? 1
            var t = a.time
            for it in slice {
                switch it {
                // 停顿行加起来比这一章还长时（讲稿合成后加过停顿），不能越过下一章的开头，保证时间往后走
                case .speech(let id, let s): out.append(Cue(block: id, start: min(t, endTime ?? t))); t += s * scale
                case .pause(let p): t += p
                }
            }
        }
        return out
    }

    /// 正在念的那段的 id：开始时间不晚于当前位置的最后一段；还没念到第一段时是第一段
    static func block(at t: TimeInterval, in cues: [Cue]) -> Int? {
        guard !cues.isEmpty else { return nil }
        var lo = 0, hi = cues.count - 1, best = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= t + 0.2 { best = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return cues[best].block
    }

    private static func timingKeyFull(_ text: String) -> String {
        var t = text
        if t.hasPrefix("**"), let r = t.range(of: #"^\*\*(.+?)[：:]\*\*\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        return t
    }

    private static func nominalSeconds(_ text: String) -> Double {
        var cjk = 0, words = 0, inWord = false
        for u in text.unicodeScalars {
            if (0x4E00...0x9FFF).contains(u.value) { cjk += 1; inWord = false }
            else if CharacterSet.alphanumerics.contains(u) { if !inWord { words += 1 }; inWord = true }
            else { inWord = false }
        }
        return max(0.5, Double(cjk) / 4.6 + Double(words) * 0.35)
    }
}

/// 讲稿“跟随”的状态：记着现在标的是哪段，播放位置来了才决定换不换。
/// 只用 `PodcastNotes.block(at:in:)` 每次重算时，位置在两段交界处前后抖一点（AVPlayer 的回调、seek 刚发出时读到的旧时间），
/// 高亮和滚动就会在两段之间来回跳。这里加一点“粘性”：
/// - 往后换段：位置进了下一段（提前 `lead` 秒）就换，正常播放不受影响；
/// - 往回换段：只有退到当前段开头之前 `backTolerance` 秒以上才换（真正往回拖、后退 15 秒都远超这个数），小抖动不换。
public struct PodcastFollower: Sendable {
    public static let lead: TimeInterval = 0.2
    public static let backTolerance: TimeInterval = 1.0

    /// 整理过的开始时间：保证不往回走（timing 写错、估算夹出来的同一时刻都不会让二分查找乱跳）
    public private(set) var cues: [PodcastNotes.Cue]
    /// 现在标的是第几个 cue（不是 block id）
    public private(set) var index: Int?

    public init(cues: [PodcastNotes.Cue]) {
        var clean: [PodcastNotes.Cue] = []
        for c in cues {
            var c = c
            if let last = clean.last, c.start < last.start { c.start = last.start }
            clean.append(c)
        }
        self.cues = clean
    }

    /// 现在标的那段的 id
    public var block: Int? { index.map { cues[$0].block } }

    /// 播放位置更新一次；返回更新后正在念的那段的 id
    @discardableResult
    public mutating func update(_ t: TimeInterval) -> Int? {
        guard !cues.isEmpty, t.isFinite else { return block }
        let raw = Self.rawIndex(at: t, in: cues)
        if let cur = index, raw < cur, t + Self.lead >= cues[cur].start - Self.backTolerance {
            return block   // 刚过交界又抖回来一点：不换
        }
        index = raw
        return block
    }

    /// 换了讲稿 / 时间表（时长读到后重算）：保留当前的段，下次 update 再按位置定
    public mutating func replace(cues new: [PodcastNotes.Cue]) {
        let keep = block
        self = PodcastFollower(cues: new)
        if let keep { index = cues.firstIndex { $0.block == keep } }
    }

    /// 开始时间不晚于 t + lead 的最后一个 cue；还没到第一段时是第一个
    static func rawIndex(at t: TimeInterval, in cues: [PodcastNotes.Cue]) -> Int {
        var lo = 0, hi = cues.count - 1, best = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= t + lead { best = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return best
    }
}

/// 播放器对外公布的位置：seek 刚发出、还没完成时，周期回调可能还读到 seek 之前的旧时间，
/// 把位置拉回去一下再跳过来（讲稿跟随就会在两段之间闪一下）。seek 没完成时只认离目标不远的读数。
public struct PodcastSeekFilter: Sendable {
    /// seek 没完成时，读数离目标在这个范围内就当作已经到了
    public static let window: TimeInterval = 1.5
    /// seek 一直没回调（被新的 seek 取消等）时，最多等这么久就照常接受读数
    public static let timeout: TimeInterval = 2.0

    private var target: TimeInterval?
    private var issued: Date = .distantPast
    private var generation = 0

    public init() {}

    /// 发出一次 seek；返回这次的编号，完成回调时交回来
    public mutating func begin(_ t: TimeInterval, now: Date = Date()) -> Int {
        generation += 1
        target = t
        issued = now
        return generation
    }

    /// seek 完成（只有最近那次的完成才算数）
    public mutating func finish(_ id: Int) {
        if id == generation { target = nil }
    }

    /// 周期回调读到的时间：可以公布就返回它，还是 seek 之前的旧读数就返回 nil（保持原来的位置）
    public mutating func accept(_ t: TimeInterval, now: Date = Date()) -> TimeInterval? {
        guard t.isFinite else { return nil }
        guard let target else { return t }
        if abs(t - target) <= Self.window || now.timeIntervalSince(issued) > Self.timeout {
            self.target = nil
            return t
        }
        return nil
    }
}

public enum PodcastLibrary {
    public static let audioExtensions: Set<String> = ["m4a", "mp3", "m4b", "aac", "wav", "aif", "aiff", "caf", "flac"]

    /// 扫描选的文件夹
    public static func scan(_ root: URL) -> [PodcastShow] {
        let fm = FileManager.default
        let feeds = loadFeeds(at: root)
        var shows: [PodcastShow] = []
        if let own = show(at: root, feeds: feeds, fm: fm) { shows.append(own) }
        let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for dir in children where !dir.lastPathComponent.hasPrefix("_")
            && (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let local = feeds.merging(loadFeeds(at: dir)) { _, new in new }
            if let s = show(at: dir, feeds: local, fm: fm) { shows.append(s) }
        }
        return shows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func show(at dir: URL, feeds: [String: FeedItem], fm: FileManager) -> PodcastShow? {
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let showID = dir.lastPathComponent
        let audio = files
            .filter { audioExtensions.contains($0.pathExtension.lowercased()) && !$0.lastPathComponent.hasPrefix("_") }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !audio.isEmpty else { return nil }
        let episodes = audio.map { url -> PodcastEpisode in
            let name = url.lastPathComponent
            let item = feeds["\(showID)/\(name)"] ?? feeds[name]
            let notes = url.deletingPathExtension().appendingPathExtension("md")
            let timing = url.deletingPathExtension().appendingPathExtension("timing.json")
            return PodcastEpisode(
                id: "\(showID)/\(name)",
                showID: showID,
                title: item.map { displayTitle($0.title, show: showID) } ?? url.deletingPathExtension().lastPathComponent,
                fileURL: url,
                notesURL: fm.fileExists(atPath: notes.path) ? notes : nil,
                timingURL: fm.fileExists(atPath: timing.path) ? timing : nil,
                summary: item?.summary,
                published: item?.published,
                duration: item?.duration
            )
        }
        return PodcastShow(id: showID, title: showID, folder: dir, episodes: episodes)
    }

    /// 订阅源标题常带节目名前缀（`HIST2112 · 第十周文献 …`），列表里已经在节目下面了，去掉
    static func displayTitle(_ title: String, show: String) -> String {
        let prefix = "\(show) · "
        let t = title.hasPrefix(prefix) ? String(title.dropFirst(prefix.count)) : title
        return t.trimmingCharacters(in: .whitespaces).isEmpty ? title : t
    }

    // MARK: - 订阅源

    struct FeedItem: Equatable {
        var title: String
        var summary: String?
        var published: Date?
        var duration: TimeInterval?
    }

    /// 读一个文件夹里的 `podcast.xml`，按 `节目/文件名` 和 `文件名` 两种键索引
    static func loadFeeds(at dir: URL) -> [String: FeedItem] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("podcast.xml")) else { return [:] }
        return parseFeed(data)
    }

    static func parseFeed(_ data: Data) -> [String: FeedItem] {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        var out: [String: FeedItem] = [:]
        for (path, item) in reader.items {
            let parts = path.split(separator: "/").map(String.init)
            guard let file = parts.last else { continue }
            if parts.count >= 2 { out["\(parts[parts.count - 2])/\(file)"] = item }
            if out[file] == nil { out[file] = item }
        }
        return out
    }

    /// `00:27:22`、`27:22` 或秒数
    static func parseDuration(_ s: String) -> TimeInterval? {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1! }
    }

    static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return f.date(from: s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 只拿 item 里的 title / description（或 itunes:summary）/ pubDate / itunes:duration / enclosure url
    private final class FeedReader: NSObject, XMLParserDelegate {
        var items: [(String, FeedItem)] = []
        private var inItem = false
        private var text = ""
        private var fields: [String: String] = [:]
        private var enclosure: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            if name == "item" { inItem = true; fields = [:]; enclosure = nil }
            if inItem, name == "enclosure", let url = attributes["url"] { enclosure = url }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard inItem else { return }
            if name == "item" {
                inItem = false
                guard let enclosure, let url = URL(string: enclosure) else { return }
                let item = FeedItem(
                    title: fields["title"] ?? url.deletingPathExtension().lastPathComponent,
                    summary: fields["description"] ?? fields["itunes:summary"],
                    published: fields["pubDate"].flatMap(PodcastLibrary.parseDate),
                    duration: fields["itunes:duration"].flatMap(PodcastLibrary.parseDuration)
                )
                // url.path 已经解码了百分号
                items.append((url.path, item))
            } else {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty, fields[name] == nil { fields[name] = value }
            }
        }
    }
}
