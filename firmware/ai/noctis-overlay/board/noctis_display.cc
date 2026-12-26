// NOCTIS display for the Xiaozhi firmware. See noctis_display.h.
#include "noctis_display.h"

#include "application.h"
#include "config.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <driver/uart.h>
#include <cassert>
#include <esp_async_memcpy.h>
#include <esp_attr.h>
#include <esp_cache.h>
#include <esp_cpu.h>
#include <hal/cache_ll.h>
#include <esp_heap_caps.h>
#include <esp_memory_utils.h>
#include <esp_lcd_panel_rgb.h>
#include <esp_log.h>
#include <esp_lvgl_port.h>
#include <esp_psram.h>
#include <esp_timer.h>
#include <soc/gpio_reg.h>
#include <soc/io_mux_reg.h>
#include <soc/soc.h>
#include <soc/usb_serial_jtag_reg.h>
#include <freertos/idf_additions.h>
#include <freertos/queue.h>
#include <lvgl_private.h>                 // the display's buffer pointers, for handing back after a slide

extern "C" {
#include "hal.h"
#include "noctis.h"
#include "ui.h"
#include "nx_bridge.h"
#include "nx_os.h"
#include "noctis_hw.h"
}

#define TAG "NoctisDisplay"
#define W DISPLAY_WIDTH
#define H DISPLAY_HEIGHT

/* ---------------------------------------------------------------- driver: our own scan-out */
// The panel runs with no driver frame buffer: every 20 rows it asks for the next rows (a bounce buffer in internal RAM)
// and fill_rows copies them from the buffer on screen, as the driver itself would. During a slide the rows come from
// two pictures at the slide's offset instead, so a slide costs no drawing at all and moves at the panel's full 60 Hz,
// up, down or sideways. (LVGL needs ~26-40 ms to draw a whole screen here and a CPU copy of one takes ~29 ms, so
// neither can make 60 fps.) While a slide runs LVGL keeps handling touches and timers but doesn't draw; at its end the
// new picture is already in the hidden buffer, which becomes the one on screen.
static esp_lcd_panel_handle_t s_panel;
static uint16_t* s_fb[2];
static lv_draw_buf_t s_fbuf[2];           // the same two buffers as LVGL draw buffers, for snapshots
static int s_front;                       // the buffer on screen
static SemaphoreHandle_t s_switched;      // given at every frame boundary

enum { SL_NONE, SL_LIFT, SL_DROP, SL_RISE, SL_PUSH_L, SL_PUSH_R, SL_TOP_IN };
// NOCTIS merge: the low bit selects the buffer. A new ticket also cancels a
// pending/running slide. Only the panel ISR acknowledges ownership, at row 0.
static int s_scan;
// NOCTIS merge: keep the default LVGL screen off the wire until NX is built.
extern "C" void noctis_light_ready(void);
static bool s_ui_ready, s_first_frame;
static bool s_scan_active;            // only the row ISR writes or reads this
static uint32_t s_first_scanned;     // published after a complete pass over the UI
static unsigned s_boot_frames, s_boot_max_ms;
static int64_t s_boot_last;
static bool s_boot_done;
static uint32_t s_request, s_ack;
static bool s_waiting;
static unsigned s_stalls;
// NOCTIS merge: lifetime counters, separate from the five-second log.
// One writer per counter. USB bench tests take differences across a run.
static volatile uint32_t s_overruns, s_gaps, s_corrections, s_dropped_edges;
// NOCTIS merge: sample-to-first-frame timing for USB touch tests (LVGL task).
static uint32_t s_release_us, s_last_tap_ms, s_tap_frames;
static volatile int s_sl = SL_NONE, s_sl_next = SL_NONE;   // the slide being shown / to start at the next frame
static const uint16_t* volatile s_sl_old;
static const uint16_t* volatile s_sl_new;
static volatile int s_sl_p;               // its progress (0..1000) in the frame being sent
static volatile int s_sl_dur_us, s_sl_frames;
static volatile int64_t s_sl_t0;
static volatile bool s_sl_end;
// NOCTIS merge: the ISR owns progress. Only change direction on row zero.
static uint32_t s_reverse;
static int s_menu_kind;
static bool s_returning;
static volatile uint32_t s_fill_max_cyc;  // the longest row fill (CPU cycles) since the last PERF line
static volatile uint32_t s_fill_late, s_fill_late_slide, s_fill_over, s_fill_n;
static volatile uint64_t s_fill_cyc;      // all fills' CPU cycles since the last PERF line
static volatile int s_fill_core = -1;     // the core the panel interrupt runs on
/* Exact bounce-buffer wire window in microseconds: 20 rows * (480 + 10 + 10 + 20) clocks / PCLK */
static constexpr uint32_t BOUNCE_BUDGET_US = static_cast<uint32_t>((20ULL * 520ULL * 1000000ULL) / DISPLAY_PCLK_HZ);
static constexpr uint32_t BOUNCE_WARN_US   = (BOUNCE_BUDGET_US * 9u) / 10u;
// devcon "cap N": keep one whole frame exactly as sent to the panel, the first one of a slide at progress >= N/1000
static uint16_t* s_cap;
static volatile int s_cap_at = -1;         // armed: the progress to start at
static volatile bool s_cap_on, s_cap_done;
static bool s_sl_busy;                     // a slide is on (LVGL's drawing is held off)
static lv_timer_t* s_sl_timer;
static int s_slide_frames, s_slide_ms, s_slide_prep_ms;
static bool s_dbg_magenta;                 // devcon "magenta 1": fill the hidden buffer before a slide's snapshot
static uint16_t *s_cmp_fb, *s_cmp_lv;      // the last "cmp" that found a difference: screen buffer and fresh drawing

static IRAM_ATTR int ease_out(int p) {
    // Crisp quartic ease-out (1 - (1 - t)^4) for iOS-grade 60 Hz scan-out slides.
    int q = 1000 - p;
    int q2 = q * q / 1000;
    return 1000 - q2 * q2 / 1000;
}

// Frame-boundary state is latched strictly at pos_px == 0 inside fill_rows() — NOT in
// on_frame_buf_complete, which ESP-IDF v6.1 documents as unreliable once bounce preloading
// is active and which caused mid-frame tearing / 20-row glitch bands on screen.
static IRAM_ATTR bool frame_start(esp_lcd_panel_handle_t, const esp_lcd_rgb_panel_event_data_t*, void*) {
    return false;
}

// (cache_ll_preload removed: preloading PSRAM inside the bounce-buffer ISR contended with Core 1 swdraw writes)

// Fast IRAM-resident 32-bit copy for bounce-buffer ISR: 64-byte unrolled to match the ESP32-S3 data cache line.
static IRAM_ATTR inline void iram_copy_px(uint16_t* d, const uint16_t* s, size_t bytes) {
    if (((reinterpret_cast<uintptr_t>(d) | reinterpret_cast<uintptr_t>(s) | bytes) & 3u) == 0u) {
        uint32_t* d32 = reinterpret_cast<uint32_t*>(d);
        const uint32_t* s32 = reinterpret_cast<const uint32_t*>(s);
        size_t n = bytes >> 2;
        while (n >= 16) {
            uint32_t a0 = s32[0], a1 = s32[1], a2 = s32[2], a3 = s32[3];
            uint32_t a4 = s32[4], a5 = s32[5], a6 = s32[6], a7 = s32[7];
            d32[0] = a0; d32[1] = a1; d32[2] = a2; d32[3] = a3;
            d32[4] = a4; d32[5] = a5; d32[6] = a6; d32[7] = a7;
            uint32_t b0 = s32[8], b1 = s32[9], b2 = s32[10], b3 = s32[11];
            uint32_t b4 = s32[12], b5 = s32[13], b6 = s32[14], b7 = s32[15];
            d32[8] = b0; d32[9] = b1; d32[10] = b2; d32[11] = b3;
            d32[12] = b4; d32[13] = b5; d32[14] = b6; d32[15] = b7;
            d32 += 16; s32 += 16; n -= 16;
        }
        while (n >= 4) {
            uint32_t a0 = s32[0], a1 = s32[1], a2 = s32[2], a3 = s32[3];
            d32[0] = a0; d32[1] = a1; d32[2] = a2; d32[3] = a3;
            d32 += 4; s32 += 4; n -= 4;
        }
        while (n--) *d32++ = *s32++;
    } else {
        memcpy(d, s, bytes);
    }
}

// A refill that arrives late (interrupts held off, e.g. while flash is written) shows as a jumped or torn picture.
static volatile uint32_t s_fill_gap_n, s_fill_gap_max_us;
static int64_t s_fill_last_us;
/* The two bounce buffers take turns, and the driver picks one by counting refill interrupts. A pause long enough to
 * merge two of them (flash being written) leaves the count odd, and with LCD_RGB_RESTART_IN_VSYNC nothing resets it:
 * every later refill goes into the buffer being sent, and the picture stays torn and doubled. The first rows of a
 * frame always belong to the first buffer, so the right one follows from the position. */
static uint16_t* s_bb[2];
static bool s_bb_odd;                                 // the driver's turns are swapped right now
static volatile uint32_t s_bb_swaps;                  // times that happened since the last PERF line

