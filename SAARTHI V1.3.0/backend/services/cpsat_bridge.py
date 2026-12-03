"""
AURA ↔ Saarthi CP-SAT Bridge

Responsibility split:
  saarthi/  → constraint solving: fits chunks into free windows,
               respects deadlines, handles splitting, no-overlap
  AURA      → behavioral scoring: energy match, ML predictions,
               procrastination risk, user profile

Flow:
  1. Load AURA tasks from PostgreSQL
  2. Convert → saarthi Task objects
  3. Load calendar blocks from scheduled_slots table
  4. Run saarthi Scheduler → Plan
  5. Score each Assignment with AURA behavioral signals
  6. Save scored assignments to scheduled_slots table
  7. Return enriched schedule to API
"""
from __future__ import annotations

import sys
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(__file__)))

import logging
from datetime import datetime, time, timezone, timedelta

import numpy as np
from core.tz import IST, now as ist_now
from uuid import UUID
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, update

from models.models import (
    Task as AURATask, ScheduledSlot, TaskStatus, SlotPreferenceFeedback,
    FixedCommitment, CommitmentRecurrence,
)
from saarthi.Models import (
    Task as SaarthiTask,
    FixedEvent,
    Chunk,
    Assignment,
    Plan,
)
from saarthi.scheduler import Scheduler
from saarthi.config import DEFAULT_CONFIG, SchedulerConfig

from ml import registry
from ml.ml_features import task_features
from ml.ml_train import predict_completion
from ml.lgbm_train import predict_procrastination_risk
from ml.slot_bandit import ZERO_POLICY, Observation, SlotPolicy, fit_posterior
from ml.energy_curve import (
    DEFAULT_ENERGY, ENERGY_REQUIREMENT, PERSONAL_ENERGY, RL_WEIGHT,
    by_weekday, slot_score, weekly_curves,
)
from services.task_service import transition_task

logger = logging.getLogger(__name__)

# Scales the learned slot-preference term (ml/slot_bandit.py). 0 is the kill
# switch: planning falls back to the pre-RL heuristic without a code change,
# which is also how policy-on/policy-off blocks are run for evaluation.
RL_KAPPA = float(os.getenv("RL_KAPPA", "1.0"))

# CP-SAT builds its grid outward from `now` (horizon_start), so every slot
# inherits that instant's minutes and seconds — hence times like 17:57:11.
# Anchoring `now` to a clean boundary makes every derived slot land on one
# too, without rounding assignments afterwards (which could nudge a chunk
# into a class or its neighbour).
SLOT_ROUNDING_MINUTES = 5


def round_up_to(dt: datetime, minutes: int = SLOT_ROUNDING_MINUTES) -> datetime:
    """Smallest `minutes`-aligned wall-clock time at or after `dt`."""
    aligned = dt.replace(second=0, microsecond=0)
    if aligned != dt:               # any seconds at all push us to the next mark
        aligned += timedelta(minutes=1)
    overshoot = aligned.minute % minutes
    if overshoot:
        aligned += timedelta(minutes=minutes - overshoot)
    return aligned


# ── Step 1+2: Convert AURA tasks → Saarthi Task objects ──────────────────────

def aura_task_to_saarthi(
    task: AURATask,
    focus_limit_minutes: int = 90,
) -> SaarthiTask:
    """
    Map an AURA PostgreSQL Task to a Saarthi Task.
    focus_limit_minutes: max continuous work before a break.
    Deep work gets 90 min, admin/personal get 60 min.
    """
    focus_limits = {
        "deep_work": 90, "learning": 90, "meeting": 90,
        "admin": 90,     "personal": 90, "health": 90,
    }
    focus = focus_limits.get(task.category.value, 60)

    # Deadline: if no deadline set, default to 7 days from now
    deadline = task.deadline or (
        ist_now() + timedelta(days=7)
    )

    return SaarthiTask.create(
        name                = task.title,
        duration_minutes    = task.estimated_duration,
        deadline            = deadline,
        focus_limit_minutes = focus,
        flexible            = task.estimated_duration > 90,  # long tasks = flexible
        priority            = min(10, max(1, task.priority or 5)),
    )


