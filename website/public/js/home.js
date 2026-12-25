// The home page: scrolling moves one night forward. Copy scrolls natively; only the scene behind it is driven.
import { canScene, loadScene, dropScene, force3d, reduced } from './site.js?v=6';
import { initChimeDemo } from './sound.js?v=3';
const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v)), lerp = (a, b, t) => a + (b - a) * t, ease = t => t * t * t * (t * (t * 6 - 15) + 10);
const root = document.documentElement, big = $('.big'), canvas = $('.stage'), tags = $('.tags');
const phone = matchMedia('(max-width: 833px)');
const poster = $('.poster');
initChimeDemo($('.tone'));

// time is minutes since the first midnight; keys are given at the start and end of each beat
const K = {
  hero: p => ({ min: lerp(1367, 1371, p), k: { az: -30, el: 7, dist: 3.35, sx: .22, sy: .03, dawn: 0, day: 0, lamp: 1, level: 1, sun: -60, explode: 0 }, s: ['idle'] }),
  night: p => ({ min: lerp(1632, 1640, p), k: { az: lerp(14, 4, p), el: 4, dist: 2.95, sx: -.22, sy: .03, dawn: 0, day: 0, lamp: .07, level: .8, sun: -60, explode: 0 }, s: ['night', { time: '03:' + String(12 + Math.floor(p * 8)).padStart(2, '0') }] }),
  wake: p => ({ min: Math.min(1860, lerp(1846, 1862, clamp(p * 1.4))), k: { az: lerp(-12, -34, p), el: lerp(6, 11, p), dist: 3.35, sx: .22, sy: .03, dawn: clamp(p * 1.25), day: 0, lamp: .07 * (1 - p), level: 1, sun: lerp(-95, -10, p), explode: 0, shake: p > .74 && p < 1.05 ? 1 : 0 }, s: p > .34 ? ['alarm'] : p > .12 ? ['idle'] : ['sleep'] }),
  ask: p => ({ min: lerp(1864, 1868, p), k: { az: lerp(12, 2, p), el: 5, dist: 3.1, sx: -.22, sy: .03, dawn: 1, day: 1, lamp: 0, level: 1, sun: 10, explode: 0 }, s: ask.screen }),
  made: p => ({ min: lerp(1900, 1910, p), k: { az: lerp(38, 56, p), el: 15, dist: 5.7, sx: -.01, sy: .14, dawn: 1, day: 1, lamp: 0, level: 1, sun: 25, explode: ease(clamp(p * 1.9)) }, s: ['idle'] }),
  reserve: p => ({ min: -80, k: { az: lerp(-34, -22, p), el: 8, dist: 3.35, sx: .22, sy: .03, dawn: 1, day: 1, lamp: 0, level: 1, sun: 30, explode: 0 }, s: ['smile'] }),
};
const DIM = { ask: .5, made: 0 };
const ask = { screen: ['greet'] };
const beats = $$('[data-beat]').map(el => ({ el, name: el.dataset.beat, copy: el.querySelector('.copy') }));
let gap = [0, 0], q = 0, stopped = false, away = false;
let scene = null, active = 'hero', shown = '', first = true;
const NUM = ['az', 'el', 'dist', 'sx', 'sy', 'dawn', 'day', 'lamp', 'level', 'sun', 'explode', 'shake'];
const key = (b, p) => { const r = K[b.name](p); return { ...r, k: { shake: 0, ...r.k, ...(phone.matches ? b.fit : { dist: r.k.dist * Math.max(1, 1.58 / (innerWidth / innerHeight)) }) } }; };
const stages = $$('.build li');
// tabbing into a part that is faded out brings it on screen
for (const x of beats) x.copy.addEventListener('focusin', e => { if (x.o < 1 && e.target.matches(':focus-visible')) scrollTo({ top: x.top, behavior: 'instant' }); });

