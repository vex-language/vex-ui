// The iOS host: starts the Vex program, owns the app, its scene and window,
// attaches the backend to the window and drives the Vex loop and the frames
// from the main run loop. In debug simulator runs it also swaps the program
// for a new build loaded from a library, keeping the process and its window.
// Linked with a test library instead, it runs the library's tests in the
// window and exits.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>
#import <TargetConditionals.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/time.h>

#if defined(VEX_DEBUG) && TARGET_OS_SIMULATOR
#define VXUI_RELOAD 1
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#endif

#ifdef VXUI_RELOAD
static void check_control(void);
#endif

// The order of the frame observer: just before Core Animation's commit
// observer, at 2000000, so a frame is drawn in the same turn of the loop.
#define FRAME_ORDER 1999000
// The order of the idle collection observer: after Core Animation's commit.
#define IDLE_ORDER 2001000
// The time an idle collection leaves before the next vsync, for the events
// and work that start the next frame.
#define IDLE_MARGIN_NS 1000000

// The build of the program the host drives.
static const vxui_entry *core;
static CFRunLoopTimerRef pump_timer;
// The source watching the wake descriptor of [core].
static dispatch_source_t wake;
static uint64_t pumps;
// The app's phase as the environment reports it: active, inactive or
// background.
static uint8_t phase = 1;
// Whether a frame ran in this turn of the run loop.
static bool framed;
// The window's screen's fastest refresh rate.
static NSInteger max_fps;
// Whether [core] is a test library, whose tests run in place of the app.
static bool testing;
static int main_argc;
static char **main_argv;

const vxui_entry *vxui_ios_core(void) {
    return core;
}

// Returns the megabytes of memory the process uses.
static double footprint_mb(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return round((double)info.phys_footprint / 1048576 * 10) / 10;
}

// Returns the wall clock time in seconds.
static double wall_seconds(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (double)tv.tv_sec + (double)tv.tv_usec / 1e6;
}

// When the host's main started, by the wall clock.
static double main_started;

// Prints the times from the process's start to the host's main and to the
// first frame, and the memory used then, when VEXUI_LAUNCH_REPORT is set,
// for launch measurements; the first frame's views are drawn at the commit
// that ends the current turn of the run loop.
static void report_launch(void) {
    if (getenv("VEXUI_LAUNCH_REPORT") == NULL) return;
    double now = wall_seconds();
    struct kinfo_proc kp;
    size_t len = sizeof kp;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    if (sysctl(mib, 4, &kp, &len, NULL, 0) != 0) return;
    double start = (double)kp.kp_proc.p_starttime.tv_sec + (double)kp.kp_proc.p_starttime.tv_usec / 1e6;
    printf("\x1evxui {\"launch\":{\"mainMs\":%.1f,\"frameMs\":%.1f,\"footprintMB\":%.1f}}\n",
           (main_started - start) * 1000, (now - start) * 1000, footprint_mb());
    fflush(stdout);
}

// Runs the Vex tasks and timers that are ready and arms the pump timer for
// the next one.
static void pump(void) {
    pumps++;
    int64_t ms = core->poll();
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
    vxui_ios_flush_scrolls();
    if (!vxui_ios_take_delivered() && !core->frame_requested()) return;
    pump();
    if (core->frame_requested()) {
        core->frame(CACurrentMediaTime());
        vxui_ios_flush_lists();
        framed = true;
        pump();
    }
}

// Records the time of a vsync and pauses again: the link runs for one
// callback whenever the vsync phase the idle collection reads is stale.
@interface VXUIVsync : NSObject
@end

static CADisplayLink *vsync_link;
static CFTimeInterval vsync_time;

@implementation VXUIVsync
- (void)tick:(CADisplayLink *)link {
    vsync_time = link.timestamp;
    link.paused = YES;
}
@end

