// Tests of the entry points: attaching, the event sink, frame requests, commits and detaching.
#include "../vxui.h"
#include "check.h"

#include <string.h>

// What the test backend and the core's handlers saw.
static struct {
    int applies, requests, releases, frames, attaches, environments, detaches, shutdowns, events;
    // The releases of either backend when the core was last told of a detach.
    int releases_at_detach;
    size_t applied_len;
    uint32_t applied_count;
    double frame_time;
    char locale[16];
    char last_text[64];
    bool last_text_null;
    uint32_t event_ids[8];
    double width;
    bool send_during_frame;
} seen;

static vxui_buffer *frame_buffer;

static void apply(void *ctx, const uint8_t *buf, size_t len) {
    CHECK(ctx == &seen);
    seen.applies++;
    seen.applied_len = len;
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, buf, len));
    seen.applied_count = d.count;
}

static vxui_text_metrics measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len) {
    (void)ctx;
    (void)text;
    // Spans count as one more line, so tests see them arrive.
    int32_t lines = r->spans != NULL && r->spans_len > 0 ? 2 : 1;
    vxui_text_metrics m = {r->size * (double)len, r->size * lines, 0.8 * r->size, 0.8 * r->size, lines};
    return m;
}

static vxui_size measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size p) {
    (void)ctx;
    (void)props;
    vxui_size s = {p.width + kind, (double)len};
    return s;
}

static void request_frame(void *ctx) {
    (void)ctx;
    seen.requests++;
}

static void release(void *ctx) {
    (void)ctx;
    seen.releases++;
}

// The releases of the second backend of the takeover test.
static int other_releases;

static void release_other(void *ctx) {
    (void)ctx;
    other_releases++;
}

static void sink(void *ctx, vxui_event e, const char *text) {
    CHECK(ctx == &seen);
    if (seen.events < 8) seen.event_ids[seen.events] = e.id;
    seen.events++;
    seen.last_text_null = text == NULL;
    if (text != NULL) {
        strncpy(seen.last_text, text, sizeof seen.last_text - 1);
        seen.last_text[sizeof seen.last_text - 1] = '\0';
    }
}

static void on_frame(void *ctx, double time) {
    (void)ctx;
    seen.frames++;
    seen.frame_time = time;
    CHECK(!vxui_frame_requested());
    if (seen.send_during_frame) {
        vxui_event e = {.id = 77, .kind = VXUI_EVENT_tap};
        vxui_send_event(&e, "queued", 6);
        CHECK(seen.events == 2); // held until the frame ends
    }
    vxui_set_string(frame_buffer, 1, VXUI_PROP_text, "frame");
    vxui_commit(frame_buffer);
}

static void on_attach(void *ctx, vxui_environment env, const char *locale) {
    (void)ctx;
    seen.attaches++;
    seen.width = env.width;
    strncpy(seen.locale, locale, sizeof seen.locale - 1);
    vxui_create(frame_buffer, 1, VXUI_KIND_label);
    vxui_insert(frame_buffer, 1, 0, 0);
    vxui_commit(frame_buffer);
}

static void on_environment(void *ctx, vxui_environment env, const char *locale) {
    (void)ctx;
    (void)locale;
    seen.environments++;
    seen.width = env.width;
}

static void on_detach(void *ctx) {
    (void)ctx;
    seen.detaches++;
    seen.releases_at_detach = seen.releases + other_releases;
}

static void on_shutdown(void *ctx) {
    (void)ctx;
    seen.shutdowns++;
}

static vxui_backend test_backend(void) {
    vxui_backend b = {VXUI_ABI, VXUI_TABLE_HASH, "test", &seen, apply, measure_text, measure_control, request_frame, release, NULL};
    return b;
}

// Checks that the no-op backend is in use before an attach and drops everything.
static void test_noop_before_attach(void) {
    CHECK(strcmp(vxui_backend_name(), "none") == 0);
    CHECK(vxui_noop_backend()->abi == VXUI_ABI);
    CHECK(vxui_noop_backend()->table_hash == VXUI_TABLE_HASH);
    vxui_buffer *b = vxui_buffer_new();
    vxui_create(b, 1, VXUI_KIND_label);
    vxui_commit(b);
    CHECK(vxui_buffer_count(b) == 0);
    vxui_text_request r = {.size = 17};
    CHECK(vxui_measure_text(r, "abc", 3, NULL, 0).width == 0);
    vxui_request_frame();
    CHECK(vxui_frame_requested());
    vxui_frame(0.5); // no handler yet: only clears the request
    CHECK(!vxui_frame_requested());
    vxui_buffer_free(b);
}

