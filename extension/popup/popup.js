"use strict";

const $ = (id) => document.getElementById(id);

function setDotValue(el, dotClass, text) {
  el.textContent = "";
  const dot = document.createElement("span");
  dot.className = `dot ${dotClass || ""}`.trim();
  el.appendChild(dot);
  el.appendChild(document.createTextNode(text));
}

function showFeedback(text, isError = false) {
  const el = $("feedback");
  if (!text) {
    el.classList.add("hidden");
    return;
  }
  el.textContent = text;
  el.classList.toggle("error", Boolean(isError));
  el.classList.remove("hidden");
}

function formatLocalTime(isoOrMs) {
  if (!isoOrMs) return "";
  const d = new Date(isoOrMs);
  if (Number.isNaN(d.getTime())) return "";
  return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
}

function phaseDescription(windowInfo) {
  if (!windowInfo) return "HoYoLAB Check-In & Sync";
  if (windowInfo.phase === "quiet_buffer") {
    return "00:00–00:30 UTC+8 quiet buffer";
  }
  if (windowInfo.phase === "server_fallback_window") {
    return "Final 3h window (server fallback active)";
  }
  return "Primary browser check-in window";
}

function outcomeStyle(outcome) {
  if (["signed", "already_signed_remote", "already_completed"].includes(outcome)) {
    return "ok";
  }
  if (["captcha_blocked", "error"].includes(outcome)) {
    return "danger";
  }
  if (["needs_reauth", "browser_not_logged_in", "pending"].includes(outcome)) {
    return "warn";
  }
  return "frost";
}

function renderGamesList(games) {
  const listEl = $("gamesList");
  listEl.textContent = "";
  if (!games || games.length === 0) {
    listEl.classList.add("hidden");
    return;
  }
  listEl.classList.remove("hidden");

  for (const g of games) {
    const cls = outcomeStyle(g.outcome);
    const row = document.createElement("div");
    row.className = cls === "danger" ? "game-row danger" : "game-row";

    const left = document.createElement("div");
    left.className = "game-left";
    const dot = document.createElement("span");
    dot.className = `dot ${cls}`;
    const name = document.createElement("span");
    name.className = "game-name";
    name.textContent = g.shortLabel || g.label || g.itemId;
    left.appendChild(dot);
    left.appendChild(name);

    const right = document.createElement("div");
    right.className = "game-right";
    const msg = document.createElement("span");
    msg.className = `game-msg ${cls}`;
    msg.textContent = g.message || g.outcome;
    msg.title = g.message || g.outcome;
    right.appendChild(msg);

    if (g.webUrl) {
      const link = document.createElement("a");
      link.className = "game-link";
      link.href = g.webUrl;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      link.textContent = "↗";
      link.title = `Open ${g.label || g.shortLabel} check-in`;
      right.appendChild(link);
    }

    row.appendChild(left);
    row.appendChild(right);
    listEl.appendChild(row);
  }
}

function renderDropsList(drops) {
  const listEl = $("dropsList");
  listEl.textContent = "";
  if (!drops || drops.length === 0) {
    listEl.classList.add("hidden");
    return;
  }
  listEl.classList.remove("hidden");

  const header = document.createElement("div");
  header.className = "drops-header";
  const title = document.createElement("span");
  title.className = "drops-title";
  title.textContent = "Twitch Drops";
  const tag = document.createElement("span");
  tag.className = "drops-tag";
  tag.textContent = "Read-only";
  header.appendChild(title);
  header.appendChild(tag);
  listEl.appendChild(header);

  for (const d of drops) {
    const cls = d.completed ? "ok" : d.readyCount > 0 ? "warn" : "frost";
    const row = document.createElement("div");
    row.className = d.readyCount > 0 && !d.completed ? "game-row ready" : "game-row";

    const left = document.createElement("div");
    left.className = "game-left";
    const dot = document.createElement("span");
    dot.className = `dot ${cls}`;
    const name = document.createElement("span");
    name.className = "game-name";
    name.textContent = d.shortLabel || d.label || d.itemId;
    left.appendChild(dot);
    left.appendChild(name);

    const right = document.createElement("div");
    right.className = "game-right";
    const msg = document.createElement("span");
    msg.className = `game-msg ${cls}`;
    msg.textContent = d.compactMsg || d.subtitle || `${d.progressCount}/${d.targetCount}`;
    msg.title = d.subtitle || d.compactMsg || d.title || "";
    right.appendChild(msg);

    if (d.externalUrl) {
      const link = document.createElement("a");
      link.className = "game-link";
      link.href = d.externalUrl;
      link.target = "_blank";
      link.rel = "noopener noreferrer";
      link.textContent = d.readyCount > 0 && !d.completed ? "Claim ↗" : "↗";
      link.title =
        d.readyCount > 0 && !d.completed
          ? "Open Twitch Drops Inventory to claim"
          : `Watch ${d.label || d.shortLabel} on Twitch`;
      right.appendChild(link);
    }

    row.appendChild(left);
    row.appendChild(right);
    listEl.appendChild(row);
  }
}

