"""SQLite WAL storage, first-boot seed data, CRUD, and non-destructive LWW import."""

from __future__ import annotations

import json
import os
import re
import secrets
import sqlite3
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Iterator, Optional

from .models import (
    GameCreateModel,
    GamePatchModel,
    ImportPayloadModel,
    ItemCreateModel,
    ItemPatchModel,
    ResetRuleCreateModel,
)
from .reset_engine import (
    compute_effective_count,
    format_utc,
    normalize_utc_str,
    utc_now,
    utc_now_str,
)

PETIT_PLANET_CHECKIN_URL = (
    "https://act.hoyolab.com/planet/mx-community/signin/index.html"
    "?hyl_presentation_style=fullscreen&hyl_auth_required=true&lang=en-us"
    "#/pages/index?act_id=e202611201450041&biz=planet"
)

GAME_STARTER_ITEMS: dict[str, list[dict[str, Any]]] = {
    "genshin-impact": [
        {
            "id": "genshin-hoyolab-checkin",
            "title": "HoYoLAB Daily Check-In",
            "subtitle": "Daily web check-in rewards",
            "externalUrl": "https://act.hoyolab.com/ys/event/signin-sea-v3/index.html?act_id=e202102251931481",
            "resetRuleId": "hoyolab-daily",
            "targetCount": 1,
            "sortOrder": 10,
        },
        {
            "id": "genshin-commissions",
            "title": "Daily Commissions & Katheryne Bonus",
            "subtitle": "4 Encounter Points / Commissions + claim Adventurers' Guild bonus",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 20,
        },
        {
            "id": "genshin-resin",
            "title": "Spend Original Resin",
            "subtitle": "Domains, Ley Lines, Bosses, or Condensed Resin (cap 200)",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 30,
        },
        {
            "id": "genshin-teapot",
            "title": "Serenitea Pot: Realm Currency & Bounty",
            "subtitle": "Collect Tubby Realm Currency & Companionship EXP",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 40,
        },
        {
            "id": "genshin-expeditions",
            "title": "Dispatch Expeditions",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 50,
        },
        {
            "id": "genshin-weekly-bosses",
            "title": "Weekly Trounce Domains (30-Resin Discounts)",
            "subtitle": "3 half-cost weekly boss claims",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 3,
            "sortOrder": 60,
        },
        {
            "id": "genshin-weekly-reputation",
            "title": "Weekly Reputation / Tribal Bounties & Transformer",
            "subtitle": "Weekly requests, bounties & 7-day Parametric Transformer",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 1,
            "sortOrder": 70,
        },
    ],
    "honkai-star-rail": [
        {
            "id": "hsr-hoyolab-checkin",
            "title": "HoYoLAB Daily Check-In",
            "subtitle": "Daily web check-in rewards",
            "externalUrl": "https://act.hoyolab.com/bbs/event/signin/hkrpg/index.html?act_id=e202303301540311",
            "resetRuleId": "hoyolab-daily",
            "targetCount": 1,
            "sortOrder": 10,
        },
        {
            "id": "hsr-daily-training",
            "title": "Daily Training (500 Activity)",
            "subtitle": "Claim all 500 activity points for 60 Stellar Jades",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 20,
        },
        {
            "id": "hsr-trailblaze-power",
            "title": "Spend Trailblaze Power",
            "subtitle": "Calyxes, Caverns, Stagnant Shadows (cap 300)",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 30,
        },
        {
            "id": "hsr-assignments",
            "title": "Claim & Re-dispatch Assignments",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 40,
        },
        {
            "id": "hsr-echo-of-war",
            "title": "Echo of War (Weekly Bosses)",
            "subtitle": "3 weekly attempts",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 3,
            "sortOrder": 50,
        },
        {
            "id": "hsr-divergent-universe",
            "title": "Divergent / Simulated Universe Weekly Points",
            "subtitle": "Weekly progression & planar ornaments",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 1,
            "sortOrder": 60,
        },
    ],
    "zenless-zone-zero": [
        {
            "id": "zzz-hoyolab-checkin",
            "title": "HoYoLAB Daily Check-In",
            "subtitle": "Daily web check-in rewards",
            "externalUrl": "https://act.hoyolab.com/bbs/event/signin/zzz/e202406031448091.html?act_id=e202406031448091",
            "resetRuleId": "hoyolab-daily",
            "targetCount": 1,
            "sortOrder": 10,
        },
        {
            "id": "zzz-errands",
            "title": "Daily Errands (400 Engagement) & Coffee",
            "subtitle": "Scratch Card, Video Store, Coff Cafe + 60 Polychromes",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 20,
        },
        {
            "id": "zzz-battery",
            "title": "Spend Battery Charge",
            "subtitle": "HIA Club, Routine Cleanup, Combat Simulation (cap 240)",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-daily",
            "targetCount": 1,
            "sortOrder": 30,
        },
        {
            "id": "zzz-hollow-zero",
            "title": "Hollow Zero Weekly Bounties",
            "subtitle": "Weekly investigation points & Polychromes",
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 1,
            "sortOrder": 40,
        },
        {
            "id": "zzz-notorious-hunt",
            "title": "Notorious Hunt (3 Free Weekly Runs)",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "hoyo-na-weekly",
            "targetCount": 3,
            "sortOrder": 50,
        },
    ],
    "ffxiv": [
        {
            "id": "ffxiv-roulettes",
            "title": "Daily Duty Roulettes",
            "subtitle": "Expert / Leveling / Frontline tomestones",
            "externalUrl": None,
            "resetRuleId": "ffxiv-daily",
            "targetCount": 1,
            "sortOrder": 10,
        },
        {
            "id": "ffxiv-allied-society",
            "title": "Allied Society Daily Quests",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "ffxiv-daily",
            "targetCount": 1,
            "sortOrder": 20,
        },
        {
            "id": "ffxiv-mini-cactpot",
            "title": "Gold Saucer Mini Cactpot & Retainer Ventures",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "ffxiv-daily",
            "targetCount": 1,
            "sortOrder": 30,
        },
        {
            "id": "ffxiv-weekly-tomes",
            "title": "Weekly Capped Tomestones & Custom Deliveries",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "ffxiv-weekly",
            "targetCount": 1,
            "sortOrder": 40,
        },
        {
            "id": "ffxiv-wondrous-tails",
            "title": "Wondrous Tails & Weekly Raid Lockouts",
            "subtitle": None,
            "externalUrl": None,
            "resetRuleId": "ffxiv-weekly",
            "targetCount": 1,
            "sortOrder": 50,
        },
    ],
}

