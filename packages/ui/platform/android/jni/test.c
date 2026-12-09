// The test host: when the app's library is a test library, its tests run in
// place of the program, on a thread of their own that drives the core,
// while the views stay on the main thread, reached through the main
// ALooper. Their output goes to logcat, ending with the exit status as a
// note for the run.
#include "vxui_android.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "../../../lib/testing/platform.h"

static const vxui_entry *core;
static void (*test_applied)(const uint8_t *buf, size_t len);
static vxui_backend checked_backend;
static vxui_environment environment;
static char locale[64];
static char *read_back, *opened_text;

static void checked_apply(void *ctx, const uint8_t *buf, size_t len) {
    vxui_android_backend()->apply(ctx, buf, len);
    if (test_applied != NULL) test_applied(buf, len);
}

// Copies the environment Kotlin wrote into the scratch buffer.
static void keep_environment(void) {
    const char *l = vxui_android_read_environment(&environment);
    snprintf(locale, sizeof locale, "%s", l);
}

static void attach_main(void *arg) {
    (void)arg;
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.test_attach);
    vxui_android_check("Native.testAttach");
    keep_environment();
}

static void test_attach(void (*applied)(const uint8_t *buf, size_t len)) {
    core->detach();
    test_applied = applied;
    checked_backend = *vxui_android_backend();
    checked_backend.apply = checked_apply;
    vxui_android_on_main(attach_main, NULL);
    core->attach(&checked_backend, &environment, locale);
    vxui_android_deliver_events();
}

typedef struct {
    jmethodID method;
    const char *name;
    uint32_t id;
    int64_t index;
    bool out;
} view_call;

static void view_main(void *arg) {
    view_call *c = arg;
    JNIEnv *env = vxui_android_env;
    c->out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, c->method, (jint)c->id, (jint)c->index);
    vxui_android_check(c->name);
}

// Calls the Kotlin method [method] for the live view [id] on the main
// thread, then delivers the events it sent.
static bool on_view(jmethodID method, const char *name, uint32_t id, int64_t index) {
    view_call c = {method, name, id, index, false};
    vxui_android_on_main(view_main, &c);
    vxui_android_deliver_events();
    return c.out;
}

static bool test_tap(uint32_t id) {
    return on_view(vxui_android_calls.test_tap, "Native.testTap", id, 0);
}

static bool test_tap_link(uint32_t id, int64_t index) {
    return on_view(vxui_android_calls.test_tap_link, "Native.testTapLink", id, index);
}

typedef struct {
    uint32_t id;
    const char *text;
    size_t len;
    bool out;
} text_input;

static void enter_text_main(void *arg) {
    text_input *c = arg;
    JNIEnv *env = vxui_android_env;
    jbyteArray bytes = (*env)->NewByteArray(env, (jsize)c->len);
    if (bytes == NULL) vxui_android_stop("out of memory for a test's text");
    (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)c->len, (const jbyte *)c->text);
    c->out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, vxui_android_calls.test_enter_text, (jint)c->id, bytes);
    vxui_android_check("Native.testEnterText");
    (*env)->DeleteLocalRef(env, bytes);
}

static bool test_enter_text(uint32_t id, const char *text, size_t len) {
    text_input c = {id, text, len, false};
    vxui_android_on_main(enter_text_main, &c);
    vxui_android_deliver_events();
    return c.out;
}

typedef struct {
    jmethodID method;
    const char *name;
    uint32_t id;
    double x, y;
    int phase;
    bool out;
} value_call;

static void change_value_main(void *arg) {
    value_call *c = arg;
    JNIEnv *env = vxui_android_env;
    c->out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, c->method, (jint)c->id, (jdouble)c->x, (jint)c->phase);
    vxui_android_check(c->name);
}

static bool test_change_value(uint32_t id, double value, uint8_t phase) {
    value_call c = {vxui_android_calls.test_change_value, "Native.testChangeValue", id, value, 0, phase, false};
    vxui_android_on_main(change_value_main, &c);
    vxui_android_deliver_events();
    return c.out;
}

