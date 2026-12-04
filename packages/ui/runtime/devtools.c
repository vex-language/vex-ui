// The DevTools transport of debug builds: one listening socket on
// 127.0.0.1, one client at a time, JSON lines in and out. A release build
// compiles none of it.
//
// The host watches one descriptor, a kqueue holding the listening and the
// connected sockets, and calls vxui_devtools_poll on the main thread when it
// is readable, between frames. The queue also holds the one timer, which
// closes a client that hasn't said hello in time; there is no thread.
#ifdef VEX_DEBUG

#include "devtools.h"

#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <sys/event.h>
#endif

#if defined(__clang__)
#define CALLS_VEX __attribute__((no_sanitize("function")))
#else
#define CALLS_VEX
#endif

// The longest line an authorized client may send, as the protocol allows.
#define MAX_LINE (16u << 20)
// The longest line a client may send before its hello is accepted.
#define HELLO_LINE 4096u
// The kqueue identifier of the hello timer.
#define HELLO_TIMER 1

void vex_release(void *ctx);

static int listener = -1;
static int client = -1;
static int queue = -1;
static void (*handler)(void *ctx, int64_t kind, const char *line);
static void *handler_ctx;

static char *in;
static size_t in_len, in_cap;
static char *out;
static size_t out_len, out_off, out_cap;
static bool writable_watched;
static bool authorized;
// How long a client has to say hello, in milliseconds; tests shorten it.
static int64_t hello_ms = 2000;
static int64_t hello_deadline;

static const char busy[] = "{\"error\":{\"code\":\"busy\",\"message\":\"another client is connected\"}}\n";
static const char late[] = "{\"error\":{\"code\":\"timeout\",\"message\":\"no hello within 2 seconds\"}}";
static const char too_long[] = "{\"error\":{\"code\":\"tooLong\",\"message\":\"the line is too long\"}}";

static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static bool grow(char **buf, size_t *cap, size_t need) {
    if (need <= *cap) return true;
    size_t n = *cap == 0 ? 4096 : *cap;
    while (n < need) n *= 2;
    char *p = realloc(*buf, n);
    if (p == NULL) return false;
    *buf = p;
    *cap = n;
    return true;
}

static void nonblocking(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
#ifdef SO_NOSIGPIPE
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
}

// Adds or removes [filter] of [fd] in the kqueue.
static void watch(int fd, int filter, bool on) {
#ifdef __APPLE__
    if (queue < 0 || fd < 0) return;
    struct kevent ev;
    EV_SET(&ev, (uintptr_t)fd, (int16_t)filter, on ? EV_ADD : EV_DELETE, 0, 0, NULL);
    kevent(queue, &ev, 1, NULL, 0, NULL);
#else
    (void)fd;
    (void)filter;
    (void)on;
#endif
}

// Starts the hello timer for what is left until the deadline, or stops it.
// It makes the queue readable when it fires.
static void hello_timer(bool on) {
#ifdef __APPLE__
    if (queue < 0) return;
    int64_t left = hello_deadline - now_ms();
    struct kevent ev;
    EV_SET(&ev, HELLO_TIMER, EVFILT_TIMER, on ? EV_ADD | EV_ONESHOT : EV_DELETE, 0, on ? (left > 0 ? left : 1) : 0, NULL);
    kevent(queue, &ev, 1, NULL, 0, NULL);
#else
    (void)on;
#endif
}

#ifdef __APPLE__
#define WRITE_FILTER EVFILT_WRITE
#define READ_FILTER EVFILT_READ
#else
#define WRITE_FILTER 0
#define READ_FILTER 0
#endif

CALLS_VEX static void tell(int64_t kind, const char *line) {
    if (handler != NULL) handler(handler_ctx, kind, line);
}

static void drop(bool report) {
    if (client < 0) return;
    watch(client, READ_FILTER, false);
    if (writable_watched) watch(client, WRITE_FILTER, false);
    writable_watched = false;
    if (!authorized) hello_timer(false);
    authorized = false;
    close(client);
    client = -1;
    in_len = 0;
    out_len = 0;
    out_off = 0;
    if (report) tell(VXUI_DEVTOOLS_DISCONNECTED, "");
}

// Writes what the output buffer holds until the socket would block, then
// waits for it to become writable again.
static void flush(void) {
    while (client >= 0 && out_off < out_len) {
        ssize_t n = send(client, out + out_off, out_len - out_off, 0);
        if (n > 0) {
            out_off += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
        drop(true);
        return;
    }
    if (client < 0) return;
    if (out_off == out_len) {
        out_off = 0;
        out_len = 0;
    }
    bool pending = out_len > 0;
    if (pending != writable_watched) {
        watch(client, WRITE_FILTER, pending);
        writable_watched = pending;
    }
}

// Sends [error] to the client, then closes its connection.
static void refuse(const char *error) {
    vxui_devtools_send(error);
    flush();
    drop(true);
}

int64_t vxui_devtools_listen(void) {
    if (listener >= 0) vxui_devtools_stop();
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof addr);
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = 0;
    socklen_t len = sizeof addr;
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) != 0 || listen(fd, 4) != 0 ||
        getsockname(fd, (struct sockaddr *)&addr, &len) != 0) {
        close(fd);
        return -1;
    }
    nonblocking(fd);
    listener = fd;
