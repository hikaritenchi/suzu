# Suzu Wire Specification (v1)

**Suzu** (`suzu` — chime bell with moon & snow motif) is a self-hosted multi-game event and daily/weekly reset tracker (FastAPI + SQLite + Vanilla JS PWA behind Tailscale Funnel or an HTTPS reverse proxy) with a native Flutter Android app and interactive home-screen widget.

This document is the shared wire contract across:
1. `server/` — Python FastAPI + SQLite backend
2. `server/public/` — Zero-build Vanilla JS PWA served by the backend
3. `mobile/` — Flutter Android app
4. `SuzuWidgetProvider` — Native Kotlin Android `AppWidgetProvider` + `RemoteViewsService`

---

## 1. Base URL, Routing & Authentication

1. **Configurable Base URL:**
   - Clients accept any base URL (for example `https://your-host.ts.net/suzu` or `https://your-host.ts.net:8443`), stripping trailing slashes before appending `/api/...`.
   - The PWA MUST use strictly relative paths (`./api/...`, `./manifest.webmanifest`, `./sw.js`, `start_url: "./"`, `scope: "./"`) so it works identically whether mounted on a subpath (`/suzu/`) or root (`:8443/`).
   - `server/` should mount API routes at `/api/*` (and tolerate `/suzu/api/*` if a reverse proxy forwards unstripped paths) while serving `server/public/` static assets at `/` (and `/suzu/`).

2. **Authentication:**
   - `GET /api/health` is **unauthenticated** (returns no private task data).
   - Every other `/api/*` route requires a bearer token matching `SUZU_TOKEN` from `server/.env`:
     - Header `Authorization: Bearer <SUZU_TOKEN>` (primary), OR
     - Header `X-Suzu-Token: <SUZU_TOKEN>` (accepted fallback).
   - Missing or invalid tokens MUST return `HTTP 401` with JSON:
     ```json
     { "error": "unauthorized" }
     ```

---

## 2. Data Models

All timestamps are ISO-8601 UTC strings ending in `Z` (e.g. `"2026-12-26T05:30:00Z"`).

### 2.1 `Game`
```json
{
  "id": "petit-planet",
  "name": "Petit Planet",
  "shortName": "Petit",
  "accentColor": "#7DD3FC",
  "defaultResetRuleId": "petit-na-daily",
  "sortOrder": 0,
  "archived": false
}
```

### 2.2 `ResetRule`
Game servers (HoYoverse NA `UTC-5`, HoYoLAB `UTC+8`, FFXIV `UTC`) use **fixed UTC offsets** and do **not** shift with US Daylight Saving Time. Reset rules therefore store integer `utcOffsetMinutes` rather than DST-shifting IANA timezones.

```json
{
  "id": "petit-na-daily",
  "name": "Petit Planet NA (06:00 UTC-5)",
  "cadence": "daily",
  "utcOffsetMinutes": -300,
  "resetHour": 6,
  "resetMinute": 0,
  "resetWeekday": null
}
```
- `cadence`: `"daily"` | `"weekly"`
- `utcOffsetMinutes`: integer minutes from UTC (`-300` = `UTC-5`, `480` = `UTC+8`, `0` = `UTC`)
- `resetHour`: `0..23`
- `resetMinute`: `0..59`
- `resetWeekday`: ISO weekday `1..7` (`1` = Monday, `2` = Tuesday, ..., `7` = Sunday) when `cadence == "weekly"`; `null` when `cadence == "daily"`.

### 2.3 Deterministic Reset Window Algorithm
Given `nowUtc` and a `ResetRule`, Python, JS, Dart, and Kotlin MUST compute `[windowStartUtc, nextResetUtc)` identically without cron jobs:

1. `shiftedNow = nowUtc + Duration(minutes = utcOffsetMinutes)`
2. If `cadence == "daily"`:
   - `anchor = UTC(shiftedNow.year, shiftedNow.month, shiftedNow.day, resetHour, resetMinute, 0)`
   - `windowStartShifted = (shiftedNow < anchor) ? (anchor - 1 day) : anchor`
   - `windowEndShifted = windowStartShifted + 1 day`
3. If `cadence == "weekly"`:
   - `weekday = resetWeekday ?? 1` (ISO `1..7`, Monday = `1`)
   - `daysSince = (shiftedNow.isoWeekday - weekday + 7) % 7`
   - `candidateDay = UTC(shiftedNow.year, shiftedNow.month, shiftedNow.day, 0, 0, 0) - daysSince days`
   - `anchor = candidateDay + resetHour hours + resetMinute minutes`
   - `windowStartShifted = (shiftedNow < anchor) ? (anchor - 7 days) : anchor`
   - `windowEndShifted = windowStartShifted + 7 days`
4. Convert back to real UTC:
   - `windowStartUtc = windowStartShifted - Duration(minutes = utcOffsetMinutes)`
   - `nextResetUtc = windowEndShifted - Duration(minutes = utcOffsetMinutes)`

