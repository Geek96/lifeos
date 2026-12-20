import SwiftUI
import AppKit
import LifeOSCore

// 电脑版看板（2026-12-19）：和手机“执行 → 看板”同一份数据（解析在 LifeOSCore/Board.swift、BoardDrafts.swift）。
// 左栏“随手 → 看板”：要你决定（决策卡）、项目（项目卡）、草案（`派活/草案/`，能打开读全文）、版本（`派活/版本/`，BoardVersions.swift）。
// 只读：批复和修改意见都在对话里告诉总管，只有总管写这些文件。这里没有任何写入。

/// 看板页正在看什么
enum BoardOpen: Hashable {
    case project(String)
    case decision(String)
    case draft(String)
    case report(String)
    case version(String)
    /// `派活/资料/` 下的一份资料（vault 里的相对路径，12-20）
    case reference(String)

    /// 调试参数 `-debugBoardOpen draft:<文件名>|project:<标题>|decision:<标题>|version:<App 名>|reference:<派活/资料/…md>`
    init?(debugArgument arg: String, projects: [BoardProject], decisions: [BoardDecision], versions: [AppVersionCard] = []) {
        if arg.hasPrefix("draft:") {
            self = .draft(String(arg.dropFirst(6)))
        } else if arg.hasPrefix("reference:") {
            self = .reference(String(arg.dropFirst(10)))
        } else if arg.hasPrefix("project:"), let p = projects.first(where: { $0.title == String(arg.dropFirst(8)) }) {
            self = .project(p.id)
        } else if arg.hasPrefix("version:"), let c = versions.first(where: { $0.title == String(arg.dropFirst(8)) }) {
            self = .version(c.id)
        } else if arg.hasPrefix("decision:"), let d = decisions.first(where: { $0.title == String(arg.dropFirst(9)) }) {
            self = .decision(d.id)
        } else {
            return nil
        }
    }
}

extension AppModel {
    /// 从别的页（比如远景页的“相关项目”）跳到看板的某张卡；返回回到看板总览
    func showBoardProject(_ id: String) {
        page = .board
        boardHistory = []
        boardOpen = .project(id)
    }

    func openBoard(_ target: BoardOpen) {
        if let current = boardOpen { boardHistory.append(current) }
        boardOpen = target
    }

    func boardBack() {
        boardOpen = boardHistory.popLast()
    }
}

struct BoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            BoardPageContent(open: model.boardOpen)
            .padding(Theme.Space.xl)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // 正文里的草案链接（MarkdownBlocks 换成了 `lifeos-draft://`）在看板里打开（找不到就显示“没找到这份草案”），其他链接交给系统
        .environment(\.openURL, OpenURLAction { url in
            if let ref = DraftLinks.referencePath(from: url) {
                model.openBoard(.reference(ref))
                return .handled
            }
            guard let name = DraftLinks.name(from: url) else { return .systemAction }
            model.openBoard(.draft(name))
            return .handled
        })
        .onChange(of: model.page) {
            if model.page != .board {
                model.boardOpen = nil
                model.boardHistory = []
            }
        }
    }
}

/// 看板页的内容（不含滚动），离屏截图也用它
struct BoardPageContent: View {
    let open: BoardOpen?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            switch open {
            case .project(let id): BoardProjectDetail(id: id)
            case .decision(let id): BoardDecisionDetail(id: id)
            case .draft(let name): BoardDraftDetail(name: name)
            case .report(let path): BoardReportDetail(path: path)
            case .version(let id): BoardVersionDetail(id: id)
            case .reference(let path): BoardReferenceDetail(path: path)
            case nil: BoardOverview()
            }
        }
    }
}

// MARK: - 总览

private struct BoardOverview: View {
    @Environment(AppModel.self) private var model
    @State private var showDone = false
    @State private var showDecided = false

