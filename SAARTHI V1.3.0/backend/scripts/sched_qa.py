"""Scheduling QA against the live local API, as the qa-scheduler account.

Every scenario starts from a clean slate (no tasks, sessions or commitments),
sets up its case, runs the planner the way the app does, and checks the rules:

  R1 no two sessions overlap
  R2 no session overlaps a fixed commitment (sleep, classes)
  R3 nothing is placed in the past
  R4 a placed task gets its full duration
  R5 a task whose deadline can be met finishes before it (the "no. 1 rule")
  R6 what the planner says (dropped / warnings) matches what it did
  R7 finished or removed tasks hold no sessions
  R8 planning chosen tasks moves nothing else
  R9 not_before is honoured
  R10 hand-booked (pinned) sessions never move
  R11 planner sessions start on a quarter hour (:00 :15 :30 :45)

Real time only: the debug clock is shared with every account.
Usage: python3 scripts/sched_qa.py <password> [repeats] [s01,s05,...]
Set QA_API to point at another server (default http://localhost:8000).
The account is the qa.scheduler@saarthi.test Firebase user; it is reset at the
start of every scenario and left empty at the end.
"""
import json
import os
import sys
import urllib.error
import urllib.request
from collections import defaultdict
from datetime import datetime, timedelta, timezone

API = os.environ.get("QA_API", "http://localhost:8000")
KEY = "AIzaSyDjl1LNTlTYdpGOdTLRX2HvX9lPC-0rcYM"  # the app's web key
EMAIL = "qa.scheduler@saarthi.test"
IST = timezone(timedelta(hours=5, minutes=30))
PASSWORD = sys.argv[1] if len(sys.argv) > 1 else os.environ.get("QA_PASSWORD", "")
REPEATS = int(sys.argv[2]) if len(sys.argv) > 2 else 10

_token = None


def sign_in():
    global _token
    req = urllib.request.Request(
        f"https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key={KEY}",
        data=json.dumps({"email": EMAIL, "password": PASSWORD, "returnSecureToken": True}).encode(),
        headers={"Content-Type": "application/json"})
    _token = json.load(urllib.request.urlopen(req))["idToken"]


