import AppKit
import BrownieCore
import SwiftUI

@main
struct BrownieApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PopoverContentView(
                store: appDelegate.store,
                onOpenQuickNote: { scope in
                    appDelegate.spotlightController.show(
                        store: appDelegate.store,
                        preferredScope: scope
                    )
                }
            )
        } label: {
            MenuBarLabelView(store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: SessionStore
    let hotKeyManager: GlobalHotKeyManager
    let spotlightController: SpotlightNotePanelController

    override init() {
        self.store = SessionStore()
        self.hotKeyManager = GlobalHotKeyManager()
        self.spotlightController = SpotlightNotePanelController()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)

        store.start()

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
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        spotlightController.dismiss()
        store.stop()
    }
}

private struct MenuBarLabelView: View {
    let store: SessionStore

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: spriteImage)
                .resizable()
                .renderingMode(.original)
                .interpolation(.none)
                .antialiased(false)
                .frame(width: 22, height: 22)

            statusCountsView
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    private var spriteImage: NSImage {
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

    @ViewBuilder
    private var statusCountsView: some View {
        let waiting = store.waitingCount
        let running = store.runningCount
        let done = store.doneCount
        let error = store.errorCount

        if store.activeSessions.isEmpty {
            Text("zZz")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        } else if waiting == 0 && running == 0 && done == 0 && error == 0 {
            if store.activeSessions.contains(where: { $0.status == .freeing }) {
                Text("🎉")
                    .font(.system(size: 12))
            } else {
                Text("zZz")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 3) {
                if waiting > 0 {
                    Text("⚠\(waiting)")
                        .foregroundStyle(Color.orange)
                }
                if running > 0 {
                    Text("●\(running)")
                        .foregroundStyle(Color.accentColor)
                }
                if done > 0 {
                    Text("✓\(done)")
                        .foregroundStyle(Color.green)
                }
                if error > 0 {
                    Text("!\(error)")
                        .foregroundStyle(Color.red)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
        }
    }

    private var accessibilitySummary: String {
        if store.activeSessions.isEmpty {
            return "Brownie sleeping"
        }
        return "Brownie: \(store.waitingCount) waiting, \(store.runningCount) running, \(store.doneCount) done, \(store.errorCount) error"
    }
}
