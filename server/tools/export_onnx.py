"""
Export the v2 grading pipeline (checkpoint6) from PyTorch to ONNX for the server.   RUN ON COLAB.

    !pip install onnx onnxruntime opencv-python-headless
    %cd "/content/drive/MyDrive/FYP/continue where claude left us"
    !python export_onnx.py --weights results/pipeline/weights --tag fold0 --data data --out onnx_export

What it does
  1. Loads the 5 state_dicts  {arch}_{role}_{tag}.pt  (the same files GradingPipeline in checkpoint6 loads):
       mobilenet_v3_large_stage1, convnext_tiny_verify_good/_medium/_moldy, efficientnet_v2_s_referee
  2. Exports each to ONNX (opset 17) and checks ONNX Runtime gives the same softmax as PyTorch (< 1e-4).
  3. Reads your training photos to fill in, in manifest.json:
       - preprocess.orientation / source_aspect: the shape of the training photos (raw pixels, as training loaded them)
       - quality limits: from the brightness / sharpness your training photos actually have
  4. Writes onnx_export/manifest.json + the 5 .onnx files + sha256 sums.

Copy the whole onnx_export folder to the server as server/models/ (next to outlook_model.json).
Then run parity_check.py before using it in the app.

About --tag: fold0 = the fold-0 models already trained (fine for development and the demo).
For the final app, train each role once on all the data and export that tag (e.g. --tag all).
"""
import argparse
import hashlib
import inspect
import json
import os
import statistics
import sys

import numpy as np

CROP = 0.70          # checkpoint4 / checkpoint6 (checkpoint5 used 0.85 - do not mix)
IMG = 224
ROLES = {"stage1": "mobilenet_v3_large", "verify_good": "convnext_tiny", "verify_medium": "convnext_tiny",
         "verify_moldy": "convnext_tiny", "referee": "efficientnet_v2_s"}
THRESHOLDS = {"verify": 0.50, "mold_escalate": 0.10, "low_conf": 0.60, "mold_warn": 0.25}   # pre-registered 2026-11-06


def build_model(name, num_classes):
    import torch.nn as nn
    import torchvision.models as models
    if name == "mobilenet_v3_large":
        m = models.mobilenet_v3_large(weights=None); m.classifier[3] = nn.Linear(1280, num_classes)
    elif name == "convnext_tiny":
        m = models.convnext_tiny(weights=None); m.classifier[2] = nn.Linear(768, num_classes)
    elif name == "efficientnet_v2_s":
        m = models.efficientnet_v2_s(weights=None); m.classifier[1] = nn.Linear(1280, num_classes)
    else:
        raise ValueError(name)
    return m


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def export(role, arch, weights, tag, out):
    import onnxruntime as ort
    import torch
    n = 2 if role.startswith("verify_") else 3
    m = build_model(arch, n)
    m.load_state_dict(torch.load(os.path.join(weights, f"{arch}_{role}_{tag}.pt"), map_location="cpu"))
    m.eval()
    x = torch.randn(1, 3, IMG, IMG)
    path = os.path.join(out, f"{role}_{arch}.onnx")
    kw = dict(input_names=["input"], output_names=["logits"], opset_version=17,
              dynamic_axes={"input": {0: "N"}, "logits": {0: "N"}})
    if "dynamo" in inspect.signature(torch.onnx.export).parameters:
        kw["dynamo"] = False                       # classic exporter: stable for these CNNs
    torch.onnx.export(m, x, path, **kw)
    sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    worst = 0.0
    for _ in range(5):
        x = torch.randn(1, 3, IMG, IMG)
        with torch.no_grad():
            pt = torch.softmax(m(x), 1).numpy()[0]
        z = sess.run(None, {"input": x.numpy()})[0][0]
        on = np.exp(z - z.max()); on /= on.sum()
        worst = max(worst, float(np.abs(pt - on).max()))
    status = "OK" if worst < 1e-4 else "MISMATCH"
    print(f"  {role:14s} {arch:20s} -> {os.path.basename(path)}  max |softmax diff| = {worst:.2e}  {status}")
    if status != "OK":
        sys.exit(f"ONNX output differs from PyTorch for {role}; do not deploy.")
    return os.path.basename(path)