GAME_STARTER_ALIASES: dict[str, str] = {
    "genshin": "genshin-impact",
    "hsr": "honkai-star-rail",
    "zzz": "zenless-zone-zero",
    "final-fantasy-xiv": "ffxiv",
}

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS reset_rules (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    cadence TEXT NOT NULL CHECK (cadence IN ('daily', 'weekly')),
    utc_offset_minutes INTEGER NOT NULL,
    reset_hour INTEGER NOT NULL,
    reset_minute INTEGER NOT NULL DEFAULT 0,
    reset_weekday INTEGER
);

CREATE TABLE IF NOT EXISTS games (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    short_name TEXT NOT NULL,
    accent_color TEXT NOT NULL DEFAULT '#7DD3FC',
    default_reset_rule_id TEXT REFERENCES reset_rules(id) ON DELETE SET NULL,
    sort_order INTEGER NOT NULL DEFAULT 0,
    archived INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS items (
    id TEXT PRIMARY KEY,
    game_id TEXT NOT NULL REFERENCES games(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('routine', 'event')),
    event_mode TEXT,
    title TEXT NOT NULL,
    subtitle TEXT,
    promo_code TEXT,
    external_url TEXT,
    reset_rule_id TEXT REFERENCES reset_rules(id) ON DELETE SET NULL,
    target_count INTEGER NOT NULL DEFAULT 1,
    progress_count INTEGER NOT NULL DEFAULT 0,
    progress_updated_at_utc TEXT,
    starts_at_utc TEXT,
    ends_at_utc TEXT,
    source TEXT NOT NULL DEFAULT 'manual',
    automation_status_json TEXT,
    sort_order INTEGER NOT NULL DEFAULT 100,
    archived INTEGER NOT NULL DEFAULT 0,
    updated_at_utc TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_items_game_id ON items(game_id);
CREATE INDEX IF NOT EXISTS idx_items_kind ON items(kind);
"""


def get_db_path() -> Path:
    configured = os.getenv("SUZU_DB_PATH", "").strip()
    if configured:
        path = Path(configured)
    else:
        local_app_data = os.environ.get("LOCALAPPDATA") or str(Path.home())
        path = Path(local_app_data) / "Suzu" / "suzu.db"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


@contextmanager
def get_connection() -> Iterator[sqlite3.Connection]:
    db_path = get_db_path()
    conn = sqlite3.connect(str(db_path), timeout=15.0)
    conn.row_factory = sqlite3.Row
    try:
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute("PRAGMA synchronous=NORMAL;")
        conn.execute("PRAGMA foreign_keys=ON;")
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def _slugify(text: str, prefix: str = "id") -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")[:32]
    suffix = secrets.token_hex(3)
    if slug:
        return f"{slug}-{suffix}"
    return f"{prefix}-{suffix}"


def _row_to_reset_rule(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "name": row["name"],
        "cadence": row["cadence"],
        "utcOffsetMinutes": int(row["utc_offset_minutes"]),
        "resetHour": int(row["reset_hour"]),
        "resetMinute": int(row["reset_minute"]),
        "resetWeekday": int(row["reset_weekday"]) if row["reset_weekday"] is not None else None,
    }


def _row_to_game(row: sqlite3.Row) -> dict[str, Any]:
    return {
        "id": row["id"],
        "name": row["name"],
        "shortName": row["short_name"],
        "accentColor": row["accent_color"],
        "defaultResetRuleId": row["default_reset_rule_id"],
        "sortOrder": int(row["sort_order"]),
        "archived": bool(row["archived"]),
    }


def _row_to_item(row: sqlite3.Row) -> dict[str, Any]:
    automation_raw = row["automation_status_json"]
    automation_status = json.loads(automation_raw) if automation_raw else None
    return {
        "id": row["id"],
        "gameId": row["game_id"],
        "kind": row["kind"],
        "eventMode": row["event_mode"],
        "title": row["title"],
        "subtitle": row["subtitle"],
        "promoCode": row["promo_code"],
        "externalUrl": row["external_url"],
        "resetRuleId": row["reset_rule_id"],
        "targetCount": int(row["target_count"]),
        "progressCount": int(row["progress_count"]),
        "progressUpdatedAtUtc": row["progress_updated_at_utc"],
        "startsAtUtc": row["starts_at_utc"],
        "endsAtUtc": row["ends_at_utc"],
        "source": row["source"],
        "automationStatus": automation_status,
        "sortOrder": int(row["sort_order"]),
        "archived": bool(row["archived"]),
        "updatedAtUtc": row["updated_at_utc"],
    }


def _seed_initial_data(conn: sqlite3.Connection) -> None:
    now_str = utc_now_str()

    reset_rules = [
        ("petit-na-daily", "Petit Planet NA (06:00 UTC-5)", "daily", -300, 6, 0, None),
        ("hoyolab-daily", "HoYoLAB Web (00:00 UTC+8)", "daily", 480, 0, 0, None),
        ("hoyo-na-daily", "HoYo NA Daily (04:00 UTC-5)", "daily", -300, 4, 0, None),
        ("hoyo-na-weekly", "HoYo NA Weekly (Mon 04:00 UTC-5)", "weekly", -300, 4, 0, 1),
        ("ffxiv-daily", "FFXIV Daily (15:00 UTC)", "daily", 0, 15, 0, None),
        ("ffxiv-weekly", "FFXIV Weekly (Tue 08:00 UTC)", "weekly", 0, 8, 0, 2),
    ]
    conn.executemany(
        """
        INSERT OR IGNORE INTO reset_rules (
            id, name, cadence, utc_offset_minutes, reset_hour, reset_minute, reset_weekday
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        """,
        reset_rules,
    )

    conn.execute(
        """
        INSERT INTO games (
            id, name, short_name, accent_color, default_reset_rule_id, sort_order, archived
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        """,
        ("petit-planet", "Petit Planet", "Petit", "#7DD3FC", "petit-na-daily", 0, 0),
    )

    seed_items = [
        # 2 pinned events
        (
            "pp-code-pepxmas1225",
            "petit-planet",
            "event",
            "one_time",
            "Redeem Holiday Code: PEPXMAS1225",
            "Lucasprouts & Green Sparklers",
            "PEPXMAS1225",
            "https://planet.hoyoverse.com/en-us/redeem?code=PEPXMAS1225",
            None,
            1,
            0,
            None,
            None,
            "2027-01-01T10:59:59Z",
            "seed",
            None,
            0,
            0,
            now_str,
        ),
        (
            "pp-event-snowfall",
            "petit-planet",
            "event",
            "daily_during_event",
            "Season of Snowfall (v1.0 Winter Event)",
            "Luca Arbor winter tasks & Sea Whistles",
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            "2027-01-15T10:59:59Z",
            "seed",
            None,
            1,
            0,
            now_str,
        ),
        # 9 Petit Planet routines
        (
            "pp-hoyolab-checkin",
            "petit-planet",
            "routine",
            None,
            "HoYoLAB Daily Check-In",
            "Lucasprouts & Dough (auto check-in)",
            None,
            PETIT_PLANET_CHECKIN_URL,
            "hoyolab-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            10,
            0,
            now_str,
        ),
        (
            "pp-puffpost-mail",
            "petit-planet",
            "routine",
            None,
            "Claim PuffPost Mail & Login Events",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            20,
            0,
            now_str,
        ),
        (
            "pp-daily-footprints",
            "petit-planet",
            "routine",
            None,
            "Daily Footprints (Planet Visits)",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            30,
            0,
            now_str,
        ),
        (
            "pp-star-anchors",
            "petit-planet",
            "routine",
            None,
            "Buy Star Anchors & Run Starsea Voyages",
            "3 daily Star Anchors",
            None,
            None,
            "petit-na-daily",
            3,
            0,
            None,
            None,
            None,
            "seed",
            None,
            40,
            0,
            now_str,
        ),
        (
            "pp-water-crops",
            "petit-planet",
            "routine",
            None,
            "Water & Tend Crops / Flowers / Luca Arbor",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            50,
            0,
            now_str,
        ),
        (
            "pp-shops",
            "petit-planet",
            "routine",
            None,
            "Check Glenn's Greenmarket & Loomix Mart",
            "Daily crop prices & rotating stock",
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            60,
            0,
            now_str,
        ),
        (
            "pp-neighbors",
            "petit-planet",
            "routine",
            None,
            "Neighbor Chat & Gifts",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            70,
            0,
            now_str,
        ),
        (
            "pp-stardash",
            "petit-planet",
            "routine",
            None,
            "StarDash Orders",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            80,
            0,
            now_str,
        ),
        (
            "pp-foraging",
            "petit-planet",
            "routine",
            None,
            "Drifting Stars / Mining & Foraging Sweep",
            None,
            None,
            None,
            "petit-na-daily",
            1,
            0,
            None,
            None,
            None,
            "seed",
            None,
            90,
            0,
            now_str,
        ),
    ]

    conn.executemany(
        """
        INSERT INTO items (
            id, game_id, kind, event_mode, title, subtitle, promo_code, external_url,
            reset_rule_id, target_count, progress_count, progress_updated_at_utc,
            starts_at_utc, ends_at_utc, source, automation_status_json,
            sort_order, archived, updated_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        seed_items,
    )


def init_db() -> None:
    """Create tables if needed and seed first-boot data when games table is empty."""
    with get_connection() as conn:
        conn.executescript(SCHEMA_SQL)
        count = conn.execute("SELECT COUNT(*) FROM games").fetchone()[0]
        if count == 0:
            _seed_initial_data(conn)
        else:
            # Non-destructive upgrade: point legacy HoYoLAB URLs to Petit Planet's calendar with biz=planet
            conn.execute(
                """
                UPDATE items
                   SET external_url = ?,
                       updated_at_utc = ?
                 WHERE id = 'pp-hoyolab-checkin'
                   AND (
                       external_url IS NULL
                       OR external_url IN (
                           'https://www.hoyolab.com/',
                           'https://www.hoyolab.com',
                           'https://act.hoyolab.com/planet/mx-community/signin/index.html?lang=en-us#/pages/index?act_id=e202611201450041'
                       )
                   )
                """,
                (PETIT_PLANET_CHECKIN_URL, utc_now_str()),
            )


def _fetch_bootstrap(conn: sqlite3.Connection) -> dict[str, Any]:
    games = [
        _row_to_game(r)
        for r in conn.execute(
            "SELECT * FROM games ORDER BY sort_order ASC, name ASC"
        ).fetchall()
    ]
    reset_rules = [
        _row_to_reset_rule(r)
        for r in conn.execute("SELECT * FROM reset_rules ORDER BY rowid ASC").fetchall()
    ]
    items = [
        _row_to_item(r)
        for r in conn.execute(
            "SELECT * FROM items ORDER BY sort_order ASC, updated_at_utc DESC"
        ).fetchall()
    ]
    return {
        "version": 1,
        "serverTimeUtc": utc_now_str(),
        "games": games,
        "resetRules": reset_rules,
        "items": items,
    }


def get_bootstrap() -> dict[str, Any]:
    with get_connection() as conn:
        return _fetch_bootstrap(conn)


def apply_item_action(
    item_id: str,
    action: str,
) -> Optional[tuple[dict[str, Any], str]]:
    now_dt = utc_now()
    now_str = format_utc(now_dt)

    with get_connection() as conn:
        row = conn.execute("SELECT * FROM items WHERE id = ?", (item_id,)).fetchone()
        if row is None:
            return None

        item = _row_to_item(row)
        rules_by_id = {
            r["id"]: _row_to_reset_rule(r)
            for r in conn.execute("SELECT * FROM reset_rules").fetchall()
        }

        effective_count = compute_effective_count(item, rules_by_id, now_dt)
        target_count = max(1, int(item["targetCount"]))

        if action == "toggle":
            if target_count <= 1:
                new_count = 0 if effective_count >= 1 else 1
            else:
                new_count = 0 if effective_count >= target_count else effective_count + 1
        elif action == "increment":
            new_count = min(target_count, effective_count + 1)
        elif action == "complete":
            new_count = target_count
        elif action == "reset":
            new_count = 0
        else:
            raise ValueError(f"Unsupported action: {action!r}")

        conn.execute(
            """
            UPDATE items
               SET progress_count = ?,
                   progress_updated_at_utc = ?,
                   updated_at_utc = ?
             WHERE id = ?
            """,
            (new_count, now_str, now_str, item_id),
        )
        updated_row = conn.execute(
            "SELECT * FROM items WHERE id = ?", (item_id,)
        ).fetchone()
        return _row_to_item(updated_row), now_str


def create_item(payload: ItemCreateModel) -> dict[str, Any]:
    now_str = utc_now_str()
    item_id = (payload.id or "").strip() or _slugify(payload.title, prefix="item")
    updated_at = payload.updatedAtUtc or now_str
    automation_json = (
        json.dumps(payload.automationStatus)
        if payload.automationStatus is not None
        else None
    )

    with get_connection() as conn:
        game_exists = conn.execute(
            "SELECT 1 FROM games WHERE id = ?", (payload.gameId,)
        ).fetchone()
        if not game_exists:
            raise LookupError(f"Unknown gameId: {payload.gameId}")

        reset_rule_id = payload.resetRuleId
        if reset_rule_id is not None:
            rule_exists = conn.execute(
                "SELECT 1 FROM reset_rules WHERE id = ?", (reset_rule_id,)
            ).fetchone()
            if not rule_exists:
                raise LookupError(f"Unknown resetRuleId: {reset_rule_id}")

        conn.execute(
            """
            INSERT INTO items (
                id, game_id, kind, event_mode, title, subtitle, promo_code, external_url,
                reset_rule_id, target_count, progress_count, progress_updated_at_utc,
                starts_at_utc, ends_at_utc, source, automation_status_json,
                sort_order, archived, updated_at_utc
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                item_id,
                payload.gameId,
                payload.kind,
                payload.eventMode,
                payload.title,
                payload.subtitle,
                payload.promoCode,
                payload.externalUrl,
                reset_rule_id,
                payload.targetCount,
                payload.progressCount,
                payload.progressUpdatedAtUtc,
                payload.startsAtUtc,
                payload.endsAtUtc,
                payload.source or "manual",
                automation_json,
                payload.sortOrder,
                1 if payload.archived else 0,
                updated_at,
            ),
        )
        row = conn.execute("SELECT * FROM items WHERE id = ?", (item_id,)).fetchone()
        return _row_to_item(row)


def patch_item(item_id: str, payload: ItemPatchModel) -> Optional[dict[str, Any]]:
    updates = payload.model_dump(exclude_unset=True)
    now_str = utc_now_str()

    column_map = {
        "gameId": "game_id",
        "kind": "kind",
        "eventMode": "event_mode",
        "title": "title",
        "subtitle": "subtitle",
        "promoCode": "promo_code",
        "externalUrl": "external_url",
        "resetRuleId": "reset_rule_id",
        "targetCount": "target_count",
        "progressCount": "progress_count",
        "progressUpdatedAtUtc": "progress_updated_at_utc",
        "startsAtUtc": "starts_at_utc",
        "endsAtUtc": "ends_at_utc",
        "source": "source",
        "automationStatus": "automation_status_json",
        "sortOrder": "sort_order",
        "archived": "archived",
    }

    with get_connection() as conn:
        existing = conn.execute(
            "SELECT * FROM items WHERE id = ?", (item_id,)
        ).fetchone()
        if existing is None:
            return None

        if "gameId" in updates and updates["gameId"] is not None:
            if not conn.execute(
                "SELECT 1 FROM games WHERE id = ?", (updates["gameId"],)
            ).fetchone():
                raise LookupError(f"Unknown gameId: {updates['gameId']}")

        if "resetRuleId" in updates and updates["resetRuleId"] is not None:
            if not conn.execute(
                "SELECT 1 FROM reset_rules WHERE id = ?", (updates["resetRuleId"],)
            ).fetchone():
                raise LookupError(f"Unknown resetRuleId: {updates['resetRuleId']}")

        set_clauses: list[str] = []
        params: list[Any] = []
        for field_name, value in updates.items():
            col = column_map[field_name]
            if field_name == "automationStatus":
                value = json.dumps(value) if value is not None else None
            elif field_name == "archived":
                value = 1 if value else 0
            set_clauses.append(f"{col} = ?")
            params.append(value)

        set_clauses.append("updated_at_utc = ?")
        params.append(now_str)
        params.append(item_id)

        conn.execute(
            f"UPDATE items SET {', '.join(set_clauses)} WHERE id = ?",
            params,
        )
        row = conn.execute("SELECT * FROM items WHERE id = ?", (item_id,)).fetchone()
        return _row_to_item(row)


def delete_item(item_id: str) -> bool:
    with get_connection() as conn:
        cursor = conn.execute("DELETE FROM items WHERE id = ?", (item_id,))
        return cursor.rowcount > 0


def _seed_starter_items_for_game(conn: sqlite3.Connection, game_id: str) -> None:
    canonical = GAME_STARTER_ALIASES.get(game_id.lower(), game_id.lower())
    templates = GAME_STARTER_ITEMS.get(canonical)
    if not templates:
        return
    existing_count = conn.execute(
        "SELECT COUNT(*) FROM items WHERE game_id = ?", (game_id,)
    ).fetchone()[0]
    if existing_count > 0:
        return

    known_rules = {
        r[0] for r in conn.execute("SELECT id FROM reset_rules").fetchall()
    }
    now_str = utc_now_str()
    rows = []
    for tpl in templates:
        rule_id = tpl["resetRuleId"] if tpl["resetRuleId"] in known_rules else None
        rows.append(
            (
                tpl["id"],
                game_id,
                "routine",
                None,
                tpl["title"],
                tpl["subtitle"],
                None,
                tpl["externalUrl"],
                rule_id,
                int(tpl["targetCount"]),
                0,
                None,
                None,
                None,
                "seed",
                None,
                int(tpl["sortOrder"]),
                0,
                now_str,
            )
        )
    conn.executemany(
        """
        INSERT OR IGNORE INTO items (
            id, game_id, kind, event_mode, title, subtitle, promo_code, external_url,
            reset_rule_id, target_count, progress_count, progress_updated_at_utc,
            starts_at_utc, ends_at_utc, source, automation_status_json,
            sort_order, archived, updated_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        rows,
    )


def create_game(payload: GameCreateModel) -> dict[str, Any]:
    game_id = (payload.id or "").strip() or _slugify(payload.name, prefix="game")
    short_name = (payload.shortName or "").strip() or payload.name[:16].strip()

    with get_connection() as conn:
        if payload.defaultResetRuleId is not None:
            if not conn.execute(
                "SELECT 1 FROM reset_rules WHERE id = ?", (payload.defaultResetRuleId,)
            ).fetchone():
                raise LookupError(f"Unknown defaultResetRuleId: {payload.defaultResetRuleId}")

        conn.execute(
            """
            INSERT INTO games (
                id, name, short_name, accent_color, default_reset_rule_id, sort_order, archived
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (
                game_id,
                payload.name,
                short_name,
                payload.accentColor,
                payload.defaultResetRuleId,
                payload.sortOrder,
                1 if payload.archived else 0,
            ),
        )
        _seed_starter_items_for_game(conn, game_id)
        row = conn.execute("SELECT * FROM games WHERE id = ?", (game_id,)).fetchone()
        return _row_to_game(row)


def patch_game(game_id: str, payload: GamePatchModel) -> Optional[dict[str, Any]]:
    updates = payload.model_dump(exclude_unset=True)
    column_map = {
        "name": "name",
        "shortName": "short_name",
        "accentColor": "accent_color",
        "defaultResetRuleId": "default_reset_rule_id",
        "sortOrder": "sort_order",
        "archived": "archived",
    }

    with get_connection() as conn:
        existing = conn.execute(
            "SELECT * FROM games WHERE id = ?", (game_id,)
        ).fetchone()
        if existing is None:
            return None

        if "defaultResetRuleId" in updates and updates["defaultResetRuleId"] is not None:
            if not conn.execute(
                "SELECT 1 FROM reset_rules WHERE id = ?",
                (updates["defaultResetRuleId"],),
            ).fetchone():
                raise LookupError(
                    f"Unknown defaultResetRuleId: {updates['defaultResetRuleId']}"
                )

        if updates:
            set_clauses: list[str] = []
            params: list[Any] = []
            for field_name, value in updates.items():
                col = column_map[field_name]
                if field_name == "archived":
                    value = 1 if value else 0
                set_clauses.append(f"{col} = ?")
                params.append(value)
            params.append(game_id)
            conn.execute(
                f"UPDATE games SET {', '.join(set_clauses)} WHERE id = ?",
                params,
            )

        row = conn.execute("SELECT * FROM games WHERE id = ?", (game_id,)).fetchone()
        return _row_to_game(row)


def create_reset_rule(payload: ResetRuleCreateModel) -> dict[str, Any]:
    rule_id = (payload.id or "").strip() or _slugify(payload.name, prefix="rule")
    reset_weekday = payload.resetWeekday if payload.cadence == "weekly" else None

    with get_connection() as conn:
        conn.execute(
            """
            INSERT INTO reset_rules (
                id, name, cadence, utc_offset_minutes, reset_hour, reset_minute, reset_weekday
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (
                rule_id,
                payload.name,
                payload.cadence,
                payload.utcOffsetMinutes,
                payload.resetHour,
                payload.resetMinute,
                reset_weekday,
            ),
        )
        row = conn.execute(
            "SELECT * FROM reset_rules WHERE id = ?", (rule_id,)
        ).fetchone()
        return _row_to_reset_rule(row)


def import_bundle(payload: ImportPayloadModel) -> dict[str, Any]:
    """Non-destructive partial upsert with per-item updatedAtUtc LWW protection."""
    now_str = utc_now_str()

    with get_connection() as conn:
        # 1. Upsert provided resetRules (never delete unmentioned rows)
        for rule in payload.resetRules:
            rule_id = (rule.id or "").strip() or _slugify(rule.name, prefix="rule")
            reset_weekday = rule.resetWeekday if rule.cadence == "weekly" else None
            conn.execute(
                """
                INSERT INTO reset_rules (
                    id, name, cadence, utc_offset_minutes, reset_hour, reset_minute, reset_weekday
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    cadence = excluded.cadence,
                    utc_offset_minutes = excluded.utc_offset_minutes,
                    reset_hour = excluded.reset_hour,
                    reset_minute = excluded.reset_minute,
                    reset_weekday = excluded.reset_weekday
                """,
                (
                    rule_id,
                    rule.name,
                    rule.cadence,
                    rule.utcOffsetMinutes,
                    rule.resetHour,
                    rule.resetMinute,
                    reset_weekday,
                ),
            )

        known_rules = {
            r[0] for r in conn.execute("SELECT id FROM reset_rules").fetchall()
        }

        # 2. Upsert provided games (never delete unmentioned rows)
        for game in payload.games:
            game_id = (game.id or "").strip() or _slugify(game.name, prefix="game")
            short_name = (game.shortName or "").strip() or game.name[:16].strip()
            default_rule_id = (
                game.defaultResetRuleId
                if game.defaultResetRuleId in known_rules
                else None
            )
            conn.execute(
                """
                INSERT INTO games (
                    id, name, short_name, accent_color, default_reset_rule_id, sort_order, archived
                ) VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    short_name = excluded.short_name,
                    accent_color = excluded.accent_color,
                    default_reset_rule_id = excluded.default_reset_rule_id,
                    sort_order = excluded.sort_order,
                    archived = excluded.archived
                """,
                (
                    game_id,
                    game.name,
                    short_name,
                    game.accentColor,
                    default_rule_id,
                    game.sortOrder,
                    1 if game.archived else 0,
                ),
            )

        known_games = {r[0] for r in conn.execute("SELECT id FROM games").fetchall()}

        # 3. Upsert provided items with updatedAtUtc LWW guard (never delete unmentioned rows)
        for item in payload.items:
            if item.gameId not in known_games:
                continue

            item_id = (item.id or "").strip() or _slugify(item.title, prefix="item")
            incoming_updated = normalize_utc_str(item.updatedAtUtc) or now_str
            reset_rule_id = (
                item.resetRuleId if item.resetRuleId in known_rules else None
            )
            automation_json = (
                json.dumps(item.automationStatus)
                if item.automationStatus is not None
                else None
            )

            existing = conn.execute(
                "SELECT updated_at_utc FROM items WHERE id = ?", (item_id,)
            ).fetchone()

            if existing is not None:
                existing_updated = (
                    normalize_utc_str(existing["updated_at_utc"])
                    or existing["updated_at_utc"]
                    or ""
                )
                if incoming_updated < existing_updated:
                    # Stale offline edit: preserve newer server row
                    continue

                conn.execute(
                    """
                    UPDATE items
                       SET game_id = ?,
                           kind = ?,
                           event_mode = ?,
                           title = ?,
                           subtitle = ?,
                           promo_code = ?,
                           external_url = ?,
                           reset_rule_id = ?,
                           target_count = ?,
                           progress_count = ?,
                           progress_updated_at_utc = ?,
                           starts_at_utc = ?,
                           ends_at_utc = ?,
                           source = ?,
                           automation_status_json = ?,
                           sort_order = ?,
                           archived = ?,
                           updated_at_utc = ?
                     WHERE id = ?
                    """,
                    (
                        item.gameId,
                        item.kind,
                        item.eventMode,
                        item.title,
                        item.subtitle,
                        item.promoCode,
                        item.externalUrl,
                        reset_rule_id,
                        item.targetCount,
                        item.progressCount,
                        item.progressUpdatedAtUtc,
                        item.startsAtUtc,
                        item.endsAtUtc,
                        item.source or "manual",
                        automation_json,
                        item.sortOrder,
                        1 if item.archived else 0,
                        incoming_updated,
                        item_id,
                    ),
                )
            else:
                conn.execute(
                    """
                    INSERT INTO items (
                        id, game_id, kind, event_mode, title, subtitle, promo_code, external_url,
                        reset_rule_id, target_count, progress_count, progress_updated_at_utc,
                        starts_at_utc, ends_at_utc, source, automation_status_json,
                        sort_order, archived, updated_at_utc
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        item_id,
                        item.gameId,
                        item.kind,
                        item.eventMode,
                        item.title,
                        item.subtitle,
                        item.promoCode,
                        item.externalUrl,
                        reset_rule_id,
                        item.targetCount,
                        item.progressCount,
                        item.progressUpdatedAtUtc,
                        item.startsAtUtc,
                        item.endsAtUtc,
                        item.source or "manual",
                        automation_json,
                        item.sortOrder,
                        1 if item.archived else 0,
                        incoming_updated,
                    ),
                )

        return _fetch_bootstrap(conn)
