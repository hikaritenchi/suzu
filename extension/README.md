# Suzu Chrome Extension (Manifest V3)

Companion browser extension for [Suzu](../README.md) that claims HoYoLAB daily check-ins directly from your live Chrome session, silently syncs fresh allowlisted backup cookies to your Suzu server for its 3-hour pre-deadline fallback worker, and tracks read-only Twitch Drops watch/claim progress.

## Daily Check-In Timeline (`00:00 UTC+8`)

1. **`00:00 – 00:30 UTC+8` (Quiet Buffer):** Automatic check-in waits 30 minutes after daily reset plus `1–9m` random jitter (manual **Claim Now** works anytime).
2. **`00:30 – 21:00 UTC+8` (Primary Browser Window):** Checks `GET /api/bootstrap` first (`0` HoYoLAB calls if already completed), claims *Petit Planet* (`act_id=e202611201450041`, `x-rpc-signgame: hyg`) — plus Genshin, HSR, or ZZZ if matching items exist — verifies via follow-up `GET /info`, and marks the task complete in Suzu.
3. **`21:00 – 24:00 UTC+8` (Server Fallback):** If Chrome was closed all day, your Suzu server's `hoyolab_checkin.py` worker rescues the check-in using the backup cookies synced automatically via `POST /api/integrations/hoyolab/cookie`.

## Twitch Drops Progress Sync (Read-Only)

1. Matches active `one_time` Twitch Drops stream-watching events in Suzu (*Petit Planet*, *Genshin Impact*, *Honkai: Star Rail*, *Zenless Zone Zero*), skipping account-link items and manually completed `1/1` items.
2. Uses Chrome's existing `twitch.tv` session with read-only Twitch GQL queries (`Inventory`, `ViewerDropsDashboard`, `DropCampaignDetails`) plus a lightweight passive observer on `https://www.twitch.tv/*` to refresh while watching or right after clicking **Claim** in `/drops/inventory`. Never auto-claims drops and silently skips if Chrome isn't signed into Twitch.
3. Updates Suzu via `PATCH /api/items/{id}` with live watch minutes, tier counts (`progressCount`/`targetCount`), and smart `externalUrl` routing (switching to `https://www.twitch.tv/drops/inventory` whenever a drop is ready to claim, then back to the game's Twitch category URL).

## Loading Unpacked in Chrome

1. Open `chrome://extensions`, enable **Developer mode**, and click **Load unpacked**.
2. Select this `extension/` folder.
3. Click the **Suzu** silver bell toolbar icon, expand **Server Connection**, enter your Suzu Server URL (for example `https://your-host.ts.net/suzu`) and `SUZU_TOKEN`, and click **Save & Connect**.
4. Make sure you are signed into `https://www.hoyolab.com/` in Chrome; the extension will sync allowlisted cookies (`ltoken_v2`, `ltuid_v2`, `DEVICEFP`, `_MHYUUID`, etc.) automatically without overwriting the server backup from any secondary PC that isn't logged in.
