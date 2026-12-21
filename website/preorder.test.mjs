import test from 'node:test';
import assert from 'node:assert/strict';
import { createPreorderHandler, priceOrder, preorderEmail } from './api/preorder.js';

const response = () => ({
  statusCode: 200,
  headers: {},
  setHeader(k, v) { this.headers[k] = v; },
  status(n) { this.statusCode = n; return this; },
  json(v) { this.body = v; return this; },
  send(v) { this.body = v; return this; },
  end() { return this; },
});

function store(initial = {}) {
  const rows = new Map(Object.entries(initial));
  const locks = new Set();
  const counters = new Map();
  return {
    rows,
    locks,
    counters,
    execute: async cmd => {
      const [op, key, arg1, arg2] = cmd;
      if (op === 'EVAL' && String(arg1) === '1' && String(arg2 || '').startsWith('rl:')) {
        const rlKey = String(arg2);
        const n = (counters.get(rlKey) || 0) + 1;
        counters.set(rlKey, n);
        return n;
      }
      if (op === 'EVAL') {
        const hashKey = cmd[3];
        assert.equal(hashKey, 'preorders');
        const email = cmd[4];
        const incoming = JSON.parse(cmd[5]);
        if (!rows.has(email)) {
          rows.set(email, JSON.stringify(incoming));
          return [1, JSON.stringify(incoming)];
        }
        let existing = null;
        try { existing = JSON.parse(rows.get(email)); } catch { /* unreadable row */ }
        if (existing && typeof existing === 'object' && !Array.isArray(existing)) {
          if (typeof existing.at === 'string' && existing.at) incoming.at = existing.at;
          if (!incoming.source && typeof existing.source === 'string') incoming.source = existing.source;
        }
        const encoded = JSON.stringify(incoming);
        rows.set(email, encoded);
        return [0, encoded];
      }
      if (op === 'HSCAN') {
        const flat = [];
        for (const [k, v] of rows.entries()) flat.push(k, v);
        return ['0', flat];
      }
      if (op === 'HLEN') return rows.size;
      if (op === 'INCR') {
        const n = (counters.get(key) || 0) + 1;
        counters.set(key, n);
        return n;
      }
      if (op === 'EXPIRE') return 1;
      if (op === 'SET') { if (locks.has(key)) return null; locks.add(key); return 'OK'; }
      if (op === 'DEL') return locks.delete(key) ? 1 : 0;
      throw new Error('unexpected ' + op);
    },
  };
}

const post = async (h, body, headers = {}) => {
  const r = response();
  await h({ method: 'POST', body, query: {}, headers }, r);
  return r;
};

test('prices: €80 each, €5 stickers, €5 cable', () => {
  assert.equal(priceOrder({ qty: 1, stickers: false, cable: false }), 80);
  assert.equal(priceOrder({ qty: 1, stickers: true, cable: true }), 90);
  assert.equal(priceOrder({ qty: 2, stickers: true, cable: false }), 165);
});

test('a preorder is saved with a total worked out on the server', async () => {
  const s = store();
  let mailed;
  const h = createPreorderHandler({ execute: s.execute, email: async o => { mailed = o; return true; }, turnstile: null });
  const r = await post(h, { name: ' Ana ', email: ' Ana@Example.com ', qty: 1, stickers: true, cable: true, total: 1, source: 'fair' });
  assert.deepEqual(r.body, { ok: true, already: false, total: 90, confirmation: 'sent' });
  const row = JSON.parse(s.rows.get('ana@example.com'));
  assert.equal(row.name, 'Ana');
  assert.equal(row.total, 90);
  assert.equal(row.source, 'fair');
  assert.equal(mailed.total, 90);
});

