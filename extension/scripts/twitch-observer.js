"use strict";

// Read-only passive observer for twitch.tv: notifies the background service
// worker when the user visits Twitch, watches streams, or clicks inside
// /drops/inventory so Suzu stays up to date without ever modifying the page
// or auto-claiming drops.
(() => {
  const HEARTBEAT_MS = 120_000;
  const INVENTORY_CLICK_DELAY_MS = 2_500;
  let clickTimer = null;

  function notify(reason, force = false) {
    try {
      if (!chrome || !chrome.runtime || !chrome.runtime.id) return;
      const promise = chrome.runtime.sendMessage({
        type: "twitchActivity",
        reason,
        force,
      });
      if (promise && typeof promise.catch === "function") {
        promise.catch(() => {});
      }
    } catch (_) {
      // Ignore extension reload / invalidated context errors.
    }
  }

  notify("visit", false);

  setInterval(() => {
    if (!document.hidden) {
      notify("watch_heartbeat", false);
    }
  }, HEARTBEAT_MS);

  document.addEventListener(
    "visibilitychange",
    () => {
      if (!document.hidden) {
        notify("visible", false);
      }
    },
    { passive: true }
  );

  document.addEventListener(
    "click",
    (evt) => {
      if (!location.pathname.startsWith("/drops/inventory")) return;
      const target = evt.target;
      if (!target || typeof target.closest !== "function") return;
      if (!target.closest("button")) return;
      if (clickTimer) {
        clearTimeout(clickTimer);
      }
      clickTimer = setTimeout(() => {
        clickTimer = null;
        notify("inventory_click", true);
      }, INVENTORY_CLICK_DELAY_MS);
    },
    { capture: true, passive: true }
  );
})();
