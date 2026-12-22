import FocusGuardCore
import SwiftUI

struct FocusProfilesSectionView: View {
    @ObservedObject var controller: AppController
    @State private var showCreateSheet = false
    @State private var editingProfile: FocusProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Active status summary + actions
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(controller.activeProfile.map { "当前生效场景：\($0.name)" } ?? "当前使用：全局基础规则（未限定场景）")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(controller.activeProfile?.policy.subtitle ?? "选择一个专注场景，按当前工作内容精准控制允许或屏蔽的工具与网站。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if controller.activeProfile != nil {
                        Button("退回全局规则") {
                            controller.selectActiveProfile(id: nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("新建场景", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.accent)
                    .controlSize(.small)
                }

                // Profile Cards Grid
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14)], spacing: 14) {
                    ForEach(controller.focusProfiles) { profile in
                        FocusProfileCard(
                            profile: profile,
                            isActive: controller.activeProfileId == profile.id,
                            onActivate: {
                                if controller.activeProfileId == profile.id {
                                    controller.selectActiveProfile(id: nil)
                                } else {
                                    controller.selectActiveProfile(id: profile.id)
                                }
                            },
                            onEdit: { editingProfile = profile },
                            onDelete: { controller.deleteProfile(id: profile.id) }
                        )
                    }
                }
            }
            .padding(26)
        }
        .sheet(isPresented: $showCreateSheet) {
            FocusProfileEditorSheet(
                mode: .create,
                runningApps: controller.runningUserAppNames
            ) { newProfile in
                controller.saveProfile(newProfile)
            }
        }
        .sheet(item: $editingProfile) { profile in
            FocusProfileEditorSheet(
                mode: .edit(profile),
                runningApps: controller.runningUserAppNames
            ) { updated in
                controller.saveProfile(updated)
            }
        }
    }
}

private struct FocusProfileCard: View {
    let profile: FocusProfile
    let isActive: Bool
    let onActivate: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        FGCard(padding: 18, highlightColor: isActive ? FGTheme.focus : nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: profile.icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isActive ? FGTheme.focus : .secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isActive ? FGTheme.focus.opacity(0.12) : FGTheme.subtleFill)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.system(size: 14.5, weight: .semibold))
                            FGStatusBadge(
                                text: profile.policy.displayName,
                                color: profile.policy == .strictAllowlist ? FGTheme.accent : FGTheme.neutral,
                                showDot: false
                            )
                        }
                        Text(profile.policy.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button(isActive ? "已启用" : "启用") {
                        onActivate()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isActive ? FGTheme.focus : FGTheme.neutral)
                    .controlSize(.small)

                    Menu {
                        Button("编辑规则") { onEdit() }
                        Divider()
                        Button("删除场景", role: .destructive) { onDelete() }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.tertiary)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 20)
                }

                Divider().opacity(0.45)

                VStack(alignment: .leading, spacing: 8) {
                    if !profile.allowedApps.isEmpty {
                        tagRow(label: "允许应用", items: profile.allowedApps, color: FGTheme.focus)
                    }
                    if !profile.allowedDomains.isEmpty {
                        tagRow(label: "允许域名", items: profile.allowedDomains, color: FGTheme.accent)
                    }
                    if !profile.blockedApps.isEmpty {
                        tagRow(label: "屏蔽应用", items: profile.blockedApps, color: FGTheme.distraction)
                    }
                    if !profile.blockedDomains.isEmpty {
                        tagRow(label: "屏蔽域名", items: profile.blockedDomains, color: FGTheme.danger)
                    }
                }
            }
        }
    }

    private func tagRow(label: String, items: [String], color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 52, alignment: .leading)
                .padding(.top, 2)

            Text(items.joined(separator: " · "))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

// MARK: - Profile Editor Sheet

private struct FocusProfileEditorSheet: View {
    enum Mode {
        case create
        case edit(FocusProfile)
    }

    let mode: Mode
    let runningApps: [String]
    let onSave: (FocusProfile) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var profileId = UUID()
    @State private var name: String = ""
    @State private var icon: String = "scope"
    @State private var policy: ProfileRulePolicy = .strictAllowlist
    @State private var allowedApps: [String] = []
    @State private var allowedDomains: [String] = []
    @State private var blockedApps: [String] = []
    @State private var blockedDomains: [String] = []
    @State private var isBuiltIn: Bool = false

    @State private var newAllowedApp: String = ""
    @State private var newAllowedDomain: String = ""
    @State private var newBlockedApp: String = ""
    @State private var newBlockedDomain: String = ""

