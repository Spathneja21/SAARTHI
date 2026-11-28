## Intents

Intents are the subbranches/cases of the endpoints that are handled according to the rules defined for the cases.

**Status legend** — ✅ implemented · ⏳ part of the agent step (Gemini, not built yet)

**Rewards** go to the slot bandit (table `slot_preference_feedback`, one row per planned hour) and are written the moment the outcome happens (`score_outcome` in `services/task_service.py`). Only the hour the task was finally done or dropped in is judged; hours it was planned at earlier and then moved away from are removed.

**`moved`** is not a separate status. A task counts as moved when `reschedule_count > 0`, or when its time was chosen or moved by the user. It goes back to the planner as `draft` and becomes `scheduled` again, as the planner needs.

| Outcome | Planned by AURA, kept | Moved / time chosen by the user |
|---|---|---|
| Completed | +20 | +10 |
| Abandoned | -5 | -10 |

## 1. /ADD

`POST /tasks`

Intents
1. When Deadline of a task is given <br>
    How it should be handled - We are going to status it as `draft`. We will pass it into the `/plan` endpoint later.

    ✅ No `fixed_start` → saved as `draft`; `/schedule/cpsat` places it.

2. When a fixed time where task should be added is given <br>
    How it should be handled - We are going to check if any task is already scheduled at that slot or not <br>

    1. If yes - It should be handled by the /suggestion endpoint.
    2. If no - We are going to status it as `draft`. We will pass it into the `/plan` endpoint later.

    ✅ `fixed_start` given → checked against fixed commitments and booked task slots.
    1. Taken → `409` with the conflicts and `"next": "/suggestion"`. ⏳ `/suggestion` itself is part of the agent step.
    2. Free → **pinned**: booked at that time and statused `scheduled` (not `draft`). The planner never moves a pinned task, so the time the user chose is kept.

    **Learning from the user's choice:** the chosen hour is logged for the bandit and judged at the end — completed = **+10**, abandoned = **-10**.

## 2. /RESCHEDULE OR MOVE

`POST /tasks/{id}/reschedule` — send exactly one of `new_start`, `reason`, `deadline`.

Prerequisite - Task is already scheduled

