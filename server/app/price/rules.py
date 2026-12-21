"""
DigiArht - Part 1: fair price range of a graded lot (no ML; rule based on expert input).

Inputs
  probs   : grade probabilities from the grading model, e.g. {"A": 0.8, "B": 0.15, "C": 0.05}
            A = Good, B = Medium, C = Moldy
  rate_low, rate_high : today's Okara rate for grade A maize, PKR per 40 kg (entered by admin)
  rate_date           : date that rate was entered

Rules (source: domain expert interview, December 2026 - see PRICE_METHOD.md)
  Grade A : rate_low ............ rate_high
  Grade B : 0.78 * rate_low ..... rate_low - 1
  Grade C : below 0.78 * rate_low (no lower limit; depends on how much mold)
  Quality score (design doc Eq. 4.1): Q = 10 * (wA*pA + wB*pB + wC*pC), wA = 1, wB = 0.67, wC = 0
"""
from datetime import date

# ---- Constants (change only with new expert evidence; record the change in PRICE_METHOD.md) ----
B_LOW_FACTOR = 0.78          # 1,800 / 2,300 from the expert's grade bands
GRADE_WEIGHTS = {"A": 1.0, "B": 0.67, "C": 0.0}   # wB = 0.67 given by the expert
CONFIDENCE_THRESHOLD = 0.60  # below this, show the range of the two most likely grades
STALE_AFTER_DAYS = 2         # rate older than this is flagged as possibly outdated
GRADE_NAMES = {"A": "Good", "B": "Medium", "C": "Moldy"}

NOTE_GUIDE = "Reference estimate only. Not a certified grade or a guaranteed price."
NOTE_MOLDY = "Moldy grain: dry it and sell soon. Storing moldy grain makes it worse."
NOTE_MOISTURE = "Price within the range depends mainly on moisture, which a photo cannot measure."


def quality_score(probs: dict) -> float:
    """Design doc Eq. 4.1: Q = 10 * sum(w_c * p_c), from 0 to 10."""
    _check_probs(probs)
    return round(10 * sum(GRADE_WEIGHTS[g] * probs[g] for g in GRADE_WEIGHTS), 1)


def grade_band(grade: str, rate_low: float, rate_high: float):
    """Price band (low, high) for one grade, PKR per 40 kg. low = None means no lower limit."""
    b_low = round(B_LOW_FACTOR * rate_low)
    if grade == "A":
        return (round(rate_low), round(rate_high))
    if grade == "B":
        return (b_low, round(rate_low) - 1)
    if grade == "C":
        return (None, b_low - 1)
    raise ValueError(f"unknown grade {grade!r}")


def price_estimate(probs: dict, rate_low: float, rate_high: float,
                   rate_date: date, today: date | None = None) -> dict:
    """Fair price range for a graded lot."""
    _check_probs(probs)
    if not (0 < rate_low <= rate_high):
        raise ValueError("rate_low must be > 0 and <= rate_high")
    today = today or date.today()

    ranked = sorted(probs, key=probs.get, reverse=True)
    grade = ranked[0]
    uncertain = probs[grade] < CONFIDENCE_THRESHOLD

    shown = sorted(ranked[:2] if uncertain else [grade], key="ABC".index)
    bands = [grade_band(g, rate_low, rate_high) for g in shown]
    lows = [b[0] for b in bands]
    low = None if None in lows else min(lows)
    high = max(b[1] for b in bands)

    age = (today - rate_date).days
    notes = [NOTE_GUIDE]
    if "A" in shown:
        notes.append(NOTE_MOISTURE)
    if "C" in shown:
        notes.append(NOTE_MOLDY)

    return {
        "grade": grade,
        "grade_name": GRADE_NAMES[grade],
        "quality_score": quality_score(probs),
        "uncertain": uncertain,
        "grades_in_range": shown,
        "price_low": low,              # None => "below price_high"
        "price_high": high,
        "unit": "PKR per 40 kg",
        "market": "Okara",
        "rate_used": {"low": rate_low, "high": rate_high, "date": rate_date.isoformat()},
        "is_stale": age > STALE_AFTER_DAYS,
        "notes": notes,
        "rule_version": "price-rules-v1",
    }


def format_range(est: dict) -> str:
    if est["price_low"] is None:
        return f"Below Rs {est['price_high'] + 1:,} per 40 kg"
    return f"Rs {est['price_low']:,} - {est['price_high']:,} per 40 kg"


def _check_probs(probs: dict):
    if set(probs) != set(GRADE_WEIGHTS):
        raise ValueError("probs must have keys A, B, C")
    if abs(sum(probs.values()) - 1) > 1e-3 or min(probs.values()) < 0:
        raise ValueError("probs must be non-negative and sum to 1")


if __name__ == "__main__":
    d = date(2026, 12, 8)
    for p in [{"A": .90, "B": .08, "C": .02}, {"A": .10, "B": .85, "C": .05},
              {"A": .02, "B": .10, "C": .88}, {"A": .50, "B": .45, "C": .05},
              {"A": .05, "B": .45, "C": .50}]:
        e = price_estimate(p, 2300, 2600, d, today=d)
        print(p, "->", e["grade_name"], "Q", e["quality_score"],
              "| uncertain" if e["uncertain"] else "|", format_range(e))
