# Getting NOCTIS through App Review

What Apple turns an app away for, what this app does about each, and the few things only offhours can do. Rules are from
Apple's App Review Guidelines (page last updated by Apple on 16 Oct 2026, re-read on 14 Dec 2026; the age-rating questions and SDK rules were re-read the same day). This is careful work, not a promise: Apple decides, and nobody can say
an app will pass.

Run **Actions > Store check > Run workflow** (or `python3 Tools/preflight/store_check.py --live`) before every submission. It reads the
project, and with `--live` also offhours.tech, and says in plain words what would stop the app. Today it says four things, all below
(rows 1, 2 and 3, and the website sentence in row 5).

## 1. What only offhours can do

These are not code. Until they are done the App Store will turn the app away, or the listing will be untrue.

| # | What | Why | How |
| --- | --- | --- | --- |
| 1 | Join the **Apple Developer Program** and turn on Sign in with Apple | Guideline 4.8: an app that offers Google sign-in must offer an equivalent that limits data to name and email and lets people hide their email. In practice that is Sign in with Apple. It needs the paid programme | README, "Sign in with Apple". Then set `SIGN_IN_WITH_APPLE = YES` in `Config/Features.xcconfig` |
| 2 | Add the iOS app in the **Firebase** project and give the repository `GoogleService-Info.plist` | Without it the app says sign-in isn't set up, and a reviewer can't sign in (guideline 2.1) | README, "Firebase" |
| 3 | ~~Publish the privacy notice~~ **Done 14 Dec 2026**: the app notice is live at https://offhours.tech/privacy (section "The NOCTIS app"). Still to add when known: the company's registered name and address, how long xiaozhi.me keeps conversations, the Firebase data region. Was: publish `docs/PRIVACY_POLICY.md` there, after checking each `[CONFIRM]` | The live notice covers only the website and the waitlist. Guideline 5.1.1(i) wants one that covers the app; Google wants the same before it approves Calendar and Gmail | Paste it into the site, keeping the website part |
| 4 | **Check the services the app names**: xiaozhi.me, and Google through NOCTIS's own service on Cloudflare | The agreement sheet and the privacy notice name them. If NOCTIS uses others, the words must change (`Disclosure` in `App/NOCTIS/Screens/ConsentSheet.swift`, and `PrivacyParts.swift`) | Ask whoever runs NOCTIS's cloud |
| 5 | **Check what the device does with sound**, and make the website and the app agree | The website says audio is processed on the device and conversations aren't stored. NOCTIS's assistant runs on an online voice service. If sound leaves the device, saying otherwise is a false claim (guideline 2.3.1, and the law) | Fix the website sentence, and say it in the privacy notice |
| 6 | **Weather**: buy Open-Meteo's commercial plan, or use another forecast source, before the app or device is sold | Open-Meteo's free service is for non-commercial use. This is their licence, not Apple's rule (guideline 5.2.2: you must be allowed to use the services you use) | open-meteo.com, "Pricing" |
| 7 | **Google verification** of the Calendar and Gmail connection | Until Google approves it, people see "Google hasn't verified this app". The app warns them first and still works. Apple's reviewer may stop there. Reading Gmail is a restricted Google scope, which Google reviews more strictly (a yearly security assessment) when it is offhours's own Google project; find out whose Google project the connection uses | Google Cloud console, OAuth consent screen, "Publish app", then verification |
| 8 | A **short video of the device** doing what it does (30 to 60 seconds) | Guideline 2.1(a): when an app needs hardware, give the reviewer a way to see it work | Link it in the review notes |
| 9 | **Support page**: https://offhours.tech with a contact way (hello@offhours.tech is in the app) | Guideline 1.5 | |
| 10 | Check the name **NOCTIS** isn't someone else's trademark in the stores you sell in | Guideline 5.2 | A trademark search for your country and the EU |
| 11 | **Say whether you are a trader** (EU Digital Services Act) and give a contact the public may see | Apple asks every developer, even for a free app, and has taken apps off the EU App Store whose trader details were missing. A trader's address, phone number and email are shown on the app's page in the EU, and Apple asks you to confirm the phone and email and to upload a document that proves the business name and address | App Store Connect > Business > Agreements > Compliance > Digital Services Act. The status is your own call (does the app belong to selling something, here the NOCTIS device; do you work in a professional capacity?): ask your Junior Achievement adviser, and use contact details you are happy to show |
| 12 | **Reserve the name** in App Store Connect now (Apps > New app) and keep a fallback | Names are unique in the store. An app called "Noctis: Digital Clock" (a paid clock app, category Lifestyle, same as NOCTIS) is already there, so "NOCTIS" may be taken or draw a complaint (guidelines 2.3.7, 4.1(c), 5.2). Fallback: "NOCTIS by offhours" (18 characters) | Only the paid account can try the name; the bundle id tech.offhours.noctis does not depend on it |
| 13 | **Ask App Review, before you submit, to approve the built-in sample-data preview** | Guideline 2.1(a): "If you are unable to provide a demo account ... you may include a built-in demo mode in lieu of a demo account with prior approval by Apple." NOCTIS can't give a reviewer a working device, so the preview is that demo mode. Asking first, in the review notes and by the "Contact us" form in App Store Connect, is what makes it count | Say: "The app is a companion to a hardware device. We include a built-in preview with sample data that shows every screen. Please approve it as the demo mode." |
| 14 | **Run the app on a real iPhone through TestFlight before submitting** | Guideline 2.1(a) asks that the app "has been tested on-device". Nothing so far ran anywhere but a cloud simulator on iOS 26. A crash on the reviewer's phone is the most common reason for a first rejection | README, "TestFlight from Windows". Install it on at least one iPhone with iOS 17 or 18 and one with iOS 26, and go through the review notes steps yourself |
| 15 | ~~One truth about recordings~~ **Done 14 Dec 2026**: the snore-clip sentences were removed from /privacy, /about and /details (the firmware only counts snore minutes). Ask whoever wrote the firmware to confirm there is no clip upload. Was: between the website's privacy page, the app and the device | The live privacy page says "Snore clips only if you opt in. Short recordings are saved to your app". The app and its notice say NOCTIS never records audio for sleep tracking and the phone keeps only numbers. If the device really can save clips, the app needs a consent step, an App Privacy "Audio Data" answer and a 2.5.14 indicator. If it can't, the website sentence must go | Nick/whoever wrote the firmware; then fix the website. The store check (`--live`) stops on this until the sentence is gone |

