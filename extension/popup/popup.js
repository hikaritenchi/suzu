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

function renderStatus(data) {
  if (!data) return;

  $("phaseLabel").textContent = phaseDescription(data.windowInfo);
  if (data.checkinUrl) {
    $("openCheckinLink").href = data.checkinUrl;
  }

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

  // Today's check-in state
  const cycle = data.lastCycle;
  const detailEl = $("detailMessage");
  detailEl.classList.remove("danger");

  if (!data.configured) {
    setDotValue($("checkinStatus"), "", "Setup required");
    detailEl.textContent = "Expand Server Connection below and enter your Suzu Server URL and SUZU_TOKEN.";
    detailEl.classList.remove("hidden");
  } else if (data.serverError) {
    setDotValue($("checkinStatus"), "danger", "Disconnected");
    detailEl.textContent = data.serverError;
    detailEl.classList.add("danger");
    detailEl.classList.remove("hidden");
  } else if (!cycle) {
    setDotValue($("checkinStatus"), "frost", "Ready");
    detailEl.classList.add("hidden");
  } else {
    if (cycle.status === "ok") {
      setDotValue($("checkinStatus"), "ok", "Completed ✓");
    } else if (cycle.status === "quiet_buffer") {
      setDotValue($("checkinStatus"), "frost", "Quiet buffer");
    } else if (cycle.status === "alert" || cycle.status === "server_error") {
      setDotValue($("checkinStatus"), "danger", "Needs attention");
      detailEl.classList.add("danger");
    } else if (cycle.status === "needs_login") {
      setDotValue($("checkinStatus"), "warn", "Sign in to HoYoLAB");
    } else {
      setDotValue($("checkinStatus"), "frost", "Idle");
    }

    if (cycle.message) {
      detailEl.textContent = cycle.message;
      detailEl.classList.remove("hidden");
    } else {
      detailEl.classList.add("hidden");
    }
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
}

async function refreshStatus() {
  const resp = await chrome.runtime.sendMessage({ type: "getStatus" });
  renderStatus(resp);
}

function setBusy(busy) {
  $("claimBtn").disabled = busy;
  $("syncCookiesBtn").disabled = busy;
  $("saveConfigBtn").disabled = busy;
}

$("claimBtn").addEventListener("click", async () => {
  setBusy(true);
  showFeedback("Checking HoYoLAB…");
  try {
    const resp = await chrome.runtime.sendMessage({ type: "claimNow" });
    const msg = (resp && resp.cycle && resp.cycle.message) || "Check-in complete.";
    const isErr = resp && resp.cycle && ["alert", "server_error"].includes(resp.cycle.status);
    showFeedback(msg, isErr);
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
