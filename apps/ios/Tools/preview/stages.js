// Sleep stages, estimated from what NOCTIS records: every 30 seconds, how loud the room was over its own quiet level and how
// many short bursts it heard. The iPhone app's SleepStages.swift does the same sums; the tests hold the two together.
//
// How: a hidden Markov model with four states. Stillness says awake or asleep; where the moment falls in a roughly
// 90-minute cycle, and how far into the night, says which kind of sleep (deep early, REM late). Breathing, when a night
// has it, separates deep (slow, even) from REM (quicker, uneven). It is an estimate, and `confidence` says how good.
export const AWAKE = 0, REM = 1, LIGHT = 2, DEEP = 3, NAMES = ['Awake', 'REM', 'Light', 'Deep'];
const SLOT = 0.5, RATE = [2.2, 0.16, 0.42, 0.05], NONE = -1e9;
const l = Math.log;
//               to: awake   rem      light    deep
const MOVE = [[l(.93), NONE, l(.07), NONE],         // from awake: only into light sleep
  [l(.012), l(.958), l(.03), NONE],                 // REM never goes straight to deep
  [l(.010), l(.016), l(.955), l(.019)],
  [l(.004), NONE, l(.026), l(.970)]];

export function activity(slots) {
  const raw = slots.map(s => s ? Math.min(s.bursts, 6) + Math.max(0, (s.level - 10) / 5) : null), w = [.06, .1, .18, .32, .18, .1, .06];
  return raw.map((_, i) => { let a = 0, n = 0; w.forEach((k, j) => { const v = raw[i + j - 3]; if (v != null) { a += v * k; n += k } }); return raw[i] == null && n < .3 ? null : a / n });
}

/** The first moment followed by ten still minutes. */
export function onset(act) {
  let run = 0;
  for (let i = 0; i < act.length; i++) { run = act[i] != null && act[i] < .7 ? run + 1 : 0; if (run >= 20) return i - 19 }
  return -1;
}

/** How likely each stage is at this many minutes after falling asleep, from sleep's usual shape alone. */
function shape(minutes, cycle) {
  if (minutes < 0) return [0, NONE, NONE, NONE];
  const c = Math.floor(minutes / cycle), p = minutes / cycle - c, hump = (x, m, w) => Math.exp(-(((x - m) / w) ** 2));
  const deep = .02 + 1.5 * hump(p, .38, .2) * Math.exp(-c * .62), rem = .012 + hump(p, .86, .1 + .03 * Math.min(c, 4)) * Math.min(1.1 + .5 * c, 2.6);
  const light = .5, awake = .03, sum = deep + rem + light + awake;
  return [l(awake / sum), l(rem / sum), l(light / sum), l(deep / sum)];
}

function evidence(slot, a, state) {
  let e = 0;
  if (a != null) e += .55 * (a * l(RATE[state]) - RATE[state]);
  const b = slot?.breath; // {rate: a minute, steady: 0 to 1}
  if (b && state !== AWAKE) {
    const [rate, steady] = [[0, 0], [16.5, .35], [14.8, .65], [13.2, .92]][state];
    e -= .5 * ((b.rate - rate) / 2.2) ** 2 + .5 * ((b.steady - steady) / .2) ** 2;
  } else if (b) e -= .8;
  return e;
}

function decode(slots, act, from, cycle) {
  const n = slots.length, back = new Uint8Array(n * 4); let score = [0, NONE, NONE, NONE];
  for (let i = 0; i < n; i++) {
    const prior = shape((i - from) * SLOT, cycle), next = [0, 0, 0, 0];
    for (let to = 0; to < 4; to++) {
      let best = 0, top = -Infinity;
      for (let f = 0; f < 4; f++) { const v = score[f] + MOVE[f][to]; if (v > top) { top = v; best = f } }
      back[i * 4 + to] = best; next[to] = top + .2 * prior[to] + evidence(slots[i], act[i], to);
    }
    score = next;
  }
  let s = score.indexOf(Math.max(...score)); const total = score[s], out = new Array(n);
  for (let i = n - 1; i >= 0; i--) { out[i] = s; s = back[i * 4 + s] }
  return { out, total };
}

