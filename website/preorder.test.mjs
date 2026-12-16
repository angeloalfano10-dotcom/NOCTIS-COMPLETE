import test from 'node:test';
import assert from 'node:assert/strict';
import { createPreorderHandler, priceOrder, preorderEmail } from './api/preorder.js';

const response = () => ({ statusCode: 200, headers: {}, setHeader(k, v) { this.headers[k] = v; }, status(n) { this.statusCode = n; return this; }, json(v) { this.body = v; return this; }, send(v) { this.body = v; return this; }, end() { return this; } });
function store(initial = {}) {
  const rows = new Map(Object.entries(initial)), locks = new Set();
  return { rows, execute: async ([op, key, field, value, ...rest]) => {
    if (op === 'HSETNX') { if (rows.has(field)) return 0; rows.set(field, value); return 1; }
    if (op === 'HGET') return rows.get(field) ?? null;
    if (op === 'HSET') { rows.set(field, value); return 0; }
    if (op === 'SET') { if (locks.has(key)) return null; locks.add(key); return 'OK'; }
    throw new Error('unexpected ' + op);
  } };
}
const post = async (h, body) => { const r = response(); await h({ method: 'POST', body, query: {} }, r); return r; };

test('prices: €80 each, €5 stickers, €5 cable', () => {
  assert.equal(priceOrder({ qty: 1, stickers: false, cable: false }), 80);
  assert.equal(priceOrder({ qty: 1, stickers: true, cable: true }), 90);
  assert.equal(priceOrder({ qty: 2, stickers: true, cable: false }), 165);
});

test('a preorder is saved with a total worked out on the server', async () => {
  const s = store(); let mailed;
  const h = createPreorderHandler({ execute: s.execute, email: async o => { mailed = o; return true; } });
  const r = await post(h, { name: ' Ana ', email: ' Ana@Example.com ', qty: 1, stickers: true, cable: true, total: 1, source: 'fair' });
  assert.deepEqual(r.body, { ok: true, already: false, total: 90, confirmation: 'sent' });
  const row = JSON.parse(s.rows.get('ana@example.com'));
  assert.equal(row.name, 'Ana'); assert.equal(row.total, 90); assert.equal(row.source, 'fair');
  assert.equal(mailed.total, 90);
});

test('bad input is refused', async () => {
  const h = createPreorderHandler({ execute: store().execute, email: async () => true });
  assert.equal((await post(h, { name: 'A', email: 'nope', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: '', email: 'a@b.co', qty: 1 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 4 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1.5 })).statusCode, 400);
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1, stickers: 'yes' })).body.total, 80);
});

test('a second request updates the order but keeps the first place in the queue', async () => {
  const first = { name: 'Ana', email: 'ana@example.com', qty: 1, stickers: false, cable: false, total: 80, source: 'friend', at: '2026-12-14T10:00:00.000Z' };
  const s = store({ 'ana@example.com': JSON.stringify(first) });
  const h = createPreorderHandler({ execute: s.execute, email: async () => true });
  const r = await post(h, { name: 'Ana', email: 'ana@example.com', qty: 2, cable: true });
  assert.equal(r.body.already, true); assert.equal(r.body.total, 165);
  const row = JSON.parse(s.rows.get('ana@example.com'));
  assert.equal(row.at, first.at); assert.equal(row.qty, 2); assert.equal(row.source, 'friend');
});

test('only one email a minute per address', async () => {
  const s = store(); let sent = 0;
  const h = createPreorderHandler({ execute: s.execute, email: async () => { sent++; return true; } });
  await post(h, { name: 'A', email: 'a@b.co', qty: 1 });
  const again = await post(h, { name: 'A', email: 'a@b.co', qty: 1 });
  assert.equal(again.body.confirmation, 'recent'); assert.equal(sent, 1);
});

test('the email holds only the order numbers, never typed text', () => {
  const m = preorderEmail({ name: '<b>x</b>', email: 'a@b.co', qty: 1, stickers: true, cable: false, total: 85 });
  assert.ok(!m.html.includes('<b>x</b>')); assert.match(m.text, /Total: €85/); assert.match(m.text, /Nothing has been charged/);
});

test('the admin list needs the key', async () => {
  const h = createPreorderHandler({ execute: store().execute, adminKey: () => 'k' });
  const r = response(); await h({ method: 'GET', query: { key: 'no' } }, r); assert.equal(r.statusCode, 404);
});
