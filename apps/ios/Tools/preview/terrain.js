// A night as ground. Read left to right from bed to waking: deep sleep is the high snow, REM catches the dawn, waking is a pass
// between peaks, a loud moment is a crag, and time NOCTIS missed is low bare ground. Nothing here draws; it runs in a worker, and the iPhone app does the same sums.
import { REM, DEEP } from './stages.js';
export const LENGTH = 14.75, DEPTH = 10;
const RISE = [.3, .58, .5, 1], GAP = .08, TOP = 6;
const smooth = (a, w) => a.map((_, i) => { let s = 0, n = 0; for (let j = Math.max(0, i - w); j <= Math.min(a.length - 1, i + w); j++) { const k = w + 1 - Math.abs(i - j); s += a[j] * k; n += k } return s / n });
const hash = (x, y) => { let h = Math.imul(x, 374761393) + Math.imul(y, 668265263) | 0; h = Math.imul(h ^ h >>> 13, 1274126177); return ((h ^ h >>> 16) >>> 0) / 4294967296 };

// Gradient noise: no lattice of bumps, so ridges run instead of dotting
const GR = [[1, 0], [-1, 0], [0, 1], [0, -1], [.7071, .7071], [-.7071, .7071], [.7071, -.7071], [-.7071, -.7071]];
const slope = (i, j, x, y) => { const g = GR[hash(i, j) * 8 | 0]; return g[0] * x + g[1] * y };
const noise = (x, y) => { const i = Math.floor(x), j = Math.floor(y), f = x - i, g = y - j, u = f * f * f * (f * (f * 6 - 15) + 10), v = g * g * g * (g * (g * 6 - 15) + 10), a = slope(i, j, f, g), b = slope(i + 1, j, f - 1, g), c = slope(i, j + 1, f, g - 1), d = slope(i + 1, j + 1, f - 1, g - 1); return .5 + .75 * (a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v) };
const ridged = (x, y, n) => { let s = 0, a = .56, w = 1; for (let o = 0; o < n; o++) { let r = 1 - Math.abs(2 * noise(x, y) - 1); r = r * r * w; w = Math.min(1, Math.max(0, r * 1.5)); s += r * a; a *= .44;[x, y] = [x * 1.6 - y * 1.2 + 7.3, x * 1.2 + y * 1.6 + 3.1] } return s };

/** Rain. Each drop runs downhill, cuts where it is fast and drops what it carries where it slows: that is what makes a mountain read as one. */
function erode(H, w, h, drops, r) {
  const B = []; for (let y = -2; y <= 2; y++) for (let x = -2; x <= 2; x++) { const q = 1 - Math.hypot(x, y) / 3; if (q > 0) B.push([y * w + x, q]) } const sum = B.reduce((a, b) => a + b[1], 0); for (const b of B) b[1] /= sum;
  for (let n = 0; n < drops; n++) {
    let x = 3 + r() * (w - 7), y = 3 + r() * (h - 7), dx = 0, dy = 0, sp = 1, water = 1, mud = 0;
    for (let k = 0; k < 32; k++) {
      const i = x | 0, j = y | 0, u = x - i, v = y - j, o = j * w + i, a = H[o], b = H[o + 1], c = H[o + w], d = H[o + w + 1], ht = a * (1 - u) * (1 - v) + b * u * (1 - v) + c * (1 - u) * v + d * u * v;
      dx = dx * .08 - ((b - a) * (1 - v) + (d - c) * v) * .92; dy = dy * .08 - ((c - a) * (1 - u) + (d - b) * u) * .92; const l = Math.hypot(dx, dy); if (l < 1e-7) break; dx /= l; dy /= l; x += dx; y += dy; if (x < 3 || y < 3 || x > w - 4 || y > h - 4) break;
      const I = x | 0, J = y | 0, U = x - I, V = y - J, O = J * w + I, fall = H[O] * (1 - U) * (1 - V) + H[O + 1] * U * (1 - V) + H[O + w] * (1 - U) * V + H[O + w + 1] * U * V - ht, cap = Math.max(-fall * sp * water * 4, .002);
      if (mud > cap || fall > 0) { const q = fall > 0 ? Math.min(fall, mud) : (mud - cap) * .3; mud -= q; H[o] += q * (1 - u) * (1 - v); H[o + 1] += q * u * (1 - v); H[o + w] += q * (1 - u) * v; H[o + w + 1] += q * u * v }
      else { const q = Math.min((cap - mud) * .3, -fall); for (const [t, f] of B) H[o + t] -= q * f; mud += q }
      sp = Math.sqrt(Math.max(.05, sp * sp - fall * 4)); water *= .985;
    }
  }
}

