# offhours.tech

The website for **offhours** and its first product, **NOCTIS**. Plain HTML, CSS and JavaScript. There is no build step.

| Page | File | What it is |
| --- | --- | --- |
| `/` | `public/index.html` | The story: NOCTIS hero, the problem, then how NOCTIS fixes it, driven by scroll. |
| `/about` | `public/about.html` | About offhours. |
| `/join` | `public/join.html` | The waitlist form. Link to this page from anywhere. |
| `/details` | `public/details.html` | Specs and FAQ for sceptical readers (also carries FAQPage JSON-LD). Edit answers here and keep the JSON-LD in step. |
| `/privacy` | `public/privacy.html` | Privacy. Linked from the footer and the join form. |

## Deploy

> **Split-repo deployment note (external action required):** Vercel currently deploys from the standalone `Nickx777/offhours-website` repository until the Vercel project's **Root Directory** setting is switched to `website` in this monorepo. Keep both in sync (or update Vercel Root Directory to `website` and configure the environment variables below).

Push to the repo connected to Vercel. `vercel.json` serves `public/` and runs `api/waitlist.js` and `api/preorder.js` as serverless functions (`maxDuration: 10`). Required environment variables: `KV_REST_API_URL`, `KV_REST_API_TOKEN`, and `ADMIN_KEY`. Optional: `RESEND_API_KEY`, `WAITLIST_FROM`, and `TURNSTILE_SECRET_KEY`. Admin endpoints require header authentication (`Authorization: Bearer <ADMIN_KEY>` or `X-Admin-Key: <ADMIN_KEY>`); query-string `?key=` is rejected:

```bash
curl -H "Authorization: Bearer $ADMIN_KEY" "https://www.offhours.tech/api/waitlist?format=csv"
curl -H "Authorization: Bearer $ADMIN_KEY" "https://www.offhours.tech/api/preorder?format=csv"
```

Waitlist signups receive a confirmation email through Resend when `RESEND_API_KEY` and `WAITLIST_FROM` are configured. The sender is `NOCTIS <hello@offhours.tech>`; replies reach the team's Gmail inbox through ImprovMX. Successful confirmation times are recorded separately in Redis. Repeat signups can request another email after a 60-second cooldown, and the confirmation screen offers a countdown and resend button. A delivery lock prevents concurrent duplicate sends. Unfinished attempts retain their idempotency identifier and colour, so an uncertain send can be retried safely. Email failures keep the signup saved and let the visitor retry from the form.

## Run it locally

```bash
node dev.mjs     # http://localhost:3010 (the waitlist API is faked: it always says "saved")
npm test         # waitlist API tests
```

## Where things live

```
public/index.html          the home page: the story, one section per beat
public/js/boot.js          runs before first paint: marks the page as scripted, decides whether the opening plays
public/js/home.js          every moving part of the home page: scroll scenes, films, the night, the alarm, the 3D device, the dock
public/js/fx.js            shared by every page: the clock, the eyes, the pointer label, magnetic buttons, count-up numbers
public/js/sound.js         the progressive alarm you can hear, made with Web Audio (loaded on the first press)
public/js/common.js        inner pages: the shared effects and scroll reveals
public/js/nav.js           the global nav's full-screen menu on phones (used by every page)
public/js/waitlist.js      the waitlist form logic, shared by the home page and /join
public/js/join.js          the /join form
public/css/site.css        shared styles: tokens, type, chrome, inner pages, responsive rules
public/css/home.css        the home page
public/video/*.mp4|webp    the films and their posters
public/vendor/noctis-scene.js, models/noctis.glb    the 3D device (home page, "The object"; see "The 3D device")
public/os/*.webp           NOCTIS OS screens: not shown anywhere (see below)
public/fonts/              Manrope and Inter, latin subsets
public/img/noctis_*.webp   transparent device cut-outs, 600 and 900 px (no-WebGL fallback, specs, /join, /about)
public/og/*.jpg            share images, one per page (1200 × 630)
api/waitlist.js            waitlist endpoint (Upstash Redis)
```

## The design system

