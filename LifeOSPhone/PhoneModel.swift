import SwiftUI
import LifeOSCore

/// 手机版：内容由电脑决定，手机通过 Möbius Sync（Syncthing，发送和接收）拿到 vault。
/// 写入只有五种：`toggleShopping` 只改 `健康/购物清单.md` 里那一行的勾选框（`ShoppingList.toggle`）；
/// `saveFocus` 往 `健康/专注/当天.md` 追加一行（这个文件夹只有手机写）；`saveWorkout` 在 `健康/训练记录/` 新建一个文件（不覆盖）；
/// 派活（2026-12-07 第一期）：在 `派活/` 新建活文件、往活文件的 `## 回复` / `## 批准` 追加一行、改 `state` / `keep`（`PhoneDispatchView.swift`），永远不写 `派活/报告/`；
/// `phoneUsed` 推算的睡眠只补 `健康/睡眠/` 里还没有的那天；专注联动远景步骤、选了“做完了”时 `completeStep` 只把那一步的勾选框勾上。不删除、不改名任何文件。
/// 用户在“文件”里选同步过来的文件夹（选 vault 本身或它的上级都行）；选上级时 CourseOS 学期目录也在授权范围内。
@Observable
@MainActor
final class PhoneModel {
    static let bookmarkKey = "folderBookmark"

    /// 用户选的文件夹（安全作用域，一直开着）
    private(set) var picked: URL?
    private(set) var vaultRoot: URL?
    var setupError: String?
    var courseError: String?

    var config = LifeConfig()
    var items: [LifeItem] = []
    var snapshot = CourseOSSnapshot.empty
    var health = HealthSnapshot.empty
    var things: [Thing] = []
    var finance = FinanceSnapshot.empty
    var trips: [Trip] = []
    var vision = VisionSnapshot.empty
    /// 专注记录（`健康/专注/`），旧的在前
    var focus: [FocusSession] = []
    /// 休息记录（专注文件里的 `〔休息〕` 行）；`focus` 里没有休息
    var rests: [FocusSession] = []
    /// CourseOS 学期目录下的 `期末总进度.md`（只读，专注选“做什么”用）；没有或没同步就是空
    var finals: [FinalsCourse] = []
    /// 专注“做什么”的分类（`健康/专注分类.md`，12-20）；没有这个文件 = 空，选择器和以前一样
    var focusCategories = FocusCategories.empty
    /// 收藏：卡池、积分、抽到的卡（手机只看，抽卡在电脑上）
    var cards = CardsSnapshot.empty
    /// 派活（`派活/` 的活 + `派活/报告/` 的同名报告），新的在前。手机只写活文件，不写报告
    var dispatch: [DispatchTask] = []
    /// 看板：`派活/项目/` 和 `派活/决策/`
    var boardProjects: [BoardProject] = []
    var boardDecisions: [BoardDecision] = []
    /// 看板的草案栏（`派活/草案/*.md`，只读，改得新的在前）
    var boardDrafts: [BoardDraft] = []
    /// 看板的版本栏（`派活/版本/*.md`，只读）
    var boardVersions: [AppVersionCard] = []
    /// 看板 v2（0.5.0）：推进图、草案和长文、用量、训练日子（训练不看健康插件开没开）
    var boardFlows: [BoardFlow] = []
    var boardArticles: [BoardArticle] = []
    var boardUsage = BoardUsage.Loaded.missing
    var boardWorkouts: [Date] = []
    var boardFocus: [FocusSession] = []
    /// 看板按哪个时区看日期（`派活/看板.json`，没有就是设备时区）；只管看板，日历、提醒还是设备时区
    var boardClock = BoardClock(calendar: .current)
    var lastLoad: Date?
    var clock = Date()
    /// 事项的定时提醒（v0.4.0）：每次重新读取后重排本地通知
    @ObservationIgnored private let reminders = ReminderScheduler()
    /// 上一轮排完的结果（排了几个 / 通知被关了），设置页显示
    private(set) var reminderStatus = ReminderScheduler.Status.unknown
    /// 没写 `remind` 的约定默认提前几分钟（0 = 关）；改了马上重排
    var defaultRemindMinutes = ReminderScheduler.defaultEventMinutes {
        didSet {
            ReminderScheduler.defaultEventMinutes = defaultRemindMinutes
            rescheduleReminders()
        }
    }
    /// 一句短提示（勾购物清单没写成时），几秒后自己消失
    var notice: String?

