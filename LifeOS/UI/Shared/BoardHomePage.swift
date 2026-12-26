import SwiftUI
import LifeOSCore

// 看板首页：有时限的 → 等你一句话 → 项目 → 新到的长文 → 用量一行。其余待办收着。

struct BoardHomePage: View {
    let data: BoardData
    @State private var width: CGFloat = 0
    @Environment(\.openBoard) private var open

    var body: some View {
        let home = data.home
        let marks = ReadingStore.shared.marks
        let fresh = Array(data.articles.filter { !marks.isRead($0) }.prefix(3))
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            if let p = data.clock.problem { BoardNotice(text: p, icon: "exclamationmark.triangle", tint: Theme.orange) }
            if let u = data.cardsUpdated {
                Text(["项目卡更新到 \(BoardFmt.stamp(u, now: data.now, calendar: data.calendar))", data.zoneNote].compactMap(\.self).joined(separator: " · "))
                    .font(.boardSmall).foregroundStyle(Theme.quiet).padding(.horizontal, Theme.Space.xs)
            }
            if width > 820 {
                HStack(alignment: .top, spacing: Theme.Space.xl) {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) { todoSections(home) }
                    VStack(alignment: .leading, spacing: Theme.Space.xl) { projectSection(home); readingSection(fresh); usageSection }
                }
            } else {
                todoSections(home)
                projectSection(home)
                readingSection(fresh)
                usageSection
            }
            more(home)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: 待办

