from datetime import date, datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, EmailStr, Field, model_validator

from models.models import (
    CommitmentRecurrence, EnergyLevel, NotificationKind, NotificationStatus,
    TaskCategory, TaskStatus,
)


class RegisterRequest(BaseModel):
    email: EmailStr
    username: str
    password: str
    full_name: str | None = None


class LoginRequest(BaseModel):
    email: EmailStr
    password: str


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"


class UserRead(BaseModel):
    id: UUID
    email: str
    username: str
    full_name: str | None
    timezone: str

    model_config = {"from_attributes": True}


# ── Tasks ──────────────────────────────────────────────────────────────────────

# `priority` is validated 1-10 to accommodate rows already in the database (the
# column default is 5), while the Flutter app sends 1-5. Note that priority feeds
# the ML feature vectors and is echoed in responses, but does NOT influence CP-SAT
# scheduling — the solver ranks slots by energy match, deadline urgency and the
# model's predictions, never by priority.
class TaskCreate(BaseModel):
    title: str = Field(min_length=1, max_length=500)
    # Defaults when the caller doesn't say: admin, medium energy, 2 hours, priority 5.
    category: TaskCategory = TaskCategory.ADMIN
    energy_requirement: EnergyLevel = EnergyLevel.MEDIUM
    estimated_duration: int = Field(default=120, gt=0, le=1440, description="Minutes.")
    priority: int = Field(default=5, ge=1, le=10)
    deadline: datetime | None = None
    description: str | None = None
    # Set = "do it at this time" (pinned, status scheduled, CP-SAT never moves it).
    # Unset = deadline-based (draft, placed later by CP-SAT).
    fixed_start: datetime | None = None


# Every field optional: PATCH semantics, where an omitted field is left untouched.
# `None` is therefore ambiguous for nullable columns, so callers cannot clear a
# deadline through this route — an explicit endpoint would be needed for that.
class TaskUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=500)
    category: TaskCategory | None = None
    energy_requirement: EnergyLevel | None = None
    estimated_duration: int | None = Field(default=None, gt=0, le=1440)
    priority: int | None = Field(default=None, ge=1, le=10)
    deadline: datetime | None = None
    description: str | None = None


class TaskRead(BaseModel):
    id: UUID
    title: str
    description: str | None
    category: TaskCategory
    energy_requirement: EnergyLevel
    estimated_duration: int
    actual_duration: int | None
    priority: int
    deadline: datetime | None
    status: TaskStatus
    procrastination_count: int
    reschedule_count: int
    skip_count: int
    created_at: datetime
    updated_at: datetime
    started_at: datetime | None
    completed_at: datetime | None
    # True while the task has an active calendar slot. The app's Unplanned list
    # keys on this rather than on status — see models.Task.has_active_slot.
    has_active_slot: bool = False

    model_config = {"from_attributes": True}


class TransitionRequest(BaseModel):
    to_status: TaskStatus
    reason: str | None = None


# intents.md /reschedule: send exactly one of the three.
class RescheduleRequest(BaseModel):
    new_start: datetime | None = Field(default=None, description="Move to this fixed time (pinned).")
    reason: Literal["new_task", "not_feeling", "unknown"] | None = Field(
        default=None, description="Let the planner pick a new time; why it's being moved.")
    deadline: datetime | None = Field(default=None, description="New deadline; re-planned, no penalty.")

    @model_validator(mode="after")
    def _one(self) -> "RescheduleRequest":
        if sum(v is not None for v in (self.new_start, self.reason, self.deadline)) != 1:
            raise ValueError("send exactly one of new_start, reason, deadline")
        return self


class AbandonRequest(BaseModel):
    mistaken: bool | None = Field(default=None, description=
        "Answer to 'added by mistake?' (only asked within 15 minutes of adding the task).")


# ── Scheduling ─────────────────────────────────────────────────────────────────

class BookSlotRequest(BaseModel):
    task_id: UUID
    slot_start: datetime
    slot_end: datetime


class MoveSlotRequest(BaseModel):
    slot_id: UUID
    new_start: datetime
    new_end: datetime


class CpsatRequest(BaseModel):
    # Omit or send null to schedule every pending task the user has.
    task_ids: list[UUID] | None = None
    # Place nothing before this (Postpone: after the current block; Skip:
    # tomorrow). Only meaningful together with task_ids.
    not_before: datetime | None = None


# ── Nudge ──────────────────────────────────────────────────────────────────────

class NudgeRequest(BaseModel):
    heart_rate: int = Field(ge=0, le=250)
    hrv_ms: float = Field(ge=0)
    app_switches: int = Field(default=0, ge=0)
    screen_time_hours: float = Field(default=0.0, ge=0)
    minutes_since_break: int = Field(default=0, ge=0)


# ── Fixed commitments ──────────────────────────────────────────────────────────

