"""
Text and voice inputs for the chat panel (chat/voice plan, step 1).

    typed text ─────────────────────────────┐
    recording ─► transcribe() (Gemini) ─────┴─► understand() ─► reply + confirm card
                                                              └─► confirm(token, yes|no)

understand() uses the vendored saarthi-voice-parser (backend/voice/): rules
first, the Gemini fallback only when the rules are unsure, then the resolver for
real IST datetimes, the matcher for which existing task is meant, and the reply
sentence to read back. A confirmed command is applied by main.apply_command, which may ask a
follow-up (ask/take): why move it, added by mistake?, anything else before planning?
"""
import asyncio
import base64
import os
import secrets
from datetime import datetime, time, timedelta

import requests
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from agent.executor import PRIORITY           # backend's 1-10 scale: low 2, medium 5, high 8
from core.tz import IST, now as ist_now
from models.models import ScheduledSlot, Task, TaskStatus
from voice.llm_fallback import parse_voice
from voice.matcher import match_tasks
from voice.replies import NEEDS_MATCH, build_reply
from voice.resolver import resolve

ACTIONS     = ("add_task", "delete_task", "complete_task", "reschedule_task")
CLOSED      = (TaskStatus.COMPLETED, TaskStatus.ABANDONED)
TOKEN_TTL   = timedelta(minutes=15)
MAX_AUDIO   = 8 * 1024 * 1024              # bytes, about 4 minutes of 16 kHz mono WAV
STT_MODELS  = [m.strip() for m in os.getenv(
    "GEMINI_STT_MODELS", "gemini-flash-lite-latest,gemini-3.8-flash,gemini-flash-latest").split(",") if m.strip()]
STT_TIMEOUT = float(os.getenv("GEMINI_STT_TIMEOUT", "25"))
CHAT_TURNS  = 12                           # earlier messages sent along for context
_STT_PROMPT = ("Transcribe this audio exactly as spoken. It is a short command for a task-planner app, "
               "possibly in Hinglish. Reply with only the words spoken, no quotes or notes. "
               "If there is no speech, reply with nothing.")

# ponytail: in-memory, single-process store; move to Redis/DB when running several workers.
_PENDING: dict[str, dict] = {}


def _iso(dt: datetime | None) -> str | None:
    return dt.isoformat() if dt else None


async def _day_items(user_id, day, db: AsyncSession) -> list[tuple[str, datetime]]:
    """(title, start) of the user's active slots on `day`, for "what do I have on Friday"."""
    start = datetime.combine(day, time.min, IST)
    rows = (await db.execute(
        select(Task.title, ScheduledSlot.scheduled_start)
        .join(Task, Task.id == ScheduledSlot.task_id)
        .where(ScheduledSlot.user_id == user_id, ScheduledSlot.is_active == True,   # noqa: E712
               ScheduledSlot.scheduled_start >= start, ScheduledSlot.scheduled_start < start + timedelta(days=1))
    )).all()
    return [(title, s.astimezone(IST)) for title, s in rows]


async def understand(text: str, user_id, db: AsyncSession, *, input_kind: str = "text",
                     history: list[dict] | None = None) -> dict:
    """Parse one command and say it back; anything that isn't a command is a normal
    chat with Gemini. Read-only: tasks are looked at, never changed."""
    now = ist_now()
    parsed, read_by = await parse_voice(text, now)
    res = resolve(parsed, now)
    intent = parsed.get("intent", "unknown")

    open_tasks = [t for t in (await db.execute(select(Task).where(
        Task.user_id == user_id, Task.status.not_in(CLOSED)))).scalars().all()]
    matches = match_tasks(parsed.get("task_name"), open_tasks) if intent in NEEDS_MATCH else []
    matched = matches[0][0] if matches else None
    day_items = await _day_items(user_id, res.day or now.astimezone(IST).date(), db) if intent == "show_tasks" else []
    reply = build_reply(parsed, res, now, matched_title=matched.title if matched else None, day_items=day_items)
    if intent == "unknown":
        try:
            reply, model = await chat(text, history or [], open_tasks)
            read_by = f"chat · {model}"
        except RuntimeError as e:
            reply = f"{reply} (Chat is unavailable right now: {e})"

    # How the command will be applied (intents.md): a spoken time = a fixed time;
    # "by <day>" / a day only = a deadline; a move with neither = ask why (planner picks).
    mode = None
    if intent == "add_task":
        mode = "fixed" if parsed.get("time") and not parsed.get("deadline") and parsed.get("rigid") is not False \
            else "deadline"
    elif intent == "reschedule_task" and matched:
        mode = "fixed" if parsed.get("time") else "deadline" if res.deadline else "reason"
        if mode == "deadline":
            reply = f"Change the deadline of {matched.title} to {res.deadline.astimezone(IST):%a %d %b}?"
        elif mode == "reason":
            reply = f"Move {matched.title} and let the planner find it a new time?"
    actionable = intent in ACTIONS and (intent not in NEEDS_MATCH or matched)
    result = {
        "input": input_kind,
        "text": text,
        "intent": intent,
        "task_name": parsed.get("task_name"),
        "deadline": _iso(res.deadline),
        "spoken_at": _iso(res.spoken_at),
        "day": res.day.isoformat() if res.day else None,
        "duration_minutes": parsed.get("duration_minutes"),
        "priority": parsed.get("priority"),
        "priority_value": PRIORITY.get(parsed.get("priority"), 5) if parsed.get("priority") else None,
        "rigid": parsed.get("rigid"),
        "mode": mode,
        "multiple": bool(parsed.get("multiple")),
        "read_by": read_by,
        "matched_task": {"id": str(matched.id), "title": matched.title, "score": round(matches[0][1], 2)} if matched else None,
        "other_matches": [{"id": str(t.id), "title": t.title, "score": round(s, 2)} for t, s in matches[1:]],
        "reply": reply,
        "needs_confirmation": actionable,
        "token": None,
        "expires_at": None,
    }
    if actionable:
        result["token"] = ask(user_id, "confirm", result=result)
        result["expires_at"] = _iso(now + TOKEN_TTL)
    return result


