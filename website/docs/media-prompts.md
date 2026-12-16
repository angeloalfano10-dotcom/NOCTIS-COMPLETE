# NOCTIS render and video prompts (Blender)

Hand each block to an AI that writes Blender (bpy) scripts. Always paste the **Master brief** first, then one **Shot**. Every shot says which slot on the site it fills.

## Master brief (paste before every shot)

> You are writing a Blender 4.x Python script (bpy) that builds and renders a premium product shot of NOCTIS, a smart bedside alarm clock. Import `public/models/noctis.glb` (it has meshes named `housing_front`, `housing_rear`, `bezel`, `glass`, `speaker`, `usb_port`, `screen`). Do not remodel it. Re-material it as below. Render with Cycles, 128 to 256 samples with OpenImageDenoise, filmic or AgX view transform, 16-bit PNG frames. The script must be runnable headless with `blender -b -P script.py` and must write frames to `./out/<shot-name>/frame_####.png`.
>
> **The product.** A small square object, 90 mm wide, 85 mm deep, 91 mm tall. The front is a square 4-inch glossy black screen under glass, inside a thin bezel. The body is a slightly wedge-shaped shell that leans back; a column of small round speaker holes runs down the right side. A USB-C port sits low on the back. It is 3D-printed from recycled plastic: matte, a very fine speckle of lighter and darker flecks, faint horizontal print lines on the side faces. It is not glossy plastic, not metal, not wood.
>
> **Screen.** Use the images in `public/os/` as the emissive screen texture (`face.webp` is the default: two soft white oval eyes on black). Screen brightness is calm, never blown out. Eyes have a faint glow. Screen texture sits flush under the glass with a subtle reflection.
>
> **Finishes (base colour, speckle on top).** Sand `#c9c1ae`, Clay `#b0634a`, Moss `#67724f`, Charcoal `#33312f`, Stone `#908d87`, Bone `#e3ddd0`. Roughness 0.55 to 0.7. Add a procedural noise speckle (two or three flecks per mm, 6 to 10 percent lighter or darker than base).
>
> **Look (Apple Pro product-page style, dark).** Clean, quiet, expensive. Pure black seamless studio by default (background exactly `#000000`, no visible floor line), a faint soft reflection or contact shadow only, a large soft key light from top-left, a thin cool-white rim light on both edges so the silhouette separates from the black, and a very soft overhead fill so the speckled shell reads. The website is black, so renders must sit on true black with no grey haze. No lens flare, no bloom, no film grain, no text, no logos, no hands unless the shot says so, no props. Shallow depth of field only when the shot says so. Product is always in focus and never clipped by the frame.
>
> **Camera.** 85 mm equivalent lens unless stated, product centred, plenty of empty space around it for text on the web page. Render at the aspect ratio given in the shot.
>
> **Animation.** All motion uses ease-in-out (slow in, slow out). Frame rate 60. No bounce, no overshoot, no shake.
>
> **Output.** Also render a version with a transparent background (Film > Transparent, PNG with alpha) when the shot says "alpha".

## Delivery format for the website

| Slot | Deliver as | Notes |
| --- | --- | --- |
| Looping or one-shot video | `.mp4` (H.264) and `.webm` (VP9), plus a `.jpg` poster | Muted, no audio track. Under 3 MB each for cards, under 6 MB for the hero. |
| Scroll-scrubbed sequence | Numbered `.webp` frames, 1440 px wide, 90 to 150 frames | Keep each under 80 KB. |
| Stills | `.webp`, 2400 px wide, plus `.png` with alpha where noted | |

ffmpeg recipes:

```bash
# frames to mp4 (web)
ffmpeg -framerate 60 -i out/shot/frame_%04d.png -c:v libx264 -crf 22 -preset slow -pix_fmt yuv420p -movflags +faststart -an shot.mp4
# frames to webm
ffmpeg -framerate 60 -i out/shot/frame_%04d.png -c:v libvpx-vp9 -crf 34 -b:v 0 -an shot.webm
# frames to scroll sequence (every 2nd frame, 1440 wide, webp)
ffmpeg -i out/shot/frame_%04d.png -vf "select='not(mod(n,2))',scale=1440:-1" -vsync 0 -c:v libwebp -quality 78 seq/f_%03d.webp
```

---

## Shot list

### 1. Hero: the slow turn
Slot: `.hero-media` (home page, top). Replaces the live 3D when ready.
Aspect 16:10, 6 s seamless loop, 60 fps. Sand finish, `face.webp` on screen.

> The product floats on pure black. The camera is fixed at eye level, slightly above, 85 mm. The product turns slowly from 25 degrees right of centre to 25 degrees left and back (a gentle pendulum of 50 degrees, ease-in-out, exactly 6 seconds, so the last frame equals the first). Halfway through the screen cross-fades from `face.webp` to `clock.webp` and back by the end. A soft contact shadow follows. Nothing else moves.

Also render: 1 still at the first frame, alpha PNG, 2400 px.

### 2. Pull-back: eyes to object (scroll-scrubbed)
Slot: `#face` (the section that scrubs as you scroll). Deliver as a frame sequence.
Aspect 16:9, 120 frames, black background.

> Start with an extreme macro of the screen: the two white eyes fill the whole frame on black, with a faint glow and the first hint of the glass reflection. Pull the camera back along a straight line (dolly out, ease-in-out). As it pulls back the black bezel appears, then the rim light catches the speckled shell, then the whole product. The background stays pure black throughout, so the screen and the room are one darkness until the shell's edges appear. End on the product centred at 55 percent of frame height, a 20 degree turn to the right, resting on a soft shadow. 120 frames, ease-in-out over the full move.

