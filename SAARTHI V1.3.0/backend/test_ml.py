"""ML pipeline verification: training data exists, models train, predictions vary.

Before this was written, `/ml/train` could never find a single row — the
feature query compared enum *names* stored by SQLAlchemy (`COMPLETED`) against
lowercase values — so every prediction was a constant. This seeds resolved
tasks with a clear hour-of-day pattern and checks the whole chain:
extraction → training → registry → prediction → CP-SAT → /schedule/day.

Destructive: it wipes tasks, events and slots. It therefore refuses to run
unless DATABASE_URL points at a database whose name ends in `_test`.

    docker exec aura_postgres createdb -U aura_user aura_test
    docker compose run --rm -v "$PWD":/app \\
      -e DATABASE_URL=postgresql+asyncpg://aura_user:aura_pass@db:5432/aura_test \\
      api python test_ml.py
"""
import asyncio
import hashlib
import os
import tempfile
from datetime import datetime, time, timedelta

from core.tz import IST, now as ist_now

if not os.getenv("DATABASE_URL", "").rstrip("/").endswith("_test"):
    raise SystemExit("Refusing to run: DATABASE_URL must name a *_test database.")

from sqlalchemy import delete, select                      # noqa: E402

from core.database import AsyncSessionLocal, create_tables  # noqa: E402
from ml import registry                                     # noqa: E402
from ml.ml_features import extract_features, task_features  # noqa: E402
from ml.ml_train import predict_completion, train           # noqa: E402
from ml.lgbm_train import (                                 # noqa: E402
    predict_procrastination_risk, train_procrastination,
)
from models.models import (                                 # noqa: E402
    EnergyLevel, ScheduledSlot, Task, TaskCategory, TaskEvent, TaskStatus, User,
    UserBehaviorProfile,
)
from services.cpsat_bridge import run_cpsat_schedule        # noqa: E402
from services.energy import DEFAULT_ENERGY, energy_curve    # noqa: E402
from services.scheduler_service import get_day_schedule     # noqa: E402
from services.task_service import create_task               # noqa: E402

PRETRAINED_DIR = os.path.join(registry.ARTIFACTS_DIR, "pretrained")


def _digest(directory: str) -> dict[str, str]:
    if not os.path.isdir(directory):
        return {}
    return {
        name: hashlib.sha1(open(os.path.join(directory, name), "rb").read()).hexdigest()
        for name in sorted(os.listdir(directory))
    }


async def seed_resolved(db, user) -> int:
    """Morning work gets done; late-evening work does not.

    Each task gets a planned slot at its hour, which is what training should
    read as `hour_of_day` — not the moment the row was created.
    """
    base = datetime.combine(ist_now().date() - timedelta(days=14), time.min, tzinfo=IST)
    n = 0
    for i in range(36):
        done  = i % 2 == 0
        hour  = (9 + i % 3) if done else (20 + i % 3)
        start = base + timedelta(days=i % 7, hours=hour)
        if done:
            status, skip, proc = TaskStatus.COMPLETED, 0, 0
        elif i % 4 == 1:
            # Skipping bumps both counters on the way in; training must undo that.
            status, skip, proc = TaskStatus.SKIPPED, 1, 1
        else:
            status, skip, proc = TaskStatus.ABANDONED, 0, 0
        task = Task(
            user_id=user.id, title=f"seed {i}", category=TaskCategory.DEEP_WORK,
            energy_requirement=EnergyLevel.MEDIUM, estimated_duration=30 + 15 * (i % 4),
            priority=5, status=status, skip_count=skip, procrastination_count=proc,
            created_at=base,   # deliberately far from the slot hour
        )
        db.add(task)
        await db.flush()
        db.add(ScheduledSlot(
            user_id=user.id, task_id=task.id, scheduled_start=start,
            scheduled_end=start + timedelta(minutes=task.estimated_duration),
            is_active=True, created_by="ai",
        ))
        n += 1
    await db.commit()
    return n