// Only until the display is built: the panel's first two refills name its two bounce buffers, in order, before anything
// can have swapped them.
static IRAM_ATTR bool first_rows(esp_lcd_panel_handle_t, void* buf, int pos_px, int len, void*) {
    int half = (pos_px / (len / 2)) & 1;
    if (!s_bb[half]) s_bb[half] = static_cast<uint16_t*>(buf);
    // NOCTIS merge: both startup bounce buffers must carry black even before PSRAM exists.
    memset(buf, 0, static_cast<size_t>(len));
    return false;
}

void NoctisDisplay::WatchBuffers(esp_lcd_panel_handle_t panel) {
    esp_lcd_rgb_panel_event_callbacks_t cbs = {};
    cbs.on_bounce_empty = first_rows;
    ESP_ERROR_CHECK(esp_lcd_rgb_panel_register_event_callbacks(panel, &cbs, nullptr));
}

static IRAM_ATTR bool fill_rows(esp_lcd_panel_handle_t, void* buf, int pos_px, int len, void*) {
    uint32_t c0 = esp_cpu_get_cycle_count();
    BaseType_t woken = pdFALSE;
    int64_t now_us = esp_timer_get_time();
    if (s_fill_last_us && now_us - s_fill_last_us > 3000) {   // a buffer lasts 867 us; vertical blanking makes one ~2.2 ms pause a frame
        s_fill_gap_n = s_fill_gap_n + 1;
        s_gaps = s_gaps + 1;
        uint32_t gap = static_cast<uint32_t>(now_us - s_fill_last_us);
        if (gap > s_fill_gap_max_us) s_fill_gap_max_us = gap;
    }
    s_fill_last_us = now_us;
    if (pos_px == 0) {
        // NOCTIS merge: one row-zero acknowledgement starts the first scan.
        // Only the following boundary confirms that all its rows passed through.
        if (s_scan_active && !__atomic_load_n(&s_first_scanned, __ATOMIC_RELAXED))
            __atomic_store_n(&s_first_scanned, 1u, __ATOMIC_RELEASE);
        // Atomic frame boundary: rows 0..479 of every frame come from one consistent buffer & slide offset.
        uint32_t req = __atomic_load_n(&s_request, __ATOMIC_ACQUIRE);
        if (req != __atomic_load_n(&s_ack, __ATOMIC_RELAXED)) {
            s_scan = req & 1;
            s_scan_active = true;
            s_sl = SL_NONE;
            __atomic_store_n(&s_sl_next, SL_NONE, __ATOMIC_RELAXED);
            __atomic_store_n(&s_ack, req, __ATOMIC_RELEASE);
        } else {
            int kind = __atomic_load_n(&s_sl_next, __ATOMIC_ACQUIRE);
            if (kind != SL_NONE) {
                s_sl = kind;
                __atomic_store_n(&s_sl_next, SL_NONE, __ATOMIC_RELAXED);
                s_sl_t0 = now_us;
                s_sl_frames = 0;
                s_sl_p = 0;
            }
        }
        if (s_sl != SL_NONE && __atomic_load_n(&s_reverse, __ATOMIC_ACQUIRE)) {
            int p = s_sl_p;
            s_sl_p = p > 340 ? p - 340 : 0;
            s_sl_end = s_sl_p == 0;
        } else if (s_sl != SL_NONE && !s_sl_end) {
            int64_t el = esp_timer_get_time() - s_sl_t0;
            int p = el >= s_sl_dur_us ? 1000 : ease_out(static_cast<int>(el * 1000 / s_sl_dur_us));
            s_sl_p = p;
            if (p >= 1000) s_sl_end = true; else s_sl_frames = s_sl_frames + 1;
        }
        if (s_cap_on) { s_cap_on = false; s_cap_done = true; }
        else if (s_cap_at >= 0 && s_sl != SL_NONE && s_sl_p >= s_cap_at) { s_cap_on = true; s_cap_at = -1; }
        xSemaphoreGiveFromISR(s_switched, &woken);
    }
    uint16_t* d = static_cast<uint16_t*>(buf);
    int half = (pos_px / (len / 2)) & 1;
    if (!s_bb[half]) s_bb[half] = d;
    else if (s_bb[half] != d) {
        if (!s_bb_odd) {
            s_bb_swaps = s_bb_swaps + 1;
            s_corrections = s_corrections + 1;
        }
        s_bb_odd = true;
        d = s_bb[half];
    } else {
        s_bb_odd = false;
    }
    uint16_t* const filled = d;
    int sl = s_sl;
    s_fill_n = s_fill_n + 1;
    if (!s_scan_active) {
        // Until the UI is built, both DMA buffers should contain
        // black. Leave PSRAM bandwidth for fonts and layout construction.
        memset(d, 0, static_cast<size_t>(len));
    } else if (sl == SL_NONE) {
        iram_copy_px(d, s_fb[s_scan] + pos_px, static_cast<size_t>(len));
    } else {
        const uint16_t* o = s_sl_old;
        const uint16_t* n = s_sl_new;
        int p = s_sl_p, y = pos_px / W, rows = len / (W * 2);
        if (y < 0 || y + rows > H) return woken == pdTRUE;
        if (sl == SL_PUSH_L || sl == SL_PUSH_R) {
            int off = (W * p / 1000) & ~1;              // even, so every copy stays 4-byte aligned
            if (off < 0) off = 0;
            if (off > W) off = W;
            for (int r = 0; r < rows; r++, y++, d += W) {
                const uint16_t* orow = o + y * W;
                const uint16_t* nrow = n + y * W;
                if (sl == SL_PUSH_L) {                  // the new page comes in from the right
                    if (off < W) iram_copy_px(d, orow + off, static_cast<size_t>((W - off) * 2));
                    if (off) iram_copy_px(d + (W - off), nrow, static_cast<size_t>(off * 2));
                } else {                                // ...from the left
                    if (off) iram_copy_px(d, nrow + (W - off), static_cast<size_t>(off * 2));
                    if (off < W) iram_copy_px(d + off, orow, static_cast<size_t>((W - off) * 2));
                }
            }
        } else {
            int show = H * p / 1000;
            if (show < 0) show = 0;
            if (show > H) show = H;
            // Fast single contiguous copy whenever the whole 20-row chunk lies on one side of the split
            if (sl == SL_LIFT) {
                int sp = H - show;
                if (y + rows <= sp) iram_copy_px(d, o + (y + show) * W, static_cast<size_t>(len));
                else if (y >= sp) iram_copy_px(d, n + y * W, static_cast<size_t>(len));
                else for (int r = 0; r < rows; r++, y++, d += W) iram_copy_px(d, (y < sp ? o + (y + show) * W : n + y * W), W * 2);
            } else if (sl == SL_DROP) {
                if (y + rows <= show) iram_copy_px(d, n + y * W, static_cast<size_t>(len));
                else if (y >= show) iram_copy_px(d, o + (y - show) * W, static_cast<size_t>(len));
                else for (int r = 0; r < rows; r++, y++, d += W) iram_copy_px(d, (y < show ? n + y * W : o + (y - show) * W), W * 2);
            } else if (sl == SL_TOP_IN) {
                if (y + rows <= show) iram_copy_px(d, n + (H - show + y) * W, static_cast<size_t>(len));
                else if (y >= show) iram_copy_px(d, o + y * W, static_cast<size_t>(len));
                else for (int r = 0; r < rows; r++, y++, d += W) iram_copy_px(d, (y < show ? n + (H - show + y) * W : o + y * W), W * 2);
            } else {
                int sp = H - show;
                if (y + rows <= sp) iram_copy_px(d, o + y * W, static_cast<size_t>(len));
                else if (y >= sp) iram_copy_px(d, n + (y - sp) * W, static_cast<size_t>(len));
                else for (int r = 0; r < rows; r++, y++, d += W) iram_copy_px(d, (y < sp ? o + y * W : n + (y - sp) * W), W * 2);
            }
        }
    }
    /* No cache_ll_preload inside the bounce-buffer ISR: it stalled the shared 64 KB data cache against Core 1
     * swdraw writes, pushing SL_NONE fills to 786-875 us (past the 717 us wire budget) and slides to 1017 us. */
    if (s_cap_on && s_cap) iram_copy_px(s_cap + pos_px, filled, static_cast<size_t>(len));
    uint32_t c = esp_cpu_get_cycle_count() - c0;
    if (c > s_fill_max_cyc) s_fill_max_cyc = c;
    s_fill_cyc = s_fill_cyc + c;
    s_fill_core = esp_cpu_get_core_id();
    if (c > BOUNCE_BUDGET_US * CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ) {
        s_fill_over = s_fill_over + 1;
        s_overruns = s_overruns + 1;
    }
    if (c > BOUNCE_WARN_US * CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ) {
        if (sl != SL_NONE) s_fill_late_slide = s_fill_late_slide + 1;
        else s_fill_late = s_fill_late + 1;
    }
    return woken == pdTRUE;
}

static void refresh_hold(bool on);

// NOCTIS merge: a stale semaphore or a delayed flash erase cannot release
// the old front buffer. If the panel stalls, leave both buffers alone and
// keep servicing touch and alarms. The slide timer resumes drawing on ack.
static bool switch_buffer(int i) {
    uint32_t ticket = ((__atomic_load_n(&s_request, __ATOMIC_RELAXED) + 2u) & ~1u) | i;
    __atomic_store_n(&s_request, ticket, __ATOMIC_RELEASE);
    TickType_t start = xTaskGetTickCount();
    while (__atomic_load_n(&s_ack, __ATOMIC_ACQUIRE) != ticket) {
        if (xTaskGetTickCount() - start >= pdMS_TO_TICKS(50)) {
            if (!s_sl_busy) refresh_hold(true);
            s_waiting = true;
            ++s_stalls;
            lv_timer_resume(s_sl_timer);
            ESP_LOGW(TAG, "SCREEN waiting for panel handoff");
            return false;
        }
        xSemaphoreTake(s_switched, pdMS_TO_TICKS(25));
    }
    s_front = i;
    return true;
}

