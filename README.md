# Brownie

> 多 Agent 极简 macOS 菜单栏伴侣 — 苏格兰家养小精灵 × 赏袜子放生 🧦 × 田园像素风
>
> A lightweight, local-only macOS menu bar companion for running **Codex** and **Antigravity** in parallel.

Brownie 灵感源自苏格兰民间传说中的家养小精灵（Brownie，公有领域 folklore，零 IP 风险），搭配温暖的田园像素风格：当多个 AI 编程 Agent 并行工作时，菜单栏上的像素小精灵会实时告诉你谁在干活、谁在等审批、谁已经完工。任务完成后，点击 **赏只袜子（🧦）** 即可将其放生归档，并累计今日放生数。

- **平台 / Platform**: macOS 14.0+ (Sonoma), Swift 5.10+, native SwiftUI + AppKit（可在「应用程序」/ Spotlight 中可见，带像素专属图标，运行后保持轻量菜单栏 + 跨 App 悬浮窗）
- **隐私 / Local-only**: 默认纯本地运行，通过 Unix Domain Socket (`~/.brownie/b.sock`) 通信；可选开启本机回环桥接 (`http://127.0.0.1:47821`) 对接云端 Antigravity 浏览器扩展与远端 Hook，零第三方 SwiftPM 依赖
- **角色区分 / Distinct Sprites**（24×24 最近邻渲染，无模糊）：
  - **Codex**：绿色像素小精灵，戴 **黄色矿工安全帽**（带发光头灯）
  - **Antigravity**：紫/青色太空像素小精灵，戴 **圆形玻璃穹顶头盔**（带青色天线）
  - 点击任意小精灵会触发 Q 弹压缩动画、`poke` 音效和单行俏皮气泡（如 `别戳，在跑单测！`）

---

## 快速开始 / Quick Start

### 1. 运行测试 / Run Tests

```bash
swift test
```

> 提示：`swift test` 依赖完整版 Xcode 附带的 `XCTest` 框架；若本机仅安装了 Command Line Tools（`xcode-select --install`），可直接跳过 `swift test` 并执行下方 `./Scripts/bundle_app.sh` 打包安装。

### 2. 直接运行 / Run via SwiftPM

```bash
swift run Brownie
```

### 3. 打包为 `.app` 并启动 / Bundle & Launch

```bash
./Scripts/bundle_app.sh && open build/Brownie.app
```

打包脚本会自动执行：
1. `swift build -c release`
2. 生成像素 Brownie 应用图标 `build/Brownie.app/Contents/Resources/AppIcon.icns`（自动调用 `iconutil`，不可用时使用纯 Python fallback）
3. 组装 `build/Brownie.app/Contents/`（含 `MacOS/Brownie`、`Helpers/brownie-hook`、`Resources/AppIcon.icns` 与 `Info.plist`）
4. 若环境存在 `codesign`，自动执行本地 ad-hoc 签名：

```bash
codesign --force --deep --sign - build/Brownie.app
```

### 4. 发送模拟事件验证 Hook 协议 / Smoke-test with Demo Events

```bash
./Scripts/demo_events.sh
```

可选传入自定义 `brownie-hook` 路径：

```bash
./Scripts/demo_events.sh /path/to/brownie-hook
```

脚本会依次发送 Codex `PermissionRequest`、Antigravity `PreInvocation`、Antigravity `PreInvocation → Stop` 以及一条损坏的 Codex JSON，并严格校验：
- Codex：退出码为 `0` 且 `stdout` 为 **0 字节**
- Antigravity `PreInvocation`：退出码为 `0` 且 `stdout` 为精确 `{}`（单行 JSON）
- Antigravity `Stop`：退出码为 `0` 且 `stdout` 为精确 `{"decision":"allow_stop"}`

调试 `brownie-hook` 时可设置 `BROWNIE_DEBUG=1`（调试日志仅输出到 `stderr`，绝不污染 `stdout`）。

---

## 接入 Codex 与 Antigravity / Hook Integration

可在 Brownie 菜单栏弹层右上角 `⚙` 设置页中一键安装/卸载 Hook。所有配置写入均采用 **非破坏性 JSON 合并** 与原子写入，并在首次修改前自动备份为 `*.brownie.bak`。

