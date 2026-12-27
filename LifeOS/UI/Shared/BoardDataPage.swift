import Charts
import SwiftUI
import LifeOSCore

// 看板“数据”：每张图上面一句结论，下面写数据到什么时候；没有的写“没记”，不画成 0。
// 用量来自 `派活/数据/用量.json`，专注、训练直接读健康记录。

struct BoardDataPage: View {
    let data: BoardData
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let p = data.clock.problem { BoardNotice(text: p, icon: "exclamationmark.triangle", tint: Theme.orange) }
            if let z = zoneText { Text(z).font(.boardSmall).foregroundStyle(Theme.quiet).padding(.horizontal, Theme.Space.xs) }
            // 先看 Claude 用量和自己（用户 2026-12-27 定）；以后可能换掉、停用的工具和项目统计收在下面
            if width > 860 {
                HStack(alignment: .top, spacing: Theme.Space.xl) {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) { usageMissing; claude; projects }
                    VStack(alignment: .leading, spacing: Theme.Space.xl) { quota; focus; workouts }
                }
                if usage != nil {
                    BoardFold(othersTitle, open: UserDefaults.standard.bool(forKey: "debugBoardExpand")) {
                        HStack(alignment: .top, spacing: Theme.Space.xl) {
                            VStack(alignment: .leading, spacing: Theme.Space.xl) { gemini; ledger }
                            VStack(alignment: .leading, spacing: Theme.Space.xl) { cities }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    usageMissing; claude; quota; projects; focus; workouts
                    if usage != nil { BoardFold(othersTitle, open: UserDefaults.standard.bool(forKey: "debugBoardExpand")) { VStack(alignment: .leading, spacing: Theme.Space.xl) { gemini; ledger; cities } } }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var usage: BoardUsage? { data.usage.value }

    /// 收起来也要看得到有没有要当心的
    private var othersTitle: String {
        let n = usage?.ledgerSummaries(now: data.now).reduce(0) { $0 + $1.warnings } ?? 0
        return "工具和项目：Gemini、Tripo、Flow、山石录" + (n > 0 ? "（\(n) 条要当心）" : "")
    }

    /// 日期按哪里的时间：和设备不一样，或者用量和看板分天的时区不一样时才写
    private var zoneText: String? {
        let board = BoardFmt.zoneName(data.calendar.timeZone)
        if let u = usage, u.timeZone.secondsFromGMT(for: data.now) != data.calendar.timeZone.secondsFromGMT(for: data.now) {
            return "用量按\(BoardFmt.zoneName(u.timeZone))分天，专注和训练按\(board)"
        }
        return data.zoneNote.map { "日期\($0)" }
    }

    @ViewBuilder private var usageMissing: some View {
        switch data.usage {
        case .missing: BoardNotice(text: "还没有用量数据。总管在 Mac mini 上跑过统计脚本、同步过来以后才有。", icon: "chart.bar.xaxis")
        case .broken(let why): BoardNotice(text: why, icon: "exclamationmark.triangle.fill", tint: Theme.red)
        case .ok: EmptyView()
        }
    }

    private func stamp(_ d: Date?) -> String { d.map { "数据到 \(BoardFmt.stamp($0, now: data.now, calendar: usage?.calendar ?? data.calendar))" } ?? "没写数据到什么时候" }

    // MARK: Claude

    @ViewBuilder private var claude: some View {
        if let u = usage {
            let c = u.claudeComparison(now: data.now)
            DataCard(title: "Claude 每天用量", icon: "sparkles", tint: BoardColor.agent,
                     headline: c?.total.map { "这 7 天 \(UsageText.tokens($0))" + (c?.ratio.map { "，" + UsageText.ratio($0) } ?? "") } ?? "这 7 天没记",
                     foot: stamp(u.claudeThrough) + (u.machine.isEmpty ? "" : "，只含 \(u.machine)") + "。单位是加权 token：输入 + 1.25×写缓存 + 0.1×读缓存 + 5×输出。") {
                if let c, !c.isEmpty { WeekChart(comparison: c, calendar: u.calendar, unit: .tokens) }
            }
        }
    }

    @ViewBuilder private var projects: some View {
        if let u = usage {
            let list = u.claudeProjects(now: data.now)
            let total = list.reduce(0) { $0 + $1.value }
            if let first = list.first, total > 0 {
                DataCard(title: "这 7 天花在哪", icon: "square.stack.3d.up", tint: BoardColor.agent,
                         headline: "\(first.name)最多，占 \(Int((first.value / total * 100).rounded()))%",
                         foot: stamp(u.claudeThrough) + "。后台任务按任务名粗分；主对话分不出项目，单独算。") {
                    BarList(rows: list.map { .init(name: $0.name, value: $0.value, label: UsageText.tokens($0.value)) }, tint: BoardColor.agent)
                }
            }
        }
    }

    // MARK: 额度

    @ViewBuilder private var quota: some View {
        if let u = usage {
            DataCard(title: "Claude 额度", icon: "gauge.with.dots.needle.33percent", tint: BoardColor.agent,
                     headline: u.quota.map(quotaHeadline) ?? "没记",
                     foot: u.quota == nil ? "总管看到额度以后记进来才有。" : "看到的时候记的，不是实时的。") {
                if let q = u.quota {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        QuotaMeter(name: "每周", window: q.week, now: data.now, calendar: u.calendar)
                        QuotaMeter(name: "5 小时", window: q.fiveHour, now: data.now, calendar: u.calendar)
                    }
                }
            }
        }
    }

    private func quotaHeadline(_ q: BoardUsage.Quota) -> String {
        guard let w = q.week?.percent else { return "每周的没记" }
        if let r = q.week?.resets, r <= data.now { return "每周额度已经重置，下面是重置前的" }
        return w >= 80 ? "每周用了 \(Int(w))%，大活等重置" : w >= 60 ? "每周用了 \(Int(w))%，省着点" : "每周用了 \(Int(w))%，够用"
    }

    // MARK: Gemini

    @ViewBuilder private var gemini: some View {
        if let u = usage {
            let c = u.geminiComparison(now: data.now), s = u.geminiSuccess(now: data.now)
            DataCard(title: "Gemini 调用", icon: "wand.and.stars", tint: BoardColor.third,
                     headline: s.map { "这 7 天 \($0.calls) 次，成功 \(Int((Double($0.ok) / Double($0.calls) * 100).rounded(.down)))%" } ?? "这 7 天没记",
                     foot: u.gemini == nil ? "没有数据。" : stamp(u.geminiThrough) + "。" + (s.map { $0.calls > $0.ok ? "没成的 \($0.calls - $0.ok) 次。" : "没有失败的。" } ?? "") + "剩余额度读不到。") {
                if let c, !c.isEmpty { WeekChart(comparison: c, calendar: u.calendar, unit: .times, tint: BoardColor.third) }
            }
        }
    }

    // MARK: 手记账

    @ViewBuilder private var ledger: some View {
        if let u = usage {
            let list = u.ledgerSummaries(now: data.now)
            // Tripo、Flow 没记也列出来，免得以为是 0
            let missing = ["Tripo", "Flow"].filter { n in !list.contains { $0.resource == n } }
            DataCard(title: "Tripo 和 Flow", icon: "paintbrush.pointed", tint: BoardColor.you, headline: list.isEmpty ? "没记" : nil,
                     foot: (u.ledgerThrough.map { "手记的账，最后记到 \(BoardFmt.day($0, now: data.now, calendar: u.calendar))。" } ?? "靠总管手记，还没有开始记。")) {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(list) { l in ResourceRow(item: l, now: data.now, calendar: u.calendar) }
                    if !list.isEmpty { ForEach(missing, id: \.self) { n in HStack { Text(n).font(.headline); Spacer(); Text("没记").foregroundStyle(Theme.quiet) } } }
                }
            }
        }
    }

    // MARK: 山石录

    @ViewBuilder private var cities: some View {
        if let u = usage, let list = u.cities, !list.isEmpty {
            let total = list.reduce(0) { $0 + $1.total }, been = list.reduce(0) { $0 + $1.visited }, covers = list.reduce(0) { $0 + $1.covers }
            DataCard(title: "山石录各城市", icon: "mountain.2", tint: BoardColor.third, headline: "写了 \(total) 处，去过 \(been) 处，封面还差 \(total - covers) 张",
                     foot: stamp(u.citiesAt) + "，从档案里现数的。") {
                CityBars(cities: list)
            }
        }
    }

    // MARK: 专注、训练

    private var focus: some View {
        let c = HabitWeeks.focus(data.focus, now: data.now, calendar: data.calendar)
        let last = data.focus.last?.start
        return DataCard(title: "专注时长", icon: "timer", tint: BoardColor.agent,
                        headline: c.total.map { "这 7 天 \(Fmt.hours(($0 / 6).rounded() / 10))" + (c.previousTotal.map { "，前 7 天 \(Fmt.hours(($0 / 6).rounded() / 10))" } ?? "，前 7 天没记") } ?? "这 7 天没记",
                        foot: last.map { "最后一次记是 \(BoardFmt.stamp($0, now: data.now, calendar: data.calendar))。没记不等于没做。" } ?? "还没有专注记录。") {
            if !c.isEmpty { WeekChart(comparison: c, calendar: data.calendar, unit: .minutes) }
        }
    }

    private var workouts: some View {
        let w = HabitWeeks.workouts(data.workouts, now: data.now, calendar: data.calendar)
        let last = data.workouts.max()
        return DataCard(title: "训练次数", icon: "figure.strengthtraining.traditional", tint: BoardColor.third,
                        headline: (w.last?.count).flatMap(\.self).map { "这 7 天练了 \($0) 次" } ?? "这 7 天没记",
                        foot: last.map { "最后一次记是 \(BoardFmt.day($0, now: data.now, calendar: data.calendar))。每格 7 天，最右到今天。" } ?? "还没有训练记录。") {
            if w.contains(where: { $0.count != nil }) { WorkoutChart(weeks: w, calendar: data.calendar) }
        }
    }
}

// MARK: - 卡片

/// 标题 → 一句结论 → 图 → 数据到什么时候
private struct DataCard<Content: View>: View {
    let title: String
    let icon: String
    let tint: Color
    let headline: String?
    let foot: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Label { Text(title).foregroundStyle(Theme.quiet) } icon: { Image(systemName: icon).foregroundStyle(tint) }
                    .font(.boardMid.weight(.medium))
                if let headline { Text(headline).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
            Text(foot).font(.boardSmall).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .boardCard()
    }
}

// MARK: - 图

/// 本周对上周的并排柱；点某天看数字，下面能展开成表
private struct WeekChart: View {
    enum Unit { case tokens, times, minutes
        func text(_ v: Double) -> String {
            switch self { case .tokens: UsageText.tokens(v); case .times: "\(Int(v)) 次"; case .minutes: v >= 60 ? Fmt.hours((v / 6).rounded() / 10) : "\(Int(v.rounded())) 分钟" }
        }
        /// 纵轴的单位和换算
        func axis(_ top: Double) -> (scale: Double, name: String) {
            switch self {
            case .tokens: top >= 5e7 ? (1e8, "亿") : (1e4, "万")
            case .times: (1, "次")
            case .minutes: top >= 90 ? (60, "小时") : (1, "分钟")
            }
        }
    }
    let comparison: WeekComparison
    let calendar: Calendar
    let unit: Unit
    var tint = BoardColor.agent
    @State private var picked: String?
    @Environment(\.dynamicTypeSize) private var type

