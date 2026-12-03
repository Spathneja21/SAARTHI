"""
Personal energy curve + the per-hour slot score blend.

Pure Python, no DB: cpsat_bridge loads the events and calls these, and the
dashboard's Night Owl simulator calls the very same functions.

The curve starts as DEFAULT_ENERGY and is pulled toward what the user actually
does: a completed task is "had energy" (1.0) at the hour its slot sat in, an
abandoned one is "didn't" (0.0). Each result spreads to neighbouring hours with
a Gaussian kernel and fades by DECAY per day; DEFAULT_ENERGY counts as
PRIOR_DAYS days of evidence at every hour, so a few odd days don't swing it.
See docs/PERSONAL_ENERGY_PLAN.md.
"""
import math
import os

# Single source for the static curve (cpsat_bridge and scheduler_service import it).
DEFAULT_ENERGY = {
    0: 0.5, 1: 0.1, 2: 0.1, 3: 0.1, 4: 0.1, 5: 0.1,
    6: 0.4, 7: 0.5, 8: 0.7, 9: 0.9, 10: 1.0, 11: 0.9,
    12: 0.7, 13: 0.5, 14: 0.4, 15: 0.6, 16: 0.7, 17: 0.7,
    18: 0.6, 19: 0.5, 20: 0.4, 21: 0.3, 22: 0.2, 23: 0.1,
}
# What each task energy level needs from an hour (cpsat_bridge, scheduler_service).
ENERGY_REQUIREMENT = {
    "very_low": 0.2, "low": 0.4, "medium": 0.6,
    "high": 0.8,     "peak": 1.0,
}
PRIOR_DAYS = 3.0     # how many days of evidence DEFAULT_ENERGY is worth at each hour
KERNEL_SD  = 1.5     # hours; spreads one result onto neighbouring hours
DECAY      = 0.98    # per day, same as slot_bandit.DAILY_DISCOUNT

# PERSONAL_ENERGY=0 with RL_WEIGHT=0.15 (and HOUR_PRIOR_STD=0.25) is exactly the old scheduler.
PERSONAL_ENERGY = os.getenv("PERSONAL_ENERGY", "1") == "1"   # learned curve + one-sided match
RL_WEIGHT       = float(os.getenv("RL_WEIGHT", "0.35"))      # was a hard-coded 0.15


def personal_curve(events) -> dict[int, float]:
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


DAY_WEIGHT = 0.8   # next_phase item 3: a day's curve = 80% that weekday + 20% the whole week


def weekly_curves(events) -> dict[int, dict[int, float]]:
    """events = [(age_days, hour, outcome, weekday)] -> {weekday 0=Mon..6: {hour: E}}.

    week = personal_curve of every event; day d = personal_curve of the events that
    happened on weekday d (so a weekday with no history stays near DEFAULT_ENERGY);
    E_d(h) = 0.8 * day_d(h) + 0.2 * week(h).
    """
    week = personal_curve([(a, h, o) for a, h, o, _ in events])
    out = {}
    for d in range(7):
        day = personal_curve([(a, h, o) for a, h, o, wd in events if wd == d])
        out[d] = {h: round(DAY_WEIGHT * day[h] + (1 - DAY_WEIGHT) * week[h], 4) for h in range(24)}
    return out


def by_weekday(energy_curve) -> dict[int, dict[int, float]]:
    """Accept either one {hour: E} curve (same every day) or {weekday: {hour: E}}."""
    first = next(iter(energy_curve.values()))
    return energy_curve if isinstance(first, dict) else {d: energy_curve for d in range(7)}


def slot_score(slot_energy, task_energy, comp_prob, proc_risk, rl_bias,
               rl_weight=RL_WEIGHT, one_sided=PERSONAL_ENERGY):
    """The blend compute_slot_scores uses for one hour -> (energy_match, blended, score 0-100).

    rl_bias lies in [-1, 1] and the other three terms in [0, 1], so the blend
    spans [-w, 0.85 + w]. It is affinely remapped onto 0-100, never clipped:
    CP-SAT's quality variable has a 0 lower bound, so a negative score would make
    the hour infeasible, and clipping would erase the ordering between hours.
    """
    if one_sided:   # only too little energy is a mismatch; surplus is fine
        energy_match = 1.0 - max(0.0, task_energy - slot_energy)
    else:
        energy_match = 1.0 - abs(slot_energy - task_energy)
    blended = energy_match * 0.35 + comp_prob * 0.30 + (1 - proc_risk) * 0.20 + rl_bias * rl_weight
    normalized = (blended + rl_weight) / (0.85 + 2 * rl_weight)
    return energy_match, blended, int(max(0.0, min(1.0, normalized)) * 100)


if __name__ == "__main__":
    assert personal_curve([]) == DEFAULT_ENERGY
    night = personal_curve([(a, 22, 1.0) for a in range(30)])
    assert night[22] > 0.85 and night[10] == 1.0          # 22:00 rises, the morning is untouched
    assert personal_curve([(0, 10, 0.0)] * 30)[10] < 0.2  # repeated abandons pull an hour down
    # Old settings reproduce the old formula: medium task at 18:00, no models, no bias -> 73.
    assert slot_score(0.6, 0.6, 0.5, 0.0, 0.0, rl_weight=0.15, one_sided=False)[2] == 73
    assert slot_score(0.0, 1.0, 0.0, 1.0, -1.0)[2] == 0 and slot_score(1.0, 0.2, 1.0, 0.0, 1.0)[2] == 100
    # Weekly: 8 Thursdays (weekday 3) done at 20:00.
    wk = weekly_curves([(7 * i, 20, 1.0, 3) for i in range(8)])
    thu_only = personal_curve([(7 * i, 20, 1.0) for i in range(8)])
    assert wk[3][20] == round(0.8 * thu_only[20] + 0.2 * thu_only[20], 4)            # Thursday: day and week agree
    assert wk[4][20] == round(0.8 * DEFAULT_ENERGY[20] + 0.2 * thu_only[20], 4)      # Friday: only the 20% week share moves
    assert wk[3][20] > wk[4][20] > DEFAULT_ENERGY[20]
    assert weekly_curves([]) == {d: DEFAULT_ENERGY for d in range(7)}
    assert by_weekday(DEFAULT_ENERGY)[5] is DEFAULT_ENERGY and by_weekday(wk) is wk
    print("ok")
