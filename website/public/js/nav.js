// The global nav on every page: on phones the menu button opens a full-screen dialog sheet of links.
export function initNav() {
  const root = document.documentElement;
  const btn = document.querySelector('.menu-btn'), sheet = document.getElementById('sheet');
  if (!btn || !sheet) return;
  sheet.setAttribute('role', 'dialog');
  sheet.setAttribute('aria-modal', 'true');
  sheet.setAttribute('aria-label', sheet.getAttribute('aria-label') || 'Menu');
  sheet.setAttribute('aria-hidden', 'true');

  const isOpen = () => root.classList.contains('menu-open');
  const focusables = () => [...sheet.querySelectorAll('a[href], button:not([disabled]), [tabindex]:not([tabindex="-1"])')];
  const set = (open, { restoreFocus = false } = {}) => {
    const wasOpen = isOpen();
    root.classList.toggle('menu-open', open);
    btn.setAttribute('aria-expanded', String(open));
    btn.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
    sheet.setAttribute('aria-hidden', String(!open));
    if (open) focusables()[0]?.focus({ preventScroll: true });
    else if (wasOpen && restoreFocus) btn.focus();
  };
  btn.addEventListener('click', () => {
    const next = !isOpen();
    set(next, { restoreFocus: !next });
  });
  sheet.addEventListener('click', e => { if (e.target.closest('a')) set(false, { restoreFocus: false }); });
  addEventListener('keydown', e => {
    if (!isOpen()) return;
    if (e.key === 'Escape') {
      e.preventDefault();
      set(false, { restoreFocus: true });
      return;
    }
    if (e.key === 'Tab') {
      const els = focusables();
      if (!els.length) return;
      const first = els[0], last = els[els.length - 1];
      if (e.shiftKey && (document.activeElement === first || !sheet.contains(document.activeElement))) {
        e.preventDefault();
        last.focus();
      } else if (!e.shiftKey && (document.activeElement === last || !sheet.contains(document.activeElement))) {
        e.preventDefault();
        first.focus();
      }
    }
  });
  matchMedia('(min-width: 834px)').addEventListener('change', e => { if (e.matches) set(false); });
}
