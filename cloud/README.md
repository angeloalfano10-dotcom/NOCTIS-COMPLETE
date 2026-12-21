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
| `src/time.js` | wall-clock time in the board's zone |
| `src/composio.js` | Composio REST calls |
| `src/tools.js` | the MCP tool list, voices, personality texts |
| `test/crypto.test.mjs` | `node test/crypto.test.mjs`: crypto against `companion/ios/test-vectors.json`, time zones |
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
- `POST /admin/code`: a phone link code without asking NOCTIS
- `POST /admin/import {"app_state": ..., "bedside": ...}`: schema-validated state import
- `POST /admin/restart`: abort/reload the DO to pick up newly deployed code

## Scaling, Sharding & Disaster Recovery
The Worker currently runs in one Durable Object (`"noctis"`), comfortable up to ~80–100 active units on the free plan.
Before scaling past that, shard `env.BRIDGE` by board/tenant ID (`idFromName(board.name)`), configure
`STORAGE_ENCRYPTION_KEY` for AES-256-GCM envelope encryption at rest, and schedule periodic `GET /admin/backup` exports.

## Free-plan budget (checked 13 Dec 2026)
100,000 requests/day (NOCTIS polling every 4 s is ~21,600), 13,000 GB-s/day of Durable Object time (one object kept
in memory all day by the agent line is ~10,800). Past a limit things fail until 00:00 UTC; nothing is charged.
