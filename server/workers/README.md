# Suzu v1.1 Background Workers

Scheduled Python workers running alongside the Suzu FastAPI server (`http://127.0.0.1:8787`).

## 1. `hoyolab_checkin.py` (Active in v1.1)

Claims HoYoLAB daily check-in rewards automatically (verified for *Petit Planet* `act_id=e202611201450041` / `x-rpc-signgame: hyg`, and pre-wired for Genshin, HSR, and ZZZ if matching check-in items exist) and updates Suzu via the local REST API:

1. **Success / Already Signed:** Calls `POST /api/items/{id}/action` (`{"action": "complete"}`) and clears `automationStatus` via `PATCH`.
2. **Expired Cookies (`retcode == -100`):** Sets `automationStatus.state = "needs_reauth"` so the PWA, Flutter app banner, and Android home-screen widget alert immediately.
3. **CAPTCHA / Risk Block:** Never attempts to solve or bypass CAPTCHAs; verifies `is_sign` after `POST /sign` and sets `automationStatus.state = "captcha_blocked"` so you can tap **`Open ↗`** to complete check-in manually in the browser.

### Setup on Server

1. Open `server/.env` in a text editor and set either `HOYOLAB_COOKIE` (copied from your browser's `hoyolab.com` Cookie header) **or** individual `HOYOLAB_LTUID_V2`, `HOYOLAB_LTOKEN_V2`, and (if present) `HOYOLAB_LTMID_V2` values.
2. Run unit tests:
   ```powershell
   cd server
   .\.venv\Scripts\python.exe -m unittest discover -s tests
   ```
3. Register the daily scheduled task (fires at `00:07 UTC+8` local equivalent + at logon) and run an initial check:
   ```powershell
   .\install_checkin_task.ps1
   ```
4. Logs rotate automatically in `server/logs/hoyolab_checkin.log` (never logging cookie or token values).

## 2. `event_discovery.py` (Planned)

- Periodically polls official HoYoLAB / *Final Fantasy XIV* Lodestone notices and uses a local LLM to extract time-limited events, promo codes, start times, and deadlines.
- Upserts discovered items with `source="auto"` via `POST /api/import` (non-destructive partial LWW upsert), formatting timestamps strictly as `%Y-%m-%dT%H:%M:%SZ` and populating `startsAtUtc` for pre-announced events.
