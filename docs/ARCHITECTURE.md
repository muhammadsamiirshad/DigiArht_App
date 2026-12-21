# DigiArht: how the system fits together, and how to change it

This version (v2) follows **design document v11** (Fig. 4.2 architecture, Fig. 4.18 schema, Appendix B interfaces,
Section 4 wireframes and use cases), together with the latest team decisions:

* grading: the **v2 pipeline** (checkpoint6);
* price: the **rule-based expert ranges** on the admin-entered Okara grade A rate, plus the 3-month seasonal outlook;
* scope: corn only, the Okara market only.

```
 Android app (Flutter)                       Admin console (Flutter web build, same project)
   │  sign-in, own rows, live updates           │  served by the API server at /console
   │  (Supabase client, row-level security)     │  reads as admin; every action through /admin/...
   ▼                                            ▼
 Supabase ── PostgreSQL + PostGIS ── Auth (phone OTP) ── Storage ── Realtime ── pg_cron
   ▲                       ▲
   │ SQL (owner account)   │ storage REST (service key, server only)
   │                       │
 DigiArht API server (FastAPI, Docker, Azure VM, HTTPS via Caddy)
   ├─ grading service: 5 ONNX models, v2 pipeline (models/manifest.json)              INT-01
   ├─ price service:   price/rules.py + outlook_model.json, nearest market, AMIS fallback  INT-02
   ├─ marketplace:     bid / accept / confirm / report / withdraw  → SQL functions
   ├─ admin:           verifications, suspensions, market rate, settings → append-only log
   └─ background:      notifications outbox → FCM; expire_deals() every 5 min; retention once a day
```

DD-01 Flutter, DD-02 Supabase, DD-03 FastAPI server, DD-04 models on the server, DD-05 bids in one locked
transaction, DD-06 anonymous bidding through a limited projection, DD-07 scheduled expiry.

## The rules that keep it safe

1. **The app never writes marketplace data directly.** Grades, bids, acceptance, confirmation and reports go through
   the server, which calls database functions (`supabase/migrations/0002_functions.sql`). Each function locks the
   listing (lock order: listing, then deal), checks every rule and writes in one transaction. The app's database role
   cannot call them (`0003_security.sql`).
2. **Every table has row-level security.** The app reads only its own rows. Agents see listings through
   `market_listings`, which has no farmer name and only an approximate location on a 0.02° grid (SEC-05, SEC-06).
   After publishing, only the transport terms and notes of a listing can change (`tg_listings_guard`).
3. **Every result records its version** (`grade_results.model_version`, `price_estimates.model_version`).
4. **Administrator actions are logged and cannot be edited or deleted** (`admin_actions` + append-only trigger, SEC-11).

## A listing's life (state machine: Draft → Active → In fulfilment → Completed, or Withdrawn)

| Step | App | Server (Appendix B) | Database |
|---|---|---|---|
| 1 Details + GPS (FR-05, FR-06) | `new_listing_screen.dart`: quantity in kg, minimum price per 40 kg, 2 transport terms | – | insert `listings` (status `draft`) |
| 2 Photos (FR-07..09) | `capture_screen.dart`: live camera only, level indicator, on-device check (`core/photo_check.dart`) | – | – |
| 3 Grade (FR-10, FR-11) | `grading_screen.dart` | `POST /listings/{id}/grade`: checks again → v2 pipeline per photo → mean of probabilities → store photos | `save_grade_result()` (once per listing), `sample_images` |
| 4 Price (FR-12, FR-13, FR-33) | `grading_screen.dart` (separate call, after the grade) | `POST /listings/{id}/price`: nearest market → latest rate (or stored AMIS price) × rules + outlook | `save_price_estimate()` |
| 5 Publish | `grading_screen.dart` / `listing_detail_screen.dart` | `POST /listings/{id}/publish` | `publish_listing()` → row in `market_listings` |
| 6 Bid (FR-21, FR-22) | `market_listing_screen.dart` | `POST /listings/{id}/bids` | `place_bid()` → notifications to farmer and outbid agent |
| 7 Accept (FR-15, FR-23) | `listing_detail_screen.dart` | `POST /listings/{id}/accept` | `accept_bid()` → `deals` row, `window_ends_at`, other bids closed |
| 8 Complete (FR-24..27) | `deal_screen.dart` | `POST /deals/{id}/confirm`, `POST /deals/{id}/report` (with reason) | `confirm_deal()`, `report_non_fulfilment()` → `penalties`, listing back to Active; `expire_deals()` by schedule |

## Requirement → where it is

