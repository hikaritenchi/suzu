"""Write-only local storage for HoYoLAB fallback check-in cookies (stored outside Git)."""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any, Mapping, Optional

from . import db
from .reset_engine import utc_now_str

ALLOWED_COOKIE_KEYS = (
    "ltoken_v2",
    "ltuid_v2",
    "ltmid_v2",
    "cookie_token_v2",
    "account_id_v2",
    "account_mid_v2",
    "ltoken",
    "ltuid",
    "cookie_token",
    "account_id",
    "DEVICEFP",
    "DEVICEFP_SEED_ID",
    "DEVICEFP_SEED_TIME",
    "_MHYUUID",
    "mi18nLang",
)

AUTH_TOKEN_KEYS = ("ltoken_v2", "cookie_token_v2", "ltoken", "cookie_token")
ACCOUNT_ID_KEYS = ("ltuid_v2", "ltmid_v2", "account_id_v2", "account_mid_v2", "ltuid", "account_id")


def get_cookie_store_path() -> Path:
    path = db.get_db_path().parent / "hoyolab_cookie.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def parse_cookie_header(raw_header: str) -> dict[str, str]:
    raw = (raw_header or "").strip()
    if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in ("'", '"'):
        raw = raw[1:-1].strip()
    if raw.lower().startswith("cookie:"):
        raw = raw[7:].strip()

    parsed: dict[str, str] = {}
    for segment in raw.split(";"):
        part = segment.strip()
        if not part or "=" not in part:
            continue
        k, v = part.split("=", 1)
        k = k.strip()
        v = v.strip()
        if k and v:
            parsed[k] = v
    return parsed


def normalize_cookie_payload(
    *,
    cookie_header: Optional[str] = None,
    cookies: Optional[Mapping[str, str]] = None,
) -> tuple[str, str]:
    """Validate and normalize HoYoLAB cookies into (cookie_header, masked_account_hint)."""
    merged: dict[str, str] = {}
    if cookie_header:
        merged.update(parse_cookie_header(cookie_header))
    if cookies:
        for k, v in cookies.items():
            key = str(k).strip()
            val = str(v).strip()
            if key and val:
                merged[key] = val

    # Keep only known HoYoLAB session / fingerprint keys to avoid storing unrelated cookies
    filtered: dict[str, str] = {}
    for key in ALLOWED_COOKIE_KEYS:
        if key in merged:
            val = merged[key]
            if "\r" in val or "\n" in val:
                raise ValueError("Invalid newline in cookie value")
            filtered[key] = val

    has_token = any(k in filtered for k in AUTH_TOKEN_KEYS)
    has_uid = any(k in filtered for k in ACCOUNT_ID_KEYS)
    if not (has_token and has_uid):
        raise ValueError(
            "HoYoLAB cookie must include an auth token (ltoken_v2/cookie_token_v2) "
            "and an account ID (ltuid_v2/ltmid_v2/account_id_v2)"
        )

    uid_raw = (
        filtered.get("ltuid_v2")
        or filtered.get("account_id_v2")
        or filtered.get("ltuid")
        or filtered.get("account_id")
        or filtered.get("ltmid_v2")
        or ""
    )
    account_hint = f"***{uid_raw[-4:]}" if len(uid_raw) >= 4 else "configured"
    header = "; ".join(f"{k}={v}" for k, v in filtered.items())
    return header, account_hint


def save_cookie(
    *,
    cookie_header: Optional[str] = None,
    cookies: Optional[Mapping[str, str]] = None,
    source: str = "extension",
) -> dict[str, Any]:
    header, account_hint = normalize_cookie_payload(
        cookie_header=cookie_header,
        cookies=cookies,
    )
    now_str = utc_now_str()
    clean_source = (source or "extension").strip()[:32] or "extension"
    record = {
        "cookieHeader": header,
        "source": clean_source,
        "accountHint": account_hint,
        "updatedAtUtc": now_str,
    }

    store_path = get_cookie_store_path()
    tmp_path = store_path.with_suffix(".tmp")
    tmp_path.write_text(json.dumps(record, indent=2), encoding="utf-8")
    tmp_path.replace(store_path)

    return {
        "configured": True,
        "source": clean_source,
        "accountHint": account_hint,
        "updatedAtUtc": now_str,
    }


def build_cookie_header_from_env(env: Mapping[str, str]) -> Optional[str]:
    raw_cookie = (env.get("HOYOLAB_COOKIE") or "").strip()
    if raw_cookie:
        try:
            header, _ = normalize_cookie_payload(cookie_header=raw_cookie)
            return header
        except ValueError:
            return None

    env_map = {
        "ltoken_v2": env.get("HOYOLAB_LTOKEN_V2", ""),
        "ltuid_v2": env.get("HOYOLAB_LTUID_V2", ""),
        "ltmid_v2": env.get("HOYOLAB_LTMID_V2", ""),
        "cookie_token_v2": env.get("HOYOLAB_COOKIE_TOKEN_V2", ""),
        "account_id_v2": env.get("HOYOLAB_ACCOUNT_ID_V2", ""),
        "account_mid_v2": env.get("HOYOLAB_ACCOUNT_MID_V2", ""),
    }
    non_empty = {k: v.strip() for k, v in env_map.items() if (v or "").strip()}
    if not non_empty:
        return None
    try:
        header, _ = normalize_cookie_payload(cookies=non_empty)
        return header
    except ValueError:
        return None


def _read_store_record() -> Optional[dict[str, Any]]:
    store_path = get_cookie_store_path()
    if not store_path.exists():
        return None
    try:
        data = json.loads(store_path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and data.get("cookieHeader"):
            return data
    except Exception:
        return None
    return None


def get_cookie_status(env: Optional[Mapping[str, str]] = None) -> dict[str, Any]:
    """Return safe, redacted status metadata (never returns raw cookies or tokens)."""
    record = _read_store_record()
    if record is not None:
        return {
            "configured": True,
            "source": record.get("source") or "extension",
            "accountHint": record.get("accountHint") or "configured",
            "updatedAtUtc": record.get("updatedAtUtc"),
        }

    env_header = build_cookie_header_from_env(env if env is not None else os.environ)
    if env_header:
        _, hint = normalize_cookie_payload(cookie_header=env_header)
        return {
            "configured": True,
            "source": "env",
            "accountHint": hint,
            "updatedAtUtc": None,
        }

    return {
        "configured": False,
        "source": None,
        "accountHint": None,
        "updatedAtUtc": None,
    }


def load_cookie_header(env: Optional[Mapping[str, str]] = None) -> Optional[str]:
    """Load freshest cookie header: synced store first, falling back to .env."""
    record = _read_store_record()
    if record is not None:
        header = str(record.get("cookieHeader") or "").strip()
        if header:
            return header
    return build_cookie_header_from_env(env if env is not None else os.environ)
