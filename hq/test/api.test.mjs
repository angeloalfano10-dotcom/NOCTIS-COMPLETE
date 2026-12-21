import test from 'node:test';
import assert from 'node:assert/strict';
import handler, { __setBlobClientForTest } from '../api/index.js';

function mockRes() {
  return {
    statusCode: 200,
    headers: {},
    body: '',
    setHeader(k, v) { this.headers[k.toLowerCase()] = v; },
    end(chunk) { this.body = String(chunk || ''); },
  };
}

test('hq/api GET /api/health returns 503 with security headers when blob is unavailable (never wipes/seeds)', async () => {
  const prevSecret = process.env.HQ_SESSION_SECRET;
  const prevBootstrap = process.env.HQ_ALLOW_BOOTSTRAP;
  process.env.HQ_SESSION_SECRET = 'test-secret-key';
  delete process.env.HQ_ALLOW_BOOTSTRAP;
  try {
    const req = {
      url: '/api/health',
      method: 'GET',
      headers: { host: 'hq.example.com' },
    };
    const res = mockRes();
    await handler(req, res);
    assert.equal(res.statusCode, 503);
    assert.ok(res.headers['content-security-policy']);
    assert.ok(res.headers['strict-transport-security']);
    assert.equal(res.headers['x-frame-options'], 'DENY');
    // Ensure raw internal error messages are not leaked
    assert.equal(JSON.parse(res.body).error, 'Service temporarily unavailable.');
  } finally {
    if (prevSecret === undefined) delete process.env.HQ_SESSION_SECRET; else process.env.HQ_SESSION_SECRET = prevSecret;
    if (prevBootstrap === undefined) delete process.env.HQ_ALLOW_BOOTSTRAP; else process.env.HQ_ALLOW_BOOTSTRAP = prevBootstrap;
  }
});

test('hq/api rejects cross-origin mutation requests (CSRF Origin check)', async () => {
  const req = {
    url: '/api/auth/login',
    method: 'POST',
    headers: { host: 'hq.example.com', origin: 'https://evil.example.com' },
  };
  const res = mockRes();
  await handler(req, res);
  assert.equal(res.statusCode, 403);
  assert.equal(JSON.parse(res.body).error, 'Forbidden origin.');
});

function makeStream(text) {
  return new ReadableStream({
    start(controller) {
      controller.enqueue(new TextEncoder().encode(text));
      controller.close();
    },
  });
}

test('hq/api CLD-07: optimistic concurrency returns 409 when remote etag/rev changed mid-request', async () => {
  const prevSecret = process.env.HQ_SESSION_SECRET;
  process.env.HQ_SESSION_SECRET = 'test-secret-key';
  let getCalls = 0;
  let putCalls = 0;
  const baseDb = {
    meta: { project: 'NOCTIS', company: 'offhours', version: '1.0', updatedAt: new Date().toISOString(), rev: 5 },
    specs: { cogsEur: 40, launchPriceEur: 80, regularPriceEur: 100, vatRatePct: 21 },
    subsystems: [], tasks: [], batchUnits: [], launchGate: [], vault: [], decisions: [], activity: [],
    memberStatuses: {},
    users: [{ id: 'u-1', name: 'Alice', role: 'Lead', isAdmin: true, passwordHash: '00:00', createdAt: new Date().toISOString() }],
  };
  __setBlobClientForTest({
    async get() {
      getCalls++;
      // First load sees rev 5 / etag-5; subsequent concurrency checks see rev 6 / etag-6 (another instance wrote!)
      const rev = getCalls === 1 ? 5 : 6;
      const etag = getCalls === 1 ? 'etag-5' : 'etag-6';
      const data = { ...baseDb, meta: { ...baseDb.meta, rev } };
      return { statusCode: 200, stream: makeStream(JSON.stringify(data)), blob: { etag } };
    },
    async put() {
      putCalls++;
      return { etag: 'etag-7' };
    },
  });
  try {
    const req = {
      url: '/api/auth/login',
      method: 'POST',
      headers: { host: 'hq.example.com', 'x-forwarded-for': '203.0.113.9' },
      body: { name: 'Alice', password: 'wrong-password-123' },
    };
    const res = mockRes();
    await handler(req, res);
    // Failed login records auth failure, which is best-effort; test direct mutation via register invite mismatch? Better: valid admin cookie!
    // Generate a real session cookie with the same HMAC scheme:
    const crypto = await import('node:crypto');
    const payload = Buffer.from(JSON.stringify({ uid: 'u-1', exp: Math.floor(Date.now() / 1000) + 3600 })).toString('base64url');
    const sig = crypto.createHmac('sha256', 'test-secret-key').update(payload).digest('base64url');
    getCalls = 0;
    putCalls = 0;
    const taskReq = {
      url: '/api/tasks',
      method: 'POST',
      headers: { host: 'hq.example.com', cookie: `offhours_hq_sid=${payload}.${sig}` },
      body: { title: 'Concurrent Task', track: 'Product' },
    };
    const taskRes = mockRes();
    await handler(taskReq, taskRes);
    assert.equal(taskRes.statusCode, 409);
    assert.equal(putCalls, 0);
  } finally {
    __setBlobClientForTest(null);
    if (prevSecret === undefined) delete process.env.HQ_SESSION_SECRET; else process.env.HQ_SESSION_SECRET = prevSecret;
  }
});

test('hq/api CLD-11: persisted authFailures in DB lock out requests even on cold start', async () => {
  const prevSecret = process.env.HQ_SESSION_SECRET;
  process.env.HQ_SESSION_SECRET = 'test-secret-key';
  const now = Date.now();
  const coldIp = '198.51.100.77';
  const persistedDb = {
    meta: { project: 'NOCTIS', company: 'offhours', version: '1.0', updatedAt: new Date().toISOString(), rev: 2 },
    specs: { cogsEur: 40, launchPriceEur: 80, regularPriceEur: 100, vatRatePct: 21 },
    subsystems: [], tasks: [], batchUnits: [], launchGate: [], vault: [], decisions: [], activity: [],
    memberStatuses: {},
    authFailures: { [coldIp]: Array.from({ length: 10 }, (_, i) => now - i * 100) },
    users: [],
  };
  __setBlobClientForTest({
    async get() {
      return { statusCode: 200, stream: makeStream(JSON.stringify(persistedDb)), blob: { etag: 'etag-2' } };
    },
    async put() {
      return { etag: 'etag-3' };
    },
  });
  try {
    const req = {
      url: '/api/auth/login',
      method: 'POST',
      headers: { host: 'hq.example.com', 'x-forwarded-for': coldIp },
      body: { name: 'Nobody', password: 'password12345' },
    };
    const res = mockRes();
    await handler(req, res);
    assert.equal(res.statusCode, 429);
    assert.match(JSON.parse(res.body).error, /Too many failed logins/);
  } finally {
    __setBlobClientForTest(null);
    if (prevSecret === undefined) delete process.env.HQ_SESSION_SECRET; else process.env.HQ_SESSION_SECRET = prevSecret;
  }
});