// LVGL draws through the CPU cache, so new pixels can still sit in it, not yet in PSRAM. Write them out before the
// scan-out reads the buffer: its cache preload otherwise brought back the old pixels and the screen showed a mix of
// two frames (ghost eyes). Flush only the dirty row range when known to avoid a 460 KB sync every frame.
static int s_dirty_y1 = H, s_dirty_y2 = -1;
static int s_prev_y1 = H, s_prev_y2 = -1;
static int s_prev2_y1 = H, s_prev2_y2 = -1;

static void write_back_rows(int i, int y1, int y2) {
    if (y1 < 0) y1 = 0;
    if (y2 >= H) y2 = H - 1;
    if (y1 > y2) return;
    size_t off = static_cast<size_t>(y1) * W * 2;
    size_t len = static_cast<size_t>(y2 - y1 + 1) * W * 2;
    esp_cache_msync(reinterpret_cast<uint8_t*>(s_fb[i]) + off, len, ESP_CACHE_MSYNC_FLAG_DIR_C2M | ESP_CACHE_MSYNC_FLAG_UNALIGNED);
}

static void write_back(int i) {
    esp_cache_msync(s_fb[i], W * H * 2, ESP_CACHE_MSYNC_FLAG_DIR_C2M);
}

// show buffer i from the next frame on, and wait until the panel has switched to it
static void present(int i) {
    // Union current frame + previous 2 frames + every pending LVGL DIRECT-mode sync_area so zero
    // dirty CPU cache lines can ever stay un-flushed in PSRAM during rapid drags/scrolls/taps.
    int y1 = s_dirty_y1 < s_prev_y1 ? s_dirty_y1 : s_prev_y1;
    if (s_prev2_y1 < y1) y1 = s_prev2_y1;
    int y2 = s_dirty_y2 > s_prev_y2 ? s_dirty_y2 : s_prev_y2;
    if (s_prev2_y2 > y2) y2 = s_prev2_y2;
    lv_display_t* d = lv_display_get_default();
    if (d) {
        for (void* p = lv_ll_get_head(&d->sync_areas); p != nullptr; p = lv_ll_get_next(&d->sync_areas, p)) {
            const lv_area_t* sa = static_cast<const lv_area_t*>(p);
            if (sa->y1 < y1) y1 = sa->y1;
            if (sa->y2 > y2) y2 = sa->y2;
        }
    }
    if (y1 <= y2 && (y2 - y1) < 440) write_back_rows(i, y1, y2);
    else write_back(i);
    s_prev2_y1 = s_prev_y1; s_prev2_y2 = s_prev_y2;
    s_prev_y1 = s_dirty_y1; s_prev_y2 = s_dirty_y2;
    s_dirty_y1 = H; s_dirty_y2 = -1;
    if (!switch_buffer(i)) return;
    if (s_ui_ready && !s_boot_done) {
        int64_t now = esp_timer_get_time();
        if (!s_first_frame) {
            s_first_frame = true;
            ESP_LOGI("NoctisBoot", "first UI frame acknowledged");
        }
        // The final pose holds still before handoff. Exclude that deliberate pause.
        bool animating = !strcmp(nx_os_mode_name(), "boot");
        if (s_boot_last && animating) {
            unsigned gap = static_cast<unsigned>((now - s_boot_last + 500) / 1000);
            if (gap > s_boot_max_ms) s_boot_max_ms = gap;
        }
        s_boot_last = now;
        ++s_boot_frames;
        if (!animating) {
            s_boot_done = true;
            ESP_LOGI("NoctisBoot", "ready mode=%s frames=%u max interval=%u ms", nx_os_mode_name(), s_boot_frames, s_boot_max_ms);
        }
    }
    if (s_release_us) {
        s_last_tap_ms = (static_cast<uint32_t>(esp_timer_get_time()) - s_release_us + 500u) / 1000u;
        ++s_tap_frames;
        s_release_us = 0;
    }
}

static void flush_cb(lv_display_t* d, const lv_area_t* area, uint8_t* px) {
    if (area) {
        if (area->y1 < s_dirty_y1) s_dirty_y1 = area->y1;
        if (area->y2 > s_dirty_y2) s_dirty_y2 = area->y2;
    }
    // never switch buffers in the middle of a slide (LVGL shouldn't draw then at all, see slide_run)
    if (lv_display_flush_is_last(d) && !s_sl_busy && !s_waiting) present(px == reinterpret_cast<uint8_t*>(s_fb[0]) ? 0 : 1);
    lv_display_flush_ready(d);
}

static void wake_lvgl(lv_event_t*) { lvgl_port_task_wake(LVGL_PORT_EVENT_DISPLAY, nullptr); }

/* ---------------------------------------------------------------- frame timing (log every 5 s while drawing) */
// refresh = one LVGL cycle (the NOCTIS UI's frame step, rendering, flush incl. the wait for the panel to switch)
extern "C" volatile uint32_t nx_os_frame_us, nx_os_frame_n, nx_os_prof_us[10];
static int64_t s_refr_t0, s_render_t0;
static uint32_t s_refr_n, s_refr_us, s_refr_max, s_render_us, s_flush_us, s_draw_n;
static void perf_refr_start(lv_event_t*) { s_refr_t0 = esp_timer_get_time(); }
static void perf_render_start(lv_event_t*) { s_render_t0 = esp_timer_get_time(); }
static void perf_render_ready(lv_event_t*) { s_render_us += static_cast<uint32_t>(esp_timer_get_time() - s_render_t0); s_draw_n++; }
static void perf_refr_ready(lv_event_t*) {
    uint32_t us = static_cast<uint32_t>(esp_timer_get_time() - s_refr_t0);
    s_refr_n++; s_refr_us += us; if (us > s_refr_max) s_refr_max = us;
}
static void freeze_watch(lv_timer_t*) {   // the UI task normally comes round every few ms
    static int64_t last;
    static bool released;
    if (!released && __atomic_load_n(&s_first_scanned, __ATOMIC_ACQUIRE)) {
        released = true;
        noctis_light_ready();
    }
    int64_t now = esp_timer_get_time();
    if (last && now - last > 400000) ESP_LOGW(TAG, "SCREEN FROZE for %d ms", static_cast<int>((now - last) / 1000));
    last = now;
}
static void perf_log(lv_timer_t*) {
    if (s_draw_n) {
        ESP_LOGI(TAG, "PERF %u frames drawn in 5 s (%.1f fps), %u cycles avg %.1f ms max %.1f ms, render avg %.1f ms; "
                 "UI step avg %.2f ms (jobs %.2f eyes %.2f render %.2f backlight %.2f)",
                 static_cast<unsigned>(s_draw_n), s_draw_n / 5.0, static_cast<unsigned>(s_refr_n),
                 s_refr_n ? s_refr_us / 1000.0 / s_refr_n : 0.0, s_refr_max / 1000.0, s_render_us / 1000.0 / s_draw_n,
                 nx_os_frame_n ? nx_os_frame_us / 1000.0 / nx_os_frame_n : 0.0,
                 nx_os_frame_n ? nx_os_prof_us[0] / 1000.0 / nx_os_frame_n : 0.0, nx_os_frame_n ? nx_os_prof_us[1] / 1000.0 / nx_os_frame_n : 0.0,
                 nx_os_frame_n ? nx_os_prof_us[2] / 1000.0 / nx_os_frame_n : 0.0, nx_os_frame_n ? nx_os_prof_us[3] / 1000.0 / nx_os_frame_n : 0.0);
        if (nx_os_frame_n) {
            double n = nx_os_frame_n * 1000.0;
            ESP_LOGI(TAG, "PERF render parts: eyes %.2f edge+dawn %.2f clock %.2f cards %.2f texts %.2f sheets %.2f ms",
                     nx_os_prof_us[4] / n, nx_os_prof_us[5] / n, nx_os_prof_us[6] / n, nx_os_prof_us[7] / n,
                     nx_os_prof_us[8] / n, nx_os_prof_us[9] / n);
        }
    }
    // a row fill must finish within BOUNCE_BUDGET_US on the wire (20 rows x 520 clocks / DISPLAY_PCLK_HZ)
    ESP_LOGI(TAG, "MEM internal %u KB free (min %u, largest %u KB), DMA-capable %u KB; scan-out fill max %u us "
             "(budget %u us), %u over budget, %u of %u over %u us (%u in slides), fills use %u%% of core %d",
             static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_INTERNAL) / 1024),
             static_cast<unsigned>(heap_caps_get_minimum_free_size(MALLOC_CAP_INTERNAL) / 1024),
             static_cast<unsigned>(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL) / 1024),
             static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_DMA) / 1024),
             static_cast<unsigned>(s_fill_max_cyc / CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ),
             static_cast<unsigned>(BOUNCE_BUDGET_US),
             static_cast<unsigned>(s_fill_over),
             static_cast<unsigned>(s_fill_late + s_fill_late_slide), static_cast<unsigned>(s_fill_n),
             static_cast<unsigned>(BOUNCE_WARN_US),
             static_cast<unsigned>(s_fill_late_slide),
             static_cast<unsigned>(s_fill_cyc / (5ULL * CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ * 10000ULL)), s_fill_core);
    if (s_fill_gap_n) {
        ESP_LOGW(TAG, "SCREEN GLITCH: %u late refills in 5 s, worst %u us", static_cast<unsigned>(s_fill_gap_n), static_cast<unsigned>(s_fill_gap_max_us));
        s_fill_gap_n = 0;
        s_fill_gap_max_us = 0;
    }
    if (s_bb_swaps) {
        ESP_LOGW(TAG, "SCREEN SWAPPED: bounce buffers swapped %u times in 5 s, corrected", static_cast<unsigned>(s_bb_swaps));
        s_bb_swaps = 0;
    }
    if (s_fill_over > 0) {
        ESP_LOGW(TAG, "PERF REGRESSION: %u bounce fills exceeded %u us budget (max %u us)",
                 static_cast<unsigned>(s_fill_over), static_cast<unsigned>(BOUNCE_BUDGET_US),
                 static_cast<unsigned>(s_fill_max_cyc / CONFIG_ESP_DEFAULT_CPU_FREQ_MHZ));
    }
    if (s_draw_n && (s_render_us / 1000.0 / s_draw_n) > 45.0) {
        ESP_LOGW(TAG, "PERF REGRESSION: render avg %.1f ms exceeds 45 ms budget",
                 s_render_us / 1000.0 / s_draw_n);
    }
    s_fill_cyc = 0;
    s_fill_max_cyc = 0;
    s_fill_late = 0;
    s_fill_late_slide = 0;
    s_fill_over = 0;
    s_fill_n = 0;
    s_refr_n = s_refr_us = s_refr_max = s_render_us = s_flush_us = s_draw_n = 0;
    nx_os_frame_us = 0;
    nx_os_frame_n = 0;
    for (int i = 0; i < 10; i++) nx_os_prof_us[i] = 0;
}