test('bad input and double-dot emails are refused', async () => {
  const h = createPreorderHandler({ execute: store().execute, email: async () => true, turnstile: null });
  assert.equal((await post(h, { name: 'A', email: 'nope', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b..c', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: '.a@b.co', email: '.a@b.co', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: '', email: 'a@b.co', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 4 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1.5 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1, stickers: 'yes' })).body.total, 80);
});

test('honeypot is silently accepted without storage or email', async () => {
  let called = false;
  const h = createPreorderHandler({
    execute: async () => { called = true; throw new Error('should not run'); },
    email: async () => { called = true; return true; },
    rateLimit: null,
    turnstile: null,
  });
  const r = await post(h, { name: 'Bot', email: 'bot@example.com', qty: 1, company: 'SpamCorp' });
  assert.equal(r.statusCode, 200);
  assert.deepEqual(r.body, { ok: true });
  assert.equal(called, false);
});

test('oversized string and pre-parsed object bodies return 413', async () => {
  const h = createPreorderHandler({ execute: store().execute, turnstile: null });
  assert.equal((await post(h, JSON.stringify({ name: 'A'.repeat(9000), email: 'a@b.co', qty: 1 }))).statusCode, 413);
  assert.equal((await post(h, { name: 'A'.repeat(9000), email: 'a@b.co', qty: 1 })).statusCode, 413);
});

test('unsupported methods return 405 with Allow header', async () => {
  const h = createPreorderHandler({ execute: store().execute, turnstile: null });
  const r = response();
  await h({ method: 'DELETE', query: {}, headers: {} }, r);
  assert.equal(r.statusCode, 405);
  assert.equal(r.headers.Allow, 'GET, POST');
});

test('storage failure returns 503', async () => {
  const h = createPreorderHandler({ execute: async () => { throw new Error('redis down'); }, turnstile: null });
  const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 1 });
  assert.equal(r.statusCode, 503);
});

test('rate limiting returns 429 with Retry-After', async () => {
  const s = store();
  const h = createPreorderHandler({
    execute: s.execute,
    email: async () => true,
    turnstile: null,
    rateLimit: async () => ({ allowed: false, retryAfter: 42 }),
  });
  const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 1 });
  assert.equal(r.statusCode, 429);
  assert.equal(r.headers['Retry-After'], '42');
});

test('turnstile failure rejects request before storage', async () => {
  let saved = false;
  const h = createPreorderHandler({
    execute: async () => { saved = true; return [1, '{}']; },
    turnstile: async () => ({ ok: false, error: 'captcha' }),
    rateLimit: null,
  });
  const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 1 });
  assert.equal(r.statusCode, 400);
  assert.equal(r.body.error, 'captcha');
  assert.equal(saved, false);
});

test('a second request updates the order but keeps the first place in the queue', async () => {
  const first = { name: 'Ana', email: 'ana@example.com', qty: 1, stickers: false, cable: false, total: 80, source: 'friend', at: '2026-12-14T10:00:00.000Z' };
  const s = store({ 'ana@example.com': JSON.stringify(first) });
  const h = createPreorderHandler({ execute: s.execute, email: async () => true, turnstile: null });
  const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 2, cable: true });
  assert.equal(r.body.already, true);
  assert.equal(r.body.total, 165);
  const row = JSON.parse(s.rows.get('ana@example.com'));
  assert.equal(row.at, first.at);
  assert.equal(row.qty, 2);
  assert.equal(row.source, 'friend');
});

test('only one email a minute per address, and failed send releases lock for retry', async () => {
  const s = store();
  let sent = 0;
  const h = createPreorderHandler({ execute: s.execute, email: async () => { sent++; return true; }, turnstile: null });
  await post(h, { name: 'A', email: 'a@b.co', qty: 1 });
  const again = await post(h, { name: 'A', email: 'a@b.co', qty: 1 });
  assert.equal(again.body.confirmation, 'recent');
  assert.equal(sent, 1);

  const s2 = store();
  let attempts = 0;
  const errLog = console.error;
  console.error = () => {};
  try {
    const h2 = createPreorderHandler({
      execute: s2.execute,
      email: async () => { if (++attempts === 1) throw new Error('boom'); return true; },
      turnstile: null,
    });
    const r1 = await post(h2, { name: 'B', email: 'b@b.co', qty: 1 });
    assert.equal(r1.body.confirmation, 'failed');
    const r2 = await post(h2, { name: 'B', email: 'b@b.co', qty: 1 });
    assert.equal(r2.body.confirmation, 'sent');
    assert.equal(attempts, 2);
  } finally {
    console.error = errLog;
  }
});

test('the email holds only the order numbers, never typed text', () => {
  const m = preorderEmail({ name: '<b>x</b>', email: 'a@b.co', qty: 1, stickers: true, cable: false, total: 85 });
  assert.ok(!m.html.includes('<b>x</b>'));
  assert.match(m.text, /Total: €85/);
  assert.match(m.text, /Nothing has been charged/);
});

