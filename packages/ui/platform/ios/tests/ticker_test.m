// Runs the ticker test app under the iOS host: a Vex timer and a worker
// isolate's message must each reach the screen with no touch while the run
// loop sleeps, and the settled app must stop waking.
#import "../vxui_ios.h"

#include <stdio.h>
#include <stdlib.h>

static int checks_run, checks_failed;

#define CHECK(cond)                                                                   \
    do {                                                                              \
        checks_run++;                                                                 \
        if (!(cond)) {                                                                \
            checks_failed++;                                                          \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #cond); \
        }                                                                             \
    } while (0)

static void finish(void) {
    printf("%d checks, %d failed\n", checks_run, checks_failed);
    exit(checks_failed == 0 ? EXIT_SUCCESS : EXIT_FAILURE);
}

static NSString *text(NSUInteger i) {
    UIView *root = vxui_ios_view(0);
    return root.subviews.count == 2 ? ((UILabel *)root.subviews[i]).text : nil;
}

static void after(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   block);
}

// Leaves the loop alone for a second, long enough for the 200 ms timer and
// the worker's 400 ms sleep, so only the pump timer and the wake descriptor
// can wake it; then checks the idle app for another second.
static void run(void) {
    printf("%s\n", vxui_ios_dump().UTF8String);
    CHECK([text(0) isEqualToString:@"timer: waiting"]);
    CHECK([text(1) isEqualToString:@"worker: waiting"]);
    uint64_t start = vxui_ios_pump_count();
    after(1.0, ^{
        printf("%s\n", vxui_ios_dump().UTF8String);
        CHECK([text(0) isEqualToString:@"timer: fired"]);
        CHECK([text(1) isEqualToString:@"worker: done"]);
        CHECK(vxui_ios_pump_count() > start);
        uint64_t settled = vxui_ios_pump_count();
        after(1.0, ^{
            uint64_t idle = vxui_ios_pump_count() - settled;
            printf("pumps while idle for 1 s: %llu\n", (unsigned long long)idle);
            CHECK(idle < 5);
            finish();
        });
    });
}

// Runs the checks once the first frame is on screen, or fails after 20 s.
static void wait_for_first_frame(int tries) {
    if (text(0) != nil) {
        run();
        return;
    }
    if (tries == 0) {
        CHECK(!"the first frame never reached the window");
        finish();
    }
    after(0.02, ^{
        wait_for_first_frame(tries - 1);
    });
}

int main(int argc, char *argv[]) {
    [[NSNotificationCenter defaultCenter] addObserverForName:UISceneWillConnectNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
                                                      (void)note;
                                                      wait_for_first_frame(1000);
                                                  }];
    return vxui_ios_main(argc, argv);
}
