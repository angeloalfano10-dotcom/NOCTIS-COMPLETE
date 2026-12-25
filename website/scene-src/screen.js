// The 480px panel in NOCTIS-COMPLETE (9f2898b), firmware/nx/nx_os.c and nx_eyes.c.
import { CanvasTexture, SRGBColorSpace } from 'three';

const N = 480, C = N / 2;
const fg = '#f5f5f7', muted = '#a8a8b8', amber = '#ffb347';
const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v));
const ease = t => t * t * (3 - 2 * t);
const font = size => `500 ${size}px NoctisPanel, Manrope, system-ui, sans-serif`;
const date = new Intl.DateTimeFormat('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });

// The NX medium and semibold files both use Poppins Medium. Scope it to the panel.
let panelFont;
function loadFont() {
  if (panelFont || !window.FontFace) return;
  panelFont = new FontFace('NoctisPanel', 'url(/fonts/poppins-latin-500-normal.woff2)', { weight: '500' });
  document.fonts.add(panelFont);
  panelFont.load().catch(() => {}); // Manrope remains available offline.
}

// Static LVGL simulator views from onboard.c and the NX pairing page, with demo data.
// The example QR contains plain text, never a pairing link.
const setupFiles = { wifi: 'wifi', code: 'pair', setalarm: 'setalarm' };
const setup = {};
function loadSetup() {
  for (const [name, file] of Object.entries(setupFiles)) {
    if (setup[name]) continue;
    const img = setup[name] = new Image();
    img.src = '/os/setup-' + file + '.webp';
  }
}

// Cache the two light sources once per mode, matching nx_hub.inc and vglow_render_duo.
const lights = {
  greet: [[255, 154, 60], [140, 66, 200]],
  listen: [[26, 116, 232], [109, 60, 232]],
  think: [[94, 60, 230], [194, 56, 184]],
  say: [[255, 123, 56], [232, 78, 120]],
};
const glows = {};
function glow(name) {
  if (glows[name]) return glows[name];
  const brief = name === 'greet', [left, right] = lights[name];
  const cv = document.createElement('canvas');
  cv.width = N;
  cv.height = brief ? 220 : 128;
  const g = cv.getContext('2d'), image = g.createImageData(N, cv.height);
  const cx = brief ? 148 : 175, radius = brief ? 310 : 250;
  for (let y = 0; y < cv.height; y++) {
    const v = brief ? y / (cv.height - 1) : (y + 1) / cv.height;
    const fade = brief ? v * v * (1.85 - .85 * v) * .78 : v ** 3 * .96;
    const spread = 1 - (1 - v) ** 2 * (brief ? .92 : 1.12);
    for (let x = 0; x < N; x++) {
      const l = Math.max(0, spread - ((x - cx) / radius) ** 2) ** 2 * fade;
      const r = Math.max(0, spread - ((x - (N - cx)) / radius) ** 2) ** 2 * fade;
      if (l + r < (brief ? .025 : .03)) continue;
      const i = 4 * (y * N + x);
      for (let c = 0; c < 3; c++) image.data[i + c] = l * left[c] + r * right[c];
      image.data[i + 3] = 255;
    }
  }
  g.putImageData(image, 0, 0);
  glows[name] = cv;
  return cv;
}

export class Screen {
  constructor() {
    this.cv = document.createElement('canvas'); this.cv.width = this.cv.height = N;
    this.g = this.cv.getContext('2d');
    this.tex = new CanvasTexture(this.cv); this.tex.colorSpace = SRGBColorSpace; this.tex.anisotropy = 8;
    this.mode = this.prev = { name: 'idle', data: {} }; this.mix = 1; this.since = 0;
    this.look = { x: 0, y: 0 }; this.aim = { x: 0, y: 0 }; this.blink = 0; this.nextBlink = 2; this.poke = 0;
    this.dirty = true; this.moving = false;
    loadFont();
    panelFont?.loaded.then(() => { this.dirty = true; }, () => {});
  }

  set(name, data = {}) {
    if (this.mode.name === name) {
      // A scrolling minute change must not fade the entire clock out and back in.
      if (JSON.stringify(data) !== JSON.stringify(this.mode.data)) this.dirty = true;
      this.mode.data = data;
      return;
    }
    if (name === 'plug' || setupFiles[name]) loadSetup();
    if (name === 'greet') this.today = date.format(new Date());
    this.prevTime = this.since; this.prev = this.mode;
    this.mode = { name, data }; this.mix = 0; this.since = 0;
  }

  text(s, x, y, size, color = fg, align = 'center', max = N) {
    const g = this.g;
    g.font = font(size);
    g.textAlign = align; g.textBaseline = 'middle'; g.fillStyle = color;
    g.fillText(s, x, y, max);
  }

  caption(s, speaking) {
    const size = speaking ? 24 : 19, width = speaking ? 396 : 384;
    const g = this.g;
    g.font = font(size);
    let line = '', y = 312 + size * .75;
    for (const word of s.split(' ')) {
      if (line && g.measureText(line + ' ' + word).width > width) {
        this.text(line, C, y, size, speaking ? fg : muted);
        y += size * 1.5 + (speaking ? 4 : 0);
        line = '';
      }
      line += (line ? ' ' : '') + word;
    }
    this.text(line, C, y, size, speaking ? fg : muted);
  }

  box(x, y, w, h, radius, color) {
    const g = this.g;
    g.fillStyle = color; g.beginPath(); g.roundRect(x, y, w, h, radius); g.fill();
  }

  eyes(cy, { color = '#fff', smile = 0, closed = 0, voice = false } = {}) {
    const g = this.g, sq = .14 * this.poke;
    const dx = this.look.x * (voice ? 10 : 18), dy = this.look.y * (voice ? 4 : 10);
    const turn = clamp(dx / 14, -1.4, 1.4), lid = Math.max(smile, this.poke);
    const h = 86 * (1 - sq * .22) * (1 - Math.abs(turn) * .03) * (1 - this.blink) * (1 - closed * .9);
    for (const side of [-1, 1]) {
      const x = C + dx + side * (58 - 4 * Math.abs(turn));
      const y = cy + dy - 5 * lid;
      const w = 70 * (1 - side * turn * .09) * (1 + sq * .22);
      if (closed < 1) {
        g.save(); g.globalAlpha *= 1 - closed;
        if (lid) {
          g.beginPath(); g.rect(0, 0, N, y + h * (.5 - .42 * lid)); g.clip();
        }
        this.box(x - w / 2, y - h / 2, w, h, Math.min(w, h) / 2, color);
        g.restore();
      }
      if (closed > 0) {
        g.save(); g.globalAlpha *= closed;
        g.strokeStyle = '#8e8e93'; g.lineWidth = 4; g.lineCap = 'round';
        g.beginPath(); g.arc(C + side * 56, 224, 29, .1 * Math.PI, .9 * Math.PI); g.stroke();
        g.restore();
      }
    }
  }

  // NX's time glance. Keep this page selected while scrolling through the night.
  clock(time, t) {
    const [hours, minutes] = time.split(':');
    const g = this.g;
    this.text(hours, 216, 234, 108, fg, 'right');
    this.text(minutes, 264, 234, 108, fg, 'left');
    for (const y of [199, 239]) this.box(C - 8, y - 8, 16, 16, 8, '#8e8e93');

    this.box(169.5, 310.5, 141, 39, 20, '#111511');
    g.strokeStyle = '#393e39'; g.lineWidth = 1; g.stroke();
    this.text('Alarm · 07:00', C, 331, 15, amber);
    for (let i = 0; i < 3; i++) this.box(184 + 40 * i, 446, 32, 3, 2, '#272736');
    this.box(184, 446, 32 * clamp(t / 3), 3, 2, fg);
  }

  alarm() {
    const g = this.g, dawn = g.createLinearGradient(0, 169, 0, N);
    dawn.addColorStop(0, '#000'); dawn.addColorStop(.5, '#8c7359'); dawn.addColorStop(1, '#ff9d48');
    g.fillStyle = dawn; g.fillRect(0, 169, N, N - 169);
    this.text('Good morning', C, 62, 18, amber);
    this.text('07:00', C, 163, 118);
    this.box(32, 272, 416, 84, 34, amber);
    this.text('Snooze · 9 min', C, 314, 22, '#0a0a0e');
    this.box(32, 376, 416, 58, 29, '#1b1a28');
    this.text('Hold to stop', C, 405, 17);
  }

  greeting(t) {
    const g = this.g;
    for (let i = 0; i < 3; i++) this.box(172 + i * 48, 22, 40, 3, 2, '#303033');
    this.box(172, 22, 40 * clamp(t / 4.4), 3, 2, fg);
    this.eyes(198, { smile: ease(clamp((t - .5) * 5)) * (1 - ease(clamp((t - 1.6) * 4))) });
    this.text('Good morning.', C, 266, 38);
    this.text(this.today, C, 308, 17, muted);
    this.box(32, 348, 416, 74, 24, 'rgba(255,255,255,.1)');
    g.strokeStyle = 'rgba(255,255,255,.2)'; g.lineWidth = 1; g.stroke();
    this.text('21° Partly Cloudy  ·  Next 09:00', C, 385, 16);
    g.letterSpacing = '2px';
    this.text('TAP TO CONTINUE', C, 452, 11);
    g.letterSpacing = '0px';
  }

  draw({ name, data }, t) {
    const g = this.g;
    // NX switches to thinking as soon as a transcript arrives.
    const thinking = name === 'listen' && data.text && t > .3;
    if (lights[name]) {
      const light = glow(thinking ? 'think' : name);
      g.drawImage(light, 0, N - light.height);
    }
    switch (name) {
      case 'idle': this.eyes(234); break;
      case 'smile': this.eyes(234, { smile: 1 }); break;
      case 'plug': {
        const open = ease(clamp((t - .9) / .4));
        g.globalAlpha *= clamp(t * 2);
        this.eyes(234, { closed: 1 - open });
        break;
      }
      case 'sleep': this.eyes(244, { closed: ease(clamp(t * 1.6)) }); break;
      case 'night': this.clock(data.time || '03:12', t); break;
      case 'alarm': this.alarm(); break;
      case 'greet': this.greeting(t); break;
      case 'listen':
        g.save();
        if (thinking) g.translate(8, -4);
        this.eyes(174, { color: '#dcebff', voice: true });
        g.restore();
        if (thinking) this.caption(data.text, false);
        break;
      case 'say':
        this.eyes(174, { smile: data.smile ? 1 : 0, voice: true });
        this.caption(data.text || '', true);
        break;
      case 'next':
        this.eyes(154);
        this.box(38, 266, 404, 134, 26, '#11111a');
        g.strokeStyle = '#2e2c44'; g.lineWidth = 1; g.stroke();
        this.box(58, 286, 6, 94, 3, amber);
        this.text(data.time + ' · Today', 78, 296, 14, amber, 'left');
        this.text(data.title, 78, 329, 26, fg, 'left', 344);
        this.text(data.sub || 'Up next on your calendar', 78, 365, 16, muted, 'left', 344);
        break;
      case 'wifi': case 'code': case 'setalarm': {
        const img = setup[name];
        if (img.complete && img.naturalWidth) g.drawImage(img, 0, 0);
        else { this.eyes(234); this.dirty = !img.complete; }
        break;
      }
    }
  }

  update(dt) {
    this.since += dt; this.mix = Math.min(1, this.mix + dt * 3.4);
    const k = 1 - Math.exp(-dt * 9);
    this.look.x += (this.aim.x - this.look.x) * k; this.look.y += (this.aim.y - this.look.y) * k;
    this.nextBlink -= dt;
    if (this.nextBlink < 0) this.nextBlink = 2.4 + Math.random() * 3.6;
    const elapsed = .25 - this.nextBlink;
    this.blink = .94 * (elapsed < .08 ? ease(clamp(elapsed / .08)) : ((.25 - elapsed) / .17) ** 3);
    this.poke = Math.max(0, this.poke - dt * 1.5);
    // Redraw only while something on the panel is changing, plus one frame to settle. Returns whether it did.
    const moving = this.mix < 1 || this.since < 6 || this.blink > 0 || this.poke > 0 || Math.abs(this.aim.x - this.look.x) + Math.abs(this.aim.y - this.look.y) > .002;
    if (!moving && !this.moving && !this.dirty) return false;
    this.moving = moving; this.dirty = false;
    const g = this.g; g.fillStyle = '#000'; g.fillRect(0, 0, N, N);
    const m = ease(this.mix);
    g.save();
    g.globalAlpha = Math.abs(2 * m - 1);
    if (m < .5) this.draw(this.prev, this.prevTime + this.since);
    else this.draw(this.mode, this.since);
    g.restore();
    this.tex.needsUpdate = true;
    return true;
  }
}
