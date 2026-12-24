// Shared by every page: the menu, and eyes that look at the pointer. Nothing here hides content.
import { initNav } from './nav.js';
document.documentElement.classList.replace('no-js', 'js');
initNav();
export const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
const eyes = [...document.querySelectorAll('.eyes')];
if (!reduced && matchMedia('(pointer: fine)').matches) {
  let q = 0, x = 0, y = 0;
  addEventListener('pointermove', e => { x = e.clientX; y = e.clientY; q ||= requestAnimationFrame(() => {
    q = 0; for (const el of eyes) { const r = el.getBoundingClientRect(); if (r.bottom < -50 || r.top > innerHeight + 50) continue;
      const s = parseFloat(getComputedStyle(el).fontSize) * .2, a = Math.atan2(y - r.top - r.height / 2, x - r.left - r.width / 2), d = Math.min(1, Math.hypot(x - r.left - r.width / 2, y - r.top - r.height / 2) / 260);
      el.style.setProperty('--lx', Math.cos(a) * s * d + 'px'); el.style.setProperty('--ly', Math.sin(a) * s * d + 'px'); }
  }); }, { passive: true });
}
// the footer falls asleep when you stop moving
const foot = document.querySelector('.foot .eyes');
if (foot) { let t; const awake = () => { foot.classList.remove('shut'); clearTimeout(t); t = setTimeout(() => foot.classList.add('shut'), 2600); }; for (const n of ['pointermove', 'scroll', 'keydown']) addEventListener(n, awake, { passive: true }); awake(); }
export const canScene = (() => { try { return !!document.createElement('canvas').getContext('webgl2') && !navigator.connection?.saveData; } catch { return false; } })();
export const loadScene = () => import('./scene.js?v=5');
