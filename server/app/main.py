"""FastAPI application for Suzu backend + Vanilla JS PWA."""

from __future__ import annotations

import json
import logging
import os
import secrets
import sqlite3
import time
from contextlib import asynccontextmanager
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any, Optional

from dotenv import load_dotenv
from fastapi import Body, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from . import __version__, db, hoyolab_store
from .models import (
    GameCreateModel,
    GamePatchModel,
    HoyolabCookieUpsertModel,
    ImportPayloadModel,
    ItemActionModel,
    ItemCreateModel,
    ItemPatchModel,
    ResetRuleCreateModel,
)
from .reset_engine import utc_now_str

SERVER_DIR = Path(__file__).resolve().parent.parent
PUBLIC_DIR = SERVER_DIR / "public"
LOGS_DIR = SERVER_DIR / "logs"

load_dotenv(SERVER_DIR / ".env")

MAX_BODY_BYTES = 1_048_576  # 1 MB cap for public Funnel endpoint hygiene


def _configure_logging() -> logging.Logger:
    LOGS_DIR.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("suzu")
    logger.setLevel(logging.INFO)
    if not logger.handlers:
        handler = RotatingFileHandler(
            LOGS_DIR / "suzu.log",
            maxBytes=2_000_000,
            backupCount=3,
            encoding="utf-8",
        )
        formatter = logging.Formatter(
            "%(asctime)s [%(levelname)s] %(message)s",
            datefmt="%Y-%m-%dT%H:%M:%SZ",
        )
        formatter.converter = time.gmtime
        handler.setFormatter(formatter)
        logger.addHandler(handler)
    return logger


logger = _configure_logging()


def _get_expected_token() -> str:
    return os.getenv("SUZU_TOKEN", "").strip()


def _extract_token(headers: list[tuple[bytes, bytes]]) -> Optional[str]:
    for raw_key, raw_val in headers:
        key = raw_key.decode("latin1").lower()
        if key == "authorization":
            val = raw_val.decode("latin1").strip()
            if val.lower().startswith("bearer "):
                return val[7:].strip()
        elif key == "x-suzu-token":
            val = raw_val.decode("latin1").strip()
            if val:
                return val
    return None


class _PayloadTooLarge(Exception):
    pass


class SuzuSecurityAndPrefixMiddleware:
    """Pure ASGI middleware enforcing prefix normalization, early auth, 1 MB cap, and safe logging."""

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: dict[str, Any], receive: Any, send: Any) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        start = time.perf_counter()
        method = scope.get("method", "GET").upper()
        orig_path = scope.get("path", "/")

        # 1. Strip /suzu prefix so Tailscale --set-path /suzu works whether prefix is stripped or preserved
        path = orig_path
        if path == "/suzu":
            path = "/"
        elif path.startswith("/suzu/"):
            path = path[5:]

        if path != orig_path:
            scope = dict(scope)
            scope["path"] = path
            if "raw_path" in scope and isinstance(scope["raw_path"], (bytes, bytearray)):
                raw = bytes(scope["raw_path"])
                if raw == b"/suzu":
                    scope["raw_path"] = b"/"
                elif raw.startswith(b"/suzu/"):
                    scope["raw_path"] = raw[5:]

        headers: list[tuple[bytes, bytes]] = scope.get("headers") or []

        # 2. Early constant-time token verification before reading request body on protected /api/* routes
        if path.startswith("/api/") and path != "/api/health" and method != "OPTIONS":
            expected = _get_expected_token()
            provided = _extract_token(headers)
            if (
                not expected
                or not provided
                or not secrets.compare_digest(
                    provided.encode("utf-8"), expected.encode("utf-8")
                )
            ):
                await self._send_json(send, 401, {"error": "unauthorized"})
                elapsed_ms = (time.perf_counter() - start) * 1000.0
                logger.info("%s %s -> 401 (%.1fms)", method, path, elapsed_ms)
                return

        # 3. Enforce <= 1 MB request body size cap (Content-Length + streaming guard)
        for raw_key, raw_val in headers:
            if raw_key.decode("latin1").lower() == "content-length":
                try:
                    content_length = int(raw_val.decode("latin1").strip())
                except ValueError:
                    await self._send_json(send, 400, {"error": "invalid_content_length"})
                    return
                if content_length > MAX_BODY_BYTES:
                    await self._send_json(send, 413, {"error": "payload_too_large"})
                    elapsed_ms = (time.perf_counter() - start) * 1000.0
                    logger.warning("%s %s -> 413 (%.1fms)", method, path, elapsed_ms)
                    return
                break

        bytes_read = 0

        async def limited_receive() -> dict[str, Any]:
            nonlocal bytes_read
            message = await receive()
            if message["type"] == "http.request":
                body = message.get("body", b"")
                bytes_read += len(body)
                if bytes_read > MAX_BODY_BYTES:
                    raise _PayloadTooLarge()
            return message

        status_code = 500
        response_started = False
        is_no_cache_static = (
            not path.startswith("/api/")
            and (
                path == "/"
                or path.endswith((".html", ".js", ".css", ".webmanifest"))
            )
        )

        async def wrapped_send(message: dict[str, Any]) -> None:
            nonlocal status_code, response_started
            if message["type"] == "http.response.start":
                response_started = True
                status_code = int(message["status"])
                if is_no_cache_static:
                    resp_headers = list(message.get("headers") or [])
                    if not any(k.lower() == b"cache-control" for k, _ in resp_headers):
                        resp_headers.append((b"cache-control", b"no-cache"))
                        message = {**message, "headers": resp_headers}
            await send(message)

        try:
            await self.app(scope, limited_receive, wrapped_send)
        except _PayloadTooLarge:
            if not response_started:
                status_code = 413
                await self._send_json(send, 413, {"error": "payload_too_large"})
        finally:
            elapsed_ms = (time.perf_counter() - start) * 1000.0
            logger.info("%s %s -> %d (%.1fms)", method, path, status_code, elapsed_ms)

    @staticmethod
    async def _send_json(send: Any, status: int, payload: dict[str, Any]) -> None:
        body = json.dumps(payload).encode("utf-8")
        headers = [
            (b"content-type", b"application/json"),
            (b"content-length", str(len(body)).encode("ascii")),
            (b"access-control-allow-origin", b"*"),
            (b"access-control-allow-headers", b"*"),
            (b"access-control-allow-methods", b"*"),
        ]
        await send({"type": "http.response.start", "status": status, "headers": headers})
        await send({"type": "http.response.body", "body": body})


