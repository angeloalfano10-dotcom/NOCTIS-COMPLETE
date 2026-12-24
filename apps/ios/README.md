# NOCTIS for iPhone

The phone app for **NOCTIS**, the bedside companion by [offhours](https://offhours.tech). It sets NOCTIS up and makes it
yours: what it calls you, how it talks, a female or male voice, its alarms, who it may email for you, your calendar and email,
and the place for tomorrow's forecast. At bedtime the linked bedside device estimates room activity. The app displays sleep estimates and keeps the history. NOCTIS stores and rings alarms locally, including early wake decisions.

Three tabs: **Tonight** (the evening, Start sleep, tomorrow morning), **Sleep** (last night, the week, every night before)
and **NOCTIS** (the device, its alarms, how it talks, calendar, email and weather).

Native SwiftUI, iPhone, iOS 17 and up. Bundle id `tech.offhours.noctis`. Version `3.0.0`. Built on Apple's own design rules (type, colour,
icons and navigation from the system, Dark appearance via `UIUserInterfaceStyle: Dark`, Dynamic Type, VoiceOver labels, Reduce Motion): see [docs/DESIGN.md](docs/DESIGN.md).

## What you do next

In this order. Each step says how long it takes.

| | What | Why now | Time |
| --- | --- | --- | --- |
| 1 | **Add the iPhone app to Firebase** and give this repository its file ([steps](#firebase)) | Without it sign-in says "isn't set up" | 10 minutes |
| 2 | **See it on your own iPhone** with the free route ([steps](#getting-it-onto-your-iphone-from-windows)) | You can judge it in your hand | 30 minutes the first time |
| 3 | Read [docs/APP_STORE.md](docs/APP_STORE.md), section 1 | It lists what only you can do before the App Store takes the app, in order | 10 minutes |
| 4 | Publish the privacy notice from [docs/PRIVACY_POLICY.md](docs/PRIVACY_POLICY.md) | Apple and Google both need one that covers the app | with someone who knows the facts |
| 5 | Join the **Apple Developer Program** when you want TestFlight, friends testing or the App Store ([why](#free-or-paid)) | Also what switches on Sign in with Apple, which Apple requires next to Google sign-in | $99 a year |

Nothing here is switched on by me that costs money or sends anything outside this repository.

## Look around without a NOCTIS

The first screen has an **Explore without a device** button (and "Look around with sample data" where the app asks for the code). It
opens the whole app on invented data (Sam, Maya, Dad) with a label on each tab saying so; nothing is sent or saved. App Review uses
the same button, because a reviewer has no NOCTIS in hand. The label's Leave, or Settings > Account & Privacy > Leave preview, goes back.

## Firebase

You do this once. The Firebase project is `offhours-noctis`; it has an Android app and no iOS app yet.

1. Open https://console.firebase.google.com and sign in with the Google account that owns `offhours-noctis`. Click the project.
2. Click the **gear** next to "Project Overview" > **Project settings**. On the **General** tab scroll to **Your apps**.
3. Click **Add app**, then the **iOS** icon (an Apple logo).
4. **Apple bundle ID:** type exactly `tech.offhours.noctis`. App nickname: `NOCTIS iPhone` (optional). Leave App Store ID empty.
   Click **Register app**.
5. Click **Download GoogleService-Info.plist**. Save it somewhere you can find it. Click **Next** until the last page, then
   **Continue to console**. (You don't need to follow Firebase's other instructions: the project is already set up.)
6. In the left menu click **Build > Authentication > Sign-in method**. Make sure **Google** and **Email/Password** both show
   **Enabled**. If one doesn't, click it, switch **Enable** on, choose a support email, **Save**.
7. Give the file to this repository, the simple way:
   1. On GitHub open the repository, click the folder **App**, then the folder **NOCTIS**.
   2. Click **Add file > Upload files**, drag `GoogleService-Info.plist` in, click **Commit changes**.

   (GitHub's website saves it even though the project tells Git to ignore that file on a computer. The file holds no password;
   Google says its keys are not secret. Keep the repository private anyway, and in Google Cloud > APIs & Services > Credentials
   restrict the iOS key to the bundle id.)
8. **For Sign in with Apple**, in the same list click **Apple**, switch **Enable** on, and open **OAuth code flow configuration**. Fill in
   the **Apple Team ID** (developer.apple.com > Membership details), a **Key ID** and its **private key** (developer.apple.com >
   Certificates, Identifiers & Profiles > Keys > +, tick **Sign in with Apple**, download the `.p8` once). Without these three, signing
   in works but deleting an account made with Apple doesn't: the app has to end the sign-in at Apple first (guideline 5.1.1(v)),
   and Firebase can only do that with the key. Never put the key in this repository.
9. Check: Actions > **Store check** > **Run workflow**. The "Firebase" line should say ok.

## Getting it onto your iPhone from Windows

You have a PC and no Mac. The app is built on a Mac in the cloud (GitHub Actions); you only download a file.

### The free route (an Apple ID, no payment)

1. In the repository click **Actions > Phone file > Run workflow**. Wait about five minutes for the green tick. Open the run, scroll
   to **Artifacts** at the bottom, click **NOCTIS-ipa**. A zip downloads; unzip it to get `NOCTIS.ipa`.
2. Install **Sideloadly** for Windows from https://sideloadly.io. Sideloadly needs Apple's *own* iTunes and iCloud, from
   apple.com, not the Microsoft Store versions (uninstall those first; Sideloadly's page links the right ones).
3. Plug the iPhone in with a cable, tap **Trust** on the phone, open Sideloadly, drag `NOCTIS.ipa` into it, type your Apple ID,
   click **Start**, and enter the password when it asks. (Use an Apple ID you can spare: you give it to a third-party tool. A
   second, free Apple ID made for this is a sensible choice.)
4. On the iPhone: **Settings > Privacy & Security > Developer Mode**, switch it on and restart when asked. Then
   **Settings > General > VPN & Device Management**, tap your Apple ID, tap **Trust**. Open NOCTIS.

What the free route can't do, by Apple's rules (checked 12 Dec 2026):

- The app **stops opening after 7 days**. Run Sideloadly again to re-sign it; your settings stay.
- Three apps at a time, and ten new app ids a week, for a free Apple ID.
- **No Sign in with Apple**, no TestFlight, no App Store, and nobody else can install it from you.
- Google sign-in may not work: Sideloadly can change the app's bundle id, and Google checks it. **Email sign-in and "Use without an
  account" always work.** I couldn't test this without a phone.

### Free or paid

| | Free Apple ID + Sideloadly | Apple Developer Program, $99 a year |
| --- | --- | --- |
| On your own iPhone | Yes, 7 days at a time | Yes |
| Friends and testers | No | **TestFlight**: up to 10,000 people by link, builds last 90 days |
| App Store | No | Yes |
| Sign in with Apple | No | Yes (required next to Google sign-in) |
| Built from Windows | Yes, with the file from "Phone file" | Yes, with the "TestFlight" workflow ([untested](#what-was-and-wasnt-tested)) |

**My advice:** use the free route this week to see and judge the app. Pay when you want anyone else to use it: the App Store
needs it, TestFlight needs it, and so does Sign in with Apple, which Apple wants whenever there is Google sign-in. Enrolling as
an individual needs you to be of legal age where you live and shows your own name as the seller; a company needs a legal entity
and a D-U-N-S number. If you are under age, a parent can enrol, or the school's Junior Achievement body can advise.

### Sign in with Apple

`Config/Features.xcconfig` currently sets `SIGN_IN_WITH_APPLE = YES` (using `Config/NOCTIS-AppleSignIn.entitlements`).
Make sure the App ID `tech.offhours.noctis` has **Sign in with Apple** enabled in Apple Developer and **Apple** is enabled in Firebase > Authentication > Sign-in method, with the Team ID, Key ID and private key filled in ([Firebase](#firebase), step 8), before TestFlight or App Store submission. (Release IPA CI must preserve `SIGN_IN_WITH_APPLE=YES` so Guideline 4.8 is satisfied.)

### TestFlight from Windows (after joining)

1. https://appstoreconnect.apple.com > **My Apps > +** > New App: name NOCTIS, bundle id `tech.offhours.noctis`.
2. **Users and Access > Integrations > App Store Connect API > Team Keys > +**, role **App Manager**. Download the `.p8` file once;
   note the **Key ID** and **Issuer ID**.
3. In the repository: **Settings > Secrets and variables > Actions > New repository secret**, four of them:
   `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_BASE64` (the `.p8` file as base64: in PowerShell
   `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8")) | Set-Clipboard`, then paste), and `APPLE_TEAM_ID`
   (developer.apple.com > Membership details).
4. Also set the secret `GOOGLE_SERVICE_INFO_PLIST_BASE64` the same way, or upload the file as in the Firebase steps.
5. **Actions > TestFlight > Run workflow.** It runs the store check first and stops if something would be turned away. It also stops,
   and sends nothing, if Apple won't sign the app with its permissions (App Group, Sign in with Apple, Apple Health).

## The Mac in the cloud, and what it costs

You made the repository **public** on 13 December, so GitHub's Mac minutes are free for it. That also means anyone can read
the code: nothing secret is in it, and the Firebase file stays out of it (it reaches the build through the
`GOOGLE_SERVICE_INFO_PLIST_BASE64` secret, which only the build can read). The workflows:

| Workflow | When | Mac time |
| --- | --- | --- |
| **NoctisCore** | Only when `Packages/` changes: the protocol and app-model tests | 1 to 2 minutes |
| **App** (every push that changes the app) | The app's Swift code against the iOS SDK. No Firebase, no tests | 2 minutes |
| **App** > Run workflow | The full build with Firebase, unit tests, all screen tests and screenshots, pushed to the branch `ci-screenshots`. Two switches shorten it: `unit` off skips the unit tests, and `tests` takes a comma-separated list of the screen tests to run | about 24 minutes, less with the switches |
| **Phone file** | The `.ipa` for Sideloadly | about 4 minutes |
| **TestFlight** | Build and upload (never run) | about 10 minutes, a guess |
| **Store check** | What the App Store would stop, in plain words | seconds, on Linux |

## Sleep tracking, and alarms on NOCTIS

- Swipe down on NOCTIS and tap Start sleep, or use Tonight on the phone. The app requests no microphone access or background audio.
- NOCTIS keeps up to 16 hours of numeric readings in memory. Ending the night imports the latest report. Keep the device powered until the transfer finishes.
- NOCTIS can start, track and finish without a connection. Phone controls and report import require the bridge. See [the protocol](docs/NOCTIS_ALARMS.md).
- Existing reports are readable. Demo and preview use simulated data only.

## How it is built

```
App/NOCTIS/            the app: Screens, Design (type, colour, components, the device and its eyes), Services (Firebase,
                       storage, Keychain), Preview (sample data), Demo (debug only), Resources (fonts, icon, privacy manifest)
App/NOCTISTests/       design tests that need the real fonts
App/NOCTISUITests/     the screenshot tests, the reviewer-path test, the store pictures
Packages/NoctisCore/   everything that isn't a screen, in plain Swift: the bridge protocol, sealing, relay, models, the app
                       model, formatting, drawing data. Builds and tests on Linux and macOS
Config/                switches (Sign in with Apple), signing template
Tools/                 e2e (the real bridge), preflight (store check), lint (copy rules), fonts, icon, scripts
docs/                  privacy notice draft, App Store guide, design rules
project.yml            the Xcode project, made by XcodeGen (nothing generated is committed)
```

- **Only two third-party packages:** Firebase Authentication (`firebase-ios-sdk` 13.3.0) and Google Sign-In (`GoogleSignIn-iOS`
  10.1.0), both pinned exactly. Everything else is Apple's frameworks. Firebase 13 needs Xcode 26.2 or later; the cloud Mac has 26.6.
- **San Francisco**, the system font, sets all the text, so it grows with the phone's text size and Bold Text. **Manrope** (SIL
  Open Font License) is used only for the offhours wordmark. Its licence, and Apache 2.0 for Firebase and Google, ship in the app:
  Settings > Account & Privacy > Licences.
- **The app model** (`AppModel`) runs on the main actor; screens only read and call it. Slow work (talking to NOCTIS, the
  forecast) happens in tasks the model owns, so leaving a screen can never cancel it and strand the app on "Checking".
- **The protocol** follows the PC bridge as it is: the ntfy.sh relay, P-256 key agreement, HKDF, AES-GCM. It matches the bridge's
  test vectors byte for byte. A cloud bridge can replace the PC one behind the same `BridgeAPI`.
- **Debug demo mode** (`-NOCTIS_DEMO <screen>`, debug builds only) opens any screen on sample data for screenshots. It is not in a release
  build; the store check proves it.

### Building it yourself on a Mac

```
brew install xcodegen
xcodegen generate
open NOCTIS.xcodeproj
```
Put `GoogleService-Info.plist` in `App/NOCTIS/` first. Run `swift test` in `Packages/NoctisCore` for the core tests.
`NOCTIS_BRIDGE_DIR=/path/to/server Tools/e2e/run.sh` runs the protocol against the real bridge's phone side over a local stand-in
for ntfy.sh.

## Where I followed the code, and where I didn't

- **Account deletion order:** the Firebase account is deleted first (asking for a fresh sign-in if one is needed, and ending Sign in with
  Apple at Apple), then NOCTIS is asked to forget and is unlinked, then the phone is cleared. That way a refused sign-in never leaves an
  emptied phone with the account still there. If NOCTIS's service can't be reached, the app says so and gives hello@offhours.tech.
- **Sharing is agreed to first.** Apple's rules (5.1.2) require it where personal data goes to another company's services,
  including AI. The Android app doesn't ask.
- **Turning off sharing** asks NOCTIS to forget your name, the notes about you and your people, and disconnects Google, then
  unlinks. The bridge has no request to clear the list of notes it sent; I recommend one ([docs/APP_STORE.md](docs/APP_STORE.md), section 6).
- **The bridge loses replies over 4,096 bytes**, and writes each non-English letter as six characters, so long text in Greek can
  vanish and NOCTIS seems to go silent. The app counts and refuses to send more than fits (`WireBudget`). The bridge should write
  real characters and trim.
- **Offline wording** never says "bridge". It says NOCTIS isn't answering and what to check.
- **Widgets and Control Center:** implemented in `App/Widgets/NoctisWidgets.swift` (Tonight, Weather, Last Night, and Start Sleep control) using the shared App Group `group.tech.offhours.noctis`. Live Activities are not yet built.
- **HealthKit (optional, read-only):** `HealthSleepReader` reads `HKCategoryType(.sleepAnalysis)` only. Because Apple intentionally hides read-permission denial from apps, the UI distinguishes not-asked, requested-with-no-data (`.requestedNoData`), and confirmed data present (`.allowed`).
- **Apple Calendar** is read on the iPhone with EventKit (read only, asked when the owner taps Connect). The app shows it with Google's events and sends the next two days to the bridge (`agenda`), which adds them to NOCTIS's "Up next" and lets the assistant read them. NOCTIS can't change Apple Calendar events.
- **The icon is the two eyes.** The crescent stays in the wordmark.
- **Sign in with Apple** is enabled in `Config/Features.xcconfig` (`SIGN_IN_WITH_APPLE = YES`).
- **iPhone only.**

## What was and wasn't tested

Said plainly, because it matters more than anything above.

- **Ran, and passed**, on GitHub's Mac in an iPhone 17 Pro simulator with iOS 26: 155 tests of the protocol, the app model and
  the formatting (also on Linux); 8 tests of the app's fonts and colours, which measure the contrast of every text colour in
  Light, Dark and Increase Contrast; and 39 screen tests that open the app and tap through it. Those cover every screen, the
  first start with no demo switch (open, Look around, leave), a swipe that begins on the device still scrolling the page, the
  agreement coming before anything is sent, turning sharing off and being asked again when linking, the code boxes being
  tappable, and the five App Store pictures.
- **One screen test failed once, and it was right.** After the redesign the first full run passed 33 of 34 screen tests; the one
  that failed showed that "Look around with sample data" sat behind the buttons at the bottom of the first setup screen. I fixed
  it and it passes. That job still reported "success", so the log has to be read, not the green tick. Two smaller runs followed:
  25 of the 39 screen tests (the 5 reviewer tests, 15 picture tests and the 5 App Store pictures), and all 25 passed. The other 14
  passed in the first run and were not repeated.
- **Ran against the real bridge's phone side:** the protocol against the bridge's test vectors, byte for byte, and a whole
  conversation on a local copy with a stand-in relay.
- **Built as it would ship:** before the redesign, the Release build for iPhone was made on the Mac and looked inside. It had the
  right bundle id, iOS 17 as the lowest, no microphone, camera or location text, a privacy manifest in the app and in each Google
  and Firebase part, the licences, and none of the demo text. Since the redesign only the Release type check has run (on every
  change, and it passes); a new "Phone file" build has not been made.
- **Looked at**, in the simulator pictures: every screen in Light (first run); Tonight, Assistant, Connections, My NOCTIS, Link
  NOCTIS, Profile, one setup step, the Welcome screen and the Email sheet in Dark; Tonight and Link NOCTIS at the largest text
  size; and the five App Store pictures. They are why the sample-data label moved into the page, the Link button was lifted
  clear of the tab bar, long text wraps instead of running off the screen, and a debug-only switch no longer turns the Welcome
  text black. The latest pictures are on the branch `ci-screenshots` until the next screenshot run replaces them.
- **Compiled but never run:** Firebase sign-in and Google sign-in (they need the Firebase file), Sign in with Apple (needs the
  paid programme), the TestFlight workflow, and installing the `.ipa` with Sideloadly (the file builds; installing it needs your
  phone and your PC).
- **Never looked at:** iOS 17 and 18 (the cloud Mac only has iOS 26 simulators, so the blurred header and surfaces used there
  were written but never seen), screen sizes other than the iPhone 17 Pro's, the app with VoiceOver on, Increase Contrast
  (the colours are measured by number, never seen), and the other screens in Dark (People, Place, the agreement, the first
  setup screens). It is built for them (labels, scaling fonts, wrapping layouts, measured colours) but not tested.
- **Never run on a real iPhone**, and never against a real NOCTIS. See [docs/DEVICE_QA_CHECKLIST.md](docs/DEVICE_QA_CHECKLIST.md) for the pre-launch hardware verification checklist.

## Weather endpoint config (optional)

Weather defaults to free Open-Meteo endpoints with no API key needed. You can optionally override endpoints and add a key via xcconfig/environment/Info.plist (`NOCTIS_WEATHER_FORECAST_URL`, `NOCTIS_WEATHER_GEOCODING_URL`, `NOCTIS_WEATHER_API_KEY` in `Config/App.xcconfig` / `Config/Signing.xcconfig`).

- iOS: `Packages/NoctisCore/Sources/NoctisCore/Weather.swift:63` (`geocoding-api.open-meteo.com/v1/search`)
- iOS: `Packages/NoctisCore/Sources/NoctisCore/Weather.swift:93` (`api.open-meteo.com/v1/forecast`)
- iOS: `Packages/NoctisCore/Sources/NoctisCore/Weather.swift:103` (`api.open-meteo.com/v1/forecast`)
- Android: `../android/app/src/main/java/tech/offhours/noctis/data/Weather.kt:29` (`geocoding-api.open-meteo.com/v1/search`)
- Android: `../android/app/src/main/java/tech/offhours/noctis/data/Weather.kt:48` (`api.open-meteo.com/v1/forecast`)

User-facing attribution strings to update if switching providers:
- iOS: `App/NOCTIS/Screens/ConnectionsTab.swift` (under Weather), `App/NOCTIS/Screens/ProfileSheet.swift` (Licences) and `App/NOCTIS/Screens/PrivacyParts.swift` (Who receives it)
- Android: `../android/app/src/main/java/tech/offhours/noctis/ui/Connections.kt:184`, `../android/app/src/main/java/tech/offhours/noctis/ui/Sheets.kt:465`
- Notice: `docs/PRIVACY_POLICY.md` (the Open-Meteo rows) and `website/public/privacy.html`