/** Scree. Nothing stands steeper than rock can, so no needles. */
function settle(H, w, h, steep, passes) {
  for (let n = 0; n < passes; n++) for (let j = 1; j < h - 1; j++) for (let i = 1; i < w - 1; i++) {
    const o = j * w + i; let low = o, drop = 0; for (const t of [o - 1, o + 1, o - w, o + w]) if (H[o] - H[t] > drop) { drop = H[o] - H[t]; low = t }
    if (drop > steep) { const q = (drop - steep) * .5; H[o] -= q; H[low] += q }
  }
}

/** @returns {{position:Float32Array,normal:Float32Array,data:Float32Array,index:Uint32Array,loud:number[],cols:number,rows:number}} data: snow, dawn, hollow */
export function terrain({ stages, slots, seed = 1 }, { cols = 400, rows = 220, octaves = 6 } = {}) {
  const n = stages.length, st = Array.from({ length: cols }, (_, i) => stages[Math.min(n - 1, Math.floor(i / cols * n))]), ease = v => { v = Math.min(1, Math.max(0, v)); return v * v * (3 - 2 * v) };
  const loud = smooth(Array.from({ length: cols }, (_, i) => { let m = 0; const a = Math.floor(i / cols * n), b = Math.max(a + 1, Math.floor((i + 1) / cols * n)); for (let j = a; j < b; j++) { const s = slots[j]; if (s) m = Math.max(m, Math.min(1, s.bursts / 7 + Math.max(0, s.level - 7) / 22)) } return Math.max(0, m - .42) / .58 }), Math.max(1, cols / 80 | 0)).map(v => Math.min(1, v * 1.7));
  const rise = smooth(st.map(s => RISE[s] ?? GAP), cols / 13 | 0), snow = smooth(st.map(s => s === DEEP ? 1 : 0), cols / 26 | 0), dawn = smooth(st.map(s => s === REM ? 1 : 0), cols / 34 | 0);
  const k = seed * 17.31, H = new Float32Array(cols * rows), dx = LENGTH / (cols - 1), dz = DEPTH / (rows - 1);
  for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) {
    const u = i / (cols - 1), x = u * LENGTH, z = j * dz, wx = x + .7 * (noise(x * .55 + k, z * .55) - .5) * 2, wz = z + .7 * (noise(x * .55, z * .55 + k) - .5) * 2;
    const spine = DEPTH * (.42 + .16 * (noise(x * .3 + k, 3.7) * 2 - 1)), d = Math.abs(wz - spine) / (DEPTH * (z < spine ? .4 : .56)), shore = Math.min(j, rows - 1 - j) / rows, foot = Math.max(0, 1 - d) * ease(shore / .1);
    const ragged = .05 + .05 * noise(z * .9 + k, 9.1), end = ease(u / ragged) * ease((1 - u) / ragged), r = ridged(wx * .44 + k, wz * .44 + k * .37, octaves), r2 = ridged(wx * 1.05 + k, wz * 1.05, 4);
    H[j * cols + i] = TOP * end * (rise[i] * (Math.pow(foot, 1.35) * (.34 + .72 * r + .16 * r2) + .2 * foot * r) + .2 * loud[i] * Math.pow(foot, 2.6) * (.3 + 1.2 * r2));
  }
  weather(H, cols, rows, dx, seed);
  return mesh(H, cols, rows, LENGTH, DEPTH, (i, j, h) => [snow[i], dawn[i]], loud);
}

/** The Alps around it: the same every night, lower than any deep sleep, so the night's own summits stand out. Its front edge is the far shore. */
export const ALPS = { width: 76, depth: 40 };
export function alpsHeights({ cols = 860, rows = 340 } = {}) {
  const { width, depth } = ALPS, dx = width / (cols - 1), dz = depth / (rows - 1), H = new Float32Array(cols * rows), ease = v => { v = Math.min(1, Math.max(0, v)); return v * v * (3 - 2 * v) };
  for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) {
    const x = i * dx, z = j * dz, off = Math.abs(x - width / 2), wx = x + 1.6 * (noise(x * .2, z * .2) - .5), wz = z + 1.6 * (noise(x * .2 + 40, z * .2) - .5), back = depth - z, shore = ease(back / 2.5) * ease(z / 2);
    const far = ease((back - 7) / 7), flank = ease((off - 6.6) / 4) * ease(back / 6), r = ridged(wx * .2 + 3.1, wz * .2 + 8.2, 6), big = noise(x * .12 + 9, z * .12);
    H[j * cols + i] = shore * (far * (.7 + 3.1 * r * (.5 + .8 * big)) + (1 - far) * flank * (.25 + 2.3 * r));
  }
  weather(H, cols, rows, dx, 5, 1.1); return H;
}
/** @param {Float32Array} H what `alps` made, kept in alps.bin (`node bake.mjs`) */
export const alpsMesh = (H, cols = 860, rows = 340) => mesh(H, cols, rows, ALPS.width, ALPS.depth, () => [.45, 0], []);

