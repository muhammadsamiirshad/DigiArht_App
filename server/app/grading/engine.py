"""
Loads the ONNX models named in models/manifest.json and grades photos.
Replacing the models = copying new .onnx files + a new manifest with a new "version" and
restarting the container. No app release is needed (NFR-10); every result stores the
version (NFR-11).
"""
from __future__ import annotations

import io
import json
import threading
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageOps

from ..price.rules import quality_score
from . import quality
from .pipeline import Thresholds, combine, grade_photo
from .preprocess import Prep, model_input

ROLES = ("stage1", "verify_good", "verify_medium", "verify_moldy", "referee")
CLASSES = ("good", "medium", "moldy")               # model output order (CLASSES in the training scripts)
PRICE_GRADE = {"good": "A", "medium": "B", "moldy": "C"}   # names used by the price rules


def _softmax(z: np.ndarray) -> np.ndarray:
    z = z - z.max()
    e = np.exp(z)
    return e / e.sum()


class GradingEngine:
    def __init__(self, models_dir: Path, manifest_name: str = "manifest.json", threads: int = 2):
        self.dir = Path(models_dir)
        self.manifest = json.loads((self.dir / manifest_name).read_text())
        m = self.manifest
        if m.get("classes") != ["good", "medium", "moldy"]:
            raise ValueError("manifest classes must be ['good', 'medium', 'moldy'] in that order")
        self.version: str = m["version"]
        self.thresholds = Thresholds(**m.get("thresholds", {}))
        self.quality_limits: dict = m.get("quality", {})
        base = m.get("preprocess", {})
        so = ort.SessionOptions()
        so.intra_op_num_threads = threads
        so.inter_op_num_threads = 1
        so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        self.sessions: dict[str, ort.InferenceSession] = {}
        self.preps: dict[str, Prep] = {}
        self.output_kind: dict[str, str] = {}
        for role in ROLES:
            spec = m["models"][role]
            self.sessions[role] = ort.InferenceSession(str(self.dir / spec["file"]), so,
                                                       providers=["CPUExecutionProvider"])
            self.preps[role] = Prep.from_dict({**base, **spec.get("preprocess", {})})
            self.output_kind[role] = spec.get("output", "logits")      # "logits" or "probs"
        self._lock = threading.Lock()

    # -- inference ---------------------------------------------------------
    def _run(self, role: str, cache: dict) -> np.ndarray:
        prep = self.preps[role]
        if prep not in cache:                    # models sharing the same preprocessing share the input
            cache[prep] = model_input(cache["__img__"], prep)
        sess = self.sessions[role]
        out = sess.run(None, {sess.get_inputs()[0].name: cache[prep]})[0][0].astype(np.float64)
        return out if self.output_kind[role] == "probs" else _softmax(out)

    def check_photo(self, img: Image.Image) -> tuple[list[str], dict]:
        crop = self.preps["stage1"].center_crop
        return quality.check(img, crop, self.quality_limits)

    def grade(self, images: list[Image.Image]) -> dict:
        t0 = time.perf_counter()
        per_photo = []
        for img in images:
            cache = {"__img__": img}
            per_photo.append(grade_photo(cache, lambda role, c: self._run(role, c), self.thresholds))
        agg = combine(per_photo, self.thresholds)
        probs = {CLASSES[i]: round(p, 6) for i, p in enumerate(agg["probs"])}
        probs["good"] = round(1 - probs["medium"] - probs["moldy"], 6)     # exact sum of 1 after rounding
        return {
            "model_version": self.version,
            "grade": CLASSES[agg["final"]],
            # Eq. 4.1: Q = 10 * (1*p_good + w_medium*p_medium + 0*p_moldy), w_medium = 0.67 from the expert
            "quality_score": quality_score(abc(probs)),
            "probabilities": probs,
            "flags": {"low_confidence": agg["low_confidence"], "mold_warning": agg["mold_warning"],
                      "photos_disagree": agg["photos_disagree"]},
            "confidence": round(agg["confidence"], 4),
            "sample_predictions": [{**p, "grade": CLASSES[p["final"]]} for p in per_photo],
            "models_run": sum(p["models_run"] for p in per_photo),
            "latency_ms": round((time.perf_counter() - t0) * 1000, 1),
        }


def abc(probs: dict) -> dict:
    """{"good","medium","moldy"} -> {"A","B","C"} for the price rules."""
    return {PRICE_GRADE[k]: v for k, v in probs.items()}


def open_photo(data: bytes) -> Image.Image:
    """Decode an uploaded photo. EXIF rotation is NOT applied, to match training
    (which loaded raw pixels); the manifest's `orientation` handles portrait/landscape."""
    img = Image.open(io.BytesIO(data))
    img.load()
    return img.convert("RGB")


def jpeg_for_storage(img: Image.Image, max_side: int) -> bytes:
    """Re-encode for storage: no EXIF (no GPS or device data in the file), upright, limited size."""
    im = img.copy()
    im.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, format="JPEG", quality=88, optimize=False)
    return buf.getvalue()


def upright(data: bytes) -> Image.Image:
    img = Image.open(io.BytesIO(data))
    return ImageOps.exif_transpose(img).convert("RGB")
