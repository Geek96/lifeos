import SwiftUI
import LifeOSCore

// 看板（2026-12-17，替代执行 Tab 的“派活”段）：上面“要你决定”的决策卡，下面各项目现状。
// 数据是 Mac 上的总管 agent 写的 `派活/决策/*.md`、`派活/项目/*.md`（解析在 LifeOSCore/Board.swift）。
// 看板只读（12-17 用户定：批复都在对话里告诉总管，只有总管写看板文件）。旧的派活列表从底部“旧派活与报告”进。
// 草案栏（12-19）：`派活/草案/*.md`，点开读全文；正文里标准链接 `[标题](派活/草案/….md)` 能点过去（`DraftLinks`，链接走 openURL，找不到显示“没找到这份草案”）。
// 12-20 起 `[标题](派活/资料/….md)`（可以在子文件夹里）也能点过去，推进资料页。

/// 看板里的导航（不用 String，免得和推进来的旧派活列表的 String 目的地冲突）
enum BoardRoute: Hashable {
    case decision(String)
    case project(String)
    case report(String)
    /// 草案，按文件名（去掉 .md）
    case draft(String)
    /// 版本卡，按文件路径
    case version(String)
    /// `派活/资料/` 下的一份资料，按 vault 里的相对路径（12-20）
    case reference(String)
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
    @State private var path: [BoardRoute] = []

