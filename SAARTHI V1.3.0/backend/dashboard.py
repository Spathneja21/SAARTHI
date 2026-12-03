import json
from datetime import date, datetime

import pandas as pd
import plotly.express as px
import requests
import streamlit as st

from core.tz import now as ist_now

# Wide layout: the existing tabs on the left, the chat / voice panel on the right.
st.set_page_config(page_title="AURA", layout="wide")

DAY_ORDER = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]


SEED_TIMETABLE = "saarthi/fixed_tasks.json"   # only used by the "Import" button


def _hhmm(minute):
    return f"{minute // 60:02d}:{minute % 60:02d}"


def load_fixed(api, headers):
    """The user's fixed_commitments (what CP-SAT actually avoids), in the old
    fixed_tasks.json shape {Day, Start, End, Task} (+ Date for one-time ones)."""
    r = requests.get(f"{api}/schedule/commitments", headers=headers)
    if not r.ok:
        return []
    out = []
    for c in r.json():
        base = {"Start": _hhmm(c["start_minute"]), "End": _hhmm(min(c["end_minute"], 1439)), "Task": c["title"]}
        if c["recurrence"] == "weekly":
            out.append({**base, "Day": DAY_ORDER[c["weekday"]]})
        elif c["recurrence"] == "daily":
            out += [{**base, "Day": d} for d in DAY_ORDER]
        else:  # one_time
            out.append({**base, "Day": date.fromisoformat(c["specific_date"]).strftime("%A"), "Date": c["specific_date"]})
    return out


def fixed_for_date(fixed, day):
    """Fixed commitments -> concrete naive datetimes on `day` (a date)."""
    name = day.strftime("%A")
    return [
        {
            "title": f["Task"],
            "start": datetime.combine(day, datetime.strptime(f["Start"], "%H:%M").time()),
            "end": datetime.combine(day, datetime.strptime(f["End"], "%H:%M").time()),
            "source": "Fixed class",
        }
        for f in fixed
        if f["Day"] == name and f.get("Date", day.isoformat()) == day.isoformat()
    ]


def slots_to_local(slots, tz):
    """API slots (UTC ISO) -> naive datetimes in `tz`, so they align with fixed classes."""
    out = []
    for s in slots:
        start = pd.Timestamp(s["start"]).tz_convert(tz).tz_localize(None)
        end = pd.Timestamp(s["end"]).tz_convert(tz).tz_localize(None)
        out.append({
            "title": s["title"],
            "start": start.to_pydatetime(),
            "end": end.to_pydatetime(),
            "source": "Scheduled task",
        })
    return out


def show_conflict(detail):
    """409 from a fixed-time add: the time is taken. Nothing was saved."""
    req = detail["requested"]
    st.error(f"{detail['message']}: {pd.Timestamp(req['start']):%a %d %b %H:%M}–{pd.Timestamp(req['end']):%H:%M}. "
             f"Task was not added.")
    c = pd.DataFrame(detail["conflicts"])
    c["start"] = pd.to_datetime(c["start"]).dt.strftime("%a %d %b %H:%M")
    c["end"] = pd.to_datetime(c["end"]).dt.strftime("%H:%M")
    st.dataframe(c, use_container_width=True)
    st.caption(f"Next step: `{detail['next']}` (not built yet) will suggest free times.")


st.title("AURA")

# ── Sidebar: connection + auth (shared by every tab) ───────────────────────────
API = st.sidebar.text_input("API base URL", "http://localhost:8000")
TZ = st.sidebar.text_input("Display timezone", "Asia/Kolkata")

if "token" not in st.session_state:
    st.session_state.token = None

if "pipeline_log" not in st.session_state:
    st.session_state.pipeline_log = []  # newest first; each entry traces one task's creation

if "scheduler_log" not in st.session_state:
    st.session_state.scheduler_log = []  # newest first; each entry traces one "Run scheduler" click

if "completion_log" not in st.session_state:
    st.session_state.completion_log = []  # newest first; each entry traces one task marked done

if st.session_state.token:
    if st.sidebar.button("Log out"):
        st.session_state.token = None
        st.rerun()
else:
    login_tab, signup_tab = st.sidebar.tabs(["Log in", "Sign up"])

    with login_tab:
        with st.form("login"):
            email = st.text_input("Email")
            password = st.text_input("Password", type="password")
            if st.form_submit_button("Log in"):
                r = requests.post(f"{API}/login", json={"email": email, "password": password})
                if r.ok:
                    st.session_state.token = r.json()["access_token"]
                    st.rerun()
                else:
                    st.error(r.json().get("detail", "Login failed"))

    with signup_tab:
        with st.form("signup"):
            su_email = st.text_input("Email", key="su_email")
            su_username = st.text_input("Username", key="su_username")
            su_full_name = st.text_input("Full name (optional)", key="su_full_name")
            su_password = st.text_input("Password", type="password", key="su_password")
            if st.form_submit_button("Sign up"):
                r = requests.post(f"{API}/register", json={
                    "email": su_email,
                    "username": su_username,
                    "password": su_password,
                    "full_name": su_full_name or None,
                })
                if r.ok:
                    # /register doesn't return a token, so log in right after to start the session.
                    login_r = requests.post(f"{API}/login", json={"email": su_email, "password": su_password})
                    if login_r.ok:
                        st.session_state.token = login_r.json()["access_token"]
                        st.rerun()
                    else:
                        st.success("Account created — log in from the Log in tab.")
                else:
                    st.error(r.json().get("detail", "Sign up failed"))

headers = {"Authorization": f"Bearer {st.session_state.token}"} if st.session_state.token else None

