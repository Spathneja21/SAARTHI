import uuid
from datetime import date, datetime, timezone
from core.tz import IST, now as ist_now
from sqlalchemy import String, Boolean, Date, DateTime, Integer, Float, Text, JSON, Enum as SAEnum, exists
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import DeclarativeBase, Mapped, column_property, mapped_column
from sqlalchemy.types import TypeDecorator
import enum


class ISTDateTime(TypeDecorator):
    """timestamptz that always reads back as IST.

    asyncpg decodes timestamptz to UTC-aware datetimes no matter what the
    session timezone is, so without this the write path emits +05:30 while
    the read path emits +00:00 — same instant, but every API response and
    .hour lookup downstream silently disagrees with the rest of the app.
    """
    impl = DateTime(timezone=True)
    cache_ok = True

    def process_result_value(self, value, dialect):
        return value.astimezone(IST) if value is not None else None


class Base(DeclarativeBase):
    pass


# ── Enums ──────────────────────────────────────────────────────────────────────

class TaskStatus(str, enum.Enum):
    DRAFT          = "draft"
    SCHEDULED      = "scheduled"
    IN_PROGRESS    = "in_progress"
    PAUSED         = "paused"
    COMPLETED      = "completed"
    PARTIALLY_DONE = "partially_done"
    POSTPONED      = "postponed"
    SKIPPED        = "skipped"
    ABANDONED      = "abandoned"


class TaskCategory(str, enum.Enum):
    DEEP_WORK = "deep_work"
    ADMIN     = "admin"
    LEARNING  = "learning"
    MEETING   = "meeting"
    PERSONAL  = "personal"
    HEALTH    = "health"


class EnergyLevel(str, enum.Enum):
    VERY_LOW = "very_low"
    LOW      = "low"
    MEDIUM   = "medium"
    HIGH     = "high"
    PEAK     = "peak"


# ── User ───────────────────────────────────────────────────────────────────────

class User(Base):
    __tablename__ = "users"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    email: Mapped[str] = mapped_column(String(320), unique=True, nullable=False, index=True)
    username: Mapped[str] = mapped_column(String(50), unique=True, nullable=False, index=True)
    # Null for accounts that authenticate through Firebase — they have no local password.
    hashed_password: Mapped[str | None] = mapped_column(String(128), nullable=True)
    # Firebase Auth's stable user id. The join key between a Firebase account and its
    # local rows; null only for legacy accounts created via /register.
    firebase_uid: Mapped[str | None] = mapped_column(
        String(128), unique=True, nullable=True, index=True
    )
    full_name: Mapped[str | None] = mapped_column(String(200))
    timezone: Mapped[str] = mapped_column(String(50), default="Asia/Kolkata")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(
        ISTDateTime, default=lambda: ist_now()
    )


# ── Task ───────────────────────────────────────────────────────────────────────

class Task(Base):
    __tablename__ = "tasks"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    title: Mapped[str] = mapped_column(String(500), nullable=False)
    description: Mapped[str | None] = mapped_column(Text)
    category: Mapped[TaskCategory] = mapped_column(
        SAEnum(TaskCategory), nullable=False, default=TaskCategory.DEEP_WORK
    )
    energy_requirement: Mapped[EnergyLevel] = mapped_column(
        SAEnum(EnergyLevel), nullable=False, default=EnergyLevel.MEDIUM
    )
    estimated_duration: Mapped[int] = mapped_column(Integer, nullable=False)  # minutes
    actual_duration: Mapped[int | None] = mapped_column(Integer)
    priority: Mapped[int] = mapped_column(Integer, nullable=False, default=5)
    deadline: Mapped[datetime | None] = mapped_column(ISTDateTime)

    # State machine
    status: Mapped[TaskStatus] = mapped_column(
        SAEnum(TaskStatus), nullable=False, default=TaskStatus.DRAFT
    )
    procrastination_count: Mapped[int] = mapped_column(Integer, default=0)
    reschedule_count: Mapped[int] = mapped_column(Integer, default=0)
    skip_count: Mapped[int] = mapped_column(Integer, default=0)

    # Timestamps
    created_at: Mapped[datetime] = mapped_column(
        ISTDateTime, default=lambda: ist_now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        ISTDateTime, default=lambda: ist_now()
    )
    started_at: Mapped[datetime | None] = mapped_column(ISTDateTime)
    completed_at: Mapped[datetime | None] = mapped_column(ISTDateTime)