# ── Step 3: Load calendar blocks from AURA scheduled_slots ───────────────────

# Blocked time now comes from the per-user `fixed_commitments` table. The old
# global `saarthi/fixed_tasks.json` is retained only as seed data for
# `scripts/seed_commitments.py`, which imports it into one user's rows.


async def timetable_events(
    user_id : UUID,
    db      : AsyncSession,
    start   : datetime,
    end     : datetime,
) -> list[FixedEvent]:
    """Expand a user's recurring commitments into concrete FixedEvents.

    A commitment stores a wall-clock pattern (a weekday plus minutes from
    midnight), not a timestamp, so it has to be projected onto every matching
    date in the horizon before CP-SAT can treat it as blocked time.

    Previously this read `saarthi/fixed_tasks.json`, a single hardcoded
    university timetable applied to every account. It now reads
    `fixed_commitments` scoped to one user.
    """
    result = await db.execute(
        select(FixedCommitment).where(
            FixedCommitment.user_id   == user_id,
            FixedCommitment.is_active == True,      # noqa: E712
        )
    )
    commitments = result.scalars().all()
    if not commitments:
        return []

    events: list[FixedEvent] = []
    day = start.date()
    while day <= end.date():
        for c in commitments:
            if c.recurrence == CommitmentRecurrence.WEEKLY:
                if c.weekday != day.weekday():
                    continue
            elif c.recurrence == CommitmentRecurrence.ONE_TIME:
                if c.specific_date != day:
                    continue
            # DAILY matches every day in the horizon.

            # Built by offset from midnight rather than time.fromisoformat so that
            # an end_minute of 1440 rolls correctly into the next day instead of
            # raising on an invalid hour of 24.
            midnight = datetime.combine(day, time.min, tzinfo=IST)
            s  = midnight + timedelta(minutes=c.start_minute)
            en = midnight + timedelta(minutes=c.end_minute)

            if en > start:          # a commitment already finished blocks nothing
                events.append(FixedEvent(
                    id    = f"commitment_{c.id}_{day}",
                    title = c.title,
                    start = s,
                    end   = en,
                ))
        day += timedelta(days=1)
    return events


async def load_fixed_events(
    user_id          : UUID,
    db               : AsyncSession,
    horizon          : int = 14,
    exclude_task_ids : set[UUID] | None = None,
) -> list[FixedEvent]:
    """
    Convert existing active ScheduledSlots into Saarthi FixedEvents
    so CP-SAT treats them as blocked time, plus the recurring timetable.

    `exclude_task_ids` must contain every task being re-planned in this run.
    Their existing slots are about to be deactivated and replaced, so leaving
    them in the blocked set walls each task off from its own current time —
    the solver then shoves it past its deadline to a later day and frees the
    original slot moments later, leaving the day looking empty.
    """
    now      = ist_now()
    until    = now + timedelta(days=horizon)
    exclude  = exclude_task_ids or set()

    result = await db.execute(
        select(ScheduledSlot).where(
            ScheduledSlot.user_id        == user_id,
            ScheduledSlot.is_active      == True,           # noqa: E712
            ScheduledSlot.scheduled_end  >= now,
            ScheduledSlot.scheduled_start<= until,
        ).order_by(ScheduledSlot.scheduled_start)
    )
    slots = result.scalars().all()

    slot_events = [
        FixedEvent(
            id    = str(slot.id),
            title = f"slot_{slot.task_id}",
            start = slot.scheduled_start,
            end   = slot.scheduled_end,
        )
        for slot in slots
        if slot.task_id not in exclude
    ]

    commitment_events = await timetable_events(user_id, db, now, until)
    return slot_events + commitment_events


# ── Step 5: Score each CP-SAT assignment with AURA behavioral signals ─────────

