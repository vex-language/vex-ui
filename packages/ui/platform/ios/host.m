// The iOS host: starts the Vex program, owns the app, its scene and window,
// attaches the backend to the window and drives the Vex loop and the frames
// from the main run loop.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>
#include <stdio.h>

void vex_start(void);
int64_t vex_poll(void);
int vex_wake_fd(void);

// The order of the frame observer: just before Core Animation's commit
// observer, at 2000000, so a frame is drawn in the same turn of the loop.
#define FRAME_ORDER 1999000

static CFRunLoopTimerRef pump_timer;
// The source watching the wake descriptor, kept for the app's lifetime.
static dispatch_source_t wake;
static uint64_t pumps;
// The app's phase as the environment reports it: active, inactive or
// background.
static uint8_t phase = 1;

// Runs the Vex tasks and timers that are ready and arms the pump timer for
// the next one.
static void pump(void) {
    pumps++;
    int64_t ms = vex_poll();
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    CFRunLoopTimerSetNextFireDate(pump_timer, ms < 0 ? now + 1e9 : now + (double)ms / 1000.0);
}

static void timer_fired(CFRunLoopTimerRef timer, void *info) {
    (void)timer;
    (void)info;
    pump();
}

// Pumps and runs a requested frame, at the end of every turn of the loop
// that delivered an event or requested a frame. Other turns, which UIKit
// takes for its own work, leave Vex alone: timers and work from other
// threads arrive through the pump timer and the wake descriptor.
static void before_waiting(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    (void)observer;
    (void)activity;
    (void)info;
    if (!vxui_ios_take_delivered() && !vxui_frame_requested()) return;
    pump();
    if (vxui_frame_requested()) {
        vxui_frame(CACurrentMediaTime());
        pump();
    }
}

// Adds the frame observer and the pump timer to the main run loop and
// watches the wake descriptor from the main queue, all in the common modes,
// so frames and tasks keep running while a scroll view or a held control
// runs the loop in its tracking mode.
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
        // A run loop source made with CFFileDescriptor never fires for this
        // descriptor, a kqueue, so a read source on the main queue, which the
        // run loop serves in the common modes, watches it instead.
        wake = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(wake, ^{
            pump();
        });
        dispatch_resume(wake);
    }
    pump();
}

// The keyboard's overlap with the root view, from its last notification.
static double keyboard;
// The environment and locale reported last.
static vxui_environment reported;
static NSString *reported_locale;

// Returns the text scale for [t]: how much the user's text size scales the
// default 16-point text.
static double text_scale(UITraitCollection *t) {
    return [[UIFontMetrics defaultMetrics] scaledValueForValue:16 compatibleWithTraitCollection:t] / 16;
}

static uint32_t flags(void) {
    uint32_t f = 0;
    if (UIAccessibilityIsReduceMotionEnabled()) f |= VXUI_ENV_REDUCE_MOTION;
    if (UIAccessibilityIsBoldTextEnabled()) f |= VXUI_ENV_BOLD_TEXT;
    if (UIAccessibilityIsReduceTransparencyEnabled()) f |= VXUI_ENV_REDUCE_TRANSPARENCY;
    if (UIAccessibilityShouldDifferentiateWithoutColor()) f |= VXUI_ENV_DIFFERENTIATE;
    return f;
}

// Returns the environment of the window whose root view is [v], at [size].
static vxui_environment environment_of(UIView *v, CGSize size) {
    UITraitCollection *t = v.traitCollection;
    UIEdgeInsets safe = v.safeAreaInsets;
    vxui_environment e;
    // Zeroed whole, padding included, so environments compare with memcmp.
    memset(&e, 0, sizeof e);
    e.width = size.width;
    e.height = size.height;
    e.scale = t.displayScale > 0 ? t.displayScale : 1;
    e.safe_top = safe.top;
    e.safe_left = safe.left;
    e.safe_bottom = safe.bottom;
    e.safe_right = safe.right;
    e.keyboard = keyboard;
    e.text_scale = text_scale(t);
    e.color_scheme = t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
    e.contrast = t.accessibilityContrast == UIAccessibilityContrastHigh ? 1 : 0;
    e.direction = v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft ? 1 : 0;
    e.phase = phase;
    e.flags = flags();
    return e;
}

