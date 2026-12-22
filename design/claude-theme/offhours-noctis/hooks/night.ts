import {
  abs, clamp, composer, cos, exp, floor, fract, length, max, min, mix, picture, pointers,
  shader, sin, size, smoothstep, time, vec2, vec3, vec4,
} from 'claude-code/shader'

// offhours palette, as 0 to 1
const hash = (x: number, y: number) => fract(sin(x * 127.1 + y * 311.7) * 4375.85)

// one soft-edged shape: coverage from a signed distance in points
const cover = (d: number) => smoothstep(0.8, -0.8, d)

const night = picture(p => {
  const x = p.point.x
  const y = p.point.y
  const w = max(size.x, 1)
  const h = max(size.y, 1)
  const u = x / w
  const v = y / h

  const bluehour = vec3(0.435, 0.549, 1)
  const dawn = vec3(1, 0.824, 0.635)
  const amber = vec3(1, 0.702, 0.42)
  const cream = vec3(0.961, 0.949, 0.925)

  // the pointer, if any: the eyes and a soft lamp follow it
  let px = w * 0.5
  let py = h * 0.5
  let near = 0
  let happy = 0
  let ring = 0
  for (const q of pointers) {
    px = q.at.x
    py = q.at.y
    near = 1 - clamp(q.gone, 0, 1)
    if (q.down > 0.5) {
      const fade = 1 - clamp(q.age, 0, 1)
      const d = length(vec2(x - q.at.x, y - q.at.y)) - q.age * 380
      ring += exp(-d * d / 70) * fade * fade
      happy = max(happy, smoothstep(1, 0.6, q.age))
    }
  }

  // sky: deep blue-black high up, warm black near the bed
  let c = vec3(mix(vec3(0.052, 0.04, 0.05), vec3(0.028, 0.029, 0.052), smoothstep(0.05, 0.85, v)))
  const halo = length(vec2((u - 0.12) * 1.4, v - 0.95))
  c = vec3(c + bluehour * (0.11 * exp(-halo * halo * 5)))
  const horizon = length(vec2((u - 0.72) * 0.9, (v - 0.08) * 2.2))
  c = vec3(c + amber * (0.13 * exp(-horizon * horizon * 4)))

  // two slow curtains of light, blue turning to dawn, like the headline on offhours.tech
  const violet = vec3(0.62, 0.5, 0.95)
  const sweep = clamp(u + 0.08 * sin(time * 0.05), 0, 1)
  const hue = vec3(mix(mix(bluehour, violet, smoothstep(0.15, 0.5, sweep)), dawn, smoothstep(0.45, 0.9, sweep)))
  for (let i = 0; i < 2; i++) {
    const base = 0.7 - i * 0.13
    const wave = 0.07 * sin(u * (4.2 + i * 2.1) + time * (0.09 - i * 0.03) + i * 2.4) +
      0.028 * sin(u * 11 - time * 0.06 + i)
    const d = v - base - wave
    const up = d > 0 ? 0.13 : 0.018
    const fold = sin(u * 31 + 4 * sin(u * 6 + time * 0.08) + i * 4)
    const fine = sin(u * 97 - time * 0.11 + 2 * sin(u * 13))
    const rays = 0.62 + 0.28 * fold + 0.1 * fine
    const swell = 0.7 + 0.3 * sin(u * 2.7 - time * 0.045 + i * 3)
    c = vec3(c + hue * (exp(-abs(d) / up) * rays * swell * (0.25 - i * 0.11)))
    // the bright lower hem
    c = vec3(c + hue * (exp(-d * d * 22000) * swell * (0.11 - i * 0.05)))
  }

  // stars: one to a cell, breathing slowly, never flashing
  for (let layer = 0; layer < 2; layer++) {
    const cell = 46 + layer * 41
    const gx = floor(x / cell)
    const gy = floor(y / cell)
    const r = hash(gx + layer * 17, gy)
    if (r > 0.45) {
      const sx = (gx + 0.15 + 0.7 * hash(gy, gx + 3)) * cell
      const sy = (gy + 0.15 + 0.7 * hash(gx + 9, gy + 5)) * cell
      const d = length(vec2(x - sx, y - sy))
      const big = 0.45 + layer * 0.45 + 0.5 * hash(gx, gy + 11)
      const glow = 0.75 + 0.25 * sin(time * (0.35 + r * 0.5) + r * 40)
      const tint = vec3(r > 0.86 ? dawn : r > 0.72 ? bluehour : cream)
      const lit = (cover(d - big) * 0.8 + exp(-d / (big * 2.2)) * 0.16) * glow
      c = vec3(c + tint * (lit * smoothstep(0.22, 0.6, v)))
    }
  }

  // a shooting star now and then
  const beat = time / 19
  const n = floor(beat)
  const t = fract(beat) * 19 / 1.5
  if (t < 1) {
    const sx = w * (0.15 + 0.55 * hash(n, 2)) + t * 260
    const sy = h * (0.92 - 0.18 * hash(n, 7)) - t * 110
    const along = clamp(((sx - x) * 0.92 - (sy - y) * 0.39), 0, 110)
    const d = length(vec2(x - sx + along * 0.92, y - sy - along * 0.39))
    c = vec3(c + cream * (exp(-d / 0.9) * (1 - along / 110) * sin(t * 3.1416) * 0.75))
  }

  // the offhours crescent, with a little earthshine on its dark side
  const mr = clamp(w * 0.034, 24, 46)
  const mx = w - mr * 2.9
  const my = h - mr * 2.8 + 3 * sin(time * 0.21)
  const md = length(vec2(x - mx, y - my))
  const bite = length(vec2(x - mx - mr * 0.6, y - my - mr * 0.34))
  const disc = cover(md - mr)
  const moon = disc * (1 - cover(bite - mr * 0.9))
  c = vec3(c + amber * (0.17 * exp(-max(md - mr, 0) / (mr * 1.3)) + 0.06 * exp(-max(md - mr, 0) / (mr * 4))))
  c = vec3(mix(c, vec3(0.13, 0.105, 0.12), disc * 0.34))
  const grain = 0.035 * sin((x - mx) * 0.31 + 2 * sin((y - my) * 0.23)) * sin((y - my) * 0.19)
  const face = vec3(mix(vec3(1, 0.9, 0.76), amber, smoothstep(-mr, mr, (x - mx) * 0.7 - (y - my) * 0.7 + mr * 0.5)) + grain)
  c = vec3(mix(c, face, moon))

  // three folds of blanket-like hills, with mist between them
  for (let i = 0; i < 3; i++) {
    const top = h * (0.17 - i * 0.052) +
      h * 0.035 * sin(u * (3.1 + i * 1.7) + i * 2.6) + h * 0.012 * sin(u * 9.3 + i * 5)
    const d = y - top
    const body = vec3(mix(vec3(0.066, 0.048, 0.058), vec3(0.036, 0.029, 0.034), i / 2))
    c = vec3(mix(c, body, cover(d)))
    const rim = vec3(mix(bluehour, amber, smoothstep(0.25, 0.8, u)))
    c = vec3(c + rim * (exp(-abs(d) / 1.3) * (0.2 - i * 0.05)))
    const mist = exp(-abs(d - 14 - 4 * sin(u * 6 - time * 0.11 + i)) / 16)
    c = vec3(c + rim * (mist * 0.022))
  }

  // NOCTIS itself, standing by the message box: bone speckle, black glass, two eyes
  const s = clamp(w * 0.017, 15, 23)
  const half = s * 2.15
  const ex = w - half - s * 2.2
  const floorline = composer.w > 0.01 ? min(composer.y * h, h * 0.14) : h * 0.08
  const ey = max(floorline + half, half + s * 0.9)
  const box = (cx: number, cy: number, hx: number, hy: number, r: number) => {
    const qx = abs(x - cx) - hx + r
    const qy = abs(y - cy) - hy + r
    return length(vec2(max(qx, 0), max(qy, 0))) + min(max(qx, qy), 0) - r
  }
  // its shadow and the light its screen throws on the blanket
  const under = length(vec2((x - ex) / (half * 1.9), (y - ey + half * 1.05) / (half * 0.34)))
  c = vec3(c * (1 - 0.55 * exp(-under * under * 2)))
  const spill = length(vec2((x - ex) / (half * 3), (y - ey + half * 1.3) / (half * 1.1)))
  c = vec3(c + dawn * (0.09 * exp(-spill * spill * 2.5)))
  // the side of the body, then the front
  const side = box(ex + s * 0.55, ey + s * 0.18, half, half * 0.96, s * 0.55)
  c = vec3(mix(c, vec3(0.42, 0.4, 0.41), cover(side)))
  const front = box(ex, ey, half, half, s * 0.55)
  const fleck = hash(floor(x * 1.4), floor(y * 1.4))
  const bone = vec3(mix(vec3(0.66, 0.64, 0.63), vec3(0.87, 0.84, 0.8), clamp((y - ey + half) / (half * 2), 0, 1)) - (fleck > 0.93 ? 0.2 : 0))
  c = vec3(mix(c, bone, cover(front)))
  const glass = box(ex, ey, half - s * 0.24, half - s * 0.24, s * 0.4)
  const sheen = 0.045 * smoothstep(0.1, 1.4, ((x - ex) * 0.6 + (y - ey)) / half)
  c = vec3(mix(c, vec3(0.022, 0.02, 0.026) + sheen, cover(glass)))

  const lx = near * clamp((px - ex) / w, -0.5, 0.5) * s * 0.9
  const ly = near * clamp((py - ey) / h, -0.5, 0.5) * s * 0.75
  const k = fract(time / 6.4)
  const blink = 1 - 0.92 * exp(-(k - 0.95) * (k - 0.95) * 9000)
  let eyes = 0
  let shine = 0
  for (let i = 0; i < 2; i++) {
    const cx = ex + (i - 0.5) * s * 1.34 + lx
    const rx = s * 0.405
    const ry = s * 0.5 * blink
    const q = length(vec2((x - cx) / rx, (y - ey - ly) / ry))
    const d = (q - 1) * min(rx, ry)
    // a press makes them smile: bite the lower half away
    const smile = length(vec2((x - cx) / (rx * 1.3), (y - ey - ly + s * 0.42) / (s * 0.55)))
    eyes += cover(d) * (1 - happy * smoothstep(1.08, 0.94, smile))
    shine += exp(-max(d, 0) / (s * 0.34))
  }
  c = vec3(c + cream * (shine * 0.11 * cover(glass)))
  c = vec3(mix(c, cream, clamp(eyes, 0, 1)))

  // lamp under the pointer, and one ring for each press
  const lamp = length(vec2(x - px, y - py))
  c = vec3(c + dawn * (near * 0.05 * exp(-lamp * lamp / 16000)))
  c = vec3(c + vec3(mix(bluehour, amber, u)) * (ring * 0.85))

  // fine grain, so the gradients never band
  c = vec3(c + (hash(x, y) - 0.5) * 0.012)

  return vec4(clamp(c, 0, 1), 1)
})

export default shader({ fps: 30, passes: [night] })