For NOCTIS's cloud and not the app: the `forget` request (section 6) must be deployed to Cloudflare before review, and the
bridge's status page checked the day before submitting.

## 2. Rule by rule

| Guideline | What Apple wants | What the app does | Where to see it |
| --- | --- | --- | --- |
| **2.1** App completeness | No crashes or placeholders. If hardware is needed, a way to review without it. Backend live | No placeholders (store check). **Look around with sample data** shows every screen on invented data, without the device | Setup step 1 or the NOCTIS tab > Look around with sample data |
| **2.3.1, 2.5.19** Hidden features | Nothing undocumented | The preview is named in the review notes below. The debug demo is compiled out of release builds (store check). The secret demo (7 quick taps on "Own your off hours." or on the version line in Profile) opens that same preview, and works only in Xcode and TestFlight builds, never in the App Store build (`TestBuild.allowsSecretDemo`) | |
| **2.3.3, 2.3.9** Screenshots | Show the app in use; fictional people | Screenshots come from the same sample data: Sam, Maya, Dad, example.com | Section 5 |
| **4.2** Minimum functionality | More than a website | Native app: sets up and customises a device, connects Calendar and Gmail, edits who it may write to, forecast | |
| **4.8** Login services | Offer an equivalent to Google | Sign in with Apple is built with Apple's own button (`ASAuthorizationAppleIDButton`); switch on with the paid programme. The Google button follows Google's branding guidelines (dark theme, standard "G") | `Config/Features.xcconfig`, `App/NOCTIS/Design/SignInButtons.swift` |
| **5.1.1(i)** Privacy notice | Link in the app and in App Store Connect; says what, how, who, how long, how to withdraw | Linked in the app (Profile > Privacy notice, Welcome > Privacy). The text is `docs/PRIVACY_POLICY.md` | Row 3 above |
| **5.1.1(ii)** Consent | Easy way to withdraw | Profile > Privacy > Turn off sharing (also NOCTIS tab > Privacy > Sharing). NOCTIS's service deletes what it holds; the phone is unlinked | |
| **5.1.1(iv)** Permissions | Minimize permissions, ask in context, say why | No phone microphone access. Calendar full access is asked only when the owner taps Connect on Apple Calendar, and optional read-only Health sleep access (`HKCategoryType(.sleepAnalysis)`) only when the owner taps Connect on External sleep data; refusing either leaves the rest of the app working | Connections > Apple Calendar; Sleep > External sleep data; project.yml |
| **2.5.4** Background modes | No background audio | NOCTIS continues independently | Lock the phone during a night |
| **5.1.1(v)** Account deletion | Delete inside the app, data on the server too. Don't make it only a web form | Settings > Account & Privacy > Delete account and data (guests: Clear data on this phone). Order: NOCTIS's service deletes the owner record, people, sent-notes list, Google tokens (revoked at Google), calendar feed and the link (`forget`); then the account is deleted (after a fresh sign-in if Firebase asks), then the phone cleared | |
| **5.1.2(i)** Sharing and AI | Say where personal data goes, including to third-party AI, and get explicit permission first | The first time you link NOCTIS, a sheet shows, fully open, what is shared, who receives it (NOCTIS's own service, xiaozhi.me, Google through NOCTIS's own service), how long it is kept and your choices, and that answers are written by an AI service run by another company. Nothing is ticked in advance; "Agree and continue" and "Not now" are the same size. Nothing is sent before "Agree and continue" | Setup step 1 > Link; Profile > Sharing with NOCTIS |
| **5.1.1(v)** Tokens | Don't keep social-network tokens off the device | Google tokens are held by NOCTIS's own service on Cloudflare, for the device, not by the app, and deleted (and revoked at Google) on Turn off sharing or Delete account. The review notes say so; it is the one place a reviewer could object | Notes below |
| **5.1.2** Tracking | No tracking without permission | None: no analytics, ads or identifiers. `NSPrivacyTracking` is false | `PrivacyInfo.xcprivacy` |
| **1.4.1** Health | Medical claims need evidence | The app shows no health data. It says NOCTIS isn't a medical device and calls sleep and snoring estimates. Category is Lifestyle | NOCTIS tab > Privacy; Profile footer |
| **1.5** Contact | A way to reach the developer | hello@offhours.tech in Profile > Contact us; support URL | |
| **2.5.14** Recording | Sleep tracking is opt-in | The device counts bursts and relative sound levels. The phone receives numbers only. | Verify the tracking status and end flow |
| **5.2** Intellectual property | Rights to what you use | Manrope is licensed under the SIL Open Font License; Firebase and Google Sign-In under Apache 2.0, and one small helper inside Google Utilities under the MIT licence. All the texts ship in Profile > Licences | |
| **3.1.1** Payments | Use in-app purchase | Nothing is sold in the app | |
| Export compliance | Declare encryption | Only Apple's own TLS and CryptoKit. `ITSAppUsesNonExemptEncryption` is false. A US year-end self-classification may still apply: ask an adviser | |

