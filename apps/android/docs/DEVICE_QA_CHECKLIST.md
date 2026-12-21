# Android Real-Device QA Checklist (NOCTIS 3.0.0)

Status: **repo-mitigated (hardware/external action required)**. Run this checklist on physical Android devices (Android 8–15+) paired with a physical NOCTIS device before Google Play release.

## Setup & Prerequisites
- [ ] Add real `apps/android/app/google-services.json` (Play App Signing SHA-1 registered in Firebase).
- [ ] Verify weather forecast loads (defaults to Open-Meteo; optional overrides via `WEATHER_FORECAST_URL`, `WEATHER_GEOCODING_URL`, `WEATHER_API_KEY`).
- [ ] Verify release upload keystore (`~/.offhours-signing/noctis-upload.p12`) signs AAB cleanly.
- [ ] Run `./gradlew testDebugUnitTest assembleDebug validateReleaseBundle` on a host with Android SDK installed.

## Auth & Storage Security
- [ ] Sign in with Google (Credential Manager) and Email/Password succeed.
- [ ] Weak password error reports Firebase's actual minimum length (6 characters).
- [ ] Delete Account checks/runs `account.delete()` *before* wiping NOCTIS or clearing local stores when recent sign-in is required.
- [ ] `DataStoreLocalStore` encrypts local JSON using Android Keystore AES-256-GCM (`enc1:` prefix) and migrates legacy plaintext seamlessly.
- [ ] Corrupt `KeystoreSecretStore` link entry is cleared via `clearLink()`.

## Pairing, Relay & Parity
- [ ] Pairing via 6-digit code and `noctis://pair?code=XXXXXX` deep link both work with >=16-byte CSPRNG nonce.
- [ ] Rate-limit / lockout errors surface cleanly.
- [ ] Relay listener reconnects promptly on clean close and caps deduplication set at 500 entries.
- [ ] `AppModel.start()` ignores duplicate concurrent calls safely (`AtomicBoolean`).
- [ ] `wake`, `agenda`, and `control` RPCs work against a live NOCTIS bridge.

## Alarms, Sleep & Weather
- [ ] Create, edit, toggle, and delete alarms preserving `zone`, `date`, `omit`, `window` (`[0, 10, 20, 30, 45]`), and tones `0..12`.
- [ ] Verify DST spring-forward and fall-back next-ring resolution uses `ZoneId` + `getValidOffsets`.
- [ ] Verify offline alarm saves queue in `pendingAlarms` and flush when connectivity returns.
- [ ] Start sleep, kill app, reopen, finish sleep, and verify report persistence.
- [ ] Weather uses dedicated 10s-timeout OkHttpClient, returns `null` (no Limassol fallback) when timezone is ambiguous, and handles empty `hourly.time`.

## Accessibility & Layout
- [ ] Light and Dark themes, TalkBack, largest font scale, and "Remove animations" pass across all screens.
- [ ] Sample-data preview button is clearly separated below the pairing form.