static void scroll_main(void *arg) {
    value_call *c = arg;
    JNIEnv *env = vxui_android_env;
    c->out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, c->method, (jint)c->id, (jdouble)c->x, (jdouble)c->y);
    vxui_android_check(c->name);
}

static bool test_scroll(uint32_t id, double x, double y) {
    value_call c = {vxui_android_calls.test_scroll, "Native.testScroll", id, x, y, 0, false};
    vxui_android_on_main(scroll_main, &c);
    vxui_android_deliver_events();
    return c.out;
}

static bool test_focus(uint32_t id) {
    return on_view(vxui_android_calls.test_focus, "Native.testFocus", id, 0);
}

static bool test_submit(uint32_t id) {
    return on_view(vxui_android_calls.test_submit, "Native.testSubmit", id, 0);
}

static void keyboard_main(void *arg) {
    JNIEnv *env = vxui_android_env;
    (*env)->CallStaticVoidMethod(env, vxui_android_native, vxui_android_calls.test_environment, *(double *)arg);
    vxui_android_check("Native.testEnvironment");
    keep_environment();
}

// Reports a keyboard of [height] as the platform does: the keyboard event,
// then the environment.
static void test_show_keyboard(double height) {
    if (height == environment.keyboard) return;
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.kind = VXUI_EVENT_keyboard;
    e.phase = environment.keyboard == 0 ? VXUI_PHASE_began : height == 0 ? VXUI_PHASE_ended : VXUI_PHASE_changed;
    e.value = height;
    e.dx = 0.25;
    core->send_event(&e, NULL, 0);
    vxui_android_on_main(keyboard_main, &height);
    core->environment_changed(&environment, locale);
}

typedef struct {
    jmethodID method;
    const char *name;
    char **out;
} text_call;

static void text_main(void *arg) {
    text_call *c = arg;
    JNIEnv *env = vxui_android_env;
    jbyteArray bytes = (*env)->CallStaticObjectMethod(env, vxui_android_native, c->method);
    vxui_android_check(c->name);
    jsize n = (*env)->GetArrayLength(env, bytes);
    free(*c->out);
    *c->out = malloc((size_t)n + 1);
    if (*c->out == NULL) vxui_android_stop("out of memory for %s", c->name);
    (*env)->GetByteArrayRegion(env, bytes, 0, n, (jbyte *)*c->out);
    (*c->out)[n] = 0;
    (*env)->DeleteLocalRef(env, bytes);
}

static bool test_choose_menu(uint32_t id, int64_t index) {
    return on_view(vxui_android_calls.test_choose_menu, "Native.testChooseMenu", id, index);
}

static const char *test_read_back(void) {
    text_call c = {vxui_android_calls.test_read_back, "Native.testReadBack", &read_back};
    vxui_android_on_main(text_main, &c);
    vxui_android_deliver_events();
    return read_back;
}

static const char *test_opened_urls(void) {
    text_call c = {vxui_android_calls.test_opened_urls, "Native.testOpenedUrls", &opened_text};
    vxui_android_on_main(text_main, &c);
    return opened_text;
}

static void images_main(void *arg) {
    JNIEnv *env = vxui_android_env;
    *(int *)arg = (*env)->CallStaticIntMethod(env, vxui_android_native, vxui_android_calls.test_images_pending);
    vxui_android_check("Native.testImagesPending");
}

// Polls the main thread until the image reads and decodes started have
// landed, delivering the events they sent, for at most [seconds].
static bool test_wait_images(double seconds) {
    struct timespec start, now, pause = {0, 10 * 1000 * 1000};
    clock_gettime(CLOCK_MONOTONIC, &start);
    for (;;) {
        int pending = 0;
        vxui_android_on_main(images_main, &pending);
        vxui_android_deliver_events();
        if (pending == 0) return true;
        clock_gettime(CLOCK_MONOTONIC, &now);
        if ((double)(now.tv_sec - start.tv_sec) + (double)(now.tv_nsec - start.tv_nsec) / 1e9 >= seconds) return false;
        nanosleep(&pause, NULL);
    }
}

