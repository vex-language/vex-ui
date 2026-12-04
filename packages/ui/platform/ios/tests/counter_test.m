// Runs the counter example, built by vex build as a simulator archive, under
// the iOS host: its frames must reach the views on their own, after a tap
// and while the run loop is in its tracking mode.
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

static UILabel *label(void) {
    UIView *root = vxui_ios_view(0);
    return root.subviews.count == 2 ? (UILabel *)root.subviews[0] : nil;
}

static UIButton *button(void) {
    UIView *root = vxui_ios_view(0);
    return root.subviews.count == 2 ? (UIButton *)root.subviews[1] : nil;
}

static void check_first_frame(void) {
    UIView *root = vxui_ios_view(0);
    NSString *dump = vxui_ios_dump();
    printf("%s\n", dump.UTF8String);
    NSArray<NSString *> *lines = [dump componentsSeparatedByString:@"\n"];
    CHECK(lines.count == 3);
    CHECK(lines.count == 3 && [lines[1] hasPrefix:@"  label \"Count: 0\" "]);
    CHECK(lines.count == 3 && [lines[2] hasPrefix:@"  button \"Add\" fontSize=17 traits=button on=tap "]);
    UILabel *l = label();
    UIButton *b = button();
    CHECK([l isKindOfClass:[UILabel class]] && [b isKindOfClass:[UIButton class]]);
    CHECK(root.window != nil && CGRectEqualToRect(root.frame, root.window.bounds));
    // The core laid them out from UIKit's measurements: the label as wide as
    // its text, the button below it, both inside the safe area.
    CGSize want = [l sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    UIEdgeInsets safe = root.safeAreaInsets;
    CHECK(l.bounds.size.width >= want.width && l.bounds.size.height >= want.height);
    CHECK(CGRectGetMinY(b.frame) >= CGRectGetMaxY(l.frame));
    CHECK(CGRectGetMinY(l.frame) >= safe.top && CGRectGetMaxY(b.frame) <= root.bounds.size.height - safe.bottom);
}

static void run(void) {
    check_first_frame();

    // A tap while the loop runs in its tracking mode, as during a scroll or
    // a held control: the frame observer is in the common modes, so the new
    // count is on screen before the loop leaves that mode.
    [button() sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    CHECK(vxui_frame_requested());
    CFRunLoopRunInMode((__bridge CFStringRef)UITrackingRunLoopMode, 0.2, false);
    CHECK([label().text isEqualToString:@"Count: 1"]);
    CHECK(!vxui_frame_requested());

    // A tap in the default mode: the next turn of the loop runs the frame.
    [button() sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CHECK([label().text isEqualToString:@"Count: 2"]);
        printf("%s\n", vxui_ios_dump().UTF8String);
        finish();
    });
}

// Runs the checks once the first frame is on screen, or fails after 20 s.
static void wait_for_first_frame(int tries) {
    if (label() != nil) {
        run();
        return;
    }
    if (tries == 0) {
        CHECK(!"the first frame never reached the window");
        finish();
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        wait_for_first_frame(tries - 1);
    });
}

int main(int argc, char *argv[]) {
    // The host does everything else; the checks start when the scene connects.
    [[NSNotificationCenter defaultCenter] addObserverForName:UISceneWillConnectNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
                                                      (void)note;
                                                      wait_for_first_frame(400);
                                                  }];
    return vxui_ios_main(argc, argv);
}
