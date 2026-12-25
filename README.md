# NOCTIS (offhours): everything in one repo

NOCTIS is the bedside companion by [offhours](https://offhours.tech): it wakes you gradually with sound and vibration,
knows your calendar and email, and talks when you hold to ask. This repo holds every part of it.

| Folder | What it is | Came from | How to run or check it |
| --- | --- | --- | --- |
| [`apps/ios/`](apps/ios) | iPhone app (SwiftUI, iOS 17+), its docs, App Store and privacy guides, test tools | `angeloalfano10-dotcom/Noctis-ios` | Mac only. Built by GitHub Actions: [apps/ios/README.md](apps/ios/README.md) |
| [`apps/android/`](apps/android) | Android app 3.0.0 (Kotlin, Compose) for Google Play | `Noctis-ios` / `android/` | `cd apps/android && ./gradlew testDebugUnitTest assembleDebug` (needs the Android SDK) |
| [`firmware/`](firmware) | The device: NOCTIS OS for the Waveshare ESP32-S3 board, the PC simulator, the PC bridge | `Nickx777/noctis-os` | Start with [firmware/AGENTS.md](firmware/AGENTS.md) (ESP-IDF 6.1 on Windows) |
| [`website/`](website) | offhours.tech: home, preorder form, waitlist, API functions | `Nickx777/offhours-website` | `cd website && node dev.mjs` then open http://localhost:3010, `npm test` |
| [`cloud/`](cloud) | Cloudflare Worker `noctis-bridge` (`cloud/src/`) with relay, calendar sync, OTA updates, and offline tests (plus legacy `worker-patches/`) | `Noctis-ios` / `cloud/src/` | `cd cloud && npm test` · deploy: `cd cloud && npx wrangler deploy` |
| [`tools/clock-setup/`](tools/clock-setup) | Set up a new clock: software, its own key, cloud entries | new | [tools/clock-setup/README.md](tools/clock-setup/README.md) |
| [`design/`](design) | Mockups, App Store and Play Store pictures, website renders | project files | pictures only |
| [`business/`](business) | Updated pitch deck (`NOCTIS-from-idea-to-business.html`/`.pdf`), buyer FAQ, marketing plan, shotlist, trade-fair sheet, and unboxing card. Internal financial/playbook files (`unit-economics.html`, `NOCTIS-sales-and-money-playbook.md`, `BATCH1-LAUNCH-KIT.md`) are gitignored for local-only use. | project files | Markdown, HTML, PDF |
| [`.claude/skills/`](.claude/skills) | The design and web skills Claude uses when working on this repo | `angeloalfano10-dotcom/Claude-skills-` | loaded automatically by Claude Code |
| [`scripts/check.sh`](scripts/check.sh) | One command that runs every check that works on a normal computer | new | `scripts/check.sh` |

## Check that it all works

```
scripts/check.sh
```

It runs the website tests, the iPhone copy rules and store check, and a syntax check of the device bridge. If Swift or the
Android SDK is installed it also runs those tests. GitHub Actions (`.github/workflows/`) does the big builds:

| Workflow | Runs on | When |
| --- | --- | --- |
| Website | Linux | every change under `website/` |
| Android | Linux | every change under `apps/android/` (makes an unsigned bundle and a debug APK) |
| Checks | Linux | quick iPhone copy rules and bridge check |
| App, NoctisCore | Mac (the scarce minutes) | iPhone code changes; the full build, tests and screenshots only by hand |
| Phone file, Store check, TestFlight | Mac / Linux | by hand (Actions > pick the workflow > Run workflow) |

The iPhone and Android secrets (`GOOGLE_SERVICE_INFO_PLIST_BASE64`, Apple keys) are repository secrets: they must be
added again in this repo's Settings, because secrets do not move with the code.

## Things to know

- **Never commit secrets.** `firmware/server/.env`, `boards.json`, `GoogleService-Info.plist`, `google-services.json`,
  signing keys and `.p12` files are gitignored. The Android upload key stays on Angelo's PC.
- **History was not carried over.** Each part is its first commit here. The old repos keep their history, so do not delete
  them until you are sure nothing is needed from it.
- **The old repos still exist and still deploy.** Vercel is connected to `Nickx777/offhours-website`, not to this folder.
  To deploy from here, set the Vercel project's Root Directory to `website`. Until then, changes here do not reach offhours.tech. Vercel
  blocks commits by Angelo's and Ben's GitHub accounts there; see Deploy in `website/README.md`.
- Moving the folders changed the workflows: they were rewritten for `apps/ios` and `apps/android` and have not run
  here yet. The first push shows if one needs a fix.
- Not in any repo (kept elsewhere): the Android and iPhone signing keys, team chat exports and the share certificate. (The full Cloud Worker source lives in `cloud/src/`.)