def _behavioral_score(
    assignment      : Assignment,
    aura_task       : AURATask,
    completion_prob : float,
    proc_risk       : float,
    curve           : dict[int, float],
) -> float:
    """
    Score a CP-SAT assignment using AURA behavioral signals.
    Returns 0-100. Higher = better fit for this task at this time.
    """
    hour = assignment.start.hour

    # Energy match
    slot_energy = curve.get(hour, 0.5)
    task_energy = ENERGY_REQUIREMENT.get(aura_task.energy_requirement.value, 0.6)
    energy_match = 1.0 - abs(slot_energy - task_energy)

    # Deadline urgency
    now        = ist_now()
    deadline   = aura_task.deadline or (now + timedelta(days=7))
    hours_left = max((deadline - now).total_seconds() / 3600, 0.1)
    urgency    = 1.0 / (1.0 + hours_left / 24)

    # Overrun penalty — CP-SAT already flagged this
    overrun_penalty = 1.0 if assignment.overrun.total_seconds() == 0 else 0.5

    score = (
        energy_match     * 0.30 +
        urgency          * 0.20 +
        completion_prob  * 0.25 +
        (1 - proc_risk)  * 0.15 +
        overrun_penalty  * 0.10
    ) * 100

    return round(score, 1)


def _get_ml_scores(task: AURATask, hour: int, weekday: int) -> tuple[float, float]:
    """Get XGBoost + LightGBM scores for a task at a given hour and weekday.

    `weekday` must be the slot's own weekday (0 = Monday), not today's — a plan
    spans a week, and training rows carry the weekday the work was planned for.
    """
    features = task_features(task, hour, weekday)
    completion_prob = predict_completion(features)
    proc_risk       = predict_procrastination_risk(features)
    return completion_prob, proc_risk


# ── Step 6: Save assignments to AURA scheduled_slots ─────────────────────────

async def save_assignments(
    assignments     : list[Assignment],
    aura_task_map   : dict[str, AURATask],  # saarthi_task_id → AURA task
    user_id         : UUID,
    db              : AsyncSession,
    curve           : dict,   # {hour: E} or {weekday: {hour: E}} (load_energy_curve)
) -> list[dict]:
    """
    Persist CP-SAT assignments as AURA ScheduledSlot rows.
    Deactivates old slots for the same tasks first, and moves newly placed
    tasks to SCHEDULED so their status reflects that they now have a time.
    """
    now    = ist_now()
    saved  = []

    # Deactivate previous slots ONCE, up front, for every task in this batch.
    # Doing it inside the loop silently dropped chunks: SQLAlchemy autoflushes
    # before each SELECT, so chunk 1's deactivation query matched the slot
    # chunk 0 had just added and flipped it inactive. Only the final chunk of
    # a multi-chunk task survived, so booked time < estimated duration.
    replaced_task_ids = {
        aura_task_map[a.parent_id].id
        for a in assignments
        if a.parent_id in aura_task_map
    }
    if replaced_task_ids:
        await db.execute(
            update(ScheduledSlot)
            .where(
                ScheduledSlot.task_id.in_(replaced_task_ids),
                ScheduledSlot.is_active == True,           # noqa: E712
            )
            .values(is_active=False)
        )

    completion_is_model = registry.model_source(registry.COMPLETION) == "personal"

    for assignment in assignments:
        aura_task = aura_task_map.get(assignment.parent_id)
        if aura_task is None:
            continue

        # Get ML scores
        comp_prob, proc_risk = _get_ml_scores(
            aura_task, assignment.start.hour, assignment.start.weekday()
        )
        # Same per-weekday curve the solver scored this slot with.
        day_curve = by_weekday(curve)[assignment.start.weekday()]
        b_score = _behavioral_score(assignment, aura_task, comp_prob, proc_risk, day_curve)

        # Create new slot. The scores are stored with it so the app can explain
        # the placement later; the plan response alone is gone after a reload.
        # Without a trained model the completion probability is a 0.5
        # placeholder, not a prediction, so it is stored as null rather than
        # shown to the user as "50% likely". The risk fallback is a real
        # count-based estimate and is kept either way.
        slot = ScheduledSlot(
            user_id              = user_id,
            task_id              = aura_task.id,
            scheduled_start      = assignment.start,
            scheduled_end        = assignment.end,
            is_active            = True,
            created_by           = "ai",
            behavioral_score     = b_score,
            completion_prob      = comp_prob if completion_is_model else None,
            procrastination_risk = proc_risk,
        )
        db.add(slot)
        # Log the suggestion itself, not just a later rejection of it — this is the
        # decision point the bandit design in RL_APPROACHES.md §3.5 needs a record of.
        # `was_kept` defaults True; /schedule/preference/move flips it to False on the
        # exact (task_id, suggested_start) pair rather than inserting a second row, so
        # the reward job has one row per real decision with the suggested hour intact.
        db.add(SlotPreferenceFeedback(
            user_id         = user_id,
            task_id         = aura_task.id,
            suggested_start = assignment.start,
            suggested_score = b_score,
            was_kept        = True,
            hour_of_day     = assignment.start.hour,
            day_of_week     = assignment.start.weekday(),
            created_at      = now,
        ))
        saved.append({
            "task_id"           : str(aura_task.id),
            "title"             : aura_task.title,
            "chunk_index"       : assignment.chunk_index,
            "start"             : assignment.start.isoformat(),
            "end"               : assignment.end.isoformat(),
            "overrun"           : assignment.overrun.total_seconds() / 60,
            "on_time"           : assignment.on_time,
            "behavioral_score"  : b_score,
            "completion_prob"   : comp_prob,
            "procrastination_risk": proc_risk,
        })

    await db.commit()
    # A task that actually received a slot must leave DRAFT/POSTPONED/PARTIALLY_DONE,
    # or it never reaches a terminal status and the RL reward job (workers/tasks.py:
    # update_rl_rewards) has no outcome to score — see RL_APPROACHES.md §1.1, reason 5.
    # Tasks that were fully dropped keep their current status so they're retried on
    # the next plan.
    tasks_by_id = {t.id: t for t in aura_task_map.values()}
    for task_id in replaced_task_ids:
        aura_task = tasks_by_id.get(task_id)
        if aura_task is None or aura_task.status == TaskStatus.SCHEDULED:
            continue
        await transition_task(
            task_id   = task_id,
            user_id   = user_id,
            to_status = TaskStatus.SCHEDULED,
            db        = db,
            reason    = "cpsat_schedule",
        )
    return saved


