# DigiArht frontend: setup (Supabase only, no server yet)

> **v3 (Stitch design):** already running v2? Do only `docs/V3_SETUP.md`. New project: follow this file, but run
> `supabase/all_migrations.sql` (it includes 0009), then do steps 2–6 of `docs/V3_SETUP.md`.

Everything in the design document runs with **Supabase as the only backend**: the Android app (farmer and arthi)
and the administrator console (Flutter web). Your grading model is plugged in later with one address
(`docs/MODEL_ENDPOINT.md`). Until then a labelled **DEMO** grader stands in.

**What works**
* **Sign-in:** phone OTP sign-in (FR-01), one role per account (FR-02), one account per phone (FR-04), and Urdu / English
  on every screen (FR-03, NFR-05).
* **Farmer:**
  * a new listing in kg with minimum price, transport terms and GPS (FR-05, FR-06);
  * a live camera with a level indicator and on-phone photo checks (FR-07 to FR-09);
  * the grade and quality score (FR-10, FR-11), the price range with its reasons, and the 3-month outlook
    (FR-12, FR-13, FR-33);
  * publishing, live bids (FR-14), accepting (FR-15), withdrawing (FR-16) and editing the transport terms.
* **Check grain quality:** grade and price without making a listing, for showing the model.
* **Arthi:**
  * identity documents (FR-17);
  * nearby listings on a map and a list with filters (FR-18, FR-19);
  * transport cost (FR-20);
  * anonymous bids above the highest (FR-21, FR-22);
  * "My bids".
* **Deal:** contacts after acceptance (FR-23), fulfilment window (FR-24), confirm (FR-25), report with a reason and
  penalty (FR-26), and expiry (FR-27, every 5 minutes by pg_cron).
* **Notifications:** an in-app inbox, live, with a banner while the app is open; tapping one opens the listing or deal (FR-28).
* **Admin console:**
  * OTP sign-in for administrators only (FR-29);
  * verification review with 5-minute document links (UC-13, SEC-08);
  * suspension with a reason and a number of days (FR-30), and reported or disputed deals;
  * the daily Okara rate (FR-33), the rules (NFR-10), and the append-only action log (SEC-11).

**What needs a server, and is honest about it now**
* **Push to a closed phone (FCM):** sending needs a server holding the Firebase key. For now notifications show when
  the app is open.
* **Road distance (FR-20):** without a routing service, the transport cost uses 1.3 × the straight-line distance,
  labelled "approximate".
* **Grade integrity:** with no server between the phone and the database, the grade is written by the app through a
  checked function. It can be written once only, for the farmer's own draft, in his own photo folder. But a tampered
  copy of the app could still send a made-up grade. When the grading server exists, one line in
  `0008_app_rpc.sql` (at the end) hands grade writing back to the server. Say this plainly if an examiner asks.
* **Deleting old photos and documents after the retention period (PR-03):** this is the server's daily job, so it
  doesn't run yet. Nothing is deleted early.

---

## 1. Supabase (about 20 minutes)

1. supabase.com → **New project** (Free). Pick a region close to Pakistan (Mumbai or Singapore). Save the database password.
2. **SQL Editor → New query.** Paste each file and **Run** it, one at a time, in this order:
   `supabase/migrations/0001_schema.sql`, `0002_functions.sql`, `0003_security.sql`, `0004_storage_realtime.sql`,
   `0005_scheduled_jobs.sql`, `0006_server_rpc.sql`, **`0008_app_rpc.sql`**.
   **Skip `0007_core_phase.sql`:** it verifies agents automatically, and this version has the admin console to do that.
   Then run the seed files:
   * `supabase/seed/amis_market_prices.sql` (AMIS prices for 28 markets);
   * `supabase/seed/set_todays_rate.sql`, after **changing the two numbers to today's rate**. You can enter the
     rate from the console later.
3. **Authentication → Sign In / Providers → Phone**: turn it on.
   * Supabase requires an SMS provider here even though nothing is sent to test numbers. Choose Twilio and enter
     placeholder values; if the dashboard refuses them, make a free Twilio trial and paste its values.
   * In **Test Phone Numbers and OTPs**, enter for example
     `923001111111=123456, 923002222222=123456, 923003333333=123456` (farmer, arthi, admin; country code, no `+`).
     Set **Valid Until** to after your defence. Keep these numbers inside the team.
4. **Make the administrator** (administrators can't sign up in the app, UC-15):
   1. Open the console (step 3 below) and sign in once with the admin test number. It will say "not an administrator".
   2. Then, in the SQL editor:
   ```sql
   insert into public.profiles (id, role, full_name)
   select id, 'admin', 'DigiArht Admin' from auth.users where phone = '923003333333';
   ```
5. **Project Settings → API Keys**: copy the **publishable** key. **Project Settings → General**: copy the URL.
   The secret / service key is **not** needed anywhere in this version. Never put it in the app.

## 2. The Android app

In your existing `app` folder (it already has `android/` and `web/` from `flutter create`):

1. Replace `lib`, `test`, `pubspec.yaml` and `config/dev.example.json` with the ones from this zip, and add the new
   `assets` folder (it holds the outlook model).
2. `config/dev.json`:
   ```json
   {
     "SUPABASE_URL": "https://xxxx.supabase.co",
     "SUPABASE_ANON_KEY": "sb_publishable_...",
     "MODEL_API_URL": "",
     "MODEL_API_KEY": "",
     "MODEL_IMAGE_FIELD": "image"
   }
   ```
   Leave `MODEL_API_URL` empty until your endpoint works (`docs/MODEL_ENDPOINT.md`).
3. The map needs a Google Maps key. In `android/local.properties` add `MAPS_API_KEY=AIza...`, with
   "Maps SDK for Android" enabled on your Google Cloud project. Without it the map is blank, but the list view works.
4. Run:
   ```powershell
   flutter pub get
   flutter analyze
   flutter test
   flutter run --dart-define-from-file=config/dev.json
   ```

Use **two devices** (a phone and an emulator), because it is one account per phone. Set the emulator's location to
Okara (⋯ → Location), or the arthi won't see the farmer's listing nearby.

## 3. The admin console (Flutter web)

Try it on your PC:
```powershell
flutter run -d chrome -t lib/main_admin.dart --dart-define-from-file=config/dev.json --web-port=5000
```
To host it for free, build it and put the `build/web` folder on any static host (Netlify, Vercel, Cloudflare Pages):
```powershell
flutter build web -t lib/main_admin.dart --dart-define-from-file=config/dev.json
```

## 4. Plugging in the model later
Set `MODEL_API_URL` in `config/dev.json` and rebuild. The DEMO labels disappear, results carry your model
version, and nothing else changes. Old listings graded by the demo grader keep their DEMO mark, because grades
are never changed (FR-11).

## 5. Demo order
1. **Console:** enter today's rate.
2. **Arthi phone:** sign up as Arthi → send the CNIC photos.
3. **Console:** approve the arthi.
4. **Farmer phone:** do **Check grain quality** (shows the grading), then **New listing**, then 3 photos, the
   grade and price, and **Publish**.
5. **Arthi:** Market → the listing → **Place bid**. The farmer sees it live, with a banner.
6. **Farmer:** **Accept**. Both sides see each other's contacts and the time left.
7. **Both:** **Confirm completed**, so the deal is Completed. Or the farmer reports non-fulfilment, which penalises
   the arthi and reopens the listing.