test('admin list requires header auth, rejects ?key=, escapes XSS & pipe-DDE CSV, and sets no-referrer', async () => {
  const s = store({
    'x@example.com': JSON.stringify({
      name: '<script>alert(1)</script>',
      email: 'x@example.com',
      qty: 1,
      stickers: true,
      cable: false,
      total: 85,
      source: '|cmd|calc',
      at: '2026-12-14T10:00:00.000Z',
      updated: '2026-12-14T10:00:00.000Z',
    }),
  });
  const h = createPreorderHandler({ execute: s.execute, adminKey: () => 'secret-admin', turnstile: null });

  // Query param ?key= must be rejected
  const qRes = response();
  await h({ method: 'GET', query: { key: 'secret-admin' }, headers: {} }, qRes);
  assert.equal(qRes.statusCode, 404);
  assert.equal(qRes.headers['Referrer-Policy'], 'no-referrer');
  assert.equal(qRes.headers['Cache-Control'], 'no-store');

  // Bearer header HTML escapes XSS and never leaks key in links
  const htmlRes = response();
  await h({ method: 'GET', query: {}, headers: { authorization: 'Bearer secret-admin' } }, htmlRes);
  assert.equal(htmlRes.statusCode, 200);
  assert.equal(htmlRes.headers['Referrer-Policy'], 'no-referrer');
  assert.equal(htmlRes.headers['Cache-Control'], 'no-store');
  assert.ok(!htmlRes.body.includes('<script>alert(1)</script>'));
  assert.ok(htmlRes.body.includes('&lt;script&gt;alert(1)&lt;/script&gt;'));
  assert.ok(!htmlRes.body.includes('secret-admin'));

  // X-Admin-Key CSV escapes pipe DDE prefix
  const csvRes = response();
  await h({ method: 'GET', query: { format: 'csv' }, headers: { 'x-admin-key': 'secret-admin' } }, csvRes);
  assert.equal(csvRes.statusCode, 200);
  assert.equal(csvRes.headers['Referrer-Policy'], 'no-referrer');
  assert.equal(csvRes.headers['Cache-Control'], 'no-store');
  assert.match(csvRes.body, /"'\|cmd\|calc"/);
});

test('public count endpoint returns HLEN count without auth or PII', async () => {
  const s = store({
    'a@example.com': JSON.stringify({ email: 'a@example.com', qty: 1 }),
    'b@example.com': JSON.stringify({ email: 'b@example.com', qty: 2 }),
  });
  const h = createPreorderHandler({ execute: s.execute, adminKey: () => 'secret-admin', turnstile: null });
  const r = response();
  await h({ method: 'GET', query: { public: 'count' }, headers: {} }, r);
  assert.equal(r.statusCode, 200);
  assert.deepEqual(r.body, { count: 2 });
  assert.equal(r.headers['Cache-Control'], 'public, max-age=60');
});

test('rate limit runs before payload validation on preorder', async () => {
  const h = createPreorderHandler({
    execute: store().execute,
    rateLimit: async () => ({ allowed: false, retryAfter: 15 }),
    turnstile: null,
  });
  const r = await post(h, { name: '', email: 'invalid', qty: 99 });
  assert.equal(r.statusCode, 429);
  assert.equal(r.headers['Retry-After'], '15');
});

test('public config returns turnstileSiteKey on preorder', async () => {
  const prev = process.env.TURNSTILE_SITE_KEY;
  process.env.TURNSTILE_SITE_KEY = 'po-site-key';
  try {
    const r = response();
    await createPreorderHandler()({ method: 'GET', query: { public: 'config' }, headers: {} }, r);
    assert.equal(r.statusCode, 200);
    assert.deepEqual(r.body, { turnstileSiteKey: 'po-site-key' });
    assert.equal(r.headers['Cache-Control'], 'public, max-age=300');
  } finally {
    if (prev === undefined) delete process.env.TURNSTILE_SITE_KEY; else process.env.TURNSTILE_SITE_KEY = prev;
  }
});

test('default turnstile only enforces when both SITE_KEY and SECRET_KEY are set', async () => {
  const prevSite = process.env.TURNSTILE_SITE_KEY;
  const prevSecret = process.env.TURNSTILE_SECRET_KEY;
  try {
    delete process.env.TURNSTILE_SITE_KEY;
    process.env.TURNSTILE_SECRET_KEY = 'secret-only';
    const s = store();
    const h = createPreorderHandler({ execute: s.execute, email: async () => true, rateLimit: null });
    const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 1 });
    assert.equal(r.statusCode, 200);
    assert.equal(r.body.ok, true);
  } finally {
    if (prevSite === undefined) delete process.env.TURNSTILE_SITE_KEY; else process.env.TURNSTILE_SITE_KEY = prevSite;
    if (prevSecret === undefined) delete process.env.TURNSTILE_SECRET_KEY; else process.env.TURNSTILE_SECRET_KEY = prevSecret;
  }
});
