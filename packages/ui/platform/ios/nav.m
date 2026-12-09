// Navigation stacks: a navigation controller for each navStack, holding a
// controller for each of its screens, whose stack is made to match the
// screens the core inserted once each buffer is applied.
#import "vxui_ios.h"

#import <objc/runtime.h>

@class VXUIStackView;

// The controller of a screen: its view holds the screen's views, and it
// keeps only the bar properties the core set.
@interface VXUIScreenController : UIViewController
@property(nonatomic, copy) NSString *screenTitle;
// The titleDisplay case set.
@property(nonatomic) uint32_t display;
@property(nonatomic) BOOL barHidden;
// The statusBarStyle, statusBarAnimation and navBarStyle cases set, and
// whether the status bar is hidden.
@property(nonatomic) uint32_t statusStyle;
@property(nonatomic) uint32_t statusAnimation;
@property(nonatomic) uint32_t navStyle;
@property(nonatomic) BOOL statusHidden;
@property(nonatomic, weak) VXUIStackView *stack;
// The geometry last reported, valid while [hasReported].
@property(nonatomic) vxui_screen_geometry reported;
@property(nonatomic) BOOL hasReported;
// The content whose size is held at zero while the screen appears, and
// that size.
@property(nonatomic, weak) UIScrollView *heldContent;
@property(nonatomic) CGSize heldSize;
@end

// The view of a navStack, holding its navigation controller's view at its
// bounds, and the screens inserted into it, bottom first.
@interface VXUIStackView : VXUIContainerView <UINavigationControllerDelegate>
@property(nonatomic, readonly) UINavigationController *controller;
@property(nonatomic, readonly) NSMutableArray<VXUIScreenController *> *screens;
// The controllers last given to the navigation controller, or confirmed
// after a pop it made.
@property(nonatomic, copy) NSArray<UIViewController *> *applied;
// Whether the screens changed since the stack was last made to match them.
@property(nonatomic) BOOL dirty;
// Whether the next change applies without a transition.
@property(nonatomic) BOOL skip;
// The interaction a test drives through a swipe back, or nil.
@property(nonatomic, strong) UIPercentDrivenInteractiveTransition *driver;
- (void)flush;
- (void)checkPop;
- (void)fitScreens;
@end

// A navigation controller whose top screen sets the status bar.
@interface VXUINavigationController : UINavigationController
@end

@implementation VXUINavigationController
- (UIViewController *)childViewControllerForStatusBarStyle {
    return self.topViewController;
}

- (UIViewController *)childViewControllerForStatusBarHidden {
    return self.topViewController;
}
@end

// The animation of a swipe back a test drives: the top screen slides out
// over the one below.
@interface VXUISlideBack : NSObject <UIViewControllerAnimatedTransitioning>
@end

static char controllerKey;
static bool animations = true;
// The stacks changed by the buffer being applied.
static NSMutableArray<VXUIStackView *> *pending;
// Set while a sizing bar is laid out.
static bool measuring;

void vxui_ios_set_stack_animations(bool on) {
    animations = on;
}

static VXUIScreenController *screen_of(UIView *v) {
    id c = objc_getAssociatedObject(v, &controllerKey);
    return [c isKindOfClass:[VXUIScreenController class]] ? c : nil;
}

static bool live(UIView *v) {
    uint32_t id = (uint32_t)v.tag;
    return id != 0 && vxui_ios_view(id) == v;
}

static void queue(VXUIStackView *s) {
    if (pending == nil) pending = [NSMutableArray array];
    if (![pending containsObject:s]) [pending addObject:s];
}

// Returns whether [c], at [index] in its stack, shows a large title.
static bool large_title(VXUIScreenController *c, NSUInteger index) {
    if (c.display == VXUI_CASE_titleDisplay_automatic) return index == 0;
    return c.display == VXUI_CASE_titleDisplay_large;
}

