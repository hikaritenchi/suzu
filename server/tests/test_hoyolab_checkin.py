"""Unit tests for Suzu HoYoLAB cookie store and deadline-fallback check-in worker."""

from __future__ import annotations

import os
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from app import hoyolab_store
from workers.hoyolab_checkin import PROFILES, check_in_profile

HOYOLAB_RULE = {
    "id": "hoyolab-daily",
    "name": "HoYoLAB Web (00:00 UTC+8)",
    "cadence": "daily",
    "utcOffsetMinutes": 480,
    "resetHour": 0,
    "resetMinute": 0,
    "resetWeekday": None,
}


class FakeSuzuClient:
    def __init__(self) -> None:
        self.completed: list[str] = []
        self.patches: list[tuple[str, dict]] = []

    def complete_item(self, item_id: str) -> dict:
        self.completed.append(item_id)
        return {"ok": True}

    def patch_item(self, item_id: str, patch_body: dict) -> dict:
        self.patches.append((item_id, patch_body))
        return {"ok": True}


class FakeHoyolabClient:
    def __init__(self, info_responses: list[dict], sign_response: dict | None = None) -> None:
        self._infos = list(info_responses)
        self._sign = sign_response or {"retcode": 0, "message": "OK", "data": {}}
        self.info_calls = 0
        self.sign_calls = 0

    def get_info(self, _profile) -> dict:
        self.info_calls += 1
        return self._infos.pop(0)

    def post_sign(self, _profile) -> dict:
        self.sign_calls += 1
        return self._sign


class HoyolabStoreTests(unittest.TestCase):
    def test_save_and_redacted_status(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            db_file = Path(tmp) / "suzu.db"
            with patch.dict(os.environ, {"SUZU_DB_PATH": str(db_file)}, clear=False):
                saved = hoyolab_store.save_cookie(
                    cookies={
                        "ltoken_v2": "v2_secret_token_value",
                        "ltuid_v2": "12345678",
                        "unrelated_cookie": "ignored",
                    },
                    source="extension",
                )
                self.assertTrue(saved["configured"])
                self.assertEqual(saved["accountHint"], "***5678")
                self.assertNotIn("v2_secret_token_value", str(saved))

                status = hoyolab_store.get_cookie_status(env={})
                self.assertTrue(status["configured"])
                self.assertEqual(status["source"], "extension")
                self.assertNotIn("v2_secret_token_value", str(status))

                loaded = hoyolab_store.load_cookie_header(env={})
                self.assertIsNotNone(loaded)
                self.assertIn("ltoken_v2=v2_secret_token_value", loaded)
                self.assertNotIn("unrelated_cookie", loaded)

    def test_rejects_incomplete_cookie(self) -> None:
        with self.assertRaises(ValueError):
            hoyolab_store.normalize_cookie_payload(cookie_header="foo=bar; baz=qux")


class HoyolabWorkerTimingTests(unittest.TestCase):
    def _base_item(self, progress_count: int = 0, updated_at: str | None = None) -> dict:
        return {
            "id": "pp-hoyolab-checkin",
            "gameId": "petit-planet",
            "kind": "routine",
            "eventMode": None,
            "title": "HoYoLAB Daily Check-In",
            "externalUrl": PROFILES[0].web_url,
            "resetRuleId": "hoyolab-daily",
            "targetCount": 1,
            "progressCount": progress_count,
            "progressUpdatedAtUtc": updated_at,
            "automationStatus": None,
        }

    def test_skips_when_already_completed_in_current_window(self) -> None:
        # 00:00 UTC+8 is 16:00 UTC; 18:00 UTC is 2h into current window
        now_dt = datetime(2026, 12, 26, 18, 0, 0, tzinfo=timezone.utc)
        item = self._base_item(progress_count=1, updated_at="2026-12-26T17:00:00Z")
        hoyo = FakeHoyolabClient([])
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            item,
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            now_dt=now_dt,
        )
        self.assertEqual(res, "already_completed_locally")
        self.assertEqual(hoyo.info_calls, 0)

    def test_waits_during_30_minute_post_reset_buffer(self) -> None:
        # 16:15 UTC = 00:15 UTC+8 (only 15m after reset)
        now_dt = datetime(2026, 12, 26, 16, 15, 0, tzinfo=timezone.utc)
        hoyo = FakeHoyolabClient([])
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            self._base_item(),
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            within_hours=0.0,
            min_after_reset_minutes=30.0,
            now_dt=now_dt,
        )
        self.assertEqual(res, "waiting_post_reset_buffer")
        self.assertEqual(hoyo.info_calls, 0)

    def test_defers_to_extension_when_more_than_3_hours_remain(self) -> None:
        # 20:00 UTC = 04:00 UTC+8 (20h left before next reset -> > 3h cutoff)
        now_dt = datetime(2026, 12, 26, 20, 0, 0, tzinfo=timezone.utc)
        hoyo = FakeHoyolabClient([])
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            self._base_item(),
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            within_hours=3.0,
            now_dt=now_dt,
        )
        self.assertEqual(res, "waiting_for_extension_window")
        self.assertEqual(hoyo.info_calls, 0)

    def test_claims_during_final_3_hour_rescue_window(self) -> None:
        # 14:00 UTC = 22:00 UTC+8 (only 2h left before 00:00 UTC+8 reset)
        now_dt = datetime(2026, 12, 27, 14, 0, 0, tzinfo=timezone.utc)
        hoyo = FakeHoyolabClient(
            info_responses=[
                {"retcode": 0, "data": {"is_sign": False, "total_sign_day": 5}},
                {"retcode": 0, "data": {"is_sign": True, "total_sign_day": 6}},
            ],
            sign_response={"retcode": 0, "data": {"gt_result": {"is_risk": False}}},
        )
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            self._base_item(),
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            within_hours=3.0,
            now_dt=now_dt,
        )
        self.assertEqual(res, "signed")
        self.assertEqual(suzu.completed, ["pp-hoyolab-checkin"])
        self.assertIsNone(suzu.patches[-1][1]["automationStatus"])

    def test_sets_needs_reauth_on_minus_100(self) -> None:
        now_dt = datetime(2026, 12, 27, 14, 30, 0, tzinfo=timezone.utc)
        hoyo = FakeHoyolabClient(
            info_responses=[{"retcode": -100, "message": "Not logged in"}]
        )
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            self._base_item(),
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            within_hours=3.0,
            now_dt=now_dt,
        )
        self.assertEqual(res, "needs_reauth")
        self.assertEqual(suzu.patches[-1][1]["automationStatus"]["state"], "needs_reauth")

    def test_sets_captcha_blocked_on_silent_risk(self) -> None:
        now_dt = datetime(2026, 12, 27, 14, 30, 0, tzinfo=timezone.utc)
        hoyo = FakeHoyolabClient(
            info_responses=[
                {"retcode": 0, "data": {"is_sign": False}},
                {"retcode": 0, "data": {"is_sign": False}},
            ],
            sign_response={"retcode": 0, "data": {"gt_result": {"is_risk": True}}},
        )
        suzu = FakeSuzuClient()

        res = check_in_profile(
            PROFILES[0],
            self._base_item(),
            {"hoyolab-daily": HOYOLAB_RULE},
            hoyo,
            suzu,
            within_hours=3.0,
            now_dt=now_dt,
        )
        self.assertEqual(res, "captcha_blocked")
        self.assertEqual(suzu.completed, [])
        self.assertEqual(suzu.patches[-1][1]["automationStatus"]["state"], "captcha_blocked")


if __name__ == "__main__":
    unittest.main()
