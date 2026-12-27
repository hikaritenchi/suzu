"""Suzu v1.1 Event & Promo Code Discovery Worker (powered by local Ollama LLM).

Polls official game news feeds for active games registered in Suzu (HoYoLAB
official news JSON API for Petit Planet, Genshin Impact, Honkai: Star Rail,
and Zenless Zone Zero; Lodestone Topics API for Final Fantasy XIV), runs a
local Ollama model (default `gemma4:12b`) on newly seen posts to extract only
actionable promo codes and playable time-limited reward events, and upserts
them non-destructively into Suzu via `POST /api/import` (`source="auto"`).
"""

from __future__ import annotations

import argparse
import html
import json
import logging
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import datetime, timezone
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any, Mapping, Optional

SERVER_DIR = Path(__file__).resolve().parent.parent
LOGS_DIR = SERVER_DIR / "logs"

if str(SERVER_DIR) not in sys.path:
    sys.path.insert(0, str(SERVER_DIR))

from app import db
from app.reset_engine import format_utc, normalize_utc_str, parse_utc, utc_now, utc_now_str

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)

HOYOLAB_GAME_GIDS: dict[str, int] = {
    "petit-planet": 10,
    "genshin-impact": 2,
    "genshin": 2,
    "honkai-star-rail": 6,
    "hsr": 6,
    "zenless-zone-zero": 8,
    "zzz": 8,
}

FFXIV_GAME_IDS = {"ffxiv", "final-fantasy-xiv"}

GAME_ID_PREFIXES: dict[str, str] = {
    "petit-planet": "pp",
    "genshin-impact": "gi",
    "genshin": "gi",
    "honkai-star-rail": "hsr",
    "hsr": "hsr",
    "zenless-zone-zero": "zzz",
    "zzz": "zzz",
    "ffxiv": "ffxiv",
    "final-fantasy-xiv": "ffxiv",
}

REDEEM_URL_TEMPLATES: dict[str, str] = {
    "petit-planet": "https://planet.hoyoverse.com/en-us/redeem?code={code}",
    "genshin-impact": "https://genshin.hoyoverse.com/en/gift?code={code}",
    "genshin": "https://genshin.hoyoverse.com/en/gift?code={code}",
    "honkai-star-rail": "https://hsr.hoyoverse.com/gift?code={code}",
    "hsr": "https://hsr.hoyoverse.com/gift?code={code}",
    "zenless-zone-zero": "https://zenless.hoyoverse.com/redemption?code={code}",
    "zzz": "https://zenless.hoyoverse.com/redemption?code={code}",
}

ENNEAD_CODE_FEEDS: dict[str, str] = {
    "genshin-impact": "https://api.ennead.cc/mihoyo/genshin/codes",
    "genshin": "https://api.ennead.cc/mihoyo/genshin/codes",
    "honkai-star-rail": "https://api.ennead.cc/mihoyo/starrail/codes",
    "hsr": "https://api.ennead.cc/mihoyo/starrail/codes",
    "zenless-zone-zero": "https://api.ennead.cc/mihoyo/zenless/codes",
    "zzz": "https://api.ennead.cc/mihoyo/zenless/codes",
}

PREMIUM_REWARD_KEYWORDS = ("primogem", "stellar jade", "polychrome", "lucasprout", "intertwined", "master tape")

SKIP_TITLE_KEYWORDS = (
    "account penalty",
    "winners announcement",
    "winner announcement",
    "sticker pack",
    "fan creations guide",
    "wallpaper",
    "soundtrack",
    " ost ",
    "gameplay trailer",
    "character demo",
    "character trailer",
    "bug fix",
    "known issues",
    "shop lookup now available",
    "content submission event",
    "fan art",
    "cosplay contest",
)

PROMO_CODE_RE = re.compile(r"^[A-Z0-9]{5,24}$")
HTML_TAG_RE = re.compile(r"<[^>]+>")
NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")
TITLE_STOPWORDS = {
    "the",
    "and",
    "for",
    "with",
    "now",
    "live",
    "event",
    "prize",
    "reward",
    "version",
    "details",
    "calendar",
    "is",
    "here",
    "petit",
    "planet",
    "genshin",
    "impact",
    "honkai",
    "star",
    "rail",
    "zenless",
    "zone",
    "zero",
    "ffxiv",
    "v1",
}

