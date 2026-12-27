"use strict";

const ORIGIN_RULE_ID = 1001;
const ALARM_PERIODIC = "suzu_periodic_tick";
const ALARM_POST_RESET = "suzu_post_reset_claim";
const ALARM_COOKIE_DEBOUNCE = "suzu_cookie_debounce";

const DAY_MS = 86_400_000;
const HOUR_MS = 3_600_000;
const MINUTE_MS = 60_000;
const UTC8_OFFSET_MS = 8 * HOUR_MS;
const QUIET_BUFFER_MINUTES = 30;
const COOKIE_RESYNC_INTERVAL_MS = 12 * HOUR_MS;

const PETIT_PLANET_CHECKIN_URL =
  "https://act.hoyolab.com/planet/mx-community/signin/index.html?hyl_presentation_style=fullscreen&hyl_auth_required=true&lang=en-us#/pages/index?act_id=e202611201450041&biz=planet";

const PROFILES = [
  {
    itemId: "pp-hoyolab-checkin",
    label: "Petit Planet",
    shortLabel: "Petit Planet",
    actId: "e202611201450041",
    apiBase: "https://sg-act-public-api.hoyolab.com/event/luna/hyg/os",
    signgame: "hyg",
    webUrl: PETIT_PLANET_CHECKIN_URL,
  },
  {
    itemId: "genshin-hoyolab-checkin",
    label: "Genshin Impact",
    shortLabel: "Genshin",
    actId: "e202102251931481",
    apiBase: "https://sg-hk4e-api.hoyolab.com/event/sol",
    signgame: null,
    webUrl:
      "https://act.hoyolab.com/ys/event/signin-sea-v3/index.html?act_id=e202102251931481",
  },
  {
    itemId: "hsr-hoyolab-checkin",
    label: "Honkai: Star Rail",
    shortLabel: "Star Rail",
    actId: "e202303301540311",
    apiBase: "https://sg-public-api.hoyolab.com/event/luna/os",
    signgame: "hkrpg",
    webUrl:
      "https://act.hoyolab.com/bbs/event/signin/hkrpg/index.html?act_id=e202303301540311",
  },
  {
    itemId: "zzz-hoyolab-checkin",
    label: "Zenless Zone Zero",
    shortLabel: "ZZZ",
    actId: "e202406031448091",
    apiBase: "https://sg-act-nap-api.hoyolab.com/event/luna/zzz/os",
    signgame: "zzz",
    webUrl:
      "https://act.hoyolab.com/bbs/event/signin/zzz/e202406031448091.html?act_id=e202406031448091",
  },
];

const ALLOWED_COOKIE_KEYS = [
  "ltoken_v2",
  "ltuid_v2",
  "ltmid_v2",
  "cookie_token_v2",
  "account_id_v2",
  "account_mid_v2",
  "ltoken",
  "ltuid",
  "cookie_token",
  "account_id",
  "DEVICEFP",
  "DEVICEFP_SEED_ID",
  "DEVICEFP_SEED_TIME",
  "_MHYUUID",
  "mi18nLang",
];
const ALLOWED_COOKIE_SET = new Set(ALLOWED_COOKIE_KEYS);
const AUTH_TOKEN_KEYS = ["ltoken_v2", "cookie_token_v2", "ltoken", "cookie_token"];
const ACCOUNT_ID_KEYS = [
  "ltuid_v2",
  "ltmid_v2",
  "account_id_v2",
  "account_mid_v2",
  "ltuid",
  "account_id",
];

let cycleInFlight = null;

function formatUtcIso(date = new Date()) {
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}

function normalizeBaseUrl(raw) {
  let trimmed = String(raw || "").trim();
  while (trimmed.endsWith("/")) {
    trimmed = trimmed.slice(0, -1);
  }
  return trimmed;
}

function computeHoyolabWindow(nowMs = Date.now()) {
  const shifted = nowMs + UTC8_OFFSET_MS;
  const windowStartShifted = Math.floor(shifted / DAY_MS) * DAY_MS;
  const windowStartUtcMs = windowStartShifted - UTC8_OFFSET_MS;
  const nextResetUtcMs = windowStartUtcMs + DAY_MS;
  const elapsedMinutes = (nowMs - windowStartUtcMs) / MINUTE_MS;
  const remainingHours = (nextResetUtcMs - nowMs) / HOUR_MS;
  let phase = "extension_primary";
  if (elapsedMinutes < QUIET_BUFFER_MINUTES) {
    phase = "quiet_buffer";
  } else if (remainingHours <= 3) {
    phase = "server_fallback_window";
  }
  return {
    windowStartUtcMs,
    nextResetUtcMs,
    elapsedMinutes,
    remainingHours,
    phase,
  };
}

