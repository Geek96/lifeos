import SwiftUI
import AppKit
import LifeOSCore

// 电脑版看板（2026-12-19）：和手机“执行 → 看板”同一份数据（解析在 LifeOSCore/Board.swift、BoardDrafts.swift）。
// 0.5.0 起是首页 / 推进图 / 阅读 / 数据四页，页面都在 UI/Shared/Board*.swift，这里只管左栏进来以后的外框、返回和离屏截图。
// 只读：批复和修改意见都在对话里告诉总管，只有总管写这些文件。这里没有任何写入。

extension AppModel {
    /// 从别的页（比如远景页的“相关项目”）跳到看板的某张卡；返回回到看板总览
    func showBoardProject(_ id: String) {
        page = .board
        boardHistory = []
        boardOpen = .project(id)
    }

    func openBoard(_ target: BoardDestination) {
        switch target {
        case .tab(let t):
            boardTab = t
            boardFlowFocus = nil
            boardHistory = []
            boardOpen = nil
        case .flow(let name, let step):
            // 推进图是四页里的一页：切过去看那一张，点亮那一步
            boardFlowFocus = (name, step)
            boardTab = .flow
            boardHistory = []
            boardOpen = nil
        default:
            if let current = boardOpen { boardHistory.append(current) }
            boardOpen = target
        }
    }

    /// 正在看某一张推进图：这页自己管滚动
    var boardShowsFlow: Bool { boardOpen == nil && boardTab == .flow && boardFlowFocus != nil }

    func boardBack() {
        boardOpen = boardHistory.popLast()
    }
}

struct BoardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.boardShowsFlow {
                BoardPageContent(open: nil)       // 名单和图各滚各的
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        BoardPageContent(open: model.boardOpen)
                    }
                    .environment(\.boardScrollTo, BoardScrollAction { id in withAnimation(.snappy) { proxy.scrollTo(id) } })
                }
                .id(model.boardOpen.map { "\($0)" } ?? model.boardTab.rawValue)     // 换页回到顶上
            }
        }
        .background(BoardColor.page)
        .environment(\.openBoard, OpenBoardAction { model.openBoard($0) })
        // 正文里的草案、长文、资料链接（MarkdownBlocks 换成了 `lifeos-draft://`）在看板里打开，其他链接交给系统
        .environment(\.openURL, OpenURLAction { url in
            guard let d = BoardDestination(url: url) else { return .systemAction }
            model.openBoard(d)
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
    @Environment(AppModel.self) private var model
    let open: BoardDestination?

    var body: some View {
        let data = model.boardData
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            if let open {
                HStack {
                    Button { model.boardBack() } label: { Label(model.boardHistory.last?.pageTitle ?? model.boardTab.rawValue, systemImage: "chevron.left") }
                        .buttonStyle(.borderless)
                    Spacer()
                    if let url = open.fileURL(data) { Button("在访达中显示") { model.reveal(url) }.buttonStyle(.borderless).font(.caption) }
                }
                BoardDestinationPage(destination: open, data: data)
            } else {
                HStack(alignment: .center, spacing: Theme.Space.l) {
                    Text("看板").font(.largeTitle.bold())
                    BoardTabBar(tab: Binding(get: { model.boardTab }, set: { model.boardTab = $0; model.boardFlowFocus = nil }),
                                unread: data.articles.filter { !ReadingStore.shared.marks.isRead($0) }.count)
                        .frame(maxWidth: 460)
                    Spacer(minLength: 0)
                    if let root = model.vaultRoot { Button("在访达中显示") { model.reveal(root.appendingPathComponent("派活")) }.buttonStyle(.borderless).font(.caption) }
                }
                BoardTabContent(tab: model.boardTab, data: data, flowFocus: model.boardFlowFocus)
            }
        }
        .padding([.horizontal, .top], Theme.Space.xl)
        .padding(.bottom, model.boardShowsFlow ? 0 : Theme.Space.xl)
        .frame(maxWidth: open != nil ? 800 : model.boardShowsFlow ? 1440 : 1180, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// 远景页“相关项目”里的一行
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

#if DEBUG
/// 调试：`-debugBoardSnapshot 目录`（可加 `-debugBoardDark 1`、`-debugBoardWidth 1180`；单张推进图自己滚动，按 `-debugBoardHeight 900` 那么高画）启动后把四页、一个项目、每篇草案和长文画成 PNG，然后退出。
/// 用一个不显示的窗口画（没有截屏权限、屏幕锁着也行），图片、宽度这些异步的东西都会等到
enum BoardSnapshot {
    @MainActor
    static func runIfAsked(_ model: AppModel) async {
        let ud = UserDefaults.standard
        guard let dir = ud.string(forKey: "debugBoardSnapshot") else { return }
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
        let width = ud.double(forKey: "debugBoardWidth") > 0 ? ud.double(forKey: "debugBoardWidth") : 1180
        var pages: [(String, BoardTab, BoardDestination?)] = [("1-首页", .home, nil), ("2-推进图", .flow, nil), ("3-阅读", .reading, nil), ("4-数据", .data, nil)]
        if let f = model.boardData.flowOverview.all.first {
            pages.append(("2-推进图-一张", .flow, .flow(f.name, step: nil)))
            if let s = model.boardFlows.first(where: { $0.name == f.name })?.steps.first(where: { !$0.isFinished }) { pages.append(("2-推进图-点开一步", .flow, .flow(f.name, step: s.id))) }
        }
        if let p = model.boardProjects.first(where: { p in model.boardFlows.contains { $0.project == p.title } }) ?? model.boardProjects.first { pages.append(("5-项目", .home, .project(p.id))) }
        for (i, a) in model.boardArticles.enumerated() { pages.append(("6-读\(i + 1)", .reading, a.destination)) }
        if let c = model.boardVersions.first { pages.append(("7-版本", .home, .version(c.id))) }
        for (name, tab, open) in pages {
            model.boardTab = tab
            model.boardFlowFocus = nil
            model.boardOpen = nil
            if let open { model.openBoard(open) }
            let fixed: CGFloat? = model.boardShowsFlow ? (ud.double(forKey: "debugBoardHeight") > 0 ? ud.double(forKey: "debugBoardHeight") : 900) : nil
            let host = NSHostingView(rootView: BoardPageContent(open: model.boardOpen).environment(model).frame(width: width, height: fixed).background(BoardColor.page))
            let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: ud.bool(forKey: "debugBoardDark") ? .darkAqua : .aqua)
            window.contentView = host
            window.orderBack(nil)
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(350))
                window.setContentSize(NSSize(width: width, height: fixed ?? min(12000, max(400, host.fittingSize.height))))
                host.layoutSubtreeIfNeeded()
            }
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            }
            window.close()
        }
        NSApp.terminate(nil)
    }
}
#endif
