import AppKit
import BrownieCore
import Observation
import SwiftUI

@main
struct BrownieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: SessionStore
    let hotKeyManager: GlobalHotKeyManager
    let spotlightController: SpotlightNotePanelController
    let floatingPanelController: FloatingPanelController
    let statusBarController: StatusBarController

    override init() {
        let store = SessionStore()
        let spotlightController = SpotlightNotePanelController()
        let floatingPanelController = FloatingPanelController(
            store: store,
            onOpenQuickNote: { scope in
                spotlightController.show(store: store, preferredScope: scope)
            }
        )
        self.store = store
        self.hotKeyManager = GlobalHotKeyManager()
        self.spotlightController = spotlightController
        self.floatingPanelController = floatingPanelController
        self.statusBarController = StatusBarController(
            store: store,
            onToggle: { button in
                floatingPanelController.toggle(anchoredTo: button)
            },
            makeContextMenu: {
                floatingPanelController.makeContextMenu()
            }
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        NSApplication.shared.setActivationPolicy(.accessory)

        store.start()
        statusBarController.start()

        hotKeyManager.register(
            onQuickNote: { [weak self] in
                guard let self else { return }
                self.spotlightController.toggle(store: self.store, preferredScope: nil)
            },
            onReturnPrevious: { [weak self] in
                guard let self else { return }
                self.store.returnToPreviousSession()
            }
        )

        if store.settings.isFloatingPinned {
            floatingPanelController.show(anchoredTo: statusBarController.button)
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        floatingPanelController.show(anchoredTo: statusBarController.button)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        statusBarController.stop()
        spotlightController.dismiss()
        floatingPanelController.hide()
        store.stop()
    }
}

@MainActor
final class StatusBarController: NSObject {
    private let store: SessionStore
    private let onToggle: (NSStatusBarButton?) -> Void
    private let makeContextMenu: () -> NSMenu

    private var statusItem: NSStatusItem?
    private var isStopped: Bool = false

    var button: NSStatusBarButton? {
        statusItem?.button
    }

    init(
        store: SessionStore,
        onToggle: @escaping (NSStatusBarButton?) -> Void,
        makeContextMenu: @escaping () -> NSMenu
    ) {
        self.store = store
        self.onToggle = onToggle
        self.makeContextMenu = makeContextMenu
        super.init()
    }

    func start() {
        isStopped = false
        guard statusItem == nil else {
            refreshAndObserve()
            return
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.imageHugsTitle = true
        }
        self.statusItem = item
        refreshAndObserve()
    }

    func stop() {
        isStopped = true
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApplication.shared.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && (event?.modifierFlags.contains(.control) == true))
        if isRightClick {
            let menu = makeContextMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        } else {
            onToggle(sender)
        }
    }

    private func refreshAndObserve() {
        guard !isStopped else { return }

        withObservationTracking {
            applySnapshot()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshAndObserve()
            }
        }
    }

    private func applySnapshot() {
        guard let button = statusItem?.button else { return }

        let image = makeLeadSpriteImage()
        image.size = NSSize(width: 20, height: 20)
        image.isTemplate = false
        button.image = image

        let waiting = store.waitingCount
        let running = store.runningCount
        let done = store.doneCount
        let error = store.errorCount
        let activeEmpty = store.activeSessions.isEmpty
        let hasFreeing = store.activeSessions.contains(where: { $0.status == .freeing })

        button.attributedTitle = makeStatusTitle(
            waiting: waiting,
            running: running,
            done: done,
            error: error,
            activeEmpty: activeEmpty,
            hasFreeing: hasFreeing
        )
        button.setAccessibilityLabel(accessibilitySummary(waiting: waiting, running: running, done: done, error: error, activeEmpty: activeEmpty))
    }

    private func makeLeadSpriteImage() -> NSImage {
        if let lead = store.leadSession {
            return PixelBrownieRenderer.makeBrownieImage(
                source: lead.source,
                status: lead.status,
                sleeping: false,
                frame: 0
            )
        }
        if let active = store.activeSessions.first {
            return PixelBrownieRenderer.makeBrownieImage(
                source: active.source,
                status: active.status,
                sleeping: active.status == .ended,
                frame: 0
            )
        }
        return PixelBrownieRenderer.makeBrownieImage(
            source: .antigravity,
            status: nil,
            sleeping: true,
            frame: 0
        )
    }

    private func makeStatusTitle(
        waiting: Int,
        running: Int,
        done: Int,
        error: Int,
        activeEmpty: Bool,
        hasFreeing: Bool
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)

        if activeEmpty {
            result.append(NSAttributedString(
                string: " zZz",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor
                ]
            ))
            return result
        }

        if waiting == 0 && running == 0 && done == 0 && error == 0 {
            if hasFreeing {
                result.append(NSAttributedString(
                    string: " 🎉",
                    attributes: [.font: NSFont.systemFont(ofSize: 12)]
                ))
            } else {
                result.append(NSAttributedString(
                    string: " zZz",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                        .foregroundColor: NSColor.secondaryLabelColor
                    ]
                ))
            }
            return result
        }

        let segments: [(count: Int, prefix: String, color: NSColor)] = [
            (waiting, "⚠", .systemOrange),
            (running, "●", .controlAccentColor),
            (done, "✓", .systemGreen),
            (error, "!", .systemRed)
        ]

        var didAppend = false
        for segment in segments where segment.count > 0 {
            result.append(NSAttributedString(
                string: didAppend ? " " : " ",
                attributes: [.font: baseFont]
            ))
            result.append(NSAttributedString(
                string: "\(segment.prefix)\(segment.count)",
                attributes: [
                    .font: baseFont,
                    .foregroundColor: segment.color
                ]
            ))
            didAppend = true
        }

        return result
    }

    private func accessibilitySummary(waiting: Int, running: Int, done: Int, error: Int, activeEmpty: Bool) -> String {
        if activeEmpty {
            return "Brownie sleeping"
        }
        return "Brownie: \(waiting) waiting, \(running) running, \(done) done, \(error) error"
    }
}
