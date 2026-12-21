import { createHash } from 'node:crypto';
import {
  checkRateLimit,
  csvCell,
  hscanAll,
  isTurnstileEnabled,
  isValidEmail,
  readAdminKey,
  redis,
  safeEqual,
  turnstileSiteKey,
  verifyTurnstile,
} from './waitlist.js';

// POST /api/preorder saves a preorder request: no payment is taken here. One entry per email, so a second
// request from the same address updates the order but keeps its original place in the queue.
// The price list lives on the server, so the total saved never depends on what the page sent.
export const PRICES = { noctis: 80, stickers: 5, cable: 5 };
export const MAX_QTY = 3;
const SOURCES = new Set(['', 'instagram', 'friend', 'school', 'fair', 'search', 'other']);

export function priceOrder({ qty, stickers, cable }) {
  return qty * PRICES.noctis + (stickers ? PRICES.stickers : 0) + (cable ? PRICES.cable : 0);
}

const PREORDER_UPSERT_LUA = `
local added = redis.call('HSETNX', KEYS[1], ARGV[1], ARGV[2])
if added == 1 then
  return {1, ARGV[2]}
end
local raw = redis.call('HGET', KEYS[1], ARGV[1])
local ok_new, incoming = pcall(cjson.decode, ARGV[2])
if not ok_new or type(incoming) ~= 'table' then
  return nil
end
if raw then
  local ok_old, existing = pcall(cjson.decode, raw)
  if ok_old and type(existing) == 'table' and existing[1] == nil then
    if type(existing['at']) == 'string' and existing['at'] ~= '' then
      incoming['at'] = existing['at']
    end
    if (incoming['source'] == nil or incoming['source'] == '') and type(existing['source']) == 'string' then
      incoming['source'] = existing['source']
    end
  end
end
local encoded = cjson.encode(incoming)
redis.call('HSET', KEYS[1], ARGV[1], encoded)
return {0, encoded}
`;