static void set_title_mode(VXUIScreenController *c, NSUInteger index) {
    UINavigationItemLargeTitleDisplayMode m =
        large_title(c, index) ? UINavigationItemLargeTitleDisplayModeAlways : UINavigationItemLargeTitleDisplayModeNever;
    if (c.navigationItem.largeTitleDisplayMode != m) c.navigationItem.largeTitleDisplayMode = m;
}

// Returns the nearest controller of the views around [v].
static UIViewController *controller_around(UIView *v) {
    for (UIResponder *r = v.superview; r != nil; r = r.nextResponder) {
        if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
    }
    return nil;
}

// The heights of bars measured, by title, display and the traits and width
// they were measured at.
static NSMutableDictionary<NSString *, NSNumber *> *bar_heights;

// Returns the height a visible bar adds to the top inset of a screen titled
// [title], with a large title when [large], in a stack [width] wide: what a
// sizing bar, laid out hidden in the window, takes.
static double bar_height(NSString *title, bool large, double width) {
    UIView *root = vxui_ios_view(0);
    UITraitCollection *t = root.traitCollection;
    NSString *key = [NSString stringWithFormat:@"%d %g %@ %ld %ld %@", large, width, t.preferredContentSizeCategory,
                                               (long)t.verticalSizeClass, (long)t.horizontalSizeClass, title];
    NSNumber *known = bar_heights[key];
    if (known != nil) return known.doubleValue;
    UIViewController *parent = [root.nextResponder isKindOfClass:[UIViewController class]]
                                   ? (UIViewController *)root.nextResponder
                                   : controller_around(root);
    if (parent == nil || root.window == nil) {
        // The system's metrics, for a backend with no window yet.
        if (@available(iOS 26.0, *)) return large ? 106.0 + 2.0 / 3.0 : 54;
        return large ? 96 : 44;
    }
    measuring = true;
    UINavigationController *n = [UINavigationController new];
    n.navigationBar.prefersLargeTitles = YES;
    UIViewController *c = [UIViewController new];
    c.navigationItem.title = title;
    c.navigationItem.largeTitleDisplayMode =
        large ? UINavigationItemLargeTitleDisplayModeAlways : UINavigationItemLargeTitleDisplayModeNever;
    n.viewControllers = @[ c ];
    n.view.hidden = YES;
    n.view.frame = CGRectMake(0, 0, width, root.bounds.size.height);
    [parent addChildViewController:n];
    [root addSubview:n.view];
    [n didMoveToParentViewController:parent];
    [n.view layoutIfNeeded];
    double h = fmax(0, c.view.safeAreaInsets.top - n.view.safeAreaInsets.top);
    [n willMoveToParentViewController:nil];
    [n.view removeFromSuperview];
    [n removeFromParentViewController];
    measuring = false;
    if (bar_heights == nil) bar_heights = [NSMutableDictionary dictionary];
    bar_heights[key] = @(h);
    return h;
}

// Returns the geometry a screen titled [title] gets inside [container]:
// its bar, unless [hidden], comes off the top inset.
static vxui_screen_geometry screen_geometry(NSString *title, bool large, bool hidden,
                                            const vxui_screen_geometry *container) {
    vxui_screen_geometry g = *container;
    if (!hidden) g.safe_top += bar_height(title, large, container->width);
    return g;
}

static bool same_geometry(const vxui_screen_geometry *a, const vxui_screen_geometry *b) {
    return fabs(a->width - b->width) < 0.01 && fabs(a->height - b->height) < 0.01 &&
           fabs(a->safe_top - b->safe_top) < 0.01 && fabs(a->safe_left - b->safe_left) < 0.01 &&
           fabs(a->safe_bottom - b->safe_bottom) < 0.01 && fabs(a->safe_right - b->safe_right) < 0.01;
}

