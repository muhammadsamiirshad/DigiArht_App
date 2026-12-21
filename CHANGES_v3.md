# v3: the Stitch design, fully working

## App (Flutter)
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

## Database (`supabase/migrations/0009_ui_v3.sql`)
Email + contact number on profiles, notification settings, CNIC number + `submit_verification_kyc`,
`market_price_history`, `market_price_board`, text settings + `app_set_text_setting` (admins only).
`all_migrations.sql` now includes 0009. One new test (17 in total).

## Push (`supabase/functions/push`)
Edge Function that sends FCM HTTP v1 pushes for each new notification, in the user's language, respecting the
user's settings. Set up with `docs/PUSH_SETUP.md`. Type-checked with TypeScript.

## Admin console
Shows the CNIC number; edits the four new text settings.

## Not done on purpose
Payments/escrow, weighbridge slips, crops other than maize, moisture readings, pickup dates, WhatsApp OTP — see
`docs/DESIGN_MAP.md` for why.