// Checks the ABI rule: same major, backend minor at least the core's.
static void test_abi_compatible(void) {
    CHECK(vxui_abi_compatible(0x10000, 0x10000));
    CHECK(vxui_abi_compatible(0x10002, 0x10001));
    CHECK(!vxui_abi_compatible(0x10000, 0x10001));
    CHECK(!vxui_abi_compatible(0x20000, 0x10000));
    CHECK(!vxui_abi_compatible(0x10005, 0x20000));
    CHECK(vxui_abi_compatible(0x20000, 0x20000));
    CHECK(!vxui_abi_compatible(0x10004, VXUI_ABI));
}

// Attaches the test backend and runs frames, events and a detach through it.
static void test_attach_frames_events_detach(void) {
    frame_buffer = vxui_buffer_new();
    vxui_set_event_sink(sink, &seen);
    vxui_set_frame_handler(on_frame, &seen);
    vxui_set_attach_handler(on_attach, &seen);
    vxui_set_environment_handler(on_environment, &seen);
    vxui_set_detach_handler(on_detach, &seen);
    vxui_set_shutdown_handler(on_shutdown, &seen);
    CHECK(contexts_released == 0); // nothing was registered before

    vxui_backend b = test_backend();
    vxui_environment env = {.width = 390, .height = 844, .scale = 3};
    vxui_attach(&b, &env, "en-GB");
    CHECK(strcmp(vxui_backend_name(), "test") == 0);
    CHECK(seen.attaches == 1 && seen.width == 390 && strcmp(seen.locale, "en-GB") == 0);
    CHECK(seen.applies == 1 && seen.applied_count == 2);
    CHECK(vxui_buffer_count(frame_buffer) == 0);

    vxui_request_frame();
    vxui_request_frame();
    vxui_request_frame();
    CHECK(seen.requests == 1 && vxui_frame_requested());
    vxui_frame(1.25);
    CHECK(seen.frames == 1 && seen.frame_time == 1.25 && !vxui_frame_requested());
    CHECK(seen.applies == 2 && seen.applied_count == 1);
    vxui_request_frame();
    CHECK(seen.requests == 2);

    vxui_buffer *empty = vxui_buffer_new();
    vxui_commit(empty);
    CHECK(seen.applies == 2); // nothing to apply
    vxui_buffer_free(empty);

    vxui_event e = {.id = 5, .kind = VXUI_EVENT_textChange, .start = 2, .end = 2};
    vxui_send_event(&e, "hi there", 2); // the text is not NUL-terminated at its length
    CHECK(seen.events == 1 && strcmp(seen.last_text, "hi") == 0 && !seen.last_text_null);
    vxui_send_event(&e, NULL, 0);
    CHECK(seen.events == 2 && seen.last_text_null);

    seen.send_during_frame = true;
    vxui_frame(2);
    seen.send_during_frame = false;
    CHECK(seen.events == 3 && seen.event_ids[2] == 77 && strcmp(seen.last_text, "queued") == 0);

    vxui_text_request r = {.size = 10};
    CHECK(vxui_measure_text(r, "abcd", 4, NULL, 0).width == 40);
    const uint8_t none[4] = {0};
    CHECK(vxui_measure_text(r, "abcd", 4, none, 4).line_count == 2);
    CHECK(vxui_measure_text(r, "abcd", 4, none, 0).line_count == 1);
    vxui_size proposal = {100, -1};
    vxui_size s = vxui_measure_control(VXUI_KIND_button, NULL, 0, proposal);
    CHECK(s.width == 100 + VXUI_KIND_button && s.height == 0);

    env.width = 844;
    vxui_environment_changed(&env, "en-GB");
    CHECK(seen.environments == 1 && seen.width == 844);

    vxui_detach();
    CHECK(seen.detaches == 1 && seen.releases == 1);
    CHECK(seen.releases_at_detach == 0); // the core is told before the backend goes
    CHECK(strcmp(vxui_backend_name(), "none") == 0 && !vxui_frame_requested());
    vxui_request_frame();
    CHECK(seen.requests == 2);

    vxui_attach(&b, &env, "fr");
    CHECK(seen.attaches == 2 && strcmp(seen.locale, "fr") == 0);
    vxui_shutdown();
    CHECK(seen.shutdowns == 1 && seen.releases == 2);
    CHECK(strcmp(vxui_backend_name(), "none") == 0);
    vxui_buffer_free(frame_buffer);
}

static int first_frames, second_frames;

static void first_frame(void *ctx, double time) {
    (void)ctx;
    (void)time;
    first_frames++;
}

static void second_frame(void *ctx, double time) {
    (void)ctx;
    (void)time;
    second_frames++;
}

// Checks that registering a handler releases the context it replaces, once.
static void test_replacing_releases_previous(void) {
    int a, b;
    int before = contexts_released;
    vxui_set_frame_handler(first_frame, &a);
    CHECK(contexts_released == before + 1 && last_released == &seen);
    vxui_set_frame_handler(second_frame, &b);
    CHECK(contexts_released == before + 2 && last_released == &a);
    vxui_set_frame_handler(second_frame, &b); // the same context is kept, not released
    CHECK(contexts_released == before + 2);
    vxui_frame(3);
    CHECK(first_frames == 0 && second_frames == 1);

    vxui_set_event_sink(sink, &a);
    vxui_set_attach_handler(on_attach, &a);
    vxui_set_environment_handler(on_environment, &a);
    vxui_set_detach_handler(on_detach, &a);
    vxui_set_shutdown_handler(on_shutdown, &a);
    CHECK(contexts_released == before + 7 && last_released == &seen);
}

