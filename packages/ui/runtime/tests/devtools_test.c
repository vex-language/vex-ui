// Tests of the DevTools transport: listening on loopback, lines in and out,
// one client at a time, and the limits on a client that hasn't said hello.
#define VEX_DEBUG 1
#include "../devtools.c"
#include "check.h"

#include <poll.h>

static struct {
    int connects, disconnects, lines;
    char last[256];
    bool drop_on_line;
} seen;

static void on_call(void *ctx, int64_t kind, const char *line) {
    (void)ctx;
    if (kind == VXUI_DEVTOOLS_CONNECTED) seen.connects++;
    if (kind == VXUI_DEVTOOLS_DISCONNECTED) seen.disconnects++;
    if (kind == VXUI_DEVTOOLS_LINE) {
        seen.lines++;
        snprintf(seen.last, sizeof seen.last, "%s", line);
        if (strcmp(line, "hello") == 0) vxui_devtools_authorize();
        if (seen.drop_on_line) vxui_devtools_drop_client();
    }
}

static int connect_to(int64_t port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof addr);
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons((uint16_t)port);
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

// Polls the transport until [done] holds or a second passes.
#define POLL_UNTIL(done)                                                   \
    do {                                                                   \
        for (int i_ = 0; i_ < 200 && !(done); i_++) {                      \
            vxui_devtools_poll();                                          \
            if (!(done)) usleep(5000);                                     \
        }                                                                  \
    } while (0)

// Reads what [fd] receives within a second into [buf].
static size_t read_some(int fd, char *buf, size_t cap) {
    struct pollfd p = {fd, POLLIN, 0};
    if (poll(&p, 1, 1000) <= 0) return 0;
    ssize_t n = recv(fd, buf, cap - 1, 0);
    if (n < 0) n = 0;
    buf[n] = '\0';
    return (size_t)n;
}

static void test_lines_in_and_out(void) {
    memset(&seen, 0, sizeof seen);
    vxui_devtools_set_handler(on_call, NULL);
    int64_t port = vxui_devtools_listen();
    CHECK(port > 0);
#ifdef __APPLE__
    CHECK(vxui_devtools_fd() >= 0);
#endif
    int c = connect_to(port);
    CHECK(c >= 0);
    POLL_UNTIL(seen.connects == 1);
    CHECK(seen.connects == 1);
    CHECK(vxui_devtools_connected());

    const char *two = "{\"id\":1}\r\n{\"id\":2}\n{\"id\"";
    CHECK(send(c, two, strlen(two), 0) == (ssize_t)strlen(two));
    POLL_UNTIL(seen.lines == 2);
    CHECK(seen.lines == 2);
    CHECK(strcmp(seen.last, "{\"id\":2}") == 0);
    CHECK(send(c, ":3}\n", 4, 0) == 4);
    POLL_UNTIL(seen.lines == 3);
    CHECK(strcmp(seen.last, "{\"id\":3}") == 0);

    vxui_devtools_send("{\"id\":3,\"result\":{}}");
    char buf[256];
    read_some(c, buf, sizeof buf);
    CHECK(strcmp(buf, "{\"id\":3,\"result\":{}}\n") == 0);

    close(c);
    POLL_UNTIL(seen.disconnects == 1);
    CHECK(seen.disconnects == 1);
    CHECK(!vxui_devtools_connected());
    vxui_devtools_stop();
    CHECK(vxui_devtools_fd() == -1);
}

static void test_second_client_is_busy(void) {
    memset(&seen, 0, sizeof seen);
    vxui_devtools_set_handler(on_call, NULL);
    int64_t port = vxui_devtools_listen();
    int first = connect_to(port);
    POLL_UNTIL(seen.connects == 1);
    int second = connect_to(port);
    CHECK(second >= 0);
    char buf[256] = {0};
    for (int i = 0; i < 100 && buf[0] == '\0'; i++) {
        vxui_devtools_poll();
        struct pollfd p = {second, POLLIN, 0};
        if (poll(&p, 1, 10) > 0) read_some(second, buf, sizeof buf);
    }
    CHECK(strstr(buf, "\"busy\"") != NULL);
    CHECK(seen.connects == 1);
    close(second);

    close(first);
    POLL_UNTIL(seen.disconnects == 1);
    int third = connect_to(port);
    POLL_UNTIL(seen.connects == 2);
    CHECK(seen.connects == 2);
    close(third);
    vxui_devtools_stop();
}

