"""
Price service (UC-04; FR-12, FR-13, FR-33, NFR-12; Section 4.6.2).

1. The listing is matched to its nearest market (public.nearest_market; the project prices Okara).
2. Market-level price: the latest current rate for that market (grade A, low-high, entered by the
   administrator from the market). If there is none, the most recent stored AMIS price for that market
   is used and the estimate is marked as based on older data (FR-33).
3. Quality adjustment: rules.py (the team's expert rules, price-rules-v1) places the listing in the
   range for its grade; uncertain grades cover two grades.
4. Seasonal outlook for the next 3 months (outlook-v1, trained on the AMIS monthly history).
"""
from __future__ import annotations

import json
import math
from datetime import date
from pathlib import Path

from . import rules

GRADE_NAME = {"A": "good", "B": "medium", "C": "moldy"}


class Outlook:
    def __init__(self, path: Path):
        self.m = json.loads(Path(path).read_text())
        self.version = self.m["version"]
        self.profile = {int(k): float(v) for k, v in self.m["monthly_mean_log_change"].items()}

    def for_month(self, month: int, horizon: int = 3) -> dict:
        """Same arithmetic as outlook.outlook() in the price folder."""
        mid = sum(self.profile[(month - 1 + k) % 12 + 1] for k in range(1, horizon + 1))
        lo, hi = self.m["range80"][str(horizon)]
        pct = lambda v: round((math.exp(v) - 1) * 100, 1)
        return {"horizon_months": horizon, "expected_change_pct": pct(mid),
                "range80_pct": [pct(mid + lo), pct(mid + hi)],
                "data_from": self.m["data_from"], "data_to": self.m["data_to"],
                "market": self.m["market"], "model_version": self.version}


def model_version(outlook: Outlook | None) -> str:
    return "price-rules-v1" + (f"+{outlook.version}" if outlook else "")


def estimate(probs_abc: dict, rate: dict | None, stored: dict | None, outlook: Outlook | None,
             market: str = "Okara", today: date | None = None, stale_days: int = rules.STALE_AFTER_DAYS) -> dict:
    """
    probs_abc : {"A","B","C"} grade probabilities
    rate      : {"id","rate_low","rate_high","rate_date"} latest current rate, or None
    stored    : {"price_per_40kg","price_date"} latest stored AMIS price, or None
    """
    today = today or date.today()
    out_look = outlook.for_month(today.month) if outlook else None
    if rate is not None:
        low, high, used_date, source = rate["rate_low"], rate["rate_high"], rate["rate_date"], "market_rate"
    elif stored is not None:
        p = int(round(float(stored["price_per_40kg"])))
        low, high, used_date, source = p, p, stored["price_date"], "amis_stored"
    else:
        return {"available": False, "reason": "NO_MARKET_DATA", "outlook": out_look,
                "model_version": model_version(outlook)}

    if isinstance(used_date, str):                      # dates come back from the database as text in jsonb
        used_date = date.fromisoformat(used_date[:10])
    est = rules.price_estimate(probs_abc, low, high, used_date, today=today)
    age = (today - used_date).days
    is_stale = age > stale_days or source == "amis_stored"
    factors = [{"key": "market_rate" if source == "market_rate" else "amis_stored_price",
                "market": market, "low": low, "high": high, "date": used_date.isoformat()},
               {"key": "grade", "grade": GRADE_NAME[est["grade"]], "confidence": round(probs_abc[est["grade"]], 3)}]
    if "B" in est["grades_in_range"]:
        factors.append({"key": "medium_factor", "factor": rules.B_LOW_FACTOR})
    if "C" in est["grades_in_range"]:
        factors.append({"key": "moldy_below", "below": round(rules.B_LOW_FACTOR * low)})
    if est["uncertain"]:
        factors.append({"key": "uncertain_two_grades", "grades": [GRADE_NAME[g] for g in est["grades_in_range"]],
                        "threshold": rules.CONFIDENCE_THRESHOLD})
    if is_stale:
        factors.append({"key": "older_data", "days_old": age})
    factors.append({"key": "quality_score", "value": est["quality_score"]})
    notes = ["reference_only"]                                     # ER-02
    if "A" in est["grades_in_range"]:
        notes.append("moisture")
    if "C" in est["grades_in_range"]:
        notes.append("moldy_dry_sell")
    return {
        "available": True,
        "market": market,
        "grade": GRADE_NAME[est["grade"]],
        "grades_in_range": [GRADE_NAME[g] for g in est["grades_in_range"]],
        "uncertain": est["uncertain"],
        "quality_score": est["quality_score"],
        "price_low": est["price_low"],        # None = "below price_high"
        "price_high": est["price_high"],
        "unit": "PKR per 40 kg",
        "is_stale": is_stale,
        "data_source": source,
        "factors": factors,
        "note_keys": notes,
        "outlook": out_look,
        "model_version": model_version(outlook),
    }