function parseUtcMs(iso) {
  if (!iso) return null;
  const ms = Date.parse(iso);
  return Number.isNaN(ms) ? null : ms;
}

function computeItemEffectiveCount(item, windowStartUtcMs) {
  const progress = Math.max(0, Number(item.progressCount || 0));
  const updatedMs = parseUtcMs(item.progressUpdatedAtUtc);
  if (updatedMs === null || updatedMs < windowStartUtcMs) {
    return 0;
  }
  return progress;
}

async function ensureOriginHeadersRule() {
  const rule = {
    id: ORIGIN_RULE_ID,
    priority: 1,
    action: {
      type: "modifyHeaders",
      requestHeaders: [
        { header: "Origin", operation: "set", value: "https://act.hoyolab.com" },
        { header: "Referer", operation: "set", value: "https://act.hoyolab.com/" },
      ],
    },
    condition: {
      initiatorDomains: [chrome.runtime.id],
      requestDomains: [
        "sg-act-public-api.hoyolab.com",
        "sg-hk4e-api.hoyolab.com",
        "sg-public-api.hoyolab.com",
        "sg-act-nap-api.hoyolab.com",
      ],
      resourceTypes: ["xmlhttprequest", "other"],
    },
  };
  await chrome.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: [ORIGIN_RULE_ID],
    addRules: [rule],
  });
}

async function setBadge(text, color) {
  try {
    await chrome.action.setBadgeText({ text: text || "" });
    if (color) {
      await chrome.action.setBadgeBackgroundColor({ color });
    }
  } catch (_) {
    // Ignore transient action badge errors.
  }
}

async function readConfig() {
  const data = await chrome.storage.local.get([
    "serverUrl",
    "apiToken",
    "lastCookieSyncAtMs",
    "lastCookieFingerprint",
    "lastCookieServerStatus",
    "lastCycle",
    "scheduledWakeupMs",
  ]);
  return {
    serverUrl: normalizeBaseUrl(data.serverUrl || ""),
    apiToken: String(data.apiToken || "").trim(),
    lastCookieSyncAtMs: Number(data.lastCookieSyncAtMs || 0),
    lastCookieFingerprint: String(data.lastCookieFingerprint || ""),
    lastCookieServerStatus: data.lastCookieServerStatus || null,
    lastCycle: data.lastCycle || null,
    scheduledWakeupMs: Number(data.scheduledWakeupMs || 0),
  };
}

async function readHoyolabCookies() {
  const all = await chrome.cookies.getAll({ domain: "hoyolab.com" });
  const nowSec = Date.now() / 1000;
  const bestByName = new Map();

  for (const cookie of all) {
    if (!ALLOWED_COOKIE_SET.has(cookie.name)) continue;
    if (!cookie.value || !cookie.value.trim()) continue;
    if (cookie.expirationDate && cookie.expirationDate <= nowSec) continue;

    const existing = bestByName.get(cookie.name);
    const isRootDomain = cookie.domain === ".hoyolab.com";
    if (!existing || (isRootDomain && existing.domain !== ".hoyolab.com")) {
      bestByName.set(cookie.name, cookie);
    }
  }

  const cookies = {};
  for (const key of ALLOWED_COOKIE_KEYS) {
    const found = bestByName.get(key);
    if (found) {
      cookies[key] = found.value.trim();
    }
  }

  const hasToken = AUTH_TOKEN_KEYS.some((k) => Boolean(cookies[k]));
  const hasUid = ACCOUNT_ID_KEYS.some((k) => Boolean(cookies[k]));
  const loggedIn = hasToken && hasUid;

  const uidRaw =
    cookies.ltuid_v2 ||
    cookies.account_id_v2 ||
    cookies.ltuid ||
    cookies.account_id ||
    cookies.ltmid_v2 ||
    "";
  const accountHint =
    loggedIn && uidRaw.length >= 4
      ? `***${uidRaw.slice(-4)}`
      : loggedIn
      ? "signed in"
      : null;

  const fingerprint = loggedIn
    ? ALLOWED_COOKIE_KEYS.filter((k) => cookies[k])
        .map((k) => `${k}=${cookies[k]}`)
        .join(";")
    : "";

  return { loggedIn, cookies, accountHint, fingerprint };
}