class TaskEvent(Base):
    __tablename__ = "task_events"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    task_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    event_type: Mapped[str] = mapped_column(String(50), nullable=False)
    from_status: Mapped[str | None] = mapped_column(String(50))
    to_status: Mapped[str | None] = mapped_column(String(50))
    reason: Mapped[str | None] = mapped_column(Text)

    # ML signals — captured at the moment of the event
    hour_of_day: Mapped[int | None] = mapped_column(Integer)
    day_of_week: Mapped[int | None] = mapped_column(Integer)
    stress_score: Mapped[int | None] = mapped_column(Integer)

    occurred_at: Mapped[datetime] = mapped_column(
        ISTDateTime,
        default=lambda: ist_now(),
    )

class StressLog(Base):
    __tablename__ = "stress_logs"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    heart_rate: Mapped[int] = mapped_column(Integer, nullable=False)
    hrv_ms: Mapped[float] = mapped_column(Float, nullable=False)
    app_switches: Mapped[int] = mapped_column(Integer, default=0)
    screen_time_hours: Mapped[float] = mapped_column(Float, default=0.0)
    minutes_since_break: Mapped[int] = mapped_column(Integer, default=0)

    # Computed
    stress_score: Mapped[int] = mapped_column(Integer, nullable=False)
    stress_level: Mapped[str] = mapped_column(String(20), nullable=False)
    nudge_type: Mapped[str] = mapped_column(String(30), nullable=False)

    hour_of_day: Mapped[int | None] = mapped_column(Integer)
    day_of_week: Mapped[int | None] = mapped_column(Integer)
    recorded_at: Mapped[datetime] = mapped_column(
        ISTDateTime,
        default=lambda: ist_now(),
    )


class UserBehaviorProfile(Base):
    __tablename__ = "user_behavior_profiles"

    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True
    )
    # Completion patterns
    total_tasks_created: Mapped[int] = mapped_column(Integer, default=0)
    total_tasks_completed: Mapped[int] = mapped_column(Integer, default=0)
    total_tasks_abandoned: Mapped[int] = mapped_column(Integer, default=0)
    completion_rate: Mapped[float] = mapped_column(Float, default=0.0)

    # Time accuracy
    avg_estimation_error_minutes: Mapped[float] = mapped_column(Float, default=0.0)
    # positive = underestimated, negative = overestimated

    # Procrastination signals
    avg_procrastination_count: Mapped[float] = mapped_column(Float, default=0.0)
    avg_reschedule_count: Mapped[float] = mapped_column(Float, default=0.0)
    avg_skip_count: Mapped[float] = mapped_column(Float, default=0.0)

    # Peak focus hours (learned from completions)
    peak_focus_hour_start: Mapped[int | None] = mapped_column(Integer)
    peak_focus_hour_end: Mapped[int | None] = mapped_column(Integer)

    # Most procrastinated category
    most_procrastinated_category: Mapped[str | None] = mapped_column(String(50))

    # Timestamps
    last_updated: Mapped[datetime] = mapped_column(
        ISTDateTime,
        default=lambda: ist_now(),
    )


class SlotPreferenceFeedback(Base):
    __tablename__ = "slot_preference_feedback"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), nullable=False)
    task_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), nullable=False)

    # What AURA suggested
    suggested_start   : Mapped[datetime] = mapped_column(ISTDateTime)
    suggested_score   : Mapped[float]    = mapped_column(Float)

    # What user chose (if they moved it)
    user_chosen_start : Mapped[datetime | None] = mapped_column(ISTDateTime)

    # Outcome
    was_completed     : Mapped[bool | None] = mapped_column(Boolean)
    was_kept          : Mapped[bool]        = mapped_column(Boolean, default=True)

    # RL reward signal
    reward            : Mapped[float | None] = mapped_column(Float)

    hour_of_day       : Mapped[int]          = mapped_column(Integer)
    day_of_week       : Mapped[int]          = mapped_column(Integer)
    created_at        : Mapped[datetime]     = mapped_column(ISTDateTime)

class ScheduledSlot(Base):
    __tablename__ = "scheduled_slots"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    task_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    scheduled_start: Mapped[datetime] = mapped_column(
        ISTDateTime, nullable=False
    )
    scheduled_end: Mapped[datetime] = mapped_column(
        ISTDateTime, nullable=False
    )
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_by: Mapped[str] = mapped_column(
        String(20), default="ai"
    )  # "ai" or "user"

    # What the planner thought of this placement, kept so the app can explain it
    # after a reload. Null for hand-booked slots and for rows planned before these
    # columns existed.
    behavioral_score: Mapped[float | None] = mapped_column(Float)       # 0-100
    completion_prob: Mapped[float | None] = mapped_column(Float)        # 0-1
    procrastination_risk: Mapped[float | None] = mapped_column(Float)   # 0-1
    created_at: Mapped[datetime] = mapped_column(
        ISTDateTime,
        default=lambda: ist_now(),
    )