One night with NOCTIS, from blue hour to sunrise. NOCTIS is presented in plain words: "an alarm clock that wakes you up gently and talks to you". It wakes you gradually with soft sound and vibration (never light), then tells you your day; keeping the phone out of the bedroom is only a bonus line.

- **Canvas:** a warm night `#0b0a0c`, cream type `#f5f2ec`, hairlines at about 11% cream, and a little film grain over everything (`body::after` in `site.css`). Behind the home page a fixed sky (`.sky`) turns from blue hour at the top to sunrise by the end, driven by `--day` from `public/js/home.js`; the hairline under the nav fills with the same sunrise.
- **Colour:** amber `#ffb36b` is the offhours colour (links, icons). The only gradient runs from blue hour into sunrise (`--sun-g`, the `.sun` class on text). No pink, no purple.
- **Type: do not change the fonts.** They are the original pairing: Manrope (the offhours wordmark face) for headlines, SF Pro on Apple devices and Inter everywhere else for reading. No serifs and no italics. A serif accent and a rounded face (Nunito) were both tried and rejected. Small labels (`.tag`) are sentence case with a short rule in front, never spaced capitals.
- **The eyes:** the offhours signature is NOCTIS's two eyes (`.eyes` in `site.css`, driven by `js/fx.js`). They open the site (the opening), sit beside the time in the hero, watch the pointer from the footer and fall asleep when it stops, look around on the 404, and smile when a waitlist place is saved. The colon of every clock (`.colon`) is the same two eyes, blinking.
- **The time:** the nav shows the visitor's own time, and the hero and footer say it the way NOCTIS would, in one sentence ("It's 23:41. Time to put the phone down."). The lines are in `js/fx.js` (`NOW`).
- **Films:** the hero closes into a framed window as you leave it; the sequence and the silhouette open to full bleed once they pin and close again as they let go (`--k` in `public/css/home.css`).
- **Actions:** one cream filled pill per view (`.btn`, with a soft sheen on hover; `data-magnet` makes it lean toward the pointer); everything else is a link with a chevron. Anything with `data-cursor="Open"` gets a small label that follows the pointer.
- **Motion:** all hand-written, no libraries beyond Lenis smooth scrolling (the CSP allows only same-origin scripts). Headlines rise line by line out of a mask, paragraphs light up a word at a time as you scroll (`data-scrub`), films grow into place as they arrive and dim as they leave (`data-grow`), tiles are unveiled from the bottom, pages cross-fade into one another (`@view-transition`). With Reduce Motion on, all of it rests in its finished state.
- **No NOCTIS OS screens on the site.** The UI is not final, so `public/os/*.webp` are not shown anywhere. The 3D device draws its own face (two eyes) and loads no OS image. Note that some films still show the device screen (see Media).
- **Product:** NOCTIS launches in one colour: white, with a marble look (pictures use `img/noctis_bone-*.webp`, the closest render). The site doesn't mention other colours. The waitlist sends `finish: "undecided"`, so the confirmation email has no colour line.

`public/css/site.css` holds the shared system for every page; `public/css/home.css` holds the home page.

## The home page, top to bottom

