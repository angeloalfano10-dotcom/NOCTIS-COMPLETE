import test from 'node:test';
import assert from 'node:assert/strict';
import handler, { checkRateLimit, createWaitlistHandler, hscanAll, welcomeEmail, csvCell } from './api/waitlist.js';

function response() {
  return {
    statusCode: 200,
    headers: {},
    setHeader(k, v) { this.headers[k] = v; },
    status(n) { this.statusCode = n; return this; },
    json(value) { this.body = value; return this; },
    send(value) { this.body = value; return this; },
    end() { return this; },
  };
}

function deliveryStorage(execute) {
  const delivery = new Map();
  const counters = new Map();
  return async command => {
    const [op, key, value, ...options] = command;
    if (op === 'EVAL' && String(value) === '1' && String(options[0] || '').startsWith('rl:')) {
      const rlKey = String(options[0]);
      const n = (counters.get(rlKey) || 0) + 1;
      counters.set(rlKey, n);
      return n;
    }
    if (op === 'INCR') {
      const n = (counters.get(key) || 0) + 1;
      counters.set(key, n);
      return n;
    }
    if (op === 'EXPIRE') return 1;
    if (!String(key).startsWith('waitlist:welcome:')) return execute(command);
    if (op === 'SET') {
      if (options.includes('NX') && delivery.has(key)) return null;
      delivery.set(key, value);
      return 'OK';
    }
    if (op === 'GET') return delivery.get(key) ?? null;
    if (op === 'DEL') return delivery.delete(key) ? 1 : 0;
    throw new Error('Unexpected delivery command: ' + op);
  };
}

function memoryWaitlist(initial = []) {
  const rows = new Map(initial.map(entry => [entry.email, JSON.stringify(entry)]));
  return {
    rows,
    execute: deliveryStorage(async cmd => {
      const [op] = cmd;
      if (op === 'EVAL') {
        const email = cmd[4];
        const entry = JSON.parse(cmd[5]);
        const name = cmd[6];
        const finish = cmd[7];
        if (!rows.has(email)) {
          rows.set(email, JSON.stringify(entry));
          return [1, JSON.stringify(entry)];
        }
        let existing = null;
        try { existing = JSON.parse(rows.get(email)); } catch { /* unreadable legacy row */ }
        if (!existing || typeof existing !== 'object' || Array.isArray(existing)) {
          return [0, ''];
        }
        let changed = false;
        if (name) { existing.name = name; changed = true; }
        if (finish !== 'undecided') { existing.finish = finish; changed = true; }
        existing.email = email;
        const encoded = JSON.stringify(existing);
        if (changed) rows.set(email, encoded);
        return [0, encoded];
      }
      if (op === 'HSCAN') {
        const flat = [];
        for (const [k, v] of rows.entries()) flat.push(k, v);
        return ['0', flat];
      }
      throw new Error('Unexpected waitlist command: ' + op);
    }),
  };
}

test('an older signup receives its missing confirmation once and keeps its original place', async () => {
  const original = { email: 'older@example.com', finish: 'moss', name: 'Original', at: '2026-10-01T08:00:00.000Z' };
  const storage = memoryWaitlist([original]);
  let sent = 0;
  const h = createWaitlistHandler({
    execute: storage.execute,
    welcome: async entry => { sent++; assert.equal(entry.finish, 'moss'); return true; },
    turnstile: null,
  });
  const first = response();
  await h({ method: 'POST', body: { email: original.email }, query: {}, headers: {} }, first);
  assert.deepEqual(first.body, { ok: true, already: true, confirmation: 'sent' });
  const again = response();
  await h({ method: 'POST', body: { email: original.email }, query: {}, headers: {} }, again);
  assert.equal(again.body.confirmation, 'already_sent');
  assert.equal(sent, 1);
  assert.deepEqual(JSON.parse(storage.rows.get(original.email)), original);
});

test('a failed email can be retried without discarding the saved signup', async () => {
  const storage = memoryWaitlist();
  let attempts = 0;
  const h = createWaitlistHandler({
    execute: storage.execute,
    welcome: async () => { if (++attempts === 1) throw new Error('Temporary email failure'); return true; },
    turnstile: null,
  });
  const log = console.error;
  console.error = () => {};
  try {
    const first = response();
    await h({ method: 'POST', body: { email: 'retry@example.com' }, query: {}, headers: {} }, first);
    assert.deepEqual(first.body, { ok: true, already: false, confirmation: 'failed' });
    const retry = response();
    await h({ method: 'POST', body: { email: 'retry@example.com' }, query: {}, headers: {} }, retry);
    assert.deepEqual(retry.body, { ok: true, already: true, confirmation: 'sent' });
    assert.equal(storage.rows.size, 1);
    assert.equal(attempts, 2);
  } finally {
    console.error = log;
  }
});