Intents
1. To move the task to another fixed time <br>
    How it should be handled - It is going to behave like the second intent of the `/add` endpoint.

    ✅ `{"new_start": ...}` — same as /ADD intent 2: `409` + conflicts if taken (its own current slot doesn't count as a clash), otherwise pinned at the new time. No penalty. The new hour is judged on the outcome (+10 / -10).

2. To handle the task ourself <br>

    Question to be asked - What is the reason for the reschedule? <br>
    Categories for the answers (will be figured out by the LLM) -

    ✅ `{"reason": "new_task" | "not_feeling" | "unknown"}`. ⏳ Asking the question and sorting the answer into a reason is the LLM's job in the agent step.

    1. User has a new task come at that time and it needs to be moved. <br>
    How it should be handled - We are going to status it as `draft`. We will pass it into the `/plan` endpoint.

        ✅ `new_task` → slots freed, `draft`, no penalty, not counted as moved.

    2. User does not feel like doing it. <br>
    How it should be handled - We are going to put a panelty of -5 at that hour but also going to status it as `draft`. We will pass it into the `/plan` endpoint for the furthur tracking of the behavior (-10 or +10) and it will be statused as `moved`.

        ✅ `not_feeling` → **-5** at the booked hour, slots freed, `draft`, counted as moved (later +10 / -10).

    3. Reason Unknown. <br>
    How it should be handled - We are going to put a panelty of -2.5 at that hour but also going to status it as `draft`. We will pass it into the `/plan` endpoint for the furthur tracking of the behavior (-10 or +10) and it will be statused as `moved`.

        ✅ `unknown` → **-2.5** at the booked hour, slots freed, `draft`, counted as moved (later +10 / -10).

    Only a `scheduled` / `in_progress` / `paused` task with a booked slot can be rescheduled this way; otherwise `409`.

3. To modify the deadline of the task <br>
    How it should be handled - It comes under the move command (no reward or panelty) and we are going to status it as `draft`. We will pass it into the `/plan` endpoint.

    ✅ `{"deadline": ...}` → deadline updated, slots freed, `draft`, no reward or penalty.

## /ABANDON

`POST /tasks/{id}/abandon` — body `{"mistaken": true | false}` (optional).

**IT HAS THE POWER TO REMOVE BOTH SCHEDULED AND FIXED TASKS**

✅ Works on planned and pinned tasks, and frees their slots. Recurring fixed commitments (classes) are removed with `DELETE /schedule/commitments/{id}`.

Check the *DATABASE*. <br>
Is the time of scheduling and abandoning are greater than 15 minutes.
1. If yes - Handled according to intent 2.
2. If no - Handled according to intent 1.
<br>

✅ Measured from when the task was added (`created_at`).

Intents

1. Task is added mistakenly <br>
    How it should be handled - <br>
    Question to be asked - Is the task added mistakenly?
    1. If yes - Abandon the task without any panelty.
    2. If no - Handled according to intent 2.

    ✅ Within 15 minutes and no `mistaken` sent → returns `{"needs_answer": true, "question": "Was '<task>' added by mistake?"}`. Call again with:
    1. `true` → abandoned, no penalty, and nothing is learned from it.
    2. `false` → intent 2.

2. Task is abandoned after scheduling <br>
If task status is -
    1. `scheduled` - Give it a panelty of -5 and abandon the task
    2. `moved` - Give a panelty of -10 and abandon the task

    ✅ Not moved → **-5**, moved (or a time the user chose) → **-10**. A task that was never planned has no hour to judge, so it gets no penalty.

## /MODIFY

Intents

1. Stretch the working time block of the task <br>
    How it should be handled - This intent is based on the snooze button we are going to have when a task is almost over.

    Then we will check if there are tasks coming in between the stretched block-
    1. If no - Stretch the task by the time user gave in input. (30 minutes)
    2. If yes - We are going to handle it by the `/suggestion` endpoint.

    ✅ `services/completion_service.py`. When the task's last slot ends, a "Did you finish …?" notification comes with `done` / `snooze`. Snooze, or no answer for 10 min → +30 min, and everything movable is re-planned around it.
    1. Free → stretched by 30 min.
    2. A fixed block in the way → the stretch stops where that block starts and asks again. ⏳ Asking `/suggestion` comes with the agent step.

    **If the user does not give an answer in 2 hours and the task keeps stretching the task is going to stop and will be statused as `hold` and we are going to ask the user whenever he contact us the next time and ask for `/suggestion` about what to do with the task.**

    ✅ After 2 h with no answer (or when the user was away), the task stops stretching and goes on hold. Hold uses the existing `paused` status. The notification changes to "On hold: did you finish …?" and stays open, so it's asked again the next time. ⏳ Routing that answer through `/suggestion` comes with the agent step.

2. Modify the details of the task <br>
    How it should be handled - We are going to status it as `draft`. We will pass it into the `/plan` endpoint.

    ✅ `PATCH /tasks/{id}`. Changing duration, deadline, energy or category on a `scheduled` task → slots freed, `draft`. A title/description/priority change leaves the schedule alone, and a pinned task keeps its slot.

3. Modify the deadline of the task <br>
    How it should be handled - It will be handled under the intent 3 of the `/move` endpoint.

    ✅ `POST /tasks/{id}/reschedule` with `{"deadline": ...}`.

## /PLAN
**IT IS THE PLANNING BLOCK OF THE TASKS**

`POST /schedule/cpsat`

Prerequisites -
1. Every task that need to planned should be statused as `draft`.
2. EveryThere are no furthur inputs that need to be taken. <br>
For that we are going to need to ask a question to the user -
**Is there anything else i can handle for you?** <br>
    1. if yes - Take the inputs
    2. If no - Start the planning

    ⚠️ Prerequisite 1 is not enforced yet: each run also re-plans tasks that are already `scheduled` by the planner (pinned and in-progress tasks are left alone). This is why a re-plan reshuffles the day. Open decision.

    ⏳ The "anything else?" question is part of the agent step.

    Planning - We are going to use the run scheduler, cpsat, energy curves (the current algorithms we have to deal with the scheduling of tasks) and check - <br>
    Are all the tasks are placed before their deadline and there is no occupied block coming in the way -
    1. If yes - Leave it and status all as `scheduled`.
    2. If no - Flag the left task, Show the day's schedule by the `/showschedule` endpoint and finally ask for `/suggestion`.

    ✅ CP-SAT + energy curve + slot bandit. Deadline tasks are planned first, together; if any deadline is missed, it falls back to earliest-deadline-first. Tasks without a deadline then fill the gaps. The response has `phases` and `warnings`.
    1. Placed tasks → `scheduled`.
    2. Missed deadlines and unplaced tasks are flagged in `warnings`. ⏳ Showing the schedule and asking `/suggestion` comes with the agent step.

## /SUGGESTION

⏳ Not built yet — this is the agent step.

It is a Suggestor AI connected to the Gemini LLM whose work is to take inputs from the user whenever any conflicts or edge cases appear and updates the intents of the tasks.

It works like -
1. Loads the LLM model
2. Ask the user questions if required
3. Take the user input (voice or text)
4. Parse the sentences
5. Identify the intents and trigger the required endpoints.

Already available for it:
- Gemini key and speech-to-text (`/voice/audio`).
- The parser (`/voice/understand`) and confirm (`/voice/confirm`), which parse and confirm only for now.
- Normal chat.
- The endpoints above, for it to trigger.

**DRAWBACK** - It only consider the suggestions we are going to take from the user but donot give the possibilities for the best things we can do.

## /REMINDER

It is for the reminders.
Already integrated.

✅ `GET /notifications` (pull model) — deadline reminders 1 day / 3 h / 1 h before, plus user reminders (`POST /notifications`). Done → completes the task, snooze → +1 h.

## /COMPLETED

`POST /tasks/{id}/complete` (also the `done` button on a notification)

The `/completed` endpoint is used for rewards. <br>
If the task is completed -
1. Scheduled and completed will be given +20.
2. Moved and completed will be given +10.

✅ Written immediately, at the hour it was done in. A task whose time the user chose also gets +10.

## /CLEARALL

The `/clearall` endpoint is just to empty the database and clean the schedule.

✅ `DELETE /schedule/slots` — removes all slots and every unfinished task. Completed / abandoned / skipped tasks are kept, as they are the ML/RL training history.

## /SHOWSCHEDULE

The `/showschedule` endpoint is to show all the fixed tasks of the day and the scheduled tasks made by the planning.

✅ `GET /schedule/day?date=YYYY-MM-DD` — `booked_slots` (planned and pinned tasks), `fixed_commitments` (classes etc.), and `free_gaps`, which skip both.
