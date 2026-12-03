"""End-to-end scheduler scenarios against the live API (qa.scheduler@saarthi.test).

Where scripts/sched_qa.py repeats 15 planning situations many times, this walks
every way a task gets a time and every way that time changes, step by step,
the way the app and chat do it, and checks after each step:

  A  fixed tasks (a time chosen when adding)
  B  pinning: move to a time, drag, book by hand
  C  single tasks: short, long, split, no deadline, far deadline, impossible
  D  many tasks: mixed, a heavy week, overload, same deadline
  E  tasks arriving on top of a placed plan, commitments added or removed
  F  life of a task: done, drop, delete, skip, postpone, partly done, edits
  G  suggested times
  H  the clock: check-ins, snooze, auto stretch, on hold  (moves the debug clock)
  I  chat: add, then "plan my tasks"  (calls Gemini)

Each step's expectation is stated in the code, and the planner rules (R1–R10
in sched_qa.py) are checked after every planner run. A broken expectation or
rule is a FAIL. NOTE lines record behaviour that is a design question rather
than a broken rule.

Usage: python3 scripts/sched_e2e.py <password> [repeats] [groups, e.g. ABCDEFG]
Group H moves the backend's shared debug clock: close the app first, since its
polling would run check-ins on whoever is signed in. The clock is reset at the end.
"""
import os
import sys
import time
import traceback
from collections import defaultdict
from datetime import timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sched_qa as qa  # noqa: E402
from sched_qa import (  # noqa: E402
    api, at, check, commit, fmt, iso, now, parse, plan, reset, server_now,
    sessions, signature, sleep, task, tasks_by_id,
)

REPEATS = int(sys.argv[2]) if len(sys.argv) > 2 else 1
GROUPS = sys.argv[3] if len(sys.argv) > 3 else "ABCDEFGI"


class Run:
    """Collects one scenario run's failures and notes."""

    def __init__(self):
        self.fails, self.notes = [], []

    def expect(self, ok, msg):
        if not ok:
            self.fails.append(msg)
        return ok

    def rules(self, res, **kw):
        self.fails += check(res, **kw)

    def note(self, msg):
        self.notes.append(msg)


def slots_of(task_id):
    return sorted((parse(r["start"]), parse(r["end"]), r) for r in sessions() if r["task_id"] == task_id)


def one_slot(r, task_id, start, minutes, by):
    sl = slots_of(task_id)
    if not r.expect(len(sl) == 1, f"expected 1 session, got {len(sl)}"):
        return
    s, e, row = sl[0]
    r.expect(s == start and e == start + timedelta(minutes=minutes),
             f"session is {fmt(s)}–{e:%H:%M}, expected {fmt(start)} for {minutes} min")
    r.expect(row["created_by"] == by, f"session created_by={row['created_by']}, expected {by}")


def by_title(title):
    return next(t for t in tasks_by_id().values() if t["title"] == title)


def post_task(title, minutes, deadline=None, fixed_start=None):
    body = {"title": title, "estimated_duration": minutes}
    if deadline:
        body["deadline"] = iso(deadline)
    if fixed_start:
        body["fixed_start"] = iso(fixed_start)
    return api("POST", "/tasks", body)


def conflict_titles(detail):
    d = detail.get("detail", {}) if isinstance(detail, dict) else {}
    return {c["title"] for c in d.get("conflicts", [])} if isinstance(d, dict) else set()


# ── A. Fixed tasks ───────────────────────────────────────────────────────────

def a1_fixed_free(r):
    """A fixed task in free time is booked exactly there, pinned."""
    reset(); sleep()
    t = task("Fixed", 60, fixed_start=at(0, 10))
    r.expect(t["status"] == "scheduled", f"status {t['status']}")
    one_slot(r, t["id"], at(0, 10), 60, "user")


def a2_fixed_on_placed(r):
    """A fixed task on top of a placed session is refused (409), naming it."""
    reset(); sleep()
    p = task("Placed", 120, at(0, 12))
    plan()
    s, _, _ = slots_of(p["id"])[0]
    st, body = post_task("On top", 60, fixed_start=s + timedelta(minutes=15))
    r.expect(st == 409, f"got {st}, expected 409")
    r.expect("Placed" in conflict_titles(body), f"conflicts named {conflict_titles(body)}")
    r.expect(not any(t["title"] == "On top" for t in tasks_by_id().values()), "the refused task was saved")


def a3_fixed_on_sleep(r):
    """A fixed task during sleep is refused (409)."""
    reset(); sleep()
    st, body = post_task("Night", 60, fixed_start=at(0, 3))
    r.expect(st == 409 and "Sleep" in conflict_titles(body), f"got {st} {conflict_titles(body)}")


def a4_fixed_past(r):
    """A fixed task in the past is refused (422)."""
    reset(); sleep()
    st, _ = post_task("Yesterday", 60, fixed_start=now() - timedelta(hours=2))
    r.expect(st == 422, f"got {st}")