function frame() {
  const vh = view.h, y = scrollY; let a = beats[0], b = null, t = 0, pa = 0;
  for (const [i, x] of beats.entries()) {
    const top = x.top, end = top + x.len - vh, p = clamp((y - top) / Math.max(1, end - top)); x.p = p;
    if (y >= top - 1) { a = x; pa = p; const n = beats[i + 1]; b = null; t = 0; if (n && y > end) { b = n; t = clamp((y - end) / Math.max(1, n.top - end)); } }
    const inn = i ? clamp((y - (top - vh * .42)) / (vh * .34)) : 1, out = clamp((end + vh * .4 - y) / (vh * .34)), o = reduced ? +(Math.min(inn, out) > 0) : clamp(Math.min(inn, out) * 3); // a short fade: half-faded text is hard to read
   
    x.copy.style.setProperty('--o', o.toFixed(3)); if (!reduced) x.copy.style.setProperty('--y', ((1 - inn) * 60 - (1 - out) * 60).toFixed(1) + 'px'); x.copy.style.pointerEvents = o < .05 ? 'none' : ''; x.o = o; // never inert: keyboards and screen readers reach every part
  }
  const A = key(a, pa), B = b ? key(b, 0) : A, e = ease(t), to = {}; for (const n of NUM) to[n] = lerp(A.k[n], B.k[n], e);
  const near = t > .5 ? b : a; active = near.name; const S = near === a ? A : B;
  root.style.setProperty('--dawn', to.dawn.toFixed(3)); root.style.setProperty('--day-o', to.day.toFixed(3)); root.style.setProperty('--bx', phone.matches ? '0vw' : (-to.sx * 58).toFixed(2) + 'vw'); root.style.setProperty('--big-o', lerp(DIM[a.name] ?? 1, DIM[(b || a).name] ?? 1, e).toFixed(3));
  const over = solid.find(s => y + 34 >= s.top && y + 34 < s.end); document.body.toggleAttribute('data-light', over ? !over.foot : to.day > .5); document.body.toggleAttribute('data-solid', !!over && !over.foot); document.body.toggleAttribute('data-past', y > vh * .6);
  // without the 3D clock, the night-time picture steps aside before the page turns light, so dark words stay readable
  if (poster) poster.style.opacity = root.classList.contains('no3d') && to.day > .35 ? '0' : '';
  // the clock behind the clock
  let txt; if (S.min < 0) txt = '€80'; else { const m = Math.floor(B === A ? A.min : lerp(A.min, B.min < 0 ? A.min : B.min, e)) % 1440; txt = String(Math.floor(m / 60)).padStart(2, '0') + ':' + String(m % 60).padStart(2, '0'); }
  if (txt !== shown) { big.textContent = shown = txt; }
  if (active === 'wake') { const p = near === a ? pa : 0; stages.forEach((l, i) => l.classList.toggle('on', p >= [.3, .52, .74][i])); }
  tags?.classList.toggle('on', !!scene && active === 'made' && to.explode > .85);
  if (scene) {
    const off = y > beats.at(-1).top + beats.at(-1).len + 40 || (y > gap[0] + 40 && y < gap[1] - 40); scene.show(!off);
    if (!off) { scene.screen.set(...(active === 'wake' && stopped ? ['greet'] : S.s)); if (first || away) { scene.jump(to); first = away = false; } else scene.set(to); } else away = true;
  }
}
const view = { h: innerHeight, w: 0 }, solid = [];
// All layout is read here, never while scrolling. On phones the clock is fitted into the space the copy leaves free.
const measure = () => {
  view.w = innerWidth; view.h = beats[0].el.firstElementChild.offsetHeight;
  const H = canvas.clientHeight || view.h, W = view.w;
  for (const x of beats) {
    x.top = x.el.offsetTop; x.len = x.el.offsetHeight; const c = x.copy.offsetHeight, nav = 62, foot = 30;
    if (x.name === 'made') { const a = 96 + c, h = view.h - a; x.fit = { dist: Math.max(6 * H / W, 2.9 * H / h), sx: 0, sy: (a + h * .46) / H - .5 }; }
    else { const h = view.h - foot - c - nav, d = Math.max(2.32 * H / (h * .92), 2.62 * H / (W * .86)); x.fit = { dist: d, sx: 0, sy: (nav + h * .5) / H - .5 }; }
  }
  solid.length = 0; for (const s of $$('.sec,.foot')) solid.push({ top: s.offsetTop, end: s.offsetTop + s.offsetHeight, foot: s.matches('.foot') });
  const s = $('.cover'); gap = [s.offsetTop, s.offsetTop + s.offsetHeight - view.h];
};
const queue = () => { q ||= requestAnimationFrame(() => { q = 0; frame(); }); };
addEventListener('scroll', queue, { passive: true }); // the address bar sliding in and out fires resize on phones: only a new width matters there
addEventListener('resize', () => { if (phone.matches && innerWidth === view.w) return; measure(); queue(); }); new ResizeObserver(() => { measure(); queue(); }).observe($('#main')); measure(); frame(); addEventListener('load', () => { measure(); queue(); });

