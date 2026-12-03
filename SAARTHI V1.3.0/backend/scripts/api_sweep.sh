#!/usr/bin/env bash
# Full backend endpoint sweep against a running API with real Firebase tokens.
B=http://localhost:8000
A="Authorization: Bearer $(cat /tmp/e2e_token.txt)"
BOB="Authorization: Bearer $(cat /tmp/e2e_token_bob.txt)"
J="Content-Type: application/json"
# Bookings and moves must be in the future (the API refuses the past), so
# they go two days ahead of today rather than on a fixed date.
FUT=$(python3 -c 'import datetime;print((datetime.date.today()+datetime.timedelta(days=2)).isoformat())')

pass=0; fail=0
declare -a FAILURES

# check <label> <expected-status> <actual-status> [extra-condition-desc] [cond-result]
ck() {
  local label="$1" want="$2" got="$3" cond="${4:-}" condok="${5:-yes}"
  if [ "$got" = "$want" ] && [ "$condok" = "yes" ]; then
    printf "  \033[32mPASS\033[0m  %-52s %s\n" "$label" "$got"; pass=$((pass+1))
  else
    printf "  \033[31mFAIL\033[0m  %-52s got=%s want=%s %s\n" "$label" "$got" "$want" "$cond"
    fail=$((fail+1)); FAILURES+=("$label (got $got want $want) $cond")
  fi
}

sc() { curl -s -o /tmp/body.json -w "%{http_code}" "$@"; }
body() { cat /tmp/body.json; }

echo "══════════ AUTH ══════════"
ck "GET /  (public, no auth)"            200 "$(sc $B/)"
ck "GET /tasks  no header"               401 "$(sc $B/tasks)"
ck "GET /tasks  malformed token"         401 "$(sc -H 'Authorization: Bearer nonsense' $B/tasks)"
ck "GET /tasks  valid token"             200 "$(sc -H "$A" $B/tasks)"

echo "══════════ TASK CRUD ══════════"
ST=$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{
  "title":"Write capstone report","category":"deep_work","energy_requirement":"peak",
  "estimated_duration":120,"priority":9,"deadline":"2026-09-08T18:00:00+05:30",
  "description":"final draft"}')
TID=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('id',''))" 2>/dev/null)
HASALL=$(python3 -c "
import json;d=json.load(open('/tmp/body.json'))
need={'id','title','description','category','energy_requirement','estimated_duration','actual_duration','priority','deadline','status','procrastination_count','reschedule_count','skip_count','created_at','updated_at','started_at','completed_at'}
print('yes' if need<=set(d) else 'no:'+str(sorted(need-set(d))))" 2>/dev/null)
ck "POST /tasks  valid"                  201 "$ST" "TaskRead complete? $HASALL" "$([ "$HASALL" = yes ] && echo yes || echo no)"
# Only a title is required since the intents work: admin / medium / 120 min by default.
ST=$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"defaults only"}')
DEF=$(python3 -c "import json;d=json.load(open('/tmp/body.json'));print(d.get('category'),d.get('energy_requirement'),d.get('estimated_duration'),d.get('id',''))" 2>/dev/null)
ck "POST /tasks  title only -> defaults"   201 "$ST" "got: $DEF" "$([[ "$DEF" == "admin medium 120 "* ]] && echo yes || echo no)"
sc -H "$A" -X DELETE "$B/tasks/${DEF##* }" >/dev/null
ck "POST /tasks  bad enum value"         422 "$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"x","category":"nope","energy_requirement":"low","estimated_duration":30}')"
ck "POST /tasks  duration 0 (gt=0)"      422 "$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"x","category":"admin","energy_requirement":"low","estimated_duration":0}')"
ck "POST /tasks  empty title"            422 "$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"","category":"admin","energy_requirement":"low","estimated_duration":30}')"
ck "GET /tasks/{id}"                     200 "$(sc -H "$A" $B/tasks/$TID)"
ck "GET /tasks/{malformed-uuid}"         422 "$(sc -H "$A" $B/tasks/not-a-uuid)"
ck "GET /tasks/{unknown-uuid}"           404 "$(sc -H "$A" $B/tasks/00000000-0000-0000-0000-000000000000)"
ck "PATCH /tasks/{id}  priority"         200 "$(sc -H "$A" -H "$J" -X PATCH $B/tasks/$TID -d '{"priority":4}')"
NEWP=$(python3 -c "import json;print(json.load(open('/tmp/body.json'))['priority'])" 2>/dev/null)
ck "PATCH persisted priority=4"          200 "$(sc -H "$A" $B/tasks/$TID)" "priority=$NEWP" "$([ "$NEWP" = 4 ] && echo yes || echo no)"
ck "PATCH /tasks/{id}  empty body"       422 "$(sc -H "$A" -H "$J" -X PATCH $B/tasks/$TID -d '{}')"
ck "PATCH /tasks/{id}  bad priority 99"  422 "$(sc -H "$A" -H "$J" -X PATCH $B/tasks/$TID -d '{"priority":99}')"

