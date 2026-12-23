import Foundation

public struct LastFocusedApp: Equatable {
    public let bundleId: String
    public let appName: String

    public init(bundleId: String, appName: String) {
        self.bundleId = bundleId
        self.appName = appName
    }
}

public final class SupervisionEngine {
    public private(set) var continuousDistractedSeconds: TimeInterval = 0
    public private(set) var lastFocusedApp: LastFocusedApp?
    public private(set) var recentFocusedApps: [LastFocusedApp] = []

    private var lastTickTime: Date?
    private var lastGentleAlertTime: Date?
    private var lastShieldAlertTime: Date?
    private var lastSwitchStormAlertTime: Date?
    private var switchTimestamps: [Date] = []
    private var lastContextTarget: String?
    private var shieldShownForCurrentStreak = false
    private var snoozedUntil: Date?

    public init() {}

    public func snooze(for duration: TimeInterval, now: Date = Date()) {
        snoozedUntil = now.addingTimeInterval(duration)
        continuousDistractedSeconds = 0
        shieldShownForCurrentStreak = false
    }

    public func resetDistractionStreak() {
        continuousDistractedSeconds = 0
        shieldShownForCurrentStreak = false
    }

    public func clearLastFocusedApp() {
        lastFocusedApp = nil
        recentFocusedApps.removeAll()
    }

    public func isSnoozed(now: Date = Date()) -> Bool {
        if let until = snoozedUntil, until > now {
            return true
        }
        return false
    }

    public func remainingSnoozeSeconds(now: Date = Date()) -> TimeInterval {
        guard let until = snoozedUntil else { return 0 }
        return max(0, until.timeIntervalSince(now))
    }

    public func recentSwitchCount(windowSeconds: Int, now: Date = Date()) -> Int {
        let cutoff = now.addingTimeInterval(-TimeInterval(windowSeconds))
        switchTimestamps.removeAll { $0 < cutoff }
        return switchTimestamps.count
    }

