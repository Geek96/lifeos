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
    /// 听书“意图在放”：有一集加载着、用户没暂停（系统打断、放完停下也算没在放）。
    /// 用意图而不是播放器的实时状态：刚按播放时播放器状态可能还没跟上
    public static func podcastActive(hasEpisode: Bool, wantsPlaying: Bool) -> Bool {
        hasEpisode && wantsPlaying
    }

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
}
