import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { apply, emptyState, migrate } from '../lib/model.js';
import { createStore } from '../lib/store.js';
import { createHandler } from '../lib/http.js';
import { memoryBlob } from '../lib/memory-blob.js';
import { PHASES, PEOPLE, GROUPS, groupOf } from '../public/js/people.js';

const NOW = '2026-12-21T10:00:00.000Z';
const old = {
  users: [{ name: 'angelo', passwordHash: 'aa:bb' }],
  tasks: [{ id: 't-1', title: 'Flash', owner: 'angelo', status: 'review', priority: 'high' }, { id: 't-2', title: 'QR card', owner: 'Team', status: 'done' }],
  memberStatuses: { angelo: 'old', Angelo: 'Photos' },
  batchUnits: [{ id: 'b1-01', stage: 'qa', buyer: 'Sam', paid: true }],
};

test('old data converts: no accounts, no lowercase angelo', () => {
  const s = migrate(old, NOW);
  assert.equal(s.jobs[0].for, 'Angelo');
  assert.equal(s.jobs[0].status, 'doing');
  assert.equal(s.jobs[1].for, 'Everyone');
  assert.deepEqual(s.status, { Angelo: 'Photos' });
  assert.equal(s.units[0].stage, 'testing');
  assert.doesNotMatch(JSON.stringify(s), /passwordHash|aa:bb|"angelo"/);
});

test('jobs: add, stuck needs a reason, finishing a shared job claims it, delete can be undone', () => {
  let s = apply(emptyState(NOW), 'Niv', { type: 'job.add', title: 'Call sponsor', for: 'Everyone' }, NOW);
  const id = s.jobs[0].id;
  assert.throws(() => apply(s, 'Niv', { type: 'job.status', id, status: 'stuck' }, NOW), /stuck/);
  s = apply(s, 'Karam', { type: 'job.status', id, status: 'done' }, NOW);
  assert.equal(s.jobs[0].for, 'Karam');
  s = apply(s, 'Karam', { type: 'job.delete', id }, NOW);
  assert.equal(s.jobs.length, 0);
  s = apply(s, 'Karam', { type: 'bin.restore', id: s.trash[0].id }, NOW);
  assert.equal(s.jobs[0].title, 'Call sponsor');
});

test('only teammates can change things, and only with known actions', () => {
  assert.throws(() => apply(emptyState(NOW), 'angelo', { type: 'job.add', title: 'x' }, NOW), /name/);
  assert.throws(() => apply(emptyState(NOW), 'Ben', { type: '__proto__' }, NOW), /Unknown/);
});

test('store migrates once, never writes the old file, and keeps both of two simultaneous saves', async () => {
  const blob = memoryBlob({ 'hq/db.json': old });
  const a = createStore(blob, { path: 'hq/v2.json' });
  const b = createStore(blob, { path: 'hq/v2.json' });
  const add = (title) => (s) => apply(s, 'Ben', { type: 'job.add', title }, NOW);
  await Promise.all([a.update(add('one')), b.update(add('two'))]);
  const saved = JSON.parse(blob.files.get('hq/v2.json').body);
  assert.deepEqual(saved.jobs.map((j) => j.title).filter((t) => t === 'one' || t === 'two').sort(), ['one', 'two']);
  assert.equal(blob.files.get('hq/db.json').etag, '1');
  assert.ok([...blob.files.keys()].some((k) => k.includes('backup')));
});

test('a storage outage is reported, not treated as an empty database', async () => {
  const blob = { get: async () => { throw new Error('socket hang up'); }, put: async () => assert.fail('must not write') };
  await assert.rejects(createStore(blob, { path: 'hq/v2.json' }).load(), /cannot reach/);
});

test('http: other websites cannot submit changes', async () => {
  const server = http.createServer(createHandler(createStore(memoryBlob(), { path: 'p.json' })));
  await new Promise((r) => server.listen(0, r));
  const url = `http://localhost:${server.address().port}`;
  const post = (headers) => fetch(`${url}/api/action`, { method: 'POST', headers, body: JSON.stringify({ who: 'Ben', action: { type: 'status.set', text: 'hi' } }) });
  assert.equal((await post({ 'content-type': 'text/plain' })).status, 403);
  assert.equal((await post({ 'content-type': 'application/json', origin: 'https://evil.example' })).status, 403);
  assert.equal((await post({ 'content-type': 'application/json', origin: url })).status, 200);
  assert.equal((await (await fetch(`${url}/api/state`)).json()).status.Ben, 'hi');
  server.close();
});

