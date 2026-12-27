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

## 2. `event_discovery.py` (Active in v1.1 — Local Ollama Event & Code Discovery)

- Polls official HoYoLAB news feeds (Petit Planet `gids=10`, Genshin `2`, HSR `6`, ZZZ `8`) and *Final Fantasy XIV* Lodestone Topics for whichever active games exist in your Suzu database.
- Caches processed post IDs outside Git at `%LOCALAPPDATA%\Suzu\discovery_seen.json`, so your local Ollama model (`gemma4:12b` by default) only analyzes newly published announcements.
- Extracts only literal printed promo codes (verified verbatim against post text, with auto-filled direct redeem URLs) and actionable playable time-limited reward events (skipping gacha banners, trials, paid passes, and social media sweepstakes).
- Upserts discovered items with `source="auto"` via non-destructive `POST /api/import`, formatting `startsAtUtc` and `endsAtUtc` strictly as `%Y-%m-%dT%H:%M:%SZ`.

```powershell
cd server
.\.venv\Scripts\python.exe -m unittest discover -s tests
powershell -ExecutionPolicy Bypass -File .\install_discovery_task.ps1
```

Logs rotate automatically in `server/logs/event_discovery.log` without ever logging tokens.

## 3. `hoyolab_notes.py` (Active in v1.1 — Real-Time Notes Stamina & Daily Sync)

- Polls HoYoLAB Battle Chronicle Real-Time Notes every 20 minutes (and on-demand via `POST /api/integrations/hoyolab/sync-notes`, throttled with a 60s cooldown) for active **Genshin Impact**, **Honkai: Star Rail**, and **Zenless Zone Zero** games using the synced HoYoLAB cookie.
- Updates live subtitles directly on your existing task cards (Original Resin / Trailblaze Power / Battery Charge + time to full, Realm Currency, Expeditions/Assignments, Parametric Transformer, Weekly Bosses) and advances completion upwards without ever unchecking manual checkmarks.

```powershell
cd server
powershell -ExecutionPolicy Bypass -File .\install_notes_task.ps1
```

Logs rotate automatically in `server/logs/hoyolab_notes.log` without ever logging UIDs, cookies, or tokens.
