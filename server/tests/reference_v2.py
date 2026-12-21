"""Verbatim copy of the decision logic from checkpoint6_pipeline.py (v2), used as the
reference the server's pipeline must match exactly. Do not edit."""
import numpy as np

VERIFY_THRESHOLD = 0.50
MOLD_ESCALATE_THRESHOLD = 0.10
LOW_CONF_THRESHOLD = 0.60
MOLD_WARN_THRESHOLD = 0.25
GOOD, MEDIUM, MOLDY = 0, 1, 2


def _argmax(p):
    return np.argsort(-p, axis=1, kind='stable')[:, 0]


def needs_referee(p1, q_c, verify_thr=VERIFY_THRESHOLD, mold_thr=MOLD_ESCALATE_THRESHOLD):
    """p1: (N,3) stage-1 probs; q_c: (N,) verifier score for stage-1's class."""
    c = _argmax(p1)
    return (q_c < verify_thr) | ((c != MOLDY) & (p1[:, MOLDY] >= mold_thr))


def panel_probs(qv):
    """Three independent one-vs-rest scores -> a 3-class distribution."""
    s = qv.sum(1, keepdims=True)
    return np.where(s > 1e-9, qv / np.maximum(s, 1e-9), 1.0 / 3)


def decide_v2(p1, qv, pr, verify_thr=VERIFY_THRESHOLD, mold_thr=MOLD_ESCALATE_THRESHOLD,
              low_thr=LOW_CONF_THRESHOLD, mold_warn_thr=MOLD_WARN_THRESHOLD):
    """
    p1 : (N,3) MobileNet stage-1 probs
    qv : (N,3) ConvNeXt verifier scores P(is good / is medium / is moldy)
    pr : (N,3) EfficientNet-V2-S referee probs
    Values the pipeline never needs for a row may be NaN (the app skips them).
    """
    p1, qv, pr = (np.asarray(a, dtype=np.float64) for a in (p1, qv, pr))
    n = p1.shape[0]
    c = _argmax(p1)
    q_c = qv[np.arange(n), c]
    if np.isnan(q_c).any():
        raise ValueError("verifier score for stage-1 class is missing")
    esc = needs_referee(p1, q_c, verify_thr, mold_thr)
    if np.isnan(qv[esc]).any() or np.isnan(pr[esc]).any():
        raise ValueError("referee needed but some scores are missing")

    final = c.copy()
    p_ref = np.full((n, 3), np.nan)
    if esc.any():
        p_ref[esc] = (p1[esc] + panel_probs(qv[esc]) + pr[esc]) / 3.0
        final[esc] = _argmax(p_ref[esc])
    conf = np.where(esc, np.nan_to_num(p_ref, nan=0).max(1), p1[np.arange(n), c])
    ref_m = np.nan_to_num(p_ref[:, MOLDY], nan=0)
    return {
        'stage1': c, 'final': final, 'escalated': esc, 'p_ref': p_ref,
        'confidence': conf,
        'low_conf': esc & (conf < low_thr),
        'mold_warning': esc & (final != MOLDY) & (ref_m >= mold_warn_thr),
        'models_run': np.where(esc, 5, 2),
    }
