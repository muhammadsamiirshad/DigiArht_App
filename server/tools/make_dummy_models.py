"""
Makes 5 tiny stand-in ONNX models + a manifest so the server can be started and tested
BEFORE the real models are exported. Their grades mean nothing.

    python tools/make_dummy_models.py models_dummy
    MODELS_DIR=models_dummy uvicorn app.main:app
"""
import json
import sys
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper


def tiny(path: Path, w: np.ndarray, b: np.ndarray):
    """logits = mean_rgb(x) @ w + b"""
    k = w.shape[1]
    nodes = [helper.make_node("GlobalAveragePool", ["input"], ["gap"]),
             helper.make_node("Flatten", ["gap"], ["flat"], axis=1),
             helper.make_node("MatMul", ["flat", "W"], ["mm"]),
             helper.make_node("Add", ["mm", "B"], ["logits"])]
    g = helper.make_graph(nodes, "tiny",
                          [helper.make_tensor_value_info("input", TensorProto.FLOAT, ["N", 3, 224, 224])],
                          [helper.make_tensor_value_info("logits", TensorProto.FLOAT, ["N", k])],
                          [numpy_helper.from_array(w.astype(np.float32), "W"),
                           numpy_helper.from_array(b.astype(np.float32), "B")])
    m = helper.make_model(g, opset_imports=[helper.make_opsetid("", 17)])
    m.ir_version = 8
    onnx.checker.check_model(m)
    onnx.save(m, str(path))


def main(out: str):
    d = Path(out)
    d.mkdir(parents=True, exist_ok=True)
    # normalised mean colour: bright yellow corn -> "good", darker -> "medium", green/dark -> "moldy"
    W3 = np.array([[2.0, 0.0, -2.0], [1.5, 0.5, 1.0], [-1.0, 0.5, 0.5]])
    tiny(d / "stage1.onnx", W3, np.array([0.0, 0.2, 0.0]))
    tiny(d / "referee.onnx", W3 * 0.8, np.array([0.0, 0.3, 0.0]))
    for i, name in enumerate(("good", "medium", "moldy")):
        w = np.zeros((3, 2)); w[:, 1] = W3[:, i] - W3.mean(axis=1)
        tiny(d / f"verify_{name}.onnx", w, np.array([0.0, 0.3]))
    manifest = {
        "version": "dummy-0.1", "classes": ["good", "medium", "moldy"],
        "note": "STAND-IN MODELS FOR TESTING ONLY",
        "preprocess": {"center_crop": 0.70, "clahe_clip": 2.0, "clahe_tile": 8, "size": 224,
                       "mean": [0.485, 0.456, 0.406], "std": [0.229, 0.224, 0.225],
                       "orientation": "as_is", "source_aspect": None},
        "models": {"stage1": {"file": "stage1.onnx"}, "verify_good": {"file": "verify_good.onnx"},
                   "verify_medium": {"file": "verify_medium.onnx"}, "verify_moldy": {"file": "verify_moldy.onnx"},
                   "referee": {"file": "referee.onnx"}},
        "thresholds": {"verify": 0.5, "mold_escalate": 0.10, "low_conf": 0.60, "mold_warn": 0.25},
        "quality": {"min_side": 480, "dark_mean_min": 35, "bright_frac_max": 0.4, "blur_var_min": 20},
    }
    (d / "manifest.json").write_text(json.dumps(manifest, indent=2))
    print(f"dummy models written to {d}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "models_dummy")
