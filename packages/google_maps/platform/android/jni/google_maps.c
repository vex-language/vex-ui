// The functions of the maps package the Vex program calls on Android:
// calls into the package's Kotlin, whose answers come back through its
// native callback. Everything runs on the main thread.
#include <jni.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

void vex_release(void *ctx);

typedef void (*fetch_fn)(void *ctx, int64_t status, const char *body);

static JavaVM *vm;
static jclass native;

// A callback waiting for its answer, by token.
typedef struct {
    fetch_fn fn;
    void *ctx;
} waiter;

static waiter *waiters;
static size_t capacity;

static jlong keep(fetch_fn fn, void *ctx) {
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

static JNIEnv *env_of(void) {
    JNIEnv *env = NULL;
    if (vm == NULL || (*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return NULL;
    return env;
}

JNIEXPORT void JNICALL Java_org_vexlang_google_1maps_MapsNative_init(JNIEnv *env, jclass cls) {
    (*env)->GetJavaVM(env, &vm);
    if (native == NULL) native = (*env)->NewGlobalRef(env, cls);
}

JNIEXPORT void JNICALL Java_org_vexlang_google_1maps_MapsNative_fetched(JNIEnv *env, jclass cls, jlong token, jint status,
                                                                        jstring body) {
    (void)cls;
    if (token < 0 || (size_t)token >= capacity || waiters[token].fn == NULL) return;
    waiter w = waiters[token];
    waiters[token] = (waiter){NULL, NULL};
    const char *b = (*env)->GetStringUTFChars(env, body, NULL);
    w.fn(w.ctx, status, b != NULL ? b : "");
    if (b != NULL) (*env)->ReleaseStringUTFChars(env, body, b);
    vex_release(w.ctx);
}

bool vxgm_available(void) {
    JNIEnv *env = env_of();
    if (env == NULL) return false;
    return (*env)->CallStaticBooleanMethod(env, native, (*env)->GetStaticMethodID(env, native, "available", "()Z"));
}

// The last setting read, kept until the next read.
static char *last_setting;

const char *vxgm_setting(const char *name) {
    JNIEnv *env = env_of();
    if (env == NULL) return "";
    jstring n = (*env)->NewStringUTF(env, name);
    jstring v = (*env)->CallStaticObjectMethod(env, native, (*env)->GetStaticMethodID(env, native, "setting", "(Ljava/lang/String;)Ljava/lang/String;"), n);
    (*env)->DeleteLocalRef(env, n);
    free(last_setting);
    last_setting = NULL;
    if (v == NULL) return "";
    const char *s = (*env)->GetStringUTFChars(env, v, NULL);
    last_setting = strdup(s != NULL ? s : "");
    if (s != NULL) (*env)->ReleaseStringUTFChars(env, v, s);
    (*env)->DeleteLocalRef(env, v);
    return last_setting != NULL ? last_setting : "";
}

void vxgm_fetch(const char *url, fetch_fn done, void *ctx) {
    JNIEnv *env = env_of();
    if (env == NULL) {
        done(ctx, 0, "the google_maps package isn't registered");
        vex_release(ctx);
        return;
    }
    jlong token = keep(done, ctx);
    jstring u = (*env)->NewStringUTF(env, url);
    (*env)->CallStaticVoidMethod(env, native, (*env)->GetStaticMethodID(env, native, "fetch", "(Ljava/lang/String;J)V"), u, token);
    (*env)->DeleteLocalRef(env, u);
}
