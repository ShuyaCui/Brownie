import AppKit
import BrownieCore
import SwiftUI

/// Native drag handle so the borderless floating panel drags smoothly across macOS 14–27
/// and also responds to right-click / Control-click context menus.
struct PanelDragArea: NSViewRepresentable {
    var makeContextMenu: (() -> NSMenu)? = nil

    func makeNSView(context: Context) -> DragHandleNSView {
        let view = DragHandleNSView()
        view.makeContextMenu = makeContextMenu
        return view
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {
        nsView.makeContextMenu = makeContextMenu
    }

    final class DragHandleNSView: NSView {
        var makeContextMenu: (() -> NSMenu)?

        override var mouseDownCanMoveWindow: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let hit = super.hitTest(point) else { return nil }
            if let window,
               window.styleMask.contains(.resizable),
               window.minSize != window.maxSize {
                let winPt = superview?.convert(point, to: nil) ?? convert(point, to: nil)
                let bounds = window.contentLayoutRect
                let edgeInset: CGFloat = 6
                if winPt.x <= bounds.minX + edgeInset
                    || winPt.x >= bounds.maxX - edgeInset
                    || winPt.y >= bounds.maxY - edgeInset {
                    return nil
                }
            }
            return hit
        }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control), let menu = makeContextMenu?() {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            window?.performDrag(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            makeContextMenu?()
        }
    }
}

/// Subtle bottom-right resize grip so borderless floating panels are easy to resize diagonally.
struct PanelResizeHandle: NSViewRepresentable {
    var onResizeStart: (() -> Void)? = nil
    var onResizeChange: ((NSRect) -> Void)? = nil
    var onResizeEnd: ((NSRect) -> Void)? = nil

    func makeNSView(context: Context) -> ResizeGripNSView {
        let view = ResizeGripNSView()
        view.onResizeStart = onResizeStart
        view.onResizeChange = onResizeChange
        view.onResizeEnd = onResizeEnd
        return view
    }

    func updateNSView(_ nsView: ResizeGripNSView, context: Context) {
        nsView.onResizeStart = onResizeStart
        nsView.onResizeChange = onResizeChange
        nsView.onResizeEnd = onResizeEnd
    }

    final class ResizeGripNSView: NSView {
        var onResizeStart: (() -> Void)?
        var onResizeChange: ((NSRect) -> Void)?
        var onResizeEnd: ((NSRect) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            if #available(macOS 15.0, *) {
                addCursorRect(bounds, cursor: NSCursor.frameResize(position: .bottomRight, directions: .all))
            } else {
                addCursorRect(bounds, cursor: .crosshair)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            NSColor.tertiaryLabelColor.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.2
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: bounds.maxX - 9.5, y: bounds.minY + 3.0))
            path.line(to: NSPoint(x: bounds.maxX - 3.0, y: bounds.minY + 9.5))
            path.move(to: NSPoint(x: bounds.maxX - 6.0, y: bounds.minY + 3.0))
            path.line(to: NSPoint(x: bounds.maxX - 3.0, y: bounds.minY + 6.0))
            path.stroke()
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            let initialMouse = NSEvent.mouseLocation
            let initialFrame = window.frame
            let visibleFrame = window.screen?.visibleFrame
                ?? NSScreen.main?.visibleFrame
                ?? NSScreen.screens.first?.visibleFrame

            let minW = window.minSize.width
            let minH = window.minSize.height
            let maxWLimit: CGFloat
            let maxHLimit: CGFloat
            if let visibleFrame {
                let maxAvailableRight = (visibleFrame.maxX - 8) - initialFrame.minX
                let maxAvailableDown = initialFrame.maxY - (visibleFrame.minY + 8)
                maxWLimit = max(minW, min(window.maxSize.width, maxAvailableRight))
                maxHLimit = max(minH, min(window.maxSize.height, maxAvailableDown))
            } else {
                maxWLimit = window.maxSize.width
                maxHLimit = window.maxSize.height
            }

            let changeHandler = onResizeChange
            let endHandler = onResizeEnd
            onResizeStart?()
            defer {
                endHandler?(window.frame)
            }

