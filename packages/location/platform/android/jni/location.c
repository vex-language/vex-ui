// The location functions on Android: calls into the package's Kotlin, whose
// answers come back through its native callbacks. Everything runs on the
// main thread.
#include <jni.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

void vex_release(void *ctx);

typedef void (*status_fn)(void *ctx, int64_t status);
typedef void (*location_fn)(void *ctx, int64_t status, double latitude, double longitude, double radius,
                            double altitude, double speed, double heading, double seconds, const char *message);

static JavaVM *vm;
static jclass native;

// A callback waiting for its answer, by token.
typedef struct {
    void *fn;
    void *ctx;
} waiter;

static waiter *waiters;
static size_t capacity;

static jlong keep(void *fn, void *ctx) {
    for (size_t i = 0; i < capacity; i++) {
        if (waiters[i].fn == NULL) {
            waiters[i] = (waiter){fn, ctx};
            return (jlong)i;
        }
    }
    size_t n = capacity == 0 ? 8 : capacity * 2;
    waiter *w = realloc(waiters, n * sizeof *w);
    if (w == NULL) abort();
    for (size_t i = capacity; i < n; i++) w[i] = (waiter){NULL, NULL};
    waiters = w;
    size_t at = capacity;
    capacity = n;
    waiters[at] = (waiter){fn, ctx};
    return (jlong)at;
}

static waiter take(jlong token) {
    waiter w = {NULL, NULL};
    if (token < 0 || (size_t)token >= capacity) return w;
    w = waiters[token];
    waiters[token] = (waiter){NULL, NULL};
    return w;
}

static JNIEnv *env_of(void) {
    JNIEnv *env = NULL;
    if (vm == NULL || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return NULL;
    return env;
}

static jmethodID method(JNIEnv *env, const char *name, const char *sig) {
    return (*env)->GetStaticMethodID(env, native, name, sig);
}

JNIEXPORT void JNICALL Java_org_vexlang_location_LocationNative_init(JNIEnv *env, jclass cls) {
    (*env)->GetJavaVM(env, &vm);
    if (native == NULL) native = (*env)->NewGlobalRef(env, cls);
}

JNIEXPORT void JNICALL Java_org_vexlang_location_LocationNative_permissionResult(JNIEnv *env, jclass cls, jlong token,
                                                                                 jint status) {
    (void)env;
    (void)cls;
    waiter w = take(token);
    if (w.fn == NULL) return;
    ((status_fn)w.fn)(w.ctx, status);
    vex_release(w.ctx);
}

JNIEXPORT void JNICALL Java_org_vexlang_location_LocationNative_locationResult(
    JNIEnv *env, jclass cls, jlong token, jint status, jdouble latitude, jdouble longitude, jdouble radius,
    jdouble altitude, jdouble speed, jdouble heading, jdouble seconds, jstring message) {
    (void)cls;
    waiter w = take(token);
    if (w.fn == NULL) return;
    const char *m = (*env)->GetStringUTFChars(env, message, NULL);
    ((location_fn)w.fn)(w.ctx, status, latitude, longitude, radius, altitude, speed, heading, seconds, m != NULL ? m : "");
    if (m != NULL) (*env)->ReleaseStringUTFChars(env, message, m);
    vex_release(w.ctx);
}

int64_t vxloc_permission(void) {
    JNIEnv *env = env_of();
    if (env == NULL) return 0;
    return (*env)->CallStaticIntMethod(env, native, method(env, "permission", "()I"));
}

int64_t vxloc_accuracy(void) {
    JNIEnv *env = env_of();
    if (env == NULL) return 0;
    return (*env)->CallStaticIntMethod(env, native, method(env, "accuracy", "()I"));
}

void vxloc_request_permission(bool always, status_fn done, void *ctx) {
    JNIEnv *env = env_of();
    if (env == NULL) {
        done(ctx, 0);
        vex_release(ctx);
        return;
    }
    jlong token = keep((void *)done, ctx);
    (*env)->CallStaticVoidMethod(env, native, method(env, "requestPermission", "(ZJ)V"), (jboolean)always, token);
}

void vxloc_request_precise(const char *purpose, status_fn done, void *ctx) {
    (void)purpose;
    JNIEnv *env = env_of();
    if (env == NULL) {
        done(ctx, 0);
        vex_release(ctx);
        return;
    }
    jlong token = keep((void *)done, ctx);
    (*env)->CallStaticVoidMethod(env, native, method(env, "requestPrecise", "(J)V"), token);
}

void vxloc_current(bool precise, double timeout, location_fn done, void *ctx) {
    JNIEnv *env = env_of();
    if (env == NULL) {
        done(ctx, 4, 0, 0, 0, NAN, NAN, NAN, 0, "the location package isn't registered");
        vex_release(ctx);
        return;
    }
    jlong token = keep((void *)done, ctx);
    (*env)->CallStaticVoidMethod(env, native, method(env, "current", "(ZDJ)V"), (jboolean)precise, timeout, token);
}

void vxloc_open_settings(void) {
    JNIEnv *env = env_of();
    if (env != NULL) (*env)->CallStaticVoidMethod(env, native, method(env, "openSettings", "()V"));
}
