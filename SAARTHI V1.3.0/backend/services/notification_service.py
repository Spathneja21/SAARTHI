"""
Notifications, delivered by pull (next_phase.txt item 2).

Other features create rows with `create_notification` (reminders, completion
checks); the client reads what is due with `list_notifications` and answers with
`respond`. "Due" is decided at read time against core.tz.now(), so there is no
background job, and jumping the testing clock makes notifications fire.
"""
from datetime import datetime, timedelta

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from core.tz import IST, now as ist_now
from models.models import Notification, NotificationKind, NotificationStatus, Task, TaskStatus

OPEN = (NotificationStatus.PENDING, NotificationStatus.SEEN)
SCOPES = ("due", "upcoming", "all")

# Deadline reminders (next_phase item 1a): fixed offsets before the deadline.
DEADLINE_OFFSETS = {"deadline-1d": timedelta(days=1), "deadline-3h": timedelta(hours=3), "deadline-1h": timedelta(hours=1)}
OFFSET_WORDS = {"deadline-1d": "1 day", "deadline-3h": "3 hours", "deadline-1h": "1 hour"}
REMINDER_ACTIONS = ["done", "snooze"]
SNOOZE = timedelta(hours=1)
CLOSED_TASK = (TaskStatus.COMPLETED, TaskStatus.ABANDONED)


def deadline_targets(created_at: datetime, deadline: datetime, now: datetime) -> dict[str, datetime]:
    """Which offsets a task should have right now -> {ref: due_at}.

    An offset that fell before the task existed is skipped (a task due in 2 h gets
    no "1 day" reminder). Of the offsets already in the past, only the latest is
    kept, so a task first seen late raises one reminder, not three at once.
    Nothing is produced once the deadline itself has passed.
    """
    if deadline <= now:
        return {}
    times = {ref: deadline - off for ref, off in DEADLINE_OFFSETS.items() if deadline - off >= created_at}
    past = [ref for ref, at in times.items() if at <= now]
    latest_past = max(past, key=lambda r: times[r], default=None)
    return {ref: at for ref, at in times.items() if at > now or ref == latest_past}


async def sync_deadline_reminders(user_id, db: AsyncSession) -> None:
    """Make the deadline-reminder rows match the user's open tasks.

    Run before every read, so reminders follow edits without a background job:
    new task / new deadline -> rows created or moved; task completed, abandoned
    or deleted -> its unanswered rows removed. A snoozed row keeps its snoozed time.
    Rows that already exist are never re-created, so the "latest past offset"
    rule in deadline_targets only matters the first time a task is seen.
    """
    now = ist_now()
    tasks = (await db.execute(select(Task).where(
        Task.user_id == user_id, Task.deadline.is_not(None), Task.status.not_in(CLOSED_TASK),
    ))).scalars().all()
    rows = (await db.execute(select(Notification).where(
        Notification.user_id == user_id, Notification.kind == NotificationKind.DEADLINE_REMINDER,
    ))).scalars().all()
    have = {(r.task_id, r.ref): r for r in rows}
    want = {}
    for t in tasks:
        refs = {ref for (tid, ref) in have if tid == t.id}
        all_times = {ref: t.deadline - off for ref, off in DEADLINE_OFFSETS.items()}
        new = deadline_targets(t.created_at, t.deadline, now)
        for ref in refs & all_times.keys():          # existing rows follow the (possibly edited) deadline
            want[(t.id, ref)] = (t, all_times[ref])
        for ref, at in new.items():
            want.setdefault((t.id, ref), (t, at))

    changed = False
    for key, r in have.items():
        if key not in want and r.status in OPEN:
            await db.delete(r); changed = True
    for key, (t, at) in want.items():
        title = f"'{t.title}' is due in {OFFSET_WORDS[key[1]]}"
        body = f"Deadline {t.deadline.astimezone(IST):%a %d %b, %H:%M}. Status: {t.status.value}."
        r = have.get(key)
        if r is None:
            db.add(Notification(user_id=user_id, task_id=t.id, kind=NotificationKind.DEADLINE_REMINDER,
                                ref=key[1], title=title, body=body, due_at=at,
                                actions=REMINDER_ACTIONS, created_at=now))
            changed = True
        elif r.status == NotificationStatus.PENDING and r.response != "snooze" and (r.due_at != at or r.body != body):
            r.due_at, r.title, r.body = at, title, body
            changed = True
    if changed:
        await db.commit()


