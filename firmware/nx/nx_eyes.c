#include "nx_eyes.h"
#include <math.h>
#include <string.h>

enum { M_GX = 1, M_GY = 2, M_SQ = 4, M_LT = 8, M_LB = 16, M_LIFT = 32, M_WIDE = 64, M_K = 128, M_C = 256,
       M_GK = 512, M_GC = 1024, M_BLINK = 2048, M_FN = 4096, M_END = 8192 };
enum { FN_OFF = 0, FN_FLY = 1, FN_SHAKE = 2 };

#define CX 240.0f
static float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
static float ez(float x) { return x * x * (3 - 2 * x); }
static float ezo(float x) { float u = 1 - x; return 1 - u * u * u; }

static float rnd01(nx_eyes *E) { E->rng ^= E->rng << 13; E->rng ^= E->rng >> 17; E->rng ^= E->rng << 5; return (E->rng & 0xFFFFFF) / 16777216.0f; }
float nx_eyes_rand(nx_eyes *E, float a, float b) { return a + rnd01(E) * (b - a); }
static float pick(nx_eyes *E) { return rnd01(E) < .5f ? -1.f : 1.f; }

void nx_eyes_init(nx_eyes *E, uint32_t seed) {
  memset(E, 0, sizeof *E);
  E->rng = seed ? seed : 0x9E3779B9u;
  for (int i = 0; i < 2; i++) {
    nx_sp_init(&E->x[i], CX, 170, 26); nx_sp_init(&E->y[i], 234, 170, 26);
    nx_sp_init(&E->w[i], 70, 170, 26); nx_sp_init(&E->h[i], 86, 170, 26);
    nx_sp_init(&E->cl[i], 0, 170, 26); nx_sp_init(&E->op[i], 0, 170, 26);
  }
  nx_sp_init(&E->gx, 0, 110, 16); nx_sp_init(&E->gy, 0, 110, 16); nx_sp_init(&E->amp, 0, 260, 22);
  nx_sp_init(&E->lidT, 0, 200, 24); nx_sp_init(&E->lidB, 0, 200, 24); nx_sp_init(&E->sq, 0, 260, 18);
  nx_sp_init(&E->lift, 0, 240, 18); nx_sp_init(&E->wide, 0, 220, 20);
  E->face = true; E->blink_t = -1; E->prev_beh = NX_B_NONE;
  E->colon_gap = 27; E->colon_size = 18; E->colon_cy = 152 + 140 * 0.52f;
}

void nx_eyes_pose(const nx_eyes *E, nx_preset p, nx_pose2 *o) {
  switch (p) {
    case NX_PRE_IDLE:         o->e[0] = (nx_pose){CX - 58, 234, 70, 86}; o->e[1] = (nx_pose){CX + 58, 234, 70, 86}; break;
    case NX_PRE_IDLE_EVENING: o->e[0] = (nx_pose){CX - 58, 234, 70, 74}; o->e[1] = (nx_pose){CX + 58, 234, 70, 74}; break;
    case NX_PRE_SLEEP:        o->e[0] = (nx_pose){CX - 56, 244, 64, 64}; o->e[1] = (nx_pose){CX + 56, 244, 64, 64}; break;
    case NX_PRE_COLON:        o->e[0] = (nx_pose){CX, E->colon_cy - E->colon_gap, E->colon_size, E->colon_size};
                              o->e[1] = (nx_pose){CX, E->colon_cy + E->colon_gap, E->colon_size, E->colon_size}; break;
    case NX_PRE_VOICE:        o->e[0] = (nx_pose){CX - 62, 204, 78, 96}; o->e[1] = (nx_pose){CX + 62, 204, 78, 96}; break;
    case NX_PRE_HELLO:        o->e[0] = (nx_pose){CX - 58, 198, 72, 88}; o->e[1] = (nx_pose){CX + 58, 198, 72, 88}; break;
    case NX_PRE_HEADER:       o->e[0] = (nx_pose){CX - 17, 60, 15, 18}; o->e[1] = (nx_pose){CX + 17, 60, 15, 18}; break;
  }
}

