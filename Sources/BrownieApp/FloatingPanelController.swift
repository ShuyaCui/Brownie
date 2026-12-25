import AppKit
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

/// Manages Brownie's unified floating `NSPanel`, supporting both always-on-top cross-Space
/// desktop floating mode and menu-bar-anchored popover mode.
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let store: SessionStore
    private let onOpenQuickNote: (String?) -> Void

    private var panel: KeyableNonActivatingPanel?
    private var didSetInitialPosition: Bool = false
    private var lastContentSize: CGSize = CGSize(width: 328, height: 180)
    private var isApplyingProgrammaticFrame: Bool = false
    private var pendingTargetSize: CGSize? = nil
    private var isResizeScheduled: Bool = false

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
        panel?.orderOut(nil)
    }

    func resetPosition() {
        didSetInitialPosition = false
        store.clearFloatingOrigin()
        let targetPanel = ensurePanel()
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
            title: "重置浮窗位置",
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

    func updatePanelSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite, size.width > 20, size.height > 20 else {
            return
        }
        let targetW = min(max(ceil(size.width), 104), 360)
        let targetH = min(max(ceil(size.height), 36), 680)
        let targetSize = CGSize(width: targetW, height: targetH)
        lastContentSize = targetSize
        pendingTargetSize = targetSize

        guard !isResizeScheduled else { return }
        isResizeScheduled = true
        DispatchQueue.main.async {
            Task { @MainActor [weak self] in
                self?.flushPendingPanelResize()
            }
        }
    }

    private func flushPendingPanelResize() {
        isResizeScheduled = false
        guard let targetSize = pendingTargetSize else { return }
        pendingTargetSize = nil
        applyPanelSize(targetSize)
    }

    private func applyPanelSize(_ targetSize: CGSize) {
        let targetW = targetSize.width
        let targetH = targetSize.height
        guard let panel else { return }
        let oldFrame = panel.frame
        guard abs(oldFrame.width - targetW) > 0.5 || abs(oldFrame.height - targetH) > 0.5 else {
            return
        }

        let screen = screenForFrame(oldFrame)
        let visibleFrame = screen?.visibleFrame

        // Keep top edge pinned so expanding/collapsing rows grows downward.
        var newX = oldFrame.minX
        var newY = oldFrame.maxY - targetH

        if let visibleFrame {
            // Keep right edge aligned inside the screen when expanding from mini-pill to full panel.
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
        isApplyingProgrammaticFrame = true
        defer { isApplyingProgrammaticFrame = false }
        panel.setFrame(newFrame, display: false)
        panel.invalidateShadow()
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
              store.settings.isFloatingPinned,
              let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel else {
            return
        }
        store.updateFloatingOrigin(x: Double(panel.frame.origin.x), y: Double(panel.frame.origin.y))
    }

    // MARK: - Panel Construction & Positioning

    private func ensurePanel() -> KeyableNonActivatingPanel {
        if let panel {
            return panel
        }

        let initialSize: CGSize
        if store.settings.isMiniCollapsed && store.settings.isFloatingPinned {
            initialSize = CGSize(width: 120, height: 40)
            lastContentSize = initialSize
        } else {
            initialSize = lastContentSize
        }

        let created = KeyableNonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: initialSize.width, height: initialSize.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        applyFloatingConfiguration(to: created)
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.delegate = self

        let rootView = PopoverContentView(
            store: store,
            onOpenQuickNote: onOpenQuickNote,
            onPreferredSizeChange: { [weak self] size in
                self?.updatePanelSize(size)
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
