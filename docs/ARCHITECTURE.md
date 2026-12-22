# DigiArht: how the system fits together

Follows **design document v11** (Fig. 4.2 architecture, Fig. 4.18 schema, Appendix B interfaces, Section 4 use
cases) and the Stitch UI design. Scope: corn only, the Okara market only. Every service is on a free plan.

```
 Android app (Flutter)                           Admin console (Flutter web, same code: lib/main_admin.dart)
   │ sign-in, own rows, live updates               │ verifications, today's rate, suspensions, settings
   ▼                                               ▼
 Supabase ── PostgreSQL + PostGIS ── Auth (phone OTP, email) ── Storage ── Realtime ── pg_cron
   │                                   └─ Edge Function "push" → Firebase Cloud Messaging (FR-28)
   │
 Android app ──► DigiArht grading API (Hugging Face Space, digiarht-api-1)        INT-01
             ──► OpenRouteService (road distance, free key)  ·  OpenStreetMap tiles (no key)
```

* **Grading** (FR-10, FR-31, FR-32): the grading API grades each photo; the app combines the 3 photos and prices the
  result. Details: [`GRADING_API.md`](GRADING_API.md).
* **Price** (FR-12, FR-13, FR-33): `lib/grading/price_engine.dart`, the same expert rules as the API's
  `price-engine-v1`, on today's Okara grade A rate (or the last AMIS price, marked as older data), plus the 3-month
  outlook.
* **Marketplace and admin actions**: Supabase database functions (`supabase/migrations/0008_app_rpc.sql`).

## The rules that keep it safe

1. **The app never writes marketplace data directly.** Grades, bids, acceptance, confirmation and reports go through
   database functions. Each one locks the listing (lock order: listing, then deal), checks every rule and writes in
   one transaction (SEC-04). Errors come back as a code (`_fail('CODE')`), shown to the user as `err_CODE`.
2. **Every table has row-level security.** The app reads only its own rows. Arthis see listings through
   `market_listings`, which has no farmer name and only an approximate location on a 0.02° grid (SEC-05, SEC-06).
3. **Every result records its version** (`grade_results.model_version`, `price_estimates.model_version`, NFR-11).
4. **Administrator actions are logged and cannot be edited or deleted** (`admin_actions`, append-only, SEC-11).
5. **Input is checked twice.** Every form uses `core/validators.dart` (names, places, numbers) or a picker
   (district); the database repeats the important checks (lengths, district list, prices, bids) so nothing
   invalid is stored even if the app were bypassed.
6. **No secret keys in the app.** Only the Supabase *publishable* key, the grading API's gate key and the free ORS
   key are built in; all are in git-ignored `config/dev.json` or GitHub secrets.

## Code layout (`app/lib`)

| Folder | What |
|---|---|
| `core/` | settings from the build (`env.dart`), theme, display size (`ui_scale.dart`), districts of Pakistan (`districts.dart`), form checks (`validators.dart`), formats, location, photo check, push, error type |
| `data/` | `models.dart` (rows), `repository.dart` (every read and write) |
| `grading/` | `grading_api.dart` (the API client, combining photos), `price_engine.dart` (price rules + outlook) |
| `state/` | Riverpod providers: session, profile, settings, theme, language, display size |
| `features/auth`, `kyc` | sign-in (phone OTP or email), role, device binding, identity check |
| `features/farmer` | home, create listing, live camera, grading + price, my listings, price insights |
| `features/agent` | radar map, listings, bidding, freight calculator, my bids, penalty |
| `features/deals`, `notifications`, `profile` | deal screen and history, notification centre, settings, help |
| `features/common` | shared widgets (cards, badges, empty / error states), `messages.dart` (error texts, snack bars, confirm sheet), maps, `district_picker.dart` |
| `features/farmer/result_cards.dart` | the grade, price, outlook and notes cards (result screen and listing) |
| `admin/` | the admin console |
| `l10n/` | all texts in English and Urdu |

## A listing's life (Draft → Active → In fulfilment → Completed, or Withdrawn)

| Step | Screen | Database |
|---|---|---|
| 1 Details + GPS (FR-05, FR-06) | `create_listing_screen.dart` | `listings` row, status `draft` |
| 2 Photos (FR-07..09) | `capture_screen.dart`: live camera only, level indicator, on-phone check | – |
| 3 Grade (FR-10, FR-11, FR-32) | `grading_screen.dart` → grading API, 3 photos combined | `app_save_grade` (once per listing), photos in `grain-photos` |
| 4 Price (FR-12, FR-13, FR-33) | `grading_screen.dart` | `app_save_price_estimate` |
| 5 Publish | `grading_screen.dart` / `farmer_listing_screen.dart` | `app_publish_listing` → visible in `market_listings` |
| 6 Bid (FR-21, FR-22) | `place_bid_screen.dart` | `app_place_bid` → notifications |
| 7 Accept (FR-15, FR-23) | `farmer_listing_screen.dart` | `app_accept_bid` → `deals`, contacts unlocked, other bids closed |
| 8 Complete (FR-24..27) | `deal_screen.dart` | `app_confirm_deal`, `app_report_non_fulfilment` → penalties; `expire_deals()` by pg_cron |

## How to change things

| Change | Where |
|---|---|
| Business rules (deal hours, penalty days, photos per listing, bid step, stale days, `one_account_per_phone`) | Admin console → Settings. No code change. |
| Today's Okara rate | Admin console → Market rate. |
| Grading API address or key | `MODEL_API_URL` / `MODEL_API_KEY` in `config/dev.json` (or GitHub secrets), then rebuild. |
| Price rules | `lib/grading/price_engine.dart` (`PriceRules`), change `version`, keep the unit test in step with the API. |
| A new screen | `lib/features/<area>/`, data through `data/repository.dart`, texts in both string files, then `python tools/check_strings.py`. |
| A new marketplace action | a function in a new migration that locks the listing and fails with `_fail('CODE')`; `err_CODE` in both string files; a test in `supabase/tests/test_db.py`. |
| A new notification | `public.notify(user, 'kind', data)` in SQL; `n_kind_title` / `n_kind_body` in both string files; the kind in `tools/check_strings.py`. |
| The database | never edit an applied migration on the live project: add `00NN_….sql`, run it in the SQL editor, add tests. |