### 2.4 `Item` (Unified Routine Tasks & Time-Limited Events)
```json
{
  "id": "pp-code-pepxmas1225",
  "gameId": "petit-planet",
  "kind": "event",
  "eventMode": "one_time",
  "title": "Redeem Holiday Code: PEPXMAS1225",
  "subtitle": "Lucasprouts & Green Sparklers",
  "promoCode": "PEPXMAS1225",
  "externalUrl": "https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225",
  "resetRuleId": null,
  "targetCount": 1,
  "progressCount": 0,
  "progressUpdatedAtUtc": null,
  "startsAtUtc": null,
  "endsAtUtc": "2027-01-01T10:59:59Z",
  "source": "seed",
  "automationStatus": null,
  "sortOrder": 0,
  "archived": false,
  "updatedAtUtc": "2026-12-26T05:00:00Z"
}
```

- `kind`: `"event"` | `"routine"`
  - `"event"` items are **pinned above routine dailies** on the Android widget, Flutter app, and PWA, sorted by soonest `endsAtUtc` (null `endsAtUtc` last, then `sortOrder`).
- `eventMode`:
  - `"one_time"` (for `kind == "event"`): stays completed permanently once `progressCount >= targetCount`.
  - `"daily_during_event"` (for `kind == "event"`): resets on `resetRuleId` each reset window while `nowUtc < endsAtUtc`, and also displays time remaining until `endsAtUtc`.
  - `null` (for `kind == "routine"`).
- `source`: `"seed"` | `"manual"` | `"yuki_auto"` | `"auto"` (reserved for v1.1 automated notice/code discovery).
- `automationStatus`: nullable object reserved for v1.1 background check-in workers:
  ```json
  {
    "state": "idle",
    "message": null,
    "lastRunAtUtc": null
  }
  ```
  (`state`: `"idle"` | `"ok"` | `"needs_reauth"` | `"captcha_blocked"` | `"error"`).

### 2.5 Effective Progress & Event Lifecycle Evaluation at `nowUtc`
1. **Visibility:**
   - Hidden from active views if `archived == true`.
   - For `kind == "event"`:
     - **Expired** if `endsAtUtc != null && nowUtc >= endsAtUtc` (hidden from active widget and active events banner).
     - **Upcoming** if `startsAtUtc != null && nowUtc < startsAtUtc` (hidden from the active Android home-screen widget until live; sorted below live active events with an `UPCOMING` badge in the app and PWA).
2. **Urgency Tier (for active events):**
   - `"critical"` if `endsAtUtc != null && (endsAtUtc - nowUtc) < 24 hours`
   - `"soon"` if `endsAtUtc != null && (endsAtUtc - nowUtc) < 72 hours`
   - `"normal"` otherwise
3. **Effective Count (`effectiveCount`):**
   - If `(kind == "event" && eventMode == "one_time")` or `resetRuleId == null`:
     `effectiveCount = progressCount`
   - Else (`kind == "routine"` or `eventMode == "daily_during_event"`):
     Compute `windowStartUtc` for `resetRuleId` at `nowUtc`.
     If `progressUpdatedAtUtc == null || progressUpdatedAtUtc < windowStartUtc`, `effectiveCount = 0`; else `effectiveCount = progressCount`.
4. **Completion:**
   - `isCompleted = effectiveCount >= targetCount` (where `targetCount >= 1`).

---

## 3. REST API Endpoints

### `GET /api/health` (No Auth)
```json
{
  "ok": true,
  "app": "suzu",
  "version": "1.0.0",
  "serverTimeUtc": "2026-12-26T05:30:00Z"
}
```

### `GET /api/bootstrap`
Returns the complete state snapshot:
```json
{
  "version": 1,
  "serverTimeUtc": "2026-12-26T05:30:00Z",
  "games": [],
  "resetRules": [],
  "items": []
}
```

### `POST /api/items/{id}/action` (and alias `POST /api/items/{id}/toggle`)
Request body (optional; defaults to `{"action": "toggle"}` if empty):
```json
{
  "action": "toggle"
}
```
Supported `action` values (evaluated against current `effectiveCount` at `serverNowUtc`):
- `"toggle"`:
  - If `targetCount <= 1`: sets `progressCount = 0` if `effectiveCount >= 1`, else `1`.
  - If `targetCount > 1`: sets `progressCount = 0` if `effectiveCount >= targetCount`, else `effectiveCount + 1`.
- `"increment"`: sets `progressCount = min(targetCount, effectiveCount + 1)`.
- `"complete"`: sets `progressCount = targetCount`.
- `"reset"`: sets `progressCount = 0`.

All actions set `progressUpdatedAtUtc = serverNowUtc` and `updatedAtUtc = serverNowUtc`.
Response:
```json
{
  "item": { "...": "..." },
  "serverTimeUtc": "2026-12-26T05:30:01Z"
}
```

### `POST /api/items`
Creates a new routine task or event. Generates slug/UUID `id` if omitted. Sets `updatedAtUtc = serverNowUtc`.
Response (`HTTP 201` or `200`):
```json
{
  "item": { "...": "..." }
}
```