# ── Fixed commitments ──────────────────────────────────────────────────────────

class CommitmentRecurrence(str, enum.Enum):
    ONE_TIME = "one_time"
    DAILY    = "daily"
    WEEKLY   = "weekly"


class FixedCommitment(Base):
    """A recurring block of unavailable time, owned by one user.

    Replaces the global `saarthi/fixed_tasks.json`, which applied a single
    hardcoded university timetable to every account. CP-SAT treats these as
    immovable, so they define the gaps that tasks get scheduled into.

    Times are stored as minutes from midnight rather than as timestamps, because
    a recurring commitment has no single date — it is a wall-clock pattern that
    gets projected onto concrete days. This also matches the Flutter client's
    `ScheduleEntry.startMinutes`, so no conversion is needed on either side.
    """

    __tablename__ = "fixed_commitments"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), nullable=False, index=True
    )
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    recurrence: Mapped[CommitmentRecurrence] = mapped_column(
        SAEnum(CommitmentRecurrence), nullable=False,
        default=CommitmentRecurrence.WEEKLY,
    )
    # Set only when recurrence is WEEKLY. 0=Monday .. 6=Sunday, matching
    # datetime.weekday() so no remapping is needed when projecting onto dates.
    weekday: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # Set only when recurrence is ONE_TIME.
    specific_date: Mapped[date | None] = mapped_column(Date, nullable=True)

    start_minute: Mapped[int] = mapped_column(Integer, nullable=False)
    end_minute: Mapped[int] = mapped_column(Integer, nullable=False)

    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime] = mapped_column(
        ISTDateTime, default=lambda: ist_now()
    )


# ── Derived columns ────────────────────────────────────────────────────────────

# Whether the task currently holds a place on the calendar. Status cannot answer
# this: planning moves a task to SCHEDULED, but clearing the schedule deletes its
# slots and the state machine has no way back to DRAFT. Without this the app lost
# such tasks from its Unplanned list while the planner still picked them up.
# Evaluated inside the same SELECT that loads the task, so it is never stale on read.
Task.has_active_slot = column_property(
    exists()
    .where(ScheduledSlot.task_id == Task.id, ScheduledSlot.is_active == True)  # noqa: E712
    .correlate_except(ScheduledSlot)
)
# ── Notifications ──────────────────────────────────────────────────────────────

class NotificationKind(str, enum.Enum):
    DEADLINE_REMINDER = "deadline_reminder"   # produced by the reminder planner (next_phase 1a)
    REMINDER          = "reminder"            # general "remind me to …" (next_phase 1b)
    COMPLETION_CHECK  = "completion_check"    # "did you finish X?" (next_phase 5)
    SYSTEM            = "system"


class NotificationStatus(str, enum.Enum):
    PENDING   = "pending"     # created; shown once due_at <= now()
    SEEN      = "seen"        # the user has looked at it
    ANSWERED  = "answered"    # one of its actions was chosen
    DISMISSED = "dismissed"


class Notification(Base):
    """One message for one user, delivered by pull: the client asks
    GET /notifications for whatever is due. "Due" is computed at read time
    (due_at <= core.tz.now()), so no background job is needed and the testing
    clock makes notifications fire."""

    __tablename__ = "notifications"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), nullable=False, index=True)
    task_id: Mapped[uuid.UUID | None] = mapped_column(UUID(as_uuid=True), nullable=True, index=True)
    kind: Mapped[NotificationKind] = mapped_column(
        SAEnum(NotificationKind), nullable=False, default=NotificationKind.REMINDER
    )
    title: Mapped[str] = mapped_column(String(200), nullable=False)
    body: Mapped[str | None] = mapped_column(Text, nullable=True)
    due_at: Mapped[datetime] = mapped_column(ISTDateTime, nullable=False, index=True)
    # Buttons the user can answer with, e.g. ["done", "not_yet"]. Empty = plain message.
    actions: Mapped[list[str]] = mapped_column(JSON, nullable=False, default=list)
    status: Mapped[NotificationStatus] = mapped_column(
        SAEnum(NotificationStatus), nullable=False, default=NotificationStatus.PENDING
    )
    response: Mapped[str | None] = mapped_column(String(50), nullable=True)
    responded_at: Mapped[datetime | None] = mapped_column(ISTDateTime, nullable=True)
    # Stable key for generated rows, e.g. "deadline-1d", so re-syncing updates the
    # same row instead of adding a copy. NULL for hand-made notifications.
    ref: Mapped[str | None] = mapped_column(String(40), nullable=True)
    created_at: Mapped[datetime] = mapped_column(ISTDateTime, default=lambda: ist_now())
