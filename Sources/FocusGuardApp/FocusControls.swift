import FocusGuardCore
import SwiftUI

struct ActiveTimerControlMenu: View {
    @ObservedObject var controller: AppController
    var fontSize: CGFloat = 17
    var showEndSessionAction: Bool = false

    var body: some View {
        Menu {
            Button("+5 分钟") { controller.adjustActiveSessionDuration(deltaMinutes: 5) }
            Button("+15 分钟") { controller.adjustActiveSessionDuration(deltaMinutes: 15) }
            Button("-5 分钟") { controller.adjustActiveSessionDuration(deltaMinutes: -5) }
            Divider()
            Button("重设为 15 分钟") { controller.setActiveSessionPlannedMinutes(15) }
            Button("重设为 25 分钟") { controller.setActiveSessionPlannedMinutes(25) }
            Button("重设为 45 分钟") { controller.setActiveSessionPlannedMinutes(45) }
            Button("重设为 60 分钟") { controller.setActiveSessionPlannedMinutes(60) }
            Button("重设为 90 分钟") { controller.setActiveSessionPlannedMinutes(90) }
            Button("转为不限时（正计时）") { controller.setActiveSessionPlannedMinutes(nil) }
            if showEndSessionAction {
                Divider()
                Button("结束本次专注", role: .destructive) {
                    controller.endFocusSession()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(controller.sessionTimerDisplay)
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.system(size: max(8.5, fontSize * 0.5), weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FGTheme.subtleFill)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("点击随时调整专注时长")
    }
}

struct ProfilePickerMenu: View {
    @ObservedObject var controller: AppController

    var body: some View {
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
        .help("切换专注场景")
    }
}

struct UnifiedFocusLauncherBar: View {
    @ObservedObject var controller: AppController

    @State private var goalText: String = ""
    @State private var selectedTaskId: Int64?
    @State private var selectedHabitId: Int64?
    @State private var selectedMinutes: Int? = 25

    private let durationPresets: [(String, Int?)] = [
        ("15 分钟", 15),
        ("25 分钟", 25),
        ("45 分钟", 45),
        ("60 分钟", 60),
        ("不限时", nil)
    ]

    var body: some View {
        FGCard(padding: 15, highlightColor: controller.activeSession != nil ? FGTheme.focus : nil) {
            if let session = controller.activeSession {
                HStack(spacing: 12) {
                    Circle()
                        .fill(FGTheme.focus)
                        .frame(width: 9, height: 9)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.goal)
                            .font(.system(size: 14.5, weight: .semibold))
                            .lineLimit(1)
                        Text("\(controller.currentClassification.category.displayName) · \(controller.currentClassification.reason)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    ProfilePickerMenu(controller: controller)

                    HStack(spacing: 4) {
                        Button {
                            controller.adjustActiveSessionDuration(deltaMinutes: -5)
                        } label: {
                            Text("-5m")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("减少 5 分钟")

                        ActiveTimerControlMenu(controller: controller, fontSize: 16)

                        Button {
                            controller.adjustActiveSessionDuration(deltaMinutes: 5)
                        } label: {
                            Text("+5m")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("延长 5 分钟")
                    }

                    Button {
                        controller.toggleFloatingHUD()
                    } label: {
                        Image(systemName: controller.isFloatingHUDVisible ? "pip.exit" : "pip.enter")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(controller.isFloatingHUDVisible ? "隐藏悬浮条" : "显示悬浮条")

                    Button("结束") {
                        controller.endFocusSession()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 10) {
                    // Pick an existing task / habit directly
                    taskSourceMenu

                    TextField("选择上方任务，或直接输入临时专注目标…", text: $goalText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .onChange(of: goalText) { _, newVal in
                            // If user clears text, detach task/habit binding
                            if newVal.isEmpty {
                                selectedTaskId = nil
                                selectedHabitId = nil
                            }
                        }
                        .onSubmit { launchFocus() }

                    // Duration selector
                    Menu {
                        ForEach(durationPresets, id: \.0) { label, mins in
                            Button {
                                selectedMinutes = mins
                            } label: {
                                if selectedMinutes == mins {
                                    Label(label, systemImage: "checkmark")
                                } else {
                                    Text(label)
                                }
                            }
                        }
                    } label: {
                        Text(selectedMinutes.map { "\($0)m" } ?? "不限")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .help("设置专注时长")

                    ProfilePickerMenu(controller: controller)

                    Button("开始专注") {
                        launchFocus()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.focus)
                    .controlSize(.small)
                    .disabled(goalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var taskSourceMenu: some View {
        let openQuick = controller.quickTasks.filter { !$0.isCompleted }
        let openLong = controller.longTermTasks.filter { !$0.isCompleted }
        let habits = controller.dailyHabits

        return Menu {
            if !habits.isEmpty {
                Section("每日打卡") {
                    ForEach(habits) { habit in
                        Button {
                            selectedHabitId = habit.id
                            selectedTaskId = nil
                            goalText = "每日打卡 · \(habit.title)"
                            if habit.targetMinutes > 0 {
                                let rem = habit.remainingMinutesToday
                                selectedMinutes = rem > 0 ? rem : habit.targetMinutes
                            }
                            if let pid = habit.profileId {
                                controller.selectActiveProfile(id: pid)
                            }
                        } label: {
                            let sceneSuffix = controller.profile(for: habit.profileId).map { " [\($0.name)]" } ?? ""
                            Text("\(habit.title)\(sceneSuffix)")
                        }
                    }
                }
            }

            if !openQuick.isEmpty {
                Section("顺手任务") {
                    ForEach(openQuick) { task in
                        Button {
                            selectedTaskId = task.id
                            selectedHabitId = nil
                            goalText = task.title
                            if let pid = task.profileId {
                                controller.selectActiveProfile(id: pid)
                            }
                        } label: {
                            let sceneSuffix = controller.profile(for: task.profileId).map { " [\($0.name)]" } ?? ""
                            Text("\(task.title)\(sceneSuffix)")
                        }
                    }
                }
            }

            if !openLong.isEmpty {
                Section("长期目标") {
                    ForEach(openLong) { task in
                        let pendingSubs = task.subtasks.filter { !$0.isCompleted }
                        if pendingSubs.isEmpty {
                            Button {
                                selectedTaskId = task.id
                                selectedHabitId = nil
                                goalText = task.title
                                if let pid = task.profileId {
                                    controller.selectActiveProfile(id: pid)
                                }
                            } label: {
                                let sceneSuffix = controller.profile(for: task.profileId).map { " [\($0.name)]" } ?? ""
                                Text("\(task.title)\(sceneSuffix)")
                            }
                        } else {
                            Menu(task.title) {
                                ForEach(pendingSubs) { sub in
                                    Button {
                                        selectedTaskId = task.id
                                        selectedHabitId = nil
                                        goalText = "\(task.title) · \(sub.title)"
                                        if let pid = task.effectiveProfileId(for: sub) {
                                            controller.selectActiveProfile(id: pid)
                                        }
                                    } label: {
                                        let effPid = task.effectiveProfileId(for: sub)
                                        let sceneSuffix = controller.profile(for: effPid).map { " [\($0.name)]" } ?? ""
                                        Text("\(sub.title)\(sceneSuffix)")
                                    }
                                }
                                Divider()
                                Button {
                                    selectedTaskId = task.id
                                    selectedHabitId = nil
                                    goalText = task.title
                                    if let pid = task.profileId {
                                        controller.selectActiveProfile(id: pid)
                                    }
                                } label: {
                                    Text("整个主任务")
                                }
                            }
                        }
                    }
                }
            }

            if habits.isEmpty && openQuick.isEmpty && openLong.isEmpty {
                Text("暂无待办任务")
            }
        } label: {
            Label(
                (selectedTaskId != nil || selectedHabitId != nil) ? "已关联任务" : "选任务",
                systemImage: (selectedTaskId != nil || selectedHabitId != nil) ? "link" : "checklist"
            )
            .font(.system(size: 11.5, weight: .medium))
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .help("直接关联一个已有任务或每日打卡（自动带出绑定场景）")
    }

    private func launchFocus() {
        let trimmed = goalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let tid = selectedTaskId,
           let task = controller.tasks.first(where: { $0.id == tid }) {
            if task.status == .todo {
                controller.setTaskStatus(id: task.id, status: .inProgress)
            }
            controller.startFocusSession(goal: trimmed, plannedMinutes: selectedMinutes, taskId: tid)
        } else if let hid = selectedHabitId {
            controller.startFocusSession(goal: trimmed, plannedMinutes: selectedMinutes, habitId: hid)
        } else {
            controller.startFocusSession(goal: trimmed, plannedMinutes: selectedMinutes)
        }

        goalText = ""
        selectedTaskId = nil
        selectedHabitId = nil
    }
}