# ── Sidebar: testing clock (jumps the backend's "now") ─────────────────────────
NOW = ist_now()
if headers:
    with st.sidebar.expander("🕒 Testing clock", expanded=False):
        clk = requests.get(f"{API}/debug/clock", headers=headers)
        if clk.ok:
            NOW = pd.Timestamp(clk.json()["now"]).to_pydatetime()
            if clk.json()["fake"]:
                st.warning(f"FAKE time: {NOW:%a %d %b %Y, %I:%M %p}")
            else:
                st.caption(f"Real time: {NOW:%a %d %b %Y, %I:%M %p}")
        c1, c2 = st.columns(2)
        jump_date = c1.date_input("Date", NOW.date(), key="clock_date")
        jump_time = c2.time_input("Time", NOW.time().replace(second=0, microsecond=0), key="clock_time", step=900)
        clock_body = None
        if st.button("Jump to this time", use_container_width=True):
            clock_body = {"target": datetime.combine(jump_date, jump_time).isoformat()}
        b1, b2, b3 = st.columns(3)
        if b1.button("+1 h"):
            clock_body = {"advance_minutes": 60}
        if b2.button("+1 day"):
            clock_body = {"advance_minutes": 1440}
        if b3.button("Reset"):
            clock_body = {}
        if clock_body is not None:
            requests.post(f"{API}/debug/clock", json=clock_body, headers=headers)
            for k in ("clock_date", "clock_time"):
                st.session_state.pop(k, None)
            st.rerun()

# ── Sidebar: notifications (pull: asked for on every rerun) ────────────────────
if headers:
    due = requests.get(f"{API}/notifications", params={"scope": "due"}, headers=headers)
    due = due.json() if due.ok else []
    with st.sidebar.expander(f"🔔 Notifications ({len(due)})", expanded=bool(due)):
        for n in due:
            st.markdown(f"**{n['title']}**  \n{n['body'] or ''}")
            st.caption(f"{n['kind']} · due {pd.Timestamp(n['due_at']):%a %d %b, %H:%M} · {n['status']}")
            cols = st.columns(len(n["actions"]) + 1)
            for col, action in zip(cols, n["actions"]):
                if col.button(action, key=f"nact_{n['id']}_{action}"):
                    requests.post(f"{API}/notifications/{n['id']}/respond", json={"action": action}, headers=headers)
                    st.rerun()
            if cols[-1].button("Dismiss", key=f"ndis_{n['id']}"):
                requests.post(f"{API}/notifications/{n['id']}/dismiss", headers=headers)
                st.rerun()
            st.divider()
        if not due:
            st.caption("Nothing due right now.")
        with st.form("new_reminder", clear_on_submit=True):
            st.markdown("**Remind me**")
            r_title = st.text_input("What", placeholder="Call the bank")
            c1, c2 = st.columns(2)
            r_date = c1.date_input("Date", NOW.date())
            r_time = c2.time_input("Time", (NOW + pd.Timedelta(hours=1)).time().replace(second=0, microsecond=0), step=900)
            if st.form_submit_button("Add reminder") and r_title.strip():
                r = requests.post(f"{API}/notifications", headers=headers, json={
                    "title": r_title.strip(), "due_at": datetime.combine(r_date, r_time).isoformat(), "actions": ["done", "snooze"]})
                st.success("Reminder added.") if r.ok else st.error(r.text)
        upcoming = requests.get(f"{API}/notifications", params={"scope": "upcoming"}, headers=headers)
        if upcoming.ok and upcoming.json():
            st.caption("Upcoming: " + " · ".join(f"{u['title']} ({pd.Timestamp(u['due_at']):%d %b %H:%M})" for u in upcoming.json()[:5]))

main_col, chat_col = st.columns([7, 3], gap="large")
with main_col:
    tab_merged, tab_schedule, tab_timetable, tab_pipeline, tab_agent, tab_sim = st.tabs(
        ["Merged Timetable", "Daily Schedule", "Fixed Timetable", "Pipeline", "Agent", "Energy Simulator"]
    )

# ── Agent: type a command, backend extracts the keywords ───────────────────────
with tab_agent:
    if not headers:
        st.info("Log in from the sidebar to use the agent.")
    else:
        with st.form("agent_form"):
            text = st.text_area("Command", placeholder="Add my database assignment tomorrow at 3 PM with high priority")
            go = st.form_submit_button("Parse")
        if go and text.strip():
            r = requests.post(f"{API}/agent/parse", json={"text": text}, headers=headers)
            if r.ok:
                st.session_state.agent_parsed = r.json()
            else:
                st.error(r.text)
        parsed = st.session_state.get("agent_parsed")
        if parsed:
            st.markdown(f"**Intent:** `{parsed['intent']}`")
            st.table(pd.DataFrame(
                [(k, "—" if v is None else str(v)) for k, v in parsed.items() if k not in ("intent", "raw_text")],
                columns=["keyword", "value"],
            ))
            st.json(parsed, expanded=False)

            # Carry out the intent on the backend
            body = {"text": parsed["raw_text"]}
            if parsed["intent"] == "add_task":
                c1, c2 = st.columns(2)
                body["category"] = c1.selectbox("Category", ["admin", "deep_work", "learning", "meeting", "personal", "health"])
                body["energy_requirement"] = c2.selectbox("Energy", ["medium", "very_low", "low", "high", "peak"])
            if st.button(f"Run `{parsed['intent']}`", disabled=parsed["intent"] == "unknown"):
                r = requests.post(f"{API}/agent/execute", json=body, headers=headers)
                if r.status_code == 409 and isinstance(r.json().get("detail"), dict):
                    show_conflict(r.json()["detail"])
                elif r.ok:
                    res = r.json()
                    if res.get("question"):            # e.g. "added by mistake?" / "why move it?"
                        st.session_state.setdefault("chat_log", []).append(
                            {"role": "assistant", "text": res["question"]["text"], "question": res["question"], "answered": None})
                        st.info(f"{res['action']} Answer it in the chat panel →")
                    else:
                        st.success(res["action"])
                    if res.get("tasks"):
                        st.dataframe(pd.DataFrame(res["tasks"])[["title", "status", "priority", "estimated_duration", "deadline"]],
                                     use_container_width=True)
                    elif res.get("task"):
                        st.json(res["task"], expanded=False)
                else:
                    st.error(r.json().get("detail", r.text))

