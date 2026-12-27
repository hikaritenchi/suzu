"""Unit tests for Suzu HoYoLAB Real-Time Notes (`dailyNote`) poller."""

from __future__ import annotations

import unittest
from datetime import datetime, timezone

from workers.hoyolab_notes import (
    apply_planned_updates,
    plan_genshin_updates,
    plan_hsr_updates,
    plan_zzz_updates,
)

HOYO_DAILY = {
    "id": "hoyo-na-daily",
    "cadence": "daily",
    "utcOffsetMinutes": -300,
    "resetHour": 4,
    "resetMinute": 0,
    "resetWeekday": None,
}

HOYO_WEEKLY = {
    "id": "hoyo-na-weekly",
    "cadence": "weekly",
    "utcOffsetMinutes": -300,
    "resetHour": 4,
    "resetMinute": 0,
    "resetWeekday": 1,
}


class HoyolabNotesTests(unittest.TestCase):
    def test_plan_genshin_updates_from_live_shape(self) -> None:
        sample = {
            "current_resin": 160,
            "max_resin": 200,
            "resin_recovery_time": "19200",  # 5h 20m
            "finished_task_num": 4,
            "total_task_num": 4,
            "is_extra_task_reward_received": True,
            "current_home_coin": 2400,
            "max_home_coin": 2400,
            "max_expedition_num": 5,
            "expeditions": [{"status": "Ongoing"} for _ in range(5)],
            "remain_resin_discount_num": 1,
            "resin_discount_num_limit": 3,
            "transformer": {
                "obtained": True,
                "recovery_time": {"Day": 0, "Hour": 0, "Minute": 0, "reached": True},
            },
        }
        planned = plan_genshin_updates(sample)
        self.assertEqual(planned["genshin-resin"]["subtitle"], "160/200 Original Resin • Full in 5h 20m")
        self.assertEqual(planned["genshin-resin"]["auto_progress"], 0)
        self.assertEqual(planned["genshin-commissions"]["auto_progress"], 1)
        self.assertIn("Katheryne claimed", planned["genshin-commissions"]["subtitle"])
        self.assertEqual(planned["genshin-teapot"]["subtitle"], "2400/2400 Realm Currency (Full!)")
        self.assertEqual(planned["genshin-expeditions"]["auto_progress"], 1)
        self.assertEqual(planned["genshin-weekly-bosses"]["auto_progress"], 2)
        self.assertIn("Ready!", planned["genshin-weekly-reputation"]["subtitle"])

    def test_plan_hsr_and_zzz_updates(self) -> None:
        hsr = plan_hsr_updates(
            {
                "current_stamina": 300,
                "max_stamina": 300,
                "stamina_recover_time": 0,
                "current_reserve_stamina": 2400,
                "current_train_score": 500,
                "max_train_score": 500,
                "total_expedition_num": 4,
                "expeditions": [{"status": "Finished"}, {"status": "Ongoing"}],
                "weekly_cocoon_cnt": 2,
                "weekly_cocoon_limit": 3,
                "rogue_tourn_weekly_cur": 1000,
                "rogue_tourn_weekly_max": 1000,
            }
        )
        self.assertIn("300/300 Power (Capped!)", hsr["hsr-trailblaze-power"]["subtitle"])
        self.assertEqual(hsr["hsr-daily-training"]["auto_progress"], 1)
        self.assertEqual(hsr["hsr-echo-of-war"]["auto_progress"], 1)
        self.assertEqual(hsr["hsr-divergent-universe"]["auto_progress"], 1)

        zzz = plan_zzz_updates(
            {
                "energy": {"progress": {"current": 120, "max": 240}, "restore": 43200},
                "vitality": {"current": 400, "max": 400},
                "card_sign": "CardSignDone",
                "vhs_sale": {"sale_state": "SaleStateDone"},
                "cafe_state": "CafeStateDone",
                "bounty_commission": {"num": 4, "total": 4},
            }
        )
        self.assertIn("120/240 Battery", zzz["zzz-battery"]["subtitle"])
        self.assertEqual(zzz["zzz-battery"]["auto_progress"], 1)
        self.assertEqual(zzz["zzz-errands"]["auto_progress"], 1)
        self.assertEqual(zzz["zzz-hollow-zero"]["auto_progress"], 1)

    def test_never_unchecks_manually_completed_item(self) -> None:
        now_dt = datetime(2026, 12, 27, 4, 0, 0, tzinfo=timezone.utc)
        items_by_id = {
            "genshin-resin": {
                "id": "genshin-resin",
                "kind": "routine",
                "resetRuleId": "hoyo-na-daily",
                "targetCount": 1,
                "progressCount": 1,
                "progressUpdatedAtUtc": "2026-12-27T03:00:00Z",  # Within current window
                "subtitle": "Old subtitle",
                "archived": False,
            },
            "genshin-weekly-bosses": {
                "id": "genshin-weekly-bosses",
                "kind": "routine",
                "resetRuleId": "hoyo-na-weekly",
                "targetCount": 3,
                "progressCount": 0,
                "progressUpdatedAtUtc": None,
                "subtitle": "3 half-cost weekly boss claims",
                "archived": False,
            },
        }
        planned = {
            "genshin-resin": {"subtitle": "200/200 Original Resin (Capped!)", "auto_progress": 0},
            "genshin-weekly-bosses": {"subtitle": "2/3 half-cost bosses claimed (1 left)", "auto_progress": 2},
        }
        patches: dict[str, dict] = {}
        count = apply_planned_updates(
            planned,
            items_by_id,
            {"hoyo-na-daily": HOYO_DAILY, "hoyo-na-weekly": HOYO_WEEKLY},
            lambda iid, fields: patches.__setitem__(iid, fields),
            now_dt=now_dt,
        )
        self.assertEqual(count, 2)
        # Resin subtitle updated, but manual checkmark was NOT reset to 0!
        self.assertEqual(patches["genshin-resin"], {"subtitle": "200/200 Original Resin (Capped!)"})
        # Weekly bosses advanced 0 -> 2
        self.assertEqual(patches["genshin-weekly-bosses"]["progressCount"], 2)


if __name__ == "__main__":
    unittest.main()