test('concurrent submissions send only one confirmation', async () => {
  const storage = memoryWaitlist();
  let release, started, sent = 0;
  const sending = new Promise(resolve => { started = resolve; });
  const gate = new Promise(resolve => { release = resolve; });
  const h = createWaitlistHandler({
    execute: storage.execute,
    welcome: async () => { sent++; started(); await gate; return true; },
    turnstile: null,
  });
  const first = response();
  const inFlight = h({ method: 'POST', body: { email: 'parallel@example.com' }, query: {}, headers: {} }, first);
  await sending;
  const second = response();
  await h({ method: 'POST', body: { email: 'parallel@example.com' }, query: {}, headers: {} }, second);
  assert.equal(second.body.confirmation, 'pending');
  release();
  await inFlight;
  assert.equal(first.body.confirmation, 'sent');
  assert.equal(sent, 1);
  const third = response();
  await h({ method: 'POST', body: { email: 'parallel@example.com' }, query: {}, headers: {} }, third);
  assert.equal(third.body.confirmation, 'already_sent');
  assert.equal(sent, 1);
});

test('missing email configuration does not mark a signup as emailed', async () => {
  const storage = memoryWaitlist();
  let enabled = false;
  const h = createWaitlistHandler({ execute: storage.execute, welcome: async () => enabled, turnstile: null });
  const first = response();
  await h({ method: 'POST', body: { email: 'configured@example.com' }, query: {}, headers: {} }, first);
  assert.equal(first.body.confirmation, 'unavailable');
  enabled = true;
  const retry = response();
  await h({ method: 'POST', body: { email: 'configured@example.com' }, query: {}, headers: {} }, retry);
  assert.equal(retry.body.confirmation, 'sent');
});

test('repeat signups send another confirmation after the cooldown', async () => {
  const storage = memoryWaitlist();
  let time = 100000, sent = 0;
  const ids = [];
  const h = createWaitlistHandler({
    execute: storage.execute,
    now: () => time,
    welcome: async (_, id) => { sent++; ids.push(id); return true; },
    turnstile: null,
  });
  const submit = async () => {
    const res = response();
    await h({ method: 'POST', body: { email: 'repeat@example.com' }, query: {}, headers: {} }, res);
    return res.body;
  };
  assert.equal((await submit()).confirmation, 'sent');
  time += 15000;
  const cooldown = await submit();
  assert.equal(cooldown.confirmation, 'already_sent');
  assert.equal(cooldown.retryAfter, 45);
  assert.equal(sent, 1);
  time += 46000;
  assert.equal((await submit()).confirmation, 'sent');
  assert.equal(sent, 2);
  assert.notEqual(ids[0], ids[1]);
  assert.equal(storage.rows.size, 1);
});

test('failed attempts keep their idempotency identifier and colour on retry', async () => {
  const storage = memoryWaitlist();
  const attempts = [];
  const h = createWaitlistHandler({
    execute: storage.execute,
    welcome: async (entry, id) => {
      attempts.push({ finish: entry.finish, id });
      if (attempts.length === 1) throw new Error('Unknown send outcome');
      return true;
    },
    turnstile: null,
  });
  const log = console.error;
  console.error = () => {};
  try {
    const first = response();
    await h({ method: 'POST', body: { email: 'uncertain@example.com', finish: 'moss' }, query: {}, headers: {} }, first);
    assert.equal(first.body.confirmation, 'failed');
    const retry = response();
    await h({ method: 'POST', body: { email: 'uncertain@example.com', finish: 'clay' }, query: {}, headers: {} }, retry);
    assert.equal(retry.body.confirmation, 'sent');
    assert.deepEqual(attempts[0], attempts[1]);
  } finally {
    console.error = log;
  }
});

test('previous permanent sent markers do not block another confirmation forever', async () => {
  const storage = memoryWaitlist();
  const hash = (await import('node:crypto')).createHash('sha256').update('legacy@example.com').digest('hex');
  await storage.execute(['SET', `waitlist:welcome:${hash}`, 'sent']);
  let sent = 0;
  const h = createWaitlistHandler({ execute: storage.execute, welcome: async () => { sent++; return true; }, turnstile: null });
  const res = response();
  await h({ method: 'POST', body: { email: 'legacy@example.com' }, query: {}, headers: {} }, res);
  assert.equal(res.body.confirmation, 'sent');
  assert.equal(sent, 1);
});