vxui_screen_geometry vxui_ios_measure_screen(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                             const vxui_screen_geometry *container) {
    (void)ctx;
    if (kind != VXUI_KIND_screen) return *container;
    NSString *title = @"";
    uint32_t display = VXUI_CASE_titleDisplay_automatic;
    bool hidden = false;
    vxui_decoder d;
    if (vxui_decoder_init(&d, props, len)) {
        vxui_decoded r;
        while (vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD) {
            if (r.op != VXUI_OP_set) continue;
            if (r.arg == VXUI_PROP_title && r.value == VXUI_VALUE_string) {
                title = [[NSString alloc] initWithBytes:r.as.str.data length:r.as.str.len
                                               encoding:NSUTF8StringEncoding] ?: @"";
            } else if (r.arg == VXUI_PROP_titleDisplay && r.value == VXUI_VALUE_enum) {
                display = r.as.e;
            } else if (r.arg == VXUI_PROP_barHidden && r.value == VXUI_VALUE_bool) {
                hidden = r.as.b;
            }
        }
    }
    // The core resolves automatic before it asks; one left is a bottom screen.
    return screen_geometry(title, display != VXUI_CASE_titleDisplay_inline, hidden, container);
}

@implementation VXUIScreenController
- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) _screenTitle = @"";
    return self;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return vxui_ios_status_bar_style(self.statusStyle);
}

- (BOOL)prefersStatusBarHidden {
    return self.statusHidden;
}

- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return vxui_ios_status_bar_animation(self.statusAnimation);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self report];
}

// A large title shows collapsed when its screen appears over content with
// a size, even at rest, so the content's size is held at zero while UIKit
// decides, from viewWillAppear to viewIsAppearing, back to back.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    UIScrollView *s = (UIScrollView *)[self contentScrollViewForEdge:NSDirectionalRectEdgeTop];
    NSUInteger index = [self.stack.screens indexOfObjectIdenticalTo:self];
    if (s == nil || self.barHidden || !large_title(self, index == NSNotFound ? 0 : index)) return;
    if (fabs(s.contentOffset.y + s.contentInset.top) > 0.01 || CGSizeEqualToSize(s.contentSize, CGSizeZero)) return;
    self.heldSize = s.contentSize;
    self.heldContent = s;
    s.contentSize = CGSizeZero;
}

- (void)viewIsAppearing:(BOOL)animated {
    [super viewIsAppearing:animated];
    UIScrollView *s = self.heldContent;
    if (s == nil) return;
    self.heldContent = nil;
    if (CGSizeEqualToSize(s.contentSize, CGSizeZero)) s.contentSize = self.heldSize;
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self report];
}

// Reports the screen's geometry when it differs from what the core was
// last told or measured, and lays the screen out again at once when that
// happens in UIKit's layout pass. A large title's collapse into the bar as
// the content scrolls isn't reported: the top inset stays the expanded
// bar's, which the content's own inset reaches under.
- (void)report {
    UIView *v = self.view;
    VXUIStackView *s = self.stack;
    if (!live(v) || s == nil || v.window == nil || self.navigationController != s.controller) return;
    CGSize size = v.bounds.size;
    if (size.width <= 0 || size.height <= 0) return;
    UIView *box = s.controller.view;
    UIEdgeInsets around = box.safeAreaInsets;
    vxui_screen_geometry container = {box.bounds.size.width, box.bounds.size.height, around.top, around.left,
                                      around.bottom, around.right};
    NSUInteger index = [s.screens indexOfObjectIdenticalTo:self];
    bool large = large_title(self, index == NSNotFound ? 0 : index);
    vxui_screen_geometry expected = screen_geometry(self.screenTitle, large, self.barHidden, &container);
    UIEdgeInsets i = v.safeAreaInsets;
    vxui_screen_geometry g = {size.width, size.height, i.top, i.left, i.bottom, i.right};
    if (large && !self.barHidden) g.safe_top = expected.safe_top;
    vxui_screen_geometry was = self.hasReported ? self.reported : expected;
    if (same_geometry(&g, &was)) return;
    self.reported = g;
    self.hasReported = YES;
    const vxui_entry *core = vxui_ios_core();
    if (core->screen_changed == NULL) return;
    core->screen_changed((uint32_t)v.tag, &g);
    if (vxui_ios_applying() || measuring) return;
    core->frame(CACurrentMediaTime());
    vxui_ios_flush_lists();
}
@end