/* ---------------------------------------------------------------- 60 fps slides */
// Slides run completely in scan-out with zero per-frame drawing (see fill_rows above).
// Dead async_memcpy DMA engine removed to reclaim precious internal DMA-capable RAM.

// LVGL's next frame goes into the buffer that isn't on screen
static void hand_back() {
    lv_display_t* d = lv_display_get_default();
    if (d->buf_1 && d->buf_2) d->buf_act = (d->buf_1->data == reinterpret_cast<uint8_t*>(s_fb[s_front])) ? d->buf_2 : d->buf_1;
}

// NOCTIS merge: the screen is immutable during scan-out. For a complete menu
// snapshot we can still collect invalid areas (taps, toasts, feed updates).
// LV_EVENT_REFR_REQUEST can resume this timer, so guard the actual draw too.
static void guarded_refresh(lv_timer_t* t) {
    if (!s_ui_ready || s_sl_busy || s_waiting) { lv_timer_pause(t); return; }
    lv_display_refr_timer(t);
}

static void refresh_hold(bool on) {
    lv_display_t* d = lv_display_get_default();
    if (!d) return;
    if (on) {
        if (!s_menu_kind) lv_display_enable_invalidation(d, false);
        d->inv_p = 0;
        memset(d->inv_area_joined, 0, sizeof(d->inv_area_joined));
        lv_ll_clear(&d->sync_areas);
        if (d->refr_timer) lv_timer_pause(d->refr_timer);
        return;
    }
    if (!s_menu_kind) lv_display_enable_invalidation(d, true);
    // Let DIRECT mode copy the finished menu once, excluding any areas
    // changed during the slide. Other pages and interrupted slides redraw.
    lv_area_t* sync = nullptr;
    if (s_menu_kind && !s_returning && !s_waiting && d->render_mode == LV_DISPLAY_RENDER_MODE_DIRECT)
        sync = static_cast<lv_area_t*>(lv_ll_ins_tail(&d->sync_areas));
    if (sync) *sync = {0, 0, W - 1, H - 1};
    else lv_obj_invalidate(lv_screen_active());
    s_menu_kind = SL_NONE;
    s_returning = false;
    __atomic_store_n(&s_reverse, 0u, __ATOMIC_RELEASE);
    if (d->refr_timer) { lv_timer_resume(d->refr_timer); lv_timer_ready(d->refr_timer); }
}

// The slide has reached its end (or is cut short): the new picture is in the hidden buffer, which goes on screen; the
// old buffer gets the same picture so LVGL can carry on drawing only what changes. Called with the LVGL lock held.
static void resume_drawing() {
    s_waiting = false;
    s_sl_busy = false;
    lv_timer_pause(s_sl_timer);
    hand_back();
    // The next write-back covers both the sync copy and any new drawing.
    s_dirty_y1 = 0; s_dirty_y2 = H - 1;
    s_prev_y1 = 0; s_prev_y2 = H - 1;
    s_prev2_y1 = 0; s_prev2_y2 = H - 1;
    refresh_hold(false);
}

static void slide_finish() {
    if (!s_sl_busy || s_waiting) return;
    if (!switch_buffer(s_returning ? s_front : (s_front ^ 1))) return;
    s_slide_frames = s_sl_frames;
    s_slide_ms = static_cast<int>((esp_timer_get_time() - s_sl_t0) / 1000);
    resume_drawing();
}

static void slide_tick(lv_timer_t*) {
    if (s_waiting) {
        uint32_t req = __atomic_load_n(&s_request, __ATOMIC_RELAXED);
        if (__atomic_load_n(&s_ack, __ATOMIC_ACQUIRE) == req) {
            s_front = req & 1;
            resume_drawing();
        }
    } else if (s_sl_busy && s_sl_end && (!s_returning || s_sl_p == 0)) slide_finish();
}

// Draw `obj` (a full-screen screen or sheet) into the hidden buffer and slide it in. Returns at once; LVGL doesn't
// draw until the slide has finished (~ dur_ms).
static bool slide_run(lv_obj_t* obj, int kind, int dur_ms, bool menu = false) {
    if (!s_fb[0] || !obj) return false;
    lv_obj_update_layout(obj);
    lv_area_t a;
    lv_obj_get_coords(obj, &a);
    if (a.x1 != 0 || a.y1 != 0 || lv_area_get_width(&a) != W || lv_area_get_height(&a) != H) return false;
    slide_finish();                                        // one still running: end it first
    if (s_waiting) return false;
    int back = s_front ^ 1;
    int64_t t0 = esp_timer_get_time();
    lv_draw_buf_init(&s_fbuf[back], W, H, LV_COLOR_FORMAT_RGB565, W * 2, s_fb[back], W * H * 2);
    if (s_dbg_magenta) for (int i = 0; i < W * H; i++) s_fb[back][i] = 0xF81F;   // debug: what the snapshot doesn't paint
    if (lv_snapshot_take_to_draw_buf(obj, LV_COLOR_FORMAT_RGB565, &s_fbuf[back]) != LV_RESULT_OK) {
        lv_obj_invalidate(lv_screen_active());             // the hidden buffer may be half drawn over: LVGL redraws it
        return false;
    }
    write_back(back);                                      // the scan-out reads it from the next frame on
    if (s_dbg_magenta) {                                   // debug: keep the picture as the CPU sees it ("snap cmplv")
        if (!s_cmp_lv) s_cmp_lv = static_cast<uint16_t*>(heap_caps_malloc(W * H * 2, MALLOC_CAP_SPIRAM));
        if (s_cmp_lv) memcpy(s_cmp_lv, s_fb[back], W * H * 2);
    }
    s_slide_prep_ms = static_cast<int>((esp_timer_get_time() - t0) / 1000);
    s_sl_old = s_fb[s_front];
    s_sl_new = s_fb[back];
    s_sl_dur_us = dur_ms * 1000;
    s_sl_end = false;
    s_sl_busy = true;
    s_menu_kind = menu ? kind : SL_NONE;
    refresh_hold(true);
    __atomic_store_n(&s_sl_next, kind, __ATOMIC_RELEASE);                                      // the scan-out starts it at the next frame
    lv_timer_resume(s_sl_timer);
    return true;
}

/* ---------------------------------------------------------------- slides for the pages and the NOCTIS UI */
// SleepOS pages: sideways becomes vertical (a deeper page: the old one lifts away; going back: it drops away)
static bool slide(lv_obj_t* scr, ui_anim_t anim) {
    if (anim == UI_CUT) return false;
    if (!slide_run(scr, anim == UI_UP || anim == UI_LEFT ? SL_LIFT : SL_DROP, 185)) return false;
    lv_screen_load_anim(scr, LV_SCR_LOAD_ANIM_NONE, 0, 0, lv_screen_active() != ui_keep_scr);
    return true;
}

// the NOCTIS UI's sheets: `obj` rises over the screen, or (obj NULL) the screen is revealed as the sheet drops away
extern "C" bool nx_display_sheet(lv_obj_t* obj, bool up) {
    return slide_run(obj ? obj : lv_screen_active(), up ? SL_RISE : SL_DROP, 180);
}