SYSTEM_PROMPT = """You extract ONLY actionable time-limited game events and literal promo/redemption codes from official game news posts into strict JSON.

Return ONLY a JSON object with shape:
{
  "items": [
    {
      "type": "promo_code" | "playable_event",
      "title": "Concise player-facing title (max 80 chars)",
      "subtitle": "Short reward or action summary (max 100 chars) or null",
      "promoCode": "LITERAL_CODE_PRINTED_IN_TEXT or null",
      "eventMode": "one_time" | "daily_during_event",
      "startsAtUtc": "YYYY-MM-DDTHH:MM:SSZ or null",
      "endsAtUtc": "YYYY-MM-DDTHH:MM:SSZ or null",
      "externalUrl": "https://... or null"
    }
  ]
}

STRICT FILTERING RULES:
1. INCLUDE ONLY:
   - Literal promo/redemption codes explicitly printed in the post (type="promo_code", eventMode="one_time", promoCode="<EXACT CODE>"). NEVER invent, guess, or placeholder a promoCode! If a post only says "participate to unlock a redemption code" without printing the actual code string, set promoCode=null and treat it as type="playable_event" ONLY if every participant gets a guaranteed in-game reward.
   - Playable time-limited reward events with a deadline (in-game seasonal events, limited web reward events, Twitch Drops reward campaigns, FFXIV seasonal/Moogle Treasure Trove events).
2. EVENT MODE SELECTION ("one_time" vs "daily_during_event"):
   - DEFAULT to eventMode="one_time" for any event, code, web/social participation reward, account-linking step, or cumulative Twitch Drops watch campaign that only needs to be completed ONCE per campaign (for example, "All participants are guaranteed to receive X").
   - Use eventMode="daily_during_event" ONLY when the event explicitly requires or benefits from daily recurring tasks/check-ins (daily web mini-game stamina/check-ins or in-game daily event quests).
3. MULTI-STEP / TWITCH DROPS DECOMPOSITION (2 TASKS):
   - When a Twitch Drops campaign (or multi-step event) gives BOTH a one-time account-linking URL AND a Twitch category/stream watch URL (or recurring daily play URL), return TWO items in "items":
     1) type="playable_event", eventMode="one_time", title="Twitch Drops: Link Account", subtitle="Link game & Twitch accounts once before watching", externalUrl="<account-link URL>"
     2) type="playable_event", eventMode="one_time", title="Twitch Drops: Watch <Game> Streams", subtitle="<watch duration & key rewards>", externalUrl="<https://www.twitch.tv/directory/category/... URL>"
4. EXCLUDE (return {"items": []}):
   - Gacha/banner/wish/warp announcements, character or weapon trials, paid Battle Pass / Travel Pass / store sales.
   - Pure RNG sweepstakes, raffles, giveaways, or art/video/content submission contests where rewards only go to a limited number of randomly selected winners ("randomly selected as winners", "winning spots", "total prize pool", "win a share of", "lucky winners", "submission event") with NO guaranteed in-game reward for all participants. (Note: if a post guarantees an in-game reward to ALL participants AND also mentions a bonus merchandise lucky draw, KEEP the guaranteed participation reward as eventMode="one_time".)
   - Permanent game features, tools, trailers, merch, maintenance, bug fixes, or posts with NO actionable time-limited reward.
5. TIMESTAMPS:
   - Always format startsAtUtc and endsAtUtc strictly as UTC ISO-8601 YYYY-MM-DDTHH:MM:SSZ (convert UTC-5 / UTC+8 / PST / JST offsets accurately to UTC).
   - If the post announces a future event ahead of launch, ALWAYS populate startsAtUtc.
   - If no deadline is stated at all, set endsAtUtc to null.
6. Keep titles clean (no emojis or "[Prize Event]" clutter). Return {"items": []} if nothing qualifies."""


@dataclass
class NoticePost:
    provider: str
    post_id: str
    game_id: str
    game_name: str
    title: str
    body: str
    url: str
    published_at_utc: Optional[str] = None
    event_start_utc: Optional[str] = None
    event_end_utc: Optional[str] = None

    @property
    def seen_key(self) -> str:
        return f"{self.provider}:{self.post_id}"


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
    logger = logging.getLogger("suzu.event_discovery")
    logger.setLevel(logging.INFO)
    if not logger.handlers:
        file_handler = RotatingFileHandler(
            LOGS_DIR / "event_discovery.log",
            maxBytes=1_500_000,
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


def get_seen_cache_path() -> Path:
    path = db.get_db_path().parent / "discovery_seen.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    return path


def load_seen_cache(cache_path: Optional[Path] = None) -> dict[str, dict[str, Any]]:
    path = cache_path or get_seen_cache_path()
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return data
    except Exception:
        return {}
    return {}


def save_seen_cache(
    seen: dict[str, dict[str, Any]],
    cache_path: Optional[Path] = None,
    max_entries: int = 500,
) -> None:
    path = cache_path or get_seen_cache_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    if len(seen) > max_entries:
        sorted_items = sorted(
            seen.items(),
            key=lambda kv: str(kv[1].get("seenAtUtc") or ""),
            reverse=True,
        )[:max_entries]
        seen = dict(sorted_items)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(seen, indent=2, ensure_ascii=False), encoding="utf-8")
    tmp.replace(path)