| Requirement | Code |
|---|---|
| FR-01 phone OTP | `auth_screens.dart` (PhoneScreen, OtpScreen), Supabase Auth |
| FR-02 one role | `RoleScreen`; `profiles_insert` policy; role not updatable |
| FR-03 / NFR-05 Urdu-English | `lib/l10n/strings_*.dart`; `LanguageButton` in every app bar; push texts in `server/app/messages.py` |
| FR-04 one account per phone | `profiles.device_id unique`, Android ID |
| FR-05/06 listing + GPS | `new_listing_screen.dart`, `listings.location`, `approx_location` |
| FR-07 live camera only | `capture_screen.dart` (no gallery in the flow) |
| FR-08 photo count | setting `photos_required`, `GET /config` |
| FR-09 photo checks | on the phone `core/photo_check.dart`, on the server `grading/quality.py` (same limits from `/config`), retake flow |
| FR-10, FR-31, FR-32 grade + quality score, photos combined | `server/app/grading/` (`pipeline.py` = checkpoint6 logic, tested identical; mean of per-photo probabilities), `GradeCard` |
| FR-11 grade cannot change | `grade_results` primary key = listing, `save_grade_result()` refuses a second grade |
| FR-12/13, NFR-12 price + reasons | `server/app/price/`, `PriceCard` (factors, outlook, guide-only note) |
| FR-14, NFR-03 live bids | Realtime on `bids`, `listing_detail_screen.dart` |
| FR-15/16 accept, withdraw | `accept_bid()`, `withdraw_listing()` (closes all bids) |
| FR-17, FR-29 agent verification | `verification_screen.dart`, `submit_verification()`, console Verifications page, `review_submission()` |
| FR-18/19 map + filters | `market_screen.dart`, `nearby_listings()` (PostGIS) |
| FR-20 transport cost | `POST /transport-estimate`, `server/app/routing.py` |
| FR-21/22 bidding rules, anonymity | `place_bid()`, `market_listings`, `listing_bids()` labels |
| FR-23 contacts after acceptance | `deal_contacts()` |
| FR-24..27 window, confirm, report, penalty | `accept_bid()`, `confirm_deal()`, `report_non_fulfilment()`, `penalties`, `expire_deals()` + pg_cron |
| FR-28 notifications | `notifications` outbox → `server/app/push.py` → FCM (`profiles.fcm_token`); inbox; tap opens the listing or deal |
| FR-29 administrator console | `lib/main_admin.dart`, `lib/admin/` (Flutter web), OTP sign-in + `is_admin()` |
| FR-30 suspension | `suspend_account()` (until a date, with reason), console Accounts page, `SuspendedScreen` |
| SEC-11 administrator log | `admin_actions` (append-only), console Action log page |
| SEC-07 photo origin | live camera only; `sample_images.captured_at`, `device_model` |
| SEC-12 guide only | `ReferenceNotice` on the result and listing screens |
| FR-33 market data | `market_rates` (daily rate, console), `market_prices` (AMIS, `tools/load_market_prices.py`), `is_stale` |
| NFR-09 drafts survive failures | draft listing + `DraftPhotos` on the phone; price failure keeps the graded draft |
| NFR-10/11 change rules and models without an app update | `app_settings` + console Settings page; `models/manifest.json`; version columns |
| PR-03 retention | `expired_sample_images()`, `expired_identity_documents()`, `push.retention_once()` daily |
| SEC-01..12 | `0003_security.sql`, `auth.py` (token check, rate limit), `storage.py` (5-minute signed links), `.env` |

## How to change things

**Replace or retrain the models.** Export with `tools/export_onnx.py`, check with `tools/parity_check.py`, copy to
`server/models/`, give the manifest a new `version`, restart the container. Nothing else changes.

**Change thresholds.** They are in `manifest.json → thresholds`. They were fixed before the virgin test; if you change
them, write down when and why and run the evaluation again. Never tune them on the virgin set.

**Change a business rule** (deal hours, penalty days, photos per listing, minimum bid step, stale days, retention):
console → Settings. No code change.

**Change the price rules** (e.g. a new expert factor): edit `server/app/price/rules.py` (`B_LOW_FACTOR`), change the
version string, record the change in `PRICE_METHOD.md`, run `pytest`.

**Add a screen.** Put it in `app/lib/features/<area>/`, read and write through `data/repository.dart`, add its texts
to both string files, run `python tools/check_strings.py`.

**Add a marketplace action.** (1) a function in a new migration `0006_*.sql` that locks the listing and fails with
`_fail('CODE')`; (2) grant it to `service_role` only; (3) an endpoint in `server/app/routers/`; (4) the code in
`server/app/errors.py` and `err_CODE` in both string files; (5) tests in `server/tests/` and `supabase/tests/`.

**Add a notification.** Call `public.notify(user, 'kind', data)` in the SQL function, add the texts to
`server/app/messages.py`, add `n_kind_title / n_kind_body` to both string files and the kind to `check_strings.py`.

**Another market than Okara.** `markets` and `nearest_market()` already exist. Add the market's location, have the
administrator enter its rate, and give it its own outlook model (the current one is Okara only).

**Database changes.** Never edit an applied migration on the live project. Add `0006_...sql`, run it in the SQL
editor, and add tests.