// Moves the collector's pause between frames: after a frame's commit, until
// shortly before the next vsync, unless another frame is already pending.
static void after_commit(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    (void)observer;
    (void)activity;
    (void)info;
    if (!framed) return;
    framed = false;
    if (phase == 2 || core->frame_requested()) return;
    // The fastest rate's vsyncs include those of every slower one.
    CFTimeInterval period = 1.0 / (double)(max_fps > 0 ? max_fps : 60);
    CFTimeInterval now = CACurrentMediaTime();
    if (vsync_link == nil) {
        vsync_link = [CADisplayLink displayLinkWithTarget:[VXUIVsync new] selector:@selector(tick:)];
        vsync_link.paused = YES;
        [vsync_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    if (vsync_time <= 0 || now - vsync_time > 1) {
        vsync_link.paused = NO;
        return;
    }
    CFTimeInterval next = vsync_time + ceil((now - vsync_time) / period) * period;
    int64_t left = (int64_t)((next - now) * 1e9) - IDLE_MARGIN_NS;
    // Measured from vex_now_ns, whose clock runs on through sleep, unlike
    // CACurrentMediaTime's.
    if (left > 0) core->collect_idle(core->now_ns() + left);
}

// Watches the wake descriptor of [core] from the main queue.
static void watch_wake(void) {
    int fd = core->wake_fd();
    if (fd < 0) return;
    // A run loop source made with CFFileDescriptor never fires for this
    // descriptor, a kqueue, so a read source on the main queue, which the
    // run loop serves in the common modes, watches it instead.
    wake = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(wake, ^{
        pump();
    });
    dispatch_resume(wake);
}

#ifdef VEX_DEBUG
// The source watching the DevTools socket of [core], while it listens.
static dispatch_source_t devtools;

// Watches the DevTools socket of [core], when its run gave it a token: a
// readable socket is served between frames, on the main queue.
static void watch_devtools(void) {
    if (core->devtools_fd == NULL) return;
    int fd = core->devtools_fd();
    if (fd < 0) return;
    devtools = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(devtools, ^{
        core->devtools_poll();
        pump();
    });
    dispatch_resume(devtools);
}
#endif

// Adds the frame observer and the pump timer to the main run loop and
// watches the wake descriptor, all in the common modes, so frames and tasks
// keep running while a scroll view or a held control runs the loop in its
// tracking mode.
static void drive_run_loop(void) {
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopObserverRef observer =
        CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, FRAME_ORDER, before_waiting, NULL);
    CFRunLoopAddObserver(loop, observer, kCFRunLoopCommonModes);
    CFRelease(observer);
    observer = CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, IDLE_ORDER, after_commit, NULL);
    CFRunLoopAddObserver(loop, observer, kCFRunLoopCommonModes);
    CFRelease(observer);
    pump_timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + 1e9, 1e9, 0, 0, timer_fired, NULL);
    CFRunLoopAddTimer(loop, pump_timer, kCFRunLoopCommonModes);
    watch_wake();
#ifdef VEX_DEBUG
    watch_devtools();
#endif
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

// Fills [sizes] with the point size of each text style for [t], display to
// caption, as the user's text size sets them.
static void text_style_sizes(UITraitCollection *t, double sizes[VXUI_TEXT_STYLES]) {
    UIFontTextStyle styles[VXUI_TEXT_STYLES] = {
        UIFontTextStyleLargeTitle, UIFontTextStyleTitle1,      UIFontTextStyleTitle2,
        UIFontTextStyleHeadline,   UIFontTextStyleBody,        UIFontTextStyleCallout,
        UIFontTextStyleSubheadline, UIFontTextStyleFootnote,   UIFontTextStyleCaption1,
    };
    for (int i = 0; i < VXUI_TEXT_STYLES; i++) {
        sizes[i] = [UIFont preferredFontForTextStyle:styles[i] compatibleWithTraitCollection:t].pointSize;
    }
}

