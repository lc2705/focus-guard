import Foundation

public enum ActivityCategory: String, Codable, CaseIterable, Identifiable {
    case focused
    case neutral
    case distracted
    case idle

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .focused: return "专注"
        case .neutral: return "中性"
        case .distracted: return "分心"
        case .idle: return "离开"
        }
    }
}

public enum ClassificationSource: String, Codable {
    case profileAllowed
    case profileBlocked
    case customRule
    case defaultRule
    case llmJudge
    case temporaryAllow
    case fallback
    case idle
}

public enum ProfileRulePolicy: String, Codable, CaseIterable, Identifiable {
    case strictAllowlist
    case blocklistOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .strictAllowlist: return "严格白名单"
        case .blocklistOnly: return "黑名单模式"
        }
    }

    public var subtitle: String {
        switch self {
        case .strictAllowlist: return "仅允许列表内的应用和域名，其余一律视为分心"
        case .blocklistOnly: return "屏蔽列表内的应用和域名，其余按全局规则判定"
        }
    }
}

public struct FocusProfile: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var policy: ProfileRulePolicy
    public var allowedApps: [String]
    public var allowedDomains: [String]
    public var blockedApps: [String]
    public var blockedDomains: [String]
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "scope",
        policy: ProfileRulePolicy = .strictAllowlist,
        allowedApps: [String] = [],
        allowedDomains: [String] = [],
        blockedApps: [String] = [],
        blockedDomains: [String] = [],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.policy = policy
        self.allowedApps = allowedApps
        self.allowedDomains = allowedDomains
        self.blockedApps = blockedApps
        self.blockedDomains = blockedDomains
        self.isBuiltIn = isBuiltIn
    }
}

public struct ActivitySnapshot: Equatable, Codable {
    public let timestamp: Date
    public let appName: String
    public let bundleId: String
    public let windowTitle: String
    public let url: String?
    public let domain: String?
    public let isIdle: Bool
    public let idleSeconds: TimeInterval

    public init(
        timestamp: Date = Date(),
        appName: String,
        bundleId: String,
        windowTitle: String,
        url: String? = nil,
        domain: String? = nil,
        isIdle: Bool = false,
        idleSeconds: TimeInterval = 0
    ) {
        self.timestamp = timestamp
        self.appName = appName
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.url = url
        self.domain = domain
        self.isIdle = isIdle
        self.idleSeconds = max(0, idleSeconds)
    }

    public var primaryDisplayTarget: String {
        if isIdle { return "暂时离开电脑" }
        if let domain, !domain.isEmpty {
            return domain
        }
        return appName
    }

    public var contextKey: String {
        let dom = (domain ?? "").lowercased()
        let titlePrefix = String(windowTitle.prefix(80)).lowercased()
        return "\(bundleId.lowercased())|\(dom)|\(titlePrefix)"
    }
}

public struct ActivitySegment: Identifiable, Codable, Equatable {
    public var id: Int64
    public var startTime: Date
    public var endTime: Date
    public var appName: String
    public var bundleId: String
    public var windowTitle: String
    public var url: String?
    public var domain: String?
    public var category: ActivityCategory
    public var source: ClassificationSource
    public var reason: String?
    public var sessionId: Int64?

    public init(
        id: Int64 = 0,
        startTime: Date,
        endTime: Date,
        appName: String,
        bundleId: String,
        windowTitle: String,
        url: String? = nil,
        domain: String? = nil,
        category: ActivityCategory,
        source: ClassificationSource,
        reason: String? = nil,
        sessionId: Int64? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.appName = appName
        self.bundleId = bundleId
        self.windowTitle = windowTitle
        self.url = url
        self.domain = domain
        self.category = category
        self.source = source
        self.reason = reason
        self.sessionId = sessionId
    }

    public var durationSeconds: TimeInterval {
        max(0, endTime.timeIntervalSince(startTime))
    }

