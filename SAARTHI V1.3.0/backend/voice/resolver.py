"""Turn the parser's words into values the API accepts.

The parser says "friday" and "3 PM"; TaskCreate wants an IST datetime. Which Friday
depends on what day it is, so `now` is a parameter rather than a call to the clock —
the route passes `core.tz.now()`, the tests pass a fixed instant, and a test about
"friday" means the same thing whichever day it runs on.

The app has no "start at" field: the user gives a deadline and a duration and CP-SAT
picks the slot. So a spoken date and time become the *deadline* unless the user named
a deadline separately ("on monday at 5 pm, before wednesday"); in that case the start
they said is still returned as `spoken_at`, so the app can show it rather than drop it.

Words understood (from the rules parser, and from the LLM fallback, which is told to
use the same words or an ISO date):

    days   today, tonight, tomorrow, day after tomorrow, <weekday>, this/next <weekday>,
           this/next week, this/next weekend, in <n> days, <month> <day>, 28th, 2026-12-03
    times  3 PM, 11:20 AM, 18:30, 08:30, a bare 7 or 1:30, morning, afternoon, evening,
           night, in <n> minutes
"""
import re
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta

from core.tz import IST

from .command_parser import DAYS, MONTH_NAMES

# The app's priority control runs 1-5 with 3 as its default.
PRIORITY_LEVELS = {"low": 2, "medium": 3, "high": 5}

# A day with no time named means "any time that day".
END_OF_DAY = time(23, 59)

# "tomorrow morning" with no hour: when in that part of the day to put it.
DAYPART_TIMES = {"morning": time(9, 0), "afternoon": time(14, 0),
                 "evening": time(19, 0), "night": time(21, 0)}

# A bare hour ("at 7") is never read as between midnight and 6 AM: nobody means
# "at 3" as 3 AM. Inside this window only the PM reading is kept.
_EARLIEST_BARE = time(6, 0)

_WEEK_WORDS = {"this week", "next week", "this weekend", "next weekend"}


@dataclass(frozen=True)
class Resolved:
    deadline: datetime | None   # what goes into the task
    spoken_at: datetime | None  # the date/time the user said, when it is not the deadline
    day: date | None            # the date the user named, for "show my tasks for <day>"
    priority: int | None


def parse_time(text: str | None) -> time | None:
    """'3 PM' / '11:20 AM' / '18:30' -> time. 12 AM is midnight, 12 PM is noon.

    A bare '7' or '7:30' is read on the 24-hour clock here; resolve_time is what
    decides between 7 AM and 7 PM for one said out loud.
    """
    if not text:
        return None
    m = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?\s*(AM|PM)?", text.strip(), re.IGNORECASE)
    if not m:
        return None
    hour, minute, meridiem = int(m.group(1)), int(m.group(2) or 0), (m.group(3) or "").upper()
    if meridiem:
        if not 1 <= hour <= 12:
            return None
        hour = hour % 12 + (12 if meridiem == "PM" else 0)
    if hour > 23 or minute > 59:
        return None
    return time(hour, minute)


def is_ambiguous_time(text: str | None) -> bool:
    """True for a spoken hour with no AM/PM: '7', '1:30' — but not '18:30' or '08:30'."""
    return bool(text) and re.fullmatch(r"(?:1[0-2]|[1-9])(?::[0-5]\d)?", text.strip()) is not None


def relative_minutes(text: str | None) -> int | None:
    """'in 120 minutes' -> 120."""
    m = re.fullmatch(r"in (\d+) minutes?", (text or "").strip().lower())
    return int(m.group(1)) if m else None


def resolve_time(text: str | None, now: datetime, day: date | None = None) -> time | None:
    """The clock time meant by a spoken time word.

    A bare hour picks AM or PM. On today (or no day named) it is the next one still
    to come: at 10:00, "at 7" is 7 PM and "at 11" is 11 AM. On a later day there is no
    "next", so 6-11 read as morning and 12-5 as afternoon: "tomorrow at 7" is 7 AM,
    "tomorrow at 3" is 3 PM. The confirm card shows the result for the user to fix.
    """
    if not text:
        return None
    word = text.strip().lower()
    if word in DAYPART_TIMES:
        return DAYPART_TIMES[word]
    if not is_ambiguous_time(word):
        return parse_time(word)

    hour_text, _, minute_text = word.partition(":")
    hour, minute = int(hour_text) % 12, int(minute_text or 0)
    candidates = [t for t in (time(hour, minute), time(hour + 12, minute)) if t >= _EARLIEST_BARE]
    local = now.astimezone(IST)
    if day is None or day == local.date():
        upcoming = [t for t in candidates if t > local.time()]
        return (upcoming or candidates)[0]
    return candidates[0]


def _week_range(word: str, today: date) -> tuple[date, date]:
    """First and last day meant by a week word. Weeks start on Monday."""
    this_monday = today - timedelta(days=today.weekday())
    monday = this_monday + timedelta(days=7) if word.startswith("next") else this_monday
    if word.endswith("weekend"):
        first = max(monday + timedelta(days=5), today)
        return first, monday + timedelta(days=6)
    return max(monday, today), monday + timedelta(days=6)