| Section | What moves | Film |
| --- | --- | --- |
| Opening `.intro` | First visit of a session only: two eyes open and blink, then the curtain lifts onto the hero. CSS only, about 1.3 s; `js/boot.js` skips it on a return visit, with a `#section` in the address, and with `?still` | – |
| Hero `#top` | The film plays sunset → night → morning on a loop; NOCTIS says the visitor's time; the words rise in; the copy lifts away on scroll | `video/hero.mp4` (phones: `hero-720.mp4`) |
| Why `#why` | The problem in one paragraph that lights up a word at a time, then three survey numbers that count up | – |
| Sequence `#statement` | "No screen to unlock.", "No app to open.", "It just answers." appear one at a time over the film (scroll-driven, three steps) | `video/morning.mp4` |
| Beyond answers `#does` | "Say it. It's done." Three things you can say (add a plan, change one, send a note). Each plays through on a stage: the words arrive as they are spoken, the eyes look away while NOCTIS thinks, the calendar or the email changes, and it replies in one sentence. The cards are an illustration made for the page, not NOCTIS OS screens, and the section says so | – |
| Bento `#features` | Tiles fade up. Each tile opens into a full-screen page: the same tile element grows to the viewport (the film never stops or reloads), with its own address (`#morning`, `#voice`, `#room`, `#sleep`). Back, Esc or × closes it | `weather`, `voice`, `room`, `sleep` |
| Silhouette `#face` | Scroll scrubs the silhouette turning toward you until its eyes light; "A face, not a feed." | `video/face.mp4` (every frame a keyframe, so scrubbing is instant) |
| The object `#object` | By default: the render of NOCTIS on the nightstand as the room comes up to light, in a framed window, then five numbered notes (screen, size, material, speaker, cable). On a desktop that can draw it smoothly the section pins instead and the real device stands in it, live: it turns front → side → back as you scroll, its eyes follow the pointer, a drag or the arrow keys turn it, a click makes it smile. See "The 3D device" | `video/light.mp4` (with Reduce Motion it rests on `light-still.webp`) |
| Alarm `#alarm` | The progressive alarm as a timeline: a playhead walks through three runs of bars and the card warms as it goes. **Hear it build** plays the same build-up out loud, in the chosen mood, and vibrates on phones that can. The sounds are synthesised in the browser (`js/sound.js`), labelled as a sketch, not the final NOCTIS sounds. The theme names (Sunrise, Forest, Ocean, Piano) are placeholders | – |
| One night `#nights` | Three moments (22:30, 03:00, 07:00) that play through on their own; a big clock rolls its digits from one to the next. The times are examples | `winddown`, `overnight`, `morning` |
| Privacy `#privacy` | The promise lights up a word at a time as you scroll; three numbered rows, each with a line of sunrise that draws across on hover | – |
| Preorder call `#join` | Blue hour turns to sunrise behind "Reserve yours." as you arrive; buttons to `/preorder` and the updates list | – |
| Footer | The eyes watch the pointer and fall asleep after seven still seconds; a goodbye line for the visitor's hour | – |

On phones a dock with the waitlist button follows you from the hero until the form is on screen.

The inner pages have one nav (the product sub-nav on `/details` and `/join` was removed). The page column (`--page` in `site.css`) is 1180 px and grows to 1520 px on large monitors.

### The 3D device

The live device lagged in an earlier version of the site, which is why the renders exist. It is back only under these conditions, and the render is always the fallback:

- **Desktop only:** a mouse or trackpad, a window at least 960 px wide, WebGL, and Reduce Motion off. Phones and tablets never fetch it.
- **Few pixels:** the canvas is a small square (about 580 px), drawn at 1.5× at most, not the whole screen. That is roughly a sixth of the pixels the old full-screen canvas drew.
- **Loaded late:** `public/vendor/noctis-scene.js` (three.js and the scene, about 600 KB) and `public/models/noctis.glb` are fetched only as the section comes near.
- **Watched:** while it is on screen the script measures frame times. If they average over 26 ms (under about 40 frames a second) it first drops to 1× pixels; if that is not enough it removes the device and the render takes its place, for the rest of the session (`oh.no3d` in sessionStorage).

To switch it off for everyone, set `can` to `false` in the object block of `js/home.js`; nothing else needs to change. The scroll poses are `KEYS` in the same block: `[scroll progress, yaw, pitch, size]`. The bundle has no source in this repo; it was patched by hand so the screen draws live eyes instead of an OS image (search it for `face(e)`), and to add `stage.mood(squint, shut)`.

## Media

Films live in `public/video/`, each an H.264 mp4 with no audio plus a `.webp` poster. They came from the team's renders:

| File | Source render |
| --- | --- |
| `hero.mp4`, `hero-720.mp4` | `Hero shot for website.mp4`, played forwards then reversed |
| `weather.mp4` | `exports 12` |
| `voice.mp4` | `exports 2` |
| `room.mp4` | `exports 3` |
| `sleep.mp4` | `exports 4` |
| `face.mp4` | `exports 7`, the silhouette (all-intra) |
| `light.mp4`, `light-still.webp` | `exports 11` (the still is its frame at 7.2 s) |
| `winddown.mp4` | `exports 10` |
| `overnight.mp4` | `exports 1` |
| `morning.mp4` | `exports 13` |
| `companion.mp4` | `exports 15` |

