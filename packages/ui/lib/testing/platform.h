// The calls a platform's test host offers package:ui/testing, so view tests
// run against the platform's own views.
#ifndef VXUI_TEST_HOST_H
#define VXUI_TEST_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The test calls of a host, registered before it runs the tests.
typedef struct {
    // Detaches the core, empties the test window and attaches the core to
    // it with the platform's backend and the window's environment. Each
    // patch buffer is passed to [applied] once the views show it.
    void (*attach)(void (*applied)(const uint8_t *buf, size_t len));
    // Taps the live view [id] as the platform delivers a tap; returns false
    // when it has no tap handler.
    bool (*tap)(uint32_t id);
    // Replaces the text of the text field [id] with the [len] bytes of
    // UTF-8 [text], with the cursor at its end, as one edit by the user;
    // returns false when it isn't a text field taking edits.
    bool (*enter_text)(uint32_t id, const char *text, size_t len);
    // Taps the link span [index] of the live label [id] as the platform
    // delivers a tap on it; returns false when it has no such link.
    bool (*tap_link)(uint32_t id, int64_t index);
    // Changes the value of the live control [id] to [value] as the user
    // does, in the continuous event's [phase] or 0 for a discrete change:
    // on when not 0 for a toggle, the number for a slider or stepper;
    // returns false when it takes no changes.
    bool (*change_value)(uint32_t id, double value, uint8_t phase);
    // Returns the native tree read back from the views, one line per view
    // in the headless printed form without view types, each after the
    // view's id and a tab. The text lasts until the next call.
    const char *(*read_back)(void);
    // Returns the URLs the app asked the platform to open since the last
    // attach, one per line, in place of opening them. The text lasts until
    // the next call.
    const char *(*opened_urls)(void);
} vxui_test_host;

// Makes [host] the one package:ui/testing drives.
void vxui_test_host_register(const vxui_test_host *host);

#ifdef __cplusplus
}
#endif

#endif