| Agent | 配置文件 | 合并策略 | 严格协议要求 |
| --- | --- | --- | --- |
| **Antigravity** | `~/.gemini/config/hooks.json` | 顶层 `"brownie"` 键（`PreInvocation`、`PreToolUse`/`PostToolUse` 匹配 `ask_question`、`Stop`，超时 `5s`） | `PreInvocation`/`PreToolUse`/`PostToolUse` 输出精确 `{}\n`；`Stop` 输出精确 `{"decision":"allow_stop"}\n` |
| **Codex** | `~/.codex/hooks.json` | 合并到 `"hooks"`（`UserPromptSubmit`、`PermissionRequest`、`PostToolUse`、`Stop`、`SessionEnd`），保留已有用户 hook | 永远退出码 `0` 且 `stdout` **完全为空（0 字节）**，避免阻断审批或引发 `Stop` 死循环 |

> **⚠️ 重要提醒：Codex `/hooks` Trust**
>
> Codex 默认会静默忽略新写入或修改过的 hooks，直到你在 Codex 中手动审核并信任它们：
> - **CLI**：运行 `codex` 后执行 `/hooks`，找到 **`Brownie 状态同步`**（或条目 **`Hook 1`**）并点击 **Trust** 信任按钮
> - **Desktop**：进入 `Settings > Hooks`，审核对应条目（`Brownie 状态同步` / `Hook 1`）并点击 **Trust**
>
> 在收到第一条真实 Codex 事件前，Brownie 设置页会显示 **`待 /hooks Trust`**；收到后自动切换为 **`✓ 已就绪`**。

### 云端 Antigravity 浏览器扩展与远端 Hook

除了本机 Hook 之外，Brownie 还提供可选的本机回环桥接服务（默认 `http://127.0.0.1:47821`，需使用 `X-Brownie-Token` 鉴权）：

1. **配套浏览器扩展（`Extensions/brownie-antigravity-bridge`）**
   - 在 Chrome（`chrome://extensions`）/ Arc（`arc://extensions`）/ Edge（`edge://extensions`）开启「开发者模式」→ **加载已解压的扩展程序** → 选择 `Extensions/brownie-antigravity-bridge` 目录。
   - 打开 Brownie 设置页复制 **Bridge Token**，粘贴到扩展弹窗并点击 **保存并测试**，显示 `✓ 已连接 Brownie` 即可。
   - 详见 [Extensions/brownie-antigravity-bridge/README.md](Extensions/brownie-antigravity-bridge/README.md)。

2. **远端 / 云端 VM Hook 转发脚本（`Scripts/brownie-remote-hook.sh`）**
   - 在远端开发环境或经 SSH 端口转发打通本机回环桥接后，配置以下环境变量即可把 Hook 状态推送至 Brownie：
     - `BROWNIE_BRIDGE_URL`：本机或转发后的桥接地址（例如 `http://127.0.0.1:47821`）
     - `BROWNIE_BRIDGE_TOKEN`：Brownie 设置页中显示的 **Bridge Token**

### 本地 IPC 安全细节

- Socket 路径：`~/.brownie/b.sock`（避开 macOS `sockaddr_un.sun_path` 104 字节上限）
- 权限：目录 `~/.brownie` 为 `0700`，Socket 文件为 `0600`
- Fail-open：即使 Brownie 未启动、Socket 不可用或输入 JSON 损坏，`brownie-hook` 也会在 `<= 100ms` 预算内静默退出 `0`

### 隐藏特定任务（`[brownie:ignore]`）

在不想出现在 Brownie 列表中的任务（如 Codex / Antigravity 的定时任务或自动化任务）的 Prompt 任意位置加入 **`[brownie:ignore]`**（大小写不敏感，允许方括号/冒号两侧有空白），Brownie 会在 Hook、本地 SQLite / rollout / transcript 同步、远端 Hook 脚本及桌面同步中静默跳过该任务（不进列表、不弹窗、不响铃）。只出现在 `# AGENTS.md`、`<INSTRUCTIONS>`、助手回复或工具输出中的标记不会误触发忽略。

---

## 快捷键 `⌘⇧N` 与赏袜子放生（🧦）

### 极简任务行与单按钮设计

每个任务按**任务标题优先**（而非仓库文件夹名）显示，每行仅保留 1 个主操作按钮：

