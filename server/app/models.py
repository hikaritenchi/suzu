"""Pydantic v2 wire models matching Suzu SPEC.md v1."""

from __future__ import annotations

from typing import Any, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

from .reset_engine import normalize_utc_str


class _SuzuBase(BaseModel):
    model_config = ConfigDict(extra="ignore")


class GameModel(_SuzuBase):
    id: str
    name: str
    shortName: str
    accentColor: str = "#7DD3FC"
    defaultResetRuleId: Optional[str] = None
    sortOrder: int = 0
    archived: bool = False


class GameCreateModel(_SuzuBase):
    id: Optional[str] = None
    name: str = Field(min_length=1, max_length=120)
    shortName: Optional[str] = Field(default=None, max_length=40)
    accentColor: str = Field(default="#7DD3FC", max_length=32)
    defaultResetRuleId: Optional[str] = None
    sortOrder: int = 0
    archived: bool = False


class GamePatchModel(_SuzuBase):
    name: Optional[str] = Field(default=None, min_length=1, max_length=120)
    shortName: Optional[str] = Field(default=None, min_length=1, max_length=40)
    accentColor: Optional[str] = Field(default=None, max_length=32)
    defaultResetRuleId: Optional[str] = None
    sortOrder: Optional[int] = None
    archived: Optional[bool] = None


class ResetRuleModel(_SuzuBase):
    id: str
    name: str
    cadence: Literal["daily", "weekly"]
    utcOffsetMinutes: int = Field(ge=-840, le=840)
    resetHour: int = Field(ge=0, le=23)
    resetMinute: int = Field(default=0, ge=0, le=59)
    resetWeekday: Optional[int] = Field(default=None, ge=1, le=7)


class ResetRuleCreateModel(_SuzuBase):
    id: Optional[str] = None
    name: str = Field(min_length=1, max_length=120)
    cadence: Literal["daily", "weekly"]
    utcOffsetMinutes: int = Field(ge=-840, le=840)
    resetHour: int = Field(ge=0, le=23)
    resetMinute: int = Field(default=0, ge=0, le=59)
    resetWeekday: Optional[int] = Field(default=None, ge=1, le=7)


class ItemModel(_SuzuBase):
    id: str
    gameId: str
    kind: Literal["routine", "event"]
    eventMode: Optional[str] = None
    title: str
    subtitle: Optional[str] = None
    promoCode: Optional[str] = None
    externalUrl: Optional[str] = None
    resetRuleId: Optional[str] = None
    targetCount: int = 1
    progressCount: int = 0
    progressUpdatedAtUtc: Optional[str] = None
    startsAtUtc: Optional[str] = None
    endsAtUtc: Optional[str] = None
    source: str = "manual"
    automationStatus: Optional[dict[str, Any]] = None
    sortOrder: int = 100
    archived: bool = False
    updatedAtUtc: str


class ItemCreateModel(_SuzuBase):
    id: Optional[str] = None
    gameId: str = Field(min_length=1, max_length=120)
    kind: Literal["routine", "event"] = "routine"
    eventMode: Optional[str] = None
    title: str = Field(min_length=1, max_length=240)
    subtitle: Optional[str] = Field(default=None, max_length=400)
    promoCode: Optional[str] = Field(default=None, max_length=120)
    externalUrl: Optional[str] = Field(default=None, max_length=1000)
    resetRuleId: Optional[str] = None
    targetCount: int = Field(default=1, ge=1, le=9999)
    progressCount: int = Field(default=0, ge=0, le=9999)
    progressUpdatedAtUtc: Optional[str] = None
    startsAtUtc: Optional[str] = None
    endsAtUtc: Optional[str] = None
    source: str = Field(default="manual", max_length=64)
    automationStatus: Optional[dict[str, Any]] = None
    sortOrder: int = 100
    archived: bool = False
    updatedAtUtc: Optional[str] = None

    @field_validator("progressUpdatedAtUtc", "startsAtUtc", "endsAtUtc", "updatedAtUtc")
    @classmethod
    def _validate_utc(cls, value: Optional[str]) -> Optional[str]:
        return normalize_utc_str(value)


class ItemPatchModel(_SuzuBase):
    gameId: Optional[str] = Field(default=None, min_length=1, max_length=120)
    kind: Optional[Literal["routine", "event"]] = None
    eventMode: Optional[str] = None
    title: Optional[str] = Field(default=None, min_length=1, max_length=240)
    subtitle: Optional[str] = Field(default=None, max_length=400)
    promoCode: Optional[str] = Field(default=None, max_length=120)
    externalUrl: Optional[str] = Field(default=None, max_length=1000)
    resetRuleId: Optional[str] = None
    targetCount: Optional[int] = Field(default=None, ge=1, le=9999)
    progressCount: Optional[int] = Field(default=None, ge=0, le=9999)
    progressUpdatedAtUtc: Optional[str] = None
    startsAtUtc: Optional[str] = None
    endsAtUtc: Optional[str] = None
    source: Optional[str] = Field(default=None, max_length=64)
    automationStatus: Optional[dict[str, Any]] = None
    sortOrder: Optional[int] = None
    archived: Optional[bool] = None

    @field_validator("progressUpdatedAtUtc", "startsAtUtc", "endsAtUtc")
    @classmethod
    def _validate_utc(cls, value: Optional[str]) -> Optional[str]:
        return normalize_utc_str(value)


class ItemActionModel(_SuzuBase):
    action: Literal["toggle", "increment", "complete", "reset"] = "toggle"


class ImportPayloadModel(_SuzuBase):
    games: list[GameCreateModel] = Field(default_factory=list)
    resetRules: list[ResetRuleCreateModel] = Field(default_factory=list)
    items: list[ItemCreateModel] = Field(default_factory=list)


class HoyolabCookieUpsertModel(_SuzuBase):
    cookieHeader: Optional[str] = Field(default=None, max_length=16384)
    cookies: Optional[dict[str, str]] = None
    source: str = Field(default="extension", max_length=32)