### `PATCH /api/items/{id}`
Partial update of mutable item fields (`title`, `subtitle`, `promoCode`, `externalUrl`, `gameId`, `kind`, `eventMode`, `resetRuleId`, `targetCount`, `progressCount`, `progressUpdatedAtUtc`, `startsAtUtc`, `endsAtUtc`, `source`, `automationStatus`, `sortOrder`, `archived`). Sets `updatedAtUtc = serverNowUtc`.
Response:
```json
{
  "item": { "...": "..." }
}
```

### `DELETE /api/items/{id}`
Hard-deletes the item.
Response:
```json
{
  "deleted": true,
  "id": "pp-stardash"
}
```

### `POST /api/games` & `PATCH /api/games/{id}`
Creates or updates a `Game`.
Response:
```json
{
  "game": { "...": "..." }
}
```

### `POST /api/reset-rules`
Creates a custom `ResetRule`.
Response:
```json
{
  "resetRule": { "...": "..." }
}
```

### `POST /api/import`
Non-destructive partial bulk upsert of `{ "games": [...], "resetRules": [...], "items": [...] }` by `id` (never deletes omitted records; preserves existing DB items with strictly newer `updatedAtUtc`), used both for full local-preview pushes and flushing offline dirty items from mobile/widget clients. Returns the resulting full `GET /api/bootstrap` payload.

---

## 4. Starter Seed Data (First Boot)

Seeded identically on the backend when `suzu.db` is empty and in Flutter's local preview mode:

### 4.1 Starter `resetRules`
1. `petit-na-daily` — `"Petit Planet NA (06:00 UTC-5)"`, `daily`, `utcOffsetMinutes: -300`, `06:00`
2. `hoyolab-daily` — `"HoYoLAB Web (00:00 UTC+8)"`, `daily`, `utcOffsetMinutes: 480`, `00:00`
3. `hoyo-na-daily` — `"HoYo NA Daily (04:00 UTC-5)"`, `daily`, `utcOffsetMinutes: -300`, `04:00`
4. `hoyo-na-weekly` — `"HoYo NA Weekly (Mon 04:00 UTC-5)"`, `weekly`, `utcOffsetMinutes: -300`, `04:00`, `resetWeekday: 1`
5. `ffxiv-daily` — `"FFXIV Daily (15:00 UTC)"`, `daily`, `utcOffsetMinutes: 0`, `15:00`
6. `ffxiv-weekly` — `"FFXIV Weekly (Tue 08:00 UTC)"`, `weekly`, `utcOffsetMinutes: 0`, `08:00`, `resetWeekday: 2`

### 4.2 Starter `games`
1. `petit-planet` — `"Petit Planet"`, `shortName: "Petit"`, `accentColor: "#7DD3FC"`, `defaultResetRuleId: "petit-na-daily"`, `sortOrder: 0`

### 4.3 Starter `items`
**Pinned Events (`kind: "event"`):**
1. `pp-code-pepxmas1225` — `"Redeem Holiday Code: PEPXMAS1225"`, `eventMode: "one_time"`, `promoCode: "PEPXMAS1225"`, `externalUrl: "https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225"`, `subtitle: "Lucasprouts & Green Sparklers"`, `endsAtUtc: "2027-01-01T10:59:59Z"`, `sortOrder: 0`
2. `pp-event-snowfall` — `"Season of Snowfall (v1.0 Winter Event)"`, `eventMode: "daily_during_event"`, `resetRuleId: "petit-na-daily"`, `subtitle: "Luca Arbor winter tasks & Sea Whistles"`, `endsAtUtc: "2027-01-15T10:59:59Z"`, `sortOrder: 1`

**Petit Planet Dailies (`kind: "routine"`):**
1. `pp-hoyolab-checkin` — `"HoYoLAB Daily Check-In"`, `resetRuleId: "hoyolab-daily"`, `subtitle: "Lucasprouts & Dough (auto check-in)"`, `externalUrl: "https://act.hoyolab.com/planet/mx-community/signin/index.html?lang=en-us#/pages/index?act_id=e202611201450041"`, `targetCount: 1`, `sortOrder: 10`
2. `pp-puffpost-mail` — `"Claim PuffPost Mail & Login Events"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 20`
3. `pp-daily-footprints` — `"Daily Footprints (Planet Visits)"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 30`
4. `pp-star-anchors` — `"Buy Star Anchors & Run Starsea Voyages"`, `resetRuleId: "petit-na-daily"`, `subtitle: "3 daily Star Anchors"`, `targetCount: 3`, `sortOrder: 40`
5. `pp-water-crops` — `"Water & Tend Crops / Flowers / Luca Arbor"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 50`
6. `pp-shops` — `"Check Glenn's Greenmarket & Loomix Mart"`, `resetRuleId: "petit-na-daily"`, `subtitle: "Daily crop prices & rotating stock"`, `targetCount: 1`, `sortOrder: 60`
7. `pp-neighbors` — `"Neighbor Chat & Gifts"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 70`
8. `pp-stardash` — `"StarDash Orders"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 80`
9. `pp-foraging` — `"Drifting Stars / Mining & Foraging Sweep"`, `resetRuleId: "petit-na-daily"`, `targetCount: 1`, `sortOrder: 90`