async function suzuFetch(config, path, options = {}) {
  const headers = {
    Accept: "application/json",
    Authorization: `Bearer ${config.apiToken}`,
    "X-Suzu-Token": config.apiToken,
  };
  let body;
  if (options.body !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(options.body);
  }
  const resp = await fetch(`${config.serverUrl}${path}`, {
    method: options.method || "GET",
    headers,
    body,
  });
  const data = await resp.json().catch(() => ({}));
  if (!resp.ok) {
    const detail = data.detail || data.error || `HTTP ${resp.status}`;
    const err = new Error(typeof detail === "string" ? detail : JSON.stringify(detail));
    err.status = resp.status;
    throw err;
  }
  return data;
}

async function hoyoFetch(profile, path, options = {}) {
  await ensureOriginHeadersRule();
  const headers = {
    Accept: "application/json, text/plain, */*",
  };
  if (profile.signgame) {
    headers["x-rpc-signgame"] = profile.signgame;
  }
  let body;
  if (options.body !== undefined) {
    headers["Content-Type"] = "application/json;charset=UTF-8";
    body = JSON.stringify(options.body);
  }
  const resp = await fetch(`${profile.apiBase}${path}`, {
    method: options.method || "GET",
    credentials: "include",
    headers,
    body,
  });
  return resp.json();
}

function isCaptchaTriggered(signRes) {
  const data = signRes && typeof signRes.data === "object" ? signRes.data : null;
  if (!data) return false;
  const gt = data.gt_result;
  if (gt && typeof gt === "object") {
    if (gt.is_risk === true) return true;
    if (gt.risk_code !== undefined && gt.risk_code !== null && String(gt.risk_code) !== "0") {
      return true;
    }
    if (gt.challenge) return true;
  }
  if (data.is_risk === true) return true;
  if (data.risk_code !== undefined && data.risk_code !== null && String(data.risk_code) !== "0") {
    return true;
  }
  return false;
}

async function syncCookiesToServer({ force = false } = {}) {
  const config = await readConfig();
  if (!config.serverUrl || !config.apiToken) {
    return { ok: false, skipped: true, reason: "server_not_configured" };
  }

  const cookieInfo = await readHoyolabCookies();
  if (!cookieInfo.loggedIn) {
    // Multi-PC etiquette: never overwrite server backup cookie from an unauthenticated PC.
    return { ok: false, skipped: true, reason: "browser_not_logged_in" };
  }

  const nowMs = Date.now();
  const unchanged =
    cookieInfo.fingerprint === config.lastCookieFingerprint &&
    nowMs - config.lastCookieSyncAtMs < COOKIE_RESYNC_INTERVAL_MS;
  if (!force && unchanged) {
    return {
      ok: true,
      skipped: true,
      reason: "up_to_date",
      status: config.lastCookieServerStatus,
    };
  }

  const status = await suzuFetch(config, "/api/integrations/hoyolab/cookie", {
    method: "POST",
    body: {
      cookies: cookieInfo.cookies,
      source: "extension",
    },
  });

  const redacted = {
    configured: Boolean(status.configured),
    source: status.source || "extension",
    accountHint: status.accountHint || cookieInfo.accountHint,
    updatedAtUtc: status.updatedAtUtc || formatUtcIso(),
  };

  await chrome.storage.local.set({
    lastCookieSyncAtMs: nowMs,
    lastCookieFingerprint: cookieInfo.fingerprint,
    lastCookieServerStatus: redacted,
  });

  return { ok: true, skipped: false, status: redacted };
}