/** Blocks shorter than three minutes are more likely noise than sleep: they join what is before them. Waking keeps one minute. */
function tidy(st) {
  const out = [...st];
  for (let i = 0; i < out.length;) {
    let j = i; while (j < out.length && out[j] === out[i]) j++;
    if (i > 0 && j - i < (out[i] === AWAKE ? 2 : 6)) out.fill(out[i - 1], i, j);
    i = j;
  }
  return out;
}

export function estimate(slots, { cycle = 90 } = {}) {
  const act = activity(slots), seen = slots.filter(Boolean).length, coverage = slots.length ? seen / slots.length : 0, from = onset(act);
  const none = { stages: slots.map(() => AWAKE), minutes: [slots.length * SLOT, 0, 0, 0], asleep: 0, latency: null, cycles: [], cycle, coverage, confidence: 'low', reason: 'There wasn’t enough still time to read.' };
  if (from < 0 || seen < 60) return none;
  let best = null; // this night's own cycle length, pulled towards what is already known about the person
  for (let c = 75; c <= 110; c += 5) { const d = decode(slots, act, from, c), s = d.total - .5 * ((c - cycle) / 9) ** 2; if (!best || s > best.s) best = { s, c, out: d.out } }
  const stages = tidy(best.out).map((s, i) => slots[i] ? s : null), minutes = [0, 0, 0, 0];
  stages.forEach(s => { if (s != null) minutes[s] += SLOT });
  // A cycle ends when its REM does.
  const spans = []; let start = from, last = -1;
  for (let i = from; i <= stages.length; i++) {
    if (stages[i] === REM) { last = i; continue }
    if (last > 0 && (i === stages.length || i - last > 24) && last - start >= 90) { spans.push([start, last + 1]); start = last + 1; last = -1 }
  }
  if (stages.length - start >= 60) spans.push([start, stages.length]);
  // The first REM of a night is short and easily missed: a stretch as long as two cycles is two.
  const cycles = spans.flatMap(([a, b]) => { const k = Math.max(1, Math.round((b - a) * SLOT / best.c)); return Array.from({ length: k }, (_, i) => [Math.round(a + (b - a) * i / k), Math.round(a + (b - a) * (i + 1) / k)]) });
  const breath = slots.filter(s => s?.breath).length / Math.max(seen, 1), noisy = act.filter((a, i) => i > from && a > 1.2).length / slots.length;
  const mark = coverage * .5 + (breath > .6 ? .35 : 0) + (noisy < .1 ? .15 : 0);
  const confidence = coverage < .8 || noisy > .3 ? 'low' : mark >= .85 ? 'high' : 'medium';
  const reason = coverage < .8 ? 'NOCTIS missed part of the night.' : noisy > .3 ? 'The room was too busy to read clearly.' : confidence === 'high' ? 'A clear night with steady breathing readings.' : 'Read from stillness and timing. Breathing isn’t measured yet.';
  return { stages, minutes, asleep: minutes[1] + minutes[2] + minutes[3], latency: from * SLOT, cycles, cycle: best.c, coverage, confidence, reason };
}

/** A person's own cycle length: starts at 90 minutes and moves towards their nights, settled after about a week. */
export function learn(nights) {
  const good = nights.filter(n => n.confidence !== 'low' && n.cycles.length >= 2).slice(-14);
  return Math.round((90 * 3 + good.reduce((a, n) => a + n.cycle, 0)) / (3 + good.length));
}

/** The best moment to wake inside [alarm - window, alarm]: the end of a cycle if one falls there, else the alarm itself. */
export function wakeAt({ bed, latency = 15, cycle = 90, alarm, window }) {
  for (let k = 8; k > 1; k--) { const end = bed + latency + k * cycle; if (end <= alarm && end >= alarm - window) return { at: end, cycles: k, aligned: true } }
  return { at: alarm, cycles: Math.max(0, Math.round((alarm - bed - latency) / cycle)), aligned: false };
}
