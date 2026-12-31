import SwiftUI
import LifeOSCore

// 看板“推进图”：同一份 `派活/推进/<名>.json`，先后关系图和时间图两种看法。能不能开工、关键路径都是 FlowAnalysis 算的。

/// 一张图。手机推进来看；电脑宽窗口左边一直是名单，窄的只有图。
/// 电脑上自己管滚动（名单和图各滚各的），外面不要再套 ScrollView
struct BoardFlowPage: View {
    let data: BoardData
    let name: String
    var step: String? = nil
    @AppStorage(FlowLastSeen.key) private var lastSeen = ""
    @AppStorage("boardFlowMode") private var mode = "order"
    @State private var selected: String?
    @State private var width: CGFloat = 0
    @Environment(\.openBoard) private var open
    #if os(iOS)
    /// 在图里换到了别的一张（不往导航栈里再压一层，返回还是回总览）
    @State private var switched: String?
    /// 带来的那一步弹过了：从文档返回时别再弹一次
    @State private var arrived = false
    #endif

    private var shown: String {
        #if os(iOS)
        switched ?? name
        #else
        name
        #endif
    }

    private func go(_ to: String) {
        selected = nil
        #if os(iOS)
        switched = to
        #else
        open(.flow(to, step: nil))
        #endif
    }

    private struct Target: Equatable { var name: String; var step: String? }

    var body: some View {
        let overview = data.flowOverview
        layout(overview)
            .onChange(of: Target(name: name, step: step), initial: true) { _, t in arrive(t) }
            .onChange(of: shown, initial: true) { lastSeen = shown }
    }

