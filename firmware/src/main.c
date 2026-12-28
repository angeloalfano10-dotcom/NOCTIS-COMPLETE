/* NOCTIS SleepOS: PC simulator entry point.
 * noctis_sim            -> 480x480 window, use the mouse as your finger
 * noctis_sim --shots D  -> save every screen as D/shot_N.bmp and exit */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "lvgl.h"
#include <SDL2/SDL.h>
#include "noctis/noctis.h"
#include "noctis/ui.h"
#include "noctis/hal.h"
void hal_sim_calendar(int st);   /* hal_sim.c: the made-up Google Calendar link state */
#ifdef NOCTIS_NX
#include "nx_os.h"
#endif

static void save_bmp(lv_obj_t *obj, const char *path)
{
    lv_obj_update_layout(obj);
    /* RGB565 like the panel, so banding (or the dithering that hides it) shows up here too */
    lv_draw_buf_t *snap = lv_snapshot_take(obj, LV_COLOR_FORMAT_RGB565);
    if (!snap) return;
    int w = snap->header.w, h = snap->header.h, stride = snap->header.stride;
    unsigned char *line = malloc(w * 3);
    int row = (w * 3 + 3) & ~3;
    unsigned int size = 54 + row * h;
    unsigned char hdr[54] = { 'B', 'M' };
    hdr[2] = size; hdr[3] = size >> 8; hdr[4] = size >> 16; hdr[5] = size >> 24;
    hdr[10] = 54; hdr[14] = 40;
    hdr[18] = w; hdr[19] = w >> 8; hdr[22] = h; hdr[23] = h >> 8;
    hdr[26] = 1; hdr[28] = 24;
    FILE *f = fopen(path, "wb");
    if (f) {
        fwrite(hdr, 1, 54, f);
        unsigned char pad[4] = { 0 };
        for (int y = h - 1; y >= 0; y--) {
            const uint16_t *px = (const uint16_t *)(snap->data + y * stride);
            for (int x = 0; x < w; x++) {
                unsigned c = px[x];
                line[x * 3 + 0] = (unsigned char)((c & 0x1F) * 255 / 31);
                line[x * 3 + 1] = (unsigned char)((c >> 5 & 0x3F) * 255 / 63);
                line[x * 3 + 2] = (unsigned char)((c >> 11) * 255 / 31);
            }
            fwrite(line, 1, w * 3, f);
            fwrite(pad, 1, row - w * 3, f);
        }
        fclose(f);
    }
    free(line);
    lv_draw_buf_destroy(snap);
}

/* run LVGL for a while in real time (animations, the NOCTIS UI's springs) */
static uint32_t capture_ms;
static uint32_t capture_tick(void) { return capture_ms; }

static bool scripted;
static void run_ms(uint32_t ms)
{
    if (scripted) {
        for (uint32_t t = 0; t < ms; t += 5) { capture_ms += 5; lv_timer_handler(); }
        return;
    }
    uint32_t t0 = SDL_GetTicks();
    while (SDL_GetTicks() - t0 < ms) {
        lv_timer_handler();
        SDL_Delay(5);
    }
}

/* a finger on the simulator's window, through SDL's own event queue (so LVGL's whole input path is used) */
static void mouse(uint32_t type, int x, int y)
{
    SDL_Event e;
    memset(&e, 0, sizeof e);
    e.type = type;
    if (type == SDL_MOUSEMOTION) { e.motion.windowID = 1; e.motion.x = x; e.motion.y = y; e.motion.state = SDL_BUTTON_LMASK; }
    else { e.button.windowID = 1; e.button.button = SDL_BUTTON_LEFT; e.button.x = x; e.button.y = y; }
    SDL_PushEvent(&e);
}
static void tap(int x, int y)
{
    mouse(SDL_MOUSEMOTION, x, y); run_ms(30);
    mouse(SDL_MOUSEBUTTONDOWN, x, y); run_ms(90);
    mouse(SDL_MOUSEBUTTONUP, x, y); run_ms(60);
}
static void press(int x, int y, bool down)
{
    if (down) { mouse(SDL_MOUSEMOTION, x, y); run_ms(30); }
    mouse(down ? SDL_MOUSEBUTTONDOWN : SDL_MOUSEBUTTONUP, x, y);
}
static void swipe(int x0, int y0, int x1, int y1)
{
    mouse(SDL_MOUSEMOTION, x0, y0); run_ms(30);
    mouse(SDL_MOUSEBUTTONDOWN, x0, y0); run_ms(40);
    for (int i = 1; i <= 8; i++) { mouse(SDL_MOUSEMOTION, x0 + (x1 - x0) * i / 8, y0 + (y1 - y0) * i / 8); run_ms(22); }
    mouse(SDL_MOUSEBUTTONUP, x1, y1); run_ms(60);
}

