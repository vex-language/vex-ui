// The entry table of this build of the program, which a library build
// offers to the host that loads it.
#include "entry.h"
#include "../../runtime/devtools.h"

void vex_start(void);
int64_t vex_poll(void);
int vex_wake_fd(void);
void vex_stop(void);

static const vxui_entry entry = {
    VXUI_ENTRY_VERSION, VXUI_ABI,           vex_start,  vex_poll,   vex_wake_fd,           vex_stop, vxui_attach,
    vxui_environment_changed, vxui_send_event, vxui_frame, vxui_detach, vxui_frame_requested,
    vxui_save_state, vxui_restore_state, vxui_state_report,
#ifdef VEX_DEBUG
    vxui_devtools_fd, vxui_devtools_poll, vxui_devtools_stop,
#else
    NULL, NULL, NULL,
#endif
};

const vxui_entry *vxui_entry_get(void) {
    return &entry;
}
