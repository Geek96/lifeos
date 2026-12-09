import Foundation

/// 手机上 App 共用一个 AVAudioSession：听书要独占（锁屏 / 控制中心能控制、会打断别的 App），
/// 专注 / 训练计时的静音保活要和别的 App 混着放，语音提醒时还要压低别的 App。
/// 这里只放“现在该用哪种设置”的判断（纯逻辑、可测试）；真正改会话在 App 的 `AudioCue`。
public enum AudioSessionPlan: Equatable, Sendable {
    /// 听书：`.playback` + `.longFormAudio`，不混音
    case longForm
    /// 计时静音保活：`.mixWithOthers`
    case mix
    /// 语音提醒：`.mixWithOthers` + `.duckOthers`
    case mixDuck
}

/// 会话现在的样子（从 AVAudioSession 读出来的三项）
public struct AudioSessionState: Equatable, Sendable {
    public var isPlayback: Bool
    public var mixesWithOthers: Bool
    public var longFormPolicy: Bool

    public init(isPlayback: Bool, mixesWithOthers: Bool, longFormPolicy: Bool) {
        self.isPlayback = isPlayback
        self.mixesWithOthers = mixesWithOthers
        self.longFormPolicy = longFormPolicy
    }
}

public enum AudioSessionRules {
    /// 计时那边想改会话（保活 `duck == false` / 说话 `duck == true`）时实际该用哪种；
    /// 听书意图在放时返回 nil：绝不能改成混音，否则锁屏控制消失、也不再打断别的 App
    public static func cuePlan(duck: Bool, podcastActive: Bool) -> AudioSessionPlan? {
        if podcastActive { return nil }
        return duck ? .mixDuck : .mix
    }

    /// 会话已经是听书要的样子（独占的长音频）
    public static func isLongForm(_ s: AudioSessionState) -> Bool {
        s.isPlayback && !s.mixesWithOthers && s.longFormPolicy
    }

    /// 听书意图在放、会话却被改成了别的（比如混音）：要改回 longForm 并刷新“正在播放”
    public static func needsRepair(podcastActive: Bool, state: AudioSessionState) -> Bool {
        podcastActive && !isLongForm(state)
    }

    /// 播放中自愈连续失败时，下次再试要等多久：5 秒 → 30 秒 → 2 分钟（之后一直 2 分钟）
    public static func repairBackoff(failures: Int) -> TimeInterval {
        switch failures {
        case ..<1: 5
        case 1: 30
        default: 120
        }
    }
}

/// 听书的“意图”状态机：用户想不想让它放着。和播放器的实时状态分开——
/// 计时那边（`AudioCue`）改音频会话前看 `isActive`，按播放的一刻就算在放，不等播放器状态跟上；
/// 被系统停掉的（耳机断开、文件加载失败、打断）不能一直算在放，否则计时的静音会在独占会话里启动、打断别的 App 的音乐。
public struct PodcastIntent: Equatable, Sendable {
    /// 刚按播放后多久内，播放器还是暂停状态也算在放（播放器状态还没跟上）
    public static let grace: TimeInterval = 2

    public private(set) var wantsPlaying = false
    /// 被打断时是不是正在放：打断结束只在这时才自动接着放（用户自己暂停的不会被放起来）
    public private(set) var resumeAfterInterruption = false
    public private(set) var lastStart: Date?
    /// 播放器被动停下（意图还在、`isActive` 已经是 false）这件事已经报过一次“刚停”了
    public private(set) var passiveStopReported = false

    public init() {}

    public enum Event: Equatable, Sendable {
        /// 播放 / 继续（换集也是）
        case play(now: Date)
        /// 用户暂停
        case pause
        /// 停止、换文件夹、标成听完
        case stop
        /// 来电、别的 App 的独占声音打断
        case interruptionBegan
        /// 耳机 / 蓝牙断开（`routeChange .oldDeviceUnavailable`），播放器会自己停
        case routeLost
        /// 其他被动停止（比如文件加载失败）
        case passiveStop
        /// 一集放完；`hasNext` 时会接着放下一集
        case finished(hasNext: Bool)
        /// 定时关闭到点
        case sleepFired
        /// 周期回调 / 按播放后补查：不改意图（打断通知可能晚到，`.began` 还要靠意图记下“打断前在放”），
        /// 只在播放器停着、过了宽限期、`isActive` 刚变成 false 的那一刻报一次“刚停”
        case tick(playerPaused: Bool, now: Date)
    }

    /// 处理一个事件；返回 true 表示听书刚从“在放”变成“没在放”（计时那边可以回到混音）。
    /// 被动停止已经由 `.tick` 报过的，后面的暂停 / 打断等不再重复报
    @discardableResult
    public mutating func handle(_ e: Event) -> Bool {
        let was = wantsPlaying
        let alreadyReported = passiveStopReported
        switch e {
        case .play(let now):
            wantsPlaying = true
            resumeAfterInterruption = false
            lastStart = now
            passiveStopReported = false
        case .pause, .stop, .routeLost, .passiveStop, .sleepFired:
            wantsPlaying = false
            resumeAfterInterruption = false
        case .interruptionBegan:
            // 连续两次 began 时别把第一次记下的“在放”冲掉
            resumeAfterInterruption = resumeAfterInterruption || wantsPlaying
            wantsPlaying = false
        case .finished(let hasNext):
            if !hasNext { wantsPlaying = false }
        case .tick(let paused, let now):
            guard wantsPlaying else { return false }
            if !paused {
                passiveStopReported = false  // 又放起来了：以后再被动停下还要报
                return false
            }
            guard !inGrace(now), !passiveStopReported else { return false }
            passiveStopReported = true
            return true
        }
        if !wantsPlaying { passiveStopReported = false }
        return was && !wantsPlaying && !alreadyReported
    }

    /// 打断结束：返回要不要自动接着放（打断前在放、系统也说可以接着放）
    public mutating func interruptionEnded(shouldResume: Bool) -> Bool {
        let resume = resumeAfterInterruption && shouldResume
        resumeAfterInterruption = false
        return resume
    }

    func inGrace(_ now: Date) -> Bool {
        guard let lastStart else { return false }
        return now.timeIntervalSince(lastStart) < Self.grace
    }

    /// 听书“意图在放”：有一集加载着、用户想让它放，而且播放器真在放（或刚按播放、还在宽限期里）
    public func isActive(hasEpisode: Bool, playerPaused: Bool, now: Date) -> Bool {
        hasEpisode && wantsPlaying && (!playerPaused || inGrace(now))
    }
}