    private var pending: [BoardDecision] { model.boardDecisions.filter(\.isPending) }
    private var decided: [BoardDecision] { model.boardDecisions.filter { !$0.isPending } }
    private var open: [BoardProject] { model.boardProjects.filter { $0.status != .done } }
    private var done: [BoardProject] { model.boardProjects.filter { $0.status == .done } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            HStack(alignment: .firstTextBaseline) {
                Text("看板").font(.largeTitle.bold())
                Text("只读 · 批复和意见在对话里告诉总管").font(.callout).foregroundStyle(.secondary)
                Spacer()
                if let root = model.vaultRoot {
                    Button("在访达中显示") { model.reveal(root.appendingPathComponent("派活")) }
                }
            }

            BoardSection(title: "要你决定", count: pending.count) {
                if pending.isEmpty {
                    Text("没有要你决定的事").foregroundStyle(.secondary)
                }
                ForEach(pending) { d in
                    BoardCardButton { model.openBoard(.decision(d.id)) } label: { MacDecisionRow(decision: d) }
                }
                if !decided.isEmpty {
                    DisclosureGroup("已定 \(decided.count) 张", isExpanded: $showDecided) {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            ForEach(decided) { d in
                                BoardCardButton { model.openBoard(.decision(d.id)) } label: { MacDecisionRow(decision: d) }
                            }
                        }
                        .padding(.top, Theme.Space.s)
                    }
                    .foregroundStyle(.secondary)
                }
            }

            BoardSection(title: "项目", count: nil) {
                if model.boardProjects.isEmpty {
                    Text("还没有项目").foregroundStyle(.secondary)
                }
                // 按愿景分组（12-20）：组的顺序跟远景页的愿景一样，写了但没有这个愿景文件的排后面，没写的“未归类”最后
                let groups = BoardProject.groupedByVision(open, visionOrder: model.vision.visions.map(\.title))
                ForEach(groups, id: \.vision) { g in
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        if groups.count > 1 || g.vision != nil {
                            Label(g.vision ?? "未归类", systemImage: g.vision == nil ? "tray" : "mountain.2")
                                .font(.headline).foregroundStyle(.secondary)
                                .padding(.top, Theme.Space.xs)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: Theme.Space.m, alignment: .top)],
                                  alignment: .leading, spacing: Theme.Space.m) {
                            ForEach(g.projects) { p in
                                BoardCardButton { model.openBoard(.project(p.id)) } label: { MacProjectRow(project: p) }
                            }
                        }
                    }
                }
                if !done.isEmpty {
                    DisclosureGroup("已完成 \(done.count) 个", isExpanded: $showDone) {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            ForEach(done) { p in
                                BoardCardButton { model.openBoard(.project(p.id)) } label: { MacProjectRow(project: p) }
                            }
                        }
                        .padding(.top, Theme.Space.s)
                    }
                    .foregroundStyle(.secondary)
                }
            }

            BoardSection(title: "草案", count: nil,
                         footnote: "要你看、改、拍板的规格和方案（派活/草案/），改得新的在前。") {
                if model.boardDrafts.isEmpty {
                    Text("还没有草案").foregroundStyle(.secondary)
                }
                ForEach(model.boardDrafts) { d in
                    BoardCardButton { model.openBoard(.draft(d.name)) } label: { DraftRow(draft: d) }
                }
            }

            BoardSection(title: "版本", count: nil,
                         footnote: "每个 App 的最新版本和这版主要更新（派活/版本/），点开看完整记录。") {
                if model.boardVersions.isEmpty {
                    Text("还没有版本卡").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 360), spacing: Theme.Space.m, alignment: .top)],
                          alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(model.boardVersions) { c in
                        BoardCardButton { model.openBoard(.version(c.id)) } label: { VersionCardSummary(card: c) }
                    }
                }
            }
        }
    }
}

/// 一节：标题（可带数量）+ 内容
private struct BoardSection<Content: View>: View {
    let title: String
    let count: Int?
    var footnote: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                Text(title).font(.title2.weight(.semibold))
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.callout.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Color.yellow.opacity(0.35), in: Capsule())
                }
            }
            if let footnote { Text(footnote).font(.caption).foregroundStyle(.secondary) }
            content
        }
    }
}

/// 整张卡可点
private struct BoardCardButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                label
                Spacer(minLength: Theme.Space.s)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .card()
        }
        .buttonStyle(.plain)
    }
}

