# Suzu (鈴)

Self-hosted multi-game **time-limited event** and **daily/weekly reset** tracker (starting with HoYoverse's *Petit Planet*, with built-in reset profiles for Genshin Impact, Honkai: Star Rail, Zenless Zone Zero, and *Final Fantasy XIV*).

## Architecture

| Directory | Purpose |
| :--- | :--- |
| `SPEC.md` | Authoritative v1 JSON REST API, deterministic reset math, event urgency rules, and starter seed data. |
| `mobile/` | Native Flutter Android app + interactive Kotlin Android Home-Screen Widget (`SuzuWidgetProvider`). |
| `server/` | Python FastAPI + SQLite (WAL) backend + zero-build Vanilla JS PWA (`server/public/`), self-hostable behind Tailscale Funnel or any HTTPS reverse proxy. |
| `extension/` | Manifest V3 Chrome extension for live-session HoYoLAB daily check-ins and automatic fallback cookie sync to `server/`. |

## Key Features

1. **Pinned Expiring Events First:** Time-limited events and promo codes sit at the top of both the Android home-screen widget and dashboard, sorted by soonest `endsAtUtc` deadline with urgency badges (`< 24h` critical coral, `< 72h` amber, `>= 72h` frost cyan) and 1-tap direct browser redeem/link launch.
2. **DST-Safe Fixed-Offset Reset Engine:** Computes daily and weekly reset windows deterministically from fixed UTC offsets (`06:00 UTC-5` Petit Planet NA, `00:00 UTC+8` HoYoLAB Web, `04:00 UTC-5` HoYo NA, `15:00 UTC` / `Tue 08:00 UTC` FFXIV) with zero cron rollover jobs—working offline as well as online.
3. **Zero-Latency Home-Screen Widget:** Native Android `ListView` (`RemoteViewsService`) widget optimistically checks off tasks or increments counters (`0/3 -> 1/3`) immediately on tap, tracks offline dirty items for non-destructive sync, and launches redeem/event URLs directly in the browser.
4. **Offline-Ready Preview Mode:** Works out of the box before connecting a backend, and supports 1-tap push/pull sync once your Server URL and `SUZU_TOKEN` are entered in Settings.

## Building the Android App

```bash
cd mobile
flutter pub get
dart analyze
flutter test
flutter build apk --release
```

Optionally bake in a default server URL at build time without committing it:

```bash
flutter build apk --release --dart-define=SUZU_SERVER_URL=https://your-host.ts.net/suzu
```

Install onto a connected Android device via `adb install -r build/app/outputs/flutter-apk/app-release.apk` (or `flutter install`), then long-press your Android home screen -> **Widgets** -> **Suzu** to pin the interactive event & daily checklist widget.

## Self-Hosting the Server & PWA

See `SPEC.md` (and `server/` once configured) to run the FastAPI + SQLite backend locally with a generated `SUZU_TOKEN` in `server/.env` and expose it over HTTPS (for example via `tailscale funnel --bg --set-path /suzu http://127.0.0.1:8787` or a reverse proxy).
