// A single clock you can turn, used on /preorder, /join and /setup. On /setup its screen follows the step you are reading.
import { canScene, loadScene, dropScene, force3d, reduced } from './site.js?v=6';
const box = document.querySelector('.viewer'), canvas = box?.querySelector('canvas'), small = innerWidth < 834;
const steps = [...document.querySelectorAll('[data-screen]')]; let s = null, cur = null;
function apply() { if (!s || !cur) return; const d = cur.dataset; s.screen.set(d.screen, d.text ? { text: d.text } : {}); s.set({ az: d.screen === 'plug' ? 148 : -16, el: 7 }); }
if (steps.length) {
  const pick = () => { const m = innerHeight * (small ? .72 : .5); let b = steps[0], best = 1e9; if (small) { for (const x of steps) if (x.getBoundingClientRect().top < innerHeight * .7) b = x; } else for (const x of steps) { const r = x.getBoundingClientRect(), k = Math.abs((r.top + r.bottom) / 2 - m); if (k < best) { best = k; b = x; } } if (b !== cur) { cur = b; steps.forEach(x => x.classList.toggle('on', x === b)); apply(); } };
  let q = 0; addEventListener('scroll', () => { q ||= requestAnimationFrame(() => { q = 0; pick(); }); }, { passive: true }); addEventListener('resize', pick); pick();
}
if (box && canScene) (async () => {
  try {
    const { createNoctis } = await loadScene(); s = await createNoctis(canvas, { reduced, small, onSlow: force3d ? null : () => { dropScene(s, canvas); s = null; canvas.style.cursor = ''; box.querySelector('.hint')?.remove(); } }); window.__noctis = s;
    s.jump({ az: -28, el: 9, dist: small ? 3.9 : 3.5, sx: 0, sy: .02, dawn: 1, day: 1, lamp: 0, sun: 25, level: 1, table: 1 }); apply();
    canvas.addEventListener('pointerdown', e => { if (e.button || !s) return; s.startDrag(e); canvas.setPointerCapture?.(e.pointerId); canvas.style.cursor = 'grabbing'; });
    for (const n of ['pointerup', 'pointercancel']) canvas.addEventListener(n, () => { if (!s) return; if (s.endDrag() < 6) s.poke(); canvas.style.cursor = 'grab'; });
    canvas.style.cursor = 'grab'; s.render(); canvas.classList.add('on');
    new IntersectionObserver(([e]) => s?.show(e.isIntersecting)).observe(canvas);
  } catch (e) { console.warn('3D view unavailable', e); document.documentElement.classList.add('no3d'); box.querySelector('.hint')?.remove(); }
})(); else { document.documentElement.classList.add('no3d'); box?.querySelector('.hint')?.remove(); }
