"""
Energy-profile simulator: a user whose best hour is `peak`, played day by day
through the backend's own maths (fit_posterior + one Thompson draw,
personal_curve, slot_score). Used by the dashboard's "Energy Simulator" tab.

No DB, no solver: one task per day, free calendar 08:00-23:00, no trained
XGBoost/LightGBM (completion_prob 0.5, procrastination_risk 0), weekdays only,
admin task. "Near the peak" means within one hour of it.
"""
from datetime import datetime, timedelta

import numpy as np

from ml.energy_curve import DEFAULT_ENERGY, personal_curve, slot_score
from ml.slot_bandit import HOUR_TERMS, Observation, _hour_terms, fit_posterior, prior_var

SCENARIOS = {
    "repeat":  "A · Every task lands at the peak hour and is completed (+20)",
    "abandon": "B · Scheduler picks; user abandons anything not near the peak (−5)",
    "move":    "C · Scheduler picks; user moves it to the peak and completes (+10)",
}
WINDOW = range(8, 24)        # start hours CP-SAT may choose
T0     = datetime(2026, 1, 5, 23, 0)


def near(h, peak):
    return abs(h - peak) <= 1


def simulate(scenario, peak, task_energy, rl_weight, hour_std, personal, one_sided, seed, days=60):
    """-> list of days+1 dicts: energy curve, mean/sd/drawn bias, chosen hour, reward."""
    rng, prior = np.random.default_rng(seed), prior_var(hour_std)
    phis = [_hour_terms(h, task_energy) for h in range(24)]
    obs, events, out = [], [], []
    for d in range(days + 1):
        now  = T0 + timedelta(days=d)
        post = fit_posterior(obs, now=now, prior=prior)
        cov  = np.linalg.inv(post.precision)[HOUR_TERMS, HOUR_TERMS]
        draw = post.sample(rng)[HOUR_TERMS]
        curve = personal_curve([(d - k, h, o) for k, h, o in events]) if personal else DEFAULT_ENERGY
        mean  = [float(np.clip(p @ post.mean[HOUR_TERMS], -1, 1)) for p in phis]
        sd    = [float(np.sqrt(p @ cov @ p)) for p in phis]
        drawn = [float(np.clip(p @ draw, -1, 1)) for p in phis]

        def score(h):
            return slot_score(curve.get(h, 0.5), task_energy, 0.5, 0.0, drawn[h], rl_weight, one_sided)[2]
        pick = max(WINDOW, key=lambda h: (score(h), -h))   # ties -> earliest hour

        if scenario == "repeat":
            pick, reward, ev = peak, 20, (peak, 1.0)
        elif near(pick, peak):
            reward, ev = 20, (pick, 1.0)
        elif scenario == "abandon":
            reward, ev = -5, (pick, 0.0)
        else:   # moved to the peak: the bandit row keeps CP-SAT's hour, the energy curve sees the peak
            reward, ev = 10, (peak, 1.0)

        out.append({"curve": dict(curve), "mean": mean, "sd": sd, "draw": drawn, "pick": pick, "reward": reward})
        obs.append(Observation(task_id=d, run_at=now, hour=pick, weekday=2, category="admin",
                               energy=task_energy, reward=reward))
        events.append((d, *ev))
    return out


if __name__ == "__main__":
    def hits(run, peak):
        return sum(near(x["pick"], peak) for x in run[:30])
    old = simulate("abandon", 22, 0.6, 0.15, 0.25, False, False, seed=7)
    new = simulate("abandon", 22, 0.6, 0.35, 0.6, True, True, seed=7)
    assert hits(old, 22) == 0          # old scoring never tries the night
    assert hits(new, 22) >= 10         # new scoring finds it
    rep = simulate("repeat", 22, 0.6, 0.35, 0.6, True, True, seed=7)
    assert rep[0]["curve"][22] == 0.2 and rep[30]["curve"][22] > 0.85
    morning = simulate("abandon", 10, 0.6, 0.35, 0.6, True, True, seed=7)   # a morning person
    assert hits(morning, 10) >= 15
    print("ok", hits(new, 22), "night picks;", hits(morning, 10), "morning picks (of 30)")
