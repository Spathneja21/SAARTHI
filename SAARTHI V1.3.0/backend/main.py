from contextlib import asynccontextmanager
from typing import Annotated
from datetime import datetime, time as clock_time, timedelta, timezone
from core.tz import IST, now as ist_now
from fastapi import FastAPI, Body, Depends, HTTPException, Query, status
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy import select, or_
import uuid

from services.cpsat_bridge import run_cpsat_schedule
from core.database import get_db, create_tables
from core.auth import LOCAL_AUTH, hash_password, verify_password, create_access_token
from core.dependencies import get_current_user
from models.models import (
    User, Task, TaskStatus, TaskCategory, EnergyLevel, FixedCommitment,
)
from schemas.schemas import (
    RegisterRequest, LoginRequest, TokenResponse, UserRead,
    TaskCreate, TaskUpdate, TaskRead, TransitionRequest,
    BookSlotRequest, MoveSlotRequest, CpsatRequest, NudgeRequest,
    FixedCommitmentCreate, FixedCommitmentRead,
    VoiceParseRequest, VoiceParseResponse, VoiceHeard, VoiceTaskMatch,
    NotificationCreate, NotificationRead, NotificationRespond,
    VoiceTextRequest, VoiceAudioRequest, VoiceConfirmRequest,
    RescheduleRequest, AbandonRequest,
)
from services.task_service import (
    create_task, get_task, list_tasks, transition_task, get_task_history,
    update_task, delete_task, resolve_task,
    active_slots, send_back, reschedule_task, abandon_task, record_user_pick,
)
from services.nudge_service import evaluate_and_log

from ml import registry
from ml.ml_features import RESOLVED_STATUSES, extract_features, task_features
from ml.ml_train import train, predict_completion
from ml.lgbm_train import train_procrastination, predict_procrastination_risk
from services.analytics_service import build_behavior_profile, get_behavior_profile
from services.scheduler_service import (
    suggest_slots, book_slot, get_day_schedule, get_upcoming_schedule
)
from voice.llm_fallback import parse_voice
from voice.matcher import match_tasks
from voice.replies import NEEDS_MATCH, build_reply
from voice.resolver import resolve

# Runs on app startup/shutdown: creates DB tables before serving requests.
@asynccontextmanager
async def lifespan(app: FastAPI):
    await create_tables()
    print("Tables ready!")
    yield


app = FastAPI(title="AURA", lifespan=lifespan)

# Native mobile clients ignore CORS entirely, but Flutter Web (and the /docs "Try it
# out" button when served from another origin) is blocked without it. Permissive here
# because this is a development configuration; tighten allow_origins before deploying.
app.add_middleware(
    CORSMiddleware,
    allow_origins     = ["*"],
    allow_credentials = False,   # must stay False while allow_origins is "*"
    allow_methods     = ["*"],
    allow_headers     = ["*"],
)


# ── Auth ───────────────────────────────────────────────────────────────────────

# Liveness check.
@app.get("/")
def root():
    return {"message": "AURA is alive"}


# Creates a new user account, hashing the password and rejecting duplicate emails.
def _require_local_auth():
    """/register and /login exist only while local accounts are on (core/auth.py)."""
    if not LOCAL_AUTH:
        raise HTTPException(status_code=404, detail="Not Found")

@app.post("/register", response_model=UserRead, status_code=201, dependencies=[Depends(_require_local_auth)])
async def register(payload: RegisterRequest, db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(User).where(User.email == payload.email))
    if result.scalar_one_or_none():
        raise HTTPException(status_code=400, detail="Email already registered")

    result = await db.execute(select(User).where(User.username == payload.username))
    if result.scalar_one_or_none():
        raise HTTPException(status_code=400, detail="Username already taken")

    user = User(
        email           = payload.email,
        username        = payload.username,
        hashed_password = hash_password(payload.password),
        full_name       = payload.full_name,
    )
    db.add(user)
    await db.commit()
    await db.refresh(user)
    return user


# Verifies email/password and issues a JWT access token.
# Legacy: the Flutter app authenticates through Firebase and never calls this.
# Retained for curl-based testing of password accounts created via /register.
@app.post("/login", response_model=TokenResponse, dependencies=[Depends(_require_local_auth)])
async def login(payload: LoginRequest, db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(User).where(User.email == payload.email))
    user = result.scalar_one_or_none()

    # hashed_password is None for Firebase-provisioned accounts, which hold no local
    # credential — they must authenticate through Firebase, not here. Checking this
    # before verify_password avoids passing None into bcrypt.
    if user is None or user.hashed_password is None:
        raise HTTPException(status_code=401, detail="Invalid email or password")

    if not verify_password(payload.password, user.hashed_password):
        raise HTTPException(status_code=401, detail="Invalid email or password")

    token = create_access_token(str(user.id))
    return TokenResponse(access_token=token)


# ── Tasks ──────────────────────────────────────────────────────────────────────

async def find_conflicts(user_id, start, end, db: AsyncSession) -> list[dict]:
    """Everything already occupying [start, end): fixed commitments and active task slots."""
    from models.models import ScheduledSlot
    from services.cpsat_bridge import timetable_events

    conflicts = [
        {"kind": "fixed commitment", "title": e.title, "start": e.start, "end": e.end}
        for e in await timetable_events(user_id, db, start, end)
        if e.start < end and e.end > start
    ]
    rows = await db.execute(
        select(ScheduledSlot, Task.title)
        .join(Task, Task.id == ScheduledSlot.task_id)
        .where(
            ScheduledSlot.user_id         == user_id,
            ScheduledSlot.is_active       == True,           # noqa: E712
            ScheduledSlot.scheduled_start <  end,
            ScheduledSlot.scheduled_end   >  start,
        )
    )
    conflicts += [
        {"kind": "task", "title": title, "start": s.scheduled_start, "end": s.scheduled_end,
         "task_id": s.task_id}
        for s, title in rows.all()
    ]
    return sorted(conflicts, key=lambda c: c["start"])


async def add_task(payload: TaskCreate, user: User, db: AsyncSession) -> Task:
    """The two kinds of "add":

    - deadline-based (no fixed_start): saved as DRAFT; CP-SAT places it later.
    - fixed-time (fixed_start set): if the time is free, saved, booked there by
      the user and moved to SCHEDULED; CP-SAT never re-plans it. If the time is
      taken, nothing is saved and a 409 lists what's in the way.
    """
    from datetime import timedelta
    from fastapi.encoders import jsonable_encoder
    from services.scheduler_service import book_slot

    start = payload.fixed_start
    if start is not None:
        start = start if start.tzinfo else start.replace(tzinfo=IST)
        end   = start + timedelta(minutes=payload.estimated_duration)
        if start < ist_now():
            raise HTTPException(status_code=422, detail="fixed_start is in the past")
        conflicts = await find_conflicts(user.id, start, end, db)
        if conflicts:
            # ponytail: /suggestion doesn't exist yet; it will propose free times.
            raise HTTPException(status_code=409, detail=jsonable_encoder({
                "message"   : "That time is already taken",
                "requested" : {"start": start, "end": end},
                "conflicts" : conflicts,
                "next"      : "/suggestion",
            }))

    task = await create_task(
        user_id            = user.id,
        title              = payload.title,
        category           = payload.category,
        energy_requirement = payload.energy_requirement,
        estimated_duration = payload.estimated_duration,
        priority           = payload.priority,
        deadline           = payload.deadline,
        db                 = db,
    )
    # create_task does not accept a description, so apply it separately when given
    # rather than widening a function the ML pipeline also depends on.
    if payload.description is not None:
        task = await update_task(task.id, user.id, {"description": payload.description}, db)

    if start is not None:
        await book_slot(task.id, user.id, start, end, db, created_by="user")
        await record_user_pick(task.id, user.id, start, db)
        task = await transition_task(task.id, user.id, TaskStatus.SCHEDULED, db,
                                     reason="fixed time given by user")
    return task


