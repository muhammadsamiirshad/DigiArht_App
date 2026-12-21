"""
Image preprocessing, identical to training (checkpoint4/6 `precompute_tf` + `tensor_tf`):

    CenterCropPercent(crop) -> CLAHENormalize(2.0, 8x8) on the L channel in LAB
    -> T.Resize((224, 224))  [PIL bilinear with antialias]  -> ToTensor -> Normalize(ImageNet)

The same PIL / OpenCV calls are used here, so no PyTorch is needed on the server.

Two steps come BEFORE that, to make phone photos look like the training photos:
  * orientation: training loaded the raw pixel array without EXIF rotation. If the manifest says
    the training photos were "landscape", a portrait photo is turned 90 degrees, so the
    squash to 224x224 happens along the same axis as in training.
  * source_aspect: if set (e.g. 1.3333 for 4:3), a photo with another shape (e.g. 16:9) is
    first centre-cropped to that shape.
Run tools/parity_check.py on Colab to read both values from your training photos.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import cv2
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = 40_000_000


@dataclass(frozen=True)
class Prep:
    center_crop: float = 0.70
    clahe_clip: float = 2.0
    clahe_tile: int = 8
    size: int = 224
    mean: tuple = (0.485, 0.456, 0.406)
    std: tuple = (0.229, 0.224, 0.225)
    orientation: str = "as_is"          # "as_is" | "landscape" | "portrait"
    source_aspect: float | None = None  # width / height of the training photos after orientation

    @staticmethod
    def from_dict(d: dict) -> "Prep":
        known = {k: v for k, v in d.items() if k in Prep.__dataclass_fields__}
        for k in ("mean", "std"):
            if k in known:
                known[k] = tuple(known[k])
        return Prep(**known)


def normalise_shape(img: Image.Image, p: Prep) -> Image.Image:
    w, h = img.size
    if p.orientation == "landscape" and h > w:
        img = img.transpose(Image.Transpose.ROTATE_90)
    elif p.orientation == "portrait" and w > h:
        img = img.transpose(Image.Transpose.ROTATE_90)
    if p.source_aspect:
        w, h = img.size
        a = w / h
        if abs(a - p.source_aspect) / p.source_aspect > 0.02:
            if a > p.source_aspect:                       # too wide: trim the sides
                nw = int(round(h * p.source_aspect))
                left = (w - nw) // 2
                img = img.crop((left, 0, left + nw, h))
            else:                                         # too tall: trim top and bottom
                nh = int(round(w / p.source_aspect))
                top = (h - nh) // 2
                img = img.crop((0, top, w, top + nh))
    return img


def center_crop(img: Image.Image, percent: float) -> Image.Image:
    # exactly CenterCropPercent from the training scripts
    w, h = img.size
    nw, nh = int(w * percent), int(h * percent)
    left, top = (w - nw) // 2, (h - nh) // 2
    return img.crop((left, top, left + nw, top + nh))


def clahe(img: Image.Image, clip: float, tile: int) -> Image.Image:
    # exactly CLAHENormalize from the training scripts
    a = np.array(img)
    lab = cv2.cvtColor(a, cv2.COLOR_RGB2LAB)
    lab[:, :, 0] = cv2.createCLAHE(clipLimit=clip, tileGridSize=(tile, tile)).apply(lab[:, :, 0])
    return Image.fromarray(cv2.cvtColor(lab, cv2.COLOR_LAB2RGB))


def to_tensor(img: Image.Image, p: Prep) -> np.ndarray:
    # T.Resize((s, s)) on a PIL image = PIL bilinear (antialiased); ToTensor; Normalize
    img = img.resize((p.size, p.size), Image.Resampling.BILINEAR)
    x = np.asarray(img, dtype=np.float32) / 255.0
    x = (x - np.asarray(p.mean, np.float32)) / np.asarray(p.std, np.float32)
    return np.ascontiguousarray(x.transpose(2, 0, 1)[None])     # 1x3xHxW


def model_input(img: Image.Image, p: Prep) -> np.ndarray:
    img = normalise_shape(img.convert("RGB"), p)
    return to_tensor(clahe(center_crop(img, p.center_crop), p.clahe_clip, p.clahe_tile), p)
