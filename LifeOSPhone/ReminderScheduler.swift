import Foundation
import UserNotifications
import LifeOSCore

/// 事项的定时提醒（v0.4.0）：把 `ReminderPlanner.triggers` 算出来的排成本地通知。
/// App 启动、回到前台、vault 重新读取、改了“默认提前”后都整个重排：先清掉本 App 排的旧提醒（identifier 带 `ReminderPlanner.idPrefix`，
/// 专注 / 休息的后备通知不动），再排最近的 60 个（iOS 最多 64 个待发）。
/// 第一次真有提醒要排时才请求通知权限；用户拒绝了就只清旧的，不再问。
/// **通知中心的 delegate 只由这里设置**（`ReminderPresenter`），别的地方不要再设，否则前台横幅的规则会被换掉。
@MainActor
final class ReminderScheduler {
    /// 排完以后的结果（设置页显示）
    enum Status: Equatable {
        /// 还没排过
        case unknown
        /// 排进去了几个
        case scheduled(Int)
        /// 通知权限被关了
        case denied
    }

    /// UserDefaults：没写 `remind` 的约定默认提前几分钟（0 = 关，默认关）
    static let defaultEventKey = "remindDefaultEventMinutes"

    static var defaultEventMinutes: Int {
        get { UserDefaults.standard.integer(forKey: defaultEventKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultEventKey) }
    }

    /// 前台也弹出横幅（只对提醒；专注的后备通知维持原样，App 活着时不弹）
    private let presenter = ReminderPresenter()
    private var task: Task<Void, Never>?
    /// 每排完一轮回调一次（在主线程）
    var onUpdate: ((Status) -> Void)?

    init() {
        UNUserNotificationCenter.current().delegate = presenter
    }

    /// 重新算、重新排。连着调用时取消上一轮，并等它停下再开始，不会交错。
    func reschedule(items: [LifeItem], calendar: Calendar) {
        let triggers = ReminderPlanner.triggers(items: items, now: Date(), defaultEventMinutes: Self.defaultEventMinutes,
                                                calendar: calendar)
        let previous = task
        previous?.cancel()
        task = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            let status = await Self.apply(triggers)
            guard !Task.isCancelled else { return }
            onUpdate?(status)
        }
    }

    /// 清旧的、排新的；返回实际排进去几个，权限被关了返回 `.denied`
    private static func apply(_ triggers: [ReminderTrigger]) async -> Status {
        let center = UNUserNotificationCenter.current()
        // 先清本 App 排过的提醒
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(ReminderPlanner.idPrefix) }
        if !old.isEmpty { center.removePendingNotificationRequests(withIdentifiers: old) }
        var status = await center.notificationSettings().authorizationStatus
        if status == .denied { return .denied }
        guard !triggers.isEmpty, !Task.isCancelled else { return .scheduled(0) }

        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional || status == .ephemeral else { return .denied }

        var added = 0
        for t in triggers {
            guard !Task.isCancelled else { return .scheduled(added) }
            let interval = t.fireDate.timeIntervalSinceNow
            guard interval > 0 else { continue }
            let c = UNMutableNotificationContent()
            c.title = t.title
            c.body = t.body
            c.sound = .default
            c.threadIdentifier = "lifeos.remind"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(interval, 1), repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: t.id, content: c, trigger: trigger))
                added += 1
            } catch {}
        }
        return .scheduled(added)
    }
}

/// App 在前台时：提醒照样弹横幅、出声；其他通知（专注 / 休息的后备）和以前一样不弹
private final class ReminderPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix(ReminderPlanner.idPrefix) ? [.banner, .list, .sound] : []
    }
}
