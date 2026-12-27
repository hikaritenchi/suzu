(() => {
  "use strict";

  const TOKEN_KEY = "suzu_token";
  const DAY_MS = 86_400_000;
  const WEEK_MS = 7 * DAY_MS;

  const REDEEM_URL_BUILDERS = {
    "petit-planet": (code) =>
      `https://planet.hoyoverse.com/en-us/redeem?code=${encodeURIComponent(code)}`,
    "genshin-impact": (code) =>
      `https://genshin.hoyoverse.com/en/gift?code=${encodeURIComponent(code)}`,
    genshin: (code) =>
      `https://genshin.hoyoverse.com/en/gift?code=${encodeURIComponent(code)}`,
    "honkai-star-rail": (code) =>
      `https://hsr.hoyoverse.com/gift?code=${encodeURIComponent(code)}`,
    hsr: (code) =>
      `https://hsr.hoyoverse.com/gift?code=${encodeURIComponent(code)}`,
    "zenless-zone-zero": (code) =>
      `https://zenless.hoyoverse.com/redemption?code=${encodeURIComponent(code)}`,
    zzz: (code) =>
      `https://zenless.hoyoverse.com/redemption?code=${encodeURIComponent(code)}`,
  };

  const GAME_PRESETS = {
    ffxiv: {
      id: "ffxiv",
      name: "Final Fantasy XIV",
      shortName: "FFXIV",
      accentColor: "#A78BFA",
      defaultResetRuleId: "ffxiv-daily",
    },
    hsr: {
      id: "honkai-star-rail",
      name: "Honkai: Star Rail",
      shortName: "HSR",
      accentColor: "#FDE68A",
      defaultResetRuleId: "hoyo-na-daily",
    },
    genshin: {
      id: "genshin-impact",
      name: "Genshin Impact",
      shortName: "Genshin",
      accentColor: "#6EE7B7",
      defaultResetRuleId: "hoyo-na-daily",
    },
    zzz: {
      id: "zenless-zone-zero",
      name: "Zenless Zone Zero",
      shortName: "ZZZ",
      accentColor: "#FB923C",
      defaultResetRuleId: "hoyo-na-daily",
    },
  };

  const state = {
    games: [],
    resetRules: [],
    items: [],
    selectedGameId: "all",
    completedExpanded: false,
    modalKind: "event",
    soonestResetMs: null,
    lastSyncAt: null,
    toastTimer: null,
  };

  const $ = (id) => document.getElementById(id);

  // ---------- UTC & Deterministic Reset Window Math (SPEC.md v1) ----------

  function parseUtcMs(isoStr) {
    if (!isoStr) return null;
    const ms = Date.parse(isoStr);
    return Number.isNaN(ms) ? null : ms;
  }

  function formatUtcIso(date) {
    return date.toISOString().replace(/\.\d{3}Z$/, "Z");
  }

  function toDatetimeLocalValue(isoStr) {
    const ms = parseUtcMs(isoStr);
    if (ms === null) return "";
    const d = new Date(ms);
    const pad = (n) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(
      d.getHours()
    )}:${pad(d.getMinutes())}`;
  }

  function fromDatetimeLocalValue(val) {
    if (!val || !val.trim()) return null;
    const d = new Date(val);
    if (Number.isNaN(d.getTime())) return null;
    return formatUtcIso(d);
  }

  function computeResetWindow(nowMs, rule) {
    const offsetMs = Number(rule.utcOffsetMinutes || 0) * 60_000;
    const shiftedMs = nowMs + offsetMs;
    const shifted = new Date(shiftedMs);
    const resetHour = Number(rule.resetHour || 0);
    const resetMinute = Number(rule.resetMinute || 0);

    let windowStartShifted;
    let windowEndShifted;

    if (rule.cadence === "weekly") {
      const weekday = Number(rule.resetWeekday || 1); // ISO 1..7 (Mon=1)
      const jsDay = shifted.getUTCDay(); // 0=Sun..6=Sat
      const isoWeekday = jsDay === 0 ? 7 : jsDay;
      const daysSince = (isoWeekday - weekday + 7) % 7;
      const candidateDayMs =
        Date.UTC(
          shifted.getUTCFullYear(),
          shifted.getUTCMonth(),
          shifted.getUTCDate(),
          0,
          0,
          0,
          0
        ) -
        daysSince * DAY_MS;
      const anchorMs =
        candidateDayMs + resetHour * 3_600_000 + resetMinute * 60_000;
      windowStartShifted = shiftedMs < anchorMs ? anchorMs - WEEK_MS : anchorMs;
      windowEndShifted = windowStartShifted + WEEK_MS;
    } else {
      const anchorMs = Date.UTC(
        shifted.getUTCFullYear(),
        shifted.getUTCMonth(),
        shifted.getUTCDate(),
        resetHour,
        resetMinute,
        0,
        0
      );
      windowStartShifted = shiftedMs < anchorMs ? anchorMs - DAY_MS : anchorMs;
      windowEndShifted = windowStartShifted + DAY_MS;
    }

    return {
      windowStartUtcMs: windowStartShifted - offsetMs,
      nextResetUtcMs: windowEndShifted - offsetMs,
    };
  }

  function getRulesById() {
    const map = Object.create(null);
    for (const r of state.resetRules) map[r.id] = r;
    return map;
  }

  function getGamesById() {
    const map = Object.create(null);
    for (const g of state.games) map[g.id] = g;
    return map;
  }

  function computeEffectiveCount(item, rulesById, nowMs) {
    const progress = Math.max(0, Number(item.progressCount || 0));
    if (
      (item.kind === "event" && item.eventMode === "one_time") ||
      !item.resetRuleId
    ) {
      return progress;
    }
    const rule = rulesById[item.resetRuleId];
    if (!rule) return progress;
    const { windowStartUtcMs } = computeResetWindow(nowMs, rule);
    const updatedMs = parseUtcMs(item.progressUpdatedAtUtc);
    if (updatedMs === null || updatedMs < windowStartUtcMs) {
      return 0;
    }
    return progress;
  }

  function formatDuration(ms) {
    const totalSec = Math.max(0, Math.floor(ms / 1000));
    const days = Math.floor(totalSec / 86400);
    const hours = Math.floor((totalSec % 86400) / 3600);
    const mins = Math.floor((totalSec % 3600) / 60);
    if (days >= 1) {
      return hours > 0 ? `${days}d ${hours}h` : `${days}d`;
    }
    if (hours >= 1) {
      return `${hours}h ${mins}m`;
    }
    return `${Math.max(1, mins)}m`;
  }

  function formatResetCountdown(ms) {
    const totalSec = Math.max(0, Math.floor(ms / 1000));
    const days = Math.floor(totalSec / 86400);
    const hours = Math.floor((totalSec % 86400) / 3600);
    const mins = Math.floor((totalSec % 3600) / 60);
    const secs = totalSec % 60;
    const pad2 = (n) => String(n).padStart(2, "0");
    if (days >= 1) {
      return `${days}d ${hours}h ${pad2(mins)}m ${pad2(secs)}s`;
    }
    if (hours >= 1) {
      return `${hours}h ${pad2(mins)}m ${pad2(secs)}s`;
    }
    return `${mins}m ${pad2(secs)}s`;
  }

  function updateNextResetBadge() {
    const badge = $("nextResetBadge");
    if (!badge) return;
    if (state.soonestResetMs === null) {
      badge.textContent = "";
      return;
    }
    const nowMs = Date.now();
    if (nowMs >= state.soonestResetMs) {
      renderAll();
      return;
    }
    badge.textContent = `Next reset in ${formatResetCountdown(
      state.soonestResetMs - nowMs
    )}`;
  }

  function resolveRedeemUrl(item) {
    if (item.externalUrl && item.externalUrl.trim()) {
      return item.externalUrl.trim();
    }
    if (item.promoCode && item.promoCode.trim()) {
      const builder = REDEEM_URL_BUILDERS[(item.gameId || "").toLowerCase()];
      if (builder) {
        return builder(item.promoCode.trim());
      }
    }
    return null;
  }

  // ---------- API Client ----------

  function getToken() {
    return (localStorage.getItem(TOKEN_KEY) || "").trim();
  }

  function setToken(token) {
    localStorage.setItem(TOKEN_KEY, token.trim());
  }

  async function apiRequest(path, options = {}) {
    const token = getToken();
    const headers = Object.assign({}, options.headers || {});
    if (token) {
      headers["Authorization"] = `Bearer ${token}`;
    }
    if (options.body !== undefined && !headers["Content-Type"]) {
      headers["Content-Type"] = "application/json";
    }

    const resp = await fetch(`./api${path}`, {
      method: options.method || "GET",
      headers,
      body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
    });

    if (resp.status === 401) {
      openTokenModal("Token rejected — please enter your SUZU_TOKEN.");
      throw new Error("unauthorized");
    }

    const data = await resp.json().catch(() => ({}));
    if (!resp.ok) {
      const msg = data.detail || data.error || `HTTP ${resp.status}`;
      throw new Error(typeof msg === "string" ? msg : JSON.stringify(msg));
    }
    return data;
  }

  async function loadBootstrap(silent = false) {
    if (!getToken()) {
      openTokenModal("");
      return;
    }
    if (!silent) {
      $("syncStatus").textContent = "Syncing…";
    }
    try {
      const data = await apiRequest("/bootstrap");
      state.games = data.games || [];
      state.resetRules = data.resetRules || [];
      state.items = data.items || [];
      state.lastSyncAt = new Date();
      $("syncStatus").textContent = `Synced ${state.lastSyncAt.toLocaleTimeString([], {
        hour: "2-digit",
        minute: "2-digit",
      })}`;
      renderAll();
    } catch (err) {
      if (err.message !== "unauthorized") {
        $("syncStatus").textContent = "Offline / Sync error";
        showToast(`Sync failed: ${err.message}`);
      }
    }
  }

  // ---------- UI Helpers ----------

  function showToast(message) {
    const el = $("toast");
    el.textContent = message;
    el.classList.remove("hidden");
    clearTimeout(state.toastTimer);
    state.toastTimer = setTimeout(() => el.classList.add("hidden"), 2400);
  }

  function openModal(id) {
    $(id).classList.remove("hidden");
  }

  function closeModal(id) {
    $(id).classList.add("hidden");
  }

  function openTokenModal(errorMsg) {
    $("tokenInput").value = getToken();
    const errEl = $("tokenError");
    if (errorMsg) {
      errEl.textContent = errorMsg;
      errEl.classList.remove("hidden");
    } else {
      errEl.classList.add("hidden");
    }
    openModal("tokenModal");
    setTimeout(() => $("tokenInput").focus(), 40);
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  // ---------- Rendering ----------

  function renderGameChips() {
    const container = $("gameChips");
    const activeGames = state.games.filter((g) => !g.archived);

    if (
      state.selectedGameId !== "all" &&
      !activeGames.some((g) => g.id === state.selectedGameId)
    ) {
      state.selectedGameId = "all";
    }

    const parts = [
      `<button type="button" class="chip ${
        state.selectedGameId === "all" ? "active" : ""
      }" data-game-filter="all">All</button>`,
    ];

    for (const g of activeGames) {
      parts.push(
        `<button type="button" class="chip ${
          state.selectedGameId === g.id ? "active" : ""
        }" data-game-filter="${escapeHtml(g.id)}">
          <span class="chip-dot" style="background:${escapeHtml(
            g.accentColor || "#7DD3FC"
          )}"></span>
          <span>${escapeHtml(g.name)}</span>
        </button>`
      );
    }

    if (state.selectedGameId !== "all") {
      parts.push(
        `<button type="button" class="chip chip-pause" id="pauseGameBtn" title="Pause / hide this game">Pause</button>`
      );
    }

    parts.push(
      `<button type="button" class="chip chip-add" id="openAddGameBtn">+ Game</button>`
    );

    container.innerHTML = parts.join("");
  }

  function renderItemCard(item, { nowMs, rulesById, gamesById, effective, isDone, isUpcoming }) {
    const target = Math.max(1, Number(item.targetCount || 1));
    const game = gamesById[item.gameId];
    const endsMs = parseUtcMs(item.endsAtUtc);
    const startsMs = parseUtcMs(item.startsAtUtc);
    const remainingMs = endsMs !== null ? endsMs - nowMs : null;

    let cardClasses = ["item-card"];
    if (item.kind === "event") {
      cardClasses.push("event-card");
      if (isUpcoming) {
        cardClasses.push("event-upcoming");
      } else if (remainingMs !== null && remainingMs < 24 * 3_600_000) {
        cardClasses.push("event-critical");
      } else if (remainingMs !== null && remainingMs < 72 * 3_600_000) {
        cardClasses.push("event-warn");
      }
    }
    if (isDone) cardClasses.push("is-done");

    // Left check or step pill
    let leftControl = "";
    if (target > 1) {
      leftControl = `<button type="button" class="step-btn ${
        isDone ? "done" : ""
      }" data-action-toggle="${escapeHtml(item.id)}" title="Tap to increment (${effective}/${target})">${effective}/${target}</button>`;
    } else {
      leftControl = `<button type="button" class="check-btn ${
        isDone ? "done" : ""
      }" data-action-toggle="${escapeHtml(item.id)}" aria-label="Toggle complete">
        <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
          <polyline points="20 6 9 17 4 12"/>
        </svg>
      </button>`;
    }

    // Meta badges & action chips
    const metaParts = [];

    if (state.selectedGameId === "all" && game) {
      metaParts.push(
        `<span class="badge"><span class="chip-dot" style="background:${escapeHtml(
          game.accentColor || "#7DD3FC"
        )}"></span>${escapeHtml(game.shortName || game.name)}</span>`
      );
    }

    if (item.kind === "event") {
      if (isUpcoming && startsMs !== null) {
        metaParts.push(
          `<span class="badge badge-upcoming">UPCOMING • Starts in ${escapeHtml(
            formatDuration(startsMs - nowMs)
          )}</span>`
        );
      } else if (remainingMs !== null) {
        const urgent = remainingMs < 24 * 3_600_000;
        const warn = !urgent && remainingMs < 72 * 3_600_000;
        const badgeCls = urgent
          ? "badge-critical"
          : warn
          ? "badge-warn"
          : "badge-normal";
        const label = urgent
          ? `Ends in ${formatDuration(remainingMs)}!`
          : `${formatDuration(remainingMs)} left`;
        metaParts.push(
          `<span class="badge ${badgeCls}">${escapeHtml(label)}</span>`
        );
      }
      if (item.eventMode === "daily_during_event") {
        if (!isUpcoming && item.resetRuleId && rulesById[item.resetRuleId]) {
          const rule = rulesById[item.resetRuleId];
          const { nextResetUtcMs } = computeResetWindow(nowMs, rule);
          metaParts.push(
            `<span class="badge">Daily • ${escapeHtml(
              formatDuration(nextResetUtcMs - nowMs)
            )}</span>`
          );
        } else {
          metaParts.push(`<span class="badge">Daily</span>`);
        }
      }
    } else if (item.resetRuleId && rulesById[item.resetRuleId]) {
      const rule = rulesById[item.resetRuleId];
      const { nextResetUtcMs } = computeResetWindow(nowMs, rule);
      const cadenceLabel = rule.cadence === "weekly" ? "Weekly" : "Daily";
      metaParts.push(
        `<span class="badge">${cadenceLabel} • ${escapeHtml(
          formatDuration(nextResetUtcMs - nowMs)
        )}</span>`
      );
    }

    // Automation alert hook for background workers
    if (
      item.automationStatus &&
      item.automationStatus.state &&
      !["idle", "ok"].includes(item.automationStatus.state)
    ) {
      const msg =
        item.automationStatus.message || item.automationStatus.state;
      metaParts.push(
        `<span class="badge badge-auto-alert" title="${escapeHtml(
          msg
        )}">⚠ ${escapeHtml(msg)}</span>`
      );
    }

    // Direct promo redemption / external link
    const redeemUrl = resolveRedeemUrl(item);
    const code = (item.promoCode || "").trim();
    if (code && redeemUrl) {
      metaParts.push(
        `<a class="action-chip redeem" href="${escapeHtml(
          redeemUrl
        )}" target="_blank" rel="noopener noreferrer">Redeem ${escapeHtml(
          code
        )} ↗</a>`
      );
      metaParts.push(
        `<button type="button" class="action-chip secondary" data-copy-code="${escapeHtml(
          code
        )}" title="Copy code">Copy</button>`
      );
    } else if (code) {
      metaParts.push(
        `<button type="button" class="action-chip redeem" data-copy-code="${escapeHtml(
          code
        )}">Copy ${escapeHtml(code)}</button>`
      );
    } else if (redeemUrl) {
      metaParts.push(
        `<a class="action-chip" href="${escapeHtml(
          redeemUrl
        )}" target="_blank" rel="noopener noreferrer">Open ↗</a>`
      );
    }

    const subtitleHtml = item.subtitle
      ? `<p class="item-subtitle">${escapeHtml(item.subtitle)}</p>`
      : "";

    return `
      <article class="${cardClasses.join(" ")}" data-item-id="${escapeHtml(
      item.id
    )}">
        ${leftControl}
        <div class="item-body">
          <div class="item-top">
            <h3 class="item-title">${escapeHtml(item.title)}</h3>
            <div class="item-tools">
              <button type="button" class="tiny-btn" data-edit-item="${escapeHtml(
                item.id
              )}" title="Edit" aria-label="Edit">
                <svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                  <path d="M12 20h9"/>
                  <path d="M16.5 3.5a2.121 2.121 0 0 1 3 3L7 19l-4 1 1-4Z"/>
                </svg>
              </button>
            </div>
          </div>
          ${subtitleHtml}
          ${metaParts.length ? `<div class="item-meta">${metaParts.join("")}</div>` : ""}
        </div>
      </article>
    `;
  }

  function renderAll() {
    renderGameChips();

    const nowMs = Date.now();
    const rulesById = getRulesById();
    const gamesById = getGamesById();

    const visibleItems = state.items.filter((item) => {
      if (item.archived) return false;
      if (state.selectedGameId !== "all" && item.gameId !== state.selectedGameId) {
        return false;
      }
      return true;
    });

    const activeLiveEvents = [];
    const activeUpcomingEvents = [];
    const activeRoutines = [];
    const completedItems = [];
    const alertItems = [];

    for (const item of visibleItems) {
      const autoState = item.automationStatus && item.automationStatus.state;
      if (autoState && !["idle", "ok"].includes(autoState)) {
        alertItems.push(item);
      }
      const effective = computeEffectiveCount(item, rulesById, nowMs);
      const target = Math.max(1, Number(item.targetCount || 1));
      const isDone = effective >= target;

      if (item.kind === "event") {
        const endsMs = parseUtcMs(item.endsAtUtc);
        if (endsMs !== null && endsMs <= nowMs) {
          continue; // Hide expired time-limited events
        }
        const startsMs = parseUtcMs(item.startsAtUtc);
        const isUpcoming = startsMs !== null && startsMs > nowMs;
        const entry = { item, effective, isDone, isUpcoming, endsMs, startsMs };

        if (isDone) {
          completedItems.push(entry);
        } else if (isUpcoming) {
          activeUpcomingEvents.push(entry);
        } else if (item.eventMode === "daily_during_event") {
          activeRoutines.push(entry);
        } else {
          activeLiveEvents.push(entry);
        }
      } else {
        const entry = { item, effective, isDone, isUpcoming: false };
        if (isDone) {
          completedItems.push(entry);
        } else {
          activeRoutines.push(entry);
        }
      }
    }

    // Sort live events by soonest endsAtUtc (null last), then sortOrder
    activeLiveEvents.sort((a, b) => {
      const ae = a.endsMs ?? Number.MAX_SAFE_INTEGER;
      const be = b.endsMs ?? Number.MAX_SAFE_INTEGER;
      if (ae !== be) return ae - be;
      return (a.item.sortOrder || 0) - (b.item.sortOrder || 0);
    });

    // Sort upcoming events by soonest startsAtUtc, then sortOrder
    activeUpcomingEvents.sort((a, b) => {
      const as = a.startsMs ?? Number.MAX_SAFE_INTEGER;
      const bs = b.startsMs ?? Number.MAX_SAFE_INTEGER;
      if (as !== bs) return as - bs;
      return (a.item.sortOrder || 0) - (b.item.sortOrder || 0);
    });

    activeRoutines.sort(
      (a, b) => (a.item.sortOrder || 0) - (b.item.sortOrder || 0)
    );

    const alertsBanner = $("alertsBanner");
    if (alertsBanner) {
      if (alertItems.length > 0) {
        alertsBanner.classList.remove("hidden");
        alertsBanner.innerHTML = alertItems
          .map((item) => {
            const msg =
              item.automationStatus.message || item.automationStatus.state;
            const url = resolveRedeemUrl(item);
            const openBtn = url
              ? `<a class="action-chip" href="${escapeHtml(
                  url
                )}" target="_blank" rel="noopener noreferrer">Open ↗</a>`
              : "";
            return `
              <div class="alert-row">
                <div class="alert-row-text">
                  <span class="alert-row-title">⚠ ${escapeHtml(item.title)}</span>
                  <span class="alert-row-msg">${escapeHtml(msg)}</span>
                </div>
                ${openBtn}
              </div>
            `;
          })
          .join("");
      } else {
        alertsBanner.classList.add("hidden");
        alertsBanner.innerHTML = "";
      }
    }

    const pinnedEvents = [...activeLiveEvents, ...activeUpcomingEvents];
    $("eventsCount").textContent = String(pinnedEvents.length);
    $("eventsList").innerHTML = pinnedEvents.length
      ? pinnedEvents
          .map((e) =>
            renderItemCard(e.item, {
              nowMs,
              rulesById,
              gamesById,
              effective: e.effective,
              isDone: e.isDone,
              isUpcoming: e.isUpcoming,
            })
          )
          .join("")
      : `<div class="empty-state">No active events or codes pending ✨</div>`;

    // Next reset countdown header for visible routines
    let soonestResetMs = null;
    for (const r of activeRoutines) {
      const rule = r.item.resetRuleId ? rulesById[r.item.resetRuleId] : null;
      if (rule) {
        const { nextResetUtcMs } = computeResetWindow(nowMs, rule);
        if (soonestResetMs === null || nextResetUtcMs < soonestResetMs) {
          soonestResetMs = nextResetUtcMs;
        }
      }
    }
    if (soonestResetMs === null && state.resetRules.length) {
      const fallbackRule =
        rulesById["petit-na-daily"] || state.resetRules[0];
      soonestResetMs = computeResetWindow(nowMs, fallbackRule).nextResetUtcMs;
    }
    state.soonestResetMs = soonestResetMs;
    updateNextResetBadge();

    $("routinesCount").textContent = String(activeRoutines.length);
    $("routinesList").innerHTML = activeRoutines.length
      ? activeRoutines
          .map((r) =>
            renderItemCard(r.item, {
              nowMs,
              rulesById,
              gamesById,
              effective: r.effective,
              isDone: r.isDone,
              isUpcoming: false,
            })
          )
          .join("")
      : `<div class="empty-state">All caught up for this reset window 🌙</div>`;

    const completedSection = $("completedSection");
    if (completedItems.length > 0) {
      completedSection.classList.remove("hidden");
      $("completedCount").textContent = String(completedItems.length);
      $("completedList").innerHTML = completedItems
        .map((c) =>
          renderItemCard(c.item, {
            nowMs,
            rulesById,
            gamesById,
            effective: c.effective,
            isDone: true,
            isUpcoming: c.isUpcoming,
          })
        )
        .join("");
      $("completedList").classList.toggle("hidden", !state.completedExpanded);
      $("completedChevron").classList.toggle("open", state.completedExpanded);
      $("completedToggle").setAttribute(
        "aria-expanded",
        String(state.completedExpanded)
      );
    } else {
      completedSection.classList.add("hidden");
    }
  }

  // ---------- Item & Game Modals ----------

  function populateSelects() {
    const activeGames = state.games.filter((g) => !g.archived);
    $("itemGameSelect").innerHTML = activeGames
      .map(
        (g) =>
          `<option value="${escapeHtml(g.id)}">${escapeHtml(g.name)}</option>`
      )
      .join("");

    const ruleOptions = [
      `<option value="">None (One-time / Manual)</option>`,
      ...state.resetRules.map(
        (r) =>
          `<option value="${escapeHtml(r.id)}">${escapeHtml(r.name)}</option>`
      ),
    ].join("");
    $("itemResetRuleSelect").innerHTML = ruleOptions;
    $("gameDefaultRuleSelect").innerHTML = ruleOptions;
  }

  function updateItemModalKindUI() {
    const isEvent = state.modalKind === "event";
    document.querySelectorAll(".seg-btn").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.kind === state.modalKind);
    });
    $("eventModeField").classList.toggle("hidden", !isEvent);
    $("eventOnlyFields").classList.toggle("hidden", !isEvent);
    $("targetCountField").classList.toggle("hidden", isEvent);

    const mode = $("itemEventModeSelect").value;
    const hideResetRule = isEvent && mode === "one_time";
    $("resetRuleField").classList.toggle("hidden", hideResetRule);
  }

  function openAddItemModal() {
    populateSelects();
    $("itemModalTitle").textContent = "Add Event or Task";
    $("itemIdInput").value = "";
    $("deleteItemBtn").classList.add("hidden");
    $("itemError").classList.add("hidden");

    state.modalKind = "event";
    const defaultGameId =
      state.selectedGameId !== "all"
        ? state.selectedGameId
        : state.games[0]?.id || "petit-planet";
    $("itemGameSelect").value = defaultGameId;

    const game = getGamesById()[defaultGameId];
    $("itemEventModeSelect").value = "one_time";
    $("itemResetRuleSelect").value = game?.defaultResetRuleId || "petit-na-daily";
    $("itemTargetCountInput").value = "1";
    $("itemTitleInput").value = "";
    $("itemSubtitleInput").value = "";
    $("itemEndsAtInput").value = "";
    $("itemStartsAtInput").value = "";
    $("itemPromoCodeInput").value = "";
    $("itemExternalUrlInput").value = "";

    updateItemModalKindUI();
    openModal("itemModal");
    setTimeout(() => $("itemTitleInput").focus(), 40);
  }

  function openEditItemModal(itemId) {
    const item = state.items.find((i) => i.id === itemId);
    if (!item) return;

    populateSelects();
    $("itemModalTitle").textContent = "Edit Item";
    $("itemIdInput").value = item.id;
    $("deleteItemBtn").classList.remove("hidden");
    $("itemError").classList.add("hidden");

    state.modalKind = item.kind;
    $("itemGameSelect").value = item.gameId;
    $("itemEventModeSelect").value = item.eventMode || "one_time";
    $("itemResetRuleSelect").value = item.resetRuleId || "";
    $("itemTargetCountInput").value = String(item.targetCount || 1);
    $("itemTitleInput").value = item.title || "";
    $("itemSubtitleInput").value = item.subtitle || "";
    $("itemEndsAtInput").value = toDatetimeLocalValue(item.endsAtUtc);
    $("itemStartsAtInput").value = toDatetimeLocalValue(item.startsAtUtc);
    $("itemPromoCodeInput").value = item.promoCode || "";
    $("itemExternalUrlInput").value = item.externalUrl || "";

    updateItemModalKindUI();
    openModal("itemModal");
  }

  function renderPausedGamesBox() {
    const box = $("pausedGamesBox");
    if (!box) return;
    const paused = state.games.filter((g) => g.archived);
    if (!paused.length) {
      box.classList.add("hidden");
      box.innerHTML = "";
      return;
    }
    box.classList.remove("hidden");
    box.innerHTML = [
      `<span class="paused-games-label">Paused Games</span>`,
      ...paused.map(
        (g) => `
          <div class="paused-game-row">
            <span><span class="chip-dot" style="display:inline-block;margin-right:6px;background:${escapeHtml(
              g.accentColor || "#7DD3FC"
            )}"></span>${escapeHtml(g.name)}</span>
            <button type="button" class="preset-chip" data-resume-game="${escapeHtml(
              g.id
            )}">Resume</button>
          </div>
        `
      ),
    ].join("");
  }

  function openAddGameModal() {
    populateSelects();
    renderPausedGamesBox();
    $("gameIdInput").value = "";
    $("gameNameInput").value = "";
    $("gameShortNameInput").value = "";
    $("gameColorInput").value = "#7DD3FC";
    $("gameDefaultRuleSelect").value = "hoyo-na-daily";
    $("gameError").classList.add("hidden");
    openModal("gameModal");
    setTimeout(() => $("gameNameInput").focus(), 40);
  }

  // ---------- Actions ----------

  async function toggleItem(itemId) {
    try {
      const data = await apiRequest(`/items/${encodeURIComponent(itemId)}/toggle`, {
        method: "POST",
        body: { action: "toggle" },
      });
      if (data.item) {
        const idx = state.items.findIndex((i) => i.id === itemId);
        if (idx >= 0) state.items[idx] = data.item;
        renderAll();
      }
    } catch (err) {
      if (err.message !== "unauthorized") {
        showToast(`Update failed: ${err.message}`);
      }
    }
  }

  async function copyCode(code) {
    try {
      await navigator.clipboard.writeText(code);
      showToast(`Copied ${code}`);
    } catch {
      const ta = document.createElement("textarea");
      ta.value = code;
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      ta.remove();
      showToast(`Copied ${code}`);
    }
  }

  // ---------- Event Wiring ----------

  function wireEvents() {
    $("refreshBtn").addEventListener("click", async () => {
      if (getToken()) {
        $("syncStatus").textContent = "Syncing…";
        await apiRequest("/integrations/hoyolab/sync-notes", {
          method: "POST",
        }).catch(() => {});
      }
      await loadBootstrap(false);
    });
    $("tokenBtn").addEventListener("click", () => openTokenModal(""));
    $("addItemBtn").addEventListener("click", openAddItemModal);

    $("completedToggle").addEventListener("click", () => {
      state.completedExpanded = !state.completedExpanded;
      renderAll();
    });

    // Close modals
    document.querySelectorAll("[data-close-modal]").forEach((btn) => {
      btn.addEventListener("click", () => closeModal(btn.dataset.closeModal));
    });
    document.querySelectorAll(".modal-backdrop").forEach((bg) => {
      bg.addEventListener("click", (e) => {
        if (e.target === bg && bg.id !== "tokenModal") {
          closeModal(bg.id);
        }
      });
    });

    // Game filter chips, Pause, & + Game
    $("gameChips").addEventListener("click", async (e) => {
      const pauseBtn = e.target.closest("#pauseGameBtn");
      if (pauseBtn && state.selectedGameId !== "all") {
        const game = getGamesById()[state.selectedGameId];
        if (!game) return;
        try {
          await apiRequest(`/games/${encodeURIComponent(game.id)}`, {
            method: "PATCH",
            body: { archived: true },
          });
          game.archived = true;
          state.selectedGameId = "all";
          renderAll();
          showToast(`Paused ${game.name} (resume anytime in + Game)`);
        } catch (err) {
          if (err.message !== "unauthorized") {
            showToast(`Pause failed: ${err.message}`);
          }
        }
        return;
      }
      const addBtn = e.target.closest("#openAddGameBtn");
      if (addBtn) {
        openAddGameModal();
        return;
      }
      const chip = e.target.closest("[data-game-filter]");
      if (chip) {
        state.selectedGameId = chip.dataset.gameFilter;
        renderAll();
      }
    });

    // Resume paused game from + Game modal
    const pausedBox = $("pausedGamesBox");
    if (pausedBox) {
      pausedBox.addEventListener("click", async (e) => {
        const resumeBtn = e.target.closest("[data-resume-game]");
        if (!resumeBtn) return;
        const gameId = resumeBtn.dataset.resumeGame;
        try {
          await apiRequest(`/games/${encodeURIComponent(gameId)}`, {
            method: "PATCH",
            body: { archived: false },
          });
          const g = getGamesById()[gameId];
          if (g) g.archived = false;
          state.selectedGameId = gameId;
          closeModal("gameModal");
          renderAll();
          showToast(`Resumed ${g ? g.name : gameId}`);
        } catch (err) {
          if (err.message !== "unauthorized") {
            showToast(`Resume failed: ${err.message}`);
          }
        }
      });
    }

    // Item cards delegation
    $("mainContent").addEventListener("click", (e) => {
      const toggleBtn = e.target.closest("[data-action-toggle]");
      if (toggleBtn) {
        toggleItem(toggleBtn.dataset.actionToggle);
        return;
      }
      const copyBtn = e.target.closest("[data-copy-code]");
      if (copyBtn) {
        copyCode(copyBtn.dataset.copyCode);
        return;
      }
      const editBtn = e.target.closest("[data-edit-item]");
      if (editBtn) {
        openEditItemModal(editBtn.dataset.editItem);
      }
    });

    // Token form
    $("tokenForm").addEventListener("submit", async (e) => {
      e.preventDefault();
      const token = $("tokenInput").value.trim();
      if (!token) return;
      setToken(token);
      closeModal("tokenModal");
      await loadBootstrap(false);
    });

    // Segmented kind buttons
    document.querySelectorAll(".seg-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.modalKind = btn.dataset.kind;
        updateItemModalKindUI();
      });
    });

    $("itemEventModeSelect").addEventListener("change", updateItemModalKindUI);

    // Deadline preset chips
    document.querySelectorAll("[data-deadline-hours]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const hrs = Number(btn.dataset.deadlineHours);
        if (hrs <= 0) {
          $("itemEndsAtInput").value = "";
        } else {
          const dt = new Date(Date.now() + hrs * 3_600_000);
          $("itemEndsAtInput").value = toDatetimeLocalValue(formatUtcIso(dt));
        }
      });
    });

    // Item submit (Create or Patch)
    $("itemForm").addEventListener("submit", async (e) => {
      e.preventDefault();
      const errEl = $("itemError");
      errEl.classList.add("hidden");

      const itemId = $("itemIdInput").value.trim();
      const isEvent = state.modalKind === "event";
      const eventMode = isEvent ? $("itemEventModeSelect").value : null;
      const resetRuleVal = $("itemResetRuleSelect").value || null;
      const resetRuleId =
        isEvent && eventMode === "one_time" ? null : resetRuleVal;

      const payload = {
        gameId: $("itemGameSelect").value,
        kind: state.modalKind,
        eventMode,
        title: $("itemTitleInput").value.trim(),
        subtitle: $("itemSubtitleInput").value.trim() || null,
        promoCode: isEvent
          ? $("itemPromoCodeInput").value.trim() || null
          : null,
        externalUrl: $("itemExternalUrlInput").value.trim() || null,
        resetRuleId,
        targetCount: isEvent
          ? 1
          : Math.max(1, Number($("itemTargetCountInput").value || 1)),
        startsAtUtc: isEvent
          ? fromDatetimeLocalValue($("itemStartsAtInput").value)
          : null,
        endsAtUtc: isEvent
          ? fromDatetimeLocalValue($("itemEndsAtInput").value)
          : null,
      };

      try {
        if (itemId) {
          const data = await apiRequest(`/items/${encodeURIComponent(itemId)}`, {
            method: "PATCH",
            body: payload,
          });
          const idx = state.items.findIndex((i) => i.id === itemId);
          if (idx >= 0 && data.item) state.items[idx] = data.item;
          showToast("Saved changes");
        } else {
          const data = await apiRequest("/items", {
            method: "POST",
            body: payload,
          });
          if (data.item) state.items.push(data.item);
          showToast("Added to Suzu");
        }
        closeModal("itemModal");
        renderAll();
      } catch (err) {
        if (err.message !== "unauthorized") {
          errEl.textContent = err.message;
          errEl.classList.remove("hidden");
        }
      }
    });

    // Delete item
    $("deleteItemBtn").addEventListener("click", async () => {
      const itemId = $("itemIdInput").value.trim();
      if (!itemId) return;
      try {
        await apiRequest(`/items/${encodeURIComponent(itemId)}`, {
          method: "DELETE",
        });
        state.items = state.items.filter((i) => i.id !== itemId);
        closeModal("itemModal");
        renderAll();
        showToast("Deleted");
      } catch (err) {
        if (err.message !== "unauthorized") {
          $("itemError").textContent = err.message;
          $("itemError").classList.remove("hidden");
        }
      }
    });

    // Game preset chips
    document.querySelectorAll("[data-game-preset]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const preset = GAME_PRESETS[btn.dataset.gamePreset];
        if (!preset) return;
        $("gameIdInput").value = preset.id;
        $("gameNameInput").value = preset.name;
        $("gameShortNameInput").value = preset.shortName;
        $("gameColorInput").value = preset.accentColor;
        $("gameDefaultRuleSelect").value = preset.defaultResetRuleId;
      });
    });

    // Game form submit
    $("gameForm").addEventListener("submit", async (e) => {
      e.preventDefault();
      const errEl = $("gameError");
      errEl.classList.add("hidden");

      const name = $("gameNameInput").value.trim();
      const shortName = $("gameShortNameInput").value.trim() || name.slice(0, 12);
      const id = $("gameIdInput").value.trim() || undefined;

      try {
        const data = await apiRequest("/games", {
          method: "POST",
          body: {
            id,
            name,
            shortName,
            accentColor: $("gameColorInput").value || "#7DD3FC",
            defaultResetRuleId: $("gameDefaultRuleSelect").value || null,
            sortOrder: state.games.length,
          },
        });
        if (data.game) {
          state.selectedGameId = data.game.id;
        }
        closeModal("gameModal");
        await loadBootstrap(true);
        showToast(`Added ${name}`);
      } catch (err) {
        if (err.message !== "unauthorized") {
          errEl.textContent = err.message;
          errEl.classList.remove("hidden");
        }
      }
    });

    // Tick only the "Next reset in ..." header every second (individual cards stay calm)
    setInterval(() => {
      if (state.soonestResetMs !== null) {
        updateNextResetBadge();
      }
    }, 1_000);

    // Refresh item countdown badges once per minute (does not disturb open modals)
    setInterval(() => {
      if (state.games.length || state.items.length) {
        renderAll();
      }
    }, 60_000);

    // Refresh when tab returns to foreground
    document.addEventListener("visibilitychange", () => {
      if (!document.hidden && getToken()) {
        loadBootstrap(true);
      }
    });
  }

  function registerSw() {
    if ("serviceWorker" in navigator) {
      navigator.serviceWorker.register("./sw.js").catch(() => {});
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    wireEvents();
    registerSw();
    loadBootstrap(false);
  });
})();