# Creates a task: DRAFT if deadline-based, SCHEDULED at fixed_start if given.
@app.post("/tasks", status_code=201, response_model=TaskRead)
async def api_create_task(
    payload      : TaskCreate,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    return await add_task(payload, current_user, db)


# Lists all tasks belonging to the current user.
@app.get("/tasks", response_model=list[TaskRead])
async def api_list_tasks(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    return await list_tasks(current_user.id, db)


# Returns one task in full.
@app.get("/tasks/{task_id}", response_model=TaskRead)
async def api_get_task(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    task = await get_task(task_id, current_user.id, db)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")
    return task


# Edits a task's descriptive fields. Status changes go through /transition.
@app.patch("/tasks/{task_id}", response_model=TaskRead)
async def api_update_task(
    task_id      : uuid.UUID,
    payload      : TaskUpdate,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    # exclude_unset distinguishes "field omitted" from "field sent as null", so an
    # absent key leaves its column untouched instead of nulling it.
    fields = payload.model_dump(exclude_unset=True)
    if not fields:
        raise HTTPException(status_code=422, detail="No fields to update")

    # A pinned task (user-chosen time) keeps its time when its length changes,
    # so its booking has to follow: its last session grows or shrinks by the
    # difference. It used to keep the old length (60 of 120 min booked).
    resize = await _pinned_resize(task_id, current_user.id, fields, db)

    try:
        task = await update_task(task_id, current_user.id, fields, db)
    except ValueError as e:
        raise HTTPException(status_code=404, detail=str(e))
    if resize is not None:
        from sqlalchemy import update as sql_update
        from models.models import ScheduledSlot
        slot_id, new_end = resize
        await db.execute(sql_update(ScheduledSlot).where(ScheduledSlot.id == slot_id)
                         .values(scheduled_end=new_end))
        await db.commit()
    # intents.md /modify: details that change where a task fits send it back to
    # the planner as DRAFT. A pinned task (user-chosen time) keeps its slot.
    slots = await active_slots(task.id, db)
    if (fields.keys() & REPLAN_FIELDS and task.status == TaskStatus.SCHEDULED
            and slots and all(s.created_by != "user" for s in slots)):
        task = await send_back(task.id, current_user.id, db, reason="details changed")
    return task


REPLAN_FIELDS = {"estimated_duration", "deadline", "energy_requirement", "category"}


async def _pinned_resize(task_id, user_id, fields: dict, db: AsyncSession):
    """For a length change on a pinned task: (its last session's id, new end),
    or None when there's nothing to resize. 409 if the longer session would
    run into something, 422 if the new length leaves its last session empty;
    either way nothing is saved."""
    from fastapi.encoders import jsonable_encoder
    minutes = fields.get("estimated_duration")
    task = await get_task(task_id, user_id, db) if minutes else None
    if task is None or minutes == task.estimated_duration:
        return None
    pinned = sorted((s for s in await active_slots(task_id, db) if s.created_by == "user"),
                    key=lambda s: s.scheduled_start)
    if not pinned:
        return None
    last = pinned[-1]
    booked = sum((s.scheduled_end - s.scheduled_start).total_seconds() / 60 for s in pinned)
    new_end = last.scheduled_end + timedelta(minutes=minutes - booked)
    if new_end <= last.scheduled_start:
        raise HTTPException(status_code=422, detail="Too short for its sessions: move or drop one first.")
    if new_end > last.scheduled_end:
        conflicts = [c for c in await find_conflicts(user_id, last.scheduled_end, new_end, db)
                     if c.get("task_id") != task_id]
        if conflicts:
            raise HTTPException(status_code=409, detail=jsonable_encoder({
                "message": "There isn't room after it for the extra time",
                "requested": {"start": last.scheduled_start, "end": new_end},
                "conflicts": conflicts}))
    return last.id, new_end


# intents.md /reschedule. One of: new_start (move to a fixed time, pinned, no
# penalty; 409 + conflicts if taken), reason (planner picks the time; penalty by
# reason), deadline (new deadline, re-planned, no penalty).
@app.post("/tasks/{task_id}/reschedule")
async def api_reschedule_task(
    task_id      : uuid.UUID,
    payload      : RescheduleRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    from datetime import timedelta
    from fastapi.encoders import jsonable_encoder
    from services.scheduler_service import book_slot

    task = await get_task(task_id, current_user.id, db)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")

    if payload.deadline is not None:
        await update_task(task_id, current_user.id, {"deadline": payload.deadline}, db)
        if task.status != TaskStatus.DRAFT:
            task = await send_back(task_id, current_user.id, db, reason="deadline changed")
        return {"task": TaskRead.model_validate(task), "penalty": 0.0, "next": "/schedule/cpsat"}

    if payload.reason is not None:
        try:
            task, penalty = await reschedule_task(task_id, current_user.id, payload.reason, db)
        except ValueError as e:
            raise HTTPException(status_code=409, detail=str(e))
        return {"task": TaskRead.model_validate(task), "penalty": penalty, "next": "/schedule/cpsat"}

    start = payload.new_start if payload.new_start.tzinfo else payload.new_start.replace(tzinfo=IST)
    end = start + timedelta(minutes=task.estimated_duration)
    if start < ist_now():
        raise HTTPException(status_code=422, detail="new_start is in the past")
    conflicts = [c for c in await find_conflicts(current_user.id, start, end, db)
                 if c.get("task_id") != task.id]                             # not its own current slot
    if conflicts:
        raise HTTPException(status_code=409, detail=jsonable_encoder({
            "message": "That time is already taken", "requested": {"start": start, "end": end},
            "conflicts": conflicts, "next": "/suggestion"}))
    for s in await active_slots(task_id, db):
        s.is_active = False
    await book_slot(task_id, current_user.id, start, end, db, created_by="user")
    await record_user_pick(task_id, current_user.id, start, db)
    task = await resolve_task(task_id, current_user.id, TaskStatus.SCHEDULED, db, reason="moved to a fixed time")
    return {"task": TaskRead.model_validate(task), "penalty": 0.0, "next": None}


# intents.md /abandon. 200 {"question"} = ask the user, then call again with
# {"mistaken": true|false}. Otherwise the task is abandoned and its slots freed.
@app.post("/tasks/{task_id}/abandon")
async def api_abandon_task(
    task_id      : uuid.UUID,
    payload      : AbandonRequest = Body(default=AbandonRequest()),
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        out = await abandon_task(task_id, current_user.id, payload.mistaken, db)
    except LookupError as e:
        raise HTTPException(status_code=404, detail=str(e))
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    if "question" in out:
        return {"needs_answer": True, "question": out["question"], "answer_with": {"mistaken": [True, False]}}
    return {"needs_answer": False, "task": TaskRead.model_validate(out["task"]), "reward": out["reward"]}


# Deletes a task and deactivates any calendar slots pointing at it.
@app.delete("/tasks/{task_id}", status_code=204)
async def api_delete_task(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        await delete_task(task_id, current_user.id, db)
    except ValueError as e:
        raise HTTPException(status_code=404, detail=str(e))


# Single-action outcomes. Each walks the state machine internally, so the client
# never has to know that e.g. draft → completed requires intermediate steps.
@app.post("/tasks/{task_id}/complete", response_model=TaskRead)
async def api_complete_task(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        return await resolve_task(task_id, current_user.id, TaskStatus.COMPLETED, db)
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))


@app.post("/tasks/{task_id}/postpone", response_model=TaskRead)
async def api_postpone_task(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        task = await resolve_task(task_id, current_user.id, TaskStatus.POSTPONED, db)
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    return await _free_slots(task, current_user.id, db)


@app.post("/tasks/{task_id}/skip", response_model=TaskRead)
async def api_skip_task(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        task = await resolve_task(task_id, current_user.id, TaskStatus.SKIPPED, db)
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))
    return await _free_slots(task, current_user.id, db)


async def _free_slots(task, user_id, db: AsyncSession):
    """Postpone / Skip give the task's time back. Leaving the block active
    showed it on the timeline as if nothing had happened, and kept that time
    blocked for other tasks. The app then plans the task again with
    `not_before` (POST /schedule/cpsat) to give it a new, later time."""
    slots = await active_slots(task.id, db)
    for s in slots:
        s.is_active = False
    if slots:
        await db.commit()
        task = await get_task(task.id, user_id, db)
    return task


# Moves a task to a new status through the valid state-machine transitions.
# Low-level escape hatch; prefer /complete, /postpone and /skip.
@app.patch("/tasks/{task_id}/transition", response_model=TaskRead)
async def api_transition_task(
    task_id      : uuid.UUID,
    payload      : TransitionRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        return await transition_task(
            task_id   = task_id,
            user_id   = current_user.id,
            to_status = payload.to_status,
            reason    = payload.reason,
            db        = db,
        )
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))


# Returns the status-change event log for a single task.
@app.get("/tasks/{task_id}/history")
async def api_task_history(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    try:
        events = await get_task_history(
            task_id = task_id,
            user_id = current_user.id,
            db      = db,
        )
        return [
            {
                "event_type" : e.event_type,
                "from_status": e.from_status,
                "to_status"  : e.to_status,
                "hour_of_day": e.hour_of_day,
                "day_of_week": e.day_of_week,
                "occurred_at": e.occurred_at,
            }
            for e in events
        ]
    except ValueError as e:
        raise HTTPException(status_code=404, detail=str(e))

# Computes a stress score from biometrics/usage signals and logs a nudge recommendation.
@app.post("/nudge/evaluate")
async def api_nudge_evaluate(
    payload      : NudgeRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    result = await evaluate_and_log(
        user_id             = current_user.id,
        heart_rate          = payload.heart_rate,
        hrv_ms              = payload.hrv_ms,
        app_switches        = payload.app_switches,
        screen_time_hours   = payload.screen_time_hours,
        minutes_since_break = payload.minutes_since_break,
        db                  = db,
    )
    return result


# Extracts training features from historical tasks and trains the XGBoost completion-probability model.
@app.post("/ml/train")
async def api_train(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    df = await extract_features(db)
    try:
        metrics = train(df)
    except ValueError as e:
        # Too little data is an expected state, not a server error.
        return {"status": "not enough data", "message": str(e)}
    return {"status": "trained", "metrics": metrics}


# Predicts a single task's completion probability using the trained XGBoost model.
@app.post("/ml/predict")
async def api_predict(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    task = await get_task(task_id, current_user.id, db)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")

    now = ist_now()
    features = task_features(task, now.hour, now.weekday())

    prob = predict_completion(features)
    return {
        "task_id"               : task_id,
        "title"                 : task.title,
        "completion_probability": prob,
        "model_source"          : registry.model_source(registry.COMPLETION),
        "interpretation"        : (
            "likely to complete" if prob >= 0.6
            else "at risk of procrastination" if prob <= 0.4
            else "uncertain"
        ),
    }

# Extracts training features and trains the LightGBM procrastination-risk model.
@app.post("/ml/train/procrastination")
async def api_train_procrastination(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    df = await extract_features(db)
    try:
        metrics = train_procrastination(df)
    except ValueError as e:
        return {"status": "not enough data", "message": str(e)}
    return {"status": "trained", "metrics": metrics}


# Predicts a single task's procrastination risk using the trained LightGBM model.
@app.post("/ml/predict/procrastination")
async def api_predict_procrastination(
    task_id      : uuid.UUID,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    task = await get_task(task_id, current_user.id, db)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")

    now = ist_now()
    features = task_features(task, now.hour, now.weekday())

    risk = predict_procrastination_risk(features)

    return {
        "task_id"               : task_id,
        "title"                 : task.title,
        "procrastination_risk"  : risk,
        "model_source"          : registry.model_source(registry.PROCRASTINATION),
        "interpretation"        : (
            "high risk — likely to delay"    if risk >= 0.6
            else "low risk — likely to start" if risk <= 0.3
            else "moderate risk"
        ),
        "suggestion": (
            "Break this task into smaller pieces" if risk >= 0.6
            else "Good time to schedule this"     if risk <= 0.3
            else "Set a specific start time"
        ),
    }

# Rebuilds and upserts the current user's behavior profile from their task history.
@app.post("/analytics/profile/build")
async def api_build_profile(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    profile = await build_behavior_profile(current_user.id, db)
    return {
        "user_id"                      : str(profile.user_id),
        "total_tasks_created"          : profile.total_tasks_created,
        "total_tasks_completed"        : profile.total_tasks_completed,
        "total_tasks_abandoned"        : profile.total_tasks_abandoned,
        "completion_rate"              : profile.completion_rate,
        "avg_estimation_error_minutes" : profile.avg_estimation_error_minutes,
        "avg_procrastination_count"    : profile.avg_procrastination_count,
        "avg_reschedule_count"         : profile.avg_reschedule_count,
        "avg_skip_count"               : profile.avg_skip_count,
        "peak_focus_hour_start"        : profile.peak_focus_hour_start,
        "peak_focus_hour_end"          : profile.peak_focus_hour_end,
        "most_procrastinated_category" : profile.most_procrastinated_category,
        "last_updated"                 : profile.last_updated,
    }


# Fetches the current user's existing behavior profile, if one has been built.
@app.get("/analytics/profile")
async def api_get_profile(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    profile = await get_behavior_profile(current_user.id, db)
    if profile is None:
        return {
            "message": "No profile yet. Hit POST /analytics/profile/build first."
        }
    return {
        "user_id"                      : str(profile.user_id),
        "total_tasks_created"          : profile.total_tasks_created,
        "total_tasks_completed"        : profile.total_tasks_completed,
        "total_tasks_abandoned"        : profile.total_tasks_abandoned,
        "completion_rate"              : profile.completion_rate,
        "avg_estimation_error_minutes" : profile.avg_estimation_error_minutes,
        "avg_procrastination_count"    : profile.avg_procrastination_count,
        "avg_reschedule_count"         : profile.avg_reschedule_count,
        "avg_skip_count"               : profile.avg_skip_count,
        "peak_focus_hour_start"        : profile.peak_focus_hour_start,
        "peak_focus_hour_end"          : profile.peak_focus_hour_end,
        "most_procrastinated_category" : profile.most_procrastinated_category,
        "last_updated"                 : profile.last_updated,
    }

# Which prediction source is live, and how far the app is from training its own.
# The models are global (trained across every account), so the count is too.
@app.get("/ml/status")
async def api_ml_status(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    from sqlalchemy import func

    resolved = (await db.execute(
        select(func.count(Task.id)).where(Task.status.in_(RESOLVED_STATUSES))
    )).scalar() or 0

    return {
        "model_source"          : registry.model_source(registry.COMPLETION),
        "resolved_tasks"        : resolved,
        "min_samples"           : registry.MIN_SAMPLES,
        "completion_model"      : registry.read_meta(registry.COMPLETION),
        "procrastination_model" : registry.read_meta(registry.PROCRASTINATION),
    }


# Queues an async model retraining job on the Celery worker.
@app.post("/ml/retrain")
async def api_retrain(
    current_user: User = Depends(get_current_user),
):
    """Trigger model retraining via Celery worker."""
    from workers.tasks import retrain_models
    task = retrain_models.delay()
    return {"status": "queued", "task_id": task.id}


# Queues an async behavior-profile refresh for all users on the Celery worker.
@app.post("/ml/update-profiles")
async def api_update_profiles(
    current_user: User = Depends(get_current_user),
):
    """Trigger behavior profile update via Celery worker."""
    from workers.tasks import update_behavior_profiles
    task = update_behavior_profiles.delay()
    return {"status": "queued", "task_id": task.id}


# Polls the status/result of a previously queued Celery task by id.
@app.get("/ml/task-status/{task_id}")
async def api_task_status(
    task_id      : str,
    current_user : User = Depends(get_current_user),
):
    """Check status of a queued Celery task."""
    from workers.celery_app import celery_app
    task = celery_app.AsyncResult(task_id)
    return {
        "task_id": task_id,
        "status" : task.status,
        "result" : task.result if task.ready() else None,
    }

# Scores a task's ML predictions then ranks the day's free calendar gaps to suggest the best time slots.
@app.get("/schedule/suggest/{task_id}")
async def api_suggest_slots(
    task_id      : uuid.UUID,
    date         : str | None = None,   # YYYY-MM-DD, defaults to today
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """Suggest best time slots for a task on a given date."""
    from datetime import date as date_type
    import uuid as uuid_module

    if date:
        target_date = datetime.strptime(date, "%Y-%m-%d").replace(
            tzinfo=IST
        )
    else:
        target_date = ist_now()

    # Get ML scores for this task
    task_result = await db.execute(
        select(Task).where(
            Task.id      == task_id,
            Task.user_id == current_user.id,
        )
    )
    task = task_result.scalar_one_or_none()
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")

    now = ist_now()
    features = task_features(task, now.hour, now.weekday())
    comp_prob = predict_completion(features)
    proc_risk = predict_procrastination_risk(features)

    try:
        suggestions = await suggest_slots(
            task_id             = task_id,
            user_id             = current_user.id,
            date                = target_date,
            db                  = db,
            completion_prob     = comp_prob,
            procrastination_risk= proc_risk,
        )
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))

    return {
        "task_id"           : task_id,
        "title"             : task.title,
        "duration_minutes"  : task.estimated_duration,
        "completion_prob"   : comp_prob,
        "procrastination_risk": proc_risk,
        "suggestions"       : suggestions,
    }


# Books a specific start/end slot for a task, rejecting overlaps with existing slots.
@app.post("/schedule/book")
async def api_book_slot(
    payload     : BookSlotRequest,
    db          : AsyncSession = Depends(get_db),
    current_user: User = Depends(get_current_user),
):
    """Book a specific slot for a task."""
    if payload.slot_end <= payload.slot_start:
        raise HTTPException(status_code=422, detail="slot_end must be after slot_start")
    start = payload.slot_start if payload.slot_start.tzinfo else payload.slot_start.replace(tzinfo=IST)
    end = payload.slot_end if payload.slot_end.tzinfo else payload.slot_end.replace(tzinfo=IST)
    if start < ist_now() - timedelta(minutes=1):
        raise HTTPException(status_code=422, detail="slot_start is in the past")
    # Same rule as adding a fixed task: not on a commitment (sleep, a class)
    # or another session. book_slot alone checked only sessions.
    conflicts = await find_conflicts(current_user.id, start, end, db)
    if conflicts:
        from fastapi.encoders import jsonable_encoder
        raise HTTPException(status_code=409, detail=jsonable_encoder({
            "message": "That time is already taken", "conflicts": conflicts}))

    try:
        slot = await book_slot(
            task_id    = payload.task_id,
            user_id    = current_user.id,
            slot_start = payload.slot_start,
            slot_end   = payload.slot_end,
            db         = db,
            created_by = "user",
        )
        return {
            "slot_id"   : str(slot.id),
            "task_id"   : str(payload.task_id),
            "start"     : slot.scheduled_start.isoformat(),
            "end"       : slot.scheduled_end.isoformat(),
            "status"    : "booked",
        }
    except ValueError as e:
        raise HTTPException(status_code=409, detail=str(e))


# Records a manually-moved slot as RL feedback, then updates the slot's time.
@app.post("/schedule/preference/move")
async def api_user_moved_slot(
    payload      : MoveSlotRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """
    Called when user manually moves a scheduled slot.
    Marks AURA's original suggestion as rejected, for RL training.
    """
    from models.models import SlotPreferenceFeedback, ScheduledSlot

    if payload.new_end <= payload.new_start:
        raise HTTPException(status_code=422, detail="new_end must be after new_start")

    # Load old slot
    result = await db.execute(
        select(ScheduledSlot).where(
            ScheduledSlot.id      == payload.slot_id,
            ScheduledSlot.user_id == current_user.id,
        )
    )
    old_slot = result.scalar_one_or_none()
    if not old_slot:
        raise HTTPException(status_code=404, detail="Slot not found")

    new_start = payload.new_start if payload.new_start.tzinfo else payload.new_start.replace(tzinfo=IST)
    new_end   = payload.new_end if payload.new_end.tzinfo else payload.new_end.replace(tzinfo=IST)
    # A minute of grace for a drop made right at "now".
    if new_start < ist_now() - timedelta(minutes=1):
        raise HTTPException(status_code=422, detail="new_start is in the past")
    # Same rule as /reschedule's fixed time: the user may not drop a session
    # onto a class or another task. Its own task's sessions don't count.
    conflicts = [c for c in await find_conflicts(current_user.id, new_start, new_end, db)
                 if c.get("task_id") != old_slot.task_id]
    if conflicts:
        from fastapi.encoders import jsonable_encoder
        raise HTTPException(status_code=409, detail=jsonable_encoder({
            "message": "That time is already taken", "conflicts": conflicts}))

    # Flip the row save_assignments logged when CP-SAT suggested this slot, rather
    # than inserting a second one: a new row would leave the original counted as
    # kept, and would credit the rejection to the hour the user moved *to*. The
    # row's hour_of_day stays the suggested hour — that is the action being judged.
    # Matching user_chosen_start as well catches a slot that is moved a second time.
    result = await db.execute(
        select(SlotPreferenceFeedback)
        .where(
            SlotPreferenceFeedback.user_id == current_user.id,
            SlotPreferenceFeedback.task_id == old_slot.task_id,
            or_(
                SlotPreferenceFeedback.suggested_start   == old_slot.scheduled_start,
                SlotPreferenceFeedback.user_chosen_start == old_slot.scheduled_start,
            ),
        )
        .order_by(SlotPreferenceFeedback.created_at.desc())
        .limit(1)
    )
    feedback = result.scalar_one_or_none()
    # No row means the slot was never an AI suggestion (e.g. booked by hand), so
    # there is no decision of AURA's for this move to judge.
    if feedback is not None:
        feedback.was_kept          = False
        feedback.user_chosen_start = payload.new_start

    # Update the slot. It is the user's time now, so the planner must not move
    # it again: "Plan my day" re-placed AI slots, which quietly undid a drag.
    old_slot.scheduled_start = new_start
    old_slot.scheduled_end   = new_end
    old_slot.created_by      = "user"

    await db.commit()
    return {"status": "moved", "preference_recorded": feedback is not None}


# Every session still to come in the next `days` days, in one call. The app
# schedules its reminders from this, so it can look a week ahead without
# fetching each day separately.
@app.get("/schedule/upcoming")
async def api_upcoming_schedule(
    days         : int = Query(default=7, ge=1, le=14),
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    start = ist_now()
    return await get_upcoming_schedule(
        current_user.id, start, start + timedelta(days=days), db
    )


# Returns a day's booked slots plus the free gaps between them.
@app.get("/schedule/day")
async def api_day_schedule(
    date         : str | None = None,   # YYYY-MM-DD
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """Get full schedule for a day."""
    if date:
        target_date = datetime.strptime(date, "%Y-%m-%d").replace(
            tzinfo=IST
        )
    else:
        target_date = ist_now()

    schedule = await get_day_schedule(current_user.id, target_date, db)

    # Also return free gaps
    from services.scheduler_service import get_booked_slots, find_free_gaps
    from services.cpsat_bridge import timetable_events
    day0   = target_date.replace(hour=0, minute=0, second=0, microsecond=0)
    fixed  = [e for e in await timetable_events(current_user.id, db, day0, day0 + timedelta(hours=23, minutes=59))
              if e.start.date() == day0.date()]
    booked = sorted(await get_booked_slots(current_user.id, target_date, db) + [(e.start, e.end) for e in fixed])
    gaps   = find_free_gaps(booked, target_date)

    return {
        "date"          : target_date.date().isoformat(),
        "booked_slots"  : schedule,
        "fixed_commitments": [{"title": e.title, "start": e.start.isoformat(), "end": e.end.isoformat()}
                              for e in fixed],
        "free_gaps"     : [
            {
                "start"           : s.isoformat(),
                "end"             : e.isoformat(),
                "duration_minutes": int((e - s).total_seconds() / 60),
            }
            for s, e in gaps
        ],
        "total_booked_minutes": sum(
            int((datetime.fromisoformat(s["end"]) -
                 datetime.fromisoformat(s["start"])).total_seconds() / 60)
            for s in schedule
        ),
    }

# Deletes every scheduled slot for the current user, leaving the tasks themselves intact.
@app.delete("/schedule/slots")
async def api_clear_slots(
    with_tasks   : Annotated[bool, Query(description=
        "Also delete every unfinished task (a full reset, used by the dashboard). "
        "Default false: the app's 'Clear schedule' keeps tasks and returns them to Unplanned.")] = False,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    from models.models import ScheduledSlot
    from sqlalchemy import delete

    result = await db.execute(
        delete(ScheduledSlot).where(ScheduledSlot.user_id == current_user.id)
    )
    tasks_deleted = 0
    if with_tasks:
        # Unfinished tasks go too, or the next CP-SAT run re-places them. Finished
        # ones stay: they are the ML/RL training history.
        tasks = await db.execute(
            delete(Task).where(
                Task.user_id == current_user.id,
                Task.status.not_in([TaskStatus.COMPLETED, TaskStatus.ABANDONED, TaskStatus.SKIPPED]),
            )
        )
        tasks_deleted = tasks.rowcount
    await db.commit()
    return {"status": "cleared", "deleted": result.rowcount, "tasks_deleted": tasks_deleted}


# ── Fixed commitments ──────────────────────────────────────────────────────────
# The user's recurring unavailable time (classes, work, standing appointments).
# CP-SAT treats these as immovable, so they define the gaps tasks are placed into.

@app.get("/schedule/commitments", response_model=list[FixedCommitmentRead])
async def api_list_commitments(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    result = await db.execute(
        select(FixedCommitment)
        .where(
            FixedCommitment.user_id   == current_user.id,
            FixedCommitment.is_active == True,   # noqa: E712
        )
        .order_by(FixedCommitment.weekday, FixedCommitment.start_minute)
    )
    return list(result.scalars().all())


@app.post("/schedule/commitments", status_code=201,
          response_model=FixedCommitmentRead)
async def api_create_commitment(
    payload      : FixedCommitmentCreate,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    commitment = FixedCommitment(
        user_id       = current_user.id,
        title         = payload.title,
        recurrence    = payload.recurrence,
        weekday       = payload.weekday,
        specific_date = payload.specific_date,
        start_minute  = payload.start_minute,
        end_minute    = payload.end_minute,
    )
    db.add(commitment)
    await db.commit()
    await db.refresh(commitment)
    await _clear_commitment(commitment, current_user.id, db)
    return commitment


async def _clear_commitment(commitment, user_id, db: AsyncSession) -> None:
    """Planner-placed sessions that a new commitment lands on are planned
    again around it. Nothing re-planned before, so they sat under the class
    until the next "Plan my day". Pinned sessions are the user's and stay
    (the app flags them as clashing)."""
    from models.models import ScheduledSlot
    from services.cpsat_bridge import timetable_events

    now = ist_now()
    events = [e for e in await timetable_events(user_id, db, now, now + timedelta(days=14))
              if e.id.startswith(f"commitment_{commitment.id}_")]
    if not events:
        return
    rows = await db.execute(
        select(ScheduledSlot.task_id, ScheduledSlot.scheduled_start, ScheduledSlot.scheduled_end)
        .join(Task, Task.id == ScheduledSlot.task_id)
        .where(
            ScheduledSlot.user_id    == user_id,
            ScheduledSlot.is_active  == True,             # noqa: E712
            ScheduledSlot.created_by != "user",
            ScheduledSlot.scheduled_end > now,
            Task.status.in_([TaskStatus.DRAFT, TaskStatus.SCHEDULED,
                             TaskStatus.POSTPONED, TaskStatus.PARTIALLY_DONE]),
        )
    )
    hit = {tid for tid, s, e in rows.all() if any(s < ev.end and ev.start < e for ev in events)}
    if hit:
        await run_cpsat_schedule(user_id=user_id, db=db, task_ids=list(hit))


@app.delete("/schedule/commitments/{commitment_id}", status_code=204)
async def api_delete_commitment(
    commitment_id : uuid.UUID,
    db            : AsyncSession = Depends(get_db),
    current_user  : User = Depends(get_current_user),
):
    result = await db.execute(
        select(FixedCommitment).where(
            FixedCommitment.id        == commitment_id,
            FixedCommitment.user_id   == current_user.id,
            # Must filter on is_active: without it an already-deleted commitment is
            # found again and "deleted" a second time, returning 204 as though it
            # had existed. A soft-deleted row is gone as far as the API is concerned.
            FixedCommitment.is_active == True,   # noqa: E712
        )
    )
    commitment = result.scalar_one_or_none()
    if commitment is None:
        raise HTTPException(status_code=404, detail="Commitment not found")

    # Soft delete, so any slot already scheduled around this commitment stays
    # explicable after the fact rather than referring to a vanished block.
    commitment.is_active = False
    await db.commit()


# ── Voice / text input for the chat panel (parse + confirm; nothing applied yet) ──

@app.post("/voice/understand")
async def api_voice_understand(
    payload      : VoiceTextRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """Typed text -> parsed command, resolved times, matched task, reply, confirm token."""
    from services.voice_service import understand
    return await understand(payload.text.strip(), current_user.id, db, input_kind="text",
                            history=[h.model_dump() for h in payload.history])


@app.post("/voice/audio")
async def api_voice_audio(
    payload      : VoiceAudioRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """A recording -> Gemini speech-to-text -> the same as /voice/understand (+ transcript)."""
    import base64, binascii
    from services.voice_service import transcribe, understand
    try:
        audio = base64.b64decode(payload.audio_b64, validate=True)
        text, model = await transcribe(audio, payload.mime_type)
    except (binascii.Error, ValueError) as e:
        raise HTTPException(status_code=422, detail=str(e) or "audio_b64 is not valid base64")
    except RuntimeError as e:
        raise HTTPException(status_code=502, detail=str(e))
    if not text:
        raise HTTPException(status_code=422, detail="No speech was heard in the recording.")
    return {"transcript": text, "stt_model": model,
            **await understand(text, current_user.id, db, input_kind="voice",
                              history=[h.model_dump() for h in payload.history])}


@app.post("/voice/confirm")
async def api_voice_confirm(
    payload      : VoiceConfirmRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """Answer the chat's open question (token from /voice/understand or an earlier answer).

    confirm  yes/no      -> apply the parsed command (apply_command) or cancel
    reason   free text   -> why it's being moved; sorted into new_task / not_feeling / unknown
    mistaken yes/no      -> was it added by mistake (abandon within 15 min)
    plan     yes/no      -> "Anything else I can handle?" no = plan now, yes = keep talking

    Returns {status, applied, reply, question}; `question` is the next one to ask, if any.
    """
    from services.voice_service import _PENDING, classify_reason, take
    try:
        q = take(payload.token, current_user.id)
    except LookupError as e:
        raise HTTPException(status_code=410, detail=str(e))
    answer = payload.answer.strip()
    if q["kind"] != "reason" and answer.lower() not in ("yes", "no"):
        _PENDING[payload.token] = q                    # still open: answer it properly
        raise HTTPException(status_code=422, detail="Answer yes or no.")
    yes = answer.lower() == "yes"

    if q["kind"] == "confirm":
        if not yes:
            return _said("cancelled", "Okay, cancelled. Say it again the way you meant it.")
        return await apply_command(q["result"], current_user, db)

    try:
        return await _answer(q, answer, yes, current_user, db)
    except HTTPException as e:
        return _said("failed", _conflict_reply(e.detail))


async def _answer(q: dict, answer: str, yes: bool, current_user: User, db: AsyncSession) -> dict:
    from services.voice_service import classify_reason
    if q["kind"] == "reason":
        reason = await classify_reason(answer)
        out = await api_reschedule_task(uuid.UUID(q["task_id"]), RescheduleRequest(reason=reason), db, current_user)
        why = {"new_task": "something else came up", "not_feeling": "not feeling like it", "unknown": "no clear reason"}[reason]
        pen = f" That counts as {out['penalty']:g} for {q['hour']}:00." if out["penalty"] else ""
        return _said("done", f"Got it ({why}). {q['title']} is back with the planner.{pen}", True,
                     _plan_question(current_user.id))

    if q["kind"] == "mistaken":
        out = await api_abandon_task(uuid.UUID(q["task_id"]), AbandonRequest(mistaken=yes), db, current_user)
        return _said("done", _abandoned(q["title"], out["reward"]), True)

    # plan: "Is there anything else I can handle for you?"
    if yes:
        return _said("done", "Sure, tell me what else.")
    return _said("done", await _plan_summary(current_user.id, db), True)


def _said(status: str, reply: str, applied: bool = False, question: dict | None = None) -> dict:
    return {"status": status, "applied": applied, "reply": reply, "question": question}


def _question(user_id, kind: str, text: str, options: list[tuple[str, str]], free_text: bool = False, **data) -> dict:
    from services.voice_service import ask
    return {"token": ask(user_id, kind, **data), "kind": kind, "text": text, "free_text": free_text,
            "options": [{"label": l, "value": v} for l, v in options]}


def _plan_question(user_id) -> dict:
    return _question(user_id, "plan", "Is there anything else I can handle for you?",
                     [("No, plan my tasks", "no"), ("Yes, something else", "yes")])


def _abandoned(title: str, reward) -> str:
    return f"Removed {title}." + (f" That counts as {reward:g} at its hour." if reward else " No penalty.")


def _conflict_reply(detail) -> str:
    if isinstance(detail, dict) and detail.get("conflicts"):
        busy = ", ".join(f"{c['title']} ({datetime.fromisoformat(str(c['start'])).astimezone(IST):%H:%M}–"
                         f"{datetime.fromisoformat(str(c['end'])).astimezone(IST):%H:%M})" for c in detail["conflicts"])
        return f"That time is taken by {busy}. Tell me another time."
    return str(detail)


async def _plan_summary(user_id, db: AsyncSession) -> str:
    """/PLAN: run the planner and say where things landed; flag what didn't fit."""
    res = await run_cpsat_schedule(user_id=user_id, db=db)
    first = {}
    for a in res["scheduled"]:
        first.setdefault(a["title"], a["start"])
    if not first and not res["warnings"]:
        return "Nothing to plan right now."
    msg = "Planned: " + "; ".join(f"{t} {datetime.fromisoformat(st_).astimezone(IST):%a %H:%M}"
                                  for t, st_ in sorted(first.items(), key=lambda kv: kv[1])) + "." if first else "Nothing could be placed."
    if res["warnings"] or res["dropped"]:
        left = ", ".join(res["dropped"]) or "some tasks"
        msg += f" Didn't fit before their deadline: {left}. Move one, change a deadline, or free up time."
    return msg


async def apply_command(cmd: dict, user: User, db: AsyncSession) -> dict:
    """Carry out a confirmed chat command through the intents.md endpoints."""
    intent, m = cmd["intent"], cmd.get("matched_task")
    try:
        if intent == "add_task":
            fixed = cmd.get("mode") == "fixed" and cmd.get("deadline")
            task = await add_task(TaskCreate(
                title=cmd["task_name"] or "New task",
                estimated_duration=cmd.get("duration_minutes") or 60,
                priority=cmd.get("priority_value") or 5,
                deadline=None if fixed else cmd.get("deadline"),
                fixed_start=cmd["deadline"] if fixed else None,
            ), user, db)
            if fixed:
                return _said("done", f"Added {task.title}, fixed at {task_start(cmd):%a %d %b %H:%M}.", True)
            return _said("done", f"Added {task.title} to plan.", True, _plan_question(user.id))

        task_id = uuid.UUID(m["id"])
        if intent == "complete_task":
            task = await resolve_task(task_id, user.id, TaskStatus.COMPLETED, db)
            return _said("done", f"Marked {task.title} as done. Nice work!", True)

        if intent == "delete_task":
            out = await api_abandon_task(task_id, AbandonRequest(), db, user)
            if out["needs_answer"]:
                return _said("question", out["question"], False, _question(
                    user.id, "mistaken", out["question"], [("Yes, by mistake", "yes"), ("No", "no")],
                    task_id=m["id"], title=m["title"]))
            return _said("done", _abandoned(m["title"], out["reward"]), True)

        if intent == "reschedule_task":
            mode = cmd.get("mode")
            if mode == "fixed":
                await api_reschedule_task(task_id, RescheduleRequest(new_start=cmd["deadline"]), db, user)
                return _said("done", f"Moved {m['title']} to {task_start(cmd):%a %d %b %H:%M}.", True)
            if mode == "deadline":
                await api_reschedule_task(task_id, RescheduleRequest(deadline=cmd["deadline"]), db, user)
                return _said("done", f"{m['title']} is now due {task_start(cmd):%a %d %b}. It goes back to the planner.",
                             True, _plan_question(user.id))
            slots = await active_slots(task_id, db)
            if not slots:
                return _said("failed", f"{m['title']} isn't scheduled yet, so there's nothing to move. Tell me a time instead.")
            text = "What is the reason for the reschedule?"
            return _said("question", text, False, _question(
                user.id, "reason", text,
                [("Something else came up", "new_task"), ("Don't feel like it", "not_feeling"), ("Rather not say", "unknown")],
                free_text=True, task_id=m["id"], title=m["title"],
                hour=slots[0].scheduled_start.astimezone(IST).hour))
    except HTTPException as e:
        return _said("failed", _conflict_reply(e.detail))
    except ValueError as e:
        return _said("failed", str(e))
    return _said("failed", "I can't do that one yet.")


def task_start(cmd: dict) -> datetime:
    return datetime.fromisoformat(cmd["deadline"]).astimezone(IST)


# ── Notifications (pull): the client polls for what is due ───────────────────

@app.get("/notifications", response_model=list[NotificationRead])
async def api_list_notifications(
    scope        : str = "due",
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """scope = due (open and due now) · upcoming (pending, later) · all."""
    from services.notification_service import SCOPES, list_notifications, sync_deadline_reminders
    if scope not in SCOPES:
        raise HTTPException(status_code=422, detail=f"scope must be one of {SCOPES}")
    from services.completion_service import sync_completion_checks
    await sync_deadline_reminders(current_user.id, db)   # reminders follow task edits / completions
    await sync_completion_checks(current_user.id, db)    # "did you finish?" + auto-stretch when unanswered
    return await list_notifications(current_user.id, db, scope)


@app.post("/notifications", status_code=201, response_model=NotificationRead)
async def api_create_notification(
    payload      : NotificationCreate,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    from services.notification_service import create_notification
    if payload.task_id and await get_task(payload.task_id, current_user.id, db) is None:
        raise HTTPException(status_code=404, detail="Task not found")
    return await create_notification(
        current_user.id, payload.title, db, body=payload.body, kind=payload.kind,
        task_id=payload.task_id, due_at=payload.due_at, actions=payload.actions,
    )


async def _own_notification(notification_id, user, db):
    from services.notification_service import get_notification
    n = await get_notification(notification_id, user.id, db)
    if n is None:
        raise HTTPException(status_code=404, detail="Notification not found")
    return n


@app.post("/notifications/{notification_id}/seen", response_model=NotificationRead)
async def api_seen_notification(
    notification_id : uuid.UUID,
    db              : AsyncSession = Depends(get_db),
    current_user    : User = Depends(get_current_user),
):
    from models.models import NotificationStatus
    from services.notification_service import set_status
    return await set_status(await _own_notification(notification_id, current_user, db), NotificationStatus.SEEN, db)


@app.post("/notifications/{notification_id}/dismiss", response_model=NotificationRead)
async def api_dismiss_notification(
    notification_id : uuid.UUID,
    db              : AsyncSession = Depends(get_db),
    current_user    : User = Depends(get_current_user),
):
    from models.models import NotificationStatus
    from services.notification_service import set_status
    return await set_status(await _own_notification(notification_id, current_user, db), NotificationStatus.DISMISSED, db)


@app.post("/notifications/{notification_id}/respond", response_model=NotificationRead)
async def api_respond_notification(
    notification_id : uuid.UUID,
    payload         : NotificationRespond,
    db              : AsyncSession = Depends(get_db),
    current_user    : User = Depends(get_current_user),
):
    from services.notification_service import respond
    try:
        return await respond(await _own_notification(notification_id, current_user, db), payload.action, db)
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))


# Runs the full CP-SAT scheduling pipeline: fits pending tasks into free slots, splits long tasks into sessions, scores with behavioral ML.
@app.post("/schedule/cpsat")
async def api_cpsat_schedule(
    payload      : CpsatRequest | None = None,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    """
    Full CP-SAT scheduling pipeline.
    Fits all pending tasks into free calendar slots,
    splits long tasks into sessions, scores with behavioral ML.
    """
    # The body is optional so "plan everything" stays a bare POST with no payload.
    task_ids = payload.task_ids if payload else None

    result = await run_cpsat_schedule(
        user_id    = current_user.id,
        db         = db,
        task_ids   = task_ids,
        not_before = payload.not_before if payload else None,
    )
    return result

# ── Voice ──────────────────────────────────────────────────────────────────────

# Interprets a spoken command (transcribed on the phone) without changing anything.
# The app shows the result for the user to confirm, then applies it through the
# ordinary task routes — so validation and task history stay in one place, and a
# misheard "delete" can never delete on its own.
@app.post("/voice/parse", response_model=VoiceParseResponse)
async def api_voice_parse(
    payload      : VoiceParseRequest,
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    now      = ist_now()
    # Rules first; a free LLM only when the rules are unsure (voice/llm_fallback.py).
    parsed, source = await parse_voice(payload.text, now)
    resolved = resolve(parsed, now)

    # Only open tasks are candidates: "mark gym as done" should not land on
    # last week's already-completed gym session.
    matches = []
    if parsed["intent"] in NEEDS_MATCH:
        open_tasks = [
            t for t in await list_tasks(current_user.id, db)
            if t.status not in RESOLVED_STATUSES
        ]
        matches = match_tasks(parsed["task_name"], open_tasks)

    day_items = []
    if parsed["intent"] == "show_tasks":
        day   = resolved.day or now.date()
        slots = await get_day_schedule(
            current_user.id, datetime.combine(day, clock_time(0), tzinfo=IST), db
        )
        day_items = [(s["title"], datetime.fromisoformat(s["start"])) for s in slots]

    reply = build_reply(
        parsed, resolved, now,
        matched_title = matches[0][0].title if matches else None,
        day_items     = day_items,
    )

    return VoiceParseResponse(
        intent           = parsed["intent"],
        raw_text         = parsed["raw_text"],
        task_name        = parsed["task_name"],
        duration_minutes = parsed["duration_minutes"],
        priority         = resolved.priority,
        deadline         = resolved.deadline,
        spoken_at        = resolved.spoken_at,
        day              = resolved.day,
        heard            = VoiceHeard(
            date     = parsed["date"],
            time     = parsed["time"],
            deadline = parsed["deadline"],
            priority = parsed["priority"],
        ),
        matches = [
            VoiceTaskMatch(task_id=task.id, title=task.title, score=round(s, 2))
            for task, s in matches
        ],
        reply  = reply,
        source = source,
    )

# Read-only: the two curves compute_slot_scores blends into CP-SAT's placement
# score. For the Pipeline tab — never used by scheduling itself.
@app.get("/schedule/cpsat/energy-curve")
async def api_energy_curve(
    db           : AsyncSession = Depends(get_db),
    current_user : User = Depends(get_current_user),
):
    from services.cpsat_bridge import (
        DEFAULT_ENERGY, ENERGY_REQUIREMENT, PERSONAL_ENERGY, RL_WEIGHT, load_energy_curve, sample_slot_policy,
    )

    policy = await sample_slot_policy(current_user.id, db)
    weekly = await load_energy_curve(current_user.id, db)
    names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    return {
        "static_energy"  : DEFAULT_ENERGY,
        "personal_energy": weekly[ist_now().weekday()],          # today's curve (80% today's weekday + 20% week)
        "weekly_energy"  : {names[d]: weekly[d] for d in range(7)},
        "personal_on"    : PERSONAL_ENERGY,
        "rl_bias"        : policy.bias(ENERGY_REQUIREMENT["medium"]),
        "rl_kappa"       : policy.kappa,
        "rl_weight"      : RL_WEIGHT,
    }


# Testing clock: every ist_now() in the app (task events, scheduler, ML hour
# features, RL decay) follows this. JWT expiry stays on real time.
#
# The offset is process-wide — it moves time for EVERY user — so these routes
# exist only when AURA_DEBUG=1 (local testing); otherwise they answer 404.
import os as _os


def _require_debug():
    if _os.getenv("AURA_DEBUG", "0") != "1":
        raise HTTPException(status_code=404, detail="Not Found")


def _clock_state():
    from core.tz import offset
    return {"now": ist_now(), "real_now": datetime.now(IST),
            "offset_seconds": offset().total_seconds(), "fake": offset().total_seconds() != 0}


@app.get("/debug/clock", dependencies=[Depends(_require_debug)])
async def api_get_clock(current_user: User = Depends(get_current_user)):
    return _clock_state()


# Body: {"target": "2026-11-20T09:00:00+05:30"} to jump, {"advance_minutes": 60}
# to step forward from the current fake time, or {} to go back to real time.
@app.post("/debug/clock", dependencies=[Depends(_require_debug)])
async def api_set_clock(
    target          : datetime | None = Body(None),
    advance_minutes : int | None = Body(None),
    current_user    : User = Depends(get_current_user),
):
    from datetime import timedelta
    from core.tz import set_now

    if advance_minutes is not None:
        set_now(ist_now() + timedelta(minutes=advance_minutes))
    elif target is not None:
        set_now(target if target.tzinfo else target.replace(tzinfo=IST))
    else:
        set_now(None)
    return _clock_state()


# Agent: free text -> structured command (intent, task_name, date, time, ...).
# Parse only for now; nothing is created or changed.
@app.post("/agent/parse")
async def api_agent_parse(
    text         : str = Body(..., embed=True),
    current_user : User = Depends(get_current_user),
):
    from agent.command_parser import parse_command
    return parse_command(text)


# Agent: parse the text, then carry out its intent through the same services the
# task/schedule endpoints use. category/energy aren't in the spoken command, so
# the caller picks them (used by add_task only).
@app.post("/agent/execute")
async def api_agent_execute(
    text               : str = Body(...),
    category           : TaskCategory = Body(TaskCategory.ADMIN),
    energy_requirement : EnergyLevel = Body(EnergyLevel.MEDIUM),
    db                 : AsyncSession = Depends(get_db),
    current_user       : User = Depends(get_current_user),
):
    from datetime import timedelta
    from agent.command_parser import parse_command
    from agent.executor import PRIORITY, resolve_when
    from models.models import ScheduledSlot
    from services.scheduler_service import book_slot

    p      = parse_command(text)
    intent = p["intent"]
    uid    = current_user.id
    now    = ist_now()

    def out(action, **extra):
        return {"parsed": p, "action": action, **extra}

    if intent == "unknown":
        raise HTTPException(status_code=422, detail="Could not understand the command")

    if intent == "show_tasks":
        tasks = await list_tasks(uid, db)
        return out(f"Listed {len(tasks)} tasks", tasks=[TaskRead.model_validate(t) for t in tasks])

    if not p["task_name"]:
        raise HTTPException(status_code=422, detail="No task name found in the command")

    # ── add_task ──
    if intent == "add_task":
        # A time → fixed-time task at that time. No time → deadline-based draft;
        # a bare date ("tomorrow") then means "by end of that day".
        start = resolve_when(p["date"], p["time"], now) if p["time"] else None
        day   = p["deadline"] or (None if start else p["date"])
        task = await add_task(TaskCreate(
            title              = p["task_name"],
            category           = category,
            energy_requirement = energy_requirement,
            estimated_duration = p["duration_minutes"] or 120,
            priority           = PRIORITY.get(p["priority"], 5),
            deadline           = resolve_when(day, None, now) if day else None,
            fixed_start        = start,
        ), current_user, db)
        action = (f"Scheduled '{task.title}' at {start:%a %d %b %I:%M %p}" if start
                  else f"Added '{task.title}' as a draft; Run scheduler will place it")
        return out(action, task=TaskRead.model_validate(task))

    # ── the rest act on an existing task, found by name ──
    name  = p["task_name"].lower()
    tasks = await list_tasks(uid, db)
    if intent != "delete_task":
        tasks = [t for t in tasks if t.status != TaskStatus.COMPLETED]
    exact   = [t for t in tasks if t.title.lower() == name]
    matches = exact or [t for t in tasks if name in t.title.lower() or t.title.lower() in name]
    if not matches:
        raise HTTPException(status_code=404, detail=f"No task matching '{p['task_name']}'")
    if len(matches) > 1:
        raise HTTPException(status_code=409, detail=f"'{p['task_name']}' matches several tasks: "
                                                    + ", ".join(t.title for t in matches))
    task = matches[0]

    try:
        if intent == "complete_task":
            task = await resolve_task(task.id, uid, TaskStatus.COMPLETED, db)
            return out(f"Marked '{task.title}' completed", task=TaskRead.model_validate(task))

        # delete -> /abandon, move -> /reschedule: same rules and follow-up questions as the chat panel.
        m = {"id": str(task.id), "title": task.title}
        if intent == "delete_task":
            r = await apply_command({"intent": "delete_task", "matched_task": m}, current_user, db)
        else:
            when = (resolve_when(p["date"], p["time"], now) if p["time"]
                    else resolve_when(p["date"], None, now) if p["date"] else None)
            r = await apply_command({"intent": "reschedule_task", "matched_task": m,
                                     "mode": "fixed" if p["time"] else "deadline" if p["date"] else "reason",
                                     "deadline": when.isoformat() if when else None}, current_user, db)
        return out(r["reply"], question=r["question"], status=r["status"])
    except ValueError as e:
        raise HTTPException(status_code=422, detail=str(e))