// Checks that a new backend takes over from the one attached, which the core
// detaches first, and that a detach with no backend attached does nothing.
static void test_takeover_and_stale_detach(void) {
    frame_buffer = vxui_buffer_new();
    vxui_set_frame_handler(on_frame, &seen);
    vxui_set_attach_handler(on_attach, &seen);
    vxui_set_detach_handler(on_detach, &seen);
    memset(&seen, 0, sizeof seen);
    vxui_backend a = test_backend();
    vxui_backend b = test_backend();
    b.name = "other";
    b.release = release_other;
    vxui_environment env = {.width = 390, .height = 844, .scale = 3};

    vxui_detach();
    CHECK(seen.detaches == 0 && seen.releases == 0);

    vxui_attach(&a, &env, "en");
    CHECK(seen.attaches == 1 && seen.applies == 1);
    env.width = 400;
    vxui_attach(&b, &env, "en");
    CHECK(strcmp(vxui_backend_name(), "other") == 0);
    CHECK(seen.detaches == 1 && seen.releases_at_detach == 0);
    CHECK(seen.releases == 1 && other_releases == 0);
    CHECK(seen.attaches == 2 && seen.width == 400 && seen.applies == 2);

    vxui_detach();
    CHECK(seen.detaches == 2 && seen.releases == 1 && other_releases == 1);
    vxui_detach(); // the old window's late detach
    CHECK(seen.detaches == 2 && seen.releases == 1 && other_releases == 1);
    CHECK(strcmp(vxui_backend_name(), "none") == 0);
    vxui_buffer_free(frame_buffer);
}

// What the screen handler saw.
static int screens_seen;
static uint32_t screen_id;
static double screen_top;
// Whether the frame handler reports a screen's geometry while it runs.
static bool screen_during_frame;

static void on_screen(void *ctx, int64_t id, vxui_screen_geometry g) {
    (void)ctx;
    screens_seen++;
    screen_id = (uint32_t)id;
    screen_top = g.safe_top;
}

static void screen_frame(void *ctx, double time) {
    (void)ctx;
    (void)time;
    if (screen_during_frame) {
        vxui_screen_geometry g = {.width = 390, .height = 844, .safe_top = 91};
        vxui_screen_changed(9, &g);
        CHECK(screens_seen == 1); // held until the frame ends
    }
}

static vxui_screen_geometry measure_screen(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                           const vxui_screen_geometry *container) {
    (void)ctx;
    (void)props;
    vxui_screen_geometry g = *container;
    g.safe_top += 44 + (double)len + kind;
    return g;
}

// Checks that screens are measured through the backend, or answer their
// container without one, and that a screen's geometry reported during a
// frame waits for it to end.
static void test_screens(void) {
    int ctx;
    vxui_screen_geometry container = {.width = 390, .height = 844, .safe_top = 47, .safe_bottom = 34};
    vxui_screen_geometry g = vxui_measure_screen(VXUI_KIND_screen, NULL, 0, container);
    CHECK(g.safe_top == 47 && g.safe_bottom == 34); // the no-op backend answers the container

    vxui_set_screen_handler(on_screen, &ctx);
    vxui_set_frame_handler(screen_frame, &ctx);
    vxui_set_attach_handler(on_attach, &ctx);
    frame_buffer = vxui_buffer_new();
    vxui_backend b = test_backend();
    b.measure_screen = measure_screen;
    vxui_environment env = {.width = 390, .height = 844, .scale = 3};
    vxui_attach(&b, &env, "en");
    g = vxui_measure_screen(VXUI_KIND_screen, NULL, 0, container);
    CHECK(g.safe_top == 47 + 44 + VXUI_KIND_screen && g.width == 390);

    vxui_screen_geometry now = {.width = 390, .height = 844, .safe_top = 143};
    vxui_screen_changed(7, &now);
    CHECK(screens_seen == 1 && screen_id == 7 && screen_top == 143);
    screen_during_frame = true;
    vxui_frame(1);
    screen_during_frame = false;
    CHECK(screens_seen == 2 && screen_id == 9 && screen_top == 91);
    vxui_shutdown();
    vxui_buffer_free(frame_buffer);
}

int main(void) {
    RUN(test_noop_before_attach);
    RUN(test_abi_compatible);
    RUN(test_attach_frames_events_detach);
    RUN(test_replacing_releases_previous);
    RUN(test_takeover_and_stale_detach);
    RUN(test_screens);
    return finish();
}
