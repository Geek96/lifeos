import SwiftUI
import LifeOSCore

// 项目详情（两端共用，0.5.0）：现状 → 推进图、版本 → 等你做的 → 最近三天的进展 → 其余照项目卡原样。
// 卡片正文一个字不丢：做完的待办、更早的进展收起来，点开都在。

struct BoardProjectPage: View {
    let project: BoardProject
    let data: BoardData
    @Environment(\.openBoard) private var open

    var body: some View {
        let p = project
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                FlowWrap(spacing: Theme.Space.s) {
                    Text(p.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 5) { BoardStatusDot(status: p.status).accessibilityHidden(true); Text(p.status.rawValue).font(.boardMid).foregroundStyle(Theme.quiet) }.padding(.top, 5)
                }
                WeekDots(days: ProjectPulse.make(p, flows: [], now: data.now, calendar: data.calendar).days, now: data.now, calendar: data.calendar)
                if !p.summary.isEmpty { Text(p.summary).textSelection(.enabled) }
                // 开头的“🙋 N 件等你 · ”是脚本加的，下面有整份清单，不重复
                let next = p.next.replacingOccurrences(of: #"^🙋 \d+ 件等你 · "#, with: "", options: .regularExpression)
                if !next.isEmpty { Text("下一步：\(next)").font(.boardMid).foregroundStyle(Theme.quiet).textSelection(.enabled) }
                let meta = [p.owner, p.updated.isEmpty ? "" : "更新 \(p.updated)", p.vision.isEmpty ? "" : "愿景：\(p.vision)"].filter { !$0.isEmpty }
                if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.boardSmall).foregroundStyle(Theme.quiet) }
            }
            .boardCard()
            ProjectExtras(project: p, data: data)
            let refs = DraftLinks.referenced(in: [p.summary, p.next, p.body].joined(separator: "\n"), drafts: data.articles.filter { $0.source == .draft }.map(\.doc))
            if !refs.isEmpty {
                BoardSection(title: "提到的草案", icon: "doc.richtext") {
                    BoardRows(items: data.articles.filter { a in a.source == .draft && refs.contains { $0.name == a.doc.name } }) { ArticleRow(article: $0, data: data) }
                }
            }
            ForEach(Array(ProjectSection.split(p.body).enumerated()), id: \.offset) { _, s in section(s) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.markdownFiles, data.vault.map { MarkdownFiles(document: p.fileURL, vault: $0) })
    }

    @ViewBuilder private func section(_ s: ProjectSection) -> some View {
        switch s.title {
        case "要你做的":
            let todos = p(s)
            let done = s.lines.filter { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("- [x]") }
            BoardSection(title: "要你做的", icon: "person.fill", tint: BoardColor.you, note: "\(todos.count) 件") {
                if todos.isEmpty { BoardNotice(text: "都做完了", icon: "checkmark.circle") } else {
                    BoardRows(items: Array(todos.prefix(8))) { RestRow(todo: $0, showsProject: false) }
                    if todos.count > 8 { BoardFold("还有 \(todos.count - 8) 件") { BoardRows(items: Array(todos.dropFirst(8))) { RestRow(todo: $0, showsProject: false) } } }
                }
                if !done.isEmpty { BoardFold("做完的 \(done.count) 件") { MarkdownBlocks(text: done.map { $0.replacingOccurrences(of: "- [x] ", with: "- ").replacingOccurrences(of: "- [X] ", with: "- ") }.joined(separator: "\n")).font(.boardMid).boardCard() } }
            }
        case "进展记录":
            let (recent, older) = s.recentProgress(calendar: data.calendar)
            BoardSection(title: "进展记录", icon: "clock.arrow.circlepath") {
                log(recent)
                if !older.isEmpty { BoardFold("更早的 \(older.filter { $0.hasPrefix("- ") }.count) 条") { log(older) } }
            }
        default:
            let text = s.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || !s.title.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if !s.title.isEmpty { Text(s.title).font(.title3.weight(.semibold)).padding(.horizontal, Theme.Space.xs).accessibilityAddTraits(.isHeader) }
                    if !text.isEmpty { MarkdownBlocks(text: text, largeHeadings: true).font(.boardMid).boardCard() }
                }
            }
        }
    }

    /// 进展一条一段，中间留空，不挤成一片；缩进的补充跟着上一条
    private func log(_ lines: [String]) -> some View {
        var entries: [String] = []
        for l in lines where !l.trimmingCharacters(in: .whitespaces).isEmpty {
            if l.hasPrefix("- ") || entries.isEmpty { entries.append(l.hasPrefix("- ") ? String(l.dropFirst(2)) : l) } else { entries[entries.count - 1] += "\n" + l }
        }
        return LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(Array(entries.enumerated()), id: \.offset) { i, e in
                if i > 0 { Divider() }
                MarkdownBlocks(text: e).font(.boardMid).lineSpacing(2)
            }
        }
        .boardCard()
    }

    private func p(_ s: ProjectSection) -> [BoardTodo] { BoardTodo.open(in: project, calendar: data.calendar).map { $0.checked(against: data.flows) } }
}