def a5_fixed_touching(r):
    """Back-to-back fixed tasks (one ends as the next starts) are both fine."""
    reset(); sleep()
    a, b = post_task("First", 60, fixed_start=at(0, 10)), post_task("Second", 60, fixed_start=at(0, 11))
    r.expect(a[0] == 201 and b[0] == 201, f"got {a[0]}, {b[0]}")


def a6_fixed_overlap_fixed(r):
    """A fixed task half over another fixed task is refused."""
    reset(); sleep()
    post_task("First", 60, fixed_start=at(0, 10))
    st, body = post_task("Second", 60, fixed_start=at(0, 10, 30))
    r.expect(st == 409 and "First" in conflict_titles(body), f"got {st}")


def a7_plan_around_pinned(r):
    """Three fixed tasks; five planned around them before an evening deadline.
    The fixed ones never move."""
    reset(); sleep()
    ids = {task(f"Pin {h}", 60, fixed_start=at(0, h))["id"] for h in (9, 11, 14)}
    sig = signature(ids)
    for i, m in enumerate([60, 90, 60, 45, 90]):
        task(f"Flex {i+1}", m, at(0, 19))
    r.rules(plan(), feasible={f"Flex {i+1}" for i in range(5)}, frozen=sig)


def a8_fixed_into_sleep(r):
    """A 2 h fixed task at 22:00 runs into sleep at 23:00: refused."""
    reset(); sleep()
    st, _ = post_task("Late show", 120, fixed_start=at(0, 22))
    r.expect(st == 409, f"got {st}")
    st, _ = post_task("Evening", 180, fixed_start=at(0, 20))
    r.expect(st == 201, f"3 h ending exactly at 23:00 got {st}")


# ── B. Pinning existing tasks ────────────────────────────────────────────────

def b1_move_to_time(r):
    """Move to a time: pinned there, and a full plan leaves it alone."""
    reset(); sleep()
    t = task("Movable", 60, at(1, 18))
    plan()
    st, _ = api("POST", f"/tasks/{t['id']}/reschedule", {"new_start": iso(at(0, 16))})
    r.expect(st == 200, f"move got {st}")
    one_slot(r, t["id"], at(0, 16), 60, "user")
    sig = signature({t["id"]})
    task("Other", 120, at(1, 12))
    r.rules(plan(), feasible={"Other", "Movable"}, frozen=sig)


def b2_move_onto_task(r):
    """Moving onto another task's session is refused (409)."""
    reset(); sleep()
    a, b = task("A", 60, at(1, 18)), task("B", 60, at(1, 18))
    plan()
    bs, _, _ = slots_of(b["id"])[0]
    st, body = api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(bs)})
    r.expect(st == 409 and "B" in conflict_titles(body), f"got {st} {conflict_titles(body)}")


def b3_move_onto_commitment(r):
    """Moving onto sleep is refused."""
    reset(); sleep()
    a = task("A", 60, at(1, 18)); plan()
    st, _ = api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(at(0, 2))})
    r.expect(st == 409, f"got {st}")


def b4_move_past(r):
    """Moving into the past is refused (422)."""
    reset(); sleep()
    a = task("A", 60, at(1, 18)); plan()
    st, _ = api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(now() - timedelta(hours=1))})
    r.expect(st == 422, f"got {st}")


def b5_move_over_own(r):
    """Moving 30 min later, overlapping its own current time, is fine."""
    reset(); sleep()
    a = task("A", 60, at(1, 18))
    api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(at(0, 16))})
    st, _ = api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(at(0, 16, 30))})
    r.expect(st == 200, f"got {st}")
    one_slot(r, a["id"], at(0, 16, 30), 60, "user")


def b6_drag(r):
    """Dragging a session to free time pins it; a full plan leaves it."""
    reset(); sleep()
    a = task("Draggable", 60, at(1, 18)); plan()
    s, e, row = slots_of(a["id"])[0]
    st, _ = api("POST", "/schedule/preference/move",
                {"slot_id": row["slot_id"], "new_start": iso(at(0, 19)), "new_end": iso(at(0, 20))})
    r.expect(st == 200, f"drag got {st}")
    one_slot(r, a["id"], at(0, 19), 60, "user")
    sig = signature({a["id"]})
    task("Other", 90, at(0, 21))
    r.rules(plan(), feasible={"Other"}, frozen=sig)


