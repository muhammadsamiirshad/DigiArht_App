"""Marketplace service (INT-03, Appendix B): bids, deals; plus the transport cost estimate (FR-20)."""
from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field

from .. import auth, db, routing
from ..errors import ApiError

router = APIRouter(tags=["market"])


class BidBody(BaseModel):
    amount_per_40kg: int = Field(gt=0, le=1_000_000)


@router.post("/listings/{listing_id}/bids", status_code=201)
def place_bid(listing_id: str, body: BidBody, user: auth.User = Depends(auth.agent)):
    """UC-12: bid ID and the new highest amount (Fig. 4.10: 201 Created)."""
    auth.rate_limit(user.id, "bid", 20)
    return db.call("place_bid", p_agent=user.id, p_listing=listing_id, p_amount=body.amount_per_40kg)


@router.post("/deals/{deal_id}/confirm")
def confirm(deal_id: str, user: auth.User = Depends(auth.current_user)):
    """UC-07: deal status."""
    return db.call("confirm_deal", p_user=user.id, p_deal=deal_id)


class ReportBody(BaseModel):
    reason: str = Field(min_length=3, max_length=300)


@router.post("/deals/{deal_id}/report")
def report(deal_id: str, body: ReportBody, user: auth.User = Depends(auth.farmer)):
    """UC-08: listing status after the report."""
    return db.call("report_non_fulfilment", p_farmer=user.id, p_deal=deal_id, p_reason=body.reason.strip())


class TransportBody(BaseModel):
    listing_id: str
    origin_lat: float = Field(ge=-90, le=90)
    origin_lng: float = Field(ge=-180, le=180)
    rate_per_km: float = Field(ge=0, le=100_000)


@router.post("/transport-estimate")
def transport_estimate(body: TransportBody, user: auth.User = Depends(auth.current_user)):
    """UC-11: road distance to the listing's rough location (PR-02) x the agent's rate per km.
    After a deal, the exact location is used for the agent of that deal."""
    row = db.call("srv_transport_point", p_user=user.id, p_listing=body.listing_id)
    km, provider, approximate = routing.road_distance_km((body.origin_lat, body.origin_lng), (row["lat"], row["lng"]))
    return {"distance_km": km, "rate_per_km": body.rate_per_km, "cost": round(km * body.rate_per_km),
            "provider": provider, "approximate": approximate}
