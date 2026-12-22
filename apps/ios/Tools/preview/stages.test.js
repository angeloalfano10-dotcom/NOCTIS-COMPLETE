import test from 'node:test'; import assert from 'node:assert/strict';
import { estimate, learn, wakeAt, AWAKE, REM, LIGHT, DEEP } from './stages.js'; import { night } from './nights.js';
const agree = (a, b) => a.filter((s, i) => s === b[i]).length / a.length;
const share = (st, s, a, b) => st.slice(st.length * a | 0, st.length * b | 0).filter(x => x === s).length;
test('a usual night has believable amounts of each stage', () => { for (let k = 1; k < 9; k++) { const e = estimate(night(k).slots), t = e.asleep; assert(t > 380 && t < 450, `asleep ${t}`); assert(e.minutes[DEEP] / t > .1 && e.minutes[DEEP] / t < .3, `deep ${e.minutes}`); assert(e.minutes[REM] / t > .12 && e.minutes[REM] / t < .32, `rem ${e.minutes}`); assert(e.cycles.length >= 4 && e.cycles.length <= 6, `cycles ${e.cycles.length}`) } });
test('deep sleep comes early, REM late', () => { const e = estimate(night(3).slots); assert(share(e.stages, DEEP, 0, .5) > share(e.stages, DEEP, .5, 1) * 2); assert(share(e.stages, REM, .5, 1) > share(e.stages, REM, 0, .5)) });
test('REM and deep never touch, and no block is a flicker', () => { for (let k = 1; k < 20; k++) { const s = estimate(night(k, { busy: 2 }).slots).stages; for (let i = 1; i < s.length; i++) assert(!(s[i] === REM && s[i - 1] === DEEP) && !(s[i] === DEEP && s[i - 1] === REM), `night ${k} slot ${i}`) } });
test('a long noise is waking', () => { const e = estimate(night(5, { noises: [[3.9, 12]] }).slots); assert(e.stages.slice(470, 488).filter(s => s === AWAKE).length > 12) });
test('breathing makes it better and more certain', () => { let a = 0, b = 0; for (let k = 1; k < 13; k++) { const x = night(k), y = night(k, { breath: true }); a += agree(estimate(x.slots).stages, x.truth) / 12; b += agree(estimate(y.slots).stages, y.truth) / 12 } assert(b > a, `${a} ${b}`); assert.equal(estimate(night(1, { breath: true }).slots).confidence, 'high'); assert.equal(estimate(night(1).slots).confidence, 'medium'); console.log('made-up nights: sound', a.toFixed(2), 'with breathing', b.toFixed(2)) });
test('missing time is never sleep', () => { const x = night(2).slots.map((s, i) => i > 400 && i < 700 ? null : s), e = estimate(x); assert(e.stages.slice(401, 700).every(s => s === null)); assert.equal(e.confidence, 'low'); assert.equal(estimate(Array(900).fill(null)).asleep, 0); assert.equal(estimate([]).asleep, 0) });
test('a loud room is not called sleep', () => { const e = estimate(Array.from({ length: 900 }, () => ({ level: 16, bursts: 3 }))); assert.equal(e.asleep, 0); assert.equal(e.confidence, 'low') });
test('your own cycle length is learned slowly', () => { const e = [...Array(7)].map((_, k) => estimate(night(k + 1, { cycle: 104, breath: true }).slots)); const c = learn(e); assert(c > 93 && c <= 110, `${c}`); assert.equal(learn([]), 90) });
test('smart wake picks the end of a cycle, never after the alarm', () => { assert.deepEqual(wakeAt({ bed: 1385, alarm: 1860, window: 30 }), { at: 1850, cycles: 5, aligned: true }); const w = wakeAt({ bed: 1385, alarm: 1840, window: 20 }); assert.equal(w.at, 1840); assert.equal(w.aligned, false) });
import { terrain, stl } from './terrain.js';
test('a night exports as a closed solid', () => {
  const x = night(3), d = new DataView(stl(terrain({ stages: estimate(x.slots).stages, slots: x.slots, seed: 2 }, { cols: 60, rows: 40 }))), n = d.getUint32(80, true), edges = new Map; let volume = 0;
  for (let t = 0; t < n; t++) { const v = [1, 2, 3].map(k => [0, 1, 2].map(q => d.getFloat32(84 + t * 50 + k * 12 + q * 4, true))), [a, b, c] = v; volume += (a[0] * (b[1] * c[2] - b[2] * c[1]) - a[1] * (b[0] * c[2] - b[2] * c[0]) + a[2] * (b[0] * c[1] - b[1] * c[0])) / 6; for (const [x, y] of [[a, b], [b, c], [c, a]]) edges.set(x + '|' + y, (edges.get(x + '|' + y) ?? 0) + 1) }
  for (const [e, k] of edges) { const [x, y] = e.split('|'); assert.equal(edges.get(y + '|' + x), k, 'a hole in the surface') } assert(volume > 0, 'faces point outwards');
});
test('deep sleep stands highest and nothing is broken', () => {
  const x = night(1), s = estimate(x.slots).stages, g = terrain({ stages: s, slots: x.slots, seed: 1 }, { cols: 200, rows: 120 }), top = Array.from({ length: 200 }, (_, i) => { let m = 0; for (let j = 0; j < 120; j++) m = Math.max(m, g.position[(j * 200 + i) * 3 + 1]); return m }), of = q => { const v = top.filter((_, i) => s[Math.floor(i / 200 * s.length)] === q); return v.reduce((a, b) => a + b, 0) / v.length };
  assert(g.position.every(Number.isFinite) && g.normal.every(Number.isFinite)); assert(of(DEEP) > of(LIGHT) * 1.2, `${of(DEEP)} ${of(LIGHT)}`);
});
