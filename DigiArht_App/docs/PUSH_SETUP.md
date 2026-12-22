# Push notifications (FR-28), free

Without this, everything still works: notifications arrive **live in the in-app inbox** and as a banner while
the app is open. Push only adds alerts to a phone whose app is closed.

Cost: Firebase Cloud Messaging is free; Supabase Edge Functions are free up to 500,000 calls a month.

## 1. Firebase project (5 min)
1. https://console.firebase.google.com → **Add project** → name `digiarht` → you can turn Google Analytics off.
2. **Add app → Android**. Package name: the one in `android/app/build.gradle.kts` (`applicationId`,
   for example `pk.edu.uet.digiarht`). Download `google-services.json` (you only read four values from it;
   no Gradle plugin is needed).
3. Put these four values in `app/config/dev.json`:

| dev.json key | where in google-services.json |
|---|---|
| `FIREBASE_API_KEY` | `client[0].api_key[0].current_key` |
| `FIREBASE_APP_ID` | `client[0].client_info.mobilesdk_app_id` |
| `FIREBASE_SENDER_ID` | `project_info.project_number` |
| `FIREBASE_PROJECT_ID` | `project_info.project_id` |

4. Firebase console → ⚙ **Project settings → Service accounts → Generate new private key**. A JSON file
   downloads. **Keep it secret** (never in the app, never on GitHub).

## 2. The Edge Function (Supabase dashboard, no CLI needed)
1. Supabase → **Edge Functions → Deploy a new function → Via editor**. Name it `push`.
2. Paste all of `supabase/functions/push/index.ts`. Deploy.
3. Edge Functions → **Secrets** (Manage secrets) → add:
   * `FIREBASE_SERVICE_ACCOUNT` = the whole service-account JSON (one line is fine)
   * `PUSH_WEBHOOK_SECRET` = a long random text, e.g. from https://www.uuidgenerator.net
4. In the function's settings turn **Verify JWT** off (the webhook proves itself with the secret header).

With the CLI instead: `supabase functions deploy push --no-verify-jwt` and
`supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)" PUSH_WEBHOOK_SECRET=...`.

## 3. The database webhook
Supabase → **Database → Webhooks → Create a new hook**
* Name `push`, table `public.notifications`, event **Insert**
* Type **Supabase Edge Functions**, function `push`, method POST, timeout 5000
* HTTP headers: add `x-webhook-secret` = the same `PUSH_WEBHOOK_SECRET`

## 4. Test
1. `flutter run --dart-define-from-file=config/dev.json` on the phone, sign in, allow notifications.
2. Check the token arrived: SQL `select full_name, fcm_token is not null from profiles;`
3. Close the app. From a second phone or account place a bid on that farmer's listing → a push appears.
4. Edge Functions → push → **Logs** show `sent`, `no token` or `turned off`.

Push texts follow the user's language (`profiles.language`). A user can switch groups off on the
Notification settings screen; deal updates cannot be switched off.