def b7_drag_onto_busy(r):
    """Dragging onto another session or onto sleep is refused."""
    reset(); sleep()
    a, b = task("A", 60, at(1, 18)), task("B", 60, at(1, 18)); plan()
    _, _, ra = slots_of(a["id"])[0]
    bs, be, _ = slots_of(b["id"])[0]
    st, _ = api("POST", "/schedule/preference/move",
                {"slot_id": ra["slot_id"], "new_start": iso(bs), "new_end": iso(bs + timedelta(hours=1))})
    r.expect(st == 409, f"onto B got {st}")
    st, _ = api("POST", "/schedule/preference/move",
                {"slot_id": ra["slot_id"], "new_start": iso(at(0, 1)), "new_end": iso(at(0, 2))})
    r.expect(st == 409, f"onto sleep got {st}")


def b8_drag_past(r):
    """Dragging a session into the past should be refused."""
    reset(); sleep()
    a = task("A", 60, at(1, 18)); plan()
    _, _, ra = slots_of(a["id"])[0]
    t0 = now().replace(second=0, microsecond=0) - timedelta(hours=3)
    st, _ = api("POST", "/schedule/preference/move",
                {"slot_id": ra["slot_id"], "new_start": iso(t0), "new_end": iso(t0 + timedelta(hours=1))})
    r.expect(st in (409, 422), f"dragging to {fmt(t0)} (past) got {st}, expected a refusal")


def b9_book(r):
    """Booking by hand: free time is fine; sleep and two sessions are refused."""
    reset(); sleep()
    p = task("Past", 60)
    t0 = now().replace(second=0, microsecond=0) - timedelta(hours=2)
    st, _ = api("POST", "/schedule/book", {"task_id": p["id"], "slot_start": iso(t0), "slot_end": iso(t0 + timedelta(hours=1))})
    r.expect(st == 422, f"booking in the past got {st}, expected 422")
    a = task("Book me", 60)
    st, _ = api("POST", "/schedule/book", {"task_id": a["id"], "slot_start": iso(at(0, 15)), "slot_end": iso(at(0, 16))})
    r.expect(st == 200, f"free time got {st}")
    b = task("Night", 60)
    st, _ = api("POST", "/schedule/book", {"task_id": b["id"], "slot_start": iso(at(0, 2)), "slot_end": iso(at(0, 3))})
    r.expect(st == 409, f"booking during sleep got {st}, expected 409")
    c = task("Wide", 60)
    task("X", 60, fixed_start=at(0, 17)); task("Y", 60, fixed_start=at(0, 18, 30))
    st, _ = api("POST", "/schedule/book", {"task_id": c["id"], "slot_start": iso(at(0, 16, 30)), "slot_end": iso(at(0, 19, 30))})
    r.expect(st == 409, f"booking over two sessions got {st}, expected 409")


def b10_pin_after_deadline(r):
    """Pinning a task after its own deadline: allowed (the user's choice)."""
    reset(); sleep()
    a = task("A", 60, at(0, 12)); plan()
    st, _ = api("POST", f"/tasks/{a['id']}/reschedule", {"new_start": iso(at(0, 15))})
    r.expect(st == 200, f"got {st}")
    if st == 200:
        r.note("pinning after the deadline is accepted without a warning (the app's Needs attention shows it as late)")


# ── C. Single tasks ──────────────────────────────────────────────────────────

def c1_single(r):
    """One task, plenty of room."""
    reset(); sleep()
    task("Solo", 60, at(0, 18))
    r.rules(plan(), feasible={"Solo"})


def c2_no_deadline(r):
    """No deadline: placed within the planner's week."""
    reset(); sleep()
    t = task("Someday", 90)
    r.rules(plan())
    sl = slots_of(t["id"])
    r.expect(sl and sl[-1][1] <= now() + timedelta(days=7, hours=1), "not placed within 7 days")


def c3_far_deadline(r):
    """Due in 10 days (past the 7-day planning window): still placed, in time."""
    reset(); sleep()
    t = task("Far", 120, at(9, 18))
    r.rules(plan(), feasible={"Far"})
    r.expect(slots_of(t["id"]), "not placed at all")


def c4_tiny(r):
    """A 5-minute task."""
    reset(); sleep()
    t = task("Tiny", 5, at(0, 12))
    r.rules(plan(), feasible={"Tiny"})
    for s, e, _ in slots_of(t["id"]):
        r.note(f"5-min task booked as {int((e - s).total_seconds() // 60)} min") if (e - s) != timedelta(minutes=5) else None


def c5_long_split(r):
    """12 h due in 3 days: split into pieces of at most 90 min, all in time."""
    reset(); sleep()
    t = task("Thesis", 720, at(2, 22), energy="high", category="deep_work")
    r.rules(plan(), feasible={"Thesis"})
    for s, e, _ in slots_of(t["id"]):
        r.expect(e - s <= timedelta(minutes=90), f"a piece is {e - s} (over 90 min)")


def c6_full_day(r):
    """24 h of work due in 5 days."""
    reset(); sleep()
    task("Marathon", 1440, at(4, 22))
    r.rules(plan(), feasible={"Marathon"})


