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

## Production Enclosure Engineering & Validation Checklist

This three.js model is a **visual stand-in only** — it is NOT a manufacturing-ready CAD file. Before scaling beyond Batch 1 (10 units), complete and archive the following:

1. **CAD Tolerance Checklist:**
   - Screen bezel pocket clearance: `+0.20 mm` to `+0.30 mm` per side (account for FDM XY elephant foot & marble PLA shrinkage).
   - USB-C cutout clearance: minimum `+0.50 mm` radial around moulded plug shroud (test 3 different cables).
   - Snap-fit / screw-boss tolerances: document nominal interference, thread insert pull-out force, and fastener torque if switching from snaps to M2/M2.5 brass heat-set inserts.
   - Speaker grille & mic port: verify unobstructed acoustic path and foam gasket compression.
2. **Enclosed PLA / PETG Thermal Test Spec:**
   - Run 4-hour continuous soak test at `30 °C` ambient inside the sealed enclosure (Wi-Fi active, display on, speaker at 50%, repeated hold-to-ask queries).
   - Log max internal air, ESP32-S3 shield, and wall temperatures. Standard **PLA** softens around `55–60 °C` HDT; switch to **PETG** (or matte white marble PETG) if any internal wall exceeds `48 °C` near the USB-C power rail or backlight.
3. **Vibration-Damping & Nightstand Mount Spec:**
   - Add recessed mounting pockets for **4× adhesive silicone/rubber feet** (Shore 30A–50A, ≥ 2 mm thick) on the flat base so the vibration motor does not buzz/rattle or "walk" off hard wood/glass nightstands.
   - Isolate the vibration motor with a thin silicone sleeve or foam tape pad inside the shell to decouple frame resonance from the speaker cavity.
4. **Print-Time & Batch Scaling Plan (50–100+ units):**
   - Benchmark single-shell vs. full-plate batch print time (g/unit, kWh, failure rate — currently budgeted as `€3/unit` rework buffer in Batch 1).
   - At **50–100+ units**, single-printer FDM becomes a bottleneck: plan multi-printer parallel farm slots, design support-free/flat-split orientations, or quote SLA/MJF/injection-moulding soft tooling once shell geometry freezes.
5. **Single-Source Supply Chain & Waveshare ESP32-S3 Contingency:**
   - **Risk:** Current firmware & enclosure tightly fit one Waveshare ESP32-S3 touch-board SKU.
   - **Mitigation:** Track distributor stock lead times, verify pinout/EOL notices quarterly, keep **≥ 20% spare boards** for the 1-year repair reserve, and document an alternate-board migration path (standard ESP32-S3 module + off-the-shelf 4" RGB/SPI panel) before Batch 3+.

## Making new pictures or files

Needs Node.js with `three` (0.17x or newer) installed next to `model.html`, and Playwright.

```bash
cd design/3d-model/source
npm install three playwright
python3 -m http.server 8765 &
node render.js '[["a=-0.6&eyes=happy","happy-view"]]'   # writes happy-view.png
node export.js                                            # writes the .glb and .usdz files
```

Windows PowerShell equivalent:

```powershell
Set-Location design/3d-model/source
npm install three playwright
$srv = Start-Process python -ArgumentList "-m","http.server","8765" -PassThru -WindowStyle Hidden
node render.js '[["a=-0.6&eyes=happy","happy-view"]]'   # writes happy-view.png
node export.js                                            # writes the .glb and .usdz files
Stop-Process -Id $srv.Id
```

Page options for `model.html`: `a` turn (radians), `p` tilt, `eyes` (open, happy, closed, surprised, sad, sleepy, look),
`tint` eye colour (for example `bcc8ff` while listening), `dx`/`dy` where the eyes look, `z` zoom, `bg` background colour,
`floor=1` for a shadow on the floor, `front` how far the front leans back (default 0.21).