    private let iconChoices = [
        "chevron.left.forwardslash.chevron.right",
        "magnifyingglass",
        "doc.text",
        "book",
        "scope",
        "terminal",
        "sparkles",
        "paintbrush"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(sheetTitle)
                .font(.system(size: 18, weight: .semibold))

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Name & Icon
                    VStack(alignment: .leading, spacing: 8) {
                        Text("基本信息")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            TextField("场景名称（如：代码 Review / 深度调研）", text: $name)
                                .textFieldStyle(.roundedBorder)

                            Picker("", selection: $policy) {
                                ForEach(ProfileRulePolicy.allCases) { p in
                                    Text(p.displayName).tag(p)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 126)
                        }

                        Text(policy.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)

                        HStack(spacing: 6) {
                            Text("图标")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                            ForEach(iconChoices, id: \.self) { sym in
                                Button {
                                    icon = sym
                                } label: {
                                    Image(systemName: sym)
                                        .font(.system(size: 12))
                                        .frame(width: 26, height: 26)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6)
                                                .fill(icon == sym ? FGTheme.accent.opacity(0.16) : FGTheme.subtleFill)
                                        )
                                        .foregroundStyle(icon == sym ? FGTheme.accent : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Divider().opacity(0.5)

                    // Allowed Apps + Quick Pick Running Apps
                    VStack(alignment: .leading, spacing: 8) {
                        chipEditor(
                            title: "允许的应用（白名单）",
                            placeholder: "输入应用名后回车（如 Code / Terminal / Codex）",
                            items: $allowedApps,
                            input: $newAllowedApp,
                            tint: FGTheme.focus
                        )

                        if !runningApps.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("点击快速添加当前运行中的应用：")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(runningApps, id: \.self) { appName in
                                            let alreadyAdded = allowedApps.contains { $0.caseInsensitiveCompare(appName) == .orderedSame }
                                            Button {
                                                if alreadyAdded {
                                                    allowedApps.removeAll { $0.caseInsensitiveCompare(appName) == .orderedSame }
                                                } else {
                                                    allowedApps.append(appName)
                                                    blockedApps.removeAll { $0.caseInsensitiveCompare(appName) == .orderedSame }
                                                }
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: alreadyAdded ? "checkmark" : "plus")
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                    Text(appName)
                                                        .font(.system(size: 11))
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(
                                                    Capsule()
                                                        .fill(alreadyAdded ? FGTheme.focus.opacity(0.14) : FGTheme.subtleFill)
                                                )
                                                .foregroundStyle(alreadyAdded ? FGTheme.focus : .secondary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    chipEditor(
                        title: "允许的网站域名（即使未放行整个浏览器，访问这些域名也算专注）",
                        placeholder: "如 github.com / gitlab.com / localhost",
                        items: $allowedDomains,
                        input: $newAllowedDomain,
                        tint: FGTheme.accent
                    )

                    Divider().opacity(0.5)

                    chipEditor(
                        title: "明确屏蔽的应用",
                        placeholder: "如 Feishu / Lark / WeChat / 微信",
                        items: $blockedApps,
                        input: $newBlockedApp,
                        tint: FGTheme.distraction
                    )

                    chipEditor(
                        title: "明确屏蔽的网站域名（放行浏览器时依然拦截这些网站）",
                        placeholder: "如 bilibili.com / douyin.com / weibo.com",
                        items: $blockedDomains,
                        input: $newBlockedDomain,
                        tint: FGTheme.danger
                    )
                }
                .padding(.vertical, 4)
            }

            Divider().opacity(0.5)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存场景") {
                    let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanName.isEmpty else { return }
                    let profile = FocusProfile(
                        id: profileId,
                        name: cleanName,
                        icon: icon,
                        policy: policy,
                        allowedApps: allowedApps,
                        allowedDomains: allowedDomains,
                        blockedApps: blockedApps,
                        blockedDomains: blockedDomains,
                        isBuiltIn: isBuiltIn
                    )
                    onSave(profile)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(FGTheme.accent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 580, height: 580)
        .onAppear {
            if case .edit(let p) = mode {
                profileId = p.id
                name = p.name
                icon = p.icon
                policy = p.policy
                allowedApps = p.allowedApps
                allowedDomains = p.allowedDomains
                blockedApps = p.blockedApps
                blockedDomains = p.blockedDomains
                isBuiltIn = p.isBuiltIn
            }
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .create: return "新建专注场景"
        case .edit: return "编辑专注场景"
        }
    }

    private func chipEditor(
        title: String,
        placeholder: String,
        items: Binding<[String]>,
        input: Binding<String>,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField(placeholder, text: input)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit {
                        appendTokens(from: input, into: items)
                    }
                Button("添加") {
                    appendTokens(from: input, into: items)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(input.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !items.wrappedValue.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(items.wrappedValue, id: \.self) { token in
                            HStack(spacing: 4) {
                                Text(token)
                                    .font(.system(size: 11.5))
                                Button {
                                    items.wrappedValue.removeAll { $0 == token }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                            }
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(tint.opacity(0.12)))
                        }
                    }
                }
            }
        }
    }

    private func appendTokens(from input: Binding<String>, into items: Binding<[String]>) {
        let parts = input.wrappedValue
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "\n" })
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for part in parts {
            if !items.wrappedValue.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
                items.wrappedValue.append(part)
            }
        }
        input.wrappedValue = ""
    }
}