function renderStatus(data) {
  if (!data) return;

  $("phaseLabel").textContent = phaseDescription(data.windowInfo);

  // Chrome HoYoLAB cookie state
  if (data.browserCookie && data.browserCookie.loggedIn) {
    const hint = data.browserCookie.accountHint
      ? ` (${data.browserCookie.accountHint})`
      : "";
    setDotValue($("browserStatus"), "ok", `Signed in${hint}`);
  } else {
    setDotValue($("browserStatus"), "warn", "Not signed in");
  }

  // Server backup cookie state
  if (!data.configured) {
    setDotValue($("serverCookieStatus"), "", "Not configured");
  } else if (data.serverError) {
    setDotValue($("serverCookieStatus"), "danger", "Server error");
  } else if (data.serverCookieStatus && data.serverCookieStatus.configured) {
    const hint = data.serverCookieStatus.accountHint
      ? ` (${data.serverCookieStatus.accountHint})`
      : "";
    const time = formatLocalTime(data.serverCookieStatus.updatedAtUtc);
    setDotValue(
      $("serverCookieStatus"),
      "ok",
      time ? `Synced ${time}${hint}` : `Synced${hint}`
    );
  } else {
    setDotValue($("serverCookieStatus"), "warn", "Not synced yet");
  }

  // Chrome Twitch session state (optional, read-only)
  if (data.twitchAuth && data.twitchAuth.loggedIn) {
    const hint =
      data.twitchAuth.accountHint && data.twitchAuth.accountHint !== "signed in"
        ? ` (${data.twitchAuth.accountHint})`
        : "";
    setDotValue($("twitchStatus"), "ok", `Signed in${hint}`);
  } else {
    setDotValue($("twitchStatus"), "", "Not signed in");
  }

  // Per-game rows & summary pill
  const games =
    Array.isArray(data.liveGames) && data.liveGames.length > 0
      ? data.liveGames
      : (data.lastCycle && data.lastCycle.results) || [];
  renderGamesList(games);
  renderDropsList(Array.isArray(data.liveDrops) ? data.liveDrops : []);

  const pill = $("overallPill");
  pill.className = "summary-pill";
  const detailEl = $("detailMessage");
  detailEl.classList.remove("danger");

  if (!data.configured) {
    pill.textContent = "Setup";
    detailEl.textContent =
      "Expand Server Connection below and enter your Suzu Server URL and SUZU_TOKEN.";
    detailEl.classList.remove("hidden");
  } else if (data.serverError) {
    pill.textContent = "Offline";
    pill.classList.add("danger");
    detailEl.textContent = data.serverError;
    detailEl.classList.add("danger");
    detailEl.classList.remove("hidden");
  } else if (games.length > 0) {
    const doneCount = games.filter((g) => outcomeStyle(g.outcome) === "ok").length;
    const hasDanger = games.some((g) => outcomeStyle(g.outcome) === "danger");
    pill.textContent = `${doneCount}/${games.length} claimed`;
    if (hasDanger) {
      pill.classList.add("danger");
    } else if (doneCount === games.length) {
      pill.classList.add("ok");
    } else {
      pill.classList.add("warn");
    }
    if (data.lastCycle && data.lastCycle.status === "quiet_buffer" && data.lastCycle.message) {
      detailEl.textContent = data.lastCycle.message;
      detailEl.classList.remove("hidden");
    } else {
      detailEl.classList.add("hidden");
    }
  } else {
    pill.textContent = "Ready";
    detailEl.classList.add("hidden");
  }

  // Server connection details panel
  if (data.serverUrl && !$("serverUrlInput").value) {
    $("serverUrlInput").value = data.serverUrl;
  }
  if (data.hasToken) {
    $("apiTokenInput").placeholder = "Saved (paste new token to replace)";
  }

  const badge = $("connBadge");
  if (data.configured && !data.serverError) {
    badge.textContent = "Connected";
    badge.classList.add("ok");
  } else {
    badge.textContent = data.serverError ? "Error" : "Setup";
    badge.classList.remove("ok");
    $("settingsPanel").open = true;
  }

  $("claimBtn").disabled = !data.configured;
  $("syncCookiesBtn").disabled = !data.configured;
  $("syncNotesBtn").disabled = !data.configured;
}