def c7_impossible(r):
    """Due in 20 minutes, takes 2 h: reported (dropped or warned), never silent."""
    reset(); sleep()
    task("Too late", 120, now() + timedelta(minutes=20))
    r.rules(plan(), late_ok={"Too late"})


def c8_exact_window(r):
    """The only free time before the deadline is 9–11 tomorrow, for 90 min of work."""
    reset(); sleep()
    commit("Busy today", "one_time", 0, 1440, date=now().date().isoformat())
    wd = qa.TOMORROW.weekday()
    commit("Morning", "weekly", 7 * 60, 9 * 60, weekday=wd)
    commit("Rest of day", "weekly", 11 * 60, 23 * 60, weekday=wd)
    task("Squeeze", 90, at(0, 11))
    r.rules(plan(), feasible={"Squeeze"})


# ── D. Many tasks ────────────────────────────────────────────────────────────

def d1_ten_mixed(r):
    """Ten tasks, deadlines over two days, mixed priority and energy."""
    reset(); sleep()
    specs = [(60, 0, 12, 9, "high"), (90, 0, 18, 3, "low"), (30, 0, 14, 5, "medium"), (120, 1, 12, 7, "peak"),
             (45, 1, 9, 2, "low"), (60, 1, 20, 8, "medium"), (90, 1, 22, 4, "high"), (30, 0, 10, 6, "very_low"),
             (75, 1, 16, 5, "medium"), (60, 0, 21, 1, "low")]
    for i, (m, d, h, p, e) in enumerate(specs):
        task(f"M{i+1}", m, at(d, h), priority=p, energy=e)
    r.rules(plan(), feasible={f"M{i+1}" for i in range(10)})


def d2_heavy_week(r):
    """30 tasks over six days around a class timetable; also timed."""
    reset(); sleep()
    for d in range(6):
        wd = (qa.TOMORROW.weekday() + d) % 7
        commit(f"Class {d}", "weekly", 9 * 60, 12 * 60, weekday=wd)
    # Days 1–5 (not tomorrow), so the total always fits: about 34 h of work
    # against about 60 h free.
    for i in range(30):
        task(f"W{i+1}", [30, 45, 60, 90, 120][i % 5], at(1 + i % 5, [16, 19, 22][i % 3]), priority=1 + i % 10)
    t0 = time.time()
    res = plan()
    secs = time.time() - t0
    r.note(f"30 tasks planned in {secs:.1f}s")
    r.expect(secs < 60, f"planning took {secs:.0f}s")
    r.rules(res, feasible={f"W{i+1}" for i in range(30)})


def d3_overload_priority(r):
    """Six 2 h tasks due tomorrow noon, room for about two: what gets the time?"""
    reset(); sleep()
    commit("Busy today", "one_time", 0, 1440, date=now().date().isoformat())
    for i, p in enumerate([2, 2, 9, 2, 9, 2]):
        task(f"P{p}-{i+1}", 120, at(0, 12), priority=p)
    res = plan()
    r.rules(res, late_ok={t["title"] for t in tasks_by_id().values()})
    on_time = []
    for t in tasks_by_id().values():
        sl = slots_of(t["id"])
        if sl and sl[-1][1] <= parse(t["deadline"]):
            on_time.append(t["title"])
    r.note(f"on time: {sorted(on_time)}")
    r.expect(all(x in on_time for x in ("P9-3", "P9-5")),
             f"the priority-9 tasks lost their time to priority-2 ones (on time: {sorted(on_time)})")


def d4_same_deadline(r):
    """Six tasks all due tomorrow 18:00, room for all."""
    reset(); sleep()
    for i in range(6):
        task(f"S{i+1}", 60, at(0, 18))
    r.rules(plan(), feasible={f"S{i+1}" for i in range(6)})


def d5_mixed_deadlines(r):
    """Deadline tasks and no-deadline tasks together: deadlines come first."""
    reset(); sleep()
    for i in range(3):
        task(f"Free {i+1}", 120)
    for i in range(3):
        task(f"Due {i+1}", 90, at(0, 12 + 2 * i))
    r.rules(plan(), feasible={f"Due {i+1}" for i in range(3)})


# ── E. Arrivals on top of a plan ─────────────────────────────────────────────

def e1_urgent_arrival(r):
    """A full morning is planned; an urgent task arrives. Placing just it can't
    fit (everything else is held); a full re-plan must fit everything."""
    reset(); sleep()
    commit("Busy today", "one_time", 0, 1440, date=now().date().isoformat())
    # 4 x 90 min (105 with the planner's buffer) by 18:00, plus 90 urgent by
    # 11:00: 8 h 45 min of booked time in the 11 h from 7:00.
    for i in range(4):
        task(f"Early {i+1}", 90, at(0, 18))
    plan()
    u = task("Urgent", 90, at(0, 11))
    res = plan(task_ids=[u["id"]])
    sl = slots_of(u["id"])
    if not sl or sl[-1][1] > at(0, 11):
        r.note("placing only the new task: it can't fit, since the others are held"
               f" ({'reported' if 'Urgent' in res['dropped'] or 'Urgent' in ' '.join(res['warnings']) else 'NOT reported'})")
    r.rules(plan(), feasible={"Urgent"} | {f"Early {i+1}" for i in range(4)})


