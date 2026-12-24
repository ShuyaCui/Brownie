# AGENTS.md — Brownie (macOS Menu Bar Companion)

This file is the single source of truth for **Codex** and **Antigravity** working in this repository. Read it before making any change.

## 1. Product Identity & Design Philosophy

**Brownie** is a lightweight, local-only macOS menu bar companion for developers running multiple AI coding agents (**Codex** and **Antigravity**) in parallel. Named after the Scottish household elf folklore (the origin of Dobby — public domain, zero IP risk) paired with a cozy Stardew-Valley pixel pastoral aesthetic: tiny Brownies work while you wait, wave when blocked on approval, hand you a diff scroll when done, and gain freedom when you **give them a sock (🧦)** to archive a finished task.

### Platform & Stack Guardrails
- **Target**: macOS **14.0+ (Sonoma)**, Swift 5.10+ (or Swift 6 language mode with strict concurrency kept clean).
- **UI & System**: Native **SwiftUI + AppKit** (`LSUIElement = true`, `MenuBarExtra(.window)`).
- **Zero third-party SwiftPM dependencies in MVP**:
  - Global hotkey (`⌘⇧N`): Carbon `RegisterEventHotKey` (no Accessibility permission required).
  - Notifications: `UserNotifications` (`UNUserNotificationCenter`).
  - Audio (retro SFX + cozy BGM + local OST playback): `AVFoundation` (`AVAudioEngine` / `AVAudioPlayer`).
  - IPC: POSIX `AF_UNIX` domain socket (`Darwin` module).
  - Persistence: Atomic JSON via `Foundation`.
  - Do **not** add external packages unless the user explicitly asks.

### Strict UI Minimalism Rules
1. **Single compact popover**: Fixed width **`328pt`**, no sidebars, no multi-column dashboards, no permanent notification cards, no legend boxes, no bordered source/status pill clutter.
2. **Task-first display (NOT folder-first)**: Users frequently run multiple agents inside the **same repository**.
   - **Row Line 1**: Concise task title (auto-derived from the latest prompt, trimmed to ~18–22 characters; fallback to `cwd` basename only when prompt is empty; **never overwrite** if `isTitleCustom == true`).
   - **Row Line 2**: Clean inline muted metadata (no pill borders):
     - `waiting`: `Codex · 等审批 · 01:34` (`等审批` in amber/warning color)
     - `running`: `Antigravity · 干活中 · 02:42` (append ` · 📌N` if open notes > 0)
     - `done`: `Antigravity · 已完工 · +84 -19` (append ` · 📌N` if open notes > 0; `已完工` and `+N` in green, `-M` in red)
     - `freeing`: `获得自由啦 🎉`
     - `error`: `Codex · 出错 · 01:12` (error color)
3. **Exactly 1 primary action button per row**:
   - `waiting` → `↗` (jump to terminal/IDE window; amber tint)
   - `running` → `📌` (open quick-note panel pre-bound to this `sessionId`)
   - `done` / `error` → `🧦` ("Give a Sock" liberation animation → archives session & increments daily `🧦` counter)
4. **Progressive disclosure (accordion)**: Only **1 row** expanded at a time on row click:
   - `waiting`: single-line command/reason + `放行` (marks local status back to `running` or opens target window)
   - `running`: checkable per-session sticky notes (`暂无便签` if empty) + `+ 加便签`
   - `done` / `error`: compact `git diff --numstat` file list + checkable sticky notes + `复制 Prompt` + `切回 <App> ↗`
