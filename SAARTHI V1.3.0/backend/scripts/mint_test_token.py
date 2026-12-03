"""Mint a real Firebase ID token for end-to-end API testing.

Two steps, because the Admin SDK can only create *custom* tokens:
  1. admin.auth.create_custom_token(uid)  -> a custom token
  2. POST to identitytoolkit signInWithCustomToken -> a real ID token

The resulting ID token is exactly what the Flutter app sends, so the backend
verifies it through the same code path as production traffic.
"""
import json
import sys
import urllib.request

import firebase_admin
from firebase_admin import auth

from core.firebase_auth import _initialize

WEB_API_KEY = sys.argv[1]
UID = sys.argv[2] if len(sys.argv) > 2 else "e2e-test-user"
EMAIL = sys.argv[3] if len(sys.argv) > 3 else "e2e@test.local"

_initialize()

# Ensure the Firebase user exists, so claims carry an email like a real signup.
try:
    user = auth.get_user(UID)
except auth.UserNotFoundError:
    user = auth.create_user(uid=UID, email=EMAIL, display_name="E2E Test User")

custom = auth.create_custom_token(UID).decode()

req = urllib.request.Request(
    f"https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key={WEB_API_KEY}",
    data=json.dumps({"token": custom, "returnSecureToken": True}).encode(),
    headers={"Content-Type": "application/json"},
)
with urllib.request.urlopen(req) as resp:
    body = json.load(resp)

print(body["idToken"])
