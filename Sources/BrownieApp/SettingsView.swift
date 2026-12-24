import AppKit
import BrownieCore
import SwiftUI

struct SettingsView: View {
    let store: SessionStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            hooksSection

            Divider()

            audioSection

            Divider()

            footerSection
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Hooks Section

    private var hooksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Antigravity
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Antigravity")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)

                        Text("~/.gemini/config/hooks.json")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    Toggle(
                        "Antigravity",
                        isOn: Binding(
                            get: { store.settings.antigravityEnabled },
                            set: { store.setAntigravityEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if store.settings.antigravityEnabled != store.isAntigravityHookInstalled {
                    Text(
                        store.settings.antigravityEnabled
                            ? "⚠ Hook 尚未写入，可重新切换启用"
                            : "⚠ Hook 仍存在，可切换以清理"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)
                }
            }

            Divider()
                .opacity(0.6)

            // Codex
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Codex")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)

                        Text("~/.codex/hooks.json")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    Toggle(
                        "Codex",
                        isOn: Binding(
                            get: { store.settings.codexEnabled },
                            set: { store.setCodexEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if store.settings.codexEnabled != store.isCodexHookInstalled {
                    Text(
                        store.settings.codexEnabled
                            ? "⚠ Hook 尚未写入，可重新切换启用"
                            : "⚠ Hook 仍存在，可切换以清理"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)
                }

                HStack(spacing: 8) {
                    Text(store.settings.codexHasReceivedEvent ? "✓ 已就绪" : "待 /hooks Trust")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(store.settings.codexHasReceivedEvent ? Color.green : Color.orange)

                    Spacer()

                    Button {
                        store.sendTestEvent()
                    } label: {
                        Text("发送测试事件")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Audio Section

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("背景音乐 & 音效")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("背景音乐")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Text(bgmSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(store.settings.localOSTPath ?? bgmSubtitle)

                HStack(spacing: 8) {
                    Button {
                        store.toggleBgmMode()
                    } label: {
                        Text(store.settings.bgmMode == .builtin ? "切到本地 OST" : "切回内置音乐")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.chooseLocalOSTFolder()
                    } label: {
                        Text("选择目录")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(
                                store.settings.bgmMode == .localFolder && store.settings.localOSTPath == nil
                                    ? Color.accentColor
                                    : Color.primary
                            )
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        store.settings.bgmMode == .localFolder && store.settings.localOSTPath == nil
                                            ? Color.accentColor.opacity(0.14)
                                            : Color.primary.opacity(0.08)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(alignment: .center) {
                Text("复古音效")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                Toggle(
                    "复古音效",
                    isOn: Binding(
                        get: { store.settings.sfxEnabled },
                        set: { newValue in
                            if newValue != store.settings.sfxEnabled {
                                store.toggleSfx()
                            }
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    private var bgmSubtitle: String {
        switch store.settings.bgmMode {
        case .builtin:
            return "内置田园像素风（免版权）"
        case .localFolder:
            return store.settings.localOSTPath ?? "本地 OST 目录"
        }
    }

    // MARK: - Shortcuts & Quit

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("⌘⇧N 便签 · ⌘⇧R 回到上一个")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("退出 Brownie")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
        }
    }
}