// 4-way 60 Hz sheet slides: 1=rise from bottom, -1=drop to bottom, 2=drop down from top (Control Center), -2=lift up to top
extern "C" bool nx_display_sheet_dir(lv_obj_t* obj, int dir) {
    int kind = (dir == 2) ? SL_TOP_IN : (dir == -2) ? SL_LIFT : (dir > 0) ? SL_RISE : SL_DROP;
    return slide_run(lv_screen_active(), kind, 108, obj != nullptr);
}

// NOCTIS merge: a close before the first slide finishes backs out from
// the currently displayed position. No new snapshot or forced end frame.
extern "C" bool nx_display_reverse_sheet(int dir) {
    if (!s_sl_busy || s_waiting || s_returning) return false;
    if (!((dir == -1 && s_menu_kind == SL_RISE) || (dir == -2 && s_menu_kind == SL_TOP_IN))) return false;
    s_returning = true;
    __atomic_store_n(&s_reverse, 1u, __ATOMIC_RELEASE);
    return true;
}

// the NOCTIS UI's pages (face <-> clock, the clock's pages): the screen as it is now slides in sideways
extern "C" bool nx_display_page(int dir) {
    return slide_run(lv_screen_active(), dir > 0 ? SL_PUSH_L : SL_PUSH_R, 190);
}

extern "C" bool nx_display_sliding(void) {
    return s_sl_busy;
}

/* ---------------------------------------------------------------- assistant state -> face */
static volatile bool s_release_pending;   // hold-to-talk let go before listening had started

extern "C" bool noctis_take_noise(void);
extern "C" bool bedside_active(void);
extern "C" int board_lcd_reinit(bool hw_reset);   // noctis_board.cc

// NOCTIS merge: pass the stable application reference once. Re-entering
// the C++ static initialization lock every 80 ms blocked this timer on USB tests.
static void state_timer(lv_timer_t* timer) {
    auto& app = *static_cast<Application*>(lv_timer_get_user_data(timer));
    DeviceState st = app.GetDeviceState();
    if (noctis_take_noise() && st == kDeviceStateIdle) noctis_noise();   // a loud sound in the room: NOCTIS reacts
    noctis_ai_t ai = NOCTIS_AI_IDLE;
    switch (st) {
        case kDeviceStateConnecting: ai = NOCTIS_AI_CONNECTING; break;
        case kDeviceStateListening: ai = NOCTIS_AI_LISTENING; break;
        case kDeviceStateSpeaking:
        case kDeviceStateNotifying: ai = NOCTIS_AI_SPEAKING; break;
        default: break;
    }
    if (s_release_pending) {
        if (st == kDeviceStateListening) {
            s_release_pending = false;
            app.StopListening();
        } else if (st != kDeviceStateConnecting && st != kDeviceStateIdle) {
            s_release_pending = false;
        }
    }
    noctis_ai_state(ai);
}

// Only while the assistant is set up: during Wi-Fi setup or activation Xiaozhi uses taps for its
// own audio test mode, which a tap on the face shouldn't trigger.
static bool ai_ready() {
    switch (Application::GetInstance().GetDeviceState()) {
        case kDeviceStateIdle:
        case kDeviceStateConnecting:
        case kDeviceStateListening:
        case kDeviceStateSpeaking:
        case kDeviceStateNotifying: return true;
        default: return false;
    }
}

extern "C" void hal_ai_toggle(void) {
    if (ai_ready()) Application::GetInstance().ToggleChatState();
}

extern "C" void hal_ai_talk(bool pressed) {
    auto& app = Application::GetInstance();
    if (!ai_ready()) return;
    if (pressed) {
        s_release_pending = false;
        app.StartListening();
        return;
    }
    if (app.GetDeviceState() == kDeviceStateListening) app.StopListening();
    else s_release_pending = true;        // still connecting: send as soon as it listens
}

/* ---------------------------------------------------------------- dev console */
// Same commands as the SleepOS firmware (tools/devcon.py): show N [anim], time N, snap.
// The work runs on the LVGL task (it already has the big stack tiny_ttf needs), so the console
// task itself stays small: internal RAM is tight next to the assistant.
#define CON_PORT static_cast<uart_port_t>(CONFIG_ESP_CONSOLE_UART_NUM)
static SemaphoreHandle_t s_con_done;
static char s_con_cmd[64], s_con_reply[200];
static lv_draw_buf_t* s_con_snap;

static void say(const char* s) { uart_write_bytes(CON_PORT, s, strlen(s)); }

static volatile bool s_con_timing;
static bool s_con_snap_fb;                 // the screenshot is the frame buffer itself (not to be freed)
static int64_t s_con_t0;

