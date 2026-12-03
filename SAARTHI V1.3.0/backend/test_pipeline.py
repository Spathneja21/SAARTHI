"""End-to-end verification: seed a user + commitments + tasks, then run CP-SAT.

Bypasses the HTTP layer deliberately. The point is to prove the *brain* still
works after the doorway refactor, and that blocked time now comes from the
per-user fixed_commitments table rather than the global JSON file.
"""
import asyncio
import uuid

from sqlalchemy import delete, select

from core.database import AsyncSessionLocal
from models.models import (
    CommitmentRecurrence, EnergyLevel, FixedCommitment, ScheduledSlot, Task,
    TaskCategory, TaskEvent, TaskStatus, User,
)
from services.cpsat_bridge import run_cpsat_schedule, timetable_events
from services.task_service import create_task, resolve_task
from core.tz import now as ist_now
from datetime import timedelta


async def main():
    async with AsyncSessionLocal() as db:
        # ── clean slate for repeatability ────────────────────────────────────
        for model in (ScheduledSlot, TaskEvent, Task, FixedCommitment):
            await db.execute(delete(model))
        await db.execute(delete(User).where(User.email.like("verify%@test.local")))
        await db.commit()

        # ── two users, to prove commitment isolation ─────────────────────────
        alice = User(email="verify-alice@test.local", username="verify_alice",
                     firebase_uid="fake-uid-alice", full_name="Alice")
        bob = User(email="verify-bob@test.local", username="verify_bob",
                   firebase_uid="fake-uid-bob", full_name="Bob")
        db.add_all([alice, bob])
        await db.commit()
        await db.refresh(alice); await db.refresh(bob)
        print(f"users: alice={alice.id}  bob={bob.id}")

        # ── Alice blocks 09:00-12:00 every weekday; Bob blocks nothing ───────
        for weekday in range(5):
            db.add(FixedCommitment(
                user_id=alice.id, title=f"Class (day {weekday})",
                recurrence=CommitmentRecurrence.WEEKLY, weekday=weekday,
                start_minute=9 * 60, end_minute=12 * 60,
            ))
        await db.commit()

        now = ist_now()
        horizon = now + timedelta(days=7)
        alice_events = await timetable_events(alice.id, db, now, horizon)
        bob_events = await timetable_events(bob.id, db, now, horizon)
        print(f"\ncommitment isolation:")
        print(f"  alice fixed events in 7 days : {len(alice_events)}")
        print(f"  bob   fixed events in 7 days : {len(bob_events)}  (expected 0)")
        assert len(alice_events) > 0, "alice should have commitments"
        assert len(bob_events) == 0, "bob must NOT inherit alice's commitments"

        # ── tasks for Alice, varied category/energy ─────────────────────────
        specs = [
            ("Write capstone report", TaskCategory.DEEP_WORK, EnergyLevel.PEAK,   120, 9),
            ("Read ML paper",         TaskCategory.LEARNING,  EnergyLevel.HIGH,    60, 6),
            ("Reply to emails",       TaskCategory.ADMIN,     EnergyLevel.LOW,     30, 3),
            ("Gym session",           TaskCategory.HEALTH,    EnergyLevel.MEDIUM,  45, 5),
            ("Team sync notes",       TaskCategory.MEETING,   EnergyLevel.MEDIUM,  30, 4),
        ]
        created = []
        for title, cat, energy, minutes, prio in specs:
            t = await create_task(
                user_id=alice.id, title=title, category=cat,
                energy_requirement=energy, estimated_duration=minutes,
                priority=prio, deadline=now + timedelta(days=4), db=db,
            )
            created.append(t)
        print(f"\ncreated {len(created)} tasks for alice")

        # ── run the solver ──────────────────────────────────────────────────
        result = await run_cpsat_schedule(user_id=alice.id, db=db)
        print(f"\nCP-SAT: status={result['solve_status']}  "
              f"time={result['solve_time_ms']:.0f}ms  "
              f"scheduled={len(result['scheduled'])}  "
              f"dropped={len(result['dropped'])}")
        if result["warnings"]:
            print(f"  warnings: {result['warnings']}")

        for s in sorted(result["scheduled"], key=lambda x: x["start"]):
            print(f"  {s['start'][:16]} → {s['end'][11:16]}  "
                  f"score={s['behavioral_score']:5.1f}  "
                  f"comp={s['completion_prob']:.2f} risk={s['procrastination_risk']:.2f}  "
                  f"{s['title']}")

        assert result["solve_status"] in ("OPTIMAL", "FEASIBLE"), result["solve_status"]
        assert result["scheduled"], "expected at least one scheduled slot"

        # ── no scheduled slot may overlap a commitment ───────────────────────
        from datetime import datetime
        clashes = []
        for s in result["scheduled"]:
            a_start = datetime.fromisoformat(s["start"])
            a_end = datetime.fromisoformat(s["end"])
            for ev in alice_events:
                if a_start < ev.end and ev.start < a_end:
                    clashes.append((s["title"], s["start"], ev.title))
        print(f"\noverlap check: {len(clashes)} clash(es) with commitments")
        assert not clashes, f"scheduled on top of a commitment: {clashes}"

        # ── "mark done" without ever starting → duration must be NULL ────────
        first = sorted(result["scheduled"], key=lambda x: x["start"])[0]
        done = await resolve_task(
            uuid.UUID(first["task_id"]), alice.id, TaskStatus.COMPLETED, db
        )
        print(f"\ntap-to-complete (never started) for {done.title!r}:")
        print(f"  status          = {done.status.value}")
        print(f"  started_at      = {done.started_at}      (expect None)")
        print(f"  actual_duration = {done.actual_duration}  (expect None)")
        assert done.status == TaskStatus.COMPLETED
        assert done.actual_duration is None, \
            "a single tap cannot know the duration; must stay NULL"

        # ── genuinely started → duration must be real AND POSITIVE ───────────
        # The bug this catches: seeding started_at from the (future) scheduled slot
        # produced actual_duration = -932 on a 60-minute task.
        started = await create_task(
            user_id=alice.id, title="Actually worked on", category=TaskCategory.DEEP_WORK,
            energy_requirement=EnergyLevel.HIGH, estimated_duration=45,
            priority=7, deadline=now + timedelta(days=2), db=db,
        )
        await resolve_task(started.id, alice.id, TaskStatus.SCHEDULED, db)
        in_prog = await resolve_task(started.id, alice.id, TaskStatus.IN_PROGRESS, db)
        assert in_prog.started_at is not None, "IN_PROGRESS must stamp started_at"
        real = await resolve_task(started.id, alice.id, TaskStatus.COMPLETED, db)
        print(f"\nreally-started completion for {real.title!r}:")
        print(f"  started_at      = {real.started_at}")
        print(f"  actual_duration = {real.actual_duration} min "
              f"(estimated {real.estimated_duration})")
        assert real.actual_duration is not None, "a real start must yield a duration"
        assert real.actual_duration >= 0, \
            f"actual_duration must never be negative, got {real.actual_duration}"

        # ── the behavior profile must not ingest nonsense ─────────────────────
        from services.analytics_service import build_behavior_profile
        profile = await build_behavior_profile(alice.id, db)
        print(f"\nbehavior profile:")
        print(f"  total_tasks_created          = {profile.total_tasks_created}")
        print(f"  total_tasks_completed        = {profile.total_tasks_completed}")
        print(f"  completion_rate              = {profile.completion_rate}")
        print(f"  avg_estimation_error_minutes = {profile.avg_estimation_error_minutes}")
        err = profile.avg_estimation_error_minutes
        assert err is None or -1440 < err < 1440, \
            f"estimation error out of plausible range: {err}"

        # ── clearing the schedule must hand tasks back to "unplanned" ─────────
        # Planning moves a task to SCHEDULED; clearing deletes its slots but the
        # state machine cannot move it back. has_active_slot is what tells the
        # app it needs planning again — it used to vanish from Unplanned while
        # "Plan my day" kept placing it.
        from types import SimpleNamespace
        from main import api_clear_slots
        from schemas.schemas import TaskRead

        replan = await create_task(
            user_id=alice.id, title="Plan, clear, replan", category=TaskCategory.ADMIN,
            energy_requirement=EnergyLevel.LOW, estimated_duration=30,
            priority=3, deadline=now + timedelta(days=3), db=db,
        )
        await run_cpsat_schedule(user_id=alice.id, db=db, task_ids=[replan.id])
        await db.refresh(replan)
        assert replan.status == TaskStatus.SCHEDULED and replan.has_active_slot, \
            "a planned task is scheduled and holds a slot"

        await api_clear_slots(db=db, current_user=SimpleNamespace(id=alice.id))
        await db.refresh(replan)
        wire = TaskRead.model_validate(replan)
        print(f"\nafter clearing: status={wire.status.value} has_active_slot={wire.has_active_slot}")
        assert wire.status == TaskStatus.SCHEDULED
        assert wire.has_active_slot is False, \
            "a cleared task must report no slot, or the app hides it from Unplanned"

        print("\n✅ all pipeline assertions passed")


asyncio.run(main())
