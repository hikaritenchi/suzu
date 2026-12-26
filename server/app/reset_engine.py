"""Deterministic UTC timestamp normalization and reset window math for Suzu."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Any, Mapping, Optional

UTC_FMT = "%Y-%m-%dT%H:%M:%SZ"


def utc_now() -> datetime:
    """Return current UTC datetime truncated to whole seconds."""
    return datetime.now(timezone.utc).replace(microsecond=0)


def format_utc(dt: datetime) -> str:
    """Format a datetime strictly as YYYY-MM-DDTHH:MM:SSZ."""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)
    return dt.strftime(UTC_FMT)


def utc_now_str() -> str:
    """Return current UTC timestamp formatted strictly as YYYY-MM-DDTHH:MM:SSZ."""
    return format_utc(utc_now())


def parse_utc(val: str) -> datetime:
    """Parse an ISO-8601 timestamp string into an aware UTC datetime."""
    if not isinstance(val, str) or not val.strip():
        raise ValueError("Timestamp must be a non-empty ISO-8601 string")
    raw = val.strip()
    if raw.endswith("Z") or raw.endswith("z"):
        raw = raw[:-1] + "+00:00"
    dt = datetime.fromisoformat(raw)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)
    return dt


def normalize_utc_str(val: Optional[str]) -> Optional[str]:
    """Normalize an optional ISO-8601 string to strict YYYY-MM-DDTHH:MM:SSZ."""
    if val is None:
        return None
    if not isinstance(val, str):
        raise ValueError("Timestamp must be a string or null")
    stripped = val.strip()
    if not stripped:
        return None
    return format_utc(parse_utc(stripped))


def compute_reset_window(
    now_utc: datetime,
    rule: Mapping[str, Any],
) -> tuple[datetime, datetime]:
    """Compute (window_start_utc, next_reset_utc) for a fixed-offset reset rule.

    Matches SPEC.md v1 Section 4.B.3 verbatim.
    """
    if now_utc.tzinfo is None:
        now_utc = now_utc.replace(tzinfo=timezone.utc)
    else:
        now_utc = now_utc.astimezone(timezone.utc)

    offset = timedelta(minutes=int(rule["utcOffsetMinutes"]))
    shifted_now = now_utc + offset
    reset_hour = int(rule["resetHour"])
    reset_minute = int(rule.get("resetMinute") or 0)
    cadence = rule["cadence"]

    if cadence == "daily":
        anchor = shifted_now.replace(
            hour=reset_hour,
            minute=reset_minute,
            second=0,
            microsecond=0,
        )
        window_start_shifted = (
            anchor - timedelta(days=1) if shifted_now < anchor else anchor
        )
        window_end_shifted = window_start_shifted + timedelta(days=1)
    elif cadence == "weekly":
        weekday = int(rule.get("resetWeekday") or 1)
        days_since = (shifted_now.isoweekday() - weekday + 7) % 7
        candidate_day = shifted_now.replace(
            hour=0,
            minute=0,
            second=0,
            microsecond=0,
        ) - timedelta(days=days_since)
        anchor = candidate_day + timedelta(hours=reset_hour, minutes=reset_minute)
        window_start_shifted = (
            anchor - timedelta(days=7) if shifted_now < anchor else anchor
        )
        window_end_shifted = window_start_shifted + timedelta(days=7)
    else:
        raise ValueError(f"Unsupported cadence: {cadence!r}")

    window_start_utc = window_start_shifted - offset
    next_reset_utc = window_end_shifted - offset
    return window_start_utc, next_reset_utc


def compute_effective_count(
    item: Mapping[str, Any],
    rules_by_id: Mapping[str, Mapping[str, Any]],
    now_utc: datetime,
) -> int:
    """Evaluate effective progressCount at now_utc per SPEC.md v1 Section 4.B.4."""
    progress = max(0, int(item.get("progressCount") or 0))
    reset_rule_id = item.get("resetRuleId")

    if (
        item.get("kind") == "event" and item.get("eventMode") == "one_time"
    ) or not reset_rule_id:
        return progress

    rule = rules_by_id.get(reset_rule_id)
    if not rule:
        return progress

    window_start_utc, _ = compute_reset_window(now_utc, rule)
    updated_raw = item.get("progressUpdatedAtUtc")
    if not updated_raw:
        return 0
    try:
        updated_dt = parse_utc(updated_raw)
    except ValueError:
        return 0

    if updated_dt < window_start_utc:
        return 0
    return progress
