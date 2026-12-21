// The work apps. Every label is meant to be understood without explanation.
import { h, fill, store, act, dialog, confirmBox, openApp, apps, prefs } from './core.js';
import { icon } from './icons.js';
import { PEOPLE, EVERYONE, UNIT_STAGES, STAGE_WORDS, PHASES, GROUPS, groupOf, isGroup } from './people.js';
import { HISTORY } from './history.js';

const data = () => store.data;
const whoOptions = () => [...GROUPS.map((g) => [g.name, `${g.name} group`]), ...PEOPLE.map((p) => [p.name, p.name]), [EVERYONE, 'Anyone / everyone']];
const euro = (n) => `€${Number(n || 0).toLocaleString('en-IE', { maximumFractionDigits: 2 })}`;
export const openJobs = (who) => data().jobs.filter((j) => j.for === who && j.status !== 'done');
const order = { stuck: 0, doing: 1, todo: 2, done: 3 };
const byImportance = (a, b) => order[a.status] - order[b.status] || Number(b.urgent) - Number(a.urgent);
const avatar = (name, size = 24) => {
  const p = PEOPLE.find((x) => x.name === name);
  return h('img.avatar', { src: `/employee/assets/users/${p?.pic || 'guest'}.png`, alt: '', width: size, height: size, draggable: false });
};
export { avatar };

function empty(message, button) { return h('div.empty', h('p', message), button); }
function del(label, action) {
  return h('button.link.danger', { onclick: async () => { if (await confirmBox('Delete?', `Delete "${label}"? You can get it back from the Recycle Bin.`, 'Delete')) act(action, 'Moved to the Recycle Bin.'); } }, 'Delete');
}

export async function newJob(forWho = store.who) {
  const v = await dialog({
    title: 'New job', ok: 'Add job',
    fields: [
      { name: 'title', label: 'What needs doing?', placeholder: 'e.g. Take photos of the white case', max: 140 },
      { name: 'for', label: 'Who does it?', type: 'select', options: whoOptions(), value: forWho },
      { name: 'due', label: 'By when? (optional)', placeholder: 'e.g. Friday', max: 40 },
      { name: 'urgent', label: 'This is urgent', type: 'checkbox' },
      { name: 'notes', label: 'Anything else to know? (optional)', type: 'textarea' },
    ],
  });
  if (v?.title.trim()) act({ type: 'job.add', ...v }, `Job added for ${v.for}.`);
}

async function editJob(j) {
  const v = await dialog({
    title: 'Change job', ok: 'Save',
    fields: [
      { name: 'title', label: 'What needs doing?', value: j.title, max: 140 },
      { name: 'for', label: 'Who does it?', type: 'select', options: whoOptions(), value: j.for },
      { name: 'due', label: 'By when?', value: j.due, max: 40 },
      { name: 'urgent', label: 'This is urgent', type: 'checkbox', value: j.urgent },
      { name: 'notes', label: 'Notes', type: 'textarea', value: j.notes },
    ],
  });
  if (v) act({ type: 'job.edit', id: j.id, ...v }, 'Job changed.');
}

async function stuck(j) {
  const v = await dialog({ title: "I'm stuck", message: 'The team will see this, so someone can help.', ok: 'Ask for help', fields: [{ name: 'why', label: 'What is stopping you?', type: 'textarea', max: 300 }] });
  if (v?.why.trim()) act({ type: 'job.status', id: j.id, status: 'stuck', why: v.why }, 'The team can now see you need help.');
}