private struct MacDecisionRow: View {
    let decision: BoardDecision

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            Text(decision.effort.icon).help(decision.effort.hint).accessibilityLabel(decision.effort.hint)
            VStack(alignment: .leading, spacing: 2) {
                Text(decision.title).font(.headline).foregroundStyle(decision.isAnswered ? .secondary : .primary)
                HStack(spacing: Theme.Space.s) {
                    if !decision.project.isEmpty { Text(decision.project) }
                    Text(decision.effort.hint)
                    if !decision.isPending { Text("已定") } else if decision.isAnswered { Text("已回复") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct MacProjectRow: View {
    let project: BoardProject

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            BoardStatusDot(status: project.status)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(project.title).font(.headline)
                    Text(project.status.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                if !project.summary.isEmpty { Text(project.summary).font(.callout).lineLimit(3) }
                if !project.next.isEmpty {
                    Text("下一步：\(project.next)").font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                MacProjectMeta(project: project)
            }
        }
    }
}

struct MacProjectMeta: View {
    let project: BoardProject

    var body: some View {
        let parts = [project.owner, project.updated.isEmpty ? "" : "更新 \(project.updated)"].filter { !$0.isEmpty }
        if !parts.isEmpty {
            Text(parts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 详情

/// 详情页顶上的返回（回到来路，没有来路回总览）
private struct BoardBackButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            Button { model.boardBack() } label: {
                Label(backTitle, systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            Spacer()
        }
    }

    private var backTitle: String {
        switch model.boardHistory.last {
        case .project(let id): model.boardProjects.first { $0.id == id }?.title ?? "看板"
        case .decision: "要你决定"
        case .draft: "草案"
        case .reference: "资料"
        case .report, .version, nil: "看板"
        }
    }
}

private struct BoardProjectDetail: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        BoardBackButton()
        if let p = model.boardProjects.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    BoardStatusDot(status: p.status)
                    Text(p.title).font(.largeTitle.bold())
                    Text(p.status.rawValue).font(.title3).foregroundStyle(.secondary)
                }
                if !p.summary.isEmpty { Text(p.summary).font(.title3).textSelection(.enabled) }
                if !p.next.isEmpty {
                    Text("下一步：\(p.next)").font(.body).foregroundStyle(.secondary).textSelection(.enabled)
                }
                MacProjectMeta(project: p)
                if !p.vision.isEmpty {
                    Label("愿景：\(p.vision)", systemImage: "mountain.2").font(.callout).foregroundStyle(.secondary)
                }
            }
            let refs = DraftLinks.referenced(in: [p.summary, p.next, p.body].joined(separator: "\n"), drafts: model.boardDrafts)
            if !refs.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("提到的草案").font(.title3.weight(.semibold))
                    ForEach(refs) { d in
                        BoardCardButton { model.openBoard(.draft(d.name)) } label: { DraftRow(draft: d) }
                    }
                }
            }
            if !p.body.isEmpty {
                // 进展记录里 `[标题](派活/草案/….md)` 的链接点了在看板里打开草案
                MarkdownBlocks(text: p.body, largeHeadings: true)
                    .card(padding: Theme.Space.l)
            }
        } else {
            ContentUnavailableView("这个项目已经不在了", systemImage: "tray")
        }
    }
}

private struct BoardDecisionDetail: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        BoardBackButton()
        if let d = model.boardDecisions.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("\(d.effort.icon) \(d.title)").font(.largeTitle.bold())
                Text([d.project, d.effort.hint, d.state].filter { !$0.isEmpty }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            MarkdownBlocks(text: d.body, largeHeadings: true)
                .card(padding: Theme.Space.l)
            if let path = d.report, let root = model.vaultRoot, BoardStore(vault: root).reportURL(for: d) != nil {
                Button { model.openBoard(.report(path)) } label: { Label("看报告", systemImage: "doc.text") }
            }
            Label(d.isPending ? (d.isAnswered ? "已回复，等总管处理" : "等你决定。在对话里告诉总管就行，总管会更新这张卡。") : "已定",
                  systemImage: d.isPending ? "hourglass" : "checkmark.circle")
                .foregroundStyle(.secondary)
        } else {
            ContentUnavailableView("这张决策卡已经不在了", systemImage: "tray", description: Text("可能总管已经处理掉了。"))
        }
    }
}

private struct BoardDraftDetail: View {
    @Environment(AppModel.self) private var model
    let name: String