test('saving works when the storage reports a weak (compressed) version tag', async () => {
  const blob = memoryBlob();
  const real = blob.get;
  blob.get = async (...a) => { const r = await real(...a); return r && { ...r, blob: { etag: `W/${r.blob.etag}` } }; };
  const store = createStore(blob, { path: 'p.json' });
  const next = await store.update((s) => apply(s, 'Niv', { type: 'status.set', text: 'hi' }, NOW));
  assert.equal(next.status.Niv, 'hi');
});

test('plan upgrade: every step has a phase, runs once, and deleted items stay deleted', async () => {
  const blob = memoryBlob({ 'hq/db.json': { tasks: [{ id: 't-9', title: 'Weather plan', status: 'todo' }, { id: 't-5', title: 'Long poll', status: 'todo' }], launchGate: [{ id: 'g-1', label: 'Alarm ok' }] } });
  let t = 0;
  const store = createStore(blob, { path: 'hq/v2.json', clock: () => (t += 60_000) });
  const s = await store.load();
  assert.ok(s.checklist.every((c) => PHASES.some((p) => p.id === c.phase)));
  assert.ok(PHASES.every((p) => s.checklist.some((c) => c.phase === p.id)));
  assert.equal(s.jobs.find((j) => j.id === 't-5').status, 'done');
  assert.ok(!s.jobs.some((j) => j.id === 't-9'));
  const step = s.checklist.find((c) => c.id.startsWith('m-'));
  await store.update((x) => apply(x, 'Ben', { type: 'check.delete', id: step.id }, NOW));
  const again = await store.load();
  assert.ok(!again.checklist.some((c) => c.id === step.id));
  assert.equal(new Set(again.jobs.map((j) => j.id)).size, again.jobs.length);
});

test('jobs fit roles: everyone has real work and only production people get production work', async () => {
  const ids = ['t-2', 't-3', 't-6', 't-7'];
  const blob = memoryBlob({ 'hq/db.json': { tasks: ids.map((id) => ({ id, title: id, owner: 'Ben', status: 'todo' })), launchGate: [{ id: 'g-1', label: 'a', owner: 'Ben' }] } });
  const s = await createStore(blob, { path: 'hq/v2.json' }).load();
  const production = ['Angelo', 'Nicholas', 'Production'];
  for (const id of [...ids, 'p-flash', 'p-specs', 'p-ci']) assert.ok(production.includes(s.jobs.find((j) => j.id === id).for), id);
  assert.ok(production.includes(s.checklist.find((c) => c.id === 'g-1').for));
  for (const p of PEOPLE) assert.ok(s.jobs.filter((j) => [p.name, groupOf(p.name)].includes(j.for) && j.status !== 'done').length >= 3, `${p.name} needs jobs`);
});

test('groups: production jobs are shared, and pressing start takes one', async () => {
  assert.deepEqual(GROUPS.map((g) => g.name), ['CEO', 'Production', 'Sales', 'Finance']);
  assert.deepEqual(GROUPS.flatMap((g) => g.members).sort(), PEOPLE.map((p) => p.name).sort());
  assert.deepEqual(GROUPS[1].members, ['Angelo', 'Nicholas', 'Ben']);
  const s = await createStore(memoryBlob({}), { path: 'hq/v2.json' }).load();
  assert.equal(s.jobs.find((j) => j.id === 'p-ci').for, 'Production');
  let next = apply(s, 'Ben', { type: 'job.add', title: 'x', for: 'Production' }, NOW);
  const id = next.jobs[0].id;
  assert.equal(next.jobs[0].for, 'Production');
  assert.equal(apply(next, 'Niv', { type: 'job.status', id, status: 'doing' }, NOW).jobs[0].for, 'Production');
  next = apply(next, 'Nicholas', { type: 'job.status', id, status: 'doing' }, NOW);
  assert.equal(next.jobs[0].for, 'Nicholas');
});

test('offhours.tech/employee: saves arriving through the website are allowed, other sites are not', async () => {
  const handler = createHandler(createStore(memoryBlob({}), { path: 'hq/v2.json' }));
  const call = async (origin, url = '/api/action') => {
    const res = { headers: {}, setHeader(k, v) { this.headers[k] = v; }, end() {} };
    await handler({ method: 'POST', url, headers: { origin, host: 'offhours-hq-two.vercel.app', 'content-type': 'application/json' }, body: { who: 'Ben', action: { type: 'status.set', text: 'hi' } } }, res);
    return res.statusCode;
  };
  assert.equal(await call('https://www.offhours.tech'), 200);
  assert.equal(await call('https://offhours.tech', '/employee/api/action'), 200);
  assert.equal(await call('https://evil.example'), 403);
});
