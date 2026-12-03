// A minimal test harness shared by the runtime's C tests.
#ifndef VXUI_TESTS_CHECK_H
#define VXUI_TESTS_CHECK_H

#include <stdio.h>
#include <stdlib.h>

static int checks_run;
static int checks_failed;

// Records a failure, with its file and line, when [cond] is false.
#define CHECK(cond)                                                               \
    do {                                                                          \
        checks_run++;                                                             \
        if (!(cond)) {                                                            \
            checks_failed++;                                                      \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #cond); \
        }                                                                         \
    } while (0)

// Runs the test function [fn], printing its name.
#define RUN(fn)                              \
    do {                                     \
        int before = checks_failed;          \
        fn();                                \
        printf("%s %s\n", checks_failed == before ? "ok  " : "FAIL", #fn); \
    } while (0)

// Counts the contexts the runtime releases, standing in for the Vex runtime's
// vex_release, which these programs don't link.
static int contexts_released;
static void *last_released;

void vex_release(void *ctx);

void vex_release(void *ctx) {
    contexts_released++;
    last_released = ctx;
}

// Prints the totals and returns the exit status.
static int finish(void) {
    printf("%d checks, %d failed\n", checks_run, checks_failed);
    return checks_failed == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}

#endif