def _unix_to_utc_str(raw_ts: Any) -> Optional[str]:
    try:
        ts = int(raw_ts)
    except (TypeError, ValueError):
        return None
    if ts <= 0:
        return None
    return format_utc(datetime.fromtimestamp(ts, tz=timezone.utc))


def extract_hoyolab_post_text(post_obj: Mapping[str, Any]) -> str:
    """Extract clean text and inline URLs from HoYoLAB structured_content / content / desc."""
    parts: list[str] = []
    structured_raw = post_obj.get("structured_content")
    if isinstance(structured_raw, str) and structured_raw.strip():
        try:
            ops = json.loads(structured_raw)
            if isinstance(ops, list):
                for op in ops:
                    if not isinstance(op, Mapping):
                        continue
                    ins = op.get("insert")
                    if isinstance(ins, str):
                        attrs = op.get("attributes")
                        link = attrs.get("link") if isinstance(attrs, Mapping) else None
                        if isinstance(link, str) and link.startswith(("http://", "https://")):
                            clean_txt = ins.strip()
                            if clean_txt and link not in clean_txt:
                                parts.append(f"{ins} ({link})")
                            else:
                                parts.append(ins)
                        else:
                            parts.append(ins)
        except json.JSONDecodeError:
            pass

    text = "".join(parts).strip()
    if not text:
        raw_content = str(post_obj.get("content") or "").strip()
        if raw_content and raw_content.lower() not in ("en-us", "zh-cn", "ja-jp", "ko-kr"):
            text = html.unescape(HTML_TAG_RE.sub(" ", raw_content)).strip()

    desc = str(post_obj.get("desc") or "").strip()
    if desc and desc[:80] not in text:
        text = f"{desc}\n\n{text}".strip() if text else desc

    return re.sub(r"[ \t]+\n", "\n", re.sub(r"\n{3,}", "\n\n", text)).strip()


def should_prefilter_skip(title: str) -> bool:
    padded = f" {title.lower()} "
    return any(kw in padded for kw in SKIP_TITLE_KEYWORDS)


def _hoyolab_request(url: str, timeout: float = 12.0) -> dict[str, Any]:
    headers = {
        "User-Agent": USER_AGENT,
        "Referer": "https://www.hoyolab.com/",
        "Origin": "https://www.hoyolab.com",
        "x-rpc-language": "en-us",
        "x-rpc-client_type": "4",
    }
    req = urllib.request.Request(url, headers=headers, method="GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def fetch_hoyolab_notices(
    game_id: str,
    game_name: str,
    gid: int,
    *,
    per_type: int = 5,
    max_total: int = 8,
    seen: Optional[Mapping[str, Any]] = None,
    logger: Optional[logging.Logger] = None,
) -> list[NoticePost]:
    log = logger or logging.getLogger("suzu.event_discovery")
    seen_map = seen or {}
    candidates: dict[str, tuple[int, str]] = {}

    # Poll Events (type=2), Info (type=3), and Notices (type=1)
    for news_type in (2, 3, 1):
        url = (
            "https://bbs-api-os.hoyolab.com/community/post/wapi/getNewsList"
            f"?gids={gid}&page_size={per_type}&type={news_type}"
        )
        try:
            res = _hoyolab_request(url)
        except Exception as exc:
            log.warning("[%s] HoYoLAB getNewsList(type=%d) failed: %s", game_id, news_type, exc)
            continue
        if res.get("retcode") != 0:
            continue
        for entry in (res.get("data") or {}).get("list") or []:
            post = entry.get("post") or {}
            pid = str(post.get("post_id") or "").strip()
            if not pid:
                continue
            created = int(post.get("created_at") or 0)
            subject = str(post.get("subject") or "").strip()
            if pid not in candidates:
                candidates[pid] = (created, subject)

    # Sort newest first and skip already-seen post IDs before fetching full post bodies
    ordered = sorted(candidates.items(), key=lambda kv: kv[1][0], reverse=True)
    notices: list[NoticePost] = []
    for pid, (_created, subject) in ordered:
        if len(notices) >= max_total:
            break
        key = f"hoyolab:{pid}"
        if key in seen_map:
            continue
        if should_prefilter_skip(subject):
            notices.append(
                NoticePost(
                    provider="hoyolab",
                    post_id=pid,
                    game_id=game_id,
                    game_name=game_name,
                    title=subject,
                    body="",
                    url=f"https://www.hoyolab.com/article/{pid}",
                )
            )
            continue

        try:
            full = _hoyolab_request(
                f"https://bbs-api-os.hoyolab.com/community/post/wapi/getPostFull?post_id={pid}"
            )
            post_obj = ((full.get("data") or {}).get("post") or {}).get("post") or {}
        except Exception as exc:
            log.warning("[%s] HoYoLAB getPostFull(%s) failed: %s", game_id, pid, exc)
            continue

        title = str(post_obj.get("subject") or subject).strip()
        body = extract_hoyolab_post_text(post_obj)
        notices.append(
            NoticePost(
                provider="hoyolab",
                post_id=pid,
                game_id=game_id,
                game_name=game_name,
                title=title,
                body=body,
                url=f"https://www.hoyolab.com/article/{pid}",
                published_at_utc=_unix_to_utc_str(post_obj.get("created_at")),
                event_start_utc=_unix_to_utc_str(post_obj.get("event_start_date")),
                event_end_utc=_unix_to_utc_str(post_obj.get("event_end_date")),
            )
        )
    return notices


