import { createHash } from 'node:crypto';
import { allowRequest, isJson, redis, sameKey } from './waitlist.js';

// POST /api/preorder saves a preorder request: no payment is taken here. One entry per email, so a second
// request from the same address updates the order but keeps its original place in the queue.
// The price list lives on the server, so the total saved never depends on what the page sent.
export const PRICES = { noctis: 80, stickers: 5, cable: 5 };
export const MAX_QTY = 3;
const KEEP_VERSIONS = 10;
const SOURCES = new Set(['', 'instagram', 'friend', 'school', 'fair', 'search', 'other']);
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export function priceOrder({ qty, stickers, cable }) {
  return qty * PRICES.noctis + (stickers ? PRICES.stickers : 0) + (cable ? PRICES.cable : 0);
}

// Keep this in step with the shipping text on the website.
export const SHIPPING = "Batch 1 is planned for Q1 2027. That's our target, and we'll confirm your date before you pay.";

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
    SHIPPING,
    'See how setup works: https://www.offhours.tech/setup',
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
<h1 style="margin:0;font-size:40px;line-height:1.08;font-weight:normal;color:#f4f0e7">Your preorder<br>is saved<span style="color:#d7b989">.</span></h1>
<p style="margin:18px 0 0;font-size:16px;line-height:1.6;color:#bdc0b5">Nothing has been charged.</p></td></tr>
<tr><td bgcolor="#ffffff" style="padding:30px 40px">
<p style="margin:0 0 20px;font-size:16px;line-height:1.7;color:#34362f">Thanks for preordering NOCTIS. We'll email you to confirm your order, delivery or pickup, and how to pay. You only pay once you say yes.</p>
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%">${rows}</table>
<p style="margin:22px 0 0;font-size:16px;line-height:1.7;color:#34362f">${SHIPPING}</p>
<p style="margin:14px 0 0;font-size:16px;line-height:1.7"><a href="https://www.offhours.tech/setup" style="color:#20231b">See how setup works</a></p>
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
const csvCell = value => {
  const text = String(value ?? '');
  const safe = /^[\s]*[=+\-@]/.test(text) ? "'" + text : text;
  return '"' + safe.replace(/"/g, '""') + '"';
};

export function createPreorderHandler({ execute = redis, adminKey = () => process.env.ADMIN_KEY, email = resend, now = () => new Date() } = {}) {
  return async function handler(req, res) {
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET') {
      const key = adminKey();
      if (!sameKey(req.query?.key, key)) return res.status(404).end();
      try {
        const stored = await execute(['HGETALL', 'preorders']);
        if (!Array.isArray(stored)) throw new Error('Invalid preorder response');
        const rows = [];
        for (let i = 1; i < stored.length; i += 2) {
          try { const row = JSON.parse(stored[i]); if (row && typeof row.email === 'string') rows.push(row); } catch { /* skip a bad row */ }
        }
        rows.sort((a, b) => String(a.at).localeCompare(String(b.at)));
        const units = rows.reduce((n, r) => n + (Number(r.qty) || 0), 0);
        const cols = ['at', 'updated', 'name', 'email', 'qty', 'stickers', 'cable', 'total', 'source'];
        // What the order was before it was sent again, newest first, so a mistaken change can be put right.
        const before = r => (Array.isArray(r.history) ? r.history : []).slice().reverse()
          .map(h => `${h.qty} for €${h.total} (${h.name}, ${String(h.updated || h.at || '').slice(0, 10)})`).join('; ');
        if (req.query?.format === 'csv') {
          res.setHeader('Content-Type', 'text/csv; charset=utf-8');
          res.setHeader('Content-Disposition', 'attachment; filename="noctis-preorders.csv"');
          return res.send('\uFEFF' + [[...cols, 'earlier'].join(','), ...rows.map(r => [...cols.map(c => r[c]), before(r)].map(csvCell).join(','))].join('\n'));
        }
        res.setHeader('Content-Type', 'text/html; charset=utf-8');
        res.setHeader('Referrer-Policy', 'no-referrer');
        return res.send(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><meta name=robots content=noindex><title>NOCTIS preorders</title><style>body{font:15px system-ui;background:#0e0c0b;color:#f1ebe2;padding:24px}table{border-collapse:collapse;width:100%}td,th{padding:10px;border-bottom:1px solid #2a2420;text-align:left}th{color:#a99}a{color:#e2bb8c}</style><h1>NOCTIS preorders: ${rows.length} people, ${units} units</h1><p>Requests only: nobody has paid yet. <a href="?key=${encodeURIComponent(key)}&format=csv">Download CSV</a></p><table><tr><th>#</th><th>Requested</th><th>Name</th><th>Email</th><th>Units</th><th>Stickers</th><th>Cable</th><th>Total</th><th>Heard from</th><th>Earlier versions</th></tr>${rows.map((r, i) => `<tr><td>${i + 1}</td><td>${escapeHtml(String(r.at || '').slice(0, 16).replace('T', ' '))}</td><td>${escapeHtml(r.name)}</td><td>${escapeHtml(r.email)}</td><td>${escapeHtml(r.qty)}</td><td>${r.stickers ? 'yes' : ''}</td><td>${r.cable ? 'yes' : ''}</td><td>€${escapeHtml(r.total)}</td><td>${escapeHtml(r.source)}</td><td>${escapeHtml(before(r))}</td></tr>`).join('')}</table>`);
      } catch {
        return res.status(503).json({ error: 'store' });
      }
    }
    if (req.method !== 'POST') {
      res.setHeader('Allow', 'GET, POST');
      return res.status(405).json({ error: 'method' });
    }
    if (!isJson(req)) return res.status(415).json({ error: 'type' });
    if (!(await allowRequest(execute, 'preorder', req))) {
      res.setHeader('Retry-After', '60');
      return res.status(429).json({ error: 'rate' });
    }
    let body = req.body;
    if (typeof body === 'string') {
      if (Buffer.byteLength(body, 'utf8') > 8192) return res.status(413).json({ error: 'body' });
      try { body = JSON.parse(body); } catch { return res.status(400).json({ error: 'body' }); }
    }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return res.status(400).json({ error: 'body' });
    // Hidden field, filled by bots. Never answer "saved": a browser's autofill could fill it for a real person.
    if (body.hp_check || body.company) return res.status(400).json({ error: 'spam' });
    const address = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    if (address.length > 254 || !EMAIL.test(address)) return res.status(400).json({ error: 'email' });
    const name = typeof body.name === 'string' ? body.name.trim().slice(0, 80) : '';
    if (!name) return res.status(400).json({ error: 'name' });
    const qty = Number(body.qty);
    if (!Number.isInteger(qty) || qty < 1 || qty > MAX_QTY) return res.status(400).json({ error: 'qty' });
    const stickers = body.stickers === true, cable = body.cable === true;
    const source = SOURCES.has(body.source) ? body.source : '';
    const at = now().toISOString();
    const order = { name, email: address, qty, stickers, cable, total: priceOrder({ qty, stickers, cable }), source, at, updated: at };

    let already = false, saved = order;
    try {
      const added = await execute(['HSETNX', 'preorders', address, JSON.stringify(order)]);
      if (added !== 0 && added !== 1) throw new Error('Storage did not confirm the preorder');
      if (added === 0) {
        already = true;
        let existing = null;
        // Read outside the parse: if storage is down, the visitor must see an error, not lose their place.
        const raw = await execute(['HGET', 'preorders', address]);
        try { existing = JSON.parse(raw); } catch { /* unreadable row */ }
        // keep the original place in the queue; the new choices replace the old ones
        saved = { ...order, at: existing && typeof existing.at === 'string' ? existing.at : at, source: source || existing?.source || '' };
        if (existing && typeof existing === 'object') {
          const { history, ...old } = existing;
          saved.history = [...(Array.isArray(history) ? history : []), old].slice(-KEEP_VERSIONS);
        }
        await execute(['HSET', 'preorders', address, JSON.stringify(saved)]);
      }
    } catch {
      return res.status(503).json({ error: 'store' });
    }
    // One email a minute for the same order, so the form can't be used to flood someone's inbox. A changed order
    // is emailed straight away, or the copy in the inbox would show the wrong total.
    const mailKey = `preorders:mail:${createHash('sha256').update(JSON.stringify([address, qty, stickers, cable])).digest('hex')}`;
    let confirmation = 'unavailable', claimed = false;
    try {
      claimed = (await execute(['SET', mailKey, '1', 'NX', 'EX', 60])) === 'OK';
      if (claimed) confirmation = (await email(saved)) ? 'sent' : 'unavailable';
      else confirmation = 'recent';
    } catch (error) {
      console.error('Preorder email was not sent:', error.message);
      confirmation = 'failed';
    }
    if (claimed && confirmation !== 'sent') {
      try { await execute(['DEL', mailKey]); } catch { /* it expires in a minute */ }
    }
    return res.status(200).json({ ok: true, already, total: saved.total, confirmation });
  };
}

export default createPreorderHandler();
