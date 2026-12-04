// The native half of the Android host: registers the methods of
// org.vexlang.ui.Native when the app's library loads, starts the Vex
// program, and drives its loop from the main thread's ALooper, with a
// timerfd for its timers and its wake descriptor for work from other threads.
#include "vxui_android.h"

#include <android/log.h>
#include <android/looper.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <unistd.h>

#define TAG "vex"

// The bytes of an environment in the scratch buffer: nine doubles, four
// bytes, the flags, then the locale's length and its UTF-8 bytes.
#define ENV_LOCALE 80
#define ENV_SIZE 84

JNIEnv *vxui_android_env;
jclass vxui_android_native;
vxui_android_methods vxui_android_calls;

// The build of the program the host drives.
static const vxui_entry *core;
static bool started;
static int timer = -1;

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

// Writes each line read from [fd] to logcat with the priority [data] holds.
static void *drain(void *data) {
    int *pipe_and_priority = data;
    FILE *in = fdopen(pipe_and_priority[0], "r");
    char line[1024];
    while (in != NULL && fgets(line, sizeof line, in) != NULL) {
        size_t n = strlen(line);
        if (n > 0 && line[n - 1] == '\n') line[n - 1] = 0;
        __android_log_write(pipe_and_priority[1], TAG, line);
    }
    return NULL;
}

// Points the descriptor [target] at a pipe whose lines go to logcat, since
// a process Android starts sends standard output and error nowhere.
static void redirect(int target, int priority) {
    static int args[2][2];
    int *a = args[target == STDERR_FILENO];
    int fds[2];
    if (pipe(fds) != 0) return;
    dup2(fds[1], target);
    close(fds[1]);
    a[0] = fds[0];
    a[1] = priority;
    pthread_t t;
    if (pthread_create(&t, NULL, drain, a) == 0) pthread_detach(t);
}

// Reads the environment and locale Kotlin wrote into the scratch buffer.
static const char *read_environment(vxui_environment *e) {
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
    int32_t n;
    memcpy(&n, p + ENV_LOCALE, sizeof n);
    static char locale[64];
    if (n < 0 || (size_t)n >= sizeof locale) n = 0;
    memcpy(locale, p + ENV_SIZE, (size_t)n);
    locale[n] = 0;
    return locale;
}

// Starts the program once per process; returns 1 when the library is a
// debug build.
static jint native_start(JNIEnv *env, jclass cls, jint abi) {
    (void)cls;
    if ((uint32_t)abi != VXUI_ABI) {
        vxui_android_stop("the Kotlin layer is for ABI %u.%u and the library for %u.%u: build the app again",
                          (uint32_t)abi >> 16, (uint32_t)abi & 0xffff, VXUI_ABI_MAJOR, VXUI_ABI_MINOR);
    }
    jint flags = vxui_android_debug() ? 1 : 0;
    if (started) return flags;
    started = true;
    vxui_android_env = env;
    setvbuf(stdout, NULL, _IOLBF, 0);
    redirect(STDOUT_FILENO, ANDROID_LOG_INFO);
    redirect(STDERR_FILENO, ANDROID_LOG_ERROR);
    vxui_android_buffers_init();
    core = vxui_entry_get();
    core->start();
    ALooper *looper = ALooper_forThread();
    if (looper == NULL) vxui_android_stop("Native.start ran on a thread with no Looper");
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
    vxui_environment e;
    const char *locale = read_environment(&e);
    vxui_android_begin();
    core->attach(vxui_android_backend(), &e, locale);
    pump();
    return vxui_android_end();
}

static void native_environment(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    vxui_environment e;
    const char *locale = read_environment(&e);
    core->environment_changed(&e, locale);
    pump();
}

static jint native_frame(JNIEnv *env, jclass cls, jlong nanos) {
    (void)env;
    (void)cls;
    vxui_android_begin();
    pump();
    if (core->frame_requested()) {
        core->frame((double)nanos / 1e9);
        pump();
    }
    return vxui_android_end();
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

static void native_detach(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    core->detach();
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
    return JNI_VERSION_1_6;
}
