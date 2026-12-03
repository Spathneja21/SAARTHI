"""Feature rows for the completion and procrastination models.

Training (`extract_features`) and inference (`task_features`) share one encoder,
so the two cannot drift apart. Three rules keep training rows honest:

- **Statuses are matched as enum members, not strings.** SQLAlchemy stores the
  enum *names* (`COMPLETED`), so the previous raw-SQL filter on lowercase values
  (`'completed'`) matched nothing and training never received a single row.
- **Hour and weekday describe when the work was meant to happen** — the start
  time, else the planned slot, else creation — because inference scores
  candidate slot hours. Both come from Python's `weekday()` (0 = Monday), the
  convention every inference caller uses; SQL's `DOW` counts from Sunday.
- **Counts are taken as they stood before the outcome.** Skipping a task sets
  its status *and* bumps `skip_count`/`procrastination_count`, so the raw
  counters would hand the label to the model.
"""
import pandas as pd
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.models import ScheduledSlot, Task, TaskStatus


FEATURES = [
    "estimated_duration",
    "priority",
    "category_enc",
    "energy_requirement_enc",
    "procrastination_count",
    "reschedule_count",
    "skip_count",
    "hour_of_day",
    "day_of_week",
]

CATEGORY_MAP = {
    "deep_work": 0, "admin": 1, "learning": 2,
    "meeting": 3,   "personal": 4, "health": 5,
}

ENERGY_MAP = {
    "very_low": 0, "low": 1, "medium": 2, "high": 3, "peak": 4,
}

# Outcomes a task can end in. Everything else is still in flight and has no label.
RESOLVED_STATUSES = (
    TaskStatus.COMPLETED,
    TaskStatus.ABANDONED,
    TaskStatus.SKIPPED,
    TaskStatus.PARTIALLY_DONE,
)


def task_features(
    task,
    hour    : int,
    weekday : int,
    procrastination_count: int | None = None,
    skip_count           : int | None = None,
) -> dict:
    """Encode one task at a given hour and weekday (0 = Monday)."""
    return {
        "estimated_duration"    : task.estimated_duration,
        "priority"              : task.priority,
        "category_enc"          : CATEGORY_MAP.get(task.category.value, 0),
        "energy_requirement_enc": ENERGY_MAP.get(task.energy_requirement.value, 2),
        "procrastination_count" : (task.procrastination_count
                                   if procrastination_count is None
                                   else procrastination_count),
        "reschedule_count"      : task.reschedule_count,
        "skip_count"            : task.skip_count if skip_count is None else skip_count,
        "hour_of_day"           : hour,
        "day_of_week"           : weekday,
    }


def fill_defaults(task_features: dict) -> dict:
    """Fill any missing feature with its neutral default."""
    return {
        "estimated_duration"      : task_features.get("estimated_duration", 60),
        "priority"                : task_features.get("priority", 5),
        "category_enc"            : task_features.get("category_enc", 0),
        "energy_requirement_enc"  : task_features.get("energy_requirement_enc", 2),
        "procrastination_count"   : task_features.get("procrastination_count", 0),
        "reschedule_count"        : task_features.get("reschedule_count", 0),
        "skip_count"              : task_features.get("skip_count", 0),
        "hour_of_day"             : task_features.get("hour_of_day", 9),
        "day_of_week"             : task_features.get("day_of_week", 0),
    }


def _pre_outcome_counts(task) -> tuple[int, int]:
    """(procrastination_count, skip_count) as they were before the final transition.

    Only SKIPPED increments counters on the way in (both by one); the other
    resolved statuses leave them untouched.
    """
    if task.status == TaskStatus.SKIPPED:
        return (max(0, task.procrastination_count - 1), max(0, task.skip_count - 1))
    return (task.procrastination_count, task.skip_count)


async def extract_features(db: AsyncSession) -> pd.DataFrame:
    result = await db.execute(select(Task).where(Task.status.in_(RESOLVED_STATUSES)))
    tasks  = result.scalars().all()
    if not tasks:
        return pd.DataFrame()

    # Earliest planned start per task, preferring the slot still in force over
    # ones a later re-plan superseded.
    slot_rows = await db.execute(
        select(ScheduledSlot.task_id, ScheduledSlot.scheduled_start, ScheduledSlot.is_active)
        .where(ScheduledSlot.task_id.in_([t.id for t in tasks]))
    )
    active_start: dict = {}
    any_start   : dict = {}
    for task_id, start, is_active in slot_rows.all():
        if task_id not in any_start or start < any_start[task_id]:
            any_start[task_id] = start
        if is_active and (task_id not in active_start or start < active_start[task_id]):
            active_start[task_id] = start

    rows = []
    for t in tasks:
        when = (t.started_at
                or active_start.get(t.id)
                or any_start.get(t.id)
                or t.created_at)
        proc, skip = _pre_outcome_counts(t)
        row = task_features(t, when.hour, when.weekday(),
                            procrastination_count=proc, skip_count=skip)
        row["id"]     = t.id
        row["status"] = t.status.value
        row["label"]  = int(t.status == TaskStatus.COMPLETED)   # 1 = completed
        rows.append(row)

    return pd.DataFrame(rows)