@asynccontextmanager
async def lifespan(_app: FastAPI):
    db.init_db()
    logger.info("Suzu server v%s started (DB: %s)", __version__, db.get_db_path())
    yield
    logger.info("Suzu server stopping")


app = FastAPI(title="Suzu", version=__version__, lifespan=lifespan)

# Middleware execution order: outermost first.
# CORSMiddleware handles OPTIONS preflight and CORS headers; SuzuSecurityAndPrefixMiddleware runs before routing/body parsing.
app.add_middleware(SuzuSecurityAndPrefixMiddleware)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/api/health")
def get_health() -> dict[str, Any]:
    return {
        "ok": True,
        "app": "suzu",
        "version": __version__,
        "serverTimeUtc": utc_now_str(),
    }


@app.get("/api/bootstrap")
def get_bootstrap() -> dict[str, Any]:
    return db.get_bootstrap()


@app.post("/api/items/{item_id}/action")
@app.post("/api/items/{item_id}/toggle")
def post_item_action(
    item_id: str,
    payload: Optional[ItemActionModel] = Body(default=None),
) -> dict[str, Any]:
    action = payload.action if payload is not None else "toggle"
    result = db.apply_item_action(item_id, action)
    if result is None:
        raise HTTPException(status_code=404, detail="item_not_found")
    item, server_time_utc = result
    return {"item": item, "serverTimeUtc": server_time_utc}


@app.post("/api/items")
def post_item(payload: ItemCreateModel) -> dict[str, Any]:
    try:
        item = db.create_item(payload)
    except LookupError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except sqlite3.IntegrityError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    return {"item": item}


@app.patch("/api/items/{item_id}")
def patch_item(item_id: str, payload: ItemPatchModel) -> dict[str, Any]:
    try:
        item = db.patch_item(item_id, payload)
    except LookupError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if item is None:
        raise HTTPException(status_code=404, detail="item_not_found")
    return {"item": item}


@app.delete("/api/items/{item_id}")
def delete_item(item_id: str) -> dict[str, Any]:
    deleted = db.delete_item(item_id)
    if not deleted:
        raise HTTPException(status_code=404, detail="item_not_found")
    return {"deleted": True, "id": item_id}


@app.post("/api/games")
def post_game(payload: GameCreateModel) -> dict[str, Any]:
    try:
        game = db.create_game(payload)
    except LookupError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except sqlite3.IntegrityError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    return {"game": game}


@app.patch("/api/games/{game_id}")
def patch_game(game_id: str, payload: GamePatchModel) -> dict[str, Any]:
    try:
        game = db.patch_game(game_id, payload)
    except LookupError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if game is None:
        raise HTTPException(status_code=404, detail="game_not_found")
    return {"game": game}


@app.post("/api/reset-rules")
def post_reset_rule(payload: ResetRuleCreateModel) -> dict[str, Any]:
    try:
        rule = db.create_reset_rule(payload)
    except sqlite3.IntegrityError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    return {"resetRule": rule}


@app.post("/api/import")
def post_import(payload: ImportPayloadModel) -> dict[str, Any]:
    return db.import_bundle(payload)


@app.get("/api/integrations/hoyolab/status")
def get_hoyolab_status() -> dict[str, Any]:
    return hoyolab_store.get_cookie_status()


@app.post("/api/integrations/hoyolab/cookie")
def post_hoyolab_cookie(payload: HoyolabCookieUpsertModel) -> dict[str, Any]:
    try:
        status = hoyolab_store.save_cookie(
            cookie_header=payload.cookieHeader,
            cookies=payload.cookies,
            source=payload.source,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return {"ok": True, **status}


@app.post("/api/integrations/hoyolab/sync-notes")
def post_hoyolab_sync_notes() -> dict[str, Any]:
    from workers.hoyolab_notes import sync_notes_direct

    return sync_notes_direct(force=False, verbose=False)


if PUBLIC_DIR.exists():
    app.mount("/", StaticFiles(directory=str(PUBLIC_DIR), html=True), name="public")