# ── Merged: fixed classes + AI-scheduled tasks on one timeline ─────────────────
with tab_merged:
    if not headers:
        st.info("Log in from the sidebar to see scheduled tasks alongside fixed classes.")
    else:
        day = st.date_input("Date", NOW.date(), key="merged_date")

        r = requests.get(f"{API}/schedule/day", params={"date": day.isoformat()}, headers=headers)
        if not r.ok:
            st.error(r.json().get("detail", "Failed to load schedule"))
        else:
            rows = fixed_for_date(load_fixed(API, headers), day) + slots_to_local(r.json()["booked_slots"], TZ)

            if not rows:
                st.info("Nothing fixed or scheduled for this day.")
            else:
                mdf = pd.DataFrame(rows).sort_values("start")
                fig = px.timeline(
                    mdf, x_start="start", x_end="end", y="title", color="source",
                    color_discrete_map={"Fixed class": "#7f8fa6", "Scheduled task": "#e1701a"},
                )
                fig.update_yaxes(autorange="reversed")
                fig.update_xaxes(tickformat="%H:%M")
                if day == NOW.date():
                    fig.add_vline(x=pd.Timestamp(NOW).tz_convert(TZ).tz_localize(None), line_color="red", line_width=2)
                st.plotly_chart(fig, use_container_width=True)

                mdf["start"] = mdf["start"].dt.strftime("%H:%M")
                mdf["end"] = mdf["end"].dt.strftime("%H:%M")
                st.dataframe(mdf, use_container_width=True)

# ── Fixed timetable: the recurring weekly grid ─────────────────────────────────
with tab_timetable:
    fixed = load_fixed(API, headers) if headers else []
    if not headers:
        st.info("Log in from the sidebar to see your fixed timetable.")
    elif not fixed:
        st.warning("You have no fixed commitments, so the scheduler can place tasks at any time "
                   "(including during classes).")
        if st.button(f"Import timetable from {SEED_TIMETABLE}"):
            with open(SEED_TIMETABLE) as f:
                for e in json.load(f):
                    sh, sm = map(int, e["Start"].split(":"))
                    eh, em = map(int, e["End"].split(":"))
                    requests.post(f"{API}/schedule/commitments", headers=headers, json={
                        "title": e["Task"], "recurrence": "weekly", "weekday": DAY_ORDER.index(e["Day"]),
                        "start_minute": sh * 60 + sm, "end_minute": eh * 60 + em,
                    })
            st.rerun()
    else:
        df = pd.DataFrame(fixed)
        df["Day"] = pd.Categorical(df["Day"], categories=DAY_ORDER, ordered=True)
        df["Course"] = df["Task"].str.split(" - ").str[0]

        # dummy common date so start/end times share one time axis
        base = date(2000, 1, 3)  # a Monday
        df["start"] = pd.to_datetime(str(base) + " " + df["Start"])
        df["end"] = pd.to_datetime(str(base) + " " + df["End"])

        fig = px.timeline(
            df.sort_values("Day"), x_start="start", x_end="end", y="Day",
            color="Course", text="Task", category_orders={"Day": DAY_ORDER},
        )
        fig.update_yaxes(autorange="reversed")
        fig.update_xaxes(tickformat="%H:%M")
        fig.update_traces(textposition="inside")
        fig.add_vline(
            x=datetime.combine(base, pd.Timestamp(NOW).tz_convert(TZ).time()), line_color="red", line_width=2
        )
        st.plotly_chart(fig, use_container_width=True)
        st.dataframe(df[["Day", "Start", "End", "Task"]], use_container_width=True)