int main(int argc, char **argv)
{
    lv_init();
    lv_display_t *disp = lv_sdl_window_create(480, 480);
    lv_indev_t *mouse = lv_sdl_mouse_create();
    (void)disp; (void)mouse;

    bool boot_test = argc > 2 && !strcmp(argv[1], "--bootcheck");
    bool wake_test = argc > 1 && !strcmp(argv[1], "--wake");
    bool offline = argc > 2 && !strcmp(argv[1], "--offline");
    bool motion = argc > 2 && !strcmp(argv[1], "--motion");
    bool sunset = argc > 2 && !strcmp(argv[1], "--sunset");
    bool capture = argc > 2 && !strcmp(argv[1], "--intro");
    /* A made-up clock: every touch still goes through LVGL's input path, without waiting for real time. */
    scripted = boot_test || wake_test || motion || sunset || (argc > 2 && !strcmp(argv[1], "--flow")) || (argc > 1 && !strcmp(argv[1], "--idletest"));
    if (capture || scripted) { capture_ms = lv_tick_get(); lv_tick_set_cb(capture_tick); }
    if (boot_test || wake_test || motion || sunset || offline || capture) { uint8_t done = 1; hal_settings_save("onboard", &done, sizeof done); }
    /* The walkthrough and screenshots use an explicitly armed sample alarm. */
    if (argc > 1) {
        noctis_alarm_t sample = { 7, 0, 10, NOCTIS_EVERY_DAY, 0, 0, 0, 1, 1, "" };
        noctis_alarm_save(0, &sample);
    }
    noctis_start();

#ifdef NOCTIS_NX
    /* NOCTIS merge: check the full boot ramp, including a repeated intro,
     * a queued tap, a late render and a wake that interrupts the intro. */
    if (boot_test) {
        extern int hal_sim_backlight(void);
        extern void noctis_set_night_mode(int mode, bool sleep_now);
#define BOOT_CHECK(x) do { if (!(x)) { printf("FAIL line %d %s, mode %s, brightness %d\n", __LINE__, #x, nx_os_mode_name(), hal_sim_backlight()); return 1; } } while (0)
        const int hours[] = {14, 21, 2, 2, 2};
        struct tm t = {.tm_year=126, .tm_mon=11, .tm_mday=14};
        BOOT_CHECK(hal_sim_backlight() == 0);
        for (int i=0; i<5; ++i) {
            t.tm_hour=hours[i]; hal_set_time(&t);
            noctis_set_night_mode(i < 3 ? 0 : i-2, false);
            nx_os_force("boot");
            int previous=0;
            for (int ms=0; ms<=1800; ms+=10) {
                if (ms) run_ms(10);
                int light=hal_sim_backlight();
                BOOT_CHECK(light >= previous && light <= previous+10);
                BOOT_CHECK(ms>80 || light==0);
                BOOT_CHECK(i!=3 || light<=5);
                BOOT_CHECK(i!=4 || light==0);
                previous=light;
                if (ms==0 || ms==200 || ms==440 || ms==680 || ms==900 || ms==1140 || ms==1370 || ms==1600) {
                    char path[512]; snprintf(path, sizeof path, "%s/boot_%d_%04d.bmp", argv[2],i,ms);
                    save_bmp(lv_screen_active(),path);
                }
            }
            BOOT_CHECK(!strcmp(nx_os_mode_name(),i<2?"idle":"sleep"));
            BOOT_CHECK(i==4 || previous>0);
            printf("PASS boot %d ends at %d%%\n", i, previous);
        }
        t.tm_hour=14; hal_set_time(&t); noctis_set_night_mode(0,false);
        nx_os_force("boot"); run_ms(450); tap(240,240); run_ms(1350);
        BOOT_CHECK(nx_os_glance_index()==0);
        capture_ms+=3700; run_ms(100);
        BOOT_CHECK(nx_os_glance_index()==0);
        tap(240,240); run_ms(200); BOOT_CHECK(nx_os_glance_index()==1);
        nx_os_force("boot"); run_ms(360); capture_ms+=1250; run_ms(100);
        BOOT_CHECK(!strcmp(nx_os_mode_name(),"idle"));
        t.tm_hour=7; t.tm_min=0; t.tm_sec=2; hal_set_time(&t);
        nx_os_force("boot"); run_ms(1100); BOOT_CHECK(!strcmp(nx_os_mode_name(),"alarm"));
        run_ms(850); BOOT_CHECK(!strcmp(nx_os_mode_name(),"alarm"));
        puts("PASS early tap, delayed frame, scheduled alarm preempts startup");
        return 0;
    }
    /* NOCTIS merge: run against the simulator's persistent HAL store. */
    if (argc > 1 && !strcmp(argv[1], "--alarmstorage")) {
        extern void sim_alarm_reload(void);
        extern void hal_sim_fail_save(void);
#define STORE_OK(c) do { if (!(c)) { printf("FAIL line %d: %s\n", __LINE__, #c); return 1; } } while (0)
        struct tm d = {.tm_year=126, .tm_mon=11, .tm_mday=14, .tm_hour=6};
        hal_set_time(&d);
        time_t seven = mktime(&d) + 3600;
        for (int i = 0; i < 8; i++) {
            noctis_alarm_t a = {7, (uint8_t)i, 0, NOCTIS_EVERY_DAY, 0, 0, 0, 1, 1, "Test"};
            STORE_OK(noctis_alarm_save(i, &a) == i);
        }
        alarm_book_t base = *alarm_book(), flash;
        for (int j = 0; j < 1000; ++j) {
            int slot = j % 8;
            noctis_alarm_t a = *noctis_alarm_at(slot);
            a.enabled ^= 1;
            STORE_OK(noctis_alarm_save(slot, &a) == slot);
            alarm_book_t expected = *alarm_book();
            sim_alarm_reload();
            STORE_OK(!memcmp(&expected, alarm_book(), sizeof expected));
            STORE_OK(hal_settings_load("alarm_book3", &flash, sizeof flash) && !memcmp(&flash, &base, sizeof base));
        }
        STORE_OK(alarm_book()->revision == base.revision + 1000 && !alarm_replace(&base));
        printf("PASS 1000 toggles and reloads, %zu-byte book unchanged, stale edits rejected\n", sizeof base);
        alarm_book_t draft = *alarm_book();
        draft.rows[0].enabled = 1;
        hal_sim_fail_save();
        STORE_OK(!alarm_replace(&draft) && draft.revision == alarm_book()->revision);
        sim_alarm_reload();
        STORE_OK(!noctis_alarm_at(0)->enabled && alarm_replace(&draft));
        draft = *alarm_book();
        draft.rows[0].label[0] = 'N';
        draft.tones[0] = 3;
        hal_sim_fail_save();
        STORE_OK(!alarm_replace(&draft) && alarm_replace(&draft));
        sim_alarm_reload();
        STORE_OK(!memcmp(&draft, alarm_book(), sizeof draft));
        puts("PASS failed writes, retry, full edit and old switch record");
        int left = -1;
        STORE_OK(noctis_alarm_poll(seven, &left) == 0 && noctis_alarm_poll(seven + 1, &left) < 0);
        draft = *alarm_book();
        draft.rows[2].minute = 28;
        STORE_OK(alarm_replace(&draft));
        sim_alarm_reload();
        STORE_OK(noctis_alarm_poll(seven + 20, &left) == 0);
        hal_sim_fail_save();
        STORE_OK(!noctis_alarm_rang(0) && noctis_alarm_rang(0));
        sim_alarm_reload();
        STORE_OK(noctis_alarm_poll(seven + 30, &left) < 0);
        puts("PASS unrelated saves preserve pending wake, verified Stop survives restart");
        draft = *alarm_book();
        for (int i = 0; i < 8; i++) {
            draft.rows[i].hour = 8;
            draft.rows[i].minute = 0;
            draft.rows[i].enabled = 1;
        }
        STORE_OK(alarm_replace(&draft));
        STORE_OK(noctis_alarm_poll(seven + 3600, &left) == 0);
        STORE_OK(noctis_alarm_poll(seven + 3601, &left) < 0 && noctis_alarm_rang(0));
        sim_alarm_reload();
        STORE_OK(noctis_alarm_poll(seven + 3610, &left) < 0);
        puts("PASS 8 simultaneous alarms wake once");
#undef STORE_OK
        return 0;
    }
    if (wake_test) {
        /* Real SDL events, including the swipe that used to swallow alarm taps. */
#define WAKE_CHECK(test) do { if (!(test)) { printf("FAIL %s (mode %s, volume %d)\n", #test, nx_os_mode_name(), hal_volume_get()); return 1; } } while (0)
#define WAKE_MODE(name) (!strcmp(nx_os_mode_name(), name))
        struct tm d = {.tm_year=126, .tm_mon=11, .tm_mday=14, .tm_hour=2};
        hal_set_time(&d); run_ms(5500);
        lv_obj_t *face = lv_screen_active();
        swipe(240,120,240,400); run_ms(900); WAKE_CHECK(WAKE_MODE("controls"));
        tap(79,360); run_ms(1500); WAKE_CHECK(WAKE_MODE("sleep"));
        swipe(240,120,240,400); run_ms(900);
        tap(79,360); run_ms(3500); WAKE_CHECK(WAKE_MODE("idle"));
        puts("PASS End sleep stays awake during night hours");

        /* NOCTIS merge: rapid real input, back-to-back releases, and a finger
         * spanning the automatic advance. No skipped pages or stale timers. */
        for (int i = 0; i < 80; ++i) {
            press(240,240,true); run_ms(45); press(240,240,false); run_ms(45);
            WAKE_CHECK(nx_os_glance_index() == (i % 4 == 3 ? -1 : i % 4));
            if (i < 4 && argc > 2) {
                char path[512]; snprintf(path, sizeof path, "%s/quick_%d.bmp", argv[2], i);
                save_bmp(lv_screen_active(), path);
            }
        }
        WAKE_CHECK(WAKE_MODE("idle"));
        for (int i = 0; i < 43; ++i) nx_os_gesture(NX_G_TAP);
        run_ms(60); WAKE_CHECK(nx_os_glance_index() == 2);
        nx_os_gesture(NX_G_TAP); run_ms(60); WAKE_CHECK(WAKE_MODE("idle"));
        nx_os_gesture(NX_G_TAP); run_ms(2850); press(240,240,true); run_ms(220);
        WAKE_CHECK(nx_os_glance_index() == 0);
        press(240,240,false); run_ms(80); WAKE_CHECK(nx_os_glance_index() == 1);
        run_ms(3100); WAKE_CHECK(nx_os_glance_index() == 2);
        run_ms(3100); WAKE_CHECK(WAKE_MODE("idle"));
        puts("PASS rapid glances, coalesced releases and timeout during press");

        hal_volume_set(10);
        d.tm_hour=7; d.tm_sec=1; hal_set_time(&d);
        for (int i=0; i<60 && !WAKE_MODE("alarm"); ++i) run_ms(25);
        WAKE_CHECK(WAKE_MODE("alarm") && hal_volume_get() >= 60);
        press(240, 404, true); run_ms(500); press(240, 404, false); run_ms(300);
        WAKE_CHECK(WAKE_MODE("alarm"));                                  /* a short press doesn't stop it */
        press(240, 404, true); run_ms(1500); press(240, 404, false); run_ms(100);
        WAKE_CHECK(WAKE_MODE("brief") && hal_volume_get() == 10 && !nx_os_snooze_time());
        run_ms(5000);
        WAKE_CHECK(!WAKE_MODE("alarm") && hal_volume_get() == 10);
        puts("PASS holding Stop opens the briefing, restores the volume and stays stopped");

        nx_os_ring("Snooze test"); run_ms(80);
        tap(240,314); run_ms(350);
        WAKE_CHECK(WAKE_MODE("sleep") && nx_os_snooze_time() && hal_volume_get() == 10);
        capture_ms += 9 * 60000; run_ms(1300);
        WAKE_CHECK(WAKE_MODE("alarm"));
        press(240, 404, true); run_ms(1500); press(240, 404, false); run_ms(100);
        WAKE_CHECK(WAKE_MODE("brief") && !nx_os_snooze_time() && hal_volume_get() == 10);
        puts("PASS a snoozed alarm rings again and can be stopped");

        noctis_alarms_page(); run_ms(800);
        noctis_alarm_edit_page(0); run_ms(800);
        lv_obj_t *editor = lv_screen_active();
        tap(100,440); run_ms(250); tap(240,278); run_ms(450);
        WAKE_CHECK(lv_screen_active() == editor && noctis_alarm_at(0));
        tap(100,440); run_ms(250); tap(240,354); run_ms(850);
        WAKE_CHECK(lv_screen_active() != editor && !noctis_alarm_at(0));
        puts("PASS alarm deletion requires confirmation and Cancel keeps the alarm");
#undef WAKE_MODE
#undef WAKE_CHECK
        return 0;
    }
    if (motion) {
        char file[512];
        struct tm d = {.tm_year=126,.tm_mon=11,.tm_mday=11,.tm_hour=2,.tm_min=12};
        hal_set_time(&d); run_ms(6500);
#define VIEW(id,expect) do { run_ms(730); if (strcmp(nx_os_mode_name(),expect)) return 1; \
        snprintf(file,sizeof file,"%s/view_%s.bmp",argv[2],id); save_bmp(lv_screen_active(),file); \
        printf("PASS %s\n",id); } while(0)
        nx_os_force("idle"); run_ms(2200); VIEW("01_sleep","sleep");
        nx_os_gesture(NX_G_TAP); VIEW("02_clock","clock");
        nx_os_gesture(NX_G_LEFT); VIEW("03_weather","clock");
        nx_os_gesture(NX_G_RIGHT); VIEW("04_back","clock");
        d.tm_hour=15; hal_set_time(&d); run_ms(1500);
        nx_os_force("idle"); VIEW("05_awake","idle");
        nx_os_gesture(NX_G_UP); VIEW("06_controls","controls");
        uint8_t bright = nx_os_settings()->bright;
        tap(78,321); run_ms(100);
        if (nx_os_settings()->bright == bright) return 3;
        printf("PASS Controls updates brightness\n");
        tap(350,320); run_ms(700);
        snprintf(file,sizeof file,"%s/view_07_settings.bmp",argv[2]); save_bmp(lv_screen_active(),file);
        tap(42,44); run_ms(350);
        nx_os_gesture(NX_G_DOWN); VIEW("08_close","idle");
        /* NOCTIS merge: an early tap must work on the first alarm frame. */
        nx_os_force("alarm"); run_ms(80);
        if (strcmp(nx_os_mode_name(),"alarm")) return 4;
        snprintf(file,sizeof file,"%s/view_09_early_alarm.bmp",argv[2]);
        save_bmp(lv_screen_active(),file);
        tap(125,408); run_ms(350);
        if (!strcmp(nx_os_mode_name(),"alarm")) return 5;
        printf("PASS early snooze\n");
        return 0;
#undef VIEW
    }
    if (sunset) {
        char file[512];
        run_ms(8000);
        nx_os_force("idle"); run_ms(800);
        nx_os_force("sunset");
        for (int i=0; i<330; i++) {
            run_ms(40);
            if (i<320 && strcmp(nx_os_mode_name(),"voice")) return 1;
            snprintf(file,sizeof file,"%s/sun_%03d.bmp",argv[2],i);
            save_bmp(lv_screen_active(),file);
        }
        if (!strcmp(nx_os_mode_name(),"voice")) return 2;
        nx_os_force("sunset"); run_ms(400); tap(200,218); run_ms(500);
        if (!strcmp(nx_os_mode_name(),"voice")) return 3;
        printf("PASS sunset playback, automatic return and tap to end\n");
        return 0;
    }
    if (capture) {
        struct tm d = {.tm_year=126,.tm_mon=11,.tm_mday=11,.tm_hour=7,.tm_min=12};
        hal_set_time(&d);
        uint32_t start = capture_ms;
        for (int i = 0; i < 360; i++) {
            char path[512];
            capture_ms = start + i * 1000 / 60;
            lv_timer_handler();
            snprintf(path, sizeof path, "%s/intro_%03d.bmp", argv[2], i);
            save_bmp(lv_screen_active(), path);
        }
        return 0;
    }
    if (offline) {
        char file[512]; int errors = 0;
#define SNAP(name) do { snprintf(file, sizeof file, "%s/%s.bmp", argv[2], name); save_bmp(lv_screen_active(), file); } while (0)
#define VERIFY(cond) do { if (!(cond)) { printf("FAIL %s\n", #cond); errors++; } else printf("PASS %s\n", #cond); } while (0)
        extern void hal_sim_wifi(int st);
        hal_sim_wifi(0);
        struct tm d = {.tm_year=126,.tm_mon=11,.tm_mday=11,.tm_hour=17,.tm_min=12};
        hal_set_time(&d);
        run_ms(550); SNAP("opening"); run_ms(950); SNAP("mark"); run_ms(1700); SNAP("eyes");
        run_ms(2150); SNAP("face"); VERIFY(!strcmp(nx_os_mode_name(), "idle"));
        struct tm check; hal_get_time(&check); VERIFY(check.tm_year==126 && check.tm_hour==17 && check.tm_min==12);
        noctis_go_home();
        for (int i=0;i<NOCTIS_ALARM_MAX;i++) noctis_alarm_remove(i);
        noctis_alarm_t a = {0,10,20,NOCTIS_EVERY_DAY,0,0,0,1,1,"Later"};
        noctis_alarm_save(0,&a); a.minute=0; a.sunrise_min=0; strcpy(a.label,"First"); noctis_alarm_save(1,&a);
        d.tm_hour=23; d.tm_min=59; d.tm_sec=50; hal_set_time(&d); run_ms(2000); SNAP("before");
        VERIFY(strcmp(nx_os_mode_name(),"alarm"));
        d.tm_hour=0; d.tm_min=0; d.tm_sec=0; d.tm_mday++; hal_set_time(&d); run_ms(4300); SNAP("ring");
        VERIFY(!strcmp(nx_os_mode_name(),"alarm"));
        tap(240,314); run_ms(1000); VERIFY(!strcmp(nx_os_mode_name(),"sleep") && nx_os_snooze_time());   /* Snooze, without Wi-Fi */
        nx_os_force("end_night"); d.tm_sec=8;
        nx_os_force("idle"); d.tm_min=10; hal_set_time(&d); run_ms(2200); VERIFY(!strcmp(nx_os_mode_name(),"alarm"));
        nx_os_force("idle"); run_ms(1700); VERIFY(strcmp(nx_os_mode_name(),"alarm"));
        /* An unset clock must never fire, even with a matching weekday/time. */
        for (int i=0;i<NOCTIS_ALARM_MAX;i++) noctis_alarm_remove(i);
        int sec = -1;
        a.hour = 0; a.minute = 0;
        noctis_alarm_save(0, &a);
        VERIFY(noctis_alarm_poll(1, &sec) == -1);
        a.hour = 23; a.minute = 59;
        noctis_alarm_save(0, &a);
        d.tm_hour = 23; d.tm_min = 59; d.tm_sec = 59;
        time_t late = mktime(&d);
        VERIFY(noctis_alarm_poll(late, &sec) == 0 && !sec);
        VERIFY(noctis_alarm_poll(late, &sec) == -1);
        noctis_alarm_save(0, &a);
        VERIFY(noctis_alarm_poll(late + 1, &sec) == -1);
        return errors;
    }
    if (argc > 2 && strcmp(argv[1], "--slidetest") == 0) {   /* the state a page slide snapshots (face -> clock) */
        char p[512];
        run_ms(4500);                                         /* boot: the face (asleep at night) */
        snprintf(p, sizeof p, "%s/st_0_face.bmp", argv[2]); save_bmp(lv_screen_active(), p);
        nx_os_gesture(NX_G_TAP);                              /* capture the destination used by the panel slide */
        snprintf(p, sizeof p, "%s/st_1_snapshot.bmp", argv[2]); save_bmp(lv_screen_active(), p);
        run_ms(60);
        snprintf(p, sizeof p, "%s/st_2_after60.bmp", argv[2]); save_bmp(lv_screen_active(), p);
        run_ms(1500);
        snprintf(p, sizeof p, "%s/st_3_settled.bmp", argv[2]); save_bmp(lv_screen_active(), p);
        return 0;
    }