@implementation VXUISlideBack
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context {
    return 0.25;
}

- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
    UIViewController *fromController = [context viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *toController = [context viewControllerForKey:UITransitionContextToViewControllerKey];
    UIView *from = [context viewForKey:UITransitionContextFromViewKey] ?: fromController.view;
    UIView *to = [context viewForKey:UITransitionContextToViewKey] ?: toController.view;
    CGRect start = [context initialFrameForViewController:fromController];
    to.frame = [context finalFrameForViewController:toController];
    [context.containerView insertSubview:to belowSubview:from];
    [UIView animateWithDuration:[self transitionDuration:context]
        delay:0
        options:UIViewAnimationOptionCurveLinear
        animations:^{
            from.frame = CGRectOffset(start, start.size.width, 0);
        }
        completion:^(BOOL finished) {
            (void)finished;
            from.frame = start;
            [context completeTransition:!context.transitionWasCancelled];
        }];
}
@end

static void send(VXUIStackView *s, uint16_t kind, double value) {
    uint32_t id = (uint32_t)s.tag;
    if (!live(s) || vxui_ios_applying() || !(vxui_ios_events_on(id) & (1u << kind))) return;
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.id = id;
    e.kind = kind;
    e.value = value;
    e.time = CACurrentMediaTime();
    vxui_ios_send(&e);
}

@implementation VXUIStackView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _screens = [NSMutableArray array];
        _applied = @[];
        _controller = [VXUINavigationController new];
        _controller.navigationBar.prefersLargeTitles = YES;
        _controller.delegate = self;
        _controller.view.frame = self.bounds;
        [self addSubview:_controller.view];
    }
    return self;
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    [self contain];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self contain];
}

// Makes the navigation controller a child of the nearest controller around
// the view, once there is one.
- (void)contain {
    if (self.superview == nil || !live(self)) return;
    UIViewController *parent = controller_around(self);
    UINavigationController *n = self.controller;
    if (parent == nil || n.parentViewController == parent) return;
    if (n.parentViewController != nil) {
        [n willMoveToParentViewController:nil];
        [n removeFromParentViewController];
    }
    [parent addChildViewController:n];
    [n didMoveToParentViewController:parent];
}

- (void)layoutSubviews {
    [self fitScreens];
}

// Gives the navigation controller's view the stack's bounds, and the
// screens UIKit isn't showing the same frame, which they take when shown.
- (void)fitScreens {
    UINavigationController *n = self.controller;
    if (!CGRectEqualToRect(n.view.frame, self.bounds)) n.view.frame = self.bounds;
    if (n.transitionCoordinator != nil) return;
    for (VXUIScreenController *c in self.screens) {
        if (c.view.window == nil || c != n.topViewController) c.view.frame = self.bounds;
    }
}

// Makes the navigation controller's stack match the screens once their
// changes are applied, unless a transition runs, after which it does.
- (void)flush {
    UINavigationController *n = self.controller;
    if (!live(self) || n.transitionCoordinator != nil) return;
    bool animated = !self.skip && animations && self.window != nil;
    self.skip = NO;
    NSArray<VXUIScreenController *> *want = [self.screens copy];
    for (NSUInteger i = 0; i < want.count; i++) set_title_mode(want[i], i);
    if (self.dirty) {
        self.dirty = NO;
        self.applied = want;
        if (![n.viewControllers isEqualToArray:want]) {
            [self fitScreens];
            [n setViewControllers:want animated:animated];
            // UIKit starts the change at its next layout; it starts now, so
            // a transition shows from this frame and another change waits.
            if (self.window != nil) [n.view layoutIfNeeded];
            if (want.lastObject != nil) vxui_ios_status_bar_changed(want.lastObject.statusAnimation);
        }
    }
    VXUIScreenController *top = want.lastObject;
    if (top != nil && n.navigationBarHidden != top.barHidden) [n setNavigationBarHidden:top.barHidden animated:animated];
}

