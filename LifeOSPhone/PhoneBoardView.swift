import SwiftUI
import LifeOSCore

// 看板（2026-12-17，替代执行 Tab 的“派活”段）：上面“要你决定”的决策卡，下面各项目现状。
// 数据是 Mac 上的总管 agent 写的 `派活/决策/*.md`、`派活/项目/*.md`（解析在 LifeOSCore/Board.swift）。
// 手机只写一样：在决策卡 `## 你的决定` 下追加一行回复，不改 frontmatter。旧的派活列表从底部“旧派活与报告”进。

/// 看板里的导航（不用 String，免得和推进来的旧派活列表的 String 目的地冲突）
enum BoardRoute: Hashable {
    case decision(String)
    case project(String)
    case report(String)
    case oldDispatch
}

// MARK: - 写入

extension PhoneModel {
    @discardableResult
    func answerDecision(_ decision: BoardDecision, _ answer: DecisionAnswer) -> Bool {
        guard let root = vaultRoot else { return false }
        let store = BoardStore(vault: root)
        defer { boardDecisions = store.loadDecisions(calendar: calendar) }
        do {
            try store.answer(decision.fileURL, answer, calendar: calendar)
            notice = "已记下，等总管处理"
            return true
        } catch {
            notice = "没记上：\(error.localizedDescription)"
            return false
        }
    }
}

// MARK: - 列表

struct PhoneBoardView: View {
    @Environment(PhoneModel.self) private var model
    @State private var showDone = false

    private var pending: [BoardDecision] { model.boardDecisions.filter(\.isPending) }
    private var open: [BoardProject] { model.boardProjects.filter { $0.status != .done } }
    private var done: [BoardProject] { model.boardProjects.filter { $0.status == .done } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if pending.isEmpty {
                        Text("没有要你决定的事").foregroundStyle(.secondary)
                    }
                    ForEach(pending) { d in
                        NavigationLink(value: BoardRoute.decision(d.id)) { DecisionRow(decision: d) }
                    }
                } header: {
                    HStack {
                        Text("要你决定")
                        if !pending.isEmpty {
                            Text("\(pending.count)")
                                .font(.caption.weight(.semibold)).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.yellow.opacity(0.35), in: Capsule())
                        }
                    }
                }

                Section("项目") {
                    if model.boardProjects.isEmpty {
                        Text("还没有项目").foregroundStyle(.secondary)
                    }
                    ForEach(open) { p in
                        NavigationLink(value: BoardRoute.project(p.id)) { ProjectRow(project: p) }
                    }
                    if !done.isEmpty {
                        DisclosureGroup("已完成 \(done.count) 个", isExpanded: $showDone) {
                            ForEach(done) { p in
                                NavigationLink(value: BoardRoute.project(p.id)) { ProjectRow(project: p) }
                            }
                        }
                    }
                }

                Section {
                    NavigationLink(value: BoardRoute.oldDispatch) {
                        Text("旧派活与报告").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("看板")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: BoardRoute.self) { route in
                switch route {
                case .decision(let id): DecisionDetailView(id: id)
                case .project(let id): ProjectDetailView(id: id)
                case .report(let path): BoardReportView(path: path)
                case .oldDispatch: PhoneDispatchView(embedded: true).navigationTitle("派活")
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { ExecuteSegmentPicker() }
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            }
            .refreshable { model.reload() }
            .onAppear { model.reload() }
            .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
        }
    }
}

private struct DecisionRow: View {
    let decision: BoardDecision

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(decision.effort.icon).accessibilityLabel(decision.effort.hint)
            VStack(alignment: .leading, spacing: 2) {
                Text(decision.title).foregroundStyle(decision.isAnswered ? .secondary : .primary)
                HStack(spacing: Theme.Space.s) {
                    if !decision.project.isEmpty { Text(decision.project) }
                    if decision.isAnswered { Text("已回复") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// 状态点：等你 黄、卡住 红、进行中 绿、暂停 灰、完成 灰勾
struct BoardStatusDot: View {
    let status: BoardStatus

    var body: some View {
        Group {
            if status == .done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.gray)
            } else {
                Circle().fill(color).frame(width: 10, height: 10)
            }
        }
        .accessibilityLabel(status.rawValue)
    }

    private var color: Color {
        switch status {
        case .waiting: .yellow
        case .blocked: .red
        case .active: .green
        case .paused, .done: .gray
        }
    }
}

private struct ProjectRow: View {
    let project: BoardProject

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            BoardStatusDot(status: project.status)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(project.title).font(.headline)
                    Text(project.status.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                if !project.summary.isEmpty { Text(project.summary).font(.subheadline) }
                if !project.next.isEmpty {
                    Text("下一步：\(project.next)").font(.subheadline).foregroundStyle(.secondary)
                }
                ProjectMeta(project: project)
            }
        }
    }
}

