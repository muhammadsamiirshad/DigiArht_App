# DigiArht: setup and deployment, step by step

Do the steps in this order. Each step says what you get at the end, so you know it worked before moving on.

| Part | Runs on | Cost |
|---|---|---|
| Database, sign-in, photo storage, live updates | Supabase Free plan | free (pauses after ~7 days with no activity) |
| API server + 5 ONNX models | 1 Linux VM with Docker (Azure for Students) | covered by the $100 student credit |
| HTTPS certificate | Caddy (Let's Encrypt) | free |
| Push notifications | Firebase Cloud Messaging | free |
| Map + road distance | Google Maps Platform | free monthly usage caps; needs a card on file |
| Admin console | Flutter web build, served by the same API server at `/console` (Fig. 4.2) | free |
| One-time codes (SMS) | Supabase test numbers for now | free; real SMS costs per message |

---

## 1. Supabase (database, sign-in, storage)

1. Create a project at supabase.com. Pick the region closest to Pakistan (e.g. Mumbai or Singapore). Save the database password.
2. **SQL Editor** → run these files **in order**, each one completely:
   `supabase/migrations/0001_schema.sql`, `0002_functions.sql`, `0003_security.sql`, `0004_storage_realtime.sql`, `0005_scheduled_jobs.sql`.
   If 0005 fails, enable **pg_cron** under Database → Extensions and run it again. (The server also runs the same job every 5 minutes as a backup.)
3. **Authentication → Sign In / Providers → Phone**: enable it.
   * Supabase needs an SMS provider configured even for test numbers. Create a free Twilio trial account and paste its Account SID / Auth Token / Message Service SID. Nothing is sent to test numbers.
   * **Test Phone Numbers and OTPs**: add one line per team phone, number with country code and no `+`, e.g. `923001234567=123456`. Set **Test OTPs Valid Until** to a date after your defence.
   * Anyone who knows a test number and its code can sign in as that user. Keep them inside the team; remove them before a public pilot and switch to real SMS.
4. **Project Settings → API**: copy the **Project URL**, the **anon / publishable key** (app + admin console) and the **service_role / secret key** (server only, never in the app, SEC-10).
5. **Connect** (top bar) → **Session pooler** → copy the connection string (IPv4; the direct connection is IPv6-only). This is `DATABASE_URL` for the server.
6. **Create the administrator** (FR-29: admin accounts are made by the team, never through the app):
   sign in once on the admin console (`https://<api-domain>/console/`, step 6) with your test number. It will say "not an administrator". Then in the SQL Editor:
   ```sql
   insert into public.profiles (id, role, full_name)
   select id, 'admin', 'DigiArht Admin' from auth.users where phone = '923001234567';
   ```

**Done when:** Table Editor shows the tables (`profiles`, `verification_submissions`, `listings`, `sample_images`, `grade_results`, `price_estimates`, `markets`, `market_prices`, `market_rates`, `bids`, `deals`, `penalties`, `notifications`, `admin_actions`, ...), Storage shows buckets `grain-photos` and `agent-docs`, and `markets` has the Okara row.

## 2. Export the models (Google Colab)

1. Copy this repository's `server` folder to your Drive, e.g. `MyDrive/FYP/digiarht/server`.
2. In a Colab notebook:
   ```python
   !pip install -q onnx onnxruntime "opencv-python-headless<5" "pillow<12"
   %cd "/content/drive/MyDrive/FYP/continue where claude left us"
   !python /content/drive/MyDrive/FYP/digiarht/server/tools/export_onnx.py --weights results/pipeline/weights --tag fold0 --data data --out onnx_export
   !python /content/drive/MyDrive/FYP/digiarht/server/tools/parity_check.py --models onnx_export --tag fold0
   ```
3. The export prints `OK` for each of the 5 models. The parity check must print **PASS**. **Save that printout**: it is your evidence that the deployed system is the system you evaluated.
4. Download `onnx_export/*` into `server/models/` (next to `outlook_model.json`).

Notes:
* The models use the **70% crop** (checkpoint4/6). checkpoint5 used 85%. Never mix them; the manifest stores the crop.
* `fold0` is fine for development and the demo. For the final app, train each role once on all the data, export with `--tag all --version grading-v2.1` and replace the folder. The grade history keeps the version of every result (NFR-11).
* Before the real models exist, `python tools/make_dummy_models.py models` gives stand-in models so you can deploy and test everything else. Their grades mean nothing.

## 3. Firebase (push notifications)

1. console.firebase.google.com → create a project → add an **Android app** with package name `pk.edu.uet.digiarht`.
2. In the `app` folder (after `flutter create` in step 7), run `dart pub global activate flutterfire_cli` then `flutterfire configure --platforms=android`. That adds `google-services.json` and the Gradle plugin.
3. Project settings → **Service accounts** → **Generate new private key**. On the server, save it as `server/secrets/firebase.json`.

The app works without Firebase too (the in-app inbox still updates live); only phone pop-ups need it.

## 4. Google Maps (map + road distance)

In console.cloud.google.com (billing account with your card):
1. Enable **Maps SDK for Android** and **Routes API**.
2. Create **two** API keys:
   * **App key**: restrict to *Android apps* (package `pk.edu.uet.digiarht` + your SHA-1 from `cd android && ./gradlew signingReport`) and to Maps SDK for Android.
   * **Server key**: restrict to the Routes API and to the server's IP address.
3. Set a **budget alert** (e.g. $5) and lower the daily quota. The free monthly caps are far above a student pilot, but an alert protects the card.

## 5. The API server (Azure for Students)

1. Sign up at azure.microsoft.com/free/students with your **university email** (no card needed, $100 credit).
2. Create a **Virtual machine**: Ubuntu 24.04 LTS, size **B2s (2 vCPU, 4 GB)** is comfortable; **B1ms (2 GB)** works with a swap file. Check the monthly price in the Azure pricing calculator against your credit. Allow inbound ports 22, 80 and 443.
3. DNS: add an **A record** such as `digiarht-api.zainiqbal.tech` → the VM's public IP.
4. On the VM:
   ```bash
   curl -fsSL https://get.docker.com | sudo sh && sudo usermod -aG docker $USER && newgrp docker
   # only on a 2 GB VM: add swap
   sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile && echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
   git clone <your private repo> digiarht && cd digiarht/server     # or copy the folder with scp
   cp .env.example .env && nano .env        # fill in every value
   mkdir -p secrets && nano secrets/firebase.json   # paste the service-account JSON (or set FCM_ENABLED=false)
   docker compose up -d --build
   docker compose logs -f api               # look for "grading models loaded: grading-v2-fold0"
   ```
5. Load the stored AMIS prices (FR-33 fallback: used when no current rate has been entered):
   ```bash
   docker compose exec api python tools/load_market_prices.py data/amis_maize_master_clean.csv
   ```
   It prints how many monthly prices and markets it loaded.
6. Open `https://digiarht-api.zainiqbal.tech/health` in a browser.

**Done when:** health shows your `grading_model` version and `"grading_error": null`.

Updating the models later: copy the new files into `server/models/`, then `docker compose restart api`. No app update (NFR-10).

If Azure refuses your account: any small VM works the same way (Google Cloud e2-medium with your card, Oracle Cloud Always Free). Hugging Face Spaces is **not** an option any more: since mid-2026, Docker Spaces on free CPU need a paid PRO plan.

## 6. Admin console (Flutter web, served by the API server)

The console is the same Flutter project built for the web (Fig. 4.2, Fig. 4.16). It uses only the public anon key; every
administrator action goes through the server's `/admin/...` endpoints, which check the admin role and write the
append-only action log (SEC-11).

1. On your PC, after step 7's `flutter create` (it adds the `web` folder):
   ```bash
   cd app
   flutter build web -t lib/main_admin.dart --base-href /console/ --dart-define-from-file=config/dev.json
   ```
2. Copy everything in `app/build/web/` to `server/admin_web/` on the VM (`scp -r build/web/* user@vm:~/digiarht/server/admin_web/`), then `docker compose restart api`.
3. Open `https://<api-domain>/console/` and sign in with the admin test number (create the admin row as in step 1.6).
4. **Enter today's Okara grade A rate first** (Market rate page). Until a current rate exists, estimates use the last stored AMIS price and are always marked "may be outdated".

`ADMIN_ORIGINS` in `.env` stays empty: the console is on the same address as the API, so no CORS is needed.
To try the console from your PC before deploying it, run the "Admin console (Chrome)" launch in VS Code (port 5000)
and set `ADMIN_ORIGINS=http://localhost:5000` on the server while you test.

## 7. The Android app

Needs Flutter 3.27 or newer (stable channel) and Android Studio.

```bash
cd app
flutter create --org pk.edu.uet --project-name digiarht --platforms android,web .
python tools/patch_android.py            # permissions, Maps key placeholder, minSdk 26
rm -f test/widget_test.dart               # the counter test that flutter create adds
#   put the App key in android/local.properties:  MAPS_API_KEY=AIza...
flutterfire configure --platforms=android   # Firebase (step 3)
cp config/dev.example.json config/dev.json  # fill in SUPABASE_URL, SUPABASE_ANON_KEY, API_BASE_URL
flutter pub get
flutter analyze
flutter test
flutter run --dart-define-from-file=config/dev.json
```

Release APK for the trial phones:
```bash
flutter build apk --release --dart-define-from-file=config/dev.json
```
(Set up an upload key and `key.properties` as in the Flutter "Build and release an Android app" guide before giving the APK to farmers.)

If `flutter pub get` reports a version conflict (newer Flutter versions sometimes need newer plugin majors),
run `flutter pub upgrade --major-versions` and then `flutter analyze`.

**`flutter analyze` must show no errors.** The app code was written without a Flutter SDK available (see README, "What was and wasn't tested"), so expect a few small fixes on the first run. Paste any error and it is quick to fix.

## 8. Daily operation

* **Every morning:** enter the Okara grade A rate in the admin console (FR-33). After `rate_stale_days` (2) without a new rate, every estimate shows "may be outdated" (farmers can press "Update price" after you enter a new one).
* Review pending agents (their CNIC photos) the same day. Look at the Deals page for reported and disputed deals.
* Rules such as the fulfilment window (48 h), penalty days (14) and photos per listing (3) are on the Settings page (NFR-10: no app update needed).
* The server deletes grain photos and identity documents after `retention_days` (365) once a day (PR-03).
* Supabase Free pauses after a week of no activity. Before a demo, open the dashboard and the app once.

## 9. Running the tests yourself

```bash
# server (Linux, macOS or WSL)
cd server && pip install -r requirements-dev.txt && pytest -q
# database: needs PostgreSQL 16 + PostGIS locally (WSL: sudo apt install postgresql postgis)
bash supabase/tests/run_db_tests.sh
# app
cd app && python tools/check_strings.py && python tools/check_brackets.py && flutter analyze && flutter test
```