    let calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    // MARK: - 选文件夹

    func boot() {
        #if DEBUG
        // 模拟器调试：启动参数 `-debugVaultPath <Mac 上的路径>` 直接读，不走文件选择
        if let path = UserDefaults.standard.string(forKey: "debugVaultPath") {
            open(URL(fileURLWithPath: path), saveBookmark: false, scoped: false)
            // 模拟器里测勾选（只对 -debugVaultPath 指的副本）：`-debugToggleShopping <那一项的文字>` 启动时勾 / 取消一次
            if let text = UserDefaults.standard.string(forKey: "debugToggleShopping"),
               let item = health.shopping.first(where: { $0.text == text }) {
                toggleShopping(item)
            }
            return
        }
        #endif
        guard let data = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else {
            setupError = "之前选的文件夹找不到了，重新选一次"
            return
        }
        open(url, saveBookmark: stale)
    }

    func choose(_ url: URL) {
        open(url, saveBookmark: true)
    }

    private func open(_ url: URL, saveBookmark: Bool, scoped: Bool = true) {
        picked?.stopAccessingSecurityScopedResource()
        guard !scoped || url.startAccessingSecurityScopedResource() else {
            setupError = "没有权限读这个文件夹，重新选一次"
            return
        }
        picked = url
        guard let vault = Self.findVault(in: url) else {
            vaultRoot = nil
            setupError = "这个文件夹里没找到 LifeOS vault（有 lifeos.json 或 .lifeos/ 的文件夹）"
            return
        }
        if saveBookmark, let data = try? url.bookmarkData() {
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        }
        setupError = nil
        vaultRoot = vault
        reload()
    }

