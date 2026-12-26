# NOCTIS bridge on Cloudflare

The same jobs as `server/noctis_bridge.py`, running on Cloudflare Workers' free plan instead of a PC:

- **AI tools** for NOCTIS's assistant on xiaozhi.me (an outbound WebSocket to the agent's MCP endpoint):
  calendar, email, voice, phone linking, owner settings.
- **Google Calendar and Gmail** through Composio's REST API, and the board's "Up next" feed.
- **The offhours app**: linking, settings, people, accounts, alarm sync and nights with NOCTIS (bedside.py).
- **Its own copy of the ntfy.sh relay** (`src/relay.js`): the same URLs and message format. The app and the board
  only change the address they use (`https://ntfy.sh/` -> this Worker). All messages stay sealed (AES-GCM) as before.

Everything runs in one Durable Object. A cron trigger wakes it every minute; an alarm every 30 s keeps the agent line
open and refreshes the feed.

## Files
| File | What |
|---|---|
| `src/index.js` | the Worker and the `Bridge` Durable Object |
| `src/relay.js` | the ntfy.sh stand-in |
| `src/crypto.js` | ECDH P-256 / HKDF / AES-GCM, byte-compatible with the Python bridge and the apps |
| `src/beds.js` | one private line per clock |
| `src/net.js` | who is asking, and wrong-password limits |
| `src/fleet.js`, `src/console.js`, `src/release-page.js` | software updates and the control center |
| `src/time.js` | wall-clock time in the board's zone |
| `src/composio.js` | Composio REST calls |
| `src/tools.js` | the MCP tool list, voices, personality texts |
| `test/crypto.test.mjs` | `node test/crypto.test.mjs`: crypto against `companion/ios/test-vectors.json`, time zones |
| `test/many-clocks.test.mjs`, `test/safeguards.test.mjs` | several clocks at once; slow, broken, restarted or asked twice |
| `test/e2e.py` | a pretend phone and NOCTIS against a running bridge |

## Run and deploy
```
npm install
npx wrangler dev            # local, with .dev.vars (NO_AGENT=1 keeps it off the real agent)
npx wrangler deploy
```
Secrets (never in git; `.secrets/` and `.dev.vars` are ignored): `COMPOSIO_API_KEY`, `XIAOZHI_CONSOLE_TOKEN`,
`COMPOSIO_AUTH_CONFIG_GOOGLECALENDAR`, `COMPOSIO_AUTH_CONFIG_GMAIL`, `BOARDS_JSON`, `ADMIN_TOKEN`, and once
`SEED_APP_STATE` / `SEED_BEDSIDE` (the PC bridge's links and alarm owner).

## Admin (Authorization: Bearer ADMIN_TOKEN)
- `GET /admin/status`: agent line, links (and which is the alarm owner), NOCTIS's last answer, recent log
- `GET /admin/backup`: redacted disaster-recovery snapshot (boards, link metadata, owner counts, no secrets)
- `POST /admin/owner {"id": "..."}` (or legacy unique `{"linked": "2026-12-13T12:50:11"}`): make that phone link the alarm owner
- `POST /admin/code {"board": "..."}`: a phone link code without asking NOCTIS (the first board when none is named)
- `POST /admin/import {"app_state": ..., "bedside": ...}`: schema-validated state import
- `POST /admin/restart`: abort/reload the DO to pick up newly deployed code

## More than one clock
Every clock has its own line, owner phone, settings, calendar and email. A phone reaches only the clock it was linked to
(`test/many-clocks.test.mjs` runs ten side by side). To add a clock:
1. `BOARDS_JSON`: its `name`, its own `user_id` (this is whose calendar and Gmail it uses, never share one), `agent_id`,
   `mcp_endpoint`, `mac`, `timezone`. A Cloudflare secret holds 5 KB, so continue in `BOARDS_JSON_2` and `BOARDS_JSON_3`.
2. `NOCTIS_FLEET`: the same `name`, plus the `topic` and 64-character `key` that are stored in that clock. The first clock
   is `SEED_BEDSIDE` and is not repeated here. Two clocks with the same topic or key are refused.
3. Restart the bridge, make a link code with `POST /admin/code {"board": "<name>"}` (or ask the clock), and link the phone.
   The newest phone linked is the owner; phones linked before stay linked for alarms and nights.

`GET /admin/status` lists the clocks under `clocks` and says in the log when two boards share a `user_id`.

## How much the free plan holds (limits checked 24 Dec 2026)
- 100,000 requests a day for the whole service, then everything online stops until 00:00 UTC (alarms still ring, they live
  on the clock). An idle clock looks for messages every 15 s: about 5,800 a day, more while someone uses it. **Ten clocks
  are about 60,000 to 70,000**, an estimate from the firmware's timing, not measured. It fits with little to spare, and
  anyone on the internet can use up the rest. Move to the paid plan before clocks go to customers.
- 13,000 GB-s a day of object time: one object kept awake all day is about 10,800, however many clocks it serves. One
  object per clock would not fit on the free plan, so keep them together until the paid plan.
- 100,000 stored rows a day; past it the object can't start. Wrong passwords are counted in memory for that reason.

## Before a deploy
- The calendar goes to each clock sealed with its own key, on an address made with that key. A clock with firmware from
  before 21 Dec 2026 can't read it: update the clock first, or its calendar page stays empty until it is updated.
- Set `STORAGE_ENCRYPTION_KEY` (back it up: without it the stored links and sign-ins can't be opened) and a
  `CONSOLE_TOKEN` of its own. Without that one the release token also opens the control center.
- After `npx wrangler deploy`: `POST /admin/restart`, then `GET /health` and `/admin/status`. To go back: `npx wrangler rollback`.
- Updates must be signed. The public key is in `src/fleet.js` and must match the one in the firmware.

## How fast a phone is answered

A clock looks for commands every 15 s when idle. So while it is there, a phone is shown the last answer at once and a new read runs behind it; if the alarms changed, the phone is told. While a phone is in use the clock also gets a read every 20 s, which keeps one request of its own open, so a change arrives at once. The first change right after a quiet spell can still wait up to 15 s. Without a clock, or after a refused save, the phone waits for a real read.

## Time zones
The clock keeps the time of the place its internet connection is in, and signs it on every request. The bridge learns
that offset and uses it for alarms, calendar times and the assistant; `timezone` in `BOARDS_JSON` only counts until the
clock has been heard.

## Emails
`email.send` takes two calls: the first only writes the note down, the second (after the owner's yes) sends exactly that
note, once. The server refuses a yes that comes sooner than 4 s or later than 5 minutes, and more than 30 emails a day.
It can't hear the yes itself: that would need a tap on the clock or the phone.