async function schedulePostResetWakeup(baseWindowStartUtcMs) {
  const jitterMinutes = 1 + Math.floor(Math.random() * 9); // +31m..+39m after 00:00 UTC+8
  const targetMs = baseWindowStartUtcMs + (QUIET_BUFFER_MINUTES + jitterMinutes) * MINUTE_MS;
  const existing = await chrome.alarms.get(ALARM_POST_RESET);
  if (existing && Math.abs(existing.scheduledTime - targetMs) < 15 * MINUTE_MS) {
    return existing.scheduledTime;
  }
  await chrome.alarms.create(ALARM_POST_RESET, { when: targetMs });
  await chrome.storage.local.set({ scheduledWakeupMs: targetMs });
  return targetMs;
}

async function checkInProfile(profile, item, windowInfo, config, cookieInfo, { manual }) {
  const nowIso = formatUtcIso();
  const target = Math.max(1, Number(item.targetCount || 1));
  const effective = computeItemEffectiveCount(item, windowInfo.windowStartUtcMs);
  const autoState = (item.automationStatus && item.automationStatus.state) || "";

  if (!manual && effective >= target && (!autoState || autoState === "idle" || autoState === "ok")) {
    if (String(item.externalUrl || "").trim() !== profile.webUrl) {
      try {
        await suzuFetch(config, `/api/items/${encodeURIComponent(profile.itemId)}`, {
          method: "PATCH",
          body: { externalUrl: profile.webUrl },
        });
      } catch (_) {
        // Non-fatal URL upgrade.
      }
    }
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "already_completed",
      message: "Completed for today",
      webUrl: profile.webUrl,
    };
  }

  if (!cookieInfo.loggedIn) {
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "browser_not_logged_in",
      message: "Not signed into HoYoLAB in this Chrome",
      webUrl: profile.webUrl,
    };
  }

  const markComplete = async () => {
    await suzuFetch(config, `/api/items/${encodeURIComponent(profile.itemId)}/action`, {
      method: "POST",
      body: { action: "complete" },
    });
    await suzuFetch(config, `/api/items/${encodeURIComponent(profile.itemId)}`, {
      method: "PATCH",
      body: {
        externalUrl: profile.webUrl,
        automationStatus: null,
      },
    });
  };

  const setServerAlert = async (state, message) => {
    await suzuFetch(config, `/api/items/${encodeURIComponent(profile.itemId)}`, {
      method: "PATCH",
      body: {
        externalUrl: profile.webUrl,
        automationStatus: {
          state,
          message,
          lastRunAtUtc: nowIso,
        },
      },
    });
  };

  const info = await hoyoFetch(
    profile,
    `/info?lang=en-us&act_id=${encodeURIComponent(profile.actId)}`
  );

  if (info.retcode === -100) {
    if (manual) {
      await setServerAlert(
        "needs_reauth",
        "HoYoLAB session expired — sign in on HoYoLAB in Chrome"
      );
    }
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "needs_reauth",
      message: "HoYoLAB session expired in this browser",
      webUrl: profile.webUrl,
    };
  }

  if (info.retcode !== 0 || !info.data) {
    const msg = `HoYoLAB info error (${info.retcode}): ${info.message || "unknown"}`;
    await setServerAlert("error", msg);
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "error",
      message: msg,
      webUrl: profile.webUrl,
    };
  }

  if (info.data.is_sign === true) {
    await markComplete();
    const days = info.data.total_sign_day;
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "already_signed_remote",
      message: days ? `Already signed in today (Day ${days})` : "Already signed in today",
      webUrl: profile.webUrl,
    };
  }

  const signRes = await hoyoFetch(profile, "/sign", {
    method: "POST",
    body: { act_id: profile.actId, lang: "en-us" },
  });

  if (signRes.retcode === -100) {
    if (manual) {
      await setServerAlert(
        "needs_reauth",
        "HoYoLAB session expired — sign in on HoYoLAB in Chrome"
      );
    }
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "needs_reauth",
      message: "HoYoLAB session expired in this browser",
      webUrl: profile.webUrl,
    };
  }

  if (signRes.retcode === -5003) {
    await markComplete();
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "already_signed_remote",
      message: "Already signed in today",
      webUrl: profile.webUrl,
    };
  }

  if (isCaptchaTriggered(signRes)) {
    const msg = "HoYoLAB CAPTCHA — tap Open ↗ to check in manually";
    await setServerAlert("captcha_blocked", msg);
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "captcha_blocked",
      message: msg,
      webUrl: profile.webUrl,
    };
  }

  if (signRes.retcode !== 0) {
    const msg = `HoYoLAB sign error (${signRes.retcode}): ${signRes.message || "unknown"}`;
    await setServerAlert("error", msg);
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "error",
      message: msg,
      webUrl: profile.webUrl,
    };
  }

  // Re-query /info to verify actual sign-in (catches silent GeeTest CAPTCHA blocks)
  const after = await hoyoFetch(
    profile,
    `/info?lang=en-us&act_id=${encodeURIComponent(profile.actId)}`
  );
  if (after && after.data && after.data.is_sign === true) {
    await markComplete();
    const days = after.data.total_sign_day;
    return {
      itemId: profile.itemId,
      label: profile.label,
      outcome: "signed",
      message: days ? `Claimed today's check-in (Day ${days})!` : "Claimed today's check-in!",
      webUrl: profile.webUrl,
    };
  }

  const blockedMsg = "HoYoLAB blocked auto-sign — tap Open ↗ to check in manually";
  await setServerAlert("captcha_blocked", blockedMsg);
  return {
    itemId: profile.itemId,
    label: profile.label,
    outcome: "captcha_blocked",
    message: blockedMsg,
    webUrl: profile.webUrl,
  };
}

