"""
Farmer side (Appendix B): grade (INT-01), price (INT-02), accept a bid; plus publish / withdraw / photos.
"""
from __future__ import annotations

import json
from datetime import date

from fastapi import APIRouter, Depends, File, Form, UploadFile
from pydantic import BaseModel

from .. import auth, db, state, storage
from ..config import get_settings
from ..errors import ApiError
from ..grading.engine import abc, jpeg_for_storage, open_photo
from ..price import service as price_service

router = APIRouter(prefix="/listings", tags=["listings"])


def _own_listing(listing_id: str, farmer_id: str) -> dict:
    row = db.call("srv_listing", p_listing=listing_id)
    if row is None or str(row["farmer_id"]) != farmer_id:
        raise ApiError("LISTING_NOT_FOUND")
    return row


def read_checked_photos(engine, photos: list[UploadFile]) -> list:
    """Open each upload and run the photo checks (FR-09); all photos are checked before any is rejected."""
    s = get_settings()
    images, rejected = [], []
    for i, f in enumerate(photos):
        data = f.file.read(s.max_photo_bytes + 1)
        if len(data) > s.max_photo_bytes:
            raise ApiError("BAD_PHOTO", {"index": i, "reason": "too_large"})
        try:
            img = open_photo(data)
        except Exception:
            raise ApiError("BAD_PHOTO", {"index": i, "reason": "not_an_image"}) from None
        reasons, measured = engine.check_photo(img)
        if reasons:
            rejected.append({"index": i, "reasons": reasons, "measured": measured})
        images.append(img)
    if rejected:
        raise ApiError("PHOTO_REJECTED", {"photos": rejected})
    return images


def grade_reply(result: dict) -> dict:
    return {
        "grade": result["grade"],
        "quality_score": result["quality_score"],
        "probabilities": result["probabilities"],
        "flags": result["flags"],
        "sample_results": [{"photo": i + 1, "grade": p["grade"], "confidence": round(p["confidence"], 3),
                            "checked_by_referee": p["escalated"]} for i, p in enumerate(result["sample_predictions"])],
        "model_version": result["model_version"],
        "latency_ms": result["latency_ms"],
    }


@router.post("/{listing_id}/grade")
def grade_listing(listing_id: str, photos: list[UploadFile] = File(...), meta: str = Form(default="{}"),
                  user: auth.User = Depends(auth.farmer)):
    """UC-03: photos -> checks (FR-09) -> v2 pipeline per photo (FR-31) -> combined grade (FR-32) -> saved,
    never changed (FR-11). Reply (DIR-03): grade, quality score, result for each photo, model version."""
    s = get_settings()
    auth.rate_limit(user.id, "grade", s.grade_limit_per_minute)
    listing = _own_listing(listing_id, user.id)
    if listing["status"] != "draft":
        raise ApiError("LISTING_NOT_DRAFT")
    if listing["graded"]:
        raise ApiError("ALREADY_GRADED")
    required = int(db.call("setting_num", p_key="photos_required", p_default=3))
    if len(photos) != required:
        raise ApiError("TOO_FEW_PHOTOS" if len(photos) < required else "TOO_MANY_PHOTOS", {"required": required})
    try:
        capture = json.loads(meta) if meta else {}
        if not isinstance(capture, dict):
            raise ValueError
    except ValueError:
        raise ApiError("BAD_INPUT", {"field": "meta"}) from None
    captured_at = capture.get("captured_at") if isinstance(capture.get("captured_at"), list) else []
    device_model = str(capture.get("device_model") or "")[:80] or None

    engine = state.get_engine()
    images = read_checked_photos(engine, photos)
    result = engine.grade(images)

    saved = []
    for i, img in enumerate(images):
        path = f"{user.id}/{listing_id}/{result['model_version']}-{i + 1}.jpg"
        storage.upload("grain-photos", path, jpeg_for_storage(img, s.stored_photo_max_side))
        saved.append({"path": path, "captured_at": captured_at[i] if i < len(captured_at) else None,
                      "device_model": device_model})

    db.call("save_grade_result", p_listing=listing_id, p_farmer=user.id, p_model_version=result["model_version"],
            p_grade=result["grade"], p_quality=result["quality_score"], p_probabilities=db.jsonb(result["probabilities"]),
            p_flags=db.jsonb(result["flags"]), p_sample_predictions=db.jsonb(result["sample_predictions"]),
            p_images=db.jsonb(saved))
    return {"listing_id": listing_id, **grade_reply(result)}


def market_estimate(probs_abc: dict, lat: float | None, lng: float | None) -> tuple[dict, dict]:
    """The price service for a place (UC-04): nearest market, its latest rate or stored AMIS price (FR-33)."""
    inputs = db.call("srv_market_inputs", p_lat=lat, p_lng=lng)
    market = inputs.get("market")
    est = price_service.estimate(probs_abc, inputs.get("rate"), inputs.get("stored"), state.outlook,
                                 market["name"] if market else "-", date.today(), int(inputs.get("stale_days", 2)))
    return est, inputs


def _price(listing: dict) -> dict:
    probs = db.call("srv_grade_probabilities", p_listing=listing["id"])
    if probs is None:
        raise ApiError("LISTING_NOT_GRADED")
    est, inputs = market_estimate(abc(probs), listing["lat"], listing["lng"])
    if est["available"]:
        rate = inputs.get("rate")
        est["estimate_id"] = str(db.call(
            "save_price_estimate", p_listing=str(listing["id"]), p_market=inputs["market"]["id"],
            p_rate=rate["id"] if rate else None, p_low=est["price_low"], p_high=est["price_high"],
            p_factors=db.jsonb(est["factors"]), p_is_stale=est["is_stale"], p_model_version=est["model_version"],
            p_result=db.jsonb(json.loads(json.dumps(est, default=str)))))
    return est


@router.post("/{listing_id}/price")
def price_listing(listing_id: str, user: auth.User = Depends(auth.farmer)):
    """UC-04 / INT-02: price range per 40 kg, main reasons, older-data mark, model version."""
    listing = _own_listing(listing_id, user.id)
    if listing["status"] not in ("draft", "active"):
        raise ApiError("LISTING_NOT_ACTIVE")
    est = _price(listing)
    if not est["available"]:
        raise ApiError("NO_MARKET_DATA")
    return est


@router.post("/{listing_id}/publish")
def publish(listing_id: str, user: auth.User = Depends(auth.farmer)):
    db.call("publish_listing", p_farmer=user.id, p_listing=listing_id)
    return {"status": "active"}


@router.post("/{listing_id}/withdraw")
def withdraw(listing_id: str, user: auth.User = Depends(auth.farmer)):
    db.call("withdraw_listing", p_farmer=user.id, p_listing=listing_id)
    return {"status": "withdrawn"}


class AcceptBody(BaseModel):
    bid_id: str


@router.post("/{listing_id}/accept")
def accept(listing_id: str, body: AcceptBody, user: auth.User = Depends(auth.farmer)):
    """UC-05: deal ID and the end of the fulfilment window."""
    return db.call("accept_bid", p_farmer=user.id, p_listing=listing_id, p_bid=body.bid_id)


@router.get("/{listing_id}/photos")
def photos(listing_id: str, user: auth.User = Depends(auth.current_user)):
    """Short-lived links to the graded photos: the farmer, agents while the listing is Active, the deal's agent."""
    paths = db.call("srv_photo_paths", p_user=user.id, p_listing=listing_id)
    return {"urls": storage.signed_urls("grain-photos", paths, 600)}
