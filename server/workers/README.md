# Suzu v1.1 Background Workers

Scheduled Python workers running alongside the Suzu FastAPI server (`http://127.0.0.1:8787`).

## 1. `hoyolab_checkin.py` (Active in v1.1 — 3-Hour Deadline Fallback)

Works together with the desktop Chrome extension (`extension/`):

1. **Post-reset quiet buffer (`00:00 – 00:30 UTC+8`):** Neither the Chrome extension's automatic check nor this worker auto-claims during the first 30 minutes after daily reset.
2. **Primary browser window (`00:30 – 21:00 UTC+8`):** The Chrome extension claims directly from your real browser session and keeps the server's write-only backup cookie synced via `POST /api/integrations/hoyolab/cookie` (stored outside Git at `%LOCALAPPDATA%\Suzu\hoyolab_cookie.json`).
3. **Final 3-hour rescue window (`21:00 – 24:00 UTC+8`):** If `pp-hoyolab-checkin` (`act_id=e202611201450041`, `x-rpc-signgame: hyg`) is still incomplete with `<= 3 hours` left before reset, `hoyolab_checkin.py` claims automatically and marks it complete in Suzu.
4. **Safe CAPTCHA / Expiry Alerts:** Never attempts to solve or bypass any CAPTCHA; records `needs_reauth` or `captcha_blocked` in `automationStatus` so the PWA, Flutter app, and Android widget alert visibly with a direct **`Open ↗`** link.

### Running & Scheduling

```powershell
cd server
.\.venv\Scripts\python.exe -m unittest discover -s tests
powershell -ExecutionPolicy Bypass -File .\install_checkin_task.ps1
```

Logs rotate automatically in `server/logs/hoyolab_checkin.log` without ever logging cookie or token values.

## 2. `event_discovery.py` (Planned)

- Periodically polls official HoYoLAB / *Final Fantasy XIV* Lodestone notices and uses a local LLM to extract time-limited events, promo codes, start times, and deadlines.
- Upserts discovered items with `source="auto"` via `POST /api/import` (non-destructive partial LWW upsert), formatting timestamps strictly as `%Y-%m-%dT%H:%M:%SZ` and populating `startsAtUtc` for pre-announced events.
