// The table of calls a build of the core offers a platform host, so the host
// can drive the core linked into the app or one loaded from a library.
#ifndef VXUI_ENTRY_H
#define VXUI_ENTRY_H

#include "../lib/testing/platform.h"
#include "../runtime/vxui.h"

#ifdef __cplusplus
extern "C" {
#endif

// The version of [vxui_entry], raised whenever its fields change.
#define VXUI_ENTRY_VERSION 7u

// The runtime and core calls of one build of the program. A test library
// has no [start]: its host registers a test host with [test_host] and runs
// [test_main] in place of the app, which a program's build never calls.
typedef struct {
    uint32_t version;  // VXUI_ENTRY_VERSION
    uint32_t abi;      // VXUI_ABI
    uint64_t table_hash; // VXUI_TABLE_HASH
    void (*start)(void);
    int64_t (*poll)(void);
    int (*wake_fd)(void);
    void (*stop)(void);
    void (*attach)(const vxui_backend *b, const vxui_environment *env, const char *locale);
    void (*environment_changed)(const vxui_environment *env, const char *locale);
    void (*send_event)(const vxui_event *e, const char *text, size_t len);
    void (*frame)(double time);
    void (*detach)(void);
    bool (*frame_requested)(void);
    uint8_t *(*save_state)(size_t *len);
    void (*restore_state)(const uint8_t *data, size_t len);
    const char *(*state_report)(void);
    // The DevTools socket of debug builds, NULL in release builds: the
    // descriptor to watch (-1 when nothing listens), the call to make when
    // it is readable, and the call that closes the socket before a swap.
    int (*devtools_fd)(void);
    void (*devtools_poll)(void);
    void (*devtools_stop)(void);
    // A test library's vex_test_main, and the call that registers the
    // host's test calls before it runs.
    int (*test_main)(int argc, char **argv);
    void (*test_host)(const vxui_test_host *host);
    // Collects garbage when the collector's predicted pause ends before
    // [deadline_ns], on the clock of vex_now_ns; returns whether it did.
    int (*collect_idle)(int64_t deadline_ns);
    int64_t (*now_ns)(void);
    // The calls of a platform's list cells into the core.
    uint32_t (*list_cell_type)(uint32_t list, int32_t section, int32_t item);
    double (*list_bind)(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width);
    void (*list_unbind)(uint32_t list, uint32_t cell);
    // The call of a platform's screen-like views into the core.
    void (*screen_changed)(uint32_t id, const vxui_screen_geometry *g);
} vxui_entry;

// Returns the table of the build this function is linked into.
const vxui_entry *vxui_entry_get(void);

#ifdef __cplusplus
}
#endif

#endif
