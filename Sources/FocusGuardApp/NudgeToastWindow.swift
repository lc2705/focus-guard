import AppKit
import FocusGuardCore
import SwiftUI

@MainActor
final class NudgeToastController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    func show(alert: SupervisionAlert, controller: AppController) {
        dismissWorkItem?.cancel()

        let view = NudgeToastView(
            alert: alert,
            hasReturnApp: controller.lastFocusedAppName != nil,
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
            onClose: { [weak self] in
                Task { @MainActor in
                    self?.dismiss()
                }
            }
        )

        let hosting = NSHostingView(rootView: view)
        let width: CGFloat = 356
        let height: CGFloat = 124

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            self.panel = p
        }

        panel?.contentView = hosting
        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            panel?.setFrame(NSRect(x: vf.maxX - width - 18, y: vf.maxY - height - 16, width: width, height: height), display: true)
        }
        panel?.orderFrontRegardless()

        let work = DispatchWorkItem { [weak self] in
            self?.dismiss()
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    func dismiss() {
        dismissWorkItem?.cancel()
        panel?.orderOut(nil)
    }
}

private struct NudgeToastView: View {
    let alert: SupervisionAlert
    let hasReturnApp: Bool
    let onReturnToWork: () -> Void
    let onAllowFiveMinutes: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 7, height: 7)
                Text(alert.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            Text(alert.message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 8) {
                if hasReturnApp {
                    Button("回到工作窗口", action: onReturnToWork)
                        .buttonStyle(.borderedProminent)
                        .tint(FGTheme.focus)
                        .controlSize(.small)
                }
                if alert.kind == .gentleNudge {
                    Button("放行 5 分钟", action: onAllowFiveMinutes)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(16)
        .frame(width: 356, height: 124)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
        )
    }

    private var accentColor: Color {
        switch alert.kind {
        case .switchStorm: return FGTheme.accent
        case .sessionComplete: return FGTheme.focus
        default: return FGTheme.distraction
        }
    }
}
