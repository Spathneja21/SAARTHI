"""
Completion checks and the task "stretcher" (next_phase.txt item 5).

When a task's last scheduled slot ends, a COMPLETION_CHECK notification asks
"Did you finish X?" with [done] [snooze]:
  done                         -> task completed (notification_service.respond)
  snooze, or no answer for 10' -> the task's box stretches by 30 min, and every
                                  scheduler-placed task is re-planned around it.
A stretch never runs into fixed time (classes, pinned tasks, other running
tasks): it stops where that starts and the check fires there again. If fixed
time starts exactly where the task ends, the next 30 min go right after it as
a continuation slot of the same task.

Like the deadline reminders this runs before every GET /notifications, so no
background job is needed and the testing clock drives it.
"""
from datetime import datetime, timedelta

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from core.tz import IST, now as ist_now
from models.models import (
    Notification, NotificationKind, NotificationStatus, ScheduledSlot, Task, TaskStatus,
)

STRETCH      = timedelta(minutes=30)
AUTO_AFTER   = timedelta(minutes=10)   # unanswered this long -> stretch on its own
AUTO_WINDOW  = timedelta(hours=2)      # ...but only for this long, so an absent user isn't stretched all night
CHECK_WINDOW = timedelta(hours=6)      # slots that ended longer ago than this get no check (stale history)
CHECKED      = (TaskStatus.SCHEDULED, TaskStatus.IN_PROGRESS, TaskStatus.PAUSED)
PLANNER      = (TaskStatus.DRAFT, TaskStatus.SCHEDULED, TaskStatus.POSTPONED, TaskStatus.PARTIALLY_DONE)
OPEN         = (NotificationStatus.PENDING, NotificationStatus.SEEN)
ACTIONS      = ["done", "snooze"]


def plan_stretch(end: datetime, fixed: list[tuple[datetime, datetime]], step: timedelta = STRETCH):
    """Where the next `step` of work goes after a box that ends at `end`.

    Returns (start, new_end, blocker): start == end means "extend the same slot";
    start > end means fixed time sits right at `end`, so a continuation slot
    starts after it. new_end is cut at the next fixed start (blocker = its index),
    so the box never overlaps fixed time.
    """
    start = end
    moved = True
    while moved:                                   # hop over fixed blocks touching / covering `start`
        moved = False
        for s, e in fixed:
            if s <= start < e:
                start, moved = e, True
    new_end, blocker = start + step, None
    for i, (s, e) in enumerate(fixed):
        if start < s < new_end:
            new_end, blocker = s, i
    return start, new_end, blocker


async def _fixed_intervals(user_id, task_id, start: datetime, until: datetime, db: AsyncSession):
    """Fixed time near the box: timetable + pinned slots + slots of other tasks the planner won't move."""
    from services.cpsat_bridge import timetable_events
    rows = (await db.execute(
        select(ScheduledSlot, Task.title, Task.status)
        .join(Task, Task.id == ScheduledSlot.task_id)
        .where(ScheduledSlot.user_id == user_id, ScheduledSlot.is_active == True,   # noqa: E712
               ScheduledSlot.task_id != task_id,
               ScheduledSlot.scheduled_end > start, ScheduledSlot.scheduled_start < until)
    )).all()
    fixed = [(s.scheduled_start, s.scheduled_end, title) for s, title, status in rows
             if s.created_by == "user" or status not in PLANNER]
    fixed += [(e.start, e.end, e.title) for e in await timetable_events(user_id, db, start, until)]
    return sorted(fixed)


async def _last_slot(task_id, db: AsyncSession) -> ScheduledSlot | None:
    return (await db.execute(
        select(ScheduledSlot).where(ScheduledSlot.task_id == task_id, ScheduledSlot.is_active == True)  # noqa: E712
        .order_by(ScheduledSlot.scheduled_end.desc()).limit(1)
    )).scalar_one_or_none()


