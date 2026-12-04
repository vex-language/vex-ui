// The DevTools transport of debug builds: a listening socket on 127.0.0.1
// for one client at a time, speaking JSON lines. Release builds define none
// of these functions.
#ifndef VXUI_DEVTOOLS_H
#define VXUI_DEVTOOLS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The kinds of call the handler gets.
#define VXUI_DEVTOOLS_CONNECTED 0
#define VXUI_DEVTOOLS_LINE 1
#define VXUI_DEVTOOLS_DISCONNECTED 2

// Listens on 127.0.0.1 with a port the system chooses and returns it, or -1
// when the socket can't be opened. A listener already open is closed first.
int64_t vxui_devtools_listen(void);
// Closes the client and the listener.
void vxui_devtools_stop(void);
// Returns the descriptor the host watches, readable when the sockets need
// vxui_devtools_poll, or -1 when nothing listens.
int vxui_devtools_fd(void);
// Accepts, reads and writes what is ready, without blocking, handing each
// complete line to the handler.
void vxui_devtools_poll(void);
// Returns whether a client is connected.
bool vxui_devtools_connected(void);
// Returns the bytes queued for the client and not yet written.
int64_t vxui_devtools_pending(void);
// Queues [line] and a newline for the client and writes what it can.
void vxui_devtools_send(const char *line);
// Marks the client as having said hello with the run's token. Until then
// its lines may be at most 4 KB, and it is closed when it hasn't within two
// seconds of connecting.
void vxui_devtools_authorize(void);
// Closes the client's connection after writing what it can.
void vxui_devtools_drop_client(void);
// Registers the handler of connections, lines and disconnections; [line] is
// empty for the first and last.
void vxui_devtools_set_handler(void (*f)(void *ctx, int64_t kind, const char *line), void *ctx);

#ifdef __cplusplus
}
#endif

#endif
