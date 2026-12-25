import AppKit
import ApplicationServices
import BrownieCore
import CoreGraphics
import Foundation

enum AntigravityDesktopSyncState: Equatable, Sendable {
    case disabled
    case permissionRequired
    case appNotRunning
    case windowHidden
    case active(totalCount: Int, activeCount: Int)
}

struct AntigravityDesktopPollOutput: Sendable {
    let state: AntigravityDesktopSyncState
    let result: DesktopParseResult?
    let timestamp: Date
}

/// Polls the Antigravity Desktop app (`com.google.antigravity`) via macOS Accessibility
/// (`AXUIElement`) on a private serial queue and emits only `Sendable` snapshots.
final class AntigravityDesktopObserver: @unchecked Sendable {
    static let antigravityBundleId = "com.google.antigravity"

    private let queue = DispatchQueue(label: "com.brownie.ax.antigravity", qos: .utility)

    private var _onPoll: (@MainActor @Sendable (AntigravityDesktopPollOutput) -> Void)?
    private var timer: DispatchSourceTimer?
    private var isRunning: Bool = false
    private var configuredPID: pid_t?

    private static let pollIntervalSeconds: TimeInterval = 2.0
    private static let maxWalkDepth = 18
    private static let maxWalkNodes = 600

    var onPoll: (@MainActor @Sendable (AntigravityDesktopPollOutput) -> Void)? {
        get { queue.sync { _onPoll } }
        set { queue.sync { _onPoll = newValue } }
    }

    deinit {
        timer?.cancel()
        timer = nil
    }

    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    @MainActor
    static func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        if !trusted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    func stop() {
        queue.sync {
            stopOnQueue()
        }
    }

    func pollNow() {
        queue.async { [weak self] in
            self?.performPollOnQueue()
        }
    }

