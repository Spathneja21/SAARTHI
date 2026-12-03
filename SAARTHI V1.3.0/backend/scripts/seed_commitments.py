"""Import `saarthi/fixed_tasks.json` into one user's fixed_commitments rows.

Before the per-user timetable existed, CP-SAT read that JSON file directly and
applied the same university schedule to every account. This script is the
migration path: it turns the file into rows owned by a specific user, after which
the file is no longer consulted at runtime.

Usage:
    python -m scripts.seed_commitments <user-email>
    python -m scripts.seed_commitments <user-email> --replace

Without --replace, existing active commitments are kept and the script refuses to
run, so it cannot silently double up a timetable on a second invocation.
"""

import asyncio
import json
import os
import sys

from sqlalchemy import select, update

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from core.database import AsyncSessionLocal            # noqa: E402
from models.models import (                            # noqa: E402
    CommitmentRecurrence, FixedCommitment, User,
)

TIMETABLE_PATH = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "saarthi", "fixed_tasks.json",
)

# datetime.weekday() convention: Monday is 0. The JSON uses full day names.
WEEKDAYS = {
    "Monday": 0, "Tuesday": 1, "Wednesday": 2, "Thursday": 3,
    "Friday": 4, "Saturday": 5, "Sunday": 6,
}


def to_minutes(hhmm: str) -> int:
    """'08:50' -> 530."""
    hours, minutes = hhmm.split(":")
    return int(hours) * 60 + int(minutes)


async def seed(email: str, replace: bool) -> int:
    with open(TIMETABLE_PATH) as f:
        entries = json.load(f)

    async with AsyncSessionLocal() as db:
        result = await db.execute(select(User).where(User.email == email))
        user = result.scalar_one_or_none()
        if user is None:
            print(f"No user with email {email!r}. Sign in through the app first "
                  f"so the account is provisioned, then re-run.")
            return 1

        existing = await db.execute(
            select(FixedCommitment).where(
                FixedCommitment.user_id   == user.id,
                FixedCommitment.is_active == True,       # noqa: E712
            )
        )
        current = list(existing.scalars().all())
        if current and not replace:
            print(f"{user.email} already has {len(current)} active commitment(s). "
                  f"Re-run with --replace to deactivate them first.")
            return 1

        if current:
            await db.execute(
                update(FixedCommitment)
                .where(
                    FixedCommitment.user_id   == user.id,
                    FixedCommitment.is_active == True,   # noqa: E712
                )
                .values(is_active=False)
            )
            print(f"Deactivated {len(current)} existing commitment(s).")

        added = 0
        skipped = []
        for entry in entries:
            weekday = WEEKDAYS.get(entry["Day"])
            if weekday is None:
                skipped.append(f"unknown day {entry['Day']!r}")
                continue

            start = to_minutes(entry["Start"])
            end   = to_minutes(entry["End"])
            if end <= start:
                skipped.append(f"{entry['Task']}: end {entry['End']} <= start {entry['Start']}")
                continue

            db.add(FixedCommitment(
                user_id      = user.id,
                title        = entry["Task"],
                recurrence   = CommitmentRecurrence.WEEKLY,
                weekday      = weekday,
                start_minute = start,
                end_minute   = end,
            ))
            added += 1

        await db.commit()

    print(f"Seeded {added} weekly commitment(s) for {email}.")
    for reason in skipped:
        print(f"  skipped: {reason}")
    return 0


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        print(__doc__)
        sys.exit(2)
    sys.exit(asyncio.run(seed(args[0], replace="--replace" in sys.argv)))