#endif
#ifdef NOCTIS_NX
    if (argc > 2 && strcmp(argv[1], "--more") == 0) {   /* the screens --shots doesn't reach, by day (14:05) */
        char p[512];
#define SHOT(name) do { snprintf(p, sizeof p, "%s/%s.bmp", argv[2], name); save_bmp(lv_screen_active(), p); } while (0)
        extern void hal_sim_wifi(int st);
        time_t now = time(NULL); struct tm d = *localtime(&now);
        d.tm_hour = argc > 3 ? atoi(argv[3]) : 14; d.tm_min = 5; d.tm_sec = 0; hal_set_time(&d);
        struct tm t0; hal_get_time(&t0); now = mktime(&t0);
        noctis_go_home(); run_ms(2500);
        SHOT("m_face");
        nx_event ev[3] = { { now + 2 * 3600 + 600, false, "Dentist" } };
        nx_os_set_weather(true, 21.4f, "Partly cloudy", 24, 15); nx_os_set_events(ev, 1); nx_os_set_room(true, 20.6f, 48);
        hal_sim_wifi(2); run_ms(2500);
        nx_os_force("clock"); run_ms(1500); SHOT("m_clock");
        nx_os_gesture(NX_G_LEFT); run_ms(900); SHOT("m_weather");
        nx_os_gesture(NX_G_LEFT); run_ms(900); SHOT("m_next_today");
        nx_os_gesture(NX_G_LEFT); run_ms(900); SHOT("m_room");
        nx_os_set_room(false, 0, 0);
        nx_os_force("next"); run_ms(900);
        ev[0].start = now + 86400; snprintf(ev[0].title, sizeof ev[0].title, "Team breakfast with the whole JA company"); nx_os_set_events(ev, 1); run_ms(300); SHOT("m_next_tomorrow");
        ev[0].start = now + 3 * 86400; snprintf(ev[0].title, sizeof ev[0].title, "Trade fair"); nx_os_set_events(ev, 1); run_ms(300); SHOT("m_next_later");
        { struct tm a = t0; a.tm_hour = a.tm_min = 0; ev[0].start = mktime(&a); ev[0].allday = true; snprintf(ev[0].title, sizeof ev[0].title, "Mum's birthday"); nx_os_set_events(ev, 1); run_ms(300); SHOT("m_next_allday_today");
          ev[0].start += 86400; nx_os_set_events(ev, 1); run_ms(300); SHOT("m_next_allday_tomorrow"); }
        nx_os_set_events(ev, 0); run_ms(300); SHOT("m_next_none");
        nx_os_set_weather(false, 0, "", 0, 0);
        nx_os_set_weather(true, -3.6f, "Snow showers", 1, -7);
        ev[0].start = now + 5400; ev[0].allday = false; snprintf(ev[0].title, sizeof ev[0].title, "Maths test"); nx_os_set_events(ev, 1);
        nx_os_force("idle"); run_ms(600); nx_os_toast("Alarm on", 0); run_ms(700); SHOT("m_toast");
        nx_os_force("controls"); run_ms(900); SHOT("m_controls");
        nx_os_force("wifi"); run_ms(900); tap(240,419); run_ms(700); SHOT("m_wifi_list");
        nx_os_force("wifi_pass"); run_ms(900); SHOT("m_wifi_pass");
        nx_os_force("idle"); run_ms(700);
        nx_os_force("alarm"); run_ms(3600); SHOT("m_ring");
        nx_os_force("brief"); run_ms(2500); SHOT("m_brief_0");
        for (int i = 1; i < 4; i++) { run_ms(2500); nx_os_gesture(NX_G_TAP); run_ms(1800); char n[24]; snprintf(n, sizeof n, "m_brief_%d", i); SHOT(n); }
        nx_os_force("idle"); run_ms(500);
        nx_os_hello_bye(); run_ms(6500); SHOT("m_bye");
        noctis_go_home(); run_ms(500);
        for (int k = 0; k < NOCTIS_ALARM_MAX; k++) noctis_alarm_remove(k);
        ui_no_anim = true; noctis_alarms_page(); ui_no_anim = false; for (int k = 0; k < 3; k++) lv_timer_handler(); SHOT("m_alarms_empty");
        ui_no_anim = true; noctis_alarm_edit_page(-1); ui_no_anim = false; for (int k = 0; k < 3; k++) lv_timer_handler(); SHOT("m_alarm_new");
        noctis_alarm_t a1 = { 6, 45, 20, 0x2A, 0, 0, 0, 1, 1, "Gym" }; noctis_alarm_save(0, &a1);
        ui_no_anim = true; noctis_alarm_edit_page(0); ui_no_anim = false; for (int k = 0; k < 3; k++) lv_timer_handler(); SHOT("m_alarm_days");
        for (int k = 1; k < NOCTIS_ALARM_MAX; k++) { noctis_alarm_t a = { (uint8_t)(6 + k), 30, 10, 0x3E, 0, 0, 0, (uint8_t)(k != 3), 1, "" }; if (k == 2) snprintf(a.label, sizeof a.label, "A very long alarm label"); noctis_alarm_save(-1, &a); }
        ui_no_anim = true; noctis_alarms_page(); ui_no_anim = false; for (int k = 0; k < 3; k++) lv_timer_handler(); SHOT("m_alarms_full");
        noctis_go_home(); run_ms(500);
        noctis_debug_show(SHOT_TIME, false); run_ms(600);
        ui_no_anim = true; noctis_onboarding_show(3); ui_no_anim = false; for (int k = 0; k < 3; k++) lv_timer_handler(); SHOT("m_wifi_connected");
        noctis_go_home(); run_ms(500);
        nx_os_force("sleep"); run_ms(2500); SHOT("m_sleep");
        nx_os_force("clock"); run_ms(1500); SHOT("m_clock_night");
        nx_os_force("controls"); run_ms(900); SHOT("m_controls_sleep");
        return 0;
    }
