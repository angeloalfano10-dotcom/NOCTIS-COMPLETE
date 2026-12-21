// Shared plumbing: element builder, saved data, dialogs and the window manager.
import { icon } from './icons.js';

/** h('div.a.b', {onclick}, child, 'text'). Text is always inserted as text, never as HTML. */
export function h(spec, props, ...kids) {
  const [tag, ...classes] = spec.split('.');
  const el = document.createElement(tag || 'div');
  if (classes.length) el.className = classes.join(' ');
  if (props != null && (typeof props !== 'object' || props instanceof Node || Array.isArray(props))) { kids.unshift(props); props = null; }
  for (const [k, v] of Object.entries(props || {})) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.classList.add(...String(v).split(' ').filter(Boolean));
    else if (k === 'style') Object.assign(el.style, v);
    else if (k in el && k !== 'list') el[k] = v;
    else el.setAttribute(k, v);
  }
  el.append(...kids.flat(Infinity).filter((c) => c !== null && c !== undefined && c !== false));
  return el;
}

/** Like replaceChildren, but skips empty values and flattens lists. */
export const fill = (el, ...kids) => el.replaceChildren(...kids.flat(Infinity).filter((c) => c !== null && c !== undefined && c !== false && c !== ''));

export const store = {
  who: null,
  data: null,
  listeners: new Set(),
  onChange(fn) { this.listeners.add(fn); },
  set(data) {
    if (this.data && data.rev < this.data.rev) return; // an older copy from a slow server
    const changed = !this.data || data.rev !== this.data.rev;
    this.data = data;
    if (changed) for (const fn of this.listeners) fn();
  },
};

export const prefs = {
  get(key, fallback) { try { return JSON.parse(localStorage.getItem(`oxp.${key}`)) ?? fallback; } catch { return fallback; } },
  set(key, value) { try { localStorage.setItem(`oxp.${key}`, JSON.stringify(value)); } catch { /* private mode */ } },
};

async function request(url, options) {
  let res;
  try { res = await fetch(url, options); } catch { throw new Error('No internet. Check your connection and try again.'); }
  const data = await res.json().catch(() => null);
  if (!res.ok || !data) throw new Error(data?.error || 'The server did not answer. Try again.');
  return data;
}

export async function refresh() { store.set(await request('/employee/api/state', { cache: 'no-store' })); }

/** Send one change. Returns true when it saved. */
export async function act(action, doneMessage) {
  try {
    store.set(await request('/employee/api/action', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ who: store.who, action }) }));
    if (action.type.endsWith('.delete')) sound('recycle');
    if (doneMessage) balloon('Saved', doneMessage);
    return true;
  } catch (err) {
    alertBox('That did not save', err.message);
    return false;
  }
}

// ---------- Windows XP sounds ----------
const SOUNDS = { ok: 'ding', error: 'critical-stop', start: 'startup', bye: 'shutdown', logoff: 'logoff-sound', click: 'start', balloon: 'balloon', recycle: 'recycle' };
export function sound(name) {
  if (!prefs.get('sound', true)) return;
  const audio = new Audio(`/employee/assets/sounds/${SOUNDS[name]}.mp3`);
  audio.volume = 0.5;
  audio.play().catch(() => {}); // browsers block sound until the first click
}

// ---------- balloon tip ----------
let balloonTimer;
export function balloon(title, message, onClick) {
  document.querySelector('.balloon')?.remove();
  const el = h('div.balloon', { role: 'status', onclick: () => { el.remove(); onClick?.(); } }, h('b', title), h('span', message));
  document.body.append(el);
  sound('balloon');
  clearTimeout(balloonTimer);
  balloonTimer = setTimeout(() => el.remove(), 6000);
}

const control = (label, run) => h('button', { type: 'button', 'aria-label': label, onclick: (e) => { e.stopPropagation(); run(); } });

// ---------- dialogs ----------
/**
 * dialog({ title, message, fields: [{name,label,type,options,value,placeholder}], ok, cancel })
 * resolves to the field values, or null if cancelled.
 */