function weather(H, cols, rows, dx, seed, wet = .5) {
  settle(H, cols, rows, 1.25 * dx, 10); for (let i = 0; i < H.length; i++) H[i] /= dx * 40; let q = seed * 7919 | 1; erode(H, cols, rows, cols * rows * wet, () => (q = Math.imul(q, 48271) + 11 | 0, (q >>> 0) / 4294967296)); for (let i = 0; i < H.length; i++) H[i] = Math.max(0, H[i] * dx * 40); settle(H, cols, rows, 1.5 * dx, 3);
}
function mesh(H, cols, rows, width, depth, tint, loud) {
  const dx = width / (cols - 1), dz = depth / (rows - 1);
  const position = new Float32Array(H.length * 3), normal = new Float32Array(H.length * 3), data = new Float32Array(H.length * 3), index = new Uint32Array((cols - 1) * (rows - 1) * 6), ring = [[1, 0], [-1, 0], [0, 1], [0, -1], [.7, .7], [-.7, .7], [.7, -.7], [-.7, -.7]]; let o = 0;
  for (let j = 0; j < rows; j++) for (let i = 0; i < cols; i++) {
    const a = j * cols + i, h = H[a], sx = (H[a + (i < cols - 1 ? 1 : 0)] - H[a - (i ? 1 : 0)]) / (2 * dx), sz = (H[a + (j < rows - 1 ? cols : 0)] - H[a - (j ? cols : 0)]) / (2 * dz), l = 1 / Math.hypot(sx, 1, sz);
    let sun = 0; for (const [x, y] of ring) { let top = 0; for (const s of [3, 8, 18]) { const I = i + x * s | 0, J = j + y * s | 0; if (I >= 0 && J >= 0 && I < cols && J < rows) top = Math.max(top, (H[J * cols + I] - h) / (s * dx)) } sun += 1 - top / Math.hypot(1, top) } // how much sky this point sees
    position.set([i * dx - width / 2, h - .1, j * dz - depth / 2], a * 3); normal.set([-sx * l, l, -sz * l], a * 3); data.set([...tint(i, j, h), sun / 8], a * 3);
    if (i && j) { index.set([a - cols - 1, a - 1, a - cols, a - cols, a - 1, a], o); o += 6 }
  }
  return { position, normal, data, index, loud, cols, rows };
}

/** The range as a solid a 3D printer takes: binary STL, millimetres, Z up, on a 3 mm base. */
export function stl(g) {
  const { cols: c, rows: r } = g, p = g.position, T = [], at = (i, j, top) => { const a = j * c + i; return [p[a * 3] * 10, -p[a * 3 + 2] * 10, top ? (p[a * 3 + 1] + .1) * 10 + 3 : 0] }, quad = (a, b, d, e) => T.push([a, b, d], [a, d, e]);
  for (let j = 1; j < r; j++) for (let i = 1; i < c; i++) { const q = t => [at(i - 1, j - 1, t), at(i - 1, j, t), at(i, j, t), at(i, j - 1, t)]; quad(...q(true)); quad(...q(false).reverse()) }
  for (let i = 1; i < c; i++) { quad(at(i - 1, 0, false), at(i - 1, 0, true), at(i, 0, true), at(i, 0, false)); quad(at(i, r - 1, false), at(i, r - 1, true), at(i - 1, r - 1, true), at(i - 1, r - 1, false)) }
  for (let j = 1; j < r; j++) { quad(at(0, j, false), at(0, j, true), at(0, j - 1, true), at(0, j - 1, false)); quad(at(c - 1, j - 1, false), at(c - 1, j - 1, true), at(c - 1, j, true), at(c - 1, j, false)) }
  const b = new ArrayBuffer(84 + T.length * 50), d = new DataView(b); d.setUint32(80, T.length, true);
  T.forEach(([x, y, z], n) => { const a = [0, 1, 2].map(i => y[i] - x[i]), e = [0, 1, 2].map(i => z[i] - x[i]), m = [a[1] * e[2] - a[2] * e[1], a[2] * e[0] - a[0] * e[2], a[0] * e[1] - a[1] * e[0]], l = Math.hypot(...m) || 1;[m.map(v => v / l), x, y, z].forEach((w, i) => w.forEach((v, q) => d.setFloat32(84 + n * 50 + i * 12 + q * 4, v, true))) });
  return b;
}
