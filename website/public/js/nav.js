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
    if (open) sheet.querySelector('a')?.focus({ preventScroll: true });
  };
  btn.addEventListener('click', () => set(!isOpen()));
  sheet.addEventListener('click', e => { if (e.target.closest('a')) set(false); });
  addEventListener('keydown', e => { if (e.key === 'Escape' && isOpen()) { set(false); btn.focus(); } });
  matchMedia('(min-width: 834px)').addEventListener('change', e => { if (e.matches) set(false); });
}