export function dialog({ title, message, fields = [], ok = 'OK', cancel = 'Cancel', iconName }) {
  return new Promise((resolve) => {
    const inputs = {};
    const rows = fields.map((f) => {
      let input;
      if (f.type === 'select') input = h('select', f.options.map(([value, label]) => h('option', { value }, label)));
      else if (f.type === 'textarea') input = h('textarea', { rows: 3, maxLength: f.max || 600, placeholder: f.placeholder || '' });
      else input = h('input', { type: f.type || 'text', maxLength: f.max || 300, placeholder: f.placeholder || '', ...(f.type === 'number' ? { step: 'any', min: 0 } : {}) });
      if (f.type === 'checkbox') input.checked = Boolean(f.value);
      else if (f.value !== undefined) input.value = f.value;
      inputs[f.name] = input;
      if (f.type !== 'checkbox') return h('label.field', f.label, input);
      input.id = `field-${f.name}`; // XP.css draws the box on the label that follows the input
      return h('div.checkrow', input, h('label', { htmlFor: input.id }, f.label));
    });
    const close = (result) => { back.remove(); document.removeEventListener('keydown', onKey, true); resolve(result); };
    const submit = (e) => {
      e.preventDefault();
      close(Object.fromEntries(Object.entries(inputs).map(([k, i]) => [k, i.type === 'checkbox' ? i.checked : i.value])));
    };
    const onKey = (e) => { if (e.key === 'Escape') { e.stopPropagation(); close(null); } };
    const back = h('div.modal',
      h('form.window.dialog', { onsubmit: submit, role: 'dialog', 'aria-label': title },
        h('div.title-bar', h('div.title-bar-text', title), h('div.title-bar-controls', control('Close', () => close(null)))),
        h('div.body',
          message ? h('div.msg', iconName ? icon(iconName, 34) : null, h('p', message)) : null,
          rows,
          h('div.buttons', h('button.btn.primary', { type: 'submit' }, ok), cancel ? h('button.btn', { type: 'button', onclick: () => close(null) }, cancel) : null))));
    document.body.append(back);
    document.addEventListener('keydown', onKey, true);
    (Object.values(inputs)[0] || back.querySelector('.btn')).focus();
  });
}

export function alertBox(title, message) { sound('error'); return dialog({ title, message, cancel: null, iconName: 'warning' }); }
export async function confirmBox(title, message, ok = 'Yes') { return Boolean(await dialog({ title, message, ok, cancel: 'No', iconName: 'warning' })); }

// ---------- window manager ----------
export const apps = {}; // id -> { title, icon, w, h, render(body, win), live }
const open = new Map(); // id -> win
let zTop = 10;
const layer = () => document.getElementById('windows');

export function openApp(id) {
  const app = apps[id];
  if (!app || !layer()) return;
  let win = open.get(id);
  if (!win) {
    const body = h('div.body');
    const n = open.size;
    const el = h('section.window', {
      'aria-label': app.title,
      style: { width: `${app.w || 640}px`, height: `${app.h || 460}px`, left: `${Math.max(4, Math.min(130 + n * 28, innerWidth - (app.w || 640) - 8))}px`, top: `${Math.max(4, Math.min(24 + n * 24, innerHeight - (app.h || 460) - 44))}px` },
      onpointerdown: () => focus(id),
    });
    win = { id, app, el, body, min: false };
    const max = () => el.classList.toggle('max');
    const bar = h('div.title-bar', { ondblclick: max },
      h('div.title-bar-text', icon(app.icon, 16), app.title),
      h('div.title-bar-controls',
        control('Minimize', () => { win.min = true; el.hidden = true; paintTasks(); }),
        control('Maximize', max),
        control('Close', () => closeApp(id))));
    drag(bar, el);
    el.append(bar, body);
    open.set(id, win);
    layer().append(el);
    app.render(body, win);
  }
  win.min = false;
  win.el.hidden = false;
  focus(id);
}

export function closeApp(id) {
  const win = open.get(id);
  if (!win) return;
  win.cleanup?.();
  win.el.remove();
  open.delete(id);
  paintTasks();
}

export function closeAll() { for (const id of [...open.keys()]) closeApp(id); }

function focus(id) {
  const win = open.get(id);
  if (!win) return;
  if (Number(win.el.style.zIndex) !== zTop || !win.el.style.zIndex) win.el.style.zIndex = ++zTop;
  for (const w of open.values()) w.el.classList.toggle('inactive', w !== win);
  paintTasks();
}

function paintTasks() {
  const bar = document.getElementById('tasks');
  if (!bar) return;
  fill(bar, [...open.values()].map((w) => {
    const active = !w.min && Number(w.el.style.zIndex) === zTop;
    return h(`button.task${active ? '.active' : ''}`, {
      onclick: () => { if (active) { w.min = true; w.el.hidden = true; paintTasks(); } else openApp(w.id); },
    }, icon(w.app.icon, 16), h('span', w.app.title));
  }));
}

function drag(handle, el) {
  handle.addEventListener('pointerdown', (e) => {
    if (e.target.closest('button') || el.classList.contains('max') || innerWidth < 700) return;
    const dx = e.clientX - el.offsetLeft;
    const dy = e.clientY - el.offsetTop;
    handle.setPointerCapture(e.pointerId);
    const move = (ev) => {
      el.style.left = `${Math.min(innerWidth - 60, Math.max(60 - el.offsetWidth, ev.clientX - dx))}px`;
      el.style.top = `${Math.min(innerHeight - 70, Math.max(0, ev.clientY - dy))}px`;
    };
    handle.addEventListener('pointermove', move);
    handle.addEventListener('lostpointercapture', () => handle.removeEventListener('pointermove', move), { once: true });
  });
}

/** Re-draw open windows after data changes, without wiping what someone is typing. */
store.onChange(() => {
  for (const w of open.values()) {
    if (!w.app.live) continue;
    const typing = w.body.contains(document.activeElement) && document.activeElement.matches('input:not([type=checkbox]), textarea, select');
    if (typing) continue;
    const top = w.body.scrollTop;
    w.app.render(w.body, w);
    w.body.scrollTop = top;
  }
});
