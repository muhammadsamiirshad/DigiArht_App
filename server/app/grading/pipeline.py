"""
The v2 grading pipeline (checkpoint6_pipeline.py), one photo at a time, plus the rule that
combines the photos of one listing (FR-32).

Per photo (same as GradingPipeline.predict in checkpoint6):
  1. stage 1 (MobileNetV3-L, 3 classes) -> class c
  2. verifier for class c (ConvNeXt-T, P(is c))
  3. escalate if verifier < VERIFY, or (c is not moldy and stage-1 moldy >= MOLD_ESCALATE)
  4. escalated: run the other two verifiers + referee (EffNetV2-S);
     final = argmax( (stage1 + verifier panel normalised + referee) / 3 )
  flags: low_confidence (escalated and max < LOW_CONF), mold_warning (escalated, final not moldy,
  referee-average moldy >= MOLD_WARN). Thresholds were pre-registered on 2026-11-06.

Combining photos (design choice of the app, not part of the evaluated pipeline):
  each photo gives a probability vector (stage-1 probs on the fast path, the referee average when
  escalated); the listing's probabilities are their mean; grade = argmax.
  Safety: if any single photo is graded moldy or carries a mold warning while the listing is not
  graded moldy, the listing gets mold_warning. low_confidence if the mean's top value < LOW_CONF or
  any photo is low_confidence. photos_disagree if the photos' grades differ.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable

import numpy as np

GOOD, MEDIUM, MOLDY = 0, 1, 2


@dataclass(frozen=True)
class Thresholds:
    verify: float = 0.50
    mold_escalate: float = 0.10
    low_conf: float = 0.60
    mold_warn: float = 0.25


def _argmax(p: np.ndarray) -> int:
    return int(np.argsort(-p, kind="stable")[0])      # same tie rule as checkpoint6


def panel_probs(qv: np.ndarray) -> np.ndarray:
    s = qv.sum()
    return qv / s if s > 1e-9 else np.full(3, 1 / 3)


def grade_photo(x, run: Callable[[str, object], np.ndarray], t: Thresholds) -> dict:
    """run(role, x) -> softmax probabilities of that model. Roles: stage1, verify_good, verify_medium,
    verify_moldy, referee. Verifiers return [P(not), P(is)]."""
    roles = ("verify_good", "verify_medium", "verify_moldy")
    p1 = np.asarray(run("stage1", x), dtype=np.float64)
    c = _argmax(p1)
    qv = np.full(3, np.nan)
    qv[c] = float(run(roles[c], x)[1])
    escalated = bool(qv[c] < t.verify or (c != MOLDY and p1[MOLDY] >= t.mold_escalate))
    pr = None
    if escalated:
        for k in range(3):
            if np.isnan(qv[k]):
                qv[k] = float(run(roles[k], x)[1])
        pr = np.asarray(run("referee", x), dtype=np.float64)
        p_ref = (p1 + panel_probs(qv) + pr) / 3.0
        final = _argmax(p_ref)
        probs = p_ref
        conf = float(p_ref.max())
        low = conf < t.low_conf
        mold_warn = final != MOLDY and p_ref[MOLDY] >= t.mold_warn
    else:
        final, probs, conf, low, mold_warn = c, p1, float(p1[c]), False, False
    return {
        "stage1": c, "final": final, "escalated": escalated, "confidence": conf,
        "low_confidence": bool(low), "mold_warning": bool(mold_warn),
        "models_run": 5 if escalated else 2,
        "probs": [float(v) for v in probs],
        "stage1_probs": [float(v) for v in p1],
        "verifier": [None if np.isnan(v) else float(v) for v in qv],
        "referee_probs": None if pr is None else [float(v) for v in pr],
    }


def combine(photos: list[dict], t: Thresholds) -> dict:
    P = np.asarray([p["probs"] for p in photos], dtype=np.float64)
    mean = P.mean(axis=0)
    mean = mean / mean.sum()
    final = _argmax(mean)
    finals = [p["final"] for p in photos]
    any_mold = any(f == MOLDY or p["mold_warning"] for f, p in zip(finals, photos))
    return {
        "final": final,
        "probs": [float(v) for v in mean],
        "confidence": float(mean.max()),
        "low_confidence": bool(mean.max() < t.low_conf or any(p["low_confidence"] for p in photos)),
        "mold_warning": bool(final != MOLDY and any_mold),
        "photos_disagree": len(set(finals)) > 1,
    }