    private func key(_ d: Date) -> String {
        // 日期按数据自己的时区写，免得换了时区星期对不上
        var f = Date.FormatStyle(date: .omitted, time: .omitted, locale: Locale(identifier: "zh_CN"), calendar: calendar, timeZone: calendar.timeZone)
        f = f.weekday(.narrow)
        return d.formatted(f) + "\n\(calendar.component(.day, from: d))"
    }

    var body: some View {
        let days = comparison.days
        let top = max(days.flatMap { [$0.value, $0.previous] }.compactMap(\.self).max() ?? 0, 1)
        let axis = unit.axis(top)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            FlowWrap(spacing: 14, lineSpacing: 4) {
                swatch(tint, "这 7 天"); swatch(BoardColor.muted, "前 7 天")
                Text("单位：\(axis.name)").font(.boardSmall).foregroundStyle(Theme.quiet)
            }
            Chart {
                ForEach(days) { d in
                    if let p = d.previous {
                        BarMark(x: .value("日", key(d.day)), y: .value("前 7 天", p / axis.scale), width: .ratio(0.86))
                            .foregroundStyle(BoardColor.muted).position(by: .value("周", "前 7 天")).cornerRadius(3)
                            .accessibilityLabel("\(BoardFmt.date(d.previousDay, calendar))，前 7 天").accessibilityValue(unit.text(p))
                    }
                    if let v = d.value {
                        BarMark(x: .value("日", key(d.day)), y: .value("这 7 天", v / axis.scale), width: .ratio(0.86))
                            .foregroundStyle(tint).position(by: .value("周", "这 7 天")).cornerRadius(3)
                            .opacity(picked == nil || picked == key(d.day) ? 1 : 0.45)
                            .accessibilityLabel("\(BoardFmt.date(d.day, calendar))，这 7 天").accessibilityValue(unit.text(v))
                    } else {
                        // 没记的写字，不画 0
                        PointMark(x: .value("日", key(d.day)), y: .value("没记", 0)).symbolSize(0)
                            .position(by: .value("周", "这 7 天"))
                            .annotation(position: .top, spacing: 1) { Text("没\n记").font(.system(size: 9)).foregroundStyle(Theme.quiet).multilineTextAlignment(.center) }
                            .accessibilityLabel(BoardFmt.date(d.day, calendar)).accessibilityValue("没记")
                    }
                }
            }
            .chartXScale(domain: days.map { key($0.day) })
            .chartForegroundStyleScale(["前 7 天": BoardColor.muted, "这 7 天": tint])
            .chartLegend(.hidden)
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(BoardColor.grid); AxisValueLabel().font(.caption2).foregroundStyle(Theme.quiet) } }
            .chartXAxis { AxisMarks { v in AxisValueLabel { Text(v.as(String.self) ?? "").font(.caption2).foregroundStyle(Theme.quiet).multilineTextAlignment(.center) } } }
            .chartXSelection(value: $picked)
            .frame(height: 170)
            // 坐标轴的字太大会互相压；数字在下面的表里能放大看
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            if let d = days.first(where: { key($0.day) == picked }) ?? days.last(where: { $0.value != nil }) {
                Text("\(BoardFmt.date(d.day, calendar))：\(d.value.map(unit.text) ?? "没记")；前 7 天的 \(BoardFmt.date(d.previousDay, calendar))：\(d.previous.map(unit.text) ?? "没记")")
                    .font(.footnote.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
            }
            BoardFold("看每天的数字") {
                Grid(alignment: .leading, horizontalSpacing: Theme.Space.m, verticalSpacing: 5) {
                    GridRow { Text("日子"); Text("这 7 天"); Text("前 7 天") }.foregroundStyle(Theme.quiet)
                    ForEach(days) { d in
                        GridRow {
                            Text(BoardFmt.string(d.day, "M-d", calendar))
                            Text(d.value.map(unit.text) ?? "没记").foregroundStyle(d.value == nil ? Theme.quiet : .primary)
                            Text(d.previous.map(unit.text) ?? "没记").foregroundStyle(Theme.quiet)
                        }
                    }
                }
                .font(.footnote.monospacedDigit())
            }
        }
    }

    private func swatch(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10); Text(t).font(.boardSmall).foregroundStyle(Theme.quiet).fixedSize() }
    }
}