To re-encode: `ffmpeg -i in.mp4 -vf scale=1280:-2 -c:v libx264 -pix_fmt yuv420p -preset slow -crf 25 -movflags +faststart -an out.mp4`. For a scrubbed film add `-g 1`. Keep each film under ~3 MB.

## Bento pages

Each `<article class="tile">` in `public/index.html` carries its own page: `.tile-more` (lead, three points, a CTA) is folded away in the tile and revealed when it opens. To add a tile, copy one, give it a unique `data-slug` and add its `t-` grid class. The open/close logic is the bento block in `public/js/home.js`; timing lives in `--tr` / `--te` on `.tile` (keep `T` in the JS equal to `--tr`).

## Notes

- With Reduce Motion on, films rest on their posters and nothing moves on its own; the scroll scenes still follow the scroll, there is no opening, and the 3D device and the alarm sound are not offered. Add `?still` to a URL for the calm page with no motion.
- Without JavaScript the page still reads top to bottom: the opening is CSS only and lifts by itself, and the time lines fall back to plain text.
- The page-load animations (`.load`, and `[data-reveal]` inside `.page-hero`) are pure CSS. Do not gate them on the `js` class: content that waits for the script shows, vanishes, then fades in.
- SEO: every page has a unique title and description, canonical URL, Open Graph and Twitter cards with its own share image, and JSON-LD (Organization, WebSite, Product on `/`, FAQPage on `/details`, AboutPage, BreadcrumbList). Keep the FAQ JSON-LD in step with the answers on `/details`.
- `public/os/affirm.webp` ("You've got this.") is not on the official NOCTIS OS yet. Confirm it with the OS owner before launch.
- Sleep and snoring are always described as estimates, and NOCTIS as not a medical device.
- Listening is always "hold to ask": there is no wake word anywhere on the site (the privacy page used to say there was).
- Voice actions (adding or changing calendar events, sending a short email) are described on the home page, in the spec table and in the FAQ, always as in development. The names and events in the examples are made up. Not yet said anywhere: which email services it works with, and how calendar and email access is granted or revoked; `/privacy` should cover that before launch.
- Price (decided 14 Dec 2026): €80 launch price, €100 regular price after launch. Never show €120 or €89, and never show €100 struck through as a "was" price until €100 has really been charged.
- Preorders: `/preorder` (`api/preorder.js`, `js/preorder.js`, `css/preorder.css`) saves a request only, no payment. Extras: offhours sticker pack €5, USB-C cable €5, up to 3 units per order. The price list lives in `api/preorder.js` (server total) and `js/preorder.js` (display): change both. See the list at `/api/preorder?key=ADMIN_KEY` (CSV with `&format=csv`). `/shop`, `/buy` and `/order` redirect there. `/join` stays as the "not ready yet" updates list.
- Honesty rules: the voice assistant uses an online voice service, so never say audio stays on or is processed on the device. No offline-alarm claim until tested. No temperature, humidity or light sensors in the base version. Sleep is an estimate from the sound in the room, never medical. The case is white marble-effect filament printed by the team; never say "recycled" or wood. No cable or plug in the box (box + paper shred) unless the €5 cable is added.
- Pictures that still show the old prototype (grey, coloured or wooden case, or the sensor screen): the films in `video/` and the `img/noctis_*` renders other than `bone`. The `bone` render is the closest to the white case and is the one used on every page. Not decided yet, so not promised on the site: warranty, returns, delivery date, behaviour during a power cut, a microphone off switch.

## Team photos (About page, "The team")

The section is hidden (`hidden` on `<section id="team">` in `public/about.html`) until there are portraits. To show it, remove `hidden`, then for each person:

1. Portrait, 4:5, shot head and shoulders in the same place, same light and same plain background for everyone.
2. Save as `public/img/team/<first-name>.webp` at 640 × 800 (quality about 82).
3. Uncomment and copy the `<figure class="member">` template in `public/about.html` with their name and role, and remove the "portraits are on their way" line.
4. Get consent from everyone pictured, and from a parent or guardian for anyone under 18.
