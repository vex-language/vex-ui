// The location functions on targets with no location service, such as the
// desktops the headless tests run on, which use the fake instead.
#include <stdbool.h>
#include <stdint.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if !defined(__ANDROID__) && !(defined(__APPLE__) && TARGET_OS_IPHONE)

void vex_release(void *ctx);

int64_t vxloc_permission(void) {
    return 1;
}

void vxloc_request_permission(bool always, void (*done)(void *ctx, int64_t status), void *ctx) {
    (void)always;
    done(ctx, 1);
    vex_release(ctx);
}

int64_t vxloc_accuracy(void) {
    return 0;
}

void vxloc_request_precise(const char *purpose, void (*done)(void *ctx, int64_t precise), void *ctx) {
    (void)purpose;
    done(ctx, 0);
    vex_release(ctx);
}

void vxloc_current(bool precise, double timeout,
                   void (*done)(void *ctx, int64_t status, double latitude, double longitude, double radius,
                                double altitude, double speed, double heading, double seconds, const char *message),
                   void *ctx) {
    (void)precise;
    (void)timeout;
    done(ctx, 1, 0, 0, 0, 0, 0, 0, 0, "");
    vex_release(ctx);
}

void vxloc_open_settings(void) {
}

#endif
