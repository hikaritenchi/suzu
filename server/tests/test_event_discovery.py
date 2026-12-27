"""Unit tests for Suzu v1.1 local LLM event & promo code discovery worker."""

from __future__ import annotations

import json
import os
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from app import db
from app.models import GameCreateModel
from workers.event_discovery import (
    NoticePost,
    discover_for_bootstrap,
    extract_hoyolab_post_text,
    fetch_ennead_promo_items,
    load_seen_cache,
    sanitize_extracted_items,
    save_seen_cache,
    should_prefilter_skip,
)


class FakeExtractor:
    def __init__(self, responses: dict[str, list[dict]]) -> None:
        self._responses = responses
        self.calls: list[str] = []

    def extract(self, notice: NoticePost, _now_utc_str: str) -> list[dict]:
        self.calls.append(notice.post_id)
        return self._responses.get(notice.post_id, [])


class EventDiscoveryTests(unittest.TestCase):
    def test_extracts_quill_delta_structured_content_with_links(self) -> None:
        post = {
            "content": "en-us",
            "desc": "Short teaser",
            "structured_content": json.dumps(
                [
                    {"insert": "Join the holiday event! "},
                    {
                        "insert": "Click here",
                        "attributes": {"link": "https://act.hoyolab.com/example"},
                    },
                    {"insert": "\nUse code SNOW2027 before Jan 5!"},
                ]
            ),
        }
        text = extract_hoyolab_post_text(post)
        self.assertIn("https://act.hoyolab.com/example", text)
        self.assertIn("SNOW2027", text)
        self.assertNotEqual(text.strip(), "en-us")

    def test_prefilter_skips_admin_and_fluff_posts(self) -> None:
        self.assertTrue(should_prefilter_skip("Account Penalty Notice"))
        self.assertTrue(should_prefilter_skip('"Launch a Planet" Event Winners Announcement'))
        self.assertTrue(should_prefilter_skip('"My Planet Stamps" Sticker Pack Vol. 3'))
        self.assertFalse(should_prefilter_skip("Watch streams, earn rewards! Twitch Drops Event"))

    def test_rejects_hallucinated_promo_code_and_accepts_literal_code(self) -> None:
        now_dt = datetime(2026, 12, 27, 2, 0, 0, tzinfo=timezone.utc)
        notice = NoticePost(
            provider="hoyolab",
            post_id="999001",
            game_id="petit-planet",
            game_name="Petit Planet",
            title="New Year Gift Code",
            body="Redeem literal code HAPPY2027NY before 2027-01-10T10:59:59Z!",
            url="https://www.hoyolab.com/article/999001",
        )

        raw_llm = [
            {
                "type": "promo_code",
                "title": "Fake Code",
                "promoCode": "MADEUP999",
                "eventMode": "one_time",
                "endsAtUtc": "2027-01-10T10:59:59Z",
            },
            {
                "type": "promo_code",
                "title": "Redeem New Year Code: HAPPY2027NY",
                "subtitle": "New Year celebration gift",
                "promoCode": "happy2027ny",
                "eventMode": "one_time",
                "endsAtUtc": "2027-01-10T10:59:59+00:00",
            },
        ]

        items = sanitize_extracted_items(
            raw_llm,
            notice,
            default_reset_rule_id="petit-na-daily",
            existing_items=[],
            now_dt=now_dt,
        )
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["id"], "pp-code-happy2027ny")
        self.assertEqual(items[0]["promoCode"], "HAPPY2027NY")
        self.assertEqual(
            items[0]["externalUrl"],
            "https://planet.hoyoverse.com/en-us/redeem?code=HAPPY2027NY",
        )
        self.assertEqual(items[0]["endsAtUtc"], "2027-01-10T10:59:59Z")

    def test_deduplicates_existing_seed_items_and_drops_expired_keeps_upcoming(self) -> None:
        now_dt = datetime(2026, 12, 27, 2, 0, 0, tzinfo=timezone.utc)
        existing = [
            {
                "id": "pp-code-pepxmas1225",
                "gameId": "petit-planet",
                "kind": "event",
                "promoCode": "PEPXMAS1225",
                "title": "Redeem Holiday Code: PEPXMAS1225",
            },
            {
                "id": "pp-event-snowfall",
                "gameId": "petit-planet",
                "kind": "event",
                "title": "Season of Snowfall (v1.0 Winter Event)",
            },
        ]
        notice = NoticePost(
            provider="hoyolab",
            post_id="999002",
            game_id="petit-planet",
            game_name="Petit Planet",
            title="Winter Roundup",
            body="Code PEPXMAS1225, Season of Snowfall, expired event, and upcoming Starlight Festival.",
            url="https://www.hoyolab.com/article/999002",
        )
        raw_llm = [
            {
                "type": "promo_code",
                "title": "Holiday Code PEPXMAS1225",
                "promoCode": "PEPXMAS1225",
                "endsAtUtc": "2027-01-01T10:59:59Z",
            },
            {
                "type": "playable_event",
                "title": "Season of Snowfall Event",
                "eventMode": "daily_during_event",
                "endsAtUtc": "2027-01-15T10:59:59Z",
            },
            {
                "type": "playable_event",
                "title": "Already Ended Mini-Event",
                "eventMode": "one_time",
                "endsAtUtc": "2026-12-20T00:00:00Z",
            },
            {
                "type": "playable_event",
                "title": "Starlight Lantern Festival",
                "subtitle": "Daily festival quests",
                "eventMode": "daily_during_event",
                "startsAtUtc": "2027-01-05T11:00:00+00:00",
                "endsAtUtc": "2027-01-20T10:59:59Z",
            },
        ]

        items = sanitize_extracted_items(
            raw_llm,
            notice,
            default_reset_rule_id="petit-na-daily",
            existing_items=existing,
            now_dt=now_dt,
        )
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["title"], "Starlight Lantern Festival")
        self.assertEqual(items[0]["startsAtUtc"], "2027-01-05T11:00:00Z")
        self.assertEqual(items[0]["resetRuleId"], "petit-na-daily")
        self.assertEqual(items[0]["source"], "auto")

    def test_seen_cache_prevents_reprocessing_posts(self) -> None:
        now_dt = datetime(2026, 12, 27, 2, 0, 0, tzinfo=timezone.utc)
        bootstrap = {
            "games": [
                {
                    "id": "petit-planet",
                    "name": "Petit Planet",
                    "defaultResetRuleId": "petit-na-daily",
                    "archived": False,
                }
            ],
            "items": [],
        }
        sample_notices = [
            NoticePost(
                provider="hoyolab",
                post_id="101",
                game_id="petit-planet",
                game_name="Petit Planet",
                title="Account Penalty Notice",
                body="Banned accounts list",
                url="https://www.hoyolab.com/article/101",
            ),
            NoticePost(
                provider="hoyolab",
                post_id="102",
                game_id="petit-planet",
                game_name="Petit Planet",
                title="Twitch Drops Campaign",
                body="Watch 2 hours for rewards until 2027-01-12T00:00:00Z",
                url="https://www.hoyolab.com/article/102",
            ),
        ]

        def fake_fetch(_game, seen_map, _limit):
            return [n for n in sample_notices if n.seen_key not in seen_map]

        extractor = FakeExtractor(
            {
                "102": [
                    {
                        "type": "playable_event",
                        "title": "Petit Planet Twitch Drops",
                        "subtitle": "Watch streams for exclusive rewards",
                        "eventMode": "one_time",
                        "endsAtUtc": "2027-01-12T00:00:00Z",
                    }
                ]
            }
        )

        with tempfile.TemporaryDirectory() as tmp:
            cache_path = Path(tmp) / "discovery_seen.json"
            seen = load_seen_cache(cache_path)
            items1, proc1 = discover_for_bootstrap(
                bootstrap,
                extractor,
                seen=seen,
                fetch_notices_fn=fake_fetch,
                now_dt=now_dt,
            )
            save_seen_cache(seen, cache_path)
            self.assertEqual(proc1, 2)
            self.assertEqual(len(items1), 1)
            self.assertEqual(extractor.calls, ["102"])  # 101 skipped by prefilter

            # Second run with persisted cache must not call Ollama again
            seen2 = load_seen_cache(cache_path)
            items2, proc2 = discover_for_bootstrap(
                bootstrap,
                extractor,
                seen=seen2,
                fetch_notices_fn=fake_fetch,
                now_dt=now_dt,
            )
            self.assertEqual(proc2, 0)
            self.assertEqual(items2, [])
            self.assertEqual(extractor.calls, ["102"])

    def test_splits_twitch_drops_into_link_onetime_and_watch_daily(self) -> None:
        now_dt = datetime(2026, 12, 27, 2, 0, 0, tzinfo=timezone.utc)
        notice = NoticePost(
            provider="hoyolab",
            post_id="47757005",
            game_id="petit-planet",
            game_name="Petit Planet",
            title="Watch streams, earn rewards! Twitch Drops",
            body=(
                "Step 1: Link accounts https://hoyo.link/n6UKWGGRO\n"
                "Step 2: Watch https://www.twitch.tv/directory/category/petit-planet"
            ),
            url="https://www.hoyolab.com/article/47757005",
        )
        raw_llm = [
            {
                "type": "playable_event",
                "title": "Twitch Drops: Link Account",
                "subtitle": "Link Petit Planet and Twitch accounts once",
                "eventMode": "one_time",
                "endsAtUtc": "2027-01-06T15:59:00Z",
                "externalUrl": "https://hoyo.link/n6UKWGGRO",
            },
            {
                "type": "playable_event",
                "title": "Twitch Drops: Watch Petit Planet Streams",
                "subtitle": "Watch 15-120m total for Lucasprout x20 & mats",
                "eventMode": "daily_during_event",
                "endsAtUtc": "2027-01-06T15:59:00Z",
                "externalUrl": "https://www.twitch.tv/directory/category/petit-planet",
            },
        ]
        items = sanitize_extracted_items(
            raw_llm,
            notice,
            default_reset_rule_id="petit-na-daily",
            existing_items=[],
            now_dt=now_dt,
        )
        self.assertEqual(len(items), 2)
        self.assertEqual(items[0]["id"], "pp-auto-47757005")
        self.assertEqual(items[0]["eventMode"], "one_time")
        self.assertIsNone(items[0]["resetRuleId"])
        self.assertEqual(items[0]["externalUrl"], "https://hoyo.link/n6UKWGGRO")
        self.assertEqual(items[1]["id"], "pp-auto-47757005-1")
        self.assertEqual(items[1]["eventMode"], "daily_during_event")
        self.assertEqual(items[1]["resetRuleId"], "petit-na-daily")
        self.assertEqual(
            items[1]["externalUrl"],
            "https://www.twitch.tv/directory/category/petit-planet",
        )

    def test_create_game_auto_seeds_genshin_starter_dailies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db_file = Path(tmp) / "suzu.db"
            with patch.dict(os.environ, {"SUZU_DB_PATH": str(db_file)}, clear=False):
                db.init_db()
                db.create_game(
                    GameCreateModel(
                        id="genshin-impact",
                        name="Genshin Impact",
                        shortName="Genshin",
                        accentColor="#6EE7B7",
                        defaultResetRuleId="hoyo-na-daily",
                        sortOrder=10,
                    )
                )
                boot = db.get_bootstrap()
                gi_items = [i for i in boot["items"] if i["gameId"] == "genshin-impact"]
                gi_ids = {i["id"] for i in gi_items}
                self.assertIn("genshin-hoyolab-checkin", gi_ids)
                self.assertIn("genshin-commissions", gi_ids)
                self.assertIn("genshin-resin", gi_ids)
                self.assertIn("genshin-weekly-bosses", gi_ids)
                self.assertEqual(len(gi_items), 7)

    def test_ennead_promo_feed_dedups_variants_and_respects_seen_cache(self) -> None:
        now_dt = datetime(2026, 12, 27, 4, 0, 0, tzinfo=timezone.utc)
        sample_feed = {
            "active": [
                {
                    "code": "PJ2KEBRAYSRM",
                    "variants": ["QYJWQVRI39BE"],
                    "rewards": ["Primogem ×60", "Adventurer's Experience ×5"],
                },
                {
                    "code": "ANASTASYA",
                    "variants": [],
                    "rewards": ["Mora ×20000"],
                },
            ]
        }
        seen: dict = {}
        existing = [
            {
                "id": "gi-code-existing",
                "gameId": "genshin-impact",
                "kind": "event",
                "promoCode": "QYJWQVRI39BE",
            }
        ]
        items1, proc1 = fetch_ennead_promo_items(
            "genshin-impact",
            existing,
            seen=seen,
            now_dt=now_dt,
            fetch_json_fn=lambda _u: sample_feed,
        )
        # PJ2KEBRAYSRM skipped because variant QYJWQVRI39BE is already in Suzu; ANASTASYA imported
        self.assertEqual(proc1, 2)
        self.assertEqual(len(items1), 1)
        self.assertEqual(items1[0]["id"], "gi-code-anastasya")
        self.assertEqual(
            items1[0]["externalUrl"],
            "https://genshin.hoyoverse.com/en/gift?code=ANASTASYA",
        )
        self.assertEqual(items1[0]["subtitle"], "Mora ×20000")

        # Second run with empty existing list (e.g. user deleted ANASTASYA) must not re-add it
        items2, proc2 = fetch_ennead_promo_items(
            "genshin-impact",
            [],
            seen=seen,
            now_dt=now_dt,
            fetch_json_fn=lambda _u: sample_feed,
        )
        self.assertEqual(proc2, 0)
        self.assertEqual(items2, [])


if __name__ == "__main__":
    unittest.main()
