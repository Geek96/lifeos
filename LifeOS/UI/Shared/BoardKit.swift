import SwiftUI
import LifeOSCore

// 看板 v2（0.5.0）两端共用的底子：数据包、去哪、颜色、卡片、几个小零件。
// 四页在 BoardHomePage / BoardFlowOverview（单张图 BoardFlowPage）/ BoardReadingPage / BoardDataPage.swift。只读，不写 vault。

/// 看板四页要的数据，两端的 Model 各自装好传进来
struct BoardData {
    var projects: [BoardProject] = []
    var decisions: [BoardDecision] = []
    var flows: [BoardFlow] = []
    var articles: [BoardArticle] = []
    var versions: [AppVersionCard] = []
    var usage = BoardUsage.Loaded.missing
    var focus: [FocusSession] = []
    var workouts: [Date] = []
    var visionOrder: [String] = []
    var vault: URL?
    var now = Date()
    /// 按哪个时区看日期（`派活/看板.json`）
    var clock = BoardClock(calendar: .current)
    var calendar: Calendar { clock.calendar }

    var home: BoardHome { BoardHome.build(projects: projects, decisions: decisions, flows: flows, now: now, calendar: calendar) }

    /// 看板的钟点和这台设备对不上时，小字注明“按北京时间”
    var zoneNote: String? { BoardFmt.zoneNote(calendar.timeZone, device: .current, now: now) }

    /// 项目卡里最晚的“更新”（卡片多久没同步过来，看这个）
    var cardsUpdated: Date? { projects.compactMap { DateText.parse($0.updated, calendar: calendar) }.max() }
}

/// 四页
enum BoardTab: String, CaseIterable, Identifiable {
    case home = "首页"
    case flow = "推进图"
    case reading = "阅读"
    case data = "数据"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: "sun.horizon"
        case .flow: "point.topleft.down.to.point.bottomright.curvepath"
        case .reading: "book"
        case .data: "chart.bar.xaxis"
        }
    }
}

/// 从看板点进去的地方（两端同一套；不用 String，免得和推进来的旧派活列表的目的地冲突）
enum BoardDestination: Hashable {
    case project(String)
    case decision(String)
    case report(String)
    /// 草案 / 长文，按文件名（去掉 .md）
    case draft(String)
    case article(String)
    /// `派活/资料/` 下的一份资料（vault 里的相对路径）
    case reference(String)
    /// 版本卡，按文件路径
    case version(String)
    /// 推进图，可以带一步
    case flow(String, step: String?)
    /// 切到四页里的一页
    case tab(BoardTab)
    case allProjects
    case allVersions
    case decided
    /// 旧派活与报告（只有手机）
    case oldDispatch

    /// 正文里的 App 内链接（MarkdownBlocks 换成了 `lifeos-draft://`）
    init?(url: URL) {
        if let ref = DraftLinks.referencePath(from: url) { self = .reference(ref) }
        else if let a = DraftLinks.articleName(from: url) { self = .article(a) }
        else if let n = DraftLinks.name(from: url) { self = .draft(n) }
        else { return nil }
    }

    /// vault 相对路径（推进图里的 link）
    init?(path: String) {
        if let n = DraftLinks.draftName(fromTarget: path) { self = .draft(n) }
        else if let n = DraftLinks.articleName(fromTarget: path) { self = .article(n) }
        else if let p = DraftLinks.referencePath(fromTarget: path) { self = .reference(p) }
        else { return nil }
    }