    public func processTick(
        snapshot: ActivitySnapshot,
        classification: ClassificationResult,
        activeSession: FocusSession?,
        config: SupervisionConfig,
        now: Date = Date()
    ) -> [SupervisionAlert] {
        var alerts: [SupervisionAlert] = []

        let dt: TimeInterval
        if let prev = lastTickTime {
            // Clamp dt to avoid jumps after sleep/wake
            dt = min(max(0, now.timeIntervalSince(prev)), 10)
        } else {
            dt = 0
        }
        lastTickTime = now

        // Track recent focused apps (excluding FocusGuard itself)
        if classification.category == .focused,
           !snapshot.bundleId.isEmpty,
           snapshot.appName != "FocusGuard" {
            let entry = LastFocusedApp(bundleId: snapshot.bundleId, appName: snapshot.appName)
            lastFocusedApp = entry
            recentFocusedApps.removeAll { $0.bundleId == entry.bundleId }
            recentFocusedApps.insert(entry, at: 0)
            if recentFocusedApps.count > 5 {
                recentFocusedApps = Array(recentFocusedApps.prefix(5))
            }
        }

        // Track context switches (ADHD rapid switching)
        if !snapshot.isIdle && snapshot.appName != "FocusGuard" {
            let target = snapshot.primaryDisplayTarget.lowercased()
            if let prev = lastContextTarget, prev != target {
                switchTimestamps.append(now)
            }
            lastContextTarget = target
        }

        // Check if supervision is active
        if isSnoozed(now: now) {
            continuousDistractedSeconds = 0
            shieldShownForCurrentStreak = false
            return []
        }

        if config.superviseOnlyInFocusSession && activeSession == nil {
            continuousDistractedSeconds = 0
            shieldShownForCurrentStreak = false
            return []
        }

        // Switch storm check
        if config.switchStormEnabled && !snapshot.isIdle {
            let switches = recentSwitchCount(windowSeconds: config.switchStormWindowSeconds, now: now)
            let stormCooldownOk = lastSwitchStormAlertTime.map { now.timeIntervalSince($0) >= TimeInterval(max(120, config.reminderCooldownSeconds)) } ?? true
            if switches >= config.switchStormThreshold && stormCooldownOk {
                lastSwitchStormAlertTime = now
                let mins = max(1, config.switchStormWindowSeconds / 60)
                let goalPart = activeSession.map { "回到当前目标「\($0.goal)」" } ?? "暂停一下，先专注于眼前一件事。"
                alerts.append(SupervisionAlert(
                    timestamp: now,
                    kind: .switchStorm,
                    title: "切换过于频繁（\(switches) 次 / \(mins) 分钟）",
                    message: goalPart,
                    targetApp: snapshot.appName,
                    targetDomain: snapshot.domain,
                    distractedSeconds: continuousDistractedSeconds
                ))
            }
        }

        // Distraction duration tracking
        switch classification.category {
        case .distracted:
            // If user hasn't touched keyboard/mouse for >= 45s on a non-video app/site,
            // they likely stepped away from the desk — don't escalate to a stale shield.
            if snapshot.idleSeconds >= 45 && !Self.isPassiveVideoContext(snapshot) {
                return alerts
            }
            continuousDistractedSeconds += dt
        case .focused, .idle:
            continuousDistractedSeconds = 0
            shieldShownForCurrentStreak = false
        case .neutral:
            // Neutral briefly pauses streak growth without immediately wiping if < 5s,
            // but if user returns to neutral/work apps, gradually decay streak.
            continuousDistractedSeconds = max(0, continuousDistractedSeconds - dt * 0.5)
            if continuousDistractedSeconds == 0 {
                shieldShownForCurrentStreak = false
            }
        }

        guard classification.category == .distracted else {
            return alerts
        }

        let targetLabel = snapshot.primaryDisplayTarget
        let goalHint = activeSession.map { "当前目标：「\($0.goal)」" } ?? "保持专注，别让注意力被吸走"
        let customNudge = classification.nudge

        // Level 2: Strong Shield Overlay
        if config.strongShieldEnabled && continuousDistractedSeconds >= TimeInterval(config.strongShieldSeconds) {
            let shieldCooldownOk = lastShieldAlertTime.map { now.timeIntervalSince($0) >= TimeInterval(config.reminderCooldownSeconds) } ?? true
            if !shieldShownForCurrentStreak || shieldCooldownOk {
                shieldShownForCurrentStreak = true
                lastShieldAlertTime = now
                lastGentleAlertTime = now
                let msg = customNudge ?? "已在 \(targetLabel) 停留 \(DurationFormatter.format(continuousDistractedSeconds)) · \(goalHint)"
                alerts.append(SupervisionAlert(
                    timestamp: now,
                    kind: .strongShield,
                    title: "专注拉回",
                    message: msg,
                    targetApp: snapshot.appName,
                    targetDomain: snapshot.domain,
                    distractedSeconds: continuousDistractedSeconds
                ))
                return alerts
            }
        }

        // Level 1: Gentle Nudge
        if continuousDistractedSeconds >= TimeInterval(config.gentleReminderSeconds) {
            let gentleCooldownOk = lastGentleAlertTime.map { now.timeIntervalSince($0) >= TimeInterval(config.reminderCooldownSeconds) } ?? true
            if gentleCooldownOk {
                lastGentleAlertTime = now
                let msg = customNudge ?? "已在 \(targetLabel) 停留 \(DurationFormatter.format(continuousDistractedSeconds)) · \(goalHint)"
                alerts.append(SupervisionAlert(
                    timestamp: now,
                    kind: .gentleNudge,
                    title: "专注提醒",
                    message: msg,
                    targetApp: snapshot.appName,
                    targetDomain: snapshot.domain,
                    distractedSeconds: continuousDistractedSeconds
                ))
            }
        }

        return alerts
    }

    private static let passiveVideoDomains: [String] = [
        "bilibili.com", "youtube.com", "youtu.be", "douyin.com", "tiktok.com",
        "netflix.com", "twitch.tv", "huya.com", "douyu.com", "iqiyi.com", "youku.com", "v.qq.com"
    ]

    private static let passiveVideoApps: [String] = [
        "bilibili", "tv", "iina", "vlc", "quicktime"
    ]

    public static func isPassiveVideoContext(_ snapshot: ActivitySnapshot) -> Bool {
        if let dom = snapshot.domain?.lowercased(), !dom.isEmpty {
            if passiveVideoDomains.contains(where: { dom == $0 || dom.hasSuffix("." + $0) }) {
                return true
            }
        }
        let appLower = snapshot.appName.lowercased()
        return passiveVideoApps.contains(where: { appLower.contains($0) })
    }
}