#endif
#ifdef NOCTIS_NX
    if (argc > 2 && strcmp(argv[1], "--flow") == 0) {   /* a walk through the UI by touch: every step saved, checks printed */
        char p[512]; int bad = 0, n = 0;
#define STEP(name) do { snprintf(p, sizeof p, "%s/f%02d_%s.bmp", argv[2], n++, name); save_bmp(lv_screen_active(), p); } while (0)
#define EXPECT(what, cond) do { bool ok_ = (cond); printf("%s  %s (mode %s)\n", ok_ ? "PASS" : "FAIL", what, nx_os_mode_name()); bad += !ok_; } while (0)
#define MODE(m) (!strcmp(nx_os_mode_name(), m))
        extern void hal_sim_wifi(int st);
        extern int hal_sim_backlight(void);
        run_ms(6000);
        time_t now = time(NULL); struct tm d = *localtime(&now); d.tm_hour = 14; d.tm_min = 5; d.tm_sec = 0; hal_set_time(&d);
        lv_obj_t *nx = lv_screen_active();
        noctis_go_home(); hal_sim_wifi(2); run_ms(2500);
        nx_os_set_weather(true, 21.4f, "Partly cloudy", 24, 15);
        EXPECT("starts on the face", MODE("idle"));
        #define TILE(i) do { tap(79 + 107 * (i), 360); run_ms(1000); } while (0)          /* Start sleep, Alarms, Wi-Fi, Settings */
        #define CONTROLS() do { swipe(240, 120, 240, 400); run_ms(1100); } while (0)
        #define BACK() do { tap(42, 46); run_ms(900); } while (0)
        extern int sim_wifi_scans, sim_wifi_joins, sim_wifi_result;
        uint8_t v[4] = {0};
        swipe(380, 240, 100, 240); run_ms(900); EXPECT("swipe left on the face opens nothing", MODE("idle"));
        static const char *const SKY[] = { "Cloudy", "Rain", "Thunderstorm", "Snow", "Sunny", "Windy" };
        for (int i = 0; i < 6; i++) {
            nx_os_set_weather(true, 9, SKY[i], 12, 4); run_ms(600);
            if (i < 2) STEP("face_plain");           /* the resting face: only the eyes, whatever the weather */
            tap(240, 240); run_ms(700); tap(240, 240); run_ms(1900); STEP(SKY[i]);
            tap(240, 240); run_ms(1200); STEP("after"); tap(240, 240); run_ms(1200); EXPECT("weather page, then the face", MODE("idle"));
        }
        tap(240, 240); run_ms(1200); STEP("clock"); EXPECT("tap: the clock", MODE("clock"));
        tap(240, 240); run_ms(900); STEP("clock_weather"); EXPECT("tap again: the next clock page", MODE("clock"));
        run_ms(12000); EXPECT("then the face again by itself", MODE("idle"));
        /* alarms */
        swipe(240, 420, 240, 80); run_ms(1000); STEP("alarms"); EXPECT("swipe up: the alarms", MODE("cards"));
        swipe(400, 240, 80, 240); run_ms(800); EXPECT("nothing beside the alarms", MODE("cards"));
        tap(140, 436); run_ms(1000); STEP("new_alarm"); EXPECT("Add alarm opens the editor", noctis_alarm_editing());
        tap(240, 370); run_ms(700); STEP("sounds"); tap(116, 319); run_ms(400); tap(346, 431); run_ms(700); STEP("sound_picked");
        tap(240, 440); run_ms(1000); STEP("alarm_added"); EXPECT("the new alarm is saved with its sound, back in the one list", lv_screen_active() == nx && MODE("cards") && noctis_alarm_at(1) && noctis_tone(1) == 8);
        while (lv_screen_active() != nx) BACK();
        noctis_alarm_remove(1); noctis_go_home(); run_ms(800);
        /* controls */
        CONTROLS(); STEP("controls"); EXPECT("swipe down: Controls", MODE("controls"));
        TILE(1); EXPECT("Alarms tile: the alarms, and nothing switched off", MODE("cards") && noctis_alarm_at(0)->enabled);
        swipe(240, 40, 240, 320); run_ms(1000); EXPECT("swipe down closes the alarms", MODE("idle"));
        CONTROLS(); swipe(400, 400, 400, 150); run_ms(1000); EXPECT("a swipe that starts on Settings closes Controls", MODE("idle") && lv_screen_active() == nx);
        /* settings: everything the clock needs without the app */
        CONTROLS(); TILE(3); STEP("settings"); EXPECT("Settings tile opens Settings", lv_screen_active() != nx);
        tap(240, 135); run_ms(900); STEP("alarm_sound");
        tap(330, 130); run_ms(700); tap(116, 101); run_ms(400); tap(346, 431); run_ms(700);
        tap(418, 216); run_ms(300); tap(395, 300); run_ms(300); tap(410, 383); run_ms(500); STEP("alarm_sound_set");
        EXPECT("sound, snooze and vibration saved", hal_settings_load("wake_v1", v, 4) && v[0] == 0 && v[2] == 2 && !v[3]);
        EXPECT("the hidden fade-in time is kept", v[1] <= 2);
        BACK(); tap(240, 213); run_ms(900); STEP("night"); tap(240, 256); run_ms(400);
        EXPECT("night display saved", hal_settings_load("night_mode", v, 1) && v[0] == 1);
        tap(240, 148); run_ms(300); BACK();
        tap(240, 291); run_ms(900); STEP("time"); tap(240, 430); run_ms(900);
        struct tm chk; hal_get_time(&chk); EXPECT("time kept", chk.tm_hour == 14);
        tap(240, 369); run_ms(900); STEP("set_up_again"); BACK(); STEP("settings_again");
        BACK(); EXPECT("back from Settings: Controls", lv_screen_active() == nx && MODE("controls"));
        /* Wi-Fi without the app */
        TILE(2); STEP("wifi"); EXPECT("Wi-Fi tile", MODE("wifi"));
        tap(240, 419); run_ms(900); STEP("wifi_list"); EXPECT("other networks listed", sim_wifi_scans == 1);
        tap(200, 249); run_ms(700); EXPECT("an open network joins with one tap", sim_wifi_joins == 1);
        CONTROLS(); TILE(2); tap(200, 182); run_ms(900); STEP("wifi_password");
        tap(36, 247); tap(87, 318); tap(60, 389); tap(36, 247); tap(40, 460); run_ms(200); tap(36, 247); tap(36, 318); tap(87, 318); tap(138, 247); tap(189, 247); tap(240, 247); tap(291, 247);
        STEP("wifi_typed"); tap(400, 460); run_ms(2500); STEP("wifi_joined"); EXPECT("joined with the typed password", sim_wifi_joins == 2);
        noctis_go_home(); run_ms(2500);
        /* a night: started here, a look at the time, ended here */
        CONTROLS(); TILE(0); run_ms(800); EXPECT("Start sleep: asleep and dark", MODE("sleep") && hal_sim_backlight() == 0);
        tap(240, 240); run_ms(1300); STEP("night_peek"); EXPECT("a tap at night shows the time", MODE("clock") && hal_sim_backlight() > 0);
        run_ms(14000); EXPECT("and goes back to sleep", MODE("sleep") && hal_sim_backlight() == 0);
        CONTROLS(); STEP("controls_night"); TILE(0); EXPECT("End sleep: awake", MODE("idle"));
        CONTROLS(); STEP("controls_day"); TILE(0); CONTROLS(); TILE(0); EXPECT("a second night starts and ends too", MODE("idle"));
        nx_os_force("voice"); run_ms(900); STEP("voice"); EXPECT("the voice screen", MODE("voice"));
        tap(240, 240); run_ms(900); EXPECT("tap in a conversation: ends it", MODE("idle"));
        printf(bad ? "%d FAILED\n" : "ALL PASS\n", bad);
        return bad;
    }
    if (argc > 1 && strcmp(argv[1], "--idletest") == 0) {   /* a page left open goes back to the face (takes 2 minutes) */
        lv_obj_t *nx = lv_screen_active(); int bad = 0;
        extern void hal_sim_wifi(int st);
        hal_sim_wifi(2); noctis_go_home(); run_ms(2500);   /* online: without Wi-Fi the picker opens by itself */
        swipe(240, 120, 240, 400); run_ms(1200); tap(400, 360); run_ms(900);
        bool opened = lv_screen_active() != nx;
        run_ms(100000); bool still = lv_screen_active() != nx;
        run_ms(25000); bool back = lv_screen_active() == nx;
        printf("%s  Settings opened\n%s  still open after 100 s\n%s  back on the face after 2 minutes (mode %s)\n", opened ? "PASS" : "FAIL",
               still ? "PASS" : "FAIL", back ? "PASS" : "FAIL", nx_os_mode_name());
        bad = !opened + !still + !back;
        return bad;
    }
    if (argc > 1 && strcmp(argv[1], "--alarmflow") == 0) {   /* the alarm engine end to end, PASS / FAIL printed */
        int bad = 0;
#define CHECK(what, cond) do { bool ok_ = (cond); printf("%s  %s (mode %s, volume %d)\n", ok_ ? "PASS" : "FAIL", what, nx_os_mode_name(), hal_volume_get()); bad += !ok_; } while (0)
        struct tm t; time_t now;
        noctis_go_home(); run_ms(1500);
        for (int k = 0; k < NOCTIS_ALARM_MAX; k++) noctis_alarm_remove(k);
        hal_volume_set(10);
        /* an alarm 2 minutes ahead with a 5 minute sunrise: its sunrise started 3 minutes ago */
        hal_get_time(&t); now = mktime(&t); time_t ring = now + 120; struct tm r = *localtime(&ring);
        noctis_alarm_t a = { (uint8_t)r.tm_hour, (uint8_t)r.tm_min, 5, NOCTIS_EVERY_DAY, 0, 0, 0, 1, 1, "Test" };
        int slot = noctis_alarm_save(-1, &a);
        run_ms(2500); CHECK("sunrise running, not ringing yet", strcmp(nx_os_mode_name(), "alarm") != 0);
        a.enabled = 0; noctis_alarm_save(slot, &a); run_ms(2500);            /* switched off during the sunrise */
        r.tm_sec = 2; hal_set_time(&r); run_ms(3500);
        CHECK("switched off during its sunrise: no ring", strcmp(nx_os_mode_name(), "alarm") != 0);
        ring -= ring % 60; r = *localtime(&ring); r.tm_sec = -30; hal_set_time(&r); run_ms(1500);   /* 30 s before */
        a.enabled = 1; noctis_alarm_save(slot, &a); run_ms(2500);
        CHECK("switched on again: waits for its time", strcmp(nx_os_mode_name(), "alarm") != 0);
        r = *localtime(&ring); r.tm_sec = 1; hal_set_time(&r); run_ms(3500);
        CHECK("rings at its time", !strcmp(nx_os_mode_name(), "alarm"));
        CHECK("volume raised while it rings", hal_volume_get() >= 60);
        nx_os_force("idle"); run_ms(1500);
        CHECK("off the screen: sound over, volume back", hal_volume_get() == 10 && strcmp(nx_os_mode_name(), "alarm") != 0);
        run_ms(3000); CHECK("doesn't ring twice", strcmp(nx_os_mode_name(), "alarm") != 0);
        /* a one-off from yesterday is tidied away; one for tomorrow stays */
        for (int k = 0; k < NOCTIS_ALARM_MAX; k++) noctis_alarm_remove(k);
        hal_get_time(&t); now = mktime(&t);
        noctis_alarm_t o1 = { 9, 0, 0, 0, 0, 0, 0, 1, 1, "" }, o2 = o1;
        time_t y = now - 86400, m = now + 86400; struct tm ty = *localtime(&y), tm2 = *localtime(&m);
        o1.year = (uint16_t)(ty.tm_year + 1900); o1.month = (uint8_t)(ty.tm_mon + 1); o1.mday = (uint8_t)ty.tm_mday;
        o2.year = (uint16_t)(tm2.tm_year + 1900); o2.month = (uint8_t)(tm2.tm_mon + 1); o2.mday = (uint8_t)tm2.tm_mday;
        int s1 = noctis_alarm_save(-1, &o1), s2 = noctis_alarm_save(-1, &o2);
        noctis_alarm_tidy(now);
        CHECK("yesterday's one-off removed", noctis_alarm_at(s1) == NULL);
        CHECK("tomorrow's one-off kept", noctis_alarm_at(s2) != NULL);
        /* NOCTIS merge: smart wake across midnight and stale phone writes. */
        for (int k = 0; k < 8; ++k) noctis_alarm_remove(k);
        struct tm at = *localtime(&now);
        at.tm_hour = 23; at.tm_min = 55; at.tm_sec = 0; at.tm_isdst = -1;
        now = mktime(&at);
        a.hour = 0; a.minute = 5; a.enabled = 1; a.sunrise_min = 0;
        slot = noctis_alarm_save(-1, &a);
        alarm_book_t remote = *alarm_book(), stale = remote;
        remote.links[slot].window = 10;
        CHECK("write and verify alarm metadata", alarm_replace(&remote));
        CHECK("stale edit blocked", !alarm_replace(&stale));
        CHECK("early wake closed before window", !alarm_early(NULL, now - 1));
        CHECK("wrong ID ignored", !alarm_early("missing", now));
        CHECK("early wake at midnight boundary", alarm_early(remote.links[slot].id, now));
        int left = -1;
        CHECK("early wake goes through normal poll", noctis_alarm_poll(now, &left) == slot && left == 0);
        noctis_alarm_rang(slot);
        CHECK("no second ring at deadline", noctis_alarm_poll(now + 600, &left) < 0);
        CHECK("next day still rings", noctis_alarm_poll(now + 600 + 86400, &left) == slot);

        /* a power cut or a late clock across the alarm's minute must not lose the wake-up */
        for (int k = 0; k < 8; ++k) noctis_alarm_remove(k);
        at.tm_hour = 6; at.tm_min = 50; at.tm_sec = 0; hal_set_time(&at); at.tm_isdst = -1; now = mktime(&at);
        a.hour = 7; a.minute = 0; slot = noctis_alarm_save(-1, &a);
        time_t seven = now + 600;
        CHECK("missed by 35 min: too late to ring", noctis_alarm_poll(seven + 35 * 60, &left) < 0);
        CHECK("missed by 10 min: still rings", noctis_alarm_poll(seven + 600, &left) == slot && left == 0);
        CHECK("late ring happens once", noctis_alarm_poll(seven + 602, &left) < 0);
        noctis_alarm_remove(slot);
        at.tm_hour = 7; at.tm_min = 10; hal_set_time(&at);
        slot = noctis_alarm_save(-1, &a);
        CHECK("new alarm for a time just gone waits for tomorrow", noctis_alarm_poll(seven + 601, &left) < 0);
        CHECK("and rings tomorrow", noctis_alarm_poll(seven + 86400, &left) == slot);
        noctis_alarm_remove(slot);
        at.tm_hour = 6; at.tm_min = 50; hal_set_time(&at);
        slot = noctis_alarm_save(-1, &a);
        CHECK("skip once accepted", noctis_alarm_skip(now, slot, seven));
        CHECK("skipped alarm isn't treated as missed", noctis_alarm_poll(seven + 600, &left) < 0);
        CHECK("skip the next day too", noctis_alarm_skip(seven + 700, slot, seven + 86400));
        CHECK("today's skip still holds", noctis_alarm_poll(seven + 701, &left) < 0);
        /* a full settings storage must never turn into a silent alarm */
        {
            extern bool hal_sim_storage_full;
            for (int k = 0; k < 8; ++k) noctis_alarm_remove(k);
            slot = noctis_alarm_save(-1, &a);
            hal_sim_storage_full = true;
            CHECK("storage full: a skip that can't be stored is refused", !noctis_alarm_skip(now, slot, seven));
            CHECK("storage full: and that alarm still rings", !noctis_alarm_skipped(now, NULL) && noctis_alarm_poll(seven, &left) == slot);
            noctis_alarm_t moved = a; moved.minute = 30;
            CHECK("storage full: a changed alarm says it wasn't saved", noctis_alarm_save(slot, &moved) == NOCTIS_ALARM_UNCONFIRMED);
            CHECK("storage full: the old time is still set", noctis_alarm_at(slot)->minute == 0);
            CHECK("storage full: an alarm that can't be deleted stays in the list", !noctis_alarm_remove(slot) && noctis_alarm_at(slot));
            hal_sim_storage_full = false;
            noctis_alarm_remove(slot); slot = noctis_alarm_save(-1, &a);
            CHECK("skip stored", noctis_alarm_skip(now, slot, seven));
            hal_sim_storage_full = true;
            struct { int64_t when; int32_t slot, reserved; } kept;
            CHECK("storage full: undoing a skip works", noctis_alarm_undo_skip(now) && !noctis_alarm_skipped(now, NULL));
            CHECK("storage full: the undone skip doesn't come back after a restart",
                  !hal_settings_load("skip_v1", &kept, sizeof kept) || !kept.when);
            CHECK("storage full: the alarm rings after the undo", noctis_alarm_poll(seven, &left) == slot);
            hal_sim_storage_full = false;
            noctis_alarm_remove(slot); slot = noctis_alarm_save(-1, &a);
            nx_os_force("alarms"); run_ms(900);
            hal_sim_storage_full = true;
            tap(409, 100); run_ms(700);
            CHECK("storage full: the switch on the alarm list goes back", noctis_alarm_at(slot)->enabled);
            CHECK("storage full: and says so", strstr(nx_os_toast_text(), "save") != NULL);
            hal_sim_storage_full = false;
            nx_os_force("idle"); run_ms(300);
        }
        /* a one-off stays stored until it is stopped, so a power cut while ringing or snoozed can't lose it */
        for (int k = 0; k < 8; ++k) noctis_alarm_remove(k);
        noctis_alarm_t once = { 7, 0, 0, 0, (uint16_t)(at.tm_year + 1900), (uint8_t)(at.tm_mon + 1), (uint8_t)at.tm_mday, 1, 1, "Flight" };
        slot = noctis_alarm_save(-1, &once);
        at.tm_hour = 7; at.tm_min = 0; at.tm_sec = 1; nx_os_force("idle"); hal_set_time(&at); run_ms(2500);
        CHECK("one-off rings", !strcmp(nx_os_mode_name(), "alarm"));
        CHECK("one-off kept while ringing", noctis_alarm_at(slot) != NULL);
        tap(240, 314); run_ms(2500);
        CHECK("one-off kept while snoozed", nx_os_snooze_time() && noctis_alarm_at(slot) != NULL);
        run_ms(5000); CHECK("snoozed one-off doesn't ring again early", strcmp(nx_os_mode_name(), "alarm") != 0);
        once.hour = 9;
        CHECK("move snoozed alarm", noctis_alarm_save(slot, &once) == slot);
        run_ms(2100);
        CHECK("moved one-off survives and cancels old countdown",
              !nx_os_snooze_time() && noctis_alarm_at(slot) && noctis_alarm_at(slot)->hour == 9);

        printf(bad ? "%d FAILED\n" : "ALL PASS\n", bad);
        return bad;
    }
