import Foundation
import SQLite3

public final class DatabaseManager {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.focusguard.database", qos: .utility)
    public let dbPath: String

    public init(dbPath: String? = nil) throws {
        if let customPath = dbPath {
            self.dbPath = customPath
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let dir = appSupport.appendingPathComponent("FocusGuard", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.dbPath = dir.appendingPathComponent("focusguard.sqlite").path
        }

        if sqlite3_open(self.dbPath, &db) != SQLITE_OK {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite open error"
            throw NSError(domain: "FocusGuardDB", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        try createTables()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func createTables() throws {
        let sql = """
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;

        CREATE TABLE IF NOT EXISTS focus_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            goal TEXT NOT NULL,
            start_time REAL NOT NULL,
            end_time REAL,
            planned_minutes INTEGER,
            task_id INTEGER,
            habit_id INTEGER
        );

        CREATE TABLE IF NOT EXISTS daily_habits (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            target_minutes INTEGER NOT NULL DEFAULT 60,
            created_at REAL NOT NULL,
            is_archived INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS daily_habit_logs (
            habit_id INTEGER NOT NULL,
            date_key TEXT NOT NULL,
            tracked_seconds REAL NOT NULL DEFAULT 0,
            is_completed INTEGER NOT NULL DEFAULT 0,
            completed_at REAL,
            PRIMARY KEY (habit_id, date_key)
        );

        CREATE INDEX IF NOT EXISTS idx_habit_logs_habit ON daily_habit_logs(habit_id, date_key);

        CREATE TABLE IF NOT EXISTS plan_tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            kind TEXT NOT NULL,
            status TEXT NOT NULL,
            priority INTEGER NOT NULL DEFAULT 1,
            manual_progress INTEGER NOT NULL DEFAULT 0,
            due_date REAL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            completed_at REAL,
            tracked_seconds REAL NOT NULL DEFAULT 0
        );

        CREATE INDEX IF NOT EXISTS idx_tasks_kind_status ON plan_tasks(kind, status);

        CREATE TABLE IF NOT EXISTS task_subtasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            is_completed INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            completed_at REAL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            profile_id TEXT
        );

        CREATE INDEX IF NOT EXISTS idx_subtasks_task ON task_subtasks(task_id);

        CREATE TABLE IF NOT EXISTS activity_segments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start_time REAL NOT NULL,
            end_time REAL NOT NULL,
            app_name TEXT NOT NULL,
            bundle_id TEXT NOT NULL,
            window_title TEXT NOT NULL,
            url TEXT,
            domain TEXT,
            category TEXT NOT NULL,
            source TEXT NOT NULL,
            reason TEXT,
            session_id INTEGER
        );

        CREATE INDEX IF NOT EXISTS idx_segments_start ON activity_segments(start_time);
        CREATE INDEX IF NOT EXISTS idx_segments_end ON activity_segments(end_time);

        CREATE TABLE IF NOT EXISTS supervision_alerts (
            id TEXT PRIMARY KEY,
            timestamp REAL NOT NULL,
            kind TEXT NOT NULL,
            title TEXT NOT NULL,
            message TEXT NOT NULL,
            target_app TEXT NOT NULL,
            target_domain TEXT,
            distracted_seconds REAL NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_alerts_time ON supervision_alerts(timestamp);
        """

        try queue.sync {
            var errMsg: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
                let message = errMsg.map { String(cString: $0) } ?? "Failed to initialize schema"
                sqlite3_free(errMsg)
                throw NSError(domain: "FocusGuardDB", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
            }
            // Safe schema migrations for existing DBs
            _ = sqlite3_exec(db, "ALTER TABLE focus_sessions ADD COLUMN task_id INTEGER;", nil, nil, nil)
            _ = sqlite3_exec(db, "ALTER TABLE focus_sessions ADD COLUMN habit_id INTEGER;", nil, nil, nil)
            _ = sqlite3_exec(db, "ALTER TABLE plan_tasks ADD COLUMN profile_id TEXT;", nil, nil, nil)
            _ = sqlite3_exec(db, "ALTER TABLE daily_habits ADD COLUMN profile_id TEXT;", nil, nil, nil)
            _ = sqlite3_exec(db, "ALTER TABLE task_subtasks ADD COLUMN profile_id TEXT;", nil, nil, nil)
        }
    }

    // MARK: - Activity Segments

    @discardableResult
    public func insertSegment(_ segment: ActivitySegment) -> Int64 {
        queue.sync {
            let sql = """
            INSERT INTO activity_segments
            (start_time, end_time, app_name, bundle_id, window_title, url, domain, category, source, reason, session_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return -1 }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_double(stmt, 1, segment.startTime.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 2, segment.endTime.timeIntervalSince1970)
            bindText(stmt, 3, segment.appName)
            bindText(stmt, 4, segment.bundleId)
            bindText(stmt, 5, segment.windowTitle)
            bindOptionalText(stmt, 6, segment.url)
            bindOptionalText(stmt, 7, segment.domain)
            bindText(stmt, 8, segment.category.rawValue)
            bindText(stmt, 9, segment.source.rawValue)
            bindOptionalText(stmt, 10, segment.reason)
            if let sid = segment.sessionId {
                sqlite3_bind_int64(stmt, 11, sid)
            } else {
                sqlite3_bind_null(stmt, 11)
            }

            if sqlite3_step(stmt) == SQLITE_DONE {
                return sqlite3_last_insert_rowid(db)
            }
            return -1
        }
    }

    public func updateSegmentEnd(id: Int64, endTime: Date) {
        queue.sync {
            let sql = "UPDATE activity_segments SET end_time = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, endTime.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
    }

    public func updateSegmentClassification(
        id: Int64,
        category: ActivityCategory,
        source: ClassificationSource,
        reason: String?
    ) {
        queue.sync {
            let sql = "UPDATE activity_segments SET category = ?, source = ?, reason = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, category.rawValue)
            bindText(stmt, 2, source.rawValue)
            bindOptionalText(stmt, 3, reason)
            sqlite3_bind_int64(stmt, 4, id)
            sqlite3_step(stmt)
        }
    }

    public func fetchSegments(forDay date: Date) -> [ActivitySegment] {
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: date)
        let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86400)
        return fetchSegments(from: startOfDay, to: endOfDay)
    }

    public func fetchSegments(from startDate: Date, to endDate: Date) -> [ActivitySegment] {
        queue.sync {
            let sql = """
            SELECT id, start_time, end_time, app_name, bundle_id, window_title, url, domain, category, source, reason, session_id
            FROM activity_segments
            WHERE end_time > ? AND start_time < ?
            ORDER BY start_time ASC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            sqlite3_bind_double(stmt, 1, startDate.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 2, endDate.timeIntervalSince1970)

            var results: [ActivitySegment] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let rawStart = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
                let rawEnd = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                let clampedStart = max(rawStart, startDate)
                let clampedEnd = min(rawEnd, endDate)

                let appName = readText(stmt, 3) ?? "Unknown"
                let bundleId = readText(stmt, 4) ?? ""
                let windowTitle = readText(stmt, 5) ?? ""
                let url = readText(stmt, 6)
                let domain = readText(stmt, 7)
                let catStr = readText(stmt, 8) ?? "neutral"
                let srcStr = readText(stmt, 9) ?? "fallback"
                let reason = readText(stmt, 10)
                let sessionId: Int64? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 11)

                let seg = ActivitySegment(
                    id: id,
                    startTime: clampedStart,
                    endTime: clampedEnd,
                    appName: appName,
                    bundleId: bundleId,
                    windowTitle: windowTitle,
                    url: url,
                    domain: domain,
                    category: ActivityCategory(rawValue: catStr) ?? .neutral,
                    source: ClassificationSource(rawValue: srcStr) ?? .fallback,
                    reason: reason,
                    sessionId: sessionId
                )
                results.append(seg)
            }
            return results
        }
    }

    public func computeDailySummary(forDay date: Date) -> DailySummary {
        let segments = fetchSegments(forDay: date)
        return Self.aggregateDailySummary(date: date, segments: segments)
    }

    public static func aggregateDailySummary(date: Date, segments: [ActivitySegment]) -> DailySummary {
        var focused: TimeInterval = 0
        var neutral: TimeInterval = 0
        var distracted: TimeInterval = 0
        var idle: TimeInterval = 0

        var contextSwitches = 0
        var lastActiveTarget: String?

        var currentFocusStreak: TimeInterval = 0
        var longestFocusStreak: TimeInterval = 0

        struct TargetAcc {
            var label: String
            var appName: String
            var domain: String?
            var category: ActivityCategory
            var totalSeconds: TimeInterval
            var visits: Int
        }
        var targetMap: [String: TargetAcc] = [:]

        var hourlyFocused = Array(repeating: 0.0, count: 24)
        var hourlyNeutral = Array(repeating: 0.0, count: 24)
        var hourlyDistracted = Array(repeating: 0.0, count: 24)

        let cal = Calendar.current

        for seg in segments {
            let dur = seg.durationSeconds
            guard dur > 0 else { continue }

            switch seg.category {
            case .focused:
                focused += dur
                currentFocusStreak += dur
                if currentFocusStreak > longestFocusStreak {
                    longestFocusStreak = currentFocusStreak
                }
            case .neutral:
                neutral += dur
                if dur > 45 {
                    currentFocusStreak = 0
                }
            case .distracted:
                distracted += dur
                currentFocusStreak = 0
            case .idle:
                idle += dur
                currentFocusStreak = 0
            }

            if seg.category != .idle {
                let targetKey = seg.targetLabel.lowercased()
                if let prev = lastActiveTarget, prev != targetKey {
                    contextSwitches += 1
                }
                lastActiveTarget = targetKey

                if var acc = targetMap[targetKey] {
                    acc.totalSeconds += dur
                    acc.visits += 1
                    acc.category = seg.category
                    targetMap[targetKey] = acc
                } else {
                    targetMap[targetKey] = TargetAcc(
                        label: seg.targetLabel,
                        appName: seg.appName,
                        domain: seg.domain,
                        category: seg.category,
                        totalSeconds: dur,
                        visits: 1
                    )
                }

                // Distribute across hour buckets accurately
                var cursor = seg.startTime
                while cursor < seg.endTime {
                    let hour = cal.component(.hour, from: cursor)
                    guard let nextHour = cal.date(bySettingHour: hour, minute: 59, second: 59, of: cursor)?.addingTimeInterval(1) else {
                        break
                    }
                    let sliceEnd = min(seg.endTime, nextHour)
                    let sliceDur = max(0, sliceEnd.timeIntervalSince(cursor))
                    if hour >= 0 && hour < 24 {
                        switch seg.category {
                        case .focused: hourlyFocused[hour] += sliceDur
                        case .neutral: hourlyNeutral[hour] += sliceDur
                        case .distracted: hourlyDistracted[hour] += sliceDur
                        case .idle: break
                        }
                    }
                    if sliceEnd <= cursor { break }
                    cursor = sliceEnd
                }
            }
        }

        let topTargets = targetMap.map { key, acc in
            TargetUsageSummary(
                id: key,
                label: acc.label,
                appName: acc.appName,
                domain: acc.domain,
                category: acc.category,
                totalSeconds: acc.totalSeconds,
                visits: acc.visits
            )
        }
        .sorted { $0.totalSeconds > $1.totalSeconds }

        let hourly = (0..<24).map { h in
            HourlyBreakdown(
                hour: h,
                focusedSeconds: hourlyFocused[h],
                neutralSeconds: hourlyNeutral[h],
                distractedSeconds: hourlyDistracted[h]
            )
        }

        return DailySummary(
            date: date,
            focusedSeconds: focused,
            neutralSeconds: neutral,
            distractedSeconds: distracted,
            idleSeconds: idle,
            contextSwitches: contextSwitches,
            longestFocusStreakSeconds: longestFocusStreak,
            topTargets: topTargets,
            hourly: hourly
        )
    }

    // MARK: - Focus Sessions

    @discardableResult
    public func startSession(
        goal: String,
        plannedMinutes: Int?,
        taskId: Int64? = nil,
        habitId: Int64? = nil,
        startTime: Date = Date()
    ) -> FocusSession {
        queue.sync {
            let sql = "INSERT INTO focus_sessions (goal, start_time, end_time, planned_minutes, task_id, habit_id) VALUES (?, ?, NULL, ?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return FocusSession(id: -1, goal: goal, startTime: startTime, plannedDurationMinutes: plannedMinutes, taskId: taskId, habitId: habitId)
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, goal)
            sqlite3_bind_double(stmt, 2, startTime.timeIntervalSince1970)
            if let pm = plannedMinutes {
                sqlite3_bind_int(stmt, 3, Int32(pm))
            } else {
                sqlite3_bind_null(stmt, 3)
            }
            if let tid = taskId {
                sqlite3_bind_int64(stmt, 4, tid)
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            if let hid = habitId {
                sqlite3_bind_int64(stmt, 5, hid)
            } else {
                sqlite3_bind_null(stmt, 5)
            }
            sqlite3_step(stmt)
            let id = sqlite3_last_insert_rowid(db)
            return FocusSession(id: id, goal: goal, startTime: startTime, endTime: nil, plannedDurationMinutes: plannedMinutes, taskId: taskId, habitId: habitId)
        }
    }

    public func endSession(id: Int64, endTime: Date = Date()) {
        queue.sync {
            let sql = "UPDATE focus_sessions SET end_time = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, endTime.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
    }

    public func updateSessionPlannedMinutes(id: Int64, plannedMinutes: Int?) {
        queue.sync {
            let sql = "UPDATE focus_sessions SET planned_minutes = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            if let pm = plannedMinutes {
                sqlite3_bind_int(stmt, 1, Int32(pm))
            } else {
                sqlite3_bind_null(stmt, 1)
            }
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
    }

    public func fetchRecentSessions(limit: Int = 20) -> [FocusSession] {
        queue.sync {
            let sql = "SELECT id, goal, start_time, end_time, planned_minutes, task_id, habit_id FROM focus_sessions ORDER BY start_time DESC LIMIT ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
            var out: [FocusSession] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let goal = readText(stmt, 1) ?? ""
                let start = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                let end: Date? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
                let planned: Int? = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 4))
                let taskId: Int64? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 5)
                let habitId: Int64? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 6)
                out.append(FocusSession(id: id, goal: goal, startTime: start, endTime: end, plannedDurationMinutes: planned, taskId: taskId, habitId: habitId))
            }
            return out
        }
    }

    // MARK: - Task Planning

    @discardableResult
    public func createTask(
        title: String,
        notes: String = "",
        kind: TaskKind,
        priority: TaskPriority = .medium,
        dueDate: Date? = nil,
        initialSubtasks: [String] = [],
        profileId: UUID? = nil,
        now: Date = Date()
    ) -> PlanTask {
        queue.sync {
            let sql = """
            INSERT INTO plan_tasks
            (title, notes, kind, status, priority, manual_progress, due_date, created_at, updated_at, completed_at, tracked_seconds, profile_id)
            VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, NULL, 0, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return PlanTask(id: -1, title: title, notes: notes, kind: kind, priority: priority, dueDate: dueDate, createdAt: now, updatedAt: now, profileId: profileId)
            }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, 1, title)
            bindText(stmt, 2, notes)
            bindText(stmt, 3, kind.rawValue)
            bindText(stmt, 4, TaskStatus.todo.rawValue)
            sqlite3_bind_int(stmt, 5, Int32(priority.rawValue))
            if let dueDate {
                sqlite3_bind_double(stmt, 6, dueDate.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 6)
            }
            sqlite3_bind_double(stmt, 7, now.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 8, now.timeIntervalSince1970)
            bindOptionalText(stmt, 9, profileId?.uuidString)
            sqlite3_step(stmt)

            let taskId = sqlite3_last_insert_rowid(db)
            var createdSubs: [TaskSubtask] = []
            for (idx, rawTitle) in initialSubtasks.enumerated() {
                let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let sub = insertSubtaskUnlocked(taskId: taskId, title: trimmed, sortOrder: idx, now: now)
                createdSubs.append(sub)
            }

            return PlanTask(
                id: taskId,
                title: title,
                notes: notes,
                kind: kind,
                status: .todo,
                priority: priority,
                manualProgress: 0,
                dueDate: dueDate,
                createdAt: now,
                updatedAt: now,
                completedAt: nil,
                trackedSeconds: 0,
                subtasks: createdSubs,
                profileId: profileId
            )
        }
    }

    public func updateTask(
        id: Int64,
        title: String,
        notes: String,
        kind: TaskKind,
        status: TaskStatus,
        priority: TaskPriority,
        manualProgress: Int,
        dueDate: Date?,
        profileId: UUID? = nil,
        now: Date = Date()
    ) {
        queue.sync {
            let clampedProgress = status == .done ? 100 : min(100, max(0, manualProgress))
            let completedAt: Date? = status == .done ? now : nil

            let sql = """
            UPDATE plan_tasks
            SET title = ?, notes = ?, kind = ?, status = ?, priority = ?, manual_progress = ?, due_date = ?, updated_at = ?, completed_at = COALESCE(?, CASE WHEN ? = 'done' THEN completed_at ELSE NULL END), profile_id = ?
            WHERE id = ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }

            bindText(stmt, 1, title)
            bindText(stmt, 2, notes)
            bindText(stmt, 3, kind.rawValue)
            bindText(stmt, 4, status.rawValue)
            sqlite3_bind_int(stmt, 5, Int32(priority.rawValue))
            sqlite3_bind_int(stmt, 6, Int32(clampedProgress))
            if let dueDate {
                sqlite3_bind_double(stmt, 7, dueDate.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 7)
            }
            sqlite3_bind_double(stmt, 8, now.timeIntervalSince1970)
            if let completedAt {
                sqlite3_bind_double(stmt, 9, completedAt.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 9)
            }
            bindText(stmt, 10, status.rawValue)
            bindOptionalText(stmt, 11, profileId?.uuidString)
            sqlite3_bind_int64(stmt, 12, id)
            sqlite3_step(stmt)
        }
    }

    public func setTaskProfile(id: Int64, profileId: UUID?, now: Date = Date()) {
        queue.sync {
            let sql = "UPDATE plan_tasks SET profile_id = ?, updated_at = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindOptionalText(stmt, 1, profileId?.uuidString)
            sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 3, id)
            sqlite3_step(stmt)
        }
    }

    public func setTaskStatus(id: Int64, status: TaskStatus, now: Date = Date()) {
        queue.sync {
            let sql = """
            UPDATE plan_tasks
            SET status = ?,
                manual_progress = CASE WHEN ? = 'done' THEN 100 WHEN ? = 'todo' AND manual_progress = 100 THEN 0 ELSE manual_progress END,
                updated_at = ?,
                completed_at = CASE WHEN ? = 'done' THEN COALESCE(completed_at, ?) ELSE NULL END
            WHERE id = ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, status.rawValue)
            bindText(stmt, 2, status.rawValue)
            bindText(stmt, 3, status.rawValue)
            sqlite3_bind_double(stmt, 4, now.timeIntervalSince1970)
            bindText(stmt, 5, status.rawValue)
            sqlite3_bind_double(stmt, 6, now.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 7, id)
            sqlite3_step(stmt)
        }
    }

    public func updateTaskProgress(id: Int64, progress: Int, now: Date = Date()) {
        queue.sync {
            let clamped = min(100, max(0, progress))
            let newStatus: TaskStatus = clamped >= 100 ? .done : (clamped > 0 ? .inProgress : .todo)
            let sql = """
            UPDATE plan_tasks
            SET manual_progress = ?,
                status = ?,
                updated_at = ?,
                completed_at = CASE WHEN ? = 'done' THEN COALESCE(completed_at, ?) ELSE NULL END
            WHERE id = ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(clamped))
            bindText(stmt, 2, newStatus.rawValue)
            sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970)
            bindText(stmt, 4, newStatus.rawValue)
            sqlite3_bind_double(stmt, 5, now.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 6, id)
            sqlite3_step(stmt)
        }
    }

    public func addTrackedTime(taskId: Int64, seconds: TimeInterval, now: Date = Date()) {
        guard seconds > 0 else { return }
        queue.sync {
            let sql = "UPDATE plan_tasks SET tracked_seconds = tracked_seconds + ?, updated_at = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, seconds)
            sqlite3_bind_double(stmt, 2, now.timeIntervalSince1970)
            sqlite3_bind_int64(stmt, 3, taskId)
            sqlite3_step(stmt)
        }
    }

    public func deleteTask(id: Int64) {
        queue.sync {
            var stmt1: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM task_subtasks WHERE task_id = ?;", -1, &stmt1, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt1, 1, id)
                sqlite3_step(stmt1)
                sqlite3_finalize(stmt1)
            }
            var stmt2: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM plan_tasks WHERE id = ?;", -1, &stmt2, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt2, 1, id)
                sqlite3_step(stmt2)
                sqlite3_finalize(stmt2)
            }
        }
    }

    @discardableResult
    public func addSubtask(taskId: Int64, title: String, profileId: UUID? = nil, now: Date = Date()) -> TaskSubtask {
        queue.sync {
            var maxOrder = 0
            var countStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(sort_order) + 1, 0) FROM task_subtasks WHERE task_id = ?;", -1, &countStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(countStmt, 1, taskId)
                if sqlite3_step(countStmt) == SQLITE_ROW {
                    maxOrder = Int(sqlite3_column_int(countStmt, 0))
                }
                sqlite3_finalize(countStmt)
            }
            let sub = insertSubtaskUnlocked(taskId: taskId, title: title, sortOrder: maxOrder, profileId: profileId, now: now)
            // If parent task was already done, reopen to inProgress because a new step was added
            var reopenStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE plan_tasks SET status = CASE WHEN status = 'done' THEN 'inProgress' ELSE status END, completed_at = CASE WHEN status = 'done' THEN NULL ELSE completed_at END, updated_at = ? WHERE id = ?;", -1, &reopenStmt, nil) == SQLITE_OK {
                sqlite3_bind_double(reopenStmt, 1, now.timeIntervalSince1970)
                sqlite3_bind_int64(reopenStmt, 2, taskId)
                sqlite3_step(reopenStmt)
                sqlite3_finalize(reopenStmt)
            }
            return sub
        }
    }

    public func setSubtaskProfile(id: Int64, profileId: UUID?) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE task_subtasks SET profile_id = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindOptionalText(stmt, 1, profileId?.uuidString)
                sqlite3_bind_int64(stmt, 2, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func toggleSubtask(id: Int64, now: Date = Date()) {
        queue.sync {
            var taskId: Int64?
            var currentCompleted = false
            var selStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT task_id, is_completed FROM task_subtasks WHERE id = ?;", -1, &selStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(selStmt, 1, id)
                if sqlite3_step(selStmt) == SQLITE_ROW {
                    taskId = sqlite3_column_int64(selStmt, 0)
                    currentCompleted = sqlite3_column_int(selStmt, 1) != 0
                }
                sqlite3_finalize(selStmt)
            }
            guard let parentId = taskId else { return }

            let nextCompleted = !currentCompleted
            var updStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE task_subtasks SET is_completed = ?, completed_at = ? WHERE id = ?;", -1, &updStmt, nil) == SQLITE_OK {
                sqlite3_bind_int(updStmt, 1, nextCompleted ? 1 : 0)
                if nextCompleted {
                    sqlite3_bind_double(updStmt, 2, now.timeIntervalSince1970)
                } else {
                    sqlite3_bind_null(updStmt, 2)
                }
                sqlite3_bind_int64(updStmt, 3, id)
                sqlite3_step(updStmt)
                sqlite3_finalize(updStmt)
            }

            // Sync parent status based on subtasks
            var total = 0
            var done = 0
            var aggStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT COUNT(*), COALESCE(SUM(is_completed), 0) FROM task_subtasks WHERE task_id = ?;", -1, &aggStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(aggStmt, 1, parentId)
                if sqlite3_step(aggStmt) == SQLITE_ROW {
                    total = Int(sqlite3_column_int(aggStmt, 0))
                    done = Int(sqlite3_column_int(aggStmt, 1))
                }
                sqlite3_finalize(aggStmt)
            }

            let nextStatus: TaskStatus
            if total > 0 && done == total {
                nextStatus = .done
            } else if done > 0 {
                nextStatus = .inProgress
            } else {
                nextStatus = .todo
            }

            var parentStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE plan_tasks SET status = ?, updated_at = ?, completed_at = CASE WHEN ? = 'done' THEN COALESCE(completed_at, ?) ELSE NULL END WHERE id = ?;", -1, &parentStmt, nil) == SQLITE_OK {
                bindText(parentStmt, 1, nextStatus.rawValue)
                sqlite3_bind_double(parentStmt, 2, now.timeIntervalSince1970)
                bindText(parentStmt, 3, nextStatus.rawValue)
                sqlite3_bind_double(parentStmt, 4, now.timeIntervalSince1970)
                sqlite3_bind_int64(parentStmt, 5, parentId)
                sqlite3_step(parentStmt)
                sqlite3_finalize(parentStmt)
            }
        }
    }

    public func deleteSubtask(id: Int64) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM task_subtasks WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt, 1, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func fetchTasks() -> [PlanTask] {
        queue.sync {
            var subtasksByTask: [Int64: [TaskSubtask]] = [:]
            var subStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT id, task_id, title, is_completed, created_at, completed_at, sort_order, profile_id FROM task_subtasks ORDER BY sort_order ASC, id ASC;", -1, &subStmt, nil) == SQLITE_OK {
                while sqlite3_step(subStmt) == SQLITE_ROW {
                    let id = sqlite3_column_int64(subStmt, 0)
                    let tid = sqlite3_column_int64(subStmt, 1)
                    let title = readText(subStmt, 2) ?? ""
                    let done = sqlite3_column_int(subStmt, 3) != 0
                    let created = Date(timeIntervalSince1970: sqlite3_column_double(subStmt, 4))
                    let completed: Date? = sqlite3_column_type(subStmt, 5) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(subStmt, 5))
                    let order = Int(sqlite3_column_int(subStmt, 6))
                    let subProfileId = readText(subStmt, 7).flatMap { UUID(uuidString: $0) }
                    subtasksByTask[tid, default: []].append(TaskSubtask(
                        id: id,
                        taskId: tid,
                        title: title,
                        isCompleted: done,
                        createdAt: created,
                        completedAt: completed,
                        sortOrder: order,
                        profileId: subProfileId
                    ))
                }
                sqlite3_finalize(subStmt)
            }

            let sql = """
            SELECT id, title, notes, kind, status, priority, manual_progress, due_date, created_at, updated_at, completed_at, tracked_seconds, profile_id
            FROM plan_tasks
            ORDER BY
                CASE WHEN status = 'done' THEN 1 ELSE 0 END ASC,
                CASE WHEN status = 'inProgress' THEN 0 ELSE 1 END ASC,
                priority DESC,
                updated_at DESC;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            var tasks: [PlanTask] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let title = readText(stmt, 1) ?? ""
                let notes = readText(stmt, 2) ?? ""
                let kind = TaskKind(rawValue: readText(stmt, 3) ?? "") ?? .quick
                let status = TaskStatus(rawValue: readText(stmt, 4) ?? "") ?? .todo
                let priority = TaskPriority(rawValue: Int(sqlite3_column_int(stmt, 5))) ?? .medium
                let manualProgress = Int(sqlite3_column_int(stmt, 6))
                let dueDate: Date? = sqlite3_column_type(stmt, 7) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
                let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
                let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))
                let completedAt: Date? = sqlite3_column_type(stmt, 10) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10))
                let tracked = sqlite3_column_double(stmt, 11)
                let profileId = readText(stmt, 12).flatMap { UUID(uuidString: $0) }

                tasks.append(PlanTask(
                    id: id,
                    title: title,
                    notes: notes,
                    kind: kind,
                    status: status,
                    priority: priority,
                    manualProgress: manualProgress,
                    dueDate: dueDate,
                    createdAt: createdAt,
                    updatedAt: updatedAt,
                    completedAt: completedAt,
                    trackedSeconds: tracked,
                    subtasks: subtasksByTask[id] ?? [],
                    profileId: profileId
                ))
            }
            return tasks
        }
    }

    public static func computeTaskStats(from tasks: [PlanTask], habits: [DailyHabit] = [], now: Date = Date()) -> TaskStatsSummary {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: now)
        let startOfWeek = cal.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday

        let openQuick = tasks.filter { $0.kind == .quick && !$0.isCompleted }.count
        let activeLongTerm = tasks.filter { $0.kind == .longTerm && !$0.isCompleted }
        let completedToday = tasks.filter { task in
            guard let completedAt = task.completedAt, task.isCompleted else { return false }
            return completedAt >= startOfToday
        }.count
        let completedWeek = tasks.filter { task in
            guard let completedAt = task.completedAt, task.isCompleted else { return false }
            return completedAt >= startOfWeek
        }.count

        let avgProgress: Int
        if activeLongTerm.isEmpty {
            avgProgress = 0
        } else {
            let sum = activeLongTerm.reduce(0) { $0 + $1.progressPercent }
            avgProgress = Int((Double(sum) / Double(activeLongTerm.count)).rounded())
        }

        let habitTotal = habits.count
        let habitDone = habits.filter(\.isCompletedToday).count

        return TaskStatsSummary(
            openQuickCount: openQuick,
            completedTodayCount: completedToday + habitDone,
            activeLongTermCount: activeLongTerm.count,
            completedThisWeekCount: completedWeek,
            averageLongTermProgress: avgProgress,
            dailyHabitTotalCount: habitTotal,
            dailyHabitCompletedTodayCount: habitDone
        )
    }

    // MARK: - Daily Habits (每日打卡任务)

    public static func dateKey(for date: Date) -> String {
        let df = DateFormatter()
        df.calendar = Calendar.current
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    @discardableResult
    public func createDailyHabit(
        title: String,
        notes: String = "",
        targetMinutes: Int = 60,
        profileId: UUID? = nil,
        now: Date = Date()
    ) -> DailyHabit {
        queue.sync {
            let sql = "INSERT INTO daily_habits (title, notes, target_minutes, created_at, is_archived, profile_id) VALUES (?, ?, ?, ?, 0, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                return DailyHabit(id: -1, title: title, notes: notes, targetMinutes: targetMinutes, createdAt: now, profileId: profileId)
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, title)
            bindText(stmt, 2, notes)
            sqlite3_bind_int(stmt, 3, Int32(max(0, targetMinutes)))
            sqlite3_bind_double(stmt, 4, now.timeIntervalSince1970)
            bindOptionalText(stmt, 5, profileId?.uuidString)
            sqlite3_step(stmt)
            let id = sqlite3_last_insert_rowid(db)
            return fetchDailyHabitUnlocked(id: id, referenceDate: now)
                ?? DailyHabit(id: id, title: title, notes: notes, targetMinutes: targetMinutes, createdAt: now, profileId: profileId)
        }
    }

    public func updateDailyHabit(id: Int64, title: String, notes: String, targetMinutes: Int, profileId: UUID? = nil) {
        queue.sync {
            let sql = "UPDATE daily_habits SET title = ?, notes = ?, target_minutes = ?, profile_id = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, title)
            bindText(stmt, 2, notes)
            sqlite3_bind_int(stmt, 3, Int32(max(0, targetMinutes)))
            bindOptionalText(stmt, 4, profileId?.uuidString)
            sqlite3_bind_int64(stmt, 5, id)
            sqlite3_step(stmt)
        }
    }

    public func setDailyHabitProfile(id: Int64, profileId: UUID?) {
        queue.sync {
            let sql = "UPDATE daily_habits SET profile_id = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindOptionalText(stmt, 1, profileId?.uuidString)
            sqlite3_bind_int64(stmt, 2, id)
            sqlite3_step(stmt)
        }
    }

    public func deleteDailyHabit(id: Int64) {
        queue.sync {
            var stmt1: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM daily_habit_logs WHERE habit_id = ?;", -1, &stmt1, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt1, 1, id)
                sqlite3_step(stmt1)
                sqlite3_finalize(stmt1)
            }
            var stmt2: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM daily_habits WHERE id = ?;", -1, &stmt2, nil) == SQLITE_OK {
                sqlite3_bind_int64(stmt2, 1, id)
                sqlite3_step(stmt2)
                sqlite3_finalize(stmt2)
            }
        }
    }

    @discardableResult
    public func toggleDailyHabitCheckIn(habitId: Int64, date: Date = Date()) -> Bool {
        queue.sync {
            let key = Self.dateKey(for: date)
            var existingCompleted = false
            var existingTracked: TimeInterval = 0
            var exists = false

            var sel: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT tracked_seconds, is_completed FROM daily_habit_logs WHERE habit_id = ? AND date_key = ?;", -1, &sel, nil) == SQLITE_OK {
                sqlite3_bind_int64(sel, 1, habitId)
                bindText(sel, 2, key)
                if sqlite3_step(sel) == SQLITE_ROW {
                    exists = true
                    existingTracked = sqlite3_column_double(sel, 0)
                    existingCompleted = sqlite3_column_int(sel, 1) != 0
                }
                sqlite3_finalize(sel)
            }

            let nextCompleted = !existingCompleted
            let sql: String
            if exists {
                sql = "UPDATE daily_habit_logs SET is_completed = ?, completed_at = ? WHERE habit_id = ? AND date_key = ?;"
                var upd: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &upd, nil) == SQLITE_OK {
                    sqlite3_bind_int(upd, 1, nextCompleted ? 1 : 0)
                    if nextCompleted {
                        sqlite3_bind_double(upd, 2, date.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(upd, 2)
                    }
                    sqlite3_bind_int64(upd, 3, habitId)
                    bindText(upd, 4, key)
                    sqlite3_step(upd)
                    sqlite3_finalize(upd)
                }
            } else {
                sql = "INSERT INTO daily_habit_logs (habit_id, date_key, tracked_seconds, is_completed, completed_at) VALUES (?, ?, ?, ?, ?);"
                var ins: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &ins, nil) == SQLITE_OK {
                    sqlite3_bind_int64(ins, 1, habitId)
                    bindText(ins, 2, key)
                    sqlite3_bind_double(ins, 3, existingTracked)
                    sqlite3_bind_int(ins, 4, nextCompleted ? 1 : 0)
                    if nextCompleted {
                        sqlite3_bind_double(ins, 5, date.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(ins, 5)
                    }
                    sqlite3_step(ins)
                    sqlite3_finalize(ins)
                }
            }
            return nextCompleted
        }
    }

    @discardableResult
    public func addDailyHabitTrackedTime(
        habitId: Int64,
        seconds: TimeInterval,
        date: Date = Date()
    ) -> (newlyCompleted: Bool, habit: DailyHabit?) {
        guard seconds > 0 else { return (false, nil) }
        return queue.sync {
            let key = Self.dateKey(for: date)
            var targetMinutes = 0
            var tStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT target_minutes FROM daily_habits WHERE id = ?;", -1, &tStmt, nil) == SQLITE_OK {
                sqlite3_bind_int64(tStmt, 1, habitId)
                if sqlite3_step(tStmt) == SQLITE_ROW {
                    targetMinutes = Int(sqlite3_column_int(tStmt, 0))
                }
                sqlite3_finalize(tStmt)
            }

            var prevTracked: TimeInterval = 0
            var prevCompleted = false
            var exists = false
            var sel: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT tracked_seconds, is_completed FROM daily_habit_logs WHERE habit_id = ? AND date_key = ?;", -1, &sel, nil) == SQLITE_OK {
                sqlite3_bind_int64(sel, 1, habitId)
                bindText(sel, 2, key)
                if sqlite3_step(sel) == SQLITE_ROW {
                    exists = true
                    prevTracked = sqlite3_column_double(sel, 0)
                    prevCompleted = sqlite3_column_int(sel, 1) != 0
                }
                sqlite3_finalize(sel)
            }

            let newTracked = prevTracked + seconds
            let reachedGoal = targetMinutes > 0 && newTracked >= TimeInterval(targetMinutes * 60)
            let nextCompleted = prevCompleted || reachedGoal
            let newlyCompleted = !prevCompleted && nextCompleted

            if exists {
                var upd: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE daily_habit_logs SET tracked_seconds = ?, is_completed = ?, completed_at = CASE WHEN ? = 1 THEN COALESCE(completed_at, ?) ELSE completed_at END WHERE habit_id = ? AND date_key = ?;", -1, &upd, nil) == SQLITE_OK {
                    sqlite3_bind_double(upd, 1, newTracked)
                    sqlite3_bind_int(upd, 2, nextCompleted ? 1 : 0)
                    sqlite3_bind_int(upd, 3, nextCompleted ? 1 : 0)
                    sqlite3_bind_double(upd, 4, date.timeIntervalSince1970)
                    sqlite3_bind_int64(upd, 5, habitId)
                    bindText(upd, 6, key)
                    sqlite3_step(upd)
                    sqlite3_finalize(upd)
                }
            } else {
                var ins: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT INTO daily_habit_logs (habit_id, date_key, tracked_seconds, is_completed, completed_at) VALUES (?, ?, ?, ?, ?);", -1, &ins, nil) == SQLITE_OK {
                    sqlite3_bind_int64(ins, 1, habitId)
                    bindText(ins, 2, key)
                    sqlite3_bind_double(ins, 3, newTracked)
                    sqlite3_bind_int(ins, 4, nextCompleted ? 1 : 0)
                    if nextCompleted {
                        sqlite3_bind_double(ins, 5, date.timeIntervalSince1970)
                    } else {
                        sqlite3_bind_null(ins, 5)
                    }
                    sqlite3_step(ins)
                    sqlite3_finalize(ins)
                }
            }

            let updated = fetchDailyHabitUnlocked(id: habitId, referenceDate: date)
            return (newlyCompleted, updated)
        }
    }

    public func fetchDailyHabits(referenceDate: Date = Date()) -> [DailyHabit] {
        queue.sync {
            let logsMap = fetchAllHabitLogsUnlocked()
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT id, title, notes, target_minutes, created_at, is_archived, profile_id FROM daily_habits WHERE is_archived = 0 ORDER BY id ASC;", -1, &stmt, nil) == SQLITE_OK else {
                return []
            }
            defer { sqlite3_finalize(stmt) }

            var results: [DailyHabit] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let title = readText(stmt, 1) ?? ""
                let notes = readText(stmt, 2) ?? ""
                let targetMinutes = Int(sqlite3_column_int(stmt, 3))
                let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
                let archived = sqlite3_column_int(stmt, 5) != 0
                let profileId = readText(stmt, 6).flatMap { UUID(uuidString: $0) }
                let logs = logsMap[id] ?? [:]
                results.append(buildDailyHabit(
                    id: id,
                    title: title,
                    notes: notes,
                    targetMinutes: targetMinutes,
                    createdAt: createdAt,
                    isArchived: archived,
                    profileId: profileId,
                    logs: logs,
                    referenceDate: referenceDate
                ))
            }
            return results
        }
    }

    private func fetchDailyHabitUnlocked(id: Int64, referenceDate: Date) -> DailyHabit? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, title, notes, target_minutes, created_at, is_archived, profile_id FROM daily_habits WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let title = readText(stmt, 1) ?? ""
        let notes = readText(stmt, 2) ?? ""
        let targetMinutes = Int(sqlite3_column_int(stmt, 3))
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        let archived = sqlite3_column_int(stmt, 5) != 0
        let profileId = readText(stmt, 6).flatMap { UUID(uuidString: $0) }
        let logs = fetchAllHabitLogsUnlocked()[id] ?? [:]
        return buildDailyHabit(
            id: id,
            title: title,
            notes: notes,
            targetMinutes: targetMinutes,
            createdAt: createdAt,
            isArchived: archived,
            profileId: profileId,
            logs: logs,
            referenceDate: referenceDate
        )
    }

    private struct HabitLogRow {
        let trackedSeconds: TimeInterval
        let isCompleted: Bool
    }

    private func fetchAllHabitLogsUnlocked() -> [Int64: [String: HabitLogRow]] {
        var map: [Int64: [String: HabitLogRow]] = [:]
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT habit_id, date_key, tracked_seconds, is_completed FROM daily_habit_logs;", -1, &stmt, nil) == SQLITE_OK else {
            return map
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let hid = sqlite3_column_int64(stmt, 0)
            let key = readText(stmt, 1) ?? ""
            let tracked = sqlite3_column_double(stmt, 2)
            let completed = sqlite3_column_int(stmt, 3) != 0
            map[hid, default: [:]][key] = HabitLogRow(trackedSeconds: tracked, isCompleted: completed)
        }
        return map
    }

    private func buildDailyHabit(
        id: Int64,
        title: String,
        notes: String,
        targetMinutes: Int,
        createdAt: Date,
        isArchived: Bool,
        profileId: UUID?,
        logs: [String: HabitLogRow],
        referenceDate: Date
    ) -> DailyHabit {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: referenceDate)
        let todayKey = Self.dateKey(for: todayStart)
        let todayRow = logs[todayKey]
        let todayTracked = todayRow?.trackedSeconds ?? 0
        let isDoneToday = todayRow?.isCompleted ?? false

        // Compute current streak (if today is done, count backwards from today; otherwise count backwards from yesterday)
        var streak = 0
        var offset = isDoneToday ? 0 : -1
        while true {
            guard let day = cal.date(byAdding: .day, value: offset, to: todayStart) else { break }
            let key = Self.dateKey(for: day)
            if logs[key]?.isCompleted == true {
                streak += 1
                offset -= 1
            } else {
                break
            }
        }

        let totalDone = logs.values.filter(\.isCompleted).count

        // Last 7 days (oldest -> today)
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]
        var recent: [DailyHabitDayStatus] = []
        for back in stride(from: 6, through: 0, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -back, to: todayStart) else { continue }
            let key = Self.dateKey(for: day)
            let row = logs[key]
            let wd = cal.component(.weekday, from: day) // 1 = Sunday
            let label = back == 0 ? "今" : weekdaySymbols[max(0, min(6, wd - 1))]
            recent.append(DailyHabitDayStatus(
                dateKey: key,
                shortLabel: label,
                trackedSeconds: row?.trackedSeconds ?? 0,
                isCompleted: row?.isCompleted ?? false
            ))
        }

        return DailyHabit(
            id: id,
            title: title,
            notes: notes,
            targetMinutes: targetMinutes,
            createdAt: createdAt,
            isArchived: isArchived,
            todayTrackedSeconds: todayTracked,
            isCompletedToday: isDoneToday,
            currentStreak: streak,
            totalCompletedDays: totalDone,
            recentDays: recent,
            profileId: profileId
        )
    }

    private func insertSubtaskUnlocked(taskId: Int64, title: String, sortOrder: Int, profileId: UUID? = nil, now: Date) -> TaskSubtask {
        let sql = "INSERT INTO task_subtasks (task_id, title, is_completed, created_at, completed_at, sort_order, profile_id) VALUES (?, ?, 0, ?, NULL, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            return TaskSubtask(id: -1, taskId: taskId, title: title, sortOrder: sortOrder, profileId: profileId)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, taskId)
        bindText(stmt, 2, title)
        sqlite3_bind_double(stmt, 3, now.timeIntervalSince1970)
        sqlite3_bind_int(stmt, 4, Int32(sortOrder))
        bindOptionalText(stmt, 5, profileId?.uuidString)
        sqlite3_step(stmt)
        let id = sqlite3_last_insert_rowid(db)
        return TaskSubtask(id: id, taskId: taskId, title: title, isCompleted: false, createdAt: now, completedAt: nil, sortOrder: sortOrder, profileId: profileId)
    }

    // MARK: - Alerts

    public func insertAlert(_ alert: SupervisionAlert) {
        queue.sync {
            let sql = """
            INSERT OR REPLACE INTO supervision_alerts
            (id, timestamp, kind, title, message, target_app, target_domain, distracted_seconds)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, alert.id.uuidString)
            sqlite3_bind_double(stmt, 2, alert.timestamp.timeIntervalSince1970)
            bindText(stmt, 3, alert.kind.rawValue)
            bindText(stmt, 4, alert.title)
            bindText(stmt, 5, alert.message)
            bindText(stmt, 6, alert.targetApp)
            bindOptionalText(stmt, 7, alert.targetDomain)
            sqlite3_bind_double(stmt, 8, alert.distractedSeconds)
            sqlite3_step(stmt)
        }
    }

    public func fetchRecentAlerts(limit: Int = 50) -> [SupervisionAlert] {
        queue.sync {
            let sql = """
            SELECT id, timestamp, kind, title, message, target_app, target_domain, distracted_seconds
            FROM supervision_alerts
            ORDER BY timestamp DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))

            var out: [SupervisionAlert] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = UUID(uuidString: readText(stmt, 0) ?? "") ?? UUID()
                let ts = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
                let kind = SupervisionAlertKind(rawValue: readText(stmt, 2) ?? "") ?? .gentleNudge
                let title = readText(stmt, 3) ?? ""
                let msg = readText(stmt, 4) ?? ""
                let app = readText(stmt, 5) ?? ""
                let domain = readText(stmt, 6)
                let dist = sqlite3_column_double(stmt, 7)
                out.append(SupervisionAlert(
                    id: id,
                    timestamp: ts,
                    kind: kind,
                    title: title,
                    message: msg,
                    targetApp: app,
                    targetDomain: domain,
                    distractedSeconds: dist
                ))
            }
            return out
        }
    }

    public func clearAllData() {
        queue.sync {
            _ = sqlite3_exec(db, "DELETE FROM activity_segments; DELETE FROM focus_sessions; DELETE FROM supervision_alerts;", nil, nil, nil)
        }
    }

    // MARK: - Helpers

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        sqlite3_bind_text(stmt, idx, (value as NSString).utf8String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func bindOptionalText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            bindText(stmt, idx, value)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func readText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: cStr)
    }
}