echo "══════════ STATE MACHINE ══════════"
ck "PATCH transition draft->completed"   422 "$(sc -H "$A" -H "$J" -X PATCH $B/tasks/$TID/transition -d '{"to_status":"completed"}')"
ck "PATCH transition draft->scheduled"   200 "$(sc -H "$A" -H "$J" -X PATCH $B/tasks/$TID/transition -d '{"to_status":"scheduled"}')"
ck "GET /tasks/{id}/history"             200 "$(sc -H "$A" $B/tasks/$TID/history)"
NEV=$(python3 -c "import json;print(len(json.load(open('/tmp/body.json'))))" 2>/dev/null)
ck "history has >=2 events"              200 "$(sc -H "$A" $B/tasks/$TID/history)" "events=$NEV" "$([ "${NEV:-0}" -ge 2 ] && echo yes || echo no)"

echo "══════════ COMMITMENTS ══════════"
SC1=$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"Lecture","recurrence":"weekly","weekday":0,"start_minute":540,"end_minute":720}')
CID=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('id',''))" 2>/dev/null)
ck "POST /schedule/commitments weekly"   201 "$SC1"
ck "POST commitments weekly, no weekday" 422 "$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"x","recurrence":"weekly","start_minute":540,"end_minute":600}')"
ck "POST commitments end<=start"         422 "$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"x","recurrence":"weekly","weekday":1,"start_minute":600,"end_minute":600}')"
ck "POST commitments one_time no date"   422 "$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"x","recurrence":"one_time","start_minute":540,"end_minute":600}')"
SC2=$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"Standup","recurrence":"daily","start_minute":1020,"end_minute":1050}')
# Kept so it can be deleted at the end: left behind, it made every later run
# count one commitment too many.
CID2=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('id',''))" 2>/dev/null)
ck "POST commitments daily (ok)"         201 "$SC2"
ck "POST commitments weekday 7 (le=6)"   422 "$(sc -H "$A" -H "$J" -X POST $B/schedule/commitments -d '{"title":"x","recurrence":"weekly","weekday":7,"start_minute":540,"end_minute":600}')"
ck "GET /schedule/commitments"           200 "$(sc -H "$A" $B/schedule/commitments)"
NC=$(python3 -c "import json;print(len(json.load(open('/tmp/body.json'))))" 2>/dev/null)
ck "commitments count == 2"              200 "$(sc -H "$A" $B/schedule/commitments)" "n=$NC" "$([ "${NC:-0}" = 2 ] && echo yes || echo no)"

echo "══════════ SCHEDULING ══════════"
ck "POST /schedule/cpsat  (no body)"     200 "$(sc -H "$A" -X POST $B/schedule/cpsat)"
STATUS=$(python3 -c "import json;print(json.load(open('/tmp/body.json'))['solve_status'])" 2>/dev/null)
NSCH=$(python3 -c "import json;print(len(json.load(open('/tmp/body.json'))['scheduled']))" 2>/dev/null)
ck "cpsat solve_status OPTIMAL/FEASIBLE" 200 "$(sc -H "$A" -X POST $B/schedule/cpsat)" "status=$STATUS n=$NSCH" "$([ "$STATUS" = OPTIMAL ] || [ "$STATUS" = FEASIBLE ] && echo yes || echo no)"
ck "POST /schedule/cpsat  with task_ids" 200 "$(sc -H "$A" -H "$J" -X POST $B/schedule/cpsat -d "{\"task_ids\":[\"$TID\"]}")"
ck "GET /schedule/day"                   200 "$(sc -H "$A" "$B/schedule/day")"
SD=$(python3 -c "
import json;d=json.load(open('/tmp/body.json'))
need={'behavioral_score','completion_prob','procrastination_risk'}
print('yes' if all(need<=set(e) for e in d['booked_slots']) else 'no')" 2>/dev/null)
ck "/schedule/day slots carry ML scores" 200 "$(sc -H "$A" "$B/schedule/day")" "$SD" "$([ "$SD" = yes ] && echo yes || echo no)"
ck "GET /schedule/day?date="             200 "$(sc -H "$A" "$B/schedule/day?date=2026-09-08")"
ck "GET /schedule/suggest/{id}"          200 "$(sc -H "$A" $B/schedule/suggest/$TID)"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/book -d "{\"task_id\":\"$TID\",\"slot_start\":\"${FUT}T10:00:00+05:30\",\"slot_end\":\"${FUT}T10:00:00+05:30\"}")
ck "POST /schedule/book  end<=start" 422 "$S"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/book -d "{\"task_id\":\"$TID\",\"slot_start\":\"${FUT}T10:00:00+05:30\",\"slot_end\":\"${FUT}T11:00:00+05:30\"}")
SLOT=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('slot_id',''))" 2>/dev/null)
ck "POST /schedule/book  valid" 200 "$S"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/book -d "{\"task_id\":\"$TID\",\"slot_start\":\"${FUT}T10:30:00+05:30\",\"slot_end\":\"${FUT}T11:30:00+05:30\"}")
ck "POST /schedule/book  overlapping" 409 "$S"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/preference/move -d "{\"slot_id\":\"$SLOT\",\"new_start\":\"${FUT}T14:00:00+05:30\",\"new_end\":\"${FUT}T15:00:00+05:30\"}")
ck "POST /preference/move  valid" 200 "$S"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/preference/move -d "{\"slot_id\":\"$SLOT\",\"new_start\":\"${FUT}T15:00:00+05:30\",\"new_end\":\"${FUT}T14:00:00+05:30\"}")
ck "POST /preference/move  bad range" 422 "$S"
S=$(sc -H "$A" -H "$J" -X POST $B/schedule/preference/move -d "{\"slot_id\":\"00000000-0000-0000-0000-000000000000\",\"new_start\":\"${FUT}T14:00:00+05:30\",\"new_end\":\"${FUT}T15:00:00+05:30\"}")
ck "POST /preference/move  unknown slot" 404 "$S"

