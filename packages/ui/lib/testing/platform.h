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
    // Gives the live text input [id] the keyboard focus as a user's tap
    // does, reporting the focus it takes and the focus another input loses;
    // returns false when it takes no focus.
    bool (*focus)(uint32_t id);
    // Presses the return key of the live text field [id] as the platform
    // delivers it; returns false when it has none.
    bool (*submit)(uint32_t id);
    // Reports the keyboard overlapping the window by [height] from its
    // bottom edge, or hidden for 0, as the platform does: the keyboard
    // event, then the environment.
    void (*show_keyboard)(double height);
    // Scrolls the live scroll view [id] to the offset [x], [y] from its
    // content's place at rest as a user's drag does, reporting the events a
    // drag reports; returns false when it isn't a scroll view.
    bool (*scroll)(uint32_t id, double x, double y);
    // Chooses the entry [index], counted depth first, of the menu of the
    // live view [id] as a user's choice does; returns false when it has no
    // such entry or the entry can't be chosen.
    bool (*choose_menu)(uint32_t id, int64_t index);
    // Returns the native tree read back from the views, one line per view
    // in the headless printed form without view types, each after the
    // view's id and a tab. The text lasts until the next call.
    const char *(*read_back)(void);
    // Returns the URLs the app asked the platform to open since the last
    // attach, one per line, in place of opening them. The text lasts until
    // the next call.
    const char *(*opened_urls)(void);
    // Lets the platform finish the image reads and decodes it has started,
    // delivering their imageLoad events, for at most [seconds]; returns
    // false when some are still running then.
    bool (*wait_images)(double seconds);
    // Returns the colour drawn at the window point [x], [y], in points, as
    // ARGB, with the views drawn as the screen shows them.
    int64_t (*pixel)(double x, double y);
    // Goes back as the platform's back button or system back does, popping
    // the top screen of the stack in front; returns false when no stack can
    // go back.
    bool (*back)(void);
    // Swipes back as the iOS edge swipe or Android's predictive back does
    // on the stack in front: starts the gesture, which reveals the screen
    // below the top one, then completes it when [completes] and abandons it
    // otherwise; returns false when no stack can go back.
    bool (*swipe_back)(bool completes);
    // Taps the clear button of the live text field [id], for [button] 1, or
    // its reveal button, for 2, as the platform delivers a tap on it;
    // returns false when it shows no such button.
    bool (*field_button)(uint32_t id, int64_t button);
    // Marks the [len] bytes of UTF-8 [text] at the end of the live text
    // input [id] as text an input method composes, in place of the text it
    // marked before, focusing the input first; or, when [commit], commits
    // the marked text as an input method does. Returns false when it isn't
    // a text input taking edits, or has no marked text to commit.
    bool (*compose)(uint32_t id, const char *text, size_t len, bool commit);
} vxui_test_host;

// Makes [host] the one package:ui/testing drives.
void vxui_test_host_register(const vxui_test_host *host);

#ifdef __cplusplus
}
#endif

#endif
