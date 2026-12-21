"""Administrator actions (UC-13, UC-14; FR-29, FR-30; INT-10). Each is checked and logged (SEC-11)."""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from .. import auth, db, storage
from ..errors import ApiError

router = APIRouter(prefix="/admin", tags=["admin"])

EDITABLE_SETTINGS = {"fulfilment_window_hours": (1, 720), "penalty_days": (0, 365), "photos_required": (1, 6),
                     "min_bid_increment": (1, 5000), "max_bid": (1000, 1_000_000), "rating_penalty": (0, 5),
                     "rating_reward": (0, 1), "rate_stale_days": (0, 30), "retention_days": (30, 3650)}


@router.get("/verifications/{submission_id}/documents")
def documents(submission_id: str, user: auth.User = Depends(auth.admin)):
    """SEC-08: short-lived links (5 minutes) to a submission's identity documents."""
    s = db.call("srv_submission_documents", p_submission=submission_id)
    if s["deleted"]:
        return {"documents": [], "deleted": True}
    urls = storage.signed_urls("agent-docs", s["paths"], 300)
    return {"documents": [{"name": p.rsplit("/", 1)[-1].split("-")[0], "url": u}
                          for p, u in zip(s["paths"], urls)]}


class Decision(BaseModel):
    decision: Literal["approve", "reject"]
    note: str | None = Field(default=None, max_length=300)


@router.post("/verifications/{submission_id}")
def review(submission_id: str, body: Decision, user: auth.User = Depends(auth.admin)):
    """UC-13: submission status."""
    if body.decision == "reject" and not (body.note or "").strip():
        raise ApiError("BAD_INPUT", {"field": "note"})
    status = db.call("review_submission", p_admin=user.id, p_submission=submission_id,
                     p_approve=body.decision == "approve", p_note=body.note)
    return {"status": status}


class Suspension(BaseModel):
    reason: str = Field(min_length=3, max_length=300)
    duration_days: int = Field(ge=1, le=3650)


@router.post("/users/{user_id}/suspend")
def suspend(user_id: str, body: Suspension, user: auth.User = Depends(auth.admin)):
    """UC-14: account status (suspended until a date)."""
    until = datetime.now(timezone.utc) + timedelta(days=body.duration_days)
    db.call("suspend_account", p_admin=user.id, p_user=user_id, p_until=until, p_reason=body.reason)
    return {"status": "suspended", "suspended_until": until.isoformat()}


class Lift(BaseModel):
    reason: str | None = Field(default=None, max_length=300)


@router.post("/users/{user_id}/unsuspend")
def unsuspend(user_id: str, body: Lift, user: auth.User = Depends(auth.admin)):
    db.call("suspend_account", p_admin=user.id, p_user=user_id, p_until=None, p_reason=body.reason)
    return {"status": "active"}


class Rate(BaseModel):
    market: str = "Okara"
    rate_low: int = Field(gt=0, le=100_000)
    rate_high: int = Field(gt=0, le=100_000)
    rate_date: date
    note: str | None = Field(default=None, max_length=200)


@router.post("/market-rates")
def add_rate(body: Rate, user: auth.User = Depends(auth.admin)):
    """Current market data (VAR-12, FR-33): today's grade A rate at the market."""
    if body.rate_date > date.today():
        raise ApiError("BAD_RATE")
    market_id = db.call("srv_market_id", p_name=body.market)
    if market_id is None:
        raise ApiError("BAD_INPUT", {"field": "market"})
    rid = db.call("add_market_rate", p_admin=user.id, p_market=market_id, p_low=body.rate_low, p_high=body.rate_high,
                  p_date=body.rate_date, p_note=body.note)
    return {"id": str(rid)}


class SettingBody(BaseModel):
    value: float


@router.put("/settings/{key}")
def set_setting(key: str, body: SettingBody, user: auth.User = Depends(auth.admin)):
    """FR-24 and other rules that can change without an app release (NFR-10)."""
    if key not in EDITABLE_SETTINGS:
        raise ApiError("BAD_INPUT", {"field": "key"})
    lo, hi = EDITABLE_SETTINGS[key]
    if not lo <= body.value <= hi:
        raise ApiError("BAD_INPUT", {"field": "value", "min": lo, "max": hi})
    v = int(body.value) if float(body.value).is_integer() else body.value
    db.call("srv_set_setting", p_admin=user.id, p_key=key, p_value=db.jsonb(v))
    return {"key": key, "value": v}
