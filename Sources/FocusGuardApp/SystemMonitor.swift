import AppKit
import ApplicationServices
import FocusGuardCore
import Foundation

final class SystemMonitor {
    private enum BrowserKind {
        case chromium
        case safari
    }

    private static let supportedBrowsers: [String: BrowserKind] = [
        "com.google.Chrome": .chromium,
        "com.google.Chrome.canary": .chromium,
        "com.google.Chrome.beta": .chromium,
        "company.thebrowser.Browser": .chromium,       // Arc
        "com.microsoft.edgemac": .chromium,            // Microsoft Edge
        "com.brave.Browser": .chromium,                // Brave
        "com.vivaldi.Vivaldi": .chromium,              // Vivaldi
        "com.operasoftware.Opera": .chromium,          // Opera
        "org.chromium.Chromium": .chromium,            // Chromium
        "com.apple.Safari": .safari,
        "com.apple.SafariTechnologyPreview": .safari
    ]

    private let appleScriptQueue = DispatchQueue(label: "com.focusguard.applescript", qos: .utility)
    private let lock = NSLock()
    private var _automationDeniedBundles: Set<String> = []

    var automationDeniedBundles: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return _automationDeniedBundles
    }

    func resetAutomationDeniedCache() {
        lock.lock()
        _automationDeniedBundles.removeAll()
        lock.unlock()
    }

    func captureSnapshot(idleThresholdSeconds: Int) async -> ActivitySnapshot {
        let now = Date()
        let idleSeconds = Self.systemIdleSeconds()
        if Self.isScreenLocked() || idleSeconds >= TimeInterval(idleThresholdSeconds) {
            return ActivitySnapshot(
                timestamp: now,
                appName: "Idle",
                bundleId: "",
                windowTitle: "",
                url: nil,
                domain: nil,
                isIdle: true,
                idleSeconds: idleSeconds
            )
        }

        let frontApp: (name: String, bundleId: String, pid: pid_t) = await MainActor.run {
            let app = NSWorkspace.shared.frontmostApplication
            return (
                name: app?.localizedName ?? "Unknown",
                bundleId: app?.bundleIdentifier ?? "",
                pid: app?.processIdentifier ?? 0
            )
        }

        if frontApp.bundleId == "com.apple.loginwindow" {
            return ActivitySnapshot(
                timestamp: now,
                appName: "Idle",
                bundleId: "",
                windowTitle: "",
                url: nil,
                domain: nil,
                isIdle: true,
                idleSeconds: idleSeconds
            )
        }

        var windowTitle = Self.readFocusedWindowTitle(pid: frontApp.pid)
        var urlString: String?
        var domain: String?

        if let kind = Self.supportedBrowsers[frontApp.bundleId], !isAutomationDenied(frontApp.bundleId) {
            if let tab = await fetchBrowserActiveTab(bundleId: frontApp.bundleId, kind: kind) {
                urlString = tab.url
                domain = RuleEngine.extractDomain(from: tab.url)
                if !tab.title.isEmpty {
                    windowTitle = tab.title
                }
            }
        }

        return ActivitySnapshot(
            timestamp: now,
            appName: frontApp.name,
            bundleId: frontApp.bundleId,
            windowTitle: windowTitle,
            url: urlString,
            domain: domain,
            isIdle: false,
            idleSeconds: idleSeconds
        )
    }

    private func isAutomationDenied(_ bundleId: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return _automationDeniedBundles.contains(bundleId)
    }

    private func markAutomationDenied(_ bundleId: String) {
        lock.lock()
        _automationDeniedBundles.insert(bundleId)
        lock.unlock()
    }

    private func fetchBrowserActiveTab(bundleId: String, kind: BrowserKind) async -> (url: String, title: String)? {
        let scriptSource: String
        switch kind {
        case .chromium:
            scriptSource = """
            tell application id "\(bundleId)"
                if (count of windows) > 0 then
                    set t to active tab of front window
                    return (URL of t) & "\n" & (title of t)
                end if
            end tell
            return ""
            """
        case .safari:
            scriptSource = """
            tell application id "\(bundleId)"
                if (count of windows) > 0 then
                    set t to current tab of front window
                    return (URL of t) & "\n" & (name of t)
                end if
            end tell
            return ""
            """
        }

        return await withCheckedContinuation { continuation in
            appleScriptQueue.async { [weak self] in
                guard let script = NSAppleScript(source: scriptSource) else {
                    continuation.resume(returning: nil)
                    return
                }
                var errorDict: NSDictionary?
                let output = script.executeAndReturnError(&errorDict)
                if let err = errorDict {
                    if let code = err[NSAppleScript.errorNumber] as? Int, code == -1743 {
                        self?.markAutomationDenied(bundleId)
                    }
                    continuation.resume(returning: nil)
                    return
                }
                guard let raw = output.stringValue, !raw.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                let parts = raw.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                let url = parts.first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
                guard !url.isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: (url: url, title: title))
            }
        }
    }

    private static func readFocusedWindowTitle(pid: pid_t) -> String {
        guard pid > 0, AXIsProcessTrusted() else { return "" }
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindowRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef)
        guard err == .success, let windowRef = focusedWindowRef else { return "" }
        let windowElement = windowRef as! AXUIElement

        var titleRef: CFTypeRef?
        let titleErr = AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleRef)
        if titleErr == .success, let title = titleRef as? String {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        if let lockedNum = dict["CGSSessionScreenIsLocked"] as? NSNumber {
            return lockedNum.boolValue
        }
        return false
    }

    private static func systemIdleSeconds() -> TimeInterval {
        // kCGAnyInputEventType == ~0 (UInt32.max)
        if let anyInput = CGEventType(rawValue: UInt32.max) {
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        }
        let mouseMove = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let keyDown = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let leftClick = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return min(mouseMove, keyDown, leftClick)
    }
}