async function runCycle({ manual = false } = {}) {
  if (cycleInFlight) return cycleInFlight;
  cycleInFlight = (async () => {
    const nowMs = Date.now();
    const nowIso = formatUtcIso(new Date(nowMs));
    const windowInfo = computeHoyolabWindow(nowMs);
    const config = await readConfig();

    if (!config.serverUrl || !config.apiToken) {
      const summary = {
        atUtc: nowIso,
        phase: windowInfo.phase,
        status: "unconfigured",
        message: "Enter your Suzu Server URL and SUZU_TOKEN below.",
        results: [],
      };
      await chrome.storage.local.set({ lastCycle: summary });
      await setBadge("", null);
      return summary;
    }

    if (!manual && windowInfo.phase === "quiet_buffer") {
      const wakeMs = await schedulePostResetWakeup(windowInfo.windowStartUtcMs);
      const summary = {
        atUtc: nowIso,
        phase: "quiet_buffer",
        status: "quiet_buffer",
        message: `Quiet buffer after 00:00 UTC+8 reset — scheduled for ${new Date(
          wakeMs
        ).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`,
        scheduledWakeupMs: wakeMs,
        results: [],
      };
      await chrome.storage.local.set({ lastCycle: summary });
      await setBadge("", null);
      return summary;
    }

    const cookieInfo = await readHoyolabCookies();
    let cookieSyncResult = null;
    try {
      cookieSyncResult = await syncCookiesToServer({ force: manual });
    } catch (err) {
      cookieSyncResult = { ok: false, error: err.message || String(err) };
    }

    let bootstrap;
    try {
      bootstrap = await suzuFetch(config, "/api/bootstrap");
    } catch (err) {
      const msg =
        err.status === 401
          ? "SUZU_TOKEN rejected (HTTP 401)"
          : `Could not reach Suzu server: ${err.message || err}`;
      const summary = {
        atUtc: nowIso,
        phase: windowInfo.phase,
        status: "server_error",
        message: msg,
        cookieSync: cookieSyncResult,
        results: [],
      };
      await chrome.storage.local.set({ lastCycle: summary });
      await setBadge("!", "#FB7185");
      return summary;
    }

    const activeGameIds = new Set(
      (bootstrap.games || [])
        .filter((g) => g && g.id && !g.archived)
        .map((g) => g.id)
    );
    const itemsById = new Map();
    for (const item of bootstrap.items || []) {
      if (
        item &&
        item.id &&
        !item.archived &&
        (activeGameIds.size === 0 || activeGameIds.has(item.gameId))
      ) {
        itemsById.set(item.id, item);
      }
    }

    const results = [];
    for (const profile of PROFILES) {
      const item = itemsById.get(profile.itemId);
      if (!item) continue;
      try {
        const res = await checkInProfile(profile, item, windowInfo, config, cookieInfo, {
          manual,
        });
        results.push({ ...res, shortLabel: profile.shortLabel });
      } catch (err) {
        results.push({
          itemId: profile.itemId,
          label: profile.label,
          shortLabel: profile.shortLabel,
          outcome: "error",
          message: err.message || String(err),
          webUrl: profile.webUrl,
        });
      }
    }

    const hasCritical = results.some((r) =>
      ["captcha_blocked", "error"].includes(r.outcome)
    );
    const hasLoginWarn = results.some((r) =>
      ["browser_not_logged_in", "needs_reauth"].includes(r.outcome)
    );
    const allDone =
      results.length > 0 &&
      results.every((r) =>
        ["signed", "already_signed_remote", "already_completed"].includes(r.outcome)
      );

    if (hasCritical) {
      await setBadge("!", "#FB7185");
    } else if (hasLoginWarn) {
      await setBadge("?", "#FBBF24");
    } else {
      await setBadge("", null);
    }

    if (allDone) {
      await schedulePostResetWakeup(windowInfo.nextResetUtcMs);
    }

    const summary = {
      atUtc: nowIso,
      phase: windowInfo.phase,
      status: hasCritical
        ? "alert"
        : hasLoginWarn
        ? "needs_login"
        : allDone
        ? "ok"
        : "idle",
      message: results.length
        ? results.map((r) => `${r.label}: ${r.message}`).join(" • ")
        : "No active HoYoLAB check-in items found.",
      cookieSync: cookieSyncResult,
      results,
    };

    await chrome.storage.local.set({ lastCycle: summary });
    return summary;
  })();

  try {
    return await cycleInFlight;
  } finally {
    cycleInFlight = null;
  }
}