    public var targetLabel: String {
        if category == .idle { return "离开电脑" }
        if let domain, !domain.isEmpty {
            return domain
        }
        return appName
    }
}

public enum RuleMatchType: String, Codable, CaseIterable, Identifiable {
    case domain
    case appName
    case bundleId
    case titleKeyword

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .domain: return "网站域名"
        case .appName: return "应用名称"
        case .bundleId: return "Bundle ID"
        case .titleKeyword: return "窗口标题关键词"
        }
    }
}

public struct ClassificationRule: Identifiable, Codable, Equatable {
    public var id: UUID
    public var matchType: RuleMatchType
    public var pattern: String
    public var category: ActivityCategory
    public var note: String
    public var isBuiltIn: Bool
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        matchType: RuleMatchType,
        pattern: String,
        category: ActivityCategory,
        note: String = "",
        isBuiltIn: Bool = false,
        enabled: Bool = true
    ) {
        self.id = id
        self.matchType = matchType
        self.pattern = pattern
        self.category = category
        self.note = note
        self.isBuiltIn = isBuiltIn
        self.enabled = enabled
    }
}

public struct ClassificationResult: Equatable, Codable {
    public let category: ActivityCategory
    public let source: ClassificationSource
    public let reason: String
    public let nudge: String?

    public init(
        category: ActivityCategory,
        source: ClassificationSource,
        reason: String,
        nudge: String? = nil
    ) {
        self.category = category
        self.source = source
        self.reason = reason
        self.nudge = nudge
    }
}

public struct FocusSession: Identifiable, Codable, Equatable {
    public var id: Int64
    public var goal: String
    public var startTime: Date
    public var endTime: Date?
    public var plannedDurationMinutes: Int?
    public var taskId: Int64?
    public var habitId: Int64?

    public init(
        id: Int64 = 0,
        goal: String,
        startTime: Date = Date(),
        endTime: Date? = nil,
        plannedDurationMinutes: Int? = nil,
        taskId: Int64? = nil,
        habitId: Int64? = nil
    ) {
        self.id = id
        self.goal = goal
        self.startTime = startTime
        self.endTime = endTime
        self.plannedDurationMinutes = plannedDurationMinutes
        self.taskId = taskId
        self.habitId = habitId
    }

    public var isActive: Bool { endTime == nil }
}

// MARK: - Task Planning Models

public enum TaskKind: String, Codable, CaseIterable, Identifiable {
    case quick
    case longTerm

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .quick: return "顺手任务"
        case .longTerm: return "长期大任务"
        }
    }
}

public enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    case todo
    case inProgress
    case done

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .todo: return "待办"
        case .inProgress: return "进行中"
        case .done: return "已完成"
        }
    }
}

public enum TaskPriority: Int, Codable, CaseIterable, Identifiable, Comparable {
    case low = 0
    case medium = 1
    case high = 2

    public var id: Int { rawValue }

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var displayName: String {
        switch self {
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }
}

public struct TaskSubtask: Identifiable, Codable, Equatable {
    public var id: Int64
    public var taskId: Int64
    public var title: String
    public var isCompleted: Bool
    public var createdAt: Date
    public var completedAt: Date?
    public var sortOrder: Int
    public var profileId: UUID?

    public init(
        id: Int64 = 0,
        taskId: Int64,
        title: String,
        isCompleted: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        sortOrder: Int = 0,
        profileId: UUID? = nil
    ) {
        self.id = id
        self.taskId = taskId
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.sortOrder = sortOrder
        self.profileId = profileId
    }
}

public struct PlanTask: Identifiable, Codable, Equatable {
    public var id: Int64
    public var title: String
    public var notes: String
    public var kind: TaskKind
    public var status: TaskStatus
    public var priority: TaskPriority
    public var manualProgress: Int
    public var dueDate: Date?
    public var createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?
    public var trackedSeconds: TimeInterval
    public var subtasks: [TaskSubtask]
    public var profileId: UUID?

