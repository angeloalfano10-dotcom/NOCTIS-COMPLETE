// The /preorder page: the live total, and the form that posts a preorder request to /api/preorder.
// Prices here are for showing only: the server works the total out again from its own price list.
const PRICES = { noctis: 80, stickers: 5, cable: 5 }, MAX = 3;
const $ = s => document.querySelector(s);
const form = $('#poForm');

function mountTurnstile(targetForm, configUrl) {
  let token = '';
  let widgetId = null;
  fetch(configUrl)
    .then(r => (r.ok ? r.json() : null))
    .then(cfg => {
      const sitekey = cfg?.turnstileSiteKey;
      if (typeof sitekey !== 'string' || !sitekey.trim()) return;
      const host = document.createElement('div');
      host.className = 'turnstile-wrap';
      host.style.marginTop = '16px';
      const anchor = targetForm.querySelector('.submit');
      if (anchor?.parentNode) anchor.parentNode.insertBefore(host, anchor);
      else targetForm.append(host);
      const renderWidget = () => {
        if (!window.turnstile || widgetId !== null) return;
        widgetId = window.turnstile.render(host, {
          sitekey: sitekey.trim(),
          theme: 'dark',
          callback: t => { token = t || ''; },
          'expired-callback': () => { token = ''; },
          'error-callback': () => { token = ''; },
        });
      };
      if (window.turnstile) { renderWidget(); return; }
      const existing = document.querySelector('script[data-turnstile]');
      if (existing) { existing.addEventListener('load', renderWidget, { once: true }); return; }
      const script = document.createElement('script');
      script.src = 'https://challenges.cloudflare.com/turnstile/api.js?render=explicit';
      script.async = true;
      script.defer = true;
      script.dataset.turnstile = '1';
      script.addEventListener('load', renderWidget, { once: true });
      document.head.append(script);
    })
    .catch(() => { /* optional captcha when unconfigured */ });
  return {
    getToken: () => token || targetForm.querySelector('[name="cf-turnstile-response"]')?.value || '',
    reset: () => {
      token = '';
      if (widgetId !== null && window.turnstile?.reset) window.turnstile.reset(widgetId);
    },
  };
}

const EMAIL_RE = /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$/;
const isValidEmail = a => typeof a === 'string' && a.length > 0 && a.length <= 254 && EMAIL_RE.test(a) && !a.includes('..');