def e2_arrival_with_room(r):
    """A new task placed by id where there's room: placed, nothing else moves."""
    reset(); sleep()
    ids = {task(f"Old {i+1}", 60, at(1, 20))["id"] for i in range(3)}
    plan()
    sig = signature(ids)
    n = task("New", 60, at(0, 20))
    r.rules(plan(task_ids=[n["id"]]), feasible={"New"}, frozen=sig)


def e3_commitment_on_session(r):
    """A class is added right where a session sits. Until a re-plan the two
    overlap; after one, the session has moved off it."""
    reset(); sleep()
    t = task("Study", 60, at(1, 22))
    plan()
    s, e, _ = slots_of(t["id"])[0]
    commit("New class", "one_time", s.hour * 60 + s.minute, min(1440, e.hour * 60 + e.minute + 60),
           date=s.date().isoformat())
    # Adding the commitment re-plans the session off it straight away.
    stale = [b for b in check({"_at": now(), "dropped": [], "warnings": []}) if b.startswith("R2")]
    r.expect(not stale, "right after adding the class, the session still overlaps it: " + "; ".join(stale))
    r.rules(plan(), feasible={"Study"})


def e4_commitment_on_pinned(r):
    """A class added over a pinned task: the pinned task stays (it's the user's)."""
    reset(); sleep()
    t = task("Pinned", 60, fixed_start=at(0, 10))
    commit("Class", "one_time", 9 * 60, 12 * 60, date=at(0, 0).date().isoformat())
    plan()
    sl = slots_of(t["id"])
    r.expect(len(sl) == 1 and sl[0][0] == at(0, 10), "the pinned task moved")
    r.note("a pinned task under a newly added class stays (the app flags it as clashing)")


def e5_commitment_removed(r):
    """Removing a commitment frees its time for the next plan."""
    reset(); sleep()
    c = commit("Gone soon", "one_time", 7 * 60, 23 * 60, date=at(0, 0).date().isoformat())
    commit("Busy today", "one_time", 0, 1440, date=now().date().isoformat())
    task("Needs tomorrow", 60, at(0, 20))
    plan()
    api("DELETE", f"/schedule/commitments/{c['id']}")
    r.rules(plan(), feasible={"Needs tomorrow"})


def e6_new_on_fixed_day(r):
    """A day mostly pinned; a new task by id goes in a gap, in time."""
    reset(); sleep()
    ids = {task(f"Fix {h}", 60, fixed_start=at(0, h))["id"] for h in (8, 9, 10, 12, 13, 15)}
    sig = signature(ids)
    n = task("Gap filler", 60, at(0, 17))
    r.rules(plan(task_ids=[n["id"]]), feasible={"Gap filler"}, frozen=sig)


# ── F. Life of a task ────────────────────────────────────────────────────────

def f1_done_frees(r):
    """Done early: its later sessions free up."""
    reset(); sleep()
    a = task("Finish early", 120, at(0, 20)); plan()
    api("POST", f"/tasks/{a['id']}/complete")
    r.expect(not slots_of(a["id"]), "completed task still holds sessions")


def f2_drop_frees(r):
    """Dropped (abandoned): sessions free up."""
    reset(); sleep()
    a = task("Drop me", 60, at(0, 20)); plan()
    st, body = api("POST", f"/tasks/{a['id']}/abandon", {"mistaken": False})
    r.expect(st == 200, f"abandon got {st}")
    r.expect(not slots_of(a["id"]), "abandoned task still holds sessions")


def f3_delete_frees(r):
    """Deleted: sessions free up."""
    reset(); sleep()
    a = task("Delete me", 60, at(0, 20)); plan()
    api("DELETE", f"/tasks/{a['id']}")
    r.expect(not slots_of(a["id"]), "deleted task still holds sessions")


def f4_skip(r):
    """Skip frees today's time; placing it again with not_before tomorrow."""
    reset(); sleep()
    a = task("Skip me", 60, at(2, 20)); plan()
    st, _ = api("POST", f"/tasks/{a['id']}/skip")
    r.expect(st == 200 and not slots_of(a["id"]), f"skip got {st}, sessions left {len(slots_of(a['id']))}")
    nb = at(1, 0)
    r.rules(plan(task_ids=[a["id"]], not_before=nb), feasible={"Skip me"}, not_before=(nb, {a["id"]}))