// devcon "tap2 GAP": a double tap at (240, 300) played by the touch task instead of the panel's reading (so through the
// same queue and LVGL input path as a finger): down 0-80 ms, down again GAP..GAP+80 ms. "tap X Y": one tap at (X, Y).
extern "C" int nx_os_dbg_touch;
static volatile int64_t s_vt_t0 = -1;
static int s_vt_gap, s_vt_x = 240, s_vt_y = 300, s_vt_duration = 80;
#ifndef NOCTIS_DEV_CONSOLE              // the test console on the USB cable: never in the firmware buyers get
#ifdef NOCTIS_FLEET_BUILD
#define NOCTIS_DEV_CONSOLE 0
#else
#define NOCTIS_DEV_CONSOLE 1
#endif
#endif
#if NOCTIS_DEV_CONSOLE
static void con_exec(void*) {             // on the LVGL task, lock held
    char* cmd = strtok(s_con_cmd, " ");
    char* a1 = strtok(nullptr, " ");
    char* a2 = strtok(nullptr, " ");
    s_con_reply[0] = 0;
    if (cmd && !strcmp(cmd, "show") && a1) {
        noctis_debug_show(atoi(a1), a2 && !strcmp(a2, "anim"));
        ui_load_flush();
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "time") && a1) {   // the reply is sent by con_task once the slide has ended
        s_con_t0 = esp_timer_get_time();
        s_slide_frames = 0;
        noctis_debug_show(atoi(a1), true);
        ui_load_flush();
        s_con_timing = true;
    } else if (cmd && !strcmp(cmd, "g") && a1) {   // a gesture on the NOCTIS UI: 0 tap 1 left 2 right 3 up 4 down
        s_con_t0 = esp_timer_get_time();
        s_slide_frames = 0;
        nx_os_gesture(static_cast<nx_gesture>(atoi(a1)));
        s_con_timing = true;
    } else if (cmd && !strcmp(cmd, "mode") && a1) {   // open a NOCTIS UI screen by name: alarm, controls, wx_rain, emo (filming)
        nx_os_force(a1);
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "touchlog") && a1) {
        nx_os_dbg_touch = atoi(a1);
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "tap2") && a1) {
        s_vt_duration = 80;
        s_vt_gap = atoi(a1);
        s_vt_x = 240;
        s_vt_y = 300;
        s_vt_t0 = esp_timer_get_time();
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "panel")) {
        snprintf(s_con_reply, sizeof s_con_reply,
                 "PANEL uptime=%u overruns=%u gaps=%u corrections=%u dropped=%u stalls=%u\n",
                 static_cast<unsigned>(esp_timer_get_time() / 1000), static_cast<unsigned>(s_overruns),
                 static_cast<unsigned>(s_gaps), static_cast<unsigned>(s_corrections),
                 static_cast<unsigned>(s_dropped_edges), s_stalls);
    } else if (cmd && !strcmp(cmd, "health")) {
        // NOCTIS merge: no names, alarm times or credentials in test output.
        lv_mem_monitor_t m{};
        lv_mem_monitor(&m);
        int used = 0, enabled = 0;
        const auto* b = alarm_book();
        for (const auto& a : b->rows) if (a.used) { ++used; if (a.enabled) ++enabled; }
        snprintf(s_con_reply, sizeof s_con_reply,
                 "HEALTH mode=%s alarms=%d enabled=%d rev=%u volume=%d LVGL=%uK largest=%uK frame=%u stalls=%u page=%d tapms=%u taps=%u\n",
                 nx_os_mode_name(), used, enabled, static_cast<unsigned>(b->revision), hal_volume_get(),
                 static_cast<unsigned>(m.free_size / 1024), static_cast<unsigned>(m.free_biggest_size / 1024),
                 static_cast<unsigned>(__atomic_load_n(&s_ack, __ATOMIC_ACQUIRE) >> 1), s_stalls, nx_os_glance_index(),
                 static_cast<unsigned>(s_last_tap_ms), static_cast<unsigned>(s_tap_frames));
    } else if (cmd && !strcmp(cmd, "ringtest")) {
        // Exercise the real ring layout without starting audio, changing
        // volume, scheduling a wake-up or modifying the alarm book.
        if (strcmp(nx_os_mode_name(), "idle") || nx_os_snooze_time() || bedside_active()) {
            strcpy(s_con_reply, "BUSY\n");
        } else {
            auto* cfg = nx_os_settings();
            bool sound = cfg->sound;
            cfg->sound = false;
            nx_os_ring("Display test");
            cfg->sound = sound;
            strcpy(s_con_reply, "OK\n");
        }
    } else if (cmd && (!strcmp(cmd, "tap") || !strcmp(cmd, "hold")) && a1 && a2) {
        s_vt_duration = !strcmp(cmd, "hold") ? 1500 : 80;
        s_vt_gap = -1;
        s_vt_x = atoi(a1);
        s_vt_y = atoi(a2);
        s_vt_t0 = esp_timer_get_time();
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "magenta") && a1) {
        s_dbg_magenta = atoi(a1) != 0;
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "cap") && a1) {   // keep the first slide frame at progress >= a1 (0..1000)
        if (!s_cap) s_cap = static_cast<uint16_t*>(heap_caps_malloc(W * H * 2, MALLOC_CAP_SPIRAM));
        s_cap_done = false;
        s_cap_at = atoi(a1);
        strcpy(s_con_reply, s_cap ? "OK\n" : "CAP no memory\n");
    } else if (cmd && !strcmp(cmd, "cmp")) {   // draw what's pending, then compare the buffer on screen with a fresh drawing
        if (s_sl_busy || s_waiting) {
            strcpy(s_con_reply, "CMP busy (slide)\n");
        } else {
            lv_refr_now(nullptr);
            lv_draw_buf_t* d = lv_snapshot_take(lv_screen_active(), LV_COLOR_FORMAT_RGB565);
            if (!d) {
                strcpy(s_con_reply, "CMP no memory\n");
            } else {
                const uint16_t* fb = s_fb[s_front];
                int n = 0, x0 = W, y0 = H, x1 = -1, y1 = -1;
                for (int y = 0; y < H; y++) {
                    const uint16_t* row = reinterpret_cast<const uint16_t*>(d->data + y * d->header.stride);
                    for (int x = 0; x < W; x++)
                        if (row[x] != fb[y * W + x]) {
                            n++;
                            if (x < x0) x0 = x;
                            if (x > x1) x1 = x;
                            if (y < y0) y0 = y;
                            if (y > y1) y1 = y;
                        }
                }
                if (n && !s_cmp_fb) {                      // keep both pictures for "snap cmpfb" / "snap cmplv"
                    s_cmp_fb = static_cast<uint16_t*>(heap_caps_malloc(W * H * 2, MALLOC_CAP_SPIRAM));
                    s_cmp_lv = static_cast<uint16_t*>(heap_caps_malloc(W * H * 2, MALLOC_CAP_SPIRAM));
                }
                if (n && s_cmp_fb && s_cmp_lv) {
                    memcpy(s_cmp_fb, fb, W * H * 2);
                    for (int y = 0; y < H; y++) memcpy(s_cmp_lv + y * W, d->data + y * d->header.stride, W * 2);
                }
                lv_draw_buf_destroy(d);
                snprintf(s_con_reply, sizeof s_con_reply, "CMP %d pixels differ (%d,%d)-(%d,%d)\n", n, x0, y0, x1, y1);
            }
        }
    } else if (cmd && !strcmp(cmd, "snap")) {
        if (a1 && (!strcmp(a1, "fb") || !strcmp(a1, "cmpfb") || !strcmp(a1, "cmplv") || !strcmp(a1, "cap"))) {
            static lv_draw_buf_t fb;                    // "snap fb": the buffer on screen; "snap cap": the captured frame
            uint16_t* src = !strcmp(a1, "fb") ? s_fb[s_front] : !strcmp(a1, "cmpfb") ? s_cmp_fb
                          : !strcmp(a1, "cmplv") ? s_cmp_lv : s_cap;
            if (!src) src = s_fb[s_front];
            lv_draw_buf_init(&fb, W, H, LV_COLOR_FORMAT_RGB565, W * 2, src, W * H * 2);
            s_con_snap = &fb;
            s_con_snap_fb = true;
        } else {
            s_con_snap = lv_snapshot_take(lv_screen_active(), LV_COLOR_FORMAT_RGB565);
        }
        if (!s_con_snap) strcpy(s_con_reply, "SNAP fail\n");
    } else if (cmd && !strcmp(cmd, "wake")) {    // as if someone said the wake word: the server greets back
        Application::GetInstance().Schedule([]() { Application::GetInstance().WakeWordInvoke("Hey,Willow"); });
        strcpy(s_con_reply, "OK\n");
    } else if (cmd && !strcmp(cmd, "lcd")) {     // "lcd" or "lcd reset": send the panel its setup again
        snprintf(s_con_reply, sizeof s_con_reply, "LCD %d\n", board_lcd_reinit(a1 && !strcmp(a1, "reset")));
    } else if (cmd && !strcmp(cmd, "pmic")) {    // the AXP2101: USB / system / battery-socket voltages, charger state
        uint8_t adc = 0, st0 = 0, st1 = 0, r[6] = {};
        board_i2c_read_reg(0x34, 0x30, &adc, 1);
        uint8_t w[2] = {0x30, static_cast<uint8_t>(adc | 0x0D)};   // measure VBAT, VBUS and VSYS
        board_i2c_write(0x34, w, 2);
        vTaskDelay(pdMS_TO_TICKS(20));
        board_i2c_read_reg(0x34, 0x00, &st0, 1);
        board_i2c_read_reg(0x34, 0x01, &st1, 1);
        board_i2c_read_reg(0x34, 0x34, r, 2);
        board_i2c_read_reg(0x34, 0x38, r + 2, 4);
        static const char* const CHG[] = {"trickle", "pre-charge", "constant current", "constant voltage", "done", "not charging", "?", "?"};
        snprintf(s_con_reply, sizeof s_con_reply, "PMIC usb %d mV, system %d mV, battery socket %d mV; status %02X/%02X: "
                 "battery %s, charger %s\n", ((r[2] & 0x3F) << 8) | r[3], ((r[4] & 0x3F) << 8) | r[5], ((r[0] & 0x1F) << 8) | r[1],
                 st0, st1, (st0 & 0x08) ? "detected" : "none", CHG[st1 & 0x07]);
    } else if (cmd && !strcmp(cmd, "i2c")) {
        char* p = s_con_reply;
        size_t left = sizeof s_con_reply;
        int n = snprintf(p, left, "I2C");
        p += n; left -= n;
        int found = 0;
        for (uint8_t a = 0x08; a < 0x78 && left > 6; a++) {
            if (!board_i2c_probe(a)) continue;
            n = snprintf(p, left, " 0x%02X", a);
            if (n > 0 && static_cast<size_t>(n) < left) { p += n; left -= n; }
            found++;
        }
        snprintf(p, left, found ? "\n" : " none\n");
    } else if (cmd && !strcmp(cmd, "vib")) {
        int ms = a1 ? atoi(a1) : 60;
        if (ms < 0) ms = 0;
        if (ms > 250) ms = 250;   // keep devcon test pulses short/quiet
        hal_vibrate(static_cast<uint16_t>(ms));
        bool exp = board_motor_is_v10();
        uint32_t usj = REG_READ(USB_SERIAL_JTAG_CONF0_REG);
        uint32_t mux = REG_READ(IO_MUX_GPIO19_REG);
        uint32_t en = REG_READ(GPIO_ENABLE_REG);
        uint32_t out = REG_READ(GPIO_OUT_REG);
        int rb = board_motor_readback();
        snprintf(s_con_reply, sizeof s_con_reply,
                 "VIB ms=%d pca=%d usj=%lu pad=%d mux=%lu en19=%d out19=%d rb19=%d\n",
                 ms, exp ? 1 : 0, (unsigned long)usj, (int)((usj & USB_SERIAL_JTAG_USB_PAD_ENABLE) != 0),
                 (unsigned long)((mux >> MCU_SEL_S) & MCU_SEL_V),
                 (int)((en >> 19) & 1), (int)((out >> 19) & 1), rb);
    } else if (cmd && !strcmp(cmd, "mem")) {
        snprintf(s_con_reply, sizeof s_con_reply, "MEM internal %u KB free (min %u KB, largest %u KB), PSRAM %u KB free\n",
                 static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_INTERNAL) / 1024),
                 static_cast<unsigned>(heap_caps_get_minimum_free_size(MALLOC_CAP_INTERNAL) / 1024),
                 static_cast<unsigned>(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL) / 1024),
                 static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_SPIRAM) / 1024));
    } else {
        strcpy(s_con_reply, "ERR commands: show N [anim] | time N | g N | tap X Y | hold X Y | tap2 GAP | health | ringtest | touchlog 0|1 | cpu | snap | wake | mem | pmic | lcd | i2c | vib MS\n");
    }
    xSemaphoreGive(s_con_done);
}

// devcon "cpu": every task's use of its core over 3 s (interrupts count against the task they interrupted)
static void cpu_report() {
    const int cap = 64;
    auto* a = static_cast<TaskStatus_t*>(heap_caps_malloc(sizeof(TaskStatus_t) * cap * 2, MALLOC_CAP_SPIRAM));
    if (!a) { say("CPU no memory\n"); return; }
    TaskStatus_t* b = a + cap;
    configRUN_TIME_COUNTER_TYPE t0, t1;
    int na = uxTaskGetSystemState(a, cap, &t0);
    vTaskDelay(pdMS_TO_TICKS(3000));
    int nb = uxTaskGetSystemState(b, cap, &t1);
    uint32_t total = t1 - t0;
    char line[80];
    for (int j = 0; j < nb; j++) {
        uint32_t run = b[j].ulRunTimeCounter;
        for (int i = 0; i < na; i++) if (a[i].xHandle == b[j].xHandle) { run -= a[i].ulRunTimeCounter; break; }
        unsigned pct = total ? static_cast<unsigned>(run * 1000ULL / total) : 0;
        if (pct < 5) continue;   // under 0.5 %
        BaseType_t cid = xTaskGetCoreID(b[j].xHandle);
        int core = cid == tskNO_AFFINITY ? -1 : static_cast<int>(cid);
        snprintf(line, sizeof line, "CPU %-16s core %2d prio %2u %3u.%u %%\n", b[j].pcTaskName, core,
                 static_cast<unsigned>(b[j].uxCurrentPriority), pct / 10, pct % 10);
        say(line);
    }
    heap_caps_free(a);
    say("CPU end\n");
}