static void apply_pose(nx_eyes *E, int i, const nx_pose *p, const nx_goto_opts *o) {
  float k = o->k > 0 ? o->k : 170, c = o->c > 0 ? o->c : 24;
  nx_sp_set(&E->x[i], p->x, k, c); nx_sp_set(&E->y[i], p->y, k, c);
  nx_sp_set(&E->w[i], p->w, k, c); nx_sp_set(&E->h[i], p->h, k, c);
  nx_sp_set(&E->cl[i], o->closed, o->ck > 0 ? o->ck : 120, o->cc > 0 ? o->cc : 20);
  nx_sp_set(&E->op[i], o->op, 140, 24);
}

void nx_eyes_to(nx_eyes *E, const nx_pose2 *p, const nx_goto_opts *o, uint32_t now) {
  nx_goto_opts oo = *o; oo.op = o->op > 0 ? o->op : 1;
  apply_pose(E, 0, &p->e[0], &oo);
  if (o->stagger_ms > 0) { E->pend = true; E->pend_due = now + (uint32_t)o->stagger_ms; E->pend_pose = p->e[1]; E->pend_o = oo; }
  else { E->pend = false; apply_pose(E, 1, &p->e[1], &oo); }
}

void nx_eyes_snap(nx_eyes *E, const nx_pose2 *p, float closed, float op) {
  for (int i = 0; i < 2; i++) { nx_sp_snap(&E->x[i], p->e[i].x); nx_sp_snap(&E->y[i], p->e[i].y); nx_sp_snap(&E->w[i], p->e[i].w);
    nx_sp_snap(&E->h[i], p->e[i].h); nx_sp_snap(&E->cl[i], closed); nx_sp_snap(&E->op[i], op); }
  E->pend = false;
}

void nx_eyes_blink(nx_eyes *E, uint32_t now) { E->blink_t = (int32_t)now; E->blink_dbl = rnd01(E) < .1f; }

static float blink_open(nx_eyes *E, uint32_t now) {
  if (E->blink_t < 0) return 1;
  int32_t d = (int32_t)now - E->blink_t;
  if (d < 0) return 1;
  if (d < 80) return 1 - .94f * ez(d / 80.f);
  if (d < 250) return .06f + .94f * ezo((d - 80) / 170.f);
  if (E->blink_dbl) { E->blink_dbl = false; E->blink_t = (int32_t)now + 110; return 1; }
  E->blink_t = -1; return 1;
}

/* ---- behaviours: short timelines ---- */
static nx_step *add(nx_eyes *E, uint16_t t, uint16_t mask) { nx_step *s = &E->steps[E->nsteps++]; memset(s, 0, sizeof *s); s->t = t; s->mask = mask; return s; }
static void end_at(nx_eyes *E, uint16_t t) { add(E, t, M_END); }

