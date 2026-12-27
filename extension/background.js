"use strict";

const ORIGIN_RULE_ID = 1001;
const TWITCH_ORIGIN_RULE_ID = 1002;
const ALARM_PERIODIC = "suzu_periodic_tick";
const ALARM_POST_RESET = "suzu_post_reset_claim";
const ALARM_COOKIE_DEBOUNCE = "suzu_cookie_debounce";

const DAY_MS = 86_400_000;
const HOUR_MS = 3_600_000;
const MINUTE_MS = 60_000;
const UTC8_OFFSET_MS = 8 * HOUR_MS;
const QUIET_BUFFER_MINUTES = 30;
const COOKIE_RESYNC_INTERVAL_MS = 12 * HOUR_MS;
const TWITCH_SYNC_THROTTLE_MS = 60_000;

const TWITCH_GQL_URL = "https://gql.twitch.tv/gql";
const TWITCH_VALIDATE_URL = "https://id.twitch.tv/oauth2/validate";
const TWITCH_CLIENT_ID = "kimne78kx3ncx6brgo4mv6wki5h1ko";
const TWITCH_INVENTORY_URL = "https://www.twitch.tv/drops/inventory";
const TWITCH_GQL_HASHES = {
  Inventory: "8337eb8541b314040b0edde0c09c5c7a2783ba1960aa9edfbf3bac16d0fec404",
  ViewerDropsDashboard:
    "c16bb890cc8ce7647a96ee69cd313d423a378a3dedadf630a1017cde18975feb",
  DropCampaignDetails:
    "039277bf98f3130929262cc7c6efd9c141ca3749cb6dca442fc8ead9a53f77c1",
};

