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

static const vxui_backend noop = {VXUI_ABI, "none", NULL, NULL, NULL, NULL, NULL, NULL};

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

// Delivers the events queued during a frame, in order.
static void drain(void) {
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

void vxui_request_frame(void) {
    if (requested) return;
    requested = true;
    if (backend->request_frame != NULL) backend->request_frame(backend->ctx);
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
        backend->apply(backend->ctx, vxui_buffer_data(b), (size_t)vxui_buffer_size(b));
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
    return backend->measure_text(backend->ctx, &r, text, len < 0 ? 0 : (size_t)len);
}

vxui_size vxui_measure_control(uint16_t kind, const uint8_t *props, int64_t len, vxui_size proposal) {
    vxui_size none = {0, 0};
    if (backend->measure_control == NULL) return none;
    return backend->measure_control(backend->ctx, kind, props, len < 0 ? 0 : (size_t)len, proposal);
}
