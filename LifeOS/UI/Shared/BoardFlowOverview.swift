import SwiftUI
import LifeOSCore

// 推进图的总览（一张图一张卡）和电脑宽窗口左边那列窄卡。摘要、排序、折叠在 LifeOSCore/BoardFlowOverview.swift。

extension BoardData {
    var flowOverview: FlowOverview { FlowOverview.build(flows: flows, projects: projects, now: now, calendar: calendar) }
}

/// 上次看的那张（只存本机）
enum FlowLastSeen { static let key = "boardFlowName" }

// MARK: - 总览

struct BoardFlowOverview: View {
    let data: BoardData
    @AppStorage(FlowLastSeen.key) private var lastSeen = ""
    @State private var width: CGFloat = 0
    /// 方向键走到的那张（只有电脑）
    @State private var cursor: String?
    @FocusState private var focused: Bool
    @Environment(\.openBoard) private var open
    @Environment(\.boardScrollTo) private var scrollTo

    private var columns: Int { max(1, Int((width + Theme.Space.l) / (320 + Theme.Space.l))) }

    var body: some View {
        let o = data.flowOverview
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if o.all.isEmpty {
                ContentUnavailableView("还没有推进图", systemImage: BoardTab.flow.icon, description: Text("总管把一个项目拆成步骤以后，这里能看到先做什么、卡在哪。"))
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(headline(o)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    FlowSegmentKey(kinds: FlowSegment.Kind.allCases.filter { k in o.all.contains { $0.count(k) > 0 } })
                }
                .padding(.horizontal, Theme.Space.xs)
                if !o.open.isEmpty { keyboard(o.open) { grid(o.open) } }
                if !o.folded.isEmpty {
                    BoardFold("做完的、收起的 \(o.folded.count) 张", open: o.open.isEmpty || UserDefaults.standard.bool(forKey: "debugBoardExpand")) { grid(o.folded) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func headline(_ o: FlowOverview) -> String {
        guard !o.open.isEmpty else { return "现在没有在推进的" }
        let mine = o.open.filter { !$0.yours.isEmpty }.count, moving = o.open.filter { !$0.doing.isEmpty }.count
        return (["\(o.open.count) 张在推进"] + (mine > 0 ? ["\(mine) 张轮到你"] : []) + (moving > 0 ? ["\(moving) 张有在做的"] : [])).joined(separator: "，")
    }

    /// 自己分行，不用 LazyVGrid：同一行的卡一样高，离屏截图也画得全
    private func grid(_ list: [FlowSummary]) -> some View {
        let n = columns
        return VStack(spacing: Theme.Space.l) {
            ForEach(Array(stride(from: 0, to: list.count, by: n)), id: \.self) { start in
                HStack(alignment: .top, spacing: Theme.Space.l) {
                    ForEach(list[start..<min(start + n, list.count)]) { s in
                        Button { open(.flow(s.name, step: nil)) } label: {
                            FlowCard(summary: s, lastSeen: s.name == lastSeen, now: data.now, calendar: data.calendar)
                        }
                        .buttonStyle(FlowCardStyle(ringed: focused && cursor == s.name))
                        .id(FlowCard.scrollID(s.name))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(s.title)
                        .accessibilityValue(s.spoken(now: data.now, calendar: data.calendar))
                        .accessibilityHint("看整张图")
                        .accessibilityAddTraits(.isButton)
                    }
                    ForEach(0..<max(0, start + n - list.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 电脑：方向键在卡之间走，回车打开
    @ViewBuilder private func keyboard(_ list: [FlowSummary], @ViewBuilder _ content: () -> some View) -> some View {
        #if os(macOS)
        content()
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
                let step = switch press.key { case .leftArrow: -1; case .rightArrow: 1; case .upArrow: -columns; default: columns }
                let now = list.firstIndex { $0.name == cursor }
                // 第一下先落在上次看的那张
                let to = now.map { $0 + step } ?? list.firstIndex { $0.name == lastSeen } ?? 0
                guard list.indices.contains(to) else { return .handled }
                cursor = list[to].name
                scrollTo(FlowCard.scrollID(list[to].name))
                return .handled
            }
            .onKeyPress(.return) {
                guard let c = cursor, list.contains(where: { $0.name == c }) else { return .ignored }
                open(.flow(c, step: nil))
                return .handled
            }
            .onAppear { focused = true }
        #else
        content()
        #endif
    }
}

/// 卡片按下、悬停、方向键选中的样子
private struct FlowCardStyle: ButtonStyle {
    var ringed = false
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                    .strokeBorder(ringed ? Color.accentColor : Color.primary.opacity(hovering ? 0.28 : 0), lineWidth: ringed ? 3 : 1.5)
            }
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            .onHover { hovering = $0 }
    }
}

struct FlowCard: View {
    let summary: FlowSummary
    var lastSeen = false
    let now: Date
    let calendar: Calendar

    static func scrollID(_ name: String) -> String { "flow-card:" + name }

    var body: some View {
        let s = summary
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Text(s.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let why = s.foldedWhy { BoardChip(text: why).fixedSize() }
                    if lastSeen { BoardChip(text: "上次看的", icon: "eye").fixedSize() }
                }
                if !s.goal.isEmpty { Text(s.goal).font(.boardMid).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            if let why = s.problem {
                Label("画不出来：\(why)", systemImage: "exclamationmark.triangle.fill").font(.boardMid).foregroundStyle(Theme.red)
                updated
            } else if s.total == 0 {
                Text("还没有步骤").font(.boardMid).foregroundStyle(Theme.quiet)
                updated
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    FlowSegmentBar(segments: s.segments, height: 10)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) { count; Spacer(minLength: Theme.Space.s); updated }
                        VStack(alignment: .leading, spacing: 2) { count; updated }
                    }
                }
                if s.foldedWhy == nil { now(s) }
            }
            if s.hasBlockingIssue { BoardChip(text: "图里有写得不对的地方", icon: "exclamationmark.triangle", tint: Theme.red) }
            if s.stale { BoardChip(text: "可能过期了", icon: "exclamationmark.triangle", tint: Theme.orange) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .boardCard()
    }

    private var count: some View { Text("做完 \(summary.done) / 共 \(summary.total)").font(.boardMid.weight(.medium).monospacedDigit()) }
    private var updated: some View { Text(summary.updatedText(now: now, calendar: calendar)).font(.boardSmall).foregroundStyle(Theme.quiet) }

    /// 轮到你的、在做的
    @ViewBuilder private func now(_ s: FlowSummary) -> some View {
        if !s.yours.isEmpty {
            line("person.fill", BoardColor.you, Text("轮到你 \(s.yours.count) 步").font(.boardMid.weight(.bold)).foregroundStyle(Theme.orange), FlowSummary.names(s.yours))
                .padding(.horizontal, 10).padding(.vertical, Theme.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BoardColor.you.opacity(0.13), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        if !s.doing.isEmpty {
            line("ellipsis", BoardColor.agent, Text("在做 \(s.doing.count) 步").font(.boardMid.weight(.semibold)).foregroundStyle(Theme.blue), FlowSummary.names(s.doing))
                .padding(.horizontal, 10)
        } else {
            let ready = s.count(.agentReady)
            line("pause", Theme.quiet, Text(ready > 0 ? "没有在做的，后台有 \(ready) 步能开工" : "没有在做的").font(.boardMid).foregroundStyle(Theme.quiet), "")
                .padding(.horizontal, 10)
        }
    }

    private func line(_ icon: String, _ tint: Color, _ head: Text, _ names: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Image(systemName: icon).font(.boardMid.weight(.bold)).foregroundStyle(tint).frame(minWidth: 18)
            VStack(alignment: .leading, spacing: 1) {
                head
                if !names.isEmpty { Text(names).font(.boardMid).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

extension FlowSummary {
    /// 最多念两步的名字，名字不截断
    static func names(_ list: [String]) -> String {
        list.prefix(2).joined(separator: "、") + (list.count > 2 ? "，还有 \(list.count - 2) 步" : "")
    }

    func updatedText(now: Date, calendar: Calendar) -> String {
        updated.map { "更新 \(BoardFmt.stamp($0, now: now, calendar: calendar))" } ?? "没写更新时间"
    }

    /// 读屏：先说要紧的
    func spoken(now: Date, calendar: Calendar) -> String {
        var out: [String] = []
        if let foldedWhy { out.append(foldedWhy) }
        if let problem { out.append("画不出来，\(problem)") }
        else if total == 0 { out.append("还没有步骤") }
        else {
            if foldedWhy == nil, !yours.isEmpty { out.append("轮到你 \(yours.count) 步，\(Self.names(yours))") }
            if foldedWhy == nil, !doing.isEmpty { out.append("在做 \(doing.count) 步，\(Self.names(doing))") }
            out.append("做完 \(done) 步，共 \(total) 步")
        }
        if !goal.isEmpty { out.append("做成 \(goal)") }
        if hasBlockingIssue { out.append("图里有写得不对的地方") }
        if stale { out.append("可能过期了") }
        out.append(updatedText(now: now, calendar: calendar))
        return out.joined(separator: "。")
    }
}

// MARK: - 电脑左边的窄卡

struct FlowSideList: View {
    let overview: FlowOverview
    let current: String
    let select: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ForEach(overview.open) { row($0) }
            if !overview.folded.isEmpty {
                // 正在看的就在里面时展开着，不然左边找不到它
                let inside = overview.folded.contains { $0.name == current }
                BoardFold("做完的、收起的 \(overview.folded.count) 张", open: inside) {
                    ForEach(overview.folded) { row($0) }
                }
                .id(inside)      // 展开与否只认初值，用快捷键走进来时要重建
            }
        }
    }

    private func row(_ s: FlowSummary) -> some View {
        let on = s.name == current
        return Button { select(s.name) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(s.title).font(.body.weight(on ? .semibold : .medium)).multilineTextAlignment(.leading)
                if s.problem != nil {
                    Label("画不出来", systemImage: "exclamationmark.triangle.fill").font(.boardSmall).foregroundStyle(Theme.red)
                } else {
                    if s.total > 0 { FlowSegmentBar(segments: s.segments, height: 7) }
                    HStack(spacing: 6) {
                        Text("\(s.done) / \(s.total)").font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet)
                        Spacer(minLength: 0)
                        if let why = s.foldedWhy { Text(why).font(.boardSmall).foregroundStyle(Theme.quiet) }
                        else if !s.yours.isEmpty { BoardChip(text: "轮到你 \(s.yours.count)", icon: "person.fill", tint: Theme.orange) }
                        else if !s.doing.isEmpty { BoardChip(text: "在做 \(s.doing.count)", icon: "ellipsis", tint: Theme.blue) }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BoardColor.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.07), lineWidth: on ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.title)
        .accessibilityValue(s.foldedWhy ?? (s.problem != nil ? "画不出来" : "轮到你 \(s.yours.count) 步，在做 \(s.doing.count) 步，做完 \(s.done) 步，共 \(s.total) 步"))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - 进度条

/// 一段怎么画。颜色和图里的圆点一致：绿 = 做完，橙 = 你，蓝 = 后台，空心 = 在等；在做的画斜纹，不看颜色也分得出
extension FlowSegment.Kind {
    var tint: Color {
        switch self {
        case .done: BoardColor.third
        case .doingYou, .yours: BoardColor.you
        case .doing, .agentReady: BoardColor.agent
        case .broken: Theme.red
        case .waiting: Theme.quiet
        }
    }
    var icon: String {
        switch self {
        case .done: FlowPhase.done.icon
        case .doingYou, .doing: FlowPhase.doing.icon
        case .yours: FlowPhase.yours.icon
        case .agentReady: FlowPhase.agentReady.icon
        case .broken: FlowPhase.broken.icon
        case .waiting: FlowPhase.waiting.icon
        }
    }
}

struct FlowSwatch: View {
    let kind: FlowSegment.Kind
    var radius: CGFloat = 3

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        switch kind {
        case .waiting: shape.strokeBorder(kind.tint.opacity(0.75), lineWidth: 1.2)
        case .doing, .doingYou:
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(kind.tint.opacity(0.3)))
                var p = Path()
                for x in stride(from: -size.height, to: size.width + size.height, by: 6) {
                    p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                ctx.stroke(p, with: .color(kind.tint), lineWidth: 3)
            }
            .clipShape(shape)
        default: shape.fill(kind.tint)
        }
    }
}

struct FlowSegmentBar: View {
    let segments: [FlowSegment]
    var height: CGFloat = 10

    var body: some View {
        let n = CGFloat(max(segments.reduce(0) { $0 + $1.count }, 1))
        GeometryReader { g in
            let room = g.size.width - CGFloat(max(segments.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(segments, id: \.kind) { s in FlowSwatch(kind: s.kind).frame(width: max(3, room * CGFloat(s.count) / n)) }
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// 进度条的图例；给了 `counts` 就带上几步
struct FlowSegmentKey: View {
    var kinds: [FlowSegment.Kind]
    var counts: [FlowSegment.Kind: Int] = [:]

    var body: some View {
        FlowWrap(spacing: 12, lineSpacing: 4) {
            ForEach(kinds, id: \.self) { k in
                HStack(spacing: 4) {
                    FlowSwatch(kind: k, radius: 2).frame(width: 14, height: 9)
                    Image(systemName: k.icon).font(.system(size: 9, weight: .bold)).foregroundStyle(k.tint)
                    Text(k.rawValue + (counts[k].map { " \($0)" } ?? "")).font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