static void build(nx_eyes *E, nx_beh_id id) {
  E->nsteps = 0; nx_step *s;
  float d = pick(E);
  switch (id) {
    case NX_B_GLANCE:
      s = add(E, 0, M_GX | M_GY | M_BLINK); s->gx = d * nx_eyes_rand(E, 8, 12); s->gy = nx_eyes_rand(E, -4, 4); s->blink = rnd01(E) < .15f;
      s = add(E, (uint16_t)nx_eyes_rand(E, 900, 1900), M_GX | M_GY); s->gx = 0; s->gy = 0;
      end_at(E, 2300); break;
    case NX_B_LOOK:
      s = add(E, 0, M_GX | M_GY); s->gx = d * 12; s->gy = 1;
      s = add(E, 1100, M_GX | M_GY); s->gx = -d * 12; s->gy = -1;
      s = add(E, 2300, M_GX | M_GY | M_BLINK); s->blink = 1;
      end_at(E, 2900); break;
    case NX_B_PEEK:
      s = add(E, 0, M_GX | M_GY | M_SQ | M_GK | M_GC); s->gx = d * 30; s->gy = 5; s->sq = -.12f; s->gk = 70; s->gc = 14;
      s = add(E, 1500, M_GX | M_GY); s->gx = d * 35; s->gy = 3;
      s = add(E, 2700, M_GX | M_GY | M_SQ); s->gx = 0; s->gy = 0; s->sq = 0;
      s = add(E, 3000, M_BLINK); s->blink = 1;
      end_at(E, 3400); break;
    case NX_B_FLY:
      s = add(E, 0, M_FN | M_WIDE); s->fn = FN_FLY; s->wide = .35f;
      s = add(E, 3400, M_FN | M_GX | M_GY | M_WIDE); s->fn = FN_OFF; s->gx = 0; s->gy = 0; s->wide = 0;
      s = add(E, 3500, M_BLINK); s->blink = 1;
      end_at(E, 4000); break;
    case NX_B_HOP:
      s = add(E, 0, M_SQ | M_K | M_C); s->sq = .45f; s->k = 320; s->c = 18;
      s = add(E, 150, M_SQ | M_LIFT); s->sq = -.3f; s->lift = 16;
      s = add(E, 360, M_SQ | M_LIFT); s->sq = 0; s->lift = 0;
      s = add(E, 540, M_SQ); s->sq = .3f;
      s = add(E, 680, M_SQ); s->sq = 0;
      end_at(E, 1200); break;
    case NX_B_UP:
      s = add(E, 0, M_GY | M_WIDE); s->gy = -10; s->wide = .25f;
      s = add(E, 1700, M_GY | M_WIDE); s->gy = 0; s->wide = 0;
      end_at(E, 2200); break;
    case NX_B_SQUINT:
      s = add(E, 0, M_LT | M_LB | M_GX); s->lidT = .3f; s->lidB = .16f; s->gx = d * 7;
      s = add(E, 1600, M_LT | M_LB | M_GX); s->lidT = 0; s->lidB = 0; s->gx = 0;
      s = add(E, 1900, M_BLINK); s->blink = 1;
      end_at(E, 2400); break;
    case NX_B_SHAKE:
      s = add(E, 0, M_FN); s->fn = FN_SHAKE;
      s = add(E, 650, M_FN); s->fn = FN_OFF;
      s = add(E, 700, M_BLINK); s->blink = 1;
      end_at(E, 1200); break;
    case NX_B_DROWSY:
      s = add(E, 0, M_LT | M_GY | M_K | M_C); s->lidT = .5f; s->gy = 4; s->k = 16; s->c = 8;
      s = add(E, 2400, M_LT | M_K | M_C); s->lidT = .68f; s->k = 16; s->c = 8;
      s = add(E, 3600, M_LT | M_GY | M_WIDE | M_K | M_C); s->lidT = 0; s->gy = 0; s->wide = .3f; s->k = 320; s->c = 22;
      s = add(E, 3700, M_BLINK); s->blink = 1;
      s = add(E, 4200, M_WIDE); s->wide = 0;
      end_at(E, 4800); break;
    case NX_B_NOTICE:
      s = add(E, 0, M_WIDE | M_K | M_C); s->wide = .55f; s->k = 420; s->c = 24;
      s = add(E, 450, M_WIDE | M_K | M_C); s->wide = 0; s->k = 120; s->c = 16;
      end_at(E, 900); break;
    case NX_B_STARTLE:
      s = add(E, 0, M_WIDE | M_GX | M_GY | M_K | M_C | M_GK | M_GC); s->wide = .75f; s->gx = d * 15; s->gy = -3; s->k = 520; s->c = 26; s->gk = 300; s->gc = 24;
      s = add(E, 200, M_BLINK); s->blink = 1;
      s = add(E, 1000, M_WIDE); s->wide = 0;
      s = add(E, 1900, M_GX | M_GY); s->gx = 0; s->gy = 0;
      end_at(E, 2400); break;
    default: end_at(E, 0);
  }
}

static const float LD_K[5] = {200, 200, 260, 240, 220}, LD_C[5] = {24, 24, 18, 18, 20};
static nx_sp *ld(nx_eyes *E, int i) { nx_sp *a[5] = {&E->lidT, &E->lidB, &E->sq, &E->lift, &E->wide}; return a[i]; }

void nx_eyes_end_beh(nx_eyes *E) {
  E->beh_on = false; E->raw_x = 0; E->fn = FN_OFF;
  for (int i = 0; i < 5; i++) nx_sp_set(ld(E, i), 0, LD_K[i], LD_C[i]);
  nx_sp_set(&E->gx, 0, 110, 16); nx_sp_set(&E->gy, 0, 110, 16);
}

