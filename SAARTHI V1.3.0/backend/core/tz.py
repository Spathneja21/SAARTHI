"""Single source of truth for the app's timezone.

Everything AURA computes — task timestamps, scheduler day windows, the
hour_of_day recorded on events and fed to the ML models — is in IST.
DB columns are timestamptz, so they still store absolute instants; this
only fixes what the app *means* when it says "08:00".
"""
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

# Asia/Kolkata has no DST, so `.replace(hour=...)` on an IST-aware datetime
# is safe. Do not copy that pattern to a zone that observes DST.
IST = ZoneInfo("Asia/Kolkata")

# Testing clock: an offset (seconds) from real time, kept in a file so the API,
# Celery and Streamlit processes all see the same jump and it survives --reload.
# No file = real time. Time keeps ticking from the jumped-to point.
# ponytail: one file read per now() call; cache by mtime if it ever shows in a profile.
CLOCK_FILE = Path(__file__).resolve().parent.parent / ".fake_clock"


def offset() -> timedelta:
    try:
        return timedelta(seconds=float(CLOCK_FILE.read_text()))
    except (FileNotFoundError, ValueError):
        return timedelta(0)


def now() -> datetime:
    return datetime.now(IST) + offset()


def set_now(target: datetime | None) -> None:
    """Jump the app clock to `target` (aware datetime), or back to real time with None."""
    if target is None:
        CLOCK_FILE.unlink(missing_ok=True)
    else:
        CLOCK_FILE.write_text(str((target - datetime.now(IST)).total_seconds()))
