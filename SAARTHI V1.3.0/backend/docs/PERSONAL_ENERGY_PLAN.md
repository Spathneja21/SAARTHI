# Personal energy curve and a stronger rl_bias: code changes

> **Status: implemented 2026-11-25.** Differences from the plan below: `slot_score` (the per-hour blend) also lives in `ml/energy_curve.py` so the dashboard simulator shares it; `fit_posterior` takes an optional `prior=` so the simulator can vary the hour prior; `_behavioral_score` (the saved suggestion score, not used by CP-SAT) keeps the static curve. The dashboard has an **Energy Simulator** tab (`ml/user_sim.py`) for any peak hour.

**Goal.** If a user keeps completing tasks at 22:00, their energy curve should rise at 22:00, and the scheduler should start placing tasks there. Today it never does.

**Evidence.** The Night Owl Simulator (claude.ai/artifact/UqvyyatCMb5sjz7NAfG63x) runs the real scoring maths day by day. At day 30, medium task:

| Scenario | Current code | Proposed |
|---|---|---|
| A: every task done at 22:00 (+20) | E(22) stays 0.20, score at 22:00 = 62, best hour 15:00 | E(22) = 0.91, score 73, best hour 21:00 |
| B: scheduler picks; user abandons anything not near 22:00 | 0 of 30 days placed at 21–23 | 23 of 30 |
| C: scheduler picks; user moves it to 22:00 and completes | 0 of 30 | 22 of 30 |

---

## 1. Why the current code can't learn a night owl

1. **The energy curve is hard-coded.** `DEFAULT_ENERGY` has E(22) = 0.2 and never changes. It is duplicated in `services/cpsat_bridge.py:62` and `services/scheduler_service.py:17`. No per-user energy curve exists anywhere. `GET /schedule/cpsat/energy-curve` only returns the static curve plus rl_bias for display.
2. **Energy has the largest weight and rl_bias the smallest.** In `compute_slot_scores` the weights are 0.35 for energy match and 0.15 for rl_bias. For a medium task, 18:00 leads 22:00 by about 12 points, which needs an rl_bias lead of about 0.93 to overcome. For a peak task it needs about 1.9, out of a possible 2.0.
3. **Repeating one hour barely moves rl_bias.** With `HOUR_PRIOR_STD = 0.25`, the intercept and category weights take about 94% of the credit for repeated successes. rl_bias at that hour can't go above 0.059 (see `SLOT_BANDIT_MATH.md` §11.9).
4. **Two-sided energy match punishes surplus energy.** `1 − |E − task|` treats E = 0.9 as a worse fit for a medium task (0.6) than E = 0.6. Even if E(22) did rise, 22:00 would get *worse* for medium tasks.
5. **The bandit only sees scheduler-placed slots,** and it records the hour CP-SAT chose. A task the user moved to 22:00 and completed gives +10 to the original hour, not to 22:00.

---

## 2. Changes

### 2.1 New `ml/energy_curve.py`: the personal curve and the one shared `DEFAULT_ENERGY`

The pure maths lives here, with no DB access, so it can be tested on its own. It's the same estimator the simulator uses:

$$
E_u(h) = \frac{n_0\,E_0(h) + \sum_k w_k\,K(h, h_k)\,o_k}{n_0 + \sum_k w_k\,K(h, h_k)},
\qquad K = e^{-d^2/(2\cdot 1.5^2)},\quad w_k = 0.98^{\text{age}_k}
$$

- $E_0$ is `DEFAULT_ENERGY`. It counts as $n_0 = 3$ days of evidence at every hour.
- $o_k = 1$ for a completed task and $0$ for an abandoned one, at hour $h_k$.
- $d$ is the circular distance in hours, so 23:00 and 01:00 are 2 hours apart.