// ask NOCTIS: tap a question, or press and hold the clock itself
const QA = [
  ['What’s first today?', 'Maths at nine, then lunch with Sam at one.', 0],
  ['Add dinner with Sam on Saturday at eight.', 'Done. Dinner with Sam, Saturday at eight.', 1],
  ['Tell Maya I’m ten minutes late.', 'Shall I send that to Maya?', 0],
];
let timers = [], turn = 0; const live = $('#answer'), btns = $$('.ask');
function run(i, hold = 0) {
  timers.forEach(clearTimeout); turn = i + 1; btns.forEach((b, j) => b.setAttribute('aria-pressed', String(i === j)));
  ask.screen = ['listen', { text: QA[i][0] }]; queue();
  timers = [setTimeout(() => { ask.screen = ['say', { text: QA[i][1], smile: QA[i][2] }]; live.textContent = 'NOCTIS says: ' + QA[i][1]; queue(); }, hold || 1500), setTimeout(() => btns.forEach(b => b.setAttribute('aria-pressed', 'false')), 3600)];
}
btns.forEach((b, i) => b.addEventListener('click', () => run(i)));

// drag to turn, tap to say hello, tap the ringing alarm to stop it
const free = e => !e.target.closest('a,button,input,summary,.sec,.nav,.foot,table');
let down = 0, tap = null;
// fingers scroll the page: on touch only a clean tap counts, never a drag
addEventListener('pointerdown', e => { if (!scene || e.button || !free(e) || !scene.hit(e)) return; if (e.pointerType === 'touch') { tap = [e.clientX, e.clientY]; return; } down = performance.now(); if (active === 'ask') { run(turn % QA.length, 60000); return; } scene.startDrag(e); root.classList.add('grabbing'); });
addEventListener('pointerup', e => { if (tap) { const near = Math.hypot(e.clientX - tap[0], e.clientY - tap[1]) < 10; tap = null; if (near) { if (active === 'ask') run(turn % QA.length); else { scene?.poke(); if (active === 'wake') { stopped = !stopped; queue(); } } } return; } if (!down) return; const moved = scene?.endDrag(); root.classList.remove('grabbing'); if (active === 'ask') { const i = (turn - 1 + QA.length) % QA.length; run(i, 500); } else if (moved < 6) { scene?.poke(); if (active === 'wake') { stopped = !stopped; queue(); } } down = 0; });
addEventListener('pointercancel', () => { tap = null; if (down) { scene?.endDrag(); root.classList.remove('grabbing'); down = 0; } });
if (matchMedia('(pointer: fine)').matches) { let h = 0; addEventListener('pointermove', e => { if (h || !scene) return; h = requestAnimationFrame(() => { h = 0; document.body.classList.toggle('grab', !!scene && free(e) && scene.hit(e)); }); }, { passive: true }); }

if (canScene) (async () => {
  try {
    const { createNoctis } = await loadScene(); const spans = $$('.tags span');
    scene = await createNoctis(canvas, { reduced, small: phone.matches, onSlow: force3d ? null : () => { dropScene(scene, canvas); scene = null; tags?.classList.remove('on'); document.body.classList.remove('grab'); queue(); }, onFrame(c) {
      if (scene && c.explode > .5) for (const s of spans) { const [x, y] = scene.project(s.dataset.part, [0, s.dataset.up ? .5 : -.47, 0]); s.style.transform = `translate(${x.toFixed(1)}px,${(y + (s.dataset.up ? -6 : 6)).toFixed(1)}px)`; }
    } });
    window.__noctis = scene; frame(); scene.render(); canvas.classList.add('on');
  } catch (e) { console.warn('3D scene unavailable', e); root.classList.add('no3d'); queue(); }
})(); else { root.classList.add('no3d'); queue(); }