static uint32_t flags(void) {
    uint32_t f = 0;
    if (UIAccessibilityIsReduceMotionEnabled()) f |= VXUI_ENV_REDUCE_MOTION;
    if (UIAccessibilityIsBoldTextEnabled()) f |= VXUI_ENV_BOLD_TEXT;
    if (UIAccessibilityIsReduceTransparencyEnabled()) f |= VXUI_ENV_REDUCE_TRANSPARENCY;
    if (UIAccessibilityShouldDifferentiateWithoutColor()) f |= VXUI_ENV_DIFFERENTIATE;
    return f;
}

// Returns the environment of the window whose root view is [v], with the
// traits [t], at [size].
static vxui_environment environment_of(UIView *v, UITraitCollection *t, CGSize size) {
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
    text_style_sizes(t, e.text_style_sizes);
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

// The root view controller the backend is attached to, or the first one
// made before any attach.
static __weak VXUIViewController *controller;

@implementation VXUIViewController
- (void)loadView {
    if (controller == nil) controller = self;
    self.view = [VXUIContainerView new];
    // The window shows black where nothing is drawn; the system background
    // follows light and dark mode as the launch screen does.
    self.view.backgroundColor = [UIColor systemBackgroundColor];
}

// The front stack's navigation controller sets the status bar; without
// one, the app's default does.
- (UIViewController *)childViewControllerForStatusBarStyle {
    return vxui_ios_front_stack_controller(self);
}

- (UIViewController *)childViewControllerForStatusBarHidden {
    return vxui_ios_front_stack_controller(self);
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return vxui_ios_status_bar_style(VXUI_CASE_statusBarStyle_app);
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
    if (self.attached || testing) return;
    // The core has one window: a new scene's controller takes it over from
    // the one attached, whose scene's later disconnect then detaches nothing.
    VXUIViewController *previous = controller;
    if (previous != nil && previous != self && previous.attached) {
        core->detach();
        previous.attached = NO;
    }
    controller = self;
    self.attached = YES;
    reported = environment_of(self.view, self.traitCollection, self.view.bounds.size);
    reported_locale = locale();
    max_fps = self.view.window.windowScene.screen.maximumFramesPerSecond;
    core->attach(vxui_ios_backend(self.view), &reported, reported_locale.UTF8String);
    vxui_ios_flush_lists();
    report_launch();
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
    // The controller's traits: a trait change reaches it before its view,
    // whose traits still hold the old values while the change is handled.
    vxui_environment env = environment_of(self.view, self.traitCollection, size);
    NSString *l = locale();
    if (memcmp(&env, &reported, sizeof env) == 0 && [l isEqualToString:reported_locale]) return;
    reported = env;
    reported_locale = l;
    core->environment_changed(&reported, l.UTF8String);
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
    // A focus change the core asked for moves the keyboard while its buffer
    // is applied, when the core takes no events; it hears of it after.
    if (vxui_ios_applying()) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self keyboardWillChange:note];
        });
        return;
    }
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
    core->send_event(&e, NULL, 0);
    // The frame for the new overlap runs inside the keyboard's animation,
    // so frames, insets and the scroll that keeps the focused field in view
    // move with the keyboard, with no frame of Vex work while it moves.
    double duration = e.dx;
    UIViewAnimationOptions curve = (UIViewAnimationOptions)e.flags << 16;
    [UIView animateWithDuration:duration
                          delay:0
                        options:curve | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         vxui_ios_set_animated_apply(true);
                         [self report];
                         if (core->frame_requested()) core->frame(CACurrentMediaTime());
                         vxui_ios_set_animated_apply(false);
                         vxui_ios_flush_lists();
                     }
                     completion:nil];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator
        animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
            (void)context;
            [self reportAt:size];
            if (self.attached) core->frame(CACurrentMediaTime());
            vxui_ios_flush_lists();
        }
                        completion:nil];
}
@end

static void run_tests(void);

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
    if (testing) run_tests();
#ifdef VXUI_RELOAD
    // A request written while the app was suspended may not have woken it.
    check_control();
#endif
}

