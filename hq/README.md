# offhours HQ — NOCTIS Control Center (JARVIS × Windows XP)

Internal centralized progress board, hardware Batch 1 tracker, launch gate, decision log, and searchable project database for the **offhours** team. Kept completely separate from the public `website/` (`offhours.tech`) so internal numbers (€52 COGS, team notes, buyer reservations) stay private.

## Quick start

```bash
cd hq
npm start
```

Open **http://localhost:3040** in your browser.

On first boot, `server.mjs`:
1. Creates `hq/data/db.json` (gitignored) seeded with real NOCTIS tasks, milestones, specs, Batch 1 units (`#01`–`#10`), launch gate, decisions, and doc index.
2. Creates a random team **invite code** saved to `hq/data/invite.txt` (gitignored) and printed in the terminal.
3. Lets the **first teammate** register directly with **Name + Password + Invite Code** (first account becomes Admin). After that, share the invite code (visible inside **Team & Decisions**) with the rest of the team.

### Optional environment variables
- `PORT` (default `3040`)
- `HOST` (default `127.0.0.1` — set `0.0.0.0` when hosting on a LAN or cloud server)
- `HQ_INVITE_CODE` (override auto-generated invite code)
- `HQ_DATA_DIR` (custom persistent volume path for `db.json` and `sessions.json`)
- `HQ_COOKIE_SECURE=1` (enable when running behind HTTPS in production)

## Security & repo hygiene
- Zero npm dependencies (Node 20+ built-ins only).
- Passwords hashed with `crypto.scryptSync` + per-user random salt and verified with `crypto.timingSafeEqual`.
- Sessions use HttpOnly `SameSite=Lax` random tokens stored server-side.
- `hq/data/` is gitignored so no passwords, sessions, invite codes, or buyer data are ever committed to GitHub.
- Do **not** deploy `hq/` publicly without HTTPS (`HQ_COOKIE_SECURE=1`) and a strong `HQ_INVITE_CODE`.

## Tests

```bash
npm test
```

## Keyboard shortcuts
- `Ctrl+K` — Open JARVIS Command Search
- `Esc` — Close modal / Start Menu