static void apply_step(nx_eyes *E, const nx_step *s, uint32_t now) {
  float k = (s->mask & M_K) ? s->k : 0, c = (s->mask & M_C) ? s->c : 0;
  struct { uint16_t m; int i; float v; } L[5] = {{M_LT, 0, s->lidT}, {M_LB, 1, s->lidB}, {M_SQ, 2, s->sq}, {M_LIFT, 3, s->lift}, {M_WIDE, 4, s->wide}};
  for (int j = 0; j < 5; j++) if (s->mask & L[j].m) nx_sp_set(ld(E, L[j].i), L[j].v, k ? k : LD_K[L[j].i], c ? c : LD_C[L[j].i]);
  float gk = (s->mask & M_GK) ? s->gk : 110, gc = (s->mask & M_GC) ? s->gc : 16;
  if (s->mask & M_GX) nx_sp_set(&E->gx, s->gx, gk, gc);
  if (s->mask & M_GY) nx_sp_set(&E->gy, s->gy, gk, gc);
  if ((s->mask & M_BLINK) && s->blink) { nx_eyes_blink(E, now); E->next_blink = now + (uint32_t)nx_eyes_rand(E, 5000, 11000); }   /* NOCTIS merge: no extra timed blink right after */
  if (s->mask & M_FN) { E->fn = s->fn; E->fn_t0 = now; if (!s->fn) E->raw_x = 0; }
}

void nx_eyes_run(nx_eyes *E, nx_beh_id id, uint32_t now) {
  nx_eyes_end_beh(E); build(E, id);
  /* NOCTIS merge: no two the same: a random pace and a random size of movement each time */
  float pace = nx_eyes_rand(E, .78f, 1.3f), size = nx_eyes_rand(E, .75f, 1.25f);
  for (int i = 0; i < E->nsteps; i++) { E->steps[i].t = (uint16_t)(E->steps[i].t * pace); E->steps[i].gx *= size; E->steps[i].gy *= size; }
  E->beh_on = true; E->beh_t0 = now; E->si = 0; E->prev_beh = id;
}
uint32_t nx_eyes_beh_len(const nx_eyes *E) { return E->nsteps ? E->steps[E->nsteps - 1].t : 0; }

static void step_beh(nx_eyes *E, uint32_t now) {
  if (!E->beh_on) return;
  uint32_t el = now - E->beh_t0;
  while (E->beh_on && E->si < E->nsteps && el >= E->steps[E->si].t) {
    const nx_step *s = &E->steps[E->si++];
    if (s->mask & M_END) { nx_eyes_end_beh(E); return; }
    apply_step(E, s, now);
  }
  if (E->beh_on && E->fn) {
    float t = (float)(now - E->fn_t0);
    if (E->fn == FN_FLY) {
      nx_sp_set(&E->gx, sinf(t / 300) * 13 + sinf(t / 137) * 3, 200, 20);
      nx_sp_set(&E->gy, sinf(t / 420 + 1) * 7 - 2, 200, 20);
    } else if (E->fn == FN_SHAKE) { float f = 1 - t / 650; E->raw_x = sinf(t / 42) * 7 * (f > 0 ? f : 0); }
  }
}

static nx_beh_id choose(nx_eyes *E) {
  static const struct { nx_beh_id id; float w; } DAY[] = {{NX_B_GLANCE, 5}, {NX_B_LOOK, 3}, {NX_B_PEEK, 2}, {NX_B_FLY, 1.4f}, {NX_B_HOP, 1.4f}, {NX_B_UP, 1}, {NX_B_SQUINT, 1}, {NX_B_SHAKE, .6f}};
  static const struct { nx_beh_id id; float w; } EVE[] = {{NX_B_GLANCE, 4}, {NX_B_LOOK, 2}, {NX_B_DROWSY, 3.5f}, {NX_B_UP, .6f}, {NX_B_SQUINT, .8f}, {NX_B_HOP, .4f}};
  const void *tab = E->evening ? (const void *)EVE : (const void *)DAY;
  int n = E->evening ? 6 : 8;
  const struct { nx_beh_id id; float w; } *t = tab;
  float tot = 0; for (int i = 0; i < n; i++) if (t[i].id != E->prev_beh) tot += t[i].w;
  float r = rnd01(E) * tot;
  for (int i = 0; i < n; i++) { if (t[i].id == E->prev_beh) continue; r -= t[i].w; if (r <= 0) return t[i].id; }
  return t[0].id;
}

void nx_eyes_reset_timers(nx_eyes *E, uint32_t now, uint32_t first) { nx_eyes_end_beh(E); E->next_beh = now + first; }

