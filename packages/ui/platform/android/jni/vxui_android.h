// What the Android layer's native files share. Apps never include it.
#ifndef VXUI_ANDROID_H
#define VXUI_ANDROID_H

#include <jni.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "../../entry.h"

// The main thread's JNI environment, from Native.start.
extern JNIEnv *vxui_android_env;
// The class org.vexlang.ui.Native, held as a global reference.
extern jclass vxui_android_native;

// The methods of Native that the native half calls.
typedef struct {
    jmethodID set_buffers;     // (ByteBuffer, ByteBuffer)V
    jmethodID apply;           // (I)V
    jmethodID request_frame;   // ()V
    jmethodID measure_text;    // (I)V
    jmethodID measure_control; // (IIDD)V
    jmethodID release;         // ()V
    jmethodID test_attach;     // ()V
    jmethodID test_environment; // (D)V
    jmethodID test_tap;        // (I)Z
    jmethodID test_tap_link;   // (II)Z
    jmethodID test_enter_text; // (I[B)Z
    jmethodID test_change_value; // (IDI)Z
    jmethodID test_focus;      // (I)Z
    jmethodID test_submit;     // (I)Z
    jmethodID test_scroll;     // (IDD)Z
    jmethodID test_choose_menu; // (II)Z
    jmethodID test_read_back;  // ()[B
    jmethodID test_opened_urls; // ()[B
    jmethodID test_images_pending; // ()I
    jmethodID test_pixel;          // (DD)I
    jmethodID test_back;           // ()Z
    jmethodID test_swipe_back;     // (Z)Z
} vxui_android_methods;

extern vxui_android_methods vxui_android_calls;

// Logs [message] with its arguments as a fatal error and ends the process.
_Noreturn void vxui_android_stop(const char *format, ...) __attribute__((format(printf, 1, 2)));
// Stops the process when the last call into Kotlin threw, naming [what].
void vxui_android_check(const char *what);

// Returns whether the library is a debug build, whose backend stops at
// records it doesn't know.
bool vxui_android_debug(void);

// Allocates the shared buffers and hands them to Kotlin.
void vxui_android_buffers_init(void);
// Returns the scratch buffer, grown to at least [size] bytes first; growing
// hands Kotlin the new buffer.
uint8_t *vxui_android_scratch(size_t size);
// Starts a crossing from Kotlin that may commit patches: the patch buffer
// is emptied, and commits are kept in it for Kotlin to apply after the call.
void vxui_android_begin(void);
// Ends the crossing begun last; returns the patch bytes Kotlin applies.
int32_t vxui_android_end(void);

// Passes a frame the core asked for on to Kotlin; called on the main
// thread's own stack after each call into the core.
void vxui_android_flush(void);

// Runs [fn] with [arg] on the main thread, at once when called there, else
// through the main ALooper, waiting until it returns. The view tests run
// the core on a thread of their own and reach the views through it.
void vxui_android_on_main(void (*fn)(void *arg), void *arg);

// Whether the library is a test library, whose tests run in place of a
// program.
bool vxui_android_testing(void);
// Reads the environment and locale Kotlin wrote into the scratch buffer;
// on the main thread. The locale lasts until the next call.
const char *vxui_android_read_environment(vxui_environment *e);
// Delivers the events the views sent since the last call, on the tests'
// thread, in order.
void vxui_android_deliver_events(void);
// Runs the tests of the test library with the [argc] arguments [argv] on a
// thread of their own; the process ends with their status.
void vxui_android_run_tests(int argc, char **argv);
// Returns whether [g] is the geometry measure_screen last answered for a
// screen whose bar is [hidden].
bool vxui_android_measured(bool hidden, const vxui_screen_geometry *g);
// Returns the Android backend.
const vxui_backend *vxui_android_backend(void);
// Sets the table hash the backend reports in vxui_attach to the Kotlin layer's.
void vxui_android_set_table_hash(uint64_t hash);

#endif
