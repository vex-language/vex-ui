// The iOS host: starts the Vex program, owns the app, its scene and window,
// attaches the backend to the window and drives the Vex loop and the frames
// from the main run loop.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

void vex_start(void);
int64_t vex_poll(void);
int vex_wake_fd(void);

// The order of the frame observer: just before Core Animation's commit
// observer, at 2000000, so a frame is drawn in the same turn of the loop.
#define FRAME_ORDER 1999000

static CFRunLoopTimerRef pump_timer;
// The app's phase as the environment reports it: active, inactive or
// background.
static uint8_t phase = 1;

// Runs the Vex tasks and timers that are ready and arms the pump timer for
// the next one.
static void pump(void) {
    int64_t ms = vex_poll();
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    CFRunLoopTimerSetNextFireDate(pump_timer, ms < 0 ? now + 1e9 : now + (double)ms / 1000.0);
}

static void timer_fired(CFRunLoopTimerRef timer, void *info) {
    (void)timer;
    (void)info;
    pump();
}

static void before_waiting(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    (void)observer;
    (void)activity;
    (void)info;
    pump();
    if (vxui_frame_requested()) {
        vxui_frame(CACurrentMediaTime());
        pump();
    }
}

static void woken(CFFileDescriptorRef fd, CFOptionFlags flags, void *info) {
    (void)flags;
    (void)info;
    pump();
    CFFileDescriptorEnableCallBacks(fd, kCFFileDescriptorReadCallBack);
}

// Adds the frame observer, the pump timer and the wake descriptor to the
// main run loop, all in the common modes, so frames and tasks keep running
// while a scroll view or a held control runs the loop in its tracking mode.
static void drive_run_loop(void) {
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopObserverRef observer =
        CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, FRAME_ORDER, before_waiting, NULL);
    CFRunLoopAddObserver(loop, observer, kCFRunLoopCommonModes);
    CFRelease(observer);
    pump_timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 1e9, 1e9, 0, 0, timer_fired, NULL);
    CFRunLoopAddTimer(loop, pump_timer, kCFRunLoopCommonModes);
    int fd = vex_wake_fd();
    if (fd >= 0) {
        CFFileDescriptorRef wake = CFFileDescriptorCreate(NULL, fd, false, woken, NULL);
        CFFileDescriptorEnableCallBacks(wake, kCFFileDescriptorReadCallBack);
        CFRunLoopSourceRef source = CFFileDescriptorCreateRunLoopSource(NULL, wake, 0);
        CFRunLoopAddSource(loop, source, kCFRunLoopCommonModes);
        CFRelease(source);
        CFRelease(wake);
    }
    pump();
}

// Returns the environment of the window whose root view is [v], at [size].
static vxui_environment environment_of(UIView *v, CGSize size) {
    UITraitCollection *t = v.traitCollection;
    UIEdgeInsets safe = v.safeAreaInsets;
    vxui_environment e = {0};
    e.width = size.width;
    e.height = size.height;
    e.scale = t.displayScale > 0 ? t.displayScale : 1;
    e.safe_top = safe.top;
    e.safe_left = safe.left;
    e.safe_bottom = safe.bottom;
    e.safe_right = safe.right;
    e.text_scale = 1;
    e.color_scheme = t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
    e.direction = v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 : 0;
    e.phase = phase;
    return e;
}

static const char *locale(void) {
    return (NSLocale.preferredLanguages.firstObject ?: @"en").UTF8String;
}

// The root view controller: its view is the backend's root, id 0, filling
// the window.
@interface VXUIViewController : UIViewController
@property(nonatomic) BOOL attached;
@end

@implementation VXUIViewController
- (void)loadView {
    self.view = [VXUIContainerView new];
}

- (void)viewIsAppearing:(BOOL)animated {
    [super viewIsAppearing:animated];
    if (self.attached) return;
    self.attached = YES;
    vxui_environment env = environment_of(self.view, self.view.bounds.size);
    vxui_attach(vxui_ios_backend(self.view), &env, locale());
}

- (void)report {
    if (!self.attached) return;
    vxui_environment env = environment_of(self.view, self.view.bounds.size);
    vxui_environment_changed(&env, locale());
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self report];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator
        animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            (void)context;
            if (!self.attached) return;
            vxui_environment env = environment_of(self.view, size);
            vxui_environment_changed(&env, locale());
            vxui_frame(CACurrentMediaTime());
        }
                        completion:nil];
}
@end

// The scene delegate: a window for the one scene, and the app's phases.
@interface VXUISceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation VXUISceneDelegate
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [VXUIViewController new];
    [self.window makeKeyAndVisible];
}

- (void)setPhase:(uint8_t)p {
    phase = p;
    [(VXUIViewController *)self.window.rootViewController report];
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    [self setPhase:0];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    [self setPhase:1];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    [self setPhase:2];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    VXUIViewController *vc = (VXUIViewController *)self.window.rootViewController;
    if (vc.attached) vxui_detach();
    vc.attached = NO;
    self.window = nil;
}
@end

// The app delegate, which names the scene delegate in code so the
// Info.plist names no classes.
@interface VXUIAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation VXUIAppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [UISceneConfiguration configurationWithName:nil sessionRole:session.role];
    c.delegateClass = [VXUISceneDelegate class];
    return c;
}
@end

int vxui_ios_main(int argc, char *argv[]) {
    @autoreleasepool {
        vex_start();
        drive_run_loop();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VXUIAppDelegate class]));
    }
}
