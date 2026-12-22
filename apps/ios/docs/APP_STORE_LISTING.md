# App Store listing for NOCTIS 3.0.0

The text and pictures that go into App Store Connect for "NOCTIS by offhours" (checked against Apple's metadata rules,
guideline 2.3, on 16 Dec 2026). The click-by-click page for Angelo is a Claude artifact; this file keeps the same text in the repo
so the next version starts from it. Change the app's wording and this file together.

| Field | Value | Limit |
| --- | --- | --- |
| Name | NOCTIS by offhours | 30 |
| Subtitle | Wake gently. Know your day. (fallback: The app for your NOCTIS) | 30 |
| Promotional text | NOCTIS is the alarm clock that wakes you gently, then tells you what's on today. This is its app. Preorder the clock at offhours.tech. | 170 |
| Keywords | alarm,clock,wake,sleep,morning,gentle,calendar,bedside,smart,voice,assistant,weather,routine,snooze | 100 bytes |
| Primary / secondary category | Lifestyle / Utilities | |
| Price | Free | |
| Support URL / Marketing URL | https://offhours.tech | |
| Privacy Policy URL | https://offhours.tech/privacy | |
| Copyright | 2026 offhours | |
| Age rating | 9+ (only "Health or wellness topics: infrequent"; everything else No/None) | |

After Apple approves the first version, the promotional text may add: "Preorders are open at offhours.tech." (It can change without a review.)

## Description

```
NOCTIS is an alarm clock that wakes you gently, then tells you what's on today. This is its app.

You need a NOCTIS clock to use it. No NOCTIS yet? Tap "Explore without a device" to see how everything works, with made-up people and plans.

WITH THE APP YOU CAN
• Set your wake time and your alarms. They are saved on NOCTIS itself, so they still ring when your phone is off.
• Choose how it wakes you. It starts with a calm vibration, then soft sound that grows until you're up. Pick Chimes, Birds, Rain or Waves.
• Let it plan your morning. Connect Google Calendar and Gmail, or the calendar on your iPhone, and NOCTIS tells you what's first and who is waiting on you.
• Ask it things. Hold NOCTIS's face and speak. There is no wake word, so it only listens while you hold.
• Choose who it may write to. NOCTIS reads each email back to you before it sends it.
• See how your night went. NOCTIS measures how loud and busy the room is, and the app turns that into an estimate of when you slept, and how deeply. You can also compare it with sleep from Apple Health, if you choose to connect it.
• Pick how NOCTIS talks to you: its voice, its personality and how long its answers are.
• Keep NOCTIS up to date. New software installs over Wi-Fi, and you don't need to keep the app open.

YOUR PRIVACY
The app has no ads, no analytics and no tracking. It never uses your phone's microphone, camera or location. During a tracked night NOCTIS keeps room sound levels, never recordings. NOCTIS asks before it shares anything, and you can turn sharing off, or delete your account and what the app holds, inside the app.

GOOD TO KNOW
Sleep figures are estimates from the sound in the room. NOCTIS is not a medical device and does not diagnose or treat anything. Calendar and email need a Google account. Talking to NOCTIS uses an online voice service, and the app tells you exactly what is shared before you agree.

NOCTIS is made by offhours, a student company from Limassol, Cyprus. Questions? hello@offhours.tech
```

## Screenshots (1206 x 2622, no transparency)

`store/2.0.0/store-1-welcome.png` to `store-5-device.png`. **OUT OF DATE since the redesign (22 Dec 2026): retake before submitting.** Taken on 16 Dec 2026 by `NOCTISUITests/StoreScreenshotTests` from
Noctis-ios main 8586a47 (the TestFlight build), sample data, no demo banner. Retake after any visible change.

## App Privacy answers

Collected, linked to the person, not used for tracking, purpose App Functionality: Name, Email address, User ID, Contacts (names and
emails the owner types in), Other user content, Other data types (room sound levels and counts, never audio). Coarse location (the
forecast place, chosen by hand) is collected but not linked. Not listed: Health (the optional Apple Health sleep read stays on the
phone) and Audio (the app never uses the phone's microphone).

## Notes for App Review

```
NOCTIS is the companion app for the NOCTIS bedside alarm clock made by offhours, a student company in Limassol, Cyprus. The app sets the clock up (what it calls you, its voice and personality, the people it may email, the weather place), sets its alarms, shows a sleep estimate and connects Google Calendar and Gmail to it. The clock is separate hardware. You do not need it to review the app.

DEMO MODE. We cannot give a reviewer a working device, so the app has a built-in preview with invented data (guideline 2.1(a)). We ask Apple to approve it as the demo mode in place of a demo account.
1. Open the app. On the first screen tap "Explore without a device". No account is needed.
2. The app opens on invented people and plans (Sam, Maya, Dad). A banner at the top says "Preview, sample data". Nothing is sent or saved. Tap Leave on the banner, or Settings > Account & Privacy > Leave preview, to go back.
3. The three tabs are Tonight, Sleep and NOCTIS. Settings, in the NOCTIS tab, has Account & Privacy with Sharing with NOCTIS, the privacy notice, licences, and Delete account and data.

Linking a real clock uses a six-digit code the clock reads out. The first time, the app asks the user to agree to sharing (guideline 5.1.2(i)). To see that sheet in the preview: Settings > Account & Privacy > Turn off sharing, then on the NOCTIS tab type any six digits.

Sign-in is optional: Google, Sign in with Apple, or email and password. Account deletion: Settings > Account & Privacy > Delete account and data. It deletes the account, what the app keeps, and what NOCTIS's own service holds for the user.

Google Calendar and Gmail are connected through NOCTIS's own service, which holds the connection for the user (the app itself keeps no Google token). The user can disconnect in the app and at Google. While Google's review of that connection is pending, Google may show "Google hasn't verified this app"; the app explains how to continue.

Sleep tracking runs on the clock. It never records audio: every 30 seconds it keeps a room sound level and a count of short sounds, and sends those numbers, sealed, through NOCTIS's own service to the owner's phone. The phone's microphone is never used. Sleep figures are labelled as estimates and NOCTIS is not a medical device. Apple Health is optional and read-only (sleep analysis only); the app never writes to Health and never uploads Health records.

Widgets: Home Screen and Lock Screen widgets show the next alarm, last night's sleep estimate and the weather. They read only what the app saved on the phone.

Notifications: one optional bedtime reminder, asked for only when the user taps "Remind me" on the Sleep tab.

Test builds only: where the App Store receipt is a sandbox one (TestFlight, and so possibly your review device), tapping the first screen's headline seven times opens the same sample-data preview, and a tap pattern on Tonight opens our testing panel. Customers' builds have neither.

Encryption: only Apple's TLS and CryptoKit.

Demo video of the clock: [PASTE LINK HERE]
Contact: hello@offhours.tech
```

## Still open before submitting

EU trader status; Apple Health sentence on offhours.tech/privacy; xiaozhi.me retention, company name/address and Firebase region in the
privacy notice; demo video link; run TestFlight on a real iPhone; Open-Meteo paid plan before selling; Google verification;
website alarm sounds (Bells, Forest, Ocean, Piano) disagree with the app (Chimes, Birds, Rain, Waves).