    public init(
        id: Int64 = 0,
        title: String,
        notes: String = "",
        kind: TaskKind,
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        manualProgress: Int = 0,
        dueDate: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        completedAt: Date? = nil,
        trackedSeconds: TimeInterval = 0,
        subtasks: [TaskSubtask] = [],
        profileId: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.kind = kind
        self.status = status
        self.priority = priority
        self.manualProgress = min(100, max(0, manualProgress))
        self.dueDate = dueDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.completedAt = completedAt
        self.trackedSeconds = trackedSeconds
        self.subtasks = subtasks
        self.profileId = profileId
    }

    public var isCompleted: Bool {
        status == .done
    }

    public var completedSubtaskCount: Int {
        subtasks.filter(\.isCompleted).count
    }

    public var progressPercent: Int {
        if status == .done { return 100 }
        if !subtasks.isEmpty {
            return Int((Double(completedSubtaskCount) / Double(subtasks.count) * 100.0).rounded())
        }
        return min(100, max(0, manualProgress))
    }

    public var isOverdue: Bool {
        guard let dueDate, !isCompleted else { return false }
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return dueDate < startOfToday
    }

    public var nextPendingSubtask: TaskSubtask? {
        subtasks.first(where: { !$0.isCompleted })
    }

    public func effectiveProfileId(for subtask: TaskSubtask? = nil) -> UUID? {
        subtask?.profileId ?? profileId
    }
}

public struct DailyHabitDayStatus: Identifiable, Codable, Equatable {
    public var id: String { dateKey }
    public let dateKey: String
    public let shortLabel: String
    public let trackedSeconds: TimeInterval
    public let isCompleted: Bool

    public init(dateKey: String, shortLabel: String, trackedSeconds: TimeInterval, isCompleted: Bool) {
        self.dateKey = dateKey
        self.shortLabel = shortLabel
        self.trackedSeconds = trackedSeconds
        self.isCompleted = isCompleted
    }
}

public struct DailyHabit: Identifiable, Codable, Equatable {
    public var id: Int64
    public var title: String
    public var notes: String
    public var targetMinutes: Int
    public var createdAt: Date
    public var isArchived: Bool
    public var todayTrackedSeconds: TimeInterval
    public var isCompletedToday: Bool
    public var currentStreak: Int
    public var totalCompletedDays: Int
    public var recentDays: [DailyHabitDayStatus]
    public var profileId: UUID?

    public init(
        id: Int64 = 0,
        title: String,
        notes: String = "",
        targetMinutes: Int = 60,
        createdAt: Date = Date(),
        isArchived: Bool = false,
        todayTrackedSeconds: TimeInterval = 0,
        isCompletedToday: Bool = false,
        currentStreak: Int = 0,
        totalCompletedDays: Int = 0,
        recentDays: [DailyHabitDayStatus] = [],
        profileId: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.targetMinutes = max(0, targetMinutes)
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.todayTrackedSeconds = max(0, todayTrackedSeconds)
        self.isCompletedToday = isCompletedToday
        self.currentStreak = max(0, currentStreak)
        self.totalCompletedDays = max(0, totalCompletedDays)
        self.recentDays = recentDays
        self.profileId = profileId
    }

    public var targetSeconds: TimeInterval {
        TimeInterval(targetMinutes * 60)
    }

    public var todayProgressPercent: Int {
        if isCompletedToday { return 100 }
        guard targetSeconds > 0 else { return 0 }
        return min(100, max(0, Int((todayTrackedSeconds / targetSeconds * 100.0).rounded())))
    }

    public var remainingMinutesToday: Int {
        guard targetMinutes > 0 else { return 0 }
        let remSec = max(0, targetSeconds - todayTrackedSeconds)
        return Int(ceil(remSec / 60.0))
    }
}

public struct TaskStatsSummary: Equatable {
    public let openQuickCount: Int
    public let completedTodayCount: Int
    public let activeLongTermCount: Int
    public let completedThisWeekCount: Int
    public let averageLongTermProgress: Int
    public let dailyHabitTotalCount: Int
    public let dailyHabitCompletedTodayCount: Int

