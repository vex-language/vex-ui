// The native half of the Android host: registers the methods of
// org.vexlang.ui.Native when the app's library loads, starts the Vex
// program, and drives its loop from the main thread's ALooper, with a
// timerfd for its timers and its wake descriptor for work from other threads.

// For pipe2.
#define _GNU_SOURCE
#include "vxui_android.h"

#include <android/log.h>
#include <android/looper.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <unistd.h>

#define TAG "vex"

// The bytes of an environment in the scratch buffer: nine doubles, four
// bytes, the flags, the size of each text style as a double, then the
// locale's length and its UTF-8 bytes.
#define ENV_SIZES 80
#define ENV_LOCALE (ENV_SIZES + 8 * VXUI_TEXT_STYLES)
#define ENV_SIZE (ENV_LOCALE + 4)

JNIEnv *vxui_android_env;
jclass vxui_android_native;
vxui_android_methods vxui_android_calls;

// The build of the program the host drives.
static const vxui_entry *core;
static bool started;
static bool testing;
static int timer = -1;
static pthread_t main_thread;

// A call waiting for the main thread, and the pipe that wakes it for one.
static int call_pipe[2] = {-1, -1};
static pthread_mutex_t call_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t call_done = PTHREAD_COND_INITIALIZER;
static void (*call_fn)(void *);
static void *call_arg;

bool vxui_android_testing(void) {
    return testing;
}

void vxui_android_on_main(void (*fn)(void *arg), void *arg) {
    if (pthread_equal(pthread_self(), main_thread)) {
        fn(arg);
        return;
    }
    pthread_mutex_lock(&call_lock);
    while (call_fn != NULL) pthread_cond_wait(&call_done, &call_lock);
    call_fn = fn;
    call_arg = arg;
    char b = 0;
    if (write(call_pipe[1], &b, 1) != 1) vxui_android_stop("waking the main thread failed");
    while (call_fn != NULL) pthread_cond_wait(&call_done, &call_lock);
    pthread_mutex_unlock(&call_lock);
}

// Runs the call waiting for the main thread.
static int call_ready(int fd, int events, void *data) {
    (void)events;
    (void)data;
    char b;
    while (read(fd, &b, 1) > 0) {
    }
    pthread_mutex_lock(&call_lock);
    void (*fn)(void *) = call_fn;
    void *arg = call_arg;
    pthread_mutex_unlock(&call_lock);
    if (fn == NULL) return 1;
    fn(arg);
    pthread_mutex_lock(&call_lock);
    call_fn = NULL;
    pthread_cond_broadcast(&call_done);
    pthread_mutex_unlock(&call_lock);
    return 1;
}

_Noreturn void vxui_android_stop(const char *format, ...) {
    va_list args;
    va_start(args, format);
    __android_log_vprint(ANDROID_LOG_FATAL, TAG, format, args);
    va_end(args);
    abort();
}

void vxui_android_check(const char *what) {
    JNIEnv *env = vxui_android_env;
    if (!(*env)->ExceptionCheck(env)) return;
    (*env)->ExceptionDescribe(env);
    vxui_android_stop("%s threw", what);
}

// Runs the Vex tasks and timers that are ready and arms the timer for the
// next one, or disarms it when nothing is pending.
static void pump(void) {
    int64_t ms = core->poll();
    struct itimerspec t;
    memset(&t, 0, sizeof t);
    if (ms >= 0) {
        t.it_value.tv_sec = (time_t)(ms / 1000);
        // A zero time disarms the timer, so a task ready now waits 1 ns.
        t.it_value.tv_nsec = (long)(ms % 1000) * 1000000 + (ms == 0 ? 1 : 0);
    }
    timerfd_settime(timer, 0, &t, NULL);
    vxui_android_flush();
}

static int timer_fired(int fd, int events, void *data) {
    (void)events;
    (void)data;
    uint64_t expirations;
    while (read(fd, &expirations, sizeof expirations) > 0) {
    }
    pump();
    return 1;
}

static int woken(int fd, int events, void *data) {
    (void)fd;
    (void)events;
    (void)data;
    pump();
    return 1;
}

