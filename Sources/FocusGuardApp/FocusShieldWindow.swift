import AppKit
import FocusGuardCore
import SwiftUI

@MainActor
final class FocusShieldWindowController {
    private var panel: NSPanel?

    func show(alert: SupervisionAlert, controller: AppController) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let view = FocusShieldOverlayView(
            alert: alert,
            goal: controller.activeSession?.goal,
            lastFocusedAppName: controller.lastFocusedAppName,
            aiReason: controller.currentClassification.reason,
            onReturnToWork: { [weak self] in
                Task { @MainActor in
                    self?.dismiss()
                    controller.returnToWorkApp()
                }
            },
            onAllowFiveMinutes: { [weak self] in
                Task { @MainActor in
                    self?.dismiss()
                    controller.allowCurrentTemporarily(minutes: 5)
                }
            },
            onSnooze: { [weak self] in
                Task { @MainActor in
                    self?.dismiss()
                    controller.snoozeSupervision(minutes: 15)
                }
            }
        )

        let hosting = NSHostingView(rootView: view)

        if panel == nil {
            let p = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .screenSaver
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = p
        }

        panel?.setFrame(frame, display: true)
        panel?.contentView = hosting
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismiss() {
        panel?.orderOut(nil)
    }
}

private struct FocusShieldOverlayView: View {
    let alert: SupervisionAlert
    let goal: String?
    let lastFocusedAppName: String?
    let aiReason: String
    let onReturnToWork: () -> Void
    let onAllowFiveMinutes: () -> Void
    let onSnooze: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(0.55)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Text("FOCUSGUARD")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(2.2)
                        .foregroundStyle(.white.opacity(0.45))

                    Text("暂停一下，回到正在做的事")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)

                    Text(alert.message)
                        .font(.system(size: 14.5))
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }

                if let goal, !goal.isEmpty {
                    VStack(spacing: 5) {
                        Text("当前目标")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.5))
                        Text(goal)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                            )
                    )
                }

                if !aiReason.isEmpty {
                    Text(aiReason)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.5))
                }

                VStack(spacing: 12) {
                    Button(action: onReturnToWork) {
                        Text(lastFocusedAppName.map { "返回 \($0)" } ?? "回到专注")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 260, height: 42)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(FGTheme.focus)
                    .controlSize(.large)

                    HStack(spacing: 16) {
                        Button("与任务相关 · 放行 5 分钟", action: onAllowFiveMinutes)
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))

                        Text("·")
                            .foregroundStyle(.white.opacity(0.35))

                        Button("暂停监督 15 分钟", action: onSnooze)
                            .buttonStyle(.plain)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 38)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black.opacity(0.38))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
            )
        }
    }
}
