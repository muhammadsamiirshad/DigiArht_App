"""
Database access. The server calls the functions in supabase/migrations (0002 marketplace, 0006 reads);
each call is one statement, so each change is one transaction. Arguments are passed by name.

Two ways to reach the database, chosen by the settings:
  * "rest" (DB_MODE=rest, or DATABASE_URL empty): HTTPS to Supabase's REST endpoint, /rest/v1/rpc/<function>,
    with the service key. Use this on a Hugging Face Space, which blocks outgoing PostgreSQL ports.
  * "sql": a direct PostgreSQL connection (Supabase's Session pooler, or a local database for the tests).
"""
from __future__ import annotations

import json
from contextlib import contextmanager
from datetime import date, datetime
from decimal import Decimal
from typing import Any

import httpx

from .config import get_settings
from .errors import ApiError, from_db_message

_pool = None
_http: httpx.Client | None = None


class _J:
    """A value to send as jsonb."""
    __slots__ = ("v",)

    def __init__(self, v: Any):
        self.v = v


def jsonb(v: Any) -> _J:
    return _J(v)


def mode() -> str:
    s = get_settings()
    if s.db_mode in ("rest", "sql"):
        return s.db_mode
    return "sql" if s.database_url else "rest"


# --------------------------------------------------------------------------- direct PostgreSQL
def init_pool():
    global _pool, _http
    if mode() == "rest":
        if _http is None:
            _http = httpx.Client(timeout=30)
        return None
    if _pool is None:
        from psycopg.rows import dict_row
        from psycopg_pool import ConnectionPool
        _pool = ConnectionPool(
            get_settings().database_url, min_size=1, max_size=8, open=True,
            kwargs={"autocommit": True, "prepare_threshold": None, "row_factory": dict_row,
                    "options": "-c search_path=public,extensions"})
    return _pool


def close_pool():
    global _pool, _http
    if _pool is not None:
        _pool.close()
        _pool = None
    if _http is not None:
        _http.close()
        _http = None


@contextmanager
def connection():
    with init_pool().connection() as conn:
        yield conn


def _sql_value(v: Any) -> tuple[str, Any]:
    from psycopg.types.json import Jsonb
    if isinstance(v, _J):
        return "%s", Jsonb(v.v)
    if isinstance(v, float):
        return "%s", Decimal(repr(v))
    if isinstance(v, (list, tuple)):
        return "%s::text[]", list(v)
    return "%s", v


def _call_sql(fn: str, kwargs: dict) -> Any:
    import psycopg
    marks, values = [], []
    for k, v in kwargs.items():
        m, val = _sql_value(v)
        marks.append(f"{k} => {m}")
        values.append(val)
    with connection() as c:
        try:
            row = c.execute(f"select public.{fn}({', '.join(marks)}) as v", values).fetchone()
        except psycopg.Error as e:
            api = from_db_message(getattr(e.diag, "message_primary", None) or str(e))
            if api:
                raise api from None
            if isinstance(e, (psycopg.errors.InvalidTextRepresentation, psycopg.errors.DataException)):
                raise ApiError("BAD_INPUT") from None          # e.g. an id that is not a UUID
            raise
    v = row["v"] if row else None
    return float(v) if isinstance(v, Decimal) else v


# --------------------------------------------------------------------------- HTTPS (Supabase REST)
def _rest_value(v: Any) -> Any:
    if isinstance(v, _J):
        return v.v
    if isinstance(v, Decimal):
        return float(v)
    if isinstance(v, (date, datetime)):
        return v.isoformat()
    return v


def _rest_headers() -> dict:
    key = get_settings().supabase_service_key
    h = {"apikey": key, "Content-Type": "application/json", "Accept": "application/json"}
    if key.startswith("eyJ"):                  # legacy service_role JWT; new sb_secret_ keys go in apikey only
        h["Authorization"] = f"Bearer {key}"
    return h


def _call_rest(fn: str, kwargs: dict) -> Any:
    s = get_settings()
    if _http is None:
        init_pool()
    body = json.dumps({k: _rest_value(v) for k, v in kwargs.items()}, default=str)
    try:
        r = _http.post(f"{s.supabase_url.rstrip('/')}/rest/v1/rpc/{fn}", content=body, headers=_rest_headers())
    except httpx.HTTPError:
        raise ApiError("DATABASE_UNREACHABLE") from None
    if r.status_code >= 400:
        try:
            err = r.json()
        except ValueError:
            err = {}
        api = from_db_message(str(err.get("message", "")))
        if api:
            raise api
        if err.get("code") in ("22P02", "22003", "22007", "22008", "23514"):   # bad uuid / number / date, check failed
            raise ApiError("BAD_INPUT")
        raise RuntimeError(f"database call {fn} failed: {r.status_code} {r.text[:300]}")
    if not r.content:
        return None
    return r.json()


def call(fn: str, **kwargs: Any) -> Any:
    """select public.<fn>(name => value, ...): returns the function's single value (jsonb comes back as dicts/lists)."""
    return _call_rest(fn, kwargs) if mode() == "rest" else _call_sql(fn, kwargs)