## 3. What to paste into App Review > Notes

```
NOCTIS is the companion app for the NOCTIS bedside device made by offhours, a student company in Limassol, Cyprus.
The app sets the device up (what it calls you, personality, voice, the people it may email, the weather place) and
connects Google Calendar and Gmail to it. The device is separate hardware; you don't need it.

To see every feature without the device:
1. Open the app. On the first screen tap "Use without an account". (Or "Continue with email" to make an account.)
2. On "Link your NOCTIS" tap "Look around with sample data". The app opens on invented data (Sam, Maya, Dad). A banner at the
   top of each tab says "Preview, sample data" and nothing is sent or saved. Tap Leave on the banner, or Profile > Leave
   preview, to go back.
3. Tonight, Sleep and NOCTIS are the three tabs. Settings, in the NOCTIS tab, has Account & Privacy with Sharing with NOCTIS, the
   privacy notice, licences, and Delete account and data.

Linking a real device uses a six-digit code the device reads out. The first time, the app asks the user to agree to
sharing (guideline 5.1.2(i)). To see that sheet in the preview: Profile > Privacy > Turn off sharing, then on the NOCTIS
tab type any six digits. Each part of the privacy notice also opens in place under Profile > Privacy, next to a link to the
full notice.

Sign-in: Google, Sign in with Apple (Apple's own button), or email and password. Account deletion: Settings > Account & Privacy > Delete
account and data. It deletes the account, what the app keeps, and what NOCTIS's own service holds for the user.

Google Calendar and Gmail are connected through NOCTIS's own service, which holds the connection for the user (the app
itself keeps no Google token). The user can disconnect in the app and at Google. While Google's review of that connection
is pending, Google may show "Google hasn't verified this app"; the app explains how to continue.

Sleep tracking runs on the bedside device. It never records audio: every 30 seconds it keeps a room sound level and a count
of short sounds, and sends those numbers, sealed, through NOCTIS's own service to the owner's phone. The phone's microphone
is never used. Sleep phases are labelled as estimates and NOCTIS is not a medical device.
Encryption: only Apple's TLS and CryptoKit.

Demo video of the device: [LINK]
Contact: hello@offhours.tech
```

