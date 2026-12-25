// The global nav on every page: on phones the menu button opens a full-screen sheet of links.
export function initNav() {
  const root = document.documentElement;
  const btn = document.querySelector('.menu-btn'), sheet = document.getElementById('sheet');
  if (!btn || !sheet) return;
  const isOpen = () => root.classList.contains('menu-open');
  const set = open => {
    root.classList.toggle('menu-open', open);
    btn.setAttribute('aria-expanded', String(open));
    btn.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    for (const el of document.querySelectorAll('.skip, main, footer')) el.inert = open; // keep Tab inside the menu
    if (open) sheet.querySelector('a')?.focus({ preventScroll: true });
  };
  const foot = document.querySelector('.foot');
  if (foot) {
    let q = 0;
    const tone = () => { q = 0; const r = foot.getBoundingClientRect(), under = r.top <= 40, night = under && r.top + r.height * .22 <= 40; root.classList.toggle('foot-day', under && !night); root.classList.toggle('foot-night', night); };
    const queue = () => { q ||= requestAnimationFrame(tone); };
    addEventListener('scroll', queue, { passive: true }); addEventListener('resize', queue); tone();
  }
  btn.addEventListener('click', () => set(!isOpen()));
  sheet.addEventListener('click', e => { if (e.target.closest('a')) set(false); });
  addEventListener('keydown', e => { if (e.key === 'Escape' && isOpen()) { set(false); btn.focus(); } });
  // the menu button goes away above 1020px (css/noctis.css), so an open menu must close there
  matchMedia('(min-width: 1021px)').addEventListener('change', e => { if (e.matches) set(false); });
}
