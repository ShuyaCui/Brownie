import AppKit
import BrownieCore
import Observation
import SwiftUI

final class KeyableNonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SpotlightNotePanelController: NSObject, NSWindowDelegate {
    private static let panelWidth: CGFloat = 420
    private static let panelHeight: CGFloat = 50
    private static let tabKeyCode: UInt16 = 48
    private static let escapeKeyCode: UInt16 = 53

    private var panel: KeyableNonActivatingPanel?
    private var localKeyMonitor: Any?
    private let viewModel = SpotlightNoteViewModel()

    override init() {
        super.init()
    }

    func show(store: SessionStore, preferredScope: String?) {
        let scopes = buildScopeOptions(from: store)
        let resolvedScope: String = {
            if let preferredScope, scopes.contains(where: { $0.id == preferredScope }) {
                return preferredScope
            }
            if let firstSession = scopes.first(where: { $0.id != SessionStore.globalScope }) {
                return firstSession.id
            }
            return SessionStore.globalScope
        }()

        viewModel.store = store
        viewModel.availableScopes = scopes
        viewModel.selectedScope = resolvedScope
        viewModel.text = ""
        viewModel.focusRequestId &+= 1

        let targetPanel = ensurePanel()
        positionPanelOnActiveScreen(targetPanel)
        installKeyMonitorIfNeeded()

        targetPanel.orderFrontRegardless()
        targetPanel.makeKeyAndOrderFront(nil)
        targetPanel.invalidateShadow()
    }

    func toggle(store: SessionStore, preferredScope: String?) {
        if let panel, panel.isVisible {
            dismiss()
        } else {
            show(store: store, preferredScope: preferredScope)
        }
    }

    func dismiss() {
        removeKeyMonitor()
        viewModel.text = ""
        panel?.orderOut(nil)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard let panel,
              panel.isVisible,
              let window = notification.object as? NSWindow,
              window === panel else {
            return
        }
        dismiss()
    }

    func windowWillClose(_ notification: Notification) {
        removeKeyMonitor()
    }

    // MARK: - Panel Construction & Positioning

    private func ensurePanel() -> KeyableNonActivatingPanel {
        if let panel {
            return panel
        }

        let created = KeyableNonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.isMovableByWindowBackground = true
        created.hidesOnDeactivate = false
        created.isRestorable = false
        created.delegate = self

        let rootView = SpotlightNoteBarView(
            viewModel: viewModel,
            width: Self.panelWidth,
            height: Self.panelHeight,
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = true
        hostingView.autoresizingMask = [.width, .height]
        hostingView.frame = NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight)
        created.contentView = hostingView

        self.panel = created
        return created
    }

    private func positionPanelOnActiveScreen(_ targetPanel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visibleFrame = screen?.visibleFrame else { return }

        let x = visibleFrame.midX - (Self.panelWidth / 2.0)
        let y = min(
            max(visibleFrame.minY + visibleFrame.height * 0.72, visibleFrame.minY + 40),
            visibleFrame.maxY - Self.panelHeight - 24
        )
        targetPanel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    private func buildScopeOptions(from store: SessionStore) -> [SpotlightScopeOption] {
        var options = store.activeSessions
            .filter { $0.status != .freeing }
            .map { SpotlightScopeOption(id: $0.id, label: $0.title) }
        options.append(SpotlightScopeOption(id: SessionStore.globalScope, label: "🌐 全局"))
        return options
    }

    // MARK: - Local Keyboard Monitor

    private func installKeyMonitorIfNeeded() {
        guard localKeyMonitor == nil else { return }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let windowNumber = event.windowNumber
            let keyCode = event.keyCode
            let hasDisallowedModifiers = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            let isShiftPressed = event.modifierFlags.contains(.shift)

            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self,
                      let panel = self.panel,
                      panel.isVisible,
                      panel.windowNumber == windowNumber else {
                    return false
                }

                if keyCode == Self.escapeKeyCode && !hasDisallowedModifiers {
                    self.dismiss()
                    return true
                }

                if keyCode == Self.tabKeyCode && !hasDisallowedModifiers {
                    self.viewModel.cycleScope(forward: !isShiftPressed)
                    return true
                }

                return false
            }

            return shouldConsume ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

private struct SpotlightScopeOption: Identifiable, Equatable {
    let id: String
    let label: String
}

@MainActor
@Observable
private final class SpotlightNoteViewModel {
    @ObservationIgnored
    weak var store: SessionStore?
    var availableScopes: [SpotlightScopeOption] = [
        SpotlightScopeOption(id: SessionStore.globalScope, label: "🌐 全局")
    ]
    var selectedScope: String = SessionStore.globalScope
    var text: String = ""
    var focusRequestId: Int = 0

    func cycleScope(forward: Bool) {
        guard !availableScopes.isEmpty else { return }
        let currentIndex = availableScopes.firstIndex(where: { $0.id == selectedScope }) ?? 0
        let count = availableScopes.count
        let nextIndex = forward ? (currentIndex + 1) % count : (currentIndex - 1 + count) % count
        selectedScope = availableScopes[nextIndex].id
    }
}

private struct SpotlightNoteBarView: View {
    @Bindable var viewModel: SpotlightNoteViewModel
    let width: CGFloat
    let height: CGFloat
    let onDismiss: () -> Void

    @FocusState private var isTextFieldFocused: Bool

    private var canSubmit: Bool {
        !viewModel.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: $viewModel.selectedScope) {
                ForEach(viewModel.availableScopes) { option in
                    Text(option.label)
                        .lineLimit(1)
                        .tag(option.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 126)
            .accessibilityLabel("便签范围")

            Divider()
                .frame(height: 18)

            TextField("记一句小纸条…", text: $viewModel.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($isTextFieldFocused)
                .onSubmit {
                    submit()
                }

            Button(action: submit) {
                Text("↵")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canSubmit ? Color.white : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(canSubmit ? Color.accentColor : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canSubmit)
            .help("保存便签 (Enter)")
            .accessibilityLabel("保存便签")
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
        )
        .onAppear {
            requestInputFocus()
        }
        .onChange(of: viewModel.focusRequestId) { _, _ in
            requestInputFocus()
        }
    }

    private func requestInputFocus() {
        DispatchQueue.main.async {
            isTextFieldFocused = true
        }
    }

    private func submit() {
        let trimmed = viewModel.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let store = viewModel.store else { return }
        store.addNote(scope: viewModel.selectedScope, text: trimmed)
        onDismiss()
    }
}
