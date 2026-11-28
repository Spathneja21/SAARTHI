"""
Turns command_parser's words ("tomorrow", "3 PM", "friday") into IST datetimes,
and maps its priority words onto Task.priority (1-10). Pure, no DB.
"""
import re
from datetime import datetime, time, timedelta

from core.tz import IST

PRIORITY = {"low": 2, "medium": 5, "high": 8}
DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
END_OF_DAY = time(23, 59)


def parse_time(s: str | None) -> time | None:
    """'3 PM' / '6:30 PM' / '18:30' -> time."""
    m = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?", (s or "").strip().lower())
    if not m:
        return None
    h, mins, ap = int(m.group(1)), int(m.group(2) or 0), m.group(3)
    if ap:
        h = h % 12 + (12 if ap == "pm" else 0)
    return time(h, mins) if h < 24 and mins < 60 else None


def resolve_when(date_word: str | None, time_str: str | None, now: datetime,
                 default_time: time | None = None) -> datetime:
    """Date word + time string -> IST datetime.

    No date: today, or tomorrow if that time has already passed.
    No time: default_time, else end of day.
    Weekday: its next occurrence, today included.
    """
    now = now.astimezone(IST)
    day = now.date()
    w = (date_word or "").lower()
    if w == "tomorrow":
        day += timedelta(days=1)
    elif w == "day after tomorrow":
        day += timedelta(days=2)
    elif w in DAYS:
        day += timedelta(days=(DAYS.index(w) - now.weekday()) % 7)

    at = datetime.combine(day, parse_time(time_str) or default_time or END_OF_DAY, IST)
    if not date_word and at < now:
        at += timedelta(days=1)
    return at


if __name__ == "__main__":
    now = datetime(2026, 11, 15, 17, 0, tzinfo=IST)            # a Sunday, 5 PM
    assert resolve_when("tomorrow", "3 PM", now) == datetime(2026, 11, 16, 15, 0, tzinfo=IST)
    assert resolve_when("friday", None, now) == datetime(2026, 11, 20, 23, 59, tzinfo=IST)
    assert resolve_when("sunday", "9:30 pm", now) == datetime(2026, 11, 15, 21, 30, tzinfo=IST)
    assert resolve_when(None, "3 PM", now) == datetime(2026, 11, 16, 15, 0, tzinfo=IST)   # passed → tomorrow
    assert resolve_when("today", None, now, time(10)) == datetime(2026, 11, 15, 10, 0, tzinfo=IST)
    assert parse_time("18:30") == time(18, 30) and parse_time("12 AM") == time(0, 0)
    print("ok")