5. **Menu bar item**: **1 crisp 22pt animated pixel Brownie** representing the highest-priority active state (`waiting > running > done > error > sleeping`) + compact non-zero status counts (`⚠1 ●1 ✓1`). When idle (zero active sessions), render the sleeping sprite + `zZz`.
6. **Distinct 24×24 pixel sprites** (rendered via nearest-neighbor `.interpolation(.none)` — zero blur):
   - **Codex**: vibrant green pixel Brownie wearing a **yellow miner hardhat** with glowing lamp.
   - **Antigravity**: cosmic **purple/cyan space Brownie** inside a round glass dome helmet with cyan antenna.
   - **Avatar corner badge** (outside the sprite pixels so state is unmistakable at a glance): amber `!` circle (`waiting`), pulsing accent dot (`running`), green `✓` circle (`done`), red `!` circle (`error`).
   - Clicking any sprite triggers a playful squish bounce, `poke` SFX, and a short 1-line transient speech bubble (e.g. `别戳，在跑单测！`, `老板点允许！`, `赏只袜子呗 🧦`).
7. **Per-session Sticky Notes + Global Inbox**:
   - Notes bind to **`sessionId`** (or `"global"`), **not** to a repo path.
   - `⌘⇧N` opens a sleek single-line non-activating `NSPanel` (`Tab` cycles active sessions + `🌐 全局`, `Enter` saves & dismisses, `Esc` dismisses).
   - If open global notes exist, show a subtle `🌐 全局 · N` accordion row at the bottom of the popover list and a tiny dot on the header `📌` button.
8. **Header & Footer**:
   - Header (1 line, ~44pt): Left = `Brownie` (or `←` when inside Settings). Right = 3 icon buttons: `🎵` (BGM toggle), `📌` (quick note), `⚙` (in-place Settings view).
   - Footer (1 line, ~36pt): Left = `🧦 <freedTodayCount>`. Right = `⌘⇧N` (clickable shortcut hint).
   - Empty state: sleeping 52pt Brownie + `全部放生 · 呼呼大睡中`.
9. **Audio & Copyright-Safe BGM**:
   - Retro SFX (`poke`, `bell`, `loot`, `sock`, `tack`) gated by settings toggle.
   - Built-in **original royalty-free pastoral pixel BGM** (warm marimba + harp + bass + flute; smoothly low-pass filtered into music-box lullaby mode when zero active sessions remain).
   - **Local OST Folder option** in Settings (`背景音乐`: `内置田园像素风（免版权）` / `本地 OST 目录`): lets the user select their own folder of purchased audio files via `NSOpenPanel` persisted with a security-scoped bookmark. **NEVER bundle copyrighted game audio (e.g. Stardew Valley OST) inside this repo or app bundle.**
10. **Smart Notification Rules**:
    - `waiting` → notify immediately + `bell` SFX.
    - `done` → notify only if session elapsed duration **`>= 20s`** (configurable in `AppSettings.doneNotificationMinSeconds`) + `loot` SFX.
    - `error` → notify immediately.
    - `return` → gentle **`🔖 回到刚才`** reminder notification when the user finishes handling an interrupting session (`waiting -> running`, new prompt submitted on interrupting session, or giving a sock 🧦 to it) while `returnStack` is non-empty (5s debounce).
11. **Return Stack (Interrupted Chat Breadcrumb — `⌘⇧R`)**:
    - Jumping via Brownie from session A to session B automatically pushes A onto `returnStack` (LIFO, deduplicated, max depth 10). Users can also toggle **`🔖 未看完`** / **`🔖 已标记`** manually inside any expanded row when switching windows outside Brownie.
    - Render **at most 1 conditional 34pt strip** right below the header when `topReturnSession != nil`: `🔖 回到：<title>` + `[↩]` + `[×]`. When empty, occupies `0pt`.
    - Global shortcut **`⌘⇧R`** pops the stack and jumps straight back to the previous conversation.

---

## 2. Repository Layout (SwiftPM + `.app` Packager)