# ── Daily schedule: AI-booked slots, add task, run scheduler ───────────────────
with tab_schedule:
    if not headers:
        st.info("Log in from the sidebar to view and create tasks.")
    else:
        with st.expander("Add task"):
            # Outside the form on purpose: widgets inside st.form don't rerun the
            # script until submit, so `disabled=` would read a stale value and the
            # deadline fields could never be enabled before the first submit.
            c_dl, c_fx = st.columns(2)
            has_deadline = c_dl.checkbox("Has deadline")
            has_fixed = c_fx.checkbox("Fixed time (no scheduler)")

            with st.form("add_task", clear_on_submit=True):
                title = st.text_input("Title")
                category = st.selectbox(
                    "Category",
                    ["deep_work", "admin", "learning", "meeting", "personal", "health"],
                    index=1,  # admin
                )
                energy = st.selectbox(
                    "Energy required", ["very_low", "low", "medium", "high", "peak"], index=2  # medium
                )
                duration = st.number_input("Estimated duration (minutes)", min_value=5, value=120, step=5)
                priority = st.slider("Priority", 1, 10, 5)
                deadline_date = st.date_input("Deadline date", NOW.date(), disabled=not has_deadline)
                deadline_time = st.time_input("Deadline time", NOW.time(), disabled=not has_deadline)
                fixed_date = st.date_input("Fixed start date", NOW.date(), disabled=not has_fixed)
                fixed_time = st.time_input("Fixed start time", NOW.time().replace(second=0, microsecond=0),
                                           disabled=not has_fixed, step=900)

                if st.form_submit_button("Create task"):
                    params = {
                        "title": title,
                        "category": category,
                        "energy_requirement": energy,
                        "estimated_duration": int(duration),
                        "priority": priority,
                    }
                    if has_deadline:
                        params["deadline"] = datetime.combine(deadline_date, deadline_time).isoformat()
                    if has_fixed:
                        params["fixed_start"] = datetime.combine(fixed_date, fixed_time).isoformat()

                    r = requests.post(f"{API}/tasks", json=params, headers=headers)
                    if r.status_code == 409:
                        show_conflict(r.json()["detail"])
                    elif r.ok:
                        task = r.json()
                        st.success(f"Created task '{task['title']}' ({task['status']})")

                        hist = requests.get(f"{API}/tasks/{task['id']}/history", headers=headers)
                        st.session_state.pipeline_log.insert(0, {
                            "at": datetime.now(),
                            "request": params,
                            "response": task,
                            "events": hist.json() if hist.ok else [],
                        })
                    else:
                        st.error(r.json().get("detail", "Failed to create task"))

        col_run, col_clear = st.columns(2)

        with col_run:
            if st.button("Run scheduler (allocate pending tasks)"):
                r = requests.post(f"{API}/schedule/cpsat", headers=headers)
                if r.ok:
                    result = r.json()
                    st.success(f"Scheduled {len(result.get('scheduled', []))} chunk(s)")

                    curves = requests.get(f"{API}/schedule/cpsat/energy-curve", headers=headers)
                    st.session_state.scheduler_log.insert(0, {
                        "at": datetime.now(),
                        "result": result,
                        "curves": curves.json() if curves.ok else None,
                    })
                else:
                    st.error(r.json().get("detail", "Scheduling failed"))

        with col_clear:
            # Deletes all slots and every unfinished task (completed/abandoned/
            # skipped stay as history), so re-running the scheduler can't bring them back.
            if st.button("Clear schedule", type="secondary"):
                r = requests.delete(f"{API}/schedule/slots", params={"with_tasks": "true"}, headers=headers)
                if r.ok:
                    st.success(f"Deleted {r.json()['deleted']} slot(s) and {r.json()['tasks_deleted']} unfinished task(s)")
                    st.rerun()
                else:
                    st.error(r.json().get("detail", "Failed to clear schedule"))

        with st.expander("My tasks — tick to mark done", expanded=True):
            tasks_r = requests.get(f"{API}/tasks", headers=headers)
            if not tasks_r.ok:
                st.error(tasks_r.json().get("detail", "Failed to load tasks"))
            elif not tasks_r.json():
                st.info("No tasks yet.")
            else:
                for t in tasks_r.json():
                    done = t["status"] == "completed"
                    c_box, c_status = st.columns([4, 1])
                    # Completed is terminal in the state machine, so the box can't be unticked.
                    ticked = c_box.checkbox(t["title"], value=done, disabled=done, key=f"done_{t['id']}")
                    c_status.markdown(f"`{t['status']}`")

                    if ticked and not done:
                        r = requests.post(f"{API}/tasks/{t['id']}/complete", headers=headers)
                        if r.ok:
                            hist = requests.get(f"{API}/tasks/{t['id']}/history", headers=headers)
                            st.session_state.completion_log.insert(0, {
                                "at": datetime.now(),
                                "title": t["title"],
                                "status_before": t["status"],
                                "task": r.json(),
                                "events": hist.json() if hist.ok else [],
                            })
                            st.rerun()
                        else:
                            st.error(f"{t['title']}: {r.json().get('detail', 'Failed to mark done')}")

        day = st.date_input("Date", NOW.date(), key="schedule_date")

        r = requests.get(f"{API}/schedule/day", params={"date": day.isoformat()}, headers=headers)
        if not r.ok:
            st.error(r.json().get("detail", "Failed to load schedule"))
        else:
            data = r.json()
            slots = data["booked_slots"]
            gaps = data["free_gaps"]

            st.metric("Total booked", f"{data['total_booked_minutes']} min")

            if slots:
                sdf = pd.DataFrame(slots)
                sdf["start"] = pd.to_datetime(sdf["start"])
                sdf["end"] = pd.to_datetime(sdf["end"])

                # Readable hover fields: raw ISO strings and bare ints are
                # unreadable in a tooltip. Deadline is nullable.
                sdf["estimated"] = sdf["estimated_duration"].astype(str) + " min"
                sdf["booked"] = (
                    (sdf["end"] - sdf["start"]).dt.total_seconds() // 60
                ).astype(int).astype(str) + " min"
                deadline = pd.to_datetime(sdf["deadline"], errors="coerce")
                sdf["due"] = deadline.dt.strftime("%d %b %H:%M").fillna("no deadline")

                fig = px.timeline(
                    sdf, x_start="start", x_end="end", y="title",
                    color="category",
                    hover_data=["estimated", "booked", "due", "priority",
                                "status", "created_by", "slot_id"],
                )
                fig.update_yaxes(autorange="reversed")
                if day == NOW.date():
                    # Slots here are UTC, so the line must be UTC too to line up with them.
                    fig.add_vline(x=pd.Timestamp(NOW).tz_convert("UTC"), line_color="red", line_width=2)
                st.plotly_chart(fig, use_container_width=True)
                st.dataframe(sdf, use_container_width=True)
            else:
                st.info("No booked slots for this day.")

            if gaps:
                st.subheader("Free gaps")
                st.dataframe(pd.DataFrame(gaps), use_container_width=True)