    private var pending: [BoardDecision] { model.boardDecisions.filter(\.isPending) }
    private var open: [BoardProject] { model.boardProjects.filter { $0.status != .done } }
    private var done: [BoardProject] { model.boardProjects.filter { $0.status == .done } }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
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
                    if model.boardDrafts.isEmpty {
                        Text("还没有草案").foregroundStyle(.secondary)
                    }
                    ForEach(model.boardDrafts) { d in
                        NavigationLink(value: BoardRoute.draft(d.name)) { DraftRow(draft: d) }
                    }
                } header: {
                    Text("草案").id("drafts")
                } footer: {
                    Text("要你看、改、拍板的规格和方案。只读，意见在对话里告诉总管。")
                }

                Section {
                    if model.boardVersions.isEmpty {
                        Text("还没有版本卡").foregroundStyle(.secondary)
                    }
                    ForEach(model.boardVersions) { c in
                        NavigationLink(value: BoardRoute.version(c.id)) { VersionCardSummary(card: c) }
                    }
                } header: {
                    Text("版本").id("versions")
                } footer: {
                    Text("每个 App 的最新版本和这版主要更新，点开看完整记录。")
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
                case .draft(let name): PhoneDraftView(name: name)
                case .reference(let path): PhoneReferenceView(path: path)
                case .version(let id): PhoneVersionView(id: id)
                case .oldDispatch: PhoneDispatchView(embedded: true).navigationTitle("派活")
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) { ExecuteSegmentPicker() }
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            }
            .refreshable { model.reload() }
            .onAppear {
                model.reload()
                openDebugRoute()
                #if DEBUG
                // 调试：`-debugBoardScroll drafts|versions` 打开后滚到草案 / 版本那一节（截图用）
                if let anchor = UserDefaults.standard.string(forKey: "debugBoardScroll") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(anchor, anchor: .top) }
                }
                #endif
            }
            }
            .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
        }
        // 正文里的草案链接（MarkdownBlocks 换成了 `lifeos-draft://`）推进草案页（找不到就显示“没找到这份草案”），其他链接照常交给系统
        .environment(\.openURL, OpenURLAction { url in
            if let ref = DraftLinks.referencePath(from: url) {
                path.append(.reference(ref))
                return .handled
            }
            guard let name = DraftLinks.name(from: url) else { return .systemAction }
            path.append(.draft(name))
            return .handled
        })
    }

    /// 调试：`-debugBoardOpen draft:<文件名>` 打开某份草案，`project:<标题>` 打开某个项目卡，`version:<App 名>` 打开某张版本卡（只在 Debug、只开一次）
    private func openDebugRoute() {
        #if DEBUG
        guard path.isEmpty, !Self.debugOpened, let arg = UserDefaults.standard.string(forKey: "debugBoardOpen") else { return }
        Self.debugOpened = true
        if arg.hasPrefix("draft:") {
            path = [.draft(String(arg.dropFirst(6)))]
        } else if arg.hasPrefix("version:"), let c = model.boardVersions.first(where: { $0.title == String(arg.dropFirst(8)) }) {
            path = [.version(c.id)]
        } else if arg.hasPrefix("project:"), let p = model.boardProjects.first(where: { $0.title == String(arg.dropFirst(8)) }) {
            path = [.project(p.id)]
        }
        #endif
    }

    #if DEBUG
    @MainActor private static var debugOpened = false
    #endif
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
                // 和电脑版一样：正文里 `[…](派活/草案/…)` 的链接能点开
                MarkdownBlocks(text: d.body)
            }
            if let path = d.report, let root = model.vaultRoot, BoardStore(vault: root).reportURL(for: d) != nil {
                Section {
                    NavigationLink(value: BoardRoute.report(path)) { Label("看报告", systemImage: "doc.text") }
                }
            }
            Section {
                Label(d.isPending ? (d.isAnswered ? "已回复，等总管处理" : "等你决定") : "已定",
                      systemImage: d.isPending ? "hourglass" : "checkmark.circle")
                    .foregroundStyle(.secondary)
            } footer: {
                if d.isPending { Text("在对话里告诉总管就行，总管会更新这张卡。") }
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
                    // 进展记录里 `[标题](派活/草案/….md)` 的链接点了打开草案
                    Section { MarkdownBlocks(text: p.body) }
                }
                let refs = DraftLinks.referenced(in: [p.summary, p.next, p.body].joined(separator: "\n"), drafts: model.boardDrafts)
                if !refs.isEmpty {
                    Section("提到的草案") {
                        ForEach(refs) { d in
                            NavigationLink(value: BoardRoute.draft(d.name)) { DraftRow(draft: d) }
                        }
                    }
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

// MARK: - 草案

/// 草案全文（只读）。按文件名找，草案被删 / 改名了就提示一句。
private struct PhoneDraftView: View {
    @Environment(PhoneModel.self) private var model
    let name: String

    var body: some View {
        if let d = model.boardDrafts.first(where: { $0.name == name }) {
            ScrollView {
                DraftReaderContent(draft: d)
                    .padding()
            }
            .navigationTitle("草案")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { model.reload() }
        } else {
            ContentUnavailableView("没找到这份草案", systemImage: "doc.questionmark",
                                   description: Text("派活/草案/\(name).md 可能改名或删掉了。"))
        }
    }
}

/// `派活/资料/` 下的一份资料（只读，12-20）：点开时从磁盘读，不在就提示一句
private struct PhoneReferenceView: View {
    @Environment(PhoneModel.self) private var model
    let path: String

    var body: some View {
        if let root = model.vaultRoot, let d = BoardStore(vault: root).loadReference(path) {
            ScrollView {
                DraftReaderContent(draft: d)
                    .padding()
            }
            .navigationTitle("资料")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("没找到这份资料", systemImage: "doc.questionmark",
                                   description: Text("\(path) 可能改名或删掉了。"))
        }
    }
}

// MARK: - 版本

/// 版本卡的完整版本记录（只读）
private struct PhoneVersionView: View {
    @Environment(PhoneModel.self) private var model
    let id: String

    var body: some View {
        if let c = model.boardVersions.first(where: { $0.id == id }) {
            ScrollView {
                VersionDetailContent(card: c).padding()
            }
            .navigationTitle("版本")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { model.reload() }
        } else {
            ContentUnavailableView("这张版本卡已经不在了", systemImage: "shippingbox")
        }
    }
}