// Sends pop when UIKit's stack is shorter than the one last applied, as
// after the back button or the edge swipe.
- (void)checkPop {
    if (self.controller.transitionCoordinator != nil) return;
    NSArray<UIViewController *> *now = self.controller.viewControllers;
    NSArray<UIViewController *> *was = self.applied;
    if (now.count >= was.count || ![[was subarrayWithRange:NSMakeRange(0, now.count)] isEqualToArray:now]) return;
    self.applied = now;
    send(self, VXUI_EVENT_pop, now.count > 0 ? (double)(now.count - 1) : 0);
    // The core answers in its next buffer, destroying the popped screens or
    // showing them again; changes waiting until then follow it.
    if (self.dirty) queue(self);
}

// Finishes what waited for a transition: a pop UIKit made, the screens'
// frames and changes queued meanwhile.
- (void)transitionEnded {
    if (!live(self)) return;
    if (self.controller.transitionCoordinator != nil) {
        [self performSelector:@selector(transitionEnded) withObject:nil afterDelay:0.02 inModes:@[ NSRunLoopCommonModes ]];
        return;
    }
    [self checkPop];
    [self fitScreens];
    if (self.dirty && !vxui_ios_applying() && ![pending containsObject:self]) [self flush];
}

- (void)navigationController:(UINavigationController *)n
      willShowViewController:(UIViewController *)vc
                    animated:(BOOL)animated {
    if ([vc isKindOfClass:[VXUIScreenController class]] && n.navigationBarHidden != ((VXUIScreenController *)vc).barHidden) {
        [n setNavigationBarHidden:((VXUIScreenController *)vc).barHidden animated:animated];
    }
    // A pop UIKit makes, by the back button or the edge swipe, shows the
    // screen below from its first frame, so the core brings it up to date
    // first; the backend's own changes set [applied] before they start.
    NSUInteger to = [self.applied indexOfObjectIdenticalTo:vc];
    if (to != NSNotFound && to + 1 < self.applied.count) send(self, VXUI_EVENT_reveal, (double)to);
    id<UIViewControllerTransitionCoordinator> tc = n.transitionCoordinator;
    if (tc == nil) return;
    __weak VXUIStackView *weak = self;
    [tc animateAlongsideTransition:nil
                        completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                            (void)context;
                            // UIKit clears its coordinator after this block. The
                            // run loop, not the main queue, runs what follows,
                            // so it runs in a run loop a test spins too.
                            CFRunLoopRef main = CFRunLoopGetMain();
                            CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, ^{
                                [weak transitionEnded];
                            });
                            CFRunLoopWakeUp(main);
                        }];
}

- (void)navigationController:(UINavigationController *)n
       didShowViewController:(UIViewController *)vc
                    animated:(BOOL)animated {
    (void)n;
    (void)animated;
    [self checkPop];
    if ([vc isKindOfClass:[VXUIScreenController class]]) {
        vxui_ios_status_bar_changed(((VXUIScreenController *)vc).statusAnimation);
    }
}

- (id<UIViewControllerAnimatedTransitioning>)navigationController:(UINavigationController *)n
                                  animationControllerForOperation:(UINavigationControllerOperation)operation
                                               fromViewController:(UIViewController *)from
                                                 toViewController:(UIViewController *)to {
    (void)n;
    (void)from;
    (void)to;
    return self.driver != nil && operation == UINavigationControllerOperationPop ? [VXUISlideBack new] : nil;
}