async def load_slot_observations(
    user_id : UUID,
    db      : AsyncSession,
) -> list[Observation]:
    """This user's rewarded feedback rows, joined to their task's context —
    everything ml/slot_bandit.py trains on, and nothing it doesn't."""
    result = await db.execute(
        select(
            SlotPreferenceFeedback.task_id,
            SlotPreferenceFeedback.created_at,
            SlotPreferenceFeedback.hour_of_day,
            SlotPreferenceFeedback.day_of_week,
            SlotPreferenceFeedback.reward,
            AURATask.category,
            AURATask.energy_requirement,
        )
        .join(AURATask, AURATask.id == SlotPreferenceFeedback.task_id)
        .where(
            SlotPreferenceFeedback.user_id == user_id,
            SlotPreferenceFeedback.reward.is_not(None),
        )
    )
    return [
        Observation(
            task_id  = row.task_id,
            run_at   = row.created_at,
            hour     = row.hour_of_day,
            weekday  = row.day_of_week,
            category = row.category.value,
            energy   = ENERGY_REQUIREMENT.get(row.energy_requirement.value, 0.6),
            reward   = row.reward,
        )
        for row in result.all()
    ]


async def sample_slot_policy(
    user_id : UUID,
    db      : AsyncSession,
    rng     : np.random.Generator | None = None,
) -> SlotPolicy:
    """
    Fit this user's slot-preference posterior from rewarded feedback and draw
    one θ from it (Thompson sampling; see ml/slot_bandit.py). The caller turns
    it into a per-task {hour: bias} with `policy.bias(task_energy)`.

    Call once per scheduling run. With no rewarded rows the posterior is the
    prior, so the draw is random exploration around zero, sized by
    slot_bandit.HOUR_PRIOR_STD; RL_KAPPA=0 switches the learned term off.
    """
    if RL_KAPPA == 0:
        return ZERO_POLICY

    observations = await load_slot_observations(user_id, db)

    # A failed fit must never block planning: fall back to the plain heuristic.
    # The load above is deliberately outside this guard — a DB error leaves the
    # session unusable, so swallowing it would only fail the run later, obscurely.
    try:
        posterior = fit_posterior(observations, now=ist_now())
        return SlotPolicy(theta=posterior.sample(rng or np.random.default_rng()), kappa=RL_KAPPA)
    except Exception:
        logger.exception("Slot policy fit failed for user %s; using zero bias", user_id)
        return ZERO_POLICY


