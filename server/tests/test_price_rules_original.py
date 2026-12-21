from datetime import date
import pytest
from app.price.rules import price_estimate, quality_score, grade_band

D = date(2026, 12, 8)


def test_expert_bands_today():
    # Expert, Dec 2026: A 2300-2600, B 1800-2299, C below 1800
    assert grade_band("A", 2300, 2600) == (2300, 2600)
    assert grade_band("B", 2300, 2600) == (1794, 2299)
    assert grade_band("C", 2300, 2600) == (None, 1793)


def test_quality_score_eq_4_1():
    assert quality_score({"A": 1, "B": 0, "C": 0}) == 10.0
    assert quality_score({"A": 0, "B": 1, "C": 0}) == 6.7
    assert quality_score({"A": 0, "B": 0, "C": 1}) == 0.0


def test_uncertain_spans_two_grades():
    e = price_estimate({"A": .5, "B": .45, "C": .05}, 2300, 2600, D, today=D)
    assert e["uncertain"] and e["grades_in_range"] == ["A", "B"]
    assert (e["price_low"], e["price_high"]) == (1794, 2600)


def test_moldy_has_no_lower_limit_and_advice():
    e = price_estimate({"A": .02, "B": .1, "C": .88}, 2300, 2600, D, today=D)
    assert e["price_low"] is None and e["price_high"] == 1793
    assert any("Moldy" in n for n in e["notes"])


def test_stale_rate_flagged():
    e = price_estimate({"A": .9, "B": .08, "C": .02}, 2300, 2600, date(2026, 12, 1), today=D)
    assert e["is_stale"]


def test_bad_input_rejected():
    with pytest.raises(ValueError):
        price_estimate({"A": .9, "B": .9, "C": 0}, 2300, 2600, D)
    with pytest.raises(ValueError):
        price_estimate({"A": 1, "B": 0, "C": 0}, 2600, 2300, D)
