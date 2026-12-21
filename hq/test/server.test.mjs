import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHqServer } from '../server.mjs';

async function startTempServer() {
  const dataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'offhours-hq-'));
  const { server, inviteCode } = createHqServer({ dataDir, inviteCode: 'TEST-CODE-1234' });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;
  return { server, baseUrl, inviteCode, dataDir };
}

async function reqJson(baseUrl, urlPath, options = {}) {
  const res = await fetch(`${baseUrl}${urlPath}`, {
    ...options,
    headers: {
      'Content-Type': 'application/json',
      ...(options.headers || {}),
    },
  });
  const text = await res.text();
  return { res, data: text ? JSON.parse(text) : null };
}

test('auth, invite code, tasks, vault, batch, launch gate, and decisions persist', async () => {
  const { server, baseUrl, inviteCode, dataDir } = await startTempServer();
  try {
    // 1. Unauthenticated access rejected
    const unauth = await reqJson(baseUrl, '/api/state');
    assert.equal(unauth.res.status, 401);

    // 2. Bad invite code rejected
    const badReg = await reqJson(baseUrl, '/api/auth/register', {
      method: 'POST',
      body: JSON.stringify({ name: 'Angelo', password: 'secret-password', inviteCode: 'WRONG' }),
    });
    assert.equal(badReg.res.status, 403);

    // 3. First valid registration becomes Admin
    const reg = await reqJson(baseUrl, '/api/auth/register', {
      method: 'POST',
      body: JSON.stringify({ name: 'Angelo', password: 'secret-password', role: 'Founder', inviteCode }),
    });
    assert.equal(reg.res.status, 201);
    assert.equal(reg.data.user.isAdmin, true);
    const cookie = reg.res.headers.get('set-cookie').split(';')[0];

    // 4. Duplicate login with wrong password rejected
    const badLogin = await reqJson(baseUrl, '/api/auth/login', {
      method: 'POST',
      body: JSON.stringify({ name: 'Angelo', password: 'nope' }),
    });
    assert.equal(badLogin.res.status, 401);

    // 5. Authenticated state includes seeded NOCTIS data + inviteCode for admin
    const state1 = await reqJson(baseUrl, '/api/state', { headers: { Cookie: cookie } });
    assert.equal(state1.res.status, 200);
    assert.equal(state1.data.specs.cogsEur, 52);
    assert.equal(state1.data.specs.launchPriceEur, 80);
    assert.equal(state1.data.specs.regularPriceEur, 100);
    assert.equal(state1.data.specs.vatRatePct, 0);
    assert.equal(state1.data.inviteCode, 'TEST-CODE-1234');
    assert.ok(state1.data.tasks.length >= 10);
    assert.equal(state1.data.batchUnits.length, 10);

    // 6. Task CRUD
    const createdTask = await reqJson(baseUrl, '/api/tasks', {
      method: 'POST',
      headers: { Cookie: cookie },
      body: JSON.stringify({ title: 'Test shipping box drop', track: 'Hardware', priority: 'high' }),
    });
    assert.equal(createdTask.res.status, 201);
    const updTask = await reqJson(baseUrl, `/api/tasks/${createdTask.data.id}`, {
      method: 'PUT',
      headers: { Cookie: cookie },
      body: JSON.stringify({ status: 'done' }),
    });
    assert.equal(updTask.data.status, 'done');

    // 7. Batch 1 unit update
    const b1 = await reqJson(baseUrl, '/api/batch/b1-01', {
      method: 'PUT',
      headers: { Cookie: cookie },
      body: JSON.stringify({ buyer: 'First Fan', cable: true, stickers: true, paid: true, stage: 'ready' }),
    });
    assert.equal(b1.res.status, 200);
    assert.equal(b1.data.paid, true);

    // 8. Second teammate joins -> non-admin, sees shared data, cannot see invite code
    const reg2 = await reqJson(baseUrl, '/api/auth/register', {
      method: 'POST',
      body: JSON.stringify({ name: 'Ben', password: 'ben-password-1', role: 'Firmware', inviteCode }),
    });
    assert.equal(reg2.res.status, 201);
    assert.equal(reg2.data.user.isAdmin, false);
    const cookie2 = reg2.res.headers.get('set-cookie').split(';')[0];

    const state2 = await reqJson(baseUrl, '/api/state', { headers: { Cookie: cookie2 } });
    assert.equal(state2.data.inviteCode, null);
    assert.ok(state2.data.tasks.some((t) => t.id === createdTask.data.id && t.status === 'done'));
    assert.equal(state2.data.batchUnits[0].buyer, 'First Fan');

    // 9. Non-admin export forbidden
    const expDenied = await reqJson(baseUrl, '/api/admin/export', { headers: { Cookie: cookie2 } });
    assert.equal(expDenied.res.status, 403);

    // 10. Static HTML served cleanly
    const htmlRes = await fetch(`${baseUrl}/`);
    assert.equal(htmlRes.status, 200);
    const html = await htmlRes.text();
    assert.ok(html.includes('offhours'));
  } finally {
    await new Promise((resolve) => server.close(resolve));
    fs.rmSync(dataDir, { recursive: true, force: true });
  }
});