    @ViewBuilder private func todoSections(_ home: BoardHome) -> some View {
        BoardSection(title: "有时限的", icon: "clock.badge", tint: BoardColor.you) {
            if !home.unclear.isEmpty { BoardRows(items: home.unclear) { TodoText(todo: $0) } }
            if home.timed.isEmpty {
                // 一条都没标过的时候不能说“没有”，免得真有急事被当成没有
                let marked = !home.expired.isEmpty || !home.unclear.isEmpty || home.rest.contains { $0.waitsOnUser || $0.badDeadline != nil } || home.waiting.contains { if case .todo = $0.source { true } else { false } }
                BoardNotice(text: marked || home.rest.isEmpty ? "眼下没有标了时限的事" : "待办还没标过时限，急的可能也在下面“其余”里", icon: marked || home.rest.isEmpty ? "checkmark.circle" : "info.circle")
            } else {
                BoardRows(items: home.timed) { TimedRow(todo: $0, data: data) }
            }
            if !home.expired.isEmpty {
                BoardFold("过了时限还没勾掉的 \(home.expired.count) 件") {
                    BoardRows(items: home.expired) { TimedRow(todo: $0, data: data) }
                }
            }
        }
        BoardSection(title: "等你一句话", icon: "bubble.left.and.text.bubble.right", tint: BoardColor.you, note: home.waiting.isEmpty ? nil : "你不回，后面就动不了") {
            if home.waiting.isEmpty {
                BoardNotice(text: "没有卡在你这里的事", icon: "checkmark.circle")
            } else {
                BoardRows(items: home.waiting) { WaitingRow(entry: $0) }
                if !home.waitingMore.isEmpty {
                    BoardFold("还有 \(home.waitingMore.count) 件等你", open: UserDefaults.standard.bool(forKey: "debugBoardExpand")) {
                        BoardRows(items: home.waitingMore) { WaitingRow(entry: $0) }
                    }
                }
            }
            if !home.rest.isEmpty {
                BoardFold("其余 \(home.rest.count) 件先收着", open: UserDefaults.standard.bool(forKey: "debugBoardExpand")) {
                    ForEach(home.restGroups, id: \.project) { g in
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text("\(g.project) · \(g.todos.count) 件").font(.boardMid.weight(.semibold)).foregroundStyle(Theme.quiet)
                                .padding(.horizontal, Theme.Space.xs).padding(.top, Theme.Space.xs)
                            BoardRows(items: g.todos) { RestRow(todo: $0) }
                        }
                    }
                }
            }
        }
    }

    // MARK: 项目

    @ViewBuilder private func projectSection(_ home: BoardHome) -> some View {
        BoardSection(title: "项目", icon: "square.stack.3d.up", tint: BoardColor.agent, note: "点是最近 7 天哪天有进展") {
            if home.moving.isEmpty && home.quiet.isEmpty {
                BoardNotice(text: "还没有项目卡")
            }
            if !home.moving.isEmpty { BoardRows(items: home.moving) { PulseRow(pulse: $0, data: data) } }
            if !home.quiet.isEmpty {
                BoardFold("另外 \(home.quiet.count) 个最近 7 天没动", open: home.moving.isEmpty) {
                    BoardRows(items: home.quiet) { PulseRow(pulse: $0, data: data) }
                }
            }
        }
    }

    // MARK: 长文、用量

    @ViewBuilder private func readingSection(_ fresh: [BoardArticle]) -> some View {
        if !fresh.isEmpty {
            BoardSection(title: "新到的长文", icon: "book", tint: BoardColor.third) {
                BoardRows(items: fresh) { ArticleRow(article: $0, data: data) }
            }
        }
    }

    @ViewBuilder private var usageSection: some View {
        if let u = data.usage.value, let c = u.claudeComparison(now: data.now), let total = c.total {
            BoardSection(title: "用量", icon: "chart.bar.xaxis", tint: BoardColor.agent) {
                Button { open(.tab(.data)) } label: {
                    HStack(alignment: .center, spacing: Theme.Space.m) {
                        MiniBars(values: c.days.map(\.value)).frame(width: 64, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Claude 这 7 天 \(UsageText.tokens(total))" + (c.ratio.map { "，" + UsageText.ratio($0) } ?? ""))
                                .font(.boardMid.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                            if let w = u.quota?.week {
                                Text("每周额度用了 \(Int(w.percent.rounded()))%（\(BoardFmt.stamp(w.at, now: data.now, calendar: u.calendar))看到的）")
                                    .font(.boardSmall).foregroundStyle(Theme.quiet)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.boardSmall).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .boardCard()
            }
        }
    }

    // MARK: 更多

    @ViewBuilder private func more(_ home: BoardHome) -> some View {
        let decided = data.decisions.filter { !$0.isPending || $0.isAnswered }.count
        let done = data.projects.filter { $0.status == .done && !$0.isTodoSummary }.count
        let links: [(String, String, BoardDestination)] = [
            ("所有项目" + (done > 0 ? "（含做完的 \(done) 个）" : ""), "square.stack", .allProjects),
        ] + (data.versions.isEmpty ? [] : [("各 App 的版本", "shippingbox", .allVersions)])
            + (decided > 0 ? [("定过的事 \(decided) 件", "checkmark.seal", .decided)] : [])
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(links.enumerated()), id: \.offset) { i, l in
                if i > 0 { Divider() }
                MoreLink(title: l.0, icon: l.1) { open(l.2) }
            }
            #if os(iOS)
            Divider()
            MoreLink(title: "旧派活与报告", icon: "archivebox") { open(.oldDispatch) }
            #endif
        }
        .padding(.horizontal, Theme.Space.xs)
    }
}

private struct MoreLink: View {
    let title: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: icon).font(.footnote)
                Spacer()
                Image(systemName: "chevron.right").font(.caption2)
            }
            .foregroundStyle(Theme.quiet)
            .padding(.vertical, Theme.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 行

/// 左边是时限，右边是事
private struct TimedRow: View {
    let todo: BoardTodo
    let data: BoardData
    @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 66
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = BoardFmt.deadline(todo.deadline ?? data.now, hasTime: todo.deadlineHasTime, now: data.now, calendar: data.calendar)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.m))
        layout {
            VStack(spacing: 1) {
                Text(t.big).font(.headline)
                Text(t.small).font(.caption2.weight(.medium))
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(t.soon ? Color.white : Theme.orange)
            .padding(.vertical, 6).padding(.horizontal, 4)
            .frame(width: type.isAccessibilitySize ? nil : badge)
            .background(t.soon ? AnyShapeStyle(Theme.dynamic(light: 0xC04E0C, dark: 0xB35A1F)) : AnyShapeStyle(BoardColor.you.opacity(0.12)),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement(children: .combine)
            TodoText(todo: todo, showsDeadline: false)
        }
    }
}

/// 一件待办的文字：标题、补充两行；点开看全文（链接能点）和所在项目
private struct TodoText: View {
    let todo: BoardTodo
    var showsProject = true
    /// 左边没有时限牌的地方（“其余”、项目详情）把时限写在小字里
    var showsDeadline = true
    @State private var expanded = false
    @Environment(\.openBoard) private var open
    @Environment(\.boardCalendar) private var calendar
    @Environment(\.dynamicTypeSize) private var type

