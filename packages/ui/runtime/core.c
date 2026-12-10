// The entry points between hosts, backends and the core: attaching a backend,
// forwarding events and frames to the closures the core registered, the frame
// request flag and the commit.
#include "vxui.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Calls through the core's callbacks, whose functions are compiled with the
// caller's own copies of the structs, so the function sanitizer would report
// them.
#if defined(__clang__)
#define CALLS_CORE __attribute__((no_sanitize("function")))
#else
#define CALLS_CORE
#endif

static const vxui_backend noop = {VXUI_ABI, VXUI_TABLE_HASH, "none", NULL, NULL, NULL, NULL, NULL, NULL, NULL};

static const vxui_backend *backend = &noop;
static bool requested;
static bool in_frame;

// One address in each thread, which names the thread.
static _Thread_local char this_thread;
// The thread the core registered its frame handler on, or NULL before.
static char *_Atomic ui_thread;

static void (*sink)(void *ctx, vxui_event e, const char *text);
static void *sink_ctx;
static void (*on_frame)(void *ctx, double time);
static void *frame_ctx;
static void (*on_attach)(void *ctx, vxui_environment env, const char *locale);
static void *attach_ctx;
static void (*on_environment)(void *ctx, vxui_environment env, const char *locale);
static void *environment_ctx;
static void (*on_detach)(void *ctx);
static void *detach_ctx;
static void (*on_shutdown)(void *ctx);
static void *shutdown_ctx;
static void (*on_save)(void *ctx);
static void *save_ctx;
static void (*on_restore)(void *ctx, uint8_t *data, int64_t len);
static void *restore_ctx;
static int64_t (*on_cell_type)(void *ctx, int64_t list, int64_t section, int64_t item);
static void *cell_type_ctx;
static double (*on_bind)(void *ctx, int64_t list, int64_t cell, int64_t section, int64_t item, double width,
                         int64_t interrupted);
static void *bind_ctx;
static void (*on_unbind)(void *ctx, int64_t list, int64_t cell, int64_t interrupted);
static void *unbind_ctx;
static void (*on_screen)(void *ctx, int64_t id, vxui_screen_geometry g);
static void *screen_ctx;
// The call of the core into the backend in progress, a VXUI_GUARD_ value:
// the re-entry guard a list call checks.
static int guarded;
// The states the save handler kept, and the report of the last adoption.
static uint8_t *saved;
static size_t saved_len;
static char *report;

// An event queued during a frame, its text at [text] in the text arena.
typedef struct {
    vxui_event e;
    size_t text;
    size_t len;
    bool has_text;
} queued;

static queued *queue;
static size_t queue_len, queue_cap;

// A screen's geometry reported during a frame, delivered after it.
typedef struct {
    uint32_t id;
    vxui_screen_geometry g;
} queued_screen;

static queued_screen *screens;
static size_t screens_len, screens_cap;
static char *arena;
static size_t arena_len, arena_cap;
// Holds a NUL-terminated copy of the text being delivered.
static char *scratch;
static size_t scratch_cap;

static void fail(const char *message) {
    fprintf(stderr, "vxui: %s\n", message);
    abort();
}

static void *reserve(void *p, size_t *cap, size_t need, size_t item) {
    if (need <= *cap) return p;
    size_t n = *cap == 0 ? 16 : *cap;
    while (n < need) n *= 2;
    void *q = realloc(p, n * item);
    if (q == NULL) fail("out of memory");
    *cap = n;
    return q;
}

const vxui_backend *vxui_noop_backend(void) {
    return &noop;
}

const char *vxui_backend_name(void) {
    return backend->name != NULL ? backend->name : "";
}

static void release(void) {
    const vxui_backend *b = backend;
    backend = &noop;
    requested = false;
    if (b->release != NULL) b->release(b->ctx);
}

