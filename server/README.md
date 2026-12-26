# Suzu Server (`FastAPI` + `SQLite` + Vanilla JS PWA)

Self-hosted backend and zero-build Vanilla JS Progressive Web App for **Suzu**, a cozy multi-game time-limited event and daily/weekly reset tracker.

## Stack
- **Backend:** Python 3.10+, FastAPI, Uvicorn, Pydantic v2, SQLite (WAL mode)
- **Frontend:** Zero-build Vanilla HTML/CSS/JS PWA in `public/` (*Midnight Moon & Snow Chime* theme, silver crescent chime icon)
- **Database:** Stored outside Git by default at `%LOCALAPPDATA%\Suzu\suzu.db` (configurable via `SUZU_DB_PATH`)

## Quick Start (Windows PowerShell)

```powershell
cd server
python -m venv .venv
.\.venv\Scripts\pip.exe install -r requirements.txt
Copy-Item .env.example .env
```

Generate a 32-byte URL-safe token and put it in `server/.env` as `SUZU_TOKEN`:

```powershell
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_urlsafe(32))"
```

Run interactively for development:

```powershell
.\.venv\Scripts\python.exe -m uvicorn app.main:app --host 127.0.0.1 --port 8787
```

Or register a persistent background Windows Task Scheduler logon task (headless via `pythonw.exe` with rotating logs in `logs/suzu.log`):

```powershell
powershell -ExecutionPolicy Bypass -File .\install_task.ps1
```

## Reverse Proxy / Subpath Support
The server mounts the PWA and API at `/` and includes ASGI prefix normalization so it works identically whether exposed at `/` or behind a subpath proxy such as `/suzu` (e.g., via `tailscale serve` or `tailscale funnel`).