- (void)sceneWillResignActive:(UIScene *)scene {
    [self setPhase:1];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    [self setPhase:2];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    VXUIViewController *vc = (VXUIViewController *)self.window.rootViewController;
    if (vc.attached) core->detach();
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

#ifdef VXUI_RELOAD
// The folder a run's tools share with the app, from VEXUI_RELOAD_DIR.
static NSString *reload_dir;
static dispatch_source_t reload_watch;
// The library [core] came from, or NULL for the build linked into the app.
static void *library;
// The newest load request carried out or ignored.
static int64_t handled = -1;
// This launch's id, from VEXUI_LAUNCH_ID, or -1 when the run gives none.
static int64_t launch_id = -1;
static bool swapping;

static double ms_since(CFTimeInterval t) {
    return round((CACurrentMediaTime() - t) * 10000) / 10;
}

// Prints [note] as a line the run reads and keeps out of the app's log.
static void tell_run(NSDictionary *note) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:note options:0 error:nil];
    if (data == nil) return;
    printf("\x1evxui %.*s\n", (int)data.length, (const char *)data.bytes);
    fflush(stdout);
}

static void reload_failed(int64_t request, NSString *message) {
    tell_run(@{@"reloadFailed" : @(request), @"message" : message});
}

// Returns the id of the request in the control file, with the library's file
// name when it asks for a load, whether the load keeps the app's state and
// the launch it was written for, -1 when it names none.
static int64_t read_control(NSString **path, bool *keep, int64_t *launch) {
    *launch = -1;
    NSData *data = [NSData dataWithContentsOfFile:[reload_dir stringByAppendingPathComponent:@"state.json"]];
    if (data == nil) return -1;
    NSDictionary *doc = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![doc isKindOfClass:[NSDictionary class]]) return -1;
    NSNumber *request = doc[@"id"];
    NSString *state = doc[@"state"];
    NSString *file = doc[@"path"];
    if (![request isKindOfClass:[NSNumber class]]) return -1;
    if ([state isEqual:@"load"] && [file isKindOfClass:[NSString class]]) *path = file;
    *keep = [doc[@"kind"] isEqual:@"reload"];
    NSNumber *written = doc[@"launch"];
    if ([written isKindOfClass:[NSNumber class]]) *launch = written.longLongValue;
    return request.longLongValue;
}