## 4. App Store Connect, field by field

| Field | Answer |
| --- | --- |
| Name | NOCTIS by offhours ("NOCTIS" alone was taken). Full listing text: `APP_STORE_LISTING.md` |
| Subtitle | Wake gently. Know your day. (30 at most) |
| Primary category | Lifestyle. Not Health & Fitness: it invites medical scrutiny (1.4.1) |
| Secondary category | Utilities |
| Price | Free. No in-app purchases |
| Age rating | Apple's questions changed in 2026 (ratings are now 4+, 9+, 13+, 16+, 18+, and every app had to answer the new ones). Answer "No" to everything except two judgements. *Unrestricted Web Access* pushes an app to 16+: the app opens only fixed pages in Apple's own Safari view (Google's sign-in, the privacy notice) and has no address bar, so "No" is the usual answer, but if you answer "Yes" the rating becomes 16+. *Health or Wellness Topics* (infrequent) gives 9+: sleep estimates are wellness information, so answering it honestly is safer than hoping for 4+. Expect **9+**. Mis-rating is itself a reason to be rejected (2.3.6). The assistant lives on the device, not in the app, and the app has no chat, feed, user-generated content or ads |
| Privacy Policy URL | https://offhours.tech/privacy (after row 3 of section 1) |
| Support URL | https://offhours.tech |
| Copyright | 2026 offhours |
| Sign-in required (App Review) | Off. Use the notes above |
| Export compliance | Uses only encryption in Apple's operating system: exempt. The key in the project already says so |
| Content rights | Does not show third-party content |
| Availability | Opt out of Apple Vision Pro and Mac unless you want them (the project already opts out of Mac) |

**App Privacy ("nutrition label").** Everything below is collected for **App Functionality**, none is used for **Tracking**:

| Data | Linked to the person? | Why |
| --- | --- | --- |
| Name | Yes | Sign-in; what NOCTIS calls you |
| Email address | Yes | Sign-in; the people list |
| User ID | Yes | The sign-in account |
| Contacts (the people NOCTIS may write to) | Yes | So NOCTIS can write to them for you |
| Other user content (what you tell NOCTIS about yourself; and, if Apple Calendar is connected, the titles and times of the next two days' events) | Yes | So NOCTIS answers as you asked and says what's first |
| Coarse location (the place you chose for the forecast, not the phone's location) | No | The forecast |
| Other data: room sound levels (a level and a count of short sounds every 30 seconds during a tracked night, never audio) | Yes | NOCTIS sends them through NOCTIS's own server to the owner's phone, which estimates the night. The server passes them on sealed and doesn't keep them |

They match `App/NOCTIS/Resources/PrivacyInfo.xcprivacy`. Answer "No" to tracking, and to every other data type.

## 5. Listing text and pictures

**Description (draft).**
> NOCTIS is a small bedside companion from offhours. It tells you what is first tomorrow, wakes you gently and talks to you
> in a voice you choose.
>
> This app sets it up: choose how it talks to you, set its alarms, connect Google Calendar and Gmail, and decide who it may
> write to for you. At bedtime, start sleep tracking: NOCTIS listens for room sound levels (never recording audio) and the app turns them into an estimate of your sleep stages (not medical data).
> sleep, and NOCTIS can wake you at a light moment before your alarm.
>
> Requires a NOCTIS device. No NOCTIS yet? Tap "Look around with sample data" to see how the app works.
>
> NOCTIS is not a medical device: sleep phases are estimates from the sound of the room. The app has no ads, no analytics and
> no tracking. It never uses your phone’s microphone, camera
> or location.

Don't add claims about sleep quality, health or "better sleep". Say what it does.

**Screenshots.** The size Apple asks for is **1206 × 2622** ("iPhone with Dynamic Island, medium"), PNG or JPEG, no
transparency, one to ten. The simulator pictures CI takes are exactly that size and have no transparency. The set made after
the sleep update (14 December) is on the `ci-screenshots` branch until the next screenshot run replaces it, and a copy is kept in
the project files (`noctis-ios/app-store-pictures`): `store-1-welcome`, `store-2-tonight`, `store-3-sleep`,
`store-4-night` and `store-5-device`. They show invented people (2.3.9), no demo banner, and the app in use, not only a login or splash screen (2.3.3). Keep the words on them true: no claims the app can't back up (2.3.1). A new set (Actions > App > Run
workflow, "full" on, `tests` set to `NOCTISUITests/StoreScreenshotTests`) takes about 9 Mac minutes of the free allowance: see
"The Mac in the cloud, and what it costs" in the README.

## 6. What NOCTIS's cloud needs

1. **The `forget` request is written** (13 Dec 2026, `noctis/cloud/src/index.js`, `forgetOwner`). It deletes, for the board,
   the owner record (name, email, settings, people, the last ten notes), both Google connections (revoked at Google too), the
   connect links, the calendar feed, the cached alarm snapshot, the alarm-owner mark if this phone held it, and the phone's
   link. The app calls it on Turn off sharing and on Delete account; with a bridge that doesn't know it yet, the app falls back
   to the older requests (blank the name and notes, empty the people, disconnect Google, unlink). **It still has to be
   deployed** (`npx wrangler deploy` in `noctis/cloud`). Check it on the status page: `GET /admin/status` now has an `owners`
   part that shows, per board, only yes/no and counts (name and email held, settings held, number of people and notes, Google
   connected), never the contents. After a test account deletes itself, its board shows false and 0 everywhere.
2. **Replies larger than 4,096 bytes are lost** by the relay, and the bridge writes non-English letters six characters each, so a
   long answer in Greek can vanish. The app stays under that limit by counting; the bridge should write real characters and
   trim.

## 7. What was not checked

- Nothing was run on a real iPhone. The app was built and its tests and screenshots run on a Mac in the cloud, in an iPhone 17 Pro
  simulator with iOS 26. The Release build was made there too and looked inside.
- iOS 17 and 18 were not looked at (the cloud Mac has no such simulator), nor other screen sizes, nor VoiceOver or the largest
  text size. They are built for, not tested.
- Sign in with Apple, Google sign-in and Firebase were not run: they need the paid programme and the Firebase file.
- Linking to a real NOCTIS was tested against the protocol (test vectors, and a conversation with the real bridge's phone side
  on a local copy), not with the device.
- App Review's decision, Google's verification, and the legal wording of the privacy notice are not mine to promise.
- The accessibility audit (Apple's `performAccessibilityAudit`, in `AccessibilityAuditTests`) was run on the demo screens on 14 Dec 2026;
  its result is in the project files. It finds contrast, hit-area, clipped-text and missing-label problems. It does not replace
  a person with VoiceOver. Apple's Accessibility Nutrition Labels on the App Store page are still voluntary (Apple has said they will
  become required, with notice): only tick what the audit and a hands-on pass support.
- Rules that don't apply, so nobody wonders: no in-app purchase (3.1.1), no ads or tracking (5.1.2, ATT), no user-generated content
  (1.2), no kids category (1.3, 5.1.4), no HealthKit (5.1.3), no push notifications, no background modes (2.5.4), no location
  (the place for the forecast is chosen by hand), no Contacts access (the people list is typed in, 5.1.2(iv)–(v)).
- The star-rating prompt uses Apple's own API (`requestReview`), once, after the first readable night (guideline 5.6.1).