#ifdef __APPLE__
    queue = kqueue();
    if (queue >= 0) fcntl(queue, F_SETFD, FD_CLOEXEC);
#endif
    watch(listener, READ_FILTER, true);
    return ntohs(addr.sin_port);
}

void vxui_devtools_stop(void) {
    drop(false);
    void *ctx = handler_ctx;
    handler = NULL;
    handler_ctx = NULL;
    if (ctx != NULL) vex_release(ctx);
    if (listener >= 0) close(listener);
    listener = -1;
    if (queue >= 0) close(queue);
    queue = -1;
    free(in);
    in = NULL;
    in_cap = 0;
    free(out);
    out = NULL;
    out_cap = 0;
}

int vxui_devtools_fd(void) {
    return queue;
}

bool vxui_devtools_connected(void) {
    return client >= 0;
}

int64_t vxui_devtools_pending(void) {
    return (int64_t)(out_len - out_off);
}

// Accepts each waiting connection: the first becomes the client, later
// ones are told the server is busy and closed.
static void accept_all(void) {
    while (listener >= 0) {
        int fd = accept(listener, NULL, NULL);
        if (fd < 0) return;
        nonblocking(fd);
        if (client >= 0) {
            ssize_t n = send(fd, busy, sizeof busy - 1, 0);
            (void)n;
            close(fd);
            continue;
        }
        client = fd;
        authorized = false;
        hello_deadline = now_ms() + hello_ms;
        hello_timer(true);
        watch(client, READ_FILTER, true);
        tell(VXUI_DEVTOOLS_CONNECTED, "");
    }
}

// Reads what the client sent and hands each complete line on.
static void read_client(void) {
    char chunk[16384];
    while (client >= 0) {
        // Until hello is accepted, reads stop once a line's worth is waiting.
        if (!authorized && in_len > HELLO_LINE) break;
        ssize_t n = recv(client, chunk, sizeof chunk, 0);
        if (n == 0) {
            drop(true);
            return;
        }
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno != EAGAIN && errno != EWOULDBLOCK) drop(true);
            break;
        }
        if (!grow(&in, &in_cap, in_len + (size_t)n + 1)) {
            drop(true);
            return;
        }
        memcpy(in + in_len, chunk, (size_t)n);
        in_len += (size_t)n;
    }
    size_t start = 0;
    while (client >= 0 && start < in_len) {
        char *nl = memchr(in + start, '\n', in_len - start);
        if (nl == NULL) break;
        size_t end = (size_t)(nl - in);
        size_t stop = end > start && in[end - 1] == '\r' ? end - 1 : end;
        in[stop] = '\0';
        if (!authorized && stop - start > HELLO_LINE) {
            refuse(too_long);
            return;
        }
        // The handler may drop the client, which empties the buffer.
        int before = client;
        tell(VXUI_DEVTOOLS_LINE, in + start);
        if (client != before) return;
        start = end + 1;
    }
    if (client < 0) return;
    memmove(in, in + start, in_len - start);
    in_len -= start;
    if (in_len > (authorized ? MAX_LINE : HELLO_LINE)) refuse(too_long);
}

// Closes a client that hasn't said hello in time, or sets the timer again
// for what is left when it fired early.
static void expire(void) {
    if (client < 0 || authorized) return;
    if (now_ms() >= hello_deadline) refuse(late);
    else hello_timer(true);
}

void vxui_devtools_poll(void) {
#ifdef __APPLE__
    // Drains the queue, so its descriptor stops reading as readable.
    if (queue >= 0) {
        struct kevent evs[8];
        struct timespec zero = {0, 0};
        while (kevent(queue, NULL, 0, evs, 8, &zero) == 8) {
        }
    }
#endif
    accept_all();
    bool was = authorized;
    read_client();
    // Lines held back before hello are read now that the longer limit holds.
    if (client >= 0 && authorized && !was) read_client();
    expire();
    flush();
}

void vxui_devtools_send(const char *line) {
    if (client < 0) return;
    size_t n = strlen(line);
    if (!grow(&out, &out_cap, out_len + n + 1)) {
        drop(true);
        return;
    }
    memcpy(out + out_len, line, n);
    out_len += n;
    out[out_len++] = '\n';
    flush();
}

void vxui_devtools_authorize(void) {
    if (client < 0 || authorized) return;
    authorized = true;
    hello_timer(false);
}

void vxui_devtools_drop_client(void) {
    flush();
    drop(false);
}

void vxui_devtools_set_handler(void (*f)(void *ctx, int64_t kind, const char *line), void *ctx) {
    void *old = handler_ctx;
    handler = f;
    handler_ctx = ctx;
    if (old != NULL && old != ctx) vex_release(old);
}

#else
// Keeps the file a valid translation unit in release builds.
typedef int vxui_devtools_release_unit;
#endif
