"""Ask a free LLM to read a command, only when the rules say they are unsure.

Most commands never get here: command_parser.analyze() handles them instantly and
says when it is guessing (an unknown verb, leftover words in the name, a whole
Hinglish sentence...). Only then is the text sent to a model.

Any OpenAI-compatible chat endpoint works, chosen by environment variables, so the
same code runs on a laptop and on the server:

    VOICE_LLM_BASE_URL   https://api.groq.com/openai/v1                           (Groq, free tier)
                         https://generativelanguage.googleapis.com/v1beta/openai  (Gemini, free tier)
                         http://localhost:11434/v1                                (Ollama, self-hosted)
    VOICE_LLM_API_KEY    the provider's key (Ollama needs none)
    VOICE_LLM_MODEL      e.g. qwen/qwen3.8-27b (Groq) or gemini-2.5-flash (Gemini)
    VOICE_LLM_TIMEOUT    seconds to wait for each provider, default 3

A backup provider, tried only when the first one fails (rate limit, outage, timeout,
an answer that does not check out), takes the same three settings with BACKUP_:

    VOICE_LLM_BACKUP_BASE_URL / VOICE_LLM_BACKUP_API_KEY / VOICE_LLM_BACKUP_MODEL

Unset means off. Whatever goes wrong — no config, a timeout, a rate limit, JSON that
does not parse, values that do not check out — the next provider is tried, and after
the last the rules' result is used, so this can make an answer better but never
break one. Worst case the user waits two timeouts.

The model returns the same *words* the rules do ("friday", "3 PM", or an ISO date),
and each one is checked by the resolver before it is accepted. It never sees task
ids and never changes anything: the app still shows its confirm card.
"""
import asyncio
import json
import logging
import os
import re
from datetime import datetime

import requests

from core.tz import IST

from .command_parser import _empty, analyze
from .resolver import relative_minutes, resolve_day, resolve_time

log = logging.getLogger(__name__)

INTENTS = {"add_task", "delete_task", "complete_task", "show_tasks", "reschedule_task", "unknown"}
PRIORITIES = {"low", "medium", "high"}
MAX_NAME_LENGTH = 120

# Reasons the rules give that an LLM cannot fix: the response holds one command,
# so for two at once the reply asks the user to say them one at a time instead.
_NOT_FOR_LLM = {"multiple_commands"}

_PROMPT = """You turn one spoken command for a task planner app into JSON.
The text came from speech recognition, so it may lack punctuation or mix Hindi and English (Hinglish).
Today is {today}. The time now is {clock} (India, IST).

Reply with only a JSON object with exactly these keys:
- "intent": one of "add_task", "delete_task", "complete_task", "show_tasks", "reschedule_task", "unknown".
- "task_name": a short task title in English, as the user would write it ("Submit report", "Call mom"). No dates, times, durations or priority in it. null for show_tasks or unknown.
- "date": the day the user named, or null. Use "today", "tomorrow", "day after tomorrow", a weekday ("friday"), "next friday", "this week", "next week", "this weekend", "next weekend", or an exact date as "YYYY-MM-DD".
- "time": the time of day named, or null. Use "3 PM", "11:30 AM", "18:30", "morning", "afternoon", "evening", "night", or "in 30 minutes" for a time relative to now. If the user gave an hour with no AM/PM and no part of the day, write just the number ("7").
- "deadline": the day something is due ("by friday", "due on the 5th", "before Sunday"), same format as "date", or null.
- "duration_minutes": how long the task takes, as a whole number of minutes, or null.
- "priority": "low", "medium" or "high" if the user said one (urgent/important/asap = "high"), else null.

Rules: use null for anything the user did not say; never invent a date or time. For reschedule_task, "date"/"time" are the new ones. If the user corrects themselves ("actually", "no wait"), use the correction. If it is not a command for the planner, use "unknown".

Examples:
"kal shaam 7 baje gym jana hai" -> {{"intent":"add_task","task_name":"Gym","date":"tomorrow","time":"7 PM","deadline":null,"duration_minutes":null,"priority":null}}
"parso report submit karna hai" -> {{"intent":"add_task","task_name":"Submit report","date":"day after tomorrow","time":null,"deadline":null,"duration_minutes":null,"priority":null}}
"put my dentist thing on the calendar for december 3rd at 4" -> {{"intent":"add_task","task_name":"Dentist appointment","date":"{example_date}","time":"4","deadline":null,"duration_minutes":null,"priority":null}}
"I wrapped up the essay" -> {{"intent":"complete_task","task_name":"Essay","date":null,"time":null,"deadline":null,"duration_minutes":null,"priority":null}}
"gym ko friday kar do, no wait, saturday morning" -> {{"intent":"reschedule_task","task_name":"Gym","date":"saturday","time":"morning","deadline":null,"duration_minutes":null,"priority":null}}
"what's lined up for me tomorrow" -> {{"intent":"show_tasks","task_name":null,"date":"tomorrow","time":null,"deadline":null,"duration_minutes":null,"priority":null}}
"the weather is nice" -> {{"intent":"unknown","task_name":null,"date":null,"time":null,"deadline":null,"duration_minutes":null,"priority":null}}"""


