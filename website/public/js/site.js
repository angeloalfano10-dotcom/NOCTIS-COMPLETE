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
// The 3D clock needs a real graphics chip. Without one (software WebGL), or after it has proved too slow
// on this device, the still picture stays. Add ?3d to the address to force the clock.
export const force3d = /[?&]3d\b/.test(location.search);
export const canScene = (() => {
  try {
    if (!force3d && (navigator.connection?.saveData || sessionStorage.getItem('oh.slow'))) return false;
  } catch { /* storage blocked */ }
  try {
    const gl = document.createElement('canvas').getContext('webgl2');
    if (!gl) return false;
    let name = String(gl.getParameter(gl.RENDERER));
    if (/^webkit webgl$/i.test(name)) { const info = gl.getExtension('WEBGL_debug_renderer_info'); if (info) name = String(gl.getParameter(info.UNMASKED_RENDERER_WEBGL)); }
    gl.getExtension('WEBGL_lose_context')?.loseContext();
    return force3d || !/swiftshader|llvmpipe|softpipe|software|basic render/i.test(name);
  } catch { return false; }
})();
// The files download straight away; the scene is only built once the page has painted and is idle.
export const loadScene = async () => {
  const model = Object.assign(document.createElement('link'), { rel: 'preload', as: 'fetch', href: '/models/noctis-v2.glb?v=2', crossOrigin: 'anonymous' });
  document.head.append(model);
  const file = import('./scene.js?v=6');
  await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => window.requestIdleCallback ? requestIdleCallback(done, { timeout: 800 }) : setTimeout(done, 100))));
  return file;
};
// Too slow even at low resolution: put the still picture back, and remember it for the next page.
export function dropScene(scene, canvas) {
  canvas.classList.remove('on'); document.documentElement.classList.add('no3d');
  try { sessionStorage.setItem('oh.slow', '1'); } catch { /* private mode */ }
  scene.renderer.dispose(); scene.renderer.forceContextLoss();
}
