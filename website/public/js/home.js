// The home page. Four things move, and only these: the hero (the film fades up and closes into a window
// as you scroll), the wake-up bars (they grow with the scroll, then NOCTIS speaks), the feature switcher
// (films cross-fade, glass cards arrive) and the price (the amber glow and the 80 rise). Everything else is
// simply on the page. All motion is on transform and opacity, from where it is, so it reverses cleanly.
import { initNav } from './nav.js?v=2';
import { initFx } from './fx.js?v=3';

const root = document.documentElement;
root.classList.remove('no-js'); root.classList.add('js');
// ?still: no motion (for screenshots and the cautious)
const still = /[?&]still\b/.test(location.search);
if (still) root.classList.add('static');
const reduce = still || matchMedia('(prefers-reduced-motion: reduce)').matches;

const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const easeOut = t => 1 - Math.pow(1 - t, 3);
const set = (el, k, v) => { const s = v.toFixed(4); if (el._v?.[k] !== s) { (el._v ||= {})[k] = s; el.style.setProperty(k, s); } };

initNav();
initFx({ reduce });

// ---------- in-page links scroll natively (no smooth-scroll library)
$$('a[href^="#"]').forEach(a => a.addEventListener('click', e => {
  const id = a.getAttribute('href'); if (id.length < 2) return;
  const t = $(id); if (!t) return;
  e.preventDefault();
  t.scrollIntoView({ behavior: reduce ? 'auto' : 'smooth' });
  history.replaceState(null, '', id);
}));

// ---------- NOCTIS's line in the wake-up section: the bubble arrives, then the words, as they are said
{
  const bubble = $('#bubble'), p = $('[data-speak]', bubble);
  const words = p.textContent.trim().split(/\s+/);
  p.setAttribute('aria-label', p.textContent.trim());
  p.innerHTML = words.map((w, i) => `<span class="sw" aria-hidden="true" style="--wd:${(.35 + i * .07).toFixed(2)}s">${w}</span>`).join(' ');
  if (reduce || !('IntersectionObserver' in window)) bubble.classList.add('in');
  else {
    root.classList.add('reveal');
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting) { bubble.classList.add('in'); io.disconnect(); } }, { rootMargin: '0px 0px -15% 0px' });
    io.observe(bubble);
  }
}

// ---------- what it does: four items; the open one's film plays and its glass cards arrive
{
  const ft = $('.ft'), tabs = $$('.ft-tab', ft), vids = $$('.ft-films video', ft), sets = $$('.ft-set', ft), stage = $('#ft-stage');
  let cur = 0, seen = false;
  sets.forEach(s => { s.hidden = false; if (!s.classList.contains('on')) s.inert = true; });
  const playCur = () => vids.forEach((v, i) => {
    if (i === cur && seen && !reduce) { if (v.preload === 'none') v.preload = 'auto'; v.play().catch(() => {}); }
    else v.pause();
  });
  function show(i) {
    cur = (i + tabs.length) % tabs.length;
    tabs.forEach((t, k) => { const on = k === cur; t.classList.toggle('on', on); t.setAttribute('aria-selected', String(on)); t.tabIndex = on ? 0 : -1; });
    sets.forEach((s, k) => { const on = k === cur; s.classList.toggle('on', on); s.inert = !on; });
    vids.forEach((v, k) => v.classList.toggle('on', k === cur));
    stage.setAttribute('aria-labelledby', tabs[cur].id);
    const nx = vids[(cur + 1) % vids.length]; if (nx.preload === 'none') nx.preload = 'auto';
    playCur();
  }
  // it moves on by itself (the line on the open item shows how long), until you pick one yourself
  if (!reduce) ft.classList.add('auto');
  ft.addEventListener('animationend', e => { if (e.animationName === 'ft-run' && ft.classList.contains('auto')) show(cur + 1); });
  const takeOver = () => ft.classList.remove('auto');
  tabs.forEach((t, i) => t.addEventListener('click', () => { takeOver(); show(i); }));
  $('.ft-tabs', ft).addEventListener('keydown', e => {
    const d = { ArrowDown: 1, ArrowRight: 1, ArrowUp: -1, ArrowLeft: -1 }[e.key];
    if (!d) return;
    e.preventDefault(); takeOver(); show(cur + d); tabs[cur].focus();
  });
  // hold still while the pointer rests on the stage, or while it is off screen
  stage.addEventListener('pointerenter', () => ft.classList.add('hold'));
  stage.addEventListener('pointerleave', () => ft.classList.remove('hold'));
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([e]) => { seen = e.isIntersecting; ft.classList.toggle('hold', !seen); playCur(); }, { threshold: .3 }).observe(stage);
  } else {
    seen = true;
    playCur();
  }
}

// ---------- the hero film pauses when it is out of sight
{
  const v = $('#heroVideo');
  if (v && 'IntersectionObserver' in window) {
    new IntersectionObserver(([e]) => { if (e.isIntersecting) { if (!reduce) v.play().catch(() => {}); } else v.pause(); }).observe(v);
  }
  if (v && reduce) v.pause();
}

// ---------- the scroll loop
const hero = $('.hero'), gnav = $('#gnav'), dock = $('#dock'), alarm = $('.al-card'), close = $('#reserve');
let lastY = scrollY;

function frame() {
  const y = scrollY, vh = innerHeight;
  // hero: the film drifts and the words lift away; the frame closes into a rounded window
  set(hero, '--hp', clamp(y / (hero.offsetHeight || vh)));
  // nav: glass once off the top, tucked away while you read downwards
  gnav.classList.toggle('solid', y > 30);
  const dy = y - lastY;
  if (!root.classList.contains('menu-open') && Math.abs(dy) > 4) gnav.classList.toggle('tuck', dy > 0 && y > vh * .9);
  lastY = y;
  // the dock: after the hero, until the price comes up (it has its own buttons, and so does the footer)
  const showDock = y > vh * .85 && close.getBoundingClientRect().top > vh * .6;
  if (dock.classList.contains('show') !== showDock) { dock.classList.toggle('show', showDock); dock.setAttribute('aria-hidden', String(!showDock)); dock.querySelector('a').tabIndex = showDock ? 0 : -1; }
  if (reduce) return;
  // the wake-up bars grow from left to right as the card comes up the screen
  { const r = alarm.getBoundingClientRect(); set(alarm, '--ap', clamp((vh * .95 - r.top) / (vh * .75))); }
  // the glow comes up, the 80 rises and grows, and NOCTIS lifts into place
  { const r = close.getBoundingClientRect(); set(close, '--rp', easeOut(clamp(1 - (r.top - vh * .1) / vh))); }
}
if (!reduce) { set(alarm, '--ap', 0); set(close, '--rp', 0); }
let queued = false;
addEventListener('scroll', () => { if (queued) return; queued = true; requestAnimationFrame(() => { queued = false; frame(); }); }, { passive: true });
addEventListener('resize', () => frame());
frame();