    private var deadline: String? {
        guard showsDeadline, let d = todo.deadline else { return nil }
        return BoardFmt.string(d, todo.deadlineHasTime ? "M-d H:mm" : "M-d", calendar) + " 前"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if !expanded {
                        Text(todo.title).font(.body.weight(.medium)).lineLimit(type.isAccessibilitySize ? 6 : 2)
                        if !todo.detail.isEmpty { Text(todo.detail).font(.boardMid).foregroundStyle(Theme.quiet).lineLimit(type.isAccessibilitySize ? 4 : 2) }
                    }
                    ForEach(todo.refProblems, id: \.self) { BoardChip(text: $0, icon: "exclamationmark.triangle", tint: Theme.red) }
                    if let bad = todo.badDeadline { BoardChip(text: "时限没看懂：\(bad)", icon: "exclamationmark.triangle", tint: Theme.red) }
                    HStack(spacing: 6) {
                        Text([showsProject ? todo.project : nil, deadline, todo.effortLabel].compactMap(\.self).joined(separator: " · ")).font(.boardSmall).foregroundStyle(Theme.quiet)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(expanded ? 180 : 0)).accessibilityHidden(true)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "收起" : "展开全文")
            if expanded {
                MarkdownBlocks(text: todo.markdown).font(.body)
                if showsProject {
                    Button { open(.project(todo.projectID)) } label: { Label("看项目“\(todo.project)”", systemImage: "arrow.right.circle") }
                        .font(.boardMid).buttonStyle(.borderless).padding(.top, 2)
                }
            }
        }
    }
}

struct RestRow: View {
    let todo: BoardTodo
    var showsProject = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Image(systemName: icon).font(.boardMid).foregroundStyle(Theme.quiet).frame(width: 20).accessibilityHidden(true)
            TodoText(todo: todo, showsProject: showsProject)
        }
    }

    private var icon: String {
        switch todo.size {
        case .quick: "bolt"
        case .short: "pencil.line"
        case .deep: "brain"
        case .blocked: "hourglass"
        case nil: "circle"
        }
    }
}

