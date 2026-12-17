# NOCTIS in 3D, from the print files

The app's 3D NOCTIS (`apps/ios/App/NOCTIS/Resources/Model/noctis-body.bin`) is made from the three print files
(front shell, back shell with inserts, middle part). The print files themselves are not in this public repository.

1. `prep1.py`: puts the shells together in millimetres as they fit. The back shell stays as printed (base on y = -45.725).
   The front shell turns 170 degrees about x (its face leans back 10 degrees), offY 3.2, offZ 77, so its rim sits on the
   back's flange with the insert inside. The middle part is hidden and left out.
2. `vis.html` + `runvis.js` (three.js in headless Chromium, served from a folder with `node_modules/three`): draws every
   triangle in its own colour from 384 directions, with the screen window and the floor blocking the view, and counts
   how often each triangle is seen.
3. `prep2.py`: drops the triangles never seen, welds, smooths normals with a 32 degree crease (so curves look moulded,
   not faceted), keeps how open each spot is (the app darkens vents and holes with it) and writes the binary the app reads.