/// 决策卡
struct BoardDecisionPage: View {
    let decision: BoardDecision
    let data: BoardData
    @Environment(\.openBoard) private var open

    var body: some View {
        let d = decision
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(d.title).font(.title2.bold())
                Text([d.project, d.effort.hint, d.state].filter { !$0.isEmpty }.joined(separator: " · ")).font(.boardMid).foregroundStyle(Theme.quiet)
            }
            MarkdownBlocks(text: d.body, largeHeadings: true).boardCard()
            if let path = d.report, let root = data.vault, BoardStore(vault: root).reportURL(for: d) != nil {
                Button { open(.report(path)) } label: { Label("看报告", systemImage: "doc.text") }.buttonStyle(.bordered)
            }
            Label(d.isPending ? (d.isAnswered ? "已回复，等总管处理" : "等你决定。在对话里告诉总管就行，总管会更新这张卡。") : "已定",
                  systemImage: d.isPending ? "hourglass" : "checkmark.circle")
                .font(.boardMid).foregroundStyle(Theme.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 从看板点进来的一页（两端同一份内容，外面的滚动和返回各自做）
struct BoardDestinationPage: View {
    let destination: BoardDestination
    let data: BoardData

    var body: some View { page.environment(\.boardCalendar, data.calendar) }

    @ViewBuilder private var page: some View {
        switch destination {
        case .project(let id):
            if let p = data.projects.first(where: { $0.id == id }) { BoardProjectPage(project: p, data: data) } else { gone("这个项目已经不在了") }
        case .decision(let id):
            if let d = data.decisions.first(where: { $0.id == id }) { BoardDecisionPage(decision: d, data: data) } else { gone("这张决策卡已经不在了", "可能总管已经处理掉了。") }
        case .draft(let name): article("草案", .draft, name)
        case .article(let name): article("长文", .article, name)
        case .reference(let path):
            if let root = data.vault, let d = BoardStore(vault: root).loadReference(path) {
                DraftReaderContent(draft: d, folder: "资料").environment(\.markdownFiles, MarkdownFiles(document: d.fileURL, vault: root))
            } else { gone("没找到这份资料", "\(path) 可能改名或删掉了。") }
        case .report(let path):
            if let text = data.vault.flatMap({ try? String(contentsOf: $0.appendingPathComponent(path), encoding: .utf8) }) {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    Text((path as NSString).lastPathComponent).font(.title2.bold())
                    MarkdownBlocks(text: Frontmatter.parse(text).body, largeHeadings: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else { gone("没读到报告") }
        case .version(let id):
            if let c = data.versions.first(where: { $0.id == id }) { VersionDetailContent(card: c) } else { gone("这张版本卡已经不在了") }
        case .flow(let name, let step): BoardFlowPage(data: data, name: name, step: step)
        case .allProjects: BoardAllProjects(data: data)
        case .allVersions: BoardAllVersions(data: data)
        case .decided: BoardDecidedList(data: data)
        case .tab(let t): BoardTabContent(tab: t, data: data)
        case .oldDispatch: EmptyView()
        }
    }

    @ViewBuilder private func article(_ folder: String, _ source: BoardArticle.Source, _ name: String) -> some View {
        if let a = data.articles.first(where: { $0.source == source && $0.doc.name == name }) { ArticleReader(article: a, vault: data.vault) }
        else { gone("没找到这份\(folder)", "派活/\(folder)/\(name).md 可能改名或移走了。") }
    }

    private func gone(_ title: String, _ why: String = "") -> some View {
        ContentUnavailableView(title, systemImage: "doc.questionmark", description: Text(why))
    }
}

extension BoardDestination {
    var pageTitle: String {
        switch self {
        case .project: "项目"
        case .decision: "等你决定"
        case .report: "报告"
        case .draft: "草案"
        case .article: "长文"
        case .reference: "资料"
        case .version: "版本"
        case .flow: "推进图"
        case .tab(let t): t.rawValue
        case .allProjects: "所有项目"
        case .allVersions: "各 App 的版本"
        case .decided: "定过的事"
        case .oldDispatch: "派活"
        }
    }

    /// 对应的文件（电脑上“在访达中显示”用）
    func fileURL(_ data: BoardData) -> URL? {
        switch self {
        case .project(let id), .decision(let id), .version(let id): URL(fileURLWithPath: id)
        case .draft(let n): data.vault?.appendingPathComponent("派活/草案/\(n).md")
        case .article(let n): data.vault?.appendingPathComponent("派活/长文/\(n).md")
        case .reference(let p), .report(let p): data.vault?.appendingPathComponent(p)
        case .flow(let n, _): data.vault?.appendingPathComponent("派活/推进/\(n).json")
        default: nil
        }
    }
}
