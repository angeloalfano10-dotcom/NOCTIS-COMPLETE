import { createHash, randomUUID, timingSafeEqual } from 'node:crypto';

// POST /api/waitlist stores one entry per email. Existing finish preferences stay compatible.
const FINISHES = new Set(['sand', 'clay', 'stone', 'charcoal', 'moss', 'bone', 'undecided',
  'oak', 'walnut', 'maple', 'cherry', 'blackoak', 'bamboo']);
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

// Ten tries a minute are plenty for a person. A school or the Trade Fair can share one internet address, so
// the limit is 40. If the counter itself fails, the visitor is let through: an order matters more than the limit.
const RATE_MAX = 40, RATE_WINDOW_S = 60;
export async function allowRequest(execute, scope, req) {
  const forwarded = req.headers?.['x-forwarded-for'];
  const ip = typeof forwarded === 'string' ? forwarded.split(',')[0].trim() : '';
  if (!ip) return true;
  try {
    const key = `rl:${scope}:${createHash('sha256').update(ip).digest('hex').slice(0, 24)}`;
    await execute(['SET', key, '0', 'NX', 'EX', RATE_WINDOW_S]);
    const count = await execute(['INCR', key]);
    return !(typeof count === 'number' && count > RATE_MAX);
  } catch (error) {
    console.error('Rate limit was skipped:', error.message);
    return true;
  }
}
// Our own pages always send JSON. Anything else is another website posting through a visitor's browser.
export const isJson = req => { const type = req.headers?.['content-type']; return !type || /^application\/json\b/i.test(type); };
export function sameKey(given, key) {
  const hash = value => createHash('sha256').update(String(value ?? '')).digest();
  return Boolean(key) && timingSafeEqual(hash(given), hash(key));
}

export async function redis(command) {
  const url = process.env.KV_REST_API_URL, token = process.env.KV_REST_API_TOKEN;
  if (!url || !token) throw new Error('Waitlist storage is not configured');
  const response = await fetch(url, {
    method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(command), signal: AbortSignal.timeout(8000),
  });
  if (!response.ok) throw new Error(`Waitlist storage returned ${response.status}`);
  const data = await response.json();
  // Redis command failures can arrive with HTTP 200. Never acknowledge an unsaved signup.
  if (data.error || !Object.hasOwn(data, 'result')) throw new Error('Waitlist storage rejected the request');
  return data.result;
}

