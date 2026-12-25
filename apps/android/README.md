# NOCTIS for Android

offhours · version 3.0.0 (3) · `tech.offhours.noctis` · Kotlin, Jetpack Compose, Material 3

The Android companion of the iPhone app, with the same features, the same sealed protocol and the same privacy words.
The old four-tab app (version 2.0.0, ntfy.sh, dark only) was replaced.

## What it does

- **Tonight, Sleep, NOCTIS** tabs. Follows the phone's Light or Dark. One accent (amber). The one decorated thing is the
  "night window", a dark sky card that follows the real time of day, with the device drawn in white plastic.
- **Link** NOCTIS with the six-digit code it reads out (after an agreement sheet that says who receives what).
- **Alarms** are set on NOCTIS (time, days, wake window, tone). NOCTIS keeps and rings them. There is no alarm in the app.
- **Sleep**: the phone never listens. NOCTIS's own microphone tracks the night; `finish` returns one byte per 30 s and the
  app shows observed quiet, sound activity and missing readings, never sleep stages. Ten observed minutes save a report; weekly comparisons require 30 observed minutes and 80% coverage.
- **How it talks** (personality, voice), **calendar and email** (Google, held by NOCTIS's own service), **people** NOCTIS
  may write to, **weather** place.
- **Privacy**: four-part notice, turn off sharing (NOCTIS forgets), delete account and data, licences.
- **Look around with sample data**: the whole app on invented data, for App Review and for people without a NOCTIS.

## How it reaches NOCTIS

Through the NOCTIS bridge on Cloudflare (`data/Relay.kt`, ntfy-compatible). Pairing is ECDH P-256 on a topic derived from
the code, then HKDF-SHA256 and AES-256-GCM on a private channel. `src/test/resources/test-vectors.json` is the same file
the iPhone app and the bridge are held to; `VectorsTest` matches it byte for byte. Alarm and night messages:
`../ios/docs/NOCTIS_ALARMS.md`.

## Design

Made to look like the iPhone app (14 Dec 2026 redesign, after "looks hideous"): the same colours (grouped grey page
`#F2F2F7`, white cards, black and `#1C1C1E` in Dark, one amber accent `#B34A00` / `#FFB36B`), the same type scale (34 large
title down to 13 footnote) in **Inter** (closest open font to San Francisco, text and display cuts) and **Nunito** for the
rounded greeting, big numbers and the code, the same metrics (22 dp cards, 60 dp row inset, 52 dp buttons).

- Pages: large title that slides under a quiet bar where a small centred title fades in; round profile and back buttons;
  "Preview, sample data" capsule under the title. Sheets: round close button top left, large title, bar of buttons below.
- Floating capsule tab bar with a lens that slides to the chosen tab on a spring; filled moon-and-stars, bed, device marks.
- The night sky (`NightSky` in `ui/Components.kt`, glow from `ui/Atmosphere.kt`) is the iPhone's: glow by time of day,
  twinkling stars, a falling star every 13 s. The eyes sit in the square the iPhone uses (`CaseShape.eyes`: 52 % of the
  glass, a touch below the middle), so they are small, as on the device.
- Controls copied from iOS: switch, segmented control with a sliding piece, wheel time picker (`ui/Wheel.kt`), choices with
  an amber tick, link code typed into six "eyes" (`DomeShape`).
- Motion (springs, as Material 3 Expressive and Apple both use): pieces rise in one after another, presses shrink and spring
  back (no ripple), tabs cross-fade, pushed pages slide, charts grow in, the hours count up, the welcome eyes wake up.
  Everything still with the system's "Remove animations".

## Build

```
cd android
./gradlew testDebugUnitTest        # 30+ tests, no phone needed
./gradlew assembleDebug            # app/build/outputs/apk/debug/app-debug.apk
./gradlew bundleRelease            # app/build/outputs/bundle/release/app-release.aab
./gradlew validateReleaseBundle
```

Needs JDK 17+, the Android SDK (platform 36, build-tools 36.0.0) and `local.properties` with `sdk.dir`.

**Signing.** `app/build.gradle` signs the release with `~/.offhours-signing/noctis-upload.p12` (password in
`upload-password.txt` beside it) when that exists, and leaves the bundle unsigned when it does not. Never commit either.
`app/google-services.json` (Firebase project `offhours-noctis`) is kept out of git, as the iPhone plist is: copy it into `app/` to build with sign-in. Without it the app builds and says sign-in isn't set up. After the first Play upload,
add Play's app signing SHA-1 to that Firebase Android app so Google sign-in works for Play installs.

**Pictures.** `NOCTIS_SHOTS=/some/folder ./gradlew testDebugUnitTest --tests '*Shots*'` draws every screen (Robolectric,
no emulator) into `screens/`, `store/` (the 2:1 shape Play allows) and `long/` (very tall, whole pages, for checking).
Sheets are drawn in the page there (`LocalSheetInline`), because a sheet's own window can't be captured.

## Weather & Relay Configuration

- **Relay URL:** Configurable via Gradle property or env var `NOCTIS_RELAY_URL` (defaults to `https://noctis-bridge.noctis-bridge.workers.dev/`).
- **Weather API (optional override):** Defaults to free Open-Meteo. Optionally set `WEATHER_FORECAST_URL`, `WEATHER_GEOCODING_URL`, and `WEATHER_API_KEY` via Gradle properties or environment variables.

## Platform Integration Roadmap (iOS ↔ Android Parity)

The sealed protocol now supports `wake`, `agenda`, `control`, and `night` RPCs on Android (`data/Bridge.kt` & `AppModel.kt`). The following Android-native UI integrations remain planned:
- **Health Connect** (read-only sleep comparison, mirroring iOS HealthKit)
- **Local Calendar (`CalendarContract`)** sync to `AppModel.sendAgenda()`
- **Glance / App Widgets** for next alarm and tonight status

## Not checked

Never run on a real phone, never against a real NOCTIS, never uploaded to Play. The release build is walked on Android 10
and 15 emulators with sample data (`tools/screen_walk.py`, workflow "Android screens"). Screens are also drawn on
the JVM only (Light and Dark, one phone size), so the animations were never seen moving. Not seen: TalkBack, largest
text, tablets, Android 8 to 13 devices, scrolling and the tab bar over real content on a phone.
See [docs/DEVICE_QA_CHECKLIST.md](docs/DEVICE_QA_CHECKLIST.md) for the pre-launch hardware verification checklist.

## Where things are

`data/` protocol, models, sleep, alarms, stores · `AppModel.kt` all the app's logic, tested on in-memory stand-ins ·
`preview/Sample.kt` the sample-data stand-ins · `ui/` screens (`Main.kt` tabs, `Sheets.kt` profile and agreement,
`Theme.kt` tokens: never hard-code a colour or a font).