async def stretch(check: Notification, db: AsyncSession, reason: str) -> Notification:
    """Give the task one more STRETCH of time, then re-plan everything movable."""
    from services.task_service import get_task, transition_task
    from services.cpsat_bridge import run_cpsat_schedule
    task = await get_task(check.task_id, check.user_id, db)
    slot = await _last_slot(check.task_id, db)
    if task is None or slot is None or task.status not in CHECKED:
        return check
    end = slot.scheduled_end
    fixed = await _fixed_intervals(check.user_id, task.id, end, end + timedelta(days=1), db)
    start, new_end, blocker = plan_stretch(end, [(s, e) for s, e, _ in fixed])
    if start == end:
        slot.scheduled_end = new_end
    else:                                          # fixed time sits right at the end: continue after it
        db.add(ScheduledSlot(user_id=check.user_id, task_id=task.id, scheduled_start=start,
                             scheduled_end=new_end, is_active=True, created_by=slot.created_by))
    first_start = (await db.execute(select(ScheduledSlot.scheduled_start).where(
        ScheduledSlot.task_id == task.id, ScheduledSlot.is_active == True,       # noqa: E712
    ).order_by(ScheduledSlot.scheduled_start).limit(1))).scalar_one()

    note = f" It stops at {fixed[blocker][2]} ({fixed[blocker][0].astimezone(IST):%H:%M})." if blocker is not None else ""
    cont = f" Continues after the fixed slot, {start.astimezone(IST):%H:%M}–." if start != end else ""
    # responded_at marks the last real answer, or the start of a no-answer streak,
    # so sync_completion_checks can tell how long the box has stretched on its own.
    if not (reason == "no answer" and check.response == "no answer"):
        check.responded_at = ist_now()
    check.due_at, check.status, check.response = new_end, NotificationStatus.PENDING, reason
    check.body = f"Extended to {new_end.astimezone(IST):%H:%M} (+{int((new_end - start).total_seconds() // 60)} min, {reason}).{cont}{note}"
    await db.commit()

    # The box is now "being worked on": IN_PROGRESS keeps the planner from moving it,
    # and started_at = the first slot start keeps actual_duration meaningful.
    if task.status == TaskStatus.SCHEDULED:
        task = await transition_task(task.id, check.user_id, TaskStatus.IN_PROGRESS, db, reason=f"stretched ({reason})")
        task.started_at = first_start
        await db.commit()
    await run_cpsat_schedule(check.user_id, db)    # move everything movable out of the longer box
    await db.refresh(check)
    return check


async def sync_completion_checks(user_id, db: AsyncSession) -> None:
    """One COMPLETION_CHECK row per task, due when its last slot ends.

    Creates the row once the last slot has ended (within CHECK_WINDOW), keeps an
    open row's time in step with the slot, removes open rows of tasks that are
    closed or left the checked statuses, and auto-stretches a check left
    unanswered for AUTO_AFTER.
    """
    now = ist_now()
    rows = (await db.execute(select(Notification).where(
        Notification.user_id == user_id, Notification.kind == NotificationKind.COMPLETION_CHECK,
    ))).scalars().all()
    have = {r.task_id: r for r in rows}
    tasks = {t.id: t for t in (await db.execute(select(Task).where(
        Task.user_id == user_id, Task.status.in_(CHECKED)))).scalars().all()}

    changed = False
    for tid, r in have.items():                    # task finished, abandoned, deleted or sent back to the planner
        if tid not in tasks and r.status in OPEN:
            await db.delete(r); changed = True
    for tid, t in tasks.items():
        slot = await _last_slot(tid, db)
        if slot is None:
            continue
        end, r = slot.scheduled_end, have.get(tid)
        if r is None:
            if now - CHECK_WINDOW <= end <= now:
                db.add(Notification(user_id=user_id, task_id=tid, kind=NotificationKind.COMPLETION_CHECK,
                                    ref="check", title=f"Did you finish '{t.title}'?",
                                    body=f"Its time ended at {end.astimezone(IST):%H:%M}. Snooze = 30 more minutes.",
                                    due_at=end, actions=ACTIONS, created_at=now))
                changed = True
        elif r.status in OPEN and r.due_at != end:  # slot moved by hand or re-planned: follow it
            r.due_at, r.status = end, NotificationStatus.PENDING
            changed = True
    if changed:
        await db.commit()

    for tid, r in list(have.items()):
        if tid not in tasks or r.status not in OPEN:
            continue
        silent_since = r.responded_at if r.response == "no answer" else r.due_at
        if r.response in (None, "no answer") and now - silent_since > AUTO_WINDOW:
            await hold(r, tasks[tid], db)          # stretched 2 h with no answer, or user was away
        elif AUTO_AFTER <= now - r.due_at:         # unanswered 10 min -> stretch on its own
            await stretch(r, db, "no answer")


async def hold(check: Notification, task: Task, db: AsyncSession) -> None:
    """intents.md /modify: stop stretching and put the task on hold (PAUSED). The
    open check stays, so the user is asked about it the next time they're here."""
    from services.task_service import resolve_task
    if task.status == TaskStatus.PAUSED:
        return
    await resolve_task(task.id, check.user_id, TaskStatus.PAUSED, db, reason="on hold: no answer")
    check.title = f"On hold: did you finish '{task.title}'?"
    check.body = "No answer for a while, so it stopped stretching. Done, snooze (30 more min), or tell me what to do with it."
    check.status = NotificationStatus.PENDING
    await db.commit()


if __name__ == "__main__":
    T = lambda h, m=0: datetime(2026, 12, 2, h, m, tzinfo=IST)
    assert plan_stretch(T(11), []) == (T(11), T(11, 30), None)                           # free: +30 min
    assert plan_stretch(T(11), [(T(11, 15), T(12))]) == (T(11), T(11, 15), 0)           # class at 11:15: stop there
    assert plan_stretch(T(11, 15), [(T(11, 15), T(12))]) == (T(12), T(12, 30), None)    # no room: continue after it
    assert plan_stretch(T(11, 15), [(T(11, 15), T(12)), (T(12), T(12, 10))]) == (T(12, 10), T(12, 40), None)  # hop chained blocks
    assert plan_stretch(T(11, 15), [(T(11, 15), T(12)), (T(12, 20), T(13))]) == (T(12), T(12, 20), 1)         # continuation also capped
    print("ok")
