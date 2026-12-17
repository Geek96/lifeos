import SwiftUI
import LifeOSCore

/// 专注计时（参考 Forest，但不锁 App、不种树、不惩罚）：
/// 选做什么、多久（或正计时）→ 开始；中途切到别的 App 记一次“离开”和离开多久（锁屏不算离开，怎么算见 `FocusAway`）；
/// 结束时可以写一句做了什么，追加到 `健康/专注/当天.md`；可以接着休息。
/// 休息（专注升级第二期）：不用先专注也能随时开始；选多久、做什么（可以不选）；切到别的 App 不算离开；
/// 到点说一声、问“接着专注吗”（`askNext`），一键接着上次的“做什么”开始下一段。休息也记进当天的专注文件（`〔休息〕` 行），
/// 专注结束后“记下，休息”走的是同一个休息。
/// 进行中的状态存在 UserDefaults，App 被杀掉回来还能接上。
@Observable
@MainActor
final class FocusModel {
    enum Phase: Equatable {
        case idle
        /// end = nil 是正计时
        case focusing(start: Date, end: Date?)
        case resting(start: Date, end: Date)
    }

    /// 没开始时专注页上面选的是专注还是休息
    enum Mode: String, CaseIterable {
        case focus = "专注", rest = "休息"
    }

    static let stateKey = "focusRunning"
    static let presets: [Int] = [25, 45, 60, 90]
    /// 拨盘能拨的范围（分钟），每格 5 分钟
    static let dialRange = 5...180
    static let dialStep = 5
    static let notificationID = "lifeos-focus"
    /// 休息：固定档 + 拨盘（5–60 分钟，每格 5 分钟，一圈 60）
    static let restPresets: [Int] = [5, 10, 15, 30]
    static let restDialRange = 5...60
    /// 休息做什么的预设；“其他”自己写
    static let restActivities = ["讲书", "音乐课", "开发", "走一走"]
    /// 不到这么久的休息不记（误点开始又马上结束）
    static let minRestSeconds: Double = 60

    private(set) var phase: Phase = .idle
    var label = ""
    /// 从期末总进度 / 远景项目里选的来源；`label` 被改成别的就清掉（见 `PhoneFocusView`）
    var link: FocusLink?
    /// 这次选的分钟数；0 = 正计时
    var plannedMinutes = 25
    var restMinutes = 5
    /// 休息做什么（可以空着）；休息中也能改，结束时按当时的记
    var restLabel = ""
    var mode: Mode = .focus
    /// 休息刚结束：专注页上面问一句“接着专注吗”
    var askNext = false
    /// “接着专注吗”问到什么时候为止（休息结束后 30 分钟）；过了就不再问，App 重开也不恢复
    private var askNextUntil: Date?
    /// 休息做什么选了“其他”（自己写）；设置页和休息中共用，写的字删空了也不收起输入框
    var restOther = false
    private(set) var leaves = 0
    private(set) var leaveSeconds: Double = 0
    /// 刚结束、等着写备注的那段
    var pending: FocusSession?

    private var away = FocusAway()
    /// 结束了、还没交给 `saveRest` 写进文件的休息（App 被杀后回来、文件夹还没准备好时先放着）
    private var unsavedRests: [FocusSession] = []
    /// 写一段休息记录；返回是否写上了（`PhoneModel.saveRest`）
    private var saveRest: ((FocusSession) -> Bool)?