function jobCard(j, { showOwner = false } = {}) {
  const set = (status, msg) => () => act({ type: 'job.status', id: j.id, status }, msg);
  return h(`article.job.${j.status}`,
    h('div.jobtop',
      j.urgent && j.status !== 'done' ? h('span.pill.red', 'URGENT') : null,
      j.status === 'doing' ? h('span.pill.blue', 'Working on it') : null,
      j.status === 'stuck' ? h('span.pill.orange', 'Needs help') : null,
      showOwner ? h('span.owner', avatar(j.for, 18), j.for) : null,
      j.due ? h('span.due', `By: ${j.due}`) : null),
    h('h3', j.title),
    j.why ? h('p.why', `Stuck: ${j.why}`) : null,
    j.notes ? h('details', h('summary', 'More info'), h('p', j.notes)) : null,
    h('div.jobbtns',
      j.status === 'todo' ? h('button.btn', { onclick: set('doing', 'Good luck!') }, '▶ Start') : null,
      j.status !== 'done' ? h('button.btn.green', { onclick: set('done', 'Nice one. Job finished!') }, '✓ Done') : null,
      j.status === 'stuck' ? h('button.btn', { onclick: set('doing', 'Glad you are moving again.') }, 'Unstuck now') : j.status !== 'done' ? h('button.btn.amber', { onclick: () => stuck(j) }, "I'm stuck") : null,
      j.status === 'done' ? h('button.btn', { onclick: set('todo', 'Put back on the list.') }, 'Not finished after all') : null,
      h('span.spacer'),
      h('button.link', { onclick: () => editJob(j) }, 'Change'),
      del(j.title, { type: 'job.delete', id: j.id })));
}

const stepsIn = (phase) => data().checklist.filter((c) => c.phase === phase);
// "Launch" progress counts only what has to happen before and at launch.
function launchProgress() {
  const list = data().checklist.filter((c) => !PHASES.find((p) => p.id === c.phase)?.after);
  const done = list.filter((c) => c.done).length;
  return { done, total: list.length, pct: list.length ? Math.round((done / list.length) * 100) : 0 };
}
const bar = (pct) => h('div.progress', { role: 'progressbar', 'aria-valuenow': pct }, h('div', { style: { width: `${pct}%` } }));

apps.myjobs = {
  title: 'My Jobs', icon: 'myjobs', w: 660, h: 540, live: true,
  render(body) {
    const me = store.who;
    const mine = openJobs(me).sort(byImportance);
    const group = groupOf(me);
    const shared = openJobs(group).sort(byImportance);
    const free = openJobs(EVERYONE).sort(byImportance);
    const finished = data().jobs.filter((j) => j.doneBy === me && j.status === 'done').slice(0, 5);
    const p = launchProgress();
    const status = h('input', { value: data().status[me] || '', placeholder: 'e.g. soldering unit 3', maxLength: 140, 'aria-label': 'What I am doing' });
    fill(body, h('div.hero', avatar(me, 44), h('div', h('h2', `Hi ${me}!`), h('p', mine.length ? `You have ${mine.length} job${mine.length > 1 ? 's' : ''}. Do the top one first.` : shared.length ? `Take one from the ${group} jobs and press Start.` : 'You have no jobs right now.')), h('button.btn.primary.big', { onclick: () => newJob() }, '+ New job')),
      h('form.statusline', { onsubmit: (e) => { e.preventDefault(); status.blur(); act({ type: 'status.set', text: status.value }, 'The team can see it.'); } }, h('label', 'Right now I am:'), status, h('button.btn', 'Tell team')),
      mine.length ? mine.map((j) => jobCard(j)) : shared.length ? null : empty('Pick one from "Up for grabs" below, or add your own.'),
      shared.length ? [h('h4.section', `${group} jobs (press Start to take one)`), shared.map((j) => jobCard(j))] : null,
      free.length ? [h('h4.section', 'Up for grabs (anyone can take these)'), free.map((j) => jobCard(j))] : null,
      finished.length ? [h('h4.section', 'You finished'), h('ul.done', finished.map((j) => h('li', `✓ ${j.title}`)))] : null,
      h('button.footlink', { onclick: () => openApp('road') }, `Path to launch: ${p.pct}% done`, bar(p.pct)));
  },
};