// Replaces the running program with [next], loaded from [handle]: the old
// one lets go of its views and stops, the new one starts from main and
// mounts on the same window, all in one transaction, between frames. When
// [keep], the old program's states are saved first, in memory the host owns,
// and the new one adopts them as it mounts.
static void swap_to(void *handle, const vxui_entry *next, int64_t request, double load, bool keep) {
    CFTimeInterval t = CACurrentMediaTime();
    VXUIViewController *vc = controller;
    bool attached = vc != nil && vc.attached;
    size_t saved_len = 0;
    uint8_t *saved = keep && attached ? core->save_state(&saved_len) : NULL;
    double save = ms_since(t);
    t = CACurrentMediaTime();
    [CATransaction begin];
    if (attached) core->detach();
    if (core->devtools_stop != NULL) core->devtools_stop();
    core->stop();
    if (library != NULL) dlclose(library);
    library = handle;
    core = next;
    double stop = ms_since(t);
    t = CACurrentMediaTime();
    core->start();
    watch_wake();
    watch_devtools();
    double start = ms_since(t);
    t = CACurrentMediaTime();
    if (saved != NULL) core->restore_state(saved, saved_len);
    free(saved);
    if (attached) core->attach(vxui_ios_backend(vc.view), &reported, reported_locale.UTF8String);
    vxui_ios_flush_lists();
    [CATransaction commit];
    double mount = ms_since(t);
    swapping = false;
    NSMutableDictionary *note = [@{
        @"reloaded" : @(request),
        @"pid" : @(getpid()),
        @"footprintMB" : @(footprint_mb()),
        @"ms" : @{@"save" : @(save), @"load" : @(load), @"stop" : @(stop), @"start" : @(start), @"mount" : @(mount)}
    } mutableCopy];
    if (keep) {
        NSData *json = [@(core->state_report()) dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *report = json.length > 0 ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
        if ([report isKindOfClass:[NSDictionary class]]) {
            [note addEntriesFromDictionary:report];
        } else {
            note[@"kept"] = @0;
            note[@"reset"] = @[];
        }
    }
    tell_run(note);
    pump();
    check_control();
}

static void swap_after_wake(void *handle, const vxui_entry *next, int64_t request, double ms, bool keep);

// Loads the library [file] for [request] and swaps to it once the old
// wake and DevTools sources are cancelled.
// A library that fails to load leaves the running program as it is.
static void load(int64_t request, NSString *file, bool keep) {
    CFTimeInterval t = CACurrentMediaTime();
    NSString *path = [reload_dir stringByAppendingPathComponent:file.lastPathComponent];
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        const char *e = dlerror();
        reload_failed(request, e != NULL ? @(e) : @"the library didn't load");
        return;
    }
    const vxui_entry *(*get)(void) = (const vxui_entry *(*)(void))dlsym(handle, "vxui_entry_get");
    const vxui_entry *next = get != NULL ? get() : NULL;
    if (next == NULL || next->version != VXUI_ENTRY_VERSION || !vxui_abi_compatible(VXUI_ABI, next->abi)) {
        dlclose(handle);
        reload_failed(request, @"the library was built for another version of the iOS layer");
        return;
    }
    // The running app stays as it is; only a full build can bring the
    // iOS layer to the new table.
    if (next->table_hash != VXUI_TABLE_HASH) {
        NSString *message =
            [NSString stringWithFormat:@"the library was built from op table %016llx and the iOS layer from %016llx",
                                       (unsigned long long)next->table_hash, (unsigned long long)VXUI_TABLE_HASH];
        dlclose(handle);
        tell_run(@{@"reloadFailed" : @(request), @"message" : message, @"reason" : @"table"});
        return;
    }
    double ms = ms_since(t);
    swapping = true;
    // The DevTools source is cancelled before its socket closes in the swap.
    if (devtools != nil) {
        dispatch_source_t watched = devtools;
        devtools = nil;
        dispatch_source_set_cancel_handler(watched, ^{
            swap_after_wake(handle, next, request, ms, keep);
        });
        dispatch_source_cancel(watched);
        return;
    }
    swap_after_wake(handle, next, request, ms, keep);
}

// Swaps to [next] once the old wake source is cancelled, so its descriptor
// is closed only after that.
static void swap_after_wake(void *handle, const vxui_entry *next, int64_t request, double ms, bool keep) {
    if (wake == nil) {
        swap_to(handle, next, request, ms, keep);
        return;
    }
    dispatch_source_t old = wake;
    wake = nil;
    dispatch_source_set_cancel_handler(old, ^{
        swap_to(handle, next, request, ms, keep);
    });
    dispatch_source_cancel(old);
}

// Carries out the control file's request when it is new.
static void check_control(void) {
    if (swapping) return;
    NSString *file = nil;
    bool keep = false;
    int64_t launch = -1;
    int64_t request = read_control(&file, &keep, &launch);
    if (file == nil || request <= handled) return;
    if (launch_id >= 0 && launch != launch_id) return;
    handled = request;
    load(request, file, keep);
}

// Watches the run's folder for new requests, when the app runs under one.
// A request already there at launch belongs to an earlier process, unless
// it was written for this launch.
static void watch_reloads(void) {
    const char *dir = getenv("VEXUI_RELOAD_DIR");
    if (dir == NULL) return;
    reload_dir = @(dir);
    const char *id = getenv("VEXUI_LAUNCH_ID");
    if (id != NULL) launch_id = strtoll(id, NULL, 10);
    NSString *ignored = nil;
    bool keep = false;
    int64_t launch = -1;
    int64_t request = read_control(&ignored, &keep, &launch);
    handled = launch_id >= 0 && launch == launch_id ? -1 : request;
    int fd = open(dir, O_EVTONLY);
    if (fd < 0) return;
    reload_watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE,
                                          dispatch_get_main_queue());
    dispatch_source_set_event_handler(reload_watch, ^{
        check_control();
    });
    dispatch_source_set_cancel_handler(reload_watch, ^{
        close(fd);
    });
    dispatch_resume(reload_watch);
}
#endif