def fetch_ffxiv_notices(
    game_id: str,
    game_name: str,
    *,
    max_total: int = 8,
    seen: Optional[Mapping[str, Any]] = None,
    logger: Optional[logging.Logger] = None,
) -> list[NoticePost]:
    log = logger or logging.getLogger("suzu.event_discovery")
    seen_map = seen or {}
    url = f"https://lodestonenews.com/news/topics?locale=na&limit={max_total}"
    try:
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT}, method="GET")
        with urllib.request.urlopen(req, timeout=12.0) as resp:
            rows = json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        log.warning("[%s] Lodestone topics fetch failed: %s", game_id, exc)
        return []

    notices: list[NoticePost] = []
    if not isinstance(rows, list):
        return notices

    for row in rows:
        if not isinstance(row, Mapping):
            continue
        pid = str(row.get("id") or "").strip()
        if not pid or f"lodestone:{pid}" in seen_map:
            continue
        title = str(row.get("title") or "").strip()
        desc = str(row.get("description") or "").strip()
        post_url = str(row.get("url") or "").strip()
        published = None
        try:
            published = normalize_utc_str(row.get("time"))
        except ValueError:
            published = None
        notices.append(
            NoticePost(
                provider="lodestone",
                post_id=pid,
                game_id=game_id,
                game_name=game_name,
                title=title,
                body=desc,
                url=post_url,
                published_at_utc=published,
            )
        )
        if len(notices) >= max_total:
            break
    return notices