async function refreshStatus() {
  const resp = await chrome.runtime.sendMessage({ type: "getStatus" });
  renderStatus(resp);
}

function setBusy(busy) {
  $("claimBtn").disabled = busy;
  $("syncCookiesBtn").disabled = busy;
  $("syncNotesBtn").disabled = busy;
  $("saveConfigBtn").disabled = busy;
}

$("claimBtn").addEventListener("click", async () => {
  setBusy(true);
  showFeedback("Checking HoYoLAB games & Twitch Drops…");
  try {
    const resp = await chrome.runtime.sendMessage({ type: "claimNow" });
    const cycle = (resp && resp.cycle) || {};
    const results = cycle.results || [];
    const dropsSync = cycle.dropsSync || null;
    const claimed = results.filter((r) => r.outcome === "signed").map((r) => r.shortLabel || r.label);
    const alerts = results.filter((r) => ["captcha_blocked", "error"].includes(r.outcome));
    let msg;
    if (claimed.length > 0) {
      msg = `Claimed: ${claimed.join(", ")}!`;
    } else if (alerts.length > 0) {
      msg = alerts.map((a) => `${a.shortLabel || a.label}: ${a.message}`).join(" • ");
    } else {
      msg = cycle.message || "All active games checked.";
    }
    if (dropsSync && dropsSync.updatedCount > 0) {
      const dropsSuffix = `${dropsSync.updatedCount} Twitch Drops event${dropsSync.updatedCount === 1 ? "" : "s"} synced`;
      msg = msg ? `${msg} • ${dropsSuffix}` : dropsSuffix;
    }
    showFeedback(msg, alerts.length > 0);
  } catch (err) {
    showFeedback(err.message || String(err), true);
  } finally {
    setBusy(false);
    await refreshStatus();
  }
});

$("syncCookiesBtn").addEventListener("click", async () => {
  setBusy(true);
  showFeedback("Syncing HoYoLAB cookies to server…");
  try {
    const resp = await chrome.runtime.sendMessage({ type: "syncCookiesNow" });
    if (resp && resp.ok) {
      const hint =
        resp.result && resp.result.status && resp.result.status.accountHint
          ? ` (${resp.result.status.accountHint})`
          : "";
      showFeedback(`Backup cookies synced to server${hint}.`);
    } else {
      const reason =
        (resp && resp.error) ||
        (resp && resp.result && resp.result.reason === "browser_not_logged_in"
          ? "Sign into hoyolab.com in Chrome first."
          : "Cookie sync skipped.");
      showFeedback(reason, true);
    }
  } catch (err) {
    showFeedback(err.message || String(err), true);
  } finally {
    setBusy(false);
    await refreshStatus();
  }
});

$("syncNotesBtn").addEventListener("click", async () => {
  setBusy(true);
  showFeedback("Refreshing HoYoLAB Real-Time Notes…");
  try {
    const resp = await chrome.runtime.sendMessage({ type: "syncNotesNow" });
    if (resp && resp.ok) {
      const r = resp.result || {};
      if (r.skipped && r.reason === "cooldown") {
        showFeedback("Notes refreshed recently (60s cooldown active).");
      } else if (r.updated !== undefined) {
        showFeedback(`Real-Time Notes synced (${r.updated} updated).`);
      } else {
        showFeedback("Real-Time Notes refresh triggered!");
      }
    } else {
      showFeedback((resp && resp.error) || "Notes refresh failed.", true);
    }
  } catch (err) {
    showFeedback(err.message || String(err), true);
  } finally {
    setBusy(false);
    await refreshStatus();
  }
});

$("toggleTokenBtn").addEventListener("click", () => {
  const input = $("apiTokenInput");
  const showing = input.type === "text";
  input.type = showing ? "password" : "text";
  $("toggleTokenBtn").textContent = showing ? "Show" : "Hide";
});

$("configForm").addEventListener("submit", async (evt) => {
  evt.preventDefault();
  setBusy(true);
  showFeedback("Connecting to Suzu server…");
  try {
    const resp = await chrome.runtime.sendMessage({
      type: "saveConfig",
      serverUrl: $("serverUrlInput").value,
      apiToken: $("apiTokenInput").value,
    });
    if (resp && resp.ok) {
      $("apiTokenInput").value = "";
      $("settingsPanel").open = false;
      showFeedback("Connected & synced!");
    } else {
      showFeedback((resp && resp.error) || "Connection failed.", true);
    }
  } catch (err) {
    showFeedback(err.message || String(err), true);
  } finally {
    setBusy(false);
    await refreshStatus();
  }
});

refreshStatus();