private struct WaitingRow: View {
    let entry: WaitingEntry
    @Environment(\.openBoard) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch entry.source {
            case .todo(let t): TodoText(todo: t)
            case .decision(let d): link(.decision(d.id), "checkmark.seal")
            case .step(let flow, let id): link(.flow(flow, step: id), "point.topleft.down.to.point.bottomright.curvepath")
            }
            if entry.blocks > 0 { BoardChip(text: "后面 \(entry.blocks) 步都等它", icon: "arrow.triangle.branch", tint: Theme.orange) }
        }
    }

    private func link(_ d: BoardDestination, _ icon: String) -> some View {
        Button { open(d) } label: {
            HStack(alignment: .center, spacing: Theme.Space.s) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.body.weight(.medium))
                    if !entry.detail.isEmpty { Text(entry.detail).font(.boardMid).foregroundStyle(Theme.quiet).lineLimit(2) }
                    Label([entry.project, entry.effort].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · "), systemImage: icon)
                        .font(.boardSmall).foregroundStyle(Theme.quiet)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.boardSmall).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 一个项目：名字、7 个点、最新一句、推进图走到哪
struct PulseRow: View {
    let pulse: ProjectPulse
    let data: BoardData
    @Environment(\.openBoard) private var open
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button { open(.project(pulse.project.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.s) { name; Spacer(minLength: Theme.Space.s); WeekDots(days: pulse.days, now: data.now, calendar: data.calendar) }
                    VStack(alignment: .leading, spacing: 6) { name; WeekDots(days: pulse.days, now: data.now, calendar: data.calendar) }
                }
                if !pulse.latest.isEmpty {
                    Text(pulse.latest).font(.boardMid).foregroundStyle(Theme.quiet).lineLimit(type.isAccessibilitySize ? 5 : 2).multilineTextAlignment(.leading)
                }
                if pulse.flowTotal > 0 {
                    HStack(spacing: Theme.Space.s) {
                        Capsule().fill(Color.primary.opacity(0.08))
                            .overlay(alignment: .leading) {
                                GeometryReader { g in Capsule().fill(BoardColor.third).frame(width: g.size.width * CGFloat(pulse.flowDone) / CGFloat(pulse.flowTotal)) }
                            }
                            .frame(height: 5)
                        Text("\(pulse.flowName ?? "") \(pulse.flowDone)/\(pulse.flowTotal)").font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet).fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("推进图\(pulse.flowName ?? "")，\(pulse.flowTotal) 步做完 \(pulse.flowDone) 步")
                    if pulse.flowStale { BoardChip(text: "推进图可能过期了", icon: "exclamationmark.triangle", tint: Theme.orange) }
                }
                if !pulse.isMoving, let d = pulse.latestDay { Text("上次进展 \(BoardFmt.date(d, data.calendar))").font(.boardSmall).foregroundStyle(Theme.quiet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var name: some View {
        HStack(spacing: 6) {
            Text(pulse.project.title).font(.body.weight(.semibold)).lineLimit(type.isAccessibilitySize ? 3 : 1)
            // 平常的“进行中”不写，特别的才写
            if [.waiting, .blocked, .paused].contains(pulse.project.status) {
                BoardChip(text: pulse.project.status.rawValue, tint: pulse.project.status == .blocked ? Theme.red : Theme.quiet)
            }
        }
    }
}

/// 最近 7 天：实心 = 那天有进展，空圈 = 没有；最右是今天
struct WeekDots: View {
    let days: [Bool]
    let now: Date
    let calendar: Calendar
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 9

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, on in
                Circle().fill(on ? BoardColor.agent : .clear)
                    .overlay(Circle().strokeBorder(on ? .clear : Color.secondary.opacity(0.45), lineWidth: 1.2))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        let on = days.enumerated().filter(\.element).compactMap { calendar.date(byAdding: .day, value: $0.offset - 6, to: now) }.map { BoardFmt.date($0, calendar) }
        return on.isEmpty ? "最近 7 天没有进展" : "最近 7 天有进展的日子：" + on.joined(separator: "、")
    }
}

/// 一眼看趋势的小柱子；没记的那天留空
struct MiniBars: View {
    let values: [Double?]
    var body: some View {
        GeometryReader { g in
            let top = max(values.compactMap(\.self).max() ?? 1, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                        .fill(i == values.count - 1 ? BoardColor.agent : BoardColor.agent.opacity(0.45))
                        .frame(height: v.map { max(2, g.size.height * $0 / top) } ?? 0)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 项目详情里的两块：推进图、版本

struct ProjectExtras: View {
    let project: BoardProject
    let data: BoardData
    @Environment(\.openBoard) private var open

    var body: some View {
        let flows = data.flows.filter { $0.project == project.title }
        let versions = data.versions.filter { $0.project(in: data.projects)?.id == project.id }
        ForEach(flows) { f in
            let a = FlowAnalysis(f)
            Button { open(.flow(f.name, step: nil)) } label: {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    HStack {
                        Label("推进图：\(f.title)", systemImage: BoardTab.flow.icon).font(.headline)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.boardSmall).foregroundStyle(.tertiary)
                    }
                    if let p = f.problem { Text(p).font(.boardMid).foregroundStyle(Theme.red) } else { FlowProgressBar(analysis: a) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .boardCard()
        }
        ForEach(versions) { c in
            Button { open(.version(c.id)) } label: {
                HStack(alignment: .top) {
                    VersionCardSummary(card: c)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.boardSmall).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .boardCard()
        }
    }
}

// MARK: - 几张清单：所有项目、版本、定过的事

struct BoardAllProjects: View {
    let data: BoardData
    var body: some View {
        let all = data.projects.filter { !$0.isTodoSummary }.map { ProjectPulse.make($0, flows: data.flows, now: data.now, calendar: data.calendar) }
        let open = all.filter { $0.project.status != .done }, done = all.filter { $0.project.status == .done }
        let groups = BoardProject.groupedByVision(open.map(\.project), visionOrder: data.visionOrder)
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            ForEach(groups, id: \.vision) { g in
                BoardSection(title: g.vision ?? "没挂愿景的", icon: g.vision == nil ? "tray" : "mountain.2") {
                    BoardRows(items: g.projects.compactMap { p in open.first { $0.id == p.id } }) { PulseRow(pulse: $0, data: data) }
                }
            }
            if !done.isEmpty { BoardSection(title: "做完的", icon: "checkmark.circle") { BoardRows(items: done) { PulseRow(pulse: $0, data: data) } } }
        }
    }
}

struct BoardAllVersions: View {
    let data: BoardData
    @Environment(\.openBoard) private var open
    var body: some View {
        BoardRows(items: data.versions) { c in
            Button { open(.version(c.id)) } label: { VersionCardSummary(card: c).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
        }
    }
}

struct BoardDecidedList: View {
    let data: BoardData
    @Environment(\.openBoard) private var open
    var body: some View {
        BoardRows(items: data.decisions.filter { !$0.isPending || $0.isAnswered }) { d in
            Button { open(.decision(d.id)) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(d.title).font(.body.weight(.medium))
                    Text([d.project, d.isPending ? "回过了，等总管处理" : d.state].filter { !$0.isEmpty }.joined(separator: " · ")).font(.boardSmall).foregroundStyle(Theme.quiet)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