def training_photo_stats(data_dir, limit=400):
    """Shape and quality numbers of the training photos (raw pixels, no EXIF rotation, like training)."""
    from PIL import Image
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    try:
        from app.grading.quality import measure
    except ImportError:
        measure = None
    files = []
    for root, _, names in os.walk(data_dir):
        if "virgin" in root.lower():
            continue
        files += [os.path.join(root, n) for n in names if n.lower().endswith((".jpg", ".jpeg", ".png", ".webp"))]
    files = sorted(files)[:: max(1, len(files) // limit)][:limit]
    if not files:
        print(f"  no training photos found under {data_dir}; fill orientation/source_aspect by hand")
        return None
    sizes, q = [], []
    for f in files:
        im = Image.open(f)
        sizes.append(im.size)
        if measure:
            q.append(measure(im.convert("RGB"), CROP))
    land = sum(w >= h for w, h in sizes)
    orientation = "landscape" if land >= 0.8 * len(sizes) else ("portrait" if land <= 0.2 * len(sizes) else "as_is")
    aspects = [max(w, h) / min(w, h) for w, h in sizes]
    a = statistics.median(aspects)
    source_aspect = round(a if orientation != "portrait" else 1 / a, 4) if orientation != "as_is" else None
    print(f"  {len(files)} training photos: {land} landscape / {len(files) - land} portrait; "
          f"median long/short = {a:.3f}; typical size {statistics.median([w for w, _ in sizes])}x"
          f"{statistics.median([h for _, h in sizes])}")
    stats = {"orientation": orientation, "source_aspect": source_aspect}
    if q:
        p = lambda key, pct: float(np.percentile([m[key] for m in q], pct))
        stats["quality"] = {
            "min_side": 480,
            "dark_mean_min": round(min(35.0, 0.7 * p("mean", 1)), 1),
            "bright_frac_max": round(max(0.40, min(0.9, 1.5 * p("bright_frac", 99))), 3),
            "blur_var_min": round(min(20.0, 0.5 * p("blur_var", 1)), 1),
        }
        print(f"  training photos: brightness 1st pct {p('mean', 1):.1f}, sharpness 1st pct {p('blur_var', 1):.1f}, "
              f"over-exposed share 99th pct {p('bright_frac', 99):.3f}")
    return stats


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights", default="results/pipeline/weights")
    ap.add_argument("--tag", default="fold0")
    ap.add_argument("--data", default="data")
    ap.add_argument("--out", default="onnx_export")
    ap.add_argument("--version", default=None, help="e.g. grading-v2.0 (default: grading-v2-<tag>)")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    print("Exporting:")
    files = {role: export(role, arch, a.weights, a.tag, a.out) for role, arch in ROLES.items()}
    print("Reading training photos:")
    st = training_photo_stats(a.data) or {}
    manifest = {
        "version": a.version or f"grading-v2-{a.tag}",
        "classes": ["good", "medium", "moldy"],
        "source": f"checkpoint6 v2 pipeline, weights tag '{a.tag}'",
        "preprocess": {"center_crop": CROP, "clahe_clip": 2.0, "clahe_tile": 8, "size": IMG,
                       "mean": [0.485, 0.456, 0.406], "std": [0.229, 0.224, 0.225],
                       "orientation": st.get("orientation", "as_is"), "source_aspect": st.get("source_aspect")},
        "models": {role: {"file": f, "arch": ROLES[role], "output": "logits",
                          "sha256": sha256(os.path.join(a.out, f))} for role, f in files.items()},
        "thresholds": THRESHOLDS,
        "quality": st.get("quality", {"min_side": 480, "dark_mean_min": 35, "bright_frac_max": 0.4, "blur_var_min": 20}),
    }
    with open(os.path.join(a.out, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)
    total = sum(os.path.getsize(os.path.join(a.out, f)) for f in files.values()) / 1e6
    print(f"\nWrote {a.out}/manifest.json  (version {manifest['version']}, {total:.0f} MB of models)")
    print("Next: python parity_check.py --models", a.out)


if __name__ == "__main__":
    main()
