#!/usr/bin/env python3
"""Collect local AI token usage across Codex, Claude, Antigravity (AGY),
and any other AI provider discovered via Omarchy's agent-usage cache or custom sources.

Outputs a single bounded JSON object to stdout for the io.github.lobbyboya.ai-tokens Omarchy plugin.
Read-only, local-only, no network calls.
"""

from __future__ import annotations

import json
import os
import resource
import signal
import sqlite3
import stat
from fnmatch import fnmatchcase
import sys
from collections import defaultdict
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

HOME = Path.home()
XDG_CACHE_HOME = Path(os.environ.get("XDG_CACHE_HOME") or (HOME / ".cache"))
XDG_CONFIG_HOME = Path(os.environ.get("XDG_CONFIG_HOME") or (HOME / ".config"))
CACHE_DIR = XDG_CACHE_HOME / "omarchy" / "agent-usage"
PLUGIN_DIR = Path(__file__).resolve().parent
CUSTOM_SOURCES_DIRS = [
    XDG_CONFIG_HOME / "omarchy" / "ai-tokens" / "sources.d",
    PLUGIN_DIR / "sources.d",
]

PROVIDER_LABELS = {
    "agy": "Gemini (AGY)",
    "claude": "Claude",
    "codex": "Codex",
    "copilot": "Copilot",
    "cursor": "Cursor",
    "deepseek": "DeepSeek",
    "devin": "Devin",
    "fireworks": "Fireworks",
    "grok": "Grok",
    "grokbot": "Grok Bot",
    "hermes": "Hermes",
    "kimchi": "Kimchi",
    "kimi": "Kimi",
    "local": "Local",
    "minimax": "MiniMax",
    "muse": "Muse",
    "ollama": "Ollama",
    "opencode": "OpenCode",
    "openrouter": "OpenRouter",
    "qwen": "Qwen",
    "synthetic": "Synthetic",
    "vibe": "Vibe",
    "zai": "Z.ai",
}

PROVIDER_ORDER = ["agy", "claude", "codex", "copilot", "cursor", "opencode", "ollama", "local"]


def safe_int(val: Any) -> int:
    if isinstance(val, bool) or val is None:
        return 0
    try:
        n = int(val)
        return n if n > 0 else 0
    except (ValueError, TypeError):
        return 0


def safe_float(val: Any) -> float:
    if isinstance(val, bool) or val is None:
        return 0.0
    try:
        f = float(val)
        return f if f == f and f != float("inf") and f != float("-inf") else 0.0
    except (ValueError, TypeError):
        return 0.0


MAX_OUTPUT = 2 * 1024 * 1024
MAX_LINE = 2 * 1024 * 1024
MAX_ROWS = 50_000


class RefreshBudget:
    def __init__(self):
        self.entries = 20_000
        self.remaining = 256 * 1024 * 1024

    def paths(self, directory, pattern):
        try:
            with os.scandir(directory) as entries:
                for entry in entries:
                    self.entries -= 1
                    if self.entries < 0:
                        raise SystemExit("Directory scan limit exceeded")
                    if fnmatchcase(entry.name, pattern):
                        yield Path(entry.path)
        except OSError:
            return

    def read(self, fh, limit, *, line=False):
        read = fh.readline if line else fh.read
        data = read(min(limit, self.remaining) + 1)
        self.remaining -= len(data)
        if self.remaining < 0 or len(data) > limit:
            raise SystemExit("History input limit exceeded")
        return data


# One collector process per refresh. SystemExit propagates past per-source
# exception handlers so incomplete totals are never published on overflow.
budget = RefreshBudget()


def read_json(path: Path) -> Any:
    try:
        info = path.stat()
        if not stat.S_ISREG(info.st_mode) or info.st_size > 32 * 1024 * 1024:
            return None
        with path.open("rb") as fh:
            return json.loads(budget.read(fh, 32 * 1024 * 1024).decode("utf-8", "replace"))
    except (OSError, ValueError, RecursionError):
        return None


def parse_iso_to_local_dt(value: Any) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        s = value.strip()
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.astimezone()
    except MemoryError:
        raise
    except Exception:
        return None


def valid_day_str(s: Any) -> str | None:
    if not isinstance(s, str) or len(s) != 10:
        return None
    try:
        date.fromisoformat(s)
        return s
    except ValueError:
        return None