```python
import math

# Single source for the static curve; cpsat_bridge and scheduler_service import it.
DEFAULT_ENERGY = {
    0: 0.5, 1: 0.1, 2: 0.1, 3: 0.1, 4: 0.1, 5: 0.1, 6: 0.4, 7: 0.5, 8: 0.7, 9: 0.9, 10: 1.0, 11: 0.9,
    12: 0.7, 13: 0.5, 14: 0.4, 15: 0.6, 16: 0.7, 17: 0.7,
    18: 0.6, 19: 0.5, 20: 0.4, 21: 0.3, 22: 0.2, 23: 0.1,
}
PRIOR_DAYS = 3.0     # how many days of evidence DEFAULT_ENERGY is worth at each hour
KERNEL_SD  = 1.5     # hours; spreads one result onto neighbouring hours
DECAY      = 0.98    # per day, same as slot_bandit.DAILY_DISCOUNT


def personal_curve(events: list[tuple[float, int, float]]) -> dict[int, float]:
    """events = [(age_days, hour, outcome)], outcome 1.0 completed / 0.0 abandoned."""
    curve = {}
    for h in range(24):
        num, den = PRIOR_DAYS * DEFAULT_ENERGY[h], PRIOR_DAYS
        for age, hk, o in events:
            d = min(abs(h - hk), 24 - abs(h - hk))
            w = DECAY ** age * math.exp(-d * d / (2 * KERNEL_SD ** 2))
            num, den = num + w * o, den + w
        curve[h] = round(num / den, 4)
    return curve


if __name__ == "__main__":
    assert personal_curve([]) == {h: round(v, 4) for h, v in DEFAULT_ENERGY.items()}
    night = personal_curve([(a, 22, 1.0) for a in range(30)])
    assert night[22] > 0.85 and night[10] == 1.0          # 22:00 rises, the morning is untouched
    assert personal_curve([(0, 10, 0.0)] * 30)[10] < 0.2  # repeated abandons pull an hour down
    print("ok")
```

Note: `DEFAULT_ENERGY` gains `0: 0.5`. Today hour 0 is missing and every caller falls back to `.get(h, 0.5)`, so the behaviour is unchanged.

### 2.2 `services/cpsat_bridge.py`: load the user's events

The curve is computed from data already in the database, so there's **no new table and no Celery dependency**. The source is tasks in `COMPLETED` or `ABANDONED`, joined with their active `ScheduledSlot`:

- **Hour:** `scheduled_start.hour` of the active slot. Slots stay active after complete or abandon; only delete and replan deactivate them. If the user moved the task, the slot already sits at the new time, so scenario C credits 22:00 correctly.
- **Age:** days since `completed_at` (or `updated_at` for abandoned tasks), measured from `ist_now()` so the testing clock works.
- **Scope:** both scheduler-placed and user-pinned (`created_by="user"`) slots. A pinned task the user really did at 22:00 is the clearest evidence of when they work.
- **Window:** the last 90 days. At 0.98 per day, older rows weigh less than 0.17.

```python
async def load_energy_curve(user_id: UUID, db: AsyncSession) -> dict[int, float]:
    if not PERSONAL_ENERGY:
        return DEFAULT_ENERGY
    now = ist_now()
    rows = (await db.execute(
        select(AURATask.status, AURATask.completed_at, AURATask.updated_at, ScheduledSlot.scheduled_start)
        .join(ScheduledSlot, (ScheduledSlot.task_id == AURATask.id) & (ScheduledSlot.is_active == True))
        .where(AURATask.user_id == user_id,
               AURATask.status.in_([TaskStatus.COMPLETED, TaskStatus.ABANDONED]),
               AURATask.updated_at >= now - timedelta(days=90))
    )).all()
    events = [((now - (done or upd)).total_seconds() / 86400,
               start.hour,
               1.0 if status == TaskStatus.COMPLETED else 0.0)
              for status, done, upd, start in rows]
    return personal_curve(events)
```

A task split into chunks has several active slots. Each chunk counts as one event, which matches the user working at each of those hours.

### 2.3 `services/cpsat_bridge.py`: `compute_slot_scores`

The function takes a new argument and changes three things:

```diff
+RL_WEIGHT        = float(os.getenv("RL_WEIGHT", "0.35"))      # was a hard-coded 0.15
+PERSONAL_ENERGY  = os.getenv("PERSONAL_ENERGY", "1") == "1"   # 0 = old behaviour, for A/B
-DEFAULT_ENERGY = { ... }
+from ml.energy_curve import DEFAULT_ENERGY, personal_curve

 def compute_slot_scores(
     saarthi_task_id, aura_task, free_windows, user_preference_bias,
+    energy_curve: dict[int, float],
     grid_minutes=15, now=None,
 ):
-    BLEND_MIN, BLEND_MAX = -0.15, 1.00
+    BLEND_MIN, BLEND_MAX = -RL_WEIGHT, 0.85 + RL_WEIGHT
     for h in range(24):
-        slot_energy  = DEFAULT_ENERGY.get(h, 0.5)
-        energy_match = 1.0 - abs(slot_energy - task_energy)
+        slot_energy  = energy_curve[h]
+        if PERSONAL_ENERGY:   # only too little energy is a mismatch
+            energy_match = 1.0 - max(0.0, task_energy - slot_energy)
+        else:
+            energy_match = 1.0 - abs(slot_energy - task_energy)
         blended = (
             energy_match  * 0.35 +
             comp_prob     * 0.30 +
             (1-proc_risk) * 0.20 +
-            rl_bias       * 0.15
+            rl_bias       * RL_WEIGHT
         )
```

- **The remap stays exact.** The blend still spans `[−w, 0.85 + w]`, so CP-SAT's quality variable never goes negative (see the existing comment on `BLEND_MIN`).
- **Each unit of rl_bias is now worth more:** $100w/(0.85+2w)$ points, which is 13.0 today and **22.6** at w = 0.35.
- **Add the slot energy to `breakdown[h]`** (`"slot_energy": slot_energy`) so the Pipeline tab can show which curve was used.

### 2.4 `services/cpsat_bridge.py`: `run_cpsat_schedule`

Load the curve once per run, next to the policy draw, and pass it to each task:

```diff
     slot_policy = await sample_slot_policy(user_id, db)
+    energy_curve = await load_energy_curve(user_id, db)
 ...
         scores, breakdown = compute_slot_scores(
             ...
+            energy_curve=energy_curve,
             grid_minutes=config.grid_minutes,
```

The other `DEFAULT_ENERGY.get(hour, 0.5)` at `cpsat_bridge.py:255` (the single-slot scorer) should take the curve the same way, or import it from `ml.energy_curve`.

### 2.5 `ml/slot_bandit.py`: let the hour curve take more credit

```diff
-HOUR_PRIOR_STD    = 0.25
+HOUR_PRIOR_STD    = float(os.getenv("HOUR_PRIOR_STD", "0.6"))
```

| | 0.25 (now) | 0.6 (proposed) |
|---|---|---|
| Ceiling for repeating one hour, $2s_h^2/(2+2s_h^2)$ | 0.059 | **0.265** |
| Cold-start std of rl_bias (medium) | 0.354 | **0.85**, clipped to ±1 |
| Cold-start swing in score points (×22.6 at w = 0.35) | ±4.6 | about **±19** |

**Trade-off:** early plans explore much harder, and a new user's first week will look more random. If that feels too noisy, 0.4–0.5 is a middle ground, with a ceiling of about 0.14–0.2. The personal energy curve does most of the work anyway: in the simulator, scenario A reached E(22) = 0.91 from the energy curve alone.

Tests and docs that change with it:
- `test_slot_bandit.py:139` asserts the cold-start std is 0.354. Change it to compute `math.sqrt(2) * HOUR_PRIOR_STD`.
- `SLOT_BANDIT_MATH.md`: the numbers in §6.2, §7, §9.1, §11 and §12 assume 0.25 and 0.15. Add a note at the top, or regenerate the examples.

### 2.6 `services/scheduler_service.py`: remove the duplicate

```diff
-DEFAULT_ENERGY = { ... }
+from ml.energy_curve import DEFAULT_ENERGY
```

`suggest_slots` (`GET /schedule/suggest/{task_id}`) keeps the static curve for now. Passing the personal curve there can come with the `/suggestion` endpoint work.