def f5_postpone(r):
    """Postpone frees the time; placing it again with not_before later."""
    reset(); sleep()
    a = task("Later", 60, at(1, 20)); plan()
    st, _ = api("POST", f"/tasks/{a['id']}/postpone")
    r.expect(st == 200 and not slots_of(a["id"]), f"postpone got {st}")
    nb = at(0, 18)
    r.rules(plan(task_ids=[a["id"]], not_before=nb), feasible={"Later"}, not_before=(nb, {a["id"]}))


def f6_partly_done(r):
    """Partly done with 45 min left: only 45 min is placed again."""
    reset(); sleep()
    a = task("Half", 120, at(1, 20)); plan()
    for s in ("in_progress", "partially_done"):
        st, _ = api("PATCH", f"/tasks/{a['id']}/transition", {"to_status": s})
        r.expect(st == 200, f"to {s} got {st}")
    api("PATCH", f"/tasks/{a['id']}", {"estimated_duration": 45})
    r.rules(plan(task_ids=[a["id"]]), feasible={"Half"})
    mins = sum((e - s).total_seconds() / 60 for s, e, _ in slots_of(a["id"]))
    r.expect(abs(mins - 45) < 1, f"{mins:.0f} min planned, expected 45")


def f7_longer(r):
    """Made longer: back to the planner, then planned at the new length."""
    reset(); sleep()
    a = task("Grow", 60, at(1, 20)); plan()
    _, t = api("PATCH", f"/tasks/{a['id']}", {"estimated_duration": 150})
    r.expect(t["status"] == "draft", f"status after edit {t['status']}")
    r.expect(not slots_of(a["id"]), "old sessions kept after the edit")
    r.rules(plan(), feasible={"Grow"})


def f8_earlier_deadline(r):
    """Deadline moved earlier: planned again before the new one."""
    reset(); sleep()
    a = task("Sooner", 90, at(2, 20)); plan()
    api("PATCH", f"/tasks/{a['id']}", {"deadline": iso(at(0, 12))})
    r.rules(plan(), feasible={"Sooner"})


def f9_pinned_longer(r):
    """A pinned task made longer keeps its time; its booking should grow too."""
    reset(); sleep()
    a = task("Pinned grow", 60, fixed_start=at(0, 10))
    api("PATCH", f"/tasks/{a['id']}", {"estimated_duration": 120})
    sl = slots_of(a["id"])
    mins = sum((e - s).total_seconds() / 60 for s, e, _ in sl)
    r.expect(abs(mins - 120) < 1, f"pinned task now 120 min but its booking is {mins:.0f} min")


def f9b_pinned_longer_blocked(r):
    """A pinned task made longer into a busy time is refused; nothing changes."""
    reset(); sleep()
    a = task("Pinned", 60, fixed_start=at(0, 10))
    task("Next", 60, fixed_start=at(0, 11))
    st, _ = api("PATCH", f"/tasks/{a['id']}", {"estimated_duration": 120})
    r.expect(st == 409, f"got {st}, expected 409")
    r.expect(tasks_by_id()[a["id"]]["estimated_duration"] == 60, "the length changed anyway")
    one_slot(r, a["id"], at(0, 10), 60, "user")


def f9c_pinned_shorter(r):
    """A pinned task made shorter: its booking shrinks to match."""
    reset(); sleep()
    a = task("Pinned", 90, fixed_start=at(0, 10))
    st, _ = api("PATCH", f"/tasks/{a['id']}", {"estimated_duration": 45})
    r.expect(st == 200, f"got {st}")
    one_slot(r, a["id"], at(0, 10), 45, "user")


def c9_ends_at_class(r):
    """A free hour right before a class, due when the class starts: the task
    uses the whole hour (its break may run into the class)."""
    reset(); sleep()
    commit("Busy today", "one_time", 0, 1440, date=now().date().isoformat())
    wd = qa.TOMORROW.weekday()
    commit("Before", "weekly", 7 * 60, 10 * 60, weekday=wd)
    commit("Class", "weekly", 11 * 60, 23 * 60, weekday=wd)
    t = task("Tight hour", 60, at(0, 11))
    r.rules(plan(), feasible={"Tight hour"})
    one_slot(r, t["id"], at(0, 10), 60, "ai")


def f10_reschedule_reason(r):
    """"Let Saarthi handle it": back to the planner, then placed again."""
    reset(); sleep()
    a = task("Handle it", 60, at(1, 20)); plan()
    st, body = api("POST", f"/tasks/{a['id']}/reschedule", {"reason": "not_feeling"})
    r.expect(st == 200 and body["task"]["status"] == "draft", f"got {st}")
    r.rules(plan(), feasible={"Handle it"})


def f11_new_deadline(r):
    """A new deadline through /reschedule: planned before it."""
    reset(); sleep()
    a = task("Moved deadline", 60, at(2, 20)); plan()
    api("POST", f"/tasks/{a['id']}/reschedule", {"deadline": iso(at(0, 13))})
    r.rules(plan(), feasible={"Moved deadline"})


