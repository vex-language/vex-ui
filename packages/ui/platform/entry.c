// The entry table of this build of the program, which a library build
// offers to the host that loads it.
#include "entry.h"
#include "../runtime/devtools.h"

// A test library has no vex_start; its host links it with -U _vex_start, so
// the table's start is then NULL.
void vex_start(void) __attribute__((weak));
int64_t vex_poll(void);
int vex_wake_fd(void);
void vex_stop(void);
int vex_collect_idle(int64_t deadline_ns);
int64_t vex_now_ns(void);

// Defined by a test library. A program's build has only this one, which the
// host never calls, since that build has vex_start.
__attribute__((weak)) int vex_test_main(int argc, char **argv) {
    (void)argc;
    (void)argv;
    return 2;
}

static const vxui_entry entry = {
    VXUI_ENTRY_VERSION, VXUI_ABI, VXUI_TABLE_HASH, vex_start,  vex_poll,   vex_wake_fd,           vex_stop, vxui_attach,
    vxui_environment_changed, vxui_send_event, vxui_frame, vxui_detach, vxui_frame_requested,
    vxui_save_state, vxui_restore_state, vxui_state_report,
#ifdef VEX_DEBUG
    vxui_devtools_fd, vxui_devtools_poll, vxui_devtools_stop,
#else
    NULL, NULL, NULL,
#endif
    vex_test_main, vxui_test_host_register,
    vex_collect_idle, vex_now_ns,
    vxui_list_cell_type, vxui_list_bind, vxui_list_unbind,
    vxui_screen_changed,
};

const vxui_entry *vxui_entry_get(void) {
    return &entry;
}