async function call(body, execute = async () => [1, '{}'], method = 'POST', welcome = async () => false, headers = {}) {
  const res = response();
  await createWaitlistHandler({
    execute: deliveryStorage(execute),
    adminKey: () => undefined,
    welcome,
    turnstile: null,
  })({ method, body, query: {}, headers }, res);
  return res;
}

test('a valid signup is acknowledged only after atomic Lua storage confirms', async () => {
  let command;
  const res = await call({ email: ' Person@Example.com ', name: ' Person ' }, async c => { command = c; return [1, c[5]]; });
  assert.deepEqual(res.body, { ok: true, already: false, confirmation: 'unavailable' });
  assert.equal(command[0], 'EVAL');
  assert.equal(command[4], 'person@example.com');
  assert.equal(JSON.parse(command[5]).finish, 'undecided');
  assert.equal(res.headers['Cache-Control'], 'no-store');
});

test('duplicate email preserves its original entry and returns updated values from Lua', async () => {
  const stored = { name: 'Old', email: 'person@example.com', finish: 'sand', interests: ['Design'], at: '2026-10-01T10:00:00.000Z' };
  const s = memoryWaitlist([stored]);
  const h = createWaitlistHandler({ execute: s.execute, welcome: async () => false, turnstile: null });
  const res = response();
  await h({ method: 'POST', body: { email: 'Person@example.com', name: ' New ', finish: 'clay' }, query: {}, headers: {} }, res);
  assert.deepEqual(res.body, { ok: true, already: true, confirmation: 'unavailable' });
  assert.deepEqual(JSON.parse(s.rows.get('person@example.com')), { ...stored, name: 'New', finish: 'clay' });
});

test('failed storage produces a retryable 503 error', async () => {
  const res = await call({ email: 'person@example.com' }, async () => { throw Error('unavailable'); });
  assert.equal(res.statusCode, 503);
  assert.equal(res.body.ok, undefined);
});

test('unexpected storage result cannot be mistaken for success', async () => {
  for (const value of [null, undefined, 'OK', { error: 'ERR' }, [2, '{}'], 2]) {
    const res = await call({ email: 'person@example.com' }, async () => value);
    assert.equal(res.statusCode, 503);
  }
});

test('invalid body and emails (including a@b..c) never reach storage', async () => {
  for (const value of [undefined, null, [], 12, '{bad}', { email: 'bad' }, { email: 'a@b..c' }, { email: 3 }, { email: 'x'.repeat(250) + '@example.com' }]) {
    let called = false;
    const res = await call(value, async () => { called = true; return [1, '{}']; });
    assert.equal(res.statusCode, 400);
    assert.equal(called, false);
  }
});

test('honeypot is discarded without storage', async () => {
  const res = await call({ email: 'bot@example.com', company: 'bot' }, async () => { throw Error('should not run'); });
  assert.deepEqual(res.body, { ok: true });
});

test('oversized JSON string and pre-parsed object bodies are rejected with 413', async () => {
  assert.equal((await call(JSON.stringify({ email: 'x@example.com', name: 'x'.repeat(9000) }))).statusCode, 413);
  assert.equal((await call({ email: 'x@example.com', name: 'x'.repeat(9000) })).statusCode, 413);
});

test('rate limit returns 429 with Retry-After', async () => {
  const s = memoryWaitlist();
  const h = createWaitlistHandler({
    execute: s.execute,
    welcome: async () => true,
    turnstile: null,
    rateLimit: async () => ({ allowed: false, retryAfter: 60 }),
  });
  const res = response();
  await h({ method: 'POST', body: { email: 'x@example.com' }, query: {}, headers: {} }, res);
  assert.equal(res.statusCode, 429);
  assert.equal(res.headers['Retry-After'], '60');
});

test('unsupported methods and unauthenticated exports are blocked', async () => {
  assert.equal((await call({}, undefined, 'PUT')).statusCode, 405);
  assert.equal((await call({}, undefined, 'GET')).statusCode, 404);
});

test('legacy preferences are kept compatible', async () => {
  let stored;
  await call({ email: 'x@example.com', finish: 'clay', interests: ['Design', 'Design', 42] }, async c => {
    stored = JSON.parse(c[5]);
    return [1, c[5]];
  });
  assert.equal(stored.finish, 'clay');
  assert.deepEqual(stored.interests, ['Design']);
});

