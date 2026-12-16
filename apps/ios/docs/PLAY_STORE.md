# NOCTIS on Google Play

The readable step-by-step guide for Angelo is a Claude Doc (tables and links read better there):
https://claude.ai/artifact/NSTFWWvVnPVKAati79ZpTr. This file keeps the facts the Play forms must agree with.

- Package `tech.offhours.noctis`, version 3.0.0 (3), min SDK 26, target SDK 36 (Play wants 36 for new apps from 31 Aug 2026).
- Permissions: INTERNET only. No microphone, no location, no contacts. No ads, no purchases.
- Data safety: name and email (optional, if signed in); what the owner tells NOCTIS and the people they add (shared with
  the voice service xiaozhi.me for app functionality); an approximate place the owner picks for the forecast (sent to
  Open-Meteo). Encrypted in transit. Deletion: Profile > Delete account and data, and by email to hello@offhours.tech.
  Keep this in step with `ui/Privacy.kt` and docs/PRIVACY_POLICY.md.
- App access for review: no sign-in; "Use without an account", then "Look around with sample data" on the NOCTIS tab.
- Personal developer accounts created after 13 Nov 2023 need a closed test with 12 testers for 14 days before production.
- Signing: Play App Signing on. Upload key `noctis-upload.p12` lives on Angelo's PC. `android/` builds an unsigned bundle
  without it; sign with `jarsigner` (see the Doc).