apps.team = {
  title: 'Team Jobs', icon: 'team', w: 720, h: 540, live: true,
  render(body) {
    const stuckJobs = data().jobs.filter((j) => j.status === 'stuck');
    const viewing = prefs.get('teamView', null);
    fill(body, stuckJobs.length ? h('div.alertbar', h('b', '🆘 Needs help'), stuckJobs.map((j) => h('p', h('b', `${j.for}: `), `${j.title}. "${j.why}"`))) : null,
      h('p.hint', 'Click a group or a person to see their jobs.'),
      [...GROUPS, { name: EVERYONE, members: [] }].map((g) => {
        const card = (name, pic, title, sub) => h(`button.person${viewing === name ? '.on' : ''}`, { onclick: () => { prefs.set('teamView', viewing === name ? null : name); apps.team.render(body); body.querySelector('.picked')?.scrollIntoView({ block: 'start' }); } },
          avatar(pic, 36), h('span', h('b', title), h('small', sub), h('em', `${openJobs(name).length} to do`)));
        const shared = g.name === EVERYONE;
        return h('section.group', h('h4.section', shared ? 'Anyone' : g.name),
          h('div.people',
            card(g.name, g.name, shared ? 'Up for grabs' : `${g.name} jobs`, shared ? 'Nobody has these yet' : 'Shared by the group'),
            g.members.map((n) => card(n, n, n, data().status[n] || PEOPLE.find((p) => p.name === n).role))));
      }),
      viewing ? [
        h('h4.section.picked', `${viewing === EVERYONE ? 'Up for grabs' : isGroup(viewing) ? `${viewing} group jobs` : `${viewing}'s jobs`}`, h('button.btn.small', { onclick: () => newJob(viewing) }, '+ Add a job here')),
        openJobs(viewing).length ? openJobs(viewing).sort(byImportance).map((j) => jobCard(j)) : empty('Nothing on the list.'),
      ] : null,
      h('h4.section', 'What just happened'),
      h('ul.activity', data().activity.slice(0, 12).map((a) => h('li', h('b', a.who), ` ${a.what}`, h('time', new Date(a.at).toLocaleString([], { weekday: 'short', hour: '2-digit', minute: '2-digit' }))))),
      data().activity.length ? null : h('p.hint', 'Nothing yet.'));
  },
};

const openPhases = new Set();
let pathTouched = false;

async function newStep(phase) {
  const v = await dialog({ title: 'New step', ok: 'Add', fields: [
    { name: 'label', label: 'What has to happen?', max: 180 },
    { name: 'phase', label: 'Which part of the path?', type: 'select', options: PHASES.map((p) => [p.id, p.title]), value: phase },
    { name: 'for', label: 'Who makes sure?', type: 'select', options: whoOptions(), value: store.who },
  ] });
  if (v?.label.trim()) act({ type: 'check.add', ...v }, 'Step added.');
}

apps.road = {
  title: 'Path to Launch', icon: 'road', w: 680, h: 560, live: true,
  render(body) {
    const p = launchProgress();
    const current = PHASES.find((ph) => stepsIn(ph.id).some((c) => !c.done));
    const next = current && stepsIn(current.id).find((c) => !c.done);
    if (!pathTouched && current) { openPhases.clear(); openPhases.add(current.id); }
    const row = (c) => h(`div.step${c.done ? '.done' : ''}`,
      h('div.checkrow', h('input', { id: `step-${c.id}`, type: 'checkbox', checked: c.done, onchange: (e) => act({ type: 'check.toggle', id: c.id, done: e.target.checked }, e.target.checked ? 'Ticked off!' : 'Unticked.') }), h('label', { htmlFor: `step-${c.id}` }, c.label)),
      h('span.owner', avatar(c.for, 18), c.for), del(c.label, { type: 'check.delete', id: c.id }));
    const phase = (ph, n) => {
      const list = stepsIn(ph.id);
      const done = list.filter((c) => c.done).length;
      const state = list.length && done === list.length ? 'done' : ph === current ? 'now' : 'later';
      const open = openPhases.has(ph.id);
      return h(`section.phase.${state}`,
        h('button.phasehead', { 'aria-expanded': open, onclick: () => { pathTouched = true; openPhases[open ? 'delete' : 'add'](ph.id); apps.road.render(body); } },
          h('span.dot', state === 'done' ? '✓' : String(n + 1)),
          h('span.phasename', h('b', ph.title), h('small', ph === current ? `YOU ARE HERE · ${ph.when}` : ph.when)),
          h('span.count', `${done}/${list.length}`), h('span.chev', open ? '▲' : '▼')),
        open ? h('div.phasebody', list.map(row), h('button.link', { onclick: () => newStep(ph.id) }, '+ Add a step here')) : null);
    };
    const column = (after) => h('div.path', PHASES.map((ph, n) => (ph.after === after ? phase(ph, n) : null)));
    fill(body, h('h2', `Launch is ${p.pct}% done`), bar(p.pct),
      next ? h('div.next', h('small', 'NEXT STEP'), h('b', next.label), h('span', isGroup(next.for) ? `${next.for} group` : `${next.for}'s job`)) : h('div.next', h('b', '🎉 Every milestone is ticked!')),
      h('h4.section', 'Before launch'), column(false),
      h('h4.section', '🚀 After launch'), column(true));
  },
};

apps.log = {
  title: 'Work Log', icon: 'about', w: 620, h: 540, live: true,
  render(body) {
    const day = (iso) => new Date(`${iso}T12:00:00`).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });
    const finished = data().jobs.filter((j) => j.doneBy && j.doneAt).sort((a, b) => (a.doneAt < b.doneAt ? 1 : -1));
    fill(body, h('p.hint', 'What has already been done. Jobs you finish in the HQ show up at the top.'),
      finished.length ? [h('h4.section', 'Finished in the HQ'), h('ul.done', finished.map((j) => h('li', `✓ ${j.title} (${j.doneBy}, ${day(j.doneAt.slice(0, 10))})`)))] : null,
      [...new Set(HISTORY.map((e) => e.date))].map((date) => [
        h('h4.section', day(date)),
        HISTORY.filter((e) => e.date === date).map((e) => h('div.logblock', h('b', e.title), h('ul.done', e.items.map((t) => h('li', `✓ ${t}`))))),
      ]));
  },
};

