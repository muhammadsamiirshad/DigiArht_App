# Phase 1: the core demo, step by step

**What works in phase 1**
* **Farmer:**
  * signs in;
  * makes a listing (quantity, minimum price, transport terms; GPS is added automatically);
  * takes live photos, then gets the grade, quality score, the result of each photo, the price range and the 3-month outlook;
  * publishes the listing, watches bids arrive live and accepts one.
* **Quick grain check:** the farmer home has **Check grain quality**. It takes 1 or 3 live photos and shows the grade and
  price without making a listing or saving anything, so you can show the models to your instructor as many
  times as you like.
* **Arthi (agent):** signs in (verified automatically in phase 1), sees active listings near him in a list (grade,
  quantity, highest bid, photos), places bids, sees "My bids", and sees the farmer's contact details after acceptance.

**Switched off until phase 2**, showing "Coming in the next phase" where they would appear:
* the map;
* the transport cost;
* confirming or reporting a deal;
* agent document checks;
* push notifications (the in-app notification list still works);
* the admin console.
The code for all of these is already there. Phase 2 is a switch (`CORE_ONLY=false`) plus two settings, not a rewrite.

```
Phone (Flutter app) ── sign-in, listings, bids, live updates ──► Supabase (free)
        └──── photos ──► your Hugging Face Space (FastAPI + 5 ONNX models) ──HTTPS──► Supabase
```

The Space talks to Supabase over **HTTPS only**. Hugging Face Spaces block outgoing PostgreSQL ports, so the server
never opens a database connection there; it calls the database functions through Supabase's REST endpoint.

---

## 1. Models → ONNX → a private model repo (about 30 min)

1. On Colab, export the checkpoint6 models (instructions at the top of `server/tools/export_onnx.py`):
   ```
   !pip install onnx onnxruntime opencv-python-headless
   %cd "/content/drive/MyDrive/FYP/continue where claude left us"
   !python export_onnx.py --weights results/pipeline/weights --tag fold0 --data data --out onnx_export
   ```
   You get `onnx_export/` with `manifest.json` and 5 `.onnx` files. The script checks ONNX against PyTorch for you.
2. Copy this project's `server` folder to Drive, then run `server/tools/parity_check.py --models onnx_export --tag fold0`
   on Colab (exact command at the top of the file). It must say the grades match. Don't skip this: it is your proof
   that the app grades exactly like the model you evaluated. Keep the printout for the report.
3. On huggingface.co: **New → Model**, name it e.g. `digiarht-models`, choose **Private**. Then
   **Files → Add file → Upload files**, and upload `manifest.json` and the 5 `.onnx` files.
4. **Settings → Access Tokens → Create new token**, type **Read**. Copy it; you need it in step 3.

## 2. Supabase (about 20 min)

