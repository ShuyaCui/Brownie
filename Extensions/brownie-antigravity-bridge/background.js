(function () {
  "use strict";

  const ANTIGRAVITY_ORIGIN = "https://antigravity.google.com";
  const ANTIGRAVITY_URL_PATTERN = "https://antigravity.google.com/*";
  const DEFAULT_PORT = 47821;
  const FOCUS_POLL_INTERVAL_MS = 1200;
  const REQUEST_TIMEOUT_MS = 4000;

  const STATUS_PRIORITY = {
    waiting: 3,
    running: 2,
    done: 1
  };

  const UUID_REGEX = /\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b/i;
  const PATH_CONV_REGEX = /\/(?:c|conversations)\/([a-zA-Z0-9][a-zA-Z0-9._-]{2,127})(?:\/|$)/i;
  const GENERIC_TITLE_REGEX = /^(?:Google\s+)?Antigravity$/i;

  // Map<tabId, { updatedAt: number, url: string, sessions: Array }>
  const tabSnapshots = new Map();

  let focusPollTimer = null;
  let focusPollInFlight = false;
  let snapshotInFlight = false;
  let snapshotQueued = false;

  function detectClientApp() {
    const ua = (typeof navigator !== "undefined" && navigator.userAgent) ? navigator.userAgent : "";
    if (/\bArc\b/i.test(ua)) {
      return "Arc";
    }
    if (/Edg\//.test(ua)) {
      return "Microsoft Edge";
    }
    if (/Brave/i.test(ua)) {
      return "Brave Browser";
    }
    return "Google Chrome";
  }

  function normalizePort(rawPort) {
    const num = Number.parseInt(String(rawPort ?? "").trim(), 10);
    if (Number.isInteger(num) && num >= 1 && num <= 65535) {
      return num;
    }
    return DEFAULT_PORT;
  }

  function normalizeToken(rawToken) {
    return typeof rawToken === "string" ? rawToken.trim() : "";
  }

  function getBaseUrl(port) {
    return "http://127.0.0.1:" + normalizePort(port);
  }

  async function readConfig() {
    const stored = await chrome.storage.local.get(["bridgeToken", "bridgePort"]);
    return {
      token: normalizeToken(stored.bridgeToken),
      port: normalizePort(stored.bridgePort)
    };
  }

  async function writeSyncState(patch) {
    try {
      await chrome.storage.local.set(patch);
    } catch (_) {
      // Ignore transient storage write errors.
    }
  }

  function extractConversationId(urlString) {
    if (!urlString) {
      return null;
    }
    let parsed;
    try {
      parsed = new URL(urlString);
    } catch (_) {
      return null;
    }
    if (parsed.origin !== ANTIGRAVITY_ORIGIN) {
      return null;
    }

    const pathMatch = parsed.pathname.match(PATH_CONV_REGEX);
    if (pathMatch) {
      return decodeURIComponent(pathMatch[1]);
    }

    const paramP = parsed.searchParams.get("p");
    if (paramP) {
      const normalizedP = paramP.startsWith("/") ? paramP : "/" + paramP;
      const pMatch = normalizedP.match(PATH_CONV_REGEX);
      if (pMatch) {
        return decodeURIComponent(pMatch[1]);
      }
      const pUuid = paramP.match(UUID_REGEX);
      if (pUuid) {
        return pUuid[1].toLowerCase();
      }
    }

    for (const key of ["conversationId", "conversation", "threadId", "c", "id"]) {
      const value = parsed.searchParams.get(key);
      if (!value) {
        continue;
      }
      const uuidMatch = value.match(UUID_REGEX);
      if (uuidMatch) {
        return uuidMatch[1].toLowerCase();
      }
      if (key !== "id" && !/[\s/?#]/.test(value)) {
        return value.trim();
      }
    }

    const hashUuid = parsed.hash.match(UUID_REGEX);
    if (hashUuid) {
      return hashUuid[1].toLowerCase();
    }

    const uuidMatch = (parsed.pathname + " " + parsed.search).match(UUID_REGEX);
    if (uuidMatch) {
      return uuidMatch[1].toLowerCase();
    }

    return null;
  }

  function sanitizeAntigravityUrl(rawUrl) {
    if (!rawUrl || typeof rawUrl !== "string") {
      return null;
    }
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol === "https:" && parsed.origin === ANTIGRAVITY_ORIGIN) {
        return parsed.toString();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  function normalizeComparableUrl(rawUrl) {
    try {
      const parsed = new URL(rawUrl);
      const path = parsed.pathname.replace(/\/+$/, "") || "/";
      return parsed.origin + path + parsed.search;
    } catch (_) {
      return rawUrl;
    }
  }

  async function fetchWithTimeout(url, options) {
    const controller = new AbortController();
    const timer = setTimeout(function () {
      controller.abort();
    }, REQUEST_TIMEOUT_MS);
    try {
      return await fetch(url, Object.assign({}, options, { signal: controller.signal }));
    } finally {
      clearTimeout(timer);
    }
  }

  function sanitizeSession(raw) {
    if (!raw || typeof raw.sessionId !== "string") {
      return null;
    }
    const sessionId = raw.sessionId.trim();
    if (!sessionId) {
      return null;
    }
    const status = STATUS_PRIORITY[raw.status] ? raw.status : "done";
    const truncate = function (text, maxLen) {
      const chars = Array.from(text);
      return chars.length > maxLen ? chars.slice(0, maxLen - 1).join("").trimEnd() + "…" : text;
    };
    const title = (typeof raw.title === "string" && raw.title.trim())
      ? truncate(raw.title.trim(), 60)
      : "Antigravity 对话";
    const deepLinkURL = sanitizeAntigravityUrl(raw.deepLinkURL) || ANTIGRAVITY_ORIGIN;

    const session = {
      sessionId: sessionId,
      title: title,
      status: status,
      deepLinkURL: deepLinkURL,
      isRemote: true
    };
    if (status === "waiting" && typeof raw.pendingCommand === "string" && raw.pendingCommand.trim()) {
      session.pendingCommand = truncate(raw.pendingCommand.trim(), 140);
    }
    return session;
  }

  async function getOpenAntigravityTabs() {
    try {
      return await chrome.tabs.query({ url: ANTIGRAVITY_URL_PATTERN });
    } catch (_) {
      return [];
    }
  }

  async function buildMergedSessions(openTabs) {
    const tabs = openTabs || (await getOpenAntigravityTabs());
    const openIds = new Set(tabs.map(function (t) { return t.id; }));

    // Prune closed tabs that might have been missed across service worker restarts.
    for (const tabId of Array.from(tabSnapshots.keys())) {
      if (!openIds.has(tabId)) {
        tabSnapshots.delete(tabId);
      }
    }

    const merged = new Map();
    for (const entry of tabSnapshots.values()) {
      for (const rawSession of entry.sessions) {
        const next = sanitizeSession(rawSession);
        if (!next) {
          continue;
        }
        const existing = merged.get(next.sessionId);
        if (!existing) {
          merged.set(next.sessionId, {
            session: next,
            updatedAt: entry.updatedAt
          });
          continue;
        }

        const prevPrio = STATUS_PRIORITY[existing.session.status] || 0;
        const nextPrio = STATUS_PRIORITY[next.status] || 0;
        const chooseNextStatus =
          nextPrio > prevPrio || (nextPrio === prevPrio && entry.updatedAt >= existing.updatedAt);

        const prevTitleGeneric = GENERIC_TITLE_REGEX.test(existing.session.title);
        const nextTitleGeneric = GENERIC_TITLE_REGEX.test(next.title);
        let title = existing.session.title;
        if (prevTitleGeneric && !nextTitleGeneric) {
          title = next.title;
        } else if (!nextTitleGeneric && entry.updatedAt >= existing.updatedAt) {
          title = next.title;
        }

        const status = chooseNextStatus ? next.status : existing.session.status;
        const deepLinkURL = entry.updatedAt >= existing.updatedAt
          ? next.deepLinkURL
          : existing.session.deepLinkURL;

        const out = {
          sessionId: next.sessionId,
          title: title,
          status: status,
          deepLinkURL: deepLinkURL,
          isRemote: true
        };
        if (status === "waiting") {
          const cmd = next.pendingCommand || existing.session.pendingCommand;
          if (cmd) {
            out.pendingCommand = cmd;
          }
        }

        merged.set(next.sessionId, {
          session: out,
          updatedAt: Math.max(existing.updatedAt, entry.updatedAt)
        });
      }
    }

    return Array.from(merged.values()).map(function (item) {
      return item.session;
    });
  }

  async function handleFocusUrl(rawFocusUrl) {
    const focusUrl = sanitizeAntigravityUrl(rawFocusUrl);
    if (!focusUrl) {
      return false;
    }

    const tabs = await getOpenAntigravityTabs();
    const targetComparable = normalizeComparableUrl(focusUrl);
    const targetConvId = extractConversationId(focusUrl);

    let matchedTab = tabs.find(function (t) {
      return t.url === focusUrl;
    });

    if (!matchedTab) {
      matchedTab = tabs.find(function (t) {
        return typeof t.url === "string" && normalizeComparableUrl(t.url) === targetComparable;
      });
    }

    if (!matchedTab && targetConvId) {
      matchedTab = tabs.find(function (t) {
        return typeof t.url === "string" && extractConversationId(t.url) === targetConvId;
      });
    }

    if (matchedTab && typeof matchedTab.id === "number") {
      await chrome.tabs.update(matchedTab.id, { active: true });
      if (typeof matchedTab.windowId === "number") {
        await chrome.windows.update(matchedTab.windowId, { focused: true });
      }
      return true;
    }

    await chrome.tabs.create({ url: focusUrl, active: true });
    return true;
  }

  async function pushMergedSnapshot() {
    if (snapshotInFlight) {
      snapshotQueued = true;
      return;
    }

    snapshotInFlight = true;
    try {
      do {
        snapshotQueued = false;
        const openTabs = await getOpenAntigravityTabs();
        const sessions = await buildMergedSessions(openTabs);
        const config = await readConfig();

        if (!config.token) {
          await writeSyncState({
            lastStatus: "missing_token",
            lastError: "请先在弹窗填写 Bridge Token",
            syncedCount: 0
          });
          continue;
        }

        const url = getBaseUrl(config.port) + "/v1/snapshot";
        try {
          const response = await fetchWithTimeout(url, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              "X-Brownie-Token": config.token
            },
            body: JSON.stringify({
              source: "antigravity",
              clientApp: detectClientApp(),
              sessions: sessions
            })
          });

          if (response.status === 401) {
            await writeSyncState({
              lastSyncAt: Date.now(),
              lastStatus: "unauthorized",
              lastError: "Token 不正确 (HTTP 401)",
              syncedCount: 0
            });
            continue;
          }

          if (!response.ok) {
            await writeSyncState({
              lastSyncAt: Date.now(),
              lastStatus: "error",
              lastError: "同步失败 (HTTP " + response.status + ")",
              syncedCount: 0
            });
            continue;
          }

          let data = null;
          try {
            data = await response.json();
          } catch (_) {
            data = null;
          }

          await writeSyncState({
            lastSyncAt: Date.now(),
            lastStatus: "connected",
            lastError: "",
            syncedCount: sessions.length
          });

          if (data && typeof data.focusUrl === "string" && data.focusUrl) {
            await handleFocusUrl(data.focusUrl);
          }
        } catch (_) {
          await writeSyncState({
            lastSyncAt: Date.now(),
            lastStatus: "disconnected",
            lastError: "未连接 Brownie",
            syncedCount: 0
          });
        }
      } while (snapshotQueued);
    } finally {
      snapshotInFlight = false;
    }
  }

  function stopFocusPolling() {
    if (focusPollTimer !== null) {
      clearInterval(focusPollTimer);
      focusPollTimer = null;
    }
  }

  async function pollFocusOnce() {
    if (focusPollInFlight) {
      return;
    }
    focusPollInFlight = true;
    try {
      const openTabs = await getOpenAntigravityTabs();
      if (openTabs.length === 0) {
        stopFocusPolling();
        return;
      }

      const config = await readConfig();
      if (!config.token) {
        return;
      }

      const response = await fetchWithTimeout(getBaseUrl(config.port) + "/v1/focus-poll", {
        method: "GET",
        headers: {
          "X-Brownie-Token": config.token
        }
      });

      if (response.status === 401) {
        await writeSyncState({
          lastStatus: "unauthorized",
          lastError: "Token 不正确 (HTTP 401)"
        });
        return;
      }
      if (!response.ok) {
        return;
      }

      const data = await response.json();
      if (data && typeof data.focusUrl === "string" && data.focusUrl) {
        await handleFocusUrl(data.focusUrl);
      }
    } catch (_) {
      // Quietly ignore transient disconnects between polls.
    } finally {
      focusPollInFlight = false;
    }
  }

  async function syncFocusPollLifecycle() {
    const openTabs = await getOpenAntigravityTabs();
    if (openTabs.length > 0) {
      if (focusPollTimer === null) {
        focusPollTimer = setInterval(function () {
          pollFocusOnce();
        }, FOCUS_POLL_INTERVAL_MS);
      }
    } else {
      stopFocusPolling();
    }
  }

  async function testConnection(overrideConfig) {
    const stored = await readConfig();
    const token = overrideConfig && typeof overrideConfig.bridgeToken === "string"
      ? normalizeToken(overrideConfig.bridgeToken)
      : stored.token;
    const port = overrideConfig && overrideConfig.bridgePort !== undefined
      ? normalizePort(overrideConfig.bridgePort)
      : stored.port;

    if (overrideConfig) {
      await chrome.storage.local.set({
        bridgeToken: token,
        bridgePort: port
      });
    }

    const baseUrl = getBaseUrl(port);

    // 1. Check reachability with unauthenticated /v1/health.
    let healthData = null;
    try {
      const healthRes = await fetchWithTimeout(baseUrl + "/v1/health", { method: "GET" });
      if (!healthRes.ok) {
        await writeSyncState({
          lastSyncAt: Date.now(),
          lastStatus: "disconnected",
          lastError: "健康检查失败 (HTTP " + healthRes.status + ")"
        });
        return {
          ok: false,
          status: "disconnected",
          error: "无法连接 Brownie 本地桥接 (HTTP " + healthRes.status + ")"
        };
      }
      healthData = await healthRes.json();
      if (!healthData || !healthData.ok) {
        await writeSyncState({
          lastSyncAt: Date.now(),
          lastStatus: "disconnected",
          lastError: "端口返回的响应不是 Brownie"
        });
        return {
          ok: false,
          status: "disconnected",
          error: "端口返回的响应不是 Brownie"
        };
      }
    } catch (_) {
      await writeSyncState({
        lastSyncAt: Date.now(),
        lastStatus: "disconnected",
        lastError: "未连接 Brownie"
      });
      return {
        ok: false,
        status: "disconnected",
        error: "无法连接 http://127.0.0.1:" + port + "，请确认 Brownie 已启动并开启云端桥接"
      };
    }

    // 2. Verify token auth with /v1/focus-poll.
    if (!token) {
      await writeSyncState({
        lastSyncAt: Date.now(),
        lastStatus: "missing_token",
        lastError: "请填写 Bridge Token"
      });
      return {
        ok: false,
        status: "missing_token",
        version: healthData.version || "",
        error: "已连上 Brownie，但尚未填写 Token"
      };
    }

    try {
      const pollRes = await fetchWithTimeout(baseUrl + "/v1/focus-poll", {
        method: "GET",
        headers: {
          "X-Brownie-Token": token
        }
      });

      if (pollRes.status === 401) {
        await writeSyncState({
          lastSyncAt: Date.now(),
          lastStatus: "unauthorized",
          lastError: "Token 不正确 (HTTP 401)"
        });
        return {
          ok: false,
          status: "unauthorized",
          version: healthData.version || "",
          error: "Token 不正确，请从 Brownie 设置页重新复制"
        };
      }

      if (!pollRes.ok) {
        await writeSyncState({
          lastSyncAt: Date.now(),
          lastStatus: "error",
          lastError: "校验失败 (HTTP " + pollRes.status + ")"
        });
        return {
          ok: false,
          status: "error",
          version: healthData.version || "",
          error: "校验失败 (HTTP " + pollRes.status + ")"
        };
      }

      let pollData = null;
      try {
        pollData = await pollRes.json();
      } catch (_) {
        pollData = null;
      }

      if (pollData && typeof pollData.focusUrl === "string" && pollData.focusUrl) {
        await handleFocusUrl(pollData.focusUrl);
      }

      const openTabs = await getOpenAntigravityTabs();
      const merged = await buildMergedSessions(openTabs);

      await writeSyncState({
        lastSyncAt: Date.now(),
        lastStatus: "connected",
        lastError: "",
        syncedCount: merged.length
      });

      if (openTabs.length > 0) {
        await syncFocusPollLifecycle();
        pushMergedSnapshot();
      }

      return {
        ok: true,
        status: "connected",
        version: healthData.version || "",
        syncedCount: merged.length,
        clientApp: detectClientApp()
      };
    } catch (_) {
      await writeSyncState({
        lastSyncAt: Date.now(),
        lastStatus: "disconnected",
        lastError: "Token 校验请求超时"
      });
      return {
        ok: false,
        status: "disconnected",
        error: "Token 校验失败，请重试"
      };
    }
  }

  chrome.runtime.onMessage.addListener(function (message, sender, sendResponse) {
    if (!message || typeof message.type !== "string") {
      return false;
    }

    if (message.type === "ANTIGRAVITY_SNAPSHOT") {
      const tabId = sender && sender.tab && typeof sender.tab.id === "number"
        ? sender.tab.id
        : null;
      if (tabId !== null) {
        const sessions = Array.isArray(message.sessions) ? message.sessions : [];
        tabSnapshots.set(tabId, {
          updatedAt: Date.now(),
          url: typeof message.url === "string" ? message.url : (sender.tab.url || ""),
          sessions: sessions
        });
      }
      syncFocusPollLifecycle();
      pushMergedSnapshot();
      return false;
    }

    if (message.type === "POPUP_TEST_CONNECTION") {
      testConnection(message)
        .then(function (result) {
          sendResponse(result);
        })
        .catch(function () {
          sendResponse({
            ok: false,
            status: "disconnected",
            error: "测试连接时发生未知错误"
          });
        });
      return true;
    }

    return false;
  });

  chrome.tabs.onRemoved.addListener(function (tabId) {
    const removed = tabSnapshots.delete(tabId);
    syncFocusPollLifecycle().then(function () {
      if (removed) {
        getOpenAntigravityTabs().then(function (openTabs) {
          if (openTabs.length > 0) {
            pushMergedSnapshot();
          } else {
            writeSyncState({ syncedCount: 0 });
          }
        });
      }
    });
  });

  chrome.tabs.onUpdated.addListener(function (_tabId, changeInfo) {
    if (changeInfo.url || changeInfo.status === "complete") {
      syncFocusPollLifecycle();
    }
  });

  chrome.tabs.onCreated.addListener(function () {
    syncFocusPollLifecycle();
  });

  chrome.storage.onChanged.addListener(function (changes, areaName) {
    if (areaName !== "local") {
      return;
    }
    if (changes.bridgeToken || changes.bridgePort) {
      getOpenAntigravityTabs().then(function (openTabs) {
        if (openTabs.length > 0) {
          syncFocusPollLifecycle();
          pushMergedSnapshot();
        }
      });
    }
  });

  if (chrome.runtime.onStartup) {
    chrome.runtime.onStartup.addListener(function () {
      syncFocusPollLifecycle();
    });
  }

  if (chrome.runtime.onInstalled) {
    chrome.runtime.onInstalled.addListener(function () {
      syncFocusPollLifecycle();
    });
  }

  syncFocusPollLifecycle();
})();
