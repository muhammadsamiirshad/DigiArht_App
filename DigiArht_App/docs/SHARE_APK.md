# Sharing the app (WhatsApp) and testing on two phones

## Build one APK
```
cd app
flutter build apk --release --dart-define-from-file=config/dev.json
```
The file is `app/build/app/outputs/flutter-apk/app-release.apk` (about 30-60 MB).
Smaller files, one per phone type: `flutter build apk --release --split-per-abi --dart-define-from-file=config/dev.json`,
then send `app-arm64-v8a-release.apk` (almost every phone since 2017).

## Send it
WhatsApp → attach → **Document** (not Gallery) → pick the .apk.
Your friend: tap it → allow "Install unknown apps" for WhatsApp / Files when asked → Install.
Play Protect may say "unsafe app / unknown developer": **More details → Install anyway**. That is normal for
apps not from the Play Store.

## It works on any phone with internet
The app talks to your Supabase project on the internet, so both phones see the same listings, bids and deals.

## Two phones: farmer + arthi
* Turn the test switch back to normal: admin console → Settings → `one_account_per_phone` = 1.
* Sign-in: real phone numbers do **not** get an SMS (no paid SMS provider). Use the Supabase test numbers
  (Authentication → Sign In / Providers → Phone → Test phone numbers), e.g. 923001111111 and 923002222222, OTP
  123456 — or email sign-up (Confirm email OFF).
* The arthi must be verified before bidding: KYC on the arthi's phone → admin console → Verifications → Approve.
* The arthi sees lots within the radius (up to 100 km) of the arthi's own GPS. Both phones in the same city is fine.
  Far apart? The arthi taps "Use Okara grain market for now" only if the farmer is near Okara; otherwise raise the
  radius or test in the same city.

## Every new build
Send the new APK again; installing over the old one keeps the account. Raise `version:` in pubspec.yaml
(e.g. 1.1.1+4) when you want the force-update screen to be able to tell versions apart.
