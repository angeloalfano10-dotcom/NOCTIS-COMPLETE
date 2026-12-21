import { createHash, randomUUID, timingSafeEqual } from 'node:crypto';

// POST /api/waitlist stores one entry per email. Existing finish preferences stay compatible.
const FINISHES = new Set(['sand', 'clay', 'stone', 'charcoal', 'moss', 'bone', 'undecided',
  'oak', 'walnut', 'maple', 'cherry', 'blackoak', 'bamboo']);
const EMAIL_RE = /^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$/;

export function isValidEmail(address) {
  if (typeof address !== 'string' || address.length === 0 || address.length > 254) return false;
  if (!EMAIL_RE.test(address)) return false;
  const [local, domain] = address.split('@');
  if (!local || local.length > 64 || local.startsWith('.') || local.endsWith('.') || local.includes('..')) return false;
  if (!domain || domain.includes('..')) return false;
  return true;
}

export function safeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || !a || !b) return false;
  const ha = createHash('sha256').update(a).digest();
  const hb = createHash('sha256').update(b).digest();
  return timingSafeEqual(ha, hb);
}

export function readAdminKey(req) {
  const headers = req?.headers || {};
  const auth = headers.authorization || headers.Authorization;
  if (typeof auth === 'string' && /^Bearer\s+/i.test(auth)) {
    return auth.replace(/^Bearer\s+/i, '').trim();
  }
  const xKey = headers['x-admin-key'] || headers['X-Admin-Key'];
  if (typeof xKey === 'string') return xKey.trim();
  return '';
}

export function clientIp(req) {
  const headers = req?.headers || {};
  const fwd = headers['x-forwarded-for'] || headers['X-Forwarded-For'];
  if (typeof fwd === 'string' && fwd.trim()) return fwd.split(',')[0].trim();
  const real = headers['x-real-ip'] || headers['X-Real-Ip'];
  if (typeof real === 'string' && real.trim()) return real.trim();
  return req?.socket?.remoteAddress || 'unknown';
}

const RATE_LIMIT_MAX = 10;
const RATE_LIMIT_WINDOW_S = 60;
const RATE_LIMIT_LUA = `
local n = redis.call('INCR', KEYS[1])
if n == 1 then
  redis.call('EXPIRE', KEYS[1], tonumber(ARGV[1]))
end
return n
`;

export function turnstileSiteKey() {
  return process.env.TURNSTILE_SITE_KEY || '';
}

export function isTurnstileEnabled() {
  return Boolean(process.env.TURNSTILE_SITE_KEY && process.env.TURNSTILE_SECRET_KEY);
}

export async function checkRateLimit(execute, scope, req, { max = RATE_LIMIT_MAX, windowSec = RATE_LIMIT_WINDOW_S } = {}) {
  const ipHash = createHash('sha256').update(clientIp(req)).digest('hex').slice(0, 24);
  const key = `rl:${scope}:${ipHash}`;
  const count = await execute(['EVAL', RATE_LIMIT_LUA, '1', key, String(windowSec)]);
  if (typeof count === 'number' && count > max) {
    return { allowed: false, retryAfter: windowSec };
  }
  return { allowed: true };
}

export async function verifyTurnstile(token, req, { secret = process.env.TURNSTILE_SECRET_KEY, fetchImpl = globalThis.fetch } = {}) {
  if (!secret) return { ok: true, skipped: true };
  if (typeof token !== 'string' || !token.trim()) return { ok: false, error: 'captcha' };
  const body = new URLSearchParams({ secret, response: token.trim() });
  const ip = clientIp(req);
  if (ip && ip !== 'unknown') body.set('remoteip', ip);
  try {
    const resp = await fetchImpl('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: body.toString(),
      signal: AbortSignal.timeout(5000),
    });
    if (!resp.ok) return { ok: false, error: 'captcha' };
    const data = await resp.json();
    return { ok: data?.success === true, error: data?.success === true ? undefined : 'captcha' };
  } catch {
    return { ok: false, error: 'captcha' };
  }
}