apps.orders = {
  title: 'Orders', icon: 'orders', w: 700, h: 500, live: true,
  render(body) {
    const units = data().units;
    const m = data().money;
    const sold = units.filter((u) => u.buyer).length;
    const paid = units.filter((u) => u.paid);
    const edit = async (u) => {
      const v = await dialog({
        title: u.label, ok: 'Save',
        fields: [
          { name: 'buyer', label: 'Who is buying it? (empty = nobody yet)', value: u.buyer, max: 80 },
          { name: 'stage', label: 'Where is it?', type: 'select', options: UNIT_STAGES.map((s) => [s, STAGE_WORDS[s]]), value: u.stage },
          { name: 'paid', label: 'They have paid', type: 'checkbox', value: u.paid },
          { name: 'cable', label: 'Wants a cable (+€5)', type: 'checkbox', value: u.cable },
          { name: 'stickers', label: 'Wants stickers (+€5)', type: 'checkbox', value: u.stickers },
          { name: 'notes', label: 'Notes', value: u.notes, max: 240 },
        ],
      });
      if (v) act({ type: 'unit.edit', id: u.id, ...v }, `${u.label} saved.`);
    };
    const cash = paid.reduce((t, u) => t + m.launchPrice + (u.cable ? 5 : 0) + (u.stickers ? 5 : 0), 0);
    fill(body, h('h2', `${sold} of ${units.length} spoken for · ${paid.length} paid · ${euro(cash)} collected`),
      h('p.hint', 'Click a box to change it.'),
      h('div.units', units.map((u) => h(`button.unit.${u.stage}`, { onclick: () => edit(u) },
        icon('orders', 30), h('b', u.label), h('span', u.buyer || 'Nobody yet'), h('small', STAGE_WORDS[u.stage]), u.paid ? h('span.pill.green', 'PAID') : u.buyer ? h('span.pill.orange', 'NOT PAID') : null))),
      h('button.btn', { onclick: () => act({ type: 'unit.add' }, 'Unit added.') }, '+ Add a unit'));
  },
};

