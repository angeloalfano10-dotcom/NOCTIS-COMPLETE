// Pure data rules: fresh data, conversion of the old HQ data, and every change a teammate can make.
import crypto from 'node:crypto';
import { PEOPLE, EVERYONE, UNIT_STAGES, PHASES, groupOf, isGroup } from '../public/js/people.js';

const JOB_STATUS = ['todo', 'doing', 'stuck', 'done'];
const NOTE_KINDS = ['news', 'decision', 'idea'];

export class UserError extends Error {
  constructor(message, status = 400) { super(message); this.status = status; }
}

const id = (p) => `${p}-${crypto.randomBytes(5).toString('hex')}`;
const text = (v, max) => String(v ?? '').replace(/\u0000/g, '').trim().slice(0, max);
const money = (v, fallback) => {
  if (v === '' || v === null || v === undefined) return fallback;
  const n = Number(v);
  return Number.isFinite(n) ? Math.round(Math.min(1_000_000, Math.max(0, n)) * 100) / 100 : fallback;
};

/** Match any spelling ("angelo", "ANGELO ") to the roster; anything unknown belongs to Everyone. */
export function matchPerson(raw) {
  const key = String(raw ?? '').trim().toLowerCase();
  const hit = PEOPLE.find((p) => p.name.toLowerCase() === key)
    || (key.length >= 4 && PEOPLE.find((p) => p.name.toLowerCase().startsWith(key)));
  return hit ? hit.name : EVERYONE;
}

export function emptyState(now) {
  return {
    version: 2,
    rev: 0,
    updatedAt: now,
    jobs: [],
    checklist: [],
    units: Array.from({ length: 10 }, (_, i) => ({ id: `u-${i + 1}`, label: `Unit ${i + 1}`, stage: 'waiting', buyer: '', paid: false, cable: false, stickers: false, notes: '' })),
    files: [
      { id: 'f-site', title: 'Our public website', where: 'https://offhours.tech', about: 'Preorders and waitlist' },
    ],
    notes: [],
    status: {},
    money: { costPerUnit: 78.96, launchPrice: 80, regularPrice: 100, raised: 620, spent: 319.78 },
    trash: [],
    activity: [],
  };
}

const OLD_STATUS = { backlog: 'todo', todo: 'todo', doing: 'doing', review: 'doing', done: 'done' };
const OLD_STAGE = { printing: 'building', wiring: 'building', flashing: 'building', qa: 'testing', ready: 'ready', delivered: 'delivered' };

/** Convert the old HQ database. Accounts and password hashes are deliberately left behind. */
export function migrate(old, now) {
  const s = emptyState(now);
  s.jobs = (old.tasks || []).map((t) => ({
    id: text(t.id, 40) || id('j'),
    title: text(t.title, 140),
    for: matchPerson(t.owner),
    status: OLD_STATUS[t.status] || 'todo',
    urgent: t.priority === 'high',
    due: text(t.due, 40),
    notes: text(t.notes, 600),
    why: '',
    updatedAt: now,
    doneAt: t.status === 'done' ? now : null,
    doneBy: null,
  }));
  s.checklist = (old.launchGate || []).map((g) => ({ id: text(g.id, 40) || id('c'), label: text(g.label, 180), for: matchPerson(g.owner), done: Boolean(g.done) }));
  if (old.batchUnits?.length) {
    s.units = old.batchUnits.map((u, i) => ({
      id: text(u.id, 40) || id('u'),
      label: `Unit ${i + 1}`,
      stage: OLD_STAGE[u.stage] || 'waiting',
      buyer: text(u.buyer, 80),
      paid: Boolean(u.paid),
      cable: Boolean(u.cable),
      stickers: Boolean(u.stickers),
      notes: text(u.notes, 240),
    }));
  }
  if (old.vault?.length) {
    s.files = old.vault.map((v) => ({ id: text(v.id, 40) || id('f'), title: text(v.title, 120), where: text(v.location, 300), about: text(v.summary, 600) }));
  }
  s.notes = (old.decisions || []).map((d) => ({ id: text(d.id, 40) || id('n'), kind: 'decision', text: text(d.decision, 400), why: text(d.rationale, 400), by: matchPerson(d.author), at: text(d.date, 30) }));
  // Two spellings of one person ("Angelo" and "angelo"): the properly capitalised entry wins.
  const statuses = Object.entries(old.memberStatuses || {}).sort(([a], [b]) => (a < b ? 1 : -1));
  for (const [name, value] of statuses) {
    const who = matchPerson(name);
    if (who !== EVERYONE && text(value, 140)) s.status[who] = text(value, 140);
  }
  const oldPrice = old.specs || {};
  s.money.launchPrice = money(oldPrice.launchPriceEur, 80);
  s.money.regularPrice = money(oldPrice.regularPriceEur, 100);
  s.money.raised = money(oldPrice.capitalEur, 620);
  return s;
}

