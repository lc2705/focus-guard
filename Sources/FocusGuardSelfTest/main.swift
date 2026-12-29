import FocusGuardCore
import Foundation

var passed = 0
var failed = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]: \(message)\n", stderr)
    }
}

func runAllTests() throws {
    // 1. Domain extraction
    check(RuleEngine.extractDomain(from: "https://www.bilibili.com/video/BV1xx411c7mD") == "bilibili.com", "Strip www from bilibili")
    check(RuleEngine.extractDomain(from: "https://docs.swift.org/swift-book/") == "docs.swift.org", "Extract docs.swift.org")
    check(RuleEngine.extractDomain(from: "http://localhost:3000/dashboard") == "localhost", "Extract localhost")
    check(RuleEngine.extractDomain(from: nil) == nil, "Nil URL returns nil")
    check(RuleEngine.extractDomain(from: "") == nil, "Empty URL returns nil")

    // 2. RuleEngine built-in + custom priority + temporary allow
    let engine = RuleEngine()
    let bili = ActivitySnapshot(
        appName: "Google Chrome",
        bundleId: "com.google.Chrome",
        windowTitle: "搞笑视频",
        url: "https://m.bilibili.com/video/123",
        domain: "m.bilibili.com"
    )
    check(engine.classify(bili).category == .distracted, "Subdomain m.bilibili.com should be distracted")

    let xcode = ActivitySnapshot(appName: "Xcode", bundleId: "com.apple.dt.Xcode", windowTitle: "App.swift")
    check(engine.classify(xcode).category == .focused, "Xcode should be focused")

    engine.addOrUpdateRule(ClassificationRule(
        matchType: .titleKeyword,
        pattern: "swiftui 教程",
        category: .focused,
        note: "学习视频",
        isBuiltIn: false
    ))
    let biliTutorial = ActivitySnapshot(
        appName: "Google Chrome",
        bundleId: "com.google.Chrome",
        windowTitle: "SwiftUI 教程从入门到精通",
        url: "https://www.bilibili.com/video/999",
        domain: "bilibili.com"
    )
    let res = engine.classify(biliTutorial)
    check(res.category == .focused && res.source == .customRule, "Custom title keyword should override built-in domain rule")

    let now = Date()
    engine.allowTemporarily(targetKey: "m.bilibili.com", duration: 300, now: now)
    check(engine.classify(bili, now: now.addingTimeInterval(60)).source == .temporaryAllow, "Temp allow active within 5 min")
    check(engine.classify(bili, now: now.addingTimeInterval(301)).category == .distracted, "Temp allow expires after 5 min")

    // 3. SupervisionEngine distraction + strong shield + switch storm
    let sup = SupervisionEngine()
    var cfg = SupervisionConfig()
    cfg.gentleReminderSeconds = 20
    cfg.strongShieldEnabled = true
    cfg.strongShieldSeconds = 50
    cfg.reminderCooldownSeconds = 60
    cfg.switchStormEnabled = true
    cfg.switchStormWindowSeconds = 120
    cfg.switchStormThreshold = 4

    let base = Date(timeIntervalSince1970: 1_700_000_000)
    let session = FocusSession(id: 1, goal: "完成核心算法实现", startTime: base, plannedDurationMinutes: 25)

    let workSnap = ActivitySnapshot(timestamp: base, appName: "Xcode", bundleId: "com.apple.dt.Xcode", windowTitle: "Core.swift")
    let workClass = ClassificationResult(category: .focused, source: .defaultRule, reason: "IDE")
    _ = sup.processTick(snapshot: workSnap, classification: workClass, activeSession: session, config: cfg, now: base)
    check(sup.lastFocusedApp?.appName == "Xcode", "Should remember last focused app")

    let distSnap = ActivitySnapshot(timestamp: base, appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "摸鱼", url: "https://bilibili.com", domain: "bilibili.com")
    let distClass = ClassificationResult(category: .distracted, source: .defaultRule, reason: "视频")

    var sawGentle = false
    var sawShield = false
    for sec in stride(from: 5, through: 60, by: 5) {
        let alerts = sup.processTick(
            snapshot: distSnap,
            classification: distClass,
            activeSession: session,
            config: cfg,
            now: base.addingTimeInterval(TimeInterval(sec))
        )
        for a in alerts {
            if a.kind == .gentleNudge { sawGentle = true }
            if a.kind == .strongShield { sawShield = true }
        }
    }
    check(sawGentle, "Should trigger gentle nudge after 20s distraction")
    check(sawShield, "Should trigger strong shield after 50s distraction")

    let stormEngine = SupervisionEngine()
    var sawStorm = false
    let apps = ["Chrome", "Slack", "Finder", "WeChat", "Notes", "Mail"]
    for (idx, name) in apps.enumerated() {
        let snap = ActivitySnapshot(appName: name, bundleId: "com.test.\(name)", windowTitle: name)
        let cls = ClassificationResult(category: .neutral, source: .defaultRule, reason: "neutral")
        let alerts = stormEngine.processTick(
            snapshot: snap,
            classification: cls,
            activeSession: session,
            config: cfg,
            now: base.addingTimeInterval(TimeInterval(idx * 5))
        )
        if alerts.contains(where: { $0.kind == .switchStorm }) {
            sawStorm = true
        }
    }
    check(sawStorm, "Should trigger switch storm alert on rapid context switching")

    // 4. SQLite DatabaseManager + daily summary
    let tmpPath = NSTemporaryDirectory() + "focusguard_selftest_\(UUID().uuidString).sqlite"
    defer { try? FileManager.default.removeItem(atPath: tmpPath) }

    let db = try DatabaseManager(dbPath: tmpPath)
    let cal = Calendar.current
    let dayStart = cal.startOfDay(for: Date())
    let t1 = dayStart.addingTimeInterval(9 * 3600)
    let t2 = dayStart.addingTimeInterval(9 * 3600 + 1800)
    let t3 = dayStart.addingTimeInterval(9 * 3600 + 2100)

    let seg1Id = db.insertSegment(ActivitySegment(
        startTime: t1,
        endTime: t2,
        appName: "Xcode",
        bundleId: "com.apple.dt.Xcode",
        windowTitle: "Main.swift",
        category: .focused,
        source: .defaultRule,
        reason: "开发工具"
    ))
    check(seg1Id > 0, "Insert segment returns valid rowid")

    db.insertSegment(ActivitySegment(
        startTime: t2,
        endTime: t3,
        appName: "Google Chrome",
        bundleId: "com.google.Chrome",
        windowTitle: "B站",
        url: "https://bilibili.com",
        domain: "bilibili.com",
        category: .distracted,
        source: .defaultRule,
        reason: "视频娱乐"
    ))

    let summary = db.computeDailySummary(forDay: dayStart)
    check(abs(summary.focusedSeconds - 1800) < 0.5, "Focused seconds == 1800")
    check(abs(summary.distractedSeconds - 300) < 0.5, "Distracted seconds == 300")
    check(summary.contextSwitches == 1, "Context switches == 1")
    check(abs(summary.longestFocusStreakSeconds - 1800) < 0.5, "Longest focus streak == 1800")
    check(abs(summary.hourly[9].focusedSeconds - 1800) < 0.5, "Hour 9 focused == 1800")
    check(summary.focusScorePercent > 80, "Focus score > 80%")

    let sess = db.startSession(goal: "写单测", plannedMinutes: 25, startTime: t1)
    db.endSession(id: sess.id, endTime: t2)
    check(db.fetchRecentSessions().first?.goal == "写单测", "Session persisted correctly")

    // 5. LLM JSON parsing
    check(
        LLMJudgeService.chatCompletionsURL(baseURL: "http://localhost:11434/v1/") == "http://localhost:11434/v1/chat/completions",
        "Normalize chat completions URL"
    )
    let messyResponse = """
    <think>用户在学 SwiftUI，看 YouTube SwiftUI 教程应该算专注。</think>
    ```json
    {
      "verdict": "focused",
      "confidence": 0.92,
      "reason": "正在观看与任务相关的技术教程",
      "nudge": ""
    }
    ```
    """
    let verdict = try LLMJudgeService.parseVerdictJSON(from: messyResponse)
    check(verdict.category == .focused, "Parsed focused verdict")
    check(abs(verdict.confidence - 0.92) < 0.001, "Parsed confidence")
    check(verdict.reason == "正在观看与任务相关的技术教程", "Parsed reason")
    check(verdict.nudge == nil, "Empty nudge becomes nil")

    // 6. Task Planning (quick tasks, long-term tasks, subtasks, tracked time, stats)
    let quick = db.createTask(title: "回一条飞书消息", kind: .quick, priority: .high)
    check(quick.id > 0 && quick.kind == .quick && !quick.isCompleted, "Quick task created")

    let big = db.createTask(
        title: "重构存储引擎",
        notes: "分三步推进",
        kind: .longTerm,
        priority: .high,
        dueDate: Date().addingTimeInterval(86400 * 5),
        initialSubtasks: ["调研方案", "实现核心代码", "补齐单测"]
    )
    check(big.subtasks.count == 3, "Long-term task created with 3 subtasks")
    check(big.progressPercent == 0, "Initial progress is 0%")

    // Complete 1st subtask -> parent becomes inProgress (33%)
    db.toggleSubtask(id: big.subtasks[0].id)
    let fetched = db.fetchTasks()
    var fetchedBig = fetched.first(where: { $0.id == big.id })!
    check(fetchedBig.status == .inProgress, "Completing first subtask moves parent to inProgress")
    check(fetchedBig.progressPercent == 33, "1/3 subtasks == 33%")

    // Add tracked focus time
    db.addTrackedTime(taskId: big.id, seconds: 1500)
    fetchedBig = db.fetchTasks().first(where: { $0.id == big.id })!
    check(abs(fetchedBig.trackedSeconds - 1500) < 0.5, "Tracked focus seconds accumulated")

    // Complete remaining subtasks -> parent auto-completes (100%)
    db.toggleSubtask(id: big.subtasks[1].id)
    db.toggleSubtask(id: big.subtasks[2].id)
    fetchedBig = db.fetchTasks().first(where: { $0.id == big.id })!
    check(fetchedBig.status == .done && fetchedBig.progressPercent == 100, "All subtasks done completes parent")

    // Adding a new subtask reopens parent to inProgress (75%)
    _ = db.addSubtask(taskId: big.id, title: "灰度上线验证")
    fetchedBig = db.fetchTasks().first(where: { $0.id == big.id })!
    check(fetchedBig.status == .inProgress && fetchedBig.progressPercent == 75, "Adding subtask reopens parent to 75%")

    // Complete quick task & check stats
    db.setTaskStatus(id: quick.id, status: .done)
    let stats = DatabaseManager.computeTaskStats(from: db.fetchTasks())
    check(stats.openQuickCount == 0, "Open quick count == 0")
    check(stats.completedTodayCount == 1, "Completed today == 1")
    check(stats.activeLongTermCount == 1, "Active long-term == 1")
    check(stats.averageLongTermProgress == 75, "Average long-term progress == 75%")

    // Manual progress task without subtasks
    let manual = db.createTask(title: "写季度复盘文档", kind: .longTerm)
    db.updateTaskProgress(id: manual.id, progress: 60)
    let fetchedManual = db.fetchTasks().first(where: { $0.id == manual.id })!
    check(fetchedManual.status == .inProgress && fetchedManual.progressPercent == 60, "Manual progress updates status and %")

    // 7. Daily Habits (每日打卡任务 - e.g. 每天学习 LLM 60 分钟)
    let today = cal.startOfDay(for: Date()).addingTimeInterval(10 * 3600)
    let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
    let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: today)!
    let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!

    let llmHabit = db.createDailyHabit(title: "学习 LLM", notes: "看论文和复现代码", targetMinutes: 60, now: twoDaysAgo)
    check(llmHabit.id > 0 && llmHabit.targetMinutes == 60, "Daily habit created with 60m target")

    // Check in two days ago & yesterday
    db.toggleDailyHabitCheckIn(habitId: llmHabit.id, date: twoDaysAgo)
    db.toggleDailyHabitCheckIn(habitId: llmHabit.id, date: yesterday)

    // Today morning before studying: streak should still show 2, today progress 0%
    let morningHabit = db.fetchDailyHabits(referenceDate: today).first(where: { $0.id == llmHabit.id })!
    check(morningHabit.currentStreak == 2, "Morning streak preserves yesterday's 2-day streak")
    check(!morningHabit.isCompletedToday && morningHabit.todayProgressPercent == 0, "Today starts at 0%")
    check(morningHabit.recentDays.count == 7, "Recent days has 7 dots")

    // Study 30 minutes -> 50%, not completed yet
    let part1 = db.addDailyHabitTrackedTime(habitId: llmHabit.id, seconds: 1800, date: today)
    check(!part1.newlyCompleted, "30m / 60m does not complete yet")
    check(part1.habit?.todayProgressPercent == 50, "30m / 60m == 50%")
    check(part1.habit?.remainingMinutesToday == 30, "Remaining == 30m")

    // Study another 30 minutes -> hits 60m -> auto check-in! Streak becomes 3
    let part2 = db.addDailyHabitTrackedTime(habitId: llmHabit.id, seconds: 1800, date: today)
    check(part2.newlyCompleted, "Reaching 60m triggers auto check-in")
    check(part2.habit?.isCompletedToday == true, "Habit marked completed today")
    check(part2.habit?.currentStreak == 3, "Streak increments to 3")
    check(part2.habit?.totalCompletedDays == 3, "Total completed days == 3")

    // Next day automatically resets today's progress while preserving streak
    let nextDayHabit = db.fetchDailyHabits(referenceDate: tomorrow).first(where: { $0.id == llmHabit.id })!
    check(!nextDayHabit.isCompletedToday && nextDayHabit.todayProgressPercent == 0, "Next day resets daily progress")
    check(nextDayHabit.currentStreak == 3, "Next day preserves 3-day streak until checked in")

    // 8. Focus Profiles (场景化严格白名单 vs 调研场景)
    let profiles = RuleEngine.builtInProfiles()
    let codeProfile = profiles.first(where: { $0.name.contains("Review") })!
    let researchProfile = profiles.first(where: { $0.name.contains("调研") })!

    let vscode = ActivitySnapshot(appName: "Visual Studio Code", bundleId: "com.microsoft.VSCode", windowTitle: "main.swift")
    let feishu = ActivitySnapshot(appName: "Feishu", bundleId: "com.electron.lark", windowTitle: "项目群")
    let chromeCode = ActivitySnapshot(appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "PR #123", url: "https://github.com/org/repo/pull/123", domain: "github.com")
    let chromeRandom = ActivitySnapshot(appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "新闻", url: "https://news.example.com", domain: "news.example.com")
    let chromeBili = ActivitySnapshot(appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "娱乐视频", url: "https://www.bilibili.com/video/1", domain: "bilibili.com")

    // In Code Review strict allowlist: VS Code & github.com allowed; Feishu & random browser blocked
    check(engine.classify(vscode, activeProfile: codeProfile).category == .focused, "Code profile allows VS Code")
    check(engine.classify(chromeCode, activeProfile: codeProfile).category == .focused, "Code profile allows github.com")
    check(engine.classify(feishu, activeProfile: codeProfile).category == .distracted, "Code profile blocks Feishu")
    check(engine.classify(chromeRandom, activeProfile: codeProfile).category == .distracted, "Code profile blocks random browser pages")

    // In Research profile: Feishu & random web allowed; Bilibili blocked
    check(engine.classify(feishu, activeProfile: researchProfile).category == .focused, "Research profile allows Feishu")
    check(engine.classify(chromeRandom, activeProfile: researchProfile).category == .focused, "Research profile allows browser research")
    check(engine.classify(chromeBili, activeProfile: researchProfile).category == .distracted, "Research profile blocks bilibili")

    // 9. Task/Habit Profile Binding & Live Session Duration Update
    let boundTask = db.createTask(title: "Review PR", kind: .quick, profileId: codeProfile.id)
    check(boundTask.profileId == codeProfile.id, "Task persists initial profileId")
    db.setTaskProfile(id: boundTask.id, profileId: researchProfile.id)
    let reloadedTask = db.fetchTasks().first(where: { $0.id == boundTask.id })!
    check(reloadedTask.profileId == researchProfile.id, "setTaskProfile updates profileId")

    let boundHabit = db.createDailyHabit(title: "每日算法", targetMinutes: 45, profileId: codeProfile.id)
    check(boundHabit.profileId == codeProfile.id, "DailyHabit persists initial profileId")
    db.setDailyHabitProfile(id: boundHabit.id, profileId: researchProfile.id)
    let reloadedHabit = db.fetchDailyHabits().first(where: { $0.id == boundHabit.id })!
    check(reloadedHabit.profileId == researchProfile.id, "setDailyHabitProfile updates profileId")

    let liveSess = db.startSession(goal: "Review PR", plannedMinutes: 25, taskId: boundTask.id)
    db.updateSessionPlannedMinutes(id: liveSess.id, plannedMinutes: 40)
    let reloadedSess = db.fetchRecentSessions(limit: 5).first(where: { $0.id == liveSess.id })!
    check(reloadedSess.plannedDurationMinutes == 40, "updateSessionPlannedMinutes updates DB")

    // 10. SupervisionEngine recentFocusedApps history & clearLastFocusedApp
    let histSup = SupervisionEngine()
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    _ = histSup.processTick(
        snapshot: ActivitySnapshot(timestamp: t0, appName: "Visual Studio Code", bundleId: "com.microsoft.VSCode", windowTitle: "a.swift"),
        classification: ClassificationResult(category: .focused, source: .profileAllowed, reason: "IDE"),
        activeSession: nil,
        config: SupervisionConfig(),
        now: t0
    )
    _ = histSup.processTick(
        snapshot: ActivitySnapshot(timestamp: t0.addingTimeInterval(5), appName: "Google Chrome", bundleId: "com.google.Chrome", windowTitle: "GitHub"),
        classification: ClassificationResult(category: .focused, source: .profileAllowed, reason: "GitHub"),
        activeSession: nil,
        config: SupervisionConfig(),
        now: t0.addingTimeInterval(5)
    )
    check(histSup.recentFocusedApps.count == 2, "Tracks multiple recent focused apps")
    check(histSup.recentFocusedApps[0].appName == "Google Chrome", "Most recent focused app is first")
    check(histSup.recentFocusedApps[1].appName == "Visual Studio Code", "Previous focused app preserved for fallback")
    histSup.clearLastFocusedApp()
    check(histSup.lastFocusedApp == nil && histSup.recentFocusedApps.isEmpty, "clearLastFocusedApp clears stale history")

    // 11. Subtask profile override & Next Action inheritance
    let phasedTask = db.createTask(
        title: "重构引擎",
        kind: .longTerm,
        initialSubtasks: ["调研方案", "核心编码"],
        profileId: codeProfile.id
    )
    let researchSub = phasedTask.subtasks[0]
    let codingSub = phasedTask.subtasks[1]
    db.setSubtaskProfile(id: researchSub.id, profileId: researchProfile.id)
    let reloadedPhased = db.fetchTasks().first(where: { $0.id == phasedTask.id })!
    check(reloadedPhased.nextPendingSubtask?.id == researchSub.id, "Next Action starts with first pending subtask")
    check(reloadedPhased.effectiveProfileId(for: reloadedPhased.subtasks[0]) == researchProfile.id, "Subtask profile overrides parent profile")
    check(reloadedPhased.effectiveProfileId(for: reloadedPhased.subtasks[1]) == codeProfile.id, "Subtask without override inherits parent profile")
    db.toggleSubtask(id: researchSub.id)
    let reloadedPhased2 = db.fetchTasks().first(where: { $0.id == phasedTask.id })!
    check(reloadedPhased2.nextPendingSubtask?.id == codingSub.id, "Completing step 1 advances Next Action to step 2")

    // 12. Away-from-desk idle guard (non-video pauses distraction at >= 45s idle; video still escalates)
    let awaySup = SupervisionEngine()
    var awayCfg = SupervisionConfig()
    awayCfg.gentleReminderSeconds = 20
    awayCfg.strongShieldEnabled = true
    awayCfg.strongShieldSeconds = 50
    let awayBase = Date(timeIntervalSince1970: 1_700_005_000)
    let feishuAwayCls = ClassificationResult(category: .distracted, source: .profileBlocked, reason: "屏蔽应用")
    var feishuShieldTriggered = false
    for sec in stride(from: 5, through: 90, by: 5) {
        let snap = ActivitySnapshot(
            timestamp: awayBase.addingTimeInterval(TimeInterval(sec)),
            appName: "Feishu",
            bundleId: "com.electron.lark",
            windowTitle: "消息",
            idleSeconds: TimeInterval(sec)
        )
        let alerts = awaySup.processTick(
            snapshot: snap,
            classification: feishuAwayCls,
            activeSession: nil,
            config: awayCfg,
            now: awayBase.addingTimeInterval(TimeInterval(sec))
        )
        if alerts.contains(where: { $0.kind == .strongShield }) {
            feishuShieldTriggered = true
        }
    }
    check(!feishuShieldTriggered, "Stepping away with Feishu open does not trigger stale full-screen shield")

    let videoSup = SupervisionEngine()
    var biliShieldTriggered = false
    let biliCls = ClassificationResult(category: .distracted, source: .defaultRule, reason: "视频")
    for sec in stride(from: 5, through: 70, by: 5) {
        let snap = ActivitySnapshot(
            timestamp: awayBase.addingTimeInterval(TimeInterval(sec)),
            appName: "Google Chrome",
            bundleId: "com.google.Chrome",
            windowTitle: "摸鱼视频",
            url: "https://www.bilibili.com/video/1",
            domain: "bilibili.com",
            idleSeconds: TimeInterval(sec)
        )
        let alerts = videoSup.processTick(
            snapshot: snap,
            classification: biliCls,
            activeSession: nil,
            config: awayCfg,
            now: awayBase.addingTimeInterval(TimeInterval(sec))
        )
        if alerts.contains(where: { $0.kind == .strongShield }) {
            biliShieldTriggered = true
        }
    }
    check(biliShieldTriggered, "Hands-free video watching on Bilibili still triggers strong shield")

    // 13. ActivitySegmentTracker sleep/lock/gap truncation
    let segTmpPath = NSTemporaryDirectory() + "focusguard_segtracker_\(UUID().uuidString).sqlite"
    defer { try? FileManager.default.removeItem(atPath: segTmpPath) }
    let segDb = try DatabaseManager(dbPath: segTmpPath)
    let tracker = ActivitySegmentTracker(defaultSegmentDuration: 2, maxContinuousGapSeconds: 15)

    let s0 = cal.startOfDay(for: Date()).addingTimeInterval(10 * 3600)
    let ideSnap = ActivitySnapshot(timestamp: s0, appName: "Xcode", bundleId: "com.apple.dt.Xcode", windowTitle: "App.swift")
    let ideCls = ClassificationResult(category: .focused, source: .defaultRule, reason: "IDE")
    let chatSnap = ActivitySnapshot(timestamp: s0, appName: "ChatGPT", bundleId: "com.openai.chat", windowTitle: "Chat")
    let chatCls = ClassificationResult(category: .focused, source: .profileAllowed, reason: "AI")

    // Normal continuous ticks: 0s -> 2s -> 4s -> switch at 6s
    let id1 = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: s0, db: segDb)
    _ = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: s0.addingTimeInterval(2), db: segDb)
    _ = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: s0.addingTimeInterval(4), db: segDb)
    let id2 = tracker.recordSample(snapshot: chatSnap, classification: chatCls, sessionId: nil, now: s0.addingTimeInterval(6), db: segDb)
    check(id1 > 0 && id2 > id1, "Switching apps creates a new segment")

    // Simulate a 4-hour sleep WITHOUT notification, waking into a DIFFERENT app (should NOT stretch id2!)
    let afterSleep = s0.addingTimeInterval(6 + 4 * 3600)
    let id3 = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: afterSleep, db: segDb)
    check(id3 > id2, "Waking after long gap creates a new segment")

    // Simulate a 2-hour sleep WITHOUT notification, waking into the SAME app (should NOT stretch id3!)
    let afterSleep2 = afterSleep.addingTimeInterval(2 * 3600)
    let id4 = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: afterSleep2, db: segDb)
    check(id4 > id3, "Waking into same app after long gap creates a new segment instead of extending")

    // Explicit sleep close seals within gap, wake close(at: nil) never stretches
    _ = tracker.recordSample(snapshot: ideSnap, classification: ideCls, sessionId: nil, now: afterSleep2.addingTimeInterval(2), db: segDb)
    tracker.closeActiveSegment(at: afterSleep2.addingTimeInterval(5), db: segDb)
    tracker.closeActiveSegment(at: nil, db: segDb)
    check(tracker.activeSegmentId == nil, "closeActiveSegment clears active segment")

    let recorded = segDb.fetchSegments(forDay: s0)
    let seg1Rec = recorded.first(where: { $0.id == id1 })
    let seg2Rec = recorded.first(where: { $0.id == id2 })
    let seg3Rec = recorded.first(where: { $0.id == id3 })
    let seg4Rec = recorded.first(where: { $0.id == id4 })
    check(abs((seg1Rec?.durationSeconds ?? -1) - 6.0) < 0.1, "Continuous segment 1 has exact 6s duration")
    check(abs((seg2Rec?.durationSeconds ?? -1) - 2.0) < 0.1, "Pre-sleep segment 2 is NOT stretched across 4h sleep")
    check(abs((seg3Rec?.durationSeconds ?? -1) - 2.0) < 0.1, "Pre-sleep segment 3 is NOT stretched across 2h same-app sleep")
    check(abs((seg4Rec?.durationSeconds ?? -1) - 5.0) < 0.1, "Explicit closeActiveSegment seals segment 4 at 5s")
}

do {
    try runAllTests()
    print("FocusGuardSelfTest: \(passed) passed, \(failed) failed")
    exit(failed == 0 ? 0 : 1)
} catch {
    fputs("Unhandled test error: \(error)\n", stderr)
    exit(1)
}