static void con_task(void*) {
    int n = 0;
    for (;;) {
        uint8_t c;
        if (uart_read_bytes(CON_PORT, &c, 1, portMAX_DELAY) != 1) continue;
        if (c != '\r' && c != '\n') {
            if (n < static_cast<int>(sizeof s_con_cmd) - 1) s_con_cmd[n++] = static_cast<char>(c);
            continue;
        }
        if (!n) continue;
        s_con_cmd[n] = 0;
        n = 0;
        if (!strcmp(s_con_cmd, "cpu")) {   // each task's share of one core over 3 s (runs here: it waits)
            cpu_report();
            continue;
        }
        if (!strcmp(s_con_cmd, "tasks")) { // every task's stack: internal RAM or PSRAM, and the least it has had free
            const int cap = 64;
            auto* a = static_cast<TaskStatus_t*>(heap_caps_malloc(sizeof(TaskStatus_t) * cap, MALLOC_CAP_SPIRAM));
            int na = a ? uxTaskGetSystemState(a, cap, nullptr) : 0;
            char line[96];
            for (int i = 0; i < na; i++) {
                snprintf(line, sizeof line, "TASK %-16s prio %2u stack %s, least free %u bytes\n", a[i].pcTaskName,
                         static_cast<unsigned>(a[i].uxCurrentPriority),
                         esp_ptr_external_ram(a[i].pxStackBase) ? "PSRAM   " : "internal",
                         static_cast<unsigned>(a[i].usStackHighWaterMark));
                say(line);
            }
            if (a) heap_caps_free(a);
            snprintf(line, sizeof line, "TASK end; internal free %u, largest block %u\n",
                     static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_INTERNAL)),
                     static_cast<unsigned>(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL)));
            say(line);
            continue;
        }
        if (!strncmp(s_con_cmd, "snap", 4)) vTaskDelay(pdMS_TO_TICKS(150));   // let pending redraws land
        lvgl_port_lock(0);
        lv_async_call(con_exec, nullptr);
        lvgl_port_unlock();
        xSemaphoreTake(s_con_done, portMAX_DELAY);
        if (s_con_timing) {                // "time": wait for the slide to finish, then report it
            s_con_timing = false;
            for (int i = 0; i < 200 && s_sl_busy; i++) vTaskDelay(pdMS_TO_TICKS(10));
            int total = static_cast<int>((esp_timer_get_time() - s_con_t0) / 1000);
            if (s_slide_frames)
                snprintf(s_con_reply, sizeof s_con_reply, "PERF slide %d frames in %d ms = %.1f fps (scan-out); "
                         "page drawn in %d ms, %d ms from command to end\n", s_slide_frames, s_slide_ms,
                         s_slide_frames * 1000.0 / (s_slide_ms ? s_slide_ms : 1), s_slide_prep_ms, total);
            else
                snprintf(s_con_reply, sizeof s_con_reply, "PERF no slide (screen built in %d ms)\n", total);
        }
        if (s_con_snap) {                  // send the screenshot from here, not the LVGL task
            lv_draw_buf_t* b = s_con_snap;
            s_con_snap = nullptr;
            esp_log_level_t prev_level = esp_log_level_get("*");
            esp_log_level_set("*", ESP_LOG_NONE);
            char hdr[32];
            snprintf(hdr, sizeof hdr, "SNAP %d %d\n", static_cast<int>(b->header.w), static_cast<int>(b->header.h));
            say(hdr);
            for (uint32_t y = 0; y < b->header.h; y++)
                uart_write_bytes(CON_PORT, reinterpret_cast<const char*>(b->data) + y * b->header.stride, b->header.w * 2);
            say("\nEND\n");
            uart_wait_tx_done(CON_PORT, pdMS_TO_TICKS(1000));
            esp_log_level_set("*", prev_level);
            if (!s_con_snap_fb) {
                lvgl_port_lock(0);
                lv_draw_buf_destroy(b);
                lvgl_port_unlock();
            }
            s_con_snap_fb = false;
        }
        if (s_con_reply[0]) say(s_con_reply);
    }
}

static void con_start() {
    if (!uart_is_driver_installed(CON_PORT) && uart_driver_install(CON_PORT, 512, 0, 0, nullptr, 0) != ESP_OK) return;
    s_con_done = xSemaphoreCreateBinary();
    xTaskCreatePinnedToCoreWithCaps(con_task, "devcon", 3072, nullptr, 2, nullptr, 0, MALLOC_CAP_SPIRAM);   // internal RAM is scarce
}
#else
static void con_start() {}
#endif

// Pin LVGL's software draw threads strictly to Core 1 so they NEVER contend with Core 0's RGB LCD bounce-buffer ISR.
static void nx_lv_thread_trampoline(void* arg) {
    lv_thread_t* th = static_cast<lv_thread_t*>(arg);
    if (th && th->pvStartRoutine) th->pvStartRoutine(th->pTaskArg);
    vTaskDelete(nullptr);
}
extern "C" lv_result_t __wrap_lv_thread_init(lv_thread_t* pxThread, const char* const name,
                                              lv_thread_prio_t xSchedPriority,
                                              void (*pvStartRoutine)(void*), size_t usStackSize,
                                              void* xAttr) {
    pxThread->pTaskArg = xAttr;
    pxThread->pvStartRoutine = pvStartRoutine;
    // swdraw uses the Xtensa FPU: its stack MUST be in internal RAM or vPortYieldFromInt
    // crashes on get_cpsa_from_tcb (EXCVADDR 0xffffffd0) when preempted. Keep >= 4608 B headroom.
    size_t stack_bytes = (name && strcmp(name, "swdraw") == 0 && usStackSize > 4608) ? 4608 : usStackSize;
    BaseType_t ok = xTaskCreatePinnedToCore(
        nx_lv_thread_trampoline, name,
        static_cast<configSTACK_DEPTH_TYPE>(stack_bytes / sizeof(StackType_t)),
        pxThread, tskIDLE_PRIORITY + xSchedPriority, &pxThread->xTaskHandle, 1);
    return ok == pdPASS ? LV_RESULT_OK : LV_RESULT_INVALID;
}

/* ---------------------------------------------------------------- Display */
NoctisDisplay::NoctisDisplay(esp_lcd_panel_handle_t panel) {
    width_ = W;
    height_ = H;
    s_panel = panel;
    // our two frame buffers (the panel runs without its own, see fill_rows): 64-byte aligned for the DMA engine
    for (int i = 0; i < 2; i++) {
        s_fb[i] = static_cast<uint16_t*>(heap_caps_aligned_calloc(64, 1, W * H * 2, MALLOC_CAP_SPIRAM));
        assert(s_fb[i]);
        write_back(i);
    }
    s_switched = xSemaphoreCreateBinary();
    s_front = 0;
    s_scan = 0;
    esp_lcd_rgb_panel_event_callbacks_t cbs = {};
    cbs.on_bounce_empty = fill_rows;
    cbs.on_frame_buf_complete = frame_start;
    ESP_ERROR_CHECK(esp_lcd_rgb_panel_register_event_callbacks(panel, &cbs, nullptr));

    lv_init();
#if CONFIG_LV_USE_BUILTIN_MALLOC
    // one more pool for the font caches. PSRAM is shared with the assistant (the English
    // wake-word model needs megabytes), so the big buffers live outside LVGL's pool.
    void* pool = heap_caps_malloc(LV_MEM_SIZE, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    if (pool && !lv_mem_add_pool(pool, LV_MEM_SIZE)) heap_caps_free(pool);
#endif

    lvgl_port_cfg_t port_cfg = ESP_LVGL_PORT_INIT_CONFIG();
    // under everything audio: the Opus codec (2) and the wake word's encoder (2) starved behind the voice screen's
    // drawing (92 % of core 1) - 6.5 s from "Hey Willow" to listening, and dropped microphone frames the server then
    // misheard. The drawing threads are at 1 too (CONFIG_LV_DRAW_THREAD_PRIO); the screen gets what audio leaves.
    port_cfg.task_priority = 1;
    port_cfg.task_stack = 7 * 1024;       // measured peak ~5.6 KB with slides/cmp/tiny_ttf (keeps ~1.5 KB headroom)
    port_cfg.task_affinity = 1;
    port_cfg.task_max_sleep_ms = 16;
    lvgl_port_init(&port_cfg);

    lvgl_port_lock(0);
    // NOCTIS merge: read elapsed time directly. A delayed timer-service
    // callback must never stop LVGL time or replay seconds of missed ticks.
    // Preserve the current time origin for timers created by lv_init().
    static const int64_t origin_us = esp_timer_get_time() - 1000LL * lv_tick_get();
    lvgl_port_stop();  // retires the port's periodic tick and disables handlers
    lv_tick_set_cb([]() -> uint32_t {
        return static_cast<uint32_t>((esp_timer_get_time() - origin_us) / 1000);
    });
    lv_timer_enable(true);
    disp_ = lv_display_create(W, H);
    lv_display_set_color_format(disp_, LV_COLOR_FORMAT_RGB565);
    lv_display_set_buffers(disp_, s_fb[0], s_fb[1], W * H * 2, LV_DISPLAY_RENDER_MODE_DIRECT);
    // NOCTIS merge: scan-out owns buffer zero from reset. LVGL must draw
    // its first frame in the other buffer, just like every later frame.
    hand_back();
    lv_obj_set_style_bg_color(lv_display_get_screen_active(disp_), lv_color_black(), 0);
    lv_display_set_flush_cb(disp_, flush_cb);
    /* Match refr_timer to 16 ms so LVGL never busy-spins against VSync/Wi-Fi/audio and paces frames evenly. */
    if (disp_->refr_timer) {
        lv_timer_set_period(disp_->refr_timer, 16);
        lv_timer_set_cb(disp_->refr_timer, guarded_refresh);
    }
    lv_display_add_event_cb(disp_, wake_lvgl, LV_EVENT_INVALIDATE_AREA, nullptr);
    lv_display_add_event_cb(disp_, wake_lvgl, LV_EVENT_REFR_REQUEST, nullptr);
    lv_display_add_event_cb(disp_, perf_refr_start, LV_EVENT_REFR_START, nullptr);
    lv_display_add_event_cb(disp_, perf_render_start, LV_EVENT_RENDER_START, nullptr);
    lv_display_add_event_cb(disp_, perf_render_ready, LV_EVENT_RENDER_READY, nullptr);
    lv_display_add_event_cb(disp_, perf_refr_ready, LV_EVENT_REFR_READY, nullptr);
    lv_timer_create(perf_log, 5000, nullptr);   // PERF/MEM lines in the serial log while drawing
    // slides need no buffers of their own: the new page is drawn into the hidden frame buffer
    s_sl_timer = lv_timer_create(slide_tick, 4, nullptr);
    lv_timer_pause(s_sl_timer);
    ui_slide_hook = slide;
    ESP_LOGI(TAG, "PSRAM free after display: %u KB", static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_SPIRAM) / 1024));
    lvgl_port_unlock();
}

