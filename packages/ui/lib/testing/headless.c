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

static apply_fn on_apply;
static void *apply_ctx;
static measure_fn on_measure;
static void *measure_ctx;
static request_fn on_request;
static void *request_ctx;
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

CALLS_VEX static void request_frame(void *ctx) {
    (void)ctx;
    on_request(request_ctx);
}

static void release(void *ctx) {
    (void)ctx;
    vex_release(apply_ctx);
    vex_release(measure_ctx);
    vex_release(request_ctx);
    on_apply = NULL;
    on_measure = NULL;
    on_request = NULL;
    free(scratch);
    scratch = NULL;
    scratch_cap = 0;
}

static const vxui_backend headless = {VXUI_ABI, "headless", NULL, apply, measure_text, NULL, request_frame, release};

// Attaches the headless backend, whose calls go to the closures given, with
// the environment [env] and [locale].
void vxui_headless_attach(apply_fn apply_f, void *apply_c, measure_fn measure_f, void *measure_c,
                          request_fn request_f, void *request_c, vxui_environment env, const char *locale) {
    on_apply = apply_f;
    apply_ctx = apply_c;
    on_measure = measure_f;
    measure_ctx = measure_c;
    on_request = request_f;
    request_ctx = request_c;
    vxui_attach(&headless, &env, locale);
}

// Returns the name of the property [prop], or NULL when ops.def has no such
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