const euro = n => `€${n}`;
// The confirmation email: fixed text. Nothing the visitor typed goes into it except their own order choices,
// which are numbers and yes/no, so the form cannot be used to send someone a message.
export function preorderEmail(order) {
  const lines = [
    `NOCTIS × ${order.qty}: ${euro(order.qty * PRICES.noctis)}`,
    ...(order.stickers ? [`offhours sticker pack: ${euro(PRICES.stickers)}`] : []),
    ...(order.cable ? [`USB-C cable: ${euro(PRICES.cable)}`] : []),
    `Total: ${euro(order.total)}`,
  ];
  const text = [
    'Your NOCTIS preorder is saved.',
    "Thanks for preordering NOCTIS. Nothing has been charged. We'll email you to confirm your order, delivery or pickup, and how to pay. You only pay once you say yes.",
    ...lines,
    "Want to change or cancel it? Just reply to this email.",
    'offhours. Own your off hours. https://www.offhours.tech',
  ].join('\n\n');
  const rows = lines.map((l, i) => {
    const [k, v] = l.split(/: (?=€)/);
    const last = i === lines.length - 1;
    return `<tr><td style="padding:10px 0;font-size:15px;color:#34362f;${last ? 'font-weight:bold;border-top:1px solid #e6e8df' : ''}">${k}</td><td align="right" style="padding:10px 0;font-size:15px;color:#20231b;${last ? 'font-weight:bold;border-top:1px solid #e6e8df' : ''}">${v}</td></tr>`;
  }).join('');
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Your NOCTIS preorder</title></head>
<body style="margin:0;padding:0;background-color:#f2f0eb;color:#20201e;font-family:Arial,Helvetica,sans-serif">
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f2f0eb"><tr><td align="center" style="padding:32px 12px">
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="560" style="width:100%;max-width:560px">
<tr><td bgcolor="#171916" style="padding:36px 40px;border-radius:16px 16px 0 0">
<p style="margin:0 0 20px;font-size:11px;font-weight:bold;letter-spacing:2px;color:#d7b989">PREORDER SAVED</p>
<h1 style="margin:0;font-size:40px;line-height:1.08;font-weight:normal;color:#f4f0e7">Your NOCTIS<br>is reserved<span style="color:#d7b989">.</span></h1>
<p style="margin:18px 0 0;font-size:16px;line-height:1.6;color:#bdc0b5">Nothing has been charged.</p></td></tr>
<tr><td bgcolor="#ffffff" style="padding:30px 40px">
<p style="margin:0 0 20px;font-size:16px;line-height:1.7;color:#34362f">Thanks for preordering NOCTIS. We'll email you to confirm your order, delivery or pickup, and how to pay. You only pay once you say yes.</p>
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%">${rows}</table>
<p style="margin:22px 0 0;font-size:14px;line-height:1.6;color:#656a59">Want to change or cancel it? Just reply to this email.</p></td></tr>
<tr><td bgcolor="#fafaf7" style="padding:22px 40px;border-top:1px solid #e8e9e2;border-radius:0 0 16px 16px;font-size:13px;color:#656a59">Own your off hours. &nbsp;·&nbsp; <a href="https://www.offhours.tech" style="color:#656a59">offhours.tech</a></td></tr>
</table></td></tr></table></body></html>`;
  return { subject: 'Your NOCTIS preorder is saved', text, html };
}

async function resend(order) {
  const key = process.env.RESEND_API_KEY, from = process.env.WAITLIST_FROM;
  if (!key || !from) return false;
  const digest = createHash('sha256').update(JSON.stringify([order.email, order.qty, order.stickers, order.cable, order.updated])).digest('hex');
  const response = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', 'Idempotency-Key': `preorder-${digest}` },
    body: JSON.stringify({ from, to: [order.email], ...preorderEmail(order) }), signal: AbortSignal.timeout(5000),
  });
  if (!response.ok) throw new Error(`Email service returned ${response.status}`);
  return true;
}

const escapeHtml = value => String(value ?? '').replace(/[&<>"']/g, c =>
  ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

export function createPreorderHandler({
  execute = redis,
  adminKey = () => process.env.ADMIN_KEY,
  email = resend,
  now = () => new Date(),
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
      if (req.query?.public === 'count') {
        try {
          const count = await execute(['HLEN', 'preorders']);
          if (typeof count !== 'number' || !Number.isFinite(count) || count < 0) {
            throw new Error('Invalid count response');
          }
          res.setHeader('Cache-Control', 'public, max-age=60');
          return res.status(200).json({ count });
        } catch {
          return res.status(503).json({ error: 'store' });
        }
      }
      res.setHeader('Referrer-Policy', 'no-referrer');
      const key = adminKey();
      const provided = readAdminKey(req);
      if (!key || !safeEqual(provided, key)) return res.status(404).end();
      try {
        const stored = await hscanAll(execute, 'preorders');
        if (stored.truncated) res.setHeader('X-Export-Truncated', 'true');
        const rows = [];
        for (let i = 1; i < stored.length; i += 2) {
          try {
            const row = JSON.parse(stored[i]);
            if (row && typeof row === 'object' && !Array.isArray(row) && typeof row.email === 'string') rows.push(row);
          } catch { /* skip a bad row */ }
        }
        rows.sort((a, b) => String(a.at).localeCompare(String(b.at)));
        const units = rows.reduce((n, r) => n + (Number(r.qty) || 0), 0);
        const cols = ['at', 'updated', 'name', 'email', 'qty', 'stickers', 'cable', 'total', 'source'];
        if (req.query?.format === 'csv') {
          res.setHeader('Content-Type', 'text/csv; charset=utf-8');
          res.setHeader('Content-Disposition', 'attachment; filename="noctis-preorders.csv"');
          return res.send([cols.join(','), ...rows.map(r => cols.map(c => csvCell(r[c])).join(','))].join('\n'));
        }
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        return res.send(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><meta name=robots content=noindex><title>NOCTIS preorders</title><style>body{font:15px system-ui;background:#0e0c0b;color:#f1ebe2;padding:24px}table{border-collapse:collapse;width:100%}td,th{padding:10px;border-bottom:1px solid #2a2420;text-align:left}th{color:#a99}code{background:#1b171d;padding:2px 6px;border-radius:4px}</style><h1>NOCTIS preorders: ${rows.length} people, ${units} units</h1><p>Requests only: nobody has paid yet. CSV export requires header auth: <code>curl -H "Authorization: Bearer $ADMIN_KEY" "https://www.offhours.tech/api/preorder?format=csv"</code></p><table><tr><th>#</th><th>Requested</th><th>Name</th><th>Email</th><th>Units</th><th>Stickers</th><th>Cable</th><th>Total</th><th>Heard from</th></tr>${rows.map((r, i) => `<tr><td>${i + 1}</td><td>${escapeHtml(String(r.at || '').slice(0, 16).replace('T', ' '))}</td><td>${escapeHtml(r.name)}</td><td>${escapeHtml(r.email)}</td><td>${escapeHtml(r.qty)}</td><td>${r.stickers ? 'yes' : ''}</td><td>${r.cable ? 'yes' : ''}</td><td>€${escapeHtml(r.total)}</td><td>${escapeHtml(r.source)}</td></tr>`).join('')}</table>`);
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
        const rl = await rateLimit(execute, 'preorder', req);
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
    if (body.company) return res.status(200).json({ ok: true }); // honeypot
    const address = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    if (!isValidEmail(address)) return res.status(400).json({ error: 'email' });
    const name = typeof body.name === 'string' ? body.name.trim().slice(0, 80) : '';
    if (!name) return res.status(400).json({ error: 'name' });
    const qty = Number(body.qty);
    if (!Number.isInteger(qty) || qty < 1 || qty > MAX_QTY) return res.status(400).json({ error: 'qty' });
    const stickers = body.stickers === true, cable = body.cable === true;
    const source = SOURCES.has(body.source) ? body.source : '';

    if (turnstile && (turnstile !== verifyTurnstile || isTurnstileEnabled())) {
      const token = body['cf-turnstile-response'] ?? body.turnstileToken;
      const check = await turnstile(token, req);
      if (!check.ok) return res.status(400).json({ error: 'captcha' });
    }

    const at = now().toISOString();
    const order = { name, email: address, qty, stickers, cable, total: priceOrder({ qty, stickers, cable }), source, at, updated: at };

    let already = false, saved = order;
    try {
      const result = await execute(['EVAL', PREORDER_UPSERT_LUA, '1', 'preorders', address, JSON.stringify(order)]);
      if (!Array.isArray(result) || (result[0] !== 0 && result[0] !== 1)) {
        throw new Error('Storage did not confirm the preorder');
      }
      already = result[0] === 0;
      if (typeof result[1] === 'string' && result[1]) {
        const parsed = JSON.parse(result[1]);
        if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) saved = parsed;
      }
    } catch {
      return res.status(503).json({ error: 'store' });
    }
    // One email a minute per address at most, so the form can't be used to flood someone's inbox.
    // Release the lock if sending fails so a retry works right away.
    const lockKey = `preorders:mail:${createHash('sha256').update(address).digest('hex')}`;
    let confirmation = 'unavailable';
    let locked = false;
    try {
      const lock = await execute(['SET', lockKey, '1', 'NX', 'EX', 60]);
      if (lock === 'OK') {
        locked = true;
        const sent = await email(saved);
        confirmation = sent ? 'sent' : 'unavailable';
        if (!sent) {
          try { await execute(['DEL', lockKey]); } catch { /* expires in 60s */ }
        }
      } else {
        confirmation = 'recent';
      }
    } catch (error) {
      if (locked) {
        try { await execute(['DEL', lockKey]); } catch { /* expires in 60s */ }
      }
      console.error('Preorder email was not sent:', error.message);
      confirmation = 'failed';
    }
    return res.status(200).json({ ok: true, already, total: saved.total, confirmation });
  };
}

export default createPreorderHandler();