async function ensureAlarms() {
  const existing = await chrome.alarms.get(ALARM_PERIODIC);
  if (!existing) {
    await chrome.alarms.create(ALARM_PERIODIC, { periodInMinutes: 30 });
  }
}

chrome.runtime.onInstalled.addListener(async () => {
  await ensureOriginHeadersRule();
  await ensureAlarms();
  await runCycle({ manual: false });
});

chrome.runtime.onStartup.addListener(async () => {
  await ensureOriginHeadersRule();
  await ensureAlarms();
  await runCycle({ manual: false });
});

chrome.alarms.onAlarm.addListener(async (alarm) => {
  if (alarm.name === ALARM_COOKIE_DEBOUNCE) {
    try {
      await syncCookiesToServer({ force: false });
    } catch (_) {
      // Next periodic cycle will retry cleanly.
    }
    return;
  }
  if (alarm.name === ALARM_PERIODIC || alarm.name === ALARM_POST_RESET) {
    await runCycle({ manual: false });
  }
});

chrome.cookies.onChanged.addListener((changeInfo) => {
  const cookie = changeInfo && changeInfo.cookie;
  if (!cookie || changeInfo.removed) return;
  if (!cookie.domain || !cookie.domain.endsWith("hoyolab.com")) return;
  if (!ALLOWED_COOKIE_SET.has(cookie.name)) return;
  chrome.alarms.create(ALARM_COOKIE_DEBOUNCE, { delayInMinutes: 1 });
});

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (!msg || !msg.type) return false;

  if (msg.type === "getStatus") {
    (async () => {
      const config = await readConfig();
      const cookieInfo = await readHoyolabCookies();
      const windowInfo = computeHoyolabWindow();
      let serverCookieStatus = config.lastCookieServerStatus;
      let serverError = null;
      let liveGames = null;

      if (config.serverUrl && config.apiToken) {
        try {
          const [cookieRes, bootstrap] = await Promise.all([
            suzuFetch(config, "/api/integrations/hoyolab/status"),
            suzuFetch(config, "/api/bootstrap"),
          ]);
          serverCookieStatus = cookieRes;
          await chrome.storage.local.set({ lastCookieServerStatus: serverCookieStatus });

          const activeGameIds = new Set(
            (bootstrap.games || [])
              .filter((g) => g && g.id && !g.archived)
              .map((g) => g.id)
          );
          const itemsById = new Map();
          for (const item of bootstrap.items || []) {
            if (
              item &&
              item.id &&
              !item.archived &&
              (activeGameIds.size === 0 || activeGameIds.has(item.gameId))
            ) {
              itemsById.set(item.id, item);
            }
          }

          const lastById = new Map(
            ((config.lastCycle && config.lastCycle.results) || []).map((r) => [
              r.itemId,
              r,
            ])
          );

          liveGames = [];
          for (const profile of PROFILES) {
            const item = itemsById.get(profile.itemId);
            if (!item) continue;
            const target = Math.max(1, Number(item.targetCount || 1));
            const effective = computeItemEffectiveCount(item, windowInfo.windowStartUtcMs);
            const auto = item.automationStatus;
            const autoState = (auto && auto.state) || "";
            const hasAlert = Boolean(autoState && autoState !== "idle" && autoState !== "ok");
            const prev = lastById.get(profile.itemId);

            let outcome = "pending";
            let message = "Pending";
            if (hasAlert) {
              outcome = autoState;
              message = (auto && auto.message) || autoState;
            } else if (effective >= target) {
              outcome = "already_completed";
              message =
                prev &&
                ["signed", "already_signed_remote"].includes(prev.outcome) &&
                prev.message
                  ? prev.message
                  : "Completed ✓";
            } else if (prev && prev.outcome === "browser_not_logged_in" && !cookieInfo.loggedIn) {
              outcome = "browser_not_logged_in";
              message = "Sign in to HoYoLAB";
            }

            liveGames.push({
              itemId: profile.itemId,
              label: profile.label,
              shortLabel: profile.shortLabel,
              outcome,
              message,
              webUrl: profile.webUrl,
            });
          }
        } catch (err) {
          serverError =
            err.status === 401
              ? "SUZU_TOKEN rejected (HTTP 401)"
              : err.message || String(err);
        }
      }

      sendResponse({
        ok: true,
        configured: Boolean(config.serverUrl && config.apiToken),
        serverUrl: config.serverUrl,
        hasToken: Boolean(config.apiToken),
        browserCookie: {
          loggedIn: cookieInfo.loggedIn,
          accountHint: cookieInfo.accountHint,
        },
        serverCookieStatus,
        serverError,
        windowInfo,
        lastCycle: config.lastCycle,
        liveGames,
        scheduledWakeupMs: config.scheduledWakeupMs,
        checkinUrl: PETIT_PLANET_CHECKIN_URL,
      });
    })();
    return true;
  }

  if (msg.type === "saveConfig") {
    (async () => {
      const serverUrl = normalizeBaseUrl(msg.serverUrl || "");
      const apiToken = String(msg.apiToken || "").trim();
      const toSave = { serverUrl };
      if (apiToken) {
        toSave.apiToken = apiToken;
      }
      await chrome.storage.local.set(toSave);

      const config = await readConfig();
      if (!config.serverUrl || !config.apiToken) {
        sendResponse({ ok: false, error: "Enter both Server URL and SUZU_TOKEN." });
        return;
      }

      try {
        await suzuFetch(config, "/api/integrations/hoyolab/status");
      } catch (err) {
        sendResponse({
          ok: false,
          error:
            err.status === 401
              ? "Server reachable, but SUZU_TOKEN was rejected (HTTP 401)."
              : `Could not reach server: ${err.message || err}`,
        });
        return;
      }

      try {
        await syncCookiesToServer({ force: true });
      } catch (_) {
        // Non-fatal if this PC isn't logged into HoYoLAB.
      }
      const cycle = await runCycle({ manual: false });
      sendResponse({ ok: true, cycle });
    })();
    return true;
  }

  if (msg.type === "claimNow") {
    (async () => {
      const cycle = await runCycle({ manual: true });
      sendResponse({ ok: true, cycle });
    })();
    return true;
  }

  if (msg.type === "syncCookiesNow") {
    (async () => {
      try {
        const result = await syncCookiesToServer({ force: true });
        sendResponse({ ok: result.ok, result });
      } catch (err) {
        sendResponse({ ok: false, error: err.message || String(err) });
      }
    })();
    return true;
  }

  if (msg.type === "syncNotesNow") {
    (async () => {
      try {
        const config = await readConfig();
        if (!config.serverUrl || !config.apiToken) {
          sendResponse({ ok: false, error: "Configure Server URL and SUZU_TOKEN first." });
          return;
        }
        const result = await suzuFetch(config, "/api/integrations/hoyolab/sync-notes", {
          method: "POST",
        });
        sendResponse({ ok: true, result });
      } catch (err) {
        sendResponse({ ok: false, error: err.message || String(err) });
      }
    })();
    return true;
  }

  return false;
});