    /// 选的就是 vault，或者往下找三层
    static func findVault(in url: URL) -> URL? {
        let fm = FileManager.default
        func isVault(_ u: URL) -> Bool {
            fm.fileExists(atPath: LifeConfig.fileURL(vault: u).path) || VaultStore(root: u).looksValid
        }
        var level = [url]
        for _ in 0...3 {
            if let hit = level.first(where: isVault) { return hit }
            level = level.flatMap { dir in
                ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                    .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
        }
        return nil
    }


    /// 看板四页要的数据
    var boardData: BoardData {
        BoardData(projects: boardProjects, decisions: boardDecisions, flows: boardFlows, articles: boardArticles, versions: boardVersions,
                  usage: boardUsage, focus: boardFocus, workouts: boardWorkouts, visionOrder: vision.visions.map(\.title),
                  vault: vaultRoot, now: clock, clock: boardClock)
    }

    // MARK: - 载入

    func reload() {
        guard let root = vaultRoot else { return }
        config = LifeConfig.load(vault: root)
        let previousItemCount = items.count
        items = VaultStore(root: root).loadItems(calendar: calendar)
        health = config.plugins.health ? HealthStore(vault: root).load(calendar: calendar) : .empty
        things = config.plugins.things ? ThingStore(vault: root).load(calendar: calendar) : []
        finance = config.plugins.finance ? FinanceStore(vault: root).load(calendar: calendar) : .empty
        trips = config.plugins.travel ? TravelStore(vault: root).loadTrips(calendar: calendar) : []
        vision = config.plugins.vision ? VisionStore(vault: root).load(calendar: calendar) : .empty
        let focusAll = FocusStore(vault: root).loadAll(calendar: calendar)
        focus = focusAll.filter { $0.kind == .focus }
        rests = focusAll.filter { $0.kind == .rest }
        cards = config.plugins.cards ? CardsStore(vault: root).load(calendar: calendar) : .empty
        dispatch = DispatchStore(vault: root).load(calendar: calendar)
        let board = BoardStore(vault: root)
        boardClock = board.loadClock(device: calendar)
        let zoned = boardClock.calendar
        boardProjects = board.loadProjects()
        boardDecisions = board.loadDecisions(calendar: zoned)
        boardVersions = board.loadVersions()
        boardFlows = board.loadFlows(calendar: zoned)
        boardArticles = board.loadArticles()
        boardDrafts = boardArticles.filter { $0.source == .draft }.map(\.doc)
        boardUsage = board.loadUsage(fallback: zoned.timeZone)
        // 健康记录里写的也是用户当地的钟点；时区和设备一样时直接用已经读好的
        let same = zoned.timeZone == calendar.timeZone
        boardWorkouts = (same && config.plugins.health ? health.sessions : HealthStore(vault: root).loadSessions(calendar: zoned)).map(\.date)
        boardFocus = same ? focus : FocusStore(vault: root).load(calendar: zoned)
        finals = config.courseos.resolvedSemesterURL(vault: root).map { FinalsProgress.load(semester: $0) } ?? []
        focusCategories = FocusCategories.load(vault: root)
        if let semesterURL = config.courseos.resolvedSemesterURL(vault: root) {
            do {
                snapshot = try CourseOSBridge.load(semester: semesterURL, calendar: calendar)
                courseError = nil
            } catch {
                snapshot = .empty
                courseError = "没读到课程（CourseOS 学期目录没同步到手机，或者选的文件夹不包含它）"
            }
        } else {
            snapshot = .empty
            courseError = nil
        }
        lastLoad = Date()
        clock = Date()
        // 这次一件事项都没读到、上次有：多半是同步到一半（文件夹暂时空了），先不重排，免得把提醒全清掉
        if !(items.isEmpty && previousItemCount > 0) { rescheduleReminders() }
    }

    /// 按现在的事项重排提醒通知（只排本 App 的提醒，最近的 60 个）
    func rescheduleReminders() {
        guard vaultRoot != nil else { return }
        if reminders.onUpdate == nil {
            reminders.onUpdate = { [weak self] in self?.reminderStatus = $0 }
        }
        reminders.reschedule(items: items, calendar: calendar)
    }

    // MARK: - 唯一的写入：勾购物清单

    /// 勾上 / 取消一项。写之前从磁盘重读，那一行对不上（电脑上改过）就不写，重新读一次并提示。
    /// 用的是选文件夹时一直开着的安全作用域（`picked`）；临时文件放在 App 自己的 tmp 目录。
    func toggleShopping(_ item: ShoppingItem) {
        guard let root = vaultRoot, config.plugins.health else { return }
        let store = HealthStore(vault: root)
        do {
            if try !ShoppingList.toggle(item, at: store.shoppingURL) {
                notice = "这一项在电脑上改过了，已重新读取"
            }
        } catch {
            notice = "没能写入：\(error.localizedDescription)"
        }
        health.shopping = store.loadShopping()
    }

    // MARK: - 手机写的记录：专注、训练、睡眠

    /// 专注结束：追加到开始那天的专注文件
    @discardableResult
    func saveFocus(_ s: FocusSession) -> Bool {
        guard let root = vaultRoot else { return false }
        let store = FocusStore(vault: root)
        do {
            try store.append(s, calendar: calendar)
            focus = store.load(calendar: calendar)
        } catch {
            notice = "专注没记上：\(error.localizedDescription)"
            return false
        }
        if let link = s.link { completeStep(link, root: root) }
        return true
    }

    /// 休息结束：同样追加到开始那天的专注文件（`〔休息〕` 行）
    func saveRest(_ s: FocusSession) -> Bool {
        guard let root = vaultRoot else { return false }
        let store = FocusStore(vault: root)
        do {
            try store.append(s, calendar: calendar)
            rests = store.loadRests(calendar: calendar)
        } catch {
            notice = "休息没记上：\(error.localizedDescription)"
            return false
        }
        return true
    }

    /// 专注联动的是远景步骤、选了“做完了”：在项目文件里勾上那一步（手机写的第五样，2026-12-05 用户同意）。
    /// 专注记录已经写好了，这里勾不上只提示一句，不影响记录；期末总进度永远不写（`completeStep` 对期末返回 nil）。
    private func completeStep(_ link: FocusLink, root: URL) {
        guard config.plugins.vision else { return }
        let store = VisionStore(vault: root)
        do {
            guard let outcome = try store.completeStep(link, calendar: calendar) else { return }
            switch outcome {
            case .ticked: notice = "已勾上：\(link.item)"
            case .alreadyDone: notice = "这一步已经勾过了"
            case .notFound: notice = "没找到这一步，电脑上可能改过；专注已记下"
            case .ambiguous: notice = "有同名的步骤或项目，没自动勾，到电脑上勾一下"
            }
            vision = store.load(calendar: calendar)
        } catch {
            notice = "步骤没勾上：\(error.localizedDescription)"
        }
    }

    /// 练完：在训练记录里新建一个文件
    @discardableResult
    func saveWorkout(title: String, fileTitle: String, start: Date, end: Date, sets: [LoggedSet], note: String) -> Bool {
        guard let root = vaultRoot, config.plugins.health else { return false }
        let store = HealthStore(vault: root)
        do {
            try store.writeSession(title: title, fileTitle: fileTitle, date: start, start: start, end: end,
                                   sets: sets, note: note, calendar: calendar)
            health.sessions = store.loadSessions(calendar: calendar)
            return true
        } catch {
            notice = "训练没记上：\(error.localizedDescription)"
            return false
        }
    }

    /// 回到前台 / 进后台时记一次“在用手机”；早上第一次用时推算昨晚的睡眠
    func phoneUsed() {
        guard let night = PhoneUsage.record(vault: vaultRoot), let root = vaultRoot else { return }
        health.sleep = HealthStore(vault: root).loadSleep(calendar: calendar)
        notice = "按昨晚用手机的时间记了睡眠：\(Fmt.string(night.bed, "H:mm")) 到 \(Fmt.string(night.wake, "H:mm"))"
    }

    // MARK: - 日历数据（和电脑版 AppModel 同一套算法）

    func occurrences(in range: DateInterval) -> [Occurrence] {
        let life = items.flatMap { Recurrence.occurrences(of: $0, in: range, calendar: calendar) }
        let course = CourseOSBridge.occurrences(snapshot, in: range, config: config, calendar: calendar)
        let owned = ThingCalendar.occurrences(things, in: range, calendar: calendar)
        let charges = vaultRoot.map {
            FinanceCalendar.occurrences(finance.subscriptions, fileURL: FinanceStore(vault: $0).subscriptionsURL, in: range, calendar: calendar)
        } ?? []
        let travel = TravelCalendar.occurrences(trips, in: range, calendar: calendar)
        let plans = VisionCalendar.occurrences(vision, in: range, calendar: calendar)
        return (life + course + owned + charges + travel + plans).sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// 负荷：多看 5 天，让截止前摊下来的课业算进来
    func loads(for range: DateInterval) -> [Date: DayLoad] {
        let wide = DateInterval(start: range.start, end: range.end.addingTimeInterval(5 * 86400))
        var c = config
        c.layers = .init(classes: true, courseDeadlines: true, courseOptional: false)
        let life = items.flatMap { Recurrence.occurrences(of: $0, in: wide, calendar: calendar) }
        let course = CourseOSBridge.occurrences(snapshot, in: wide, config: c, calendar: calendar)
        return Insights.loads(life + course, calendar: calendar)
    }

    func dayRange(_ day: Date) -> DateInterval {
        let s = calendar.startOfDay(for: day)
        return DateInterval(start: s, end: calendar.date(byAdding: .day, value: 1, to: s) ?? s)
    }

    var upcoming: [Occurrence] { Insights.upcoming(items, now: clock, calendar: calendar) }
}
