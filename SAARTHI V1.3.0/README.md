<div align="center">

# 🧭 S.A.A.R.T.H.I

### **S**mart **A**utomated **A**ssistant for **R**outine **T**ask **H**andling & **I**ntelligent scheduling

**A productivity system that decides _when_ your work happens — and asks how it went.**

Tell it what needs doing, by typing, tapping or speaking. A constraint solver fits the work into
the gaps your real life leaves behind, reminds you before deadlines, asks whether you finished,
stretches a task that runs long — and learns which hours *you* actually follow through on.

<br>

![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-async-009688?style=for-the-badge&logo=fastapi&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-16-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![OR-Tools](https://img.shields.io/badge/OR--Tools-CP--SAT-F9AB00?style=for-the-badge&logo=google&logoColor=white)

![Redis](https://img.shields.io/badge/Redis-7-DC382D?style=flat-square&logo=redis&logoColor=white)
![Celery](https://img.shields.io/badge/Celery-worker%20%2B%20beat-37814A?style=flat-square&logo=celery&logoColor=white)
![Firebase](https://img.shields.io/badge/Firebase-Auth-FFCA28?style=flat-square&logo=firebase&logoColor=black)
![XGBoost](https://img.shields.io/badge/XGBoost-completion-EB0C28?style=flat-square)
![LightGBM](https://img.shields.io/badge/LightGBM-procrastination-9ACD32?style=flat-square)
![Streamlit](https://img.shields.io/badge/Streamlit-dev%20console-FF4B4B?style=flat-square&logo=streamlit&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-compose-2496ED?style=flat-square&logo=docker&logoColor=white)

</div>

---

## 📖 The idea

Most planners are lists. You write down what to do, and deciding *when* is left to you — which is
the part people are worst at. SAARTHI inverts that.

Your immovable commitments (classes, labs) go in once as a weekly pattern. Everything else becomes
a unit of work with a duration, a deadline and an energy requirement. When you plan, an OR-Tools
CP-SAT solver treats the week as a constraint problem — **deadline work first**, everything else
into what's left — then a behavioural layer re-ranks the feasible placements using a circadian
energy curve *learned from your own history*, two gradient-boosted models, and a bandit that
explores the hours it's unsure about.

Then it watches. Reminders fire before each deadline. When a block's time runs out it asks "did you
finish?" — and if you snooze or say nothing, the box **stretches** and everything movable re-plans
around it. Every outcome becomes a reward. The next plan is a little more yours.

---

## 🗺️ The two halves

| | 📱 **Frontend** | ⚙️ **Backend** |
|---|---|---|
| **Folder** | [`app files/`](./app%20files/) | [`backend/`](./backend/) |
| **Stack** | Flutter · Provider · Firebase Auth | FastAPI · SQLAlchemy async · OR-Tools |
| **Owns** | Rendering, interaction, the ID token | Tasks, commitments, slots, scheduling, voice, notifications |
| **State** | `ChangeNotifier` stores; only name + onboarding flag on device | PostgreSQL — the single source of truth |
| **Does NOT** | schedule anything itself | ever see a password |
| **Deep dive** | [app README](./app%20files/README.md) | [backend README](./backend/README.md) · [PIPELINE.md](./backend/PIPELINE.md) |

> There is also a **Streamlit dev console** ([`backend/dashboard.py`](./backend/dashboard.py)) with
> six tabs — Merged Timetable, Daily Schedule, Fixed Timetable, **Pipeline**, **Agent** and
> **Energy Simulator** — for driving the backend without the phone.

---

## 🏛️ System architecture

```mermaid
flowchart LR
    subgraph Clients["📱 Clients"]
        direction TB
        UI["Flutter app<br/>features · stores · repositories"]
        DSH["Streamlit console<br/>dashboard.py"]
    end

    FB["🔥 Firebase Auth<br/>holds the credential"]

    subgraph Server["⚙️ AURA backend"]
        direction TB
        API["FastAPI · main.py"]
        DEP["get_current_user<br/>verifies the ID token"]

        subgraph Understanding["🎙️ understanding"]
            VOI["voice/<br/>rules → LLM fallback<br/>resolver · matcher · replies"]
            AGT["agent/<br/>command_parser · executor"]
        end

        subgraph Planning["🧩 planning"]
            BR["cpsat_bridge<br/>passes · scoring"]
            SAT["saarthi/<br/>CP-SAT solver"]
            MLX["ml/<br/>XGBoost · LightGBM<br/>bandit · energy curve"]
        end

        subgraph Following["🔔 following up"]
            NOT["notification_service<br/>deadline reminders"]
            CMP["completion_service<br/>checks + stretcher"]
        end

        API --> DEP
        DEP --> Understanding
        DEP --> Planning
        DEP --> Following
        BR --> SAT
        BR --> MLX
        CMP -. "re-plan" .-> BR
    end

    GEM["✨ Gemini / Groq<br/>speech-to-text<br/>+ parser fallback"]
    DB[("🐘 PostgreSQL")]
    RDS[("🧱 Redis")]
    CEL["⏰ Celery<br/>worker + beat"]

    UI -- "HTTPS · Bearer" --> API
    DSH -- "HTTP" --> API
    UI -. "sign in" .-> FB
    FB -. "ID token" .-> UI
    DEP -. "verify signature" .-> FB
    VOI -. "only when unsure" .-> GEM
    Planning <--> DB
    Following <--> DB
    Understanding <--> DB
    API --> RDS --> CEL --> DB

    style Clients fill:#1f6feb22,stroke:#1f6feb
    style Server fill:#2ea04322,stroke:#2ea043
    style Understanding fill:#8957e522
    style Planning fill:#1f6feb22
    style Following fill:#f9ab0022
```

---

## 🔄 User request lifecycle

### A · "Plan my day"

Every hop from the tap to the timeline redrawing.

```mermaid
sequenceDiagram
    autonumber
    actor U as 👤 User
    participant W as HomeScreen
    participant S as ScheduleSlotStore
    participant C as ApiClient
    participant F as 🔥 Firebase
    participant A as FastAPI
    participant G as get_current_user
    participant B as cpsat_bridge
    participant P as CP-SAT packer
    participant D as 🐘 PostgreSQL

    U->>W: taps "Plan my day"
    W->>S: planDay()
    S->>C: post("/schedule/cpsat")

    rect rgba(255,202,40,0.12)
        note over C,F: every request is authenticated
        C->>F: getIdToken()
        F-->>C: signed JWT
    end

    C->>A: POST /schedule/cpsat<br/>Authorization: Bearer …

    rect rgba(46,160,67,0.12)
        A->>G: Depends(get_current_user)
        G->>F: verify signature, expiry, audience
        F-->>G: claims { uid, email }
        G->>D: find or provision user row
        G-->>A: injected User
    end

    A->>B: run_cpsat_schedule(user_id)

    rect rgba(31,111,235,0.12)
        note over B,D: the planning run
        B->>D: load tasks, minus user-pinned ones
        B->>D: load commitments + other tasks' slots
        B->>D: rewarded feedback → fit posterior → draw θ
        B->>D: resolved tasks → weekly energy curves
        B->>B: split into deadline / no-deadline
        B->>P: pass 1 — deadline tasks together
        alt any deadline missed
            B->>P: retry earliest-deadline-first, locking as it goes
            B->>B: keep whichever missed fewer
        end
        B->>P: pass 2 — no-deadline tasks fill what's left
        P-->>B: merged Plan
        B->>D: write slots + feedback rows
        B->>D: transition tasks → scheduled
    end

    B-->>A: { scheduled, dropped, warnings, phases, task_trace }
    A-->>C: 200 JSON
    C-->>S: decoded slots
    S->>S: notifyListeners()
    W-->>U: timeline fills in 🎉
```

### B · Speaking a command

The newer path. Rules answer most sentences instantly; a model is consulted only when they admit
to guessing. **Nothing is created until the user confirms.**

```mermaid
sequenceDiagram
    autonumber
    actor U as 👤 User
    participant C as Client
    participant A as FastAPI
    participant V as voice_service
    participant R as rules parser
    participant L as LLM fallback
    participant X as resolver
    participant M as matcher
    participant D as 🐘 PostgreSQL

    alt spoke into the mic
        U->>C: recording
        C->>A: POST /voice/audio { audio_b64 }
        A->>V: transcribe() → Gemini STT
        V-->>A: transcript
    else typed it
        U->>C: "add DBMS assignment, due friday 3 pm"
        C->>A: POST /voice/understand { text }
    end

    A->>V: understand(text)
    V->>R: analyze(text)

    alt rules are confident
        R-->>V: intent + words
    else unknown verb, leftover words, Hinglish
        R-->>V: unsure
        V->>L: ask the model
        L-->>V: same word schema, or ISO date
    end

    V->>X: resolve words → IST datetimes, priority
    note right of X: "friday" needs to know<br/>what today is
    V->>M: which existing task is meant?
    M->>D: candidate titles
    M-->>V: ranked matches
    V->>V: build the spoken read-back
    V-->>A: reply + confirm card + token
    A-->>U: 🔊 "Adding DBMS assignment, due Friday at 3 PM"

    U->>A: POST /voice/confirm { token, yes }
    A->>D: apply through the same services as the REST routes
    note over A,D: may ask a follow-up:<br/>why move it? added by mistake?
```

### C · The follow-up loop

No background job. Both syncs run **at read time**, on every `GET /notifications`.

```mermaid
sequenceDiagram
    autonumber
    actor U as 👤 User
    participant A as FastAPI
    participant N as notification_service
    participant K as completion_service
    participant B as cpsat_bridge
    participant D as 🐘 PostgreSQL

    U->>A: GET /notifications?scope=due
    A->>N: sync_deadline_reminders()
    N->>D: reconcile rows against open tasks
    note right of N: 1 day · 3 h · 1 h before<br/>offsets already past collapse to one
    A->>K: sync_completion_checks()
    K->>D: last slot ended? → "Did you finish X?"
    A-->>U: due notifications

    alt taps "done"
        U->>A: POST /notifications/{id}/respond { done }
        A->>D: resolve_task → COMPLETED
    else taps "snooze", or says nothing for 10 min
        U-->>A: (silence)
        A->>K: stretch()
        K->>K: plan_stretch — +30 min, stopping at fixed time
        K->>D: extend the slot, or add a continuation after the class
        K->>D: task → IN_PROGRESS, so the planner won't move it
        K->>B: run_cpsat_schedule()
        B->>D: re-place everything movable around the longer box
        note right of K: after 2 h of silence<br/>it stops and holds (PAUSED)
    end
```

---

## 🧮 How the scheduler thinks

`POST /schedule/cpsat` → [`services/cpsat_bridge.py`](./backend/services/cpsat_bridge.py).

```mermaid
flowchart TD
    A["🕐 1 · Anchor the clock<br/>round up to a clean 5-min mark"]
    B["📋 2 · Load schedulable tasks<br/>draft · scheduled · postponed · partially_done<br/>minus anything the user pinned"]
    C["🔄 3 · Convert to solver tasks<br/>flexible when longer than 90 min"]
    D["🚫 4 · Build blocked time<br/>commitments projected per date + other tasks' slots"]
    E["🎲 5 · Draw the policy · load the curves<br/>one Thompson sample · 7 weekday energy curves"]
    F["✂️ 6 · Chunk + free windows<br/>split at the focus limit · invert blocked time"]
    G["📊 7 · Score every weekday-hour per task<br/>energy · XGBoost · LightGBM · bandit"]
    H["🧩 8 · Solve in passes<br/>deadline work first, the rest into what's left"]
    I["💾 9 · Persist<br/>slots · feedback rows · status transitions"]

    A --> B --> C --> D --> E --> F --> G --> H --> I

    style A fill:#1f6feb22
    style H fill:#f9ab0033
    style I fill:#2ea04322
```

### Deadline work is planned first

Rather than one solve over everything, the run goes in **passes** — each a full `Scheduler` +
`pack()` over a subset:

```mermaid
flowchart LR
    P1["🟦 Pass 1<br/><b>deadline tasks, together</b><br/>solved jointly"]
    Q{"any chunk<br/>dropped or late?"}
    FB["🟥 Fallback<br/><b>earliest deadline first</b><br/>one task at a time, each locking<br/>its chunks before the next"]
    PICK["keep whichever<br/>missed fewer<br/><i>ties → together</i>"]
    P2["⬜ Pass 2<br/><b>no-deadline tasks</b><br/>into the time that's left"]

    P1 --> Q
    Q -- no --> PICK
    Q -- "yes, and more than one task" --> FB --> PICK
    PICK --> P2

    style P1 fill:#1f6feb22
    style FB fill:#c2410c22
    style P2 fill:#8d99aa22
```

```
missed(plan) = Σ dropped chunks + Σ chunks ending past their deadline
```

A no-deadline task can therefore **never** take a slot or a place from one with a deadline. The
passes merge into one ordinary `Plan` — assignments sorted by start, statuses joined with `+`,
solve times summed — so saving and warnings work unchanged. The response adds a **`phases`** block
recording what was tried, the misses per strategy, and which one was used.

### The objective, inside each pass

```
maximise   10000 · Σ present        ← schedule it at all
            − 100 · Σ overrun        ← minus slots past the deadline
            −   5 · Σ displacement   ← minus how far today's blocks moved
            +  50 · Σ quality        ← plus behavioural fit of the chosen hour
```

Because `w_schedule ≫ w_overrun ≫ w_displace`, **"place it, even badly" always beats "drop it."**
Deadlines are *soft*: an over-committed week degrades into a late-but-complete plan instead of
returning nothing. Quality only chooses *where* among placements that are already feasible.

### Why two solve phases

<table>
<tr><td width="50%" valign="top">

**Phase 1** — core constraints only. No quality lookups, no element constraints. An easy search
that reliably reaches OPTIMAL fast and guarantees a fully-scheduled baseline.

</td><td width="50%" valign="top">

**Phase 2** — the full model, seeded with phase 1's answer via `add_hint`. Phase 2's constraints are
a superset, so the hint is always valid: CP-SAT accepts it instantly and spends its 3-second budget
*improving* quality rather than hunting for feasibility.

</td></tr>
</table>

> **The failure this avoids:** with one combined objective the search can be too hard to find even
> one feasible solution inside the budget — so everything is dropped, even when a complete schedule
> was trivially reachable.

---

## 🔋 Scoring an hour

Each task gets a 0–100 quality score for every **(weekday, hour)** — Thursday 17:00 is judged by
Thursday's curve, Friday 17:00 by Friday's. Four ingredients, in
[`ml/energy_curve.py`](./backend/ml/energy_curve.py):

```
energy_match = 1 − max(0, task_energy − E_d(h))        ← one-sided: only too little energy hurts
blended      = 0.35·energy_match + 0.30·completion_prob
             + 0.20·(1 − procrastination_risk) + w·rl_bias
score        = ⌊ 100 · (blended + w) / (0.85 + 2w) ⌋    w = RL_WEIGHT = 0.35
```

**One-sided matching** is deliberate: a peak-energy hour is never a *mismatch* for light admin work,
only a slightly wasteful one. Surplus energy is fine; a shortfall is what costs.

**Why the remap, not a clip.** `rl_bias` spans `[−1, 1]` while the other three span `[0, 1]`, so the
blend reaches `−w`. CP-SAT's quality variable is declared with a lower bound of 0 and bound by
`add_element`, which forces *equality* — a negative score wouldn't rank the hour low, it would make
that start time **infeasible**. Clipping at zero avoids that too, but collapses every negative hour
to the same 0 and erases the ordering, which is the entire signal. At `w = 0.35`, one unit of
`rl_bias` is worth **≈ 22.6 points** out of 100.

> `PERSONAL_ENERGY=0` with `RL_WEIGHT=0.15` reproduces the pre-adaptive scheduler exactly.

---

## 🧠 The three learners

```mermaid
flowchart LR
    P["🧩 CP-SAT suggests a slot"]
    L["📝 feedback row logged<br/>was_kept = true"]
    M["✋ user moves it?<br/>was_kept = false"]
    O["🏁 task resolves<br/>completed / abandoned"]
    R["🎁 reward<br/>+20 · +10 · −5 · −10"]
    T["🎲 bandit<br/>posterior → Thompson draw"]
    E["🔋 energy curve<br/>per weekday"]
    X["📈 XGBoost + LightGBM<br/>weekly retrain"]

    P --> L --> M --> O
    O --> R --> T
    O --> E
    O --> X
    T -- "rl_bias(h)" --> P
    E -- "E_d(h)" --> P
    X -- "probabilities" --> P

    style P fill:#1f6feb22
    style T fill:#8957e522
    style E fill:#c27a1222
    style X fill:#2ea04322
```

### 1 · Slot bandit — *which hours should I prefer?*

[`ml/slot_bandit.py`](./backend/ml/slot_bandit.py) · maths in
[`docs/SLOT_BANDIT_MATH.md`](./backend/docs/SLOT_BANDIT_MATH.md)

| Outcome | Kept AURA's slot | Moved it |
|---|---|---|
| ✅ **Completed** | `+20` | `+10` |
| ❌ **Abandoned** | `−5` | `−10` |

Bayesian linear regression over a **Fourier hour basis**, refitted from scratch every run:

- **17 features** — 9 context terms (intercept, weekend, category one-hot, energy) + 8 hour terms
  (two harmonics and their interaction with energy).
- **Harmonics, not 24 one-hot slots** — evidence at 10:00 informs 09:00 and 11:00, 23:00 and 00:00
  are neighbours, and a day's curve costs 4 parameters instead of 24.
- **Context terms are controls.** They soak up per-category and weekend base rates, so a category
  that's simply abandoned more doesn't teach the model that evenings are bad.
- **Thompson sampling** — one θ drawn per run, not the posterior mean, so uncertainty drives
  exploration and fades on its own as evidence arrives.
- **Time decay** `0.98 ^ days`, a ~50-day window, because chronotypes drift over a semester.

> A task that hasn't resolved keeps `reward = NULL` and is re-checked tomorrow. The query filters on
> NULL, so a row is never revisited — writing a guess early would freeze it in. A **stretch is not a
> move**: the row stays `was_kept = true`.

### 2 · Energy curve — *when do I actually have energy?*

[`ml/energy_curve.py`](./backend/ml/energy_curve.py) · design in
[`docs/PERSONAL_ENERGY_PLAN.md`](./backend/docs/PERSONAL_ENERGY_PLAN.md)

No longer a hardcoded table. A completed task is evidence of energy (`1.0`) at the hour its slot
sat in; an abandoned one is evidence against (`0.0`). Each result spreads to neighbouring hours
through a Gaussian kernel (`σ = 1.5 h`) and fades by `0.98` per day. `DEFAULT_ENERGY` counts as
**3 days of evidence at every hour**, so a few odd days can't swing it.

Then, per weekday:

```
E_d(h) = 0.8 · (that weekday's own history) + 0.2 · (the whole week)
```

A weekday with no history stays near the default while still feeling the week's pull. Built
straight from resolved tasks at request time — **no Celery needed**. User-pinned slots count too:
they're the clearest signal of when someone really works.

### 3 · The two classifiers

| Model | Predicts | Config | Cold start |
|---|---|---|---|
| **XGBoost** | completion probability | 100 trees, depth 4, lr 0.1 | `0.5` |
| **LightGBM** | procrastination risk | 200 trees, depth 5, 31 leaves, lr 0.05 | count-based heuristic |

Nine features from `tasks` ⋈ `task_events`: duration, priority, category, energy, the three
counters, hour and weekday. Retrained weekly, skipped under 10 resolved tasks.

---

## 🚦 Task state machine

```mermaid
stateDiagram-v2
    [*] --> draft
    draft --> scheduled : CP-SAT places it
    scheduled --> in_progress : Start, or first stretch
    in_progress --> paused : no answer for 2 h
    paused --> in_progress
    in_progress --> completed : done
    in_progress --> partially_done
    partially_done --> scheduled
    partially_done --> completed
    scheduled --> postponed : Postpone
    postponed --> scheduled
    scheduled --> skipped : Skip
    skipped --> scheduled
    scheduled --> abandoned
    in_progress --> abandoned
    abandoned --> draft
    completed --> [*]
```

Every transition writes a `task_events` row stamped with `hour_of_day` and `day_of_week`. **That
table is the training set** — the state machine isn't bookkeeping, it's data collection.

`resolve_task` walks the *shortest legal path* through `VALID_TRANSITIONS` (breadth-first), so
"mark done" works from any open state without the caller knowing the graph.

---

## 🔌 API surface

<details open>
<summary><b>🔔 Notifications</b> — pull-based, synced at read time</summary>

| Method | Route | Does |
|---|---|---|
| `GET` | `/notifications?scope=due\|upcoming\|all` | Syncs reminders **and** checks, then lists |
| `POST` | `/notifications` | Create a general "remind me" |
| `POST` | `/notifications/{id}/seen` · `/dismiss` | Status only |
| `POST` | `/notifications/{id}/respond` | `done` completes the task · `snooze` stretches or re-shows |

</details>

<details>
<summary><b>🎙️ Voice & agent</b></summary>

| Method | Route | Does |
|---|---|---|
| `POST` | `/voice/understand` | Typed text → command, times, matched task, reply, confirm token |
| `POST` | `/voice/audio` | Recording → Gemini STT → the same, plus the transcript |
| `POST` | `/voice/confirm` | Apply a confirmed command (or decline it) |
| `POST` | `/agent/parse` | Free text → structured command. Parse only, changes nothing |
| `POST` | `/agent/execute` | Parse, then carry out the intent through the normal services |

</details>

<details>
<summary><b>🧩 Scheduling</b></summary>

| Method | Route |
|---|---|
| `POST` | `/schedule/cpsat` — the full run; returns `phases` and `task_trace` |
| `GET` | `/schedule/cpsat/energy-curve` — this user's learned weekday curves |
| `GET` | `/schedule/day` · `/schedule/suggest/{task_id}` |
| `POST` | `/schedule/book` · `/schedule/preference/move` |
| `DELETE` | `/schedule/slots` |
| `GET` `POST` `DELETE` | `/schedule/commitments` |

</details>

<details>
<summary><b>✅ Tasks</b></summary>

| Method | Route |
|---|---|
| `POST` `GET` | `/tasks` |
| `GET` `PATCH` `DELETE` | `/tasks/{id}` |
| `POST` | `/tasks/{id}/complete` · `/postpone` · `/skip` · `/reschedule` · `/abandon` |
| `PATCH` | `/tasks/{id}/transition` |
| `GET` | `/tasks/{id}/history` |

</details>

<details>
<summary><b>📊 ML, analytics, nudges & debug</b></summary>

| Method | Route |
|---|---|
| `POST` | `/ml/train` · `/ml/train/procrastination` · `/ml/retrain` · `/ml/update-profiles` |
| `POST` | `/ml/predict` · `/ml/predict/procrastination` |
| `GET` | `/ml/task-status/{id}` |
| `POST` `GET` | `/analytics/profile/build` · `/analytics/profile` |
| `POST` | `/nudge/evaluate` |
| `GET` `POST` | `/debug/clock` — **the testing clock**: jump or advance time so reminders, checks and curves fire on demand |

</details>

---

## 🗄️ Data model

```mermaid
erDiagram
    users ||--o{ tasks : owns
    users ||--o{ fixed_commitments : owns
    users ||--o{ scheduled_slots : owns
    users ||--o{ notifications : receives
    users ||--o| user_behavior_profiles : has
    tasks ||--o{ task_events : logs
    tasks ||--o{ scheduled_slots : "placed into"
    tasks ||--o{ slot_preference_feedback : "judged by"
    tasks ||--o{ notifications : "reminds about"

    users {
        uuid id PK
        string email
        string timezone
    }
    tasks {
        uuid id PK
        string title
        enum category
        enum energy_requirement
        int estimated_duration
        int actual_duration
        datetime deadline
        enum status
        int procrastination_count
    }
    task_events {
        uuid id PK
        string event_type
        int hour_of_day
        int day_of_week
    }
    fixed_commitments {
        uuid id PK
        enum recurrence
        int weekday
        int start_minute
        int end_minute
    }
    scheduled_slots {
        uuid id PK
        datetime scheduled_start
        datetime scheduled_end
        bool is_active
        string created_by
    }
    slot_preference_feedback {
        uuid id PK
        datetime suggested_start
        bool was_kept
        float reward
        int hour_of_day
    }
    notifications {
        uuid id PK
        enum kind
        datetime due_at
        json actions
        enum status
        string ref
    }
    user_behavior_profiles {
        uuid user_id PK
        float completion_rate
        int peak_focus_hour_start
    }
```

Two things to know:

- **No SQL-level foreign keys.** Relationships are indexed UUID columns enforced in application code.
- **No Alembic.** Startup runs `Base.metadata.create_all`, which creates missing *tables* but never
  alters existing ones — so a new **column** needs a hand-written migration.

`scheduled_slots.created_by` carries real weight: a slot marked `"user"` **pins** its task, and
`run_cpsat_schedule` excludes it from planning entirely while leaving the slot as blocked time.

---

## ⏰ Background jobs

| Schedule (UTC) | Task | Does |
|---|---|---|
| Sun 02:00 | `retrain_models` | Retrain XGBoost + LightGBM |
| Daily 00:30 | `update_behavior_profiles` | Rebuild per-user aggregates |
| Daily 01:00 | `update_rl_rewards` | Score resolved feedback rows |

Celery over Redis. Each task builds its **own** engine and event loop, never the app's shared one.

> **Reminders, completion checks, the stretcher and the energy curves need no Celery** — they all
> run at request time from task statuses. Without a worker only the rewards and the weekly retrain
> stall, which leaves the bandit at its prior.

---

## 📂 Repository layout

```
SAARTHI V1.3.0/
│
├── 📱 app files/                    Flutter client
│   ├── lib/
│   │   ├── core/api/                ApiClient · ApiConfig · DTOs · IST time
│   │   ├── core/data/               repositories + ChangeNotifier stores
│   │   ├── core/services/           Firebase Auth wrapper
│   │   ├── shared/                  theme + animated widgets
│   │   └── features/                splash · auth · onboarding · home
│   └── docs/                        architecture · auth · control flow
│
└── ⚙️ backend/
    ├── main.py                      all routes
    ├── dashboard.py                 Streamlit dev console, 6 tabs
    ├── core/                        auth · database · deps · firebase · tz (testing clock)
    ├── models/ schemas/             ORM + Pydantic
    │
    ├── saarthi/                     ⭐ pure solver — no DB, no ML, no FastAPI
    │   ├── config.py                grid · horizon · objective weights
    │   ├── calendar_.py             blocked time → free windows
    │   ├── chunker.py               split at focus limit + breaks
    │   ├── packer.py                ⭐ CP-SAT model, two-phase solve
    │   └── degradation.py           chunk results → human warnings
    │
    ├── services/
    │   ├── cpsat_bridge.py          ⭐ DB ↔ solver, passes, scoring
    │   ├── notification_service.py  deadline reminders, pull delivery
    │   ├── completion_service.py    "did you finish?" + the stretcher
    │   ├── voice_service.py         transcribe → understand → confirm
    │   ├── task_service.py          state machine
    │   ├── scheduler_service.py     greedy single-task suggestions
    │   └── analytics_service.py     behaviour profiles
    │
    ├── voice/                       🎙️ rules parser · matcher · resolver
    │   ├── command_parser.py        749 lines of rules, no ML
    │   ├── llm_fallback.py          any OpenAI-compatible endpoint, only when unsure
    │   ├── resolver.py              "friday 3 pm" → IST datetime
    │   ├── matcher.py               spoken name → task id, ranked
    │   └── eval_cases.jsonl         the regression set
    │
    ├── agent/                       typed-command path + flan-t5 / whisper / TTS
    ├── ml/                          XGBoost · LightGBM · bandit · energy curve · simulator
    ├── workers/                     Celery app + scheduled tasks
    └── docs/                        SLOT_BANDIT_MATH · PERSONAL_ENERGY_PLAN · RL_INTEGRATION_PLAN
```

> `saarthi/` is deliberately **pure** — no database, no ML, no FastAPI imports — so it can be tested
> without Postgres and driven by an offline simulator. `cpsat_bridge.py` is the only seam.

---

## 🚀 Getting started

### Backend

```bash
cd backend
cp .env.example .env                 # DATABASE_URL, REDIS_URL, FIREBASE_CREDENTIALS_PATH
# drop your Firebase service-account key at secrets/firebase-service-account.json
docker compose up -d --build
curl localhost:8000/                 # → {"message":"AURA is alive"}
```

Five containers: `aura_postgres`, `aura_redis`, `aura_api`, `aura_worker`, `aura_beat`.
Interactive docs at **http://localhost:8000/docs**.

### Dev console

```bash
pip install streamlit plotly pandas  # not in requirements.txt
streamlit run dashboard.py
```

### Frontend

```bash
cd "app files"
flutter pub get
flutter run
```

**The base URL differs per platform** — `localhost` means something different on every target, and
getting it wrong is the commonest cause of a silent connection failure:

| Target | Base URL |
|---|---|
| Android emulator | `http://10.0.2.2:8000` |
| iOS Simulator · desktop · web | `http://localhost:8000` |
| Physical device | your machine's LAN IP |

```bash
flutter run --dart-define=AURA_API_BASE_URL=http://192.168.1.7:8000
```

---

## ⚙️ Configuration

**Solver** — [`backend/saarthi/config.py`](./backend/saarthi/config.py):

| Setting | Default | Meaning |
|---|---|---|
| `grid_minutes` · `horizon_days` | `15` · `7` | One slot · how far ahead |
| `day_start_hour` · `day_end_hour` | `8` · `23` | Schedulable window |
| `default_break_minutes` · `break_ratio` · `max_break_minutes` | `10` · `0.15` · `30` | Break after each chunk |
| `elastic_buffer_ratio` | `0.08` | Slack absorbing small overruns |
| `orphan_chunk_threshold` | `0.25` | Fold a tiny trailing chunk back |
| `w_schedule` · `w_overrun` · `w_displace` · `w_slot_quality` | `10000` · `100` · `5` · `50` | Objective weights |
| `solver_time_limit_s` · `solver_workers` | `3.0` · `4` | Per-phase budget |

**Environment:**

| Variable | Default | Effect |
|---|---|---|
| `PERSONAL_ENERGY` | `1` | Learned weekday curves + one-sided matching. `0` = the static table |
| `RL_WEIGHT` | `0.35` | Weight of the learned hour bias in the blend |
| `RL_KAPPA` | `1.0` | Scales the bandit draw. `0` = kill switch |
| `GEMINI_API_KEY` | — | Speech-to-text for `/voice/audio` |
| `VOICE_LLM_BASE_URL` · `_API_KEY` · `_MODEL` | — | Parser fallback: Groq, Gemini or local Ollama |

**Timing constants** — reminders at **1 day / 3 h / 1 h**; stretch **+30 min**; auto-stretch after
**10 min** of silence, stopping after **2 h**; completion checks only for slots that ended within
**6 h**.

---

## 🧪 Tests

```bash
cd backend && python -m pytest test_*.py -v
```

Several modules also self-test under `python -m module`:

```bash
python -m ml.energy_curve              # curve maths + weekly blend
python -m services.notification_service # deadline offset rules
python -m services.completion_service   # plan_stretch against fixed time
python scripts/eval_voice.py            # the voice parser against eval_cases.jsonl
```

---

## 🚧 Not built yet

<table>
<tr><td valign="top" width="50%">

**Frontend**
- Push notifications — the backend serves them by pull; nothing subscribes
- Voice UI — the three `/voice` endpoints have no client
- Task editing, drag-to-move, manual booking — all wired and tested, no UI
- Google Sign-In (email/password only)

</td><td valign="top" width="50%">

**Backend**
- Per-user timezones — hardcoded IST
- Alembic migrations
- `agent/transformer_parser.py` (flan-t5), `whisper_service`, `tts_service` exist but aren't wired
- `peak_focus_hour` is computed and exposed, but no scheduling code reads it
- Streamlit/plotly missing from `requirements.txt`

</td></tr>
</table>

---

<div align="center">

**Dig deeper** → [Pipeline, line by line](./backend/PIPELINE.md) ·
[Slot bandit maths](./backend/docs/SLOT_BANDIT_MATH.md) ·
[Personal energy plan](./backend/docs/PERSONAL_ENERGY_PLAN.md) ·
[RL design](./backend/docs/RL_INTEGRATION_PLAN.md) ·
[Intents](./backend/intents.md)

<sub>SAARTHI V1.3.0 · Flutter + FastAPI + OR-Tools CP-SAT</sub>

</div>