# Times are minutes from midnight, matching the Flutter client's
# `ScheduleEntry.startMinutes`. 1440 is allowed as an end value so a commitment
# can run to midnight.
class FixedCommitmentCreate(BaseModel):
    title: str = Field(min_length=1, max_length=200)
    recurrence: CommitmentRecurrence = CommitmentRecurrence.WEEKLY
    weekday: int | None = Field(default=None, ge=0, le=6,
                                description="0=Monday..6=Sunday. Weekly only.")
    specific_date: date | None = Field(default=None,
                                       description="One-time commitments only.")
    start_minute: int = Field(ge=0, le=1439)
    end_minute: int = Field(ge=1, le=1440)

    @model_validator(mode="after")
    def _check_shape(self) -> "FixedCommitmentCreate":
        if self.end_minute <= self.start_minute:
            raise ValueError("end_minute must be after start_minute")

        # Enforced here rather than in the database so the error names the field.
        # A weekly row without a weekday, or a one-time row without a date, would
        # silently match no day at all and block nothing.
        if self.recurrence == CommitmentRecurrence.WEEKLY and self.weekday is None:
            raise ValueError("weekday is required when recurrence is 'weekly'")
        if self.recurrence == CommitmentRecurrence.ONE_TIME and self.specific_date is None:
            raise ValueError("specific_date is required when recurrence is 'one_time'")
        return self


class FixedCommitmentRead(BaseModel):
    id: UUID
    title: str
    recurrence: CommitmentRecurrence
    weekday: int | None
    specific_date: date | None
    start_minute: int
    end_minute: int
    is_active: bool
    created_at: datetime

    model_config = {"from_attributes": True}

# ── Voice ──────────────────────────────────────────────────────────────────────

VoiceIntent = Literal[
    "add_task", "delete_task", "complete_task", "show_tasks", "reschedule_task", "unknown",
]


class VoiceParseRequest(BaseModel):
    # Already transcribed: speech-to-text runs on the phone.
    text: str = Field(min_length=1, max_length=500)


# The words as spoken, so the app can show "you said: friday 3 PM" beside the
# date it was resolved to — the user checks the interpretation, not just the result.
class VoiceHeard(BaseModel):
    date: str | None
    time: str | None
    deadline: str | None
    priority: str | None


class VoiceTaskMatch(BaseModel):
    task_id: UUID
    title: str
    score: float


class VoiceParseResponse(BaseModel):
    intent: VoiceIntent
    raw_text: str
    task_name: str | None
    duration_minutes: int | None
    priority: int | None          # already on the app's 1-5 scale
    deadline: datetime | None     # IST; what goes into the task
    spoken_at: datetime | None    # a start the user named that is *not* the deadline
    day: date | None              # the day "show my tasks for <day>" asked about
    heard: VoiceHeard
    matches: list[VoiceTaskMatch] # best first; empty unless the intent names a task
    reply: str                    # for the phone to read aloud
    source: Literal["rules", "llm"] = "rules"   # which parser produced this; for debugging
# ── Notifications ──────────────────────────────────────────────────────────────

class NotificationCreate(BaseModel):
    title: str = Field(min_length=1, max_length=200)
    body: str | None = None
    kind: NotificationKind = NotificationKind.REMINDER
    task_id: UUID | None = None
    due_at: datetime | None = Field(default=None, description="Omit = due now.")
    actions: list[str] = Field(default_factory=list, max_length=4,
                               description='Answer buttons, e.g. ["done", "not_yet"].')


class NotificationRead(BaseModel):
    id: UUID
    task_id: UUID | None
    kind: NotificationKind
    title: str
    body: str | None
    due_at: datetime
    actions: list[str]
    status: NotificationStatus
    response: str | None
    responded_at: datetime | None
    created_at: datetime

    model_config = {"from_attributes": True}


class NotificationRespond(BaseModel):
    action: str = Field(min_length=1, max_length=50)


# ── Voice / text input (chat panel) ────────────────────────────────────────────

class ChatTurn(BaseModel):
    role: str = Field(pattern="^(user|assistant)$")
    text: str = Field(max_length=2000)


class VoiceTextRequest(BaseModel):
    text: str = Field(min_length=1, max_length=500)
    history: list[ChatTurn] = Field(default_factory=list, max_length=40,
                                    description="Earlier chat turns, oldest first (context for normal chat).")


class VoiceAudioRequest(BaseModel):
    audio_b64: str = Field(min_length=1, description="The recording, base64-encoded.")
    mime_type: str = Field(default="audio/wav", pattern=r"^audio/[a-z0-9.+-]+$")
    history: list[ChatTurn] = Field(default_factory=list, max_length=40)


class VoiceConfirmRequest(BaseModel):
    token: str = Field(min_length=1, max_length=64)
    answer: str = Field(min_length=1, max_length=300, description="yes / no, or free text for a reason question.")
