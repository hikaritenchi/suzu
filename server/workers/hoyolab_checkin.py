"""Suzu v1.1 HoYoLAB Daily Check-In Deadline-Fallback Worker.

Designed to pair with the Suzu Chrome Extension (`extension/`):
- Primary (first 21h after the 30-minute post-reset buffer): the desktop Chrome
  extension claims directly from a real browser session and syncs fresh cookies
  write-only to `%LOCALAPPDATA%\\Suzu\\hoyolab_cookie.json`.
- Fallback (final `--within-hours` hours before `00:00 UTC+8`, default 3h): if
  the check-in item is still incomplete, this server worker claims it so streaks
  never break when desktop PCs are asleep or away.

Never attempts to solve or bypass any CAPTCHA/GeeTest challenge; when HoYoLAB
flags risk/CAPTCHA, the worker records `captcha_blocked` in `automationStatus`
so the PWA, Flutter app, and Android home-screen widget alert the user visibly.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any, Mapping, Optional

SERVER_DIR = Path(__file__).resolve().parent.parent
LOGS_DIR = SERVER_DIR / "logs"

if str(SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(SERVER_DIR))

from app import hoyolab_store
from app.db import PETIT_PLANET_CHECKIN_URL
from app.reset_engine import (
    compute_effective_count,
    compute_reset_window,
    format_utc,
    utc_now,
)

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


@dataclass(frozen=True)
class CheckinProfile:
    item_id: str
    game_label: str
    act_id: str
    api_base: str
    web_url: str
    signgame: Optional[str] = None


PROFILES: tuple[CheckinProfile, ...] = (
    CheckinProfile(
        item_id="pp-hoyolab-checkin",
        game_label="Petit Planet",
        act_id="e202611201450041",
        api_base="https://sg-act-public-api.hoyolab.com/event/luna/hyg/os",
        web_url=PETIT_PLANET_CHECKIN_URL,
        signgame="hyg",
    ),
    CheckinProfile(
        item_id="genshin-hoyolab-checkin",
        game_label="Genshin Impact",
        act_id="e202102251931481",
        api_base="https://sg-hk4e-api.hoyolab.com/event/sol",
        web_url="https://act.hoyolab.com/ys/event/signin-sea-v3/index.html?act_id=e202102251931481",
        signgame=None,
    ),
    CheckinProfile(
        item_id="hsr-hoyolab-checkin",
        game_label="Honkai: Star Rail",
        act_id="e202303301540311",
        api_base="https://sg-public-api.hoyolab.com/event/luna/os",
        web_url="https://act.hoyolab.com/bbs/event/signin/hkrpg/index.html?act_id=e202303301540311",
        signgame="hkrpg",
    ),
    CheckinProfile(
        item_id="zzz-hoyolab-checkin",
        game_label="Zenless Zone Zero",
        act_id="e202406031448091",
        api_base="https://sg-act-nap-api.hoyolab.com/event/luna/zzz/os",
        web_url="https://act.hoyolab.com/bbs/event/signin/zzz/e202406031448091.html?act_id=e202406031448091",
        signgame="zzz",
    ),
)


def _load_env_file(env_path: Path) -> None:
    try:
        from dotenv import load_dotenv

        load_dotenv(env_path)
        return
    except ImportError:
        pass

    if not env_path.exists():
        return
    for raw_line in env_path.read_text(encoding="utf-8-sig").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
            value = value[1:-1]
        os.environ.setdefault(key, value)


def _configure_logging(verbose: bool = False) -> logging.Logger:
    LOGS_DIR.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("suzu.hoyolab_checkin")
    logger.setLevel(logging.INFO)
    if not logger.handlers:
        file_handler = RotatingFileHandler(
            LOGS_DIR / "hoyolab_checkin.log",
            maxBytes=1_000_000,
            backupCount=3,
            encoding="utf-8",
        )
        formatter = logging.Formatter(
            "%(asctime)s [%(levelname)s] %(message)s",
            datefmt="%Y-%m-%dT%H:%M:%SZ",
        )
        formatter.converter = time.gmtime
        file_handler.setFormatter(formatter)
        logger.addHandler(file_handler)

        # pythonw.exe sets sys.stdout to None; guard before touching .isatty()
        stdout = sys.stdout
        has_tty = stdout is not None and hasattr(stdout, "isatty") and stdout.isatty()
        if (verbose and stdout is not None) or has_tty:
            stream_handler = logging.StreamHandler(stdout)
            stream_handler.setFormatter(formatter)
            logger.addHandler(stream_handler)
    return logger


def _is_captcha_triggered(sign_response: Mapping[str, Any]) -> bool:
    data = sign_response.get("data")
    if not isinstance(data, Mapping):
        return False
    gt_result = data.get("gt_result")
    if isinstance(gt_result, Mapping):
        if gt_result.get("is_risk") is True:
            return True
        risk_code = gt_result.get("risk_code")
        if risk_code not in (None, 0, "0"):
            return True
        if gt_result.get("challenge"):
            return True
    if data.get("is_risk") is True:
        return True
    risk_code = data.get("risk_code")
    if risk_code not in (None, 0, "0"):
        return True
    return False


class HoyolabApiClient:
    """Minimal stdlib HTTP client for HoYoLAB daily check-in endpoints."""

    def __init__(self, cookie_header: str, timeout: float = 15.0) -> None:
        self._cookie_header = cookie_header
        self._timeout = timeout

    def _headers(self, profile: CheckinProfile, is_post: bool = False) -> dict[str, str]:
        headers = {
            "Accept": "application/json, text/plain, */*",
            "Cookie": self._cookie_header,
            "Origin": "https://act.hoyolab.com",
            "Referer": "https://act.hoyolab.com/",
            "User-Agent": USER_AGENT,
        }
        if profile.signgame:
            headers["x-rpc-signgame"] = profile.signgame
        if is_post:
            headers["Content-Type"] = "application/json;charset=UTF-8"
        return headers

    def get_info(self, profile: CheckinProfile) -> dict[str, Any]:
        query = urllib.parse.urlencode({"lang": "en-us", "act_id": profile.act_id})
        url = f"{profile.api_base.rstrip('/')}/info?{query}"
        req = urllib.request.Request(url, headers=self._headers(profile), method="GET")
        with urllib.request.urlopen(req, timeout=self._timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def post_sign(self, profile: CheckinProfile) -> dict[str, Any]:
        url = f"{profile.api_base.rstrip('/')}/sign"
        body = json.dumps({"act_id": profile.act_id, "lang": "en-us"}).encode("utf-8")
        req = urllib.request.Request(
            url,
            data=body,
            headers=self._headers(profile, is_post=True),
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=self._timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))


class SuzuLocalClient:
    """Minimal stdlib client talking to the local Suzu FastAPI server."""

    def __init__(self, base_url: str, api_token: str, timeout: float = 10.0) -> None:
        self._base_url = base_url.rstrip("/")
        self._api_token = api_token
        self._timeout = timeout

    def _request(
        self,
        method: str,
        path: str,
        payload: Optional[dict[str, Any]] = None,
    ) -> dict[str, Any]:
        url = f"{self._base_url}{path}"
        headers = {
            "Accept": "application/json",
            "Authorization": f"Bearer {self._api_token}",
            "X-Suzu-Token": self._api_token,
        }
        data: Optional[bytes] = None
        if payload is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        with urllib.request.urlopen(req, timeout=self._timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def get_bootstrap(self) -> dict[str, Any]:
        return self._request("GET", "/api/bootstrap")

    def complete_item(self, item_id: str) -> dict[str, Any]:
        encoded = urllib.parse.quote(item_id, safe="")
        return self._request("POST", f"/api/items/{encoded}/action", {"action": "complete"})

    def patch_item(self, item_id: str, patch: dict[str, Any]) -> dict[str, Any]:
        encoded = urllib.parse.quote(item_id, safe="")
        return self._request("PATCH", f"/api/items/{encoded}", patch)


def check_in_profile(
    profile: CheckinProfile,
    item: Mapping[str, Any],
    rules_by_id: Mapping[str, Mapping[str, Any]],
    hoyo_client: Any,
    suzu_client: Any,
    *,
    force: bool = False,
    within_hours: float = 3.0,
    min_after_reset_minutes: float = 30.0,
    now_dt: Optional[Any] = None,
    logger: Optional[logging.Logger] = None,
) -> str:
    """Evaluate timing guards and execute HoYoLAB fallback check-in if needed."""
    log = logger or logging.getLogger("suzu.hoyolab_checkin")
    current_dt = now_dt or utc_now()
    now_str = format_utc(current_dt)

    effective = compute_effective_count(item, rules_by_id, current_dt)
    target = max(1, int(item.get("targetCount") or 1))
    existing_auto = item.get("automationStatus") or {}
    existing_state = (
        existing_auto.get("state") if isinstance(existing_auto, Mapping) else None
    )
    existing_url = (item.get("externalUrl") or "").strip().rstrip("/")
    needs_url_upgrade = (
        not existing_url
        or existing_url == "https://www.hoyolab.com"
        or (
            profile.item_id == "pp-hoyolab-checkin"
            and "act_id=e202611201450041" in existing_url
            and "biz=planet" not in existing_url
        )
    )

    if (
        not force
        and effective >= target
        and existing_state in (None, "", "idle", "ok")
    ):
        if needs_url_upgrade:
            suzu_client.patch_item(profile.item_id, {"externalUrl": profile.web_url})
        log.info("[%s] Already completed for current window; skipping", profile.item_id)
        return "already_completed_locally"

    rule_id = item.get("resetRuleId")
    rule = rules_by_id.get(rule_id) if rule_id else None
    if not force and rule is not None:
        window_start_utc, next_reset_utc = compute_reset_window(current_dt, rule)
        elapsed_seconds = (current_dt - window_start_utc).total_seconds()
        remaining_seconds = (next_reset_utc - current_dt).total_seconds()

        if min_after_reset_minutes > 0 and elapsed_seconds < (min_after_reset_minutes * 60.0):
            log.info(
                "[%s] Within %.0fm post-reset buffer (%.1fm elapsed); waiting",
                profile.item_id,
                min_after_reset_minutes,
                elapsed_seconds / 60.0,
            )
            return "waiting_post_reset_buffer"

        if within_hours > 0 and remaining_seconds > (within_hours * 3600.0):
            log.info(
                "[%s] %.2fh remain before reset (> %.1fh fallback cutoff); deferring to browser extension",
                profile.item_id,
                remaining_seconds / 3600.0,
                within_hours,
            )
            return "waiting_for_extension_window"

    def set_alert(state: str, message: str) -> str:
        suzu_client.patch_item(
            profile.item_id,
            {
                "externalUrl": profile.web_url,
                "automationStatus": {
                    "state": state,
                    "message": message,
                    "lastRunAtUtc": now_str,
                },
            },
        )
        log.warning("[%s] %s: %s", profile.item_id, state, message)
        return state

    def mark_complete_and_clear() -> None:
        suzu_client.complete_item(profile.item_id)
        suzu_client.patch_item(
            profile.item_id,
            {
                "externalUrl": profile.web_url,
                "automationStatus": None,
            },
        )

    try:
        info = hoyo_client.get_info(profile)
    except Exception as exc:
        return set_alert("error", f"HoYoLAB network error: {type(exc).__name__}")

    info_ret = info.get("retcode")
    if info_ret == -100:
        return set_alert(
            "needs_reauth",
            "HoYoLAB session expired — open HoYoLAB in Chrome to refresh sync",
        )
    info_data = info.get("data")
    if info_ret != 0 or not isinstance(info_data, Mapping):
        info_msg = str(info.get("message") or "unknown error")
        return set_alert("error", f"HoYoLAB info error ({info_ret}): {info_msg}")

    if info_data.get("is_sign") is True:
        mark_complete_and_clear()
        log.info(
            "[%s] Already signed on HoYoLAB (total days: %s)",
            profile.item_id,
            info_data.get("total_sign_day"),
        )
        return "already_signed_remote"

    try:
        sign_res = hoyo_client.post_sign(profile)
    except Exception as exc:
        return set_alert("error", f"HoYoLAB sign request error: {type(exc).__name__}")

    sign_ret = sign_res.get("retcode")
    if sign_ret == -100:
        return set_alert(
            "needs_reauth",
            "HoYoLAB session expired — open HoYoLAB in Chrome to refresh sync",
        )
    if sign_ret == -5003:
        mark_complete_and_clear()
        log.info("[%s] Already signed today (-5003)", profile.item_id)
        return "already_signed_remote"

    if _is_captcha_triggered(sign_res):
        return set_alert(
            "captcha_blocked",
            "HoYoLAB CAPTCHA — tap Open ↗ to check in manually",
        )

    if sign_ret != 0:
        sign_msg = str(sign_res.get("message") or "unknown error")
        return set_alert("error", f"HoYoLAB sign error ({sign_ret}): {sign_msg}")

    # Verify via follow-up GET /info because HoYoLAB can return retcode=0 when CAPTCHA blocks silently
    try:
        after = hoyo_client.get_info(profile)
    except Exception as exc:
        return set_alert("error", f"HoYoLAB verify error: {type(exc).__name__}")

    after_data = after.get("data")
    if isinstance(after_data, Mapping) and after_data.get("is_sign") is True:
        mark_complete_and_clear()
        log.info(
            "[%s] Fallback check-in succeeded (total days: %s)",
            profile.item_id,
            after_data.get("total_sign_day"),
        )
        return "signed"

    return set_alert(
        "captcha_blocked",
        "HoYoLAB blocked auto-sign — tap Open ↗ to check in manually",
    )


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Suzu HoYoLAB daily check-in deadline-fallback worker"
    )
    parser.add_argument(
        "--within-hours",
        type=float,
        default=3.0,
        help="Only auto-claim when remaining time before reset is <= this many hours (default: 3.0; 0 disables cutoff).",
    )
    parser.add_argument(
        "--min-after-reset-minutes",
        type=float,
        default=30.0,
        help="Never auto-claim within this many minutes after reset (default: 30.0).",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Bypass timing guards and local completion check to query/claim immediately.",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Also echo log lines to stdout when stdout is available.",
    )
    args = parser.parse_args(argv)

    _load_env_file(SERVER_DIR / ".env")
    log = _configure_logging(verbose=args.verbose)

    suzu_token = (os.getenv("SUZU_TOKEN") or "").strip()
    suzu_host = (os.getenv("SUZU_HOST") or "127.0.0.1").strip()
    suzu_port = (os.getenv("SUZU_PORT") or "8787").strip()
    if not suzu_token:
        log.error("SUZU_TOKEN is missing from server/.env; cannot sync check-in status")
        return 1

    suzu_client = SuzuLocalClient(f"http://{suzu_host}:{suzu_port}", suzu_token)
    try:
        bootstrap = suzu_client.get_bootstrap()
    except Exception as exc:
        log.error("Failed to fetch local Suzu bootstrap: %s", exc)
        return 1

    rules_by_id = {r["id"]: r for r in bootstrap.get("resetRules", []) if "id" in r}
    items_by_id = {
        i["id"]: i
        for i in bootstrap.get("items", [])
        if "id" in i and not i.get("archived")
    }

    cookie_header = hoyolab_store.load_cookie_header(os.environ)
    if not cookie_header:
        log.info(
            "No HoYoLAB fallback cookie synced yet (load extension/ in Chrome or configure server/.env); skipping."
        )
        return 0

    hoyo_client = HoyolabApiClient(cookie_header)

    matched = 0
    for profile in PROFILES:
        item = items_by_id.get(profile.item_id)
        if item is None:
            continue
        matched += 1
        check_in_profile(
            profile,
            item,
            rules_by_id,
            hoyo_client,
            suzu_client,
            force=args.force,
            within_hours=args.within_hours,
            min_after_reset_minutes=args.min_after_reset_minutes,
            logger=log,
        )

    if matched == 0:
        log.info("No active HoYoLAB check-in items found in Suzu bootstrap")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
