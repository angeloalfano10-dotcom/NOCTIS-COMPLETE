// The waitlist form, shared by the home page and /join. Posts to /api/waitlist.
// hide: extra elements to hide once the place is saved (the form's heading on /join).
const EMAIL_RE = /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$/;
const isValidEmail = a => typeof a === 'string' && a.length > 0 && a.length <= 254 && EMAIL_RE.test(a) && !a.includes('..');

export function mountTurnstile(form, configUrl) {
  let token = '';
  let widgetId = null;
  let active = false;
  fetch(configUrl)
    .then(r => (r.ok ? r.json() : null))
    .then(cfg => {
      const sitekey = cfg?.turnstileSiteKey;
      if (typeof sitekey !== 'string' || !sitekey.trim()) return;
      active = true;
      const host = document.createElement('div');
      host.className = 'turnstile-wrap';
      host.style.marginTop = '16px';
      const anchor = form.querySelector('.submit');
      if (anchor?.parentNode) anchor.parentNode.insertBefore(host, anchor);
      else form.append(host);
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
    getToken: () => token || form.querySelector('[name="cf-turnstile-response"]')?.value || '',
    isActive: () => active,
    reset: () => {
      token = '';
      if (widgetId !== null && window.turnstile?.reset) window.turnstile.reset(widgetId);
    },
  };
}

export function initWaitlist(form, { hide = [] } = {}) {
  if (!form) return;
  const captcha = mountTurnstile(form, '/api/waitlist?public=config');
  const $ = s => document.querySelector(s);
  const line = $('#msgline'), btn = $('#submitBtn'), email = $('#fEmail'), done = $('#done');
  const radios = [...form.querySelectorAll('input[name=finish]')];
  const label = btn.querySelector('span').textContent;
  const resendBtn = document.createElement('button');
  resendBtn.type = 'button'; resendBtn.className = 'btn btn-o'; resendBtn.style.marginTop = '20px';
  done.append(resendBtn);
  let resendTimer;
  const offerResend = seconds => {
    clearTimeout(resendTimer);
    const readyAt = Date.now() + seconds * 1000;
    const tick = () => {
      const remaining = Math.max(0, Math.ceil((readyAt - Date.now()) / 1000));
      resendBtn.disabled = remaining > 0;
      resendBtn.textContent = remaining ? `Resend email in ${remaining}s` : 'Send confirmation again';
      if (remaining) resendTimer = setTimeout(tick, 1000);
    };
    tick();
  };
  resendBtn.addEventListener('click', () => {
    done.hidden = true; form.hidden = false;
    hide.forEach(el => { if (el) el.hidden = false; });
    btn.disabled = false; btn.querySelector('span').textContent = label;
    form.requestSubmit();
  });
  const fail = msg => {
    line.textContent = msg; line.classList.add('err');
    btn.disabled = false; btn.querySelector('span').textContent = label; form.removeAttribute('aria-busy');
  };
  email.addEventListener('input', () => { email.removeAttribute('aria-invalid'); line.textContent = ''; line.classList.remove('err'); });

  form.addEventListener('submit', async e => {
    e.preventDefault(); if (btn.disabled) return;
    const addr = email.value.trim();
    if (!isValidEmail(addr) || !email.validity.valid) {
      email.setAttribute('aria-invalid', 'true'); fail('Enter a valid email address, like you@example.com.'); email.focus(); return;
    }
    btn.disabled = true; btn.querySelector('span').textContent = 'Joining…'; form.setAttribute('aria-busy', 'true');
    line.classList.remove('err'); line.textContent = 'Saving your place…';
    const ctrl = new AbortController(), timer = setTimeout(() => ctrl.abort(), 60000);
    try {
      const payload = { name: $('#fName').value.trim(), email: addr, finish: (radios.find(x => x.checked) || {}).value || 'undecided', interests: [], company: $('#fCo').value };
      const ct = captcha.getToken();
      if (ct) payload['cf-turnstile-response'] = ct;
      const r = await fetch('/api/waitlist', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, signal: ctrl.signal,
        body: JSON.stringify(payload),
      });
      if (r.status === 429) { fail('Too many attempts. Please wait a minute, then try again.'); return; }
      if (r.status === 400) {
        const jErr = await r.json().catch(() => ({}));
        if (jErr.error === 'captcha') { captcha.reset(); fail('Please complete the verification check and try again.'); return; }
        fail('Enter a valid email address, like you@example.com.'); return;
      }
      if (!r.ok) throw new Error('save');
      const j = await r.json(); if (j.ok !== true) throw new Error('unconfirmed');
      if (j.confirmation === 'sent') {
        done.querySelector('p').textContent = 'Your place is saved. Check your inbox for your NOCTIS confirmation email.';
      } else if (j.confirmation === 'failed' || j.confirmation === 'unavailable') {
        line.textContent = 'Your place is saved, but we couldn’t send your confirmation email. Please try again in a moment.';
        btn.disabled = false; btn.querySelector('span').textContent = 'Try sending my confirmation again';
        return;
      } else if (j.confirmation === 'pending') {
        done.querySelector('p').textContent = 'Your place is saved. Please check your inbox in a moment.';
      } else if (j.confirmation === 'already_sent') {
        done.querySelector('p').textContent = 'A confirmation was sent less than a minute ago. Check your inbox and spam folder, or request another copy when the button below is ready.';
      } else if (j.already) {
        done.querySelector('p').textContent = 'You’re already on the list. We’ll email you when there’s news about NOCTIS.';
      }
      offerResend(Number.isFinite(j.retryAfter) ? Math.max(1, j.retryAfter) : 60);
      form.hidden = true; hide.forEach(el => { if (el) el.hidden = true; });
      done.hidden = false; done.focus(); line.textContent = '';
    } catch (err) {
      fail(err.name === 'AbortError' ? 'That took too long. Check your connection and try again.' : 'We couldn’t save your place. Please try again in a moment.');
    } finally { clearTimeout(timer); form.removeAttribute('aria-busy'); }
  });
}