static void test_handler_may_drop_the_client(void) {
    memset(&seen, 0, sizeof seen);
    seen.drop_on_line = true;
    vxui_devtools_set_handler(on_call, NULL);
    int64_t port = vxui_devtools_listen();
    int c = connect_to(port);
    POLL_UNTIL(seen.connects == 1);
    const char *lines = "a\nb\n";
    CHECK(send(c, lines, strlen(lines), 0) == 4);
    POLL_UNTIL(seen.lines == 1);
    vxui_devtools_poll();
    CHECK(seen.lines == 1);
    CHECK(!vxui_devtools_connected());
    char buf[16];
    CHECK(read_some(c, buf, sizeof buf) == 0);
    close(c);
    vxui_devtools_stop();
}

// Returns whether the queue becomes readable within [ms], as the host
// would see it.
static bool queue_wakes(int ms) {
    struct pollfd p = {vxui_devtools_fd(), POLLIN, 0};
    return poll(&p, 1, ms) > 0;
}

static void test_silent_client_is_dropped(void) {
    memset(&seen, 0, sizeof seen);
    vxui_devtools_set_handler(on_call, NULL);
    hello_ms = 100;
    int64_t port = vxui_devtools_listen();
    int silent = connect_to(port);
    POLL_UNTIL(seen.connects == 1);
    CHECK(seen.connects == 1);
#ifdef __APPLE__
    // Nothing arrives, so only the timer wakes the host.
    CHECK(queue_wakes(2000));
    POLL_UNTIL(seen.disconnects == 1);
#else
    usleep(150000);
    vxui_devtools_poll();
#endif
    CHECK(seen.disconnects == 1);
    CHECK(!vxui_devtools_connected());
    char buf[256];
    read_some(silent, buf, sizeof buf);
    CHECK(strstr(buf, "\"timeout\"") != NULL);
    close(silent);

    // A client that says hello in time stays past the deadline.
    int good = connect_to(port);
    POLL_UNTIL(seen.connects == 2);
    CHECK(send(good, "hello\n", 6, 0) == 6);
    POLL_UNTIL(seen.lines == 1);
    usleep(200000);
    vxui_devtools_poll();
    CHECK(vxui_devtools_connected());
    CHECK(seen.disconnects == 1);
    close(good);
    vxui_devtools_stop();
    hello_ms = 2000;
}

static void test_long_lines_before_hello_are_refused(void) {
    static char big[HELLO_LINE * 4];
    memset(&seen, 0, sizeof seen);
    vxui_devtools_set_handler(on_call, NULL);
    int64_t port = vxui_devtools_listen();

    // A long line, complete or not, closes a client that hasn't said hello.
    for (int complete = 0; complete < 2; complete++) {
        int c = connect_to(port);
        POLL_UNTIL(vxui_devtools_connected());
        size_t n = HELLO_LINE + 10;
        memset(big, 'x', n);
        if (complete) big[n++] = '\n';
        CHECK(send(c, big, n, 0) == (ssize_t)n);
        POLL_UNTIL(!vxui_devtools_connected());
        CHECK(!vxui_devtools_connected());
        CHECK(seen.lines == 0);
        char buf[256];
        read_some(c, buf, sizeof buf);
        CHECK(strstr(buf, "\"tooLong\"") != NULL);
        close(c);
    }

    // After hello, the same line is read, even sent with the hello.
    int c = connect_to(port);
    POLL_UNTIL(vxui_devtools_connected());
    memcpy(big, "hello\n", 6);
    size_t n = 6 + sizeof big / 2;
    memset(big + 6, 'y', n - 7);
    big[n - 1] = '\n';
    CHECK(send(c, big, n, 0) == (ssize_t)n);
    POLL_UNTIL(seen.lines == 2);
    CHECK(seen.lines == 2);
    CHECK(vxui_devtools_connected());
    close(c);
    vxui_devtools_stop();
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    RUN(test_lines_in_and_out);
    RUN(test_second_client_is_busy);
    RUN(test_handler_may_drop_the_client);
    RUN(test_silent_client_is_dropped);
    RUN(test_long_lines_before_hello_are_refused);
    vxui_devtools_set_handler(NULL, NULL);
    return finish();
}
