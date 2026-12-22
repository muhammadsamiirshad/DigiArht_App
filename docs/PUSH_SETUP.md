# Push notifications (FR-28), free

The app code for push is complete. Push needs **your own Firebase project**, because Google sends the
notifications, and only you can create that project. It takes about 20 minutes, once.

Without it everything else still works: notifications arrive in the in-app inbox (the bell) while the app is
open. Push adds alerts on a phone whose app is closed: new bid, outbid, bid accepted, deal updates, identity check
result.

Cost: Firebase Cloud Messaging is free; Supabase Edge Functions are free up to 500,000 calls a month.

How it works: a bid (or any event) adds a row to `public.notifications` → a Supabase **database webhook** calls
the **Edge Function `push`** → it sends the message to the phone's token (`profiles.fcm_token`) through
Firebase, in the user's language, unless the user turned that group off (Settings → Notifications).

## 1. Firebase project and app settings (10 min)
1. https://console.firebase.google.com → **Create a project** → name `digiarht` → Google Analytics can be off.
2. In the project: **Add app → Android**. Package name **`pk.edu.uet.digiarht`** (exactly; it is the
   `applicationId` in `app/android/app/build.gradle.kts`). Nickname: DigiArht. Skip the SHA-1.
   Download `google-services.json`. You only copy four values out of it; do **not** add it to the project.
3. Put the four values in `app/config/dev.json` (and as GitHub secrets if you build there):

| dev.json key | where in google-services.json |
|---|---|
| `FIREBASE_API_KEY` | `client[0].api_key[0].current_key` |
| `FIREBASE_APP_ID` | `client[0].client_info.mobilesdk_app_id` |
| `FIREBASE_SENDER_ID` | `project_info.project_number` |
| `FIREBASE_PROJECT_ID` | `project_info.project_id` |

4. Firebase console → ⚙ **Project settings → Service accounts → Generate new private key**. A JSON file
   downloads. **Keep it secret**: never in the app, never on GitHub, never in chat.

## 2. The Edge Function (Supabase dashboard, no CLI needed)
1. Supabase → **Edge Functions → Deploy a new function → Via editor**. Name it **`push`**.
2. Paste all of `supabase/functions/push/index.ts`. **Deploy**.
3. Open the function → **Details / Settings** → turn **Enforce JWT verification** off (the webhook proves itself
   with a secret header instead) → Save.
4. Edge Functions → **Secrets** → add two:
   * `FIREBASE_SERVICE_ACCOUNT` = the **whole** service-account JSON from step 1.4 (paste it as it is)
   * `PUSH_WEBHOOK_SECRET` = a long random text you make up, e.g. a UUID from https://www.uuidgenerator.net

With the Supabase CLI instead: `supabase functions deploy push --no-verify-jwt` and
`supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)" PUSH_WEBHOOK_SECRET=...`.

## 3. The database webhook
Supabase → **Database → Webhooks** (enable webhooks if asked) → **Create a new hook**:
* Name `push`, table **`notifications`** (schema public), events: **Insert** only
* Type of webhook: **Supabase Edge Functions**, function **`push`**, method POST, timeout 5000 ms
* HTTP headers: add **`x-webhook-secret`** = the same text as `PUSH_WEBHOOK_SECRET`
* Create webhook

## 4. Build and test
1. Uninstall the app on the phone, then `flutter run --release --dart-define-from-file=config/dev.json`.
2. Sign in and tap **Allow** when Android asks about notifications.
   Profile → Settings → Notifications should now say **"Push notifications are on"**.
3. Check the token arrived (SQL Editor): `select full_name, fcm_token is not null as has_token from profiles;`
4. Close the app on the farmer's phone. From the arthi's phone place a bid on that farmer's listing:
   the farmer's phone shows "New bid" within a few seconds.

## If no push arrives

| Where to look | What it means |
|---|---|
| Settings → Notifications says "not set up" | The four `FIREBASE_*` values are missing or wrong in `dev.json`; rebuild after fixing them. |
| `has_token` is false | Notifications were not allowed on the phone (Android settings → Apps → DigiArht → Notifications → on), or Firebase did not start. Sign out and in again. |
| Edge Functions → push → **Logs**: `forbidden` | The webhook header `x-webhook-secret` does not match `PUSH_WEBHOOK_SECRET`. |
| Logs: `no token` / `turned off` | That user has no token yet / switched that group off. |
| Logs: `FIREBASE_SERVICE_ACCOUNT missing` or `google token 400` | The service-account secret is not the whole JSON file. |
| Logs: `fcm 403` / `SENDER_ID_MISMATCH` | The service account is from a different Firebase project than the app's `FIREBASE_*` values. |
| Nothing in the logs | The webhook is not created, is on the wrong table, or not on Insert. |

Push texts follow the user's language (`profiles.language`). A user can switch groups off on the
Notification settings screen; deal updates cannot be switched off.
