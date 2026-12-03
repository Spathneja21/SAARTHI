"""Score the voice parser against voice/eval_cases.jsonl.

Scores what the app actually receives (after the resolver), not the parser's
intermediate words, so the rules and the LLM fallback are judged the same way:
"December 3rd" and "2026-12-03" both count if they land on the same deadline.

    python scripts/eval_voice.py              # rules only
    python scripts/eval_voice.py --hybrid     # rules + LLM fallback (needs VOICE_LLM_* env)
    python scripts/eval_voice.py --hybrid --pace 9   # spaced out for a free tier's rate limit
    python scripts/eval_voice.py --failures   # also list every case that missed
    python scripts/eval_voice.py --cases other.jsonl

Every case runs at one fixed instant, Wednesday 25 November 2026 10:00 IST, so the
expected dates in the file never go stale.
"""
import argparse
import asyncio
import json
import re
import statistics
import sys
import time
from datetime import date, datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from core.tz import IST                          # noqa: E402
from voice.command_parser import parse_command   # noqa: E402
from voice.resolver import resolve               # noqa: E402

NOW = datetime(2026, 11, 25, 10, 0, tzinfo=IST)
CASES = ROOT / "voice" / "eval_cases.jsonl"
FIELDS = ["intent", "name", "deadline", "spoken_at", "duration", "priority", "day"]


def loose(name):
    """Lowercase, punctuation dropped: 'Doctor's appointment' == 'doctors appointment'."""
    return re.sub(r"[^a-z0-9 ]+", "", (name or "").lower()).strip() or None


def stamp(dt):
    return dt.astimezone(IST).strftime("%Y-%m-%dT%H:%M") if dt else None


async def run_one(text, hybrid, pace=0.0):
    """(parsed dict, source, seconds). `pace` waits before each case the LLM will be
    asked about, so a free tier's per-minute limit is not hit by the eval itself."""
    if hybrid and pace:
        from voice.command_parser import needs_fallback
        from voice.llm_fallback import _NOT_FOR_LLM
        reason = needs_fallback(text)
        if reason and reason not in _NOT_FOR_LLM:
            await asyncio.sleep(pace)
    start = time.perf_counter()
    if hybrid:
        from voice.llm_fallback import parse_voice
        parsed, source = await parse_voice(text, NOW)
    else:
        parsed, source = parse_command(text), "rules"
    return parsed, source, time.perf_counter() - start


def actual_fields(parsed):
    r = resolve(parsed, NOW)
    return {
        "intent": parsed["intent"],
        "name": parsed["task_name"],
        "deadline": stamp(r.deadline),
        "spoken_at": stamp(r.spoken_at),
        "duration": parsed["duration_minutes"],
        "priority": r.priority,
        "day": r.day.isoformat() if isinstance(r.day, date) else None,
    }


def scored_fields(expected):
    """Which fields a case is judged on. A show query has no name; only a show
    query is judged on `day` (for an add, the day is already inside the deadline)."""
    fields = ["intent"]
    if expected["intent"] == "unknown":
        return fields
    if expected["intent"] != "show_tasks":
        fields += ["name", "deadline", "spoken_at", "duration", "priority"]
    else:
        fields += ["day"]
    return fields


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hybrid", action="store_true")
    ap.add_argument("--failures", action="store_true")
    ap.add_argument("--pace", type=float, default=0.0,
                    help="seconds to wait before each LLM call (Groq free tier: ~9)")
    ap.add_argument("--cases", type=Path, default=CASES, help="a JSONL file in the same format")
    args = ap.parse_args()

    cases = [json.loads(line) for line in args.cases.read_text().splitlines() if line.strip()]
    hits = {f: 0 for f in FIELDS}
    totals = {f: 0 for f in FIELDS}
    name_exact = name_total = exact_cases = llm_used = 0
    latencies, llm_latencies, failures = [], [], []

    for case in cases:
        parsed, source, secs = await run_one(case["text"], args.hybrid, args.pace)
        latencies.append(secs)
        if source == "llm":
            llm_used += 1
            llm_latencies.append(secs)
        got = actual_fields(parsed)
        missed = []
        for field in scored_fields(case):
            want = case.get(field)
            have = got[field]
            totals[field] += 1
            ok = loose(want) == loose(have) if field == "name" else want == have
            if ok:
                hits[field] += 1
            else:
                missed.append((field, want, have))
            if field == "name":
                name_total += 1
                name_exact += want == have
        if not missed:
            exact_cases += 1
        else:
            failures.append((case["text"], source, missed))

    n = len(cases)
    mode = "rules + LLM fallback" if args.hybrid else "rules only"
    print(f"\nVoice parser eval — {mode} — {n} cases\n")
    print(f"  {'whole case right':22} {exact_cases:4}/{n:<4} {exact_cases / n:6.1%}")
    for field in FIELDS:
        if totals[field]:
            print(f"  {field:22} {hits[field]:4}/{totals[field]:<4} {hits[field] / totals[field]:6.1%}")
    print(f"  {'name, exact casing':22} {name_exact:4}/{name_total:<4} {name_exact / name_total:6.1%}")
    ms = sorted(s * 1000 for s in latencies)
    print(f"\n  latency p50 {statistics.median(ms):.2f} ms, p95 {ms[int(len(ms) * 0.95) - 1]:.2f} ms")
    if args.hybrid:
        print(f"  LLM used on {llm_used}/{n} ({llm_used / n:.0%})", end="")
        if llm_latencies:
            print(f", its median {statistics.median(llm_latencies) * 1000:.0f} ms", end="")
        print()

    if args.failures and failures:
        print(f"\nMissed ({len(failures)}):")
        for text, source, missed in failures:
            tag = " [llm]" if source == "llm" else ""
            print(f"  {text!r}{tag}")
            for field, want, have in missed:
                print(f"      {field}: want {want!r}, got {have!r}")


if __name__ == "__main__":
    asyncio.run(main())
