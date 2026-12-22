# Stitch design → app (v3)

Every one of the 49 Stitch screens, where it lives in the app, and what was changed to follow design document v11.
Rule used: **the design decides the look, the design document decides what the app does.**

| # | Stitch screen | File | Notes |
|---|---|---|---|
| 01 | Splash | `features/auth/splash_screen.dart` | Sign in / New account, EN–اردو switch |
| 02 | Welcome / role | `features/auth/onboarding.dart` → `RoleSelectScreen` | Farmer or Arthi, chosen once (FR-02) |
| 03 | Phone entry | `features/auth/sign_in_screen.dart` | +92 field. **Email + password tab added** (your request) |
| 04 | OTP | `sign_in_screen.dart` → `OtpScreen` | 6 boxes, 60 s resend timer. WhatsApp OTP left out (paid) |
| 05 | Device binding | `onboarding.dart` | Shows phone model + device id; one phone, one account (FR-04) |
| 06–08 | KYC steps 1–3 | `features/kyc/kyc_screens.dart` → `KycFlowScreen` | Name, CNIC number, business, mandi; live CNIC front/back (gallery locked); optional selfie; review + consent |
| 09–11 | KYC pending / rejected / approved | `kyc_screens.dart` → `KycStatusCard` | Rejected shows the admin's note and "Send documents again" |
| 12 | Radar map | `features/agent/radar_tab.dart` | OpenStreetMap (free), pins coloured by grade, radius circle, bottom card |
| 13 | Filter sheet | `features/agent/filter_sheet.dart` | Distance 5–100 km, min quantity (mun), grade, transport terms (FR-19) |
| 14 | Listings | `features/agent/listings_tab.dart` | Search by district, nearest first |
| 15 | Listing detail | `features/agent/agent_listing_screen.dart` | Photos, certificate, highest bid only (FR-22), rough place ±2 km (PR-02) |
| 16 | Freight calculator | `features/agent/freight_screen.dart` | OpenRouteService road km (free key) or 1.3 × straight line; trips, per 40 kg, break-even bid |
| 17 | Place bid | `features/agent/place_bid_screen.dart` | Steppers ±50, quick +50/+100/+500, margin after freight |
| 18 | Bid placed | `place_bid_screen.dart` → `BidPlacedScreen` | |
| 19 | Outbid alert | `PlaceBidScreen(outbid: true)` | Opened from the outbid notification |
| 20 | My bids | `features/agent/my_bids_tab.dart` | Active (Highest / Outbid) · Won · History |
| 21 | Deal accepted (agent) | `features/deals/deal_screen.dart` | Countdown, farmer contact + exact place unlocked (FR-23), call / WhatsApp / directions |
| 22 | Confirm fulfilment | `deal_screen.dart` → `ConfirmFulfilmentScreen` | Two checks, then confirm (FR-25) |
| 23 | Ghost penalty | `features/agent/penalty_screen.dart` | Rating, ban until, reports (FR-26) |
| 24 | Arthi profile | `features/profile/profile_tab.dart` | Deals completed, reported deals, active bids, won in progress |
| 25 | Deal history | `features/deals/deal_history_screen.dart` | Totals and filters |
| 26 | KYC documents | `kyc_screens.dart` → `KycDocumentsScreen` | Status, masked CNIC, document thumbnails |
| 27 | Notification settings | `features/profile/notification_settings_screen.dart` | Per-group push switches; deal alerts always on |
| 28 | Sign-out confirmation | `profile_tab.dart` → `showSignOutSheet` | Warns about open bids / deals |
| 29 | Farmer home | `features/farmer/farmer_home.dart` | Create listing CTA, stats, today's mandi rate, active harvests |
| 30–31 | Create listing 1–2 | `features/farmer/create_listing_screen.dart` | Quantity entered in **mun, saved in kg**; reserve price; GPS on an OSM mini-map; landmark |
| 32 | AI capture | `features/farmer/capture_screen.dart` | 3 live photos, level indicator, photo checks (FR-07–FR-09) |
| 33 | Processing | `features/farmer/grading_screen.dart` → `_ProcessingView` | Real phases only (grading, combining, price) |
| 34 | Quality + price result | `grading_screen.dart` → `GradeCard`, `PriceCard`, `OutlookCard`, `GradeNotes` | Certificate with uncertain / mold badges, fair price range (Okara, per 40 kg), "Why this price", 3-month outlook as its own card, every API note |
| 35 | Listing live | `features/farmer/farmer_listing_screen.dart` | Live bid stream without refreshing (FR-14) |
| 36 | Accept bid confirmation | `farmer_listing_screen.dart` → `AcceptBidScreen` | Window length read from settings (FR-24) |
| 37 | Farmer deal fulfilment | `deal_screen.dart` | Buyer contact, confirm, report non-fulfilment (FR-26) |
| 38 | My listings | `features/farmer/my_listings_tab.dart` | Active · Drafts · Completed · Withdrawn |
| 39 | Farmer profile | `profile_tab.dart` | |
| 40 | Price history insights | `features/farmer/price_insights_screen.dart` | AMIS monthly history chart, today's rate, outlook, other markets |
| 41 | Notifications centre | `features/notifications/notifications_screen.dart` | All · Bids · Deals, Today / Earlier, live |
| 42 | Settings | `features/profile/settings_screen.dart` | Dark / Light / System, Urdu / English, my details, model status |
| 43 | Help & support | `features/profile/help_screen.dart` | WhatsApp / call / email from `app_settings`; searchable Q&A |
| 44 | Offline banner | `features/auth/auth_gate.dart` → `OfflineBanner` | On every screen |
| 45–47 | Empty / error / skeletons | `features/common/widgets.dart` | `EmptyView`, `ErrorView`, `SkeletonList` used everywhere |
| 48 | Force update | `auth_gate.dart` → `ForceUpdateScreen` | `app_settings.min_app_version`, download link `apk_url` |
| 49 | Account suspended | `auth_gate.dart` → `SuspendedScreen` | FR-30 |

## Design parts left out on purpose (not in design document v11, or cost money)

| In the Stitch design | Why it is not in the app |
|---|---|
| Wheat, rice, basmati | The document and the model cover **maize only**. |
| Raast / JazzCash escrow, payouts, tax invoices, FBR | Not in the document; needs a licensed payment partner. The app says payment is made directly between the two sides. |
| Kanda (weighbridge) slips, weight discrepancy, actual quantity received | Not in the document. |
| Moisture %, broken kernels, SHAP bars | The model returns grade probabilities only. "Why this price" shows the real price factors instead. |
| 12-hour window | The document says a window set in settings: **48 h** by default (`fulfilment_window_hours`). |
| Auction end countdown on a listing | Listings stay open until the farmer accepts or withdraws (document). The countdown is on the deal window. |
| Pickup date on a bid | Not in the document. |
| WhatsApp OTP, SMS fallback, biometric login | Cost money or not in the document. |
| PAMRA / State Bank badges | Would claim approvals the project does not have. |

## Theme

Tokens are from `design.md` of the export: dark `#0F1115 / #1A1D23 / #242830`, primary `#3B82F6`, success `#22C55E`,
warning `#F59E0B`, danger `#EF4444`, light theme as listed there, Inter (bundled, OFL), card radius 16, buttons and
inputs 12, sheets 24, 48 px touch targets. Dark is the default; Settings switches it.
