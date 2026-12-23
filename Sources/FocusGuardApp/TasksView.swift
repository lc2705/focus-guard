import FocusGuardCore
import SwiftUI

private enum TaskListFilter: String, CaseIterable, Identifiable {
    case active = "待办"
    case completed = "已完成"
    case all = "全部"

    var id: String { rawValue }
}

private enum LongTermTaskFilter: String, CaseIterable, Identifiable {
    case open = "未完成"
    case todo = "待办"
    case inProgress = "进行中"
    case completed = "已完成"
    case all = "全部"

    var id: String { rawValue }
}

struct TasksTabView: View {
    @ObservedObject var controller: AppController

    @State private var quickTitle: String = ""
    @State private var quickPriority: TaskPriority = .medium
    @State private var quickProfileId: UUID? = nil
    @State private var quickFilter: TaskListFilter = .active

    @State private var longTermFilter: LongTermTaskFilter = .open
    @State private var showAllLongTermResults = false
    @State private var showCreateLongTermSheet = false
    @State private var showCreateHabitSheet = false
    @State private var editingTask: PlanTask?
    @State private var editingHabit: DailyHabit?

    private var filteredQuickTasks: [PlanTask] {
        controller.quickTasks.filter { task in
            switch quickFilter {
            case .active: return !task.isCompleted
            case .completed: return task.isCompleted
            case .all: return true
            }
        }
    }

    private var filteredLongTermTasks: [PlanTask] {
        controller.longTermTasks.filter { task in
            switch longTermFilter {
            case .open: return !task.isCompleted
            case .todo: return task.status == .todo
            case .inProgress: return task.status == .inProgress
            case .completed: return task.isCompleted
            case .all: return true
            }
        }
    }