apps.money = {
  title: 'Money', icon: 'money', w: 540, h: 460, live: true,
  render(body) {
    const m = data().money;
    const left = m.launchPrice - m.costPerUnit;
    const stat = (label, value, hint) => h('div.stat', h('small', label), h('b', value), hint ? h('span', hint) : null);
    const edit = async () => {
      const f = (name, label) => ({ name, label, type: 'number', value: m[name] });
      const v = await dialog({ title: 'Change money numbers', ok: 'Save', fields: [f('costPerUnit', 'Cost to make one (€)'), f('launchPrice', 'Launch price (€)'), f('regularPrice', 'Normal price later (€)'), f('raised', 'Money raised from shares (€)'), f('spent', 'Money spent (€)')] });
      if (!v) return;
      act({ type: 'money.edit', ...v }, 'Money numbers saved.');
    };
    fill(body, h('h2', 'The money, in plain words'),
      h('div.stats', stat('We raised', euro(m.raised)), stat('We spent', euro(m.spent)), stat('We have about', euro(m.raised - m.spent))),
      h('div.stats', stat('One NOCTIS costs', euro(m.costPerUnit), 'to make'), stat('We sell it for', euro(m.launchPrice), `later ${euro(m.regularPrice)}`), stat('We keep', euro(left), 'per NOCTIS')),
      left < m.launchPrice * 0.1 ? h('div.alertbar', h('b', '⚠ Very little profit'), h('p', `At ${euro(m.launchPrice)} we keep only ${euro(left)} on each one, before any fees. Avner: please check the cost.`)) : null,
      h('button.btn', { onclick: edit }, 'Change these numbers'));
  },
};