class ProviderBucket:
    def __init__(self, pid: str, name: str | None = None) -> None:
        self.id = pid
        self.name = name or PROVIDER_LABELS.get(pid, pid.capitalize())
        self.daily: dict[str, int] = defaultdict(int)
        self.active_dates: set[str] = set()
        self.models: dict[str, dict[str, int]] = {}
        self.total_prompts: int = 0
        self.total_sessions: int = 0
        self.longest_chat_sec: int = 0
        self.limits: list[dict[str, Any]] = []
        self.tier: str = ""
        self.input_tokens: int = 0
        self.output_tokens: int = 0
        self.cache_read_tokens: int = 0
        self.cache_create_tokens: int = 0
        self.extra_tokens: int = 0  # fallback when only totals are known

    def add_model_usage(
        self,
        model: str,
        inp: int = 0,
        out: int = 0,
        cache_read: int = 0,
        cache_create: int = 0,
    ) -> None:
        m = (model or "unknown").strip()[:80]
        if not m:
            m = "unknown"
        entry = self.models.setdefault(
            m, {"input": 0, "output": 0, "cacheRead": 0, "cacheCreate": 0, "total": 0}
        )
        i, o, cr, cc = safe_int(inp), safe_int(out), safe_int(cache_read), safe_int(cache_create)
        entry["input"] += i
        entry["output"] += o
        entry["cacheRead"] += cr
        entry["cacheCreate"] += cc
        entry["total"] += i + o + cr + cc

    def merge_model_usage_max(
        self,
        model: str,
        inp: int = 0,
        out: int = 0,
        cache_read: int = 0,
        cache_create: int = 0,
    ) -> None:
        m = (model or "unknown").strip()[:80]
        if not m:
            m = "unknown"
        entry = self.models.setdefault(
            m, {"input": 0, "output": 0, "cacheRead": 0, "cacheCreate": 0, "total": 0}
        )
        i, o, cr, cc = safe_int(inp), safe_int(out), safe_int(cache_read), safe_int(cache_create)
        entry["input"] = max(entry["input"], i)
        entry["output"] = max(entry["output"], o)
        entry["cacheRead"] = max(entry["cacheRead"], cr)
        entry["cacheCreate"] = max(entry["cacheCreate"], cc)
        entry["total"] = entry["input"] + entry["output"] + entry["cacheRead"] + entry["cacheCreate"]

    def set_day_max(self, day_str: str, tokens: int) -> None:
        d = valid_day_str(day_str)
        if not d:
            return
        t = safe_int(tokens)
        if t > 0:
            self.active_dates.add(d)
            if t > self.daily[d]:
                self.daily[d] = t

    def add_day(self, day_str: str, tokens: int) -> None:
        d = valid_day_str(day_str)
        if not d:
            return
        t = safe_int(tokens)
        if t > 0:
            self.active_dates.add(d)
            self.daily[d] += t