def api(method, path, body=None, ok=(200, 201, 204)):
    for attempt in (1, 2):
        req = urllib.request.Request(API + path, method=method,
                                     data=None if body is None else json.dumps(body, default=str).encode(),
                                     headers={"Authorization": f"Bearer {_token}",
                                              "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as e:
            if e.code == 401 and attempt == 1:
                sign_in()
                continue
            raw = e.read()
            try:
                return e.code, json.loads(raw)
            except Exception:
                return e.code, raw.decode()


def iso(dt):
    return dt.isoformat()


def parse(s):
    return datetime.fromisoformat(s).astimezone(IST)


def now():
    return datetime.now(IST)


def server_now():
    """The backend's clock (the debug clock when it's moved), else real time."""
    st, c = api("GET", "/debug/clock")
    return parse(c["now"]) if st == 200 else now()


TOMORROW = (now() + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0)


def at(day, h, m=0):
    """Day 0 = tomorrow."""
    return TOMORROW + timedelta(days=day, hours=h, minutes=m)


def fmt(dt):
    return dt.strftime("%a %d %H:%M")


# ── Setup helpers ────────────────────────────────────────────────────────────

def reset():
    st, tasks = api("GET", "/tasks")
    for t in tasks:  # finished ones too: the QA account keeps no history
        api("DELETE", f"/tasks/{t['id']}")
    api("DELETE", "/schedule/slots?with_tasks=true")
    _, cs = api("GET", "/schedule/commitments")
    for c in cs:
        api("DELETE", f"/schedule/commitments/{c['id']}")


def sleep(bed=23, wake=7):
    """The app's sleep: two daily commitments (bed→midnight, midnight→wake)."""
    commit("Sleep", "daily", bed * 60, 1440)
    commit("Sleep", "daily", 0, wake * 60)


def commit(title, recurrence, start_min, end_min, weekday=None, date=None):
    body = {"title": title, "recurrence": recurrence, "start_minute": start_min, "end_minute": end_min}
    if weekday is not None:
        body["weekday"] = weekday
    if date is not None:
        body["specific_date"] = date
    st, c = api("POST", "/schedule/commitments", body)
    assert st == 201, (st, c)
    return c


def task(title, minutes, deadline=None, priority=5, energy="medium", category="admin", fixed_start=None):
    body = {"title": title, "estimated_duration": minutes, "priority": priority,
            "energy_requirement": energy, "category": category}
    if deadline is not None:
        body["deadline"] = iso(deadline)
    if fixed_start is not None:
        body["fixed_start"] = iso(fixed_start)
    st, t = api("POST", "/tasks", body)
    assert st == 201, (st, t)
    return t


def plan(task_ids=None, not_before=None):
    body = None
    if task_ids is not None or not_before is not None:
        body = {"task_ids": task_ids, "not_before": iso(not_before) if not_before else None}
    t0 = server_now()
    st, res = api("POST", "/schedule/cpsat", body)
    assert st == 200, (st, res)
    res["_at"] = t0
    return res


def sessions():
    _, rows = api("GET", "/schedule/upcoming?days=14")
    return rows


def tasks_by_id():
    _, ts = api("GET", "/tasks")
    return {t["id"]: t for t in ts}


def commitment_blocks(days=15):
    _, cs = api("GET", "/schedule/commitments")
    out = []
    start = server_now().replace(hour=0, minute=0, second=0, microsecond=0)
    for d in range(-1, days):
        day = start + timedelta(days=d)
        for c in cs:
            if not c.get("is_active", True):
                continue
            rec = c["recurrence"].lower()
            hit = (rec == "daily"
                   or (rec == "weekly" and c["weekday"] == day.weekday())
                   or (rec == "one_time" and c["specific_date"] == day.date().isoformat()))
            if hit:
                out.append((c["title"], day + timedelta(minutes=c["start_minute"]),
                            day + timedelta(minutes=c["end_minute"])))
    return out


# ── The rules ────────────────────────────────────────────────────────────────

def check(res, feasible=(), late_ok=(), frozen=None, not_before=None):
    """Returns a list of rule breaks. `feasible` = titles that can meet their
    deadline (R5 applies). `frozen` = {slot signature} that must be unchanged."""
    out = []
    rows = sessions()
    ts = tasks_by_id()
    blocks = commitment_blocks()
    plan_at = res["_at"] - timedelta(minutes=1)

    ss = sorted((parse(r["start"]), parse(r["end"]), r) for r in rows)
    for (s1, e1, r1), (s2, e2, r2) in zip(ss, ss[1:]):
        if s2 < e1:
            out.append(f"R1 overlap: {r1['title']} {fmt(s1)}–{e1:%H:%M} and {r2['title']} {fmt(s2)}–{e2:%H:%M}")
    for s, e, r in ss:
        for title, bs, be in blocks:
            if s < be and bs < e:
                out.append(f"R2 {r['title']} {fmt(s)}–{e:%H:%M} overlaps commitment {title} {fmt(bs)}–{be:%H:%M}")
        if r["created_by"] == "ai" and s < plan_at:
            out.append(f"R3 {r['title']} placed in the past at {fmt(s)}")
        if r["created_by"] == "ai" and (s.minute % 15 or s.second):
            out.append(f"R11 {r['title']} starts off the quarter hour at {fmt(s)}")
        if not_before and r["created_by"] == "ai" and r["task_id"] in not_before[1] and s < not_before[0]:
            out.append(f"R9 {r['title']} at {fmt(s)} is before not_before {fmt(not_before[0])}")

    by_task = defaultdict(list)
    for s, e, r in ss:
        by_task[r["task_id"]].append((s, e))
    dropped = set(res.get("dropped", []))
    warn_text = " ".join(res.get("warnings", []))
    for tid, t in ts.items():
        sl = by_task.get(tid, [])
        if t["status"] in ("completed", "abandoned", "skipped") and sl:
            out.append(f"R7 {t['title']} is {t['status']} but holds {len(sl)} session(s)")
        if t["status"] not in ("draft", "scheduled"):
            continue
        if not sl:
            if t["title"] not in dropped:
                out.append(f"R6 {t['title']} has no sessions and is not reported as dropped (status {t['status']})")
            if t["title"] in feasible:
                out.append(f"R5 {t['title']} fits before its deadline but was not placed")
            continue
        mins = sum((e - s).total_seconds() / 60 for s, e in sl)
        if mins + 0.5 < t["estimated_duration"]:
            out.append(f"R4 {t['title']} got {mins:.0f} of {t['estimated_duration']} min")
        if t["deadline"]:
            dl = parse(t["deadline"])
            last = max(e for _, e in sl)
            if last > dl:
                late = last - dl
                if t["title"] in feasible:
                    out.append(f"R5 {t['title']} ends {fmt(last)}, {late} after its deadline {fmt(dl)} "
                               f"(sessions {', '.join(f'{fmt(s)}–{e:%H:%M}' for s, e in sl)})")
                elif t["title"] not in late_ok:
                    out.append(f"R5? {t['title']} ends {late} after deadline (scenario did not mark it feasible)")
                if t["title"] not in warn_text:
                    out.append(f"R6 {t['title']} is late but no warning names it")
    if frozen is not None:
        now_sig = {(r["task_id"], r["start"], r["end"]) for r in rows if r["task_id"] in frozen[1]}
        if now_sig != frozen[0]:
            out.append(f"R8/R10 sessions that must not move changed: before {sorted(frozen[0])} after {sorted(now_sig)}")
    return out


def signature(task_ids):
    return ({(r["task_id"], r["start"], r["end"]) for r in sessions() if r["task_id"] in task_ids}, set(task_ids))


# ── Scenarios ────────────────────────────────────────────────────────────────
# Each returns (label, list of rule breaks for one run). Run REPEATS times,
# because the planner samples its hour preferences at random every run.

def s01_study_sesh():
    """The real case: 2 h due tomorrow 2 PM, whole morning free."""
    reset(); sleep()
    task("Study sesh", 120, at(0, 14))
    return check(plan(), feasible={"Study sesh"})


def s02_spread_deadlines():
    """8 tasks over three days, lots of slack."""
    reset(); sleep()
    for i, (d, h, m) in enumerate([(0, 12, 60), (0, 18, 90), (1, 10, 45), (1, 15, 120),
                                   (1, 20, 60), (2, 9, 30), (2, 14, 180), (2, 21, 60)]):
        task(f"T{i+1}", m, at(d, h))
    names = {f"T{i+1}" for i in range(8)}
    return check(plan(), feasible=names - {"T6"} | {"T6"})


def s03_exact_fit():
    """Tomorrow 7:00–12:00 is the only time before the deadline: exactly 5 h of
    work (in three tasks) is due at 12:00. Breaks may make it not fit: then the
    planner must say so, not overlap."""
    reset(); sleep()
    task("Fit A", 90, at(0, 12)); task("Fit B", 90, at(0, 12)); task("Fit C", 60, at(0, 12))
    return check(plan(), feasible={"Fit A", "Fit B", "Fit C"})


def s04_overloaded():
    """More work than time before the deadline: must drop or warn, never overlap."""
    reset(); sleep()
    for i in range(5):
        task(f"Over {i+1}", 120, at(0, 12))
    return check(plan(), late_ok={f"Over {i+1}" for i in range(5)})


def s05_commitments():
    """Shabd-like week: classes on the weekday of tomorrow and the day after."""
    reset(); sleep()
    wd = TOMORROW.weekday()
    commit("Class 1", "weekly", 8 * 60, 10 * 60, weekday=wd)
    commit("Class 2", "weekly", 11 * 60 + 30, 13 * 60, weekday=wd)
    commit("Lab", "weekly", 14 * 60, 17 * 60, weekday=wd)
    commit("Gym", "weekly", 17 * 60, 18 * 60, weekday=(wd + 1) % 7)
    commit("Dinner out", "one_time", 19 * 60, 21 * 60, date=at(0, 0).date().isoformat())
    task("Essay", 180, at(1, 12)); task("Reading", 60, at(0, 23))
    task("Problem set", 120, at(1, 23)); task("Email", 30, at(0, 12))
    return check(plan(), feasible={"Essay", "Reading", "Problem set", "Email"})


def s06_pinned():
    """A hand-booked task must never move; others plan around it."""
    reset(); sleep()
    p = task("Pinned call", 60, fixed_start=at(0, 10))
    sig = signature({p["id"]})
    task("Around 1", 120, at(0, 13)); task("Around 2", 90, at(0, 13))
    return check(plan(), feasible={"Around 1", "Around 2"}, frozen=sig)


def s07_partial_plan():
    """Planning one task by id moves nothing else."""
    reset(); sleep()
    a = task("Stay A", 60, at(1, 18)); b = task("Stay B", 90, at(1, 18))
    plan()
    sig = signature({a["id"], b["id"]})
    task("New one", 60, at(0, 20))
    new = [t for t in tasks_by_id().values() if t["title"] == "New one"][0]
    return check(plan(task_ids=[new["id"]]), feasible={"Stay A", "Stay B", "New one"}, frozen=sig)


def s08_not_before():
    """Planned with not_before tomorrow 3 PM: nothing placed earlier."""
    reset(); sleep()
    t = task("Later please", 60, at(1, 20))
    nb = at(0, 15)
    return check(plan(task_ids=[t["id"]], not_before=nb), feasible={"Later please"},
                 not_before=(nb, {t["id"]}))


def s09_complete_frees_time():
    """Completing / deleting a task must release its sessions."""
    reset(); sleep()
    a = task("Will finish", 120, at(0, 12)); b = task("Will delete", 60, at(0, 12))
    plan()
    api("POST", f"/tasks/{a['id']}/complete")
    api("DELETE", f"/tasks/{b['id']}")
    task("Needs morning", 120, at(0, 11))
    return check(plan(), feasible={"Needs morning"})


def s10_no_deadline_yields():
    """Tasks without a deadline never take a deadline task's place."""
    reset(); sleep()
    for i in range(4):
        task(f"Someday {i+1}", 120)
    task("Due soon", 120, at(0, 11))
    return check(plan(), feasible={"Due soon"})


def s11_long_split():
    """A 6 h task due in two days is split; every piece before the deadline."""
    reset(); sleep()
    task("Big report", 360, at(1, 18), energy="high", category="deep_work")
    return check(plan(), feasible={"Big report"})


def s12_impossible():
    """Due in 30 minutes but takes 2 h: must be reported, not silently late."""
    reset(); sleep(bed=23, wake=7)
    task("Impossible", 120, now() + timedelta(minutes=30))
    return check(plan(), late_ok={"Impossible"})


def s13_replan_stable():
    """Plan, then plan again: the second run must still satisfy every rule."""
    reset(); sleep()
    for i, (h, m) in enumerate([(10, 60), (12, 60), (16, 90), (20, 60)]):
        task(f"Day {i+1}", m, at(0, h))
    plan()
    return check(plan(), feasible={f"Day {i+1}" for i in range(4)})


def s14_edf_crunch():
    """Two tasks, the earlier deadline needs the first free hours."""
    reset(); sleep()
    task("First due", 120, at(0, 9, 30))   # 7:00–9:30 is the only room
    task("Second due", 120, at(0, 14))
    return check(plan(), feasible={"First due", "Second due"})


def s15_late_night_deadline():
    """Due at 23:30 with sleep from 23:00: must finish by 23:00 really."""
    reset(); sleep()
    task("Tonight", 90, at(0, 23, 30))
    return check(plan(), feasible={"Tonight"})


SCENARIOS = [s01_study_sesh, s02_spread_deadlines, s03_exact_fit, s04_overloaded, s05_commitments,
             s06_pinned, s07_partial_plan, s08_not_before, s09_complete_frees_time,
             s10_no_deadline_yields, s11_long_split, s12_impossible, s13_replan_stable,
             s14_edf_crunch, s15_late_night_deadline]


def main():
    sign_in()
    only = set(sys.argv[3].split(",")) if len(sys.argv) > 3 else None
    summary = []
    for fn in SCENARIOS:
        if only and fn.__name__[:3] not in only:
            continue
        fails, examples = 0, defaultdict(int)
        for i in range(REPEATS):
            try:
                breaks = fn()
            except AssertionError as e:
                breaks = [f"SETUP {e}"]
            if breaks:
                fails += 1
                for b in breaks:
                    examples[b.split(" (sessions")[0] if b.startswith("R5 ") else b] += 1
        summary.append((fn.__name__, fails))
        print(f"\n{fn.__name__}: {fails}/{REPEATS} runs broke a rule   — {fn.__doc__.strip().splitlines()[0]}")
        for b, n in sorted(examples.items(), key=lambda kv: -kv[1])[:8]:
            print(f"   {n:>3}×  {b}")
        sys.stdout.flush()
    reset()
    print("\nSUMMARY")
    for name, f in summary:
        print(f"  {'FAIL' if f else 'ok  '} {name} ({f}/{REPEATS})")


if __name__ == "__main__":
    main()
