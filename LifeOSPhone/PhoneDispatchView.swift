import SwiftUI
import LifeOSCore

// 执行 Tab：顶部分段 专注（原来的专注 / 休息页，功能不变）/ 看板（2026-12-17 起替代派活，见 PhoneBoardView.swift）。
// 下面的派活列表现在从看板底部“旧派活与报告”进入。
// 派活（第一期）：列表按状态分组、三次点按派一个活、详情看指令 / 回复 / 报告，能回复、批准、取消、已收、留着、分享报告。
// 格式见 vault 的 `派活/资料/甘特图提案/第一期规格.md`。不做未读红点、逾期红字（不催促、不打卡）。

/// 执行页的两段
enum ExecuteSegment: String, CaseIterable {
    case focus = "专注"
    case board = "看板"
}

/// 专注和看板共用的分段（放在各自导航栏中间）。调试可用启动参数 `-executeSegment 看板`
struct ExecuteSegmentPicker: View {
    @AppStorage("executeSegment") private var segment = ExecuteSegment.focus

    var body: some View {
        Picker("执行", selection: $segment) {
            ForEach(ExecuteSegment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
    }
}

struct PhoneExecuteView: View {
    @AppStorage("executeSegment") private var segment = ExecuteSegment.focus
    @Environment(FocusModel.self) private var focus

    /// 专注 / 休息在进行、或结束页没处理时，一律显示专注段，
    /// 否则结束页（挂在 PhoneFocusView 上的 sheet）弹不出来，App 被杀会丢这次专注记录。
    /// “接着专注吗”只是提议，不强制切过去（12-17 用户定）。
    private var focusNeedsAttention: Bool {
        focus.phase != .idle || focus.pending != nil
    }

    var body: some View {
        Group {
            if segment == .focus || focusNeedsAttention {
                PhoneFocusView()
            } else {
                PhoneBoardView()
            }
        }
        .onChange(of: focusNeedsAttention) { _, busy in
            if busy { segment = .focus }
        }
        // 一打开就在专注中时，分段也要跟着显示“专注”，不然看起来像点了看板没反应
        .onAppear { if focusNeedsAttention { segment = .focus } }
    }
}

// MARK: - 写入（都走 LifeOSCore 的 DispatchStore，只写活文件）

extension PhoneModel {
    /// 新建一个活；成功返回 true
    @discardableResult
    func createDispatch(project: String, instruction: String, urgency: DispatchUrgency, budget: DispatchBudget) -> Bool {
        dispatchWrite("没派出去") { store in
            try store.create(project: project, instruction: instruction, urgency: urgency, budget: budget, calendar: calendar)
            notice = "派出去了"
        }
    }

    @discardableResult
    func replyDispatch(_ task: DispatchTask, _ text: String) -> Bool {
        dispatchWrite("回复没写上") { store in
            try store.reply(task.fileURL, text: text, calendar: calendar)
            notice = "已回复"
        }
    }

    func approveDispatch(_ task: DispatchTask, item: String) {
        dispatchWrite("没批上") { store in
            notice = try store.approve(task.fileURL, item: item) ? "已批准" : "这一项已经批过了"
        }
    }

    func setDispatchState(_ task: DispatchTask, _ state: String) {
        dispatchWrite("没改成") { store in
            try store.setState(task.fileURL, state)
            notice = state == "取消" ? "已取消" : "已收"
        }
    }

    func toggleDispatchKeep(_ task: DispatchTask) {
        dispatchWrite("没改成") { store in
            try store.setKeep(task.fileURL, !task.keep)
            notice = task.keep ? "不再留着" : "留着，不会自动归档"
        }
    }

    /// 写之后从磁盘重读派活列表；写失败给一句提示
    @discardableResult
    private func dispatchWrite(_ failure: String, _ body: (DispatchStore) throws -> Void) -> Bool {
        guard let root = vaultRoot else { return false }
        let store = DispatchStore(vault: root)
        defer { dispatch = store.load(calendar: calendar) }
        do {
            try body(store)
            return true
        } catch {
            notice = "\(failure)：\(error.localizedDescription)"
            return false
        }
    }
}

// MARK: - 列表

struct PhoneDispatchView: View {
    @Environment(PhoneModel.self) private var model
    @State private var creating = false
    @State private var showClosed = false
    @State private var path: [String] = []

    private var groups: [(DispatchStatus.Group, [DispatchTask])] {
        let byGroup = Dictionary(grouping: model.dispatch, by: \.status.group)
        return DispatchStatus.Group.allCases.compactMap { g in
            guard let list = byGroup[g], !list.isEmpty else { return nil }
            return (g, list.sorted { ($0.updated ?? .distantPast) > ($1.updated ?? .distantPast) })
        }
    }

    /// 从看板推进来时为 true：不另开 NavigationStack，不放分段和设置按钮
    var embedded = false

    var body: some View {
        if embedded {
            list
        } else {
            NavigationStack(path: $path) { list }
        }
    }

    private var list: some View {
            List {
                if model.dispatch.isEmpty {
                    ContentUnavailableView {
                        Label("还没有派过活", systemImage: "paperplane")
                    } description: {
                        Text("点右上角的 + 派一件，Mac mini 会接着干，做完把报告写回来。")
                    }
                    .listRowBackground(Color.clear)
                }
                ForEach(groups, id: \.0) { group, tasks in
                    if group == .closed {
                        Section {
                            DisclosureGroup("\(group.title)（\(tasks.count)）", isExpanded: $showClosed) {
                                ForEach(tasks) { DispatchRowLink(task: $0) }
                            }
                        }
                    } else {
                        Section(group.title) {
                            ForEach(tasks) { DispatchRowLink(task: $0) }
                        }
                    }
                }
            }
            .navigationTitle("派活")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in DispatchDetailView(id: id) }
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .principal) { ExecuteSegmentPicker() }
                    ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("派一个活")
                }
            }
            .refreshable { model.reload() }
            .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
            .sheet(isPresented: $creating) { NewDispatchSheet() }
            #if DEBUG
            // 调试：`-debugDispatch new` 启动时打开新建；`detail` 打开列表里最上面那个活
            .task {
                switch UserDefaults.standard.string(forKey: "debugDispatch") {
                case "new": creating = true
                case "detail": if let first = groups.first?.1.first { path = [first.id] }
                default: break
                }
            }
            #endif
    }
}