const char *vxui_android_read_environment(vxui_environment *e) {
    const uint8_t *p = vxui_android_scratch(ENV_SIZE);
    memset(e, 0, sizeof *e);
    double d[9];
    memcpy(d, p, sizeof d);
    e->width = d[0];
    e->height = d[1];
    e->scale = d[2];
    e->safe_top = d[3];
    e->safe_left = d[4];
    e->safe_bottom = d[5];
    e->safe_right = d[6];
    e->keyboard = d[7];
    e->text_scale = d[8];
    e->color_scheme = p[72];
    e->contrast = p[73];
    e->direction = p[74];
    e->phase = p[75];
    memcpy(&e->flags, p + 76, sizeof e->flags);
    memcpy(e->text_style_sizes, p + ENV_SIZES, sizeof e->text_style_sizes);
    int32_t n;
    memcpy(&n, p + ENV_LOCALE, sizeof n);
    static char locale[64];
    if (n < 0 || (size_t)n >= sizeof locale) n = 0;
    memcpy(locale, p + ENV_SIZE, (size_t)n);
    locale[n] = 0;
    return locale;
}

// Starts the program once per process; returns its flags: 1 when the
// library is a debug build, 2 when it is a test library, whose tests run in
// place of a program.
static jint native_start(JNIEnv *env, jclass cls, jint abi) {
    (void)cls;
    if ((uint32_t)abi != VXUI_ABI) {
        vxui_android_stop("the Kotlin layer is for ABI %u.%u and the library for %u.%u: build the app again",
                          (uint32_t)abi >> 16, (uint32_t)abi & 0xffff, VXUI_ABI_MAJOR, VXUI_ABI_MINOR);
    }
    core = vxui_entry_get();
    testing = core->start == NULL;
    jint flags = (vxui_android_debug() ? 1 : 0) | (testing ? 2 : 0);
    if (started) return flags;
    started = true;
    main_thread = pthread_self();
    vxui_android_env = env;
    vxui_android_buffers_init();
    ALooper *looper = ALooper_forThread();
    if (looper == NULL) vxui_android_stop("Native.start ran on a thread with no Looper");
    if (testing) {
        if (pipe2(call_pipe, O_NONBLOCK | O_CLOEXEC) != 0) vxui_android_stop("no pipe for calls on the main thread");
        ALooper_addFd(looper, call_pipe[0], ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, call_ready, NULL);
        return flags;
    }
    core->start();
    timer = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK | TFD_CLOEXEC);
    if (timer < 0) vxui_android_stop("no timerfd for the Vex loop");
    ALooper_addFd(looper, timer, ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, timer_fired, NULL);
    int wake = core->wake_fd();
    if (wake >= 0) ALooper_addFd(looper, wake, ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, woken, NULL);
    pump();
    return flags;
}

static jint native_attach(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    if (testing) return 0;
    vxui_environment e;
    const char *locale = vxui_android_read_environment(&e);
    vxui_android_begin();
    core->attach(vxui_android_backend(), &e, locale);
    pump();
    return vxui_android_end();
}

static void native_environment(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    vxui_environment e;
    if (testing) return;
    const char *locale = vxui_android_read_environment(&e);
    core->environment_changed(&e, locale);
    pump();
}

static jint native_frame(JNIEnv *env, jclass cls, jlong nanos) {
    (void)env;
    (void)cls;
    if (testing) return 0;
    vxui_android_begin();
    pump();
    if (core->frame_requested()) {
        core->frame((double)nanos / 1e9);
        pump();
    }
    return vxui_android_end();
}

// Collects garbage before [deadline] on System.nanoTime's clock, unless a
// frame is pending.
static void native_collect_idle(JNIEnv *env, jclass cls, jlong deadline) {
    (void)env;
    (void)cls;
    if (testing || core->frame_requested()) return;
    core->collect_idle((int64_t)deadline);
}

// The events the views sent while tests run, which the tests' thread
// delivers, since the core runs there.
typedef struct {
    vxui_event e;
    char *text;
    size_t len;
} queued_event;

static queued_event *queued;
static size_t queued_count, queued_capacity;
static pthread_mutex_t queue_lock = PTHREAD_MUTEX_INITIALIZER;

