(function () {
  "use strict";

  if (window.__brownieAntigravityBridgeLoaded) {
    return;
  }
  window.__brownieAntigravityBridgeLoaded = true;

  const ORIGIN = "https://antigravity.google.com";
  const SYNC_INTERVAL_MS = 2500;
  const MUTATION_DEBOUNCE_MS = 500;
  const MAX_TITLE_LENGTH = 60;
  const MAX_PENDING_COMMAND_LENGTH = 140;
  const MAX_SESSIONS = 50;

  const STATUS_PRIORITY = {
    waiting: 3,
    running: 2,
    done: 1
  };

  const UUID_REGEX = /\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\b/i;
  const PATH_CONV_REGEX = /\/(?:c|conversations)\/([a-zA-Z0-9][a-zA-Z0-9._-]{2,127})(?:\/|$)/i;
  const RESERVED_IDS = new Set([
    "new",
    "settings",
    "setting",
    "home",
    "index",
    "login",
    "signin",
    "signup",
    "auth",
    "help",
    "docs",
    "all",
    "archived",
    "archive",
    "billing",
    "profile",
    "account",
    "projects",
    "plugins"
  ]);

  const TITLE_SUFFIX_REGEX = /\s*(?:[-|—–]\s*(?:Google\s+)?Antigravity)\s*$/i;
  const GENERIC_TITLE_REGEX = /^(?:Google\s+)?Antigravity$/i;

  const WAITING_STRONG_TEXT_REGEX = /\b(?:approve|allow|needs?\s+you|review|confirm|respond)\b|(?:等待审批|等待确认|待审批|待确认|需要你)/i;
  const WAITING_SUBMIT_REGEX = /\bsubmit\b/i;
  const WAITING_BADGE_TEXT_REGEX = /\b(?:needs?\s+you|waiting(?:\s+for\s+approval)?|approval\s+required)\b|(?:等待审批|等待确认|待审批|待确认|需要你)/i;
  const RUNNING_STOP_BUTTON_REGEX = /\b(?:stop(?:\s+generating)?|cancel\s+generation)\b|(?:停止|终止生成)/i;
  const RUNNING_TEXT_REGEX = /\b(?:working|thinking|running)\b|(?:思考中|运行中|生成中)/i;

  const QUESTION_CONTEXT_REGEX = /\b(?:approve|allow|review|confirm|respond|needs?\s+you|permission|approval|question|choose|select)\b|[?？]|(?:审批|确认|允许|请选择|需要你)/i;

  let disposed = false;
  let intervalId = null;
  let debounceTimer = null;
  let observer = null;
  let lastHref = location.href;

  function isContextValid() {
    try {
      return typeof chrome !== "undefined" && Boolean(chrome.runtime && chrome.runtime.id);
    } catch (_) {
      return false;
    }
  }

  function cleanup() {
    if (disposed) {
      return;
    }
    disposed = true;
    if (intervalId !== null) {
      clearInterval(intervalId);
      intervalId = null;
    }
    if (debounceTimer !== null) {
      clearTimeout(debounceTimer);
      debounceTimer = null;
    }
    if (observer !== null) {
      observer.disconnect();
      observer = null;
    }
    window.removeEventListener("popstate", scheduleDebouncedSync);
    window.removeEventListener("hashchange", scheduleDebouncedSync);
    if (window.navigation && typeof window.navigation.removeEventListener === "function") {
      try {
        window.navigation.removeEventListener("navigatesuccess", scheduleDebouncedSync);
      } catch (_) {
        // Ignore browser teardown errors.
      }
    }
  }

  function safeCandidateId(raw) {
    if (!raw) {
      return null;
    }
    let decoded = String(raw).trim();
    try {
      decoded = decodeURIComponent(decoded).trim();
    } catch (_) {
      // Keep original string if percent-decoding fails.
    }
    if (!decoded || decoded.length < 3 || decoded.length > 128) {
      return null;
    }
    if (RESERVED_IDS.has(decoded.toLowerCase())) {
      return null;
    }
    if (/[\s/?#]/.test(decoded)) {
      return null;
    }
    return decoded;
  }

  function extractConversationId(urlString) {
    if (!urlString) {
      return null;
    }
    let parsed;
    try {
      parsed = new URL(urlString, location.origin);
    } catch (_) {
      return null;
    }

    if (parsed.origin !== ORIGIN) {
      return null;
    }

    const pathMatch = parsed.pathname.match(PATH_CONV_REGEX);
    if (pathMatch) {
      const candidate = safeCandidateId(pathMatch[1]);
      if (candidate) {
        return candidate;
      }
    }

    const paramP = parsed.searchParams.get("p");
    if (paramP) {
      const normalizedP = paramP.startsWith("/") ? paramP : "/" + paramP;
      const pMatch = normalizedP.match(PATH_CONV_REGEX);
      if (pMatch) {
        const candidate = safeCandidateId(pMatch[1]);
        if (candidate) {
          return candidate;
        }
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
      if (key !== "id") {
        const candidate = safeCandidateId(value);
        if (candidate) {
          return candidate;
        }
      }
    }

    if (parsed.hash) {
      const hashPathMatch = parsed.hash.replace(/^#/, "").match(PATH_CONV_REGEX);
      if (hashPathMatch) {
        const candidate = safeCandidateId(hashPathMatch[1]);
        if (candidate) {
          return candidate;
        }
      }
      const hashUuid = parsed.hash.match(UUID_REGEX);
      if (hashUuid) {
        return hashUuid[1].toLowerCase();
      }
    }

    const uuidMatch = (parsed.pathname + " " + parsed.search).match(UUID_REGEX);
    if (uuidMatch) {
      return uuidMatch[1].toLowerCase();
    }

    return null;
  }

  function cleanTitle(raw) {
    if (!raw || typeof raw !== "string") {
      return "";
    }
    let text = raw.replace(/\s+/g, " ").trim();
    text = text.replace(TITLE_SUFFIX_REGEX, "").trim();
    // Strip trailing suffix once more in case of nested labels.
    text = text.replace(TITLE_SUFFIX_REGEX, "").trim();
    if (!text) {
      return "";
    }
    const chars = Array.from(text);
    if (chars.length > MAX_TITLE_LENGTH) {
      return chars.slice(0, MAX_TITLE_LENGTH - 1).join("").trimEnd() + "…";
    }
    return text;
  }

  function isGenericTitle(title) {
    return !title || GENERIC_TITLE_REGEX.test(title.trim());
  }

  function normalizeDeepLink(urlString) {
    try {
      const parsed = new URL(urlString, location.origin);
      if (parsed.origin !== ORIGIN) {
        return null;
      }
      return parsed.toString();
    } catch (_) {
      return null;
    }
  }

  function isElementVisible(el, options) {
    if (!el || !el.isConnected || typeof el.getBoundingClientRect !== "function") {
      return false;
    }
    if (el.hasAttribute("hidden") || el.closest("[hidden], [aria-hidden='true']")) {
      return false;
    }
    const style = window.getComputedStyle(el);
    if (
      style.display === "none" ||
      style.visibility === "hidden" ||
      style.visibility === "collapse" ||
      Number(style.opacity) === 0
    ) {
      return false;
    }
    const rect = el.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) {
      return false;
    }
    if (options && options.skipTinyNav) {
      if (rect.width < 20 && rect.height < 16) {
        return false;
      }
    }
    return true;
  }

  function isControlDisabled(el) {
    if (!el) {
      return true;
    }
    if ("disabled" in el && el.disabled) {
      return true;
    }
    return el.getAttribute("aria-disabled") === "true";
  }

  function getLabelText(el) {
    if (!el) {
      return "";
    }
    const parts = [
      el.getAttribute("aria-label") || "",
      el.getAttribute("title") || "",
      el.textContent || ""
    ];
    return parts.join(" ").replace(/\s+/g, " ").trim();
  }

  function isInsideStaticNav(el) {
    if (!el) {
      return false;
    }
    return Boolean(el.closest("nav, aside, [role='navigation'], [role='menubar'], header"));
  }

  function truncateText(raw, maxLen) {
    if (!raw || typeof raw !== "string") {
      return undefined;
    }
    const cleaned = raw.replace(/\s+/g, " ").trim();
    if (!cleaned) {
      return undefined;
    }
    const chars = Array.from(cleaned);
    if (chars.length > maxLen) {
      return chars.slice(0, maxLen - 1).join("").trimEnd() + "…";
    }
    return cleaned;
  }

  function extractPendingCommandNear(el) {
    if (!el) {
      return undefined;
    }
    const container =
      el.closest(
        "[role='dialog'], [role='alertdialog'], [role='alert'], [data-status='waiting'], [data-testid*='approval' i], [data-testid*='permission' i], [data-testid*='question' i], section, form, article"
      ) || el.parentElement;
    if (!container) {
      return undefined;
    }

    const codeEl = container.querySelector("pre, code");
    if (codeEl && isElementVisible(codeEl)) {
      const cmd = truncateText(codeEl.textContent, MAX_PENDING_COMMAND_LENGTH);
      if (cmd) {
        return cmd;
      }
    }

    const headingEl = container.querySelector("h2, h3, h4, [role='heading'], p");
    if (headingEl && isElementVisible(headingEl)) {
      const text = truncateText(headingEl.textContent, MAX_PENDING_COMMAND_LENGTH);
      if (text && !isGenericTitle(text)) {
        return text;
      }
    }

    return truncateText(getLabelText(el), MAX_PENDING_COMMAND_LENGTH);
  }

  function detectWaitingInActiveView() {
    const scope = document.querySelector("main") || document.body;
    if (!scope) {
      return { waiting: false };
    }

    // 1. Explicit status attributes or aria labels.
    const explicitSelectors = [
      "[data-status='waiting']",
      "[data-state='waiting']",
      "[aria-label*='Needs you' i]",
      "[aria-label*='Needs ' i]",
      "[aria-label*='等待审批']",
      "[aria-label*='等待确认']"
    ];
    for (const selector of explicitSelectors) {
      const nodes = document.querySelectorAll(selector);
      for (const node of nodes) {
        if (isInsideStaticNav(node)) {
          continue;
        }
        if (isElementVisible(node)) {
          return {
            waiting: true,
            pendingCommand: extractPendingCommandNear(node)
          };
        }
      }
    }

    // 2. Actionable approval / review / confirmation buttons in main content or dialogs.
    const dialogs = Array.from(document.querySelectorAll("[role='dialog'], [role='alertdialog']"));
    const buttonRoots = dialogs.length > 0 ? dialogs.concat([scope]) : [scope];
    const seenButtons = new Set();

    for (const root of buttonRoots) {
      const buttons = root.querySelectorAll("button, [role='button'], a[role='button']");
      for (const btn of buttons) {
        if (seenButtons.has(btn)) {
          continue;
        }
        seenButtons.add(btn);

        if (isInsideStaticNav(btn) || isControlDisabled(btn)) {
          continue;
        }
        if (!isElementVisible(btn, { skipTinyNav: true })) {
          continue;
        }

        const label = getLabelText(btn);
        if (!label || label.length > 80) {
          continue;
        }

        if (WAITING_STRONG_TEXT_REGEX.test(label)) {
          return {
            waiting: true,
            pendingCommand: extractPendingCommandNear(btn)
          };
        }

        if (WAITING_SUBMIT_REGEX.test(label)) {
          // Avoid matching a plain chat composer send button or search form.
          const inForm = btn.closest("form");
          const isExplicitPrompt = Boolean(
            btn.closest(
              "[role='dialog'], [role='alertdialog'], [data-testid*='question' i], [data-testid*='approval' i], [data-testid*='permission' i]"
            )
          );
          if (isExplicitPrompt) {
            return {
              waiting: true,
              pendingCommand: extractPendingCommandNear(btn)
            };
          }
          if (inForm) {
            if (inForm.querySelector("input[type='search']")) {
              continue;
            }
            const formText = (inForm.textContent || "").slice(0, 400);
            const hasChoiceInput = Boolean(
              inForm.querySelector("input[type='radio'], input[type='checkbox'], [role='radiogroup']")
            );
            if (hasChoiceInput || QUESTION_CONTEXT_REGEX.test(formText)) {
              return {
                waiting: true,
                pendingCommand: extractPendingCommandNear(btn)
              };
            }
          } else {
            return {
              waiting: true,
              pendingCommand: extractPendingCommandNear(btn)
            };
          }
        }
      }
    }

    // 3. Visible status/alert banners asking for user action.
    const banners = scope.querySelectorAll("[role='alert'], [role='status'], [data-testid*='status' i]");
    for (const banner of banners) {
      if (isInsideStaticNav(banner) || !isElementVisible(banner)) {
        continue;
      }
      const text = (banner.textContent || "").replace(/\s+/g, " ").trim();
      if (text && text.length <= 160 && WAITING_BADGE_TEXT_REGEX.test(text)) {
        return {
          waiting: true,
          pendingCommand: extractPendingCommandNear(banner)
        };
      }
    }

    return { waiting: false };
  }

  function detectRunningInActiveView() {
    const scope = document.querySelector("main") || document.body;
    if (!scope) {
      return false;
    }

    const indicatorSelectors = [
      "[data-status='running']",
      "[data-state='running']",
      "[role='progressbar']",
      "[aria-busy='true']",
      ".animate-spin"
    ];
    for (const selector of indicatorSelectors) {
      const nodes = scope.querySelectorAll(selector);
      for (const node of nodes) {
        if (isInsideStaticNav(node)) {
          continue;
        }
        if (isElementVisible(node)) {
          return true;
        }
      }
    }

    const buttons = scope.querySelectorAll("button, [role='button']");
    for (const btn of buttons) {
      if (isInsideStaticNav(btn) || isControlDisabled(btn)) {
        continue;
      }
      if (!isElementVisible(btn, { skipTinyNav: true })) {
        continue;
      }
      const label = getLabelText(btn);
      if (label && label.length <= 48 && RUNNING_STOP_BUTTON_REGEX.test(label)) {
        return true;
      }
    }

    const statusNodes = scope.querySelectorAll("[role='status'], [data-testid*='status' i], [aria-live]");
    for (const node of statusNodes) {
      if (isInsideStaticNav(node) || !isElementVisible(node)) {
        continue;
      }
      const text = getLabelText(node);
      if (text && text.length <= 40 && RUNNING_TEXT_REGEX.test(text)) {
        return true;
      }
    }

    return false;
  }

  function inferRowStatus(rowEl) {
    if (!rowEl) {
      return "done";
    }

    if (
      rowEl.matches("[data-status='waiting'], [data-state='waiting']") ||
      rowEl.querySelector(
        "[data-status='waiting'], [data-state='waiting'], [aria-label*='Needs' i], [aria-label*='等待审批'], [aria-label*='等待确认']"
      )
    ) {
      return "waiting";
    }

    const badges = rowEl.querySelectorAll("span, div, [role='status'], [data-badge]");
    for (const badge of badges) {
      if (badge.children.length > 1 || !isElementVisible(badge)) {
        continue;
      }
      const label = getLabelText(badge);
      if (!label || label.length > 28) {
        continue;
      }
      if (WAITING_BADGE_TEXT_REGEX.test(label)) {
        return "waiting";
      }
    }

    if (
      rowEl.matches("[data-status='running'], [data-state='running'], [aria-busy='true']") ||
      rowEl.querySelector(
        "[data-status='running'], [data-state='running'], [role='progressbar'], [aria-busy='true'], .animate-spin, [aria-label*='running' i], [aria-label*='thinking' i], [aria-label*='working' i]"
      )
    ) {
      return "running";
    }

    for (const badge of badges) {
      if (badge.children.length > 1 || !isElementVisible(badge)) {
        continue;
      }
      const label = getLabelText(badge);
      if (!label || label.length > 24) {
        continue;
      }
      if (RUNNING_TEXT_REGEX.test(label)) {
        return "running";
      }
    }

    return "done";
  }

  function getAnchorTitle(anchor) {
    if (!anchor) {
      return "";
    }
    const preferred = [
      anchor.getAttribute("data-title"),
      anchor.getAttribute("title"),
      anchor.querySelector("[data-testid*='title' i], h3, h4, strong")?.textContent,
      anchor.textContent,
      anchor.getAttribute("aria-label")
    ];
    for (const raw of preferred) {
      const cleaned = cleanTitle(raw);
      if (!isGenericTitle(cleaned)) {
        return cleaned;
      }
    }
    return cleanTitle(anchor.textContent || "");
  }

  function getActiveConversationTitle(activeId, sidebarMap) {
    const selectors = [
      "main h1",
      "main [role='heading'][aria-level='1']",
      "[data-testid*='conversation-title' i]",
      "[data-testid*='thread-title' i]",
      "[data-testid*='chat-title' i]",
      "h1"
    ];

    for (const selector of selectors) {
      const el = document.querySelector(selector);
      if (!el || isInsideStaticNav(el) || !isElementVisible(el)) {
        continue;
      }
      const cleaned = cleanTitle(el.textContent || "");
      if (!isGenericTitle(cleaned)) {
        return cleaned;
      }
    }

    const fromSidebar = sidebarMap.get(activeId);
    if (fromSidebar && !isGenericTitle(fromSidebar.title)) {
      return fromSidebar.title;
    }

    const docTitle = cleanTitle(document.title || "");
    if (!isGenericTitle(docTitle)) {
      return docTitle;
    }

    const activeNav = document.querySelector(
      "a[aria-current='page'], a[aria-selected='true'], [aria-selected='true'] a"
    );
    if (activeNav) {
      const navTitle = getAnchorTitle(activeNav);
      if (!isGenericTitle(navTitle)) {
        return navTitle;
      }
    }

    return "Antigravity 对话";
  }

  function mergeSession(map, next) {
    if (!next || !next.sessionId) {
      return;
    }
    const existing = map.get(next.sessionId);
    if (!existing) {
      map.set(next.sessionId, next);
      return;
    }

    const existingPrio = STATUS_PRIORITY[existing.status] || 0;
    const nextPrio = STATUS_PRIORITY[next.status] || 0;
    const status = nextPrio >= existingPrio ? next.status : existing.status;

    const existingTitleGeneric = isGenericTitle(existing.title);
    const nextTitleGeneric = isGenericTitle(next.title);
    let title = existing.title;
    if (existingTitleGeneric && !nextTitleGeneric) {
      title = next.title;
    } else if (!nextTitleGeneric && next.isActive) {
      title = next.title;
    }

    const merged = {
      sessionId: next.sessionId,
      title: title || next.title || existing.title,
      status: status,
      deepLinkURL: next.isActive ? next.deepLinkURL : (existing.deepLinkURL || next.deepLinkURL),
      isRemote: true,
      isActive: Boolean(existing.isActive || next.isActive)
    };

    const pendingCommand =
      status === "waiting" ? (next.pendingCommand || existing.pendingCommand) : undefined;
    if (pendingCommand) {
      merged.pendingCommand = pendingCommand;
    }

    map.set(next.sessionId, merged);
  }

  function collectSessions() {
    const sessionMap = new Map();
    const activeId = extractConversationId(location.href);

    // Scan sidebar/page conversation links.
    const anchors = document.querySelectorAll("a[href]");
    for (const anchor of anchors) {
      const hrefAttr = anchor.getAttribute("href");
      if (!hrefAttr || hrefAttr.startsWith("javascript:") || hrefAttr.startsWith("mailto:")) {
        continue;
      }
      const deepLinkURL = normalizeDeepLink(anchor.href);
      if (!deepLinkURL) {
        continue;
      }
      const sessionId = extractConversationId(deepLinkURL);
      if (!sessionId) {
        continue;
      }
      if (!isElementVisible(anchor) && sessionId !== activeId) {
        continue;
      }

      const rowContainer =
        anchor.closest("li, [role='listitem'], [role='treeitem'], [data-conversation-id], [data-session-id]") ||
        anchor;
      const status = inferRowStatus(rowContainer);
      const title = getAnchorTitle(anchor);
      if (isGenericTitle(title) && sessionId !== activeId) {
        continue;
      }

      mergeSession(sessionMap, {
        sessionId: sessionId,
        title: title,
        status: status,
        deepLinkURL: deepLinkURL,
        isRemote: true,
        isActive: false
      });

      if (sessionMap.size >= MAX_SESSIONS) {
        break;
      }
    }

    // Evaluate active conversation view with highest fidelity.
    if (activeId) {
      const waitingInfo = detectWaitingInActiveView();
      let activeStatus = "done";
      if (waitingInfo.waiting) {
        activeStatus = "waiting";
      } else if (detectRunningInActiveView()) {
        activeStatus = "running";
      }

      const activeSession = {
        sessionId: activeId,
        title: getActiveConversationTitle(activeId, sessionMap),
        status: activeStatus,
        deepLinkURL: normalizeDeepLink(location.href) || ORIGIN,
        isRemote: true,
        isActive: true
      };
      if (activeStatus === "waiting" && waitingInfo.pendingCommand) {
        activeSession.pendingCommand = waitingInfo.pendingCommand;
      }

      mergeSession(sessionMap, activeSession);
    }

    // Strip internal helper flag before sending.
    return Array.from(sessionMap.values())
      .slice(0, MAX_SESSIONS)
      .map(function (entry) {
        const out = {
          sessionId: entry.sessionId,
          title: cleanTitle(entry.title) || "Antigravity 对话",
          status: STATUS_PRIORITY[entry.status] ? entry.status : "done",
          deepLinkURL: entry.deepLinkURL,
          isRemote: true
        };
        if (out.status === "waiting" && entry.pendingCommand) {
          out.pendingCommand = entry.pendingCommand;
        }
        return out;
      });
  }

  function sendSnapshot() {
    if (disposed) {
      return;
    }
    if (!isContextValid()) {
      cleanup();
      return;
    }

    lastHref = location.href;
    const sessions = collectSessions();
    try {
      const result = chrome.runtime.sendMessage({
        type: "ANTIGRAVITY_SNAPSHOT",
        url: location.href,
        sessions: sessions
      });
      if (result && typeof result.catch === "function") {
        result.catch(function (err) {
          const msg = err && err.message ? err.message : String(err || "");
          if (/context invalidated/i.test(msg)) {
            cleanup();
          }
        });
      }
    } catch (err) {
      const msg = err && err.message ? err.message : String(err || "");
      if (/context invalidated/i.test(msg)) {
        cleanup();
      }
    }
  }

  function scheduleDebouncedSync() {
    if (disposed) {
      return;
    }
    if (!isContextValid()) {
      cleanup();
      return;
    }
    if (debounceTimer !== null) {
      clearTimeout(debounceTimer);
    }
    debounceTimer = setTimeout(function () {
      debounceTimer = null;
      sendSnapshot();
    }, MUTATION_DEBOUNCE_MS);
  }

  function handleMutations() {
    if (location.href !== lastHref) {
      lastHref = location.href;
    }
    scheduleDebouncedSync();
  }

  function start() {
    if (!isContextValid()) {
      return;
    }

    const root = document.documentElement || document.body;
    if (root && typeof MutationObserver === "function") {
      observer = new MutationObserver(handleMutations);
      observer.observe(root, {
        childList: true,
        subtree: true,
        attributes: true,
        characterData: true,
        attributeFilter: [
          "aria-busy",
          "aria-label",
          "aria-disabled",
          "data-status",
          "data-state",
          "class",
          "href",
          "disabled",
          "hidden"
        ]
      });
    }

    window.addEventListener("popstate", scheduleDebouncedSync);
    window.addEventListener("hashchange", scheduleDebouncedSync);
    if (window.navigation && typeof window.navigation.addEventListener === "function") {
      try {
        window.navigation.addEventListener("navigatesuccess", scheduleDebouncedSync);
      } catch (_) {
        // Navigation API listener is optional.
      }
    }

    sendSnapshot();
    intervalId = setInterval(sendSnapshot, SYNC_INTERVAL_MS);
  }

  start();
})();