    func focusConversation(
        sessionId: String,
        title: String,
        completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else {
                Task { @MainActor in completion(false) }
                return
            }
            let pressed = self.focusConversationOnQueue(sessionId: sessionId, title: title)
            Task { @MainActor in
                completion(pressed)
            }
        }
    }

    func captureDiagnosticReport(completion: @escaping @MainActor @Sendable (String) -> Void) {
        queue.async { [weak self] in
            let report = self?.buildDiagnosticReportOnQueue() ?? "OBSERVER_DEALLOCATED"
            Task { @MainActor in
                completion(report)
            }
        }
    }

    // MARK: - Queue-Isolated Lifecycle

    private func startOnQueue() {
        guard !isRunning else {
            performPollOnQueue()
            return
        }
        isRunning = true

        let newTimer = DispatchSource.makeTimerSource(queue: queue)
        newTimer.schedule(
            deadline: .now() + 0.1,
            repeating: Self.pollIntervalSeconds,
            leeway: .milliseconds(300)
        )
        newTimer.setEventHandler { [weak self] in
            self?.performPollOnQueue()
        }
        timer = newTimer
        newTimer.resume()
    }

    private func stopOnQueue() {
        isRunning = false
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
        configuredPID = nil
        emitOnQueue(
            AntigravityDesktopPollOutput(
                state: .disabled,
                result: nil,
                timestamp: Date()
            )
        )
    }

    private func performPollOnQueue() {
        guard isRunning else { return }

        guard Self.isAccessibilityTrusted() else {
            configuredPID = nil
            emitOnQueue(
                AntigravityDesktopPollOutput(
                    state: .permissionRequired,
                    result: nil,
                    timestamp: Date()
                )
            )
            return
        }

        guard let target = findAntigravityApp() else {
            configuredPID = nil
            emitOnQueue(
                AntigravityDesktopPollOutput(
                    state: .appNotRunning,
                    result: nil,
                    timestamp: Date()
                )
            )
            return
        }

        let appEl = AXUIElementCreateApplication(target.processIdentifier)
        ensureElectronAXEnabled(appEl: appEl, pid: target.processIdentifier)

        guard let window = locateWindow(for: appEl).window else {
            emitOnQueue(
                AntigravityDesktopPollOutput(
                    state: .windowHidden,
                    result: nil,
                    timestamp: Date()
                )
            )
            return
        }

        let tree = captureTree(from: window)
        let parsed = DesktopSidebarParser.parse(
            windowFrame: tree.windowFrame,
            windowTitle: tree.windowTitle,
            nodes: tree.snapshots
        )
        let activeCount = parsed.conversations.filter(\.shouldSurface).count
        emitOnQueue(
            AntigravityDesktopPollOutput(
                state: .active(totalCount: parsed.conversations.count, activeCount: activeCount),
                result: parsed,
                timestamp: Date()
            )
        )
    }

    private func emitOnQueue(_ output: AntigravityDesktopPollOutput) {
        guard let callback = _onPoll else { return }
        Task { @MainActor in
            callback(output)
        }
    }

    // MARK: - Focus Conversation via AXPress

    private func focusConversationOnQueue(sessionId: String, title: String) -> Bool {
        guard Self.isAccessibilityTrusted() else { return false }
        guard let target = findAntigravityApp() else { return false }

        let appEl = AXUIElementCreateApplication(target.processIdentifier)
        ensureElectronAXEnabled(appEl: appEl, pid: target.processIdentifier)

        var window = locateWindow(for: appEl).window
        if window == nil {
            Thread.sleep(forTimeInterval: 0.18)
            window = locateWindow(for: appEl).window
        }
        guard let activeWindow = window else { return false }

        let tree = captureTree(from: activeWindow)
        let parsed = DesktopSidebarParser.parse(
            windowFrame: tree.windowFrame,
            windowTitle: tree.windowTitle,
            nodes: tree.snapshots
        )

        guard let match = findConversationToFocus(
            in: parsed.conversations,
            sessionId: sessionId,
            title: title
        ), match.nodeIndex >= 0, match.nodeIndex < tree.elements.count else {
            return false
        }

        return pressElementOrAncestor(
            startIndex: match.nodeIndex,
            snapshots: tree.snapshots,
            elements: tree.elements
        )
    }

    private func findConversationToFocus(
        in conversations: [DesktopConversationSnapshot],
        sessionId: String,
        title: String
    ) -> DesktopConversationSnapshot? {
        let pressable = conversations.filter { $0.nodeIndex >= 0 }
        if let exactId = pressable.first(where: { $0.sessionId == sessionId }) {
            return exactId
        }

        let targetNorm = DesktopSidebarParser.normalizeTitleForMatching(title)
        guard !targetNorm.isEmpty else { return nil }

        if let exactTitle = pressable.first(where: {
            DesktopSidebarParser.normalizeTitleForMatching($0.title) == targetNorm
        }) {
            return exactTitle
        }

        if targetNorm.count >= 3 {
            if let partial = pressable.first(where: {
                let candidate = DesktopSidebarParser.normalizeTitleForMatching($0.title)
                return candidate.count >= 3 && (candidate.contains(targetNorm) || targetNorm.contains(candidate))
            }) {
                return partial
            }
        }

        return nil
    }

    private func pressElementOrAncestor(
        startIndex: Int,
        snapshots: [AXNodeSnapshot],
        elements: [AXUIElement]
    ) -> Bool {
        var currentIndex: Int? = startIndex
        var levelsChecked = 0
        while let idx = currentIndex, idx >= 0, idx < snapshots.count, idx < elements.count, levelsChecked <= 2 {
            let el = elements[idx]
            if AXUIElementPerformAction(el, "AXPress" as CFString) == .success {
                return true
            }
            currentIndex = snapshots[idx].parentIndex
            levelsChecked += 1
        }
        return false
    }

    // MARK: - Diagnostic Report

    private func buildDiagnosticReportOnQueue() -> String {
        var lines: [String] = []
        let trusted = Self.isAccessibilityTrusted()
        lines.append("AX_TRUSTED: \(trusted)")

        guard let target = findAntigravityApp() else {
            lines.append("APP: NOT_RUNNING (\(Self.antigravityBundleId))")
            return lines.joined(separator: "\n")
        }

        lines.append(
            "APP: \(target.localizedName ?? "?") | bundle=\(target.bundleIdentifier ?? "?") | pid=\(target.processIdentifier) | hidden=\(target.isHidden) | active=\(target.isActive)"
        )

        if let windowList = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            var cgCount = 0
            for info in windowList {
                guard (info[kCGWindowOwnerPID as String] as? Int32) == target.processIdentifier else { continue }
                let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
                guard layer == 0 else { continue }
                let onScreen = (info[kCGWindowIsOnscreen as String] as? Int) ?? 0
                let name = (info[kCGWindowName as String] as? String) ?? ""
                let boundsDesc = info[kCGWindowBounds as String].map { String(describing: $0) } ?? "{}"
                lines.append("CGWIN: onScreen=\(onScreen) name=\"\(name)\" bounds=\(boundsDesc)")
                cgCount += 1
            }
            if cgCount == 0 {
                lines.append("CGWIN: none (layer=0)")
            }
        }

        guard trusted else {
            return lines.joined(separator: "\n")
        }

        let appEl = AXUIElementCreateApplication(target.processIdentifier)
        let manualErr = AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        let enhancedErr = AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        configuredPID = target.processIdentifier
        lines.append("SET_MANUAL: \(manualErr.rawValue) | SET_ENHANCED: \(enhancedErr.rawValue)")
        Thread.sleep(forTimeInterval: 0.25)

        let lookup = locateWindow(for: appEl)
        lines.append(contentsOf: lookup.attributeDiagnostics)

        guard let win = lookup.window else {
            lines.append("WIN: NONE")
            return lines.joined(separator: "\n")
        }

        let tree = captureTree(from: win)
        let wf = tree.windowFrame
        lines.append("WIN: \(Int(wf.width))x\(Int(wf.height)) @(\(Int(wf.x)),\(Int(wf.y))) TITLE=\"\(tree.windowTitle)\"")
        lines.append("CAPTURED_NODES: \(tree.snapshots.count)")

        let parsed = DesktopSidebarParser.parse(
            windowFrame: wf,
            windowTitle: tree.windowTitle,
            nodes: tree.snapshots
        )
        let activeStatusDesc = parsed.activePaneStatus?.rawValue ?? "none"
        lines.append(
            "PARSED: total=\(parsed.conversations.count) sidebarNodes=\(parsed.sidebarNodeCount) activePaneStatus=\(activeStatusDesc)"
        )
        for conv in parsed.conversations.prefix(20) {
            lines.append(
                "  CONV: status=\(conv.status.rawValue) unread=\(conv.isUnread) sel=\(conv.isSelected) node=\(conv.nodeIndex) title=\"\(conv.title)\""
            )
        }

        let sidebarMaxX = wf.width > 0 ? min(max(wf.width * 0.34, 240.0), 420.0) : 380.0
        lines.append("NODES_SAMPLE (up to 80):")
        var sampleCount = 0
        for snap in tree.snapshots where sampleCount < 80 {
            let isSidebar = snap.frame.map { ($0.x - wf.x) < sidebarMaxX } ?? true
            let hasUsefulText = !snap.title.isEmpty
                || !snap.description.isEmpty
                || !snap.value.isEmpty
                || !snap.url.isEmpty
                || !snap.help.isEmpty
                || snap.isBusy
                || snap.role == "AXBusyIndicator"
                || snap.role == "AXProgressIndicator"
            guard hasUsefulText else { continue }
            let zone = isSidebar ? "S" : "M"
            let indent = String(repeating: " ", count: min(snap.depth, 8))
            let rectStr = snap.frame.map {
                "\(Int($0.x - wf.x)),\(Int($0.y - wf.y)) \(Int($0.width))x\(Int($0.height))"
            } ?? "-"
            let clsPart = snap.domClassList.isEmpty ? "" : " c=\(snap.domClassList.prefix(32))"
            let pressPart = snap.isPressActionable ? " [press]" : ""
            lines.append(
                "  [\(zone)]\(indent)#\(snap.index) \(snap.role) [\(rectStr)]\(pressPart) t=\"\(snap.title.prefix(28))\" d=\"\(snap.description.prefix(28))\" v=\"\(snap.value.prefix(28))\"\(clsPart)"
            )
            sampleCount += 1
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - AX Helpers

    private func findAntigravityApp() -> NSRunningApplication? {
        let matches = NSRunningApplication.runningApplications(withBundleIdentifier: Self.antigravityBundleId)
        return matches.first(where: { $0.activationPolicy == .regular }) ?? matches.first
    }

    private func ensureElectronAXEnabled(appEl: AXUIElement, pid: pid_t) {
        guard configuredPID != pid else { return }
        _ = AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        _ = AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        configuredPID = pid
        Thread.sleep(forTimeInterval: 0.25)
    }

    private struct WindowLookup {
        let window: AXUIElement?
        let attributeDiagnostics: [String]
    }

    private func locateWindow(for appEl: AXUIElement) -> WindowLookup {
        var diagnostics: [String] = []

        let (winErr, winVal) = copyAttribute(appEl, "AXWindows")
        let windows = extractAXElements(from: winVal)
        diagnostics.append("ATTR AXWindows err=\(winErr.rawValue) count=\(windows.count)")
        if let first = windows.first {
            return WindowLookup(window: first, attributeDiagnostics: diagnostics)
        }

        let (mainErr, mainVal) = copyAttribute(appEl, "AXMainWindow")
        let mainWin = extractAXElement(from: mainVal)
        diagnostics.append("ATTR AXMainWindow err=\(mainErr.rawValue) found=\(mainWin != nil)")
        if let mainWin {
            return WindowLookup(window: mainWin, attributeDiagnostics: diagnostics)
        }

        let (focusErr, focusVal) = copyAttribute(appEl, "AXFocusedWindow")
        let focusWin = extractAXElement(from: focusVal)
        diagnostics.append("ATTR AXFocusedWindow err=\(focusErr.rawValue) found=\(focusWin != nil)")
        if let focusWin {
            return WindowLookup(window: focusWin, attributeDiagnostics: diagnostics)
        }

        let (childErr, childVal) = copyAttribute(appEl, "AXChildren")
        let children = extractAXElements(from: childVal)
        diagnostics.append("ATTR AXChildren err=\(childErr.rawValue) count=\(children.count)")
        for child in children {
            if copyStringAttribute(child, "AXRole") == "AXWindow" {
                return WindowLookup(window: child, attributeDiagnostics: diagnostics)
            }
        }

        return WindowLookup(window: nil, attributeDiagnostics: diagnostics)
    }

    private struct CapturedTree {
        let windowFrame: AXRect
        let windowTitle: String
        let snapshots: [AXNodeSnapshot]
        let elements: [AXUIElement]
    }

    private func captureTree(from window: AXUIElement) -> CapturedTree {
        let windowFrame = copyFrameAttribute(window) ?? AXRect(x: 0, y: 0, width: 0, height: 0)
        let windowTitle = copyStringAttribute(window, "AXTitle")

        var snapshots: [AXNodeSnapshot] = []
        var elements: [AXUIElement] = []
        snapshots.reserveCapacity(256)
        elements.reserveCapacity(256)

        func walk(_ el: AXUIElement, parentIndex: Int?, depth: Int) {
            guard depth <= Self.maxWalkDepth, snapshots.count < Self.maxWalkNodes else { return }

            let currentIndex = snapshots.count
            let role = copyStringAttribute(el, "AXRole")
            let subrole = copyStringAttribute(el, "AXSubrole")
            let title = copyStringAttribute(el, "AXTitle")
            let desc = copyStringAttribute(el, "AXDescription")
            let value = copyStringAttribute(el, "AXValue")
            let help = copyStringAttribute(el, "AXHelp")
            let url = copyStringAttribute(el, "AXURL")
            let domClassList = copyStringAttribute(el, "AXDOMClassList")
            let domIdentifier = copyStringAttribute(el, "AXDOMIdentifier")
            let frame = copyFrameAttribute(el)
            let isSelected = copyBoolAttribute(el, "AXSelected")
            let isBusy = copyBoolAttribute(el, "AXElementBusy")
            let isPressActionable = supportsPressAction(el)

            snapshots.append(
                AXNodeSnapshot(
                    index: currentIndex,
                    parentIndex: parentIndex,
                    depth: depth,
                    role: role,
                    subrole: subrole,
                    title: title,
                    description: desc,
                    value: value,
                    help: help,
                    url: url,
                    domClassList: domClassList,
                    domIdentifier: domIdentifier,
                    frame: frame,
                    isSelected: isSelected,
                    isBusy: isBusy,
                    isPressActionable: isPressActionable
                )
            )
            elements.append(el)

            let children = extractAXElements(from: copyAttribute(el, "AXChildren").value)
            for child in children {
                if snapshots.count >= Self.maxWalkNodes { break }
                walk(child, parentIndex: currentIndex, depth: depth + 1)
            }
        }

        walk(window, parentIndex: nil, depth: 0)
        return CapturedTree(
            windowFrame: windowFrame,
            windowTitle: windowTitle,
            snapshots: snapshots,
            elements: elements
        )
    }

    private func copyAttribute(_ el: AXUIElement, _ name: String) -> (error: AXError, value: CFTypeRef?) {
        var rawValue: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &rawValue)
        return (err, err == .success ? rawValue : nil)
    }

    private func extractAXElement(from raw: CFTypeRef?) -> AXUIElement? {
        guard let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(raw, to: AXUIElement.self)
    }

    private func extractAXElements(from raw: CFTypeRef?) -> [AXUIElement] {
        guard let raw, let array = raw as? [AnyObject] else {
            return []
        }
        var result: [AXUIElement] = []
        result.reserveCapacity(array.count)
        for item in array {
            if CFGetTypeID(item) == AXUIElementGetTypeID() {
                result.append(unsafeBitCast(item, to: AXUIElement.self))
            }
        }
        return result
    }

    private func copyStringAttribute(_ el: AXUIElement, _ name: String) -> String {
        guard let value = copyAttribute(el, name).value else { return "" }
        if let str = value as? String {
            return str.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let url = value as? URL {
            return url.absoluteString
        }
        if let strings = value as? [String] {
            return strings.joined(separator: " ")
        }
        return ""
    }

    private func copyBoolAttribute(_ el: AXUIElement, _ name: String) -> Bool {
        guard let value = copyAttribute(el, name).value else { return false }
        if let boolVal = value as? Bool {
            return boolVal
        }
        if let numVal = value as? NSNumber {
            return numVal.boolValue
        }
        return false
    }

    private func copyFrameAttribute(_ el: AXUIElement) -> AXRect? {
        guard let posRef = copyAttribute(el, "AXPosition").value,
              let sizeRef = copyAttribute(el, "AXSize").value,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        let posVal = unsafeBitCast(posRef, to: AXValue.self)
        let sizeVal = unsafeBitCast(sizeRef, to: AXValue.self)
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &point),
              AXValueGetValue(sizeVal, .cgSize, &size) else {
            return nil
        }
        return AXRect(
            x: Double(point.x),
            y: Double(point.y),
            width: Double(size.width),
            height: Double(size.height)
        )
    }

    private func supportsPressAction(_ el: AXUIElement) -> Bool {
        var namesRef: CFArray?
        guard AXUIElementCopyActionNames(el, &namesRef) == .success,
              let names = namesRef as? [String] else {
            return false
        }
        return names.contains("AXPress")
    }
}