1. supabase.com → New project (Free). Region: closest to Pakistan (e.g. Mumbai or Singapore). Save the DB password.
2. **SQL Editor → New query.** Paste each file and press **Run**, one at a time, **in this order**:
   `supabase/migrations/0001_schema.sql`, `0002_functions.sql`, `0003_security.sql`, `0004_storage_realtime.sql`,
   `0005_scheduled_jobs.sql`, `0006_server_rpc.sql`, `0007_core_phase.sql`,
   then `supabase/seed/amis_market_prices.sql` (AMIS prices, 28 markets)
   and `supabase/seed/set_todays_rate.sql` (**change the two numbers to today's Okara grade A rate first**).
3. **Authentication → Sign In / Providers → Phone**: turn it on.
   * Supabase requires an SMS provider here even though nothing is sent to test numbers. Choose Twilio and fill in
     placeholder values. If the dashboard refuses them, make a free Twilio trial account and paste its SID and token.
   * In **Test Phone Numbers and OTPs**, enter for example `923001111111=123456, 923002222222=123456`
     (one farmer, one arthi; country code, no `+`), and set **Test OTPs Valid Until** to after your defence.
     Keep these numbers inside the team: anyone who knows a number and its code can sign in with it.
4. **Project Settings → API Keys**: copy the **publishable** key (for the app) and the **secret** key (for the
   server only). **Project Settings → General**: copy the project URL (`https://xxxx.supabase.co`).

## 3. The server on your Hugging Face Space (about 20 min + build time)

Don't change the Space's hardware or SDK, and don't delete it: that could lose its old free hardware.

1. Clone the Space once (PowerShell, with git and git-lfs installed):
   ```powershell
   git clone https://huggingface.co/spaces/<your-name>/<space-name> C:\work\space
   ```
   For the password, use a token with **Write** permission.
2. Fill the Space folder from this project and push it:
   ```powershell
   cd <this project>\server
   python tools\make_hf_space.py C:\work\space
   cd C:\work\space
   git add -A
   git commit -m "DigiArht server"
   git push
   ```
   The script keeps your Space's README header. It refuses to touch the Space if it is not a Docker Space
   (then tell me; the server can run inside a Gradio app too).
3. Space → **Settings → Variables and secrets → New secret**, add four:

   | Name | Value |
   |---|---|
   | `SUPABASE_URL` | `https://xxxx.supabase.co` |
   | `SUPABASE_SERVICE_KEY` | the Supabase **secret** key |
   | `MODELS_REPO` | `<your-name>/digiarht-models` |
   | `HF_TOKEN` | the **Read** token from step 1.4 |

   The Space restarts. The first build takes several minutes.
4. The Space must be **Public**, or the phones can't reach it. Its code is public, but your models stay private in
   the model repo, and no key is in the code.
5. Open `https://<your-name>-<space-name>.hf.space/health` (Space → ⋮ → Embed this Space → Direct URL). You want:
   `"grading_model": "<your manifest version>", "grading_error": null, "outlook_model": "outlook-v1"`.
   If `grading_error` is not null, check the Space's **Logs** tab and send me the error.

A free Space sleeps after a while with no visitors. The app wakes it when it opens, but the first grading after a
sleep can take a minute. **Open the /health link 5 minutes before any demo.**

## 4. The app

1. Copy this project's `app/lib` folder over yours (keep your `android/`, `web/` and `config/dev.json`).
2. `config/dev.json`:
   ```json
   {
     "SUPABASE_URL": "https://xxxx.supabase.co",
     "SUPABASE_ANON_KEY": "sb_publishable_...",
     "API_BASE_URL": "https://<your-name>-<space-name>.hf.space"
   }
   ```
3. Run:
   ```powershell
   flutter pub get
   flutter analyze
   flutter run --dart-define-from-file=config/dev.json
   ```
   Phase 1 is the default, so no extra flag is needed.

**Use two devices for the demo** (your phone and an emulator, or two phones): the app allows one account per
phone (FR-04), so the farmer and the arthi can't both sign up on the same phone.

**If you use an emulator, set its location first** (emulator toolbar → ⋯ → Location → search "Okara" → Set location).
An emulator starts in California. The arthi only sees listings within the distance on his Market screen (50 km by
default, up to 200 km).

## 5. Demo script (5 minutes)

1. **Farmer phone → Check grain quality → 3 photos** of a good handful, then of a moldy one. Show the grade, the score, each
   photo's result ("checked by the referee model" when the pipeline escalated), and the price range with its reasons.
2. **Farmer → New listing**: 1,000 kg, minimum Rs 2,200, take 3 photos → grade and price → **Publish**.
3. **Arthi phone → Market**: the listing appears with its grade and highest bid → **Place bid**.
   The farmer's screen shows the bid live.
4. Second bid from the arthi (higher). **Farmer → Accept** → both phones show the deal with the other side's contact
   details; "Confirming or reporting the deal: coming in the next phase".

## Daily during the demo period
* Run `supabase/seed/set_todays_rate.sql` with the day's rate. After 2 days without a new rate, estimates say
  "may be outdated", which is correct behaviour but looks bad in a demo.
* Open the Space's /health link before showing anything.

## Moving to phase 2
1. Build the app with `--dart-define=CORE_ONLY=false`.
2. In the SQL editor:
   ```sql
   update public.app_settings set value = '0'  where key = 'auto_verify_agents';
   update public.app_settings set value = '48' where key = 'fulfilment_window_hours';
   ```
3. Add Firebase (`flutterfire configure`), the Maps key, and the admin console (`docs/SETUP.md` steps 6–7).
