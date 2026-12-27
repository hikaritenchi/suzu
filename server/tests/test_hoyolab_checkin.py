"""Unit tests for Suzu v1.1 HoYoLAB daily check-in worker."""

from __future__ import annotations

import unittest
from datetime import datetime, timezone
from typing import Any

from workers.hoyolab_checkin import (
    PETIT_PLANET_CHECKIN_URL,
    PROFILES,
    build_cookie_header,
    check_in_profile,
)


class _FakeHoyoClient:
    def __init__(
        self,
        info_responses: list[dict[str, Any]],
        sign_response: dict[str, Any] | None = None,
    ) -> None:
        self._info_responses = list(info_responses)
        self._sign_response = sign_response or {"retcode": 0, "message": "OK", "data": {}}
        self.info_calls = 0
        self.sign_calls = 0

    def get_info(self, _profile: Any) -> dict[str, Any]:
        self.info_calls += 1
        if len(self._info_responses) > 1:
            return self._info_responses.pop(0)
        return self._info_responses[0]

    def post_sign(self, _profile: Any) -> dict[str, Any]:
        self.sign_calls += 1
        return self._sign_response


class _FakeSuzuClient:
    def __init__(self) -> None:
        self.completed: list[str] = []
        self.patches: list[tuple[str, dict[str, Any]]] = []

    def complete_item(self, item_id: str) -> dict[str, Any]:
        self.completed.append(item_id)
        return {"item": {"id": item_id}}

    def patch_item(self, item_id: str, patch: dict[str, Any]) -> dict[str, Any]:
        self.patches.append((item_id, patch))
        return {"item": {"id": item_id, **patch}}


class HoyolabCheckinTests(unittest.TestCase):
    def setUp(self) -> None:
        self.profile = PROFILES[0]  # pp-hoyolab-checkin
        self.rules = {
            "hoyolab-daily": {
                "id": "hoyolab-daily",
                "name": "HoYoLAB Web (00:00 UTC+8)",
                "cadence": "daily",
                "utcOffsetMinutes": 480,
                "resetHour": 0,
                "resetMinute": 0,
                "resetWeekday": None,
            }
        }
        self.base_item: dict[str, Any] = {
            "id": "pp-hoyolab-checkin",
            "gameId": "petit-planet",
            "kind": "routine",
            "title": "HoYoLAB Daily Check-In",
            "externalUrl": "https://www.hoyolab.com/",
            "resetRuleId": "hoyolab-daily",
            "targetCount": 1,
            "progressCount": 0,
            "progressUpdatedAtUtc": None,
            "automationStatus": None,
        }
        self.now = datetime(2026, 12, 26, 16, 10, 0, tzinfo=timezone.utc)

    def test_build_cookie_header_formats(self) -> None:
        self.assertEqual(
            build_cookie_header({"HOYOLAB_COOKIE": '"Cookie: ltoken_v2=abc; ltuid_v2=123"'}),
            "ltoken_v2=abc; ltuid_v2=123",
        )
        self.assertEqual(
            build_cookie_header({"HOYOLAB_COOKIE": "Cookie: ltoken_v2=abc; ltuid_v2=123"}),
            "ltoken_v2=abc; ltuid_v2=123",
        )
        self.assertEqual(
            build_cookie_header(
                {
                    "HOYOLAB_LTOKEN_V2": "tok",
                    "HOYOLAB_LTUID_V2": "42",
                    "HOYOLAB_LTMID_V2": "mid_x",
                }
            ),
            "ltoken_v2=tok; ltuid_v2=42; ltmid_v2=mid_x",
        )
        self.assertIsNone(build_cookie_header({"HOYOLAB_LTUID_V2": "42"}))

    def test_fresh_sign_verified_marks_complete_and_clears_alert(self) -> None:
        hoyo = _FakeHoyoClient(
            info_responses=[
                {"retcode": 0, "data": {"is_sign": False, "total_sign_day": 5}},
                {"retcode": 0, "data": {"is_sign": True, "total_sign_day": 6}},
            ],
            sign_response={"retcode": 0, "message": "OK", "data": {"gt_result": {"is_risk": False, "risk_code": 0}}},
        )
        suzu = _FakeSuzuClient()

        outcome = check_in_profile(
            self.profile, self.base_item, self.rules, hoyo, suzu, now_dt=self.now
        )

        self.assertEqual(outcome, "signed")
        self.assertEqual(hoyo.info_calls, 2)
        self.assertEqual(hoyo.sign_calls, 1)
        self.assertEqual(suzu.completed, ["pp-hoyolab-checkin"])
        self.assertEqual(
            suzu.patches[-1],
            (
                "pp-hoyolab-checkin",
                {
                    "externalUrl": PETIT_PLANET_CHECKIN_URL,
                    "automationStatus": None,
                },
            ),
        )

    def test_retcode_minus_100_sets_needs_reauth(self) -> None:
        hoyo = _FakeHoyoClient(
            info_responses=[{"retcode": -100, "message": "Not logged in", "data": None}]
        )
        suzu = _FakeSuzuClient()

        outcome = check_in_profile(
            self.profile, self.base_item, self.rules, hoyo, suzu, now_dt=self.now
        )

        self.assertEqual(outcome, "needs_reauth")
        self.assertEqual(suzu.completed, [])
        self.assertEqual(
            suzu.patches[-1][1]["automationStatus"]["state"], "needs_reauth"
        )

    def test_explicit_gt_result_risk_sets_captcha_blocked(self) -> None:
        hoyo = _FakeHoyoClient(
            info_responses=[{"retcode": 0, "data": {"is_sign": False}}],
            sign_response={
                "retcode": 0,
                "message": "OK",
                "data": {"gt_result": {"is_risk": True, "risk_code": 5001, "challenge": "abc"}},
            },
        )
        suzu = _FakeSuzuClient()

        outcome = check_in_profile(
            self.profile, self.base_item, self.rules, hoyo, suzu, now_dt=self.now
        )

        self.assertEqual(outcome, "captcha_blocked")
        self.assertEqual(suzu.completed, [])
        self.assertEqual(
            suzu.patches[-1][1]["automationStatus"]["state"], "captcha_blocked"
        )

    def test_silent_captcha_caught_by_post_sign_info_check(self) -> None:
        hoyo = _FakeHoyoClient(
            info_responses=[
                {"retcode": 0, "data": {"is_sign": False}},
                {"retcode": 0, "data": {"is_sign": False}},
            ],
            sign_response={"retcode": 0, "message": "OK", "data": {}},
        )
        suzu = _FakeSuzuClient()

        outcome = check_in_profile(
            self.profile, self.base_item, self.rules, hoyo, suzu, now_dt=self.now
        )

        self.assertEqual(outcome, "captcha_blocked")
        self.assertEqual(suzu.completed, [])
        self.assertEqual(hoyo.info_calls, 2)
        self.assertEqual(
            suzu.patches[-1][1]["automationStatus"]["state"], "captcha_blocked"
        )


if __name__ == "__main__":
    unittest.main()