def load_omarchy_scans(buckets: dict[str, ProviderBucket]) -> None:
    if not CACHE_DIR.is_dir():
        return

    # 1. Load *-scan-*.json for all discovered providers
    for path in sorted(budget.paths(CACHE_DIR, "*-scan-*.json")):
        fname = path.name
        pid = fname.split("-scan-", 1)[0].strip().lower()
        if not pid:
            continue
        data = read_json(path)
        if not isinstance(data, dict):
            continue
        stats = data.get("stats")
        if not isinstance(stats, dict):
            continue

        b = buckets.setdefault(pid, ProviderBucket(pid))
        b.total_prompts = max(b.total_prompts, safe_int(stats.get("totalPrompts")))
        b.total_sessions = max(b.total_sessions, safe_int(stats.get("totalSessions")))

        for d in stats.get("activeDates") or []:
            vd = valid_day_str(d)
            if vd:
                b.active_dates.add(vd)

        for item in stats.get("recentDays") or []:
            if isinstance(item, dict):
                vd = valid_day_str(item.get("date"))
                # In Omarchy's agent-usage scan schema, recentDays[].messageCount holds daily tokens
                tok = safe_int(item.get("messageCount") or item.get("tokens"))
                if vd and tok > 0:
                    b.set_day_max(vd, tok)

        today_tok = safe_int(stats.get("todayTotalTokens"))
        scan_date = valid_day_str(data.get("scanDate"))
        if scan_date and today_tok > 0:
            b.set_day_max(scan_date, today_tok)

        model_usage = stats.get("modelUsage")
        if isinstance(model_usage, dict):
            for mname, mvals in model_usage.items():
                if isinstance(mvals, dict):
                    b.merge_model_usage_max(
                        str(mname),
                        inp=safe_int(mvals.get("inputTokens")),
                        out=safe_int(mvals.get("outputTokens")),
                        cache_read=safe_int(mvals.get("cacheReadInputTokens")),
                        cache_create=safe_int(mvals.get("cacheCreationInputTokens")),
                    )

    # 2. Load *-limits-*.json
    for path in sorted(budget.paths(CACHE_DIR, "*-limits-*.json")):
        pid = path.name.split("-limits-", 1)[0].strip().lower()
        if not pid:
            continue
        data = read_json(path)
        if not isinstance(data, dict):
            continue
        raw_limits = data.get("limits")
        if not isinstance(raw_limits, list) or not raw_limits:
            continue
        b = buckets.setdefault(pid, ProviderBucket(pid))
        tier = str(data.get("tierLabel") or "").strip()[:32]
        if tier and not b.tier:
            b.tier = tier
        parsed_limits = []
        for lim in raw_limits[:4]:
            if not isinstance(lim, dict):
                continue
            pct = safe_float(lim.get("percent"))
            if pct > 1.0:
                pct = pct / 100.0
            pct = max(0.0, min(1.0, pct))
            parsed_limits.append(
                {
                    "label": str(lim.get("title") or lim.get("label") or "Limit")[:32],
                    "percent": round(pct, 4),
                    "resetsAt": str(lim.get("resetsAt") or "")[:40],
                }
            )
        if parsed_limits:
            b.limits = parsed_limits


def enrich_claude_from_index(buckets: dict[str, ProviderBucket]) -> None:
    if not CACHE_DIR.is_dir():
        return
    b = buckets.setdefault("claude", ProviderBucket("claude"))
    daily_totals: dict[str, int] = defaultdict(int)
    session_times: dict[str, list[float]] = defaultdict(list)

    for path in sorted(budget.paths(CACHE_DIR, "claude-index-*.json")):
        data = read_json(path)
        if not isinstance(data, dict):
            continue
        files = data.get("files")
        if not isinstance(files, dict):
            continue
        for _fpath, info in files.items():
            if not isinstance(info, dict):
                continue
            costs = info.get("costs")
            if not isinstance(costs, list):
                continue
            for row in costs:
                # Format: [req_id, session_id, "YYYY-MM-DD", epoch_ts, {model: [inp, out, cache_read, cache_create]}]
                if not isinstance(row, list) or len(row) < 5:
                    continue
                sid = str(row[1] or "")
                day_str = valid_day_str(row[2])
                ts = safe_float(row[3])
                models_map = row[4]
                if sid and ts > 0:
                    session_times[sid].append(ts)
                if day_str and isinstance(models_map, dict):
                    for _m, counts in models_map.items():
                        if isinstance(counts, list):
                            daily_totals[day_str] += sum(safe_int(x) for x in counts[:4])

    for d, tok in daily_totals.items():
        b.set_day_max(d, tok)

    for times in session_times.values():
        if len(times) >= 2:
            dur = int(max(times) - min(times))
            if 0 < dur < 86400:
                b.longest_chat_sec = max(b.longest_chat_sec, dur)


