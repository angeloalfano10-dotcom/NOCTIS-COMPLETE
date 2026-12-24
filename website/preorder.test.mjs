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
    if (op === 'DEL') return Number(locks.delete(key));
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
  assert.doesNotMatch(m.html, /on its way|has shipped/i);
  assert.match(m.html, /Nothing has been charged/);
  assert.ok(!m.html.includes('<b>x</b>')); assert.match(m.text, /Total: €85/); assert.match(m.text, /Nothing has been charged/);
  assert.match(m.text, /Q1 2027/); assert.match(m.html, /offhours\.tech\/setup/);
});

test('the admin list needs the key', async () => {
  const h = createPreorderHandler({ execute: store().execute, adminKey: () => 'k' });
  const r = response(); await h({ method: 'GET', query: { key: 'no' } }, r); assert.equal(r.statusCode, 404);
});

test('sending the form again keeps the earlier order, and emails the new total', async () => {
  const s = store(), mailed = [];
  const h = createPreorderHandler({ execute: s.execute, email: async o => { mailed.push(o.total); return true; }, adminKey: () => 'k' });
  await post(h, { name: 'Ana', email: 'a@b.co', qty: 3 });
  const second = await post(h, { name: 'Bob', email: 'a@b.co', qty: 1 });
  assert.equal(second.body.confirmation, 'sent'); assert.deepEqual(mailed, [240, 80]);
  const row = JSON.parse(s.rows.get('a@b.co'));
  assert.equal(row.qty, 1); assert.equal(row.history.length, 1); assert.equal(row.history[0].qty, 3); assert.equal(row.history[0].name, 'Ana');
  for (let i = 0; i < 20; i++) await post(h, { name: 'Bob', email: 'a@b.co', qty: 1 + i % 3 });
  const kept = JSON.parse(s.rows.get('a@b.co')).history;
  assert.equal(kept.length, 10); assert.ok(kept.every(v => !v.history));
  const list = response(); await createPreorderHandler({ execute: async () => ['a@b.co', s.rows.get('a@b.co')], adminKey: () => 'k' })({ method: 'GET', query: { key: 'k', format: 'csv' } }, list);
  assert.ok(list.body.startsWith('\uFEFF')); assert.match(list.body, /,earlier\n/); assert.match(list.body, /for €/);
});

test('a failed email can be tried again at once', async () => {
  const s = store(); let n = 0; const log = console.error; console.error = () => {};
  try {
    const h = createPreorderHandler({ execute: s.execute, email: async () => { if (!n++) throw new Error('down'); return true; } });
    assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1 })).body.confirmation, 'failed');
    assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1 })).body.confirmation, 'sent');
  } finally { console.error = log; }
});

test('a storage failure while changing an order is an error, not a lost place', async () => {
  const s = store({ 'a@b.co': '{}' }); let wrote = false;
  const h = createPreorderHandler({ email: async () => true, execute: async c => { if (c[0] === 'HGET') throw new Error('down'); if (c[0] === 'HSET') wrote = true; return s.execute(c); } });
  assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1 })).statusCode, 503); assert.equal(wrote, false);
});

test('a filled hidden field is refused, never reported as saved', async () => {
  const s = store(), h = createPreorderHandler({ execute: s.execute, email: async () => true });
  for (const field of ['hp_check', 'company']) assert.equal((await post(h, { name: 'A', email: 'a@b.co', qty: 1, [field]: 'x' })).statusCode, 400);
  assert.equal(s.rows.size, 0);
});

test('a form posted from another website is refused', async () => {
  const h = createPreorderHandler({ execute: store().execute, email: async () => true }), r = response();
  await h({ method: 'POST', headers: { 'content-type': 'text/plain' }, body: '{"name":"A","email":"a@b.co","qty":1}', query: {} }, r);
  assert.equal(r.statusCode, 415);
});