    /// 调试参数 `-debugBoardOpen draft:<文件名>|article:<文件名>|project:<标题>|decision:<标题>|version:<App 名>|flow:<名>[#步]|reference:<路径>|projects|versions|decided`
    init?(debugArgument arg: String, data: BoardData) {
        let parts = arg.split(separator: ":", maxSplits: 1).map(String.init)
        let v = parts.count > 1 ? parts[1] : ""
        switch parts.first {
        case "draft": self = .draft(v)
        case "article": self = .article(v)
        case "reference": self = .reference(v)
        case "flow":
            let p = v.split(separator: "#", maxSplits: 1).map(String.init)
            self = .flow(p.first ?? "", step: p.count > 1 ? p[1] : nil)
        case "projects": self = .allProjects
        case "versions": self = .allVersions
        case "decided": self = .decided
        case "project": guard let p = data.projects.first(where: { $0.title == v }) else { return nil }; self = .project(p.id)
        case "version": guard let c = data.versions.first(where: { $0.title == v }) else { return nil }; self = .version(c.id)
        case "decision": guard let d = data.decisions.first(where: { $0.title == v }) else { return nil }; self = .decision(d.id)
        default: return nil
        }
    }
}

/// 点了去哪：手机压进导航栈，电脑换右边的页
struct OpenBoardAction: Sendable {
    var go: @MainActor @Sendable (BoardDestination) -> Void = { _ in }
    @MainActor func callAsFunction(_ d: BoardDestination) { go(d) }
}

struct BoardScrollAction: Sendable {
    var go: @MainActor @Sendable (String) -> Void = { _ in }
    @MainActor func callAsFunction(_ id: String) { go(id) }
}

extension EnvironmentValues {
    @Entry var openBoard = OpenBoardAction()
    /// 看板的日历（时区按 看板.json），给拿不到 BoardData 的小视图用
    @Entry var boardCalendar = Calendar.current
    /// 让外面的滚动区露出某个 id（电脑上方向键选卡片用；手机上什么都不做）
    @Entry var boardScrollTo = BoardScrollAction()
}

// MARK: - 读过（只存本机）

@MainActor @Observable
final class ReadingStore {
    static let shared = ReadingStore()
    private static let key = "boardReadingMarks"
    private(set) var marks: ReadingMarks

    private init() { marks = ReadingMarks(UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]) }

    func set(_ a: BoardArticle, read: Bool) {
        marks.set(a, read: read)
        UserDefaults.standard.set(marks.read, forKey: Self.key)
    }
}

// MARK: - 颜色

/// 图形用的颜色（填充、线）；文字用 Theme 里深一档的，保证看得清。
/// 橙 = 你，蓝 = 后台，用 dataviz 的校验脚本查过：浅深两套都过亮度、饱和度、色盲区分、对比度。
enum BoardColor {
    static let you = Theme.dynamic(light: 0xC8500C, dark: 0xD9722E)
    static let agent = Theme.dynamic(light: 0x2563D9, dark: 0x4C8DF0)
    static let third = Theme.dynamic(light: 0x0F8A6B, dark: 0x1FA383)
    /// 上周、没去过的这类陪衬
    static let muted = Theme.dynamic(light: 0xBFC3CB, dark: 0x565B66)
    /// 压在橙、蓝、红实心圆上的字：浅色用白，深色底色亮，用近黑
    static let onFill = Theme.dynamic(light: 0xFFFFFF, dark: 0x101012)
    static let grid = Color.secondary.opacity(0.18)

    /// 图里普通的线：不透明，几条并成一股时不会越叠越黑
    static let edge = Theme.dynamic(light: 0xB4B8C2, dark: 0x5F6470)
    static let page = Theme.dynamic(light: 0xF3F4F7, dark: 0x121214)
    static let card = Theme.dynamic(light: 0xFFFFFF, dark: 0x1F1F22)
}

extension Font {
    /// 小字、次要文字。电脑上系统的 caption / subheadline 只有 10–11 点，看板内容多，各放大一档
    #if os(macOS)
    static let boardSmall = Font.callout
    static let boardMid = Font.body
    #else
    static let boardSmall = Font.caption
    static let boardMid = Font.subheadline
    #endif
}

// MARK: - 卡片和标题