#endif
    if (argc > 1 && strcmp(argv[1], "--alarmtest") == 0) {   /* alarm days and times, printed */
        static const char *WHEN[] = { "today", "tomorrow", "wednesday", "Saturday", "every day", "weekdays",
                                      "weekends", "mondays", "every friday", "mon, wed, fri", "2026-11-03", "nonsense" };
        time_t now = time(NULL);
        for (int i = 0; i < 12; i++) {
            noctis_alarm_t a = { 4, 30, 10, 0, 0, 0, 0, 1, 1, "" };
            bool ok = noctis_alarm_set_when(&a, WHEN[i], now);
            char d[32] = "", nx[40] = "-";
            noctis_alarm_describe(&a, d, sizeof d);
            for (int k = 0; k < NOCTIS_ALARM_MAX; k++) noctis_alarm_remove(k);
            if (ok) {
                noctis_alarm_save(-1, &a);
                time_t w;
                if (noctis_alarm_next(now, &w, NULL)) strftime(nx, sizeof nx, "%a %d %b %H:%M", localtime(&w));
            }
            printf("%-14s ok=%d  %-16s next=%s\n", WHEN[i], ok, d, nx);
        }
        /* due: an alarm whose 10 min sunrise starts this minute */
        for (int k = 0; k < NOCTIS_ALARM_MAX; k++) noctis_alarm_remove(k);
        time_t ring = now + 10 * 60 + 30;
        struct tm r = *localtime(&ring);
        noctis_alarm_t a = { (uint8_t)r.tm_hour, (uint8_t)r.tm_min, 10, 0, 0, 0, 0, 1, 1, "Dentist" };
        noctis_alarm_set_when(&a, "today", now);
        int slot = noctis_alarm_save(-1, &a), secs = 0;
        time_t q = ring - r.tm_sec - 600 + 5;
        int due = noctis_alarm_due(q, &secs);
        printf("due slot=%d (saved %d) seconds_to_ring=%d, again=%d\n", due, slot, secs, noctis_alarm_due(q + 20, &secs));
        return 0;
    }
