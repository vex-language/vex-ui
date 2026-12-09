// The functions of the maps package on targets with no maps, such as the
// desktops the headless tests run on.
#include <stdbool.h>
#include <stdint.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

#if !defined(__ANDROID__) && !(defined(__APPLE__) && TARGET_OS_IPHONE)

void vex_release(void *ctx);

bool vxgm_available(void) {
    return false;
}

const char *vxgm_setting(const char *name) {
    (void)name;
    return "";
}

void vxgm_fetch(const char *url, void (*done)(void *ctx, int64_t status, const char *body), void *ctx) {
    (void)url;
    done(ctx, 0, "no network on this target");
    vex_release(ctx);
}

#endif