# ── Pipeline: trace what happens to data as it moves through the backend ───────
with tab_pipeline:
    st.caption("Traces one task through the backend, step by step. More steps get added as we test more of the pipeline.")

    if not st.session_state.pipeline_log:
        st.info("Create a task from the Daily Schedule tab's 'Add task' form to see its pipeline trace here.")
    else:
        for i, run in enumerate(st.session_state.pipeline_log):
            label = f"{run['response']['title']} — {run['at'].strftime('%H:%M:%S')}"
            with st.expander(label, expanded=(i == 0)):
                st.markdown("**Step 1 — Form submitted** (Daily Schedule → Add task)")
                st.json(run["request"])

                st.markdown("**Step 2 — `POST /tasks`**: task row created")
                st.json({
                    "id": run["response"]["id"],
                    "status": run["response"]["status"],
                    "created_at": run["response"]["created_at"],
                })
                st.caption("New tasks always start as `draft` — nothing is scheduled yet.")

                st.markdown("**Step 3 — Event logged** (`task_events` table)")
                if run["events"]:
                    st.dataframe(pd.DataFrame(run["events"]), use_container_width=True)
                else:
                    st.caption("No event history returned.")

    st.divider()
    st.caption("Step 4 — 'Run scheduler' (Daily Schedule tab): CP-SAT + behavioral ML place pending tasks into free time.")

    if not st.session_state.scheduler_log:
        st.info("Click 'Run scheduler' on the Daily Schedule tab to see a run traced here.")
    else:
        for i, run in enumerate(st.session_state.scheduler_log):
            result = run["result"]
            label = f"Run at {run['at'].strftime('%H:%M:%S')} — {result.get('solve_status')}, {len(result.get('scheduled', []))} scheduled"
            with st.expander(label, expanded=(i == 0)):
                c1, c2, c3 = st.columns(3)
                c1.metric("Solve status", result.get("solve_status"))
                c2.metric("Solve time", f"{result.get('solve_time_ms', 0):.0f} ms")
                c3.metric("Dropped", len(result.get("dropped", [])))

                if run["curves"]:
                    rl_w = run["curves"].get("rl_weight", 0.15)
                    st.markdown(
                        "**Scoring curves used this run** — `compute_slot_scores` blends these "
                        "per hour: `energy_match × 0.35 + completion_prob × 0.30 + "
                        f"(1 − procrastination_risk) × 0.20 + rl_bias × {rl_w:.2f}`"
                    )
                    static_energy = run["curves"]["static_energy"]
                    personal_energy = run["curves"].get("personal_energy", static_energy)
                    rl_bias = run["curves"]["rl_bias"]
                    curve_df = pd.DataFrame({
                        "hour": [int(h) for h in rl_bias.keys()],
                        "static_energy (DEFAULT_ENERGY)": [static_energy.get(h, None) for h in rl_bias.keys()],
                        "personal_energy (learned from completions)": [personal_energy.get(h, None) for h in rl_bias.keys()],
                        "rl_bias (Thompson-sampled, learns over time)": list(rl_bias.values()),
                    }).set_index("hour")
                    st.line_chart(curve_df)
                    if run["curves"].get("weekly_energy"):
                        st.markdown("**Energy curve per weekday** — each day = 80% that weekday's history + 20% the whole week; "
                                    "the scheduler scores a slot with its own day's curve")
                        st.line_chart(pd.DataFrame({day: [c.get(str(h), 0.5) for h in range(24)]
                                                    for day, c in run["curves"]["weekly_energy"].items()}))
                    if run["curves"]["rl_kappa"] == 0:
                        st.caption("RL_KAPPA=0 on the server — the learned bias is switched off this run.")
                    elif all(v == 0 for v in rl_bias.values()):
                        st.caption("Bias is flat at 0: no rewarded feedback yet for this user, so this is just the prior.")

                if result.get("task_trace"):
                    st.markdown("**Per-task trace** — where each task's parameters went and what happened to them")
                    for t in result["task_trace"]:
                        t_label = f"{t['title']} — {t['status_before']} → {t['status_after']}"
                        with st.expander(t_label):
                            st.markdown("_Step 4a — converted to a solver task (`aura_task_to_saarthi`)_")
                            st.json(t["saarthi_task"])

                            st.markdown(
                                "_Step 4b — scored at every hour (`compute_slot_scores`): "
                                "`energy_match×0.35 + completion_prob×0.30 + "
                                "(1−procrastination_risk)×0.20 + rl_bias×RL_WEIGHT` → 0-100_ "
                                "(energy_match uses this user's `slot_energy` column)"
                            )
                            hs = t["hour_scores"]
                            hs_df = pd.DataFrame(
                                [{"hour": int(h), **v} for h, v in hs.items()]
                            ).set_index("hour").sort_index()
                            st.line_chart(hs_df["blended_score"])
                            st.dataframe(hs_df, use_container_width=True)

                            st.markdown("_Step 4c — CP-SAT placement_")
                            if t["dropped"]:
                                st.warning("Dropped — could not fit before its deadline. Status unchanged, retried on next run.")
                            elif t["assignments"]:
                                st.dataframe(pd.DataFrame(t["assignments"]), use_container_width=True)
                                st.caption(
                                    "Each row wrote one `scheduled_slots` row and one "
                                    "`slot_preference_feedback` row (for the RL reward job)."
                                )
                            else:
                                st.caption("No assignment and not flagged dropped — check warnings below.")

                if result.get("dropped"):
                    st.markdown("**Dropped** (could not fit before deadline)")
                    st.write(result["dropped"])

                if result.get("warnings"):
                    st.markdown("**Warnings**")
                    st.write(result["warnings"])

    st.divider()
    st.caption("Step 5 — Task marked done (Daily Schedule → My tasks checkbox).")

    if not st.session_state.completion_log:
        st.info("Tick a task in 'My tasks' on the Daily Schedule tab to see its completion traced here.")
    else:
        for i, run in enumerate(st.session_state.completion_log):
            task = run["task"]
            label = f"{run['title']} — {run['status_before']} → {task['status']} at {run['at'].strftime('%H:%M:%S')}"
            with st.expander(label, expanded=(i == 0)):
                st.markdown("**Step 5a — `POST /tasks/{id}/complete`** (`resolve_task`)")
                st.caption(
                    "The state machine forbids jumping straight to `completed`, so the backend "
                    "walks the legal route itself (e.g. draft → scheduled → in_progress → completed)."
                )
                st.json({
                    "status": task["status"],
                    "completed_at": task["completed_at"],
                    "started_at": task["started_at"],
                    "actual_duration": task["actual_duration"],
                })
                if task["actual_duration"] is None:
                    st.caption(
                        "`actual_duration` is null on purpose: the task was never really started, "
                        "so its true duration is unknown, and a guessed 0 would skew the analytics."
                    )

                st.markdown("**Step 5b — Events logged** (`task_events`, full history)")
                if run["events"]:
                    st.dataframe(pd.DataFrame(run["events"]), use_container_width=True)
                else:
                    st.caption("No event history returned.")


# ── Energy Simulator: how scores, rl_bias and the energy curve react to a user ──
# Same maths as the backend (ml/user_sim.py calls fit_posterior, personal_curve
# and slot_score), played day by day for a user whose best hour you choose.
import numpy as np
import plotly.graph_objects as go

from ml.energy_curve import DEFAULT_ENERGY, PERSONAL_ENERGY, RL_WEIGHT, slot_score
from ml.slot_bandit import HOUR_PRIOR_STD
from ml.user_sim import SCENARIOS, WINDOW, near, simulate

SIM_ENERGY = {"very_low": 0.2, "low": 0.4, "medium": 0.6, "high": 0.8, "peak": 1.0}
SIM_PRESETS = {
    "old":    {"sim_wrl": 0.15, "sim_sh": 0.25, "sim_personal": False, "sim_one": False},
    "server": {"sim_wrl": RL_WEIGHT, "sim_sh": HOUR_PRIOR_STD, "sim_personal": PERSONAL_ENERGY, "sim_one": PERSONAL_ENERGY},
}
for k, v in SIM_PRESETS["server"].items():
    st.session_state.setdefault(k, v)
st.session_state.setdefault("sim_seed", 7)


def _sim_preset(name):
    st.session_state.update(SIM_PRESETS[name])


@st.cache_data(show_spinner=False)
def _sim_run(*args):
    return simulate(*args)