_PROVIDER_PREFIXES = ("VOICE_LLM_", "VOICE_LLM_BACKUP_")   # tried in this order


def _providers() -> list[tuple[str, str, str]]:
    """(base url, key, model) for each configured provider, main one first."""
    providers = []
    for prefix in _PROVIDER_PREFIXES:
        base = (os.getenv(f"{prefix}BASE_URL") or "").strip().rstrip("/")
        model = (os.getenv(f"{prefix}MODEL") or "").strip()
        if base and model:
            providers.append((base, (os.getenv(f"{prefix}API_KEY") or "").strip(), model))
    return providers


def enabled() -> bool:
    return bool(_providers())


def _prompt(now: datetime) -> str:
    local = now.astimezone(IST)
    year = local.year if (local.month, local.day) <= (12, 3) else local.year + 1
    return _PROMPT.format(today=local.strftime("%A %d %B %Y"), clock=local.strftime("%H:%M"),
                          example_date=f"{year}-12-03")


def _word(value):
    """A non-empty string, lowercased and trimmed, or None."""
    if not isinstance(value, str):
        return None
    value = re.sub(r"\s+", " ", value).strip()
    return value or None


def _clean(data, raw_text: str, now: datetime) -> dict | None:
    """The model's JSON as a parse dict, keeping only values that check out.

    Returns None (use the rules) when the answer is unusable as a whole: no valid
    intent, or a task command with no name.
    """
    if not isinstance(data, dict):
        return None
    intent = (_word(data.get("intent")) or "").lower()
    if intent not in INTENTS:
        return None

    out = _empty(raw_text)
    out["intent"] = intent

    name = _word(data.get("task_name"))
    if name and intent not in ("show_tasks", "unknown"):
        name = name[:MAX_NAME_LENGTH].strip(" .,")
        out["task_name"] = name[:1].upper() + name[1:]
    if intent not in ("show_tasks", "unknown") and not out["task_name"]:
        return None

    for key in ("date", "deadline"):
        word = (_word(data.get(key)) or "").lower()
        if word and resolve_day(word, now) is not None:
            out[key] = word

    time_word = _word(data.get("time"))
    if time_word and (relative_minutes(time_word) is not None
                      or resolve_time(time_word, now) is not None):
        out["time"] = time_word.upper() if re.search(r"[ap]m$", time_word, re.I) else time_word.lower()

    duration = data.get("duration_minutes")
    if isinstance(duration, str) and duration.strip().isdigit():
        duration = int(duration)
    if isinstance(duration, (int, float)) and not isinstance(duration, bool) and 1 <= duration <= 1440:
        out["duration_minutes"] = int(duration)

    priority = (_word(data.get("priority")) or "").lower()
    if priority in PRIORITIES:
        out["priority"] = priority

    if out["deadline"] and out["date"] == out["deadline"]:
        out["date"] = None            # "before friday" is a deadline, not a start date
    return out


def _post(url: str, headers: dict, body: dict, timeout: float) -> dict:
    response = requests.post(url, headers=headers, json=body, timeout=timeout)
    response.raise_for_status()
    return response.json()


async def llm_parse(text: str, now: datetime) -> dict | None:
    """The first configured provider's usable reading of `text`, or None if they are
    all off or all failed."""
    for base, key, model in _providers():
        result = await _ask(base, key, model, text, now)
        if result is not None:
            return result
    return None


async def _ask(base: str, key: str, model: str, text: str, now: datetime) -> dict | None:
    """One provider's reading of `text`, validated, or None if it failed."""
    host = re.sub(r"^https?://([^/]+).*", r"\1", base)
    headers = {"Content-Type": "application/json"}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    body = {
        "model": model,
        "temperature": 0,
        "max_tokens": 300,
        "response_format": {"type": "json_object"},
        "messages": [
            {"role": "system", "content": _prompt(now)},
            {"role": "user", "content": text},
        ],
    }
    timeout = float(os.getenv("VOICE_LLM_TIMEOUT") or 3)
    try:
        reply = await asyncio.to_thread(_post, f"{base}/chat/completions", headers, body, timeout)
        content = reply["choices"][0]["message"]["content"] or ""
        content = re.sub(r"^```(?:json)?\s*|\s*```$", "", content.strip())
        data = json.loads(content)
    except (requests.RequestException, KeyError, IndexError, TypeError, ValueError) as error:
        # The command itself is not logged: it is the user's own words.
        log.warning("voice LLM fallback failed at %s (%s): %s", host, type(error).__name__,
                    getattr(getattr(error, "response", None), "status_code", "") or error)
        return None
    result = _clean(data, text, now)
    if result is None:
        log.warning("voice LLM fallback at %s gave an unusable answer", host)
    return result


async def parse_voice(text: str, now: datetime) -> tuple[dict, str]:
    """(parsed, source): the rules' result, or the LLM's when the rules were unsure
    and the LLM gave a usable answer. `source` is "rules" or "llm"."""
    parsed, reason = analyze(text)
    if reason is None or reason in _NOT_FOR_LLM:
        return parsed, "rules"
    better = await llm_parse(text, now)
    if better is None:
        return parsed, "rules"
    return better, "llm"