    var body: some View {
        BoardBackButton()
        if let d = model.boardDrafts.first(where: { $0.name == name }) {
            DraftReaderContent(draft: d)
                .contextMenu { Button("在访达中显示") { model.reveal(d.fileURL) } }
        } else {
            ContentUnavailableView("没找到这份草案", systemImage: "doc.questionmark",
                                   description: Text("派活/草案/\(name).md 可能改名或删掉了。"))
        }
    }
}

/// `派活/资料/` 下的一份资料（12-20）：打开时从磁盘读（经 `BoardStore.loadReference` 检查路径不跑出资料文件夹）
private struct BoardReferenceDetail: View {
    @Environment(AppModel.self) private var model
    let path: String

    var body: some View {
        BoardBackButton()
        if let root = model.vaultRoot, let d = BoardStore(vault: root).loadReference(path) {
            DraftReaderContent(draft: d)
                .contextMenu { Button("在访达中显示") { model.reveal(d.fileURL) } }
        } else {
            ContentUnavailableView("没找到这份资料", systemImage: "doc.questionmark",
                                   description: Text("\(path) 可能改名或删掉了。"))
        }
    }
}

private struct BoardReportDetail: View {
    @Environment(AppModel.self) private var model
    let path: String

    var body: some View {
        BoardBackButton()
        if let text = model.vaultRoot.flatMap({ try? String(contentsOf: $0.appendingPathComponent(path), encoding: .utf8) }) {
            Text((path as NSString).lastPathComponent).font(.title.bold())
            MarkdownBlocks(text: Frontmatter.parse(text).body, largeHeadings: true)
        } else {
            ContentUnavailableView("没读到报告", systemImage: "doc.questionmark")
        }
    }
}

private struct BoardVersionDetail: View {
    @Environment(AppModel.self) private var model
    let id: String

    var body: some View {
        BoardBackButton()
        if let c = model.boardVersions.first(where: { $0.id == id }) {
            VersionDetailContent(card: c)
                .contextMenu { Button("在访达中显示") { model.reveal(c.fileURL) } }
        } else {
            ContentUnavailableView("这张版本卡已经不在了", systemImage: "shippingbox")
        }
    }
}

#if DEBUG
/// 调试：`-debugBoardSnapshot 目录` 启动后把看板总览、第一个有草案链接的项目卡、每份草案、第一张决策卡、第一张版本卡离屏画成 PNG，然后退出
/// （没有截屏权限、或屏幕锁着窗口不画时用来看样子）
enum BoardSnapshot {
    @MainActor
    static func runIfAsked(_ model: AppModel) async {
        guard let dir = UserDefaults.standard.string(forKey: "debugBoardSnapshot") else { return }
        // 截图目录不能在 vault 里面（看板只读，不往 vault 写任何东西）
        if let root = model.vaultRoot {
            let d = URL(fileURLWithPath: dir).standardizedFileURL.resolvingSymlinksInPath().path
            let v = root.standardizedFileURL.resolvingSymlinksInPath().path
            if d == v || d.hasPrefix(v + "/") {
                FileHandle.standardError.write(Data("debugBoardSnapshot：目录在 vault 里面，不写\n".utf8))
                NSApp.terminate(nil)
                return
            }
        }
        try? await Task.sleep(for: .seconds(2))
        var pages: [(String, BoardOpen?)] = [("board", nil)]
        let project = model.boardProjects.first { !DraftLinks.referenced(in: $0.body, drafts: model.boardDrafts).isEmpty }
            ?? model.boardProjects.first
        if let project { pages.append(("board_project", .project(project.id))) }
        for (i, d) in model.boardDrafts.enumerated() { pages.append(("board_draft\(i + 1)", .draft(d.name))) }
        if let d = model.boardDecisions.first { pages.append(("board_decision", .decision(d.id))) }
        if let c = model.boardVersions.first { pages.append(("board_version", .version(c.id))) }
        for (name, open) in pages {
            let view = BoardPageContent(open: open)
                .environment(model)
                .padding(Theme.Space.xl)
                .frame(width: 860, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor))
            let r = ImageRenderer(content: view)
            r.scale = 2
            if let cg = r.cgImage,
               let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            }
        }
        NSApp.terminate(nil)
    }
}
#endif