function find(list, itemId, what) {
  const item = list.find((x) => x.id === itemId);
  if (!item) throw new UserError(`That ${what} is gone. Someone may have deleted it.`, 404);
  return item;
}

function bin(s, type, list, itemId, who, now) {
  const item = find(list, itemId, type);
  list.splice(list.indexOf(item), 1);
  s.trash.unshift({ id: id('t'), type, item, by: who, at: now });
  s.trash.length = Math.min(s.trash.length, 100);
  return item;
}

const BIN_LISTS = { job: 'jobs', check: 'checklist', file: 'files', note: 'notes' };
const need = (value, message) => { if (!value) throw new UserError(message); return value; };
const person = (raw) => (raw === EVERYONE || isGroup(raw) ? raw : matchPerson(raw));

const ACTIONS = {
  'job.add'(s, who, a, now) {
    const title = need(text(a.title, 140), 'Type what needs doing first.');
    s.jobs.unshift({ id: id('j'), title, for: person(a.for || who), status: 'todo', urgent: Boolean(a.urgent), due: text(a.due, 40), notes: text(a.notes, 600), why: '', updatedAt: now, doneAt: null, doneBy: null });
    return `added a job: ${title}`;
  },
  'job.edit'(s, who, a, now) {
    const j = find(s.jobs, a.id, 'job');
    if (a.title !== undefined) j.title = need(text(a.title, 140), 'A job needs a name.');
    if (a.for !== undefined) j.for = person(a.for);
    if (a.urgent !== undefined) j.urgent = Boolean(a.urgent);
    if (a.due !== undefined) j.due = text(a.due, 40);
    if (a.notes !== undefined) j.notes = text(a.notes, 600);
    j.updatedAt = now;
    return `changed the job: ${j.title}`;
  },
  'job.status'(s, who, a, now) {
    const j = find(s.jobs, a.id, 'job');
    if (!JOB_STATUS.includes(a.status)) throw new UserError('Unknown job status.');
    j.why = a.status === 'stuck' ? need(text(a.why, 300), 'Say what you are stuck on.') : '';
    j.status = a.status;
    j.updatedAt = now;
    j.doneAt = a.status === 'done' ? now : null;
    j.doneBy = a.status === 'done' ? who : null;
    // Starting or finishing a shared job (your group's, or anyone's) makes it yours.
    if ((j.for === EVERYONE || j.for === groupOf(who)) && a.status !== 'todo') j.for = who;
    return { doing: 'started', done: 'finished', stuck: 'is stuck on', todo: 'put back' }[a.status] + `: ${j.title}`;
  },
  'job.delete'(s, who, a, now) { return `deleted the job: ${bin(s, 'job', s.jobs, a.id, who, now).title}`; },

  'check.add'(s, who, a) {
    const label = need(text(a.label, 180), 'Type the step first.');
    const phase = PHASES.some((p) => p.id === a.phase) ? a.phase : 'ready';
    s.checklist.push({ id: id('c'), label, for: person(a.for || who), done: false, phase });
    return `added a launch step: ${label}`;
  },
  'check.toggle'(s, who, a) {
    const c = find(s.checklist, a.id, 'step');
    c.done = Boolean(a.done);
    return `${c.done ? 'ticked off' : 'unticked'}: ${c.label}`;
  },
  'check.delete'(s, who, a, now) { return `deleted the step: ${bin(s, 'check', s.checklist, a.id, who, now).label}`; },

  'unit.edit'(s, who, a) {
    const u = find(s.units, a.id, 'unit');
    if (a.stage !== undefined) {
      if (!UNIT_STAGES.includes(a.stage)) throw new UserError('Unknown stage.');
      u.stage = a.stage;
    }
    if (a.buyer !== undefined) u.buyer = text(a.buyer, 80);
    if (a.notes !== undefined) u.notes = text(a.notes, 240);
    for (const k of ['paid', 'cable', 'stickers']) if (a[k] !== undefined) u[k] = Boolean(a[k]);
    return `updated ${u.label}`;
  },
  'unit.add'(s) {
    if (s.units.length >= 100) throw new UserError('That is the most units this list holds.');
    const label = `Unit ${s.units.length + 1}`;
    s.units.push({ id: id('u'), label, stage: 'waiting', buyer: '', paid: false, cable: false, stickers: false, notes: '' });
    return `added ${label}`;
  },

  'file.add'(s, who, a) {
    const title = need(text(a.title, 120), 'Give the file a name.');
    s.files.unshift({ id: id('f'), title, where: text(a.where, 300), about: text(a.about, 600) });
    return `added a file: ${title}`;
  },
  'file.delete'(s, who, a, now) { return `deleted the file: ${bin(s, 'file', s.files, a.id, who, now).title}`; },

  'note.add'(s, who, a, now) {
    const body = need(text(a.text, 400), 'Write something first.');
    s.notes.unshift({ id: id('n'), kind: NOTE_KINDS.includes(a.kind) ? a.kind : 'news', text: body, why: text(a.why, 400), by: who, at: now });
    s.notes.length = Math.min(s.notes.length, 200);
    return `posted on the notice board`;
  },
  'note.delete'(s, who, a, now) { bin(s, 'note', s.notes, a.id, who, now); return 'removed a notice'; },

  'status.set'(s, who, a) {
    s.status[who] = text(a.text, 140);
    return s.status[who] ? `is now: ${s.status[who]}` : 'cleared their status';
  },
  'money.edit'(s, who, a) {
    for (const k of Object.keys(s.money)) if (a[k] !== undefined) s.money[k] = money(a[k], s.money[k]);
    return 'changed the money numbers';
  },
  'bin.restore'(s, who, a) {
    const entry = find(s.trash, a.id, 'thing');
    s.trash.splice(s.trash.indexOf(entry), 1);
    s[BIN_LISTS[entry.type]].unshift(entry.item);
    return `brought back a deleted ${entry.type}`;
  },
};

const LIMITS = { jobs: 500, checklist: 200, files: 300 };

/** Apply one change. Returns a new state; the input is left untouched. */
export function apply(state, who, action, now) {
  if (!PEOPLE.some((p) => p.name === who)) throw new UserError('Pick your name first.', 401);
  if (!action || !Object.hasOwn(ACTIONS, action.type)) throw new UserError('Unknown action.');
  const next = structuredClone(state);
  const what = ACTIONS[action.type](next, who, action, now);
  for (const [key, max] of Object.entries(LIMITS)) {
    if (next[key].length > max && next[key].length > state[key].length) throw new UserError('That list is full. Delete something first.');
  }
  next.activity.unshift({ who, what, at: now });
  next.activity.length = Math.min(next.activity.length, 80);
  next.rev = (state.rev || 0) + 1;
  next.updatedAt = now;
  return next;
}