def f12_clear_and_replan(r):
    """Clear schedule keeps the tasks; planning again places them all."""
    reset(); sleep()
    for i in range(4):
        task(f"C{i+1}", 60, at(0, 20))
    plan()
    api("DELETE", "/schedule/slots")
    r.expect(len(tasks_by_id()) >= 4, "clearing deleted tasks")
    r.rules(plan(), feasible={f"C{i+1}" for i in range(4)})


# ── G. Suggested times ───────────────────────────────────────────────────────

def g1_suggestions(r):
    """Every suggested time is free, ahead, full length, and before the deadline."""
    reset(); sleep()
    for i in range(3):
        task(f"Busy {i+1}", 90, at(0, 20))
    plan()
    a = task("Suggest me", 60, at(0, 15))
    st, body = api("GET", f"/schedule/suggest/{a['id']}?date={at(0, 0).date().isoformat()}")
    r.expect(st == 200, f"got {st}")
    busy = [(parse(x["start"]), parse(x["end"])) for x in sessions()] + \
           [(s, e) for _, s, e in qa.commitment_blocks()]
    for sg in body.get("suggestions", []):
        s, e = parse(sg["slot_start"]), parse(sg["slot_end"])
        r.expect(s >= now() - timedelta(minutes=1), f"suggestion {fmt(s)} is in the past")
        r.expect(e - s == timedelta(minutes=60), f"suggestion {fmt(s)} is {e - s}")
        r.expect(not any(s < be and bs < e for bs, be in busy), f"suggestion {fmt(s)} overlaps busy time")
        r.expect(e <= at(0, 15), f"suggestion {fmt(s)} ends after the task's deadline (15:00)")


# ── H. The clock (moves the shared debug clock) ──────────────────────────────

def clock(target):
    api("POST", "/debug/clock", {"target": iso(target)})


def due_checks(task_id):
    _, ns = api("GET", "/notifications?scope=due")
    return [n for n in ns if n.get("task_id") == task_id and n["kind"] == "completion_check"]


def h1_check_done(r):
    """A session ends → "Did you finish?"; Done completes it and frees the rest."""
    reset(); sleep()
    clock(at(0, 8))
    a = task("Check me", 60, fixed_start=at(0, 9))
    clock(at(0, 10, 2))
    cs = due_checks(a["id"])
    if r.expect(cs, "no completion check after the session ended"):
        st, _ = api("POST", f"/notifications/{cs[0]['id']}/respond", {"action": "done"})
        r.expect(st == 200, f"done got {st}")
        r.expect(tasks_by_id()[a["id"]]["status"] == "completed", "not completed")


def h2_snooze(r):
    """Snooze: +30 min, the others re-planned around it, nothing overlaps."""
    reset(); sleep()
    clock(at(0, 8))
    a = task("Running over", 60, fixed_start=at(0, 9))
    for i in range(3):
        task(f"After {i+1}", 60, at(0, 18))
    plan()
    clock(at(0, 10, 2))
    cs = due_checks(a["id"])
    if r.expect(cs, "no completion check"):
        api("POST", f"/notifications/{cs[0]['id']}/respond", {"action": "snooze"})
        end = max(e for _, e, _ in slots_of(a["id"]))
        r.expect(end == at(0, 10, 30), f"after snooze it ends {fmt(end)}, expected 10:30")
        r.rules({"_at": server_now(), "dropped": [], "warnings": []}, feasible={f"After {i+1}" for i in range(3)})


def h3_auto_stretch_then_hold(r):
    """No answer for 10 min → stretched on its own; after 2 h → on hold."""
    reset(); sleep()
    clock(at(0, 8))
    a = task("Ignored", 60, fixed_start=at(0, 9))
    clock(at(0, 10, 2)); due_checks(a["id"])
    clock(at(0, 10, 15)); due_checks(a["id"])
    end = max(e for _, e, _ in slots_of(a["id"]))
    r.expect(end > at(0, 10), f"not stretched after 10 min unanswered (ends {fmt(end)})")
    for m in (45, 75, 105, 135, 165):
        clock(at(0, 10) + timedelta(minutes=m)); due_checks(a["id"])
    st = tasks_by_id()[a["id"]]["status"]
    r.expect(st == "paused", f"after 2 h unanswered the status is {st}, expected paused (on hold)")


def h4_stretch_into_class(r):
    """A class right after: snooze puts the extra 30 min after the class."""
    reset(); sleep()
    clock(at(0, 8))
    commit("Class", "one_time", 10 * 60, 11 * 60, date=at(0, 0).date().isoformat())
    a = task("Before class", 60, fixed_start=at(0, 9))
    clock(at(0, 10, 2))
    cs = due_checks(a["id"])
    if r.expect(cs, "no completion check"):
        api("POST", f"/notifications/{cs[0]['id']}/respond", {"action": "snooze"})
        sl = slots_of(a["id"])
        r.expect(all(not (s < at(0, 11) and at(0, 10) < e) for s, e, _ in sl), "stretched into the class")
        r.rules({"_at": server_now(), "dropped": [], "warnings": []})


