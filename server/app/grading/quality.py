"""
Basic photo checks before grading (FR-09): too dark, over-exposed, blurred, too small.
They look only at the centre area the models use. Limits live in the model manifest
("quality"), so they can be tuned from your training photos (tools/parity_check.py prints
the values your training photos have) without an app release.
"""
from __future__ import annotations

import cv2
import numpy as np
from PIL import Image

DEFAULTS = {"min_side": 480, "dark_mean_min": 35.0, "bright_frac_max": 0.40, "blur_var_min": 20.0}


def measure(img: Image.Image, crop: float) -> dict:
    w, h = img.size
    nw, nh = int(w * crop), int(h * crop)
    left, top = (w - nw) // 2, (h - nh) // 2
    region = img.convert("L").crop((left, top, left + nw, top + nh))
    scale = 512 / max(region.size)
    if scale < 1:
        region = region.resize((max(1, int(region.width * scale)), max(1, int(region.height * scale))),
                               Image.Resampling.BILINEAR)
    g = np.asarray(region, dtype=np.uint8)
    return {
        "min_side": min(w, h),
        "mean": float(g.mean()),
        "bright_frac": float((g >= 250).mean()),
        "blur_var": float(cv2.Laplacian(g, cv2.CV_64F).var()),
    }


def check(img: Image.Image, crop: float, limits: dict | None = None) -> tuple[list[str], dict]:
    lim = {**DEFAULTS, **(limits or {})}
    m = measure(img, crop)
    reasons = []
    if m["min_side"] < lim["min_side"]:
        reasons.append("too_small")
    if m["mean"] < lim["dark_mean_min"]:
        reasons.append("too_dark")
    if m["bright_frac"] > lim["bright_frac_max"]:
        reasons.append("too_bright")
    if m["blur_var"] < lim["blur_var_min"]:
        reasons.append("blurred")
    return reasons, m
