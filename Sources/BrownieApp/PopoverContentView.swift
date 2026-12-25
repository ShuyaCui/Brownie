import AppKit
import BrownieCore
import SwiftUI

struct PopoverContentView: View {
    let store: SessionStore
    let onOpenQuickNote: (String?) -> Void

    @FocusState private var isRenameFieldFocused: Bool

    private static let popoverWidth: CGFloat = 328
    private static let maxScrollHeight: CGFloat = 460

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            Divider()

            if !store.showingSettings, let top = store.topReturnSession {
                returnBreadcrumbStrip(for: top)
                Divider()
            }

            ZStack(alignment: .bottom) {
                if store.showingSettings {
                    SettingsView(store: store)
                } else {
                    mainBody
                }

                if let message = store.statusMessage {
                    toastBanner(message)
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }

            Divider()

            footerBar
        }
        .frame(width: Self.popoverWidth)
        .animation(.easeInOut(duration: 0.16), value: store.expandedId)
        .animation(.easeInOut(duration: 0.16), value: store.showingSettings)
        .animation(.easeInOut(duration: 0.16), value: store.topReturnSession?.id)
        .animation(.easeInOut(duration: 0.16), value: store.statusMessage)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            if store.showingSettings {
                Button {
                    store.showingSettings = false
                } label: {
                    HStack(spacing: 4) {
                        Text("←")
                            .font(.system(size: 14, weight: .semibold))
                        Text("设置")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            } else {
                Text("Brownie")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.primary)
            }

            Spacer()

            HStack(spacing: 4) {
                Button {
                    store.toggleBgm()
                } label: {
                    Text("🎵")
                        .font(.system(size: 13))
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(store.isBgmPlaying ? Color.green.opacity(0.18) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(store.isBgmPlaying ? "暂停背景音乐" : "播放背景音乐")
                .accessibilityLabel(store.isBgmPlaying ? "暂停背景音乐" : "播放背景音乐")

                Button {
                    onOpenQuickNote(nil)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Text("📌")
                            .font(.system(size: 13))
                            .frame(width: 28, height: 28)

                        if store.globalOpenNotesCount > 0 {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 6, height: 6)
                                .offset(x: -5, y: 5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("快速便签 (⌘⇧N)")
                .accessibilityLabel("快速便签")

                Button {
                    cancelRename()
                    store.showingSettings.toggle()
                } label: {
                    Text("⚙")
                        .font(.system(size: 13))
                        .foregroundStyle(store.showingSettings ? Color.accentColor : Color.primary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(store.showingSettings ? Color.primary.opacity(0.10) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("设置")
                .accessibilityLabel("设置")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    // MARK: - Conditional Return Strip

    private func returnBreadcrumbStrip(for session: SessionRecord) -> some View {
        HStack(spacing: 6) {
            Text("🔖 回到：\(session.title)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Button {
                store.returnToPreviousSession()
            } label: {
                Text("↩")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                    )
            }
            .buttonStyle(.plain)
            .help("回到上一个对话 (⌘⇧R)")
            .accessibilityLabel("回到上一个对话")

            Button {
                store.dismissReturnTop()
            } label: {
                Text("×")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("忽略书签")
            .accessibilityLabel("忽略书签")
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Color.accentColor.opacity(0.08))
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainBody: some View {
        let activeSessions = store.activeSessions
        let globalNotes = store.allNotes(for: SessionStore.globalScope)

        if activeSessions.isEmpty {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    PixelSpriteView(
                        source: .antigravity,
                        status: nil,
                        sleeping: true,
                        size: 52
                    )
                    Text("全部放生 · 呼呼大睡中")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 34)

                if !globalNotes.isEmpty {
                    Divider()
                    globalNotesAccordionRow(notes: globalNotes)
                }
            }
        } else if shouldScroll(sessions: activeSessions, globalNotes: globalNotes) {
            ScrollView(.vertical, showsIndicators: true) {
                sessionListStack(sessions: activeSessions, globalNotes: globalNotes)
            }
            .frame(maxHeight: Self.maxScrollHeight)
        } else {
            sessionListStack(sessions: activeSessions, globalNotes: globalNotes)
        }
    }

    private func shouldScroll(sessions: [SessionRecord], globalNotes: [StickyNote]) -> Bool {
        if sessions.count > 5 {
            return true
        }
        if let expandedId = store.expandedId {
            if expandedId == SessionStore.globalScope {
                return globalNotes.count > 6
            }
            if let expanded = sessions.first(where: { $0.id == expandedId }) {
                let detailWeight = min(expanded.diffFiles.count, 6) + store.allNotes(for: expanded.id).count
                return sessions.count >= 4 && detailWeight > 5
            }
        }
        return false
    }

    private func sessionListStack(sessions: [SessionRecord], globalNotes: [StickyNote]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                if index > 0 {
                    Divider()
                        .padding(.leading, 66)
                }
                sessionRow(for: session)
            }

            if !globalNotes.isEmpty {
                Divider()
                globalNotesAccordionRow(notes: globalNotes)
            }
        }
    }

    // MARK: - Session Row

    private func sessionRow(for session: SessionRecord) -> some View {
        let openNotesCount = store.openNotes(for: session.id).count
        let isExpanded = store.expandedId == session.id && session.status != .freeing
        let isEditingTitle = store.editingTitleSessionId == session.id
        let bubble = store.pokeBubbles[session.id]

        return VStack(alignment: .leading, spacing: 6) {
            if let bubble {
                Text(bubble)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 1)
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottomLeading)))
            }

            HStack(alignment: .center, spacing: 10) {
                BrownieAvatarView(
                    source: session.source,
                    status: session.status,
                    isSquished: store.squishedIds.contains(session.id),
                    freeingStartedAt: store.freeingStartedAt[session.id],
                    onPoke: {
                        store.poke(session.id)
                    }
                )

                VStack(alignment: .leading, spacing: 3) {
                    if isEditingTitle {
                        TextField(
                            "任务标题",
                            text: Binding(
                                get: { store.draftTitle },
                                set: { store.draftTitle = $0 }
                            )
                        )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, weight: .medium))
                            .focused($isRenameFieldFocused)
                            .onSubmit {
                                commitRename(for: session.id)
                            }
                            .onExitCommand {
                                cancelRename()
                            }
                    } else {
                        Text(session.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    metadataText(for: session, openNotesCount: openNotesCount)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard session.status != .freeing, !isEditingTitle else { return }
                    startRename(session)
                }
                .onTapGesture {
                    guard session.status != .freeing, !isEditingTitle else { return }
                    if store.editingTitleSessionId != nil {
                        cancelRename()
                    }
                    store.toggleExpand(session.id)
                }

                rowActionButton(for: session)
            }

            if isExpanded {
                expandedDetailView(for: session)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.easeInOut(duration: 0.16), value: bubble)
    }

    private func metadataText(for session: SessionRecord, openNotesCount: Int) -> Text {
        let sourceName = session.source.displayName
        let elapsed = store.elapsedText(for: session)
        let notesSuffix = openNotesCount > 0 ? " · 📌\(openNotesCount)" : ""

        switch session.status {
        case .waiting:
            var text = Text("\(sourceName) · ").foregroundStyle(.secondary)
            text = text + Text("等审批").foregroundStyle(Color.orange)
            text = text + Text(" · \(elapsed)").foregroundStyle(.secondary)
            return text

        case .running:
            return Text("\(sourceName) · 干活中 · \(elapsed)\(notesSuffix)")
                .foregroundStyle(.secondary)

        case .done:
            var text = Text("\(sourceName) · ").foregroundStyle(.secondary)
            text = text + Text("已完工").foregroundStyle(Color.green)
            if session.totalAdded > 0 || session.totalDeleted > 0 || !session.diffFiles.isEmpty {
                text = text + Text(" · ").foregroundStyle(.secondary)
                text = text + Text("+\(session.totalAdded)").foregroundStyle(Color.green)
                text = text + Text(" ").foregroundStyle(.secondary)
                text = text + Text("-\(session.totalDeleted)").foregroundStyle(Color.red)
            }
            if !notesSuffix.isEmpty {
                text = text + Text(notesSuffix).foregroundStyle(.secondary)
            }
            return text

        case .error:
            var text = Text("\(sourceName) · ").foregroundStyle(.secondary)
            text = text + Text("出错").foregroundStyle(Color.red)
            text = text + Text(" · \(elapsed)\(notesSuffix)").foregroundStyle(.secondary)
            return text

        case .freeing:
            return Text("获得自由啦 🎉").foregroundStyle(Color.green)

        case .ended:
            return Text("\(sourceName) · 已结束\(notesSuffix)")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func rowActionButton(for session: SessionRecord) -> some View {
        switch session.status {
        case .waiting:
            Button {
                store.focusSession(session.id)
            } label: {
                Text("↗")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                    )
            }
            .buttonStyle(.plain)
            .help("跳到窗口处理审批")
            .accessibilityLabel("跳到窗口处理审批")

        case .running:
            Button {
                onOpenQuickNote(session.id)
            } label: {
                Text("📌")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help("给此任务记便签")
            .accessibilityLabel("给此任务记便签")

        case .done, .error, .ended:
            Button {
                store.giveSock(session.id)
            } label: {
                Text("🧦")
                    .font(.system(size: 13))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.orange.opacity(0.13))
                    )
            }
            .buttonStyle(.plain)
            .help("赏只袜子放生归档")
            .accessibilityLabel("赏只袜子放生归档")

        case .freeing:
            EmptyView()
        }
    }

    // MARK: - Accordion Expanded Detail

    private func expandedDetailView(for session: SessionRecord) -> some View {
        let sessionNotes = store.allNotes(for: session.id)
        let openNotesCount = store.openNotes(for: session.id).count
        let targetName: String = {
            if let app = session.targetApp, !app.isEmpty {
                return app
            }
            return session.source.displayName
        }()

        return VStack(alignment: .leading, spacing: 8) {
            switch session.status {
            case .waiting:
                HStack(spacing: 8) {
                    Text(session.pendingCommand ?? "等待确认")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(session.pendingCommand ?? "等待确认")

                    Button {
                        store.approveLocally(session.id)
                    } label: {
                        Text("放行")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.orange.opacity(0.18))
                            )
                    }
                    .buttonStyle(.plain)
                }

            case .running:
                if sessionNotes.isEmpty {
                    Text("暂无便签")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    stickyNotesList(sessionNotes)
                }

                Button {
                    onOpenQuickNote(session.id)
                } label: {
                    Text("+ 加便签")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)

            case .done, .error, .ended:
                if session.status == .error, let err = session.pendingCommand, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Color.red)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }

                if !session.diffFiles.isEmpty {
                    diffFilesList(session.diffFiles)
                }

                if !sessionNotes.isEmpty {
                    stickyNotesList(sessionNotes)
                }

                HStack(spacing: 10) {
                    if openNotesCount > 0 {
                        Button {
                            store.copyPromptForSession(session.id)
                        } label: {
                            Text("复制 Prompt")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()

                    Button {
                        store.focusSession(session.id)
                    } label: {
                        Text("切回 \(targetName) ↗")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

            case .freeing:
                EmptyView()
            }

            Divider()
                .opacity(0.6)

            HStack(spacing: 12) {
                let bookmarked = store.isBookmarked(session.id)
                Button {
                    store.bookmarkAsHalfRead(session.id)
                } label: {
                    Text(bookmarked ? "🔖 已标记" : "🔖 未看完")
                        .font(.system(size: 12))
                        .foregroundStyle(bookmarked ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    startRename(session)
                } label: {
                    Text("改名")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
        )
    }

    private func diffFilesList(_ files: [DiffFileStat]) -> some View {
        let maxVisible = 6
        let visibleFiles = Array(files.prefix(maxVisible))
        let hiddenCount = files.count - visibleFiles.count

        return VStack(alignment: .leading, spacing: 4) {
            ForEach(visibleFiles) { file in
                HStack(spacing: 6) {
                    Text(file.path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 5) {
                        Text("+\(file.added)")
                            .foregroundStyle(Color.green)
                        Text("-\(file.deleted)")
                            .foregroundStyle(Color.red)
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .monospacedDigit()
                }
            }

            if hiddenCount > 0 {
                Text("还有 \(hiddenCount) 个文件…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func stickyNotesList(_ notes: [StickyNote]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(notes) { note in
                HStack(alignment: .top, spacing: 6) {
                    Button {
                        store.toggleNote(note.id)
                    } label: {
                        Image(systemName: note.isDone ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12))
                            .foregroundStyle(note.isDone ? Color.green : Color.secondary)
                            .padding(.top, 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(note.isDone ? "标为未完成" : "标为已完成")

                    Text(note.text)
                        .font(.system(size: 12))
                        .foregroundStyle(note.isDone ? .secondary : .primary)
                        .strikethrough(note.isDone)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        store.deleteNote(note.id)
                    } label: {
                        Text("×")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("删除便签")
                    .accessibilityLabel("删除便签")
                }
            }
        }
    }

    // MARK: - Global Notes Accordion

    private func globalNotesAccordionRow(notes: [StickyNote]) -> some View {
        let isExpanded = store.expandedId == SessionStore.globalScope
        let openCount = store.globalOpenNotesCount

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                store.toggleExpand(SessionStore.globalScope)
            } label: {
                HStack(spacing: 6) {
                    Text("🌐 全局 · \(openCount)")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(openCount > 0 ? .primary : .secondary)
                        .monospacedDigit()

                    Spacer()

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    stickyNotesList(notes)

                    Button {
                        onOpenQuickNote(SessionStore.globalScope)
                    } label: {
                        Text("+ 加便签")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
                )
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Toast & Footer

    private func toastBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
            )
            .allowsHitTesting(false)
    }

    private var footerBar: some View {
        HStack {
            Text("🧦 \(store.freedTodayCount)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Spacer()

            Button {
                onOpenQuickNote(nil)
            } label: {
                Text("⌘⇧N")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .help("打开快速便签")
            .accessibilityLabel("打开快速便签")
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
    }

    // MARK: - Inline Rename Helpers

    private func startRename(_ session: SessionRecord) {
        store.draftTitle = session.title
        store.editingTitleSessionId = session.id
        DispatchQueue.main.async {
            isRenameFieldFocused = true
        }
    }

    private func commitRename(for sessionId: String) {
        store.renameSession(sessionId, title: store.draftTitle)
        store.editingTitleSessionId = nil
        store.draftTitle = ""
        isRenameFieldFocused = false
    }

    private func cancelRename() {
        store.editingTitleSessionId = nil
        store.draftTitle = ""
        isRenameFieldFocused = false
    }
}
