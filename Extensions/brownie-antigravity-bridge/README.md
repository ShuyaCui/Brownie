# Brownie Antigravity Bridge（浏览器扩展）

零依赖的 Manifest V3 配套扩展，用于将云端 Antigravity 网页版（`https://antigravity.google.com`）的对话状态实时同步到本机 Brownie 浮窗，并支持在 Brownie 中点击条目一键跳回对应的浏览器标签页。

## 安装步骤（Chrome / Arc / Edge）

1. 打开浏览器的扩展管理页面：
   - **Chrome**：`chrome://extensions`
   - **Arc**：`arc://extensions`
   - **Edge**：`edge://extensions`
2. 打开右上角的 **开发者模式（Developer mode）**。
3. 点击 **加载已解压的扩展程序（Load unpacked）**。
4. 选择本仓库中的 `Extensions/brownie-antigravity-bridge` 目录。

## 配置 Token 并连接

1. 启动本机 Brownie，打开菜单栏弹层右上角 `⚙` 设置页。
2. 确认已开启本机云端桥接（默认监听 `http://127.0.0.1:47821`），复制 **Bridge Token**。
3. 点击浏览器工具栏中的 **Brownie Bridge** 扩展图标，粘贴 Token（如有自定义端口请同步修改），点击 **保存并测试**。
4. 状态徽章变为 **`✓ 已连接 Brownie`** 即表示连通与 Token 校验通过。

## 工作方式

- 扩展仅访问 `https://antigravity.google.com/*` 与本机回环地址 `http://127.0.0.1/*`，不会向任何第三方服务器发送数据。
- 当你打开云端 Antigravity 页面时，扩展会识别当前对话及侧边栏会话状态（`waiting` / `running` / `done`），每 2.5 秒及 DOM 变更后防抖 500ms 同步到 Brownie。
- 多标签页同时打开时，会按 `waiting > running > done` 优先级合并同一对话状态。
- 当你在 Brownie 浮窗点击某条云端 Antigravity 对话时，扩展会自动切到已打开的对应标签页并聚焦窗口；若标签页已关闭，则自动新建标签页打开。

## 常见问题

- **显示「未连接 Brownie」**：请确认 Brownie 正在运行、已开启云端桥接，且端口与设置页一致（默认 `47821`）。
- **显示「Token 不正确」**：Token 可能已在 Brownie 中重置，重新复制粘贴后点击 **保存并测试** 即可。
- **页面长时间未更新**：重新加载扩展后，请刷新一次已打开的 `antigravity.google.com` 标签页。