private struct DispatchRowLink: View {
    let task: DispatchTask

    var body: some View {
        NavigationLink(value: task.id) { DispatchRow(task: task) }
    }
}

/// 一行：标题；项目 · 紧急程度 · 状态 · 更新时间；留着的有个小书签
struct DispatchRow: View {
    let task: DispatchTask

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(task.title).font(.body).lineLimit(2)
                if task.keep {
                    Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel("留着")
                }
            }
            HStack(spacing: Theme.Space.s) {
                DispatchStatusLabel(status: task.status)
                Text([task.project, task.urgency.rawValue].filter { !$0.isEmpty }.joined(separator: " · "))
                Spacer(minLength: 0)
                if let t = task.updated { Text(DispatchFmt.when(t)) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 状态用图标 + 文字（不只靠颜色）
struct DispatchStatusLabel: View {
    let status: DispatchStatus

    var body: some View {
        Label(status.label, systemImage: DispatchFmt.icon(status))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(DispatchFmt.tint(status))
    }
}

enum DispatchFmt {
    static func icon(_ s: DispatchStatus) -> String {
        switch s {
        case .waiting: "tray"
        case .queued: "clock"
        case .working: "gearshape.2"
        case .reported: "doc.text"
        case .needsApproval: "hand.raised"
        case .stuck: "exclamationmark.bubble"
        case .failed: "xmark.octagon"
        case .cancelled: "slash.circle"
        case .received: "checkmark.circle"
        case .other: "questionmark.circle"
        }
    }

    static func tint(_ s: DispatchStatus) -> Color {
        switch s.group {
        case .needsApproval: Theme.orange
        case .reported: Theme.blue
        case .working: Theme.teal
        case .waiting, .closed: .secondary
        }
    }

    /// 今天只写时刻，别的写 月-日 时刻
    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d) ? Fmt.string(d, "H:mm") : Fmt.string(d, "M-d H:mm")
    }
}

// MARK: - 新建：项目 → 一句话 → 紧急 → 预算 → 派

