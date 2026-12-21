// Boot -> "Who are you?" -> desktop -> log off / turn off.
import { h, store, prefs, refresh, apps, openApp, closeAll, dialog, balloon, sound } from './core.js';
import { icon } from './icons.js';
import { openJobs, newJob, avatar } from './apps.js';
import { applyWallpaper } from './fun.js';
import { PEOPLE, EVERYONE, GROUPS, groupOf } from './people.js';

const root = document.getElementById('root');
const show = (el) => root.replaceChildren(el);
const DESKTOP = ['myjobs', 'team', 'road', 'log', 'orders', 'money', 'files', 'notices', 'help', 'computer', 'about', 'bin'];

function boot(next) {
  let finished = false;
  const go = () => { if (finished) return; finished = true; try { sessionStorage.setItem('oxp.booted', '1'); } catch { /* fine */ } next(); };
  show(h('div.boot', { onclick: go },
    icon('flag', 96), h('h1', 'offhours', h('sup', 'XP')), h('p', 'NOCTIS Edition'),
    h('div.loader', h('div', h('i'), h('i'), h('i'))), h('small', 'Click to skip')));
  setTimeout(go, 2600);
}

function welcome() {
  closeAll();
  store.who = null;
  document.querySelector('.balloon')?.remove();
  const last = prefs.get('who', null);
  show(h('div.welcome',
    h('div.band'),
    h('main',
      h('div.intro', icon('flag', 84), h('h1', 'offhours', h('sup', 'XP')), h('p', 'To begin, click your name')),
      h('div.users', GROUPS.map((g) => [h('h2.grouphead', g.name), g.members.map((n) => PEOPLE.find((p) => p.name === n)).map((p) => h(`button.user${p.name === last ? '.last' : ''}`, { onclick: () => logOn(p.name) },
        avatar(p.name, 48), h('span', h('b', p.name), h('small', p.role), h('em', p.does))))]))),
    h('div.band.foot', h('button.off', { onclick: turnOff }, icon('power', 24), 'Turn off computer'), h('span', 'No password. Just pick who you are.'))));
}

async function logOn(name) {
  sound('click');
  store.who = name;
  prefs.set('who', name);
  show(h('div.welcome.loading', h('div.band'), h('main', h('h1', 'welcome'), h('p', `Loading ${name}'s desktop...`)), h('div.band.foot')));
  try {
    await refresh();
  } catch (err) {
    await dialog({ title: 'Cannot start', message: err.message, ok: 'Try again', cancel: null, iconName: 'warning' });
    return welcome();
  }
  desktop();
  sound('start');
}

function desktop() {
  const me = store.who;
  const clock = h('time');
  const tick = () => { const d = new Date(); clock.textContent = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }); clock.title = d.toDateString(); };
  tick();
  const startBtn = h('button.start', { 'aria-label': 'start', 'aria-expanded': false, onclick: (e) => { e.stopPropagation(); toggleMenu(); } }, h('img', { src: '/employee/assets/icons/start.png', alt: 'start', draggable: false }));
  const menu = startMenu();
  const toggleMenu = (open = menu.hidden) => { menu.hidden = !open; startBtn.setAttribute('aria-expanded', open); };
  menu.addEventListener('click', () => toggleMenu(false));

  const wall = h('main.desktop', {
    onpointerdown: (e) => { toggleMenu(false); document.querySelector('.context')?.remove(); if (e.target === wall) for (const i of wall.querySelectorAll('.deskicon')) i.blur(); },
    oncontextmenu: (e) => { if (e.target.closest('.window')) return; e.preventDefault(); contextMenu(e.clientX, e.clientY); },
  },
    h('nav.icons', DESKTOP.map((id) => h(`button.deskicon${id === 'bin' ? '.corner' : ''}`, { onclick: () => openApp(id) }, icon(apps[id].icon, 40), h('span', apps[id].title.replace(' - Notepad', ''))))),
    h('div', { id: 'windows' }));

  show(h('div.xp', wall, menu,
    h('footer.taskbar', startBtn, h('div', { id: 'tasks' }),
      h('div.tray', h('button.traybtn', { title: 'Help', onclick: () => openApp('help') }, icon('help', 16)), avatar(me, 18), h('span.trayname', me), clock))));
  clearInterval(desktop.clock);
  desktop.clock = setInterval(tick, 10_000);

  openApp('myjobs');
  const n = openJobs(me).length + openJobs(groupOf(me)).length;
  setTimeout(() => store.who === me && balloon(`Hello ${me}`, n ? `You have ${n} job${n > 1 ? 's' : ''} waiting. Click here to see.` : `No jobs for you. ${openJobs(EVERYONE).length} are up for grabs.`, () => openApp('myjobs')), 900);
}

