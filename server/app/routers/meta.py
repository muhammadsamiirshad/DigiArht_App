from datetime import date

from fastapi import APIRouter, Depends

from .. import auth, db, state
from ..config import get_settings
from ..grading import quality

router = APIRouter(tags=["meta"])


@router.get("/health")
def health():
    return {"ok": True, "grading_model": state.engine.version if state.engine else None,
            "grading_error": state.load_error, "outlook_model": state.outlook.version if state.outlook else None}


@router.get("/config")
def app_config(user: auth.User = Depends(auth.current_user)):
    """Values the app reads at start-up, so they change without an app release (NFR-10)."""
    s = get_settings()
    st = db.call("srv_settings") or {}
    return {"photos_required": int(st.get("photos_required", 3)),
            "min_bid_increment": int(st.get("min_bid_increment", 10)),
            "fulfilment_window_hours": int(st.get("fulfilment_window_hours", 48)),
            "capture_preset": s.capture_preset, "upload_max_side": s.upload_max_side,
            "level_tolerance_deg": s.level_tolerance_deg,
            # FR-09: the same photo-check limits the server uses, so the phone can check before uploading
            "photo_checks": {**quality.DEFAULTS, **(state.engine.quality_limits if state.engine else {})},
            "min_app_version": s.min_app_version,
            "grading_model": state.engine.version if state.engine else None}


@router.get("/outlook")
def outlook(user: auth.User = Depends(auth.current_user)):
    return state.outlook.for_month(date.today().month) if state.outlook else None
