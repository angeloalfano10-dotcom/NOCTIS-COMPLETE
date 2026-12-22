// Made-up nights for the preview. Each has a hidden "true" night; NOCTIS only gets the sound of it, as it would for real.
import { AWAKE, REM, LIGHT, DEEP } from './stages.js';
export const random = seed => () => { seed = seed + 0x6D2B79F5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296 };
export function night(seed, { hours = 7.5, latency = 14, cycle = 92, busy = 1, noises = [], breath = false } = {}) {
  const r = random(seed), n = Math.round(hours * 120), truth = [], slots = [];
  for (let i = 0; i < n; i++) {
    const m = i / 2 - latency; let s = AWAKE;
    if (m >= 0) { const c = Math.floor(m / cycle), p = m / cycle - c, d = [.62, .56, .36, .1, 0, 0][c] ?? 0, q = [.93, .84, .76, .7, .66, .66][c] ?? .66; s = p > q ? REM : p > .14 && p < .14 + d ? DEEP : LIGHT }
    if (i > n - 6) s = AWAKE;
    truth.push(s);
  }
  for (const [at, long] of noises) for (let i = at * 120 | 0; i < at * 120 + long * 2 && i < n; i++) truth[i] = AWAKE;
  for (let i = 0; i < n; i++) {
    const s = truth[i], p = [.75, .06, .13, .018][s] * (s ? busy : 1), hit = r() < p;
    slots.push({ level: (s ? 2 : 9) + r() * 3 + (hit ? 4 + r() * 8 : 0), bursts: hit ? 1 + (r() * (s ? 2 : 4) | 0) : 0,
      ...(breath && s ? { breath: { rate: [0, 16.5, 14.8, 13.2][s] + (r() - .5) * 2.4, steady: Math.min(1, [0, .35, .65, .92][s] + (r() - .5) * .22) } } : {}) });
  }
  return { slots, truth };
}
