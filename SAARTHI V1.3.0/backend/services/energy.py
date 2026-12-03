"""Legacy peak-hour energy helper.

The planner now learns a personal, per-weekday curve (ml/energy_curve.py,
cpsat_bridge.load_energy_curve). `energy_curve()` below is kept for tests and
callers that only have the behaviour profile's peak hours.

Originally: the energy model shared by every slot scorer.

Previously duplicated in `cpsat_bridge` and `scheduler_service`, with the
bridge's copy missing hours 0-5. One definition keeps the CP-SAT objective, the
post-solve score and `/schedule/suggest` agreeing on what an hour is worth.
"""

# Single source for the static curve and the requirement table: ml/energy_curve.py.
# Re-exported here so older imports keep working.
from ml.energy_curve import DEFAULT_ENERGY, ENERGY_REQUIREMENT  # noqa: F401

# How much a user's observed peak focus hours raise the default curve.
PEAK_FOCUS_BOOST = 0.2


def energy_curve(
    peak_start: int | None = None,
    peak_end  : int | None = None,
) -> dict[int, float]:
    """The default curve, lifted across the user's observed peak focus hours.

    `peak_start`/`peak_end` come from the behaviour profile: the hour with the
    most completions and a two-hour window after it. Hours are half-open,
    [start, end), and the window may wrap past midnight.
    """
    curve = dict(DEFAULT_ENERGY)
    if peak_start is None or peak_end is None:
        return curve

    hour = peak_start
    while hour != peak_end % 24:
        curve[hour] = min(1.0, curve[hour] + PEAK_FOCUS_BOOST)
        hour = (hour + 1) % 24
    return curve