echo "══════════ OUTCOMES ══════════"
ck "POST /tasks/{id}/complete"           200 "$(sc -H "$A" -X POST $B/tasks/$TID/complete)"
DUR=$(python3 -c "import json;print(json.load(open('/tmp/body.json'))['actual_duration'])" 2>/dev/null)
ck "completed w/o start -> duration null" 200 "$(sc -H "$A" $B/tasks/$TID)" "actual_duration=$DUR" "$([ "$DUR" = None ] || [ "$DUR" = null ] && echo yes || echo no)"
ck "POST /complete again (idempotent)"   200 "$(sc -H "$A" -X POST $B/tasks/$TID/complete)"
T2=$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"Skippable","category":"admin","energy_requirement":"low","estimated_duration":30,"priority":2}')
TID2=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('id',''))" 2>/dev/null)
ck "POST /tasks/{id}/skip"               200 "$(sc -H "$A" -X POST $B/tasks/$TID2/skip)"
SKC=$(python3 -c "import json;d=json.load(open('/tmp/body.json'));print(d['skip_count'],d['procrastination_count'])" 2>/dev/null)
ck "skip bumped both counters"           200 "$(sc -H "$A" $B/tasks/$TID2)" "counts=$SKC" "$([ "$SKC" = "1 1" ] && echo yes || echo no)"
T3=$(sc -H "$A" -H "$J" -X POST $B/tasks -d '{"title":"Postponable","category":"personal","energy_requirement":"medium","estimated_duration":40,"priority":3}')
TID3=$(python3 -c "import json;print(json.load(open('/tmp/body.json')).get('id',''))" 2>/dev/null)
ck "POST /tasks/{id}/postpone"           200 "$(sc -H "$A" -X POST $B/tasks/$TID3/postpone)"