test('Redis HTTP 200 error body cannot acknowledge a signup', async () => {
  const original = globalThis.fetch;
  const url = process.env.KV_REST_API_URL, token = process.env.KV_REST_API_TOKEN;
  process.env.KV_REST_API_URL = 'https://example.invalid';
  process.env.KV_REST_API_TOKEN = 'test-token';
  globalThis.fetch = async () => ({ ok: true, json: async () => ({ error: 'ERR' }) });
  try {
    const res = response();
    await handler({ method: 'POST', body: { email: 'test@example.com' }, query: {}, headers: {} }, res);
    assert.equal(res.statusCode, 503);
  } finally {
    globalThis.fetch = original;
    if (url === undefined) delete process.env.KV_REST_API_URL; else process.env.KV_REST_API_URL = url;
    if (token === undefined) delete process.env.KV_REST_API_TOKEN; else process.env.KV_REST_API_TOKEN = token;
  }
});

test('csvCell escapes formula and pipe DDE prefixes', () => {
  assert.equal(csvCell('=1+1'), '"\'=1+1"');
  assert.equal(csvCell('|cmd|calc'), '"\'|cmd|calc"');
  assert.equal(csvCell(' +1'), '"\' +1"');
  assert.equal(csvCell('@SUM(A1)'), '"\'@SUM(A1)"');
});

test('admin CSV requires header auth, rejects ?key=, escapes formula & pipe-DDE cells, and sets no-referrer', async () => {
  const s = memoryWaitlist([
    { email: 'x@example.com', name: '=1+1', finish: '|cmd', at: '2026-10-03', interests: [] },
  ]);
  const h = createWaitlistHandler({ adminKey: () => 'test-only', execute: s.execute, turnstile: null });

  const qRes = response();
  await h({ method: 'GET', query: { key: 'test-only', format: 'csv' }, headers: {} }, qRes);
  assert.equal(qRes.statusCode, 404);
  assert.equal(qRes.headers['Referrer-Policy'], 'no-referrer');

  const res = response();
  await h({ method: 'GET', query: { format: 'csv' }, headers: { authorization: 'Bearer test-only' } }, res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.headers['Referrer-Policy'], 'no-referrer');
  assert.equal(res.headers['Cache-Control'], 'no-store');
  assert.match(res.body, /"'=1\+1"/);
  assert.match(res.body, /"'\|cmd"/);
});

test('a new signup is sent one welcome email, after it is saved', async () => {
  const order = [];
  const res = await call(
    { email: 'New@Example.com', finish: 'moss', name: 'Sam' },
    async c => { order.push('saved'); return [1, c[5]]; },
    'POST',
    async entry => { order.push('email'); assert.equal(entry.email, 'new@example.com'); assert.equal(entry.finish, 'moss'); return true; },
  );
  assert.deepEqual(res.body, { ok: true, already: false, confirmation: 'sent' });
  assert.deepEqual(order, ['saved', 'email']);
});

test('a bot, invalid input and a failed save are never emailed', async () => {
  let sent = 0;
  const welcome = async () => { sent++; return true; };
  await call({ email: 'bot@example.com', company: 'bot' }, async () => [1, '{}'], 'POST', welcome);
  await call({ email: 'person@example.com' }, async () => { throw Error('down'); }, 'POST', welcome);
  await call({ email: 'bad' }, async () => [1, '{}'], 'POST', welcome);
  assert.equal(sent, 0);
});

test('a failed welcome email does not fail the signup', async () => {
  const error = console.error;
  console.error = () => {};
  try {
    const res = await call({ email: 'person@example.com' }, async c => [1, c[5]], 'POST', async () => { throw Error('email service down'); });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.body, { ok: true, already: false, confirmation: 'failed' });
  } finally {
    console.error = error;
  }
});

test('the welcome email carries the colour and nothing else the visitor typed', () => {
  const mail = welcomeEmail({ email: 'person@example.com', name: '<b>Buy now</b> http://spam.example', finish: 'clay', interests: ['spam'] });
  assert.match(mail.subject, /NOCTIS waitlist/);
  assert.match(mail.text, /colour you picked: Clay/);
  assert.match(mail.html, /Clay/);
  for (const body of [mail.text, mail.html]) {
    assert.doesNotMatch(body, /spam/i);
    assert.doesNotMatch(body, /Buy now/);
  }
  assert.doesNotMatch(welcomeEmail({ email: 'x@example.com', finish: 'undecided' }).text, /colour you picked/);
});