CALLS_CORE static void deliver(const vxui_event *e, const char *text, size_t len) {
    if (sink == NULL) return;
    const char *s = NULL;
    if (text != NULL) {
        scratch = reserve(scratch, &scratch_cap, len + 1, 1);
        memcpy(scratch, text, len);
        scratch[len] = '\0';
        s = scratch;
    }
    sink(sink_ctx, *e, s);
}

CALLS_CORE static void deliver_screen(uint32_t id, vxui_screen_geometry g) {
    if (on_screen != NULL) on_screen(screen_ctx, id, g);
}

// Delivers the screen geometries and then the events queued during a
// frame, each in order.
static void drain(void) {
    for (size_t i = 0; i < screens_len; i++) deliver_screen(screens[i].id, screens[i].g);
    screens_len = 0;
    for (size_t i = 0; i < queue_len; i++) {
        queued q = queue[i];
        deliver(&q.e, q.has_text ? arena + q.text : NULL, q.len);
    }
    queue_len = 0;
    arena_len = 0;
}

CALLS_CORE void vxui_attach(const vxui_backend *b, const vxui_environment *env, const char *locale) {
    if (!vxui_abi_compatible(b->abi, VXUI_ABI)) {
        fprintf(stderr, "vxui: backend '%s' has ABI version %u.%u, but the core needs %u.%u or a later minor\n",
                b->name != NULL ? b->name : "", (unsigned)(b->abi >> 16), (unsigned)(b->abi & 0xffffu),
                (unsigned)VXUI_ABI_MAJOR, (unsigned)VXUI_ABI_MINOR);
        abort();
    }
    if (b->table_hash != VXUI_TABLE_HASH) {
        fprintf(stderr,
                "vxui: backend '%s' was built from another op table (ABI %u.%u, table %016llx) than the core "
                "(ABI %u.%u, table %016llx); build the app again so both come from one Vex UI SDK\n",
                b->name != NULL ? b->name : "", (unsigned)(b->abi >> 16), (unsigned)(b->abi & 0xffffu),
                (unsigned long long)b->table_hash, (unsigned)VXUI_ABI_MAJOR, (unsigned)VXUI_ABI_MINOR,
                (unsigned long long)VXUI_TABLE_HASH);
        abort();
    }
    // The core has one window: a newer one takes it over from the one
    // attached, whose views go before the new ones are made.
    if (backend != &noop) vxui_detach();
    backend = b;
    requested = false;
    if (on_attach != NULL) {
        in_frame = true;
        on_attach(attach_ctx, *env, locale != NULL ? locale : "");
        in_frame = false;
    }
    drain();
}

CALLS_CORE void vxui_environment_changed(const vxui_environment *env, const char *locale) {
    if (on_environment != NULL) on_environment(environment_ctx, *env, locale != NULL ? locale : "");
}

void vxui_send_event(const vxui_event *e, const char *text, size_t len) {
    if (!in_frame) {
        deliver(e, text, len);
        return;
    }
    queue = reserve(queue, &queue_cap, queue_len + 1, sizeof *queue);
    queued q = {*e, arena_len, text != NULL ? len : 0, text != NULL};
    if (text != NULL) {
        arena = reserve(arena, &arena_cap, arena_len + len + 1, 1);
        memcpy(arena + arena_len, text, len);
        arena_len += len;
        arena[arena_len++] = '\0';
    }
    queue[queue_len++] = q;
}

void vxui_screen_changed(uint32_t id, const vxui_screen_geometry *g) {
    if (!in_frame) {
        deliver_screen(id, *g);
        return;
    }
    screens = reserve(screens, &screens_cap, screens_len + 1, sizeof *screens);
    screens[screens_len++] = (queued_screen){id, *g};
}

CALLS_CORE void vxui_frame(double time) {
    requested = false;
    if (on_frame != NULL) {
        in_frame = true;
        on_frame(frame_ctx, time);
        in_frame = false;
    }
    drain();
}