def _sweep(now: datetime) -> None:
    for tok in [t for t, p in _PENDING.items() if now - p["created"] > TOKEN_TTL]:
        _PENDING.pop(tok, None)


def ask(user_id, kind: str, **data) -> str:
    """Open a question the chat is waiting on; returns its token. Kinds:
    confirm (a parsed command: yes/no), reason (why move it), mistaken (added by
    mistake?: yes/no), plan ("anything else?": yes = plan now / no)."""
    now = ist_now()
    _sweep(now)
    token = secrets.token_urlsafe(12)
    _PENDING[token] = {"user_id": str(user_id), "created": now, "kind": kind, **data}
    return token


def take(token: str, user_id) -> dict:
    """The open question for `token` (removed: one answer per question).
    Raises LookupError for an unknown, used, expired or someone else's token."""
    _sweep(ist_now())
    pending = _PENDING.get(token)
    if pending is None or pending["user_id"] != str(user_id):
        raise LookupError("This question has expired or was already answered. Say the command again.")
    return _PENDING.pop(token)


REASONS = ("new_task", "not_feeling", "unknown")
_REASON_PROMPT = """A user is moving a planned task to another time. Sort their reason into exactly one word:
new_task    - something else came up at that time (another task, meeting, plan, emergency)
not_feeling - they don't feel like doing it now (tired, lazy, bored, not in the mood)
unknown     - no clear reason, or anything else
Reply with only the word."""


async def classify_reason(text: str) -> str:
    """Free-text reschedule reason -> new_task | not_feeling | unknown (Gemini; unknown if it fails)."""
    t = text.strip().lower().replace(" ", "_")
    if t in REASONS:
        return t
    try:
        out, _ = await _gemini({"system_instruction": {"parts": [{"text": _REASON_PROMPT}]},
                                "contents": [{"role": "user", "parts": [{"text": text}]}]}, "Reason")
    except RuntimeError:
        return "unknown"
    word = out.strip().lower().strip(".'\"` ")
    return word if word in REASONS else "unknown"


def _gemini_call(body: dict, model: str) -> str:
    key = os.getenv("GEMINI_API_KEY")
    if not key:
        raise RuntimeError("GEMINI_API_KEY is not set in backend/.env")
    r = requests.post(f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
                      headers={"x-goog-api-key": key}, json=body, timeout=STT_TIMEOUT)
    r.raise_for_status()
    parts = r.json()["candidates"][0]["content"].get("parts", [])
    return " ".join(p.get("text", "") for p in parts).strip()


async def _gemini(body: dict, what: str) -> tuple[str, str]:
    """Run `body` on each model in STT_MODELS until one answers (busy/unavailable -> next).
    Returns (text, model). Raises RuntimeError when every model fails."""
    errors = []
    for model in STT_MODELS:
        try:
            return await asyncio.to_thread(_gemini_call, body, model), model
        except requests.HTTPError as e:
            errors.append(f"{model}: HTTP {e.response.status_code}")
        except (requests.RequestException, KeyError, IndexError) as e:
            errors.append(f"{model}: {type(e).__name__}")
    raise RuntimeError(f"{what} failed (" + "; ".join(errors) + ").")


async def transcribe(audio: bytes, mime_type: str = "audio/wav") -> tuple[str, str]:
    """Speech -> text with Gemini. Returns (text, model)."""
    if not audio:
        raise ValueError("The recording is empty.")
    if len(audio) > MAX_AUDIO:
        raise ValueError(f"The recording is too long ({len(audio) // 1024} KB; limit {MAX_AUDIO // 1024} KB).")
    text, model = await _gemini({"contents": [{"parts": [
        {"text": _STT_PROMPT},
        {"inline_data": {"mime_type": mime_type, "data": base64.b64encode(audio).decode()}},
    ]}]}, "Speech-to-text")
    return text.strip('"'), model


_CHAT_PROMPT = """You are Saarthi, a friendly assistant inside a task-planner app. Talk naturally and briefly
(1-4 sentences, plain text, no markdown). The user may write in English or Hinglish; answer in the same style.
You cannot change tasks yourself. If the user wants to add, move, complete or delete a task, tell them to say it
as a command, e.g. "add gym tomorrow at 7 pm for an hour" or "move the report to friday".
It is now {now}. The user's open tasks: {tasks}"""


async def chat(text: str, history: list[dict], open_tasks: list) -> tuple[str, str]:
    """Normal conversation with Gemini. Sends only the chat turns and open task titles/deadlines."""
    tasks = "; ".join(f"{t.title}" + (f" (due {t.deadline.astimezone(IST):%a %d %b %H:%M})" if t.deadline else "")
                      for t in open_tasks[:20]) or "none"
    turns = [{"role": "model" if h["role"] == "assistant" else "user", "parts": [{"text": h["text"]}]}
             for h in history[-CHAT_TURNS:] if h.get("text")]
    turns.append({"role": "user", "parts": [{"text": text}]})
    return await _gemini({
        "system_instruction": {"parts": [{"text": _CHAT_PROMPT.format(now=f"{ist_now():%A %d %B %Y, %H:%M} IST", tasks=tasks)}]},
        "contents": turns,
    }, "Chat")
