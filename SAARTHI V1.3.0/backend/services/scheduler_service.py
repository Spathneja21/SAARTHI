from datetime import datetime, timezone, timedelta
from core.tz import now as ist_now
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select
from models.models import Task, ScheduledSlot, TaskStatus
# Shared with the CP-SAT bridge so every scorer agrees on what an hour is worth.
from services.energy import DEFAULT_ENERGY, ENERGY_REQUIREMENT
from saarthi.config import DEFAULT_CONFIG
import uuid


def _now():
    return ist_now()


async def get_booked_slots(
    user_id: uuid.UUID,
    date: datetime,
    db: AsyncSession,
) -> list[tuple[datetime, datetime]]:
    """Return all active booked slots for a user on a given date."""
    day_start = date.replace(hour=0, minute=0, second=0, microsecond=0)
    day_end   = day_start + timedelta(days=1)

    # Anything overlapping the day blocks time in it, including a slot that
    # runs past midnight in either direction.
    result = await db.execute(
        select(ScheduledSlot).where(
            ScheduledSlot.user_id         == user_id,
            ScheduledSlot.is_active       == True,
            ScheduledSlot.scheduled_start <  day_end,
            ScheduledSlot.scheduled_end   >  day_start,
        ).order_by(ScheduledSlot.scheduled_start)
    )
    slots = result.scalars().all()
    return [(s.scheduled_start, s.scheduled_end) for s in slots]


def find_free_gaps(
    booked    : list[tuple[datetime, datetime]],
    date      : datetime,
    work_start: int = 8,
    work_end  : int = 22,
) -> list[tuple[datetime, datetime]]:
    """
    Find free time gaps in a day given booked slots.
    Returns list of (gap_start, gap_end) tuples.
    Work hours: 08:00 — 22:00 by default.
    """
    # By offset from midnight, not replace(hour=...), so work_end can be 24.
    midnight  = date.replace(hour=0, minute=0, second=0, microsecond=0)
    day_start = midnight + timedelta(hours=work_start)
    day_end   = midnight + timedelta(hours=work_end)

    # Sort booked slots
    booked_sorted = sorted(booked, key=lambda x: x[0])

    gaps = []
    cursor = day_start

    for slot_start, slot_end in booked_sorted:
        # Gaps stay inside work hours: a booking after work_end (or on the
        # next day) must not stretch the last gap past it.
        if slot_start > cursor and cursor < day_end:
            gaps.append((cursor, min(slot_start, day_end)))
        cursor = max(cursor, slot_end)

    # Gap after last booking until end of work day
    if cursor < day_end:
        gaps.append((cursor, day_end))

    return gaps


def score_slot(
    gap_start          : datetime,
    task               : Task,
    completion_prob    : float = 0.5,
    procrastination_risk: float = 0.3,
) -> float:
    """
    Score a time slot for a task. Higher = better fit.

    Components:
      energy_match    (35%) — does slot energy match task requirement?
      deadline_urgency(25%) — how close is the deadline?
      ml_score        (25%) — XGBoost completion probability
      proc_penalty    (15%) — penalise high procrastination risk
    """
    # Energy match
    hour         = gap_start.hour
    slot_energy  = DEFAULT_ENERGY.get(hour, 0.5)
    task_energy  = ENERGY_REQUIREMENT.get(task.energy_requirement.value, 0.6)
    energy_match = 1.0 - abs(slot_energy - task_energy)

    # Deadline urgency — higher score if deadline is soon
    if task.deadline:
        hours_left       = max((task.deadline - _now()).total_seconds() / 3600, 0)
        deadline_urgency = 1.0 / (1.0 + hours_left / 24)
    else:
        deadline_urgency = 0.3   # no deadline — low urgency

    # ML scores
    ml_score     = completion_prob
    proc_penalty = 1.0 - procrastination_risk

    # Weighted composite
    score = (
        energy_match     * 0.35 +
        deadline_urgency * 0.25 +
        ml_score         * 0.25 +
        proc_penalty     * 0.15
    )
    return round(score * 100, 1)   # 0–100


