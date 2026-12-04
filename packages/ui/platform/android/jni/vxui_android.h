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
// Returns the Android backend.
const vxui_backend *vxui_android_backend(void);

#endif
