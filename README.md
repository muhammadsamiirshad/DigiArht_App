# DigiArht (v3 — Stitch design)

Corn quality grading from phone photos (Good / Medium / Moldy, quality score 0–10), a fair price range for the
Okara market, and anonymous bidding between farmers and verified commission agents. Urdu and English.
Final year project, UET Lahore. This version follows **design document v11** and uses the **Stitch UI design** (49 screens,
dark + light). `CHANGES_v3.md` lists what changed; `docs/DESIGN_MAP.md` maps every Stitch screen to its file;
**`docs/V3_SETUP.md` is the upgrade guide** for a project that already runs v2.

| Folder | What | Tech |
|---|---|---|
| `app/` | Android app (farmer + agent) **and** the administrator console (`lib/main_admin.dart`, Flutter web) | Flutter, Riverpod, Supabase, camera, sensors, OpenStreetMap (flutter_map), OpenRouteService, FCM |
| `server/` | Grading service (v2 pipeline, ONNX), price service (expert rules + outlook), marketplace + admin API; serves the console at `/console` | FastAPI, ONNX Runtime, OpenCV, Docker, Caddy |
| `supabase/` | Schema (Fig. 4.18), security rules, marketplace functions, tests, the `push` Edge Function | PostgreSQL, PostGIS, row-level security, pg_cron, Deno |
| `docs/` | `SETUP.md` (deploy step by step), `ARCHITECTURE.md` (how it fits, requirement → code, how to change it) | |

**Now: the complete frontend with Supabase only.** Start with **docs/FRONTEND_SETUP.md**. The Android app (farmer
and arthi) and the admin console (Flutter web) cover the design document's features. Every marketplace rule runs in
database functions (`supabase/migrations/0008_app_rpc.sql`). Grading calls **your model endpoint**: paste its
address into `app/config/dev.json` (**docs/MODEL_ENDPOINT.md**). Until then a demo grader stands in, and every
result it gives is marked DEMO. The price is worked out on the phone with the expert rules and the outlook model.

`server/` is the application server for later. It isn't needed now, but its `tools/` (ONNX export, parity check,
AMIS loader) are useful. `docs/CORE_SETUP.md` and `docs/SETUP.md` describe the server deployment.

## What was and wasn't tested

Tested here:
* **Database** (`supabase/tests/test_db.py`, 17 tests, including 0009: email accounts need a contact number, CNIC
  check, price history, admin text settings; on PostgreSQL 16 + PostGIS, including the whole flow through
  the app functions of 0008: photos, grade once, price, publish, verify, bid, accept, confirm, admin actions):
  * role rules and row-level security; the grade can be saved only once (FR-11);
  * bidding rules, with **two agents bidding at the same moment** (exactly one wins);
  * the In fulfilment state, accepting a bid, and contacts shown only to the two sides of a deal;
  * non-fulfilment report with a reason: penalty row, rating, the listing reopens with **all** bids closed;
  * expiry, suspension until a date, the verification submission flow;
  * the append-only administrator log, nearest market, and retention.
* **Server** (`server/tests`, 29 tests; the API tests run twice, once with a direct database connection and once over
  HTTPS as on the Space):
  * the pipeline gives **exactly the same decision as checkpoint6's `decide_v2`** on 12,000 random cases;
  * price rules (your original tests, unchanged), the AMIS fallback and the stale flag;
  * a full API run on the Appendix B paths (grade → price → publish → bid → accept → confirm / report, photo
    rejection, admin verification / suspension / market rate / settings) with stand-in models.
* **AMIS loader**: 1,684 monthly prices for 28 markets loaded from `amis_maize_master_clean.csv`.
* **Text files**: every key the app uses exists in both Urdu and English, with the same placeholders.

Not tested here (no Flutter SDK, no real Supabase project and no real models in this environment):
* The Flutter app and console were written but **not compiled**, and `flutter test` (price engine vs the Python
  engine, model-reply parsing, combining photos) has not been run here. Run `flutter analyze` first and expect a few small fixes.
* Supabase-only parts (storage policies, realtime publication, pg_cron) were checked against a local stand-in only.
* The real ONNX export and the match between server and PyTorch: `server/tools/parity_check.py` proves that on Colab.
