"""Suzu v1.1 HoYoLAB Real-Time Notes (`dailyNote`) Poller.

Polls official HoYoLAB Battle Chronicle Real-Time Notes for active games in Suzu
(Genshin Impact, Honkai: Star Rail, and Zenless Zone Zero) using the synced
HoYoLAB session cookie, updates live stamina / commission / weekly boss
subtitles on matching task cards, and advances progressCount upwards when
in-game dailies/weeklies are completed (never unchecking manual checkmarks).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import random
import string
import sys
import time
import urllib.parse
import urllib.request
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any, Mapping, Optional

SERVER_DIR = Path(__file__).resolve().parent.parent
LOGS_DIR = SERVER_DIR / "logs"

if str(SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(SERVER_DIR))

from app import db, hoyolab_store
from app.models import ItemPatchModel
from app.reset_engine import compute_effective_count, format_utc, utc_now

DS_SALT_OS = "6s25p5ox5y14umn1p61aqyyvbvvl3lrt"
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

ROLE_CACHE_TTL_SEC = 24 * 3600
SYNC_COOLDOWN_SEC = 60

GAME_ID_TO_HOYO_GID: dict[str, int] = {
    "genshin-impact": 2,
    "genshin": 2,
    "honkai-star-rail": 6,
    "hsr": 6,
    "zenless-zone-zero": 8,
    "zzz": 8,
}

NOTE_ENDPOINTS: dict[int, str] = {
    2: "https://bbs-api-os.hoyolab.com/game_record/genshin/api/dailyNote",
    6: "https://bbs-api-os.hoyolab.com/game_record/hkrpg/api/note",
    8: "https://sg-public-api.hoyolab.com/event/game_record_zzz/api/zzz/note",
}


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
    logger = logging.getLogger("suzu.hoyolab_notes")
    logger.setLevel(logging.INFO)
    if not logger.handlers:
        file_handler = RotatingFileHandler(
            LOGS_DIR / "hoyolab_notes.log",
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

        stdout = sys.stdout
        has_tty = stdout is not None and hasattr(stdout, "isatty") and stdout.isatty()
        if (verbose and stdout is not None) or has_tty:
            stream_handler = logging.StreamHandler(stdout)
            stream_handler.setFormatter(formatter)
            logger.addHandler(stream_handler)
    return logger


def _format_recovery(seconds: int) -> str:
    sec = max(0, int(seconds))
    days = sec // 86400
    hours = (sec % 86400) // 3600
    mins = (sec % 3600) // 60
    if days >= 1:
        return f"{days}d {hours}h"
    if hours >= 1:
        return f"{hours}h {mins:02d}m"
    return f"{max(1, mins)}m"


def _make_ds_header() -> str:
    t = int(time.time())
    r = "".join(random.choices(string.ascii_letters + string.digits, k=6))
    digest = hashlib.md5(f"salt={DS_SALT_OS}&t={t}&r={r}".encode("utf-8")).hexdigest()
    return f"{t},{r},{digest}"


def _hoyolab_chronicle_get(url: str, cookie_header: str, timeout: float = 12.0) -> dict[str, Any]:
    headers = {
        "Accept": "application/json, text/plain, */*",
        "Cookie": cookie_header,
        "DS": _make_ds_header(),
        "x-rpc-app_version": "1.5.0",
        "x-rpc-client_type": "5",
        "x-rpc-language": "en-us",
        "Origin": "https://act.hoyolab.com",
        "Referer": "https://act.hoyolab.com/",
        "User-Agent": USER_AGENT,
    }
    req = urllib.request.Request(url, headers=headers, method="GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def get_roles_cache_path() -> Path:
    path = db.get_db_path().parent / "hoyolab_roles.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def _load_roles_cache() -> dict[str, Any]:
    path = get_roles_cache_path()
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except Exception:
        return {}
    return {}


def _save_roles_cache(data: dict[str, Any]) -> None:
    path = get_roles_cache_path()
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
    tmp.replace(path)


def _fetch_account_roles(
    cookie_header: str,
    cache: dict[str, Any],
    *,
    force_refresh: bool = False,
) -> dict[str, dict[str, str]]:
    now_epoch = int(time.time())
    cached_roles = cache.get("roles")
    roles_at = int(cache.get("rolesFetchedEpoch") or 0)
    if (
        not force_refresh
        and isinstance(cached_roles, dict)
        and cached_roles
        and (now_epoch - roles_at) < ROLE_CACHE_TTL_SEC
    ):
        return cached_roles

    parsed = hoyolab_store.parse_cookie_header(cookie_header)
    uid = parsed.get("ltuid_v2") or parsed.get("account_id_v2") or parsed.get("ltuid") or ""
    if not uid:
        return {}

    url = (
        "https://bbs-api-os.hoyolab.com/game_record/card/wapi/getGameRecordCard"
        f"?uid={urllib.parse.quote(uid, safe='')}"
    )
    res = _hoyolab_chronicle_get(url, cookie_header)
    if res.get("retcode") != 0:
        return cached_roles if isinstance(cached_roles, dict) else {}

    roles: dict[str, dict[str, str]] = {}
    for entry in (res.get("data") or {}).get("list") or []:
        if not isinstance(entry, Mapping) or not entry.get("has_role"):
            continue
        gid = entry.get("game_id")
        role_id = str(entry.get("game_role_id") or "").strip()
        region = str(entry.get("region") or "").strip()
        if gid is not None and role_id and region:
            roles[str(gid)] = {"role_id": role_id, "region": region}

    cache["roles"] = roles
    cache["rolesFetchedEpoch"] = now_epoch
    return roles


# ---------- Pure Per-Game Real-Time Notes Planners ----------


def plan_genshin_updates(data: Mapping[str, Any]) -> dict[str, dict[str, Any]]:
    updates: dict[str, dict[str, Any]] = {}

    # 1. Original Resin
    if "current_resin" in data:
        cur = int(data.get("current_resin") or 0)
        mx = int(data.get("max_resin") or 200)
        rec = int(data.get("resin_recovery_time") or 0)
        if cur >= mx:
            sub = f"{cur}/{mx} Original Resin (Capped!)"
        else:
            sub = f"{cur}/{mx} Original Resin • Full in {_format_recovery(rec)}"
        updates["genshin-resin"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and cur <= 120) else 0,
        }

    # 2. Daily Commissions & Katheryne Bonus
    daily_task = data.get("daily_task") if isinstance(data.get("daily_task"), Mapping) else {}
    if "finished_task_num" in data or "finished_num" in daily_task:
        finished = int(
            daily_task.get("finished_num")
            if daily_task.get("finished_num") is not None
            else (data.get("finished_task_num") or 0)
        )
        total = int(
            daily_task.get("total_num")
            if daily_task.get("total_num") is not None
            else (data.get("total_task_num") or 4)
        )
        extra_claimed = bool(
            daily_task.get("is_extra_task_reward_received")
            if daily_task.get("is_extra_task_reward_received") is not None
            else data.get("is_extra_task_reward_received")
        )
        if finished >= total and extra_claimed:
            sub = f"{finished}/{total} completed • Katheryne claimed ✓"
        elif finished >= total:
            sub = f"{finished}/{total} completed • Claim Katheryne!"
        else:
            sub = f"{finished}/{total} Commissions / Encounter Points"
        updates["genshin-commissions"] = {
            "subtitle": sub,
            "auto_progress": 1 if (finished >= total and extra_claimed) else 0,
        }

    # 3. Serenitea Pot Realm Currency
    if "current_home_coin" in data:
        cur = int(data.get("current_home_coin") or 0)
        mx = int(data.get("max_home_coin") or 2400)
        if mx > 0 and cur >= mx:
            sub = f"{cur}/{mx} Realm Currency (Full!)"
        else:
            sub = f"{cur}/{mx} Realm Currency"
        updates["genshin-teapot"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and cur <= 300) else 0,
        }

    # 4. Expeditions
    exps = data.get("expeditions")
    if isinstance(exps, list):
        mx = int(data.get("max_expedition_num") or len(exps))
        fin = sum(1 for e in exps if isinstance(e, Mapping) and e.get("status") == "Finished")
        ong = sum(1 for e in exps if isinstance(e, Mapping) and e.get("status") == "Ongoing")
        if fin > 0:
            sub = f"{fin}/{mx} finished — ready to collect!"
        elif ong > 0:
            sub = f"{ong}/{mx} ongoing"
        else:
            sub = f"0/{mx} dispatched"
        updates["genshin-expeditions"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and ong == mx and fin == 0) else 0,
        }

    # 5. Weekly Trounce Domains (30-Resin half-cost discounts)
    if "remain_resin_discount_num" in data:
        rem = int(data.get("remain_resin_discount_num") or 0)
        lim = int(data.get("resin_discount_num_limit") or 3)
        done = max(0, lim - rem)
        updates["genshin-weekly-bosses"] = {
            "subtitle": f"{done}/{lim} half-cost bosses claimed ({rem} left)",
            "auto_progress": done,
        }

    # 6. Parametric Transformer status on Weekly Reputation & Transformer card
    tr = data.get("transformer")
    if isinstance(tr, Mapping) and tr.get("obtained", True):
        rec = tr.get("recovery_time") if isinstance(tr.get("recovery_time"), Mapping) else {}
        if rec.get("reached"):
            sub = "Parametric Transformer: Ready! • Weekly bounties & requests"
        else:
            d = int(rec.get("Day") or 0)
            h = int(rec.get("Hour") or 0)
            m = int(rec.get("Minute") or 0)
            cd = f"{d}d {h}h" if d > 0 else (f"{h}h {m:02d}m" if h > 0 else f"{max(1, m)}m")
            sub = f"Parametric Transformer: {cd} • Weekly bounties & requests"
        updates["genshin-weekly-reputation"] = {
            "subtitle": sub,
            "auto_progress": 0,
        }

    return updates


def plan_hsr_updates(data: Mapping[str, Any]) -> dict[str, dict[str, Any]]:
    updates: dict[str, dict[str, Any]] = {}

    # 1. Trailblaze Power & Reserve
    if "current_stamina" in data:
        cur = int(data.get("current_stamina") or 0)
        mx = int(data.get("max_stamina") or 300)
        rec = int(data.get("stamina_recover_time") or 0)
        reserve = int(data.get("current_reserve_stamina") or 0)
        if cur >= mx:
            sub = f"{cur}/{mx} Power (Capped!) • Reserve: {reserve}"
        else:
            sub = f"{cur}/{mx} Power • Full in {_format_recovery(rec)} (Reserve: {reserve})"
        updates["hsr-trailblaze-power"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and cur <= 180) else 0,
        }

    # 2. Daily Training (500 activity)
    if "current_train_score" in data:
        cur = int(data.get("current_train_score") or 0)
        mx = int(data.get("max_train_score") or 500)
        updates["hsr-daily-training"] = {
            "subtitle": f"{cur}/{mx} Daily Training activity",
            "auto_progress": 1 if (mx > 0 and cur >= mx) else 0,
        }

    # 3. Assignments
    exps = data.get("expeditions")
    if isinstance(exps, list):
        tot = int(data.get("total_expedition_num") or len(exps) or 4)
        fin = sum(1 for e in exps if isinstance(e, Mapping) and e.get("status") == "Finished")
        ong = sum(1 for e in exps if isinstance(e, Mapping) and e.get("status") == "Ongoing")
        if fin > 0:
            sub = f"{fin}/{tot} finished — ready to claim!"
        else:
            sub = f"{ong}/{tot} ongoing"
        updates["hsr-assignments"] = {
            "subtitle": sub,
            "auto_progress": 1 if (tot > 0 and ong == tot and fin == 0) else 0,
        }

    # 4. Echo of War (3 weekly bosses)
    if "weekly_cocoon_cnt" in data:
        rem = int(data.get("weekly_cocoon_cnt") or 0)
        lim = int(data.get("weekly_cocoon_limit") or 3)
        done = max(0, lim - rem)
        updates["hsr-echo-of-war"] = {
            "subtitle": f"{done}/{lim} Echo of War attempts used ({rem} left)",
            "auto_progress": done,
        }

    # 5. Divergent / Simulated Universe Weekly Points
    mx_du = int(data.get("rogue_tourn_weekly_max") or 0)
    cur_du = int(data.get("rogue_tourn_weekly_cur") or 0)
    if mx_du <= 0:
        mx_du = int(data.get("max_rogue_score") or 0)
        cur_du = int(data.get("current_rogue_score") or 0)
    if mx_du > 0:
        updates["hsr-divergent-universe"] = {
            "subtitle": f"{cur_du}/{mx_du} Weekly Universe points",
            "auto_progress": 1 if cur_du >= mx_du else 0,
        }

    return updates


def plan_zzz_updates(data: Mapping[str, Any]) -> dict[str, dict[str, Any]]:
    updates: dict[str, dict[str, Any]] = {}

    # 1. Battery Charge
    energy = data.get("energy")
    if isinstance(energy, Mapping):
        prog = energy.get("progress") if isinstance(energy.get("progress"), Mapping) else {}
        cur = int(prog.get("current") or 0)
        mx = int(prog.get("max") or 240)
        rec = int(energy.get("restore") or 0)
        if cur >= mx:
            sub = f"{cur}/{mx} Battery (Capped!)"
        else:
            sub = f"{cur}/{mx} Battery • Full in {_format_recovery(rec)}"
        updates["zzz-battery"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and cur <= 140) else 0,
        }

    # 2. Daily Errands (Engagement + Scratch Card + Video Store + Coffee)
    vit = data.get("vitality")
    if isinstance(vit, Mapping):
        cur = int(vit.get("current") or 0)
        mx = int(vit.get("max") or 400)
        card_ok = data.get("card_sign") == "CardSignDone"
        vhs_sale = data.get("vhs_sale") if isinstance(data.get("vhs_sale"), Mapping) else {}
        vhs_ok = vhs_sale.get("sale_state") in ("SaleStateDoing", "SaleStateDone")
        cafe_ok = data.get("cafe_state") == "CafeStateDone"
        sub = (
            f"{cur}/{mx} Engagement • "
            f"Scratch {'✓' if card_ok else '○'} • "
            f"Video {'✓' if vhs_ok else '○'} • "
            f"Coffee {'✓' if cafe_ok else '○'}"
        )
        updates["zzz-errands"] = {
            "subtitle": sub,
            "auto_progress": 1 if (mx > 0 and cur >= mx) else 0,
        }

    # 3. Hollow Zero Weekly Bounties
    bc = data.get("bounty_commission")
    if isinstance(bc, Mapping):
        mx = int(bc.get("total") or 0)
        cur = int(bc.get("num") or 0)
        if mx > 0:
            updates["zzz-hollow-zero"] = {
                "subtitle": f"{cur}/{mx} Weekly Hollow Zero bounties",
                "auto_progress": 1 if cur >= mx else 0,
            }

    return updates


PLANNERS = {
    2: plan_genshin_updates,
    6: plan_hsr_updates,
    8: plan_zzz_updates,
}


def apply_planned_updates(
    planned: Mapping[str, Mapping[str, Any]],
    items_by_id: Mapping[str, Mapping[str, Any]],
    rules_by_id: Mapping[str, Mapping[str, Any]],
    patch_fn: Any,
    *,
    now_dt: Optional[Any] = None,
) -> int:
    """Apply live subtitle & upward-only progress updates without unchecking manual checkmarks."""
    current_dt = now_dt or utc_now()
    now_str = format_utc(current_dt)
    updated = 0

    for item_id, spec in planned.items():
        item = items_by_id.get(item_id)
        if item is None or item.get("archived"):
            continue

        new_sub = spec.get("subtitle")
        auto_prog = max(0, int(spec.get("auto_progress") or 0))
        target = max(1, int(item.get("targetCount") or 1))
        effective = compute_effective_count(item, rules_by_id, current_dt)
        desired_prog = min(target, auto_prog)

        patch_fields: dict[str, Any] = {}
        if new_sub and new_sub != item.get("subtitle"):
            patch_fields["subtitle"] = new_sub

        # Upward-only: never uncheck an item the user already checked off in this reset window
        if desired_prog > effective:
            patch_fields["progressCount"] = desired_prog
            patch_fields["progressUpdatedAtUtc"] = now_str

        if patch_fields:
            patch_fn(item_id, patch_fields)
            updated += 1

    return updated


def sync_notes_direct(
    *,
    force: bool = False,
    verbose: bool = False,
) -> dict[str, Any]:
    """Sync Real-Time Notes directly into Suzu SQLite (callable from FastAPI or CLI)."""
    _load_env_file(SERVER_DIR / ".env")
    log = _configure_logging(verbose=verbose)

    cookie_header = hoyolab_store.load_cookie_header(os.environ)
    if not cookie_header:
        return {"ok": True, "updatedCount": 0, "skippedReason": "no_cookie"}

    cache = _load_roles_cache()
    now_epoch = int(time.time())
    last_sync = int(cache.get("lastNotesSyncEpoch") or 0)
    if not force and (now_epoch - last_sync) < SYNC_COOLDOWN_SEC:
        return {"ok": True, "updatedCount": 0, "skippedReason": "cooldown"}

    bootstrap = db.get_bootstrap()
    active_games = [g for g in bootstrap.get("games", []) if not g.get("archived")]
    target_gids = {
        GAME_ID_TO_HOYO_GID[g["id"].lower()]
        for g in active_games
        if str(g.get("id") or "").lower() in GAME_ID_TO_HOYO_GID
    }
    if not target_gids:
        return {"ok": True, "updatedCount": 0, "skippedReason": "no_supported_games"}

    try:
        roles = _fetch_account_roles(cookie_header, cache, force_refresh=force)
    except Exception as exc:
        log.warning("HoYoLAB getGameRecordCard failed: %s", type(exc).__name__)
        return {"ok": False, "updatedCount": 0, "error": type(exc).__name__}

    rules_by_id = {r["id"]: r for r in bootstrap.get("resetRules", []) if "id" in r}
    items_by_id = {i["id"]: i for i in bootstrap.get("items", []) if "id" in i}

    total_updated = 0
    synced_games: list[int] = []
    now_dt = utc_now()

    def _apply_patch(item_id: str, fields: dict[str, Any]) -> None:
        db.patch_item(item_id, ItemPatchModel(**fields))

    for gid in sorted(target_gids):
        role_info = roles.get(str(gid))
        endpoint = NOTE_ENDPOINTS.get(gid)
        planner = PLANNERS.get(gid)
        if not role_info or not endpoint or not planner:
            continue

        query = urllib.parse.urlencode(
            {"server": role_info["region"], "role_id": role_info["role_id"]}
        )
        try:
            res = _hoyolab_chronicle_get(f"{endpoint}?{query}", cookie_header)
        except Exception as exc:
            log.warning("Real-Time Notes fetch failed for gid=%d: %s", gid, type(exc).__name__)
            continue

        if res.get("retcode") != 0 or not isinstance(res.get("data"), Mapping):
            log.warning(
                "Real-Time Notes non-zero retcode for gid=%d: %s",
                gid,
                res.get("retcode"),
            )
            continue

        planned = planner(res["data"])
        count = apply_planned_updates(
            planned,
            items_by_id,
            rules_by_id,
            _apply_patch,
            now_dt=now_dt,
        )
        total_updated += count
        synced_games.append(gid)
        log.info("Synced Real-Time Notes for gid=%d (%d item(s) updated)", gid, count)

    cache["lastNotesSyncEpoch"] = now_epoch
    _save_roles_cache(cache)

    return {
        "ok": True,
        "updatedCount": total_updated,
        "syncedGameIds": synced_games,
        "skippedReason": None,
    }


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Suzu HoYoLAB Real-Time Notes poller")
    parser.add_argument(
        "--force",
        action="store_true",
        help="Bypass 60s cooldown and refresh role cache.",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Echo log lines to stdout when available.",
    )
    args = parser.parse_args(argv)
    db.init_db()
    result = sync_notes_direct(force=args.force, verbose=args.verbose)
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())
