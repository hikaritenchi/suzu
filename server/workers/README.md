# Suzu v1.1 Background Workers (Reserved Hooks)

This directory is reserved for v1.1 scheduled Python jobs running alongside the Suzu FastAPI server (`http://127.0.0.1:8787`).

## Planned Workers (Do Not Enable Until v1.1)

1. **`hoyolab_checkin.py`**
   - Uses stored HoYoLAB `ltuid_v2` / `ltoken_v2` cookies to claim *Petit Planet* daily check-in rewards automatically.
   - On success, calls `POST /api/items/pp-hoyolab-checkin/action` with `{"action": "complete"}` for the current `hoyolab-daily` (`00:00 UTC+8`) window and clears `automationStatus`.
   - On auth expiry or CAPTCHA block, updates `pp-hoyolab-checkin` via `PATCH /api/items/pp-hoyolab-checkin` with:
     ```json
     {
       "automationStatus": {
         "state": "needs_reauth",
         "message": "HoYoLAB session expired — refresh cookies on the Suzu server"
       }
     }
     ```
     (or `"state": "captcha_blocked"`), so the PWA and Android home-screen widget alert the user visibly.

2. **`event_discovery.py`**
   - Periodically polls official HoYoLAB / *Final Fantasy XIV* Lodestone notices and uses a local LLM to extract time-limited events, promo codes, start times, and deadlines.
   - Upserts discovered items with `source="auto"` via `POST /api/import` (non-destructive partial LWW upsert).
   - **Timestamp & Upcoming Event Rules:**
     - Always format `startsAtUtc`, `endsAtUtc`, and `updatedAtUtc` strictly as `%Y-%m-%dT%H:%M:%SZ`.
     - Always populate `startsAtUtc` whenever scraping an event announcement ahead of its start time so the Android home-screen widget hides pre-announced events until live and the Flutter app & PWA display them cleanly with an `UPCOMING • Starts in ...` badge.