test('without a key the welcome email is skipped and nothing is fetched', async () => {
  const original = globalThis.fetch;
  const key = process.env.RESEND_API_KEY;
  delete process.env.RESEND_API_KEY;
  let fetched = 0;
  globalThis.fetch = async () => { fetched++; return { ok: true, json: async () => ({}) }; };
  try {
    const res = response();
    await createWaitlistHandler({ execute: deliveryStorage(async c => [1, c[5]]), adminKey: () => undefined, turnstile: null })({
      method: 'POST', body: { email: 'person@example.com' }, query: {}, headers: {},
    }, res);
    assert.deepEqual(res.body, { ok: true, already: false, confirmation: 'unavailable' });
    assert.equal(fetched, 0);
  } finally {
    globalThis.fetch = original;
    if (key !== undefined) process.env.RESEND_API_KEY = key;
  }
});

test('with a key the welcome email is posted to the email service', async () => {
  const original = globalThis.fetch;
  const key = process.env.RESEND_API_KEY, from = process.env.WAITLIST_FROM;
  process.env.RESEND_API_KEY = 'test-key';
  process.env.WAITLIST_FROM = 'NOCTIS <hello@example.com>';
  let request;
  globalThis.fetch = async (url, init) => { request = { url, init }; return { ok: true, json: async () => ({ id: '1' }) }; };
  try {
    const res = response();
    await createWaitlistHandler({ execute: deliveryStorage(async c => [1, c[5]]), adminKey: () => undefined, turnstile: null })({
      method: 'POST', body: { email: 'Person@Example.com', finish: 'sand' }, query: {}, headers: {},
    }, res);
    assert.deepEqual(res.body, { ok: true, already: false, confirmation: 'sent' });
    assert.equal(request.url, 'https://api.resend.com/emails');
    assert.equal(request.init.headers.Authorization, 'Bearer test-key');
    const sent = JSON.parse(request.init.body);
    assert.equal(sent.from, 'NOCTIS <hello@example.com>');
    assert.deepEqual(sent.to, ['person@example.com']);
    assert.match(sent.text, /Sand/);
  } finally {
    globalThis.fetch = original;
    for (const [k, v] of [['RESEND_API_KEY', key], ['WAITLIST_FROM', from]]) {
      if (v === undefined) delete process.env[k]; else process.env[k] = v;
    }
  }
});

test('checkRateLimit executes a single atomic Lua EVAL script', async () => {
  const cmds = [];
  const exec = async cmd => { cmds.push(cmd); return 1; };
  const rl = await checkRateLimit(exec, 'waitlist', { headers: { 'x-forwarded-for': '1.2.3.4' } });
  assert.equal(rl.allowed, true);
  assert.equal(cmds.length, 1);
  assert.equal(cmds[0][0], 'EVAL');
  assert.match(String(cmds[0][3]), /^rl:waitlist:/);
  assert.equal(cmds[0][4], '60');
});

test('hscanAll deduplicates keys and flags truncation when cursor != 0', async () => {
  const origWarn = console.warn;
  const warnings = [];
  console.warn = (...args) => warnings.push(args);
  try {
    let page = 0;
    const exec = async () => {
      page++;
      if (page === 1) return ['42', ['a@example.com', '{"email":"a@example.com","v":1}', 'b@example.com', '{"email":"b@example.com"}']];
      return ['99', ['a@example.com', '{"email":"a@example.com","v":2}']];
    };
    const flat = await hscanAll(exec, 'waitlist', { count: 2, maxPages: 2 });
    assert.equal(flat.length, 4);
    assert.equal(JSON.parse(flat[1]).v, 2);
    assert.equal(flat.truncated, true);
    assert.equal(warnings.length, 1);
  } finally {
    console.warn = origWarn;
  }
});

test('rate limit runs before payload validation', async () => {
  const h = createWaitlistHandler({
    execute: deliveryStorage(async () => [1, '{}']),
    rateLimit: async () => ({ allowed: false, retryAfter: 30 }),
    turnstile: null,
  });
  const res = response();
  await h({ method: 'POST', body: { email: 'not-an-email' }, query: {}, headers: {} }, res);
  assert.equal(res.statusCode, 429);
  assert.equal(res.headers['Retry-After'], '30');
});

test('public config returns turnstileSiteKey when configured', async () => {
  const prev = process.env.TURNSTILE_SITE_KEY;
  process.env.TURNSTILE_SITE_KEY = 'site-key-test';
  try {
    const res = response();
    await createWaitlistHandler()({ method: 'GET', query: { public: 'config' }, headers: {} }, res);
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.body, { turnstileSiteKey: 'site-key-test' });
    assert.equal(res.headers['Cache-Control'], 'public, max-age=300');
  } finally {
    if (prev === undefined) delete process.env.TURNSTILE_SITE_KEY; else process.env.TURNSTILE_SITE_KEY = prev;
  }
});
