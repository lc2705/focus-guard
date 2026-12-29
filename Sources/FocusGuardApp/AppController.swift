import AppKit
import FocusGuardCore
import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class AppController: ObservableObject {
    @Published var currentSnapshot: ActivitySnapshot = ActivitySnapshot(appName: "FocusGuard", bundleId: "", windowTitle: "正在启动...")
    @Published var currentClassification: ClassificationResult = ClassificationResult(category: .neutral, source: .fallback, reason: "初始化中")
    @Published var activeSession: FocusSession?
    @Published var sessionElapsedSeconds: TimeInterval = 0
    @Published var continuousDistractedSeconds: TimeInterval = 0
    @Published var recentSwitchCount: Int = 0
    @Published var isSnoozed: Bool = false
    @Published var snoozeRemainingSeconds: TimeInterval = 0
    @Published var isFloatingHUDVisible: Bool = false

    @Published var selectedDate: Date = Date()
    @Published var dailySummary: DailySummary = DailySummary(
        date: Date(),
        focusedSeconds: 0,
        neutralSeconds: 0,
        distractedSeconds: 0,
        idleSeconds: 0,
        contextSwitches: 0,
        longestFocusStreakSeconds: 0,
        topTargets: [],
        hourly: (0..<24).map { HourlyBreakdown(hour: $0, focusedSeconds: 0, neutralSeconds: 0, distractedSeconds: 0) }
    )
    @Published var todaySegments: [ActivitySegment] = []
    @Published var recentAlerts: [SupervisionAlert] = []
    @Published var recentSessions: [FocusSession] = []
    @Published var tasks: [PlanTask] = []
    @Published var dailyHabits: [DailyHabit] = []
    @Published var taskStats: TaskStatsSummary = TaskStatsSummary()

    @Published var rules: [ClassificationRule] = []
    @Published var focusProfiles: [FocusProfile] = []
    @Published var activeProfileId: UUID? = nil
    @Published var supervisionConfig: SupervisionConfig = SupervisionConfig()
    @Published var llmConfig: LLMConfig = LLMConfig()

    @Published var isAccessibilityGranted: Bool = false
    @Published var automationDeniedBundles: [String] = []
    @Published var llmStatusMessage: String = ""
    @Published var isLLMChecking: Bool = false
    @Published var lastLLMError: String?

    let db: DatabaseManager
    let ruleEngine: RuleEngine
    let llmJudge: LLMJudgeService
    let supervisionEngine: SupervisionEngine
    let monitor: SystemMonitor

    private let hudController = FloatingGoalHUDController()
    private let toastController = NudgeToastController()
    private let shieldController = FocusShieldWindowController()

    private let segmentTracker = ActivitySegmentTracker()
    private var samplingTask: Task<Void, Never>?
    private var lastLLMContextKey: String?
    private var pendingLLMTask: Task<Void, Never>?
    private var sessionCompletedAlerted = false
    private var lastTaskTickTime: Date?
    private var pendingTaskTrackedSeconds: TimeInterval = 0
    private var pendingHabitTrackedSeconds: TimeInterval = 0

    var onOpenDashboard: (() -> Void)?
    var onStatusBarNeedsRefresh: (() -> Void)?

    private let configDir: URL

    var activeProfile: FocusProfile? {
        guard let id = activeProfileId else { return nil }
        return focusProfiles.first(where: { $0.id == id })
    }

    func profile(for id: UUID?) -> FocusProfile? {
        guard let id else { return nil }
        return focusProfiles.first(where: { $0.id == id })
    }

    var runningUserAppNames: [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.localizedName }
            .filter { !$0.isEmpty && $0 != "FocusGuard" }
        return Array(Set(names)).sorted()
    }

    var lastFocusedAppName: String? {
        resolveReturnWorkApp()?.appName
    }

    private func resolveReturnWorkApp() -> (appName: String, runningApp: NSRunningApplication)? {
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
        }
        let distractingBundleId = currentSnapshot.bundleId

        func isAllowedByActiveProfile(appName: String, bundleId: String) -> Bool {
            guard let profile = activeProfile else { return true }
            let appLower = appName.lowercased()
            let bundleLower = bundleId.lowercased()

            let isBlocked = profile.blockedApps.contains { raw in
                let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !p.isEmpty && (appLower.contains(p) || bundleLower.contains(p))
            }
            if isBlocked { return false }

            if profile.policy == .strictAllowlist {
                return profile.allowedApps.contains { raw in
                    let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    return !p.isEmpty && (appLower.contains(p) || bundleLower.contains(p))
                }
            }
            return true
        }

        // 1. Prefer the most recent focused app that is running, NOT the current distracting app, and allowed by active profile
        for candidate in supervisionEngine.recentFocusedApps {
            if !distractingBundleId.isEmpty && candidate.bundleId == distractingBundleId {
                continue
            }
            if candidate.appName == "FocusGuard" { continue }
            guard isAllowedByActiveProfile(appName: candidate.appName, bundleId: candidate.bundleId) else {
                continue
            }
            if let running = runningApps.first(where: { $0.bundleIdentifier == candidate.bundleId }) {
                return (running.localizedName ?? candidate.appName, running)
            }
        }

        // 2. Fallback: pick any running app explicitly allowed by the active profile (excluding current distracting app)
        if let profile = activeProfile {
            for pattern in profile.allowedApps {
                let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !p.isEmpty else { continue }
                if let match = runningApps.first(where: { app in
                    let name = app.localizedName ?? ""
                    let bid = app.bundleIdentifier ?? ""
                    guard name != "FocusGuard", !name.isEmpty else { return false }
                    if !distractingBundleId.isEmpty && bid == distractingBundleId { return false }
                    let matchesPattern = name.lowercased().contains(p) || bid.lowercased().contains(p)
                    return matchesPattern && isAllowedByActiveProfile(appName: name, bundleId: bid)
                }) {
                    return (match.localizedName ?? pattern, match)
                }
            }
        }

        return nil
    }

    var sessionTimerDisplay: String {
        guard let session = activeSession else { return "" }
        if let planned = session.plannedDurationMinutes {
            let remaining = TimeInterval(planned * 60) - sessionElapsedSeconds
            if remaining >= 0 {
                return DurationFormatter.formatCompact(remaining)
            } else {
                return "+\(DurationFormatter.formatCompact(-remaining))"
            }
        }
        return DurationFormatter.formatCompact(sessionElapsedSeconds)
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.configDir = appSupport.appendingPathComponent("FocusGuard", isDirectory: true)
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        do {
            self.db = try DatabaseManager()
        } catch {
            let fallbackPath = NSTemporaryDirectory() + "focusguard_fallback.sqlite"
            self.db = try! DatabaseManager(dbPath: fallbackPath)
        }

        self.monitor = SystemMonitor()
        self.llmJudge = LLMJudgeService()
        self.supervisionEngine = SupervisionEngine()

        let loadedRules = Self.loadJSON([ClassificationRule].self, from: configDir.appendingPathComponent("rules.json")) ?? RuleEngine.builtInRules()
        self.ruleEngine = RuleEngine(rules: loadedRules)
        self.rules = loadedRules

        let loadedProfiles = Self.loadJSON([FocusProfile].self, from: configDir.appendingPathComponent("profiles.json")) ?? RuleEngine.builtInProfiles()
        self.focusProfiles = loadedProfiles
        if let savedActiveIdStr = Self.loadJSON(String.self, from: configDir.appendingPathComponent("active_profile.json")),
           let savedUUID = UUID(uuidString: savedActiveIdStr),
           loadedProfiles.contains(where: { $0.id == savedUUID }) {
            self.activeProfileId = savedUUID
        }

        if let loadedSup = Self.loadJSON(SupervisionConfig.self, from: configDir.appendingPathComponent("supervision.json")) {
            self.supervisionConfig = loadedSup
        }
        if let loadedLLM = Self.loadJSON(LLMConfig.self, from: configDir.appendingPathComponent("llm.json")) {
            self.llmConfig = loadedLLM
        }

        self.isAccessibilityGranted = PermissionHelper.isAccessibilityTrusted
        requestNotificationPermissionIfBundled()
        setupSystemLifecycleObservers()
        refreshDashboardData()
        startMonitoringLoop()
    }

    private func setupSystemLifecycleObservers() {
        let sleepOrLockAction: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.shieldController.dismiss()
                self.toastController.dismiss()
                self.supervisionEngine.resetDistractionStreak()
                self.continuousDistractedSeconds = 0
                self.segmentTracker.closeActiveSegment(at: Date(), db: self.db)
                self.lastTaskTickTime = nil
                self.flushPendingTaskTime()
            }
        }

        let wakeOrUnlockAction: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.shieldController.dismiss()
                self.toastController.dismiss()
                self.supervisionEngine.resetDistractionStreak()
                self.continuousDistractedSeconds = 0
                // Detach without extending endTime so sleep/lock duration is never attributed to a segment
                self.segmentTracker.closeActiveSegment(at: nil, db: self.db)
                self.lastTaskTickTime = nil
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: sleepOrLockAction)
        wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: wakeOrUnlockAction)
        wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: sleepOrLockAction)
        wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: wakeOrUnlockAction)

        let distCenter = DistributedNotificationCenter.default()
        distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main, using: sleepOrLockAction)
        distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: wakeOrUnlockAction)
    }

    func handleAppWillTerminate() {
        flushPendingTaskTime()
        segmentTracker.closeActiveSegment(at: Date(), db: db)
    }

    func openDashboard() {
        onOpenDashboard?()
    }

    // MARK: - Monitoring Loop

    private func startMonitoringLoop() {
        samplingTask?.cancel()
        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.performSampleTick()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func performSampleTick() async {
        isAccessibilityGranted = PermissionHelper.isAccessibilityTrusted
        automationDeniedBundles = Array(monitor.automationDeniedBundles).sorted()

        let now = Date()
        if let session = activeSession {
            sessionElapsedSeconds = now.timeIntervalSince(session.startTime)
            if let planned = session.plannedDurationMinutes,
               !sessionCompletedAlerted,
               sessionElapsedSeconds >= TimeInterval(planned * 60) {
                sessionCompletedAlerted = true
                let doneAlert = SupervisionAlert(
                    timestamp: now,
                    kind: .sessionComplete,
                    title: "专注目标已完成",
                    message: "已完成 \(planned) 分钟的「\(session.goal)」，稍作休息。",
                    targetApp: "FocusGuard"
                )
                handleAlert(doneAlert)
            }
        } else {
            sessionElapsedSeconds = 0
        }

        isSnoozed = supervisionEngine.isSnoozed(now: now)
        snoozeRemainingSeconds = supervisionEngine.remainingSnoozeSeconds(now: now)

        guard supervisionConfig.trackingEnabled else {
            segmentTracker.closeActiveSegment(at: now, db: db)
            lastTaskTickTime = nil
            hudController.update(controller: self)
            onStatusBarNeedsRefresh?()
            return
        }

        let snapshot = await monitor.captureSnapshot(idleThresholdSeconds: supervisionConfig.idleThresholdSeconds)
        currentSnapshot = snapshot

        // Auto-dismiss any open shield/toast when the user goes idle (away from computer)
        if snapshot.isIdle {
            shieldController.dismiss()
            toastController.dismiss()
        }

        // Classify via active FocusProfile + local rules first (instant)
        let ruleResult = ruleEngine.classify(snapshot, activeProfile: activeProfile, now: now)

        // If same context was already judged by LLM recently, preserve LLM verdict while staying on same context
        let effectiveResult: ClassificationResult
        if snapshot.contextKey == lastLLMContextKey,
           currentClassification.source == .llmJudge,
           ruleResult.source != .temporaryAllow && ruleResult.source != .customRule && ruleResult.source != .profileBlocked && !snapshot.isIdle {
            effectiveResult = currentClassification
        } else {
            effectiveResult = ruleResult
        }

        currentClassification = effectiveResult

        // Record or extend segment in SQLite
        recordSegment(snapshot: snapshot, classification: effectiveResult, now: now)

        // Accumulate active focus time for linked task or daily habit
        if activeSession?.taskId != nil || activeSession?.habitId != nil {
            let dt: TimeInterval
            if let prev = lastTaskTickTime {
                dt = min(max(0, now.timeIntervalSince(prev)), 10)
            } else {
                dt = 0
            }
            lastTaskTickTime = now
            if !snapshot.isIdle && currentClassification.category != .distracted {
                if let taskId = activeSession?.taskId {
                    pendingTaskTrackedSeconds += dt
                    if pendingTaskTrackedSeconds >= 10 {
                        db.addTrackedTime(taskId: taskId, seconds: pendingTaskTrackedSeconds, now: now)
                        pendingTaskTrackedSeconds = 0
                        refreshTasks()
                    }
                }
                if let habitId = activeSession?.habitId {
                    pendingHabitTrackedSeconds += dt
                    if pendingHabitTrackedSeconds >= 10 {
                        let outcome = db.addDailyHabitTrackedTime(habitId: habitId, seconds: pendingHabitTrackedSeconds, date: now)
                        pendingHabitTrackedSeconds = 0
                        refreshTasks()
                        if outcome.newlyCompleted, let habit = outcome.habit {
                    let celebrate = SupervisionAlert(
                        timestamp: now,
                        kind: .sessionComplete,
                        title: "每日打卡已完成",
                        message: "「\(habit.title)」已达今日目标 \(habit.targetMinutes) 分钟，连续第 \(habit.currentStreak) 天。",
                        targetApp: "FocusGuard"
                    )
                            handleAlert(celebrate)
                        }
                    }
                }
            }
        } else {
            lastTaskTickTime = nil
            pendingTaskTrackedSeconds = 0
            pendingHabitTrackedSeconds = 0
        }

        // Trigger async LLM judge on new context if enabled
        if snapshot.contextKey != lastLLMContextKey {
            pendingLLMTask?.cancel()
            let shouldInvoke = await llmJudge.shouldInvoke(
                config: llmConfig,
                ruleResult: ruleResult,
                activeGoal: activeSession?.goal,
                snapshot: snapshot
            )
            if shouldInvoke {
                let targetKey = snapshot.contextKey
                let segmentIdForUpdate = segmentTracker.activeSegmentId
                let goal = activeSession?.goal
                let cfg = llmConfig
                pendingLLMTask = Task { [weak self] in
                    // Small debounce (1.5s) so fast Alt-Tabbing doesn't waste LLM calls
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled, let self else { return }
                    await self.runLLMJudge(snapshot: snapshot, targetKey: targetKey, segmentId: segmentIdForUpdate, goal: goal, config: cfg)
                }
            }
        }

        // Run supervision engine
        let alerts = supervisionEngine.processTick(
            snapshot: snapshot,
            classification: currentClassification,
            activeSession: activeSession,
            config: supervisionConfig,
            now: now
        )
        continuousDistractedSeconds = supervisionEngine.continuousDistractedSeconds
        recentSwitchCount = supervisionEngine.recentSwitchCount(windowSeconds: supervisionConfig.switchStormWindowSeconds, now: now)

        for alert in alerts {
            handleAlert(alert)
        }

        hudController.update(controller: self)
        onStatusBarNeedsRefresh?()

        // Refresh dashboard periodically (every ~6 seconds or when today is selected)
        if Calendar.current.isDateInToday(selectedDate), Int(now.timeIntervalSince1970) % 6 < 2 {
            refreshDashboardData()
        }
    }

    private func runLLMJudge(
        snapshot: ActivitySnapshot,
        targetKey: String,
        segmentId: Int64?,
        goal: String?,
        config: LLMConfig
    ) async {
        isLLMChecking = true
        defer { isLLMChecking = false }

        do {
            let verdict = try await llmJudge.judge(snapshot: snapshot, currentGoal: goal, config: config)
            lastLLMError = nil
            // Only apply if user is still on the same context
            guard currentSnapshot.contextKey == targetKey else { return }
            lastLLMContextKey = targetKey
            let result = ClassificationResult(
                category: verdict.category,
                source: .llmJudge,
                reason: "AI 判断：\(verdict.reason)",
                nudge: verdict.nudge
            )
            currentClassification = result
            if let segId = segmentId {
                db.updateSegmentClassification(id: segId, category: result.category, source: .llmJudge, reason: result.reason)
                segmentTracker.updateActiveClassification(segmentId: segId, category: result.category)
            }
            onStatusBarNeedsRefresh?()
        } catch {
            lastLLMError = error.localizedDescription
        }
    }

    private func recordSegment(snapshot: ActivitySnapshot, classification: ClassificationResult, now: Date) {
        segmentTracker.recordSample(
            snapshot: snapshot,
            classification: classification,
            sessionId: activeSession?.id,
            now: now,
            db: db
        )
    }

    private func handleAlert(_ alert: SupervisionAlert) {
        db.insertAlert(alert)
        recentAlerts = db.fetchRecentAlerts(limit: 50)

        switch alert.kind {
        case .strongShield:
            toastController.dismiss()
            shieldController.show(alert: alert, controller: self)
        case .gentleNudge, .switchStorm, .sessionComplete:
            toastController.show(alert: alert, controller: self)
            if supervisionConfig.sendSystemNotifications {
                postSystemNotification(title: alert.title, body: alert.message)
            }
        }
    }

    // MARK: - User Actions

    func startFocusSession(goal: String, plannedMinutes: Int?, taskId: Int64? = nil, habitId: Int64? = nil) {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Auto-resume tracking if paused so focus sessions always collect stats and supervise
        if !supervisionConfig.trackingEnabled {
            supervisionConfig.trackingEnabled = true
            Self.saveJSON(supervisionConfig, to: configDir.appendingPathComponent("supervision.json"))
        }

        flushPendingTaskTime()
        if let existing = activeSession {
            db.endSession(id: existing.id)
        }
        let session = db.startSession(goal: trimmed, plannedMinutes: plannedMinutes, taskId: taskId, habitId: habitId)
        activeSession = session
        sessionElapsedSeconds = 0
        sessionCompletedAlerted = false
        lastTaskTickTime = Date()
        pendingTaskTrackedSeconds = 0
        pendingHabitTrackedSeconds = 0
        supervisionEngine.resetDistractionStreak()
        lastLLMContextKey = nil
        hudController.update(controller: self)
        refreshDashboardData()
        onStatusBarNeedsRefresh?()
    }

    func endFocusSession() {
        guard let existing = activeSession else { return }
        flushPendingTaskTime()
        db.endSession(id: existing.id)
        activeSession = nil
        sessionElapsedSeconds = 0
        sessionCompletedAlerted = false
        lastTaskTickTime = nil
        hudController.update(controller: self)
        refreshDashboardData()
        onStatusBarNeedsRefresh?()
    }

    func adjustActiveSessionDuration(deltaMinutes: Int) {
        guard var session = activeSession else { return }
        let elapsedMins = Int(ceil(sessionElapsedSeconds / 60.0))
        let baseMinutes = session.plannedDurationMinutes ?? max(elapsedMins, 0)
        let nextMinutes = max(max(1, elapsedMins + 1), baseMinutes + deltaMinutes)
        session.plannedDurationMinutes = nextMinutes
        activeSession = session
        if TimeInterval(nextMinutes * 60) > sessionElapsedSeconds {
            sessionCompletedAlerted = false
        }
        db.updateSessionPlannedMinutes(id: session.id, plannedMinutes: nextMinutes)
        hudController.update(controller: self)
        onStatusBarNeedsRefresh?()
    }

    func setActiveSessionPlannedMinutes(_ minutes: Int?) {
        guard var session = activeSession else { return }
        let normalized = minutes.map { max(1, $0) }
        session.plannedDurationMinutes = normalized
        activeSession = session
        if let m = normalized, TimeInterval(m * 60) > sessionElapsedSeconds {
            sessionCompletedAlerted = false
        } else if normalized == nil {
            sessionCompletedAlerted = false
        }
        db.updateSessionPlannedMinutes(id: session.id, plannedMinutes: normalized)
        hudController.update(controller: self)
        onStatusBarNeedsRefresh?()
    }

    private func flushPendingTaskTime() {
        var didUpdate = false
        if let taskId = activeSession?.taskId, pendingTaskTrackedSeconds > 0 {
            db.addTrackedTime(taskId: taskId, seconds: pendingTaskTrackedSeconds)
            pendingTaskTrackedSeconds = 0
            didUpdate = true
        }
        if let habitId = activeSession?.habitId, pendingHabitTrackedSeconds > 0 {
            let outcome = db.addDailyHabitTrackedTime(habitId: habitId, seconds: pendingHabitTrackedSeconds)
            pendingHabitTrackedSeconds = 0
            didUpdate = true
            if outcome.newlyCompleted, let habit = outcome.habit {
                let celebrate = SupervisionAlert(
                    kind: .sessionComplete,
                    title: "每日打卡已完成",
                    message: "「\(habit.title)」已达今日目标 \(habit.targetMinutes) 分钟，连续第 \(habit.currentStreak) 天。",
                    targetApp: "FocusGuard"
                )
                handleAlert(celebrate)
            }
        }
        if didUpdate {
            refreshTasks()
        }
    }

    // MARK: - Task Planning Actions

    var quickTasks: [PlanTask] {
        tasks.filter { $0.kind == .quick }
    }

    var longTermTasks: [PlanTask] {
        tasks.filter { $0.kind == .longTerm }
    }

    func refreshTasks() {
        let fetchedTasks = db.fetchTasks()
        let fetchedHabits = db.fetchDailyHabits()
        tasks = fetchedTasks
        dailyHabits = fetchedHabits
        taskStats = DatabaseManager.computeTaskStats(from: fetchedTasks, habits: fetchedHabits)
    }

    // MARK: - Daily Habit Actions (每日打卡任务)

    @discardableResult
    func addDailyHabit(title: String, notes: String = "", targetMinutes: Int = 60, profileId: UUID? = nil) -> DailyHabit? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let habit = db.createDailyHabit(
            title: trimmed,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            targetMinutes: targetMinutes,
            profileId: profileId
        )
        refreshTasks()
        return habit
    }

    func updateDailyHabit(id: Int64, title: String, notes: String, targetMinutes: Int, profileId: UUID? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        db.updateDailyHabit(
            id: id,
            title: trimmed,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            targetMinutes: targetMinutes,
            profileId: profileId
        )
        refreshTasks()
    }

    func setDailyHabitProfile(id: Int64, profileId: UUID?) {
        db.setDailyHabitProfile(id: id, profileId: profileId)
        refreshTasks()
    }

    func deleteDailyHabit(id: Int64) {
        db.deleteDailyHabit(id: id)
        refreshTasks()
    }

    func toggleDailyHabitCheckIn(id: Int64) {
        db.toggleDailyHabitCheckIn(habitId: id)
        refreshTasks()
    }

    func addManualHabitMinutes(id: Int64, minutes: Int) {
        guard minutes > 0 else { return }
        let outcome = db.addDailyHabitTrackedTime(habitId: id, seconds: TimeInterval(minutes * 60))
        refreshTasks()
        if outcome.newlyCompleted, let habit = outcome.habit {
            let celebrate = SupervisionAlert(
                kind: .sessionComplete,
                title: "每日打卡已完成",
                message: "今日已完成「\(habit.title)」，连续第 \(habit.currentStreak) 天。",
                targetApp: "FocusGuard"
            )
            handleAlert(celebrate)
        }
    }

    func startFocusForDailyHabit(_ habit: DailyHabit, plannedMinutes: Int? = nil) {
        if let pid = habit.profileId, focusProfiles.contains(where: { $0.id == pid }) {
            selectActiveProfile(id: pid)
        }
        let duration: Int?
        if let plannedMinutes {
            duration = plannedMinutes
        } else if habit.targetMinutes > 0 {
            let rem = habit.remainingMinutesToday
            duration = rem > 0 ? rem : habit.targetMinutes
        } else {
            duration = 25
        }
        startFocusSession(goal: "每日打卡 · \(habit.title)", plannedMinutes: duration, habitId: habit.id)
    }

    @discardableResult
    func addQuickTask(title: String, priority: TaskPriority = .medium, profileId: UUID? = nil) -> PlanTask? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let task = db.createTask(title: trimmed, kind: .quick, priority: priority, profileId: profileId)
        refreshTasks()
        return task
    }

    @discardableResult
    func addLongTermTask(
        title: String,
        notes: String = "",
        priority: TaskPriority = .medium,
        dueDate: Date? = nil,
        initialSubtasks: [String] = [],
        profileId: UUID? = nil
    ) -> PlanTask? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let task = db.createTask(
            title: trimmed,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: .longTerm,
            priority: priority,
            dueDate: dueDate,
            initialSubtasks: initialSubtasks,
            profileId: profileId
        )
        refreshTasks()
        return task
    }

    func updateTask(
        id: Int64,
        title: String,
        notes: String,
        kind: TaskKind,
        status: TaskStatus,
        priority: TaskPriority,
        manualProgress: Int,
        dueDate: Date?,
        profileId: UUID? = nil
    ) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        db.updateTask(
            id: id,
            title: trimmed,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            status: status,
            priority: priority,
            manualProgress: manualProgress,
            dueDate: dueDate,
            profileId: profileId
        )
        refreshTasks()
    }

    func setTaskProfile(id: Int64, profileId: UUID?) {
        db.setTaskProfile(id: id, profileId: profileId)
        refreshTasks()
    }

    func toggleTaskCompleted(_ task: PlanTask) {
        let nextStatus: TaskStatus = task.isCompleted ? .todo : .done
        db.setTaskStatus(id: task.id, status: nextStatus)
        refreshTasks()
    }

    func setTaskStatus(id: Int64, status: TaskStatus) {
        db.setTaskStatus(id: id, status: status)
        refreshTasks()
    }

    func updateTaskProgress(id: Int64, progress: Int) {
        db.updateTaskProgress(id: id, progress: progress)
        refreshTasks()
    }

    func promoteQuickTaskToLongTerm(_ task: PlanTask) {
        db.updateTask(
            id: task.id,
            title: task.title,
            notes: task.notes,
            kind: .longTerm,
            status: task.status,
            priority: task.priority,
            manualProgress: task.manualProgress,
            dueDate: task.dueDate,
            profileId: task.profileId
        )
        refreshTasks()
    }

    func deleteTask(id: Int64) {
        db.deleteTask(id: id)
        refreshTasks()
    }

    func addSubtask(taskId: Int64, title: String, profileId: UUID? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        db.addSubtask(taskId: taskId, title: trimmed, profileId: profileId)
        refreshTasks()
    }

    func setSubtaskProfile(id: Int64, profileId: UUID?) {
        db.setSubtaskProfile(id: id, profileId: profileId)
        refreshTasks()
    }

    func toggleSubtask(id: Int64) {
        db.toggleSubtask(id: id)
        refreshTasks()
    }

    func deleteSubtask(id: Int64) {
        db.deleteSubtask(id: id)
        refreshTasks()
    }

    func startFocusForTask(
        _ task: PlanTask,
        subtask: TaskSubtask? = nil,
        plannedMinutes: Int? = 25,
        autoPickNextSubtask: Bool = true
    ) {
        let resolvedSubtask = subtask ?? (autoPickNextSubtask ? task.nextPendingSubtask : nil)
        let targetProfileId = task.effectiveProfileId(for: resolvedSubtask)
        if let pid = targetProfileId, focusProfiles.contains(where: { $0.id == pid }) {
            selectActiveProfile(id: pid)
        }
        if task.status == .todo {
            db.setTaskStatus(id: task.id, status: .inProgress)
        }
        let goalText: String
        if let resolvedSubtask {
            goalText = "\(task.title) · \(resolvedSubtask.title)"
        } else {
            goalText = task.title
        }
        startFocusSession(goal: goalText, plannedMinutes: plannedMinutes, taskId: task.id)
    }

    func returnToWorkApp() {
        shieldController.dismiss()
        toastController.dismiss()
        supervisionEngine.resetDistractionStreak()

        if let target = resolveReturnWorkApp() {
            target.runningApp.activate(options: [.activateAllWindows])
        } else {
            NSApp.hide(nil)
        }
    }

    func allowCurrentTemporarily(minutes: Int) {
        let target = currentSnapshot.domain ?? currentSnapshot.appName
        ruleEngine.allowTemporarily(targetKey: target, duration: TimeInterval(minutes * 60))
        supervisionEngine.resetDistractionStreak()
        shieldController.dismiss()
        toastController.dismiss()
        currentClassification = ClassificationResult(category: .focused, source: .temporaryAllow, reason: "已临时放行 \(minutes) 分钟")
        if let segId = segmentTracker.activeSegmentId {
            db.updateSegmentClassification(id: segId, category: .focused, source: .temporaryAllow, reason: currentClassification.reason)
            segmentTracker.updateActiveClassification(segmentId: segId, category: .focused)
        }
        onStatusBarNeedsRefresh?()
    }

    func snoozeSupervision(minutes: Int) {
        supervisionEngine.snooze(for: TimeInterval(minutes * 60))
        isSnoozed = true
        snoozeRemainingSeconds = TimeInterval(minutes * 60)
        shieldController.dismiss()
        toastController.dismiss()
        onStatusBarNeedsRefresh?()
    }

    func resumeSupervisionNow() {
        supervisionEngine.snooze(for: 0)
        isSnoozed = false
        snoozeRemainingSeconds = 0
        onStatusBarNeedsRefresh?()
    }

    func quickMarkTarget(domain: String?, appName: String, as category: ActivityCategory) {
        let rule: ClassificationRule
        if let dom = domain, !dom.isEmpty {
            rule = ClassificationRule(matchType: .domain, pattern: dom, category: category, note: "手动标记", isBuiltIn: false)
        } else {
            rule = ClassificationRule(matchType: .appName, pattern: appName, category: category, note: "手动标记", isBuiltIn: false)
        }
        addOrUpdateRule(rule)
        if category != .distracted {
            supervisionEngine.resetDistractionStreak()
            shieldController.dismiss()
        }
        if let segId = segmentTracker.activeSegmentId,
           (domain != nil && currentSnapshot.domain == domain) || (domain == nil && currentSnapshot.appName == appName) {
            db.updateSegmentClassification(id: segId, category: category, source: .customRule, reason: "手动标记为\(category.displayName)")
            segmentTracker.updateActiveClassification(segmentId: segId, category: category)
            currentClassification = ClassificationResult(category: category, source: .customRule, reason: "手动标记为\(category.displayName)")
        }
        refreshDashboardData()
    }

    func addOrUpdateRule(_ rule: ClassificationRule) {
        ruleEngine.addOrUpdateRule(rule)
        rules = ruleEngine.rules
        saveRules()
    }

    func deleteRule(id: UUID) {
        ruleEngine.removeRule(id: id)
        rules = ruleEngine.rules
        saveRules()
    }

    func toggleRule(id: UUID) {
        if let idx = rules.firstIndex(where: { $0.id == id }) {
            rules[idx].enabled.toggle()
            ruleEngine.replaceRules(rules)
            saveRules()
        }
    }

    func resetBuiltInRules() {
        let customOnly = rules.filter { !$0.isBuiltIn }
        rules = customOnly + RuleEngine.builtInRules()
        ruleEngine.replaceRules(rules)
        saveRules()
    }

    // MARK: - Focus Profiles (专注场景)

    func selectActiveProfile(id: UUID?) {
        activeProfileId = id
        supervisionEngine.resetDistractionStreak()
        supervisionEngine.clearLastFocusedApp()
        lastLLMContextKey = nil
        if let id {
            Self.saveJSON(id.uuidString, to: configDir.appendingPathComponent("active_profile.json"))
        } else {
            try? FileManager.default.removeItem(at: configDir.appendingPathComponent("active_profile.json"))
        }
        onStatusBarNeedsRefresh?()
    }

    func saveProfile(_ profile: FocusProfile) {
        if let idx = focusProfiles.firstIndex(where: { $0.id == profile.id }) {
            focusProfiles[idx] = profile
        } else {
            focusProfiles.append(profile)
        }
        persistProfiles()
    }

    func deleteProfile(id: UUID) {
        focusProfiles.removeAll { $0.id == id }
        if activeProfileId == id {
            selectActiveProfile(id: nil)
        }
        persistProfiles()
    }

    func resetBuiltInProfiles() {
        let customOnly = focusProfiles.filter { !$0.isBuiltIn }
        focusProfiles = RuleEngine.builtInProfiles() + customOnly
        if let aid = activeProfileId, !focusProfiles.contains(where: { $0.id == aid }) {
            selectActiveProfile(id: nil)
        }
        persistProfiles()
    }

    func allowCurrentInActiveProfile() {
        guard var profile = activeProfile else { return }
        if let dom = currentSnapshot.domain, !dom.isEmpty {
            if !profile.allowedDomains.contains(where: { $0.caseInsensitiveCompare(dom) == .orderedSame }) {
                profile.allowedDomains.append(dom)
            }
            profile.blockedDomains.removeAll { $0.caseInsensitiveCompare(dom) == .orderedSame }
        } else if !currentSnapshot.appName.isEmpty && currentSnapshot.appName != "FocusGuard" {
            let app = currentSnapshot.appName
            if !profile.allowedApps.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) {
                profile.allowedApps.append(app)
            }
            profile.blockedApps.removeAll { $0.caseInsensitiveCompare(app) == .orderedSame }
        }
        saveProfile(profile)
        supervisionEngine.resetDistractionStreak()
        shieldController.dismiss()
        toastController.dismiss()
    }

    private func persistProfiles() {
        Self.saveJSON(focusProfiles, to: configDir.appendingPathComponent("profiles.json"))
    }

    func setTrackingEnabled(_ enabled: Bool) {
        guard supervisionConfig.trackingEnabled != enabled else { return }
        supervisionConfig.trackingEnabled = enabled
        if !enabled {
            segmentTracker.closeActiveSegment(at: Date(), db: db)
            lastTaskTickTime = nil
            flushPendingTaskTime()
            shieldController.dismiss()
            toastController.dismiss()
            supervisionEngine.resetDistractionStreak()
            continuousDistractedSeconds = 0
        }
        saveSupervisionConfig()
        refreshDashboardData()
    }

    func saveSupervisionConfig() {
        if !supervisionConfig.trackingEnabled {
            segmentTracker.closeActiveSegment(at: Date(), db: db)
            lastTaskTickTime = nil
        }
        Self.saveJSON(supervisionConfig, to: configDir.appendingPathComponent("supervision.json"))
        if supervisionConfig.floatingGoalHUDEnabled {
            hudController.restoreAndShow(controller: self)
        } else {
            hudController.update(controller: self)
        }
        onStatusBarNeedsRefresh?()
    }

    func toggleFloatingHUD() {
        if isFloatingHUDVisible {
            hudController.hideForCurrentSession(controller: self)
        } else {
            if !supervisionConfig.floatingGoalHUDEnabled {
                supervisionConfig.floatingGoalHUDEnabled = true
                Self.saveJSON(supervisionConfig, to: configDir.appendingPathComponent("supervision.json"))
            }
            hudController.restoreAndShow(controller: self)
        }
    }

    func saveLLMConfig() {
        Self.saveJSON(llmConfig, to: configDir.appendingPathComponent("llm.json"))
        Task { await llmJudge.clearCache() }
    }

    func testLLMConnection() {
        llmStatusMessage = "正在测试连接..."
        let cfg = llmConfig
        Task {
            let result = await llmJudge.testConnection(config: cfg)
            switch result {
            case .success(let msg):
                self.llmStatusMessage = msg
                self.lastLLMError = nil
            case .failure(let err):
                self.llmStatusMessage = "测试失败：\(err.localizedDescription)"
                self.lastLLMError = err.localizedDescription
            }
        }
    }

    func retryBrowserAutomationPermissions() {
        monitor.resetAutomationDeniedCache()
        automationDeniedBundles = []
    }

    func triggerTestShield() {
        let alert = SupervisionAlert(
            kind: .strongShield,
            title: "注意力拉回拦截（预览）",
            message: "这是强力拉回遮罩的预览效果。当你在分心内容停留超过阈值时，它会温和地把你拉回当前任务。",
            targetApp: currentSnapshot.appName,
            targetDomain: currentSnapshot.domain,
            distractedSeconds: TimeInterval(supervisionConfig.strongShieldSeconds)
        )
        shieldController.show(alert: alert, controller: self)
    }

    func triggerTestNudge() {
        let alert = SupervisionAlert(
            kind: .gentleNudge,
            title: "轻轻提醒一下（预览）",
            message: "注意力有点飘走啦，回到眼前最重要的一件事吧！",
            targetApp: currentSnapshot.appName,
            targetDomain: currentSnapshot.domain,
            distractedSeconds: TimeInterval(supervisionConfig.gentleReminderSeconds)
        )
        toastController.show(alert: alert, controller: self)
    }

    func refreshDashboardData() {
        todaySegments = db.fetchSegments(forDay: selectedDate)
        dailySummary = DatabaseManager.aggregateDailySummary(date: selectedDate, segments: todaySegments)
        recentAlerts = db.fetchRecentAlerts(limit: 50)
        recentSessions = db.fetchRecentSessions(limit: 20)
        refreshTasks()
    }

    func selectDate(_ date: Date) {
        selectedDate = date
        refreshDashboardData()
    }

    func clearHistoryData() {
        db.clearAllData()
        segmentTracker.reset()
        refreshDashboardData()
    }

    // MARK: - Persistence & Notifications

    private func saveRules() {
        Self.saveJSON(rules, to: configDir.appendingPathComponent("rules.json"))
    }

    private static func loadJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func saveJSON<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private func requestNotificationPermissionIfBundled() {
        guard isRunningInAppBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postSystemNotification(title: String, body: String) {
        guard isRunningInAppBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