void NoctisDisplay::SetupUI() {
    Display::SetupUI();
    {
        DisplayLockGuard lock(this);
        noctis_start();
        // NOCTIS merge: constructing the UI holds the LVGL lock. Begin
        // monitoring interactive frames once the UI actually exists.
        lv_timer_create(freeze_watch, 20, nullptr);
        s_ui_ready = true;
        lv_obj_invalidate(lv_screen_active());
        lv_timer_resume(disp_->refr_timer);
        lv_timer_ready(disp_->refr_timer);
        lv_timer_create(state_timer, 80, &Application::GetInstance());
    }
    con_start();
    ESP_LOGI(TAG, "internal RAM free %u KB (largest block %u KB)",
             static_cast<unsigned>(heap_caps_get_free_size(MALLOC_CAP_INTERNAL) / 1024),
             static_cast<unsigned>(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL) / 1024));
}

/* ---------------------------------------------------------------- touch */
// LVGL reads its input between frames, and a frame (or a slide's setup) can take 60-130 ms here: a quick second tap
// of a double tap fell inside one and was never seen. So a small task reads the touch panel every 10 ms and queues
// every press and release; LVGL replays them in order (continue_reading), however late it gets to them.
struct TouchEv { bool down; uint16_t x, y; uint32_t release_us; };
static esp_lcd_touch_handle_t s_tp;
static QueueHandle_t s_touch_q;
static volatile uint32_t s_touch_now;     // the latest reading: bit 31 down, x << 16, y

// NOCTIS merge: feed workers must not ask LVGL for activity under a
// network lock. Publish only a timestamp, including queued releases.
static uint32_t s_touch_ms;
extern "C" bool noctis_recent_touch(void) {
    uint32_t last = __atomic_load_n(&s_touch_ms, __ATOMIC_RELAXED);
    return last && static_cast<uint32_t>(esp_timer_get_time() / 1000) - last < 900u;
}

static void touch_task(void*) {
    bool was = false;
    int miss_cnt = 0;
    uint16_t x = 0, y = 0;
    for (;;) {
        vTaskDelay(pdMS_TO_TICKS(10));
        bool down, synthetic = false;
        if (s_vt_t0 >= 0) {               // devcon "tap2" / "tap" (gap -1: one tap)
            synthetic = true;
            int ms = static_cast<int>((esp_timer_get_time() - s_vt_t0) / 1000);
            down = ms < s_vt_duration || (s_vt_gap >= 0 && ms >= s_vt_gap && ms < s_vt_gap + 80);
            x = static_cast<uint16_t>(s_vt_x);
            y = static_cast<uint16_t>(s_vt_y);
            if (ms > (s_vt_gap < 0 ? s_vt_duration : s_vt_gap + 80) + 220) s_vt_t0 = -1;
        } else {
            if (esp_lcd_touch_read_data(s_tp) != ESP_OK) continue;
            esp_lcd_touch_point_data_t pt[1] = {};
            uint8_t n = 0;
            if (esp_lcd_touch_get_data(s_tp, pt, &n, 1) != ESP_OK) continue;
            if (n > 0) {
                down = true;
                miss_cnt = 0;
                uint16_t nx = pt[0].x >= W ? W - 1 : pt[0].x;
                uint16_t ny = pt[0].y >= H ? H - 1 : pt[0].y;
                x = nx; y = ny;
            } else {
                // Debounce single-sample GT911 dropouts mid-drag so swipes/sliders never glitch or snap back.
                if (was && ++miss_cnt < 2) continue;
                down = false;
                miss_cnt = 0;
            }
        }
        if (down || was)
            __atomic_store_n(&s_touch_ms, static_cast<uint32_t>(esp_timer_get_time() / 1000), __ATOMIC_RELAXED);
        if (down != was || (synthetic && !was)) {
            if (down != was) {
                TouchEv e = {down, x, y, synthetic && !down ? static_cast<uint32_t>(esp_timer_get_time()) : 0u};
                if (xQueueSend(s_touch_q, &e, 0) != pdTRUE) {
                    s_dropped_edges = s_dropped_edges + 1;
                    TouchEv drop;
                    xQueueReceive(s_touch_q, &drop, 0);
                    xQueueSend(s_touch_q, &e, 0);
                }
                // Wake the normal input timer without injecting a second
                // read. The queue already contains the sampled edge.
                lvgl_port_task_wake(LVGL_PORT_EVENT_DISPLAY, nullptr);
                was = down;
            }
        }
        s_touch_now = (down ? 0x80000000u : 0u) | static_cast<uint32_t>(x) << 16 | y;
    }
}

static void touch_read(lv_indev_t*, lv_indev_data_t* d) {
    // NOCTIS merge: only queued edges change contact state. A newer
    // concurrent sample must not manufacture a second press/release.
    static TouchEv e{};
    TouchEv edge;
    if (xQueueReceive(s_touch_q, &edge, 0) == pdTRUE) {
        e = edge;
        s_release_us = e.release_us;
        d->state = e.down ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
        d->point.x = e.x;
        d->point.y = e.y;
        d->continue_reading = uxQueueMessagesWaiting(s_touch_q) > 0;
        return;
    }
    uint32_t v = s_touch_now;
    if (e.down && (v & 0x80000000u)) {
        e.x = (v >> 16) & 0x7FFF;
        e.y = v & 0xFFFF;
    }
    d->state = e.down ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
    d->point.x = e.x;
    d->point.y = e.y;
}

void NoctisDisplay::AddTouch(esp_lcd_touch_handle_t tp) {
    s_tp = tp;
    s_touch_q = xQueueCreate(16, sizeof(TouchEv));
    if (!s_touch_q) { ESP_LOGE(TAG, "touch_q alloc failed"); return; }
    lvgl_port_lock(0);
    lv_indev_t* in = lv_indev_create();
    lv_indev_set_type(in, LV_INDEV_TYPE_POINTER);
    lv_indev_set_read_cb(in, touch_read);
    lv_indev_set_display(in, disp_);
    lvgl_port_unlock();
    // stack in PSRAM (internal RAM is what Wi-Fi and TLS need); above the screen and the audio codec, on the screen's core
    xTaskCreatePinnedToCoreWithCaps(touch_task, "touch", 3072, nullptr, 5, nullptr, 1, MALLOC_CAP_SPIRAM);
}

bool NoctisDisplay::Lock(int timeout_ms) { return lvgl_port_lock(timeout_ms); }
void NoctisDisplay::Unlock() { lvgl_port_unlock(); }

void NoctisDisplay::ShowNotification(const char* notification, int duration_ms) {
    DisplayLockGuard lock(this);
    noctis_ai_text("note", notification ? notification : "");
}

void NoctisDisplay::ShowNotification(const std::string& notification, int duration_ms) {
    ShowNotification(notification.c_str(), duration_ms);
}

bool NoctisDisplay::SetEmotion(const char* emotion) {
    DisplayLockGuard lock(this);
    noctis_ai_emotion(emotion);
    return true;
}

void NoctisDisplay::SetChatMessage(const char* role, const char* content) {
    // the first system message is the firmware's version string: not for the face
    if (!ua_skipped_ && role && !strcmp(role, "system")) {
        ua_skipped_ = true;
        return;
    }
    DisplayLockGuard lock(this);
    noctis_ai_text(role, content);
}

void NoctisDisplay::ClearChatMessages() {
    DisplayLockGuard lock(this);
    noctis_ai_text("", "");
}