    private func arrive(_ t: Target) {
        #if os(iOS)
        guard !arrived, let step = t.step else { return }
        arrived = true
        // 等推进来的动画走完再弹详情，不然弹层会被吞掉
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if switched == nil { selected = step }
        }
        #else
        selected = t.step
        #endif
    }

    #if os(macOS)
    private func layout(_ overview: FlowOverview) -> some View {
        GeometryReader { g in
            let wide = g.size.width >= 860
            HStack(alignment: .top, spacing: Theme.Space.l) {
                if wide {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        steering(overview)
                        ScrollView { FlowSideList(overview: overview, current: shown, select: go).padding(.bottom, Theme.Space.xl) }
                            .scrollIndicators(.never)
                    }
                    .frame(width: 224)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    if !wide { steering(overview) }
                    ScrollView { content.padding(.bottom, Theme.Space.xl) }.id(shown)      // 换图回到顶上
                }
            }
        }
        .background {
            // Esc：先收起点开的那步，再回总览
            Button("") { if selected != nil { selected = nil } else { open(.tab(.flow)) } }
                .keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private func steering(_ overview: FlowOverview) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Button { open(.tab(.flow)) } label: { Label("所有推进图", systemImage: "chevron.left") }.help("回到总览（Esc）")
            Spacer(minLength: 0)
            // 快捷键登记的动作不会跟着更新：换了图，或者看着的时候名单顺序变了、少了一张，都要重建按钮
            let near = overview.neighbors(of: shown)
            Group {
                hop(overview, forward: false).keyboardShortcut(.upArrow, modifiers: [.command, .option])
                hop(overview, forward: true).keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .id([shown, near.previous?.name ?? "", near.next?.name ?? ""])
        }
        .buttonStyle(.borderless)
        .font(.boardMid)
        .frame(height: 22)
    }
    #else
    private func layout(_ overview: FlowOverview) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    hop(overview, forward: false)
                    hop(overview, forward: true)
                }
            }
            .sheet(item: Binding(get: { selected.map(StepID.init) }, set: { selected = $0?.id })) { s in
                if let f = data.flows.first(where: { $0.name == shown }) {
                    let a = FlowAnalysis(f)
                    if let i = a.step(s.id) {
                        ScrollView { StepDetail(analysis: a, index: i, data: data, select: { selected = $0 }).padding(Theme.Space.xl) }
                            .background(BoardColor.page)
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    }
                }
            }
    }

    private struct StepID: Identifiable { let id: String }
    #endif

    /// 上一张 / 下一张：按总览里的顺序。用上下箭头，免得和“返回”的左箭头混
    private func hop(_ overview: FlowOverview, forward: Bool) -> some View {
        let n = overview.neighbors(of: shown), to = forward ? n.next : n.previous
        let label = (forward ? "下一张" : "上一张") + (to.map { "：\($0.title)" } ?? "，没有了")
        return Button { if let to { go(to.name) } } label: { Image(systemName: forward ? "chevron.down" : "chevron.up") }
            .disabled(to == nil)
            .accessibilityLabel(label)
            .help(label + (forward ? "（⌥⌘↓）" : "（⌥⌘↑）"))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let f = data.flows.first(where: { $0.name == shown }) {
                if let why = f.problem {
                    BoardNotice(text: "“\(f.name)”这张图画不出来：\(why)", icon: "exclamationmark.triangle.fill", tint: Theme.red)
                } else {
                    page(FlowAnalysis(f))
                }
            } else {
                BoardNotice(text: "没有叫“\(shown)”的推进图，可能改名或拿走了。", icon: "questionmark.folder")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private func page(_ a: FlowAnalysis) -> some View {
        header(a)
        if !a.issues.isEmpty { IssueCard(issues: a.issues) }
        if a.steps.isEmpty {
            BoardNotice(text: "这张图还没有步骤")
        } else {
            Picker("看法", selection: $mode) {
                Text("先后关系").tag("order")
                Text("时间").tag("time")
            }
            .pickerStyle(.segmented).labelsHidden()
            .frame(maxWidth: 320, alignment: .leading)
            if width > 740 {
                HStack(alignment: .top, spacing: Theme.Space.xl) {
                    chart(a).frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: Theme.Space.l) { side(a) }.frame(width: width > 900 ? 340 : 300)
                }
            } else {
                chart(a)
                #if os(macOS)
                side(a)
                #else
                StepLists(analysis: a, select: { selected = $0 })
                #endif
            }
        }
    }

    /// 宽屏右边：点了一步看详情，没点看清单
    @ViewBuilder private func side(_ a: FlowAnalysis) -> some View {
        if let id = selected, let i = a.step(id) {
            Button { selected = nil } label: { Label("回到清单", systemImage: "chevron.left") }.buttonStyle(.borderless)
            StepDetail(analysis: a, index: i, data: data, select: { selected = $0 }).boardCard()
        } else {
            StepLists(analysis: a, select: { selected = $0 })
        }
    }

    @ViewBuilder private func chart(_ a: FlowAnalysis) -> some View {
        if mode == "time" {
            FlowTimeline(analysis: a, now: data.now, calendar: data.calendar, select: { selected = $0 }).boardCard()
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                // 再大图就散成一长条了；下面的清单和详情跟着系统字号走
                FlowGraph(analysis: a, selected: $selected).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                Divider()
                FlowLegend()
                Text(criticalText(a)).font(.boardSmall).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
            .boardCard(padding: Theme.Space.m)
        }
    }

    private func criticalText(_ a: FlowAnalysis) -> String {
        if let why = a.criticalNote { return why + "。" }
        let names = a.criticalPath.map { a.steps[$0].title }.joined(separator: " → ")
        return "粗线是关键路径，最长的一串，它拖整件事就拖：\(names)。加起来约 \(StepDuration.text(a.criticalMinutes))，不含等人的时间。" + a.criticalCaveats.map { "注意：" + $0 + "。" }.joined()
    }

    @ViewBuilder private func header(_ a: FlowAnalysis) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(a.flow.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if !a.flow.isActive { BoardChip(text: a.flow.status) }
                }
                if !a.flow.goal.isEmpty { Text("做成：\(a.flow.goal)").font(.boardMid).foregroundStyle(Theme.quiet) }
            }
            if !a.steps.isEmpty { FlowProgressBar(analysis: a) }
            let foot = [a.flow.project, a.flow.updated.map { "图更新到 \(BoardFmt.stamp($0, now: data.now, calendar: data.calendar))" } ?? "图没写更新时间", data.zoneNote ?? ""].filter { !$0.isEmpty }
            Text(foot.joined(separator: " · ")).font(.boardSmall).foregroundStyle(Theme.quiet)
            if data.projects.contains(where: { $0.title == a.flow.project && ProjectPulse.make($0, flows: [a.flow], now: data.now, calendar: data.calendar).flowStale }) {
                BoardChip(text: "项目卡有新进展，这张图三天没更新，可能过期了", icon: "exclamationmark.triangle", tint: Theme.orange)
            }
            if !a.flow.note.isEmpty { Text(a.flow.note).font(.boardSmall).foregroundStyle(Theme.quiet) }
        }
        .boardCard()
    }
}

