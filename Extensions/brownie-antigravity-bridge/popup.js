(function () {
  "use strict";

  const DEFAULT_PORT = 47821;

  const statusBadge = document.getElementById("statusBadge");
  const tokenInput = document.getElementById("tokenInput");
  const toggleTokenBtn = document.getElementById("toggleTokenBtn");
  const portInput = document.getElementById("portInput");
  const saveTestBtn = document.getElementById("saveTestBtn");
  const syncedCountEl = document.getElementById("syncedCount");
  const lastSyncTextEl = document.getElementById("lastSyncText");
  const feedbackTextEl = document.getElementById("feedbackText");

  function normalizePort(raw) {
    const num = Number.parseInt(String(raw ?? "").trim(), 10);
    if (Number.isInteger(num) && num >= 1 && num <= 65535) {
      return num;
    }
    return DEFAULT_PORT;
  }

  function formatSyncTime(timestamp) {
    if (!timestamp || !Number.isFinite(timestamp)) {
      return "尚未同步";
    }
    const d = new Date(timestamp);
    const pad = function (n) { return String(n).padStart(2, "0"); };
    return pad(d.getHours()) + ":" + pad(d.getMinutes()) + ":" + pad(d.getSeconds());
  }

  function applyStatus(status, message, isOk) {
    statusBadge.classList.remove("connected", "unauthorized");

    if (status === "connected") {
      statusBadge.classList.add("connected");
      statusBadge.textContent = "✓ 已连接 Brownie";
    } else if (status === "unauthorized" || status === "missing_token") {
      statusBadge.classList.add("unauthorized");
      statusBadge.textContent = "⚠ Token 不正确";
    } else {
      statusBadge.textContent = "未连接 Brownie";
    }

    feedbackTextEl.classList.toggle("ok", Boolean(isOk));
    feedbackTextEl.textContent = message || "";
  }

  function renderState(data) {
    const count = Number.isFinite(data.syncedCount) ? data.syncedCount : 0;
    syncedCountEl.textContent = String(count);
    lastSyncTextEl.textContent = formatSyncTime(data.lastSyncAt);

    if (data.lastStatus === "connected") {
      applyStatus("connected", "", true);
    } else if (data.lastStatus === "unauthorized" || data.lastStatus === "missing_token") {
      applyStatus(data.lastStatus, data.lastError || "请检查 Bridge Token", false);
    } else if (data.lastStatus === "error") {
      applyStatus("disconnected", data.lastError || "同步失败", false);
    } else {
      applyStatus("disconnected", data.lastError || "", false);
    }
  }

  async function loadInitialState() {
    try {
      const data = await chrome.storage.local.get([
        "bridgeToken",
        "bridgePort",
        "lastSyncAt",
        "lastStatus",
        "lastError",
        "syncedCount"
      ]);
      tokenInput.value = typeof data.bridgeToken === "string" ? data.bridgeToken : "";
      portInput.value = String(normalizePort(data.bridgePort));
      renderState(data);
    } catch (_) {
      applyStatus("disconnected", "无法读取扩展存储", false);
    }
  }

  toggleTokenBtn.addEventListener("click", function () {
    const showing = tokenInput.type === "text";
    tokenInput.type = showing ? "password" : "text";
    toggleTokenBtn.textContent = showing ? "显示" : "隐藏";
  });

  saveTestBtn.addEventListener("click", async function () {
    const bridgeToken = tokenInput.value.trim();
    const bridgePort = normalizePort(portInput.value);
    portInput.value = String(bridgePort);

    saveTestBtn.disabled = true;
    saveTestBtn.textContent = "测试中…";
    feedbackTextEl.classList.remove("ok");
    feedbackTextEl.textContent = "";

    try {
      await chrome.storage.local.set({
        bridgeToken: bridgeToken,
        bridgePort: bridgePort
      });

      const result = await chrome.runtime.sendMessage({
        type: "POPUP_TEST_CONNECTION",
        bridgeToken: bridgeToken,
        bridgePort: bridgePort
      });

      if (result && result.ok) {
        if (Number.isFinite(result.syncedCount)) {
          syncedCountEl.textContent = String(result.syncedCount);
        }
        lastSyncTextEl.textContent = formatSyncTime(Date.now());
        const ver = result.version ? "（Brownie " + result.version + "）" : "";
        applyStatus("connected", "连接与 Token 校验通过" + ver, true);
      } else {
        const status = result && result.status ? result.status : "disconnected";
        const err = result && result.error ? result.error : "无法连接 Brownie";
        applyStatus(status, err, false);
      }
    } catch (_) {
      applyStatus("disconnected", "测试失败，请确认扩展已启用后重试", false);
    } finally {
      saveTestBtn.disabled = false;
      saveTestBtn.textContent = "保存并测试";
    }
  });

  chrome.storage.onChanged.addListener(function (changes, areaName) {
    if (areaName !== "local") {
      return;
    }
    if (changes.lastSyncAt || changes.lastStatus || changes.lastError || changes.syncedCount) {
      chrome.storage.local.get(["lastSyncAt", "lastStatus", "lastError", "syncedCount"]).then(renderState);
    }
  });

  loadInitialState();
})();
