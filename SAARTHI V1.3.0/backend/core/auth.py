"""Legacy email/password login with our own HS256 JWTs.

The app signs in with Firebase. These local accounts exist for the Streamlit
dashboard and local testing only, so they are OFF unless AURA_LOCAL_AUTH=1
(AURA_DEBUG=1 turns them on too). When on, a token signed with SECRET_KEY is
accepted for any user id, so outside debug mode a real AURA_JWT_SECRET is required.
"""
import os
from datetime import datetime, timedelta, timezone
import bcrypt
from jose import jwt

_DEV_SECRET = "aura-secret-key-change-in-production"
DEBUG       = os.getenv("AURA_DEBUG", "0") == "1"
# Blank counts as unset: docker-compose passes unset variables through as "".
LOCAL_AUTH  = (os.getenv("AURA_LOCAL_AUTH") or ("1" if DEBUG else "0")) == "1"
SECRET_KEY  = os.getenv("AURA_JWT_SECRET") or _DEV_SECRET

if LOCAL_AUTH and not DEBUG and SECRET_KEY == _DEV_SECRET:
    raise RuntimeError(
        "AURA_LOCAL_AUTH=1 outside debug mode needs AURA_JWT_SECRET: the built-in "
        "development secret is public, so anyone could forge a login token."
    )
ALGORITHM = "HS256"
ACCESS_TOKEN_EXPIRE_MINUTES = 30


def hash_password(password: str) -> str:
    return bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()


def verify_password(plain: str, hashed: str) -> bool:
    return bcrypt.checkpw(plain.encode(), hashed.encode())


def create_access_token(user_id: str) -> str:
    expire = datetime.now(timezone.utc) + timedelta(minutes=ACCESS_TOKEN_EXPIRE_MINUTES)
    payload = {"sub": user_id, "exp": expire}
    return jwt.encode(payload, SECRET_KEY, algorithm=ALGORITHM)


def decode_token(token: str) -> str:
    payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
    return payload["sub"]