uint64_t vxui_ios_pump_count(void) {
    return pumps;
}

// The test host: the window's root view holds each tester's views, and every
// buffer the backend applies goes on to the tests, which check it.
static void (*test_applied)(const uint8_t *buf, size_t len);
static const vxui_backend *test_backend;
static vxui_backend checked_backend;
static char *read_back;
static NSMutableArray<NSString *> *opened_urls;
static char *opened_text;

static void test_open_url(NSString *url) {
    [opened_urls addObject:url];
}

static void checked_apply(void *ctx, const uint8_t *buf, size_t len) {
    test_backend->apply(ctx, buf, len);
    if (test_applied != NULL) test_applied(buf, len);
}

static void test_attach(void (*applied)(const uint8_t *buf, size_t len)) {
    UIView *root = controller.view;
    core->detach();
    for (UIView *v in [root.subviews copy]) [v removeFromSuperview];
    [root endEditing:YES];
    test_applied = applied;
    opened_urls = [NSMutableArray array];
    vxui_ios_set_url_handler(test_open_url);
    test_backend = vxui_ios_backend(root);
    checked_backend = *test_backend;
    checked_backend.apply = checked_apply;
    // The keyboard a previous test brought up is no part of this one.
    keyboard = 0;
    // Tests read the views back at once, so scrolls and stacks land at once.
    vxui_ios_set_scroll_animations(false);
    vxui_ios_set_stack_animations(false);
    reported = environment_of(root, root.traitCollection, root.bounds.size);
    reported_locale = locale();
    core->attach(&checked_backend, &reported, reported_locale.UTF8String);
    vxui_ios_flush_lists();
}

static bool test_tap(uint32_t id) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_tap(v);
}

static bool test_enter_text(uint32_t id, const char *text, size_t len) {
    UIView *v = vxui_ios_view(id);
    NSString *s = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] ?: @"";
    return v != nil && id != 0 && vxui_ios_enter_text(v, s);
}

static bool test_tap_link(uint32_t id, int64_t index) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_tap_link(v, (NSInteger)index);
}

static bool test_change_value(uint32_t id, double value, uint8_t phase) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_touch_value(v, value, phase);
}

static bool test_choose_menu(uint32_t id, int64_t index) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_choose_menu(v, (NSInteger)index);
}

static bool test_focus(uint32_t id) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_focus(v);
}

static bool test_scroll(uint32_t id, double x, double y) {
    UIView *v = vxui_ios_view(id);
    return v != nil && vxui_ios_drag_scroll(v, CGPointMake(x, y));
}

static bool test_submit(uint32_t id) {
    UIView *v = vxui_ios_view(id);
    return v != nil && id != 0 && vxui_ios_submit(v);
}

// Reports a keyboard of [height] as its notification does, with the
// system's usual duration and curve.
static void test_show_keyboard(double height) {
    if (height == keyboard) return;
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.kind = VXUI_EVENT_keyboard;
    e.phase = keyboard == 0 ? VXUI_PHASE_began : height == 0 ? VXUI_PHASE_ended : VXUI_PHASE_changed;
    e.value = height;
    e.dx = 0.25;
    e.flags = UIViewAnimationCurveEaseInOut;
    e.time = CACurrentMediaTime();
    keyboard = height;
    core->send_event(&e, NULL, 0);
    UIView *root = controller.view;
    reported = environment_of(root, root.traitCollection, root.bounds.size);
    core->environment_changed(&reported, reported_locale.UTF8String);
}