```text
Brownie/
├── AGENTS.md
├── Package.swift
├── Scripts/
│   ├── bundle_app.sh          # Assembles Brownie.app (LSUIElement=true) + Contents/Helpers/brownie-hook
│   └── demo_events.sh         # Sends sample Codex/Antigravity payloads to brownie-hook
├── Sources/
│   ├── BrownieCore/           # Pure Foundation logic (shared by App, CLI, and Tests)
│   │   ├── Models.swift       # AgentSource, AgentStatus, HookEvent, SessionRecord, DiffFileStat, StickyNote, AppSettings, PersistedState
│   │   ├── ReturnStack.swift  # ReturnBreadcrumbStack (LIFO, dedup, prune)
│   │   ├── TaskTitleExtractor.swift
│   │   ├── HookNormalizer.swift
│   │   ├── HookConfigInstaller.swift
│   │   └── SocketProtocol.swift
│   ├── BrownieHook/           # Fast synchronous CLI helper (~5-10ms, always exit 0)
│   │   └── main.swift
│   └── BrownieApp/            # macOS 14+ SwiftUI + AppKit Menu Bar App
│       ├── BrownieApp.swift
│       ├── PopoverContentView.swift
│       ├── SessionStore.swift
│       ├── SocketServer.swift
│       ├── GitDiffInspector.swift
│       ├── WindowFocuser.swift
│       ├── PixelSpriteView.swift
│       ├── SpotlightNotePanel.swift
│       ├── AudioManager.swift
│       ├── NotificationManager.swift
│       └── SettingsView.swift
└── Tests/
    └── BrownieCoreTests/
```

---

## 3. Unix Domain Socket Wire Protocol

- **Socket path**: `~/.brownie/b.sock` (resolved via `FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".brownie/b.sock").path`).
- **Directory permissions**: Create `~/.brownie` with POSIX mode `0700` (owner read/write/execute only).
- **Critical macOS pitfall**: Darwin `sockaddr_un.sun_path` is strictly **104 bytes** (including null terminator). **NEVER** put the socket inside `~/Library/Application Support/...` or long temp paths. Always verify UTF-8 byte length `< MemoryLayout.size(ofValue: addr.sun_path)`.
- **Framing**: Newline-delimited UTF-8 JSON (NDJSON). One `HookEvent` per short-lived connection, encoded with `JSONEncoder` (`.iso8601` date strategy) followed by `\n`. Max frame size: `64 KiB` (ignore oversized frames safely).
- **Lifecycle**:
  - `SocketServer` unlinks stale `b.sock` before `bind()` and on graceful shutdown, and applies `chmod(..., 0600)` after binding.
  - Reject or drop malformed JSON lines without crashing or blocking the accept loop.

---

## 4. Hard Hook Contracts (`brownie-hook`)

### CLI Interface
```text
brownie-hook --source <codex|antigravity> --event <EventName>
```

### Universal Invariants (NEVER Violate)
1. **Fail-open ALWAYS**: If Brownie is not running, the socket is missing/refused, stdin is empty or malformed JSON, or any I/O error occurs → **exit `0` silently**.
2. **Speed budget**: Total wall-clock runtime **`<= 100ms`**; socket connect + write timeout **`<= 80ms`** (`SO_SNDTIMEO` / non-blocking `poll`). Hooks execute **synchronously** inside both agents' loops — slow hooks stall the user's coding agent.
3. **Zero stdout pollution**: Never write logs, warnings, or errors to `stdout`. Debug logging goes to `stderr` **only** when `BROWNIE_DEBUG=1`.

### Antigravity (`~/.gemini/config/hooks.json`)
- Merge safely under top-level named key **`"brownie"`** (preserve all other top-level hook keys; create `hooks.json.brownie.bak` once before first modification).
- Hook structure:
  - `PreInvocation`: **flat array** of handler objects.
  - `PreToolUse`: **grouped array** with `"matcher": "ask_question"` and `"hooks": [...]`.
  - `PostToolUse`: **grouped array** with `"matcher": "ask_question"` and `"hooks": [...]`.
  - `Stop`: **flat array** of handler objects.
  - Handler timeout: `5` seconds.