def _month_day(month: int, day_of_month: int, today: date) -> date | None:
    """The next <month> <day> on or after today."""
    for year in (today.year, today.year + 1):
        try:
            candidate = date(year, month, day_of_month)
        except ValueError:
            return None
        if candidate >= today:
            return candidate
    return None


def _ordinal_day(day_of_month: int, today: date) -> date | None:
    """'the 28th': this month's if it is still ahead, else the next month that has one."""
    year, month = today.year, today.month
    for _ in range(13):
        try:
            candidate = date(year, month, day_of_month)
            if candidate >= today:
                return candidate
        except ValueError:
            pass
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)
    return None


def resolve_day(word: str | None, now: datetime, at: time | None = None, *,
                first: bool = False) -> date | None:
    """A date word -> a calendar date in IST.

    A bare weekday is its next occurrence, and today counts unless the time named has
    already passed. "next <weekday>" is that weekday in *next* week (weeks start
    Monday), so on a Monday "next friday" is eleven days away, not four.

    A week word ("next week") is a range: its last day, as a deadline means "by the
    end of it"; `first=True` gives its first day instead, for "show my tasks".
    """
    if not word:
        return None
    today = now.astimezone(IST).date()
    word = re.sub(r"\s+", " ", word.strip().lower())
    if word in ("today", "tonight"):
        return today
    if word == "tomorrow":
        return today + timedelta(days=1)
    if word == "day after tomorrow":
        return today + timedelta(days=2)
    if word in _WEEK_WORDS or word == "weekend":
        start, end = _week_range("this weekend" if word == "weekend" else word, today)
        return start if first else end

    m = re.fullmatch(r"in (\d+) days?", word)
    if m:
        return today + timedelta(days=int(m.group(1)))
    m = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", word)
    if m:
        try:
            return date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
        except ValueError:
            return None
    m = re.fullmatch(rf"({'|'.join(MONTH_NAMES)}) (\d{{1,2}})", word)
    if m:
        return _month_day(MONTH_NAMES.index(m.group(1)) + 1, int(m.group(2)), today)
    m = re.fullmatch(r"(\d{1,2})(?:st|nd|rd|th)", word)
    if m:
        return _ordinal_day(int(m.group(1)), today)

    modifier, _, weekday = word.rpartition(" ")
    if weekday not in DAYS or modifier not in ("", "this", "next"):
        return None
    target = DAYS.index(weekday)
    if modifier == "next":
        next_monday = today + timedelta(days=7 - today.weekday())
        return next_monday + timedelta(days=target)
    ahead = (target - today.weekday()) % 7
    if ahead == 0 and at is not None and at <= now.astimezone(IST).time():
        ahead = 7
    return today + timedelta(days=ahead)


def _at(day: date, t: time) -> datetime:
    return datetime.combine(day, t, tzinfo=IST)


def resolve(parsed: dict, now: datetime) -> Resolved:
    time_word = parsed.get("time")
    date_word = parsed.get("date")
    deadline_word = parsed.get("deadline")

    # "show my tasks for next week" looks at the first day of it.
    if parsed.get("intent") == "show_tasks":
        return Resolved(deadline=None, spoken_at=None,
                        day=resolve_day(date_word, now, first=True), priority=None)

    # A bare "at 7" means AM or PM depending on which day it is on, and a weekday
    # depends on whether the time has passed — so settle the day roughly first.
    context_day = resolve_day(date_word, now) or resolve_day(deadline_word, now)
    at = resolve_time(time_word, now, context_day)
    day = resolve_day(date_word, now, at)

    # The instant the user named, if they named one.
    spoken_at = None
    rel = relative_minutes(time_word)
    if rel is not None:
        # "in 2 hours": an instant, whatever day word came with it.
        spoken_at = (now + timedelta(minutes=rel)).replace(second=0, microsecond=0)
        at, day = None, None
    elif day and at:
        spoken_at = _at(day, at)
    elif at:
        # A time with no day: today, or tomorrow if that time has already gone.
        spoken_at = _at(now.astimezone(IST).date(), at)
        if spoken_at <= now:
            spoken_at += timedelta(days=1)
    elif day:
        spoken_at = _at(day, END_OF_DAY)

    deadline_day = resolve_day(deadline_word, now)
    if deadline_day:
        # "by friday at 5 pm" leaves the parser with a deadline and a time but no
        # separate date — the time belongs to the deadline.
        deadline = _at(deadline_day, at if (at and not day) else END_OF_DAY)
        if at and not day:
            spoken_at = None
        # "tomorrow at 11, due friday", said on a Friday: a bare weekday is the
        # next one that still leaves room for the start the user named.
        while spoken_at and deadline < spoken_at and (deadline_word or "").split()[-1] in DAYS:
            deadline += timedelta(days=7)
    else:
        deadline, spoken_at = spoken_at, None

    priority = PRIORITY_LEVELS.get((parsed.get("priority") or "").lower())
    return Resolved(deadline=deadline, spoken_at=spoken_at, day=day, priority=priority)