async def load_energy_curve(user_id: UUID, db: AsyncSession) -> dict[int, dict[int, float]]:
    """This user's energy curve for each weekday, {0=Mon..6: {hour: E}}
    (ml/energy_curve.weekly_curves: 80% that weekday + 20% the whole week), or
    DEFAULT_ENERGY for every day when PERSONAL_ENERGY=0. Built straight from
    resolved tasks, so it needs no Celery.

    Each COMPLETED (1.0) / ABANDONED (0.0) task counts at the hour of its active
    slot — slots stay active after complete/abandon, and a slot the user moved
    already sits at the new time, so the hour is where the task really was.
    User-pinned slots count too: they are the clearest sign of when this user
    works. A chunked task counts once per chunk.
    """
    if not PERSONAL_ENERGY:
        return by_weekday(DEFAULT_ENERGY)
    now = ist_now()
    rows = (await db.execute(
        select(AURATask.status, AURATask.completed_at, AURATask.updated_at, ScheduledSlot.scheduled_start)
        .join(ScheduledSlot, (ScheduledSlot.task_id == AURATask.id) & (ScheduledSlot.is_active == True))  # noqa: E712
        .where(
            AURATask.user_id == user_id,
            AURATask.status.in_([TaskStatus.COMPLETED, TaskStatus.ABANDONED]),
            AURATask.updated_at >= now - timedelta(days=90),   # 0.98^90 < 0.17: older rows barely count
        )
    )).all()
    events = [
        (max((now - (done or upd)).total_seconds() / 86400, 0.0),
         start.astimezone(IST).hour,
         1.0 if status == TaskStatus.COMPLETED else 0.0,
         start.astimezone(IST).weekday())
        for status, done, upd, start in rows
    ]
    return weekly_curves(events)


def compute_slot_scores(
    saarthi_task_id : str,
    aura_task       : AURATask,
    free_windows    : list,
    user_preference_bias: dict[int, float],
    energy_curve    : dict = DEFAULT_ENERGY,   # {hour: E} or {weekday: {hour: E}}
    grid_minutes    : int = 15,
    now             : datetime | None = None,
) -> tuple[dict[int, int], dict[int, dict]]:
    """
    For each possible start slot in free windows,
    compute ML quality score (0-100).
    Returns ({slot_index: score}, {hour: breakdown}) — the second dict exposes
    the components each hour's score blends, for the Pipeline tab's trace.

    `now` MUST be the same instant the packer anchors its grid to, or the
    slot indices computed here address different times than the solver's,
    and each task's ML preferences get applied to the wrong slots.
    """
    from saarthi.packer import to_slot
    now = now or ist_now()

    # Pre-calculate the score for each of the 24 hours to avoid calling ML repeatedly
    hour_scores = {}
    breakdown   = {}
    task_energy = ENERGY_REQUIREMENT.get(
        aura_task.energy_requirement.value, 0.6
    )
    # rl_bias lies in [-1,1], so the blend spans [-RL_WEIGHT, 0.85+RL_WEIGHT].
    # saarthi/packer.py declares the CP-SAT quality variable as
    # `new_int_var(0, max_score, ...)` and feeds it via add_element, which
    # forces quality_var == score exactly; a variable with a 0 lower bound
    # cannot equal a negative score, so any hour that blends negative would
    # become an infeasible (unusable) start. slot_score therefore affinely
    # remaps onto [0, 100] instead of clipping, which would also destroy the
    # ordering between hours — the entire point of the learned bias.
    # Scores are per (weekday, hour): each day of the horizon uses its own
    # energy curve (next_phase item 3). ML and rl_bias don't depend on the day,
    # so they're computed once per hour. The trace shows today's weekday.
    curves = by_weekday(energy_curve)
    today = now.weekday()
    for h in range(24):
        # His two-argument call always scored today's weekday; ours names the
        # weekday explicitly, so pass today's to keep his behaviour exactly.
        comp_prob, proc_risk = _get_ml_scores(aura_task, h, ist_now().weekday())
        rl_bias = user_preference_bias.get(h, 0.0)
        for d in range(7):
            em, _, hour_scores[(d, h)] = slot_score(curves[d].get(h, 0.5), task_energy, comp_prob, proc_risk, rl_bias)
            if d == today:
                slot_energy, energy_match = curves[d].get(h, 0.5), em

        breakdown[h] = {
            "slot_energy"         : round(slot_energy, 4),
            "energy_match"        : round(energy_match, 4),
            "completion_prob"     : round(comp_prob, 4),
            "procrastination_risk": round(proc_risk, 4),
            "rl_bias"             : round(rl_bias, 4),
            "blended_score"       : hour_scores[(today, h)],
        }

    scores = {}
    for window in free_windows:
        slot_start = window.start
        while slot_start < window.end:
            score = hour_scores[(slot_start.weekday(), slot_start.hour)]

            slot_idx = int(
                (slot_start - now).total_seconds() // 60 // grid_minutes
            )
            if slot_idx >= 0:
                scores[slot_idx] = score

            slot_start += timedelta(minutes=grid_minutes)

    return scores, breakdown


