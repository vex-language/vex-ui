// The headless backend's vxui_backend: a shim that forwards each call to the
// Vex closures of package:ui/testing, so the headless backend goes through
// the same attach, apply and measuring calls as the platform ones.
#include "../../runtime/vxui.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void vex_release(void *ctx);

// Calls Vex closures, whose functions are compiled with Vex's own copies of
// the structs, so the function sanitizer would report them.
#if defined(__clang__)
#define CALLS_VEX __attribute__((no_sanitize("function")))
#else
#define CALLS_VEX
#endif

typedef void (*apply_fn)(void *ctx, const uint8_t *buf, int64_t len);
typedef vxui_text_metrics (*measure_fn)(void *ctx, vxui_text_request r, const char *text);
typedef void (*request_fn)(void *ctx);
typedef vxui_size (*control_fn)(void *ctx, int64_t kind, const uint8_t *props, int64_t len, vxui_size proposal);
typedef vxui_screen_geometry (*screen_fn)(void *ctx, int64_t kind, const uint8_t *props, int64_t len,
                                          vxui_screen_geometry container);

static apply_fn on_apply;
static void *apply_ctx;
static measure_fn on_measure;
static void *measure_ctx;
static request_fn on_request;
static void *request_ctx;
static control_fn on_control;
static void *control_ctx;
static screen_fn on_screen;
static void *screen_ctx;
// Holds a NUL-terminated copy of the text being measured.
static char *scratch;
static size_t scratch_cap;

CALLS_VEX static void apply(void *ctx, const uint8_t *buf, size_t len) {
    (void)ctx;
    on_apply(apply_ctx, buf, (int64_t)len);
}

CALLS_VEX static vxui_text_metrics measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len) {
    (void)ctx;
    if (len + 1 > scratch_cap) {
        size_t n = scratch_cap == 0 ? 64 : scratch_cap;
        while (n < len + 1) n *= 2;
        char *p = realloc(scratch, n);
        if (p == NULL) {
            fprintf(stderr, "vxui: out of memory\n");
            abort();
        }
        scratch = p;
        scratch_cap = n;
    }
    if (len > 0) memcpy(scratch, text, len);
    scratch[len] = '\0';
    return on_measure(measure_ctx, *r, scratch);
}

CALLS_VEX static vxui_size measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                           vxui_size proposal) {
    (void)ctx;
    return on_control(control_ctx, kind, props, (int64_t)len, proposal);
}

CALLS_VEX static vxui_screen_geometry measure_screen(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                                     const vxui_screen_geometry *container) {
    (void)ctx;
    return on_screen(screen_ctx, kind, props, (int64_t)len, *container);
}

CALLS_VEX static void request_frame(void *ctx) {
    (void)ctx;
    on_request(request_ctx);
}

static void release(void *ctx) {
    (void)ctx;
    vex_release(apply_ctx);
    vex_release(measure_ctx);
    vex_release(request_ctx);
    vex_release(control_ctx);
    vex_release(screen_ctx);
    on_apply = NULL;
    on_measure = NULL;
    on_request = NULL;
    on_control = NULL;
    on_screen = NULL;
    free(scratch);
    scratch = NULL;
    scratch_cap = 0;
}

static const vxui_backend headless = {VXUI_ABI, "headless", NULL,          apply, measure_text, measure_control,
                                      request_frame, release, measure_screen};

// Attaches the headless backend, whose calls go to the closures given, with
// the environment [env] and [locale].
void vxui_headless_attach(apply_fn apply_f, void *apply_c, measure_fn measure_f, void *measure_c,
                          request_fn request_f, void *request_c, control_fn control_f, void *control_c,
                          screen_fn screen_f, void *screen_c, vxui_environment env, const char *locale) {
    on_apply = apply_f;
    apply_ctx = apply_c;
    on_measure = measure_f;
    measure_ctx = measure_c;
    on_request = request_f;
    request_ctx = request_c;
    on_control = control_f;
    control_ctx = control_c;
    on_screen = screen_f;
    screen_ctx = screen_c;
    vxui_attach(&headless, &env, locale);
}

// Reports [env] and [locale] as a changed environment, as a platform backend
// does.
void vxui_headless_environment_changed(vxui_environment env, const char *locale) {
    vxui_environment_changed(&env, locale);
}

// Returns the name of the property [prop], or NULL when ops.inc has no such
// property.
const char *vxui_headless_prop_name(uint16_t prop) {
    const vxui_prop_info *info = vxui_prop_lookup(prop);
    return info != NULL ? info->name : NULL;
}

// Delivers [e] as a platform backend does, with [len] bytes of UTF-8 [text],
// or no text when [text] is NULL.
void vxui_headless_send_event(vxui_event e, const char *text, int64_t len) {
    vxui_send_event(&e, text, text != NULL && len > 0 ? (size_t)len : 0);
}

// Delivers the platform view event [e] as a platform backend does, with the
// tagged platform value in the [len] bytes at [p].
void vxui_headless_send_payload(vxui_event e, const uint8_t *p, int64_t len) {
    vxui_send_event(&e, (const char *)p, len > 0 ? (size_t)len : 0);
}

// Reports that the platform gave the screen [id] the geometry [g], as a
// platform backend does.
void vxui_headless_screen_changed(int64_t id, vxui_screen_geometry g) {
    vxui_screen_changed((uint32_t)id, &g);
}