static NSString *locale(void) {
    return NSLocale.preferredLanguages.firstObject ?: @"en";
}

vxui_environment vxui_ios_environment(void) {
    return reported;
}

// The root view controller: its view is the backend's root, id 0, filling
// the window.
@interface VXUIViewController : UIViewController
@property(nonatomic) BOOL attached;
@end

@implementation VXUIViewController
- (void)loadView {
    self.view = [VXUIContainerView new];
    // The window shows black where nothing is drawn; the system background
    // follows light and dark mode as the launch screen does.
    self.view.backgroundColor = [UIColor systemBackgroundColor];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    NSArray<UITrait> *traits = @[
        UITraitUserInterfaceStyle.class, UITraitPreferredContentSizeCategory.class, UITraitAccessibilityContrast.class,
        UITraitLayoutDirection.class, UITraitDisplayScale.class
    ];
    [self registerForTraitChanges:traits withAction:@selector(report)];
    NSNotificationCenter *c = [NSNotificationCenter defaultCenter];
    [c addObserver:self
          selector:@selector(keyboardWillChange:)
              name:UIKeyboardWillChangeFrameNotification
            object:nil];
    NSArray<NSNotificationName> *names = @[
        NSCurrentLocaleDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification,
        UIAccessibilityBoldTextStatusDidChangeNotification, UIAccessibilityReduceTransparencyStatusDidChangeNotification,
        UIAccessibilityShouldDifferentiateWithoutColorDidChangeNotification
    ];
    for (NSNotificationName name in names) [c addObserver:self selector:@selector(report) name:name object:nil];
}

- (void)viewIsAppearing:(BOOL)animated {
    [super viewIsAppearing:animated];
    if (self.attached) return;
    self.attached = YES;
    reported = environment_of(self.view, self.view.bounds.size);
    reported_locale = locale();
    vxui_attach(vxui_ios_backend(self.view), &reported, reported_locale.UTF8String);
#ifdef VEX_DEBUG
    // Tells a run that the first frame is committed, which ends its restart
    // timing; the run keeps the line out of the app's log.
    printf("\x1evxui {\"frame\":1}\n");
    fflush(stdout);
#endif
    // The first frame's effects may have started tasks.
    pump();
}

// Reports the environment at [size] when it or the locale changed.
- (void)reportAt:(CGSize)size {
    if (!self.attached) return;
    vxui_environment env = environment_of(self.view, size);
    NSString *l = locale();
    if (memcmp(&env, &reported, sizeof env) == 0 && [l isEqualToString:reported_locale]) return;
    reported = env;
    reported_locale = l;
    vxui_environment_changed(&reported, l.UTF8String);
    pump();
}

- (void)report {
    [self reportAt:self.view.bounds.size];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self report];
}

// Sends the keyboard event with the system's duration and curve, then the
// environment holding the new overlap, so the layout that follows can move
// with the keyboard.
- (void)keyboardWillChange:(NSNotification *)note {
    UIView *v = self.view;
    CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    UIScreen *screen = v.window.windowScene.screen;
    CGRect frame = screen != nil ? [v convertRect:end fromCoordinateSpace:screen.coordinateSpace] : end;
    double overlap = CGRectIsEmpty(frame) ? 0 : fmax(0, CGRectGetMaxY(v.bounds) - CGRectGetMinY(frame));
    if (overlap == keyboard || !self.attached) {
        keyboard = overlap;
        return;
    }
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.kind = VXUI_EVENT_keyboard;
    e.phase = keyboard == 0 ? VXUI_PHASE_began : overlap == 0 ? VXUI_PHASE_ended : VXUI_PHASE_changed;
    e.value = overlap;
    e.dx = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    e.flags = (uint8_t)[note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    e.time = CACurrentMediaTime();
    keyboard = overlap;
    vxui_send_event(&e, NULL, 0);
    [self report];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator
        animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            (void)context;
            [self reportAt:size];
            if (self.attached) vxui_frame(CACurrentMediaTime());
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

uint64_t vxui_ios_pump_count(void) {
    return pumps;
}

int vxui_ios_main(int argc, char *argv[]) {
    @autoreleasepool {
        vex_start();
        drive_run_loop();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VXUIAppDelegate class]));
    }
}