static const char *test_opened_urls(void) {
    free(opened_text);
    opened_text = strdup([opened_urls ?: @[] componentsJoinedByString:@"\n"].UTF8String);
    return opened_text;
}

static const char *test_read_back(void) {
    vxui_ios_settle_lists();
    free(read_back);
    read_back = strdup(vxui_ios_dump_ids().UTF8String);
    return read_back;
}

// Runs the main run loop until the image reads and decodes started have
// landed, layout starting the decodes of views that need one, for at most
// [seconds].
static bool test_wait_images(double seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    for (;;) {
        [controller.view layoutIfNeeded];
        if (vxui_ios_images_pending() == 0) return true;
        if ([deadline timeIntervalSinceNow] <= 0) return false;
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

// Returns the ARGB colour the window draws at [x], [y], from a snapshot of
// the views as the screen shows them.
static int64_t test_pixel(double x, double y) {
    UIView *v = controller.view;
    [v layoutIfNeeded];
    uint8_t rgba[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef g = CGBitmapContextCreate(rgba, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    // UIKit draws with y growing downwards.
    CGContextTranslateCTM(g, 0, 1);
    CGContextScaleCTM(g, 1, -1);
    UIGraphicsPushContext(g);
    [v drawViewHierarchyInRect:CGRectMake(-x, -y, v.bounds.size.width, v.bounds.size.height) afterScreenUpdates:YES];
    UIGraphicsPopContext();
    CGContextRelease(g);
    CGColorSpaceRelease(space);
    return ((int64_t)rgba[3] << 24) | ((int64_t)rgba[0] << 16) | ((int64_t)rgba[1] << 8) | rgba[2];
}

static bool test_back(void) {
    return vxui_ios_back();
}

static bool test_swipe_back(bool completes) {
    return vxui_ios_swipe_back(completes);
}

static const vxui_test_host test_host = {
    test_attach, test_tap,           test_enter_text, test_tap_link,   test_change_value,
    test_focus,  test_submit,        test_show_keyboard, test_scroll,    test_choose_menu, test_read_back, test_opened_urls,
    test_wait_images, test_pixel, test_back, test_swipe_back};

// Runs the tests once the scene is active, on the main thread with the run
// loop waiting, so frames run only when a test pumps them. Prints the exit
// status as a note for the run, since simctl doesn't report it, and exits.
static void run_tests(void) {
    static bool started;
    if (started) return;
    started = true;
    // A run loop block rather than the main queue's, so the main queue's
    // work, such as UIKit's transitions, runs while a test spins the loop.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
        core->test_host(&test_host);
        int status = core->test_main(main_argc, main_argv);
        fflush(stdout);
        printf("\x1evxui {\"testExit\":%d}\n", status);
        fflush(stdout);
        exit(status);
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

int vxui_ios_main(int argc, char *argv[]) {
    @autoreleasepool {
        main_started = wall_seconds();
        main_argc = argc;
        main_argv = argv;
        core = vxui_entry_get();
        // Inline rather than vxui_abi_compatible, which a release library doesn't export.
        if (core->version != VXUI_ENTRY_VERSION || core->abi >> 16 != VXUI_ABI_MAJOR ||
            (core->abi & 0xffffu) > VXUI_ABI_MINOR || core->table_hash != VXUI_TABLE_HASH) {
            fprintf(stderr,
                    "vxui: the iOS layer (ABI %u.%u, table %016llx) and the program's library were built from "
                    "different Vex UI SDKs; build the app again\n",
                    (unsigned)VXUI_ABI_MAJOR, (unsigned)VXUI_ABI_MINOR, (unsigned long long)VXUI_TABLE_HASH);
            abort();
        }
        testing = core->start == NULL;
        if (!testing) {
            core->start();
            drive_run_loop();
#ifdef VXUI_RELOAD
            watch_reloads();
#endif
        }
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([VXUIAppDelegate class]));
    }
}
