"""The sentence the phone reads aloud.

Adapted from Sahil's `build_response` (voicemodel/tts_service.py). Two changes:

* It is a **read-back of what was understood**, spoken as the confirm card opens —
  "Adding database assignment, due Friday at 3 PM" — not a past-tense "I have
  scheduled…". Nothing has happened yet when this is built, and the user can still edit
  the card, so a sentence claiming the result would sometimes be false.
* `show_tasks` summarises real booked slots passed in by the caller, instead of
  reading a CSV file.

Pocket TTS and `winsound` are gone: the phone does the speaking.
"""
from datetime import date, datetime, timedelta
from typing import Iterable

from core.tz import IST

from .resolver import END_OF_DAY, Resolved

NEEDS_MATCH = {"delete_task", "complete_task", "reschedule_task"}


def format_duration(minutes):
    """Convert integer minutes into natural spoken text."""
    if not minutes:
        return ""
    hours, mins = divmod(int(minutes), 60)
    parts = []
    if hours:
        parts.append(f"{hours} hour" + ("s" if hours > 1 else ""))
    if mins:
        parts.append(f"{mins} minute" + ("s" if mins > 1 else ""))
    return " and ".join(parts)


def format_time(dt: datetime) -> str:
    """15:00 -> '3 PM', 11:20 -> '11:20 AM'."""
    text = dt.astimezone(IST).strftime("%I:%M %p").lstrip("0")
    return text.replace(":00", "")


def describe_day(d: date, now: datetime) -> str:
    today = now.astimezone(IST).date()
    if d == today:
        return "today"
    if d == today + timedelta(days=1):
        return "tomorrow"
    if today < d < today + timedelta(days=7):
        return d.strftime("%A")
    return f"{d.strftime('%A')} {d.day} {d.strftime('%B')}"


def describe_when(dt: datetime, now: datetime) -> str:
    local = dt.astimezone(IST)
    text = describe_day(local.date(), now)
    if local.time() != END_OF_DAY:
        text += f" at {format_time(local)}"
    return text


def build_reply(parsed: dict, resolved: Resolved, now: datetime, *,
                matched_title: str | None = None,
                day_items: Iterable[tuple[str, datetime]] = ()) -> str:
    reply = _reply(parsed, resolved, now, matched_title, day_items)
    # "Delete gym and the report": the response holds one command, so say so rather
    # than silently dropping the second.
    # Not on "I couldn't find...": there is nothing to do first, so nothing to queue.
    intent = parsed.get("intent", "unknown")
    found = intent not in NEEDS_MATCH or matched_title
    if parsed.get("multiple") and intent != "unknown" and found:
        return f"One at a time: {reply} Then tell me the next one."
    return reply


def _reply(parsed, resolved, now, matched_title, day_items) -> str:
    intent = parsed.get("intent", "unknown")
    task = parsed.get("task_name") or "your task"

    if intent in NEEDS_MATCH and not matched_title:
        return f"I couldn't find a task called {task}."

    if intent == "add_task":
        msg = f"Adding {task}"
        if resolved.deadline:
            msg += f", due {describe_when(resolved.deadline, now)}"
        if parsed.get("duration_minutes"):
            msg += f", for {format_duration(parsed['duration_minutes'])}"
        if parsed.get("priority"):
            msg += f", {parsed['priority']} priority"
        return msg + "."

    if intent == "reschedule_task":
        if resolved.deadline:
            return f"Moving {matched_title} to {describe_when(resolved.deadline, now)}."
        return f"When should {matched_title} be due?"

    if intent == "delete_task":
        return f"Delete {matched_title}?"

    if intent == "complete_task":
        return f"Mark {matched_title} as done?"

    if intent == "show_tasks":
        return build_schedule_summary(day_items, resolved.day, now)

    return "Sorry, I didn't quite catch that. Could you please repeat it?"


def build_schedule_summary(items: Iterable[tuple[str, datetime]], day: date | None,
                           now: datetime) -> str:
    """'You have 2 tasks tomorrow: gym at 7 PM, physics revision at 9 PM.'"""
    label = describe_day(day or now.astimezone(IST).date(), now)
    if label not in ("today", "tomorrow"):
        label = f"on {label}"
    items = sorted(items, key=lambda item: item[1])
    if not items:
        return f"You have nothing scheduled {label}."
    count = f"{len(items)} task" + ("s" if len(items) > 1 else "")
    listed = ", ".join(f"{title} at {format_time(start)}" for title, start in items)
    return f"You have {count} {label}: {listed}."