### 2.7 `main.py`: expose the curve

```diff
 @app.get("/schedule/cpsat/energy-curve")
 ...
+    from services.cpsat_bridge import load_energy_curve
     return {
         "static_energy"  : DEFAULT_ENERGY,
+        "personal_energy": await load_energy_curve(current_user.id, db),
         "rl_bias"        : policy.bias(ENERGY_REQUIREMENT["medium"]),
         "rl_kappa"       : policy.kappa,
+        "rl_weight"      : RL_WEIGHT,
     }
```

### 2.8 `dashboard.py`: show it

In the Pipeline tab, the energy-curve chart (fed by the call at `dashboard.py:364`) gets a third line, `personal_energy`, drawn next to `static_energy`. It needs no other changes.

---

## 3. What does *not* change

- **The database schema.** No new table or column, so there's no migration. That matters because there's no Alembic and `create_all` doesn't alter existing tables.
- **The bandit's reward rules** (`update_rl_rewards`: +20 / +10 / −5 / −10) and what it learns from. It still credits the hour CP-SAT chose, which is correct for judging the scheduler's choices. The *energy curve* is what learns where the user actually worked.
- **Fixed commitments and the CP-SAT packer.**

## 4. Switches for comparing old and new

| Env var | Default | Old behaviour |
|---|---|---|
| `PERSONAL_ENERGY` | `1` | `0` (static curve and two-sided match) |
| `RL_WEIGHT` | `0.35` | `0.15` |
| `HOUR_PRIOR_STD` | `0.6` | `0.25` |
| `RL_KAPPA` (existing) | `1.0` | `0` turns rl_bias off entirely |

Set all three new variables to their old values and you get exactly today's scheduler. The simulator's "Use current code settings" button does the same thing.

## 5. Checks

1. `python -m ml.energy_curve` runs the self-check in §2.1.
2. Update `test_slot_bandit.py:139` and run it.
3. **Live check with the testing clock:**
   1. Create a medium task pinned at 22:00 and complete it.
   2. Advance the clock by one day (`POST /debug/clock {"advance_minutes": 1440}`) and repeat for about 7 days.
   3. Call `GET /schedule/cpsat/energy-curve`. `personal_energy["22"]` should be about 0.6 or higher.
   4. Run the scheduler on a new draft task. Its 22:00 score in the Pipeline trace should be at or near the top.

## 6. Open decisions

- **Where abandons count.** This plan uses the hour of the active slot. If users often abandon *because* the slot was bad, that's the right hour. If they abandon for other reasons, it adds noise. An alternative is to count abandons at half weight.
- **Kernel width (1.5 h) and prior strength (3 days).** These are educated guesses, just like the bandit's constants. A narrower kernel gives sharper peaks but needs more data.
- **Peak-energy tasks at night.** Once E(22) is high, the one-sided match lets peak tasks go there too. That's intended for a night owl, but it can be checked in the simulator by setting task energy to peak.
- **When to apply it.** Days with few completions: n₀ = 3 keeps the curve close to `DEFAULT_ENERGY` until a pattern repeats over several days.

## 7. Files touched

| File | Change |
|---|---|
| `ml/energy_curve.py` | **new**: `DEFAULT_ENERGY` (single copy), `personal_curve`, self-check |
| `services/cpsat_bridge.py` | `load_energy_curve`; `RL_WEIGHT` / `PERSONAL_ENERGY`; `compute_slot_scores` signature, match and remap; pass the curve in `run_cpsat_schedule` |
| `ml/slot_bandit.py` | `HOUR_PRIOR_STD` from env, default 0.6 |
| `services/scheduler_service.py` | import `DEFAULT_ENERGY` instead of its own copy |
| `main.py` | `/schedule/cpsat/energy-curve` returns `personal_energy` and `rl_weight` |
| `dashboard.py` | Pipeline chart draws `personal_energy` |
| `test_slot_bandit.py` | cold-start std assertion follows `HOUR_PRIOR_STD` |
| `docs/SLOT_BANDIT_MATH.md` | note that its examples use the old 0.25 / 0.15 |