def enrich_codex(buckets: dict[str, ProviderBucket]) -> None:
    b = buckets.setdefault("codex", ProviderBucket("codex"))

    # 1. Full daily history from codex-rollouts cache
    if CACHE_DIR.is_dir():
        daily_totals: dict[str, int] = defaultdict(int)
        for path in sorted(budget.paths(CACHE_DIR, "codex-rollouts-*.json")):
            data = read_json(path)
            if not isinstance(data, dict):
                continue
            files = data.get("files")
            if not isinstance(files, dict):
                continue
            for _fpath, info in files.items():
                if not isinstance(info, dict):
                    continue
                days = info.get("days")
                if not isinstance(days, dict):
                    continue
                for day_str, models_map in days.items():
                    vd = valid_day_str(day_str)
                    if not vd or not isinstance(models_map, dict):
                        continue
                    for _m, counts in models_map.items():
                        if isinstance(counts, list):
                            # [inp, out, cache_read, cache_create, prompts]
                            daily_totals[vd] += sum(safe_int(x) for x in counts[:4])
        for d, tok in daily_totals.items():
            b.set_day_max(d, tok)

    # 2. Longest chat duration & extra session metadata from ~/.codex/state_5.sqlite
    db_path = HOME / ".codex" / "state_5.sqlite"
    if db_path.is_file():
        try:
            with closing(sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=0.2)) as conn:
                cur = conn.cursor()
                cur.execute(
                    "SELECT created_at, updated_at, tokens_used FROM threads WHERE updated_at >= created_at LIMIT ?",
                    (MAX_ROWS + 1,),
                )
                count = 0
                for created_at, updated_at, tokens_used in cur:
                    count += 1
                    if count > MAX_ROWS:
                        raise SystemExit("Thread limit exceeded")
                    c = safe_int(created_at)
                    u = safe_int(updated_at)
                    if c > 0 and u >= c:
                        dur = u - c
                        if dur < 86400:
                            b.longest_chat_sec = max(b.longest_chat_sec, dur)
                        if safe_int(tokens_used) > 0:
                            dt = datetime.fromtimestamp(u, tz=timezone.utc).astimezone()
                            b.active_dates.add(dt.date().isoformat())
                b.total_sessions = max(b.total_sessions, count)
        except MemoryError:
            raise
        except Exception:
            pass


def enrich_agy(buckets: dict[str, ProviderBucket]) -> None:
    b = buckets.setdefault("agy", ProviderBucket("agy"))

    # Scan transcripts under both ~/.gemini/antigravity-cli/brain and ~/.gemini/antigravity/brain
    roots = [
        Path(os.environ.get("AGY_DIR") or (HOME / ".gemini" / "antigravity-cli")) / "brain",
        HOME / ".gemini" / "antigravity" / "brain",
    ]
    seen_files: set[str] = set()
    daily_totals: dict[str, int] = defaultdict(int)

    for root in roots:
        if not root.is_dir():
            continue
        for folder in budget.paths(root, "*"):
            tpath = folder / ".system_generated/logs/transcript.jsonl"
            if not tpath.is_file():
                continue
            try:
                rp = str(tpath.resolve())
            except MemoryError:
                raise
            except Exception:
                rp = str(tpath)
            if rp in seen_files:
                continue
            seen_files.add(rp)

            first_ts: float | None = None
            last_ts: float | None = None
            try:
                with tpath.open("rb") as fh:
                    while raw := budget.read(fh, MAX_LINE, line=True):
                        line = raw.decode("utf-8", "replace")
                        if '"PLANNER_RESPONSE"' not in line and '"created_at"' not in line:
                            continue
                        try:
                            row = json.loads(line)
                        except MemoryError:
                            raise
                        except Exception:
                            continue
                        dt = parse_iso_to_local_dt(row.get("created_at"))
                        if dt is not None:
                            ts = dt.timestamp()
                            if first_ts is None or ts < first_ts:
                                first_ts = ts
                            if last_ts is None or ts > last_ts:
                                last_ts = ts
                        if row.get("type") == "PLANNER_RESPONSE":
                            inp = safe_int(row.get("input_tokens"))
                            out = safe_int(row.get("output_tokens"))
                            cr = safe_int(row.get("cache_read_tokens"))
                            tot = inp + out + cr
                            if tot > 0 and dt is not None:
                                daily_totals[dt.date().isoformat()] += tot
            except MemoryError:
                raise
            except Exception:
                continue

            if first_ts is not None and last_ts is not None:
                dur = int(last_ts - first_ts)
                if 0 < dur < 86400:
                    b.longest_chat_sec = max(b.longest_chat_sec, dur)

    for d, tok in daily_totals.items():
        b.set_day_max(d, tok)

    # Also check conversation_summaries.db for active dates / session counts
    for db_path in [
        HOME / ".gemini" / "antigravity" / "conversation_summaries.db",
        HOME / ".gemini" / "antigravity-cli" / "conversation_summaries.db",
    ]:
        if not db_path.is_file():
            continue
        try:
            with closing(sqlite3.connect(f"file:{db_path}?mode=ro", uri=True, timeout=0.2)) as conn:
                cur = conn.cursor()
                cur.execute(
                    "SELECT count(*) FROM (SELECT 1 FROM conversation_summaries "
                    "WHERE nesting_depth = 0 LIMIT ?)", (MAX_ROWS + 1,)
                )
                row = cur.fetchone()
                if row and row[0] > MAX_ROWS:
                    raise SystemExit("Conversation limit exceeded")
                if row:
                    b.total_sessions = max(b.total_sessions, safe_int(row[0]))
        except MemoryError:
            raise
        except Exception:
            pass


