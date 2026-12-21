import json
from datetime import date
from pathlib import Path

from app.price.service import Outlook, estimate

MODELS = Path(__file__).resolve().parent.parent / "models"


def test_outlook_matches_run_log():
    # the values printed by outlook.py in results/run_log.txt
    o = Outlook(MODELS / "outlook_model.json")
    expected = {1: (11.9, -6.0, 29.8), 3: (-11.5, -25.7, 2.6), 8: (20.6, 1.3, 39.8), 11: (-0.2, -16.2, 15.7),
                12: (5.7, -11.2, 22.5)}
    for month, (mid, lo, hi) in expected.items():
        r = o.for_month(month)
        assert r["expected_change_pct"] == mid and r["range80_pct"] == [lo, hi]


def test_current_rate():
    o = Outlook(MODELS / "outlook_model.json")
    rate = {"id": "x", "rate_low": 2300, "rate_high": 2600, "rate_date": date(2026, 12, 8)}
    e = estimate({"A": 0.9, "B": 0.08, "C": 0.02}, rate, None, o, today=date(2026, 12, 9))
    assert e["available"] and (e["price_low"], e["price_high"]) == (2300, 2600) and not e["is_stale"]
    assert e["grade"] == "good" and "moisture" in e["note_keys"] and e["factors"][0]["key"] == "market_rate"
    assert e["model_version"] == "price-rules-v1+outlook-v1"
    e = estimate({"A": 0.5, "B": 0.45, "C": 0.05}, rate, None, o, today=date(2026, 12, 15))
    assert e["uncertain"] and e["is_stale"] and (e["price_low"], e["price_high"]) == (1794, 2600)
    assert e["grades_in_range"] == ["good", "medium"] and any(f["key"] == "older_data" for f in e["factors"])
    json.dumps(e, default=str)


def test_fr33_falls_back_to_stored_amis_price():
    e = estimate({"A": 0.02, "B": 0.1, "C": 0.88}, None, {"price_per_40kg": 2406.8, "price_date": date(2026, 7, 1)},
                 None, today=date(2026, 12, 15))
    assert e["available"] and e["is_stale"] and e["data_source"] == "amis_stored"
    assert e["price_low"] is None and e["price_high"] == round(0.78 * 2407) - 1 and "moldy_dry_sell" in e["note_keys"]


def test_no_market_data():
    e = estimate({"A": 1, "B": 0, "C": 0}, None, None, None)
    assert e["available"] is False and e["reason"] == "NO_MARKET_DATA"
