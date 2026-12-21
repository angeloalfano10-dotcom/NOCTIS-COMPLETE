// What every page shares: the visitor's own time (said in the footer), the eyes that follow the
// pointer and fall asleep, and back to top. No dependencies.

const $$ = (s, r = document) => [...r.querySelectorAll(s)];

// ---------- what NOCTIS would say about the hour: one sentence, like everything it says
const NOW = [
  [5, 'Have a good day.'],
  [12, 'Enjoy your afternoon.'],
  [18, 'Have a calm evening.'],
  [22, 'Goodnight.'],
];
function lineForHour(h) {
  if (h < 5) return 'Go to sleep. We’ll be here.';
  let pick = NOW[0];
  for (const row of NOW) if (h >= row[0]) pick = row;
  return pick[1];
}

export function initFx({ reduce = false } = {}) {
  const fine = matchMedia('(hover: hover) and (pointer: fine)').matches;

  // ---------- the goodnight line in the footer
  {
    const says = $$('[data-say]');
    const tick = () => {
      const d = new Date(), bye = lineForHour(d.getHours());
      says.forEach(el => { el.dataset.awake = bye; if (!el.dataset.asleep) el.textContent = bye; });
      setTimeout(tick, (60 - d.getSeconds()) * 1000 + 50);
    };
    if (says.length) tick();
  }

  // ---------- the eyes: they look at the pointer, smile when pressed, and close when nothing moves
  {
    const eyes = $$('[data-eyes]'), sleepers = eyes.filter(e => e.dataset.eyes === 'sleepy');
    if (eyes.length && fine && !reduce) {
      let px = innerWidth / 2, py = innerHeight / 2, raf = 0, idle = 0;
      const aim = () => {
        raf = 0;
        eyes.forEach(el => {
          const r = el.getBoundingClientRect();
          if (r.bottom < -300 || r.top > innerHeight + 300) return;
          const dx = px - (r.left + r.width / 2), dy = py - (r.top + r.height / 2), d = Math.hypot(dx, dy) || 1, k = Math.min(1, d / 320);
          el.style.setProperty('--ex', (dx / d * k).toFixed(3)); el.style.setProperty('--ey', (dy / d * k).toFixed(3));
        });
      };
      const say = asleep => sleepers.forEach(el => {
        el.classList.toggle('shut', asleep);
        const line = el.parentElement.querySelector('[data-say]'); if (!line) return;
        if (asleep) { line.dataset.asleep = '1'; line.textContent = 'Shh. NOCTIS is asleep.'; }
        else if (line.dataset.asleep) { delete line.dataset.asleep; line.textContent = line.dataset.awake || 'Sleep well.'; }
      });
      const stir = () => { if (sleepers[0]?.classList.contains('shut')) say(false); clearTimeout(idle); idle = setTimeout(() => say(true), 7000); };
      addEventListener('pointermove', e => { px = e.clientX; py = e.clientY; if (!raf) raf = requestAnimationFrame(aim); stir(); }, { passive: true });
      addEventListener('scroll', () => { if (!raf) raf = requestAnimationFrame(aim); }, { passive: true });
      stir();
    }
    eyes.forEach(el => el.addEventListener('click', () => { el.classList.remove('shut'); el.classList.add('happy'); setTimeout(() => el.classList.remove('happy'), 1300); }));
  }

  // ---------- back to top
  $$('[data-top]').forEach(a => a.addEventListener('click', e => {
    e.preventDefault();
    scrollTo({ top: 0, behavior: reduce ? 'auto' : 'smooth' });
  }));
}
