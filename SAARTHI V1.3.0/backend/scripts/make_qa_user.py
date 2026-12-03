"""Create (or reset the password of) the Firebase account the scheduler QA
suites sign in as: qa.scheduler@saarthi.test.

Run inside the API container, with the new password as the only argument:

    docker cp scripts/make_qa_user.py aura_api:/tmp/make_qa_user.py
    docker exec -e PYTHONPATH=/app -w /app aura_api python /tmp/make_qa_user.py '<new password>'

Then pass the same password to scripts/sched_qa.py and scripts/sched_e2e.py.
The suites reset this account's tasks, sessions and commitments on every run,
so never point them at a real user.
"""
import sys

from firebase_admin import auth

from core.firebase_auth import _initialize

UID = "qa-scheduler"
EMAIL = "qa.scheduler@saarthi.test"

_initialize()
password = sys.argv[1]
try:
    auth.get_user(UID)
    auth.update_user(UID, email=EMAIL, password=password)
    print("password reset for", EMAIL)
except auth.UserNotFoundError:
    auth.create_user(uid=UID, email=EMAIL, password=password, display_name="QA Scheduler")
    print("created", EMAIL)