    public init(
        openQuickCount: Int = 0,
        completedTodayCount: Int = 0,
        activeLongTermCount: Int = 0,
        completedThisWeekCount: Int = 0,
        averageLongTermProgress: Int = 0,
        dailyHabitTotalCount: Int = 0,
        dailyHabitCompletedTodayCount: Int = 0
    ) {
        self.openQuickCount = openQuickCount
        self.completedTodayCount = completedTodayCount
        self.activeLongTermCount = activeLongTermCount
        self.completedThisWeekCount = completedThisWeekCount
        self.averageLongTermProgress = averageLongTermProgress
        self.dailyHabitTotalCount = dailyHabitTotalCount
        self.dailyHabitCompletedTodayCount = dailyHabitCompletedTodayCount
    }
}

public enum SupervisionAlertKind: String, Codable {
    case gentleNudge
    case strongShield
    case switchStorm
    case sessionComplete
}

public struct SupervisionAlert: Identifiable, Codable, Equatable {
    public var id: UUID
    public var timestamp: Date
    public var kind: SupervisionAlertKind
    public var title: String
    public var message: String
    public var targetApp: String
    public var targetDomain: String?
    public var distractedSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: SupervisionAlertKind,
        title: String,
        message: String,
        targetApp: String,
        targetDomain: String? = nil,
        distractedSeconds: TimeInterval = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.title = title
        self.message = message
        self.targetApp = targetApp
        self.targetDomain = targetDomain
        self.distractedSeconds = distractedSeconds
    }
}

public enum LLMTriggerMode: String, Codable, CaseIterable, Identifiable {
    case neutralOrUnknownOnly
    case allInFocusSession
    case always

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .neutralOrUnknownOnly:
            return "专注时对未知/模糊内容用 AI 判断（省流推荐）"
        case .allInFocusSession:
            return "专注时结合任务目标对所有网页/窗口用 AI 判断"
        case .always:
            return "全天候对未知内容用 AI 判断"
        }
    }
}

public struct LLMConfig: Codable, Equatable {
    public var enabled: Bool
    public var baseURL: String
    public var apiKey: String
    public var model: String
    public var triggerMode: LLMTriggerMode
    public var cacheTTLSeconds: Int

    public init(
        enabled: Bool = false,
        baseURL: String = "http://localhost:11434/v1",
        apiKey: String = "",
        model: String = "qwen2.5:7b",
        triggerMode: LLMTriggerMode = .allInFocusSession,
        cacheTTLSeconds: Int = 300
    ) {
        self.enabled = enabled
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.triggerMode = triggerMode
        self.cacheTTLSeconds = cacheTTLSeconds
    }
}

public struct SupervisionConfig: Codable, Equatable {
    public var trackingEnabled: Bool
    public var gentleReminderSeconds: Int
    public var strongShieldEnabled: Bool
    public var strongShieldSeconds: Int
    public var reminderCooldownSeconds: Int
    public var switchStormEnabled: Bool
    public var switchStormWindowSeconds: Int
    public var switchStormThreshold: Int
    public var idleThresholdSeconds: Int
    public var floatingGoalHUDEnabled: Bool
    public var sendSystemNotifications: Bool
    public var superviseOnlyInFocusSession: Bool

