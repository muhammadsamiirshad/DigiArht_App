# What changed from v1 to v2

v1 was built from the design discussion. v2 matches the submitted **design document v11** wherever v1 differed, so
the examiners find in the code what the document says. Nothing in the design document needs to change.

## Interfaces (Appendix B)
* Paths are now exactly the document's: `POST /listings/{id}/grade`, `POST /listings/{id}/price`,
  `POST /listings/{id}/bids`, `POST /listings/{id}/accept`, `POST /deals/{id}/confirm`, `POST /deals/{id}/report`,
  `POST /admin/verifications/{id}`, `POST /admin/users/{id}/suspend`. The `/v1` prefix is gone.
* **Grade and price are two calls** (Fig. 4.9, NFR-02). If the price call fails, the graded draft is kept and the
  farmer can retry (NFR-09).
* The report of a failed deal carries a **reason** (UC-08). A suspension has a **reason and a duration** (UC-14).

## Database (Fig. 4.18)
* Tables renamed or added to match the document:
  * `verification_submissions`, `grade_results`, `sample_images` (with capture time and phone model, SEC-07);
  * `markets` and `market_prices` (AMIS data), `market_rates` (the administrator's daily rate);
  * `penalties`, `deals.window_ends_at`, `profiles.verified / fcm_token / suspended_until`.
* The listing states are **Draft → Active → In fulfilment → Completed / Withdrawn**, as in the state machine.
* When a deal fails or ends, the listing reopens and **all** earlier bids are closed (FR-26, FR-27).
* The price service uses the **nearest market** (Okara in this scope). With no current rate it falls back to the
  **last stored AMIS price** and marks the estimate as based on older data (FR-33).
* The administrator log is **append-only** (SEC-11). Photos and identity documents are deleted after the retention
  period (PR-03, SEC-08).
* After publishing, only the transport terms and notes can change (wireframe f).

## App (wireframes a–i)
* Quantity is entered in **kg**, with the 40 kg equivalent shown (FR-05). Transport terms have **two options**.
* Camera: a **level indicator**, a frame showing the part of the photo the models use, a counter of photos left, and
  an **on-phone photo check** (blur, darkness, glare, size) before upload (FR-09, Fig. 4.5). The server checks again.
* Grades are shown as **words and colours** (Good / Medium / Moldy, with A / B / C), as in Section 4.2.2. The result
  screen shows the grade of each photo.
* The language switch is on every screen (NFR-05). Tapping a push notification opens the listing or the deal (FR-28).
* A suspended user sees the end date and the reason (FR-30).

## Administrator console (FR-29, Fig. 4.2)
* v1 used a separate HTML page on Vercel. v2 builds the console from the **same Flutter project for the web**
  (`lib/main_admin.dart`). The API server serves it at `/console`, so there is one less service to host.
* Pages: verifications (documents through 5-minute links), accounts (suspend with a reason and a number of days,
  or lift a suspension), deals (reported and disputed), the daily Okara rate, settings, and the action log.

## Unchanged
* The v2 grading pipeline: thresholds, 70% crop, CLAHE, and the mean of photo probabilities.
* The price rules (`price_rules.py`) and the outlook model (`outlook_model.json`), copied from the price work.
* Hosting: Supabase Free, an Azure for Students VM with Docker and Caddy, FCM, and Google Maps.