typedef struct {
    double x, y;
    int64_t out;
} pixel_call;

static void pixel_main(void *arg) {
    pixel_call *c = arg;
    JNIEnv *env = vxui_android_env;
    c->out = (uint32_t)(*env)->CallStaticIntMethod(env, vxui_android_native, vxui_android_calls.test_pixel, (jdouble)c->x,
                                                   (jdouble)c->y);
    vxui_android_check("Native.testPixel");
}

static int64_t test_pixel(double x, double y) {
    pixel_call c = {x, y, 0};
    vxui_android_on_main(pixel_main, &c);
    return c.out;
}

static void back_main(void *arg) {
    bool *out = arg;
    JNIEnv *env = vxui_android_env;
    *out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, vxui_android_calls.test_back);
    vxui_android_check("Native.testBack");
}

// Goes back as system back does, then delivers the events it sent.
static bool test_back(void) {
    bool out = false;
    vxui_android_on_main(back_main, &out);
    vxui_android_deliver_events();
    return out;
}

static void swipe_back_main(void *arg) {
    bool *io = arg;
    JNIEnv *env = vxui_android_env;
    *io = (*env)->CallStaticBooleanMethod(env, vxui_android_native, vxui_android_calls.test_swipe_back, (jboolean)*io);
    vxui_android_check("Native.testSwipeBack");
}

// Starts a back gesture, completed when [completes], then delivers the
// events it sent.
static bool test_swipe_back(bool completes) {
    bool io = completes;
    vxui_android_on_main(swipe_back_main, &io);
    vxui_android_deliver_events();
    return io;
}

typedef struct {
    uint32_t id;
    const char *name;
    const uint8_t *value;
    size_t len;
    bool out;
} emit_call;

static void emit_main(void *arg) {
    emit_call *c = arg;
    JNIEnv *env = vxui_android_env;
    jsize name_len = (jsize)strlen(c->name);
    jbyteArray name = (*env)->NewByteArray(env, name_len);
    jbyteArray value = (*env)->NewByteArray(env, (jsize)c->len);
    (*env)->SetByteArrayRegion(env, name, 0, name_len, (const jbyte *)c->name);
    (*env)->SetByteArrayRegion(env, value, 0, (jsize)c->len, (const jbyte *)c->value);
    c->out = (*env)->CallStaticBooleanMethod(env, vxui_android_native, vxui_android_calls.test_emit, (jint)c->id, name, value);
    vxui_android_check("Native.testEmit");
    (*env)->DeleteLocalRef(env, name);
    (*env)->DeleteLocalRef(env, value);
}

static bool test_emit(uint32_t id, const char *name, const uint8_t *value, size_t len) {
    emit_call c = {id, name, value, len, false};
    vxui_android_on_main(emit_main, &c);
    vxui_android_deliver_events();
    return c.out;
}

static const vxui_test_host test_host = {
    test_attach, test_tap,           test_enter_text, test_tap_link,    test_change_value, test_focus,
    test_submit, test_show_keyboard, test_scroll,     test_choose_menu, test_read_back,    test_opened_urls,
    test_wait_images, test_pixel,    test_back,       test_swipe_back,  test_emit};

static int argc_;
static char **argv_;

// Runs the tests and prints their status in the note the runner reads,
// which then stops the app. Exiting here would run the process's exit
// handlers under the runtime's threads.
static void *run(void *arg) {
    (void)arg;
    core->test_host(&test_host);
    int status = core->test_main(argc_, argv_);
    printf("\x1evxui {\"testExit\":%d}\n", status);
    fflush(stdout);
    return NULL;
}

void vxui_android_run_tests(int argc, char **argv) {
    static bool started;
    if (started) return;
    started = true;
    core = vxui_entry_get();
    argc_ = argc;
    argv_ = argv;
    // The tests' thread needs a stack as deep as a main thread's.
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 16u << 20);
    pthread_t tests;
    if (pthread_create(&tests, &attr, run, NULL) != 0) vxui_android_stop("no thread for the tests");
    pthread_attr_destroy(&attr);
}