def load_custom_sources(
    buckets: dict[str, ProviderBucket],
    sources_dirs: list[Path] | None = None,
) -> None:
    """Allow users to drop JSON files into ~/.config/omarchy/ai-tokens/sources.d/
    (or <plugin-dir>/sources.d/) for any custom AI provider or API tracker.
    Schema:
      {
        "id": "my-api",
        "name": "My Custom AI",
        "daily": {"2026-12-19": 125000},
        "models": {"my-model": {"input": 100000, "output": 25000}},
        "totalSessions": 5,
        "totalPrompts": 42
      }
    """
    dirs = sources_dirs if sources_dirs is not None else CUSTOM_SOURCES_DIRS
    seen: set[str] = set()
    loaded = 0
    for sdir in dirs:
        if not sdir.is_dir():
            continue
        for path in sorted(budget.paths(sdir, "*.json")):
            if loaded >= 32:
                return
            try:
                rp = str(path.resolve())
            except MemoryError:
                raise
            except Exception:
                rp = str(path)
            if rp in seen:
                continue
            seen.add(rp)
            loaded += 1
            data = read_json(path)
            if not isinstance(data, dict):
                continue
            pid = str(data.get("id") or path.stem).strip().lower()[:32]
            if not pid:
                continue
            name = str(data.get("name") or pid.capitalize()).strip()[:40]
            b = buckets.setdefault(pid, ProviderBucket(pid, name))
            b.total_sessions = max(b.total_sessions, safe_int(data.get("totalSessions")))
            b.total_prompts = max(b.total_prompts, safe_int(data.get("totalPrompts")))
            daily = data.get("daily")
            if isinstance(daily, dict):
                for d, tok in daily.items():
                    b.add_day(str(d), safe_int(tok))
            models = data.get("models")
            if isinstance(models, dict):
                for mname, mvals in models.items():
                    if isinstance(mvals, dict):
                        b.add_model_usage(
                            str(mname),
                            inp=safe_int(mvals.get("input") or mvals.get("inputTokens")),
                            out=safe_int(mvals.get("output") or mvals.get("outputTokens")),
                            cache_read=safe_int(mvals.get("cacheRead") or mvals.get("cacheReadInputTokens")),
                            cache_create=safe_int(mvals.get("cacheCreate") or mvals.get("cacheCreationInputTokens")),
                        )
                    elif isinstance(mvals, (int, float)):
                        b.add_model_usage(str(mname), inp=safe_int(mvals))


def compute_streaks(active_dates: set[str], today_d: date) -> tuple[int, int]:
    if not active_dates:
        return 0, 0
    parsed = sorted({date.fromisoformat(d) for d in active_dates if valid_day_str(d)})
    if not parsed:
        return 0, 0

    longest = 1
    run = 1
    for i in range(1, len(parsed)):
        if (parsed[i] - parsed[i - 1]).days == 1:
            run += 1
            if run > longest:
                longest = run
        else:
            run = 1

    date_set = set(parsed)
    cur = 0
    cursor = today_d if today_d in date_set else (today_d - timedelta(days=1))
    while cursor in date_set:
        cur += 1
        cursor -= timedelta(days=1)

    return cur, longest