async def suggest_slots(
    task_id            : uuid.UUID,
    user_id            : uuid.UUID,
    date               : datetime,
    db                 : AsyncSession,
    completion_prob    : float = 0.5,
    procrastination_risk: float = 0.3,
    max_suggestions    : int = 3,
) -> list[dict]:
    """
    Main entry point — suggest best time slots for a task on a given date.
    Returns up to max_suggestions ranked slot suggestions.

    Shubham's suggester and score_slot formula, unchanged, with the same
    constraints the planner obeys applied to the free gaps:
      - the user's fixed commitments (classes, work) are busy time;
      - other tasks' active slots are busy time, but the task's own slot is
        not, as CP-SAT also excludes a task's own slot when re-placing it;
      - nothing starts in the past: a gap that has begun starts at the next
        5-minute mark (round_up_to, the planner's own anchor);
      - the day is the planner's (saarthi/config.py), so the user's "Sleep"
        commitment bounds it, as it does for CP-SAT.
    """
    from services.cpsat_bridge import round_up_to, timetable_events   # cpsat_bridge imports this module

    # Load task
    result = await db.execute(
        select(Task).where(
            Task.id      == task_id,
            Task.user_id == user_id,
        )
    )
    task = result.scalar_one_or_none()
    if task is None:
        raise ValueError("Task not found")

    if task.status not in (
        TaskStatus.DRAFT, TaskStatus.SCHEDULED,
        TaskStatus.POSTPONED, TaskStatus.PARTIALLY_DONE
    ):
        raise ValueError(
            f"Task status is {task.status.value} — cannot schedule"
        )

    # Busy time for the day: other tasks' slots plus fixed commitments.
    day0 = date.replace(hour=0, minute=0, second=0, microsecond=0)
    day1 = day0 + timedelta(days=1)
    others = (await db.execute(select(ScheduledSlot).where(
        ScheduledSlot.user_id         == user_id,
        ScheduledSlot.is_active       == True,                    # noqa: E712
        ScheduledSlot.task_id         != task.id,
        ScheduledSlot.scheduled_start <  day1,
        ScheduledSlot.scheduled_end   >  day0,
    ))).scalars().all()
    fixed = await timetable_events(user_id, db, day0, day1)
    booked = ([(s.scheduled_start, s.scheduled_end) for s in others]
              + [(e.start, e.end) for e in fixed])

    # Find free gaps, minus any part already behind us
    earliest = round_up_to(_now())
    gaps = [(max(start, earliest), end)
            for start, end in find_free_gaps(
                booked, date,
                # The planner's own day: sleep is a fixed commitment above.
                work_start=DEFAULT_CONFIG.day_start_hour,
                work_end=DEFAULT_CONFIG.day_end_hour,
            )
            if end > earliest]

    # Filter gaps that fit the task duration, and finish by its deadline:
    # a suggestion after the deadline would make the task late by choice.
    duration_minutes = task.estimated_duration
    if task.deadline is not None:
        gaps = [(start, min(end, task.deadline)) for start, end in gaps if start < task.deadline]
    valid_gaps = [
        (start, end) for start, end in gaps
        if (end - start).total_seconds() / 60 >= duration_minutes
    ]

    if not valid_gaps:
        return []

    # Score each gap
    suggestions = []
    for gap_start, gap_end in valid_gaps:
        slot_end = gap_start + timedelta(minutes=duration_minutes)
        score    = score_slot(
            gap_start,
            task,
            completion_prob,
            procrastination_risk,
        )

        hour = gap_start.hour
        energy_label = (
            "peak"     if DEFAULT_ENERGY.get(hour, 0) >= 0.8 else
            "high"     if DEFAULT_ENERGY.get(hour, 0) >= 0.6 else
            "medium"   if DEFAULT_ENERGY.get(hour, 0) >= 0.4 else
            "low"
        )

        suggestions.append({
            "slot_start"    : gap_start.isoformat(),
            "slot_end"      : slot_end.isoformat(),
            "score"         : score,
            "energy_level"  : energy_label,
            "reasoning"     : _build_reasoning(
                score, hour, energy_label,
                task, completion_prob, procrastination_risk,
            ),
        })

    # Sort by score descending
    suggestions.sort(key=lambda x: x["score"], reverse=True)
    return suggestions[:max_suggestions]