function startMenu() {
  const me = store.who;
  const item = (id, sub) => h('button', { onclick: () => openApp(id) }, icon(apps[id].icon, sub ? 30 : 22), h('span', h('b', apps[id].title.replace(' - Notepad', '')), sub ? h('small', sub) : null));
  return h('div.startmenu', { hidden: true },
    h('header', avatar(me, 40), h('b', me)),
    h('div.cols',
      h('div.left', item('myjobs', 'Your to-do list'), item('team', 'Who is doing what'), item('road', 'Every milestone'), item('log', 'What we have done'), item('orders', 'Who bought one'),
        h('button.newjob', { onclick: () => newJob() }, icon('myjobs', 30), h('span', h('b', '+ New job'), h('small', 'Add something to do')))),
      h('div.right', item('money'), item('files'), item('notices'), item('about'), h('hr'), item('computer'), item('paint'), item('mines'), item('calc'), item('display'), item('help'))),
    h('footer',
      h('button', { onclick: () => { sound('logoff'); welcome(); } }, icon('key', 22), 'Log Off'),
      h('button', { onclick: turnOff }, icon('power', 22), 'Turn Off Computer')));
}

function contextMenu(x, y) {
  document.querySelector('.context')?.remove();
  const item = (label, fn) => h('button', { onclick: () => { el.remove(); fn(); } }, label);
  const el = h('div.context', item('New job...', () => newJob()), item('Refresh', () => refresh().catch(() => {})), item('Change background...', () => openApp('display')), item('Help', () => openApp('help')));
  el.style.left = `${Math.min(x, innerWidth - 200)}px`;
  el.style.top = `${Math.min(y, innerHeight - 180)}px`;
  document.body.append(el);
}

function turnOff() {
  const overlay = h('div.modal.shutdown',
    h('div.offbox',
      h('header', 'Turn off computer', icon('flag', 30)),
      h('div.choices',
        h('button', { onclick: () => { overlay.remove(); screensaver(); } }, icon('key', 44), 'Stand By'),
        h('button', { onclick: () => { overlay.remove(); sound('bye'); closeAll(); store.who = null; show(h('div.boot.off', h('p', 'It is now safe to close this tab.'), h('button.btn', { onclick: () => boot(welcome) }, 'Turn on again'))); } }, icon('power', 44), 'Turn Off'),
        h('button', { onclick: () => { overlay.remove(); closeAll(); store.who = null; boot(welcome); } }, icon('computer', 44), 'Restart')),
      h('footer', h('button.btn', { onclick: () => overlay.remove() }, 'Cancel'))));
  document.body.append(overlay);
}

function screensaver() {
  if (document.querySelector('.saver')) return;
  const el = h('div.saver', h('div.bounce-x', h('div.bounce-y', icon('flag', 96))), h('p', 'Move the mouse or tap to wake'));
  document.body.append(el);
  // A short pause so the click that started it does not end it.
  setTimeout(() => { for (const type of ['pointermove', 'pointerdown', 'keydown']) addEventListener(type, wake, { once: true }); }, 600);
  function wake() { el.remove(); lastInput = Date.now(); for (const type of ['pointermove', 'pointerdown', 'keydown']) removeEventListener(type, wake); }
}

// Sync once a minute, only while the tab is visible and someone is actually there (saves free-plan quota).
let lastInput = Date.now();
for (const type of ['pointerdown', 'keydown', 'pointermove']) addEventListener(type, () => { lastInput = Date.now(); }, { passive: true });
const sync = () => { if (store.who && !document.hidden) refresh().catch(() => {}); };
setInterval(() => {
  const idle = Date.now() - lastInput;
  if (idle < 3 * 60_000) sync();
  else if (store.who && idle > 6 * 60_000 && !document.hidden) screensaver();
}, 60_000);
document.addEventListener('visibilitychange', sync);
addEventListener('keydown', (e) => { if (e.key === 'Escape') { document.querySelector('.context')?.remove(); const m = document.querySelector('.startmenu'); if (m) m.hidden = true; } });

applyWallpaper();
let booted = false;
try { booted = Boolean(sessionStorage.getItem('oxp.booted')); } catch { /* fine */ }
if (booted) welcome(); else boot(welcome);
