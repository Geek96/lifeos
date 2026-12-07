import SwiftUI
import Charts
import LifeOSCore

/// 专注：没开始时选专注还是休息、做什么、多久；进行中是倒计时圆环；下面是今天专注了多久、每一段（休息也列出来）、最近 7 天。
/// 记录在 `健康/专注/当天.md`（只有手机写，休息是 `〔休息〕` 行），电脑上能看到。
struct PhoneFocusView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(FocusModel.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        NavigationStack {
            List {
                switch focus.phase {
                case .idle:
                    if focus.askNext { FocusAskNext() }
                    Section {
                        Picker("专注还是休息", selection: $focus.mode) {
                            ForEach(FocusModel.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    if focus.mode == .focus { FocusSetup() } else { RestSetup() }
                case .focusing(let start, let end): FocusRunning(start: start, end: end)
                case .resting(let start, let end): FocusResting(start: start, end: end)
                }
                FocusToday()
                FocusWeekChart()
                FocusLogSection()
            }
            .navigationTitle("专注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { ExecuteSegmentPicker() }
                ToolbarItem(placement: .primaryAction) { SettingsButton() }
            }
            .refreshable { model.reload() }
            .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
            .sheet(item: $focus.pending) { s in FocusDoneSheet(session: s) }
            #if DEBUG
            // 调试：`-debugFocus run` 启动时开始一段；`-debugFocus done` 开始后马上结束，打开“专注结束”（`sheet`：不开始，直接打开）；`-debugFocusPicker 1` 打开“做什么”选择器
            // `-debugFocus restSetup` 打开休息设置；`rest` 开始一段 10 分钟休息（做什么 = 讲书）；`next` 直接显示“接着专注吗”
            .task {
                guard let mode = UserDefaults.standard.string(forKey: "debugFocus"), focus.phase == .idle else { return }
                if mode == "restSetup" { focus.mode = .rest; return }
                if mode == "rest" || mode == "next" {
                    focus.label = "线代：HW8"
                    focus.restLabel = "讲书"
                    focus.restMinutes = 10
                    if mode == "rest" { focus.startRest(now: Date().addingTimeInterval(-3 * 60)) } else { focus.askNext = true }
                    return
                }
                // 有期末总进度就联动第一块，方便看“这块怎么样了”
                if let c = model.finals.first, let b = c.blocks.first {
                    focus.link = FocusLink(kind: .finals, group: c.name, item: b.name)
                    focus.label = focus.link!.label
                } else {
                    focus.label = "线代：HW8"
                }
                if mode == "sheet" {
                    // 不真的开始（不弹通知授权），直接打开“专注结束”
                    focus.pending = FocusSession(start: Date().addingTimeInterval(-20 * 60), end: Date(), minutes: 20,
                                                 label: focus.label, link: focus.link)
                    return
                }
                focus.start(now: Date().addingTimeInterval(-20 * 60))
                if mode == "done" { focus.finish() }
            }
            #endif
        }
    }
}

/// 离开判定的调试记录（`FocusLog`），默认收起；离开记错了的时候展开看是哪一步
private struct FocusLogSection: View {
    @State private var lines: [String] = []

    var body: some View {
        Section {
            DisclosureGroup("离开判定记录") {
                if lines.isEmpty {
                    Text("还没有记录").foregroundStyle(.secondary)
                }
                ForEach(Array(lines.reversed().prefix(60).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { lines = FocusLog.lines }
    }
}

/// 选做什么、多久
private struct FocusSetup: View {
    @Environment(FocusModel.self) private var focus
    @State private var picking = false

    var body: some View {
        @Bindable var focus = focus
        Section("做什么") {
            TextField("比如：线代 HW8（可以不写）", text: $focus.label)
                // 自己把“做什么”改成别的了，就不再算那一块
                .onChange(of: focus.label) { _, new in
                    if let link = focus.link, new.trimmingCharacters(in: .whitespaces) != link.label { focus.link = nil }
                }
                #if DEBUG
                .task { if UserDefaults.standard.bool(forKey: "debugFocusPicker") { picking = true } }
                #endif
                .sheet(isPresented: $picking) {
                    FocusPickerSheet { label, link in
                        focus.label = label
                        focus.link = link
                    }
                }
            Button {
                picking = true
            } label: {
                HStack {
                    Label("从今天、期末、远景里选", systemImage: "list.bullet")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
            if let link = focus.link {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(link.kind.rawValue) · \(link.group)")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("不联动") { focus.link = nil }
                        .font(.caption).buttonStyle(.borderless)
                }
                .accessibilityElement(children: .combine)
            }
        }
        Section("多久") {
            Picker("分钟", selection: $focus.plannedMinutes) {
                ForEach(FocusModel.presets, id: \.self) { Text("\($0)").tag($0) }
                Text("正计时").tag(0)
            }
            .pickerStyle(.segmented)
            if focus.plannedMinutes > 0 {
                MinuteDial(minutes: $focus.plannedMinutes)
                    .listRowInsets(EdgeInsets(top: Theme.Space.l, leading: 0, bottom: Theme.Space.l, trailing: 0))
            }
        }
        Section {
            Button {
                focus.start()
            } label: {
                Label("开始专注", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        } footer: {
            Text("不会锁住别的 App。中途切出去超过 15 秒记一次“离开”，锁屏不算。到点在耳机里说一声。")
        }
    }
}

/// 进行中：圆环 + 剩余时间 + 几点结束
private struct FocusRunning: View {
    @Environment(FocusModel.self) private var focus
    let start: Date
    let end: Date?
    @State private var confirmDiscard = false

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let now = ctx.date
                let total = end.map { $0.timeIntervalSince(start) } ?? 0
                let elapsed = now.timeIntervalSince(start)
                VStack(spacing: Theme.Space.m) {
                    ZStack {
                        Circle().stroke(Color.accentColor.opacity(0.15), lineWidth: 14)
                        if total > 0 {
                            Circle().trim(from: 0, to: min(elapsed / total, 1))
                                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        VStack(spacing: 4) {
                            Text(PodcastFmt.clock(end.map { max($0.timeIntervalSince(now), 0) } ?? elapsed))
                                .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                            Text(end.map { "\(Fmt.string($0, "H:mm")) 结束" } ?? "正计时")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 240, height: 240)
                    .accessibilityElement(children: .combine)
                    if !focus.label.isEmpty {
                        Text(focus.label).font(.headline).multilineTextAlignment(.center)
                    }
                    if focus.leaves > 0 {
                        Text("离开 \(focus.leaves) 次，共 \(Int((focus.leaveSeconds / 60).rounded())) 分钟")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.l)
            }
            HStack {
                Button("放弃", role: .destructive) { confirmDiscard = true }
                    .buttonStyle(.bordered)
                Spacer()
                Button(end == nil ? "结束" : "提前结束") { focus.finish() }
                    .buttonStyle(.borderedProminent)
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            .confirmationDialog("放弃这一段？不会记下来。", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("放弃，不记", role: .destructive) { focus.discard() }
            }
        }
    }
}

/// 休息结束了：问一句接着专注吗，一键带上上次的做什么开始
private struct FocusAskNext: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Label("休息结束了", systemImage: "cup.and.saucer").font(.headline)
                Text(focus.nextPrompt).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack {
                Button("先不") { focus.askNext = false }
                    .buttonStyle(.bordered)
                Spacer()
                Button {
                    focus.startNext()
                } label: {
                    Label(focus.plannedMinutes > 0 ? "接着专注 \(focus.plannedMinutes) 分钟" : "接着专注（正计时）", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
    }
}

/// 休息做什么：预设几样 + 其他（自己写），可以不选；再点一下取消
private struct RestActivityPicker: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        let presets = FocusModel.restActivities
        let isOther = focus.restOther || (!focus.restLabel.isEmpty && !presets.contains(focus.restLabel))
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
            ForEach(presets, id: \.self) { p in
                chip(p, selected: focus.restLabel == p && !focus.restOther) {
                    focus.restOther = false
                    focus.restLabel = focus.restLabel == p ? "" : p
                }
            }
            chip("其他", selected: isOther) {
                focus.restOther = !isOther
                focus.restLabel = ""
            }
        }
        .padding(.vertical, 4)
        if isOther {
            TextField("休息做什么", text: $focus.restLabel)
        }
    }

    private func chip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(selected ? Color.accentColor : Color.secondary)
        .overlay {
            if selected { Capsule().stroke(Color.accentColor, lineWidth: 1.5).allowsHitTesting(false) }
        }
        .buttonBorderShape(.capsule)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 没开始时的“休息”：做什么（可以不选）、多久 → 开始休息
private struct RestSetup: View {
    @Environment(FocusModel.self) private var focus

    var body: some View {
        @Bindable var focus = focus
        Section("休息做什么（可以不选）") {
            RestActivityPicker()
        }
        Section("多久") {
            Picker("分钟", selection: $focus.restMinutes) {
                ForEach(FocusModel.restPresets, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            MinuteDial(minutes: $focus.restMinutes, range: FocusModel.restDialRange, title: "休息时长")
                .listRowInsets(EdgeInsets(top: Theme.Space.l, leading: 0, bottom: Theme.Space.l, trailing: 0))
        }
        Section {
            Button {
                focus.startRest()
            } label: {
                Label("开始休息", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        } footer: {
            Text("休息时切到别的 App 不算离开，可以去听讲书。到点在耳机里说一声，问你接着专注吗。")
        }
    }
}

/// 休息中：倒计时圆环 + 做什么（还能改）+ 结束休息
private struct FocusResting: View {
    @Environment(FocusModel.self) private var focus
    let start: Date
    let end: Date

    var body: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let total = end.timeIntervalSince(start)
                let elapsed = ctx.date.timeIntervalSince(start)
                ZStack {
                    Circle().stroke(Theme.green.opacity(0.15), lineWidth: 14)
                    Circle().trim(from: 0, to: total > 0 ? min(max(elapsed / total, 0), 1) : 1)
                        .stroke(Theme.green, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 4) {
                        Text("休息中").font(.subheadline).foregroundStyle(.secondary)
                        Text(PodcastFmt.clock(max(end.timeIntervalSince(ctx.date), 0)))
                            .font(.system(size: 48, weight: .semibold, design: .rounded).monospacedDigit())
                        Text("\(Fmt.string(end, "H:mm")) 结束").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 240, height: 240)
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.l)
            }
            Button("结束休息") { focus.endRest() }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        } footer: {
            Text("切到别的 App 不算离开。")
        }
        Section("休息做什么（可以不选）") {
            RestActivityPicker()
        }
    }
}

/// 结束后：写一句做了什么（可以不写）→ 存下
private struct FocusDoneSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(FocusModel.self) private var focus
    @Environment(\.dismiss) private var dismiss
    @State var session: FocusSession
    @State private var confirmDrop = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("时间", value: "\(Fmt.string(session.start, "H:mm"))–\(Fmt.string(session.end, "H:mm"))")
                    LabeledContent("专注", value: "\(Int(session.minutes.rounded())) 分钟")
                    if session.leaves > 0 {
                        LabeledContent("离开", value: "\(session.leaves) 次，\(Int(session.leaveMinutes.rounded())) 分钟")
                    }
                }
                Section("做什么") {
                    TextField("做什么", text: $session.label)
                        // 结束页把“做什么”改成别的，也不再算那一块
                        .onChange(of: session.label) { _, new in
                            if let link = session.link, new.trimmingCharacters(in: .whitespaces) != link.label { session.link = nil }
                        }
                }
                if let link = session.link {
                    Section {
                        Picker("这块怎么样了", selection: progress) {
                            Text("不说").tag(FocusLink.Progress?.none)
                            ForEach(FocusLink.Progress.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                        }
                        .pickerStyle(.segmented)
                    } header: {
                        Text("这块怎么样了")
                    } footer: {
                        Text("\(link.kind.rawValue) · \(link.group) › \(link.item)。" + (link.kind == .finals
                             ? "只记在专注记录里，之后让 agent 据此更新期末总进度。"
                             : "选“做完了”会在项目里直接勾上这一步；其他只记在专注记录里。"))
                    }
                }
                Section("做了什么（可以不写）") {
                    TextField("比如：写完 5B 最后一题", text: $session.note, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    // 和专注页的“休息”是同一个：时长、做什么用休息那边的设置，休息中还能改做什么
                    Button("记下，休息 \(focus.restMinutes) 分钟") { save(rest: true) }
                    Button("记下") { save(rest: false) }
                    Button("不记", role: .destructive) { confirmDrop = true }
                }
            }
            .navigationTitle("专注结束")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("这一段不记了？", isPresented: $confirmDrop, titleVisibility: .visible) {
                Button("不记", role: .destructive) { focus.pending = nil }
            }
        }
        .interactiveDismissDisabled()
    }

    private var progress: Binding<FocusLink.Progress?> {
        Binding(get: { session.link?.progress }, set: { session.link?.progress = $0 })
    }

    private func save(rest: Bool) {
        guard model.saveFocus(session) else { return }
        focus.pending = nil
        if rest { focus.startRest() }
    }
}

/// 今天专注了多久、每一段
private struct FocusToday: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let day = model.clock
        let today = model.focus.filter { model.calendar.isDate($0.start, inSameDayAs: day) }
        let total = today.reduce(0) { $0 + $1.minutes }
        let rests = model.rests.filter { model.calendar.isDate($0.start, inSameDayAs: day) }
        let restTotal = rests.reduce(0) { $0 + $1.minutes }
        Section {
            if today.isEmpty && rests.isEmpty {
                Text("今天还没有专注记录。").foregroundStyle(.secondary)
            }
            ForEach((today + rests).sorted { $0.start > $1.start }) { s in
                if s.isRest {
                    HStack {
                        Label(s.label.isEmpty ? "休息" : "休息 · \(s.label)", systemImage: "cup.and.saucer")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Fmt.string(s.start, "H:mm"))–\(Fmt.string(s.end, "H:mm")) · \(Int(s.minutes.rounded())) 分钟")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(s.label.isEmpty ? "没写做什么" : s.label).foregroundStyle(s.label.isEmpty ? .secondary : .primary)
                        Spacer()
                        Text("\(Int(s.minutes.rounded())) 分钟").monospacedDigit().foregroundStyle(.secondary)
                    }
                    let sub = ["\(Fmt.string(s.start, "H:mm"))–\(Fmt.string(s.end, "H:mm"))",
                               s.leaves > 0 ? "离开 \(s.leaves) 次" : "", s.link?.progress?.rawValue ?? "", s.note].filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                }
            }
        } header: {
            HStack {
                Text("今天")
                Spacer()
                Text(FocusFmt.duration(total) + (restTotal > 0 ? " · 休息 \(FocusFmt.duration(restTotal))" : "")).monospacedDigit()
            }
        }
    }
}

/// 最近 7 天每天专注多少
private struct FocusWeekChart: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        let cal = model.calendar
        let today = cal.startOfDay(for: model.clock)
        let days = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        let data = days.map { ($0, FocusSummary.minutes(on: $0, in: model.focus, calendar: cal) / 60) }
        let counted = data.filter { $0.1 > 0 }
        Section {
            Chart(data, id: \.0) { d, h in
                BarMark(x: .value("日期", d, unit: .day), y: .value("小时", h))
                    .foregroundStyle(Color.accentColor)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) }
            }
            .frame(height: 140)
            .accessibilityLabel("最近 7 天每天专注的小时数")
        } header: {
            HStack {
                Text("最近 7 天")
                Spacer()
                if !counted.isEmpty {
                    Text("有记录的 \(counted.count) 天平均 \(FocusFmt.duration(counted.reduce(0) { $0 + $1.1 } * 60 / Double(counted.count)))")
                }
            }
        }
    }
}

enum FocusFmt {
    /// 95 → “1 小时 35 分”
    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m < 60 { return "\(m) 分钟" }
        return m % 60 == 0 ? "\(m / 60) 小时" : "\(m / 60) 小时 \(m % 60) 分"
    }
}