def build_heatmap(daily: dict[str, int], active_dates: set[str], today_d: date, weeks: int = 52) -> dict[str, Any]:
    """Build a GitHub/Codex-style 7xN heatmap aligned to Sunday-Saturday weeks."""
    # Find Sunday of the current week (Python weekday(): Mon=0..Sun=6 -> Sun offset = (weekday + 1) % 7)
    days_since_sunday = (today_d.weekday() + 1) % 7
    current_sunday = today_d - timedelta(days=days_since_sunday)
    start_sunday = current_sunday - timedelta(weeks=weeks - 1)

    # Determine positive daily values for quartile-like intensity levels (1..4)
    pos_vals = sorted(v for v in daily.values() if v > 0)
    if pos_vals:
        max_v = pos_vals[-1]
        q1 = pos_vals[max(0, int(len(pos_vals) * 0.25) - 1)]
        q2 = pos_vals[max(0, int(len(pos_vals) * 0.50) - 1)]
        q3 = pos_vals[max(0, int(len(pos_vals) * 0.75) - 1)]
    else:
        max_v = q1 = q2 = q3 = 0

    def level_for(tok: int, is_active: bool) -> int:
        if tok <= 0:
            return 1 if is_active else 0
        if max_v <= 0:
            return 1
        if tok >= max(q3, int(max_v * 0.65)):
            return 4
        if tok >= max(q2, int(max_v * 0.30)):
            return 3
        if tok >= max(q1, int(max_v * 0.08)):
            return 2
        return 1

    cells: list[dict[str, Any]] = []
    months: list[dict[str, Any]] = []
    last_month = -1

    for col in range(weeks):
        col_date = start_sunday + timedelta(days=col * 7)
        # Month label on first column where month changes (and not too close to previous)
        if col_date.month != last_month:
            if not months or (col - months[-1]["col"]) >= 3:
                months.append({"col": col, "month": col_date.month, "label": col_date.strftime("%b")})
            last_month = col_date.month

        for row in range(7):
            d = start_sunday + timedelta(days=col * 7 + row)
            ds = d.isoformat()
            future = d > today_d
            tok = 0 if future else safe_int(daily.get(ds, 0))
            is_act = (not future) and (ds in active_dates or tok > 0)
            lvl = -1 if future else level_for(tok, is_act)
            cells.append({"d": ds, "t": tok, "l": lvl})

    return {"weeks": weeks, "months": months, "cells": cells}


def summarize_bucket(b: ProviderBucket, today_d: date) -> dict[str, Any]:
    today_str = today_d.isoformat()

    model_input = sum(m["input"] for m in b.models.values())
    model_output = sum(m["output"] for m in b.models.values())
    model_cache_read = sum(m["cacheRead"] for m in b.models.values())
    model_cache_create = sum(m["cacheCreate"] for m in b.models.values())
    model_total = model_input + model_output + model_cache_read + model_cache_create

    daily_total = sum(b.daily.values())
    lifetime_tokens = max(model_total, daily_total)
    today_tokens = safe_int(b.daily.get(today_str, 0))

    peak_day = ""
    peak_tokens = 0
    for d, tok in b.daily.items():
        if tok > peak_tokens:
            peak_tokens = tok
            peak_day = d

    # Merge active_dates with any day that has tokens > 0
    all_active = set(b.active_dates) | {d for d, t in b.daily.items() if t > 0}
    cur_streak, longest_streak = compute_streaks(all_active, today_d)

    top_models = sorted(
        (
            {
                "name": name,
                "tokens": vals["total"],
                "input": vals["input"],
                "output": vals["output"],
                "cacheRead": vals["cacheRead"],
            }
            for name, vals in b.models.items()
            if vals["total"] > 0
        ),
        key=lambda x: x["tokens"],
        reverse=True,
    )[:8]

    cache_pct = 0.0
    if lifetime_tokens > 0 and model_cache_read > 0:
        cache_pct = round((model_cache_read / lifetime_tokens) * 100.0, 1)

    return {
        "id": b.id,
        "name": b.name,
        "tier": b.tier,
        "lifetimeTokens": lifetime_tokens,
        "todayTokens": today_tokens,
        "peakTokens": peak_tokens,
        "peakDay": peak_day,
        "totalPrompts": b.total_prompts,
        "totalSessions": b.total_sessions,
        "activeDays": len(all_active),
        "longestChatSec": b.longest_chat_sec,
        "currentStreak": cur_streak,
        "longestStreak": longest_streak,
        "inputTokens": model_input,
        "outputTokens": model_output,
        "cacheReadTokens": model_cache_read,
        "cacheCreateTokens": model_cache_create,
        "cacheHitPct": cache_pct,
        "limits": b.limits,
        "topModels": top_models,
        "heatmap": build_heatmap(b.daily, all_active, today_d, weeks=52),
    }