echo "══════════ ML / ANALYTICS / NUDGE ══════════"
ck "POST /nudge/evaluate  valid"         200 "$(sc -H "$A" -H "$J" -X POST $B/nudge/evaluate -d '{"heart_rate":95,"hrv_ms":42,"app_switches":12,"screen_time_hours":4.5,"minutes_since_break":110}')"
ck "POST /nudge/evaluate  hr out of rng" 422 "$(sc -H "$A" -H "$J" -X POST $B/nudge/evaluate -d '{"heart_rate":900,"hrv_ms":42}')"
ck "POST /ml/predict"                    200 "$(sc -H "$A" -X POST "$B/ml/predict?task_id=$TID")"
ck "POST /ml/predict/procrastination"    200 "$(sc -H "$A" -X POST "$B/ml/predict/procrastination?task_id=$TID")"
# The old check here passed on any 200, which hid that training could never find
# a row. Now the body must be a known outcome, and "not enough data" must say how
# many rows were found. Successful training is proven in test_ml.py, which can
# seed enough resolved tasks.
ST=$(sc -H "$A" -X POST $B/ml/train)
TR=$(python3 -c "
import json;d=json.load(open('/tmp/body.json'))
ok=d.get('status')=='trained' or (d.get('status')=='not enough data' and 'got' in d.get('message',''))
print('yes' if ok else 'no:'+json.dumps(d))" 2>/dev/null)
ck "POST /ml/train  known outcome"       200 "$ST" "$TR" "$([ "$TR" = yes ] && echo yes || echo no)"
ST=$(sc -H "$A" -X POST $B/ml/train/procrastination)
TR=$(python3 -c "
import json;d=json.load(open('/tmp/body.json'))
print('yes' if d.get('status') in ('trained','not enough data') else 'no:'+json.dumps(d))" 2>/dev/null)
ck "POST /ml/train/procrastination"      200 "$ST" "$TR" "$([ "$TR" = yes ] && echo yes || echo no)"
ST=$(sc -H "$A" $B/ml/status)
MS=$(python3 -c "
import json;d=json.load(open('/tmp/body.json'))
need={'model_source','resolved_tasks','min_samples','completion_model','procrastination_model'}
print('yes' if need<=set(d) and d['model_source'] in ('personal','fallback') else 'no:'+json.dumps(d))" 2>/dev/null)
ck "GET /ml/status"                      200 "$ST" "$MS" "$([ "$MS" = yes ] && echo yes || echo no)"
ck "POST /analytics/profile/build"       200 "$(sc -H "$A" -X POST $B/analytics/profile/build)"
ck "GET /analytics/profile"              200 "$(sc -H "$A" $B/analytics/profile)"
ck "POST /ml/retrain (celery+redis)"     200 "$(sc -H "$A" -X POST $B/ml/retrain)"
ck "POST /ml/update-profiles (celery)"   200 "$(sc -H "$A" -X POST $B/ml/update-profiles)"

echo "══════════ CROSS-USER ISOLATION ══════════"
ck "bob: own task list is empty"         200 "$(sc -H "$BOB" $B/tasks)"
BN=$(python3 -c "import json;print(len(json.load(open('/tmp/body.json'))))" 2>/dev/null)
ck "bob sees 0 tasks (not alice's)"      200 "$(sc -H "$BOB" $B/tasks)" "n=$BN" "$([ "${BN:-1}" = 0 ] && echo yes || echo no)"
ck "bob GET alice's task -> 404"         404 "$(sc -H "$BOB" $B/tasks/$TID)"
ck "bob PATCH alice's task -> 404"       404 "$(sc -H "$BOB" -H "$J" -X PATCH $B/tasks/$TID -d '{"priority":1}')"
ck "bob DELETE alice's task -> 404"      404 "$(sc -H "$BOB" -X DELETE $B/tasks/$TID)"
ck "bob complete alice's task -> 422/404" 422 "$(sc -H "$BOB" -X POST $B/tasks/$TID/complete)"
ck "bob sees 0 commitments"              200 "$(sc -H "$BOB" $B/schedule/commitments)"
BC=$(python3 -c "import json;print(len(json.load(open('/tmp/body.json'))))" 2>/dev/null)
ck "bob commitments == 0"                200 "$(sc -H "$BOB" $B/schedule/commitments)" "n=$BC" "$([ "${BC:-1}" = 0 ] && echo yes || echo no)"
ck "bob DELETE alice's commitment ->404" 404 "$(sc -H "$BOB" -X DELETE $B/schedule/commitments/$CID)"

echo "══════════ DELETES ══════════"
ck "DELETE /schedule/commitments/{id}"   204 "$(sc -H "$A" -X DELETE $B/schedule/commitments/$CID)"
ck "DELETE same commitment again"        404 "$(sc -H "$A" -X DELETE $B/schedule/commitments/$CID)"
ck "DELETE daily commitment (cleanup)"   204 "$(sc -H "$A" -X DELETE $B/schedule/commitments/$CID2)"
ck "DELETE /tasks/{id}"                  204 "$(sc -H "$A" -X DELETE $B/tasks/$TID3)"
ck "GET deleted task -> 404"             404 "$(sc -H "$A" $B/tasks/$TID3)"
ck "DELETE /tasks/{unknown}"             404 "$(sc -H "$A" -X DELETE $B/tasks/00000000-0000-0000-0000-000000000000)"
ck "DELETE /schedule/slots"              200 "$(sc -H "$A" -X DELETE $B/schedule/slots)"

echo ""
echo "════════════════════════════════════════════"
echo "  PASSED: $pass    FAILED: $fail"
if [ $fail -gt 0 ]; then
  echo ""; echo "  Failures:"
  for f in "${FAILURES[@]}"; do echo "   - $f"; done
fi
echo "════════════════════════════════════════════"
[ $fail -eq 0 ]
