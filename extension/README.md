# Suzu Chrome Extension (Manifest V3)

Companion browser extension for [Suzu](../README.md) that claims HoYoLAB daily check-ins directly from your live Chrome session and silently syncs fresh allowlisted backup cookies to your Suzu server for its 3-hour pre-deadline fallback worker.

## Daily Check-In Timeline (`00:00 UTC+8`)

1. **`00:00 – 00:30 UTC+8` (Quiet Buffer):** Automatic check-in waits 30 minutes after daily reset plus `1–9m` random jitter (manual **Claim Now** works anytime).
2. **`00:30 – 21:00 UTC+8` (Primary Browser Window):** Checks `GET /api/bootstrap` first (`0` HoYoLAB calls if already completed), claims *Petit Planet* (`act_id=e202611201450041`, `x-rpc-signgame: hyg`) — plus Genshin, HSR, or ZZZ if matching items exist — verifies via follow-up `GET /info`, and marks the task complete in Suzu.
3. **`21:00 – 24:00 UTC+8` (Server Fallback):** If Chrome was closed all day, your Suzu server's `hoyolab_checkin.py` worker rescues the check-in using the backup cookies synced automatically via `POST /api/integrations/hoyolab/cookie`.

## Loading Unpacked in Chrome

1. Open `chrome://extensions`, enable **Developer mode**, and click **Load unpacked**.
2. Select this `extension/` folder.
3. Click the **Suzu** silver bell toolbar icon, expand **Server Connection**, enter your Suzu Server URL (for example `https://your-host.ts.net/suzu`) and `SUZU_TOKEN`, and click **Save & Connect**.
4. Make sure you are signed into `https://www.hoyolab.com/` in Chrome; the extension will sync allowlisted cookies (`ltoken_v2`, `ltuid_v2`, `DEVICEFP`, `_MHYUUID`, etc.) automatically without overwriting the server backup from any secondary PC that isn't logged in.
