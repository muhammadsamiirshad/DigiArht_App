"""
Every request carries the user's Supabase sign-in token (SEC-02). The server checks the
token's signature, then reads the user's role and suspension status from the database.
"""
from __future__ import annotations

import threading
import time
from dataclasses import dataclass

import jwt
from fastapi import Depends, Header

from . import db
from .config import get_settings
from .errors import ApiError

_jwks_client: jwt.PyJWKClient | None = None


def _jwks() -> jwt.PyJWKClient:
    global _jwks_client
    if _jwks_client is None:
        url = get_settings().supabase_url.rstrip("/") + "/auth/v1/.well-known/jwks.json"
        _jwks_client = jwt.PyJWKClient(url, cache_keys=True, lifespan=3600)
    return _jwks_client


def verify_token(token: str) -> dict:
    s = get_settings()
    try:
        alg = jwt.get_unverified_header(token).get("alg", "")
        if alg == "HS256":
            if not s.supabase_jwt_secret:
                raise ApiError("UNAUTHENTICATED")
            key = s.supabase_jwt_secret
        else:                                   # ES256 / RS256 signing keys (current Supabase default)
            key = _jwks().get_signing_key_from_jwt(token).key
        return jwt.decode(token, key, algorithms=["HS256", "ES256", "RS256"], audience="authenticated",
                          options={"require": ["exp", "sub"]})
    except ApiError:
        raise
    except Exception:
        raise ApiError("UNAUTHENTICATED") from None


@dataclass(frozen=True)
class User:
    id: str
    role: str
    language: str


# --- simple per-user rate limit (one server instance) -------------------------
_hits: dict[tuple[str, str], list[float]] = {}
_lock = threading.Lock()


def rate_limit(user_id: str, bucket: str, per_minute: int):
    now = time.monotonic()
    with _lock:
        q = [t for t in _hits.get((user_id, bucket), []) if now - t < 60]
        if len(q) >= per_minute:
            raise ApiError("RATE_LIMITED")
        q.append(now)
        _hits[(user_id, bucket)] = q


def current_user(authorization: str = Header(default="")) -> User:
    if not authorization.lower().startswith("bearer "):
        raise ApiError("UNAUTHENTICATED")
    claims = verify_token(authorization[7:].strip())
    uid = claims["sub"]
    rate_limit(uid, "all", get_settings().rate_limit_per_minute)
    p = db.call("srv_user", p_user=uid)
    if p is None:
        raise ApiError("PROFILE_NOT_FOUND")
    if p["suspended"]:
        raise ApiError("ACCOUNT_SUSPENDED")
    return User(id=uid, role=p["role"], language=p["language"])


def require(role: str):
    def dep(user: User = Depends(current_user)) -> User:
        if user.role != role:
            raise ApiError({"farmer": "NOT_A_FARMER", "agent": "NOT_AN_AGENT", "admin": "NOT_ADMIN"}[role])
        return user
    return dep


farmer = require("farmer")
agent = require("agent")
admin = require("admin")