#ifdef NOCTIS_NX
    if (argc > 2 && strcmp(argv[1], "--glowshots") == 0) {   /* the wake-up screen from first light on, and the big clock through the day */
        char path[512]; int errs = 0, last = 0;
        scripted = true; capture_ms = lv_tick_get(); lv_tick_set_cb(capture_tick);
        uint8_t done = 1; hal_settings_save("onboard", &done, sizeof done);
        struct tm d = {.tm_year=126,.tm_mon=11,.tm_mday=20,.tm_hour=7,.tm_min=0};
        hal_set_time(&d); noctis_start(); run_ms(2500);
        nx_os_ring("Work");
        static const int AT[] = {150, 700, 1500, 4000, 6500};
        for (int i = 0; i < 5; i++) {
            run_ms(AT[i] - last); last = AT[i];
            snprintf(path, sizeof path, "%s/ring_%d.bmp", argv[2], i); save_bmp(lv_screen_active(), path);
        }
        nx_os_force("brief"); run_ms(2500);
        snprintf(path, sizeof path, "%s/ring_after.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        static const int HR[] = {8, 13, 20, 23};
        for (int i = 0; i < 4; i++) {
            d.tm_hour = HR[i]; d.tm_min = 24; hal_set_time(&d); nx_os_force("idle"); run_ms(1500);
            nx_os_force("clock"); run_ms(1600);
            snprintf(path, sizeof path, "%s/clock_%02d.bmp", argv[2], HR[i]); save_bmp(lv_screen_active(), path);
        }
        printf("glowshots errs=%d\n", errs);
        return errs ? 1 : 0;
    }
    if (argc > 2 && strcmp(argv[1], "--hubshots") == 0) {
        extern void hal_sim_wifi(int st);
        extern int hal_sim_backlight(void);
        char path[512]; int errs = 0;
        scripted = true; capture_ms = lv_tick_get(); lv_tick_set_cb(capture_tick);
        uint8_t done = 1; hal_settings_save("onboard", &done, sizeof done);
        struct tm d = {.tm_year=126,.tm_mon=11,.tm_mday=20,.tm_hour=10,.tm_min=45};
        hal_set_time(&d); hal_sim_wifi(2);
        time_t now = mktime(&d);
        noctis_alarm_t a0 = { 7, 0, 10, 0x3E, 0, 0, 0, 1, 1, "Work" };
        noctis_alarm_t a1 = { 12, 30, 0, 0x7F, 0, 0, 0, 1, 1, "Lunch break" };
        noctis_alarm_t a2 = { 18, 0, 0, 0, 0, 0, 0, 0, 1, "Gym" };
        noctis_alarm_t a3 = { 21, 15, 0, 0, 0, 0, 0, 1, 1, "Wind down" };
        noctis_alarm_save(0, &a0);
        noctis_alarm_save(-1, &a1);
        noctis_alarm_save(-1, &a2);
        noctis_alarm_save(-1, &a3);
        (void)now;
        run_ms(4000);
        nx_os_force("idle"); run_ms(600);
        /* AI Listening & Speaking with dual-tone aurora gradient */
        nx_os_ai_state(NX_AI_LISTENING); nx_os_ai_text("user", "What is on my schedule today?"); run_ms(500);
        snprintf(path, sizeof path, "%s/ai_listen.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_ai_state(NX_AI_SPEAKING); nx_os_ai_text("assistant", "You have lunch at 12:30 and wind down at 21:15."); run_ms(500);
        snprintf(path, sizeof path, "%s/ai_speak.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_ai_state(NX_AI_IDLE); run_ms(300);
        /* Control Center + real brightness bar drag check (wait for bottom aurora fade-in!) */
        nx_os_force("controls"); run_ms(950);
        snprintf(path, sizeof path, "%s/controls.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        swipe(120, 100, 120, 260); run_ms(200);
        int b_low = hal_sim_backlight(), s_low = nx_os_settings()->bright;
        printf("BRIGHT LOW: slider=%d backlight=%d\n", s_low, b_low);
        if (b_low > 20 || s_low > 20) { puts("FAIL brightness low drag"); errs++; }
        swipe(120, 250, 120, 60); run_ms(200);
        int b_hi = hal_sim_backlight(), s_hi = nx_os_settings()->bright;
        printf("BRIGHT HIGH: slider=%d backlight=%d\n", s_hi, b_hi);
        if (b_hi < 85 || s_hi < 85) { puts("FAIL brightness high drag"); errs++; }
        /* Swipe UP -> Upcoming-first Alarms List */
        nx_os_force("idle"); run_ms(300);
        swipe(240, 420, 240, 80); run_ms(500);
        if (strcmp(nx_os_mode_name(), "cards")) { printf("FAIL swipe up -> %s\n", nx_os_mode_name()); errs++; }
        snprintf(path, sizeof path, "%s/alarms.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        /* Morning Briefing Story Overhaul (seed weather + 2 upcoming events) */
        nx_os_set_weather(true, 21.f, "Partly Cloudy", 24.f, 15.f);
        struct tm e1t = d; e1t.tm_hour = 11; e1t.tm_min = 30;
        struct tm e2t = d; e2t.tm_hour = 13; e2t.tm_min = 0;
        nx_event evs[2] = {
          { .start = mktime(&e1t), .allday = false, .title = "Team standup" },
          { .start = mktime(&e2t), .allday = false, .title = "Lunch break" },
        };
        nx_os_set_events(evs, 2);
        nx_os_force("brief"); run_ms(1200);
        snprintf(path, sizeof path, "%s/brief_0.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        for (int bi = 1; bi < 3; bi++) {
          nx_os_gesture(NX_G_TAP); run_ms(950);
          snprintf(path, sizeof path, "%s/brief_%d.bmp", argv[2], bi); save_bmp(lv_screen_active(), path);
        }
        /* Clock Colon Morph -> Tap again -> Weather with reacting NOCTIS! */
        nx_os_set_weather(true, 24.f, "Sunny", 27.f, 18.f);
        nx_os_force("clock"); run_ms(900);
        snprintf(path, sizeof path, "%s/clock_colon.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_gesture(NX_G_TAP); run_ms(1100);
        snprintf(path, sizeof path, "%s/clock_wx.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        /* Live Weather & 1/40 Rare Face FX showcase */
        nx_os_force("wx_sun"); run_ms(1200);
        snprintf(path, sizeof path, "%s/fx_sun.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("wx_cloud"); run_ms(850);
        snprintf(path, sizeof path, "%s/fx_cloud.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("wx_rain"); run_ms(900);
        snprintf(path, sizeof path, "%s/fx_rain.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_set_weather(false, 0.f, "", 0.f, 0.f);
        nx_os_force("wx_clear");
        nx_os_force("rare_heart"); run_ms(700);
        snprintf(path, sizeof path, "%s/fx_heart.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("rare_star"); run_ms(700);
        snprintf(path, sizeof path, "%s/fx_star.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("rare_dizzy"); run_ms(700);
        snprintf(path, sizeof path, "%s/fx_dizzy.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("rare_meteor"); run_ms(1500);
        snprintf(path, sizeof path, "%s/fx_meteor.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        nx_os_force("rare_blush"); run_ms(700);
        snprintf(path, sizeof path, "%s/fx_blush.bmp", argv[2]); save_bmp(lv_screen_active(), path);
        printf("HUBSHOTS DONE errs=%d\n", errs);
        return errs;
    }
#endif
    if (argc > 2 && strcmp(argv[1], "--shots") == 0) {
#ifdef NOCTIS_NX
        {   /* first start: NOCTIS wakes up, looks around and introduces itself */
            static const uint32_t AT[] = { 1000, 2400, 4800, 6500, 10200, 17500 };
            uint32_t t = 0;
            for (int i = 0; i < 6; i++) {
                run_ms(AT[i] - t); t = AT[i];
                char path[512];
                snprintf(path, sizeof path, "%s/hello_%d.bmp", argv[2], i);
                save_bmp(lv_screen_active(), path);
            }
        }
#endif
        for (int i = 0; i < SHOT_COUNT; i++) {
            noctis_debug_show(i, false);
#ifdef NOCTIS_NX
            run_ms(1500);                      /* its eyes and texts animate in */
#else
            for (int k = 0; k < 3; k++) lv_timer_handler();
#endif
            char path[512];
            snprintf(path, sizeof path, "%s/shot_%d.bmp", argv[2], i);
            save_bmp(lv_screen_active(), path);
        }
        for (int i = 0; i < 8; i++) {
            if (i == 1 || i == 2) continue;    /* personality: SleepOS only */
            ui_no_anim = true;
            noctis_onboarding_show(i);
            ui_no_anim = false;
            for (int k = 0; k < 3; k++) lv_timer_handler();
            if (i == 3) {                      /* let the made-up scan finish */
                SDL_Delay(1500);
                for (int k = 0; k < 4; k++) { lv_timer_handler(); SDL_Delay(450); }
            }
            char path[512];
            snprintf(path, sizeof path, "%s/onboard_%d.bmp", argv[2], i);
            save_bmp(lv_screen_active(), path);
        }
#ifdef NOCTIS_NX
        {   /* the NOCTIS UI's Wi-Fi password page, and a long reply from the assistant */
            noctis_go_home(); run_ms(600);
            nx_os_force("wifi"); run_ms(800); nx_os_force("wifi_pass"); run_ms(800);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/nx_wifi_pass.bmp");
            nx_os_force("idle"); run_ms(600);
            nx_os_ai_state(NX_AI_LISTENING);
            nx_os_ai_text("user", "Can you tell me everything about how to sleep better, with lots of detail and examples please?");
            run_ms(700);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/nx_long_q.bmp");
            nx_os_ai_state(NX_AI_SPEAKING);
            nx_os_ai_text("assistant", "Sure. Keep the same bedtime every night, even at weekends. Put your phone away an hour before bed, "
                                       "keep the room cool and dark, avoid caffeine after lunch, and if you can't sleep after twenty minutes, "
                                       "get up and do something calm until you feel sleepy again. A short wind-down routine helps a lot.");
            run_ms(900);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/nx_long_a.bmp");
            nx_os_ai_state(NX_AI_IDLE);
        }
#endif
#ifdef NOCTIS_NX
        {   /* reactions to a loud sound: asleep (cross), awake (startled) */
            noctis_go_home(); run_ms(400); nx_os_force("sleep"); run_ms(2500);
            nx_os_noise(); run_ms(350);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/noise_0.bmp");
            run_ms(900);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/noise_1.bmp");
            run_ms(3500);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/noise_2.bmp");
            nx_os_force("idle"); run_ms(6000);
            nx_os_noise(); run_ms(250);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/noise_3.bmp");
            run_ms(1500);
            save_bmp(lv_screen_active(), "C:/Users/katsa/AppData/Local/Temp/claude/shots_nx/noise_4.bmp");
        }
#endif
        /* the alarms pages, with a few alarms */
        time_t now = time(NULL);
        noctis_alarm_t a1 = { 7, 0, 10, 0x3E, 0, 0, 0, 1, 1, "" };
        noctis_alarm_t a2 = { 4, 30, 0, 0, 0, 0, 0, 1, 1, "" };
        noctis_alarm_t a3 = { 18, 0, 0, 0, 0, 0, 0, 1, 1, "Dentist" };
        noctis_alarm_set_when(&a2, "wednesday", now);
        noctis_alarm_set_when(&a3, "tomorrow", now);
        noctis_alarm_save(0, &a1);
        noctis_alarm_save(-1, &a2);
        noctis_alarm_save(-1, &a3);
        for (int i = 0; i < 2; i++) {
            ui_no_anim = true;
            if (i == 0) noctis_alarms_page(); else noctis_alarm_edit_page(1);
            ui_no_anim = false;
            for (int k = 0; k < 3; k++) lv_timer_handler();
            char path[512];
            snprintf(path, sizeof path, "%s/alarms_%d.bmp", argv[2], i);
            save_bmp(lv_screen_active(), path);
        }
        return 0;
    }

    for (;;) {
        uint32_t wait = lv_timer_handler();
        SDL_Delay(wait < 5 ? 5 : wait);
    }
}