class OllamaExtractor:
    """Thin stdlib client calling local Ollama `/api/chat` with strict JSON output."""

    def __init__(
        self,
        base_url: str = "http://127.0.0.1:11434",
        model: str = "gemma4:12b",
        timeout: float = 180.0,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout

    def extract(self, notice: NoticePost, now_utc_str: str) -> list[dict[str, Any]]:
        body_trimmed = notice.body[:3000]
        user_prompt = (
            f"Game: {notice.game_name} (gameId={notice.game_id})\n"
            f"Current UTC time: {now_utc_str}\n"
            f"Post published UTC: {notice.published_at_utc or 'unknown'}\n"
            f"Metadata event_start_utc: {notice.event_start_utc or 'none'}\n"
            f"Metadata event_end_utc: {notice.event_end_utc or 'none'}\n"
            f"Post URL: {notice.url}\n"
            f"Title: {notice.title}\n\n"
            f"Body:\n{body_trimmed}"
        )

        payload = {
            "model": self.model,
            "stream": False,
            "think": False,
            "format": "json",
            "options": {"temperature": 0.1, "num_predict": 768},
            "messages": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": user_prompt},
            ],
        }
        req = urllib.request.Request(
            f"{self.base_url}/api/chat",
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            raw = json.loads(resp.read().decode("utf-8"))

        content = str(((raw.get("message") or {}).get("content")) or "").strip()
        if content.startswith("```"):
            content = re.sub(r"^```(?:json)?\s*|\s*```$", "", content, flags=re.IGNORECASE | re.DOTALL).strip()

        parsed = json.loads(content)
        items = parsed.get("items") if isinstance(parsed, Mapping) else None
        if not isinstance(items, list):
            return []
        return [i for i in items if isinstance(i, Mapping)]


def _normalize_title_tokens(title: str) -> set[str]:
    tokens = {t for t in NON_ALNUM_RE.sub(" ", title.lower()).split() if len(t) >= 3}
    return tokens - TITLE_STOPWORDS


def _is_duplicate_event(
    candidate_title: str,
    candidate_code: Optional[str],
    game_id: str,
    existing_items: list[Mapping[str, Any]],
) -> bool:
    code_upper = candidate_code.upper() if candidate_code else None
    cand_tokens = _normalize_title_tokens(candidate_title)
    cand_compact = NON_ALNUM_RE.sub(" ", candidate_title.lower()).strip()

    for item in existing_items:
        if item.get("gameId") != game_id:
            continue

        # Any existing item (including completed/archived) with same promoCode blocks duplicates
        existing_code = (item.get("promoCode") or "").strip().upper()
        if code_upper and existing_code and code_upper == existing_code:
            return True

        if item.get("kind") != "event":
            continue

        existing_title = str(item.get("title") or "")
        existing_compact = NON_ALNUM_RE.sub(" ", existing_title.lower()).strip()
        if cand_compact and existing_compact:
            if len(cand_compact) >= 12 and cand_compact in existing_compact:
                return True
            if len(existing_compact) >= 12 and existing_compact in cand_compact:
                return True

        existing_tokens = _normalize_title_tokens(existing_title)
        if cand_tokens and existing_tokens:
            overlap = len(cand_tokens & existing_tokens)
            smaller = min(len(cand_tokens), len(existing_tokens))
            if smaller >= 2 and (overlap / smaller) >= 0.75:
                return True
    return False


def _resolve_redeem_url(game_id: str, code: str) -> Optional[str]:
    template = REDEEM_URL_TEMPLATES.get(game_id.lower())
    if not template:
        return None
    return template.format(code=urllib.parse.quote(code, safe=""))


def sanitize_extracted_items(
    raw_items: list[Mapping[str, Any]],
    notice: NoticePost,
    *,
    default_reset_rule_id: Optional[str],
    existing_items: list[Mapping[str, Any]],
    now_dt: datetime,
) -> list[dict[str, Any]]:
    """Validate, de-hallucinate, normalize timestamps, and deduplicate LLM output."""
    now_str = format_utc(now_dt)
    source_corpus_upper = f"{notice.title}\n{notice.body}".upper()
    existing_ids = {str(i.get("id") or "") for i in existing_items}
    prefix = GAME_ID_PREFIXES.get(notice.game_id.lower(), notice.game_id[:8].lower())

    accepted: list[dict[str, Any]] = []
    seen_sibling_keys: set[tuple[str, str, str]] = set()

    for idx, raw in enumerate(raw_items):
        item_type = str(raw.get("type") or "").strip().lower()
        if item_type not in ("promo_code", "playable_event"):
            continue

        title = str(raw.get("title") or "").strip()[:120]
        if not title:
            continue

        subtitle_raw = raw.get("subtitle")
        subtitle = str(subtitle_raw).strip()[:200] if subtitle_raw else None
        if subtitle == "":
            subtitle = None

        # Strict literal check for promoCode so LLM cannot hallucinate codes
        raw_code = str(raw.get("promoCode") or "").strip().upper()
        promo_code: Optional[str] = None
        if raw_code:
            if PROMO_CODE_RE.match(raw_code) and raw_code in source_corpus_upper:
                promo_code = raw_code
            elif item_type == "promo_code":
                # Drop hallucinated promo_code item entirely
                continue

        if item_type == "promo_code" and not promo_code:
            continue

        # Normalize optional UTC timestamps
        starts_at: Optional[str] = None
        ends_at: Optional[str] = None
        try:
            starts_at = normalize_utc_str(raw.get("startsAtUtc")) or notice.event_start_utc
        except ValueError:
            starts_at = notice.event_start_utc
        try:
            ends_at = normalize_utc_str(raw.get("endsAtUtc")) or notice.event_end_utc
        except ValueError:
            ends_at = notice.event_end_utc

        # Drop already-expired events/codes
        if ends_at:
            try:
                if parse_utc(ends_at) <= now_dt:
                    continue
            except ValueError:
                ends_at = None

        event_mode = str(raw.get("eventMode") or "one_time").strip()
        if promo_code or event_mode not in ("one_time", "daily_during_event"):
            event_mode = "one_time"

        # Resolve externalUrl
        raw_url = str(raw.get("externalUrl") or "").strip()
        external_url: Optional[str] = (
            raw_url if raw_url.startswith(("http://", "https://")) else None
        )
        if promo_code:
            redeem = _resolve_redeem_url(notice.game_id, promo_code)
            if redeem:
                external_url = redeem
        if not external_url and notice.url.startswith(("http://", "https://")):
            external_url = notice.url

        # Twitch Drops campaigns are cumulative one-time goals until cleared, not dailies
        if "twitch.tv" in (external_url or "").lower() or "twitch drops" in title.lower():
            event_mode = "one_time"

        if promo_code:
            item_id = f"{prefix}-code-{promo_code.lower()}"
        else:
            clean_pid = re.sub(r"[^a-z0-9]+", "", notice.post_id.lower())[:20] or "post"
            item_id = f"{prefix}-auto-{clean_pid}" if idx == 0 else f"{prefix}-auto-{clean_pid}-{idx}"

        if item_id in existing_ids:
            continue
        sibling_key = (title.lower(), promo_code or "", external_url or "")
        if sibling_key in seen_sibling_keys:
            continue
        if _is_duplicate_event(title, promo_code, notice.game_id, existing_items):
            continue

        reset_rule_id = (
            default_reset_rule_id if event_mode == "daily_during_event" else None
        )

        new_item = {
            "id": item_id,
            "gameId": notice.game_id,
            "kind": "event",
            "eventMode": event_mode,
            "title": title,
            "subtitle": subtitle,
            "promoCode": promo_code,
            "externalUrl": external_url,
            "resetRuleId": reset_rule_id,
            "targetCount": 1,
            "progressCount": 0,
            "progressUpdatedAtUtc": None,
            "startsAtUtc": starts_at,
            "endsAtUtc": ends_at,
            "source": "auto",
            "automationStatus": None,
            "sortOrder": 3 if promo_code else 6,
            "archived": False,
            "updatedAtUtc": now_str,
        }
        accepted.append(new_item)
        existing_ids.add(item_id)
        seen_sibling_keys.add(sibling_key)

    return accepted


class SuzuLocalClient:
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
        headers = {
            "Accept": "application/json",
            "Authorization": f"Bearer {self._api_token}",
            "X-Suzu-Token": self._api_token,
        }
        data: Optional[bytes] = None
        if payload is not None:
            headers["Content-Type"] = "application/json"
            data = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            f"{self._base_url}{path}",
            data=data,
            headers=headers,
            method=method,
        )
        with urllib.request.urlopen(req, timeout=self._timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def get_bootstrap(self) -> dict[str, Any]:
        return self._request("GET", "/api/bootstrap")

    def import_items(self, items: list[dict[str, Any]]) -> dict[str, Any]:
        return self._request(
            "POST",
            "/api/import",
            {"games": [], "resetRules": [], "items": items},
        )


def _fetch_ennead_json(url: str, timeout: float = 10.0) -> dict[str, Any]:
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "SuzuTracker/1.1", "Accept": "application/json"},
        method="GET",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def fetch_ennead_promo_items(
    game_id: str,
    existing_items: list[Mapping[str, Any]],
    *,
    seen: dict[str, dict[str, Any]],
    now_dt: datetime,
    fetch_json_fn: Any = None,
    logger: Optional[logging.Logger] = None,
) -> tuple[list[dict[str, Any]], int]:
    """Fetch active HoYo promo codes from api.ennead.cc (catches 24h livestream codes)."""
    log = logger or logging.getLogger("suzu.event_discovery")
    feed_url = ENNEAD_CODE_FEEDS.get(game_id.lower())
    if not feed_url:
        return [], 0

    try:
        data = (fetch_json_fn or _fetch_ennead_json)(feed_url)
    except Exception as exc:
        log.warning("[%s] Promo-code feed fetch failed (%s): %s", game_id, feed_url, exc)
        return [], 0

    active_rows = data.get("active") if isinstance(data, Mapping) else None
    if not isinstance(active_rows, list):
        return [], 0

    now_str = format_utc(now_dt)
    prefix = GAME_ID_PREFIXES.get(game_id.lower(), game_id[:8].lower())
    existing_ids = {str(i.get("id") or "") for i in existing_items}
    existing_codes = {
        str(i.get("promoCode") or "").strip().upper()
        for i in existing_items
        if i.get("gameId") == game_id and i.get("promoCode")
    }

    new_items: list[dict[str, Any]] = []
    processed = 0

    for entry in active_rows:
        if not isinstance(entry, Mapping):
            continue
        code = str(entry.get("code") or "").strip().upper()
        if not PROMO_CODE_RE.match(code):
            continue

        variants = [
            str(v).strip().upper()
            for v in (entry.get("variants") or [])
            if isinstance(v, str) and PROMO_CODE_RE.match(v.strip().upper())
        ]
        all_codes = {code, *variants}
        seen_key = f"ennead:{game_id.lower()}:{code}"

        # Skip if already seen once (prevents deleted/dismissed codes from reappearing)
        if seen_key in seen or any(f"ennead:{game_id.lower()}:{v}" in seen for v in variants):
            continue

        rewards_raw = entry.get("rewards") or []
        rewards = [str(r).strip() for r in rewards_raw if str(r).strip()]
        subtitle = ", ".join(rewards)[:180] if rewards else None

        item_id = f"{prefix}-code-{code.lower()}"
        already_in_suzu = item_id in existing_ids or bool(all_codes & existing_codes)

        seen[seen_key] = {
            "seenAtUtc": now_str,
            "code": code,
            "variants": variants,
            "extractedIds": [] if already_in_suzu else [item_id],
        }
        processed += 1

        if already_in_suzu:
            continue

        rewards_lower = (subtitle or "").lower()
        is_premium = any(kw in rewards_lower for kw in PREMIUM_REWARD_KEYWORDS)

        new_item = {
            "id": item_id,
            "gameId": game_id,
            "kind": "event",
            "eventMode": "one_time",
            "title": f"Redeem Code: {code}",
            "subtitle": subtitle,
            "promoCode": code,
            "externalUrl": _resolve_redeem_url(game_id, code),
            "resetRuleId": None,
            "targetCount": 1,
            "progressCount": 0,
            "progressUpdatedAtUtc": None,
            "startsAtUtc": None,
            "endsAtUtc": None,
            "source": "auto",
            "automationStatus": None,
            "sortOrder": 2 if is_premium else 4,
            "archived": False,
            "updatedAtUtc": now_str,
        }
        new_items.append(new_item)
        existing_ids.add(item_id)
        existing_codes.update(all_codes)

    if new_items:
        log.info("[%s] Discovered %d new active promo code(s) from code feed", game_id, len(new_items))
    return new_items, processed


