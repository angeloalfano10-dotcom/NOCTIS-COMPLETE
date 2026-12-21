# offhours XP (HQ v2)

**Goal:** the team's one place to move NOCTIS forward. Teammates open it, click their name, and see what to do next.

## Flow
Boot screen -> "Click your name" (8 people from the company report) -> XP desktop, "My Jobs" already open.

## Apps
My Jobs, Team Jobs, Road to Launch, Orders, Money, Files, Notice Board, About NOCTIS, Help,
Recycle Bin, My Computer, Paint, Minesweeper, Calculator, Display. Plain words everywhere.

## Decisions
- No logins (requested). Anyone with the link can read and edit. Safety nets: Recycle Bin, daily backup, activity list.
- Vanilla JS, no build step. One API: `GET /api/state`, `POST /api/action`.
- Old data (`hq/db.json`) is read once and converted; it is never modified. Passwords are not copied.
- Preview deployments use their own data file, so testing cannot touch the live one.
- Free Blob limits: server caches reads for 30s, browser checks once a minute while in use.
- No live chat: every message is a storage write and the free limit is small.

## Alternatives not taken
- Keep the old code and reskin it: keeps the complexity the team struggles with.
- React/Next: adds a build step for no user-visible gain.

## Artwork and sounds (public/assets)
These are Microsoft's Windows XP files, added at the owner's request. Microsoft holds the rights:
keep this as an internal team tool and do not reuse them in marketing or on the public website.
- Icons and Minesweeper tiles: github.com/ShizukuIchi/winXP
- Wallpaper, account pictures, sounds: archive.org (windows-xp-bliss-wallpaper, WindowsXPUserAccountPictures, windowsxpstartup_201910)
- Control styling: XP.css (MIT)
