// Runs the environment test app under the iOS host, launched in French:
// trait, keyboard and locale changes must reach the environment, and the
// colour scheme, text scale and locale must reach the screen.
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
    return root.subviews.count == 3 ? ((UILabel *)root.subviews[i]).text : nil;
}

static void after(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   block);
}

// Runs [then] once [ready] returns true, polling every 20 ms, or after
// [tries] polls.
static void when(BOOL (^ready)(void), int tries, dispatch_block_t then) {
    if (ready() || tries == 0) {
        then();
        return;
    }
    after(0.02, ^{
        when(ready, tries - 1, then);
    });
}

// Posts the notification the system sends when the keyboard moves to end
// at [top], in the root view's coordinates, with a height of [height].
static void keyboard_to(CGFloat top, CGFloat height) {
    UIView *root = vxui_ios_view(0);
    CGRect end = [root convertRect:CGRectMake(0, top, root.bounds.size.width, height)
                 toCoordinateSpace:root.window.windowScene.screen.coordinateSpace];
    NSDictionary *info = @{
        UIKeyboardFrameEndUserInfoKey : [NSValue valueWithCGRect:end],
        UIKeyboardAnimationDurationUserInfoKey : @0.25,
        UIKeyboardAnimationCurveUserInfoKey : @7,
    };
    [[NSNotificationCenter defaultCenter] postNotificationName:UIKeyboardWillChangeFrameNotification
                                                        object:nil
                                                      userInfo:info];
}

static void keyboard(void) {
    CGFloat h = vxui_ios_view(0).bounds.size.height;
    keyboard_to(h - 300, 300);
    CHECK(vxui_ios_environment().keyboard == 300);
    keyboard_to(h, 300);
    CHECK(vxui_ios_environment().keyboard == 0);
    finish();
}

static void run(void) {
    printf("%s\n", vxui_ios_dump().UTF8String);
    vxui_environment env = vxui_ios_environment();
    CHECK([text(0) isEqualToString:@"scheme: light"]);
    CHECK([text(1) isEqualToString:@"scale: 1.0"]);
    CHECK([text(2) hasPrefix:@"locale: fr"]);
    CHECK(env.text_scale == 1 && env.contrast == 0 && env.keyboard == 0);
    UIWindow *window = vxui_ios_view(0).window;
    window.traitOverrides.userInterfaceStyle = UIUserInterfaceStyleDark;
    window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategoryAccessibilityExtraLarge;
    window.traitOverrides.accessibilityContrast = UIAccessibilityContrastHigh;
    // Overrides apply at the window's next trait update, which nothing else
    // on screen may cause, so the test asks for one rather than wait.
    [window updateTraitsIfNeeded];
    when(^{ return [text(0) isEqualToString:@"scheme: dark"]; }, 250, ^{
        printf("%s\n", vxui_ios_dump().UTF8String);
        vxui_environment e = vxui_ios_environment();
        CHECK([text(0) isEqualToString:@"scheme: dark"]);
        CHECK(e.color_scheme == 1);
        CHECK(e.contrast == 1);
        CHECK(e.text_scale > 1.5);
        CHECK(text(1) != nil && ![text(1) isEqualToString:@"scale: 1.0"]);
        keyboard();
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