struct BoardCard: ViewModifier {
    var padding: CGFloat = Theme.Space.l

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BoardColor.card, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

extension View {
    func boardCard(padding: CGFloat = Theme.Space.l) -> some View { modifier(BoardCard(padding: padding)) }
}

/// 一节：图标 + 标题 + 右边一句小字，下面是内容
struct BoardSection<Content: View>: View {
    let title: String
    var icon: String? = nil
    var tint: Color = Theme.quiet
    var note: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    heading
                    Spacer(minLength: Theme.Space.s)
                    noteText
                }
                VStack(alignment: .leading, spacing: 2) { heading; noteText }
            }
            .padding(.horizontal, Theme.Space.xs)
            content
        }
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let icon { Image(systemName: icon).font(.boardMid.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true) }
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var noteText: some View {
        if let note { Text(note).font(.boardSmall).foregroundStyle(Theme.quiet) }
    }
}

/// 卡片里一行一行，中间细线
struct BoardRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder var row: (Item) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Divider().padding(.leading, Theme.Space.l) }
                row(item)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.vertical, Theme.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .boardCard(padding: 0)
    }
}

/// 收起来的一块：点标题展开
struct BoardFold<Content: View>: View {
    let title: String
    @State var open: Bool
    @ViewBuilder var content: Content

    init(_ title: String, open: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        _open = State(initialValue: open)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(title).font(.boardMid)
                    Image(systemName: "chevron.down").font(.boardSmall.weight(.semibold)).rotationEffect(.degrees(open ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.quiet)
                .padding(.horizontal, Theme.Space.xs)
                .padding(.vertical, Theme.Space.s)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "已展开" : "已收起")
            if open { content }
        }
    }
}

struct BoardChip: View {
    let text: String
    var icon: String? = nil
    var tint: Color = Theme.quiet

    var body: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon).imageScale(.small).accessibilityHidden(true) }
            Text(text)
        }
        .font(.boardSmall.weight(.medium))
        .tagCapsule(tint, horizontal: 7, vertical: 2)
    }
}

/// 没东西、读不了的一句话
struct BoardNotice: View {
    let text: String
    var icon = "tray"
    var tint: Color = Theme.quiet

    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: icon).foregroundStyle(tint) }
            .font(.boardMid)
            .foregroundStyle(tint == Theme.quiet ? Theme.quiet : .primary)
            .boardCard()
    }
}

/// 顶上的四页切换
struct BoardTabBar: View {
    @Binding var tab: BoardTab
    var unread = 0
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(BoardTab.allCases) { t in
                let on = t == tab
                Button { withAnimation(.snappy(duration: 0.25)) { tab = t } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: t.icon).font(.footnote.weight(.semibold)).accessibilityHidden(true)
                        Text(t.rawValue).font(.boardMid.weight(on ? .semibold : .regular)).lineLimit(1).fixedSize()
                    }
                    .foregroundStyle(on ? Color.primary : Theme.quiet)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.dynamic(light: 0xFFFFFF, dark: 0x4A4B52))
                                .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if t == .reading, unread > 0, !on {
                            Circle().fill(BoardColor.you).frame(width: 7, height: 7).offset(x: -5, y: 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t == .reading && unread > 0 ? "阅读，\(unread) 篇没读" : t.rawValue)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        // 再大四个名字就排不下了；长按能看大字（和系统的标签栏一样）
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityShowsLargeContentViewer()
    }
}

/// 看板的一页：四页共用的滚动、边距、背景
struct BoardTabContent: View {
    let tab: BoardTab
    let data: BoardData
    /// 推进图正在看哪张、哪一步；nil = 总览（手机的单张图是推进去的，不走这里）
    var flowFocus: (name: String, step: String?)? = nil

    var body: some View {
        Group {
            switch tab {
            case .home: BoardHomePage(data: data)
            case .flow:
                if let f = flowFocus { BoardFlowPage(data: data, name: f.name, step: f.step) } else { BoardFlowOverview(data: data) }
            case .reading: BoardReadingPage(data: data)
            case .data: BoardDataPage(data: data)
            }
        }
        .environment(\.boardCalendar, data.calendar)
    }
}
