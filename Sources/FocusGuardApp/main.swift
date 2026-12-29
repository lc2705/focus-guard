import AppKit
import FocusGuardCore
import SwiftUI

final class FocusGuardAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var dashboardWindow: NSWindow?
    private var controller: AppController!

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = AppController()
        controller.onOpenDashboard = { [weak self] in
            self?.showDashboardWindow()
        }
        controller.onStatusBarNeedsRefresh = { [weak self] in
            self?.updateStatusItemAppearance()
        }

        setupStatusItem()
        setupPopover()
        updateStatusItemAppearance()

        // Open dashboard on initial launch so the user sees the UI and permission status right away
        showDashboardWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Task { @MainActor in
                self.showDashboardWindow()
            }
        }
        return true
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        controller?.handleAppWillTerminate()
    }

    @MainActor
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @MainActor
    private func setupPopover() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuBarView(controller: controller))
    }

    @MainActor
    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            controller.refreshDashboardData()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @MainActor
    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        let tintColor: NSColor
        if !controller.supervisionConfig.trackingEnabled {
            symbolName = "pause.circle.fill"
            tintColor = .systemGray
        } else {
            switch controller.currentClassification.category {
            case .focused:
                symbolName = "brain.head.profile"
                tintColor = .systemGreen
            case .neutral:
                symbolName = "brain.head.profile"
                tintColor = .systemBlue
            case .distracted:
                symbolName = "exclamationmark.triangle.fill"
                tintColor = .systemRed
            case .idle:
                symbolName = "moon.zzz.fill"
                tintColor = .systemGray
            }
        }

        if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: "FocusGuard") {
            let config = NSImage.SymbolConfiguration(paletteColors: [tintColor])
            button.image = baseImage.withSymbolConfiguration(config)
        }

        if controller.activeSession != nil {
            button.title = " " + controller.sessionTimerDisplay
        } else if controller.currentClassification.category == .distracted && controller.continuousDistractedSeconds >= 10 {
            button.title = " 分心 " + DurationFormatter.formatCompact(controller.continuousDistractedSeconds)
        } else {
            button.title = ""
        }
    }

    @MainActor
    func showDashboardWindow() {
        popover?.performClose(nil)
        NSApp.setActivationPolicy(.regular)

        if dashboardWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "FocusGuard"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.minSize = NSSize(width: 920, height: 600)
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: DashboardView(controller: controller))
            dashboardWindow = window
        }

        controller.refreshDashboardData()
        dashboardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep running quietly in the Menu Bar when the main window is closed!
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

let app = NSApplication.shared
let delegate = FocusGuardAppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