CALLS_CORE void vxui_detach(void) {
    if (backend == &noop) return;
    if (on_detach != NULL) on_detach(detach_ctx);
    release();
}

CALLS_CORE void vxui_shutdown(void) {
    if (on_shutdown != NULL) on_shutdown(shutdown_ctx);
    release();
}

CALLS_CORE uint8_t *vxui_save_state(size_t *len) {
    free(saved);
    saved = NULL;
    saved_len = 0;
    if (on_save != NULL) on_save(save_ctx);
    uint8_t *out = saved;
    *len = saved_len;
    saved = NULL;
    saved_len = 0;
    return out;
}

CALLS_CORE void vxui_restore_state(const uint8_t *data, size_t len) {
    if (on_restore != NULL && data != NULL) on_restore(restore_ctx, (uint8_t *)data, (int64_t)len);
}

const char *vxui_state_report(void) {
    return report != NULL ? report : "";
}

void vxui_keep_state(const uint8_t *data, int64_t len) {
    free(saved);
    saved = NULL;
    saved_len = 0;
    if (len <= 0) return;
    saved = malloc((size_t)len);
    if (saved == NULL) fail("out of memory");
    memcpy(saved, data, (size_t)len);
    saved_len = (size_t)len;
}

void vxui_keep_state_report(const char *json) {
    size_t n = strlen(json) + 1;
    free(report);
    report = malloc(n);
    if (report == NULL) fail("out of memory");
    memcpy(report, json, n);
}

// Lets the Vex runtime free a closure context the core passed to C; the
// compiled program defines it.
void vex_release(void *ctx);

// Stores [ctx] in [slot] and releases the context it replaces, unless it is
// the same one.
// A context is never stored in two slots, so releasing it here can't free
// one another slot still uses.
static void keep(void **slot, void *ctx) {
    void *old = *slot;
    *slot = ctx;
    if (old != NULL && old != ctx) vex_release(old);
}

void vxui_set_event_sink(void (*f)(void *ctx, vxui_event e, const char *text), void *ctx) {
    sink = f;
    keep(&sink_ctx, ctx);
}

void vxui_set_frame_handler(void (*f)(void *ctx, double time), void *ctx) {
    ui_thread = &this_thread;
    on_frame = f;
    keep(&frame_ctx, ctx);
}

void vxui_set_attach_handler(void (*f)(void *ctx, vxui_environment env, const char *locale), void *ctx) {
    on_attach = f;
    keep(&attach_ctx, ctx);
}

void vxui_set_environment_handler(void (*f)(void *ctx, vxui_environment env, const char *locale), void *ctx) {
    on_environment = f;
    keep(&environment_ctx, ctx);
}

void vxui_set_detach_handler(void (*f)(void *ctx), void *ctx) {
    on_detach = f;
    keep(&detach_ctx, ctx);
}

void vxui_set_shutdown_handler(void (*f)(void *ctx), void *ctx) {
    on_shutdown = f;
    keep(&shutdown_ctx, ctx);
}

void vxui_set_save_handler(void (*f)(void *ctx), void *ctx) {
    on_save = f;
    keep(&save_ctx, ctx);
}

void vxui_set_restore_handler(void (*f)(void *ctx, uint8_t *data, int64_t len), void *ctx) {
    on_restore = f;
    keep(&restore_ctx, ctx);
}

void vxui_set_list_handlers(int64_t (*type_f)(void *ctx, int64_t list, int64_t section, int64_t item), void *type_c,
                            double (*bind_f)(void *ctx, int64_t list, int64_t cell, int64_t section, int64_t item,
                                             double width, int64_t interrupted),
                            void *bind_c, void (*unbind_f)(void *ctx, int64_t list, int64_t cell, int64_t interrupted),
                            void *unbind_c) {
    on_cell_type = type_f;
    keep(&cell_type_ctx, type_c);
    on_bind = bind_f;
    keep(&bind_ctx, bind_c);
    on_unbind = unbind_f;
    keep(&unbind_ctx, unbind_c);
}