def h5_plan_at_bedtime(r):
    """Planning at 22:50 with sleep at 23:00: nothing squeezed into 10 minutes."""
    reset(); sleep()
    clock(at(0, 22, 50))
    task("Bedtime", 60, at(1, 18))
    r.rules(plan(), feasible={"Bedtime"})


# ── I. Chat ──────────────────────────────────────────────────────────────────

def i1_chat_add_then_plan(r):
    """Chat: "add essay, 2 hours, due tomorrow 2 pm" → yes → "No, plan my tasks"."""
    reset(); sleep()
    st, u = api("POST", "/voice/understand", {"text": "add essay for 2 hours due tomorrow at 2 pm"})
    token = (u or {}).get("token")  # top level, with needs_confirmation
    if not r.expect(st == 200 and token, f"understand got {st}: {str(u)[:200]}"):
        return
    st, a = api("POST", "/voice/confirm", {"token": token, "answer": "yes"})
    r.expect(st == 200 and a.get("applied"), f"confirm got {st}: {str(a)[:200]}")
    nxt = a.get("question") or a.get("next") or {}
    if r.expect(nxt.get("token"), "no plan question after adding"):
        t0 = server_now()
        st, p = api("POST", "/voice/confirm", {"token": nxt["token"], "answer": "no"})
        r.expect(st == 200, f"plan got {st}")
        r.note(f"chat said: {p.get('reply')}")
        r.rules({"_at": t0, "dropped": [], "warnings": []}, feasible={t["title"] for t in tasks_by_id().values()})


GROUPS_OF = {
    "A": [a1_fixed_free, a2_fixed_on_placed, a3_fixed_on_sleep, a4_fixed_past, a5_fixed_touching,
          a6_fixed_overlap_fixed, a7_plan_around_pinned, a8_fixed_into_sleep],
    "B": [b1_move_to_time, b2_move_onto_task, b3_move_onto_commitment, b4_move_past, b5_move_over_own,
          b6_drag, b7_drag_onto_busy, b8_drag_past, b9_book, b10_pin_after_deadline],
    "C": [c1_single, c2_no_deadline, c3_far_deadline, c4_tiny, c5_long_split, c6_full_day, c7_impossible,
          c8_exact_window, c9_ends_at_class],
    "D": [d1_ten_mixed, d2_heavy_week, d3_overload_priority, d4_same_deadline, d5_mixed_deadlines],
    "E": [e1_urgent_arrival, e2_arrival_with_room, e3_commitment_on_session, e4_commitment_on_pinned,
          e5_commitment_removed, e6_new_on_fixed_day],
    "F": [f1_done_frees, f2_drop_frees, f3_delete_frees, f4_skip, f5_postpone, f6_partly_done, f7_longer,
          f8_earlier_deadline, f9_pinned_longer, f9b_pinned_longer_blocked, f9c_pinned_shorter, f10_reschedule_reason, f11_new_deadline, f12_clear_and_replan],
    "G": [g1_suggestions],
    "H": [h1_check_done, h2_snooze, h3_auto_stretch_then_hold, h4_stretch_into_class, h5_plan_at_bedtime],
    "I": [i1_chat_add_then_plan],
}


def main():
    qa.sign_in()
    results = []
    try:
        for g in GROUPS:
            for fn in GROUPS_OF[g]:
                fails, notes = defaultdict(int), defaultdict(int)
                for _ in range(REPEATS):
                    r = Run()
                    try:
                        fn(r)
                    except Exception as e:
                        r.fails.append(f"CRASH {type(e).__name__}: {e} @ {traceback.extract_tb(e.__traceback__)[-1].lineno}")
                    for f in set(r.fails):
                        fails[f] += 1
                    for n in set(r.notes):
                        notes[n] += 1
                bad = max(fails.values(), default=0)
                results.append((fn.__name__, bad))
                print(f"{'FAIL' if fails else 'ok  '} {fn.__name__}: {fn.__doc__.strip().splitlines()[0]}")
                for f, n in sorted(fails.items(), key=lambda kv: -kv[1])[:6]:
                    print(f"       ✗ {n}/{REPEATS}  {f}")
                for n_, c in list(notes.items())[:4]:
                    print(f"       · NOTE ({c}/{REPEATS}) {n_}")
                sys.stdout.flush()
    finally:
        if "H" in GROUPS:
            api("POST", "/debug/clock", {})
        reset()
    print(f"\n{sum(1 for _, b in results if not b)}/{len(results)} scenarios clean over {REPEATS} run(s) each")


if __name__ == "__main__":
    main()