async def create_notification(
    user_id, title: str, db: AsyncSession, *, body: str | None = None,
    kind: NotificationKind = NotificationKind.REMINDER, task_id=None,
    due_at: datetime | None = None, actions: list[str] | None = None,
) -> Notification:
    due = due_at or ist_now()
    if due.tzinfo is None:          # a naive time means IST, like everywhere else in the app
        due = due.replace(tzinfo=IST)
    n = Notification(
        user_id=user_id, task_id=task_id, kind=kind, title=title, body=body,
        due_at=due, actions=list(actions or []), created_at=ist_now(),
    )
    db.add(n)
    await db.commit()
    await db.refresh(n)
    return n


async def list_notifications(user_id, db: AsyncSession, scope: str = "due") -> list[Notification]:
    """due = open and due_at <= now (newest first) · upcoming = pending, not due yet · all."""
    q = select(Notification).where(Notification.user_id == user_id)
    now = ist_now()
    if scope == "due":
        q = q.where(Notification.status.in_(OPEN), Notification.due_at <= now).order_by(Notification.due_at.desc())
    elif scope == "upcoming":
        q = q.where(Notification.status == NotificationStatus.PENDING, Notification.due_at > now).order_by(Notification.due_at)
    else:
        q = q.order_by(Notification.due_at.desc())
    return list((await db.execute(q)).scalars().all())


async def get_notification(notification_id, user_id, db: AsyncSession) -> Notification | None:
    return (await db.execute(select(Notification).where(
        Notification.id == notification_id, Notification.user_id == user_id,
    ))).scalar_one_or_none()


async def set_status(n: Notification, status: NotificationStatus, db: AsyncSession) -> Notification:
    """seen / dismissed. An answered notification stays answered."""
    if n.status != NotificationStatus.ANSWERED:
        n.status = status
        await db.commit()
        await db.refresh(n)
    return n


async def respond(n: Notification, action: str, db: AsyncSession) -> Notification:
    """Record the answer. Two answers also act:
    snooze -> the same row comes back SNOOZE later (pending again);
    done   -> a linked, still-open task is completed through resolve_task,
              exactly like the complete button (so rewards and the energy curve see it)."""
    from services.task_service import get_task, resolve_task
    if action not in n.actions:
        raise ValueError(f"'{action}' is not one of this notification's actions: {n.actions}")
    now = ist_now()
    if action == "snooze" and n.kind == NotificationKind.COMPLETION_CHECK and n.task_id:
        from services.completion_service import stretch   # "not finished yet" stretches the task box
        return await stretch(n, db, "snooze")
    if action == "snooze":
        n.status, n.response, n.responded_at, n.due_at = NotificationStatus.PENDING, "snooze", now, now + SNOOZE
    else:
        n.status, n.response, n.responded_at = NotificationStatus.ANSWERED, action, now
    await db.commit()
    if action == "done" and n.task_id:
        task = await get_task(n.task_id, n.user_id, db)
        if task is not None and task.status not in CLOSED_TASK:
            await resolve_task(n.task_id, n.user_id, TaskStatus.COMPLETED, db, reason="done from reminder")
    await db.refresh(n)
    return n


if __name__ == "__main__":
    d = datetime(2026, 12, 4, 23, 59, tzinfo=IST)
    created = d - timedelta(days=3)
    assert deadline_targets(created, d, d - timedelta(days=2)).keys() == DEADLINE_OFFSETS.keys()   # early: all three ahead
    assert set(deadline_targets(created, d, d - timedelta(hours=2))) == {"deadline-3h", "deadline-1h"}  # 1d,3h passed → keep 3h only, 1h ahead
    assert set(deadline_targets(d - timedelta(hours=2), d, d - timedelta(hours=2))) == {"deadline-1h"}  # due in 2 h: no 1d / 3h
    assert deadline_targets(created, d, d + timedelta(minutes=1)) == {}                                 # deadline passed
    print("ok")