private struct ProjectMeta: View {
    let project: BoardProject

    var body: some View {
        let parts = [project.owner, project.updated.isEmpty ? "" : "更新 \(project.updated)"].filter { !$0.isEmpty }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 决策详情

struct DecisionDetailView: View {
    @Environment(PhoneModel.self) private var model
    let id: String
    @State private var changing = false
    @State private var changeText = ""

    var body: some View {
        if let d = model.boardDecisions.first(where: { $0.id == id }) {
            content(d)
        } else {
            ContentUnavailableView("这张决策卡已经不在了", systemImage: "tray", description: Text("可能总管已经处理掉了。"))
        }
    }

    private func content(_ d: BoardDecision) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("\(d.effort.icon) \(d.title)").font(.headline)
                    Text([d.project, d.effort.hint, d.state].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                MarkdownBlocks(text: d.body)
            }
            if let path = d.report, let root = model.vaultRoot, BoardStore(vault: root).reportURL(for: d) != nil {
                Section {
                    NavigationLink(value: BoardRoute.report(path)) { Label("看报告", systemImage: "doc.text") }
                }
            }
            Section {
                if d.isAnswered || !d.isPending {
                    Label(d.isPending ? "已回复，等总管处理" : "已定", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                if d.isPending {
                    HStack(spacing: Theme.Space.m) {
                        Button { model.answerDecision(d, .agree) } label: { Text("✓ 同意").frame(maxWidth: .infinity) }
                        Button { model.answerDecision(d, .reject) } label: { Text("✗ 不要").frame(maxWidth: .infinity) }
                        Button { changing.toggle() } label: { Text("💬 改").frame(maxWidth: .infinity) }
                    }
                    .buttonStyle(.bordered)
                    if changing {
                        TextField("怎么改", text: $changeText, axis: .vertical)
                            .lineLimit(2...5)
                        Button("记下") {
                            if model.answerDecision(d, .change(changeText)) {
                                changeText = ""
                                changing = false
                            }
                        }
                        .disabled(changeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } footer: {
                if d.isPending { Text("点了在卡片的“你的决定”下记一行，总管下一轮照着做。") }
            }
        }
        .navigationTitle("要你决定")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
    }
}

// MARK: - 项目详情

struct ProjectDetailView: View {
    @Environment(PhoneModel.self) private var model
    let id: String

    var body: some View {
        if let p = model.boardProjects.first(where: { $0.id == id }) {
            List {
                Section {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        BoardStatusDot(status: p.status)
                        Text(p.title).font(.headline)
                        Text(p.status.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                    if !p.summary.isEmpty { Text(p.summary) }
                    if !p.next.isEmpty { Text("下一步：\(p.next)").foregroundStyle(.secondary) }
                    ProjectMeta(project: p)
                }
                if !p.body.isEmpty {
                    Section { MarkdownBlocks(text: p.body) }
                }
            }
            .navigationTitle(p.title)
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("这个项目已经不在了", systemImage: "tray")
        }
    }
}

// MARK: - 报告

private struct BoardReportView: View {
    @Environment(PhoneModel.self) private var model
    let path: String

    var body: some View {
        let text = model.vaultRoot.flatMap { try? String(contentsOf: $0.appendingPathComponent(path), encoding: .utf8) }
        ScrollView {
            if let text {
                MarkdownBlocks(text: Frontmatter.parse(text).body)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ContentUnavailableView("没读到报告", systemImage: "doc.questionmark")
            }
        }
        .navigationTitle((path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}