static void queue_event(const vxui_event *e, const char *text, size_t len) {
    pthread_mutex_lock(&queue_lock);
    if (queued_count == queued_capacity) {
        queued_capacity = queued_capacity == 0 ? 8 : queued_capacity * 2;
        queued = realloc(queued, queued_capacity * sizeof *queued);
        if (queued == NULL) vxui_android_stop("out of memory for events");
    }
    queued_event *q = &queued[queued_count++];
    q->e = *e;
    q->len = len;
    q->text = NULL;
    if (text != NULL) {
        q->text = malloc(len + 1);
        if (q->text == NULL) vxui_android_stop("out of memory for an event's text");
        memcpy(q->text, text, len);
        q->text[len] = 0;
    }
    pthread_mutex_unlock(&queue_lock);
}

// Sends the queued events to the core, from the tests' thread only; the
// main thread queues more meanwhile.
void vxui_android_deliver_events(void) {
    for (;;) {
        pthread_mutex_lock(&queue_lock);
        if (queued_count == 0) {
            pthread_mutex_unlock(&queue_lock);
            return;
        }
        queued_event q = queued[0];
        memmove(queued, queued + 1, --queued_count * sizeof *queued);
        pthread_mutex_unlock(&queue_lock);
        core->send_event(&q.e, q.text, q.len);
        free(q.text);
    }
}

static jint native_event(JNIEnv *env, jclass cls, jint id, jint kind, jint phase, jint flags, jdouble x, jdouble y,
                         jdouble dx, jdouble dy, jdouble value, jlong start, jlong end, jlong serial, jlong nanos,
                         jint text_length) {
    (void)env;
    (void)cls;
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.id = (uint32_t)id;
    e.kind = (uint16_t)kind;
    e.phase = (uint8_t)phase;
    e.flags = (uint8_t)flags;
    e.x = x;
    e.y = y;
    e.dx = dx;
    e.dy = dy;
    e.value = value;
    e.start = start;
    e.end = end;
    e.serial = serial;
    e.time = (double)nanos / 1e9;
    const char *text = NULL;
    if (text_length >= 0) text = (const char *)vxui_android_scratch((size_t)text_length);
    if (testing) {
        queue_event(&e, text, text_length >= 0 ? (size_t)text_length : 0);
        return 0;
    }
    vxui_android_begin();
    core->send_event(&e, text, text_length >= 0 ? (size_t)text_length : 0);
    pump();
    return vxui_android_end();
}

// Grows the scratch buffer to at least [size] bytes before Kotlin writes
// that much into it.
static void native_reserve(JNIEnv *env, jclass cls, jint size) {
    (void)env;
    (void)cls;
    if (size > 0) vxui_android_scratch((size_t)size);
}

static void native_run_tests(JNIEnv *env, jclass cls, jobjectArray args) {
    (void)cls;
    jsize n = (*env)->GetArrayLength(env, args);
    char **argv = calloc((size_t)n + 1, sizeof *argv);
    if (argv == NULL) vxui_android_stop("out of memory for the tests' arguments");
    for (jsize i = 0; i < n; i++) {
        jstring s = (*env)->GetObjectArrayElement(env, args, i);
        const char *c = (*env)->GetStringUTFChars(env, s, NULL);
        argv[i] = strdup(c);
        (*env)->ReleaseStringUTFChars(env, s, c);
        (*env)->DeleteLocalRef(env, s);
    }
    vxui_android_run_tests((int)n, argv);
}

static void native_detach(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    if (testing) return;
    core->detach();
}

// The list cell callbacks, made by Kotlin outside any call of the core into
// the backend. Each leaves the length of the patch bytes the core committed
// meanwhile at the start of the scratch buffer, for Kotlin to apply once it
// returns. A test library's core runs on the tests' thread, so its lists
// bind nothing.
static void list_done(int32_t len) {
    memcpy(vxui_android_scratch(sizeof len), &len, sizeof len);
}

static jint native_list_cell_type(JNIEnv *env, jclass cls, jint list, jint section, jint item) {
    (void)env;
    (void)cls;
    jint group = 0;
    int32_t len = 0;
    if (!testing) {
        vxui_android_begin();
        group = (jint)vxui_list_cell_type((uint32_t)list, section, item);
        len = vxui_android_end();
        vxui_android_flush();
    }
    list_done(len);
    return group;
}

