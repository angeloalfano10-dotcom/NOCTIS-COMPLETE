/* NOCTIS eye engine — portable C, no dependencies.
 * Spring physics + behaviour timelines, ported 1:1 from the v0.4 prototype.
 * The UI feeds it time and reads back draw geometry; nothing here knows about LVGL. */
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct { float v, t, vel, k, c; } nx_sp;
static inline void nx_sp_init(nx_sp *s, float v, float k, float c) { s->v = s->t = v; s->vel = 0; s->k = k; s->c = c; }
static inline void nx_sp_set(nx_sp *s, float t, float k, float c) { s->t = t; if (k > 0) s->k = k; if (c > 0) s->c = c; }
static inline void nx_sp_snap(nx_sp *s, float t) { s->v = s->t = t; s->vel = 0; }
static inline void nx_sp_step(nx_sp *s, float dt) {
  float d = s->v - s->t;
  if (d == 0.f && s->vel == 0.f) return;
  float a = -s->k * d - s->c * s->vel;
  s->vel += a * dt;
  s->v += s->vel * dt;
  float nd = s->v - s->t;
  if (nd > -0.0008f && nd < 0.0008f && s->vel > -0.005f && s->vel < 0.005f) { s->v = s->t; s->vel = 0.f; }
}

typedef struct { float x, y, w, h; } nx_pose;                 /* one eye */
typedef struct { nx_pose e[2]; } nx_pose2;

typedef enum { NX_PRE_IDLE, NX_PRE_IDLE_EVENING, NX_PRE_SLEEP, NX_PRE_COLON, NX_PRE_VOICE, NX_PRE_HELLO, NX_PRE_HEADER, NX_PRE_GLANCE, NX_PRE_WAKE } nx_preset;
typedef struct { float k, c, ck, cc; float closed; float op; int stagger_ms; } nx_goto_opts;

typedef enum { NX_B_GLANCE, NX_B_LOOK, NX_B_PEEK, NX_B_FLY, NX_B_HOP, NX_B_UP, NX_B_SQUINT, NX_B_SHAKE,
               NX_B_DROWSY, NX_B_NOTICE, NX_B_STARTLE,
               NX_B_WINK, NX_B_CURIOUS, NX_B_HAPPY, NX_B_YAWN, NX_B_LOVE, NX_B_THINK, NX_B_SAD,
               NX_B_SUSPICIOUS, NX_B_DOUBLETAKE, NX_B_SHY, NX_B_EXCITED, NX_B_GIGGLE,
               NX_B_DOZE_NOD, NX_B_CONFUSED, NX_B_BOP, NX_B_PROUD, NX_B_SIGH,
               NX_B_FOCUSED, NX_B_JUDGING, NX_B_DEADPAN, NX_B_SHOCKED, NX_B_EYEROLL, NX_B_ANGRY,
               NX_B_NONE } nx_beh_id;

#define NX_MAX_STEPS 8
typedef struct {
  uint16_t t, mask; float gx, gy, sq, lidT, lidB, lift, wide, k, c, gk, gc, wink, tilt; uint8_t blink; int8_t fn;
} nx_step;

typedef struct { /* what the renderer needs, per eye */
  float x, y, w, h;                 /* body (lids not applied) */
  float body_a;                     /* 0..1 */
  float arc_x, arc_y, arc_w, arc_a; /* sleeping curve */
  float lid_t_edge, lid_b_edge, lid_w; bool lid_t_on, lid_b_on;
  float ring_x, ring_y, ring_w, ring_h;
  float glint_x, glint_y, glint_r, glint_a; /* subtle specular catchlight */
  float glow;                       /* halo scale */
} nx_eye_draw;

typedef struct nx_eyes {
  nx_sp x[2], y[2], w[2], h[2], cl[2], op[2];
  nx_sp gx, gy, amp, lidT, lidB, sq, lift, wide, wink, tilt, asym;
  /* inputs set by the OS */
  bool face;            /* true: the eyes are a face. false: they are the colon (follows pages) */
  float page_off;       /* page scroll offset in px, applied when !face */
  int blink_mode;       /* 0 off, 1 resting, 2 clock */
  bool allow_beh, breathe, bob, speaking, pressing, hover;
  bool evening;
  int rare_req;         /* set to 1..5 on a 1/40 special idle roll; consumed by nx_os.c */
  float colon_cy, colon_gap, colon_size;
  /* internal */
  uint32_t rng;
  int32_t blink_t; bool blink_dbl; uint32_t next_blink, next_beh;
  nx_step steps[NX_MAX_STEPS]; int nsteps, si; bool beh_on; uint32_t beh_t0, fn_t0; int fn; nx_beh_id prev_beh;
  float raw_x;
  /* staggered second-eye goto */
  bool pend; uint32_t pend_due; nx_pose pend_pose; nx_goto_opts pend_o;
} nx_eyes;

void nx_eyes_init(nx_eyes *E, uint32_t seed);
void nx_eyes_pose(const nx_eyes *E, nx_preset p, nx_pose2 *out);
void nx_eyes_to(nx_eyes *E, const nx_pose2 *p, const nx_goto_opts *o, uint32_t now);
void nx_eyes_snap(nx_eyes *E, const nx_pose2 *p, float closed, float op);
void nx_eyes_run(nx_eyes *E, nx_beh_id id, uint32_t now);      /* returns via E->... duration in nx_eyes_beh_len */
void nx_eyes_run_exact(nx_eyes *E, nx_beh_id id, uint32_t now); /* deterministic pace/size for film sequences */
uint32_t nx_eyes_beh_len(const nx_eyes *E);
void nx_eyes_end_beh(nx_eyes *E);
void nx_eyes_blink(nx_eyes *E, uint32_t now);
void nx_eyes_reset_timers(nx_eyes *E, uint32_t now, uint32_t first_beh_in_ms);
void nx_eyes_step(nx_eyes *E, float dt, uint32_t now);         /* physics + life */
void nx_eyes_draw(const nx_eyes *E, uint32_t now, nx_eye_draw out[2]);
float nx_eyes_rand(nx_eyes *E, float a, float b);
