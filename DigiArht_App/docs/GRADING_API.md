# The grading API and how the app uses it

The app grades corn with the DigiArht grading API (`api_version` **digiarht-api-1**, price engine
**price-engine-v1**), hosted on a free Hugging Face Space:

| | |
|---|---|
| Base address | `https://jackmuller7007-usbro.hf.space` (built into the app; override with `MODEL_API_URL`) |
| Grade a photo | `POST /digiarht/grade`, header `X-API-Key`, multipart field `image` |
| Health / wake-up | `GET /digiarht/health`, no key |
| Key | `MODEL_API_KEY` in `app/config/dev.json` (git-ignored) or the GitHub secret `MODEL_API_KEY`. **Never commit it.** |

The key travels inside the APK, where a determined person can pull it out. It is a basic gate against casual use,
not a real secret. If it leaks, change it on the Space and rebuild the app.

The client is `app/lib/grading/grading_api.dart`. The app code never calls the API from anywhere else.

## What the app sends

One request **per photo** (a listing has 3 photos: the first is sent alone, which also wakes the server, then the
other two together).

| Field | Value |
|---|---|
| `image` | the **original camera JPEG**, unchanged: no crop, resize or rotation. The API crops the centre 70% itself. Only if a photo is over 15 MB is it re-encoded (JPEG quality 92, up to 4000 × 3000). |
| `rate_low`, `rate_high` | today's Okara grade A rate per 40 kg, **only when** the admin has entered one (both or neither). |
| `rate_date` | the date of that rate, `YYYY-MM-DD`. |

The camera shoots at the highest resolution (`capture_preset: max`). A smaller copy (about 1,600 px) is made on the
phone for the photo checks, the screen and storage in Supabase; the API always gets the original.

## Timeouts and retries

| Situation | What the app does |
|---|---|
| App opens | `GET /digiarht/health` in the background, so a sleeping Space starts loading while the farmer signs in. |
| 503 (models loading) | waits `Retry-After` seconds (default 10), up to 3 times, then "The grading server is starting". |
| Timeout or 5xx | one retry, then an error with a Retry button. |
| 400 | shows the API's `detail` and a **Take new photos** button. |
| 401 / 403 | "Please update the app" (the key in this build is wrong or missing). |
| 413 | re-encodes the JPEG at quality 92 and sends it once more. |
| No network | "Cannot reach the grading server". |
| Waiting over 15 s | the processing screen says the server is waking up (the first grading of the day can take a minute). |

Each request may take up to 90 s (`MODEL_TIMEOUT_SECONDS`). Whatever fails, the listing stays a draft with its
photos kept on the phone, so the farmer can try again (NFR-09).

## What the app does with the reply

**Per photo** it reads `grade`, `probs`, `quality_score`, `uncertain`, `mold_warning`, `notes`, `price.price_today`,
`price.outlook_3_months` and `api_version`.

**The 3 photos are combined (FR-32):** the listing's probabilities are the mean of the photos' probabilities, the
grade is the most likely class, and Q = 10 × (pGood + 0.67 × pMedium).

| Flag | When | Shown as |
|---|---|---|
| `low_confidence` | any photo `uncertain`, or the mean top probability below 0.60 | badge **"Uncertain grade, please retake the photos"**, and the price range covers both likely grades |
| `mold_warning` | any photo `mold_warning`, or mean pMoldy ≥ 0.25 | badge **"Possible mold, inspect before selling"** |
| `photos_disagree` | the photos got different grades | stored with the grade |

**Price.** The listing's range comes from the same rules as the API's `price-engine-v1`, applied to the combined
probabilities with the same Okara rate the API received, so the 3-photo result is one consistent price. (A unit
test checks that the app gives the API's documented example: Rs 2,300–2,600 for Grade A.) If no rate has been
entered, the last stored AMIS price is used and the card says the data is older (FR-33).

**Display rules from the API guide, all followed:**
1. Every string in the API's `notes` is shown under the result, on the result screen and on the listing.
2. Prices are always a range, never one number.
3. Market **Okara**, unit **per 40 kg**, on every price.
4. The 3-month outlook is a separate card with its own note ("Not a guaranteed future price").
5. The uncertain and mold badges above.

**Saved once (FR-11, NFR-11):** grade, Q, probabilities, flags, notes and each photo's result go to
`grade_results` with `model_version = digiarht-api-1`; the price goes to `price_estimates` with its version and
the notes. A grade can't be changed afterwards.

## Checking the API from a PC

```powershell
curl.exe https://jackmuller7007-usbro.hf.space/digiarht/health
curl.exe -H "X-API-Key: YOUR_KEY" -F "image=@C:\path\to\corn.jpg" -F rate_low=2300 -F rate_high=2600 ^
  https://jackmuller7007-usbro.hf.space/digiarht/grade
```
In the app: **Profile → Settings → Grading service** shows *online*, *starting* or *not answering*.
