# NOCTIS 3D model

The 3D model of NOCTIS that the iPhone app designs use. It is built in code, so it can change its face
(open, happy, asleep, sad, listening and more) and be turned around in the app.

It is a stand-in until the final CAD model is exported. It was matched by eye to the Blender renders from 16 December 2026:
`previews/model-vs-renders.png` shows the renders and the model side by side.

## Files

| File | What it is |
| --- | --- |
| `files/NOCTIS.glb` | Eyes open. Opens in Windows 3D Viewer, Blender, or any glTF viewer. |
| `files/NOCTIS-happy.glb` | Happy eyes (upside-down arcs, as in the NOCTIS OS). |
| `files/NOCTIS-asleep.glb` | Closed eyes. |
| `files/NOCTIS.usdz` | Eyes open, for iPhone and Mac (AR Quick Look). Not yet opened on an Apple device. |
| `previews/` | Comparison with the renders, and the faces used in the app designs. |
| `source/model.html` | The model itself (three.js). |
| `source/render.js` | Renders pictures of the model. |
| `source/export.js` | Writes the `.glb` and `.usdz` files. |

## Size and shape

- Real size: about 8.5 cm wide, 9 cm tall and 8.6 cm deep. Units in the files are metres; the base sits at height 0.
- The front block is about 3.9 cm deep and leans back about 12°, with a flat base. Behind it, a narrower rear (7.7 cm wide)
  slopes straight down to a back face about 5.8 cm tall.
- Screen: black gloss with a thin dark edge. Eyes: white ovals, 13% of the screen width, 1.45 times as tall as wide.
- Details: 9 side vents near the back of the front block, two small slots near the front, a mic hole on top,
  a 12 × 10 speaker grid on the back and the round USB-C socket at its lower corner.
- Finish: speckled white plastic, drawn as a texture (no bump in the exported files).

## Making new pictures or files

Needs Node.js with `three` (0.17x or newer) installed next to `model.html`, and Playwright.

```
cd design/3d-model/source
npm install three playwright
python3 -m http.server 8765 &
node render.js '[["a=-0.6&eyes=happy","happy-view"]]'   # writes happy-view.png
node export.js                                            # writes the .glb and .usdz files
```

Page options for `model.html`: `a` turn (radians), `p` tilt, `eyes` (open, happy, closed, surprised, sad, sleepy, look),
`tint` eye colour (for example `bcc8ff` while listening), `dx`/`dy` where the eyes look, `z` zoom, `bg` background colour,
`floor=1` for a shadow on the floor, `front` how far the front leans back (default 0.21).
