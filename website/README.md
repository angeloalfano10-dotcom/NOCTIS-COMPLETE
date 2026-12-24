# offhours.tech

The website for **offhours** and its first product, **NOCTIS**. Plain HTML, CSS and JavaScript. There is no build step.

| Page | File | What it is |
| --- | --- | --- |
| `/` | `public/index.html` | The story: NOCTIS hero, the problem, then how NOCTIS fixes it, driven by scroll. |
| `/preorder` | `public/preorder.html` | Reserve one to three clocks. Optional extras are per order, not per unit. No charge at submission. |
| `/about` | `public/about.html` | About offhours. |
| `/join` | `public/join.html` | The waitlist form. Link to this page from anywhere. |
| `/setup` | `public/setup.html` | Seven setup steps and basic troubleshooting. |
| `/details` | `public/details.html` | Specs and FAQ for sceptical readers (also carries FAQPage JSON-LD). Edit answers here and keep the JSON-LD in step. |
| `/privacy` | `public/privacy.html` | Privacy. Linked from the footer and the join form. |

## Deploy

Push to the repo connected to Vercel. `vercel.json` serves `public/` and runs `api/waitlist.js` and `api/preorder.js` as serverless functions. The environment needs `KV_REST_API_URL`, `KV_REST_API_TOKEN` and `ADMIN_KEY`, exactly as before. Open `/api/waitlist?key=ADMIN_KEY` to see signups, or add `&format=csv` to download them.

**Vercel does not publish every commit.** The project belongs to Nick's account. Commits by Nick, and commits written by Claude, go live. Commits by Angelo's and Ben's GitHub accounts have been answered with "Deployment was blocked", and offhours.tech then stays on the old version. What counts is the author of the newest commit on `main`, so after pushing, check the tick next to it. A squash, or a merge by one of the blocked accounts, is blocked too.

Preorder safety: sending the form again with the same email replaces the order but keeps up to 10 earlier versions (shown in the admin list). `hp_check` is a hidden field for bots; a filled one is refused, never reported as saved. Each internet address gets 40 tries a minute. `/support`, `/help` and `/contact` lead to the help part of `/setup`.

Waitlist signups receive a confirmation email through Resend when `RESEND_API_KEY` and `WAITLIST_FROM` are configured. The sender is `NOCTIS <hello@offhours.tech>`; replies reach the team's Gmail inbox through ImprovMX. Successful confirmation times are recorded separately in Redis. Repeat signups can request another email after a 60-second cooldown, and the confirmation screen offers a countdown and resend button. A delivery lock prevents concurrent duplicate sends. Unfinished attempts retain their idempotency identifier and colour, so an uncertain send can be retried safely. Email failures keep the signup saved and let the visitor retry from the form.

## Run it locally

```bash
node dev.mjs     # http://localhost:3010 (the waitlist API is faked: it always says "saved")
npm test         # waitlist API tests
```

## Where things live

```
public/css/noctis.css      the whole design system, one file for every page
public/js/site.js          shared: menu, eyes that follow the pointer, the footer that falls asleep
public/js/home.js          the home page: scroll position -> time of night, camera, light, clock screen
public/js/viewer.js        the clock you can turn on /preorder, /join and /setup
public/js/scene.js         BUILT FILE: the 3D scene (three.js bundled in). Edit scene-src/, not this
public/js/sound.js         the 8-second chime example (starts only on a button press)
public/models/noctis-v2.glb  the 3D clock, made from the real case STLs
public/img/v2/             stills shown before the 3D loads, or when it can't run
scene-src/                 source for the 3D scene. `npm i && npm run build` writes public/js/scene.js
scene-src/export_glb.py    Blender script that turns the case STLs into the model
```

Files from the previous design (css/site.css, css/home.css, css/preorder.css, video/, vendor/, os/, js/fx.js, js/common.js) are no longer used by any page.

## The design

The home page is one night with NOCTIS. It opens at 22:47, passes 03:12, the alarm rings at 07:00 with sunrise, and the day begins. The big clock behind the device, the sky, the lamp, the window light and the screen all follow the scroll position. Copy scrolls natively.

- Each moment is a `<section data-beat="...">` in `index.html`. Its camera, light, time and screen are one entry in `K` in `js/home.js` (`k` for desktop, `m` for phones).
- The clock's screens are drawn in `scene-src/screen.js`.
- Colours: night `#0b0a0c`, snow `#f5f2ec`, ink `#13151f`, morning `#e9eef8`, blue `#2d4ef5`, lamp `#ffb36b`.
- **Type: do not change the fonts.** Manrope for headings, Inter for reading.
- The 3D lowers its resolution by itself if it runs slowly, pauses off screen, and is skipped with data saver on or without WebGL.

## Notes

- With Reduce Motion on, nothing moves on its own; the home page still follows the scroll.
- Without JavaScript every page still reads top to bottom, with stills instead of 3D.
- SEO: every page has a unique title and description, canonical URL, Open Graph and Twitter cards with its own share image, and JSON-LD (Organization, WebSite, Product on `/`, FAQPage on `/details`, AboutPage, BreadcrumbList). Keep the FAQ JSON-LD in step with the answers on `/details`.
- `public/os/affirm.webp` ("You've got this.") is not on the official NOCTIS OS yet. Confirm it with the OS owner before launch.
- Sleep and snoring are always described as estimates, and NOCTIS as not a medical device.
- Listening is always "hold to ask": there is no wake word anywhere on the site (the privacy page used to say there was).
- Calendar examples use Google Calendar. Gmail examples show approval of a short note to a listed recipient. Do not claim inbox access. Voice questions send audio to an online service; sleep tracking uses only sound levels and counts of short noises. See `/privacy`.
- Price (decided 14 Dec 2026): €80 launch price, €100 regular price after launch. Never show €120 or €89, and never show €100 struck through as a "was" price until €100 has really been charged.
- Preorders: `/preorder` (`api/preorder.js`, `js/preorder.js`, `css/preorder.css`) saves a request only, no payment. Extras: offhours sticker pack €5, USB-C cable €5, up to 3 units per order. The price list lives in `api/preorder.js` (server total) and `js/preorder.js` (display): change both. See the list at `/api/preorder?key=ADMIN_KEY` (CSV with `&format=csv`). `/shop`, `/buy` and `/order` redirect there. `/join` stays as the "not ready yet" updates list.
- Honesty rules: the voice assistant uses an online voice service, so never say audio stays on or is processed on the device. No offline-alarm claim until tested. No temperature, humidity or light sensors in the base version. Room sound indicates quiet time, not hours asleep or sleep stages. Missing readings do not count as quiet time. The case is white marble-effect filament printed by the team; never say "recycled" or wood. No cable or plug in the box (box + paper shred) unless the €5 cable is added.

## Team photos (About page)

There is no team section yet. When names, roles and portraits (4:5, same light and background) are ready, add it where the `Team:` comment is in `public/about.html`. Get consent from everyone pictured, and from a parent or guardian for anyone under 18.