def _hour_fig(height=300):
    fig = go.Figure()
    fig.update_layout(height=height, margin=dict(l=10, r=10, t=10, b=10), legend=dict(orientation="h", y=-0.2),
                      xaxis=dict(title="hour", dtick=2, range=[-0.3, 23.3]))
    return fig


with tab_sim:
    ctrl, main = st.columns([1, 3], gap="large")

    with ctrl:
        st.markdown("**The user**")
        sim_peak = st.selectbox("Best hour of this user", list(WINDOW), index=list(WINDOW).index(22),
                                format_func=lambda h: f"{h:02d}:00", key="sim_peak")
        sim_scen = st.selectbox("Scenario", list(SCENARIOS), format_func=SCENARIOS.get, key="sim_scen")
        sim_e = st.selectbox("Task energy", list(SIM_ENERGY), index=2, key="sim_energy")
        sim_day = st.slider("Day", 0, 60, 30, key="sim_day")
        if st.button("New random draws", use_container_width=True):
            st.session_state.sim_seed = int(np.random.default_rng().integers(1e9))

        st.markdown("**Model knobs**")
        b1, b2 = st.columns(2)
        b1.button("Old code", on_click=_sim_preset, args=("old",), use_container_width=True,
                  help="Before the personal energy change: static curve, two-sided match, 0.15, 0.25")
        b2.button("Server now", on_click=_sim_preset, args=("server",), use_container_width=True,
                  help="What the backend runs with its current env settings")
        sim_wrl = st.slider("rl_bias weight", 0.15, 0.60, step=0.05, key="sim_wrl")
        sim_sh = st.slider("Hour prior std", 0.25, 1.00, step=0.05, key="sim_sh")
        sim_personal = st.toggle("Personal energy curve", key="sim_personal")
        sim_one = st.toggle("Only penalise too little energy", key="sim_one")

    days = _sim_run(sim_scen, sim_peak, SIM_ENERGY[sim_e], sim_wrl, sim_sh, sim_personal, sim_one,
                    st.session_state.sim_seed)
    e = SIM_ENERGY[sim_e]
    d0, dn = days[0], days[sim_day]

    def _scores(day, key):
        return [slot_score(day["curve"].get(h, 0.5), e, 0.5, 0.0, day[key][h], sim_wrl, sim_one)[2] for h in range(24)]
    s0, sn, sd_ = _scores(d0, "mean"), _scores(dn, "mean"), _scores(dn, "draw")
    best = max(WINDOW, key=lambda h: (sn[h], -h))
    visits = sum(near(x["pick"], sim_peak) for x in days[:sim_day])
    P = f"{sim_peak:02d}:00"

    with ctrl:
        st.divider()
        m1, m2 = st.columns(2)
        m1.metric(f"Score at {P}", sn[sim_peak], sn[sim_peak] - s0[sim_peak])
        m2.metric("Best hour", f"{best:02d}:00", f"score {sn[best]}", delta_color="off")
        m1.metric(f"Energy at {P}", f"{dn['curve'][sim_peak]:.2f}", round(dn["curve"][sim_peak] - DEFAULT_ENERGY[sim_peak], 2))
        m2.metric(f"rl_bias at {P}", f"{dn['mean'][sim_peak]:+.3f}", round(dn["mean"][sim_peak] - d0["mean"][sim_peak], 3))
        m1.metric("Days placed near peak", f"{visits} / {sim_day}", help="Forced in scenario A")

    with main:
        st.caption(
            f"{SCENARIOS[sim_scen]}. One admin task per day, free calendar 08:00–23:00, "
            "no trained ML models (completion_prob 0.5, procrastination_risk 0), weekdays only. "
            "Uses the backend's own fit_posterior, personal_curve and slot_score."
        )

        # Live data for the logged-in user, next to the simulation.
        if headers:
            with st.expander("Your real curves right now (GET /schedule/cpsat/energy-curve)"):
                r = requests.get(f"{API}/schedule/cpsat/energy-curve", headers=headers)
                if r.ok:
                    c = r.json()
                    st.line_chart(pd.DataFrame({
                        "static_energy": [c["static_energy"].get(str(h), 0.5) for h in range(24)],
                        "personal_energy": [c["personal_energy"].get(str(h), 0.5) for h in range(24)],
                        "rl_bias (one draw)": [c["rl_bias"].get(str(h), 0) for h in range(24)],
                    }))
                    st.caption(f"Server: personal curve {'on' if c.get('personal_on') else 'off'}, "
                               f"rl_weight {c.get('rl_weight')}, rl_kappa {c.get('rl_kappa')}.")
                else:
                    st.error(r.text)

        st.markdown("**Where the scheduler put each day's task**")
        strip = pd.DataFrame([{"day": i, "hour": x["pick"], "reward": f"{x['reward']:+d}",
                               "seen": "up to selected day" if i < sim_day else "later"}
                              for i, x in enumerate(days[:-1])])
        fig = px.scatter(strip, x="day", y="hour", color="reward", symbol="seen", height=260,
                         color_discrete_map={"+20": "#11865f", "+10": "#b98a1c", "-5": "#c0392b"},
                         symbol_map={"up to selected day": "square", "later": "square-open"})
        fig.add_hline(y=sim_peak, line_dash="dash", line_color="#b3412f")
        fig.add_vline(x=sim_day, line_color="#4f46c8")
        fig.update_layout(margin=dict(l=10, r=10, t=10, b=10), yaxis=dict(range=[7.5, 23.5], dtick=2))
        st.plotly_chart(fig, use_container_width=True)

        st.markdown("**The person's energy curve**")
        fig = _hour_fig(260)
        H = list(range(24))
        fig.add_scatter(x=H, y=[DEFAULT_ENERGY[h] for h in H], name="DEFAULT_ENERGY (hard-coded)",
                        line=dict(color="#c27a12", dash="dot"))
        if sim_personal:
            fig.add_scatter(x=H, y=[dn["curve"][h] for h in H], name=f"personal, day {sim_day}", line=dict(color="#0f8a74", width=3))
        fig.add_scatter(x=H, y=[e] * 24, name="task energy", line=dict(color="#8a96a4", dash="dash"))
        fig.add_vline(x=sim_peak, line_dash="dash", line_color="#b3412f")
        fig.update_yaxes(range=[0, 1.05])
        st.plotly_chart(fig, use_container_width=True)
        if not sim_personal:
            st.caption("Personal energy curve is off: scoring uses the hard-coded curve only.")

        st.markdown("**compute_slot_scores: score of each start hour (0–100)**")
        fig = _hour_fig()
        fig.add_scatter(x=H, y=s0, name="day 0", line=dict(color="#8a96a4", dash="dash"))
        fig.add_scatter(x=H, y=sd_, name=f"day {sim_day}, the draw CP-SAT used", line=dict(color="#9b8fe6", width=1))
        fig.add_scatter(x=H, y=sn, name=f"day {sim_day}, posterior mean", line=dict(color="#4f46c8", width=3))
        fig.add_vline(x=sim_peak, line_dash="dash", line_color="#b3412f")
        fig.add_annotation(x=best, y=sn[best], text=f"best {best:02d}:00", showarrow=True)
        st.plotly_chart(fig, use_container_width=True)

        st.markdown("**rl_bias: the bandit's learned curve (±1 std)**")
        fig = _hour_fig()
        for day, name, color in ((d0, "day 0", "#8a96a4"), (dn, f"day {sim_day}", "#4f46c8")):
            up = [m + s for m, s in zip(day["mean"], day["sd"])]
            lo = [m - s for m, s in zip(day["mean"], day["sd"])]
            fig.add_scatter(x=H + H[::-1], y=up + lo[::-1], fill="toself", fillcolor=color, opacity=0.15,
                            line=dict(width=0), showlegend=False, hoverinfo="skip")
            fig.add_scatter(x=H, y=day["mean"], name=f"{name} mean", line=dict(color=color, width=3 if day is dn else 2))
        fig.add_vline(x=sim_peak, line_dash="dash", line_color="#b3412f")
        fig.update_yaxes(range=[-1.1, 1.1])
        st.plotly_chart(fig, use_container_width=True)
        cap = 2 * sim_sh ** 2 / (2 + 2 * sim_sh ** 2)
        st.caption(f"Weight {sim_wrl:.2f}: a ±1 swing is worth about ±{100 * sim_wrl / (0.85 + 2 * sim_wrl):.1f} points. "
                   f"Repeating one hour can lift its mean only to about {cap:.3f} at prior std {sim_sh:.2f}, "
                   "because the intercept and category take the rest of the credit.")

        st.markdown(f"**Score breakdown on day {sim_day}**")
        rows = []
        for h in WINDOW:
            em, bl, sc = slot_score(dn["curve"].get(h, 0.5), e, 0.5, 0.0, dn["mean"][h], sim_wrl, sim_one)
            rows.append({"hour": f"{h:02d}:00", "E static": DEFAULT_ENERGY[h], "E used": dn["curve"].get(h, 0.5),
                         "energy_match": round(em, 2), "rl_bias": round(dn["mean"][h], 3),
                         f"{sim_wrl:.2f}·rl_bias": round(sim_wrl * dn["mean"][h], 3), "blended": round(bl, 3),
                         "score day 0": s0[h], f"score day {sim_day}": sn[h], "score with draw": sd_[h]})
        st.dataframe(pd.DataFrame(rows).set_index("hour"), use_container_width=True)


