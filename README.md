# DigiArht

**Corn (maize) quality grading, fair price and anonymous bidding for the Okara grain market.**
A farmer photographs a handful of corn; the app grades it (Good / Medium / Moldy, quality score 0–10), shows a fair
price per 40 kg from today's mandi rate, and puts the lot up for anonymous bids from verified commission agents
(arthis). Urdu (Nastaliq) and English, dark and light theme.

Final-year project, UET Lahore. Follows design document v11 and the Stitch UI design (49 screens).

| Folder | What | Tech |
|---|---|---|
| `app/` | Android app (farmer + arthi) and the admin console (`lib/main_admin.dart`, runs in Chrome) | Flutter, Riverpod, Supabase, OpenStreetMap, OpenRouteService, FCM |
| `supabase/` | Database: tables, security rules, marketplace functions, tests, `push` Edge Function | PostgreSQL + PostGIS, row-level security, Deno |
| `docs/` | Detailed guides (list at the end) | |

Grading runs on the team's **DigiArht grading API** (Hugging Face Space, `digiarht-api-1`), see
[`docs/GRADING_API.md`](docs/GRADING_API.md).

Everything runs on **free plans**: Supabase, Hugging Face Spaces, OpenStreetMap, OpenRouteService, Firebase Cloud
Messaging.

---

