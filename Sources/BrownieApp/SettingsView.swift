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
                            get: { store.isAntigravityHookInstalled && store.settings.antigravityEnabled },
                            set: { store.setAntigravityEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if !store.isAntigravityHookInstalled {
                    Text("未写入 · 打开开关自动配置")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if !store.settings.antigravityEnabled {
                    Text("⚠ Hook 仍存在，可切换以清理")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange)
                }
            }

            Divider()
                .opacity(0.6)

            // Antigravity Desktop Sync (Accessibility)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Antigravity 桌面同步")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)

                        Text("同步桌面 App 里的 Remote / Local 对话 · 点击直达")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer()

                    Toggle(
                        "Antigravity 桌面同步",
                        isOn: Binding(
                            get: { store.settings.antigravityDesktopSyncEnabled },
                            set: { store.setAntigravityDesktopSyncEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                desktopSyncStatusRow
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
                            get: { store.isCodexHookInstalled && store.settings.codexEnabled },
                            set: { store.setCodexEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if !store.isCodexHookInstalled {
                    Text("未写入 · 打开开关自动配置")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if !store.settings.codexEnabled {
                    Text("⚠ Hook 仍存在，可切换以清理")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.orange)
                }

                HStack(spacing: 8) {
                    Text(store.settings.codexHasReceivedEvent ? "✓ 已就绪" : "待 /hooks Trust")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(store.settings.codexHasReceivedEvent ? Color.green : Color.orange)

                    Spacer()

                    HStack(spacing: 6) {
                        Button {
                            store.openCodexTrustInTerminal()
                        } label: {
                            Text("终端信任")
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
                        .help("复制 codex --no-daemon 并切到终端审批 /hooks")

                        Button {
                            store.openCodexConfigFile()
                        } label: {
                            Text("打开配置")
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
                        .help("在 Finder 中定位 hooks.json")
                    }
                }

                if store.isCodexHookInstalled && !store.settings.codexHasReceivedEvent {
                    Text("点「终端信任」粘贴 codex --no-daemon 回车，输入 /hooks 按 t 信任")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()
                .opacity(0.6)

            // Web Antigravity Bridge
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("网页版 Antigravity 桥接")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)

                        HStack(spacing: 0) {
                            Text("127.0.0.1:\(store.remoteBridgePort)")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if store.isRemoteExtensionConnected {
                                Text(" · 插件已连")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.green)
                            } else if store.isRemoteBridgeListening {
                                Text(" · 监听中")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(" · 已暂停")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .lineLimit(1)
                        .truncationMode(.tail)
                    }

                    Spacer()

                    Toggle(
                        "网页版 Antigravity 桥接",
                        isOn: Binding(
                            get: { store.settings.remoteBridgeEnabled },
                            set: { store.setRemoteBridgeEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    Button {
                        store.copyRemoteBridgeToken()
                    } label: {
                        Text("复制 Token")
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
                    .help("复制桥接 Token 以粘贴到浏览器插件")

                    Button {
                        store.openChromeExtensionFolder()
                    } label: {
                        Text("打开插件目录")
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
                    .help("在 Finder 中定位浏览器扩展目录")
                }
            }

            Divider()
                .opacity(0.6)

            // Floating Window Pin
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("悬浮窗口（跨 App 置顶）")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)

                    Text("切换应用或全屏空间时保持可见")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle(
                    "悬浮窗口（跨 App 置顶）",
                    isOn: Binding(
                        get: { store.settings.isFloatingPinned },
                        set: { newValue in
                            if newValue != store.settings.isFloatingPinned {
                                store.toggleFloatingPinned()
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

    @ViewBuilder
    private var desktopSyncStatusRow: some View {
        switch store.desktopSyncState {
        case .disabled:
            Text("已暂停")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

        case .permissionRequired:
            HStack(spacing: 8) {
                Text("待授「辅助功能」权限")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.orange)

                Spacer()

                Button {
                    store.requestAccessibilityPermission()
                } label: {
                    Text("开启权限")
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
                .help("打开系统设置授权「辅助功能」以同步桌面 App")
            }

        case .appNotRunning:
            Text("等待 Antigravity 启动")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

        case .windowHidden:
            HStack(spacing: 8) {
                Text("窗口隐藏或在独立全屏空间")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                Button {
                    store.copyAntigravityDiagnostic()
                } label: {
                    Text("复制诊断")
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
                .help("复制桌面同步只读诊断信息到剪贴板")
            }

        case .active(let totalCount, let activeCount):
            HStack(spacing: 8) {
                Text("✓ 已连接 · \(totalCount) 条（\(activeCount) 活跃）")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.green)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                Button {
                    store.copyAntigravityDiagnostic()
                } label: {
                    Text("复制诊断")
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
                .help("复制桌面同步只读诊断信息到剪贴板")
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
            HStack(alignment: .center, spacing: 8) {
                Text("本地自检演示")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    store.sendTestEvent()
                } label: {
                    Text("模拟任务事件")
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
                .help("仅在 Brownie 内部模拟一条演示任务，用于检查弹窗和音效，不会向 Codex 发送消息")
            }

            Text("⌘⇧N 便签 · ⌘⇧R 回到上一个")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Text("在 Prompt 中加入 [brownie:ignore] 可隐藏特定任务")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Divider()
                .opacity(0.6)

            versionUpdateRow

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

    @ViewBuilder
    private var versionUpdateRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("版本与更新")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)

                    Text("Brownie \(store.currentVersionInfo.displayLabel)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()

                updateActionArea
            }

            if case .failed(let message) = store.updateState {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(message)
            }
        }
    }

    @ViewBuilder
    private var updateActionArea: some View {
        switch store.updateState {
        case .idle:
            compactSettingsButton("检查更新") {
                store.checkForUpdates(manual: true)
            }

        case .checking:
            Text("检查中…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

        case .upToDate:
            HStack(spacing: 6) {
                Text("✓ 已最新")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.green)
                compactSettingsButton("检查更新") {
                    store.checkForUpdates(manual: true)
                }
            }

        case .available(let manifest):
            HStack(spacing: 6) {
                Text("新版本 v\(manifest.version)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.green)
                    .lineLimit(1)
                Button {
                    store.installAvailableUpdate()
                } label: {
                    Text("立即更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.green.opacity(0.16))
                        )
                }
                .buttonStyle(.plain)
            }

        case .downloading, .installing:
            Text("正在下载更新…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

        case .failed:
            compactSettingsButton("重试") {
                store.checkForUpdates(manual: true)
            }
        }
    }

    private func compactSettingsButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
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
