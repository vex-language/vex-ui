// The native half of the Android backend: patch buffers checked and kept in
// the buffer Kotlin applies, and measurements and frame requests forwarded
// to Kotlin.
#include "vxui_android.h"

#include <pthread.h>
#include <stdlib.h>
#include <string.h>

// Whether a record of an op, kind or property this backend doesn't know
// stops the program, as in debug builds; release builds skip it.
#ifdef VEX_DEBUG
#define STOP_ON_UNKNOWN 1
#else
#define STOP_ON_UNKNOWN 0
#endif

// The height of a screen's top app bar, in dp.
#define BAR_HEIGHT 64.0

// The bytes a text request takes at the start of the scratch buffer before
// its text, which its spans follow at the next multiple of 8.
#define TEXT_REQUEST 48

typedef struct {
    uint8_t *data;
    size_t capacity;
    size_t used;
    jobject buffer; // a global reference to the direct ByteBuffer over data
} area;

static area patch, scratch;
// Whether Kotlin is inside a native call that applies the patches after it
// returns.
static bool crossing;
// Whether the core asked for a frame that Kotlin hasn't been told about.
static bool frame_wanted;

bool vxui_android_debug(void) {
    return STOP_ON_UNKNOWN;
}

// Makes [a] hold at least [size] bytes, keeping its contents; returns
// whether it moved.
static bool reserve(area *a, size_t size) {
    if (size <= a->capacity && a->buffer != NULL) return false;
    size_t n = a->capacity == 0 ? 4096 : a->capacity;
    while (n < size) n *= 2;
    uint8_t *data = malloc(n);
    if (data == NULL) vxui_android_stop("out of memory for a %zu byte buffer", n);
    if (a->used > 0) memcpy(data, a->data, a->used);
    JNIEnv *env = vxui_android_env;
    jobject local = (*env)->NewDirectByteBuffer(env, data, (jlong)n);
    if (local == NULL) vxui_android_stop("no direct buffer of %zu bytes", n);
    jobject old = a->buffer;
    a->buffer = (*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    free(a->data);
    a->data = data;
    a->capacity = n;
    if (old != NULL) (*env)->DeleteGlobalRef(env, old);
    return true;
}

static void hand_buffers(void) {
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.set_buffers, patch.buffer,
                                 scratch.buffer);
    vxui_android_check("Native.setBuffers");
}

void vxui_android_buffers_init(void) {
    reserve(&patch, 64 * 1024);
    reserve(&scratch, 4096);
    hand_buffers();
}

uint8_t *vxui_android_scratch(size_t size) {
    if (reserve(&scratch, size)) hand_buffers();
    return scratch.data;
}

void vxui_android_begin(void) {
    patch.used = 0;
    crossing = true;
}

int32_t vxui_android_end(void) {
    crossing = false;
    return (int32_t)patch.used;
}

static void stop_at(const vxui_decoded *r, const char *message) {
    const char *op = vxui_op_name(r->op);
    vxui_android_stop("%s %u %u: %s", op != NULL ? op : "?", r->id, r->arg, message);
}

// Checks every record of the [len] bytes at [buf] with the shared decoder,
// so Kotlin reads only well-formed buffers, and appends them to the patch
// buffer. Outside a crossing, Kotlin applies them at once.
static void apply_now(const uint8_t *buf, size_t len) {
    vxui_decoder d;
    if (!vxui_decoder_init(&d, buf, len)) vxui_android_stop("malformed patch buffer: %s", d.error);
    vxui_decoded r;
    vxui_decode_status s;
    while ((s = vxui_decode_next(&d, &r)) != VXUI_DECODE_END) {
        if (s == VXUI_DECODE_ERROR) vxui_android_stop("malformed patch buffer: %s", d.error);
        if (s == VXUI_DECODE_UNKNOWN && STOP_ON_UNKNOWN) stop_at(&r, "unknown record");
    }
    // The bytes of the last crossing stay until the next commit.
    if (!crossing) patch.used = 0;
    if (reserve(&patch, patch.used + len)) hand_buffers();
    memcpy(patch.data + patch.used, buf, len);
    patch.used += len;
    if (!crossing) {
        JNIEnv *env = vxui_android_env;
        (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.apply, (jint)patch.used);
        vxui_android_check("Native.apply");
        patch.used = 0;
    }
}

static void put_f64(uint8_t *p, double v) {
    memcpy(p, &v, sizeof v);
}

static void put_i32(uint8_t *p, int32_t v) {
    memcpy(p, &v, sizeof v);
}

static double get_f64(const uint8_t *p) {
    double v;
    memcpy(&v, p, sizeof v);
    return v;
}

// Writes the request and the text into the scratch buffer and lets Kotlin
// measure them with a sizing text view, which writes the metrics back.
static vxui_text_metrics measure_text_now(const vxui_text_request *r, const char *text, size_t len) {
    size_t spans_at = TEXT_REQUEST + ((len + 7) & ~(size_t)7);
    uint32_t spans_len = r->spans != NULL ? r->spans_len : 0;
    uint8_t *p = vxui_android_scratch(spans_at + spans_len);
    put_f64(p, r->size);
    put_f64(p + 8, r->width);
    put_i32(p + 16, (int32_t)r->family);
    put_i32(p + 20, r->weight);
    put_i32(p + 24, r->italic);
    put_i32(p + 28, r->wraps);
    put_i32(p + 32, r->line_limit);
    put_i32(p + 36, r->design);
    put_i32(p + 40, (int32_t)spans_len);
    if (len > 0) memcpy(p + TEXT_REQUEST, text, len);
    if (spans_len > 0) memcpy(p + spans_at, r->spans, spans_len);
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.measure_text, (jint)len);
    vxui_android_check("Native.measureText");
    p = scratch.data;
    vxui_text_metrics m = {get_f64(p), get_f64(p + 8), get_f64(p + 16), get_f64(p + 24), (int32_t)get_f64(p + 32)};
    return m;
}

