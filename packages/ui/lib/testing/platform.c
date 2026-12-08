// The test host a platform registers, reached from package:ui/testing. It
// is portable C, so the Vex code that calls it builds for every target; only
// a platform's test host registers one.
#include "platform.h"

void vex_release(void *ctx);

// Calls Vex closures, whose functions are compiled with Vex's own copies of
// the types, so the function sanitizer would report them.
#if defined(__clang__)
#define CALLS_VEX __attribute__((no_sanitize("function")))
#else
#define CALLS_VEX
#endif

typedef void (*applied_fn)(void *ctx, const uint8_t *buf, int64_t len);

static const vxui_test_host *host;
static applied_fn on_applied;
static void *applied_ctx;

void vxui_test_host_register(const vxui_test_host *h) {
    host = h;
}

// Returns whether a test host is registered.
bool vxui_test_host_present(void) {
    return host != NULL;
}

CALLS_VEX static void applied(const uint8_t *buf, size_t len) {
    if (on_applied != NULL) on_applied(applied_ctx, buf, (int64_t)len);
}

// Attaches the core to the host's test window; each buffer applied goes to
// the closure [f].
void vxui_test_host_attach(applied_fn f, void *ctx) {
    if (applied_ctx != NULL) vex_release(applied_ctx);
    on_applied = f;
    applied_ctx = ctx;
    host->attach(applied);
}

// Taps the view [id]; returns false when it has no tap handler.
bool vxui_test_host_tap(int64_t id) {
    return host->tap((uint32_t)id);
}

// Enters the [len] bytes of [text] into the text field [id]; returns false
// when it takes no text.
bool vxui_test_host_enter_text(int64_t id, const char *text, int64_t len) {
    return host->enter_text((uint32_t)id, text, len > 0 ? (size_t)len : 0);
}

// Taps the link span [index] of the label [id]; returns false when it has no
// such link.
bool vxui_test_host_tap_link(int64_t id, int64_t index) {
    return host->tap_link((uint32_t)id, index);
}

// Changes the value of the control [id] to [value] in [phase]; returns false
// when it takes no changes.
bool vxui_test_host_change_value(int64_t id, double value, int64_t phase) {
    return host->change_value((uint32_t)id, value, (uint8_t)phase);
}

// Gives the text input [id] the keyboard focus; returns false when it takes
// none.
bool vxui_test_host_focus(int64_t id) {
    return host->focus((uint32_t)id);
}

// Presses the return key of the text field [id]; returns false when it has
// none.
bool vxui_test_host_submit(int64_t id) {
    return host->submit((uint32_t)id);
}

// Taps the clear button of the text field [id], or its reveal button for
// [button] 2; returns false when it shows no such button.
bool vxui_test_host_field_button(int64_t id, int64_t button) {
    return host->field_button((uint32_t)id, button);
}

// Marks the [len] bytes of [text] at the end of the text input [id] as
// composed text, or commits the marked text when [commit]; returns false
// when it takes no text or has none to commit.
bool vxui_test_host_compose(int64_t id, const char *text, int64_t len, bool commit) {
    return host->compose((uint32_t)id, text, (size_t)len, commit);
}

// Reports the keyboard overlapping the window by [height], or hidden for 0.
void vxui_test_host_show_keyboard(double height) {
    host->show_keyboard(height);
}

// Scrolls the scroll view [id] to the offset [x], [y]; returns false when
// it doesn't scroll.
bool vxui_test_host_scroll(int64_t id, double x, double y) {
    return host->scroll((uint32_t)id, x, y);
}

// Chooses the entry [index] of the menu of the view [id]; returns false
// when it has no such entry.
bool vxui_test_host_choose_menu(int64_t id, int64_t index) {
    return host->choose_menu((uint32_t)id, index);
}

// Returns the views read back, each line after the view's id and a tab.
const char *vxui_test_host_read_back(void) {
    return host->read_back();
}

// Returns the URLs the platform was asked to open, one per line.
bool vxui_test_host_wait_images(double seconds) {
    return host->wait_images(seconds);
}

// Returns the ARGB colour drawn at the window point [x], [y].
int64_t vxui_test_host_pixel(double x, double y) {
    return host->pixel(x, y);
}

// Goes back as the platform's back button or system back does; returns
// false when no stack can go back.
bool vxui_test_host_back(void) {
    return host->back();
}

// Swipes back, completing the gesture when [completes]; returns false when
// no stack can go back.
bool vxui_test_host_swipe_back(bool completes) {
    return host->swipe_back(completes);
}

const char *vxui_test_host_opened_urls(void) {
    return host->opened_urls();
}
