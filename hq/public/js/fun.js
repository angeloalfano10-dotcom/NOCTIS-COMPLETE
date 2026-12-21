// Paint, Minesweeper, Calculator and Display settings. Local only; nothing is saved to the team data.
import { h, fill, apps, prefs, sound } from './core.js';

apps.paint = {
  title: 'Paint', icon: 'paint', w: 600, h: 460,
  render(body) {
    const canvas = h('canvas.paint', { width: 560, height: 330 });
    const ctx = canvas.getContext('2d');
    let color = '#000000';
    let size = 4;
    const clear = () => { ctx.fillStyle = '#fff'; ctx.fillRect(0, 0, canvas.width, canvas.height); };
    const point = (e) => { const r = canvas.getBoundingClientRect(); return [(e.clientX - r.left) * (canvas.width / r.width), (e.clientY - r.top) * (canvas.height / r.height)]; };
    canvas.addEventListener('pointerdown', (e) => {
      canvas.setPointerCapture(e.pointerId);
      ctx.strokeStyle = color; ctx.lineWidth = size; ctx.lineCap = ctx.lineJoin = 'round';
      ctx.beginPath(); ctx.moveTo(...point(e)); ctx.lineTo(...point(e)); ctx.stroke();
    });
    canvas.addEventListener('pointermove', (e) => { if (canvas.hasPointerCapture(e.pointerId)) { ctx.lineTo(...point(e)); ctx.stroke(); } });
    clear();
    const colors = ['#000000', '#ffffff', '#e23b2e', '#f4c020', '#35a53d', '#2a70e0', '#7b3fb5', '#8d5a2b'];
    fill(body, h('div.toolbar',
      colors.map((c) => h('button.swatch', { style: { background: c }, 'aria-label': `Colour ${c}`, onclick: () => { color = c; } })),
      h('select', { onchange: (e) => { size = Number(e.target.value); } }, [[4, 'Thin'], [10, 'Medium'], [24, 'Fat']].map(([v, l]) => h('option', { value: v }, l))),
      h('button.btn.small', { onclick: clear }, 'Clear'),
      h('button.btn.small', { onclick: () => h('a', { href: canvas.toDataURL('image/png'), download: 'my-drawing.png' }).click() }, 'Save')), canvas);
  },
};

const W = 9;
const MINES = 10;
const around = (i) => [-1, 0, 1].flatMap((dy) => [-1, 0, 1].map((dx) => {
  const x = (i % W) + dx;
  const y = Math.floor(i / W) + dy;
  return (dx || dy) && x >= 0 && x < W && y >= 0 && y < W ? y * W + x : null;
})).filter((n) => n !== null);

const tile = (name, size = 16) => h('img', { src: `/employee/assets/mines/${name}.png`, alt: '', width: size, height: size, draggable: false });

apps.mines = {
  title: 'Minesweeper', icon: 'mines', w: 320, h: 400,
  render(body) {
    let cells, over, flagMode = false;
    const board = h('div.mines');
    const face = h('button.btn.face', { onclick: () => reset(), 'aria-label': 'New game' });
    const flags = h('button.btn.small', { onclick: () => { flagMode = !flagMode; flags.textContent = flagMode ? '🚩 Flagging: ON' : '🚩 Flag'; } }, '🚩 Flag');
    const count = (i) => around(i).filter((n) => cells[n].mine).length;
    function place(safe) {
      let left = MINES;
      while (left) {
        const i = Math.floor(Math.random() * W * W);
        if (!cells[i].mine && i !== safe && !around(safe).includes(i)) { cells[i].mine = true; left--; }
      }
    }
    function reveal(i) {
      const c = cells[i];
      if (c.open || c.flag) return;
      c.open = true;
      if (!c.mine && !count(i)) around(i).forEach(reveal);
    }
    function click(i, wantFlag) {
      if (over) return;
      const c = cells[i];
      if (wantFlag) { if (!c.open) c.flag = !c.flag; return paint(); }
      if (c.flag) return;
      if (!cells.some((x) => x.mine)) place(i);
      reveal(i);
      if (c.mine) { over = 'lost'; sound('error'); cells.forEach((x) => { if (x.mine) x.open = true; }); }
      else if (cells.filter((x) => x.open).length === W * W - MINES) { over = 'won'; sound('ok'); }
      paint();
    }
    function paint() {
      fill(face, tile(over === 'lost' ? 'dead' : over === 'won' ? 'win' : 'smile', 26));
      fill(board, cells.map((c, i) => {
        const n = c.open && !c.mine ? count(i) : 0;
        return h(`button.cell${c.open ? '.open' : ''}`, {
          onclick: () => click(i, flagMode),
          oncontextmenu: (e) => { e.preventDefault(); click(i, true); },
          'aria-label': c.open ? (c.mine ? 'mine' : `${n} nearby`) : c.flag ? 'flagged' : 'closed',
        }, c.open ? (c.mine ? tile('mine-ceil') : n ? tile(`open${n}`) : null) : c.flag ? tile('flag') : null);
      }));
    }
    function reset() { cells = Array.from({ length: W * W }, () => ({})); over = null; paint(); }
    reset();
    fill(body, h('div.toolbar.center', face, flags), board);
  },
};

apps.calc = {
  title: 'Calculator', icon: 'calc', w: 280, h: 340,
  render(body) {
    let shown = '0', stored = null, op = null, fresh = true;
    const screen = h('output.calcscreen', '0');
    const ops = { '+': (a, b) => a + b, '−': (a, b) => a - b, '×': (a, b) => a * b, '÷': (a, b) => (b ? a / b : NaN) };
    function press(k) {
      if (/[\d.]/.test(k)) {
        if (fresh) shown = k === '.' ? '0.' : k;
        else if (!(k === '.' && shown.includes('.')) && shown.length < 12) shown = shown === '0' && k !== '.' ? k : shown + k;
        fresh = false;
      } else if (k === 'C') { shown = '0'; stored = null; op = null; fresh = true; }
      else {
        if (op && !fresh) shown = String(Math.round(ops[op](stored, Number(shown)) * 1e8) / 1e8);
        stored = Number(shown);
        op = k === '=' ? null : k;
        fresh = true;
      }
      screen.textContent = shown === 'NaN' ? 'Cannot do that' : shown;
    }
    fill(body, screen, h('div.calc', '789÷456×123−0.=+C'.split('').map((k) => h(`button.btn${k === 'C' ? '.amber' : ''}`, { onclick: () => press(k) }, k))));
  },
};

export const WALLPAPERS = { hills: 'Bliss', night: 'Night sky', sunset: 'Sunset', teal: 'Plain teal' };
export function applyWallpaper() { document.body.dataset.wall = prefs.get('wall', 'hills'); }

apps.display = {
  title: 'Display', icon: 'display', w: 380, h: 330,
  render(body) {
    fill(body, h('h4.section', 'Desktop background'),
      h('div.walls', Object.entries(WALLPAPERS).map(([id, label]) => h('button.wallpick', { 'data-wall': id, onclick: () => { prefs.set('wall', id); applyWallpaper(); } }, h('span.thumb'), label))),
      h('div.checkrow', h('input', { id: 'sound-on', type: 'checkbox', checked: prefs.get('sound', true), onchange: (e) => prefs.set('sound', e.target.checked) }), h('label', { htmlFor: 'sound-on' }, 'Play sounds')));
  },
};
