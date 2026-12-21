"""
Proves the server gives the same grades as your PyTorch pipeline.   RUN ON COLAB after export_onnx.py.

    %cd "/content/drive/MyDrive/FYP/continue where claude left us"
    !python /content/drive/MyDrive/FYP/digiarht/server/tools/parity_check.py --models onnx_export --tag fold0

For every virgin-test photo it compares
  (1) checkpoint6 GradingPipeline (PyTorch)                    - the reference
  (2) the server engine on the same photo file                 - must match (1)
  (3) the server engine on the photo as the APP sends it        - upright (EXIF applied), longest side 1600 px,
                                                                  JPEG quality 90 (what flutter_image_compress does)
and prints agreement, the largest probability difference and accuracy against the file-name labels.
Keep the printout: it is evidence for your report that the deployed system is the evaluated one.
"""
import argparse
import io
import os
import sys

import numpy as np
from PIL import Image, ImageOps

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))          # the server package (app/...)
sys.path.insert(0, os.getcwd())                       # checkpoint6_pipeline.py in the FYP folder

CLASSES = ["good", "medium", "moldy"]


def as_app_sends(path, max_side=1600, quality=90):
    im = ImageOps.exif_transpose(Image.open(path)).convert("RGB")
    im.thumbnail((max_side, max_side), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, format="JPEG", quality=quality)
    return Image.open(io.BytesIO(buf.getvalue())).convert("RGB")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", default="onnx_export")
    ap.add_argument("--weights", default="results/pipeline/weights")
    ap.add_argument("--tag", default="fold0")
    ap.add_argument("--data", default="data")
    a = ap.parse_args()

    from app.grading.engine import GradingEngine
    import checkpoint6_pipeline as cp6

    ref = cp6.GradingPipeline(a.weights, tag=a.tag, device="cpu")
    eng = GradingEngine(a.models, "manifest.json", threads=2)
    items = cp6.get_virgin_items(a.data)
    if not items:
        sys.exit("no virgin photos found")

    same, same_app, worst = 0, 0, 0.0
    correct = {"ref": 0, "server": 0, "app": 0}
    print(f"{'photo':42s} {'label':7s} {'pytorch':8s} {'server':8s} {'app-path':8s}")
    for it in items:
        r = ref.predict(it["path"])
        s = eng.grade([Image.open(it["path"]).convert("RGB")])["per_photo"][0]
        p = eng.grade([as_app_sends(it["path"])])["per_photo"][0]
        rg, sg, pg = r["grade"], CLASSES[s["final"]], CLASSES[p["final"]]
        same += rg == sg
        same_app += rg == pg
        worst = max(worst, abs(r["stage1_probs"][rg] - s["stage1_probs"][CLASSES.index(rg)]))
        for k, g in (("ref", rg), ("server", sg), ("app", pg)):
            correct[k] += g == it["label"]
        flag = "" if rg == sg == pg else "   <-- differs"
        print(f"{os.path.basename(it['path'])[:42]:42s} {it['label']:7s} {rg:8s} {sg:8s} {pg:8s}{flag}")
    n = len(items)
    print(f"\nphotos: {n}")
    print(f"server == pytorch (same file):       {same}/{n}   largest stage-1 prob difference {worst:.2e}")
    print(f"app path == pytorch:                  {same_app}/{n}")
    print(f"correct vs label: pytorch {correct['ref']}/{n}, server {correct['server']}/{n}, app path {correct['app']}/{n}")
    if same == n and worst < 1e-3:
        print("PASS: the server reproduces the PyTorch pipeline.")
    else:
        print("FAIL: server and PyTorch disagree. Check the crop / OpenCV / Pillow versions before deploying.")
    if same_app < n:
        print("NOTE: the app path changes some grades. Check manifest 'orientation' and 'source_aspect', "
              "and consider a higher upload size (UPLOAD_MAX_SIDE).")


if __name__ == "__main__":
    main()