    init() {
        restore()
        let nc = NotificationCenter.default
        // 锁屏 / 解锁：锁着的时间不算离开（锁屏通知大约晚 10 秒，FocusAway 会往前推）
        nc.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard self.isFocusing else { return }
                FocusLog.add("锁屏")
                self.away.lock(at: Date())
            }
        }
        nc.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard self.isFocusing else { return }
                FocusLog.add("解锁")
                self.away.unlock(at: Date())
            }
        }
    }

    var isFocusing: Bool { if case .focusing = phase { true } else { false } }

    // MARK: - 开始 / 结束

    func start(now: Date = Date()) {
        if case .resting = phase { endRest(now: now) }
        askNext = false
        let end = plannedMinutes > 0 ? now.addingTimeInterval(Double(plannedMinutes) * 60) : nil
        phase = .focusing(start: now, end: end)
        leaves = 0
        leaveSeconds = 0
        away = FocusAway()
        FocusLog.add("开始专注")
        AudioCue.requestNotifications()
        AudioCue.shared.hold("focus")
        if let end {
            // App 一直活着时到点自己说；被系统杀了才靠通知（晚几秒，活着时会先取消掉）
            AudioCue.notify(Self.notificationID, at: end.addingTimeInterval(3), title: "专注结束", body: label.isEmpty ? "休息一下" : "「\(label)」结束了，休息一下")
        }
        save()
    }

    /// 到点或者提前结束：算出这段的记录放进 `pending`，等用户写一句再存
    func finish(now: Date = Date()) {
        guard case .focusing(let start, let end) = phase else { return }
        settleAway(at: now)
        FocusLog.add("结束专注，离开 \(leaves) 次")
        let stop = min(now, end ?? now)
        let minutes = max(stop.timeIntervalSince(start) - leaveSeconds, 0) / 60
        var source = link
        source?.progress = nil
        pending = FocusSession(start: start, end: stop, minutes: minutes, label: label.trimmingCharacters(in: .whitespaces),
                               leaves: leaves, leaveMinutes: leaveSeconds / 60, link: source)
        phase = .idle
        AudioCue.cancel(Self.notificationID)
        AudioCue.shared.release("focus")
        save()
    }

    /// 放弃这段，不记
    func discard() {
        phase = .idle
        pending = nil
        AudioCue.cancel(Self.notificationID)
        AudioCue.shared.release("focus")
        save()
    }

    // MARK: - 休息

    /// 接上写文件的地方；之前结束了还没写的休息这时写进去
    func attach(saveRest: @escaping (FocusSession) -> Bool) {
        self.saveRest = saveRest
        flushRests()
    }

    /// 把还没写的休息写进文件。写上一段就马上从存档里去掉，避免写好后 App 被杀、下次又写一遍；
    /// 写不上（文件夹还没选好等）先留着（只留最近几段），回到前台、下次结束休息或启动时再试
    func flushRests() {
        guard let saveRest, !unsavedRests.isEmpty else { return }
        var i = 0
        while i < unsavedRests.count {
            if saveRest(unsavedRests[i]) {
                unsavedRests.remove(at: i)
                save()
            } else {
                i += 1
            }
        }
        if unsavedRests.count > 5 {
            unsavedRests = Array(unsavedRests.suffix(5))
            save()
        }
    }

    /// 开始休息：专注页的“休息”和专注结束后的“记下，休息”都走这里
    func startRest(now: Date = Date()) {
        guard !isFocusing else { return }
        let end = now.addingTimeInterval(Double(restMinutes) * 60)
        phase = .resting(start: now, end: end)
        askNext = false
        FocusLog.add("开始休息 \(restMinutes) 分钟")
        #if DEBUG
        // 调试截图（`-debugFocus rest`）时不弹通知授权
        if UserDefaults.standard.string(forKey: "debugFocus") == nil { AudioCue.requestNotifications() }
        #else
        AudioCue.requestNotifications()
        #endif
        AudioCue.shared.hold("focus")
        AudioCue.notify(Self.notificationID, at: end.addingTimeInterval(3), title: "休息结束", body: nextPrompt)
        save()
    }

    /// 结束休息（到点或提前）：记下这段（不到 1 分钟不记），然后问接着专注吗
    func endRest(now: Date = Date()) {
        guard case .resting(let start, let end) = phase else { return }
        let stop = min(now, end)
        if stop.timeIntervalSince(start) >= Self.minRestSeconds {
            unsavedRests.append(.rest(start: start, end: stop, label: restLabel.trimmingCharacters(in: .whitespaces)))
        }
        FocusLog.add("结束休息")
        phase = .idle
        mode = .focus
        // App 被杀很久以后才发现到点的，不再问“接着专注吗”
        askNext = now.timeIntervalSince(end) < 30 * 60
        askNextUntil = askNext ? end.addingTimeInterval(30 * 60) : nil
        AudioCue.cancel(Self.notificationID)
        AudioCue.shared.release("focus")
        save()
        flushRests()
    }

    /// 休息结束时问的那句
    var nextPrompt: String {
        let l = label.trimmingCharacters(in: .whitespaces)
        return l.isEmpty ? "接着专注吗？" : "接着专注「\(l)」吗？"
    }

    /// “接着专注”：带上上次的做什么、时长，直接开始
    func startNext() {
        askNext = false
        start()
    }

    /// 每秒看一次：到点就结束、说一句；离开期间顺便看锁没锁屏
    func tick(now: Date = Date()) {
        if isFocusing, away.isAway {
            away.check(at: now, locked: !UIApplication.shared.isProtectedDataAvailable)
        }
        switch phase {
        case .focusing(_, let end?) where now >= end:
            AudioCue.shared.say("专注结束。\(label.isEmpty ? "" : label + "，")一共 \(plannedMinutes) 分钟。休息一下吧。")
            finish(now: end)
        case .resting(_, let end) where now >= end:
            // App 被杀很久后回来才发现到点，就不说了（通知已经提醒过）
            if now.timeIntervalSince(end) < 60 { AudioCue.shared.say("休息结束。\(nextPrompt)") }
            endRest(now: end)
        default:
            break
        }
    }

    // MARK: - 离开（切到别的 App）

    func didLeave(now: Date = Date()) {
        guard isFocusing, !away.isAway else { return }
        FocusLog.add("进后台")
        away.leave(at: now)
    }

    func didReturn(now: Date = Date()) {
        settleAway(at: now)
        tick(now: now)
    }

    private func settleAway(at now: Date) {
        guard away.isAway else { return }
        switch away.back(at: now) {
        case .left(let seconds):
            leaves += 1
            leaveSeconds += seconds
            FocusLog.add("回来，记离开 \(Int(seconds)) 秒")
        case .ignored:
            FocusLog.add("回来，不算离开")
        case .suspended:
            FocusLog.add("回来，中间 App 被挂起过，不算离开")
        }
        save()
    }

    // MARK: - 存取进行中的状态

    private struct Saved: Codable {
        var start: Date?
        var end: Date?
        var restEnd: Date?
        var label: String
        var link: FocusLink?
        var planned: Int
        var leaves: Int
        var leaveSeconds: Double
        // 第二期加的，旧的存档里没有
        var restStart: Date?
        var restPlanned: Int?
        var restLabel: String?
        var askNext: Bool?
        var askNextUntil: Date?
        var unsavedRests: [SavedRest]?
    }

    private struct SavedRest: Codable {
        var start: Date
        var end: Date
        var label: String
    }

    private func save() {
        var s = Saved(label: label, link: link, planned: plannedMinutes, leaves: leaves, leaveSeconds: leaveSeconds,
                      restPlanned: restMinutes, restLabel: restLabel, askNext: askNext, askNextUntil: askNextUntil,
                      unsavedRests: unsavedRests.map { SavedRest(start: $0.start, end: $0.end, label: $0.label) })
        switch phase {
        case .idle: break
        case .focusing(let start, let end): s.start = start; s.end = end
        case .resting(let start, let end): s.restStart = start; s.restEnd = end
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: Self.stateKey)
    }

    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.stateKey),
              let s = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        label = s.label
        link = s.link
        plannedMinutes = s.planned
        leaves = s.leaves
        leaveSeconds = s.leaveSeconds
        if let r = s.restPlanned { restMinutes = min(max(r, Self.restDialRange.lowerBound), Self.restDialRange.upperBound) }
        restLabel = s.restLabel ?? ""
        restOther = !restLabel.isEmpty && !Self.restActivities.contains(restLabel)
        // 旧存档没有截止时间的一律不恢复（12-17：12/15 的“接着专注吗”一直挂着）
        askNextUntil = s.askNextUntil
        askNext = (s.askNext ?? false) && (s.askNextUntil.map { $0 > Date() } ?? false)
        unsavedRests = (s.unsavedRests ?? []).map { .rest(start: $0.start, end: $0.end, label: $0.label) }
        if let start = s.start {
            phase = .focusing(start: start, end: s.end)
            AudioCue.shared.hold("focus")
        } else if let end = s.restEnd {
            // 旧存档没有休息开始时间：按休息时长往前推
            phase = .resting(start: s.restStart ?? end.addingTimeInterval(-Double(restMinutes) * 60), end: end)
            AudioCue.shared.hold("focus")
        }
        tick()
    }
}

/// 离开判定的调试记录：只存在手机的 UserDefaults 里，最近 200 条，专注页最下面能展开看
@MainActor
enum FocusLog {
    static let key = "focusLog"
    static let limit = 200

    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func add(_ text: String, now: Date = Date()) {
        var all = lines
        all.append("\(Fmt.string(now, "M/d HH:mm:ss"))  \(text)")
        UserDefaults.standard.set(Array(all.suffix(limit)), forKey: key)
    }
}