/// 横条：名字、条、数字
private struct BarList: View {
    struct Row { let name: String; let value: Double; let label: String }
    let rows: [Row]
    let tint: Color

    var body: some View {
        let top = max(rows.map(\.value).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rows, id: \.name) { r in
                VStack(alignment: .leading, spacing: 3) {
                    HStack { Text(r.name).font(.boardMid); Spacer(); Text(r.label).font(.boardMid.monospacedDigit()).foregroundStyle(Theme.quiet) }
                    GeometryReader { g in
                        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4).fill(tint.opacity(r.name == "其他" ? 0.45 : 1)).frame(width: max(3, g.size.width * r.value / top))
                    }
                    .frame(height: 9)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(r.name).accessibilityValue(r.label)
            }
        }
    }
}

private struct QuotaMeter: View {
    let name: String
    let window: BoardUsage.Quota.Window?
    let now: Date
    let calendar: Calendar

    var body: some View {
        let percent = window?.percent, resets = window?.resets
        let over = resets.map { $0 <= now } ?? false
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.boardMid.weight(.medium))
                Spacer()
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "没记").font(.headline.monospacedDigit()).foregroundStyle(percent == nil || over ? Theme.quiet : .primary)
            }
            if let p = percent {
                let tint = over ? BoardColor.muted : p >= 80 ? Theme.red : p >= 60 ? BoardColor.you : BoardColor.agent
                Capsule().fill(tint.opacity(0.18))
                    .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(tint).frame(width: max(8, g.size.width * min(p, 100) / 100)) } }
                    .frame(height: 8)
            }
            if let w = window {
                Text([BoardFmt.stamp(w.at, now: now, calendar: calendar) + " 看到的", resets.map { over ? "\(when($0))已经重置，这个数过时了" : "\(when($0))重置" }]
                    .compactMap(\.self).joined(separator: "，"))
                    .font(.boardSmall).foregroundStyle(Theme.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func when(_ d: Date) -> String { calendar.isDate(d, inSameDayAs: now) ? "今天 \(BoardFmt.string(d, "H:mm", calendar)) " : BoardFmt.string(d, "M月d日 H:mm ", calendar) }
}

private struct ResourceRow: View {
    let item: LedgerSummary
    let now: Date
    let calendar: Calendar

    private var unit: String { item.resource == "Flow" ? "次" : "点" }
    private func number(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.resource).font(.headline)
                Spacer()
                Text(item.weekAmount.map { "这 7 天 \(number($0)) \(unit)" } ?? "这 7 天没记").font(.boardMid.monospacedDigit())
            }
            if !item.projects.isEmpty { Text(item.projects.map { "\($0.name) \(number($0.amount))" }.joined(separator: " · ")).font(.boardSmall).foregroundStyle(Theme.quiet) }
            if let b = item.balance, let d = item.balanceDay { Text("余额 \(number(b)) \(unit)（\(BoardFmt.day(d, now: now, calendar: calendar))记的）").font(.boardSmall).foregroundStyle(Theme.quiet) }
            if item.warnings > 0 { BoardChip(text: "弹过警告 \(item.warnings) 次", icon: "exclamationmark.triangle", tint: Theme.orange) }
            else if item.resource == "Flow", item.weekAmount != nil { Text("没有记到警告").font(.boardSmall).foregroundStyle(Theme.quiet) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 每个城市一条：长短 = 几处档案，实心 = 去过
private struct CityBars: View {
    let cities: [BoardUsage.City]

    var body: some View {
        let top = Double(max(cities.map(\.total).max() ?? 1, 1))
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: 14) {
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(BoardColor.third).frame(width: 10, height: 10); Text("去过") }
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(BoardColor.third.opacity(0.28)).frame(width: 10, height: 10); Text("还没去") }
            }
            .font(.boardSmall).foregroundStyle(Theme.quiet).accessibilityHidden(true)
            ForEach(cities) { c in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(c.name).font(.boardMid.weight(.medium))
                        Text("\(c.total) 处").font(.boardSmall.monospacedDigit()).foregroundStyle(Theme.quiet)
                        Spacer(minLength: 4)
                        Text(c.covers == c.total ? "封面齐了" : "封面差 \(c.total - c.covers)").font(.boardSmall.monospacedDigit()).foregroundStyle(c.covers == c.total ? Theme.quiet : Theme.orange)
                    }
                    GeometryReader { g in
                        let w = max(6, g.size.width * Double(c.total) / top), v = c.visited == 0 ? 0 : max(4, w * Double(c.visited) / Double(c.total))
                        HStack(spacing: v > 0 && v < w ? 2 : 0) {
                            if v > 0 { RoundedRectangle(cornerRadius: 3).fill(BoardColor.third).frame(width: v) }
                            if v < w { RoundedRectangle(cornerRadius: 3).fill(BoardColor.third.opacity(0.28)).frame(width: max(2, w - v - (v > 0 ? 2 : 0))) }
                        }
                    }
                    .frame(height: 10)
                    Text(states(c)).font(.boardSmall).foregroundStyle(Theme.quiet)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(c.name)，\(c.total) 处，去过 \(c.visited) 处，有封面 \(c.covers) 处，\(states(c))")
            }
        }
    }

    private func states(_ c: BoardUsage.City) -> String {
        let order = ["完整", "到过", "功课", "听说"]
        let keys = order.filter { (c.states[$0] ?? 0) > 0 } + c.states.keys.filter { !order.contains($0) }.sorted()
        return keys.isEmpty ? "状态没记" : keys.map { "\($0) \(c.states[$0]!)" }.joined(separator: " · ")
    }
}

