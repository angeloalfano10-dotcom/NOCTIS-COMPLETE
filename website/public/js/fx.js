// What every page shares: the visitor's own time (said in the footer), the eyes that follow the
// pointer and fall asleep, and back to top. No dependencies.

const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const pad = n => String(n).padStart(2, '0');

// ---------- headlines rise line by line: each line (split at <br>) goes into its own mask
export function splitLines(els) {
  els.forEach(h => {
    if (h.querySelector('.ln')) return;
    h.innerHTML = h.innerHTML.split(/<br\s*\/?>/i).map((l, i) => `<span class="ln" style="--li:${i}"><span>${l.trim()}</span></span>`).join('');
  });
}

// ---------- numbers count up to their value once they are on screen
export function countUp(el) {
  const n = +el.dataset.n, t0 = performance.now();
  el.textContent = '0';
  const step = now => {
    const t = Math.min(1, (now - t0) / 1600);
    el.textContent = Math.round(n * (1 - Math.pow(1 - t, 4)));
    if (t < 1) requestAnimationFrame(step);
  };
  requestAnimationFrame(step);
}

// ---------- what NOCTIS would say about the hour: one sentence, like everything it says
const NOW = [
  [5, 'Good morning.', 'Have a good day.'],
  [12, 'Good afternoon.', 'Enjoy your afternoon.'],
  [18, 'Nearly off hours.', 'Have a calm evening.'],
  [22, 'Time to put the phone down.', 'Goodnight.'],
];
function lines(h) {
  if (h < 5) return ['You should be asleep.', 'Go to sleep. We’ll be here.'];
  let pick = NOW[0];
  for (const row of NOW) if (h >= row[0]) pick = row;
  return [pick[1], pick[2]];
}

export function initFx({ reduce = false } = {}) {
  const fine = matchMedia('(hover: hover) and (pointer: fine)').matches;

  // ---------- the time: a clock in the nav whose colon blinks, and the lines that mention it
  {
    const clocks = $$('[data-clock]'), nows = $$('[data-now]'), says = $$('[data-say]');
    clocks.forEach(c => { c.innerHTML = '<span></span><span class="colon"><i></i><i></i></span><span></span>'; c.classList.add('on'); });
    const tick = () => {
      const d = new Date(), h = d.getHours(), hh = pad(h), mm = pad(d.getMinutes());
      const [now, bye] = lines(h);
      clocks.forEach(c => { c.firstChild.textContent = hh; c.lastChild.textContent = mm; });
      nows.forEach(el => { el.textContent = `It’s ${hh}:${mm}. ${now}`; });
      says.forEach(el => { el.dataset.awake = bye; if (!el.dataset.asleep) el.textContent = bye; });
      setTimeout(tick, (60 - d.getSeconds()) * 1000 + 50);
    };
    if (clocks.length || nows.length || says.length) tick();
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
