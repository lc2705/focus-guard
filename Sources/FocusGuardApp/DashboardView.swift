import Charts
import FocusGuardCore
import SwiftUI

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "概览"
    case tasks = "任务"
    case timeline = "时间轴"
    case alerts = "提醒"
    case rules = "规则"
    case settings = "设置"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .tasks: return "checkmark.circle"
        case .timeline: return "clock"
        case .alerts: return "bell"
        case .rules: return "slider.horizontal.3"
        case .settings: return "gearshape"
        }
    }

    var selectedIcon: String {
        switch self {
        case .overview: return "square.grid.2x2.fill"
        case .tasks: return "checkmark.circle.fill"
        case .timeline: return "clock.fill"
        case .alerts: return "bell.fill"
        case .rules: return "slider.horizontal.3"
        case .settings: return "gearshape.fill"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var controller: AppController
    @State private var selectedTab: DashboardTab = .overview

    var body: some View {
        HStack(spacing: 0) {
            // Custom minimalist macOS sidebar
            VStack(alignment: .leading, spacing: 0) {
                // Brand header below traffic lights
                HStack(spacing: 8) {
                    Circle()
                        .fill(FGTheme.focus)
                        .frame(width: 7.5, height: 7.5)
                    Text("FocusGuard")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 44)
                .padding(.bottom, 18)

                // Navigation items
                VStack(spacing: 3) {
                    ForEach(DashboardTab.allCases) { tab in
                        SidebarNavItem(
                            tab: tab,
                            isSelected: selectedTab == tab,
                            badgeCount: badgeCount(for: tab),
                            action: { selectedTab = tab }
                        )
                    }
                }
                .padding(.horizontal, 10)

                Spacer()

                sidebarStatusFooter
            }
            .frame(width: 196)
            .background(SidebarVisualEffectBackground())

            // Crisp 1px vertical hairline divider
            Rectangle()
                .fill(FGTheme.hairline)
                .frame(width: 1)

            // Main detail canvas
            Group {
                switch selectedTab {
                case .overview:
                    OverviewTabView(controller: controller, onOpenTasksTab: { selectedTab = .tasks })
                case .tasks:
                    TasksTabView(controller: controller)
                case .timeline:
                    TimelineTabView(controller: controller)
                case .alerts:
                    AlertsTabView(controller: controller)
                case .rules:
                    RulesTabView(controller: controller)
                case .settings:
                    SettingsTabView(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea(.all, edges: .top)
        .frame(minWidth: 920, minHeight: 600)
    }

    private func badgeCount(for tab: DashboardTab) -> Int {
        switch tab {
        case .tasks:
            let openDaily = controller.dailyHabits.filter { !$0.isCompletedToday }.count
            return controller.taskStats.openQuickCount + openDaily
        default:
            return 0
        }
    }

    private var sidebarStatusFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle()
                .fill(FGTheme.hairline)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(controller.supervisionConfig.trackingEnabled ? FGTheme.focus : FGTheme.distraction)
                        .frame(width: 6.5, height: 6.5)
                    Text(controller.supervisionConfig.trackingEnabled ? "监测运行中" : "监测已暂停")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(controller.supervisionConfig.trackingEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(FGTheme.distraction))
                    Spacer()
                    if !controller.supervisionConfig.trackingEnabled {
                        Button("恢复") {
                            controller.setTrackingEnabled(true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if let profile = controller.activeProfile {
                    HStack(spacing: 6) {
                        Image(systemName: profile.icon)
                            .font(.system(size: 10.5))
                            .foregroundStyle(FGTheme.focus)
                        Text(profile.name)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if controller.llmConfig.enabled {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text("AI 语义判定已启用")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                if !controller.isAccessibilityGranted {
                    Button {
                        PermissionHelper.requestAccessibilityPrompt()
                        PermissionHelper.openAccessibilitySettings()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "lock.shield")
                                .font(.system(size: 11))
                            Text("授权辅助功能")
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(FGTheme.distraction)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(FGTheme.distraction.opacity(0.10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(FGTheme.distraction.opacity(0.22), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .padding(.top, 4)
        }
    }
}

private struct SidebarNavItem: View {
    let tab: DashboardTab
    let isSelected: Bool
    let badgeCount: Int
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? tab.selectedIcon : tab.icon)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .frame(width: 18, alignment: .center)

                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.75))

                Spacer()

                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? Color.primary.opacity(0.75) : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(isSelected ? 0.08 : 0.05))
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.085)
                            : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct SidebarVisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Overview Tab

private struct OverviewTabView: View {
    @ObservedObject var controller: AppController
    let onOpenTasksTab: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Header + Minimal Date Switcher
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("今日概览")
                            .font(.system(size: 24, weight: .semibold))
                        Text("数据仅保存在本地，隐私完全可控")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Button {
                            if let prev = Calendar.current.date(byAdding: .day, value: -1, to: controller.selectedDate) {
                                controller.selectDate(prev)
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        DatePicker("", selection: Binding(
                            get: { controller.selectedDate },
                            set: { controller.selectDate($0) }
                        ), displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)

                        Button {
                            if let next = Calendar.current.date(byAdding: .day, value: 1, to: controller.selectedDate) {
                                controller.selectDate(next)
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("今天") {
                            controller.selectDate(Date())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                // Tracking Paused Notice
                if !controller.supervisionConfig.trackingEnabled {
                    FGCard(padding: 14, highlightColor: FGTheme.distraction) {
                        HStack(spacing: 12) {
                            Image(systemName: "pause.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(FGTheme.distraction)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("行为监测已暂停")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("暂停期间不会统计时段分布、应用排行和任务时长；点击「恢复监测」或直接开始专注将自动恢复。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复监测") {
                                controller.setTrackingEnabled(true)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(FGTheme.focus)
                            .controlSize(.small)
                        }
                    }
                }

                // Quiet Permission Notice
                if !controller.isAccessibilityGranted {
                    FGCard(padding: 14, highlightColor: FGTheme.distraction) {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield")
                                .font(.system(size: 18))
                                .foregroundStyle(FGTheme.distraction)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("建议开启「辅助功能」权限")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("用于读取非浏览器应用的精确窗口标题，提升专注与 AI 判定准确度。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("前往授权") {
                                PermissionHelper.requestAccessibilityPrompt()
                                PermissionHelper.openAccessibilitySettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                // Focus Hero Bar (Unified Task + Duration + Scene + Live Timer)
                UnifiedFocusLauncherBar(controller: controller)

                // 4 Minimal KPI Cards
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), spacing: 14)], spacing: 14) {
                    FGMetricTile(
                        label: "专注度",
                        value: "\(controller.dailySummary.focusScorePercent)%",
                        detail: "活跃 \(DurationFormatter.format(controller.dailySummary.activeSeconds))",
                        accent: FGTheme.focus
                    )
                    FGMetricTile(
                        label: "专注时长",
                        value: DurationFormatter.format(controller.dailySummary.focusedSeconds),
                        detail: "最长连续 \(DurationFormatter.format(controller.dailySummary.longestFocusStreakSeconds))",
                        accent: FGTheme.accent
                    )
                    FGMetricTile(
                        label: "分心时长",
                        value: DurationFormatter.format(controller.dailySummary.distractedSeconds),
                        detail: "中性 \(DurationFormatter.format(controller.dailySummary.neutralSeconds))",
                        accent: FGTheme.distraction
                    )
                    FGMetricTile(
                        label: "切窗次数",
                        value: "\(controller.dailySummary.contextSwitches)",
                        detail: String(format: "约 %.1f 次 / 小时", controller.dailySummary.switchesPerHour),
                        accent: FGTheme.neutral
                    )
                }

                // 24h Distribution Chart
                FGCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("时段分布")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            HStack(spacing: 12) {
                                legendDot("专注", FGTheme.focus)
                                legendDot("中性", FGTheme.neutral.opacity(0.6))
                                legendDot("分心", FGTheme.distraction)
                            }
                        }

                        Chart {
                            ForEach(controller.dailySummary.hourly) { item in
                                BarMark(
                                    x: .value("小时", item.hour),
                                    y: .value("分钟", item.focusedSeconds / 60.0)
                                )
                                .foregroundStyle(FGTheme.focus)
                                .cornerRadius(2)

                                BarMark(
                                    x: .value("小时", item.hour),
                                    y: .value("分钟", item.neutralSeconds / 60.0)
                                )
                                .foregroundStyle(FGTheme.neutral.opacity(0.45))
                                .cornerRadius(2)

                                BarMark(
                                    x: .value("小时", item.hour),
                                    y: .value("分钟", item.distractedSeconds / 60.0)
                                )
                                .foregroundStyle(FGTheme.distraction)
                                .cornerRadius(2)
                            }
                        }
                        .chartXScale(domain: 0...23)
                        .chartXAxis {
                            AxisMarks(values: [0, 4, 8, 12, 16, 20, 23]) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2]))
                                    .foregroundStyle(FGTheme.hairline)
                                AxisValueLabel {
                                    if let h = val.as(Int.self) {
                                        Text("\(h):00")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { val in
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                                    .foregroundStyle(FGTheme.hairline)
                                AxisValueLabel {
                                    if let m = val.as(Double.self) {
                                        Text("\(Int(m))m")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                        .frame(height: 190)
                    }
                }

                // Bottom Split: Usage Breakdown + Tasks & Habits Snapshot
                HStack(alignment: .top, spacing: 18) {
                    topTargetsCard
                        .frame(maxWidth: .infinity, alignment: .top)

                    tasksSnapshotCard
                        .frame(width: 310, alignment: .top)
                }
            }
            .padding(28)
        }
    }

    private func legendDot(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var topTargetsCard: some View {
        FGCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("应用与网站排行")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("按耗时排序")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                if controller.dailySummary.topTargets.isEmpty {
                    FGEmptyState(icon: "chart.bar", title: "暂无记录", subtitle: "正常使用电脑片刻后将自动生成统计。")
                        .frame(minHeight: 160)
                } else {
                    let maxDur = max(1, controller.dailySummary.topTargets.first?.totalSeconds ?? 1)
                    VStack(spacing: 10) {
                        ForEach(controller.dailySummary.topTargets.prefix(12)) { item in
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(FGTheme.color(for: item.category))
                                    .frame(width: 7, height: 7)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(item.label)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .lineLimit(1)
                                        if item.domain != nil {
                                            Text(item.appName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    GeometryReader { geo in
                                        Capsule()
                                            .fill(FGTheme.color(for: item.category).opacity(0.28))
                                            .frame(width: max(4, geo.size.width * CGFloat(item.totalSeconds / maxDur)), height: 4)
                                    }
                                    .frame(height: 4)
                                }

                                Spacer()

                                Text(DurationFormatter.format(item.totalSeconds))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .trailing)

                                Menu {
                                    Button("标为专注") {
                                        controller.quickMarkTarget(domain: item.domain, appName: item.appName, as: .focused)
                                    }
                                    Button("标为中性") {
                                        controller.quickMarkTarget(domain: item.domain, appName: item.appName, as: .neutral)
                                    }
                                    Button("标为分心") {
                                        controller.quickMarkTarget(domain: item.domain, appName: item.appName, as: .distracted)
                                    }
                                } label: {
                                    Text(item.category.displayName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(FGTheme.color(for: item.category))
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 44)
                            }
                        }
                    }
                }
            }
        }
    }

    private var tasksSnapshotCard: some View {
        let activeLong = controller.longTermTasks.filter { !$0.isCompleted }
        let activeQuick = controller.quickTasks.filter { !$0.isCompleted }
        let habits = controller.dailyHabits

        return FGCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("任务与打卡")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button("全部") { onOpenTasksTab() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(FGTheme.accent)
                }

                if habits.isEmpty && activeLong.isEmpty && activeQuick.isEmpty {
                    FGEmptyState(icon: "checklist", title: "暂无进行中的任务")
                        .frame(minHeight: 160)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if !habits.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("每日打卡")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                ForEach(habits.prefix(3)) { habit in
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(habit.title)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .lineLimit(1)
                                                Spacer()
                                                Text(habit.isCompletedToday ? "已完成" : "\(habit.todayProgressPercent)%")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(habit.isCompletedToday ? FGTheme.focus : .secondary)
                                            }
                                            ProgressView(value: Double(habit.todayProgressPercent), total: 100)
                                                .tint(habit.isCompletedToday ? FGTheme.focus : FGTheme.habit)
                                        }
                                        Button {
                                            controller.startFocusForDailyHabit(habit)
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 9.5))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }

                        if !activeLong.isEmpty {
                            if !habits.isEmpty { Divider().opacity(0.45) }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("长期目标")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                ForEach(activeLong.prefix(3)) { task in
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(task.title)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .lineLimit(1)
                                                Spacer()
                                                Text("\(task.progressPercent)%")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            }
                                            ProgressView(value: Double(task.progressPercent), total: 100)
                                                .tint(FGTheme.accent)
                                        }
                                        Button {
                                            controller.startFocusForTask(task, plannedMinutes: 25)
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 9.5))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }

                        if !activeQuick.isEmpty {
                            if !habits.isEmpty || !activeLong.isEmpty { Divider().opacity(0.45) }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("顺手待办")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                                ForEach(activeQuick.prefix(4)) { task in
                                    HStack(spacing: 7) {
                                        Button {
                                            controller.toggleTaskCompleted(task)
                                        } label: {
                                            Image(systemName: "circle")
                                                .font(.system(size: 13))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .buttonStyle(.plain)
                                        Text(task.title)
                                            .font(.system(size: 12))
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Timeline Tab

private struct TimelineTabView: View {
    @ObservedObject var controller: AppController
    @State private var searchText = ""
    @State private var filterCategory: ActivityCategory?

    private var filteredSegments: [ActivitySegment] {
        controller.todaySegments.reversed().filter { seg in
            if let cat = filterCategory, seg.category != cat { return false }
            if searchText.isEmpty { return true }
            let q = searchText.lowercased()
            return seg.appName.lowercased().contains(q)
                || seg.windowTitle.lowercased().contains(q)
                || (seg.domain ?? "").lowercased().contains(q)
                || (seg.reason ?? "").lowercased().contains(q)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("行为时间轴")
                    .font(.system(size: 22, weight: .semibold))
                Spacer()
                Picker("", selection: $filterCategory) {
                    Text("全部").tag(ActivityCategory?.none)
                    ForEach(ActivityCategory.allCases) { cat in
                        Text(cat.displayName).tag(ActivityCategory?.some(cat))
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 240)

                TextField("搜索应用、域名或标题…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 200)
            }
            .padding(.horizontal, 26)
            .padding(.top, 28)
            .padding(.bottom, 16)

            Divider().opacity(0.6)

            if filteredSegments.isEmpty {
                FGEmptyState(icon: "clock", title: "暂无匹配记录")
            } else {
                List(filteredSegments) { seg in
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(Self.timeFormatter.string(from: seg.startTime))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(DurationFormatter.format(seg.durationSeconds))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(width: 68, alignment: .trailing)

                        RoundedRectangle(cornerRadius: 2)
                            .fill(FGTheme.color(for: seg.category))
                            .frame(width: 3)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(seg.targetLabel)
                                    .font(.system(size: 13, weight: .semibold))
                                if seg.domain != nil {
                                    Text(seg.appName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                                FGStatusBadge(
                                    text: seg.category.displayName,
                                    color: FGTheme.color(for: seg.category),
                                    showDot: false
                                )
                            }
                            if !seg.windowTitle.isEmpty {
                                Text(seg.windowTitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let reason = seg.reason, !reason.isEmpty {
                                Text(reason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        Spacer()

                        if seg.category != .idle {
                            Menu {
                                Button("标为专注") {
                                    controller.quickMarkTarget(domain: seg.domain, appName: seg.appName, as: .focused)
                                }
                                Button("标为中性") {
                                    controller.quickMarkTarget(domain: seg.domain, appName: seg.appName, as: .neutral)
                                }
                                Button("标为分心") {
                                    controller.quickMarkTarget(domain: seg.domain, appName: seg.appName, as: .distracted)
                                }
                            } label: {
                                Text("改分类")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .menuStyle(.borderlessButton)
                            .frame(width: 56)
                        }
                    }
                    .padding(.vertical, 5)
                }
                .listStyle(.inset)
            }
        }
    }
}

// MARK: - Alerts Tab

private struct AlertsTabView: View {
    @ObservedObject var controller: AppController

    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("监督记录")
                        .font(.system(size: 22, weight: .semibold))
                    Text("分心提醒、拉回拦截与高频切窗日志")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button("预览轻提醒") { controller.triggerTestNudge() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("预览拉回遮罩") { controller.triggerTestShield() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 28)
            .padding(.bottom, 16)

            Divider().opacity(0.6)

            if controller.recentAlerts.isEmpty {
                FGEmptyState(icon: "checkmark.shield", title: "暂无提醒记录", subtitle: "专注状态良好，未触发分心干预。")
            } else {
                List(controller.recentAlerts) { alert in
                    HStack(alignment: .top, spacing: 12) {
                        Circle()
                            .fill(alertColor(alert.kind))
                            .frame(width: 7, height: 7)
                            .padding(.top, 6)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(alert.title)
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Text(Self.dateTimeFormatter.string(from: alert.timestamp))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            Text(alert.message)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                Text("来源：\(alert.targetDomain ?? alert.targetApp)")
                                if alert.distractedSeconds > 0 {
                                    Text("持续：\(DurationFormatter.format(alert.distractedSeconds))")
                                }
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 5)
                }
                .listStyle(.inset)
            }
        }
    }

    private func alertColor(_ kind: SupervisionAlertKind) -> Color {
        switch kind {
        case .gentleNudge: return FGTheme.distraction
        case .strongShield: return FGTheme.danger
        case .switchStorm: return FGTheme.accent
        case .sessionComplete: return FGTheme.focus
        }
    }
}

// MARK: - Rules Tab

private enum RulesSubTab: String, CaseIterable, Identifiable {
    case profiles = "专注场景"
    case globalRules = "全局规则"

    var id: String { rawValue }
}

private struct RulesTabView: View {
    @ObservedObject var controller: AppController
    @State private var subTab: RulesSubTab = .profiles
    @State private var matchType: RuleMatchType = .domain
    @State private var pattern: String = ""
    @State private var category: ActivityCategory = .distracted
    @State private var note: String = ""
    @State private var searchText: String = ""

    private var filteredRules: [ClassificationRule] {
        controller.rules.filter { rule in
            if searchText.isEmpty { return true }
            let q = searchText.lowercased()
            return rule.pattern.lowercased().contains(q) || rule.note.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("规则与场景")
                        .font(.system(size: 22, weight: .semibold))
                    Picker("", selection: $subTab) {
                        ForEach(RulesSubTab.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 170)
                    .padding(.leading, 8)

                    Spacer()

                    if subTab == .globalRules {
                        TextField("搜索规则…", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 180)
                        Button("恢复默认") {
                            controller.resetBuiltInRules()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button("恢复内置场景") {
                            controller.resetBuiltInProfiles()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if subTab == .globalRules {
                    HStack(spacing: 8) {
                        Picker("", selection: $matchType) {
                            ForEach(RuleMatchType.allCases) { t in
                                Text(t.displayName).tag(t)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 128)

                        TextField("域名、应用名或标题关键词…", text: $pattern)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)

                        Picker("", selection: $category) {
                            Text("专注").tag(ActivityCategory.focused)
                            Text("中性").tag(ActivityCategory.neutral)
                            Text("分心").tag(ActivityCategory.distracted)
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 82)

                        TextField("备注（可选）", text: $note)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .frame(width: 130)

                        Button("添加") {
                            let clean = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            controller.addOrUpdateRule(ClassificationRule(
                                matchType: matchType,
                                pattern: clean,
                                category: category,
                                note: note,
                                isBuiltIn: false
                            ))
                            pattern = ""
                            note = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(FGTheme.accent)
                        .controlSize(.small)
                        .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 28)
            .padding(.bottom, 16)

            Divider().opacity(0.6)

            if subTab == .profiles {
                FocusProfilesSectionView(controller: controller)
            } else {
                List(filteredRules) { rule in
                    HStack(spacing: 12) {
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { _ in controller.toggleRule(id: rule.id) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)

                        Text(rule.matchType.displayName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(width: 96, alignment: .leading)

                        Text(rule.pattern)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))

                        if !rule.note.isEmpty {
                            Text(rule.note)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }

                        Spacer()

                        if !rule.isBuiltIn {
                            Text("自定义")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(FGTheme.subtleFill))
                        }

                        FGStatusBadge(
                            text: rule.category.displayName,
                            color: FGTheme.color(for: rule.category),
                            showDot: false
                        )
                        .frame(width: 52)

                        Button(role: .destructive) {
                            controller.deleteRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }
}

// MARK: - Settings Tab

private struct SettingsTabView: View {
    @ObservedObject var controller: AppController
    @State private var showClearConfirm = false

    var body: some View {
        Form {
            Section("监督与提醒") {
                Toggle("开启行为追踪与监督", isOn: Binding(
                    get: { controller.supervisionConfig.trackingEnabled },
                    set: { controller.setTrackingEnabled($0) }
                ))
                Toggle("仅在开启专注目标时触发提醒", isOn: $controller.supervisionConfig.superviseOnlyInFocusSession)
                Toggle("专注时显示顶部悬浮目标条", isOn: $controller.supervisionConfig.floatingGoalHUDEnabled)
                Toggle("发送 macOS 系统通知", isOn: $controller.supervisionConfig.sendSystemNotifications)

                Stepper("轻提醒阈值：连续分心 \(controller.supervisionConfig.gentleReminderSeconds) 秒",
                        value: $controller.supervisionConfig.gentleReminderSeconds, in: 10...600, step: 5)

                Toggle("开启强力拉回遮罩", isOn: $controller.supervisionConfig.strongShieldEnabled)

                if controller.supervisionConfig.strongShieldEnabled {
                    Stepper("遮罩阈值：连续分心 \(controller.supervisionConfig.strongShieldSeconds) 秒",
                            value: $controller.supervisionConfig.strongShieldSeconds, in: 20...1200, step: 15)
                }

                Stepper("提醒冷却间隔：\(controller.supervisionConfig.reminderCooldownSeconds) 秒",
                        value: $controller.supervisionConfig.reminderCooldownSeconds, in: 30...600, step: 15)

                Toggle("高频切窗提醒", isOn: $controller.supervisionConfig.switchStormEnabled)

                if controller.supervisionConfig.switchStormEnabled {
                    Stepper("\(controller.supervisionConfig.switchStormWindowSeconds) 秒内切窗超过 \(controller.supervisionConfig.switchStormThreshold) 次",
                            value: $controller.supervisionConfig.switchStormThreshold, in: 5...30, step: 1)
                }

                Stepper("闲置判定阈值：\(controller.supervisionConfig.idleThresholdSeconds) 秒",
                        value: $controller.supervisionConfig.idleThresholdSeconds, in: 60...900, step: 30)

                HStack(spacing: 8) {
                    Button("保存设置") {
                        controller.saveSupervisionConfig()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.accent)
                    Button("预览轻提醒") { controller.triggerTestNudge() }
                    Button("预览遮罩") { controller.triggerTestShield() }
                }
            }

            Section("AI 语义判定（可选）") {
                Toggle("启用大模型结合当前任务判断", isOn: $controller.llmConfig.enabled)

                HStack(spacing: 6) {
                    Text("预设")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Ollama 本地") {
                        controller.llmConfig.baseURL = "http://localhost:11434/v1"
                        controller.llmConfig.model = "qwen2.5:7b"
                        controller.llmConfig.apiKey = ""
                    }
                    .controlSize(.small)
                    Button("DeepSeek") {
                        controller.llmConfig.baseURL = "https://api.deepseek.com/v1"
                        controller.llmConfig.model = "deepseek-chat"
                    }
                    .controlSize(.small)
                    Button("OpenAI") {
                        controller.llmConfig.baseURL = "https://api.openai.com/v1"
                        controller.llmConfig.model = "gpt-4o-mini"
                    }
                    .controlSize(.small)
                    Button("Gemini") {
                        controller.llmConfig.baseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
                        controller.llmConfig.model = "gemini-2.5-flash"
                    }
                    .controlSize(.small)
                }

                TextField("API Base URL", text: $controller.llmConfig.baseURL)
                SecureField("API Key（本地 Ollama 可留空）", text: $controller.llmConfig.apiKey)
                TextField("模型名称", text: $controller.llmConfig.model)

                Picker("触发策略", selection: $controller.llmConfig.triggerMode) {
                    ForEach(LLMTriggerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Stepper("结果缓存时长：\(controller.llmConfig.cacheTTLSeconds) 秒",
                        value: $controller.llmConfig.cacheTTLSeconds, in: 60...1800, step: 60)

                HStack(spacing: 8) {
                    Button("保存配置") {
                        controller.saveLLMConfig()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.accent)

                    Button("测试连接") {
                        controller.saveLLMConfig()
                        controller.testLLMConnection()
                    }
                }

                if !controller.llmStatusMessage.isEmpty {
                    Text(controller.llmStatusMessage)
                        .font(.caption)
                        .foregroundStyle(controller.lastLLMError == nil ? FGTheme.focus : FGTheme.danger)
                }
            }

            Section("系统权限与本地数据") {
                HStack {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(controller.isAccessibilityGranted ? FGTheme.focus : FGTheme.distraction)
                            .frame(width: 7, height: 7)
                        Text(controller.isAccessibilityGranted ? "辅助功能权限已开启" : "辅助功能权限未开启")
                    }
                    Spacer()
                    Button("打开设置") {
                        PermissionHelper.requestAccessibilityPrompt()
                        PermissionHelper.openAccessibilitySettings()
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("浏览器自动化权限")
                        Text("支持 Chrome、Safari、Arc、Edge、Brave 等主流浏览器。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !controller.automationDeniedBundles.isEmpty {
                            Text("未获授权：\(controller.automationDeniedBundles.joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(FGTheme.distraction)
                        }
                    }
                    Spacer()
                    Button("打开设置") {
                        PermissionHelper.openAutomationSettings()
                    }
                    Button("重新检测") {
                        controller.retryBrowserAutomationPermissions()
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("本地数据库")
                        Text(controller.db.dbPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button("清空历史数据", role: .destructive) {
                        showClearConfirm = true
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.top, 14)
        .alert("确认清空历史数据？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                controller.clearHistoryData()
            }
        } message: {
            Text("将删除本地记录的时间轴、专注会话与提醒日志，保留规则与偏好设置。")
        }
    }
}
