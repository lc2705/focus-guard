import FocusGuardCore
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var controller: AppController
    @State private var goalInput: String = ""
    @State private var quickTaskInput: String = ""
    @State private var selectedMinutes: Int? = 25

    private let durationChoices: [(String, Int?)] = [
        ("25m", 25),
        ("45m", 45),
        ("60m", 60),
        ("不限", nil)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if !controller.supervisionConfig.trackingEnabled {
                trackingPausedBanner
            }
            activeProfileStrip
            currentActivityCard
            focusSessionCard
            tasksQuickCard
            todayStrip
            Divider().opacity(0.6)
            footerRow
        }
        .padding(16)
        .frame(width: 344)
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Text("FocusGuard")
                .font(.system(size: 13.5, weight: .semibold))
            FGStatusBadge(
                text: controller.currentClassification.category.displayName,
                color: FGTheme.color(for: controller.currentClassification.category)
            )
            Spacer()
            if controller.isLLMChecking {
                ProgressView()
                    .controlSize(.mini)
                    .help("AI 语义判定中")
            }
            Toggle("", isOn: Binding(
                get: { controller.supervisionConfig.trackingEnabled },
                set: { newVal in
                    controller.setTrackingEnabled(newVal)
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("开启或暂停监测")
        }
    }

    private var trackingPausedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(FGTheme.distraction)
            Text("监测已暂停，暂不统计时段与排行")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("恢复") {
                controller.setTrackingEnabled(true)
            }
            .buttonStyle(.borderedProminent)
            .tint(FGTheme.focus)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                .fill(FGTheme.distraction.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                        .strokeBorder(FGTheme.distraction.opacity(0.24), lineWidth: 1)
                )
        )
    }

    private var activeProfileStrip: some View {
        HStack(spacing: 8) {
            Text("专注场景")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            Spacer()
            Menu {
                Button {
                    controller.selectActiveProfile(id: nil)
                } label: {
                    if controller.activeProfileId == nil {
                        Label("自由模式（全局规则）", systemImage: "checkmark")
                    } else {
                        Text("自由模式（全局规则）")
                    }
                }
                Divider()
                ForEach(controller.focusProfiles) { profile in
                    Button {
                        controller.selectActiveProfile(id: profile.id)
                    } label: {
                        if controller.activeProfileId == profile.id {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text("\(profile.name) · \(profile.policy.displayName)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: controller.activeProfile?.icon ?? "slider.horizontal.3")
                        .font(.system(size: 10.5))
                    Text(controller.activeProfile?.name ?? "全局规则")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
        }
    }

    private var currentActivityCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("当前活动")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                if controller.continuousDistractedSeconds >= 5 {
                    Text("分心 \(DurationFormatter.format(controller.continuousDistractedSeconds))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(FGTheme.distraction)
                } else if controller.isSnoozed {
                    Text("暂停中 \(DurationFormatter.format(controller.snoozeRemainingSeconds))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 6) {
                Text(controller.currentSnapshot.primaryDisplayTarget)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if controller.currentSnapshot.domain != nil {
                    Text(controller.currentSnapshot.appName)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            if !controller.currentSnapshot.windowTitle.isEmpty {
                Text(controller.currentSnapshot.windowTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if !controller.currentSnapshot.isIdle && controller.currentSnapshot.appName != "FocusGuard" {
                HStack(spacing: 6) {
                    Button("标为专注") {
                        controller.quickMarkTarget(
                            domain: controller.currentSnapshot.domain,
                            appName: controller.currentSnapshot.appName,
                            as: .focused
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button("标为分心") {
                        controller.quickMarkTarget(
                            domain: controller.currentSnapshot.domain,
                            appName: controller.currentSnapshot.appName,
                            as: .distracted
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    if controller.currentClassification.category == .distracted {
                        Button("放行 5m") {
                            controller.allowCurrentTemporarily(minutes: 5)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FGTheme.focus)
                        .controlSize(.mini)

                        if controller.activeProfile != nil {
                            Button("加入场景白名单") {
                                controller.allowCurrentInActiveProfile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                .fill(FGTheme.subtleFill)
                .overlay(
                    RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                        .strokeBorder(FGTheme.hairline, lineWidth: 1)
                )
        )
    }

    private var focusSessionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let session = controller.activeSession {
                HStack {
                    HStack(spacing: 5) {
                        Circle().fill(FGTheme.focus).frame(width: 6, height: 6)
                        Text("专注中")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(FGTheme.focus)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Button("-5m") {
                            controller.adjustActiveSessionDuration(deltaMinutes: -5)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        ActiveTimerControlMenu(controller: controller, fontSize: 12.5)

                        Button("+5m") {
                            controller.adjustActiveSessionDuration(deltaMinutes: 5)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                Text(session.goal)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Button("结束") {
                        controller.endFocusSession()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        controller.toggleFloatingHUD()
                    } label: {
                        Label(
                            controller.isFloatingHUDVisible ? "隐藏悬浮条" : "显示悬浮条",
                            systemImage: controller.isFloatingHUDVisible ? "pip.exit" : "pip.enter"
                        )
                        .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    if controller.isSnoozed {
                        Button("恢复监督") {
                            controller.resumeSupervisionNow()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FGTheme.focus)
                        .controlSize(.small)
                    } else {
                        Button("暂休 15m") {
                            controller.snoozeSupervision(minutes: 15)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                HStack {
                    Text("专注目标")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Menu {
                        ForEach(controller.dailyHabits) { habit in
                            Button("打卡 · \(habit.title)") {
                                controller.startFocusForDailyHabit(habit, plannedMinutes: selectedMinutes)
                            }
                        }
                        let openQuick = controller.quickTasks.filter { !$0.isCompleted }
                        if !openQuick.isEmpty {
                            Divider()
                            ForEach(openQuick.prefix(6)) { task in
                                Button("顺手 · \(task.title)") {
                                    controller.startFocusForTask(task, plannedMinutes: selectedMinutes)
                                }
                            }
                        }
                        let openLong = controller.longTermTasks.filter { !$0.isCompleted }
                        if !openLong.isEmpty {
                            Divider()
                            ForEach(openLong.prefix(6)) { task in
                                let nextStep = task.nextPendingSubtask
                                let labelText = nextStep.map { "长期 · \(task.title) · \($0.title)" } ?? "长期 · \(task.title)"
                                Button(labelText) {
                                    controller.startFocusForTask(task, plannedMinutes: selectedMinutes)
                                }
                            }
                        }
                    } label: {
                        Text("从任务启动")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(FGTheme.accent)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                TextField("输入临时目标，或从右上角选任务…", text: $goalInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
                    .onSubmit { startSessionIfValid() }

                HStack(spacing: 5) {
                    ForEach(durationChoices, id: \.0) { label, mins in
                        Button(label) {
                            selectedMinutes = mins
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedMinutes == mins ? FGTheme.accent : .secondary)
                        .controlSize(.mini)
                    }
                    Spacer()
                    Button("开始") {
                        startSessionIfValid()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.focus)
                    .controlSize(.small)
                    .disabled(goalInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                .fill(controller.activeSession != nil ? FGTheme.focus.opacity(0.07) : FGTheme.subtleFill)
                .overlay(
                    RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                        .strokeBorder(controller.activeSession != nil ? FGTheme.focus.opacity(0.28) : FGTheme.hairline, lineWidth: 1)
                )
        )
    }

    private var tasksQuickCard: some View {
        let openQuick = controller.quickTasks.filter { !$0.isCompleted }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("任务与打卡")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("今日完成 \(controller.taskStats.completedTodayCount)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                TextField("记一条顺手任务，回车添加…", text: $quickTaskInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit { addQuickTaskFromMenu() }
                Button {
                    addQuickTaskFromMenu()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(quickTaskInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !controller.dailyHabits.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(controller.dailyHabits.prefix(3)) { habit in
                        HStack(spacing: 7) {
                            Button {
                                controller.toggleDailyHabitCheckIn(id: habit.id)
                            } label: {
                                Image(systemName: habit.isCompletedToday ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(habit.isCompletedToday ? FGTheme.focus : FGTheme.habit)
                            }
                            .buttonStyle(.plain)

                            Text(habit.title)
                                .font(.system(size: 12, weight: .medium))
                                .strikethrough(habit.isCompletedToday)
                                .foregroundStyle(habit.isCompletedToday ? .secondary : .primary)
                                .lineLimit(1)

                            Spacer()

                            if habit.targetMinutes > 0 {
                                let minsDone = Int(habit.todayTrackedSeconds / 60)
                                Text("\(minsDone)/\(habit.targetMinutes)m")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            Button {
                                controller.startFocusForDailyHabit(habit)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            if !openQuick.isEmpty {
                if !controller.dailyHabits.isEmpty {
                    Divider().opacity(0.5)
                }
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(openQuick.prefix(3)) { task in
                        HStack(spacing: 7) {
                            Button {
                                controller.toggleTaskCompleted(task)
                            } label: {
                                Image(systemName: "circle")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)

                            Text(task.title)
                                .font(.system(size: 12))
                                .lineLimit(1)

                            Spacer()

                            Button {
                                controller.startFocusForTask(task, plannedMinutes: 25)
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                .fill(FGTheme.subtleFill)
                .overlay(
                    RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                        .strokeBorder(FGTheme.hairline, lineWidth: 1)
                )
        )
    }

    private var todayStrip: some View {
        HStack(spacing: 0) {
            statCell(label: "专注度", value: "\(controller.dailySummary.focusScorePercent)%")
            Divider().frame(height: 24).opacity(0.5)
            statCell(label: "专注", value: DurationFormatter.format(controller.dailySummary.focusedSeconds))
            Divider().frame(height: 24).opacity(0.5)
            statCell(label: "分心", value: DurationFormatter.format(controller.dailySummary.distractedSeconds))
            Divider().frame(height: 24).opacity(0.5)
            statCell(label: "切窗", value: "\(controller.dailySummary.contextSwitches)")
        }
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: FGTheme.innerRadius, style: .continuous)
                .fill(FGTheme.subtleFill)
        )
    }

    private func statCell(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private var footerRow: some View {
        HStack {
            Button {
                controller.openDashboard()
            } label: {
                Label("打开主窗口", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(FGTheme.accent)
            .controlSize(.small)

            Spacer()

            if !controller.isAccessibilityGranted {
                Button("授权权限") {
                    PermissionHelper.openAccessibilitySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button("退出") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    private func startSessionIfValid() {
        let trimmed = goalInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        controller.startFocusSession(goal: trimmed, plannedMinutes: selectedMinutes)
        goalInput = ""
    }

    private func addQuickTaskFromMenu() {
        let trimmed = quickTaskInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        controller.addQuickTask(title: trimmed)
        quickTaskInput = ""
    }
}