# ── Chat panel (right column): typed or spoken commands → parsed → read back → confirm ──
# Text goes to POST /voice/understand, a recording to POST /voice/audio (Gemini
# speech-to-text, then the same parser). Yes/No goes to POST /voice/confirm, which
# only records the answer for now: confirmed commands are connected to the task
# endpoints in the next step.
import base64
import streamlit.components.v1 as components

INTENT_LABEL = {"add_task": "Add task", "delete_task": "Delete task", "complete_task": "Complete task",
                "reschedule_task": "Move task", "show_tasks": "Show tasks", "unknown": "Not understood"}


def _when(iso):
    return pd.Timestamp(iso).strftime("%a %d %b, %H:%M") if iso else None


def _card_rows(r):
    rows = [("action", INTENT_LABEL.get(r["intent"], r["intent"]))]
    if r.get("matched_task"):
        rows.append(("task", f"{r['matched_task']['title']}  (match {r['matched_task']['score']:.0%})"))
    elif r.get("task_name"):
        rows.append(("task", r["task_name"]))
    if r.get("deadline"):
        rows.append(("new time" if r["intent"] == "reschedule_task" else "due", _when(r["deadline"])))
    if r.get("day") and r["intent"] == "show_tasks":
        rows.append(("day", pd.Timestamp(r["day"]).strftime("%a %d %b")))
    if r.get("duration_minutes"):
        rows.append(("duration", f"{r['duration_minutes']} min"))
    if r.get("priority"):
        rows.append(("priority", f"{r['priority']} ({r['priority_value']}/10)"))
    if r.get("rigid") is not None:
        rows.append(("fixed time", "yes" if r["rigid"] else "flexible"))
    rows.append(("read by", r["read_by"] + (f" · heard via {r['stt_model']}" if r.get("stt_model") else "")))
    return rows


def _speak(text, key):
    """Read a reply aloud once, with the browser's own voice (no audio sent anywhere)."""
    if st.session_state.get("chat_speak") and st.session_state.get("chat_spoken") != key:
        st.session_state.chat_spoken = key
        components.html(f"""<script>
          const u = new SpeechSynthesisUtterance({json.dumps(text)}); u.lang = "en-IN";
          window.parent.speechSynthesis.cancel(); window.parent.speechSynthesis.speak(u);
        </script>""", height=0)


def _ask(path, body, user_text, kind):
    body["history"] = [{"role": m["role"], "text": m["text"][:2000]}
                       for m in st.session_state.chat_log[-12:] if not m["text"].startswith("⚠️")]
    st.session_state.chat_log.append({"role": "user", "text": user_text, "kind": kind})
    try:
        r = requests.post(f"{API}{path}", json=body, headers=headers, timeout=60)
    except requests.RequestException as e:
        st.session_state.chat_log.append({"role": "assistant", "text": f"Can't reach the backend: {e}"})
        return
    if not r.ok:
        st.session_state.chat_log.append({"role": "assistant", "text": f"⚠️ {r.json().get('detail', r.text)}"})
        return
    res = r.json()
    if kind == "voice":
        st.session_state.chat_log[-1]["text"] = res["transcript"]
    st.session_state.chat_log.append({"role": "assistant", "text": res["reply"], "result": res,
                                      "answered": None if res["needs_confirmation"] else "n/a"})


