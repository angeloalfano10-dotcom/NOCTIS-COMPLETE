# App Store listing for NOCTIS 3.0.0

The text and pictures that go into App Store Connect for "NOCTIS by offhours" (checked against Apple's metadata rules,
guideline 2.3, on 16 Dec 2026). The click-by-click page for Angelo is a Claude artifact; this file keeps the same text in the repo
so the next version starts from it. Change the app's wording and this file together.

| Field | Value | Limit |
| --- | --- | --- |
| Name | NOCTIS by offhours | 30 |
| Subtitle | Wake gently. Know your day. (fallback: The app for your NOCTIS) | 30 |
| Promotional text | NOCTIS is the alarm clock that wakes you gently, then tells you what's on today. This is its app. | 170 |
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

You need a NOCTIS clock to use it. No NOCTIS yet? Tap "Look around with sample data" to see how everything works, with made-up people and plans.

WITH THE APP YOU CAN
• Set your wake time and your alarms. They are saved on NOCTIS itself, so they still ring when your phone is off.
• Choose how it wakes you. It starts with a calm vibration, then soft sound that grows until you're up. Pick Chimes, Birds, Rain or Waves.
• Let it plan your morning. Connect Google Calendar and Gmail, or the calendar on your iPhone, and NOCTIS tells you what's first and who is waiting on you.
• Ask it things. Hold NOCTIS's face and speak. There is no wake word: a conversation starts only when you touch it.
• Choose who it may write to. NOCTIS reads each email back to you before it sends it.
• See how your night went. NOCTIS measures how loud and busy the room is, and the app turns that into an estimate of when you slept, and how deeply. You can also compare it with sleep from Apple Health, if you choose to connect it.
• Pick how NOCTIS talks to you: its voice, its personality and how long its answers are.
• Keep NOCTIS up to date. New software installs over Wi-Fi, and you don't need to keep the app open.

YOUR PRIVACY
The app has no ads, no analytics and no tracking. It never uses your phone's microphone, camera or location. During a tracked night NOCTIS keeps room sound levels, never recordings. The app asks before it sends your details to NOCTIS, and you can turn sharing off, or delete your account and what the app holds, inside the app.

GOOD TO KNOW
Sleep figures are estimates from the sound in the room. NOCTIS is not a medical device and does not diagnose or treat anything. Calendar and email need a Google account. Talking to NOCTIS uses an online voice service, and the app tells you exactly what is shared before you agree.

NOCTIS is made by offhours, a student company from Limassol, Cyprus. Questions? hello@offhours.tech
```

## Screenshots (1206 x 2622, no transparency)

`store/3.0.0/`. Upload them in this order: `store-2-tonight`, `store-3-sleep`, `store-1-welcome`, `store-4-night`,
`store-5-device`. The Tonight picture goes first because it shows the point of NOCTIS at a glance: the wake time, and the first
thing on tomorrow. Taken on 24 Dec 2026 in the iPhone 17 Pro simulator with sample data (`StoreScreenshotTests`). Retake
after any visible change.

## App Privacy answers

Collected, linked to the person, not used for tracking, purpose App Functionality: Name, Email address, User ID, Contacts (names and
emails the owner types in), Other user content, Other data types (room sound levels and counts, never audio). Coarse location (the
forecast place: chosen by hand, or the city in the phone's time zone until then) is collected but not linked. Not listed: Health (the optional Apple Health sleep read stays on the
phone) and Audio (the app never uses the phone's microphone).

## Notes for App Review

Paste the text in the box as it is: there is nothing in it to fill in. Every quoted label is the app's own word, so change
them together. App Store Connect takes 4,000 characters here.

```
NOCTIS is the companion app for the NOCTIS bedside alarm clock made by offhours, a student company in Limassol, Cyprus. It sets the clock up, sets its alarms, shows a sleep estimate and connects Google Calendar and Gmail to the clock. The clock is separate hardware. You do not need it to review the app.

DEMO MODE. We cannot give a reviewer a working device, so the app has a built-in preview with invented data. We ask you to approve it as the demo mode in place of a demo account (guideline 2.1(a)).
1. Open the app. On the first screen tap "Look around with sample data". No account is needed.
2. The app opens on invented people and plans. Each tab shows a label that says "Preview, sample data". Nothing is sent or saved. To go back, tap "Leave" on that label.
3. The three tabs are Tonight, Sleep and NOCTIS. "Settings" is the last row of the NOCTIS tab. "Account & Privacy" there has "Privacy notice", "Sharing with NOCTIS" and "Licences".

AGREEING TO SHARE (guideline 5.1.2(i)). A real clock is linked with six digits it reads out. Before the first link the app shows what is shared and who receives it, including the online voice and chat service xiaozhi.me, and asks. To see that in the preview: Settings > Account & Privacy > "Turn off sharing" > "Turn off and unlink". Go back, tap "Done", open the NOCTIS tab and type any six digits.

APPLE HEALTH. Optional and read-only (sleep analysis only). The app never writes to Health and never uploads Health records. NOCTIS tab > "Settings" > "Calendar and email" > Apple Health > "Connect". In the preview this shows invented figures. To see Apple's own permission sheet, leave the preview, tap "Link NOCTIS", then "Not now", and follow the same path.

SIGN-IN AND ACCOUNT DELETION. Sign-in is optional and is not part of the preview. To test it, leave the preview, tap "Link NOCTIS", then "Not now", and open the NOCTIS tab > "Settings" > "Account & Privacy" > "Sign in". You can use Apple, Google or email. After signing in, the same page shows "Delete account and data". It deletes the account and what the app keeps on the phone. If a clock is linked, it also asks NOCTIS's own service to delete what it holds. Without an account the same page shows "Clear data on this phone".

GOOGLE CALENDAR AND GMAIL. They need a linked clock. NOCTIS's own service holds the connection, not the app, and the user can disconnect in the app or at Google. Google's review of it is still open, so Google's page may say it hasn't verified the app. The app says so before that page opens.

SLEEP TRACKING runs on the clock. It never records audio. Every 30 seconds the clock keeps a room sound level and a count of short sounds, and sends those numbers, sealed, through NOCTIS's own service to the owner's phone. The phone's microphone is never used. Sleep figures are estimates, and NOCTIS is not a medical device.

WIDGETS show the next alarm, last night's sleep estimate and the weather. They read only what the app saved on the phone.

NOTIFICATIONS. One optional bedtime reminder. Permission is asked only when the user turns on the "Bedtime reminder" switch in Settings or taps the reminder button on the Sleep tab.

ENCRYPTION. Only Apple's TLS and CryptoKit.

Contact: hello@offhours.tech
```

**To fill in by hand, not part of the text above.** A video of the clock working (30 to 60 seconds). When there is one, attach it under
App Review Information, or add one last line to the notes that says "Video of the clock:" and the link. Link: not made yet.

## Still open before submitting

EU trader status; Apple Health sentence on offhours.tech/privacy; xiaozhi.me retention, company name/address and Firebase region in the
privacy notice; demo video link; run TestFlight on a real iPhone; Open-Meteo paid plan before selling; Google verification;
website alarm sounds (Bells, Forest, Ocean, Piano) disagree with the app (Chimes, Birds, Rain, Waves).
