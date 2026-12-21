"""
Quick grain check (phase 1 demo): photos -> the same checks, the same v2 grading pipeline and the same price
service as a listing, but nothing is saved and no listing is made. Lets the team show the models working on
live photos as many times as needed, without filling the marketplace with test listings.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, File, Form, UploadFile

from .. import auth, state
from ..config import get_settings
from ..errors import ApiError
from ..grading.engine import abc
from .listings import grade_reply, market_estimate, read_checked_photos

router = APIRouter(tags=["check"])


@router.post("/grade-check")
def grade_check(photos: list[UploadFile] = File(...), lat: float | None = Form(default=None),
                lng: float | None = Form(default=None), user: auth.User = Depends(auth.current_user)):
    s = get_settings()
    auth.rate_limit(user.id, "grade", s.grade_limit_per_minute)
    if not 1 <= len(photos) <= s.max_photos:
        raise ApiError("TOO_MANY_PHOTOS" if photos else "TOO_FEW_PHOTOS", {"required": 1})
    if (lat is None) != (lng is None) or (lat is not None and not (-90 <= lat <= 90 and -180 <= lng <= 180)):
        raise ApiError("BAD_INPUT", {"field": "location"})
    engine = state.get_engine()
    result = engine.grade(read_checked_photos(engine, photos))
    price, _ = market_estimate(abc(result["probabilities"]), lat, lng)
    return {**grade_reply(result), "price": price, "saved": False}