def discover_for_bootstrap(
    bootstrap: Mapping[str, Any],
    extractor: Any,
    *,
    seen: dict[str, dict[str, Any]],
    fetch_notices_fn: Any = None,
    fetch_codes_fn: Any = None,
    codes_only: bool = False,
    max_posts_per_game: int = 8,
    now_dt: Optional[datetime] = None,
    logger: Optional[logging.Logger] = None,
) -> tuple[list[dict[str, Any]], int]:
    """Run discovery across active games; returns (new_items_to_import, newly_seen_count)."""
    log = logger or logging.getLogger("suzu.event_discovery")
    current_dt = now_dt or utc_now()
    now_str = format_utc(current_dt)
    existing_items = list(bootstrap.get("items") or [])
    active_games = [g for g in (bootstrap.get("games") or []) if not g.get("archived")]

    new_items: list[dict[str, Any]] = []
    processed = 0

    for game in active_games:
        game_id = str(game.get("id") or "").strip()
        game_name = str(game.get("name") or game_id).strip()
        default_rule = game.get("defaultResetRuleId")

        # 1. Fast structured active promo-code feed (Genshin / HSR / ZZZ — catches 24h livestream codes)
        if game_id.lower() in ENNEAD_CODE_FEEDS:
            code_items, code_proc = fetch_ennead_promo_items(
                game_id,
                existing_items + new_items,
                seen=seen,
                now_dt=current_dt,
                fetch_json_fn=fetch_codes_fn,
                logger=log,
            )
            new_items.extend(code_items)
            processed += code_proc

        if codes_only:
            continue

        # 2. Official news/event feed + local LLM extraction
        if fetch_notices_fn is not None:
            notices = fetch_notices_fn(game, seen, max_posts_per_game)
        elif game_id.lower() in HOYOLAB_GAME_GIDS:
            notices = fetch_hoyolab_notices(
                game_id,
                game_name,
                HOYOLAB_GAME_GIDS[game_id.lower()],
                max_total=max_posts_per_game,
                seen=seen,
                logger=log,
            )
        elif game_id.lower() in FFXIV_GAME_IDS:
            notices = fetch_ffxiv_notices(
                game_id,
                game_name,
                max_total=max_posts_per_game,
                seen=seen,
                logger=log,
            )
        else:
            continue

        log.info("[%s] Found %d unseen official notices", game_id, len(notices))
        for notice in notices:
            if should_prefilter_skip(notice.title):
                seen[notice.seen_key] = {
                    "seenAtUtc": now_str,
                    "title": notice.title,
                    "skipped": "prefilter",
                    "extractedIds": [],
                }
                processed += 1
                log.info("[%s] Pre-filtered non-event post %s: %s", game_id, notice.post_id, notice.title)
                continue

            try:
                raw_extracted = extractor.extract(notice, now_str)
            except Exception as exc:
                log.warning(
                    "[%s] LLM extraction failed for %s (%s); will retry next run",
                    game_id,
                    notice.post_id,
                    exc,
                )
                continue

            valid_items = sanitize_extracted_items(
                raw_extracted,
                notice,
                default_reset_rule_id=default_rule,
                existing_items=existing_items + new_items,
                now_dt=current_dt,
            )
            new_items.extend(valid_items)
            seen[notice.seen_key] = {
                "seenAtUtc": now_str,
                "title": notice.title,
                "extractedIds": [i["id"] for i in valid_items],
            }
            processed += 1
            log.info(
                "[%s] Analyzed %s (%s) -> %d actionable item(s)",
                game_id,
                notice.post_id,
                notice.title,
                len(valid_items),
            )

    return new_items, processed


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Suzu v1.1 local LLM event & promo code discovery worker"
    )
    parser.add_argument(
        "--max-posts-per-game",
        type=int,
        default=8,
        help="Maximum unseen official posts to process per active game per run (default: 8).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Run extraction without importing into Suzu or saving seen cache.",
    )
    parser.add_argument(
        "--force-rescan",
        action="store_true",
        help="Ignore seen cache for this run.",
    )
    parser.add_argument(
        "--codes-only",
        action="store_true",
        help="Only poll fast JSON promo-code feeds (skip Ollama post extraction).",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Echo log lines to stdout when available.",
    )
    args = parser.parse_args(argv)

    _load_env_file(SERVER_DIR / ".env")
    log = _configure_logging(verbose=args.verbose)

    suzu_token = (os.getenv("SUZU_TOKEN") or "").strip()
    suzu_host = (os.getenv("SUZU_HOST") or "127.0.0.1").strip()
    suzu_port = (os.getenv("SUZU_PORT") or "8787").strip()
    ollama_url = (os.getenv("OLLAMA_URL") or "http://127.0.0.1:11434").strip()
    ollama_model = (os.getenv("OLLAMA_MODEL") or "gemma4:12b").strip()

    if not suzu_token:
        log.error("SUZU_TOKEN missing from server/.env; aborting discovery run")
        return 1

    suzu_client = SuzuLocalClient(f"http://{suzu_host}:{suzu_port}", suzu_token)
    try:
        bootstrap = suzu_client.get_bootstrap()
    except Exception as exc:
        log.error("Failed to fetch local Suzu bootstrap: %s", exc)
        return 1

    seen = {} if args.force_rescan else load_seen_cache()
    extractor = OllamaExtractor(base_url=ollama_url, model=ollama_model)

    new_items, processed = discover_for_bootstrap(
        bootstrap,
        extractor,
        seen=seen,
        codes_only=args.codes_only,
        max_posts_per_game=max(1, args.max_posts_per_game),
        logger=log,
    )

    if args.dry_run:
        log.info(
            "Dry run complete: processed=%d, discovered=%d items: %s",
            processed,
            len(new_items),
            json.dumps(new_items, ensure_ascii=False),
        )
        return 0

    if new_items:
        try:
            suzu_client.import_items(new_items)
            log.info("Imported %d new discovered event/code item(s) into Suzu", len(new_items))
        except Exception as exc:
            log.error("Failed to import discovered items into Suzu: %s", exc)
            return 1
    else:
        log.info("No new actionable events or codes to import (processed=%d)", processed)

    if processed > 0:
        save_seen_cache(seen)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