async def main():
    registry.USER_DIR = tempfile.mkdtemp(prefix="aura-ml-test-")
    registry.MIN_SAMPLES = 30
    registry._cache.clear()
    pretrained_before = _digest(PRETRAINED_DIR)

    await create_tables()
    async with AsyncSessionLocal() as db:
        for model in (ScheduledSlot, TaskEvent, Task, UserBehaviorProfile):
            await db.execute(delete(model))
        await db.execute(delete(User).where(User.email.like("mltest%@test.local")))
        await db.commit()

        user = User(email="mltest@test.local", username="mltest",
                    firebase_uid="fake-uid-mltest", full_name="ML Test")
        db.add(user)
        await db.commit()
        await db.refresh(user)

        # ── cold start: fallbacks, and training refuses politely ─────────────
        probe = Task(estimated_duration=60, priority=5, category=TaskCategory.DEEP_WORK,
                     energy_requirement=EnergyLevel.MEDIUM, procrastination_count=0,
                     reschedule_count=0, skip_count=0)
        assert registry.model_source(registry.COMPLETION) == "fallback"
        assert predict_completion(task_features(probe, 10, 0)) == 0.5
        assert predict_procrastination_risk(task_features(probe, 10, 0)) == 0.0
        print("cold start: fallback 0.5 / heuristic 0.0  ✓")

        # A plan made now must not persist the 0.5 placeholder as a prediction.
        cold = await create_task(
            user_id=user.id, title="Planned before any model", category=TaskCategory.ADMIN,
            energy_requirement=EnergyLevel.LOW, estimated_duration=30, priority=4,
            deadline=ist_now() + timedelta(days=2), db=db,
        )
        cold_result = await run_cpsat_schedule(user_id=user.id, db=db)
        assert cold_result["model_source"] == "fallback"
        cold_slots = (await db.execute(
            select(ScheduledSlot).where(
                ScheduledSlot.task_id == cold.id, ScheduledSlot.is_active == True,  # noqa: E712
            )
        )).scalars().all()
        assert cold_slots, "cold-start plan should place the task"
        assert all(s.completion_prob is None for s in cold_slots), \
            "placeholder completion must be stored as null"
        assert all(s.procrastination_risk is not None and s.behavioral_score is not None
                   for s in cold_slots)
        print("  cold-start slot: completion null, risk + score stored  ✓")

        n = await seed_resolved(db, user)

        # ── extraction: the casing bug is gone, and rows mean the right thing ─
        df = await extract_features(db)
        print(f"\nextract_features: {len(df)} rows (seeded {n})")
        assert len(df) == n, "every resolved task must yield a training row"
        assert set(df["status"]) == {"completed", "skipped", "abandoned"}
        assert set(df.loc[df.label == 1, "hour_of_day"]) == {9, 10, 11}, \
            "hour_of_day must come from the planned slot, not creation time"
        assert set(df.loc[df.label == 0, "hour_of_day"]) == {20, 21, 22}
        assert df["day_of_week"].between(0, 6).all()
        skipped = df[df.status == "skipped"]
        assert (skipped["skip_count"] == 0).all() and \
               (skipped["procrastination_count"] == 0).all(), \
            "a skipped task's own skip must not leak into its features"
        print("  hours from slots, weekday 0-6, skip leakage removed  ✓")

        # ── too little data is a ValueError, not a crash ─────────────────────
        try:
            train(df.head(5))
            raise AssertionError("training on 5 rows should refuse")
        except ValueError as e:
            print(f"  5 rows → {e}  ✓")

        # ── training writes to user/ and never touches pretrained/ ──────────
        xgb = train(df)
        lgbm = train_procrastination(df)
        print(f"\ntrained: xgb auc={xgb['auc']}  lgbm auc={lgbm['auc']}")
        assert os.path.exists(os.path.join(registry.USER_DIR, "xgb_completion.pkl"))
        assert registry.read_meta(registry.COMPLETION)["samples"] == n
        assert _digest(PRETRAINED_DIR) == pretrained_before, "pretrained/ must be untouched"
        assert registry.model_source(registry.COMPLETION) == "personal"
        print("  saved to user/, pretrained/ unchanged, source=personal  ✓")

        # ── predictions now carry the pattern ────────────────────────────────
        morning = predict_completion(task_features(probe, 10, 2))
        evening = predict_completion(task_features(probe, 21, 2))
        risk_m  = predict_procrastination_risk(task_features(probe, 10, 2))
        risk_e  = predict_procrastination_risk(task_features(probe, 21, 2))
        print(f"  completion 10:00={morning}  21:00={evening}")
        print(f"  risk       10:00={risk_m}  21:00={risk_e}")
        assert morning > evening, "morning completion should beat evening"
        assert risk_e > risk_m, "evening risk should beat morning"

        # ── a retrain reaches an already-loaded model (mtime cache) ──────────
        before = registry.load_model(registry.COMPLETION)
        pkl = os.path.join(registry.USER_DIR, "xgb_completion.pkl")
        later = os.path.getmtime(pkl) + 10
        os.utime(pkl, (later, later))
        after = registry.load_model(registry.COMPLETION)
        assert after is not before, "a changed model file must be reloaded"
        print("  changed model file is reloaded  ✓")

        # ── energy curve lifts the user's peak window ───────────────────────
        curve = energy_curve(14, 16)
        assert curve[14] > DEFAULT_ENERGY[14] and curve[15] > DEFAULT_ENERGY[15]
        assert curve[16] == DEFAULT_ENERGY[16]
        assert energy_curve(23, 25)[0] > DEFAULT_ENERGY[0], "window wraps past midnight"
        print("\nenergy curve peak boost (incl. wrap)  ✓")

        # ── planning: status, persisted scores, response source ──────────────
        fresh = await create_task(
            user_id=user.id, title="Plan me", category=TaskCategory.LEARNING,
            energy_requirement=EnergyLevel.HIGH, estimated_duration=60, priority=6,
            deadline=ist_now() + timedelta(days=3), db=db,
        )
        result = await run_cpsat_schedule(user_id=user.id, db=db)
        print(f"\ncpsat: {result['solve_status']}  scheduled={len(result['scheduled'])}  "
              f"source={result['model_source']}")
        assert result["solve_status"] in ("OPTIMAL", "FEASIBLE")
        assert result["model_source"] == "personal"

        await db.refresh(fresh)
        assert fresh.status == TaskStatus.SCHEDULED, \
            f"planning must schedule the task, got {fresh.status}"

        placed = (await db.execute(
            select(ScheduledSlot).where(
                ScheduledSlot.task_id == fresh.id, ScheduledSlot.is_active == True,  # noqa: E712
            )
        )).scalars().all()
        assert placed and all(s.completion_prob is not None for s in placed), \
            "slot rows must keep the planner's scores"

        day = await get_day_schedule(user.id, placed[0].scheduled_start, db)
        entry = next(e for e in day if e["task_id"] == str(fresh.id))
        assert entry["completion_prob"] == placed[0].completion_prob
        assert entry["behavioral_score"] is not None
        print(f"  task → scheduled; /schedule/day carries score={entry['behavioral_score']} "
              f"comp={entry['completion_prob']} risk={entry['procrastination_risk']}  ✓")

    print("\n✅ all ML assertions passed")


asyncio.run(main())