CALLS_CORE uint32_t vxui_list_cell_type(uint32_t list, int32_t section, int32_t item) {
    if (on_cell_type == NULL) return 0;
    return (uint32_t)on_cell_type(cell_type_ctx, list, section, item);
}

// Events that arrive during a bind wait for it, as during a frame; a bind
// the guard defers is done by the core after the interrupted call.
CALLS_CORE double vxui_list_bind(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width) {
    if (on_bind == NULL) return 0;
    bool was = in_frame;
    in_frame = true;
    double h = on_bind(bind_ctx, list, cell, section, item, width, guarded);
    in_frame = was;
    if (!in_frame) drain();
    return h;
}

CALLS_CORE void vxui_list_unbind(uint32_t list, uint32_t cell) {
    if (on_unbind == NULL) return;
    on_unbind(unbind_ctx, list, cell, guarded);
}

void vxui_set_screen_handler(void (*f)(void *ctx, int64_t id, vxui_screen_geometry g), void *ctx) {
    on_screen = f;
    keep(&screen_ctx, ctx);
}

void vxui_request_frame(void) {
    if (requested) return;
    requested = true;
    if (backend->request_frame != NULL) {
        int outer = guarded;
        guarded = VXUI_GUARD_REQUEST_FRAME;
        backend->request_frame(backend->ctx);
        guarded = outer;
    }
}

bool vxui_off_ui_thread(void) {
    char *ui = ui_thread;
    return ui != NULL && ui != &this_thread;
}

bool vxui_frame_requested(void) {
    return requested;
}

void vxui_commit(vxui_buffer *b) {
    if (vxui_buffer_count(b) > 0 && backend->apply != NULL) {
        bool was = in_frame;
        in_frame = true;
        int outer = guarded;
        guarded = VXUI_GUARD_APPLY;
        backend->apply(backend->ctx, vxui_buffer_data(b), (size_t)vxui_buffer_size(b));
        guarded = outer;
        in_frame = was;
    }
    vxui_buffer_reset(b);
    if (!in_frame) drain();
}

vxui_text_metrics vxui_measure_text(vxui_text_request r, const char *text, int64_t len, const uint8_t *spans,
                                    int64_t spans_len) {
    vxui_text_metrics none = {0, 0, 0, 0, 0};
    if (backend->measure_text == NULL) return none;
    r.spans = spans_len > 0 ? spans : NULL;
    r.spans_len = spans_len > 0 && spans_len <= UINT32_MAX ? (uint32_t)spans_len : 0;
    int outer = guarded;
    guarded = VXUI_GUARD_MEASURE_TEXT;
    vxui_text_metrics m = backend->measure_text(backend->ctx, &r, text, len < 0 ? 0 : (size_t)len);
    guarded = outer;
    return m;
}

vxui_size vxui_measure_control(uint16_t kind, const uint8_t *props, int64_t len, vxui_size proposal) {
    vxui_size none = {0, 0};
    if (backend->measure_control == NULL) return none;
    int outer = guarded;
    guarded = VXUI_GUARD_MEASURE_CONTROL;
    vxui_size s = backend->measure_control(backend->ctx, kind, props, len < 0 ? 0 : (size_t)len, proposal);
    guarded = outer;
    return s;
}

vxui_screen_geometry vxui_measure_screen(uint16_t kind, const uint8_t *props, int64_t len,
                                         vxui_screen_geometry container) {
    if (backend->measure_screen == NULL) return container;
    int outer = guarded;
    guarded = VXUI_GUARD_MEASURE_SCREEN;
    vxui_screen_geometry g = backend->measure_screen(backend->ctx, kind, props, len < 0 ? 0 : (size_t)len, &container);
    guarded = outer;
    return g;
}