if (form) {
  const captcha = mountTurnstile(form, '/api/preorder?public=config');
  const countEl = $('#poCount');
  if (countEl) {
    fetch('/api/preorder?public=count')
      .then(r => (r.ok ? r.json() : null))
      .then(j => {
        if (j && Number.isInteger(j.count) && j.count > 0) {
          countEl.textContent = `${j.count} ${j.count === 1 ? 'person has' : 'people have'} reserved a spot in Batch 1.`;
          countEl.hidden = false;
        }
      })
      .catch(() => { /* optional social proof */ });
  }
  const qtyIn = $('#fQty'), qtyOut = $('#qtyOut'), down = $('#qtyDown'), up = $('#qtyUp');
  const stickers = $('#fStickers'), cable = $('#fCable');
  const btn = $('#submitBtn'), line = $('#msgline'), email = $('#fEmail'), name = $('#fName');
  const done = $('#done');
  const euro = n => '€' + n;
  const state = () => ({ qty: +qtyIn.value, stickers: stickers.checked, cable: cable.checked });
  const total = s => s.qty * PRICES.noctis + (s.stickers ? PRICES.stickers : 0) + (s.cable ? PRICES.cable : 0);

  // a preorder link can carry a choice: /preorder?qty=2&cable=1
  const q = new URLSearchParams(location.search);
  if (+q.get('qty') >= 1 && +q.get('qty') <= MAX) qtyIn.value = String(+q.get('qty') | 0);
  if (q.get('stickers') === '1') stickers.checked = true;
  if (q.get('cable') === '1') cable.checked = true;

  const label = () => btn.querySelector('span');
  function render() {
    const s = state(), t = total(s);
    qtyOut.textContent = s.qty;
    down.disabled = s.qty <= 1; up.disabled = s.qty >= MAX;
    $('#sumQty').textContent = '× ' + s.qty;
    $('#sumNoctis').textContent = euro(s.qty * PRICES.noctis);
    $('#sumStickersRow').hidden = !s.stickers;
    $('#sumCableRow').hidden = !s.cable;
    $('#sumTotal').textContent = euro(t);
    if (!btn.disabled) label().textContent = 'Preorder for ' + euro(t);
  }
  down.addEventListener('click', () => { qtyIn.value = Math.max(1, +qtyIn.value - 1); render(); });
  up.addEventListener('click', () => { qtyIn.value = Math.min(MAX, +qtyIn.value + 1); render(); });
  stickers.addEventListener('change', render);
  cable.addEventListener('change', render);
  render();

  const clear = el => () => { el.removeAttribute('aria-invalid'); line.textContent = ''; line.classList.remove('err'); };
  email.addEventListener('input', clear(email)); name.addEventListener('input', clear(name));
  const fail = msg => {
    line.textContent = msg; line.classList.add('err');
    btn.disabled = false; form.removeAttribute('aria-busy'); render();
  };

  form.addEventListener('submit', async e => {
    e.preventDefault(); if (btn.disabled) return;
    if (!name.value.trim()) { name.setAttribute('aria-invalid', 'true'); fail('Please add your first name.'); name.focus(); return; }
    const addr = email.value.trim();
    if (!isValidEmail(addr) || !email.validity.valid) {
      email.setAttribute('aria-invalid', 'true'); fail('Enter a valid email address, like you@example.com.'); email.focus(); return;
    }
    const s = state();
    btn.disabled = true; label().textContent = 'Reserving…'; form.setAttribute('aria-busy', 'true');
    line.classList.remove('err'); line.textContent = '';
    const ctrl = new AbortController(), timer = setTimeout(() => ctrl.abort(), 30000);
    try {
      const payload = { ...s, name: name.value.trim(), email: addr, source: $('#fSource').value, company: $('#fCo').value };
      const ct = captcha.getToken();
      if (ct) payload['cf-turnstile-response'] = ct;
      const r = await fetch('/api/preorder', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, signal: ctrl.signal,
        body: JSON.stringify(payload),
      });
      if (r.status === 429) { fail('Too many attempts. Please wait a minute, then try again.'); return; }
      if (r.status === 400) {
        const jErr = await r.json().catch(() => ({}));
        if (jErr.error === 'name') { name.setAttribute('aria-invalid', 'true'); fail('Please add your first name.'); name.focus(); return; }
        if (jErr.error === 'email') { email.setAttribute('aria-invalid', 'true'); fail('Enter a valid email address, like you@example.com.'); email.focus(); return; }
        if (jErr.error === 'qty') { fail('Choose between 1 and ' + MAX + ' units.'); return; }
        if (jErr.error === 'captcha') { captcha.reset(); fail('Please complete the verification check and try again.'); return; }
        fail('Please check your details and try again.'); return;
      }
      if (!r.ok) throw new Error('save');
      const j = await r.json(); if (j.ok !== true) throw new Error('unconfirmed');
      const sum = $('#doneSum');
      sum.innerHTML = $('.po-form .po-summary').innerHTML;
      sum.querySelectorAll('[id]').forEach(el => el.removeAttribute('id'));
      sum.querySelector('.po-small')?.remove();
      const statusNote = j.confirmation === 'sent'
        ? 'Check your inbox for a copy, and we’ll email you to confirm your order, delivery and how to pay.'
        : j.confirmation === 'failed'
          ? 'We couldn’t send your confirmation email right now, so please save this page or write to hello@offhours.tech if you’d like a copy.'
          : j.confirmation === 'recent'
            ? 'A confirmation copy was already sent less than a minute ago. We’ll email you when your order is ready.'
            : 'We’ll email you to confirm your order, delivery and how to pay.';
      $('#doneText').textContent = j.already
        ? `We’ve updated your preorder. Nothing has been charged. ${statusNote}`
        : `Thanks! Nothing has been charged. ${statusNote}`;
      form.hidden = true;
      document.querySelectorAll('.po-price,.po-paynote').forEach(el => { el.hidden = true; });
      done.hidden = false; done.focus();
    } catch (err) {
      fail(err.name === 'AbortError' ? 'That took too long. Check your connection and try again.' : 'We couldn’t save your preorder. Please try again, or email hello@offhours.tech.');
    } finally { clearTimeout(timer); form.removeAttribute('aria-busy'); }
  });

  // the dock on phones: shown once the order panel has scrolled away, hidden when it is back on screen
  const dock = $('#dock'), panel = $('.po-panel');
  if (dock && panel && 'IntersectionObserver' in window) {
    new IntersectionObserver(([en]) => {
      const show = !en.isIntersecting && done.hidden;
      dock.classList.toggle('show', show); dock.setAttribute('aria-hidden', String(!show));
      dock.querySelector('a').tabIndex = show ? 0 : -1;
    }).observe(panel);
  }
}
