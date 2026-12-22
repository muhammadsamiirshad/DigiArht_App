# Changelog

## 1.3.0: checked input everywhere, districts, push ready

### Input
* **District**: a searchable picker of all 172 districts of Pakistan (English and Urdu, older names such as
  Nawabshah or DG Khan also found). Type "o" and the list shows Okara and Orakzai; "ok" leaves Okara.
  Used in onboarding and Settings; shown in the user's language everywhere.
  The database refuses any other name (`0012_districts.sql`); old free-text districts are corrected or cleared.
* Every other form is checked the same way (`core/validators.dart`): names (letters only, 2-60), business and
  market names, landmark, quantity (1-25,000 mun, one decimal), reserve price, report reason, freight numbers,
  admin rate (Rs 300-30,000), suspension days, settings.

### Push notifications
* Ready to switch on: status-bar icon and colour, token kept up to date once per sign-in, removed on sign-out.
  `docs/PUSH_SETUP.md` rewritten step by step with a troubleshooting table. Needs your own Firebase project.

### Code
* `features/common/messages.dart` (errors and snack bars) and `features/farmer/result_cards.dart` split out of
  larger files; texts in both languages grouped by screen area; analyzer hints fixed; no debug printing.
* `supabase/make_all_migrations.sh` rebuilds `all_migrations.sql`. New tests for districts and form checks.

## 1.2.0: live grading API, release-ready

### Grading (the core feature)
* Grading now runs on the live **DigiArht grading API** (`digiarht-api-1`, Hugging Face Space). The demo grader,
  its settings picker and the one-photo quick check are gone.
* The original camera JPEG goes to the API unchanged (highest camera resolution); a small copy is kept for the screen
  and storage. Photos over 15 MB are re-encoded at JPEG 92.
* Follows the API guide: `X-API-Key`; 503 waits `Retry-After` and retries 3 times; timeout / 5xx retries once; 400
  shows the reason with *Take new photos*; 413 re-encodes and retries; 90 s per request; health call on app open.
* The result shows every API note, the price as a range for **Okara per 40 kg**, the 3-month outlook as its own card,
  and the badges *Uncertain grade, please retake the photos* and *Possible mold, inspect before selling*.
* "Server is waking up" note after 15 s; Settings → Grading service shows online / starting / not answering.

* No demo or placeholder left anywhere: the DEMO tag and its colour are gone too.
  `supabase/admin/clear_old_demo_grades.sql` deletes old test listings graded by the former demo grader.
* Sign-in errors show the real reason (SMS could not be sent, email not accepted, sign-ups off …).

### Administrators
* `supabase/admin/make_admin.sql` / `remove_admin.sql`: any number of administrators, by phone or email.

### Look
* **Display size** (Settings): *Compact*, the new default, fits about 15% more on every screen, like a
  higher-DPI display; *Standard* is the old size. Very large phone font sizes are capped at 115%.

### Release
* App id `pk.edu.uet.digiarht` (uninstall older test builds first), version 1.2.0+4, new launcher icon (adaptive).
* Release signing from `android/key.properties`, also from GitHub secrets in the build workflow; R8 shrinking off.

### Clean-up
* Removed: the unused FastAPI `server/` folder, feature switches from the first phase, `0007_core_phase.sql`,
  outdated setup guides, IDE files, helper scripts, about 120 unused texts.
* New `docs/GRADING_API.md`; `docs/ARCHITECTURE.md` rewritten for the current setup; README updated.

## 1.1.0 (v3): the Stitch design, fully working

### App (Flutter)
* **New look**: the Stitch design system (dark default + light, Inter bundled, 16/12/24 radii, 48 px targets),
  new shells: farmer Home · My listings · Create · Profile; arthi Radar · Listings · My bids · Profile.
* **All 49 Stitch screens** built (map in `docs/DESIGN_MAP.md`), with the design-document rules kept.
* **Sign in / sign up** with phone + OTP (as before) **or email + password** (Supabase built-in). Forgot password by
  emailed code. Email users give a contact number for deals (FR-23).
* **Onboarding**: role once (FR-02) → details → device binding screen (FR-04).
* **Identity check (FR-17)**: 3 steps with CNIC number, live CNIC front/back (no gallery) and optional selfie;
  pending / rejected (with the admin's note) / approved states; KYC documents screen.
* **Create listing in 2 steps**: quantity entered in mun, stored in kg; reserve price with today's rate as a hint;
  GPS shown on an OpenStreetMap mini-map; landmark.
* **Grading**: processing screen (real phases), quality certificate, price card with "Why this price" and outlook.
* **Farmer listing**: live bid stream, highest marked, accept-bid confirmation screen (window length from settings).
* **Arthi radar** on OpenStreetMap (free, no key): pins coloured by grade, radius circle, filter sheet (distance,
  minimum mun, grade, transport terms).
* **Freight calculator**: road km from OpenRouteService (free key) or 1.3 × straight line; truck size, diesel per km,
  labour, return trip → freight per 40 kg and the break-even bid; used for the margin on the bid screen.
* **Bidding**: steppers, quick raises, margin, confirm sheet, bid placed screen, outbid screen from the alert.
* **Deals**: countdown, contacts unlocked (call, WhatsApp, directions), two-check fulfilment confirmation, report
  sheet with quick reasons, deal steps; deal history with totals.
* **Penalty screen** (FR-26), **price insights** (AMIS chart, other markets, outlook), **notifications centre** with
  tabs, **notification settings**, **settings** (theme, language, details, model status), **help** (support
  contacts + searchable Q&A), **offline banner**, **skeletons / empty / error states**, **force update**,
  **suspended**.
* About 430 new texts in English and Urdu.

### Database (`supabase/migrations/0009_ui_v3.sql`)
Email + contact number on profiles, notification settings, CNIC number + `submit_verification_kyc`,
`market_price_history`, `market_price_board`, text settings + `app_set_text_setting` (admins only).
`all_migrations.sql` now includes 0009. One new test (17 in total).

### Push (`supabase/functions/push`)
Edge Function that sends FCM HTTP v1 pushes for each new notification, in the user's language, respecting the
user's settings. Set up with `docs/PUSH_SETUP.md`. Type-checked with TypeScript.

### Admin console
Shows the CNIC number; edits the four new text settings.

### Not done on purpose
Payments/escrow, weighbridge slips, crops other than maize, moisture readings, pickup dates, WhatsApp OTP — see
`docs/DESIGN_MAP.md` for why.