private struct WorkoutChart: View {
    let weeks: [(start: Date, count: Int?)]
    let calendar: Calendar

    var body: some View {
        Chart {
            ForEach(Array(weeks.enumerated()), id: \.offset) { i, w in
                let x = BoardFmt.string(w.start, "M-d", calendar)
                if let n = w.count {
                    BarMark(x: .value("从", x), y: .value("次", n), width: .ratio(0.55))
                        .foregroundStyle(i == weeks.count - 1 ? BoardColor.third : BoardColor.third.opacity(0.5)).cornerRadius(4)
                        .annotation(position: .top, spacing: 2) { Text("\(n)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.quiet) }
                        .accessibilityLabel("\(x) 起的 7 天").accessibilityValue("\(n) 次")
                } else {
                    PointMark(x: .value("从", x), y: .value("次", 0)).symbolSize(0)
                        .annotation(position: .top, spacing: 1) { Text("没记").font(.system(size: 9)).foregroundStyle(Theme.quiet) }
                        .accessibilityLabel("\(x) 起的 7 天").accessibilityValue("没记")
                }
            }
        }
        .chartYAxis(.hidden)
        .chartXAxis { AxisMarks { AxisValueLabel().font(.caption2).foregroundStyle(Theme.quiet) } }
        .frame(height: 120)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