    public init(
        trackingEnabled: Bool = true,
        gentleReminderSeconds: Int = 25,
        strongShieldEnabled: Bool = true,
        strongShieldSeconds: Int = 75,
        reminderCooldownSeconds: Int = 90,
        switchStormEnabled: Bool = true,
        switchStormWindowSeconds: Int = 120,
        switchStormThreshold: Int = 10,
        idleThresholdSeconds: Int = 180,
        floatingGoalHUDEnabled: Bool = true,
        sendSystemNotifications: Bool = true,
        superviseOnlyInFocusSession: Bool = false
    ) {
        self.trackingEnabled = trackingEnabled
        self.gentleReminderSeconds = gentleReminderSeconds
        self.strongShieldEnabled = strongShieldEnabled
        self.strongShieldSeconds = strongShieldSeconds
        self.reminderCooldownSeconds = reminderCooldownSeconds
        self.switchStormEnabled = switchStormEnabled
        self.switchStormWindowSeconds = switchStormWindowSeconds
        self.switchStormThreshold = switchStormThreshold
        self.idleThresholdSeconds = idleThresholdSeconds
        self.floatingGoalHUDEnabled = floatingGoalHUDEnabled
        self.sendSystemNotifications = sendSystemNotifications
        self.superviseOnlyInFocusSession = superviseOnlyInFocusSession
    }
}

public struct TargetUsageSummary: Identifiable, Equatable {
    public let id: String
    public let label: String
    public let appName: String
    public let domain: String?
    public let category: ActivityCategory
    public let totalSeconds: TimeInterval
    public let visits: Int

    public init(
        id: String,
        label: String,
        appName: String,
        domain: String?,
        category: ActivityCategory,
        totalSeconds: TimeInterval,
        visits: Int
    ) {
        self.id = id
        self.label = label
        self.appName = appName
        self.domain = domain
        self.category = category
        self.totalSeconds = totalSeconds
        self.visits = visits
    }
}

public struct HourlyBreakdown: Identifiable, Equatable {
    public let hour: Int
    public let focusedSeconds: TimeInterval
    public let neutralSeconds: TimeInterval
    public let distractedSeconds: TimeInterval

    public var id: Int { hour }

    public init(hour: Int, focusedSeconds: TimeInterval, neutralSeconds: TimeInterval, distractedSeconds: TimeInterval) {
        self.hour = hour
        self.focusedSeconds = focusedSeconds
        self.neutralSeconds = neutralSeconds
        self.distractedSeconds = distractedSeconds
    }
}

public struct DailySummary: Equatable {
    public let date: Date
    public let focusedSeconds: TimeInterval
    public let neutralSeconds: TimeInterval
    public let distractedSeconds: TimeInterval
    public let idleSeconds: TimeInterval
    public let contextSwitches: Int
    public let longestFocusStreakSeconds: TimeInterval
    public let topTargets: [TargetUsageSummary]
    public let hourly: [HourlyBreakdown]

    public init(
        date: Date,
        focusedSeconds: TimeInterval,
        neutralSeconds: TimeInterval,
        distractedSeconds: TimeInterval,
        idleSeconds: TimeInterval,
        contextSwitches: Int,
        longestFocusStreakSeconds: TimeInterval,
        topTargets: [TargetUsageSummary],
        hourly: [HourlyBreakdown]
    ) {
        self.date = date
        self.focusedSeconds = focusedSeconds
        self.neutralSeconds = neutralSeconds
        self.distractedSeconds = distractedSeconds
        self.idleSeconds = idleSeconds
        self.contextSwitches = contextSwitches
        self.longestFocusStreakSeconds = longestFocusStreakSeconds
        self.topTargets = topTargets
        self.hourly = hourly
    }

    public var activeSeconds: TimeInterval {
        focusedSeconds + neutralSeconds + distractedSeconds
    }

    public var focusScorePercent: Int {
        let denom = focusedSeconds + distractedSeconds + (neutralSeconds * 0.35)
        guard denom > 1 else { return 0 }
        return min(100, max(0, Int((focusedSeconds / denom * 100.0).rounded())))
    }

    public var switchesPerHour: Double {
        let hours = activeSeconds / 3600.0
        guard hours >= 0.05 else { return Double(contextSwitches) }
        return Double(contextSwitches) / hours
    }
}

public enum DurationFormatter {
    public static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return "\(h)h \(m)m"
        } else if m > 0 {
            return "\(m)m \(s)s"
        } else {
            return "\(s)s"
        }
    }

    public static func formatCompact(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