- **等审批 (`waiting`)** → `↗` 跳回终端 / IDE 窗口（立即通知 + `bell` 音效）
- **干活中 (`running`)** → `📌` 打开预绑定到该 `sessionId` 的便签
- **已完工 (`done`) / 出错 (`error`)** → `🧦` **赏只袜子放生**（播放放生动画 + `sock` 音效，归档任务并增加底部今日 `🧦` 计数；`done` 仅在耗时 `>= 20s` 时发通知）

点击任务行可展开单行手风琴详情（同一时间仅展开 1 行）：审批命令与 `放行`、按会话绑定的可勾选便签、`git diff --numstat` 文件变更汇总、`复制 Prompt`、`切回 <App> ↗`。

### 点击跳回行为 / Click-to-Jump

- **Codex Desktop**：优先打开 `codex://threads/<id>` 直达对应线程；若系统无对应协议 handler，则自动回退激活 Codex 或终端窗口。
- **本机 Antigravity**：激活 `Antigravity` 应用窗口，并提示可右键任务行复制标题后在 App 内按 **`⌘K`** 粘贴快速定位。
- **云端 Antigravity**：搭配 [Brownie Antigravity Bridge](Extensions/brownie-antigravity-bridge/README.md) 扩展同步 `https://antigravity.google.com` 标签页后，点击条目会自动聚焦已打开的对应标签页与窗口；若标签页已关闭，则自动新建标签页打开。

### 全局快捷便签 `⌘⇧N` 与中断回归 `⌘⇧R`

基于 Carbon `RegisterEventHotKey` 实现，**无需辅助功能（Accessibility）权限**：
- 按 **`⌘⇧N`** 随时呼出轻量单行便签面板（不抢夺当前应用焦点）：
  - **`Tab`**：在当前活跃会话与 `🌐 全局` 收件箱之间切换
  - **`Enter`**：保存并关闭
  - **`Esc`**：直接关闭
- **中断回归书签（`⌘⇧R`）**：看到会话 A 一半被会话 B 打断时，通过 Brownie 跳转会自动把 A 压入回归栈（也可在展开行点 `🔖 未看完` 手动标记）。在 B 完成审批、发出新一轮提问或赏袜子放生后，Brownie 会弹出 **`🔖 回到刚才：<A>`** 温柔提醒，并在顶栏下方出现 1 条极简回归条（栈空时自动隐藏）；随时按 **`⌘⇧R`** 一键闪回 A。

---

## 背景音乐与版权说明 / Audio & Copyright

- **内置免版权音乐（默认）**：`内置田园像素风（免版权）` — 原创实时合成的 G 大调田园像素音乐（马林巴 + 竖琴琶音 + 低音贝斯 + 长笛）；当所有小精灵都放生休息时，自动平滑低通滤波切换为轻柔的八音盒摇篮曲模式。同时内置复古 SFX（`poke`、`bell`、`loot`、`sock`、`tack`），可在设置中开关。
- **本地 OST 目录（可选）**：你可以在设置中选择 **`本地 OST 目录`**，通过系统目录选择器（`NSOpenPanel` + Security-Scoped Bookmark 持久化授权）指定**你自己购买的正版星露谷物语 OST（或其他本地音频文件夹）**，支持 `.mp3`、`.m4a`、`.wav`、`.aiff`、`.flac` 循环播放。
- **版权声明**：本仓库及打包产物 **不包含任何第三方受版权保护的音频或游戏素材**（不包含星露谷 OST 或任何外部音频文件）。

---

## 仓库结构 / Repository Layout

```text
Brownie/
├── AGENTS.md                  # 架构、协议与 UI 极简规范（Single Source of Truth）
├── Package.swift
├── Extensions/
│   └── brownie-antigravity-bridge/ # 云端 Antigravity 浏览器扩展（Chrome/Arc/Edge MV3）
├── Scripts/
│   ├── bundle_app.sh          # 打包 build/Brownie.app（含 Helpers/brownie-hook）
│   ├── brownie-remote-hook.sh # 远端/云端 VM Hook 转发脚本（BRIDGE_URL + TOKEN）
│   └── demo_events.sh         # Hook 协议自检与模拟事件脚本
├── Sources/
│   ├── BrownieCore/           # 纯 Foundation 核心库（Models、Normalizer、Installer、Socket）
│   ├── BrownieHook/           # 同步低延迟 CLI helper（brownie-hook）
│   └── BrownieApp/            # macOS 14+ 菜单栏应用（SwiftUI + AppKit）
└── Tests/
    └── BrownieCoreTests/
```

详见 [AGENTS.md](AGENTS.md)。
