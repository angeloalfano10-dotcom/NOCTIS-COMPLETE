# iOS Real-Device QA Checklist (NOCTIS 3.0.0)

Status: **repo-mitigated (hardware/external action required)**. Run this checklist on a physical iPhone (iOS 17+ and latest iOS) paired with a physical NOCTIS device before App Store submission.

## Setup & Prerequisites
- [ ] Add real `App/NOCTIS/GoogleService-Info.plist` (or `GOOGLE_SERVICE_INFO_PLIST_BASE64` secret in CI).
- [ ] Verify weather forecast loads (defaults to Open-Meteo; optional overrides via `NOCTIS_WEATHER_FORECAST_URL`, `NOCTIS_WEATHER_GEOCODING_URL`, `NOCTIS_WEATHER_API_KEY`).
- [ ] Confirm `SIGN_IN_WITH_APPLE = YES` in both `Config/Features.xcconfig` and Release IPA / TestFlight CI.
- [ ] Verify App Group `group.tech.offhours.noctis` and HealthKit entitlements are provisioned.

## Auth & Account Lifecycle
- [ ] Sign in with Google, Sign in with Apple, and Email/Password all succeed.
- [ ] Password reset and email verification emails arrive.
- [ ] Delete Account triggers re-authentication *before* erasing NOCTIS or clearing local Keychain data when `requiresRecentLogin` fires.
- [ ] Withdrawing sharing attempts `forget()` over the relay even when last cached state was `.offline`.

## Pairing & Security
- [ ] Pairing via 6-digit spoken code succeeds and stores link in Keychain (`ThisDeviceOnly`).
- [ ] Pairing via `noctis://pair?code=XXXXXX` deep link extracts and pairs properly.
- [ ] Rate-limit / lockout error messages render cleanly after repeated failed attempts.
- [ ] Saving a rotated link uses `SecItemUpdate` without losing the previous link on transient error.

## Alarms, Sleep & DST
- [ ] Create, edit, toggle, skip-once, and delete alarms (verify `zone`, `date`, `omit`, `window`, tones `0..12`).
- [ ] Confirm NOCTIS has no "Screen glow" or sunrise UI anywhere; sound and vibration are the wake cues.
- [ ] Verify offline alarm edits queue in `pendingAlarms` and flush when connectivity returns.
- [ ] Verify DST spring-forward / fall-back next-ring times match the clock.
- [ ] Start sleep, close app overnight, finish sleep, and verify report import via `night(op:startSeconds:)`.

## Integrations & Accessibility
- [ ] Apple Calendar (read-only) connects, displays events, syncs 2-day agenda, and clears on disconnect.
- [ ] Apple Health (read-only) shows `.notAsked`, `.requestedNoData` (when empty/denied), and `.allowed` (when samples exist).
- [ ] Tonight / Weather / Last Night widgets render with App Group snapshots and smart event-boundary timelines.
- [ ] VoiceOver, Dynamic Type (largest text), and Reduce Motion pass across all three tabs.