static jdouble native_list_bind(JNIEnv *env, jclass cls, jint list, jint cell, jint section, jint item, jdouble width) {
    (void)env;
    (void)cls;
    double height = 0;
    int32_t len = 0;
    if (!testing) {
        vxui_android_begin();
        height = vxui_list_bind((uint32_t)list, (uint32_t)cell, section, item, width);
        len = vxui_android_end();
        vxui_android_flush();
    }
    list_done(len);
    return height;
}

static void native_list_unbind(JNIEnv *env, jclass cls, jint list, jint cell) {
    (void)env;
    (void)cls;
    int32_t len = 0;
    if (!testing) {
        vxui_android_begin();
        vxui_list_unbind((uint32_t)list, (uint32_t)cell);
        len = vxui_android_end();
        vxui_android_flush();
    }
    list_done(len);
}

static jmethodID method(JNIEnv *env, const char *name, const char *signature) {
    jmethodID m = (*env)->GetStaticMethodID(env, vxui_android_native, name, signature);
    if (m == NULL) vxui_android_stop("org.vexlang.ui.Native has no %s%s", name, signature);
    return m;
}

JNIEXPORT jint JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)reserved;
    JNIEnv *env;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    jclass local = (*env)->FindClass(env, "org/vexlang/ui/Native");
    if (local == NULL) vxui_android_stop("no class org.vexlang.ui.Native: is the code shrinker keeping it?");
    vxui_android_native = (*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    static const JNINativeMethod methods[] = {
        {"start", "(I)I", (void *)native_start},
        {"attach", "()I", (void *)native_attach},
        {"environment", "()V", (void *)native_environment},
        {"frame", "(J)I", (void *)native_frame},
        {"event", "(IIIIDDDDDJJJJI)I", (void *)native_event},
        {"reserve", "(I)V", (void *)native_reserve},
        {"detach", "()V", (void *)native_detach},
        {"runTests", "([Ljava/lang/String;)V", (void *)native_run_tests},
        {"collectIdle", "(J)V", (void *)native_collect_idle},
        {"listCellType", "(III)I", (void *)native_list_cell_type},
        {"listBind", "(IIIID)D", (void *)native_list_bind},
        {"listUnbind", "(II)V", (void *)native_list_unbind},
    };
    if ((*env)->RegisterNatives(env, vxui_android_native, methods, sizeof methods / sizeof methods[0]) != 0) {
        vxui_android_stop("registering the methods of org.vexlang.ui.Native failed");
    }
    vxui_android_calls.set_buffers = method(env, "setBuffers", "(Ljava/nio/ByteBuffer;Ljava/nio/ByteBuffer;)V");
    vxui_android_calls.apply = method(env, "apply", "(I)V");
    vxui_android_calls.request_frame = method(env, "requestFrame", "()V");
    vxui_android_calls.measure_text = method(env, "measureText", "(I)V");
    vxui_android_calls.measure_control = method(env, "measureControl", "(IIDD)V");
    vxui_android_calls.release = method(env, "release", "()V");
    vxui_android_calls.test_attach = method(env, "testAttach", "()V");
    vxui_android_calls.test_environment = method(env, "testEnvironment", "(D)V");
    vxui_android_calls.test_tap = method(env, "testTap", "(I)Z");
    vxui_android_calls.test_tap_link = method(env, "testTapLink", "(II)Z");
    vxui_android_calls.test_enter_text = method(env, "testEnterText", "(I[B)Z");
    vxui_android_calls.test_change_value = method(env, "testChangeValue", "(IDI)Z");
    vxui_android_calls.test_focus = method(env, "testFocus", "(I)Z");
    vxui_android_calls.test_submit = method(env, "testSubmit", "(I)Z");
    vxui_android_calls.test_scroll = method(env, "testScroll", "(IDD)Z");
    vxui_android_calls.test_choose_menu = method(env, "testChooseMenu", "(II)Z");
    vxui_android_calls.test_read_back = method(env, "testReadBack", "()[B");
    vxui_android_calls.test_opened_urls = method(env, "testOpenedUrls", "()[B");
    return JNI_VERSION_1_6;
}