export async function hscanAll(execute, hashKey, { count = 200, maxPages = 50 } = {}) {
  let cursor = '0';
  const entries = new Map();
  for (let page = 0; page < maxPages; page++) {
    const res = await execute(['HSCAN', hashKey, cursor, 'COUNT', String(count)]);
    if (!Array.isArray(res) || res.length < 2 || !Array.isArray(res[1])) {
      throw new Error('Invalid HSCAN response');
    }
    cursor = String(res[0]);
    for (let i = 0; i + 1 < res[1].length; i += 2) {
      entries.set(String(res[1][i]), res[1][i + 1]);
    }
    if (cursor === '0') break;
  }
  const truncated = cursor !== '0';
  if (truncated) {
    console.warn('hscanAll truncated before reaching cursor 0:', { hashKey, cursor, maxPages, count, seen: entries.size });
  }
  const flat = [];
  for (const [k, v] of entries.entries()) flat.push(k, v);
  if (truncated) flat.truncated = true;
  return flat;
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

const WAITLIST_UPSERT_LUA = `
local added = redis.call('HSETNX', KEYS[1], ARGV[1], ARGV[2])
if added == 1 then
  return {1, ARGV[2]}
end
local raw = redis.call('HGET', KEYS[1], ARGV[1])
if not raw then
  return {0, ARGV[2]}
end
local ok, existing = pcall(cjson.decode, raw)
if not ok or type(existing) ~= 'table' or existing[1] ~= nil then
  return {0, ''}
end
local changed = false
if ARGV[3] ~= '' then
  existing['name'] = ARGV[3]
  changed = true
end
if ARGV[4] ~= 'undecided' then
  existing['finish'] = ARGV[4]
  changed = true
end
existing['email'] = ARGV[1]
local encoded = cjson.encode(existing)
if changed then
  redis.call('HSET', KEYS[1], ARGV[1], encoded)
end
return {0, encoded}
`;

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
export const csvCell = value => {
  const text = String(value ?? '');
  // Quoting alone does not prevent spreadsheet applications from running formulas or DDE pipes.
  const safe = /^[\s]*[=+\-@|]/.test(text) ? "'" + text : text;
  return '"' + safe.replace(/"/g, '""') + '"';
};

// Dependency injection lets preview and tests use the actual validation without touching production data.
export function createWaitlistHandler({
  execute = redis,
  adminKey = () => process.env.ADMIN_KEY,
  welcome = resend,
  now = Date.now,
  turnstile = verifyTurnstile,
  rateLimit = checkRateLimit,
} = {}) {
  return async function handler(req, res) {
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET') {
      if (req.query?.public === 'config') {
        res.setHeader('Cache-Control', 'public, max-age=300');
        return res.status(200).json({ turnstileSiteKey: turnstileSiteKey() || null });
      }
      res.setHeader('Referrer-Policy', 'no-referrer');
      const key = adminKey();
      const provided = readAdminKey(req);
      if (!key || !safeEqual(provided, key)) return res.status(404).end();
      try {
        const stored = await hscanAll(execute, 'waitlist');
        if (stored.truncated) res.setHeader('X-Export-Truncated', 'true');
        const rows = [];
        for (let i = 1; i < stored.length; i += 2) {
          try {
            const row = JSON.parse(stored[i]);
            if (row && typeof row === 'object' && !Array.isArray(row) && typeof row.email === 'string') rows.push(row);
          } catch { /* An invalid legacy row must not break the whole export. */ }
        }
        rows.sort((a, b) => String(b.at).localeCompare(String(a.at)));
        const interestsOf = row => Array.isArray(row.interests) ? row.interests : [];
        if (req.query?.format === 'csv') {
          const csv = ['signed_up,name,email,finish,interests', ...rows.map(row =>
            [row.at, row.name, row.email, row.finish, interestsOf(row).join('; ')].map(csvCell).join(','))].join('\n');
          res.setHeader('Content-Type', 'text/csv; charset=utf-8');
          res.setHeader('Content-Disposition', 'attachment; filename="noctis-waitlist.csv"');
          return res.send(csv);
        }
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        return res.send(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><meta name=robots content=noindex><title>NOCTIS waitlist</title><style>body{font:15px system-ui;background:#0e0c0b;color:#f1ebe2;padding:24px}table{border-collapse:collapse;width:100%}td,th{padding:10px;border-bottom:1px solid #2a2420;text-align:left}th{color:#a99}code{background:#1b171d;padding:2px 6px;border-radius:4px}</style><h1>NOCTIS waitlist: ${rows.length}</h1><p>CSV export requires header auth: <code>curl -H "Authorization: Bearer $ADMIN_KEY" "https://www.offhours.tech/api/waitlist?format=csv"</code></p><table><tr><th>Signed up</th><th>Name</th><th>Email</th><th>Finish</th><th>Interests</th></tr>${rows.map(row => `<tr><td>${escapeHtml(String(row.at || '').slice(0, 16).replace('T', ' '))}</td><td>${escapeHtml(row.name)}</td><td>${escapeHtml(row.email)}</td><td>${escapeHtml(row.finish)}</td><td>${escapeHtml(interestsOf(row).join(', '))}</td></tr>`).join('')}</table>`);
      } catch {
        return res.status(503).json({ error: 'store' });
      }
    }
    if (req.method !== 'POST') {
      res.setHeader('Allow', 'GET, POST');
      return res.status(405).json({ error: 'method' });
    }
    if (rateLimit) {
      try {
        const rl = await rateLimit(execute, 'waitlist', req);
        if (!rl.allowed) {
          res.setHeader('Retry-After', String(rl.retryAfter || 60));
          return res.status(429).json({ error: 'rate_limit' });
        }
      } catch {
        return res.status(503).json({ error: 'store' });
      }
    }
    let body = req.body;
    if (typeof body === 'string') {
      if (Buffer.byteLength(body, 'utf8') > 8192) return res.status(413).json({ error: 'body' });
      try { body = JSON.parse(body); } catch { return res.status(400).json({ error: 'body' }); }
    } else if (body !== undefined && body !== null) {
      let encoded = '';
      try { encoded = JSON.stringify(body); } catch { return res.status(400).json({ error: 'body' }); }
      if (Buffer.byteLength(encoded, 'utf8') > 8192) return res.status(413).json({ error: 'body' });
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return res.status(400).json({ error: 'body' });
    if (body.company) return res.status(200).json({ ok: true }); // honeypot: deliberately discard bot submissions
    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    // Reject rather than truncate: changing an address could save the wrong person's email.
    if (!isValidEmail(email)) return res.status(400).json({ error: 'email' });

    if (turnstile && (turnstile !== verifyTurnstile || isTurnstileEnabled())) {
      const token = body['cf-turnstile-response'] ?? body.turnstileToken;
      const check = await turnstile(token, req);
      if (!check.ok) return res.status(400).json({ error: 'captcha' });
    }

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
      const result = await execute(['EVAL', WAITLIST_UPSERT_LUA, '1', 'waitlist', email, JSON.stringify(entry), entry.name, entry.finish]);
      if (!Array.isArray(result) || (result[0] !== 0 && result[0] !== 1)) {
        throw new Error('Waitlist storage did not confirm the signup');
      }
      added = result[0];
      if (added === 0 && typeof result[1] === 'string' && result[1]) {
        try {
          const parsed = JSON.parse(result[1]);
          if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
            confirmationEntry = { ...parsed, email };
          }
        } catch { /* unreadable legacy row: leave confirmationEntry as default */ }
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