void nx_eyes_step(nx_eyes *E, float dt, uint32_t now) {
  int n = (int)ceilf(dt * 240); if (n < 1) n = 1; float h = dt / n;
  if (E->pend && (int32_t)(now - E->pend_due) >= 0) { apply_pose(E, 1, &E->pend_pose, &E->pend_o); E->pend = false; }
  for (int s = 0; s < n; s++) {
    for (int i = 0; i < 2; i++) { nx_sp_step(&E->x[i], h); nx_sp_step(&E->y[i], h); nx_sp_step(&E->w[i], h); nx_sp_step(&E->h[i], h); nx_sp_step(&E->cl[i], h); nx_sp_step(&E->op[i], h); }
    nx_sp_step(&E->gx, h); nx_sp_step(&E->gy, h); nx_sp_step(&E->amp, h);
    for (int i = 0; i < 5; i++) nx_sp_step(ld(E, i), h);
  }
  /* life */
  if (E->blink_mode && (int32_t)(now - E->next_blink) > 0) {
    nx_eyes_blink(E, now);
    E->next_blink = now + (uint32_t)(E->blink_mode == 2 ? nx_eyes_rand(E, 8000, 16000) : nx_eyes_rand(E, 5000, 12000));
  }
  if (E->allow_beh && !E->hover && !E->pressing && !E->beh_on && (int32_t)(now - E->next_beh) > 0) {
    nx_beh_id id = choose(E); nx_eyes_run(E, id, now);
    E->next_beh = now + nx_eyes_beh_len(E) + (uint32_t)nx_eyes_rand(E, 2200, 6000);
  }
  step_beh(E, now);
  float a = E->speaking ? .3f + .7f * fabsf(sinf(now / 88.f) * sinf(now / 231.f + 1)) : 0;
  nx_sp_set(&E->amp, a, 0, 0);
}

void nx_eyes_draw(const nx_eyes *Ec, uint32_t now, nx_eye_draw out[2]) {
  nx_eyes *E = (nx_eyes *)Ec;
  float open = blink_open(E, now);
  /* Breathing (±1.2 % size) and the sleep bob (±1.6 px) are off: on a pixel grid motion that small can only show
   * as a one-pixel jump every second or so, which reads as stutter. Eyes hold still between blinks and glances. */
  float br = 0, bob = 0;
  float off = !E->face ? E->page_off : 0; bool face = E->face;
  float tx = clampf(E->gx.v / 14, -1.4f, 1.4f), sqv = E->sq.v, wd = 1 + E->wide.v * .1f;
  float lidT = clampf(E->lidT.v, 0, .9f), lidB = clampf(E->lidB.v, 0, .9f);
  for (int i = 0; i < 2; i++) {
    float side = i ? 1.f : -1.f;
    float cl = clampf(E->cl[i].v, 0, 1), op = clampf(E->op[i].v, 0, 1);
    float sc = (1 + br + E->amp.v * .07f) * wd;
    float turn = face ? 1 - side * tx * .09f : 1;
    float baseH = fmaxf(0, E->h[i].v * sc);
    float w = fmaxf(0, E->w[i].v * sc * turn * (1 + sqv * .22f));
    float fullH = fmaxf(0, baseH * (1 - sqv * .22f) * (face ? 1 - fabsf(tx) * .03f : 1));
    float hh = fmaxf(.6f, fullH * open * (1 - cl * .9f));
    float x = E->x[i].v + E->gx.v + (face ? -side * fabsf(tx) * 4 : 0) + E->raw_x - off;
    float y = E->y[i].v + E->gy.v + bob - E->lift.v + (baseH - fullH) / 2;
    nx_eye_draw *o = &out[i];
    o->x = x; o->y = y; o->w = w; o->h = hh; o->body_a = op * (1 - cl);
    float aw = E->w[i].v * .92f;
    o->arc_x = x; o->arc_y = y; o->arc_w = aw; o->arc_a = op * cl;
    float lw = w * 1.12f + 6, pad2 = w * .6f, top = y - hh / 2, bot = y + hh / 2;
    o->lid_w = lw; o->lid_t_on = face && lidT > .005f; o->lid_b_on = face && lidB > .005f;
    o->lid_t_edge = top + hh * lidT; o->lid_b_edge = bot - hh * lidB; (void)pad2;
    o->ring_x = x; o->ring_y = y; o->ring_w = w; o->ring_h = fullH;
    o->glow = .5f + E->amp.v * .45f;
  }
}
