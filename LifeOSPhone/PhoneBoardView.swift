import SwiftUI
import LifeOSCore

// 看板（2026-12-17，替代执行 Tab 的“派活”段；0.5.0 起是 首页 / 推进图 / 阅读 / 数据 四页）。
// 页面都在 LifeOS/UI/Shared/Board*.swift，两端共用；这里只管手机的导航、下拉刷新和四页切换。
// 看板只读（12-17 用户定：批复都在对话里告诉总管，只有总管写看板文件）。唯一记的是“读过”，存在本机 UserDefaults，不写 vault。

struct PhoneBoardView: View {
    @Environment(PhoneModel.self) private var model
    @State private var path: [BoardDestination] = []
    @State private var tab = BoardTab.home

    var body: some View {
        let data = model.boardData
        NavigationStack(path: $path) {
            ScrollView {
                BoardTabContent(tab: tab, data: data)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.top, Theme.Space.s)
                    .padding(.bottom, Theme.Space.xl)
            }
            .modifier(DebugScroll())
            .id(tab)          // 换页回到顶上
            .background(BoardColor.page)
            .refreshable { model.reload() }
            .safeAreaInset(edge: .top, spacing: 0) {
                BoardTabBar(tab: $tab, unread: data.articles.filter { !ReadingStore.shared.marks.isRead($0) }.count)
                    .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
                    .background(BoardColor.page)
            }
            .safeAreaInset(edge: .bottom) { PhoneNoticeBanner() }
            .navigationTitle("看板")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { ExecuteSegmentPicker() }
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            }
            .navigationDestination(for: BoardDestination.self) { d in
                if d == .oldDispatch {
                    PhoneDispatchView(embedded: true).navigationTitle("派活")
                } else {
                    ScrollView {
                        BoardDestinationPage(destination: d, data: model.boardData)
                            .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                    }
                    .modifier(DebugScroll())
                    .background(BoardColor.page)
                    .refreshable { model.reload() }
                    .navigationTitle(d.pageTitle)
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .onAppear {
                model.reload()
                openDebugRoute()
            }
        }
        .environment(\.openBoard, OpenBoardAction { open($0) })
        // 正文里的草案、长文、资料链接（MarkdownBlocks 换成了 `lifeos-draft://`）推进去看，其他链接照常交给系统
        .environment(\.openURL, OpenURLAction { url in
            guard let d = BoardDestination(url: url) else { return .systemAction }
            open(d)
            return .handled
        })
    }

    private func open(_ d: BoardDestination) {
        if case .tab(let t) = d {
            path = []
            tab = t
        } else {
            path.append(d)
        }
    }

    /// 调试：`-debugBoardTab 数据` 先看哪一页；`-debugBoardOpen …`（写法见 `BoardDestination.init(debugArgument:)`）直接点进去（只在 Debug、只开一次）
    private func openDebugRoute() {
        #if DEBUG
        guard !Self.debugOpened else { return }
        Self.debugOpened = true
        if let t = UserDefaults.standard.string(forKey: "debugBoardTab").flatMap(BoardTab.init) { tab = t }
        if let arg = UserDefaults.standard.string(forKey: "debugBoardOpen"), let d = BoardDestination(debugArgument: arg, data: model.boardData) { path = [d] }
        #endif
    }

    #if DEBUG
    @MainActor private static var debugOpened = false
    #endif
}

/// 调试：`-debugBoardScroll 800` 打开后往下滚这么多（截图用）；平时什么都不做
private struct DebugScroll: ViewModifier {
    #if DEBUG
    @State private var position = ScrollPosition()
    func body(content: Content) -> some View {
        let y = UserDefaults.standard.double(forKey: "debugBoardScroll")
        if y > 0 {
            content.scrollPosition($position).task {
                try? await Task.sleep(for: .seconds(1))
                position.scrollTo(y: y)
            }
        } else { content }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}
