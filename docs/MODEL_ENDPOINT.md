# Connecting your grading model

The app needs one address from you: an HTTPS endpoint that takes **one photo** and returns its **grade**.
Put it in `app/config/dev.json` and rebuild:

```json
"MODEL_API_URL": "https://your-name-your-space.hf.space/grade",
"MODEL_API_KEY": "",
"MODEL_IMAGE_FIELD": "image"
```

Until `MODEL_API_URL` is set, the app uses a **demo grader**: a simple colour check, not a model. Every
demo result is marked **DEMO** on the result screen, on the listing and on the arthi's market. Its model version
is `demo-grader`. Once the address is set, the demo grader is switched off.

## What the app sends

`POST MODEL_API_URL`, `multipart/form-data`, **one request per photo**. A listing takes 3 photos, so 3 requests,
one after the other.

| Field | Content |
|---|---|
| `image` (or the name in `MODEL_IMAGE_FIELD`) | the photo as a JPEG. It is upright, about 1,600 px on the long side, quality 90, with no EXIF. |
| `rate_low`, `rate_high`, `rate_date`, `L`, `H` | today's Okara grade A rate, **only if** the admin has entered one. Ignore these fields if your endpoint doesn't price. |

If `MODEL_API_KEY` is set, the request also carries `Authorization: Bearer <key>`. That key can be pulled out of
the APK, so treat it as a lock against casual use, not as a real secret.

The app waits up to 90 seconds per photo (`MODEL_TIMEOUT_SECONDS`), because a sleeping Space needs time to wake up.
It also pings the endpoint's host when the app opens, so the server starts waking early.

## What the app understands in the reply

Reply with a JSON object, status 200. The app is lenient. The simplest reply that gives the full result is:

```json
{
  "grade": "good",
  "probabilities": {"good": 0.82, "medium": 0.15, "moldy": 0.03},
  "model_version": "grading-v2-fold0"
}
```

| What | Keys it looks for | Shapes accepted |
|---|---|---|
| probabilities (**strongly recommended**) | `probabilities`, `probs`, `probas`, `scores`, `softmax`, `class_probabilities` | `{"good","medium","moldy"}`, `{"A","B","C"}`, `{"Good",...}`, percentages, or a list `[good, medium, moldy]` |
| grade | `grade`, `label`, `class`, `prediction`, `predicted_class` | `good / medium / moldy`, `A / B / C`, `Good`, `Mouldy` ... |
| model version (NFR-11) | `model_version`, `version`, `model` | text |
| referee used | `escalated`, `checked_by_referee` | true / false |
| quality score | `quality_score`, `q` | 0–10. Used only for a single photo; otherwise the app computes it. |
| price (optional) | `price_today {low, high}`, `price {low, high}`, `price_low` / `price_high` | PKR per 40 kg |
| outlook (optional) | `outlook_3_months`, `outlook` | object |

These keys can sit at the top level or inside `result`, `data`, `prediction` or `output`.

Send the **probabilities**, not just the label. The quality score (Q = 10 × (pGood + 0.67 pMedium)), the "uncertain"
rule (below 60 % the price range covers two grades) and the price all need them. With a label only, the app counts
that grade as 100 % and marks the result `probabilities_estimated`.

## What the app does with it
1. **Photos are combined (FR-32):** the listing's probabilities are the mean of each photo's probabilities. The grade
   is the most likely one, and Q = 10 × (pGood + 0.67 pMedium).
2. **Flags (v2 pipeline thresholds):**
   * low confidence when the top probability is below 0.60;
   * mold warning when pMoldy is 0.25 or more;
   * "photos disagree" when the photos got different grades.
3. **Price:** the app uses the expert rules on today's grade A rate (good L–H; medium 0.78 L to L−1; moldy below 0.78 L)
   plus the 3-month outlook (`outlook-v1`).
   * With no rate entered yet, it uses the last stored AMIS price and marks the estimate as based on older data (FR-33).
   * If your endpoint returns a price and only **one** photo was graded (the quick check with 1 photo), the app shows
     your endpoint's range instead. For 3 photos it always prices the combined probabilities, with the same rules.
4. **Saving:** the grade, Q, each photo's result, the model version and the photos are saved once and can't be
   changed (FR-11). The price estimate is saved with its version, `price-rules-v1+outlook-v1` (NFR-11).

Errors: if the reply status isn't 2xx, the app shows "The grading model returned an error (status)". If it doesn't
reply, it shows a timeout or "cannot reach". In both cases the listing stays a draft and the farmer can try again
(NFR-09).

## A matching endpoint for your pipeline (FastAPI)

This shows the shape. Put your own `GradingPipeline` call where the comment says.

```python
# pip install fastapi uvicorn python-multipart pillow
from io import BytesIO
from fastapi import FastAPI, File, UploadFile, HTTPException
from PIL import Image

from checkpoint6_pipeline import GradingPipeline     # your code

app = FastAPI()
pipe = GradingPipeline(weights_dir="weights", tag="fold0")   # load once at start-up
CLASSES = ["good", "medium", "moldy"]

@app.get("/")
def health():
    return {"ok": True}

@app.post("/grade")
async def grade(image: UploadFile = File(...)):
    try:
        img = Image.open(BytesIO(await image.read())).convert("RGB")
    except Exception:
        raise HTTPException(422, "not an image")
    out = pipe.predict(img)              # your pipeline: probabilities for good / medium / moldy
    probs = {c: float(p) for c, p in zip(CLASSES, out["probs"])}
    return {"grade": max(probs, key=probs.get), "probabilities": probs,
            "escalated": bool(out.get("escalated", False)), "model_version": "grading-v2-fold0"}
```

Test it from your PC before pasting the address into the app:

```powershell
curl.exe -F "image=@C:\path\to\corn.jpg" https://your-name-your-space.hf.space/grade
```