## Contents
1. [What you need](#1-what-you-need)
2. [Set up Supabase (once)](#2-set-up-supabase-once)
3. [Add your settings file](#3-add-your-settings-file)
4. [Run on your phone](#4-run-on-your-phone)
5. [Build the APK](#5-build-the-apk)
6. [Admin console](#6-admin-console)
7. [Build the APK on GitHub (no PC needed)](#7-build-the-apk-on-github-no-pc-needed)
8. [Optional extras](#8-optional-extras)
9. [Troubleshooting](#9-troubleshooting)
10. [Tests](#10-tests)

---

## 1. What you need

| Tool | Version | Notes |
|---|---|---|
| Flutter | **3.47 or newer**, stable channel | `flutter --version`. Built with 3.50. |
| Android Studio | latest | Only for the Android SDK. In **SDK Manager → SDK Tools** install: Android SDK Command-line Tools, **NDK (Side by side)**, **CMake 3.22.1**. |
| Java | 17 | Android Studio's bundled JDK is fine. |
| An Android phone | Android 8+ | Settings → About phone → tap *Build number* 7 times → Developer options → **USB debugging** on. |
| Chrome | any | For the admin console. |
| A Supabase account | free | https://supabase.com |

Check everything with:
```bash
flutter doctor
flutter doctor --android-licenses   # accept all
```

## 2. Set up Supabase (once)

1. **Create a project** at https://supabase.com (free plan, region Singapore or Mumbai is closest to Pakistan).
2. **Database → Extensions** → enable **pg_cron**.
3. **SQL Editor** → paste the **whole** of [`supabase/all_migrations.sql`](supabase/all_migrations.sql) → **Run**.
   It creates the tables, security rules, storage buckets and marketplace functions.
   **Already set up with an older version?** Run only the migrations you don't have yet, in order. For 1.3.0 that is
   [`supabase/migrations/0012_districts.sql`](supabase/migrations/0012_districts.sql) (the district list and check).
4. **Market prices** (for the price and the insights screen): run
   [`supabase/seed/amis_market_prices.sql`](supabase/seed) and then
   [`supabase/seed/set_todays_rate.sql`](supabase/seed) (edit today's rate in it first).
5. **Sign-in by phone** — Authentication → Sign In / Providers → **Phone** → on.
   Supabase asks for an SMS provider even though test numbers get no SMS: choose Twilio and enter placeholder
   values (or a free Twilio trial). Under **Test Phone Numbers and OTPs** add:
   ```
   923001111111=123456, 923002222222=123456, 923000000000=123456
   ```
   (farmer, arthi, admin). Real numbers get no SMS on the free setup — use test numbers or email.
6. **Sign-in by email** — Authentication → Sign In / Providers → **Email** → on, and turn **Confirm email OFF**
   (the built-in mailer only sends ~2 emails/hour to your own team). Real emails later: `docs/EMAIL_LATER.md`.
7. **Copy your keys** — Project Settings → **API Keys**: the **Project URL** and the **publishable** key
   (`sb_publishable_...`). Never use the *secret* / *service_role* key in the app or on GitHub.

## 3. Add your settings file

The settings file is **not** in the repo (it is in `.gitignore`). Create **`app/config/dev.json`**
(a template is in [`app/config/dev.example.json`](app/config/dev.example.json)):

```json
{
  "SUPABASE_URL": "https://YOUR-PROJECT-REF.supabase.co",
  "SUPABASE_ANON_KEY": "sb_publishable_...",
  "MODEL_API_URL": "https://jackmuller7007-usbro.hf.space",
  "MODEL_API_KEY": "the grading API key (ask Zain)",
  "ORS_API_KEY": "",
  "FIREBASE_API_KEY": "",
  "FIREBASE_APP_ID": "",
  "FIREBASE_SENDER_ID": "",
  "FIREBASE_PROJECT_ID": ""
}
```
Required: the two Supabase values and **`MODEL_API_KEY`** (without it the app cannot grade). The rest are optional:
empty values fall back to straight-line distance and no push to a closed phone.

> **Never commit `dev.json` or paste the API key into any file in the repo.** It is git-ignored for that reason.
> The key is built into the APK, where it can be pulled out, so it is only a basic gate; if it leaks, change it on
> the Space and rebuild.

## 4. Run on your phone

Plug the phone in by USB, allow USB debugging on the phone, then:
```bash
git clone https://github.com/muhammadsamiirshad/DigiArht_App.git
cd DigiArht_App/app
flutter pub get
flutter devices                                   # your phone should be listed
flutter run --dart-define-from-file=config/dev.json
```
Always run commands **inside the `app` folder** (that is where `pubspec.yaml` is).

`flutter run` makes a **debug** build, which is slow. To see the real speed:
```bash
flutter run --release --dart-define-from-file=config/dev.json
```

First use:
* Farmer phone: sign in with `03001111111`, code `123456` → *Farmer*.
* Arthi phone: `03002222222`, code `123456` → *Arthi* → Profile → KYC documents → send CNIC photos, then approve
  it in the admin console (Verifications). An arthi can only bid after approval.
* Testing both roles on **one** phone: the app allows one account per phone. In the admin console → Settings set
  `one_account_per_phone` to `0` while testing, and back to `1` afterwards.

## 5. Build the APK

```bash
cd app
flutter build apk --release --split-per-abi --dart-define-from-file=config/dev.json
```
The app id is **`pk.edu.uet.digiarht`** (from version 1.2.0; earlier test builds were `com.example.digiarht`).
Android treats them as two different apps, so **uninstall the old DigiArht** before installing this one.
The APK is in `app/build/app/outputs/flutter-apk/`. Send **`app-arm64-v8a-release.apk`** (fits almost every phone
since 2017). One APK for every phone: leave out `--split-per-abi` and send `app-release.apk`.

Sharing on WhatsApp: attach it as a **Document**. On the other phone: tap it → allow *Install unknown apps* →
Install. If Play Protect warns about an unknown developer: **More details → Install anyway**.
The app talks to your Supabase project over the internet, so every installed copy sees the same listings and bids.
Details: [`docs/SHARE_APK.md`](docs/SHARE_APK.md).

### Release signing (for the Play Store, or so updates always install over each other)

Without this the APK is signed with your PC's debug key: fine for WhatsApp sharing, but an APK built on another PC
(or on GitHub) cannot update it, and the Play Store refuses it. Once:
```bash
keytool -genkey -v -keystore android/app/upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
Then create **`app/android/key.properties`** (git-ignored):
```
storePassword=the password you chose
keyPassword=the password you chose
keyAlias=upload
storeFile=upload-keystore.jks
```
Every `flutter build apk --release` / `flutter build appbundle --release` is now signed with it. **Back up the
`.jks` file and the passwords**: if they are lost, the app can never be updated on Play. Never commit them
(both are in `.gitignore`). For the Play Store build an App Bundle:
`flutter build appbundle --release --dart-define-from-file=config/dev.json`.

## 6. Admin console

Runs in Chrome from the same code:
```bash
cd app
flutter run -d chrome -t lib/main_admin.dart --web-port 5000 --dart-define-from-file=config/dev.json
```

**Phone app and admin console together, one command** (Windows, inside `app`, phone plugged in):
```powershell
powershell -ExecutionPolicy Bypass -File tools\run_all.ps1
```
The admin console opens in Chrome in its own window (http://localhost:5000) and the app installs on the phone in
release mode; add `-DebugMode` for hot reload. In VS Code (open the repository folder, `DigiArht_App`): Run and Debug → **App + admin console** → ▶. Pick the
phone as the device in the status bar first.
**Administrators.** An administrator is an account whose profile has the role `admin`. Nobody can make
themselves one from the app; it is set in the Supabase SQL Editor. You can have as many as you need.

1. Add the admin's number to the Supabase test numbers (step 2.5), e.g. `923000000000=123456`.
2. Open the console and sign in once with `03000000000`, code `123456`. It says "not an administrator".
   (Signing in on the phone app also works, but **do not pick Farmer or Arthi** there.)
3. Supabase → SQL Editor → run [`supabase/admin/make_admin.sql`](supabase/admin/make_admin.sql) with that number.
   It must say "… is now an administrator". If it says "No account for … yet", do step 2 first.
   Sign in again: you are in. The phone app then shows an "administrators use the console" screen.

More admins: repeat with another number (or an email account). To take the rights away:
[`supabase/admin/remove_admin.sql`](supabase/admin/remove_admin.sql).

The console approves arthis' identity checks, enters today's mandi rate, suspends accounts and edits settings
(deal window, penalties, support contacts, minimum app version, `one_account_per_phone`).

## 7. Build the APK on GitHub (no PC needed)

1. Repo → **Settings → Secrets and variables → Actions → New repository secret**:
   `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `MODEL_API_KEY` (required); optional: `ORS_API_KEY`,
   `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_SENDER_ID`, `FIREBASE_PROJECT_ID`, and `MODEL_API_URL` only if
   the grading API moves. Release signing (optional): `KEYSTORE_BASE64` (the output of
   `base64 -w0 upload-keystore.jks`), `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`.
2. **Actions → Build APK → Run workflow** (it also runs on every push to `main` that changes `app/`).
3. When it finishes: open the run → **Artifacts → digiarht-apk** → download the APK.

## 8. Optional extras

| Feature | Free service | Guide |
|---|---|---|
| Road distance in the freight calculator | OpenRouteService: https://openrouteservice.org/dev/#/signup → Dashboard → Tokens → create (2,000 routes/day) → `ORS_API_KEY`. Without it: 1.3 × straight line, said on screen. | – |
| **Push notifications** to a closed phone | Firebase (free) + the `push` Edge Function, about 20 minutes once | [`docs/PUSH_SETUP.md`](docs/PUSH_SETUP.md) |
| Confirmation / password-reset emails | Brevo SMTP (300 emails/day) | `docs/EMAIL_LATER.md` |

## 9. Troubleshooting

| Error | Fix |
|---|---|
| `No pubspec.yaml file found` | You are not in the `app` folder: `cd app`. |
| `Unresolved reference 'util'` / `Properties` in `build.gradle.kts` | Put `import java.util.Properties` at the very top of `android/app/build.gradle.kts` and use `Properties()`. |
| `NDK ... did not have a source.properties` / NDK missing | Android Studio → SDK Manager → SDK Tools → install **NDK (Side by side)**. |
| `CMake '3.22.1' was not found` | SDK Manager → SDK Tools → tick *Show package details* → **CMake 3.22.1**. |
| `CallbackToFutureAdapter` / camera_android_camerax compile error | `flutter pub add camera_android` |
| `No such host is known (storage.googleapis.com)` / timeouts | Network problem; check internet / DNS and run again. |
| `:app:minifyReleaseWithR8` … `Failed to load manifests` | Already fixed in `android/app/build.gradle.kts` (shrinking off). If it comes back: `flutter clean`, `flutter pub get`, build again. |
| Grading says "update the app" | The build has a wrong or missing `MODEL_API_KEY`. Fix `config/dev.json` and rebuild. |
| Grading says "server is starting" / takes a minute | The free Space was asleep. It wakes on the first request; try again after a minute. Settings → Grading service shows its state. |
| Screens look too small or too big | Profile → Settings → Display size: *Compact* (default, more on screen) or *Standard*. |
| Map says "Your location is needed" and Android never asks for location | The 5 `<uses-permission>` lines are missing from `android/app/src/main/AndroidManifest.xml` (INTERNET, CAMERA, ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION, POST_NOTIFICATIONS). Add them, `flutter clean`, run again. Indoors: turn on *Improve accuracy* in the phone's Location settings, or tap *Use Okara grain market for now*. |
| "This phone already has an account" | One account per phone (FR-04). Use the existing account, another phone, or set `one_account_per_phone = 0` while testing. |
| "Email sign-up is not open yet" | Turn **Confirm email OFF** in Supabase (step 2.6), or set up Brevo. |
| "Please choose your district from the list" | The district must be picked from the list. Run `0012_districts.sql` if the database is older than 1.3.0. |
| Old listings from the demo grader (before 1.2.0) still show | Run [`supabase/admin/clear_old_demo_grades.sql`](supabase/admin/clear_old_demo_grades.sql) once. |
| Deleting a draft says "something went wrong" | Run `supabase/migrations/0011_draft_delete_fix.sql` (already inside `all_migrations.sql`). |
| App opens on a "Missing settings" screen | `app/config/dev.json` is missing or you forgot `--dart-define-from-file=config/dev.json`. |
| Warnings about *Kotlin Gradle Plugin (KGP)* | Only a warning about future Flutter versions; the build still works. |

## 10. Tests

```bash
# app logic (grading API reply, combining photos, price rules, districts, form checks, freight, formats)
cd app && flutter analyze && flutter test

# database rules (needs a local PostgreSQL 16 + PostGIS, see supabase/tests/run_db_tests.sh)
bash supabase/tests/run_db_tests.sh
```

## Project structure

```
app/                         Flutter app (Android) + admin console (Flutter web)
  lib/
    main.dart                app start: settings check, Supabase, push, theme, language
    main_admin.dart          admin console start
    core/                    no screens: settings (env), theme, display size, districts, validators,
                             formats, location, photo check, push, error type
    data/                    models.dart (rows), repository.dart (every Supabase read and write)
    grading/                 grading_api.dart (grading API client), price_engine.dart (price rules)
    state/                   Riverpod providers (session, profile, settings, theme, language)
    features/<area>/         screens by area: auth, farmer, agent, deals, kyc, notifications, profile
    features/common/         shared widgets, messages (errors, snack bars), maps, district picker
    admin/                   admin console pages
    l10n/                    every text in English and Urdu, grouped by screen area
  test/logic_test.dart       unit tests
  tools/check_strings.py     checks both string files have the same keys and placeholders
  tools/run_all.ps1          starts the phone app and the admin console with one command
  config/dev.example.json    template for the (git-ignored) settings file
supabase/
  migrations/                database, in order (0001...); all_migrations.sql = all of them in one file
  make_all_migrations.sh     rebuilds all_migrations.sql after adding a migration
  admin/                     SQL for administrators (make / remove admin, clean-up)
  seed/                      market prices and today's rate
  functions/push/            Edge Function that sends push notifications
  tests/                     database tests (pytest)
docs/                        guides (below)
```

## Docs

| File | What |
|---|---|
| `docs/GRADING_API.md` | The grading API: what the app sends, retries, how results and prices are shown |
| `docs/DESIGN_MAP.md` | Every Stitch screen → its file, and what was left out and why |
| `docs/SHARE_APK.md` | Sharing the APK and testing on two phones |
| `docs/PUSH_SETUP.md` | Push notifications (Firebase + Edge Function) |
| `docs/EMAIL_LATER.md` | Real emails with Brevo |
| `docs/ARCHITECTURE.md` | How the parts fit, requirement → code |
| `CHANGELOG.md` | What changed in each version |