def build_payload(buckets: dict[str, ProviderBucket], today_d: date) -> dict[str, Any]:
    # Keep only providers that have actual activity or active limits
    active_buckets: list[ProviderBucket] = []
    for _pid, b in buckets.items():
        has_usage = (
            sum(b.daily.values()) > 0
            or any(m["total"] > 0 for m in b.models.values())
            or b.total_sessions > 0
            or bool(b.limits)
        )
        if has_usage:
            active_buckets.append(b)

    def sort_key(b: ProviderBucket) -> tuple[int, int, str]:
        tot = max(sum(b.daily.values()), sum(m["total"] for m in b.models.values()))
        idx = PROVIDER_ORDER.index(b.id) if b.id in PROVIDER_ORDER else 99
        return (0 if tot > 0 else 1, -tot, f"{idx:02d}-{b.id}")

    active_buckets.sort(key=sort_key)

    if not active_buckets:
        return {
            "schemaVersion": 1,
            "generatedAt": datetime.now().astimezone().isoformat(timespec="seconds"),
            "generatedDate": today_d.isoformat(),
            "dateLabel": today_d.strftime("%b %d, %Y"),
            "todayTotalTokens": 0,
            "lifetimeTotalTokens": 0,
            "providers": [],
        }

    # Build combined "all" bucket
    all_b = ProviderBucket("all", "All")
    for b in active_buckets:
        for d, tok in b.daily.items():
            all_b.add_day(d, tok)
        all_b.active_dates.update(b.active_dates)
        for mname, mvals in b.models.items():
            all_b.add_model_usage(
                mname,
                inp=mvals["input"],
                out=mvals["output"],
                cache_read=mvals["cacheRead"],
                cache_create=mvals["cacheCreate"],
            )
        all_b.total_prompts += b.total_prompts
        all_b.total_sessions += b.total_sessions
        all_b.longest_chat_sec = max(all_b.longest_chat_sec, b.longest_chat_sec)

    all_summary = summarize_bucket(all_b, today_d)
    provider_summaries = [summarize_bucket(b, today_d) for b in active_buckets]

    # Add per-provider breakdown to "all" view so users can compare Codex vs Claude vs AGY
    all_summary["providerBreakdown"] = [
        {
            "id": p["id"],
            "name": p["name"],
            "tokens": p["lifetimeTokens"],
            "todayTokens": p["todayTokens"],
            "sessions": p["totalSessions"],
            "limits": p["limits"],
        }
        for p in provider_summaries
    ]

    return {
        "schemaVersion": 1,
        "generatedAt": datetime.now().astimezone().isoformat(timespec="seconds"),
        "generatedDate": today_d.isoformat(),
        "dateLabel": today_d.strftime("%b %d, %Y"),
        "todayTotalTokens": all_summary["todayTokens"],
        "lifetimeTotalTokens": all_summary["lifetimeTokens"],
        "providers": [all_summary] + provider_summaries,
    }


def write_payload(payload):
    # ASCII escapes make the encoded byte count identical to the string length.
    output = json.dumps(payload, separators=(",", ":"), ensure_ascii=True) + "\n"
    if len(output) > MAX_OUTPUT:
        raise SystemExit("Collector output limit exceeded")
    sys.stdout.write(output)


def main() -> None:
    signal.alarm(5)
    soft, hard = resource.getrlimit(resource.RLIMIT_AS)
    cap = 384 * 1024 * 1024
    if soft == resource.RLIM_INFINITY or soft > cap:
        resource.setrlimit(resource.RLIMIT_AS, (cap, hard))
    today_d = datetime.now().astimezone().date()
    buckets: dict[str, ProviderBucket] = {}

    load_omarchy_scans(buckets)
    enrich_claude_from_index(buckets)
    enrich_codex(buckets)
    enrich_agy(buckets)
    load_custom_sources(buckets)

    payload = build_payload(buckets, today_d)
    write_payload(payload)


if __name__ == "__main__":
    main()