// MARK: - 样子

/// 一步的处境怎么画：颜色之外，圆的实心 / 空心、角标和文字都能分出来
extension FlowPhase {
    var icon: String {
        switch self {
        case .yours: "person.fill"
        case .agentReady: "play.fill"
        case .doing: "ellipsis"
        case .waiting: "hourglass"
        case .broken: "exclamationmark"
        case .done: "checkmark"
        case .dropped: "xmark"
        }
    }
}

/// 图和清单里的圆点：实心 = 现在能做，空心 = 在等，淡绿底打勾 = 做完，虚线圈 = 可选
struct FlowDot: View {
    let phase: FlowPhase
    let owner: FlowOwner
    let label: String
    var optional = false
    var size: CGFloat = 34

    private var tint: Color { phase == .broken ? Theme.red : owner == .you ? BoardColor.you : BoardColor.agent }
    private var filled: Bool { [.yours, .agentReady, .doing].contains(phase) }
    private var finished: Bool { phase == .done || phase == .dropped }

    var body: some View {
        ZStack {
            Circle().fill(BoardColor.card)
            if finished {
                // 做完 = 淡绿底加勾，和进度条的绿是一回事；不做了 = 灰
                Circle().fill(phase == .done ? BoardColor.third.opacity(0.2) : BoardColor.muted.opacity(0.45))
                Image(systemName: phase.icon).font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(phase == .done ? BoardColor.third : Theme.quiet)
            } else {
                if filled { Circle().fill(tint).padding(optional ? size * 0.11 : 0) }
                if !filled || optional { Circle().strokeBorder(tint, style: StrokeStyle(lineWidth: size > 20 ? 2 : 1.5, dash: optional ? [size * 0.1, size * 0.08] : [])) }
                Text(label).font(.system(size: size * (label.count > 2 ? 0.3 : 0.42), weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(filled ? BoardColor.onFill : .primary).padding(3)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if filled || phase == .broken {
                Image(systemName: phase.icon).font(.system(size: size * 0.24, weight: .bold)).foregroundStyle(tint)
                    .frame(width: size * 0.46, height: size * 0.46)
                    .background(BoardColor.card, in: Circle())
                    .overlay(Circle().strokeBorder(tint, lineWidth: 1.2))
                    .offset(x: size * 0.16, y: -size * 0.12)
            }
        }
        .background { if phase == .yours || phase == .agentReady { Circle().fill(tint.opacity(0.18)).padding(-size * 0.16) } }
        .accessibilityHidden(true)
    }
}

/// 整张图走到哪：一条分段的进度条，下面写每段几步
struct FlowProgressBar: View {
    let analysis: FlowAnalysis

    var body: some View {
        let parts = analysis.segments
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            FlowSegmentBar(segments: parts)
            FlowSegmentKey(kinds: parts.map(\.kind), counts: Dictionary(uniqueKeysWithValues: parts.map { ($0.kind, $0.count) }))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("一共 \(analysis.steps.count) 步：" + parts.map { "\($0.kind.rawValue) \($0.count) 步" }.joined(separator: "，"))
    }
}

/// 排不下就换行
struct FlowWrap: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, h: CGFloat = 0, w: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + s.width > width { x = 0; y += h + lineSpacing; h = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing; h = max(h, s.height); w = max(w, x - spacing)
        }
        return (points, CGSize(width: min(w, width), height: y + h))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { rows(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, rows(bounds.width, subviews).points) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

private struct FlowLegend: View {
    var body: some View {
        FlowWrap(spacing: 14, lineSpacing: 8) {
            item(.yours, .you, "轮到你")
            item(.agentReady, .agent, "后台能做")
            item(.doing, .agent, "在做")
            item(.waiting, .agent, "空心：在等前面")
            item(.done, .agent, "做完")
            item(.waiting, .agent, "虚线：没有也行", optional: true)
            HStack(spacing: 5) {
                Capsule().fill(Color.primary).frame(width: 18, height: 4)
                Text("关键路径")
            }
        }
        .font(.boardSmall).foregroundStyle(Theme.quiet)
        .accessibilityHidden(true)
    }

    private func item(_ p: FlowPhase, _ o: FlowOwner, _ t: String, optional: Bool = false) -> some View {
        HStack(spacing: 6) { FlowDot(phase: p, owner: o, label: "", optional: optional, size: 16); Text(t) }
    }
}

private struct IssueCard: View {
    let issues: [FlowIssue]
    var body: some View {
        let bad = issues.contains(where: \.blocking)
        VStack(alignment: .leading, spacing: 6) {
            Label(bad ? "图里有写得不对的地方，下面的判断可能不准" : "提醒", systemImage: bad ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.boardMid.weight(.semibold)).foregroundStyle(bad ? Theme.red : Theme.orange)
            ForEach(Array(issues.prefix(8).enumerated()), id: \.offset) { _, i in
                Text("• " + i.text).font(.boardMid).fixedSize(horizontal: false, vertical: true)
            }
            if issues.count > 8 { Text("还有 \(issues.count - 8) 处").font(.boardSmall).foregroundStyle(Theme.quiet) }
        }
        .boardCard()
    }
}

// MARK: - 先后关系图

struct FlowGraph: View {
    let analysis: FlowAnalysis
    @Binding var selected: String?
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1

    /// 圆点跟着字号长大一点，但不无限长大
    private var dot: CGFloat { 34 * min(scale, 1.5) }
    private var labelHeight: CGFloat { 31 * scale }
    private var gap: CGFloat { 36 }
    private var top: CGFloat { dot * 0.3 }
    private var rowHeight: CGFloat { dot + 5 + labelHeight + gap }
    private func y(_ row: Int) -> CGFloat { top + CGFloat(row) * rowHeight + dot / 2 }

    var body: some View {
        let wide = width > 560
        let layout = FlowLayout.make(analysis, width: width, minNode: (wide ? 92 : 68) * scale, maxNode: (wide ? 140 : 104) * scale, maxPerRow: 7)
        let lit = selected.flatMap(analysis.step).map(analysis.related)
        ZStack(alignment: .topLeading) {
            Color.clear
            Edges(lines: layout.lines, critical: analysis.criticalEdges, optional: analysis.optional, lit: lit, dot: dot, rowHeight: rowHeight, y: y)
                .accessibilityHidden(true)
            ForEach(layout.nodes, id: \.step) { n in node(n, lit: lit) }
        }
        .frame(height: layout.rowCount == 0 ? 200 : CGFloat(layout.rowCount) * rowHeight - gap + top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func node(_ n: FlowLayout.Node, lit: Set<Int>?) -> some View {
        let s = analysis.steps[n.step], phase = analysis.phases[n.step], on = selected == s.id
        return Button { withAnimation(.easeOut(duration: 0.2)) { selected = on ? nil : s.id } } label: {
            VStack(spacing: 5) {
                FlowDot(phase: phase, owner: s.owner, label: s.id, optional: analysis.optional[n.step], size: dot)
                Text(s.title)
                    .font(.boardSmall.weight(phase == .yours || phase == .agentReady || on ? .semibold : .regular))
                    .foregroundStyle(s.isFinished ? Theme.quiet : .primary)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                    .padding(.horizontal, 3)
                    .background(BoardColor.card)          // 线从字后面过，不压字
                    .frame(maxWidth: .infinity, maxHeight: labelHeight, alignment: .top)
            }
            .frame(width: n.width, height: dot + 5 + labelHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(lit.map { $0.contains(n.step) ? 1 : 0.22 } ?? 1)
        .overlay(alignment: .top) { if on { Circle().strokeBorder(Color.primary, lineWidth: 2.5).frame(width: dot + 8, height: dot + 8).offset(y: -4).allowsHitTesting(false) } }
        .position(x: n.x, y: top + CGFloat(n.row) * rowHeight + (dot + 5 + labelHeight) / 2)
        .accessibilityLabel("第 \(s.id) 步，\(s.title)")
        .accessibilityValue(StepText.spoken(analysis, n.step))
        .accessibilityHint("看这一步的详情")
    }

    private struct Edges: View {
        let lines: [FlowLayout.Line]
        let critical: Set<[Int]>
        let optional: [Bool]
        let lit: Set<Int>?
        let dot: CGFloat
        let rowHeight: CGFloat
        let y: (Int) -> CGFloat

        var body: some View {
            Canvas { ctx, _ in
                for pass in 0...1 {
                    for l in lines {
                        let main = critical.contains([l.from, l.to])
                        guard main == (pass == 1) else { continue }
                        let on = lit.map { $0.contains(l.from) && $0.contains(l.to) } ?? true
                        let dashed = !l.hard || optional[l.from]
                        let color = main ? Color.primary : lit != nil && on ? Color.secondary : BoardColor.edge
                        let p = path(l)
                        ctx.opacity = on ? 1 : 0.15
                        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: main ? 3.5 : 1.4, lineCap: .round, lineJoin: .round, dash: dashed ? [4, 4] : []))
                        if let e = l.points.last {
                            // 箭头尖顶着下一步的圆
                            let tip = CGPoint(x: e.x, y: y(e.row) - dot / 2 - 1), a: CGFloat = main ? 6 : 4
                            var h = Path()
                            h.move(to: tip); h.addLine(to: CGPoint(x: tip.x - a, y: tip.y - a * 1.5)); h.addLine(to: CGPoint(x: tip.x + a, y: tip.y - a * 1.5)); h.closeSubpath()
                            ctx.fill(h, with: .color(color))
                        }
                    }
                }
            }
        }

        /// 从圆心往下出发，每过一行在行间的空当里拐弯，窄道里走直线
        private func path(_ l: FlowLayout.Line) -> Path {
            var p = Path()
            guard let f = l.points.first else { return p }
            p.move(to: CGPoint(x: f.x, y: y(f.row) + dot / 2))
            for (a, b) in zip(l.points, l.points.dropFirst()) {
                let end = y(b.row) - dot / 2 - (b == l.points.last ? 5 : 0)
                // 这一行的字以下才开始拐
                let bend = y(b.row) - dot / 2 - 34
                p.addLine(to: CGPoint(x: a.x, y: bend))
                let mid = (bend + end) / 2
                p.addCurve(to: CGPoint(x: b.x, y: end), control1: CGPoint(x: a.x, y: mid), control2: CGPoint(x: b.x, y: mid))
            }
            return p
        }
    }
}

// MARK: - 文字

enum StepText {
    static func facts(_ a: FlowAnalysis, _ i: Int) -> String {
        let s = a.steps[i]
        var out = [s.agent.isEmpty ? s.owner.label : "\(s.owner.label)（\(s.agent)）"]
        if let m = s.estimate, !s.isFinished { out.append("约 \(StepDuration.text(m))") }
        let w = a.waitingFor(i)
        if a.phases[i] == .waiting, !w.isEmpty { out.append("等“" + w.prefix(2).map { a.steps[$0].title }.joined(separator: "”“") + "”" + (w.count > 2 ? "等 \(w.count) 步" : "")) }
        if !s.isFinished {
            if a.optional[i] { out.append("没有也行") } else if a.blockedCount[i] > 0, a.phases[i] != .waiting { out.append("后面 \(a.blockedCount[i]) 步都等它") }
        }
        return out.joined(separator: " · ")
    }

    static func spoken(_ a: FlowAnalysis, _ i: Int) -> String {
        a.phases[i].rawValue + "，" + facts(a, i) + (a.criticalPath.contains(i) ? "，在关键路径上" : "")
    }
}

/// 图下面的清单：名字写全，按处境分组
struct StepLists: View {
    let analysis: FlowAnalysis
    let select: (String) -> Void

    var body: some View {
        ForEach([FlowPhase.broken, .yours, .agentReady, .doing, .waiting], id: \.self) { p in
            let list = analysis.indices(p)
            if !list.isEmpty { BoardSection(title: p == .agentReady ? "后台现在能做" : p.rawValue, note: "\(list.count) 步") { rows(list) } }
        }
        let done = analysis.indices(.done) + analysis.indices(.dropped)
        if !done.isEmpty { BoardFold("做完的 \(done.count) 步") { rows(done) } }
    }

    private struct Row: Identifiable { let id: Int }
    private func rows(_ list: [Int]) -> some View {
        BoardRows(items: list.map(Row.init)) { r in
            let s = analysis.steps[r.id]
            Button { select(s.id) } label: {
                HStack(alignment: .top, spacing: Theme.Space.m) {
                    FlowDot(phase: analysis.phases[r.id], owner: s.owner, label: s.id, optional: analysis.optional[r.id], size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.body.weight(.medium))
                        Text(StepText.facts(analysis, r.id)).font(.boardSmall).foregroundStyle(Theme.quiet)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("第 \(s.id) 步，\(s.title)")
            .accessibilityValue(StepText.spoken(analysis, r.id))
        }
    }
}

/// 一步的详情
struct StepDetail: View {
    let analysis: FlowAnalysis
    let index: Int
    let data: BoardData
    let select: (String) -> Void
    @Environment(\.openBoard) private var open
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let s = analysis.steps[index], phase = analysis.phases[index]
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                FlowDot(phase: phase, owner: s.owner, label: s.id, optional: analysis.optional[index], size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    FlowWrap(spacing: 6, lineSpacing: 4) {
                        BoardChip(text: phase.rawValue, icon: phase.icon, tint: phase == .broken ? Theme.red : phase == .yours ? Theme.orange : phase == .agentReady ? Theme.blue : Theme.quiet)
                        if analysis.criticalPath.contains(index) { BoardChip(text: "关键路径") }
                        if analysis.optional[index], !s.isFinished { BoardChip(text: "没有也行") }
                    }
                }
            }
            if !s.goal.isEmpty { field("目标", s.goal) }
            field("谁做", s.agent.isEmpty ? s.owner.label : "\(s.owner.label)（\(s.agent)）")
            steps("要等", s.after, soft: false)
            if !s.better.isEmpty { steps("有更好，没有也行", s.better, soft: true) }
            let next = analysis.followers(index).map { analysis.steps[$0].id }
            if !next.isEmpty { steps("做完以后能接着做", next, soft: false) }
            if !s.doneWhen.isEmpty { field("怎样算做完", s.doneWhen) }
            field("估计多久", s.estimate.map { "约 \(StepDuration.text($0))，不含等人的时间" } ?? (s.isFinished ? "没记" : "没估"))
            if let d = dates(s) { field("日期", d) }
            if !s.note.isEmpty { field("备注", s.note) }
            if !s.link.isEmpty, let d = BoardDestination(path: s.link) {
                Button {
                    #if os(iOS)
                    dismiss()          // 收起详情再推进去；电脑上没有弹层，dismiss 会关窗口
                    #endif
                    open(d)
                } label: { Label("打开相关的文档", systemImage: "doc.text") }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k).font(.boardSmall).foregroundStyle(Theme.quiet)
            Text(v).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func steps(_ k: String, _ ids: [String], soft: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(k).font(.boardSmall).foregroundStyle(Theme.quiet)
            if ids.isEmpty { Text("不用等，随时能开始").font(.body) }
            ForEach(ids, id: \.self) { id in
                if let i = analysis.step(id) {
                    Button { select(id) } label: {
                        HStack(spacing: Theme.Space.s) {
                            FlowDot(phase: analysis.phases[i], owner: analysis.steps[i].owner, label: id, optional: analysis.optional[i], size: 22)
                            Text(analysis.steps[i].title).multilineTextAlignment(.leading)
                            Text(analysis.phases[i].rawValue).font(.boardSmall).foregroundStyle(Theme.quiet)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Label("\(id) 号，图里没有这一步", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.red)
                }
            }
        }
    }

    private func dates(_ s: FlowStep) -> String? {
        var out: [String] = []
        if let d = s.start { out.append("\(BoardFmt.date(d, data.calendar)) 开始") }
        if let d = s.end { out.append("\(BoardFmt.date(d, data.calendar)) 完成") }
        if let d = s.due { out.append("\(BoardFmt.date(d, data.calendar)) 前要好") }
        return out.isEmpty ? nil : out.joined(separator: "，")
    }
}

// MARK: - 时间（甘特图）

struct FlowTimeline: View {
    let analysis: FlowAnalysis
    let now: Date
    let calendar: Calendar
    let select: (String) -> Void

    var body: some View {
        let bars = analysis.bars(now: now)
        let missing = analysis.undated(now: now)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if bars.isEmpty {
                Text("还没有哪一步记了日期").foregroundStyle(Theme.quiet)
            } else {
                let axis = Axis(bars: bars, now: now, calendar: calendar)
                AxisLabels(axis: axis)
                ForEach(bars) { row($0, axis) }
                FlowWrap(spacing: 14, lineSpacing: 6) {
                    key { Capsule().fill(BoardColor.third).frame(width: 18, height: 8) } _: { "做过的几天" }
                    if bars.contains(where: { $0.kind == .ongoing }) { key { Capsule().fill(BoardColor.agent.opacity(0.55)).frame(width: 18, height: 8) } _: { "正在做，到今天" } }
                    if bars.contains(where: { $0.kind == .finishedOn }) { key { Diamond().fill(BoardColor.third).frame(width: 11, height: 11) } _: { "只记了哪天做完" } }
                    if bars.contains(where: { $0.kind == .planned }) { key { Circle().strokeBorder(BoardColor.agent, lineWidth: 2).frame(width: 11, height: 11) } _: { "打算这天开始" } }
                    if bars.contains(where: { $0.due != nil }) { key { Image(systemName: "flag.fill").foregroundStyle(BoardColor.you) } _: { "期限" } }
                    key { Rectangle().fill(BoardColor.you).frame(width: 2, height: 12) } _: { "今天" }
                }
                .font(.boardSmall).foregroundStyle(Theme.quiet).accessibilityHidden(true)
            }
            if !missing.isEmpty {
                Divider()
                Text("没有日期的 \(missing.count) 步，不硬编：").font(.boardSmall).foregroundStyle(Theme.quiet)
                FlowWrap(spacing: 6, lineSpacing: 6) {
                    ForEach(missing, id: \.self) { i in
                        Button { select(analysis.steps[i].id) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: analysis.phases[i].icon).imageScale(.small).foregroundStyle(analysis.steps[i].owner == .you ? Theme.orange : Theme.quiet)
                                Text(analysis.steps[i].title)
                            }
                            .font(.boardSmall).padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(analysis.steps[i].id) 步，\(analysis.steps[i].title)，\(analysis.phases[i].rawValue)")
                    }
                }
            }
        }
    }

    private func key(@ViewBuilder _ mark: () -> some View, _ text: () -> String) -> some View { HStack(spacing: 5) { mark(); Text(text()) } }

    private func row(_ b: FlowBar, _ axis: Axis) -> some View {
        let s = analysis.steps[b.step]
        return Button { select(s.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { name(s); Spacer(minLength: Theme.Space.s); dates(b) }
                    VStack(alignment: .leading, spacing: 2) { name(s); dates(b) }
                }
                GeometryReader { g in
                    let w = g.size.width, h = g.size.height
                    ForEach(axis.ticks, id: \.self) { t in Rectangle().fill(BoardColor.grid).frame(width: 1).offset(x: axis.x(t) * w) }
                    Rectangle().fill(BoardColor.you).frame(width: 2).offset(x: axis.x(now) * w - 1)
                    mark(b, axis, w, h)
                    if let d = b.due { Image(systemName: "flag.fill").font(.system(size: 11)).foregroundStyle(BoardColor.you).position(x: axis.mid(d) * w, y: h / 2) }
                }
                .frame(height: 16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(s.id) 步，\(s.title)，\(when(b))")
    }

    private func name(_ s: FlowStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(s.id).font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet).frame(minWidth: 18, alignment: .leading)
            Text(s.title).font(.boardMid.weight(.medium)).multilineTextAlignment(.leading)
        }
    }

    private func dates(_ b: FlowBar) -> some View { Text(when(b)).font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet) }

    @ViewBuilder private func mark(_ b: FlowBar, _ axis: Axis, _ w: CGFloat, _ h: CGFloat) -> some View {
        switch b.kind {
        case .span, .ongoing:
            // 整天整天地画：开始那天的早上到完成那天的晚上
            let x0 = axis.x(calendar.startOfDay(for: b.start)) * w
            let x1 = (b.kind == .ongoing ? axis.x(now) : axis.x(axis.nextDay(b.end))) * w
            Capsule().fill(b.kind == .span ? BoardColor.third : BoardColor.agent.opacity(0.55)).frame(width: max(6, x1 - x0 - 2), height: 10).offset(x: x0 + 1, y: (h - 10) / 2)
        case .finishedOn: Diamond().fill(BoardColor.third).frame(width: 13, height: 13).position(x: axis.mid(b.start) * w, y: h / 2)
        case .planned: Circle().strokeBorder(BoardColor.agent, lineWidth: 2).frame(width: 12, height: 12).position(x: axis.mid(b.start) * w, y: h / 2)
        case .dueOnly: EmptyView()
        }
    }

    private func when(_ b: FlowBar) -> String {
        let f = { (d: Date) in BoardFmt.string(d, "M-d", calendar) }
        switch b.kind {
        case .span: return calendar.isDate(b.start, inSameDayAs: b.end) ? f(b.start) : "\(f(b.start)) 到 \(f(b.end))"
        case .ongoing: return "\(f(b.start)) 开始"
        case .finishedOn: return "\(f(b.start)) 做完"
        case .planned: return "打算 \(f(b.start)) 开始"
        case .dueOnly: return "\(f(b.start)) 前"
        }
    }

    struct Diamond: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath()
            return p
        }
    }

    /// 横轴：从最早那天到最晚那天（含今天）
    struct Axis {
        let start: Date
        let end: Date
        let ticks: [Date]
        let calendar: Calendar

        init(bars: [FlowBar], now: Date, calendar: Calendar) {
            self.calendar = calendar
            let all = bars.flatMap { [$0.start, $0.end] + ($0.due.map { [$0] } ?? []) } + [now]
            start = calendar.startOfDay(for: all.min()!)
            let last = calendar.startOfDay(for: all.max()!)
            end = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86400)
            let days = max(1, calendar.dateComponents([.day], from: start, to: end).day ?? 1)
            let step = max(1, Int((Double(days) / 6).rounded(.up)))
            var t: [Date] = []
            var i = 0
            while i < days, let d = calendar.date(byAdding: .day, value: i, to: start) { t.append(d); i += step }
            ticks = t
        }

        func nextDay(_ d: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: d)) ?? d }
        func x(_ d: Date) -> CGFloat { CGFloat(d.timeIntervalSince(start) / max(1, end.timeIntervalSince(start))) }
        func mid(_ d: Date) -> CGFloat { (x(calendar.startOfDay(for: d)) + x(nextDay(d))) / 2 }
    }

    struct AxisLabels: View {
        let axis: Axis
        @ScaledMetric(relativeTo: .caption2) private var height: CGFloat = 15
        var body: some View {
            GeometryReader { g in
                ForEach(axis.ticks, id: \.self) { t in Text(BoardFmt.string(t, "M-d", axis.calendar)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.quiet).fixedSize().offset(x: axis.x(t) * g.size.width + 2) }
            }
            .frame(height: height)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityHidden(true)
        }
    }
}