const TWITCH_GAMES = {
  "petit-planet": {
    gameName: "Petit Planet",
    shortLabel: "Petit Planet",
    categoryUrl: "https://www.twitch.tv/directory/category/petit-planet",
  },
  "genshin-impact": {
    gameName: "Genshin Impact",
    shortLabel: "Genshin",
    categoryUrl: "https://www.twitch.tv/directory/category/genshin-impact",
  },
  genshin: {
    gameName: "Genshin Impact",
    shortLabel: "Genshin",
    categoryUrl: "https://www.twitch.tv/directory/category/genshin-impact",
  },
  "honkai-star-rail": {
    gameName: "Honkai: Star Rail",
    shortLabel: "Star Rail",
    categoryUrl: "https://www.twitch.tv/directory/category/honkai-star-rail",
  },
  hsr: {
    gameName: "Honkai: Star Rail",
    shortLabel: "Star Rail",
    categoryUrl: "https://www.twitch.tv/directory/category/honkai-star-rail",
  },
  "zenless-zone-zero": {
    gameName: "Zenless Zone Zero",
    shortLabel: "ZZZ",
    categoryUrl: "https://www.twitch.tv/directory/category/zenless-zone-zero",
  },
  zzz: {
    gameName: "Zenless Zone Zero",
    shortLabel: "ZZZ",
    categoryUrl: "https://www.twitch.tv/directory/category/zenless-zone-zero",
  },
};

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
let twitchSyncInFlight = null;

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
  const hoyoRule = {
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
  const twitchRule = {
    id: TWITCH_ORIGIN_RULE_ID,
    priority: 1,
    action: {
      type: "modifyHeaders",
      requestHeaders: [
        { header: "Origin", operation: "set", value: "https://www.twitch.tv" },
        { header: "Referer", operation: "set", value: "https://www.twitch.tv/" },
      ],
    },
    condition: {
      initiatorDomains: [chrome.runtime.id],
      requestDomains: ["gql.twitch.tv"],
      resourceTypes: ["xmlhttprequest", "other"],
    },
  };
  await chrome.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: [ORIGIN_RULE_ID, TWITCH_ORIGIN_RULE_ID],
    addRules: [hoyoRule, twitchRule],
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
    "lastDropsSync",
    "lastTwitchSyncAtMs",
  ]);
  return {
    serverUrl: normalizeBaseUrl(data.serverUrl || ""),
    apiToken: String(data.apiToken || "").trim(),
    lastCookieSyncAtMs: Number(data.lastCookieSyncAtMs || 0),
    lastCookieFingerprint: String(data.lastCookieFingerprint || ""),
    lastCookieServerStatus: data.lastCookieServerStatus || null,
    lastCycle: data.lastCycle || null,
    scheduledWakeupMs: Number(data.scheduledWakeupMs || 0),
    lastDropsSync: data.lastDropsSync || null,
    lastTwitchSyncAtMs: Number(data.lastTwitchSyncAtMs || 0),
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

function normalizeGameName(name) {
  return String(name || "")
    .trim()
    .toLowerCase()
    .replace(/\s+/g, " ");
}

function getTwitchGameMeta(gameId) {
  if (!gameId) return null;
  return TWITCH_GAMES[String(gameId).trim()] || null;
}

function isManualCompletedDropItem(item) {
  return Number(item && item.targetCount) === 1 && Number(item && item.progressCount) >= 1;
}

function isTwitchDropsWatchItem(item, activeGameIds) {
  if (!item || !item.id || item.archived) return false;
  if (activeGameIds && activeGameIds.size > 0 && !activeGameIds.has(item.gameId)) {
    return false;
  }
  if (!getTwitchGameMeta(item.gameId)) return false;
  if (item.kind !== "event" || item.eventMode !== "one_time") return false;

  const title = String(item.title || "");
  if (/\blink\s+accounts?\b/i.test(title)) return false;

  const externalUrl = String(item.externalUrl || "");
  return (
    externalUrl.toLowerCase().includes("twitch.tv") ||
    /twitch drops.*watch/i.test(title)
  );
}

async function readTwitchAuth() {
  let all = [];
  try {
    all = await chrome.cookies.getAll({ domain: "twitch.tv" });
  } catch (_) {
    return { loggedIn: false, authToken: "", userId: null, accountHint: null };
  }

  const nowSec = Date.now() / 1000;
  let authCookie = null;
  let userCookie = null;

  for (const cookie of all) {
    if (!cookie || !cookie.value || !cookie.value.trim()) continue;
    if (cookie.expirationDate && cookie.expirationDate <= nowSec) continue;

    if (cookie.name === "auth-token") {
      const isPreferred =
        cookie.domain === ".twitch.tv" || cookie.domain === "www.twitch.tv";
      if (!authCookie || (isPreferred && authCookie.domain !== ".twitch.tv")) {
        authCookie = cookie;
      }
    } else if (cookie.name === "twilight-user") {
      const isPreferred =
        cookie.domain === ".twitch.tv" || cookie.domain === "www.twitch.tv";
      if (!userCookie || (isPreferred && userCookie.domain !== ".twitch.tv")) {
        userCookie = cookie;
      }
    }
  }

  const authToken = authCookie ? authCookie.value.trim() : "";
  let userId = null;
  let accountHint = null;

  if (userCookie) {
    try {
      const parsed = JSON.parse(decodeURIComponent(userCookie.value));
      if (parsed && parsed.id) {
        userId = String(parsed.id);
      }
      if (parsed && (parsed.displayName || parsed.login)) {
        accountHint = String(parsed.displayName || parsed.login);
      }
    } catch (_) {
      // Ignore malformed twilight-user cookie.
    }
  }

  return {
    loggedIn: Boolean(authToken),
    authToken,
    userId,
    accountHint: authToken ? accountHint || "signed in" : null,
  };
}

async function twitchGqlBatch(authToken, operations) {
  await ensureOriginHeadersRule();
  const resp = await fetch(TWITCH_GQL_URL, {
    method: "POST",
    credentials: "omit",
    headers: {
      Accept: "*/*",
      "Content-Type": "application/json",
      "Client-Id": TWITCH_CLIENT_ID,
      Authorization: `OAuth ${authToken}`,
    },
    body: JSON.stringify(operations),
  });
  if (!resp.ok) {
    return { ok: false, status: resp.status, data: null };
  }
  const data = await resp.json().catch(() => null);
  if (!Array.isArray(data)) {
    return { ok: false, status: resp.status, data: null };
  }
  return { ok: true, status: resp.status, data };
}

async function resolveTwitchUserId(twitchAuth, currentUser) {
  if (currentUser && currentUser.id) {
    return String(currentUser.id);
  }
  if (twitchAuth && twitchAuth.userId) {
    return String(twitchAuth.userId);
  }
  if (!twitchAuth || !twitchAuth.authToken) return null;
  try {
    const resp = await fetch(TWITCH_VALIDATE_URL, {
      method: "GET",
      credentials: "omit",
      headers: {
        Authorization: `OAuth ${twitchAuth.authToken}`,
      },
    });
    if (!resp.ok) return null;
    const json = await resp.json().catch(() => null);
    return json && json.user_id ? String(json.user_id) : null;
  } catch (_) {
    return null;
  }
}

function evaluateCampaignProgress(campaign, claimedBenefitAtById) {
  const rawDrops = Array.isArray(campaign && campaign.timeBasedDrops)
    ? campaign.timeBasedDrops
    : [];
  const tiers = rawDrops.filter((d) => d && Number(d.requiredMinutesWatched) > 0);
  if (tiers.length === 0) return null;

  const startMs = parseUtcMs(campaign.startAt) || 0;

  const tierStates = tiers.map((tier) => {
    const required = Math.max(1, Math.round(Number(tier.requiredMinutesWatched)));
    const self = tier.self || tier.selfDrop || null;
    const rawMinutes = Math.max(
      0,
      Math.round(Number((self && self.currentMinutesWatched) || 0))
    );
    const dropInstanceID = (self && self.dropInstanceID) || null;

    let isClaimed = false;
    if (self && typeof self.isClaimed === "boolean") {
      isClaimed = self.isClaimed;
    } else if (claimedBenefitAtById && claimedBenefitAtById.size > 0) {
      const edges = Array.isArray(tier.benefitEdges) ? tier.benefitEdges : [];
      const benefitIds = edges
        .map((e) => e && e.benefit && e.benefit.id)
        .filter(Boolean);
      if (benefitIds.length > 0) {
        isClaimed = benefitIds.every((bid) => {
          const awardedMs = claimedBenefitAtById.get(bid);
          if (!awardedMs) return false;
          return startMs > 0 ? awardedMs >= startMs - MINUTE_MS : awardedMs > 0;
        });
      }
    }

    const effectiveMinutes = isClaimed
      ? Math.max(rawMinutes, required)
      : Math.min(required, rawMinutes);
    const readyToClaim =
      !isClaimed && (effectiveMinutes >= required || Boolean(dropInstanceID));

    const prereqIds = Array.isArray(tier.preconditionDrops)
      ? tier.preconditionDrops.map((p) => p && p.id).filter(Boolean)
      : [];

    return {
      id: tier.id || null,
      required,
      effectiveMinutes,
      isClaimed,
      readyToClaim,
      prereqIds,
    };
  });

  const byId = new Map();
  for (const t of tierStates) {
    if (t.id) byId.set(t.id, t);
  }

  const reqMemo = new Map();
  const watchMemo = new Map();
  const visiting = new Set();

  function chainRequired(tier) {
    if (tier.id && reqMemo.has(tier.id)) return reqMemo.get(tier.id);
    if (tier.id && visiting.has(tier.id)) return tier.required;
    if (tier.id) visiting.add(tier.id);
    let prereqMax = 0;
    for (const pid of tier.prereqIds) {
      const parent = byId.get(pid);
      if (parent) {
        prereqMax = Math.max(prereqMax, chainRequired(parent));
      }
    }
    if (tier.id) visiting.delete(tier.id);
    const total = tier.required + prereqMax;
    if (tier.id) reqMemo.set(tier.id, total);
    return total;
  }

  function chainWatched(tier) {
    if (tier.id && watchMemo.has(tier.id)) return watchMemo.get(tier.id);
    if (tier.id && visiting.has(tier.id)) return tier.effectiveMinutes;
    if (tier.id) visiting.add(tier.id);
    let prereqMax = 0;
    for (const pid of tier.prereqIds) {
      const parent = byId.get(pid);
      if (parent) {
        prereqMax = Math.max(prereqMax, chainWatched(parent));
      }
    }
    if (tier.id) visiting.delete(tier.id);
    const total = tier.effectiveMinutes + prereqMax;
    if (tier.id) watchMemo.set(tier.id, total);
    return total;
  }

  let totalRequiredMinutes = 0;
  let watchedMinutes = 0;
  for (const t of tierStates) {
    totalRequiredMinutes = Math.max(totalRequiredMinutes, chainRequired(t));
    watchedMinutes = Math.max(watchedMinutes, chainWatched(t));
  }
  watchedMinutes = Math.min(totalRequiredMinutes, watchedMinutes);

  const totalTiers = tierStates.length;
  const claimedCount = tierStates.filter((t) => t.isClaimed).length;
  const readyCount = tierStates.filter((t) => t.readyToClaim).length;

  const watchPart = `${watchedMinutes} / ${totalRequiredMinutes} min watched`;
  const subtitle =
    readyCount > 0
      ? `${watchPart} • ${readyCount} ${readyCount === 1 ? "drop" : "drops"} ready to claim!`
      : `${watchPart} • ${claimedCount}/${totalTiers} claimed`;

  return {
    watchedMinutes,
    totalRequiredMinutes,
    totalTiers,
    claimedCount,
    readyCount,
    subtitle,
  };
}

function pickBestCampaign(campaigns, inProgressIds, claimedBenefitAtById) {
  let best = null;
  let bestScore = -1;

  for (const campaign of campaigns) {
    const progress = evaluateCampaignProgress(campaign, claimedBenefitAtById);
    if (!progress) continue;

    const isInProgress = inProgressIds.has(campaign.id);
    const isActive = String(campaign.status || "").toUpperCase() === "ACTIVE";
    const startMs = parseUtcMs(campaign.startAt) || 0;

    // Priority: drops ready to claim > active progress > active campaign > tier count > recency.
    const score =
      (progress.readyCount > 0 ? 1_000_000 : 0) +
      (isInProgress && (progress.watchedMinutes > 0 || progress.claimedCount > 0)
        ? 100_000
        : 0) +
      (isActive ? 10_000 : 0) +
      (isInProgress ? 1_000 : 0) +
      progress.totalTiers * 10 +
      (startMs > 0 ? Math.min(9, startMs / 1e14) : 0);

    if (score > bestScore) {
      bestScore = score;
      best = { campaign, progress };
    }
  }

  return best;
}

async function fetchTwitchDropsCampaigns(twitchAuth, wantedGameNames) {
  const batch1 = await twitchGqlBatch(twitchAuth.authToken, [
    {
      operationName: "Inventory",
      variables: { fetchRewardCampaigns: false },
      extensions: {
        persistedQuery: {
          version: 1,
          sha256Hash: TWITCH_GQL_HASHES.Inventory,
        },
      },
    },
    {
      operationName: "ViewerDropsDashboard",
      variables: { fetchRewardCampaigns: false },
      extensions: {
        persistedQuery: {
          version: 1,
          sha256Hash: TWITCH_GQL_HASHES.ViewerDropsDashboard,
        },
      },
    },
  ]);

  if (!batch1.ok || !Array.isArray(batch1.data)) {
    return {
      ok: false,
      loggedIn: batch1.status !== 401 && batch1.status !== 403,
      reason: `twitch_gql_http_${batch1.status || "error"}`,
      campaignsByGame: new Map(),
      claimedBenefitAtById: new Map(),
    };
  }

  const invUser = batch1.data[0] && batch1.data[0].data && batch1.data[0].data.currentUser;
  const dashUser = batch1.data[1] && batch1.data[1].data && batch1.data[1].data.currentUser;
  const currentUser = invUser || dashUser;

  if (!currentUser) {
    return {
      ok: true,
      loggedIn: false,
      reason: "twitch_session_expired",
      campaignsByGame: new Map(),
      claimedBenefitAtById: new Map(),
    };
  }

  const inventory = (invUser && invUser.inventory) || {};
  const claimedBenefitAtById = new Map();
  for (const drop of inventory.gameEventDrops || []) {
    if (!drop || !drop.id) continue;
    const awardedMs = parseUtcMs(drop.lastAwardedAt) || 0;
    const prev = claimedBenefitAtById.get(drop.id) || 0;
    if (awardedMs >= prev) {
      claimedBenefitAtById.set(drop.id, awardedMs);
    }
  }

  const inProgressById = new Map();
  for (const camp of inventory.dropCampaignsInProgress || []) {
    if (camp && camp.id) {
      inProgressById.set(camp.id, camp);
    }
  }

  const matchedById = new Map();
  const detailIdsNeeded = [];

  for (const camp of inProgressById.values()) {
    const gName = normalizeGameName(
      camp.game && (camp.game.displayName || camp.game.name)
    );
    if (!gName || !wantedGameNames.has(gName)) continue;
    matchedById.set(camp.id, camp);
    if (!Array.isArray(camp.timeBasedDrops) || camp.timeBasedDrops.length === 0) {
      detailIdsNeeded.push(camp.id);
    }
  }

  const dashboardCampaigns = (dashUser && dashUser.dropCampaigns) || [];
  for (const camp of dashboardCampaigns) {
    if (!camp || !camp.id) continue;
    const status = String(camp.status || "").toUpperCase();
    if (status !== "ACTIVE" && !inProgressById.has(camp.id)) continue;
    const gName = normalizeGameName(
      camp.game && (camp.game.displayName || camp.game.name)
    );
    if (!gName || !wantedGameNames.has(gName)) continue;
    if (!matchedById.has(camp.id)) {
      matchedById.set(camp.id, camp);
      detailIdsNeeded.push(camp.id);
    }
  }

  if (detailIdsNeeded.length > 0) {
    const userId = await resolveTwitchUserId(twitchAuth, currentUser);
    if (userId) {
      const detailOps = detailIdsNeeded.map((dropID) => ({
        operationName: "DropCampaignDetails",
        variables: {
          channelLogin: String(userId),
          dropID: String(dropID),
        },
        extensions: {
          persistedQuery: {
            version: 1,
            sha256Hash: TWITCH_GQL_HASHES.DropCampaignDetails,
          },
        },
      }));

      const batch2 = await twitchGqlBatch(twitchAuth.authToken, detailOps);
      if (batch2.ok && Array.isArray(batch2.data)) {
        for (const entry of batch2.data) {
          const full = entry && entry.data && entry.data.user && entry.data.user.dropCampaign;
          if (!full || !full.id) continue;
          const existing = matchedById.get(full.id);
          // Never overwrite in-progress drops that already have live self progress.
          const existingHasDrops =
            existing &&
            Array.isArray(existing.timeBasedDrops) &&
            existing.timeBasedDrops.length > 0;
          if (!existingHasDrops) {
            matchedById.set(full.id, { ...(existing || {}), ...full });
          }
        }
      }
    }
  }

  const campaignsByGame = new Map();
  for (const camp of matchedById.values()) {
    const gName = normalizeGameName(
      camp.game && (camp.game.displayName || camp.game.name)
    );
    if (!gName) continue;
    if (!campaignsByGame.has(gName)) {
      campaignsByGame.set(gName, []);
    }
    campaignsByGame.get(gName).push(camp);
  }

  return {
    ok: true,
    loggedIn: true,
    inProgressIds: new Set(inProgressById.keys()),
    campaignsByGame,
    claimedBenefitAtById,
  };
}

async function syncTwitchDrops({ config: passedConfig, bootstrap: passedBootstrap, force = false } = {}) {
  if (twitchSyncInFlight) return twitchSyncInFlight;
  twitchSyncInFlight = (async () => {
    const nowMs = Date.now();
    const nowIso = formatUtcIso(new Date(nowMs));
    const config = passedConfig || (await readConfig());

    if (!config.serverUrl || !config.apiToken) {
      return {
        ok: false,
        skipped: true,
        reason: "server_not_configured",
        atUtc: nowIso,
        items: [],
      };
    }

    const twitchAuth = await readTwitchAuth();
    if (!twitchAuth.loggedIn) {
      const summary = {
        ok: true,
        skipped: true,
        status: "not_logged_in",
        reason: "twitch_not_logged_in",
        atUtc: nowIso,
        items: [],
      };
      await chrome.storage.local.set({
        lastDropsSync: summary,
        lastTwitchSyncAtMs: nowMs,
      });
      return summary;
    }

    let bootstrap = passedBootstrap;
    if (!bootstrap) {
      try {
        bootstrap = await suzuFetch(config, "/api/bootstrap");
      } catch (err) {
        return {
          ok: false,
          skipped: true,
          reason: err.message || String(err),
          atUtc: nowIso,
          items: [],
        };
      }
    }

    const activeGameIds = new Set(
      (bootstrap.games || [])
        .filter((g) => g && g.id && !g.archived)
        .map((g) => g.id)
    );
    const watchItems = (bootstrap.items || []).filter((item) =>
      isTwitchDropsWatchItem(item, activeGameIds)
    );

    if (watchItems.length === 0) {
      const summary = {
        ok: true,
        skipped: true,
        status: "no_items",
        reason: "no_active_drop_items",
        atUtc: nowIso,
        items: [],
      };
      await chrome.storage.local.set({
        lastDropsSync: summary,
        lastTwitchSyncAtMs: nowMs,
      });
      return summary;
    }

    const wantedGameNames = new Set();
    for (const item of watchItems) {
      const meta = getTwitchGameMeta(item.gameId);
      if (meta) {
        wantedGameNames.add(normalizeGameName(meta.gameName));
      }
    }

    let fetched;
    try {
      fetched = await fetchTwitchDropsCampaigns(twitchAuth, wantedGameNames);
    } catch (err) {
      const summary = {
        ok: false,
        skipped: true,
        status: "twitch_error",
        reason: err.message || String(err),
        atUtc: nowIso,
        items: [],
      };
      await chrome.storage.local.set({
        lastDropsSync: summary,
        lastTwitchSyncAtMs: nowMs,
      });
      return summary;
    }

    if (!fetched.ok || !fetched.loggedIn) {
      const summary = {
        ok: fetched.ok,
        skipped: true,
        status: fetched.loggedIn ? "twitch_error" : "not_logged_in",
        reason: fetched.reason || "twitch_unavailable",
        atUtc: nowIso,
        items: [],
      };
      await chrome.storage.local.set({
        lastDropsSync: summary,
        lastTwitchSyncAtMs: nowMs,
      });
      return summary;
    }

    const syncedItems = [];
    let updatedCount = 0;

    for (const item of watchItems) {
      const meta = getTwitchGameMeta(item.gameId);
      if (!meta) continue;

      if (isManualCompletedDropItem(item)) {
        syncedItems.push({
          itemId: item.id,
          gameId: item.gameId,
          shortLabel: meta.shortLabel,
          label: meta.gameName,
          outcome: "manual_completed",
          updated: false,
          subtitle: item.subtitle || "",
          progressCount: Number(item.progressCount || 0),
          targetCount: Number(item.targetCount || 1),
          externalUrl: item.externalUrl || meta.categoryUrl,
          readyCount: 0,
        });
        continue;
      }

      const candidates =
        fetched.campaignsByGame.get(normalizeGameName(meta.gameName)) || [];
      const best = pickBestCampaign(
        candidates,
        fetched.inProgressIds,
        fetched.claimedBenefitAtById
      );

      if (!best) {
        syncedItems.push({
          itemId: item.id,
          gameId: item.gameId,
          shortLabel: meta.shortLabel,
          label: meta.gameName,
          outcome: "no_campaign",
          updated: false,
          subtitle: item.subtitle || "",
          progressCount: Number(item.progressCount || 0),
          targetCount: Number(item.targetCount || 0),
          externalUrl: item.externalUrl || meta.categoryUrl,
          readyCount: 0,
        });
        continue;
      }

      const { campaign, progress } = best;
      const nextSubtitle = progress.subtitle;
      const nextTargetCount = progress.totalTiers;
      const nextProgressCount = progress.claimedCount;
      const nextExternalUrl =
        progress.readyCount > 0 ? TWITCH_INVENTORY_URL : meta.categoryUrl;

      const changed =
        String(item.subtitle || "") !== nextSubtitle ||
        Number(item.targetCount) !== nextTargetCount ||
        Number(item.progressCount) !== nextProgressCount ||
        String(item.externalUrl || "").trim() !== nextExternalUrl;

      let updated = false;
      if (changed) {
        try {
          await suzuFetch(config, `/api/items/${encodeURIComponent(item.id)}`, {
            method: "PATCH",
            body: {
              subtitle: nextSubtitle,
              targetCount: nextTargetCount,
              progressCount: nextProgressCount,
              progressUpdatedAtUtc: formatUtcIso(),
              externalUrl: nextExternalUrl,
            },
          });
          updated = true;
          updatedCount += 1;
        } catch (err) {
          syncedItems.push({
            itemId: item.id,
            gameId: item.gameId,
            shortLabel: meta.shortLabel,
            label: meta.gameName,
            campaignName: campaign.name || "",
            outcome: "patch_error",
            error: err.message || String(err),
            updated: false,
            ...progress,
            externalUrl: nextExternalUrl,
          });
          continue;
        }
      }

      const outcome =
        progress.claimedCount >= progress.totalTiers
          ? "completed"
          : progress.readyCount > 0
          ? "ready_to_claim"
          : "watching";

      syncedItems.push({
        itemId: item.id,
        gameId: item.gameId,
        shortLabel: meta.shortLabel,
        label: meta.gameName,
        campaignName: campaign.name || "",
        outcome,
        updated,
        watchedMinutes: progress.watchedMinutes,
        totalRequiredMinutes: progress.totalRequiredMinutes,
        claimedCount: progress.claimedCount,
        totalTiers: progress.totalTiers,
        readyCount: progress.readyCount,
        subtitle: nextSubtitle,
        progressCount: nextProgressCount,
        targetCount: nextTargetCount,
        externalUrl: nextExternalUrl,
      });
    }

    const summary = {
      ok: true,
      skipped: false,
      status: "ok",
      atUtc: nowIso,
      updatedCount,
      items: syncedItems,
      force: Boolean(force),
    };
    await chrome.storage.local.set({
      lastDropsSync: summary,
      lastTwitchSyncAtMs: nowMs,
    });
    return summary;
  })();

  try {
    return await twitchSyncInFlight;
  } finally {
    twitchSyncInFlight = null;
  }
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
      let dropsSync = null;
      try {
        dropsSync = await syncTwitchDrops({ config, force: false });
      } catch (_) {
        // Twitch Drops sync is best-effort and never blocks HoYoLAB.
      }
      const summary = {
        atUtc: nowIso,
        phase: "quiet_buffer",
        status: "quiet_buffer",
        message: `Quiet buffer after 00:00 UTC+8 reset — scheduled for ${new Date(
          wakeMs
        ).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}`,
        scheduledWakeupMs: wakeMs,
        dropsSync,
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

    let dropsSync = null;
    try {
      dropsSync = await syncTwitchDrops({ config, bootstrap, force: manual });
    } catch (_) {
      // Twitch Drops sync is best-effort and never disrupts HoYoLAB check-ins.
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
      dropsSync,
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
      const [cookieInfo, twitchAuth] = await Promise.all([
        readHoyolabCookies(),
        readTwitchAuth(),
      ]);
      const windowInfo = computeHoyolabWindow();
      let serverCookieStatus = config.lastCookieServerStatus;
      let serverError = null;
      let liveGames = null;
      let liveDrops = [];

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

          const cachedDropsById = new Map(
            ((config.lastDropsSync && config.lastDropsSync.items) || []).map((d) => [
              d.itemId,
              d,
            ])
          );
          for (const item of bootstrap.items || []) {
            if (!isTwitchDropsWatchItem(item, activeGameIds)) continue;
            const meta = getTwitchGameMeta(item.gameId);
            if (!meta) continue;
            const cached = cachedDropsById.get(item.id) || null;
            const targetCount = Math.max(0, Number(item.targetCount || 0));
            const progressCount = Math.max(0, Number(item.progressCount || 0));
            const subtitle = String(item.subtitle || "");
            const externalUrl = String(item.externalUrl || "").trim() || meta.categoryUrl;
            const readyCount = cached
              ? Number(cached.readyCount || 0)
              : /ready to claim/i.test(subtitle)
              ? 1
              : 0;
            const completed = targetCount > 0 && progressCount >= targetCount;
            const hasWatchStats =
              cached && Number(cached.totalRequiredMinutes || 0) > 0;

            let compactMsg = subtitle || `${progressCount}/${targetCount || "?"}`;
            if (completed) {
              compactMsg = hasWatchStats
                ? `${cached.watchedMinutes}/${cached.totalRequiredMinutes}m • ${progressCount}/${targetCount} ✓`
                : `${progressCount}/${targetCount} claimed ✓`;
            } else if (readyCount > 0) {
              const readyText = `${readyCount} ready!`;
              compactMsg = hasWatchStats
                ? `${cached.watchedMinutes}/${cached.totalRequiredMinutes}m • ${readyText}`
                : readyText;
            } else if (hasWatchStats) {
              compactMsg = `${cached.watchedMinutes}/${cached.totalRequiredMinutes}m • ${progressCount}/${targetCount}`;
            }

            liveDrops.push({
              itemId: item.id,
              gameId: item.gameId,
              label: meta.gameName,
              shortLabel: meta.shortLabel,
              title: item.title || `${meta.gameName} Twitch Drops`,
              subtitle,
              compactMsg,
              progressCount,
              targetCount,
              readyCount,
              completed,
              externalUrl,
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
        twitchAuth: {
          loggedIn: twitchAuth.loggedIn,
          accountHint: twitchAuth.accountHint,
        },
        serverCookieStatus,
        serverError,
        windowInfo,
        lastCycle: config.lastCycle,
        lastDropsSync: config.lastDropsSync,
        liveGames,
        liveDrops,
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

  if (msg.type === "twitchActivity") {
    (async () => {
      try {
        const config = await readConfig();
        const force = Boolean(msg.force);
        if (!force && Date.now() - config.lastTwitchSyncAtMs < TWITCH_SYNC_THROTTLE_MS) {
          sendResponse({ ok: true, skipped: true, reason: "throttled" });
          return;
        }
        const result = await syncTwitchDrops({ config, force });
        sendResponse({ ok: true, result });
      } catch (err) {
        sendResponse({ ok: false, error: err.message || String(err) });
      }
    })();
    return true;
  }

  if (msg.type === "syncDropsNow") {
    (async () => {
      try {
        const result = await syncTwitchDrops({ force: true });
        sendResponse({ ok: Boolean(result && result.ok), result });
      } catch (err) {
        sendResponse({ ok: false, error: err.message || String(err) });
      }
    })();
    return true;
  }

  return false;
});
