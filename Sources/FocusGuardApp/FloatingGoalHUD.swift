import AppKit
import FocusGuardCore
import SwiftUI

private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingGoalHUDController {
    private var panel: FloatingHUDPanel?
    private var isTemporarilyHiddenForSessionId: Int64?

    private static let posXKey = "FocusGuard.FloatingHUD.OriginX"
    private static let posYKey = "FocusGuard.FloatingHUD.OriginY"

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func update(controller: AppController) {
        guard let session = controller.activeSession,
              controller.supervisionConfig.floatingGoalHUDEnabled else {
            isTemporarilyHiddenForSessionId = nil
            hide(controller: controller)
            return
        }

        if isTemporarilyHiddenForSessionId == session.id {
            hide(controller: controller)
            return
        }

        show(controller: controller)
    }

    func restoreAndShow(controller: AppController) {
        isTemporarilyHiddenForSessionId = nil
        guard controller.activeSession != nil else {
            hide(controller: controller)
            return
        }
        show(controller: controller)
    }

    func hideForCurrentSession(controller: AppController) {
        isTemporarilyHiddenForSessionId = controller.activeSession?.id
        hide(controller: controller)
    }

    private func show(controller: AppController) {
        if panel == nil {
            let p = FloatingHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 326, height: 38),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = false
            p.ignoresMouseEvents = false

            let contentView = FloatingGoalHUDView(
                controller: controller,
                panel: p,
                onSaveOrigin: { origin in
                    Self.saveOrigin(origin)
                },
                onDismissForSession: { [weak self] in
                    self?.hideForCurrentSession(controller: controller)
                }
            )
            p.contentView = NSHostingView(rootView: contentView)
            p.setFrameOrigin(Self.initialOrigin(panelSize: p.frame.size))
            self.panel = p
        } else if let p = panel {
            let isVisibleOnAnyScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(p.frame) }
            if !isVisibleOnAnyScreen {
                p.setFrameOrigin(Self.initialOrigin(panelSize: p.frame.size))
            }
        }
        panel?.orderFrontRegardless()
        if controller.isFloatingHUDVisible != true {
            controller.isFloatingHUDVisible = true
        }
    }

    func hide(controller: AppController? = nil) {
        panel?.orderOut(nil)
        if let controller, controller.isFloatingHUDVisible != false {
            controller.isFloatingHUDVisible = false
        }
    }

    private static func saveOrigin(_ origin: NSPoint) {
        UserDefaults.standard.set(Double(origin.x), forKey: posXKey)
        UserDefaults.standard.set(Double(origin.y), forKey: posYKey)
    }

    private static func initialOrigin(panelSize: NSSize) -> NSPoint {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: posXKey) != nil && defaults.object(forKey: posYKey) != nil {
            let saved = NSPoint(
                x: defaults.double(forKey: posXKey),
                y: defaults.double(forKey: posYKey)
            )
            // Verify saved origin is still visible on at least one connected screen
            let savedRect = NSRect(origin: saved, size: panelSize)
            let isVisible = NSScreen.screens.contains { $0.visibleFrame.intersects(savedRect) }
            if isVisible {
                return saved
            }
        }
        // Default: top-right area (less likely to block centered window titles / browser tabs)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = frame.maxX - panelSize.width - 24
            let y = frame.maxY - panelSize.height - 14
            return NSPoint(x: x, y: y)
        }
        return NSPoint(x: 600, y: 800)
    }
}

private struct FloatingGoalHUDView: View {
    @ObservedObject var controller: AppController
    weak var panel: NSPanel?
    let onSaveOrigin: (NSPoint) -> Void
    let onDismissForSession: () -> Void

    @State private var isHovering = false
    @State private var dragStartMouse: NSPoint?
    @State private var dragStartOrigin: NSPoint?

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(statusColor)
                .frame(width: 7.5, height: 7.5)
                .shadow(color: statusColor.opacity(0.55), radius: 3)

            if let session = controller.activeSession {
                Text(session.goal)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if controller.currentClassification.category == .distracted {
                Text("已偏离")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FGTheme.distraction)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(FGTheme.distraction.opacity(0.14)))
            }

            ActiveTimerControlMenu(controller: controller, fontSize: 12, showEndSessionAction: true)

            Button {
                controller.openDashboard()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("打开主窗口")

            if isHovering {
                Button {
                    onDismissForSession()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
                .help("暂时隐藏本次悬浮条")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 326, height: 36)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(
                            controller.currentClassification.category == .distracted
                                ? FGTheme.distraction.opacity(0.45)
                                : Color.primary.opacity(isHovering ? 0.20 : 0.12),
                            lineWidth: 1
                        )
                )
        )
        .contentShape(Capsule())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { _ in
                    guard let panel else { return }
                    let mouse = NSEvent.mouseLocation
                    if dragStartMouse == nil {
                        dragStartMouse = mouse
                        dragStartOrigin = panel.frame.origin
                    }
                    if let startMouse = dragStartMouse, let startOrigin = dragStartOrigin {
                        let newOrigin = NSPoint(
                            x: startOrigin.x + (mouse.x - startMouse.x),
                            y: startOrigin.y + (mouse.y - startMouse.y)
                        )
                        panel.setFrameOrigin(newOrigin)
                    }
                }
                .onEnded { _ in
                    if let panel {
                        onSaveOrigin(panel.frame.origin)
                    }
                    dragStartMouse = nil
                    dragStartOrigin = nil
                }
        )
    }

    private var statusColor: Color {
        FGTheme.color(for: controller.currentClassification.category)
    }
}