async def book_slot(
    task_id     : uuid.UUID,
    user_id     : uuid.UUID,
    slot_start  : datetime,
    slot_end    : datetime,
    db          : AsyncSession,
    created_by  : str = "ai",
) -> ScheduledSlot:
    """
    Book a slot for a task.
    Checks for conflicts before saving.
    """
    # Conflict check
    result = await db.execute(
        select(ScheduledSlot).where(
            ScheduledSlot.user_id   == user_id,
            ScheduledSlot.is_active == True,
            ScheduledSlot.scheduled_start < slot_end,
            ScheduledSlot.scheduled_end   > slot_start,
        )
    )
    # first(), not scalar_one_or_none(): a booking can overlap several
    # sessions, which made the latter raise (500) instead of refusing.
    conflict = result.scalars().first()
    if conflict:
        raise ValueError(
            f"Slot conflicts with an existing booking "
            f"({conflict.scheduled_start} — {conflict.scheduled_end})"
        )

    slot = ScheduledSlot(
        user_id         = user_id,
        task_id         = task_id,
        scheduled_start = slot_start,
        scheduled_end   = slot_end,
        is_active       = True,
        created_by      = created_by,
    )
    db.add(slot)
    await db.commit()
    await db.refresh(slot)
    return slot


async def get_day_schedule(
    user_id : uuid.UUID,
    date    : datetime,
    db      : AsyncSession,
) -> list[dict]:
    """Return full day schedule with task details: every slot that *starts*
    that day. (Requiring it to also end by 23:59:59 dropped a session ending at
    midnight, or one moved across it, from every day's view.)"""
    day_start = date.replace(hour=0, minute=0, second=0, microsecond=0)
    return await _slot_rows(
        user_id, db,
        ScheduledSlot.scheduled_start >= day_start,
        ScheduledSlot.scheduled_start <  day_start + timedelta(days=1),
    )


async def get_upcoming_schedule(
    user_id : uuid.UUID,
    start   : datetime,
    end     : datetime,
    db      : AsyncSession,
) -> list[dict]:
    """Every active slot still to finish between start and end.

    A slot already under way at `start` is included: the app reminds the user
    when it ends, so a session that started a minute ago still matters.
    """
    return await _slot_rows(
        user_id, db,
        ScheduledSlot.scheduled_end   > start,
        ScheduledSlot.scheduled_start < end,
    )


async def _slot_rows(user_id: uuid.UUID, db: AsyncSession, *window) -> list[dict]:
    """Active slots matching `window`, joined to their task, earliest first.

    One shape for every schedule read, so the app parses them all the same way.
    """
    result = await db.execute(
        select(ScheduledSlot, Task)
        .join(Task, Task.id == ScheduledSlot.task_id)
        .where(
            ScheduledSlot.user_id   == user_id,
            ScheduledSlot.is_active == True,
            *window,
        )
        .order_by(ScheduledSlot.scheduled_start)
    )
    rows = result.all()

    return [
        {
            "slot_id"   : str(slot.id),
            "task_id"   : str(slot.task_id),
            "title"     : task.title,
            "category"  : task.category.value,
            "priority"  : task.priority,
            "start"     : slot.scheduled_start.isoformat(),
            "end"       : slot.scheduled_end.isoformat(),
            "created_by": slot.created_by,
            "status"    : task.status.value,
            # From the parent task, not the slot — what the user asked for when
            # creating it, so they can compare it against where it landed.
            "estimated_duration": task.estimated_duration,
            "deadline"  : task.deadline.isoformat() if task.deadline else None,
            # The planner's view of this placement; null for hand-booked slots.
            "behavioral_score"    : slot.behavioral_score,
            "completion_prob"     : slot.completion_prob,
            "procrastination_risk": slot.procrastination_risk,
        }
        for slot, task in rows
    ]


def _build_reasoning(
    score       : float,
    hour        : int,
    energy_label: str,
    task        : Task,
    comp_prob   : float,
    proc_risk   : float,
) -> str:
    parts = []

    if energy_label in ("peak", "high"):
        parts.append(f"{hour:02d}:00 is a high-energy window")
    elif energy_label == "low":
        parts.append(f"{hour:02d}:00 is a low-energy window — consider a lighter task")

    if task.deadline:
        hours_left = (task.deadline - _now()).total_seconds() / 3600
        if hours_left < 24:
            parts.append(f"deadline in {hours_left:.0f}h — urgent")
        elif hours_left < 72:
            parts.append(f"deadline in {hours_left:.0f}h")

    if comp_prob >= 0.7:
        parts.append(f"ML predicts {comp_prob*100:.0f}% completion probability")
    if proc_risk >= 0.6:
        parts.append("high procrastination risk — schedule early in the day")

    parts.append(f"score {score}/100")
    return " · ".join(parts)