    private var displayedLongTermTasks: [PlanTask] {
        let shouldCap = (longTermFilter == .completed || longTermFilter == .all) && !showAllLongTermResults
        if shouldCap && filteredLongTermTasks.count > 20 {
            return Array(filteredLongTermTasks.prefix(20))
        }
        return filteredLongTermTasks
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                headerBar
                if controller.activeSession != nil {
                    UnifiedFocusLauncherBar(controller: controller)
                }
                quickTasksCompactSection
                twoColumnWorkspace
            }
            .padding(28)
        }
        .sheet(isPresented: $showCreateHabitSheet) {
            DailyHabitEditorSheet(mode: .create, profiles: controller.focusProfiles) { title, notes, targetMinutes, profileId in
                controller.addDailyHabit(title: title, notes: notes, targetMinutes: targetMinutes, profileId: profileId)
            }
        }
        .sheet(item: $editingHabit) { habit in
            DailyHabitEditorSheet(mode: .edit(habit), profiles: controller.focusProfiles) { title, notes, targetMinutes, profileId in
                controller.updateDailyHabit(id: habit.id, title: title, notes: notes, targetMinutes: targetMinutes, profileId: profileId)
            }
        }
        .sheet(isPresented: $showCreateLongTermSheet) {
            TaskEditorSheet(mode: .createLongTerm, profiles: controller.focusProfiles) { title, notes, priority, dueDate, _, _, initialSubtasks, profileId in
                controller.addLongTermTask(
                    title: title,
                    notes: notes,
                    priority: priority,
                    dueDate: dueDate,
                    initialSubtasks: initialSubtasks,
                    profileId: profileId
                )
            }
        }
        .sheet(item: $editingTask) { task in
            TaskEditorSheet(mode: .edit(task), profiles: controller.focusProfiles) { title, notes, priority, dueDate, status, manualProgress, _, profileId in
                controller.updateTask(
                    id: task.id,
                    title: title,
                    notes: notes,
                    kind: task.kind,
                    status: status,
                    priority: priority,
                    manualProgress: manualProgress,
                    dueDate: dueDate,
                    profileId: profileId
                )
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("任务规划")
                    .font(.system(size: 24, weight: .semibold))
                Text("今日打卡 \(controller.taskStats.dailyHabitCompletedTodayCount)/\(controller.taskStats.dailyHabitTotalCount) · 顺手待办 \(controller.taskStats.openQuickCount) · 长期跟进 \(controller.taskStats.activeLongTermCount)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    showCreateHabitSheet = true
                } label: {
                    Label("新建每日任务", systemImage: "flame")
                }
                .buttonStyle(.bordered)

                Button {
                    showCreateLongTermSheet = true
                } label: {
                    Label("新建长期目标", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(FGTheme.accent)
            }
        }
    }

    // MARK: - Top Compact Strip: Quick Tasks

    private var quickTasksCompactSection: some View {
        FGCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("顺手任务")
                        .font(.system(size: 13.5, weight: .semibold))
                        .fixedSize()

                    TextField("随手记下一件小事，回车添加…", text: $quickTitle)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 12.5))
                        .onSubmit { submitQuickTask() }

                    Picker("", selection: $quickPriority) {
                        ForEach(TaskPriority.allCases) { p in
                            Text("优先·\(p.displayName)").tag(p)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 78)

                    Picker("", selection: $quickProfileId) {
                        Text("不绑场景").tag(UUID?.none)
                        ForEach(controller.focusProfiles) { p in
                            Text(p.name).tag(UUID?.some(p.id))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 118)

                    Button {
                        submitQuickTask()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(quickTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Divider().frame(height: 16).opacity(0.5)

                    Picker("", selection: $quickFilter) {
                        ForEach(TaskListFilter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 148)
                }

                if filteredQuickTasks.isEmpty {
                    Text(quickFilter == .active ? "暂无待办顺手任务" : "暂无记录")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 10)], spacing: 6) {
                        ForEach(filteredQuickTasks) { task in
                            QuickTaskRow(
                                task: task,
                                boundProfile: controller.profile(for: task.profileId),
                                allProfiles: controller.focusProfiles,
                                isFocusingNow: controller.activeSession?.taskId == task.id,
                                onToggleComplete: { controller.toggleTaskCompleted(task) },
                                onStartFocus: { mins in controller.startFocusForTask(task, plannedMinutes: mins) },
                                onBindProfile: { pid in controller.setTaskProfile(id: task.id, profileId: pid) },
                                onPromote: { controller.promoteQuickTaskToLongTerm(task) },
                                onEdit: { editingTask = task },
                                onDelete: { controller.deleteTask(id: task.id) }
                            )
                            .padding(.horizontal, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(FGTheme.subtleFill)
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Two-Column Daily Habits & Long-Term Workspace

    private var twoColumnWorkspace: some View {
        HStack(alignment: .top, spacing: 20) {
            dailyHabitsColumn
                .frame(minWidth: 310, maxWidth: 370, alignment: .top)

            longTermTasksColumn
                .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private var dailyHabitsColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("每日打卡")
                    .font(.system(size: 14, weight: .semibold))
                Text("达标自动打卡")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    showCreateHabitSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("新建每日任务")
            }

            if controller.dailyHabits.isEmpty {
                FGCard(padding: 20) {
                    VStack(spacing: 10) {
                        FGEmptyState(
                            icon: "flame",
                            title: "暂无每日打卡",
                            subtitle: "例如「每天学习 LLM 60 分钟」，专注达标即自动打卡并记录连续天数。"
                        )
                        Button("新建每日任务") {
                            showCreateHabitSheet = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(controller.dailyHabits) { habit in
                        DailyHabitCard(
                            habit: habit,
                            boundProfile: controller.profile(for: habit.profileId),
                            allProfiles: controller.focusProfiles,
                            isFocusingNow: controller.activeSession?.habitId == habit.id,
                            onToggleCheckIn: { controller.toggleDailyHabitCheckIn(id: habit.id) },
                            onStartFocus: { mins in controller.startFocusForDailyHabit(habit, plannedMinutes: mins) },
                            onAddManualMinutes: { mins in controller.addManualHabitMinutes(id: habit.id, minutes: mins) },
                            onBindProfile: { pid in controller.setDailyHabitProfile(id: habit.id, profileId: pid) },
                            onEdit: { editingHabit = habit },
                            onDelete: { controller.deleteDailyHabit(id: habit.id) }
                        )
                    }
                }
            }
        }
    }

    private var longTermTasksColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("长期目标")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("", selection: $longTermFilter) {
                    ForEach(LongTermTaskFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 248)
                .onChange(of: longTermFilter) { _, _ in
                    showAllLongTermResults = false
                }
            }

            if filteredLongTermTasks.isEmpty {
                FGCard(padding: 20) {
                    VStack(spacing: 10) {
                        FGEmptyState(
                            icon: "flag",
                            title: emptyLongTermTitle,
                            subtitle: (longTermFilter == .open || longTermFilter == .todo) ? "把跨多天的大目标拆解成具体步骤，持续推进。" : ""
                        )
                        if longTermFilter == .open || longTermFilter == .todo {
                            Button("新建长期目标") {
                                showCreateLongTermSheet = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(displayedLongTermTasks) { task in
                        LongTermTaskCard(
                            task: task,
                            boundProfile: controller.profile(for: task.profileId),
                            allProfiles: controller.focusProfiles,
                            isFocusingNow: controller.activeSession?.taskId == task.id,
                            onStartFocus: { sub, mins, autoNext in
                                controller.startFocusForTask(task, subtask: sub, plannedMinutes: mins, autoPickNextSubtask: autoNext)
                            },
                            onToggleSubtask: { subId in
                                controller.toggleSubtask(id: subId)
                            },
                            onAddSubtask: { title, profileId in
                                controller.addSubtask(taskId: task.id, title: title, profileId: profileId)
                            },
                            onBindSubtaskProfile: { subId, profileId in
                                controller.setSubtaskProfile(id: subId, profileId: profileId)
                            },
                            onDeleteSubtask: { subId in
                                controller.deleteSubtask(id: subId)
                            },
                            onUpdateManualProgress: { pct in
                                controller.updateTaskProgress(id: task.id, progress: pct)
                            },
                            onBindProfile: { pid in
                                controller.setTaskProfile(id: task.id, profileId: pid)
                            },
                            onToggleComplete: {
                                controller.toggleTaskCompleted(task)
                            },
                            onEdit: {
                                editingTask = task
                            },
                            onDelete: {
                                controller.deleteTask(id: task.id)
                            }
                        )
                    }

                    if displayedLongTermTasks.count < filteredLongTermTasks.count {
                        Button("展开剩余 \(filteredLongTermTasks.count - displayedLongTermTasks.count) 条记录") {
                            showAllLongTermResults = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    private var emptyLongTermTitle: String {
        switch longTermFilter {
        case .open: return "暂无未完成的长期目标"
        case .todo: return "暂无待办长期目标"
        case .inProgress: return "暂无进行中的长期目标"
        case .completed: return "暂无已完成的长期目标"
        case .all: return "暂无长期目标"
        }
    }

    private func submitQuickTask() {
        let trimmed = quickTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        controller.addQuickTask(title: trimmed, priority: quickPriority, profileId: quickProfileId)
        quickTitle = ""
    }
}

// MARK: - Daily Habit Card

private struct DailyHabitCard: View {
    let habit: DailyHabit
    let boundProfile: FocusProfile?
    let allProfiles: [FocusProfile]
    let isFocusingNow: Bool
    let onToggleCheckIn: () -> Void
    let onStartFocus: (Int?) -> Void
    let onAddManualMinutes: (Int) -> Void
    let onBindProfile: (UUID?) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        FGCard(padding: 16, highlightColor: isFocusingNow ? FGTheme.focus : nil) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    Button(action: onToggleCheckIn) {
                        ZStack {
                            FGRingProgress(
                                progress: Double(habit.todayProgressPercent) / 100.0,
                                color: habit.isCompletedToday ? FGTheme.focus : FGTheme.habit,
                                size: 36,
                                lineWidth: 3.2
                            )
                            if habit.isCompletedToday {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(FGTheme.focus)
                            } else {
                                Text("\(habit.todayProgressPercent)%")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .help(habit.isCompletedToday ? "取消今日打卡" : "手动打卡")

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(habit.title)
                                .font(.system(size: 14, weight: .semibold))
                                .lineLimit(1)
                            if isFocusingNow {
                                FGStatusBadge(text: "专注中", color: FGTheme.focus)
                            }
                        }
                        HStack(spacing: 6) {
                            if habit.targetMinutes > 0 {
                                Text("今日 \(DurationFormatter.format(habit.todayTrackedSeconds)) / \(habit.targetMinutes)m")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(habit.isCompletedToday ? "今日已完成打卡" : "今日待打卡")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            if let boundProfile {
                                Text("· \(boundProfile.name)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Menu {
                        Menu("绑定专注场景") {
                            Button {
                                onBindProfile(nil)
                            } label: {
                                if boundProfile == nil {
                                    Label("不绑定（跟随当前）", systemImage: "checkmark")
                                } else {
                                    Text("不绑定（跟随当前）")
                                }
                            }
                            Divider()
                            ForEach(allProfiles) { p in
                                Button {
                                    onBindProfile(p.id)
                                } label: {
                                    if boundProfile?.id == p.id {
                                        Label(p.name, systemImage: "checkmark")
                                    } else {
                                        Text(p.name)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("补录 +15 分钟") { onAddManualMinutes(15) }
                        Button("补录 +30 分钟") { onAddManualMinutes(30) }
                        Button(habit.isCompletedToday ? "取消今日打卡" : "手动打卡完成") { onToggleCheckIn() }
                        Divider()
                        Button("编辑") { onEdit() }
                        Button("删除", role: .destructive) { onDelete() }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.tertiary)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 20)
                }

                // 7-day minimal dot strip + Streak + Focus CTA
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        ForEach(habit.recentDays) { day in
                            VStack(spacing: 3) {
                                Circle()
                                    .fill(day.isCompleted ? FGTheme.focus : (day.trackedSeconds > 0 ? FGTheme.habit.opacity(0.45) : Color.primary.opacity(0.09)))
                                    .frame(width: 8, height: 8)
                                Text(day.shortLabel)
                                    .font(.system(size: 9))
                                    .foregroundStyle(day.shortLabel == "今" ? .primary : .tertiary)
                            }
                            .help("\(day.dateKey) · \(DurationFormatter.format(day.trackedSeconds))")
                        }
                    }

                    Spacer()

                    Text("连续 \(habit.currentStreak) 天")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(habit.currentStreak > 0 ? .primary : .tertiary)

                    Menu {
                        if habit.targetMinutes > 0 && habit.remainingMinutesToday > 0 {
                            Button("专注剩余 \(habit.remainingMinutesToday) 分钟") {
                                onStartFocus(habit.remainingMinutesToday)
                            }
                        }
                        Button("专注 25 分钟") { onStartFocus(25) }
                        Button("专注 45 分钟") { onStartFocus(45) }
                        Button("专注 60 分钟") { onStartFocus(60) }
                        Button("不限时专注") { onStartFocus(nil) }
                    } label: {
                        Label("专注", systemImage: "play.fill")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Quick Task Row

private struct QuickTaskRow: View {
    let task: PlanTask
    let boundProfile: FocusProfile?
    let allProfiles: [FocusProfile]
    let isFocusingNow: Bool
    let onToggleComplete: () -> Void
    let onStartFocus: (Int?) -> Void
    let onBindProfile: (UUID?) -> Void
    let onPromote: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleComplete) {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(task.isCompleted ? FGTheme.focus : FGTheme.color(for: task.priority))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .font(.system(size: 13))
                        .strikethrough(task.isCompleted)
                        .foregroundStyle(task.isCompleted ? .tertiary : .primary)
                        .lineLimit(2)
                    if isFocusingNow {
                        FGStatusBadge(text: "专注中", color: FGTheme.focus)
                    }
                }
                HStack(spacing: 6) {
                    if let boundProfile {
                        Text(boundProfile.name)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    if task.trackedSeconds >= 5 {
                        Text("已专注 \(DurationFormatter.format(task.trackedSeconds))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: 4)

            if !task.isCompleted {
                Menu {
                    Button("专注 15 分钟") { onStartFocus(15) }
                    Button("专注 25 分钟") { onStartFocus(25) }
                    Button("专注 45 分钟") { onStartFocus(45) }
                    Button("专注 60 分钟") { onStartFocus(60) }
                    Button("不限时专注") { onStartFocus(nil) }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5))
                }
                .menuStyle(.borderedButton)
                .controlSize(.mini)
                .help("选择时长并开始专注（自动切换绑定场景）")
            }

            Menu {
                Menu("绑定专注场景") {
                    Button {
                        onBindProfile(nil)
                    } label: {
                        if boundProfile == nil {
                            Label("不绑定（跟随当前）", systemImage: "checkmark")
                        } else {
                            Text("不绑定（跟随当前）")
                        }
                    }
                    Divider()
                    ForEach(allProfiles) { p in
                        Button {
                            onBindProfile(p.id)
                        } label: {
                            if boundProfile?.id == p.id {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.name)
                            }
                        }
                    }
                }
                Divider()
                Button("转为长期目标") { onPromote() }
                Button("编辑") { onEdit() }
                Divider()
                Button("删除", role: .destructive) { onDelete() }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.tertiary)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 20)
        }
        .padding(.vertical, 7)
    }
}

// MARK: - Long-Term Task Card

private struct LongTermTaskCard: View {
    let task: PlanTask
    let boundProfile: FocusProfile?
    let allProfiles: [FocusProfile]
    let isFocusingNow: Bool
    let onStartFocus: (TaskSubtask?, Int?, Bool) -> Void
    let onToggleSubtask: (Int64) -> Void
    let onAddSubtask: (String, UUID?) -> Void
    let onBindSubtaskProfile: (Int64, UUID?) -> Void
    let onDeleteSubtask: (Int64) -> Void
    let onUpdateManualProgress: (Int) -> Void
    let onBindProfile: (UUID?) -> Void
    let onToggleComplete: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var newSubtaskTitle: String = ""
    @State private var newSubtaskProfileId: UUID? = nil
    @State private var sliderValue: Double = 0

    var body: some View {
        FGCard(padding: 18, highlightColor: isFocusingNow ? FGTheme.focus : nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Button(action: onToggleComplete) {
                        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18))
                            .foregroundStyle(task.isCompleted ? FGTheme.focus : FGTheme.color(for: task.status))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 1)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(task.title)
                                .font(.system(size: 14.5, weight: .semibold))
                                .strikethrough(task.isCompleted)
                                .foregroundStyle(task.isCompleted ? .secondary : .primary)

                            FGStatusBadge(
                                text: task.status.displayName,
                                color: FGTheme.color(for: task.status),
                                showDot: false
                            )

                            if let boundProfile {
                                FGStatusBadge(
                                    text: boundProfile.name,
                                    color: FGTheme.neutral,
                                    showDot: false
                                )
                            }

                            if isFocusingNow {
                                FGStatusBadge(text: "专注中", color: FGTheme.focus)
                            }
                        }

                        HStack(spacing: 12) {
                            if let due = task.dueDate {
                                Text(dueDateLabel(due, isCompleted: task.isCompleted))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(task.isOverdue ? FGTheme.danger : .secondary)
                            }
                            if task.trackedSeconds >= 5 {
                                Text("已专注 \(DurationFormatter.format(task.trackedSeconds))")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if !task.subtasks.isEmpty {
                                Text("步骤 \(task.completedSubtaskCount)/\(task.subtasks.count)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        if !task.notes.isEmpty {
                            Text(task.notes)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        if !task.isCompleted {
                            Menu {
                                if let next = task.nextPendingSubtask {
                                    Section("推进下一步：\(next.title)") {
                                        Button("专注 15 分钟") { onStartFocus(next, 15, true) }
                                        Button("专注 25 分钟") { onStartFocus(next, 25, true) }
                                        Button("专注 45 分钟") { onStartFocus(next, 45, true) }
                                        Button("专注 60 分钟") { onStartFocus(next, 60, true) }
                                        Button("不限时专注") { onStartFocus(next, nil, true) }
                                    }
                                    Divider()
                                    Menu("专注整个主任务（不指定步骤）") {
                                        Button("25 分钟") { onStartFocus(nil, 25, false) }
                                        Button("45 分钟") { onStartFocus(nil, 45, false) }
                                        Button("60 分钟") { onStartFocus(nil, 60, false) }
                                        Button("不限时") { onStartFocus(nil, nil, false) }
                                    }
                                } else {
                                    Button("专注 15 分钟") { onStartFocus(nil, 15, false) }
                                    Button("专注 25 分钟") { onStartFocus(nil, 25, false) }
                                    Button("专注 45 分钟") { onStartFocus(nil, 45, false) }
                                    Button("专注 60 分钟") { onStartFocus(nil, 60, false) }
                                    Button("不限时专注") { onStartFocus(nil, nil, false) }
                                }
                            } label: {
                                Label(task.nextPendingSubtask != nil ? "推进下一步" : "专注", systemImage: "play.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .menuStyle(.borderedButton)
                            .controlSize(.small)
                        }

                        Menu {
                            Menu("绑定专注场景") {
                                Button {
                                    onBindProfile(nil)
                                } label: {
                                    if boundProfile == nil {
                                        Label("不绑定（跟随当前）", systemImage: "checkmark")
                                    } else {
                                        Text("不绑定（跟随当前）")
                                    }
                                }
                                Divider()
                                ForEach(allProfiles) { p in
                                    Button {
                                        onBindProfile(p.id)
                                    } label: {
                                        if boundProfile?.id == p.id {
                                            Label(p.name, systemImage: "checkmark")
                                        } else {
                                            Text(p.name)
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("编辑详情") { onEdit() }
                            Button(task.isCompleted ? "重新打开" : "标记完成") { onToggleComplete() }
                            Divider()
                            Button("删除", role: .destructive) { onDelete() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(.tertiary)
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 22)
                    }
                }

                // Refined Thin Progress Bar
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.07))
                                    .frame(height: 5)
                                Capsule()
                                    .fill(task.progressPercent >= 100 ? FGTheme.focus : FGTheme.accent)
                                    .frame(width: max(0, geo.size.width * CGFloat(task.progressPercent) / 100.0), height: 5)
                                    .animation(.easeOut(duration: 0.25), value: task.progressPercent)
                            }
                        }
                        .frame(height: 5)

                        Text("\(task.progressPercent)%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }

                    if task.subtasks.isEmpty && !task.isCompleted {
                        HStack(spacing: 8) {
                            Text("调整进度")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                            Slider(value: $sliderValue, in: 0...100, step: 5) { editing in
                                if !editing {
                                    onUpdateManualProgress(Int(sliderValue))
                                }
                            }
                            .controlSize(.mini)
                        }
                        .onAppear { sliderValue = Double(task.manualProgress) }
                        .onChange(of: task.manualProgress) { _, newVal in sliderValue = Double(newVal) }
                    }
                }

                // Subtasks Checklist
                if !task.subtasks.isEmpty || !task.isCompleted {
                    Divider().opacity(0.45)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(task.subtasks) { sub in
                            SubtaskRowView(
                                sub: sub,
                                isNextAction: task.nextPendingSubtask?.id == sub.id && !task.isCompleted,
                                isParentCompleted: task.isCompleted,
                                ownProfile: allProfiles.first(where: { $0.id == sub.profileId }),
                                parentProfile: boundProfile,
                                allProfiles: allProfiles,
                                onToggle: { onToggleSubtask(sub.id) },
                                onStartFocus: { mins in onStartFocus(sub, mins, false) },
                                onBindProfile: { pid in onBindSubtaskProfile(sub.id, pid) },
                                onDelete: { onDeleteSubtask(sub.id) }
                            )
                        }

                        if !task.isCompleted {
                            HStack(spacing: 7) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                TextField("添加拆解步骤，回车保存…", text: $newSubtaskTitle)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .onSubmit {
                                        let t = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                                        guard !t.isEmpty else { return }
                                        onAddSubtask(t, newSubtaskProfileId)
                                        newSubtaskTitle = ""
                                        newSubtaskProfileId = nil
                                    }

                                Menu {
                                    Button {
                                        newSubtaskProfileId = nil
                                    } label: {
                                        if newSubtaskProfileId == nil {
                                            Label("跟随主任务场景", systemImage: "checkmark")
                                        } else {
                                            Text("跟随主任务场景")
                                        }
                                    }
                                    Divider()
                                    ForEach(allProfiles) { p in
                                        Button {
                                            newSubtaskProfileId = p.id
                                        } label: {
                                            if newSubtaskProfileId == p.id {
                                                Label(p.name, systemImage: "checkmark")
                                            } else {
                                                Text(p.name)
                                            }
                                        }
                                    }
                                } label: {
                                    if let chosen = allProfiles.first(where: { $0.id == newSubtaskProfileId }) {
                                        Text(chosen.name)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(FGTheme.accent)
                                    } else {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .menuStyle(.borderlessButton)
                                .menuIndicator(.hidden)
                                .fixedSize()
                                .help("可选：为此步骤单独指定专注场景（默认跟随主任务）")
                            }
                            .padding(.top, 2)
                        }
                    }
                }
            }
        }
    }
}

private struct SubtaskRowView: View {
    let sub: TaskSubtask
    let isNextAction: Bool
    let isParentCompleted: Bool
    let ownProfile: FocusProfile?
    let parentProfile: FocusProfile?
    let allProfiles: [FocusProfile]
    let onToggle: () -> Void
    let onStartFocus: (Int?) -> Void
    let onBindProfile: (UUID?) -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: sub.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5))
                    .foregroundStyle(sub.isCompleted ? FGTheme.focus : Color.secondary.opacity(0.45))
            }
            .buttonStyle(.plain)

            Text(sub.title)
                .font(.system(size: 12.5, weight: isNextAction ? .medium : .regular))
                .strikethrough(sub.isCompleted)
                .foregroundStyle(sub.isCompleted ? .tertiary : .primary)

            // Scene override pill (shown cleanly when overridden, or subtle icon on hover)
            if !sub.isCompleted && !isParentCompleted {
                Menu {
                    Button {
                        onBindProfile(nil)
                    } label: {
                        let parentLabel = parentProfile.map { "跟随主任务（\($0.name)）" } ?? "跟随主任务（不绑定）"
                        if ownProfile == nil {
                            Label(parentLabel, systemImage: "checkmark")
                        } else {
                            Text(parentLabel)
                        }
                    }
                    Divider()
                    ForEach(allProfiles) { p in
                        Button {
                            onBindProfile(p.id)
                        } label: {
                            if ownProfile?.id == p.id {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.name)
                            }
                        }
                    }
                } label: {
                    if let ownProfile {
                        Text(ownProfile.name)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(FGTheme.subtleFill))
                    } else if isHovered {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("为此子步骤单独绑定专注场景（覆盖主任务默认场景）")
            }

            Spacer()

            if !sub.isCompleted && !isParentCompleted {
                Menu {
                    Button("专注 15 分钟") { onStartFocus(15) }
                    Button("专注 25 分钟") { onStartFocus(25) }
                    Button("专注 45 分钟") { onStartFocus(45) }
                    Button("专注 60 分钟") { onStartFocus(60) }
                    Button("不限时专注") { onStartFocus(nil) }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9))
                }
                .menuStyle(.borderedButton)
                .controlSize(.mini)
                .help("选择时长并专注此步骤")
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.quaternary)
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1 : 0.45)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Sheets

private struct DailyHabitEditorSheet: View {
    enum Mode {
        case create
        case edit(DailyHabit)
    }

    let mode: Mode
    let profiles: [FocusProfile]
    let onSave: (String, String, Int, UUID?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var targetMinutes: Int = 60
    @State private var profileId: UUID? = nil

    private let presets: [(String, Int)] = [
        ("30 分钟", 30),
        ("60 分钟", 60),
        ("90 分钟", 90),
        ("仅打卡", 0)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(sheetTitle)
                .font(.system(size: 18, weight: .semibold))

            Form {
                TextField("任务名称（如：学习 LLM / 英语阅读）", text: $title)

                Picker("绑定专注场景", selection: $profileId) {
                    Text("不绑定（跟随当前场景）").tag(UUID?.none)
                    ForEach(profiles) { p in
                        Text("\(p.name)（\(p.policy.displayName)）").tag(UUID?.some(p.id))
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        ForEach(presets, id: \.1) { label, mins in
                            Button(label) { targetMinutes = mins }
                                .buttonStyle(.bordered)
                                .tint(targetMinutes == mins ? FGTheme.accent : .secondary)
                                .controlSize(.small)
                        }
                    }
                    Stepper(
                        targetMinutes == 0 ? "不限时长（手动打卡）" : "每日目标：\(targetMinutes) 分钟",
                        value: $targetMinutes,
                        in: 0...480,
                        step: 10
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("备注（可选）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .frame(height: 68)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(FGTheme.hairline))
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    onSave(title, notes, targetMinutes, profileId)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(FGTheme.accent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460, height: 390)
        .onAppear {
            if case .edit(let h) = mode {
                title = h.title
                notes = h.notes
                targetMinutes = h.targetMinutes
                profileId = h.profileId
            }
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .create: return "新建每日任务"
        case .edit: return "编辑每日任务"
        }
    }
}

private struct TaskEditorSheet: View {
    enum Mode {
        case createLongTerm
        case edit(PlanTask)
    }

    let mode: Mode
    let profiles: [FocusProfile]
    let onSave: (String, String, TaskPriority, Date?, TaskStatus, Int, [String], UUID?) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var title: String = ""
    @State private var notes: String = ""
    @State private var priority: TaskPriority = .medium
    @State private var profileId: UUID? = nil
    @State private var hasDueDate: Bool = false
    @State private var dueDate: Date = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    @State private var status: TaskStatus = .todo
    @State private var manualProgress: Double = 0
    @State private var initialSubtasksText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(sheetTitle)
                .font(.system(size: 18, weight: .semibold))

            Form {
                TextField("目标名称", text: $title)

                Picker("绑定专注场景", selection: $profileId) {
                    Text("不绑定（跟随当前场景）").tag(UUID?.none)
                    ForEach(profiles) { p in
                        Text("\(p.name)（\(p.policy.displayName)）").tag(UUID?.some(p.id))
                    }
                }

                Picker("优先级", selection: $priority) {
                    ForEach(TaskPriority.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }

                if case .edit(let existing) = mode {
                    Picker("状态", selection: $status) {
                        ForEach(TaskStatus.allCases) { s in
                            Text(s.displayName).tag(s)
                        }
                    }
                    if existing.kind == .longTerm && existing.subtasks.isEmpty {
                        HStack {
                            Text("进度 \(Int(manualProgress))%")
                            Slider(value: $manualProgress, in: 0...100, step: 5)
                        }
                    }
                }

                Toggle("设置截止日期", isOn: $hasDueDate)
                if hasDueDate {
                    DatePicker("目标日期", selection: $dueDate, displayedComponents: .date)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("备注（可选）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .frame(height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(FGTheme.hairline))
                }

                if case .createLongTerm = mode {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("步骤拆解（每行一项，可选）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $initialSubtasksText)
                            .frame(height: 82)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(FGTheme.hairline))
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let steps = initialSubtasksText
                        .split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    onSave(
                        title,
                        notes,
                        priority,
                        hasDueDate ? dueDate : nil,
                        status,
                        Int(manualProgress),
                        steps,
                        profileId
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(FGTheme.accent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 490, height: 520)
        .onAppear {
            if case .edit(let t) = mode {
                title = t.title
                notes = t.notes
                priority = t.priority
                profileId = t.profileId
                status = t.status
                manualProgress = Double(t.manualProgress)
                if let due = t.dueDate {
                    hasDueDate = true
                    dueDate = due
                }
            }
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .createLongTerm: return "新建长期目标"
        case .edit: return "编辑任务"
        }
    }
}

private func dueDateLabel(_ dueDate: Date, isCompleted: Bool) -> String {
    let df = DateFormatter()
    df.dateFormat = "MM/dd"
    let dateStr = df.string(from: dueDate)
    if isCompleted { return "截止 \(dateStr)" }

    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    let target = cal.startOfDay(for: dueDate)
    let days = cal.dateComponents([.day], from: today, to: target).day ?? 0
    if days < 0 {
        return "逾期 \(-days) 天 · \(dateStr)"
    } else if days == 0 {
        return "今日截止 · \(dateStr)"
    } else if days == 1 {
        return "明日截止 · \(dateStr)"
    } else {
        return "剩 \(days) 天 · \(dateStr)"
    }
}