struct NewDispatchSheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("dispatchLastProject") private var project = DispatchProject.d20.rawValue
    @State private var text = ""
    @State private var urgency = DispatchUrgency.normal
    @State private var budget = DispatchBudget.medium
    @FocusState private var typing: Bool

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("项目") {
                    Picker("项目", selection: $project) {
                        ForEach(DispatchProject.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField("一句话说要做什么（可以用键盘上的麦克风听写）", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($typing)
                } header: {
                    Text("指令")
                }
                Section("紧急程度") {
                    Picker("紧急程度", selection: $urgency) {
                        ForEach(DispatchUrgency.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Picker("预算", selection: $budget) {
                        ForEach(DispatchBudget.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("预算")
                } footer: {
                    Text("\(budget.rawValue) \(budget.hint)，超了 agent 会停下来写报告")
                }
            }
            .navigationTitle("派一个活")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("派") {
                        if model.createDispatch(project: project, instruction: text, urgency: urgency, budget: budget) { dismiss() }
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSend)
                }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.large])
    }
}

// MARK: - 详情

struct DispatchDetailView: View {
    @Environment(PhoneModel.self) private var model
    let id: String
    @State private var replying = false
    @State private var confirmApprove: String?
    @State private var confirmCancel = false

    var body: some View {
        if let task = model.dispatch.first(where: { $0.id == id }) {
            content(task)
        } else {
            // 电脑上删了或被 runner 归档了：不提示，只显示已经没有了
            ContentUnavailableView("这个活已经不在了", systemImage: "tray", description: Text("可能已经归档或在电脑上删掉了。"))
        }
    }

    private func content(_ task: DispatchTask) -> some View {
        let closed = task.status == .cancelled || task.status == .received
        return List {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(task.title).font(.headline)
                    HStack(spacing: Theme.Space.s) {
                        DispatchStatusLabel(status: task.status)
                        Text("\(task.project) · \(task.urgency.rawValue) · 预算\(task.budget.rawValue)")
                        if task.keep { Label("留着", systemImage: "bookmark.fill").labelStyle(.titleAndIcon) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("指令") {
                Text(task.instruction.isEmpty ? "（空）" : task.instruction).textSelection(.enabled)
                if let c = task.created {
                    Text("派于 \(Fmt.string(c, "M月d日 H:mm"))").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !task.replies.isEmpty {
                Section("回复") {
                    ForEach(Array(task.replies.enumerated()), id: \.offset) { _, r in Text(r).font(.callout) }
                }
            }
            if !task.approvals.isEmpty {
                Section("批准过的") {
                    ForEach(Array(task.approvals.enumerated()), id: \.offset) { _, a in
                        Label(a.text, systemImage: a.checked ? "checkmark.square" : "square").font(.callout)
                    }
                }
            }
            if let report = task.report {
                if !report.needsApproval.isEmpty {
                    Section {
                        ForEach(report.needsApproval, id: \.self) { item in
                            if task.isApproved(item) {
                                Label(item, systemImage: "checkmark.seal").foregroundStyle(.secondary)
                                    .accessibilityLabel("已批准：\(item)")
                            } else {
                                Button { confirmApprove = item } label: {
                                    Label("批准：\(item)", systemImage: "hand.thumbsup")
                                }
                                .disabled(closed)
                            }
                        }
                    } header: {
                        Text("需要你批")
                    } footer: {
                        Text("点了在活文件的“批准”里记一行，agent 下一轮照着做。")
                    }
                }
                Section {
                    ReportMeta(report: report)
                    MarkdownBlocks(text: report.body)
                } header: {
                    Text("报告")
                }
            } else {
                Section("报告") {
                    Text("还没有报告。Mac mini 接了以后会在这里出现。").foregroundStyle(.secondary)
                }
            }
            Section {
                if task.report != nil && !closed {
                    Button { model.replyDispatch(task, "照这个继续") } label: {
                        Label("照这个继续", systemImage: "arrow.forward.circle")
                    }
                }
                if !closed {
                    Button { replying = true } label: { Label("回复…", systemImage: "text.bubble") }
                }
                if let report = task.report {
                    ShareLink(item: report.rawText, subject: Text(task.title), preview: SharePreview(task.title)) {
                        Label("分享 / 复制全文", systemImage: "square.and.arrow.up")
                    }
                }
                Button { model.toggleDispatchKeep(task) } label: {
                    Label(task.keep ? "不留着了" : "留着（不自动归档）", systemImage: task.keep ? "bookmark.slash" : "bookmark")
                }
                if !closed {
                    Button { model.setDispatchState(task, "已收") } label: {
                        Label("已收（看完了，这件事结束）", systemImage: "checkmark.circle")
                    }
                    Button(role: .destructive) { confirmCancel = true } label: {
                        Label("取消这个活", systemImage: "xmark.circle")
                    }
                }
            }
        }
        .navigationTitle(task.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { model.reload() }
        .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
        .sheet(isPresented: $replying) { DispatchReplySheet(task: task) }
        .confirmationDialog("批准这一项？", isPresented: Binding(get: { confirmApprove != nil }, set: { if !$0 { confirmApprove = nil } }),
                            titleVisibility: .visible, presenting: confirmApprove) { item in
            Button("批准") { model.approveDispatch(task, item: item) }
        } message: { item in
            Text(item)
        }
        .confirmationDialog("取消这个活？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("取消这个活", role: .destructive) { model.setDispatchState(task, "取消") }
            Button("不取消", role: .cancel) {}
        } message: {
            Text("agent 不再接；正在做的话会停在当前一步写报告。")
        }
    }
}

/// 报告的几项数：第几轮、状态、用时、token、在哪个 worktree
private struct ReportMeta: View {
    let report: DispatchReport

    var body: some View {
        let parts: [String] = [
            report.round.map { "第 \($0) 轮" },
            report.minutes.flatMap { $0.isFinite && abs($0) < 1e7 ? "用时 \(Int($0)) 分钟" : nil },
            report.tokensIn.map { tin in "token \(Self.k(tin)) / \(Self.k(report.tokensOut ?? 0))" },
            report.costUSD.flatMap { $0 > 0 ? String(format: "$%.2f", $0) : nil },
            report.finished.map { "完成于 \(DispatchFmt.when($0))" },
        ].compactMap { $0 }
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            if !parts.isEmpty { Text(parts.joined(separator: " · ")) }
            if let w = report.worktree { Text(w).lineLimit(1).truncationMode(.middle) }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    static func k(_ n: Int) -> String { n >= 1000 ? "\(n / 1000)k" : "\(n)" }
}

/// 回复：多行文本框，发出去是 `## 回复` 里的一行
private struct DispatchReplySheet: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: DispatchTask
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("回复（可以用键盘上的麦克风听写）", text: $text, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($typing)
            }
            .navigationTitle("回复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发") { if model.replyDispatch(task, text) { dismiss() } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium, .large])
    }
}