// The "you're on the list" email goes out through Resend's HTTP API. It stays off until RESEND_API_KEY and
// WAITLIST_FROM (for example "NOCTIS <hello@offhours.tech>") are set. The text is fixed: nothing the visitor
// typed except the colour goes into it, so the form cannot be used to send someone a message.
const COLOURS = { sand: 'Sand', clay: 'Clay', moss: 'Moss', charcoal: 'Charcoal', stone: 'Stone', bone: 'Bone' };
export function welcomeEmail(entry) {
  const colour = COLOURS[entry.finish];
  const swatches = { sand: '#d9cbb1', clay: '#b8775b', moss: '#8a947a', charcoal: '#444749', stone: '#b6b5ac', bone: '#eee9df' };
  const lines = [
    "You're on the list.",
    "Thanks for joining the NOCTIS waitlist. We're making a little more room for better mornings, and we're glad you're here.",
    "We'll email you when there's news about the launch.",
    ...(colour ? [`The colour you picked: ${colour}.`] : []),
    'Free to join. No deposit. No commitment.',
    'Meet NOCTIS: https://www.offhours.tech',
    "Didn't sign up, or want to leave the waitlist? Reply to this email to request removal.",
    'offhours. Own your off hours.',
  ];
  const html = `<!doctype html>
<html lang="en" dir="ltr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>You're on the NOCTIS waitlist</title>
<style>@media only screen and (max-width:600px){.email-pad{padding-left:24px!important;padding-right:24px!important}.email-title{font-size:38px!important}}</style></head>
<body style="margin:0;padding:0;background-color:#f2f0eb;color:#20201e;font-family:Arial,Helvetica,sans-serif;-webkit-text-size-adjust:100%">
<div lang="en" dir="ltr" style="display:none;max-height:0;overflow:hidden;mso-hide:all">Your place is saved. We'll be in touch with news about NOCTIS.</div>
<table lang="en" dir="ltr" role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f2f0eb" style="background-color:#f2f0eb"><tr><td align="center" style="padding:32px 12px">
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="560" style="width:100%;max-width:560px;border-collapse:separate">
<tr><td class="email-pad" bgcolor="#171916" style="padding:30px 40px 0;background-color:#171916;border-radius:16px 16px 0 0">
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>
<td style="font-size:24px;font-weight:bold;letter-spacing:-1px;color:#f4f0e7">offhours<span style="color:#d7b989">.</span></td>
<td align="right" style="font-size:11px;letter-spacing:2px;color:#b8bbaf">NOCTIS</td>
</tr></table></td></tr>
<tr><td class="email-pad" bgcolor="#171916" style="padding:44px 40px 38px;background-color:#171916">
<p style="margin:0 0 20px;font-size:11px;font-weight:bold;letter-spacing:2px;color:#d7b989">WAITLIST CONFIRMED</p>
<h1 class="email-title" style="margin:0;font-size:48px;line-height:1.08;letter-spacing:-2px;font-weight:normal;color:#f4f0e7">You're on<br>the list<span style="color:#d7b989">.</span></h1>
<p style="margin:22px 0 0;font-size:16px;line-height:1.65;color:#bdc0b5">A little more room for better mornings.</p>
</td></tr>
<tr><td class="email-pad" bgcolor="#ffffff" style="padding:34px 40px 0;background-color:#ffffff">
<p style="margin:0 0 18px;font-size:16px;line-height:1.7;color:#34362f">Thanks for joining the NOCTIS waitlist. We're glad you're here.</p>
<p style="margin:0;font-size:16px;line-height:1.7;color:#34362f">We'll email you when there's news about the launch.</p>
${colour ? `<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin-top:26px;border:1px solid #e6e8df;border-radius:10px"><tr>
<td width="44" style="padding:20px 0 20px 20px"><table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td width="32" height="32" bgcolor="${swatches[entry.finish]}" style="width:32px;height:32px;border:1px solid #d0d2c7;border-radius:50%;background-color:${swatches[entry.finish]}">&nbsp;</td></tr></table></td>
<td style="padding:20px 16px"><p style="margin:0 0 5px;font-size:11px;letter-spacing:1.5px;color:#656a59">YOUR CHOSEN COLOUR</p><p style="margin:0;font-size:18px;font-weight:bold;color:#20231b">${colour}</p></td>
</tr></table>` : ''}
</td></tr>
<tr><td class="email-pad" bgcolor="#ffffff" style="padding:28px 40px 34px;background-color:#ffffff">
<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td bgcolor="#253027" style="border-radius:8px;background-color:#253027"><a href="https://www.offhours.tech" style="display:inline-block;padding:16px 26px;font-size:15px;font-weight:bold;line-height:20px;color:#ffffff;text-decoration:none;border:1px solid #253027;border-radius:8px">Meet NOCTIS &nbsp; &rarr;</a></td></tr></table>
<p style="margin:20px 0 0;font-size:13px;line-height:1.6;color:#656a59">Free to join. No deposit. No commitment.</p>
</td></tr>
<tr><td class="email-pad" bgcolor="#fafaf7" style="padding:24px 40px;border-top:1px solid #e8e9e2;background-color:#fafaf7;border-radius:0 0 16px 16px">
<p style="margin:0 0 12px;font-size:13px;font-weight:bold;color:#44483a">Own your off hours.</p>
<p style="margin:0;font-size:13px;line-height:1.7;color:#656a59">Didn't sign up, or want to leave the waitlist?<br>Reply to this email to request removal.</p>
</td></tr>
<tr><td align="center" style="padding:22px 16px 0;font-size:12px;line-height:1.6;color:#64685c"><a href="https://www.offhours.tech" style="color:#64685c;text-decoration:none">offhours.tech</a> &nbsp;&middot;&nbsp; <a href="https://www.offhours.tech/privacy" style="color:#64685c;text-decoration:underline">Privacy</a></td></tr>
</table></td></tr></table></body></html>`;
  return { subject: "You're on the NOCTIS waitlist", text: lines.join('\n\n'), html };
}
async function resend(entry, sendId) {
  const key = process.env.RESEND_API_KEY, from = process.env.WAITLIST_FROM;
  if (!key || !from) return false;
  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST', headers: {
      Authorization: `Bearer ${key}`,
      'Content-Type': 'application/json',
      'Idempotency-Key': `waitlist-welcome-v3-${createHash('sha256').update(entry.email).digest('hex')}-${sendId}`,
    },
    body: JSON.stringify({ from, to: [entry.email], ...welcomeEmail(entry) }), signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Email service returned ${response.status}`);
  return true;
}

async function confirmSignup(entry, execute, welcome, now) {
  const key = `waitlist:welcome:${createHash('sha256').update(entry.email).digest('hex')}`;
  const lock = `${key}:lock`;
  let claimed = false;
  try {
    // Serialize sends per address, while letting people request a fresh confirmation.
    const claim = await execute(['SET', lock, 'pending', 'NX', 'EX', 60]);
    if (claim === null) return { status: 'pending', retryAfter: 60 };
    if (claim !== 'OK') throw new Error('Email delivery claim was not confirmed');
    claimed = true;
    const raw = await execute(['GET', key]);
    let state = null;
    // The previous implementation stored only "sent", without a timestamp.
    if (raw && raw !== 'sent') {
      try { state = JSON.parse(raw); } catch { throw new Error('Invalid email delivery state'); }
    }
    const remaining = state?.status === 'sent' ? 60000 - (now() - state.at) : 0;
    if (remaining > 0) return { status: 'already_sent', retryAfter: Math.ceil(remaining / 1000) };
    // Keep an unfinished attempt's identifier and colour, so retries use the same payload.
    const attempt = state?.status === 'pending' ? state : {
      status: 'pending', sendId: randomUUID(), finish: entry.finish,
    };
    if ((await execute(['SET', key, JSON.stringify(attempt)])) !== 'OK') throw new Error('Email attempt was not saved');
    if (!(await welcome({ ...entry, finish: attempt.finish }, attempt.sendId))) return { status: 'unavailable' };
    if ((await execute(['SET', key, JSON.stringify({ status: 'sent', at: now(), sendId: attempt.sendId })])) !== 'OK') {
      throw new Error('Email delivery status was not saved');
    }
    return { status: 'sent' };
  } catch (error) {
    console.error('Waitlist confirmation was not completed:', error.message);
    return { status: 'failed' };
  } finally {
    if (claimed) {
      try { await execute(['DEL', lock]); } catch { /* The claim expires, allowing another attempt. */ }
    }
  }
}

const escapeHtml = value => String(value ?? '').replace(/[&<>"']/g, char =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]));
const csvCell = value => {
  const text = String(value ?? '');
  // Quoting alone does not prevent spreadsheet applications from running formulas.
  const safe = /^[\s]*[=+\-@]/.test(text) ? "'" + text : text;
  return '"' + safe.replace(/"/g, '""') + '"';
};

// Dependency injection lets preview and tests use the actual validation without touching production data.
export function createWaitlistHandler({ execute = redis, adminKey = () => process.env.ADMIN_KEY, welcome = resend, now = Date.now } = {}) {
  return async function handler(req, res) {
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET') {
      const key = adminKey();
      if (!sameKey(req.query?.key, key)) return res.status(404).end();
      try {
        const stored = await execute(['HGETALL', 'waitlist']);
        if (!Array.isArray(stored)) throw new Error('Invalid waitlist response');
        const rows = [];
        for (let i = 1; i < stored.length; i += 2) {
          try {
            const row = JSON.parse(stored[i]);
            if (row && typeof row === 'object' && typeof row.email === 'string') rows.push(row);
          } catch { /* An invalid legacy row must not break the whole export. */ }
        }
        rows.sort((a, b) => String(b.at).localeCompare(String(a.at)));
        const interestsOf = row => Array.isArray(row.interests) ? row.interests : [];
        if (req.query?.format === 'csv') {
          const csv = ['signed_up,name,email,finish,interests', ...rows.map(row =>
            [row.at, row.name, row.email, row.finish, interestsOf(row).join('; ')].map(csvCell).join(','))].join('\n');
          res.setHeader('Content-Type', 'text/csv; charset=utf-8');
          res.setHeader('Content-Disposition', 'attachment; filename="noctis-waitlist.csv"');
          return res.send('\uFEFF' + csv); // the mark makes Excel read Greek names correctly
        }
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        res.setHeader('Referrer-Policy', 'no-referrer');
        return res.send(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><meta name=robots content=noindex><title>NOCTIS waitlist</title><style>body{font:15px system-ui;background:#0e0c0b;color:#f1ebe2;padding:24px}table{border-collapse:collapse;width:100%}td,th{padding:10px;border-bottom:1px solid #2a2420;text-align:left}th{color:#a99}a{color:#e2bb8c}</style><h1>NOCTIS waitlist: ${rows.length}</h1><p><a href="?key=${encodeURIComponent(key)}&format=csv">Download CSV</a></p><table><tr><th>Signed up</th><th>Name</th><th>Email</th><th>Finish</th><th>Interests</th></tr>${rows.map(row => `<tr><td>${escapeHtml(String(row.at || '').slice(0, 16).replace('T', ' '))}</td><td>${escapeHtml(row.name)}</td><td>${escapeHtml(row.email)}</td><td>${escapeHtml(row.finish)}</td><td>${escapeHtml(interestsOf(row).join(', '))}</td></tr>`).join('')}</table>`);
      } catch {
        return res.status(503).json({ error: 'store' });
      }
    }
    if (req.method !== 'POST') {
      res.setHeader('Allow', 'GET, POST');
      return res.status(405).json({ error: 'method' });
    }
    if (!isJson(req)) return res.status(415).json({ error: 'type' });
    if (!(await allowRequest(execute, 'waitlist', req))) {
      res.setHeader('Retry-After', String(RATE_WINDOW_S));
      return res.status(429).json({ error: 'rate' });
    }
    let body;
    // On Vercel, reading req.body throws when the request is not valid JSON.
    try { body = req.body; } catch { return res.status(400).json({ error: 'body' }); }
    if (typeof body === 'string') {
      if (Buffer.byteLength(body, 'utf8') > 8192) return res.status(413).json({ error: 'body' });
      try { body = JSON.parse(body); } catch { return res.status(400).json({ error: 'body' }); }
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return res.status(400).json({ error: 'body' });
    // Hidden field, filled by bots. Never answer "saved": a browser's autofill could fill it for a real person.
    if (body.hp_check || body.company) return res.status(400).json({ error: 'spam' });
    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    // Reject rather than truncate: changing an address could save the wrong person's email.
    if (email.length > 254 || !EMAIL.test(email)) return res.status(400).json({ error: 'email' });
    const entry = {
      name: typeof body.name === 'string' ? body.name.trim().slice(0, 80) : '',
      email,
      finish: FINISHES.has(body.finish) ? body.finish : 'undecided',
      interests: [...new Set((Array.isArray(body.interests) ? body.interests : [])
        .filter(item => typeof item === 'string').slice(0, 8).map(item => item.trim().slice(0, 40)).filter(Boolean))],
      at: new Date().toISOString(),
    };
    let added;
    let confirmationEntry = entry;
    try {
      added = await execute(['HSETNX', 'waitlist', email, JSON.stringify(entry)]);
      if (added !== 0 && added !== 1) throw new Error('Waitlist storage did not confirm the signup');
      if (added === 0) {
        // Returning addresses keep their place and date. Blank fields never erase saved details.
        const changes = {};
        if (entry.name) changes.name = entry.name;
        if (entry.finish !== 'undecided') changes.finish = entry.finish;
        let existing = null;
        try { existing = JSON.parse(await execute(['HGET', 'waitlist', email])); } catch { /* unreadable legacy row: leave it alone */ }
        if (existing && typeof existing === 'object' && !Array.isArray(existing)) {
          confirmationEntry = { ...existing, ...changes, email };
          if (Object.keys(changes).length) {
            await execute(['HSET', 'waitlist', email, JSON.stringify({ ...existing, ...changes })]);
          }
        }
      }
    } catch {
      return res.status(503).json({ error: 'store' });
    }
    // An email failure does not discard the saved place. Repeat requests have a short cooldown.
    const result = await confirmSignup(confirmationEntry, execute, welcome, now);
    if (execute === redis) console.info('Waitlist signup handled:', { already: added === 0, confirmation: result.status });
    return res.status(200).json({ ok: true, already: added === 0, confirmation: result.status,
      ...(result.retryAfter ? { retryAfter: result.retryAfter } : {}) });
  };
}

export default createWaitlistHandler();
