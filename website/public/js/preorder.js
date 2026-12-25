// The /preorder page: the live total, and the form that posts a preorder request to /api/preorder.
// Prices here are for showing only: the server works the total out again from its own price list.
const PRICES = { noctis: 80, stickers: 5, cable: 5 }, MAX = 3;
const $ = s => document.querySelector(s);
const form = $('#poForm');

if (form) {
  const qtyIn = $('#fQty'), qtyOut = $('#qtyOut'), down = $('#qtyDown'), up = $('#qtyUp');
  const stickers = $('#fStickers'), cable = $('#fCable');
  const btn = $('#submitBtn'), line = $('#msgline'), email = $('#fEmail'), name = $('#fName');
  const done = $('#done');
  const euro = n => '€' + n;
  const state = () => ({ qty: +qtyIn.value, stickers: stickers.checked, cable: cable.checked });
  const total = s => s.qty * PRICES.noctis + (s.stickers ? PRICES.stickers : 0) + (s.cable ? PRICES.cable : 0);

  // Coming back from another page (the privacy link, for example) keeps the order as it was.
  const memory = {
    get: () => { try { return JSON.parse(sessionStorage.getItem('oh.order')) || null; } catch { return null; } },
    set: v => { try { v ? sessionStorage.setItem('oh.order', JSON.stringify(v)) : sessionStorage.removeItem('oh.order'); } catch { /* private mode */ } },
  };
  const kept = memory.get();
  if (kept) {
    if ([1, 2, 3].includes(kept.qty)) qtyIn.value = String(kept.qty);
    stickers.checked = kept.stickers === true; cable.checked = kept.cable === true;
  }

  // a preorder link can carry a choice: /preorder?qty=2&cable=1
  const q = new URLSearchParams(location.search);
  const requested = Number(q.get('qty'));
  if (Number.isInteger(requested) && requested >= 1 && requested <= MAX) qtyIn.value = String(requested);
  if (q.get('stickers') === '1') stickers.checked = true;
  if (q.get('cable') === '1') cable.checked = true;

  const label = () => btn.querySelector('span');
  function render() {
    const s = state(), t = total(s);
    qtyOut.textContent = s.qty; memory.set(s);
    const focused = document.activeElement;
    down.disabled = s.qty <= 1; up.disabled = s.qty >= MAX;
    // a button that switches itself off must not drop keyboard focus
    if (focused === up && up.disabled) down.focus(); else if (focused === down && down.disabled) up.focus();
    $('#sumQty').textContent = '× ' + s.qty;
    $('#sumNoctis').textContent = euro(s.qty * PRICES.noctis);
    $('#sumStickersRow').hidden = !s.stickers;
    $('#sumCableRow').hidden = !s.cable;
    $('#sumTotal').textContent = euro(t);
    if (!btn.disabled) label().textContent = 'Reserve ' + s.qty + ' · €0 today';
  }
  down.addEventListener('click', () => { qtyIn.value = Math.max(1, +qtyIn.value - 1); render(); });
  up.addEventListener('click', () => { qtyIn.value = Math.min(MAX, +qtyIn.value + 1); render(); });
  stickers.addEventListener('change', render);
  cable.addEventListener('change', render);
  render();
  addEventListener('pageshow', () => { if (!btn.disabled) render(); }); // the browser may put old ticks back

  const clear = el => () => { el.removeAttribute('aria-invalid'); line.textContent = ''; line.classList.remove('err'); };
  email.addEventListener('input', clear(email)); name.addEventListener('input', clear(name));
  // Freeze all choices, including quantity, until the saved request is confirmed.
  const setSaving = saving => {
    form.querySelectorAll('fieldset').forEach(group => { group.disabled = saving; });
    btn.disabled = saving;
    if (saving) {
      form.setAttribute('aria-busy', 'true');
      label().textContent = 'Reserving…';
    } else {
      form.removeAttribute('aria-busy');
      render();
    }
  };
  const fail = msg => {
    line.textContent = msg; line.classList.add('err');
    setSaving(false);
  };
  // The button can be below the screen when someone sends with the keyboard: bring the message into view.
  const failToSend = msg => { fail(msg); btn.focus({ preventScroll: true }); line.scrollIntoView({ block: 'center' }); };

  form.addEventListener('submit', async e => {
    e.preventDefault(); if (btn.disabled) return;
    if (!name.value.trim()) { name.setAttribute('aria-invalid', 'true'); fail('Please add your first name.'); name.focus(); return; }
    const addr = email.value.trim();
    if (addr.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(addr) || !email.validity.valid) {
      email.setAttribute('aria-invalid', 'true'); fail('Enter a valid email address, like you@example.com.'); email.focus(); return;
    }
    const s = state();
    const request = { ...s, name: name.value.trim(), email: addr, source: $('#fSource').value, hp_check: $('#fCo').value };
    // Capture the receipt before waiting; browsers can restore form values during navigation.
    const receipt = form.querySelector('.po-summary').cloneNode(true);
    receipt.querySelectorAll('[id]').forEach(el => el.removeAttribute('id'));
    receipt.querySelector('.po-small')?.remove();
    setSaving(true);
    line.classList.remove('err'); line.textContent = '';
    const ctrl = new AbortController(), timer = setTimeout(() => ctrl.abort(), 30000);
    try {
      const r = await fetch('/api/preorder', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, signal: ctrl.signal,
        body: JSON.stringify(request),
      });
      if (r.status === 429) { failToSend('Too many attempts. Please wait a minute, then try again.'); return; }
      if (!r.ok) throw new Error('save');
      const j = await r.json(); if (j.ok !== true) throw new Error('unconfirmed');
      const sum = $('#doneSum');
      if (j.total !== undefined && j.total !== total(s)) {
        // An old cached price list must never override what the server actually saved.
        sum.textContent = 'We’ll confirm your total by email before you decide. Due today: €0.';
      } else {
        sum.replaceChildren(...receipt.children);
      }
      memory.set(null);
      const copy = {
        sent: `We’ve sent a copy to ${addr}.`,
        recent: `We sent a copy to ${addr} less than a minute ago.`,
      }[j.confirmation] || `We couldn’t send a copy to ${addr} just now, but your order is saved.`;
      $('#doneText').textContent = (j.already ? 'This replaces your earlier preorder. ' : 'Thanks! ')
        + `Nothing has been charged. ${copy} We’ll email you to confirm your order, delivery and how to pay. `
        + 'Wrong address, or no email? Write to hello@offhours.tech.';
      form.hidden = true;
      document.querySelectorAll('.po-price,.po-paynote,.po-go').forEach(el => { el.hidden = true; });
      done.hidden = false; done.focus();
      updateDock(false);
    } catch (err) {
      failToSend(err.name === 'AbortError' ? 'We couldn’t confirm your request in time. Retry with the same email to avoid a duplicate.' : 'We couldn’t confirm your preorder. Retry with the same email or contact hello@offhours.tech.');
    } finally { clearTimeout(timer); form.removeAttribute('aria-busy'); }
  });

  // the dock on phones: shown once the order panel has scrolled away, hidden when it is back on screen
  const dock = $('#dock'), panel = $('.po-panel');
  function updateDock(show) {
    if (!dock) return;
    dock.classList.toggle('show', show);
    dock.setAttribute('aria-hidden', String(!show));
    dock.querySelector('a').tabIndex = show ? 0 : -1;
  }
  if (dock && panel && 'IntersectionObserver' in window) {
    new IntersectionObserver(([en]) => updateDock(!en.isIntersecting && done.hidden)).observe(panel);
  }

  // Don't expose a form until it can submit privately; the email fallback works without JS.
  $('#poFallback').hidden = true;
  form.hidden = false;
  $('.po-go').hidden = false;
}