def _answer(m, token, answer, label):
    """Send an answer to the open question (/voice/confirm) and add the reply + any next question."""
    m["answered"] = label
    st.session_state.chat_log.append({"role": "user", "text": label})
    try:
        c = requests.post(f"{API}/voice/confirm", headers=headers, json={"token": token, "answer": answer}, timeout=90)
    except requests.RequestException as e:
        st.session_state.chat_log.append({"role": "assistant", "text": f"Can't reach the backend: {e}"})
        return
    if not c.ok:
        st.session_state.chat_log.append({"role": "assistant", "text": f"⚠️ {c.json().get('detail', c.text)}"})
        return
    out = c.json()
    q = out.get("question")
    if q and q["text"] != out["reply"]:            # reply + the next question as two bubbles
        st.session_state.chat_log.append({"role": "assistant", "text": out["reply"]})
    st.session_state.chat_log.append({"role": "assistant", "text": q["text"] if q else out["reply"],
                                      "question": q, "answered": None if q else "n/a"})


def _open_free_question():
    """The newest unanswered question that takes typed text (the reschedule reason), if any."""
    for m in reversed(st.session_state.chat_log):
        q = m.get("question")
        if q and m.get("answered") is None:
            return m if q.get("free_text") else None
    return None


with chat_col:
    st.subheader("💬 Saarthi assistant")
    if not headers:
        st.info("Log in from the sidebar to talk to the assistant.")
    else:
        st.session_state.setdefault("chat_log", [])
        st.session_state.setdefault("mic_round", 0)
        st.session_state.setdefault("chat_speak", True)
        st.session_state.setdefault("hold_asked", set())
        st.caption("Type or speak a command, e.g. *add gym tomorrow at 7 pm for an hour*, "
                   "*move the report to friday*, *delete gym*, *I finished the report*, *what do I have tomorrow*. "
                   "It's read back for you to confirm, then applied. Anything else is a normal chat with Gemini.")

        # intents.md /modify: a task put on hold is asked about the next time the user is here.
        try:
            for n in requests.get(f"{API}/notifications", headers=headers, timeout=15).json():
                if n["title"].startswith("On hold") and n["id"] not in st.session_state.hold_asked:
                    st.session_state.hold_asked.add(n["id"])
                    st.session_state.chat_log.append({"role": "assistant", "text": f"{n['title']} {n['body'] or ''}",
                                                      "notif": n["id"], "notif_actions": n["actions"], "answered": None})
        except (requests.RequestException, ValueError, TypeError):
            pass

        box = st.container(height=520, border=True)
        with box:
            if not st.session_state.chat_log:
                st.caption("No messages yet.")
            for i, m in enumerate(st.session_state.chat_log):
                with st.chat_message(m["role"], avatar="🎤" if m.get("kind") == "voice" else None):
                    st.markdown(m["text"])
                    res, q = m.get("result"), m.get("question")
                    if res and res["intent"] == "unknown":      # normal chat: no command card
                        st.caption(f"💬 {res['read_by']}")
                    elif res:
                        st.dataframe(pd.DataFrame(_card_rows(res), columns=["", "value"]).set_index(""),
                                     use_container_width=True)
                        if m["answered"] is None:
                            y, n = st.columns(2)
                            for col, ans in ((y, "yes"), (n, "no")):
                                if col.button("✅ Yes" if ans == "yes" else "❌ No", key=f"conf_{i}_{ans}",
                                              use_container_width=True):
                                    _answer(m, res["token"], ans, "Yes" if ans == "yes" else "No")
                                    st.rerun()
                    elif q and m["answered"] is None:         # follow-up question: one button per option
                        cols = st.columns(len(q["options"]))
                        for col, opt in zip(cols, q["options"]):
                            if col.button(opt["label"], key=f"q_{i}_{opt['value']}", use_container_width=True):
                                _answer(m, q["token"], opt["value"], opt["label"])
                                st.rerun()
                        if q.get("free_text"):
                            st.caption("…or type your answer below.")
                    elif m.get("notif") and m["answered"] is None:   # on-hold task: done / snooze
                        cols = st.columns(len(m["notif_actions"]))
                        for col, act in zip(cols, m["notif_actions"]):
                            if col.button({"done": "✅ Done", "snooze": "⏰ Snooze 30 min"}.get(act, act),
                                          key=f"n_{i}_{act}", use_container_width=True):
                                r = requests.post(f"{API}/notifications/{m['notif']}/respond", headers=headers,
                                                  json={"action": act}, timeout=60)
                                m["answered"] = act
                                st.session_state.chat_log.append({"role": "assistant", "text": (
                                    {"done": "Marked it as done.", "snooze": "Okay, 30 more minutes."}.get(act, "Done.")
                                    if r.ok else f"⚠️ {r.json().get('detail', r.text)}")})
                                st.rerun()
            if st.session_state.chat_log and st.session_state.chat_log[-1]["role"] == "assistant":
                _speak(st.session_state.chat_log[-1]["text"], len(st.session_state.chat_log))

        audio = st.audio_input("🎤 Speak a command", key=f"mic_{st.session_state.mic_round}")
        if audio is not None:
            data = audio.getvalue()
            _ask("/voice/audio", {"audio_b64": base64.b64encode(data).decode(),
                                  "mime_type": audio.type or "audio/wav"}, "🎤 (transcribing…)", "voice")
            st.session_state.mic_round += 1        # fresh recorder for the next command
            st.rerun()
        waiting = _open_free_question()
        typed = st.chat_input("Type your answer…" if waiting else "Type a command…", key="chat_text")
        if typed:
            if waiting:                            # e.g. the reason for a reschedule
                _answer(waiting, waiting["question"]["token"], typed, typed)
            else:
                _ask("/voice/understand", {"text": typed}, typed, "text")
            st.rerun()
        c1, c2 = st.columns(2)
        c1.toggle("🔊 Read replies aloud", key="chat_speak")
        if c2.button("Clear chat", use_container_width=True):
            st.session_state.chat_log = []
            st.rerun()