// Writes the description into the scratch buffer and lets Kotlin measure a
// sizing view of [kind], which writes the size back.
static vxui_size measure_control_now(uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal) {
    uint8_t *p = vxui_android_scratch(len < 16 ? 16 : len);
    if (len > 0) memcpy(p, props, len);
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.measure_control, (jint)kind, (jint)len,
                                 proposal.width, proposal.height);
    vxui_android_check("Native.measureControl");
    vxui_size s = {get_f64(scratch.data), get_f64(scratch.data + 8)};
    return s;
}

// Records that the core wants a frame. Actions run on Vex task stacks,
// where a call into Java looks like a stack overflow to the runtime, so
// the request reaches Kotlin later, from [vxui_android_flush].
static void request_frame(void *ctx) {
    (void)ctx;
    frame_wanted = true;
}

void vxui_android_flush(void) {
    if (!frame_wanted) return;
    frame_wanted = false;
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.request_frame);
    vxui_android_check("Native.requestFrame");
}

static void release_now(void *arg) {
    (void)arg;
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.release);
    vxui_android_check("Native.release");
}

// The calls the core makes, each run on the main thread, where Kotlin and
// the views are; the view tests make them from a thread of their own.

typedef struct {
    const uint8_t *buf;
    size_t len;
} apply_call;

static void apply_main(void *arg) {
    apply_call *c = arg;
    apply_now(c->buf, c->len);
}

static void apply(void *ctx, const uint8_t *buf, size_t len) {
    (void)ctx;
    apply_call c = {buf, len};
    vxui_android_on_main(apply_main, &c);
}

typedef struct {
    const vxui_text_request *r;
    const char *text;
    size_t len;
    vxui_text_metrics out;
} text_call;

static void measure_text_main(void *arg) {
    text_call *c = arg;
    c->out = measure_text_now(c->r, c->text, c->len);
}

static vxui_text_metrics measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len) {
    (void)ctx;
    text_call c = {r, text, len, {0, 0, 0, 0, 0}};
    vxui_android_on_main(measure_text_main, &c);
    return c.out;
}

typedef struct {
    uint16_t kind;
    const uint8_t *props;
    size_t len;
    vxui_size proposal, out;
} control_call;

static void measure_control_main(void *arg) {
    control_call *c = arg;
    c->out = measure_control_now(c->kind, c->props, c->len, c->proposal);
}

static vxui_size measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal) {
    (void)ctx;
    control_call c = {kind, props, len, proposal, {0, 0}};
    vxui_android_on_main(measure_control_main, &c);
    return c.out;
}

static void release(void *ctx) {
    (void)ctx;
    vxui_android_on_main(release_now, NULL);
}

// The last geometry measure_screen answered for a screen with its bar and
// for one without, which the screen's first report needn't repeat. The
// tests measure on their own thread while the views lay out on the main one.
static vxui_screen_geometry measured[2];
static bool measured_set[2];
static pthread_mutex_t measured_lock = PTHREAD_MUTEX_INITIALIZER;

bool vxui_android_measured(bool hidden, const vxui_screen_geometry *g) {
    pthread_mutex_lock(&measured_lock);
    const vxui_screen_geometry *m = &measured[hidden];
    bool same = measured_set[hidden] && m->width == g->width && m->height == g->height && m->safe_top == g->safe_top &&
                m->safe_left == g->safe_left && m->safe_bottom == g->safe_bottom && m->safe_right == g->safe_right;
    pthread_mutex_unlock(&measured_lock);
    return same;
}

// Returns the geometry a VexScreen gives itself inside [container]: its
// top app bar, unless hidden, below the container's top inset. Computed
// here with no call into Kotlin; VexScreen reports the same from its layout.
static vxui_screen_geometry measure_screen(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                           const vxui_screen_geometry *container) {
    (void)ctx;
    vxui_screen_geometry g = *container;
    if (kind != VXUI_KIND_screen) return g;
    bool hidden = false;
    vxui_decoder d;
    if (len > 0 && vxui_decoder_init(&d, props, len)) {
        vxui_decoded r;
        vxui_decode_status s;
        while ((s = vxui_decode_next(&d, &r)) != VXUI_DECODE_END && s != VXUI_DECODE_ERROR) {
            if (s == VXUI_DECODE_RECORD && r.op == VXUI_OP_set && r.arg == VXUI_PROP_barHidden) hidden = r.as.b;
        }
    }
    if (!hidden) g.safe_top += BAR_HEIGHT;
    pthread_mutex_lock(&measured_lock);
    measured[hidden] = g;
    measured_set[hidden] = true;
    pthread_mutex_unlock(&measured_lock);
    return g;
}

static vxui_backend backend = {VXUI_ABI, VXUI_TABLE_HASH, "android",     NULL, apply, measure_text, measure_control,
                               request_frame, release, measure_screen};

void vxui_android_set_table_hash(uint64_t hash) {
    backend.table_hash = hash;
}

const vxui_backend *vxui_android_backend(void) {
    return &backend;
}