- Stdin JSON uses **camelCase** (protojson): `conversationId`, `cwd`, `workspacePaths`, `lastUserInput`, `hookEventName`, `invocationNum`, `toolCall` (`name`, `args`), `terminationReason`, `error`, `fullyIdle`.
- Normalization mapping:
  - `PreInvocation` (`invocationNum == 0`) → `running` (also updates task title from `lastUserInput` if not custom)
  - `PreInvocation` (`invocationNum > 0`) → `running` (heartbeat; keep existing title)
  - `PreToolUse` (`toolCall.name == "ask_question"`) → `waiting` (extract question summary if present)
  - `PostToolUse` (`toolCall.name == "ask_question"`) → `running`
  - `Stop`: if `terminationReason == "ERROR"` → `error`, else → `done`
- **STRICT STDOUT (protojson strict parser)**:
  - `PreInvocation`, `PreToolUse`, `PostToolUse` → emit exact **`{}\n`** to `stdout`, exit `0`.
  - `Stop` → emit exact **`{"decision":"allow_stop"}\n`** to `stdout`, exit `0`.
  - Never emit unknown keys or empty stdout for Antigravity.

### Codex (`~/.codex/hooks.json`)
- Safe non-destructive JSON merge (preserve existing user hooks; create `hooks.json.brownie.bak` once before first modification).
- Events & normalization mapping:
  - `UserPromptSubmit` → `running` (update task title from prompt text if not custom)
  - `PermissionRequest` → `waiting` (capture pending command/tool summary in `pendingCommand`)
  - `PostToolUse` → `running` (clears `waiting` once user approves & tool finishes)
  - `Stop` → `done`
  - `SessionEnd` → `ended` (auto-archive or mark finished cleanly)
- Note: Accept both `snake_case` and `camelCase` / `kebab-case` field aliases defensively in `HookNormalizer` (`session_id` / `sessionId` / `thread-id`, `cwd`, `prompt` / `last_user_prompt` / `input-messages`, `tool_name` / `toolName`, `command`, `last_assistant_message` / `last-assistant-message`).
- **STRICT STDOUT & EXIT**:
  - Emit **0 bytes to `stdout`** (completely empty!) and **always exit `0`**.
  - **WHY**: Exit code `2` on `Stop` forces Codex to keep looping; non-empty stdout on `PermissionRequest` can interfere with or auto-decide approval prompts.
- **Trust requirement**: Codex silently ignores newly written or edited hooks until the user reviews and trusts them inside Codex via `/hooks` (CLI) or `Settings > Hooks` (Desktop). Persist `codexHasReceivedEvent: Bool` in `AppSettings`: display **`待 /hooks Trust`** until the first real Codex event arrives, then flip to **`✓ 已就绪`**.

---

## 5. Persistence, Git Diff & Concurrency Rules

- **State persistence**: Atomic JSON write (`Data.write(to:options:.atomic)`) to `~/Library/Application Support/Brownie/state.json`. Persist active sessions, sticky notes, daily `freedTodayCount` (reset when calendar day changes), and `AppSettings`.
- **Git diff inspection**: Run off the main thread via `/usr/bin/git -C <cwd> diff --numstat HEAD` (fallback to `/usr/bin/git -C <cwd> diff --numstat` when `HEAD` does not exist yet) plus `status --porcelain`, with a **2-second timeout**. Never block UI or hook responses on git.
- **Swift concurrency**:
  - `SessionStore` is `@MainActor` (`@Observable` class).
  - `SocketServer`, `GitDiffInspector`, `AudioManager` synthesis/playback, and file I/O run off the main actor and hop back cleanly to `@MainActor` only when mutating store state.
  - Ensure all types crossing actor boundaries are `Sendable`.
- **Verification**: Every task **must** run and pass:
  ```bash
  swift test
  swift build
  ```
  Report exact commands executed and concise results. Do not leave warnings or failing tests behind.