# ── Main entry point ─────────────────────────────────────────────────────────

async def run_cpsat_schedule(
    user_id         : UUID,
    db              : AsyncSession,
    task_ids        : list[UUID] | None = None,
    config          : SchedulerConfig = DEFAULT_CONFIG,
    not_before      : datetime | None = None,
) -> dict:
    """
    Full pipeline: AURA tasks → CP-SAT → behavioral scoring → save slots.

    Parameters:
        user_id  — current user
        db       — async DB session
        task_ids — specific tasks to schedule (None = all pending)
        config   — CP-SAT config
        not_before — place nothing before this time (Postpone / Skip). Blocks
                     [now, not_before) for this run only, so pair it with
                     task_ids, or every pending task is pushed back too.

    Returns:
        {
          "scheduled": [...],   # assignments saved
          "dropped":   [...],   # task names that couldn't fit
          "warnings":  [...],   # overrun/infeasible warnings
          "solve_status": str,
          "solve_time_ms": float,
        }
    """
    # Anchor the grid on the clock's quarter hours (:00 :15 :30 :45), so free
    # time that starts on the hour is usable from its first minute. Anchored
    # on "now" rounded to 5 minutes, every slot sat at :10/:25/..., and a free
    # hour 16:00-17:00 only offered 16:10-16:55 (scripts/sched_e2e.py e6).
    now = round_up_to(ist_now(), config.grid_minutes)

    # ── Load AURA tasks ───────────────────────────────────────────────────────
    plannable = [
        TaskStatus.DRAFT,
        TaskStatus.SCHEDULED,
        TaskStatus.POSTPONED,
        TaskStatus.PARTIALLY_DONE,
    ]
    # A skipped task is re-planned only when asked for by id (the app does so
    # right after Skip), never swept up by a plain "Plan my day".
    if task_ids:
        plannable.append(TaskStatus.SKIPPED)
    q = select(AURATask).where(
        AURATask.user_id == user_id,
        AURATask.status.in_(plannable),
        # Fixed-time tasks (user booked the slot) are never re-planned. Their
        # slot stays in the blocked calendar because they're not excluded below.
        AURATask.id.not_in(
            select(ScheduledSlot.task_id).where(
                ScheduledSlot.user_id    == user_id,
                ScheduledSlot.is_active  == True,           # noqa: E712
                ScheduledSlot.created_by == "user",
            )
        ),
    )
    if task_ids:
        q = q.where(AURATask.id.in_(task_ids))

    result      = await db.execute(q)
    aura_tasks  = result.scalars().all()

    if not aura_tasks:
        return {
            "scheduled"    : [],
            "dropped"      : [],
            "warnings"     : ["No schedulable tasks found."],
            "solve_status" : "SKIPPED",
            "solve_time_ms": 0,
            "task_trace"   : [],
        }

    # ── Build saarthi task map ────────────────────────────────────────────────
    # saarthi_task.id → AURA task (for reverse lookup after solving)
    saarthi_task_map : dict[str, SaarthiTask]  = {}
    aura_task_map    : dict[str, AURATask]     = {}

    for aura_task in aura_tasks:
        st = aura_task_to_saarthi(aura_task)
        saarthi_task_map[st.id] = st
        aura_task_map[st.id]    = aura_task

    # ── Load calendar blocks ──────────────────────────────────────────────────
    # Every task in this run is being re-placed, so its own current slot must
    # not block it. Slots of tasks NOT in this run stay blocked.
    fixed_events = await load_fixed_events(
        user_id, db, exclude_task_ids={t.id for t in aura_tasks}
    )
    if not_before is not None:
        not_before = not_before if not_before.tzinfo else not_before.replace(tzinfo=IST)
        if not_before > now:
            fixed_events.append(FixedEvent(
                id="not_before", title="Not before", start=now, end=not_before,
            ))

    # ── Sample the slot-preference policy ────────────────────────────────────
    # One posterior draw for the whole run, not per task, so every task in
    # this plan is scored under the same hypothesis about the user.
    slot_policy = await sample_slot_policy(user_id, db)
    energy_curve = await load_energy_curve(user_id, db)

    # ── Run CP-SAT in passes (next_phase item 4) ─────────────────────────────
    # Pass 1 plans only tasks with a real deadline, solved together. If that
    # misses any deadline (a chunk dropped or late), they are re-solved
    # earliest-deadline-first, one task at a time, each locking its slots before
    # the next, and the variant with fewer misses is kept. Pass 2 fits the tasks
    # without a deadline into whatever time is left, so they can never take a
    # slot or a place from a deadline task.
    # Also captures a per-task trace (status, saarthi conversion, hour-by-hour
    # score breakdown) for the Pipeline tab — unused by the solver itself.
    task_trace: dict[str, dict] = {}

    def solve(sts: list[SaarthiTask], blocked: list[FixedEvent]):
        sch = Scheduler(config)
        sch.set_calendar(blocked, now=now)
        for st in sts:
            sch.add_task(st, now=now, replan=False)
        task_slot_scores = {}
        for st in sts:
            aura_task = aura_task_map[st.id]
            scores, breakdown = compute_slot_scores(
                saarthi_task_id=st.id,
                aura_task=aura_task,
                free_windows=sch.free_windows,
                user_preference_bias=slot_policy.bias(
                    ENERGY_REQUIREMENT.get(aura_task.energy_requirement.value, 0.6)
                ),
                energy_curve=energy_curve,
                grid_minutes=config.grid_minutes,
                now=now,
            )
            task_slot_scores[st.id] = scores
            task_trace[st.id] = {
                "task_id"      : str(aura_task.id),
                "title"        : aura_task.title,
                "status_before": aura_task.status.value,
                "saarthi_task" : {
                    "deadline"            : st.deadline.isoformat(),
                    "duration_minutes"    : int(st.duration.total_seconds() / 60),
                    "focus_limit_minutes" : int(st.focus_limit.total_seconds() / 60),
                    "flexible"            : st.flexible,
                },
                "hour_scores"  : breakdown,
            }
        sch.slot_scores = {cid: task_slot_scores[c.parent_id] for cid, c in sch.chunks.items()}
        sch._replan(now)
        return sch, sch.get_plan()

    def missed(results) -> int:
        """Chunks dropped or finishing after their deadline."""
        n = 0
        for sch, p in results:
            n += len(sch.chunks) if p is None else len(p.dropped_chunk_ids) + sum(a.overrun.total_seconds() > 0 for a in p.assignments)
        return n

    def lock(results) -> list[FixedEvent]:
        """A finished pass's chunks (work + their break) as blocked time for the next pass."""
        return [FixedEvent(id=f"pass_{a.chunk_id}", title=a.parent_name, start=a.start,
                           end=a.end + sch.chunks[a.chunk_id].break_after)
                for sch, p in results if p for a in p.assignments]

    with_dl = [st for st in saarthi_task_map.values() if aura_task_map[st.id].deadline is not None]
    no_dl   = [st for st in saarthi_task_map.values() if aura_task_map[st.id].deadline is None]
    blocked, results, phases = list(fixed_events), [], []
    if with_dl:
        joint = [solve(with_dl, blocked)]
        chosen, mode = joint, "together"
        if missed(joint) and len(with_dl) > 1:
            edf, b = [], list(blocked)
            for st in sorted(with_dl, key=lambda s: s.deadline):
                r = solve([st], b)
                edf.append(r)
                b += lock([r])
            if missed(edf) < missed(joint):
                chosen, mode = edf, "earliest deadline first"
            phases.append({"phase": "deadline tasks", "tried": ["together", "earliest deadline first"],
                           "missed": {"together": missed(joint), "earliest deadline first": missed(edf)}, "used": mode})
        else:
            phases.append({"phase": "deadline tasks", "tried": ["together"], "missed": {"together": missed(joint)}, "used": mode})
        results += chosen
        blocked += lock(chosen)
    if no_dl:
        r = solve(no_dl, blocked)
        results.append(r)
        phases.append({"phase": "no-deadline tasks", "missed": {"fill remaining time": missed([r])}, "used": "fill remaining time"})

    solved = [(sch, p) for sch, p in results if p]
    statuses = sorted({p.solve_status for _, p in solved})
    plan = Plan(
        assignments       = sorted((a for _, p in solved for a in p.assignments), key=lambda a: a.start),
        dropped_chunk_ids = [cid for sch, p in results for cid in (p.dropped_chunk_ids if p else sch.chunks)],
        generated_at      = now,
        solve_status      = " + ".join(statuses) if statuses else "INFEASIBLE",
        solve_time_ms     = sum(p.solve_time_ms for _, p in solved),
        objective_value   = sum(p.objective_value for _, p in solved),
    ) if solved else None

    if not plan:
        return {
            "scheduled"    : [],
            "dropped"      : list(saarthi_task_map.keys()),
            "warnings"     : ["CP-SAT could not generate a plan."],
            "solve_status" : "INFEASIBLE",
            "solve_time_ms": 0,
            "task_trace"   : list(task_trace.values()),
        }

    # ── Score and save ────────────────────────────────────────────────────────
    saved = await save_assignments(
        assignments   = plan.assignments,
        aura_task_map = aura_task_map,
        user_id       = user_id,
        db            = db,
        curve         = energy_curve,
    )

    # ── Warnings ──────────────────────────────────────────────────────────────
    warnings = [w for sch, _ in results for w in sch.get_warnings()]

    # Dropped task names
    dropped_names = []
    dropped_parent_ids = set()
    for chunk_id in plan.dropped_chunk_ids:
        # chunk_id format: "{saarthi_task_id}_c{index}"
        parent_id = chunk_id.rsplit("_c", 1)[0]
        dropped_parent_ids.add(parent_id)
        aura_t    = aura_task_map.get(parent_id)
        if aura_t:
            dropped_names.append(aura_t.title)

    # ── Finish the per-task trace: assignments and the status each task landed on ──
    saved_by_parent: dict[str, list[dict]] = {}
    for s in saved:
        saved_by_parent.setdefault(s["task_id"], []).append(s)

    for st_id, trace in task_trace.items():
        aura_task = aura_task_map[st_id]
        trace["assignments"]  = saved_by_parent.get(str(aura_task.id), [])
        trace["dropped"]      = st_id in dropped_parent_ids
        # save_assignments mutates these same ORM objects in place (same session
        # identity map), so the in-memory status already reflects the transition.
        trace["status_after"] = aura_task.status.value

    return {
        "scheduled"    : saved,
        "dropped"      : list(set(dropped_names)),
        "warnings"     : warnings,
        "solve_status" : plan.solve_status,
        "solve_time_ms": plan.solve_time_ms,
        # "personal" once an app-trained model is serving, else "fallback".
        "model_source" : registry.model_source(registry.COMPLETION),
        "phases"       : phases,
        "task_trace"   : list(task_trace.values()),
    }