### 3. Highlight: it wakes you with light first
Slot: gallery card 2. Aspect 1068:600, 5 s, 60 fps, one-shot.

> Product centred on black, front-on with a 12 degree turn. The screen starts dark. Over 2 seconds it warms up: `night.webp` fades to `alarm.webp` (07:00, snooze and stop). A soft warm light (colour `#ffb36b`, low intensity) blooms on a barely visible dark surface in front of the product, as if the screen is lighting a table at night. Camera pushes in 6 percent very slowly. Hold the final 1.5 seconds still.

### 4. Highlight: hold to ask
Slot: gallery card 3. Aspect 1068:600, 5 s.

> A hand enters from the right, index finger rests on the top edge of the product (a calm, minimal hand: neutral skin tone, no jewellery, no nails painted). The screen switches from `face.webp` to `voice.webp`. The eyes glance toward the hand. Soft sound-wave rings (thin white lines, 30 percent opacity) pulse once from the speaker side. The hand lifts away at 3.5 s. Keep the hand soft and out of focus at the edges; the product is the sharp subject.

### 5. Highlight: it senses the room
Slot: gallery card 4. Aspect 1068:600, 5 s.

> Product on black with a very subtle 3D grid of tiny dots hovering around it, as if the room were being sensed (dots 1 px, 15 percent opacity, drifting very slowly). Four small ring markers fade in one after another around the product (temperature, humidity, light, sound), each a thin line circle with nothing written inside. The screen shows `room.webp` (21.8 degrees). No text outside the screen. Camera orbits 10 degrees over the shot.

### 6. Highlight: how you slept
Slot: gallery card 5. Aspect 1068:600, 5 s.

> Product front-on, centred, on black. The screen shows `sleep.webp` (7 h 20 estimate). Move the camera slowly along the right side of the product so the speaker holes and the print lines on the shell slide past in sharp detail, then settle front-on. Rack focus once, from the side holes to the screen. This is the quiet, close, craft shot.

### 7. Highlight: six colours
Slot: gallery card 6. Aspect 1068:600, 6 s.

> Six NOCTIS units in a row on black, all front-on with a 15 degree turn: Sand, Clay, Moss, Charcoal, Stone, Bone, left to right, evenly spaced, each with `face.webp`. They start spaced wide and the camera slowly dollies in. Each unit's eyes blink once, one after another from left to right, 0.25 s apart, at roughly 3 seconds. Soft shadows, nothing else.

### 8. Closer look: 360 turntable (scroll or drag)
Slot: `#look`. Frame sequence, 1:1, 120 frames, alpha.
Render one per finish: sand, clay, moss, charcoal, stone, bone (six sequences).

> A full 360 degree turn of the product around its vertical axis, constant angular velocity but with ease-in-out on the first and last 10 frames so a loop is seamless. Camera fixed at eye level, 5 degrees above, 85 mm. Alpha background. Screen shows `face.webp`. Include the back (USB-C visible) and both sides in sharp light. No shadow in the alpha version; render the shadow as a separate pass (`shadow.png`) so the web page can place it.

### 9. Morning chapter: the briefing
Slot: `#morning`, above the three screens. Aspect 16:9, 8 s.

> Product on black. The screen cycles through `greeting.webp`, `weather.webp`, `affirm.webp`, `next.webp` and `sleep.webp`, about 1.5 seconds each with a 0.3 s cross-fade. Between screens the camera makes a very small move (3 to 5 percent push or 4 degree orbit), never repeating the same move twice. The eyes always blink once at the moment the screen changes.

### 10. Privacy chapter: listening stays on the device
Slot: `#privacy`. Aspect 16:9, 6 s, black background.

> Product on pure black (`#000000`), lit only by a thin rim light from behind-left and the glow of its own screen (`face.webp`). The shell edges catch the rim light as a fine highlight line. Very slow dolly in, 4 percent. In the last second the eyes close slowly (a calm blink that holds for half a second) and then open. No particles, no text.

### 11. Closing: lineup still
Slot: `#join` (the closing section) and the Open Graph image. Stills.

> Six units in a row, front-on with a 12 degree turn, evenly spaced, on pure black, rim-lit, with faint reflections. Aspect 3:1 (for the section) and 1200:630 (for social sharing, with the units kept inside the central 70 percent). Also deliver a single hero still of the Sand unit at 2400 px, alpha.

### 12. Lifestyle (optional, if you want one human moment)
Slot: About page header. Aspect 16:9, still.

> A calm bedroom at dusk, seen over the edge of a bed: NOCTIS on a plain wooden bedside table with the eyes lit softly, a folded linen sheet in the foreground, a phone-sized empty charger dock on the far side of the room (the phone is not in the shot). Warm low light, shallow depth of field, the product sharp. No people, no brand marks, no clutter. Colour grade: soft, slightly warm, low contrast.

---

## How the files plug into the site

- Put videos in `public/video/` and posters in `public/video/` with the same name.
- A gallery card video: replace `<div class="g-media">...</div>` with
  `<div class="g-media"><video src="/video/alarm.mp4" poster="/video/alarm.jpg" muted playsinline preload="metadata"></video></div>`. The gallery advances when the video ends, and the progress dot follows its length.
- Scroll sequence and 360 sequences: tell me the folder and frame count and I will wire the canvas player (it replaces the live 3D in `#face` and `#look`).
- Hero: tell me when `hero.mp4` exists and I will swap it in with the poster for first paint.
