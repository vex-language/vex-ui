// Runs the counter example, built by vex build as a simulator archive, on
// the UIKit backend: the real core's frames must reach the views, and a
// tap must come back to it.
#import "../vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

#include <stdio.h>
#include <stdlib.h>

void vex_start(void);
int64_t vex_poll(void);

static int checks_run, checks_failed;

#define CHECK(cond)                                                                   \
    do {                                                                              \
        checks_run++;                                                                 \
        if (!(cond)) {                                                                \
            checks_failed++;                                                          \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #cond); \
        }                                                                             \
    } while (0)

static void run(UIView *root) {
    CGSize s = root.bounds.size;
    UIEdgeInsets safe = root.safeAreaInsets;
    vxui_environment env = {s.width,    s.height,     root.traitCollection.displayScale, safe.top, safe.left,
                            safe.bottom, safe.right, 0, 1, 0, 0, 0, 0, 0};
    vxui_attach(vxui_ios_backend(root), &env, "en");
    vex_poll();
    NSString *dump = vxui_ios_dump();
    printf("%s\n", dump.UTF8String);
    NSArray<NSString *> *lines = [dump componentsSeparatedByString:@"\n"];
    CHECK(lines.count == 3);
    CHECK(lines.count == 3 && [lines[1] hasPrefix:@"  label \"Count: 0\" "]);
    CHECK(lines.count == 3 && [lines[2] hasPrefix:@"  button \"Add\" "]);
    UILabel *label = root.subviews.count == 2 ? (UILabel *)root.subviews[0] : nil;
    UIButton *button = root.subviews.count == 2 ? (UIButton *)root.subviews[1] : nil;
    CHECK([label isKindOfClass:[UILabel class]] && [label.text isEqualToString:@"Count: 0"]);
    CHECK([button isKindOfClass:[UIButton class]]);
    // The core laid them out from UIKit's measurements: the label as wide as
    // its text, the button below it, both inside the safe area.
    CGSize want = [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(label.bounds.size.width >= want.width && label.bounds.size.height >= want.height);
    CHECK(CGRectGetMinY(button.frame) >= CGRectGetMaxY(label.frame));
    CHECK(CGRectGetMinY(label.frame) >= safe.top && CGRectGetMaxY(button.frame) <= s.height - safe.bottom);

    // A tap goes through the button's action to the core, whose frame shows the new count.
    [button sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    vex_poll();
    CHECK(vxui_frame_requested());
    vxui_frame(CACurrentMediaTime());
    CHECK([label.text isEqualToString:@"Count: 1"]);
    printf("%s\n", vxui_ios_dump().UTF8String);
    printf("%d checks, %d failed\n", checks_run, checks_failed);
    exit(checks_failed == 0 ? EXIT_SUCCESS : EXIT_FAILURE);
}

// Puts a window on the scene and runs the app in it once it is laid out.
@interface CounterScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation CounterScene
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
    UIViewController *vc = [UIViewController new];
    vc.view = [VXUIContainerView new];
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(), ^{
        run(vc.view);
    });
}
@end

@interface CounterApp : UIResponder <UIApplicationDelegate>
@end

@implementation CounterApp
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [UISceneConfiguration configurationWithName:nil sessionRole:session.role];
    c.delegateClass = [CounterScene class];
    return c;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        vex_start();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([CounterApp class]));
    }
}