- (id<UIViewControllerInteractiveTransitioning>)navigationController:(UINavigationController *)n
                         interactionControllerForAnimationController:
                             (id<UIViewControllerAnimatedTransitioning>)animator {
    (void)n;
    return [animator isKindOfClass:[VXUISlideBack class]] ? self.driver : nil;
}
@end

UIView *vxui_ios_make_stack(void) {
    return [VXUIStackView new];
}

UIView *vxui_ios_make_screen(void) {
    VXUIScreenController *c = [VXUIScreenController new];
    VXUIContainerView *v = [VXUIContainerView new];
    // A transition slides screens over each other, so each is opaque.
    v.backgroundColor = [UIColor systemBackgroundColor];
    c.view = v;
    objc_setAssociatedObject(v, &controllerKey, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return v;
}

void vxui_ios_set_screen(UIView *v, const vxui_decoded *r) {
    VXUIScreenController *c = screen_of(v);
    if (c == nil) return;
    switch (r->arg) {
    case VXUI_PROP_title:
        c.screenTitle = [[NSString alloc] initWithBytes:r->as.str.data length:r->as.str.len
                                               encoding:NSUTF8StringEncoding] ?: @"";
        c.navigationItem.title = c.screenTitle;
        break;
    case VXUI_PROP_titleDisplay: {
        c.display = r->as.e;
        NSUInteger i = [c.stack.screens indexOfObjectIdenticalTo:c];
        set_title_mode(c, i == NSNotFound ? 0 : i);
        break;
    }
    case VXUI_PROP_barHidden:
        c.barHidden = r->as.b;
        break;
    case VXUI_PROP_statusBarStyle:
    case VXUI_PROP_statusBarHidden:
    case VXUI_PROP_statusBarAnimation:
    case VXUI_PROP_navBarStyle:
        if (r->arg == VXUI_PROP_statusBarStyle) c.statusStyle = r->as.e;
        if (r->arg == VXUI_PROP_statusBarHidden) c.statusHidden = r->as.b;
        if (r->arg == VXUI_PROP_statusBarAnimation) c.statusAnimation = r->as.e;
        if (r->arg == VXUI_PROP_navBarStyle) c.navStyle = r->as.e;
        // The bar follows the visible screen alone, with no new geometry
        // until the platform reports one.
        if (r->arg != VXUI_PROP_navBarStyle) vxui_ios_status_bar_changed(c.statusAnimation);
        return;
    default:
        return;
    }
    // The core measures the screen again after a change to its bar.
    c.hasReported = NO;
    if (c.stack != nil) queue(c.stack);
}

NSString *vxui_ios_screen_title(UIView *v) {
    return screen_of(v).screenTitle ?: @"";
}

uint32_t vxui_ios_screen_display(UIView *v) {
    return screen_of(v).display;
}

bool vxui_ios_screen_bar_hidden(UIView *v) {
    return screen_of(v).barHidden;
}

uint32_t vxui_ios_screen_status(UIView *v, uint16_t prop) {
    VXUIScreenController *c = screen_of(v);
    switch (prop) {
    case VXUI_PROP_statusBarStyle:
        return c.statusStyle;
    case VXUI_PROP_statusBarHidden:
        return c.statusHidden;
    case VXUI_PROP_statusBarAnimation:
        return c.statusAnimation;
    case VXUI_PROP_navBarStyle:
        return c.navStyle;
    default:
        return 0;
    }
}

bool vxui_ios_place_screen(UIView *stack, UIView *screen, UIView *anchor, bool move) {
    VXUIScreenController *c = screen_of(screen);
    if (![stack isKindOfClass:[VXUIStackView class]] || c == nil) return false;
    VXUIStackView *s = (VXUIStackView *)stack;
    NSUInteger at = [s.screens indexOfObjectIdenticalTo:c];
    if (move ? at == NSNotFound : (c.stack != nil || at != NSNotFound)) return false;
    VXUIScreenController *before = anchor != nil ? screen_of(anchor) : nil;
    if (anchor != nil && (before == nil || [s.screens indexOfObjectIdenticalTo:before] == NSNotFound)) return false;
    if (at != NSNotFound) [s.screens removeObjectAtIndex:at];
    NSUInteger to = before != nil ? [s.screens indexOfObjectIdenticalTo:before] : s.screens.count;
    [s.screens insertObject:c atIndex:to];
    c.stack = s;
    s.dirty = YES;
    queue(s);
    return true;
}

void vxui_ios_drop_screen(UIView *screen) {
    VXUIScreenController *c = screen_of(screen);
    VXUIStackView *s = c.stack;
    if (s == nil) return;
    [s.screens removeObjectIdenticalTo:c];
    c.stack = nil;
    s.dirty = YES;
    queue(s);
}

void vxui_ios_forget_navigation(UIView *v) {
    if ([v isKindOfClass:[VXUIStackView class]]) {
        VXUIStackView *s = (VXUIStackView *)v;
        UINavigationController *n = s.controller;
        for (VXUIScreenController *c in s.screens) c.stack = nil;
        [s.screens removeAllObjects];
        s.applied = @[];
        s.dirty = NO;
        [pending removeObjectIdenticalTo:s];
        n.delegate = nil;
        [n willMoveToParentViewController:nil];
        [n.view removeFromSuperview];
        [n removeFromParentViewController];
        [n setViewControllers:@[] animated:NO];
        return;
    }
    VXUIScreenController *c = screen_of(v);
    if (c == nil) return;
    vxui_ios_drop_screen(v);
    // UIKit keeps the controller while it slides the screen out.
    objc_setAssociatedObject(v, &controllerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void vxui_ios_skip_animation(UIView *stack) {
    if (![stack isKindOfClass:[VXUIStackView class]]) return;
    ((VXUIStackView *)stack).skip = YES;
    queue((VXUIStackView *)stack);
}

void vxui_ios_stack_resized(UIView *stack) {
    if ([stack isKindOfClass:[VXUIStackView class]]) [(VXUIStackView *)stack fitScreens];
}

void vxui_ios_screen_content_changed(UIView *screen) {
    VXUIScreenController *c = screen_of(screen);
    if (c == nil) return;
    // A scroll view filling the screen is the content a large title
    // collapses with.
    UIView *first = screen.subviews.firstObject;
    UIScrollView *content = [first isKindOfClass:[UIScrollView class]] ? (UIScrollView *)first : nil;
    if ([c contentScrollViewForEdge:NSDirectionalRectEdgeTop] != content) {
        [c setContentScrollView:content forEdge:NSDirectionalRectEdgeTop];
    }
}

void vxui_ios_flush_stacks(void) {
    if (pending.count == 0) return;
    NSArray<VXUIStackView *> *stacks = pending;
    pending = nil;
    for (VXUIStackView *s in stacks) [s flush];
}

NSArray<UIView *> *vxui_ios_stack_screens(UIView *v) {
    if (![v isKindOfClass:[VXUIStackView class]]) return nil;
    NSMutableArray<UIView *> *out = [NSMutableArray array];
    for (VXUIScreenController *c in ((VXUIStackView *)v).screens) [out addObject:c.view];
    return out;
}

// Returns the stack in front that can go back: the last one in tree order
// under [v], outside covered screens, with a screen above its bottom one.
static VXUIStackView *front_stack(UIView *v) {
    VXUIStackView *found = nil;
    if ([v isKindOfClass:[VXUIStackView class]]) {
        VXUIStackView *s = (VXUIStackView *)v;
        if (s.screens.count > 1) found = s;
        UIView *top = s.screens.lastObject.view;
        VXUIStackView *inner = top != nil ? front_stack(top) : nil;
        return inner ?: found;
    }
    for (UIView *child in vxui_ios_children(v)) {
        if (!live(child)) continue;
        VXUIStackView *s = front_stack(child);
        if (s != nil) found = s;
    }
    return found;
}

// Runs the main run loop until the transition of [n] ends, for at most a
// few seconds.
static void settle(UINavigationController *n) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (n.transitionCoordinator != nil && deadline.timeIntervalSinceNow > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    // The completion of the transition runs on the next turn.
    [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

bool vxui_ios_back(void) {
    UIView *root = vxui_ios_view(0);
    VXUIStackView *s = root != nil ? front_stack(root) : nil;
    if (s == nil) return false;
    [s.controller popViewControllerAnimated:animations];
    [s.controller.view layoutIfNeeded];
    settle(s.controller);
    [s checkPop];
    return true;
}

bool vxui_ios_swipe_back(bool completes) {
    UIView *root = vxui_ios_view(0);
    VXUIStackView *s = root != nil ? front_stack(root) : nil;
    if (s == nil) return false;
    UINavigationController *n = s.controller;
    UIPercentDrivenInteractiveTransition *driver = [UIPercentDrivenInteractiveTransition new];
    s.driver = driver;
    [n popViewControllerAnimated:YES];
    [n.view layoutIfNeeded];
    for (double progress = 0.3; progress < 0.7; progress += 0.3) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        [driver updateInteractiveTransition:progress];
    }
    if (completes) {
        [driver finishInteractiveTransition];
    } else {
        [driver cancelInteractiveTransition];
    }
    settle(n);
    s.driver = nil;
    [s checkPop];
    [s fitScreens];
    return true;
}

UIViewController *vxui_ios_front_stack_controller(UIViewController *root) {
    for (UIViewController *c in root.childViewControllers.reverseObjectEnumerator) {
        if ([c isKindOfClass:[VXUINavigationController class]] && c.viewIfLoaded.window != nil && !c.view.hidden) return c;
    }
    return nil;
}

// The statusBarStyle case of the app's default, read once from the bundle's
// VexApp data asset that the build writes from the [app] table.
static uint32_t app_status_style(void) {
    static uint32_t style;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        style = VXUI_CASE_statusBarStyle_automatic;
        NSData *data = [[NSDataAsset alloc] initWithName:@"VexApp"].data;
        NSDictionary *app = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        id v = [app isKindOfClass:[NSDictionary class]] ? app[@"status-bar-style"] : nil;
        if ([v isEqual:@"light"]) style = VXUI_CASE_statusBarStyle_light;
        if ([v isEqual:@"dark"]) style = VXUI_CASE_statusBarStyle_dark;
    });
    return style;
}

UIStatusBarStyle vxui_ios_status_bar_style(uint32_t c) {
    if (c == VXUI_CASE_statusBarStyle_app) c = app_status_style();
    switch (c) {
    case VXUI_CASE_statusBarStyle_light:
        return UIStatusBarStyleLightContent;
    case VXUI_CASE_statusBarStyle_dark:
        return UIStatusBarStyleDarkContent;
    default:
        return UIStatusBarStyleDefault;
    }
}

UIStatusBarAnimation vxui_ios_status_bar_animation(uint32_t c) {
    switch (c) {
    case VXUI_CASE_statusBarAnimation_none:
        return UIStatusBarAnimationNone;
    case VXUI_CASE_statusBarAnimation_slide:
        return UIStatusBarAnimationSlide;
    default:
        return UIStatusBarAnimationFade;
    }
}

void vxui_ios_status_bar_changed(uint32_t c) {
    UIViewController *root = vxui_ios_view(0).window.rootViewController;
    if (root == nil) return;
    if (c == VXUI_CASE_statusBarAnimation_none || !animations) {
        [root setNeedsStatusBarAppearanceUpdate];
        return;
    }
    [UIView animateWithDuration:0.25
                     animations:^{
                         [root setNeedsStatusBarAppearanceUpdate];
                     }];
}