            window.trackEvents(
                matching: [.leftMouseDragged, .leftMouseUp],
                timeout: Double.greatestFiniteMagnitude,
                mode: .eventTracking
            ) { trackedEvent, stop in
                guard let trackedEvent else {
                    stop.pointee = true
                    return
                }
                if trackedEvent.type == .leftMouseUp {
                    stop.pointee = true
                    return
                }
                guard trackedEvent.type == .leftMouseDragged else { return }

                let current = NSEvent.mouseLocation
                let dx = current.x - initialMouse.x
                let dy = current.y - initialMouse.y
                let newW = min(max(initialFrame.width + dx, minW), maxWLimit)
                let newH = min(max(initialFrame.height - dy, minH), maxHLimit)
                let newY = initialFrame.maxY - newH
                guard initialFrame.minX.isFinite, newY.isFinite, newW.isFinite, newH.isFinite else {
                    return
                }

                let nextFrame = NSRect(
                    x: initialFrame.minX.rounded(),
                    y: newY.rounded(),
                    width: newW.rounded(),
                    height: newH.rounded()
                )
                window.setFrame(nextFrame, display: true)
                window.invalidateShadow()
                changeHandler?(nextFrame)
            }
        }
    }
}

/// Manages Brownie's unified floating `NSPanel`, supporting both always-on-top cross-Space
/// desktop floating mode and menu-bar-anchored popover mode.
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private static let defaultFullSize = CGSize(
        width: FloatingPanelSizing.defaultFullSize.width,
        height: FloatingPanelSizing.defaultFullSize.height
    )
    private static let fullMinSize = CGSize(
        width: FloatingPanelSizing.fullMinSize.width,
        height: FloatingPanelSizing.fullMinSize.height
    )
    private static let fullMaxSize = CGSize(
        width: FloatingPanelSizing.fullMaxSize.width,
        height: FloatingPanelSizing.fullMaxSize.height
    )
    private static let defaultMiniSize = CGSize(width: 120, height: 40)

    private let store: SessionStore
    private let onOpenQuickNote: (String?) -> Void

    private var panel: KeyableNonActivatingPanel?
    private var didSetInitialPosition: Bool = false
    private var lastMiniSize: CGSize = FloatingPanelController.defaultMiniSize
    private var lastFullPanelSize: CGSize? = nil
    private var currentRenderedMiniMode: Bool = false
    private var pendingPersistFrame: NSRect? = nil
    private var pendingPersistWorkItem: DispatchWorkItem? = nil
    private var isApplyingProgrammaticFrame: Bool = false
    private var isUserResizingViaHandle: Bool = false
    private var pendingMiniTargetSize: CGSize? = nil
    private var isMiniResizeScheduled: Bool = false
    private var isModeSyncScheduled: Bool = false

    private var isMiniMode: Bool {
        store.settings.isMiniCollapsed && store.settings.isFloatingPinned
    }

    var isPanelVisible: Bool {
        panel?.isVisible == true
    }

    init(store: SessionStore, onOpenQuickNote: @escaping (String?) -> Void) {
        self.store = store
        self.onOpenQuickNote = onOpenQuickNote
        super.init()
    }

    func show(anchoredTo statusButton: NSStatusBarButton? = nil) {
        let targetPanel = ensurePanel()
        applyFloatingConfiguration(to: targetPanel)
        if currentRenderedMiniMode != isMiniMode {
            applyCurrentPanelMode()
        }

        if store.settings.isFloatingPinned {
            if !didSetInitialPosition {
                restoreOrPlaceInitialPosition(for: targetPanel)
                didSetInitialPosition = true
            } else {
                clampOriginIntoVisibleScreen(for: targetPanel)
            }
            targetPanel.orderFrontRegardless()
        } else {
            position(targetPanel, anchoredTo: statusButton)
            targetPanel.orderFrontRegardless()
            targetPanel.makeKeyAndOrderFront(nil)
        }

        targetPanel.invalidateShadow()
    }

    func toggle(anchoredTo statusButton: NSStatusBarButton?) {
        if let panel, panel.isVisible {
            hide()
        } else {
            show(anchoredTo: statusButton)
        }
    }

    func hide() {
        flushPendingFramePersistence()
        panel?.orderOut(nil)
    }

    func resetPosition() {
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        pendingPersistFrame = nil
        lastFullPanelSize = nil
        didSetInitialPosition = false
        store.clearFloatingOrigin()
        let targetPanel = ensurePanel()
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame
        let targetSize = isMiniMode ? lastMiniSize : resolvedFullPanelSize(for: visibleFrame)
        isApplyingProgrammaticFrame = true
        if isMiniMode {
            targetPanel.minSize = targetSize
            targetPanel.maxSize = targetSize
        } else {
            targetPanel.minSize = Self.fullMinSize
            targetPanel.maxSize = Self.fullMaxSize
        }
        currentRenderedMiniMode = isMiniMode
        targetPanel.setContentSize(targetSize)
        isApplyingProgrammaticFrame = false
        placeTopRight(for: targetPanel)
        didSetInitialPosition = true
        show()
    }

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let visibilityItem = NSMenuItem(
            title: isPanelVisible ? "隐藏浮窗" : "显示浮窗",
            action: #selector(menuToggleVisibility),
            keyEquivalent: ""
        )
        visibilityItem.target = self
        menu.addItem(visibilityItem)

        let miniItem = NSMenuItem(
            title: store.settings.isMiniCollapsed ? "展开完整面板" : "收起为迷你浮标",
            action: #selector(menuToggleMini),
            keyEquivalent: ""
        )
        miniItem.target = self
        menu.addItem(miniItem)

        let pinItem = NSMenuItem(
            title: "悬浮置顶（跨 App 显示）",
            action: #selector(menuTogglePinned),
            keyEquivalent: ""
        )
        pinItem.state = store.settings.isFloatingPinned ? .on : .off
        pinItem.target = self
        menu.addItem(pinItem)

        let resetItem = NSMenuItem(
            title: "重置浮窗位置与大小",
            action: #selector(menuResetPosition),
            keyEquivalent: ""
        )
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        let updateTitle: String
        if let manifest = store.availableUpdateManifest {
            updateTitle = "更新到 v\(manifest.version)…"
        } else {
            updateTitle = "检查更新…"
        }
        let updateItem = NSMenuItem(
            title: updateTitle,
            action: #selector(menuUpdateAction),
            keyEquivalent: ""
        )
        updateItem.target = self
        menu.addItem(updateItem)

        let quitItem = NSMenuItem(
            title: "退出 Brownie",
            action: #selector(menuQuitApp),
            keyEquivalent: ""
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func menuToggleVisibility() {
        if isPanelVisible {
            hide()
        } else {
            show()
        }
    }

    @objc private func menuToggleMini() {
        store.toggleMiniCollapsed()
        if !isPanelVisible {
            show()
        }
    }

    @objc private func menuTogglePinned() {
        store.toggleFloatingPinned()
    }

    @objc private func menuResetPosition() {
        resetPosition()
    }

    @objc private func menuUpdateAction() {
        if store.availableUpdateManifest != nil {
            store.installAvailableUpdate()
        } else {
            if !isPanelVisible {
                show()
            }
            store.checkForUpdates(manual: true)
        }
    }

    @objc private func menuQuitApp() {
        NSApplication.shared.terminate(nil)
    }

    func updateMiniSize(_ size: CGSize) {
        guard isMiniMode,
              size.width.isFinite, size.height.isFinite,
              size.width > 20, size.height > 20 else {
            return
        }
        captureFullSizeBeforeCollapsingIfNeeded()
        let targetW = min(max(ceil(size.width), 104), 360)
        let targetH = min(max(ceil(size.height), 36), 56)
        let targetSize = CGSize(width: targetW, height: targetH)
        lastMiniSize = targetSize
        pendingMiniTargetSize = targetSize

        guard !isMiniResizeScheduled else { return }
        isMiniResizeScheduled = true
        DispatchQueue.main.async {
            Task { @MainActor [weak self] in
                self?.flushPendingMiniResize()
            }
        }
    }

    private func flushPendingMiniResize() {
        isMiniResizeScheduled = false
        guard let targetSize = pendingMiniTargetSize else { return }
        pendingMiniTargetSize = nil
        applyMiniSize(targetSize)
    }

    private func applyMiniSize(_ targetSize: CGSize) {
        guard isMiniMode, let panel else { return }
        captureFullSizeBeforeCollapsingIfNeeded()
        let targetW = targetSize.width
        let targetH = targetSize.height
        let oldFrame = panel.frame
        let screen = screenForFrame(oldFrame)
        let visibleFrame = screen?.visibleFrame

        // Keep top edge pinned and right edge inside screen bounds.
        var newX = oldFrame.minX
        var newY = oldFrame.maxY - targetH
        if let visibleFrame {
            if newX + targetW > visibleFrame.maxX - 8 {
                newX = oldFrame.maxX - targetW
            }
            newX = min(max(newX, visibleFrame.minX + 8), max(visibleFrame.minX + 8, visibleFrame.maxX - targetW - 8))
            newY = max(newY, visibleFrame.minY + 8)
            if newY + targetH > visibleFrame.maxY - 8 {
                newY = visibleFrame.maxY - targetH - 8
            }
        }

        guard newX.isFinite, newY.isFinite, targetW.isFinite, targetH.isFinite else {
            return
        }

        let newFrame = NSRect(x: newX.rounded(), y: newY.rounded(), width: targetW, height: targetH)
        guard abs(oldFrame.width - targetW) > 0.5 || abs(oldFrame.height - targetH) > 0.5
            || panel.minSize != targetSize || panel.maxSize != targetSize else {
            currentRenderedMiniMode = true
            return
        }

        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = false }
        currentRenderedMiniMode = true
        panel.minSize = targetSize
        panel.maxSize = targetSize
        panel.setFrame(newFrame, display: false)
        panel.contentView?.needsLayout = true
        panel.invalidateShadow()
    }

    func syncPanelMode() {
        if isMiniMode {
            captureFullSizeBeforeCollapsingIfNeeded()
        } else {
            pendingMiniTargetSize = nil
        }
        guard !isModeSyncScheduled else { return }
        isModeSyncScheduled = true
        DispatchQueue.main.async {
            Task { @MainActor [weak self] in
                self?.applyCurrentPanelMode()
            }
        }
    }

    private func applyCurrentPanelMode() {
        isModeSyncScheduled = false
        guard let panel else { return }

        if isMiniMode {
            captureFullSizeBeforeCollapsingIfNeeded()
        } else {
            pendingMiniTargetSize = nil
        }

        let oldFrame = panel.frame
        let visibleFrame = screenForFrame(oldFrame)?.visibleFrame
        let targetSize: CGSize
        if isMiniMode {
            targetSize = lastMiniSize
        } else {
            targetSize = resolvedFullPanelSize(for: visibleFrame)
        }

        let targetW = targetSize.width
        let targetH = targetSize.height
        var newX = oldFrame.minX
        var newY = oldFrame.maxY - targetH

        if let visibleFrame {
            if isMiniMode && oldFrame.midX > visibleFrame.midX {
                newX = oldFrame.maxX - targetW
            } else if newX + targetW > visibleFrame.maxX - 8 {
                newX = oldFrame.maxX - targetW
            }
            newX = min(max(newX, visibleFrame.minX + 8), max(visibleFrame.minX + 8, visibleFrame.maxX - targetW - 8))
            newY = max(newY, visibleFrame.minY + 8)
            if newY + targetH > visibleFrame.maxY - 8 {
                newY = visibleFrame.maxY - targetH - 8
            }
        }

        guard newX.isFinite, newY.isFinite, targetW.isFinite, targetH.isFinite else {
            return
        }

        let newFrame = NSRect(x: newX.rounded(), y: newY.rounded(), width: targetW, height: targetH)
        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = false }
        currentRenderedMiniMode = isMiniMode
        if isMiniMode {
            panel.minSize = targetSize
            panel.maxSize = targetSize
        } else {
            panel.minSize = Self.fullMinSize
            panel.maxSize = Self.fullMaxSize
        }
        panel.setFrame(newFrame, display: false)
        panel.contentView?.needsLayout = true
        panel.invalidateShadow()
    }

    private func resolvedFullPanelSize(for visibleFrame: NSRect?) -> CGSize {
        let inMemory = lastFullPanelSize.map {
            FloatingPanelSize(width: Double($0.width), height: Double($0.height))
        }
        let resolved = FloatingPanelSizing.resolveFullPanelSize(
            inMemory: inMemory,
            persistedWidth: store.settings.floatingWindowWidth,
            persistedHeight: store.settings.floatingWindowHeight,
            visibleMaxWidth: visibleFrame.map { Double($0.width) },
            visibleMaxHeight: visibleFrame.map { Double($0.height) }
        )
        return CGSize(width: resolved.width, height: resolved.height)
    }

    private func captureFullSizeBeforeCollapsingIfNeeded() {
        guard isMiniMode, !currentRenderedMiniMode, let panel else { return }
        recordFullPanelFrame(panel.frame, persistImmediately: true)
    }

    private func recordFullPanelFrame(_ frame: NSRect, persistImmediately: Bool) {
        guard frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              FloatingPanelSizing.isValidFullPanelSize(width: Double(frame.width), height: Double(frame.height)) else {
            return
        }
        let roundedFrame = NSRect(
            x: frame.origin.x.rounded(),
            y: frame.origin.y.rounded(),
            width: frame.width.rounded(),
            height: frame.height.rounded()
        )
        lastFullPanelSize = roundedFrame.size

        if persistImmediately {
            pendingPersistWorkItem?.cancel()
            pendingPersistWorkItem = nil
            pendingPersistFrame = nil
            store.updateFloatingFrame(
                x: Double(roundedFrame.origin.x),
                y: Double(roundedFrame.origin.y),
                width: Double(roundedFrame.width),
                height: Double(roundedFrame.height)
            )
            return
        }

        pendingPersistFrame = roundedFrame
        pendingPersistWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.flushPendingFramePersistence()
            }
        }
        pendingPersistWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: workItem)
    }

    func flushPendingFramePersistence() {
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        guard let frame = pendingPersistFrame else { return }
        pendingPersistFrame = nil
        guard frame.origin.x.isFinite,
              frame.origin.y.isFinite,
              FloatingPanelSizing.isValidFullPanelSize(width: Double(frame.width), height: Double(frame.height)) else {
            return
        }
        store.updateFloatingFrame(
            x: Double(frame.origin.x.rounded()),
            y: Double(frame.origin.y.rounded()),
            width: Double(frame.width.rounded()),
            height: Double(frame.height.rounded())
        )
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard !store.settings.isFloatingPinned else {
            return
        }
        guard let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel else {
            return
        }
        hide()
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingProgrammaticFrame,
              !isUserResizingViaHandle,
              store.settings.isFloatingPinned,
              let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel else {
            return
        }
        if pendingPersistFrame != nil {
            pendingPersistFrame?.origin = NSPoint(
                x: panel.frame.origin.x.rounded(),
                y: panel.frame.origin.y.rounded()
            )
        }
        store.updateFloatingOrigin(x: Double(panel.frame.origin.x), y: Double(panel.frame.origin.y))
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUserResizingViaHandle,
              let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel,
              FloatingPanelSizing.shouldRecordUserResize(
                  isApplyingProgrammaticFrame: isApplyingProgrammaticFrame,
                  isMiniMode: isMiniMode,
                  currentRenderedMiniMode: currentRenderedMiniMode,
                  width: Double(panel.frame.width),
                  height: Double(panel.frame.height)
              ) else {
            return
        }
        panel.invalidateShadow()
        recordFullPanelFrame(panel.frame, persistImmediately: !panel.inLiveResize)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel,
              FloatingPanelSizing.shouldRecordUserResize(
                  isApplyingProgrammaticFrame: isApplyingProgrammaticFrame,
                  isMiniMode: isMiniMode,
                  currentRenderedMiniMode: currentRenderedMiniMode,
                  width: Double(panel.frame.width),
                  height: Double(panel.frame.height)
              ) else {
            return
        }
        recordFullPanelFrame(panel.frame, persistImmediately: true)
    }

    // MARK: - Panel Construction & Positioning

    private func ensurePanel() -> KeyableNonActivatingPanel {
        if let panel {
            return panel
        }

        if let savedW = store.settings.floatingWindowWidth,
           let savedH = store.settings.floatingWindowHeight,
           FloatingPanelSizing.isValidFullPanelSize(width: savedW, height: savedH) {
            lastFullPanelSize = CGSize(width: savedW.rounded(), height: savedH.rounded())
        }
        currentRenderedMiniMode = isMiniMode

        let initialSize: CGSize = isMiniMode
            ? lastMiniSize
            : resolvedFullPanelSize(for: (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame)

        let created = KeyableNonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: initialSize.width, height: initialSize.height),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        applyFloatingConfiguration(to: created)
        if isMiniMode {
            created.minSize = initialSize
            created.maxSize = initialSize
        } else {
            created.minSize = Self.fullMinSize
            created.maxSize = Self.fullMaxSize
        }
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.isRestorable = false
        created.delegate = self

        let rootView = PopoverContentView(
            store: store,
            onOpenQuickNote: onOpenQuickNote,
            onMiniPreferredSizeChange: { [weak self] size in
                self?.updateMiniSize(size)
            },
            onPanelModeChange: { [weak self] in
                self?.syncPanelMode()
            },
            onResizeHandleStart: { [weak self] in
                self?.isUserResizingViaHandle = true
            },
            onResizeHandleChange: { [weak self] frame in
                self?.recordFullPanelFrame(frame, persistImmediately: false)
            },
            onResizeHandleEnd: { [weak self] frame in
                guard let self else { return }
                self.isUserResizingViaHandle = false
                self.recordFullPanelFrame(frame, persistImmediately: true)
            },
            onHidePanel: { [weak self] in
                self?.hide()
            },
            onResetPosition: { [weak self] in
                self?.resetPosition()
            },
            makeContextMenu: { [weak self] in
                self?.makeContextMenu() ?? NSMenu()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = NSRect(origin: .zero, size: initialSize)
        created.contentView = hostingView

        self.panel = created
        return created
    }

    private func applyFloatingConfiguration(to targetPanel: KeyableNonActivatingPanel) {
        targetPanel.level = .floating
        targetPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        targetPanel.hidesOnDeactivate = false
    }

    private func restoreOrPlaceInitialPosition(for targetPanel: NSPanel) {
        if let savedX = store.settings.floatingWindowX,
           let savedY = store.settings.floatingWindowY {
            let candidate = NSPoint(x: savedX, y: savedY)
            let targetScreen = NSScreen.screens.first(where: {
                $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(candidate)
            }) ?? NSScreen.main ?? NSScreen.screens.first

            if let visibleFrame = targetScreen?.visibleFrame {
                let width = targetPanel.frame.width
                let height = targetPanel.frame.height
                let clampedX = min(max(candidate.x, visibleFrame.minX + 8), max(visibleFrame.minX + 8, visibleFrame.maxX - width - 8))
                let clampedY = min(max(candidate.y, visibleFrame.minY + 8), max(visibleFrame.minY + 8, visibleFrame.maxY - height - 8))
                setOriginProgrammatically(NSPoint(x: clampedX.rounded(), y: clampedY.rounded()), on: targetPanel)
                return
            }
        }

        placeTopRight(for: targetPanel)
    }

    private func placeTopRight(for targetPanel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }

        let x = visibleFrame.maxX - targetPanel.frame.width - 16
        let y = visibleFrame.maxY - targetPanel.frame.height - 16
        setOriginProgrammatically(NSPoint(x: x.rounded(), y: y.rounded()), on: targetPanel)
    }

    private func position(_ targetPanel: NSPanel, anchoredTo statusButton: NSStatusBarButton?) {
        guard let statusButton, let buttonWindow = statusButton.window else {
            placeTopRight(for: targetPanel)
            return
        }

        let buttonRectInWindow = statusButton.convert(statusButton.bounds, to: nil)
        let buttonScreenRect = buttonWindow.convertToScreen(buttonRectInWindow)
        let screen = buttonWindow.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(NSPoint(x: buttonScreenRect.midX, y: buttonScreenRect.midY), $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visibleFrame = screen?.visibleFrame else {
            placeTopRight(for: targetPanel)
            return
        }

        let width = targetPanel.frame.width
        let height = targetPanel.frame.height
        let idealX = buttonScreenRect.midX - (width / 2.0)
        let clampedX = min(max(idealX, visibleFrame.minX + 8), max(visibleFrame.minX + 8, visibleFrame.maxX - width - 8))
        let idealY = buttonScreenRect.minY - height - 6
        let clampedY = max(visibleFrame.minY + 8, min(idealY, visibleFrame.maxY - height - 6))
        setOriginProgrammatically(NSPoint(x: clampedX.rounded(), y: clampedY.rounded()), on: targetPanel)
    }

    private func clampOriginIntoVisibleScreen(for targetPanel: NSPanel) {
        guard let visibleFrame = screenForFrame(targetPanel.frame)?.visibleFrame else { return }
        let frame = targetPanel.frame
        let clampedX = min(max(frame.minX, visibleFrame.minX + 8), max(visibleFrame.minX + 8, visibleFrame.maxX - frame.width - 8))
        let clampedY = min(max(frame.minY, visibleFrame.minY + 8), max(visibleFrame.minY + 8, visibleFrame.maxY - frame.height - 8))
        if abs(clampedX - frame.minX) > 0.5 || abs(clampedY - frame.minY) > 0.5 {
            setOriginProgrammatically(NSPoint(x: clampedX.rounded(), y: clampedY.rounded()), on: targetPanel)
        }
    }

    private func setOriginProgrammatically(_ origin: NSPoint, on targetPanel: NSPanel) {
        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = false }
        targetPanel.setFrameOrigin(origin)
    }

    private func screenForFrame(_ frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first(where: { NSMouseInRect(center, $0.frame, false) })
            ?? NSScreen.screens.first(where: { $0.frame.intersects(frame) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