apps.files = {
  title: 'Files', icon: 'files', w: 620, h: 480, live: true,
  render(body, win) {
    const list = h('div.filelist');
    const search = h('input.search', { placeholder: 'Search files...', value: win.query || '', oninput: (e) => { win.query = e.target.value; paint(); } });
    const paint = () => {
      const q = (win.query || '').toLowerCase();
      const items = data().files.filter((f) => `${f.title} ${f.about} ${f.where}`.toLowerCase().includes(q));
      fill(list, items.map((f) => h('div.file', icon(/^https?:/.test(f.where) ? 'globe' : 'about', 30),
        h('div', h('b', f.title), f.about ? h('p', f.about) : null, /^https?:\/\//i.test(f.where) ? h('a', { href: f.where, target: '_blank', rel: 'noopener noreferrer' }, 'Open link ↗') : h('code', f.where)),
        del(f.title, { type: 'file.delete', id: f.id }))), items.length ? '' : empty('No files found.'));
    };
    const add = async () => {
      const v = await dialog({ title: 'Add a file or link', ok: 'Add', fields: [{ name: 'title', label: 'Name', max: 120 }, { name: 'where', label: 'Link, or where to find it', placeholder: 'https://...' }, { name: 'about', label: 'What is it? (optional)', type: 'textarea' }] });
      if (v?.title.trim()) act({ type: 'file.add', ...v }, 'File added.');
    };
    paint();
    fill(body, h('div.toolbar', h('button.btn.primary', { onclick: add }, '+ Add'), search), list);
  },
};

const KINDS = { decision: '✅ We decided', news: '📣 News', idea: '💡 Idea' };
apps.notices = {
  title: 'Notice Board', icon: 'notices', w: 580, h: 480, live: true,
  render(body) {
    const post = async () => {
      const v = await dialog({ title: 'Post on the board', ok: 'Post', fields: [{ name: 'kind', label: 'What is it?', type: 'select', options: Object.entries(KINDS) }, { name: 'text', label: 'Say it in one or two sentences', type: 'textarea', max: 400 }, { name: 'why', label: 'Why? (optional)', max: 400 }] });
      if (v?.text.trim()) act({ type: 'note.add', ...v }, 'Posted.');
    };
    fill(body, h('button.btn.primary', { onclick: post }, '+ Post something'),
      data().notes.map((n) => h(`div.note.${n.kind}`, h('small', `${KINDS[n.kind]} · ${n.by} · ${String(n.at).slice(0, 10)}`), h('p', n.text), n.why ? h('p.whytext', `Why: ${n.why}`) : null, del(n.text.slice(0, 40), { type: 'note.delete', id: n.id }))),
      data().notes.length ? '' : empty('The board is empty.'));
  },
};

apps.bin = {
  title: 'Recycle Bin', icon: 'bin', w: 520, h: 400, live: true,
  render(body) {
    fill(body, h('p.hint', 'Deleted things wait here. Click "Bring back" if it was a mistake.'),
      data().trash.map((t) => h('div.file', icon('bin', 26), h('div', h('b', t.item.title || t.item.label || t.item.text), h('p', `${t.type === 'check' ? 'launch step' : t.type === 'note' ? 'notice' : t.type} deleted by ${t.by}`)), h('button.btn.small', { onclick: () => act({ type: 'bin.restore', id: t.id }, 'It is back.') }, 'Bring back'))),
      data().trash.length ? '' : empty('The bin is empty.'));
  },
};

apps.about = {
  title: 'About NOCTIS - Notepad', icon: 'about', w: 520, h: 440,
  render(body) {
    fill(body, h('pre.notepad', `WHAT WE MAKE
NOCTIS is a bedside companion by offhours.

- Wakes you gradually with SOUND and VIBRATION (no sunrise light).
- Knows your calendar and email.
- Talks only when you HOLD to ask. No wake word, not always listening.
- Sleep info is an estimate from room sound. It is NOT a medical device.
- Case: white marble-effect 3D print.

PRICE
80 euro launch price. 100 euro later. Never higher.

HOW TO TALK ABOUT IT
Plain words a friend or a parent would understand.
`));
  },
};

apps.help = {
  title: 'Help', icon: 'help', w: 500, h: 420,
  render(body) {
    fill(body, h('h2', 'How to use this (30 seconds)'),
      h('ol.help',
        h('li', h('b', 'Open "My Jobs".'), ' That is your to-do list.'),
        h('li', 'Press ', h('b', '▶ Start'), ' when you begin a job.'),
        h('li', 'Press ', h('b', '✓ Done'), ' when you finish it.'),
        h('li', "Press ", h('b', "I'm stuck"), ' if you cannot continue. Someone will help.'),
        h('li', 'Deleted something by mistake? Open the ', h('b', 'Recycle Bin'), '.')),
      h('p', 'That is everything you need. The other icons are extra.'),
      h('button.btn.primary', { onclick: () => openApp('myjobs') }, 'Open My Jobs'));
  },
};

apps.computer = {
  title: 'My Computer', icon: 'computer', w: 560, h: 400,
  render(body) {
    fill(body, ['Work', 'Fun and settings'].map((group, i) => [
      h('h4.section', group),
      h('div.tiles', (i ? ['paint', 'mines', 'calc', 'display', 'help'] : ['myjobs', 'team', 'road', 'log', 'orders', 'money', 'files', 'notices', 'about', 'bin']).map((id) =>
        h('button.tile', { onclick: () => openApp(id) }, icon(apps[id].icon, 36), apps[id].title.replace(' - Notepad', '')))),
    ]));
  },
};
