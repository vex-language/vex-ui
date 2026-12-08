// Drawers: a panel the view slides in over its content from a side edge,
// with a dimmed scrim between them, opened by a swipe from the edge and
// closed by a swipe, a tap on the scrim or the escape gesture. UIKit has no
// drawer, so the view moves the panel itself with a transform, which leaves
// the frame the core gave it untouched.
#import "vxui_ios.h"

// How long the panel takes to slide in or out, in seconds.
static const NSTimeInterval slide_seconds = 0.25;
// The width of the strip along the edge that a swipe opens the panel from.
static const CGFloat edge_strip = 20;
// The opacity of the scrim over the content while the panel is open.
static const CGFloat scrim_alpha = 0.4;

static bool animations = true;

void vxui_ios_set_drawer_animations(bool on) {
    animations = on;
}

bool vxui_ios_animates(void) {
    return animations;
}

@interface VXUIDrawerView () <UIGestureRecognizerDelegate>
@end

@implementation VXUIDrawerView {
    UIView *_scrim;
    UIScreenEdgePanGestureRecognizer *_edgePan;
    UIPanGestureRecognizer *_closePan;
    // How far open the panel was when a drag started, from 0 to 1.
    CGFloat _dragFrom;
}

- (instancetype)init {
    if ((self = [super init])) {
        _scrim = [UIView new];
        _scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:scrim_alpha];
        _scrim.alpha = 0;
        _scrim.hidden = YES;
        _scrim.isAccessibilityElement = NO;
        [_scrim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(scrimTapped)]];
        [self addSubview:_scrim];
        _edgePan = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
        _edgePan.edges = UIRectEdgeLeft;
        _edgePan.delegate = self;
        [self addGestureRecognizer:_edgePan];
        _closePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragged:)];
        _closePan.delegate = self;
        _closePan.enabled = NO;
        [self addGestureRecognizer:_closePan];
    }
    return self;
}

// Returns the content, the first view the core inserted, or nil.
- (UIView *)content {
    for (UIView *v in self.subviews) {
        if (v != _scrim) return v;
    }
    return nil;
}

// Returns the panel, the second view the core inserted, or nil.
- (UIView *)panel {
    bool first = true;
    for (UIView *v in self.subviews) {
        if (v == _scrim) continue;
        if (!first) return v;
        first = false;
    }
    return nil;
}

- (void)didAddSubview:(UIView *)subview {
    [super didAddSubview:subview];
    if (subview == _scrim) return;
    UIView *panel = self.panel;
    if (panel != nil) {
        [self insertSubview:_scrim belowSubview:panel];
        [self show:self.presented ? 1 : 0];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _scrim.frame = self.bounds;
    [self show:self.presented ? 1 : 0];
}

- (void)setEdgeRight:(BOOL)edgeRight {
    _edgeRight = edgeRight;
    _edgePan.edges = edgeRight ? UIRectEdgeRight : UIRectEdgeLeft;
    [self show:self.presented ? 1 : 0];
}

// Shows the panel [progress] of the way open, from 0 to 1.
- (void)show:(CGFloat)progress {
    UIView *panel = self.panel;
    CGFloat w = panel.bounds.size.width;
    CGFloat shift = (1 - progress) * w;
    panel.transform = CGAffineTransformMakeTranslation(_edgeRight ? shift : -shift, 0);
    panel.hidden = progress <= 0;
    _scrim.alpha = progress;
    _scrim.hidden = progress <= 0;
}

// Slides the panel to [open], animated unless animations are off, then
// lets assistive technologies read only what shows.
- (void)slide:(BOOL)open from:(CGFloat)progress {
    [self show:progress];
    UIView *panel = self.panel;
    panel.hidden = NO;
    _scrim.hidden = NO;
    void (^change)(void) = ^{
        [self show:open ? 1 : 0];
        // [show:] hides at 0; keep them drawn until the slide ends.
        panel.hidden = NO;
        self->_scrim.hidden = NO;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        (void)finished;
        if (self.presented == open) [self show:open ? 1 : 0];
    };
    if (animations && self.window != nil) {
        CGFloat left = open ? 1 - progress : progress;
        [UIView animateWithDuration:slide_seconds * MAX(left, 0.3)
                              delay:0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:change
                         completion:done];
    } else {
        change();
        done(YES);
    }
    [self accessibilityFollow];
}

- (void)setPresented:(BOOL)presented {
    if (_presented == presented) return;
    _presented = presented;
    [self slide:presented from:presented ? 0 : 1];
}

// Hides the content from assistive technologies while the panel is open,
// and announces the panel when it opens.
- (void)accessibilityFollow {
    UIView *content = self.content;
    UIView *panel = self.panel;
    content.accessibilityElementsHidden = _presented;
    panel.accessibilityViewIsModal = _presented;
    _closePan.enabled = _presented;
    _edgePan.enabled = !_presented;
    if (_presented && panel != nil) {
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,
                                        self.accessibilityLabel.length > 0 ? self.accessibilityLabel : panel);
    } else if (!_presented && content != nil) {
        UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, content);
    }
}

// Opens or closes the panel as the user did, and tells the core.
- (void)userSet:(BOOL)open from:(CGFloat)progress {
    _presented = open;
    [self slide:open from:progress];
    vxui_ios_send_value(self, open ? 1 : 0, 0);
}

- (void)scrimTapped {
    if (_presented) [self userSet:NO from:1];
}

- (BOOL)accessibilityPerformEscape {
    if (!_presented) return NO;
    [self userSet:NO from:1];
    return YES;
}

// Returns how far open the panel is, from 0 to 1, as it is drawn.
- (CGFloat)drawnProgress {
    UIView *panel = self.panel;
    CGFloat w = panel.bounds.size.width;
    if (w <= 0 || panel.hidden) return 0;
    CGFloat shift = fabs(panel.layer.presentationLayer != nil ? ((CALayer *)panel.layer.presentationLayer).affineTransform.tx
                                                              : panel.transform.tx);
    return MAX(0, MIN(1, 1 - shift / w));
}

- (void)dragged:(UIPanGestureRecognizer *)g {
    UIView *panel = self.panel;
    CGFloat w = panel.bounds.size.width;
    if (w <= 0) return;
    CGFloat dx = [g translationInView:self].x;
    CGFloat toward = _edgeRight ? -dx : dx;
    switch (g.state) {
    case UIGestureRecognizerStateBegan:
        _dragFrom = [self drawnProgress];
        [panel.layer removeAllAnimations];
        [_scrim.layer removeAllAnimations];
        [self show:_dragFrom];
        break;
    case UIGestureRecognizerStateChanged:
        [self show:MAX(0, MIN(1, _dragFrom + toward / w))];
        break;
    case UIGestureRecognizerStateEnded:
    case UIGestureRecognizerStateCancelled: {
        CGFloat at = MAX(0, MIN(1, _dragFrom + toward / w));
        CGFloat v = [g velocityInView:self].x * (_edgeRight ? -1 : 1);
        BOOL open = g.state == UIGestureRecognizerStateEnded && (fabs(v) > 300 ? v > 0 : at > 0.5);
        if (open != _presented) {
            [self userSet:open from:at];
        } else {
            [self slide:open from:at];
        }
        break;
    }
    default:
        break;
    }
}

// Returns whether a stack under [v] can go back, so its own back swipe
// from the leading edge goes first.
static bool stack_can_go_back(UIView *v) {
    NSArray<UIView *> *screens = vxui_ios_stack_screens(v);
    if (screens != nil) {
        if (screens.count > 1) return true;
        return screens.lastObject != nil && stack_can_go_back(screens.lastObject);
    }
    for (UIView *child in vxui_ios_children(v)) {
        if (stack_can_go_back(child)) return true;
    }
    return false;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g == _edgePan) {
        if (_presented || self.panel == nil) return NO;
        bool leading = (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) == _edgeRight;
        return !(leading && stack_can_go_back(self.content));
    }
    if (g == _closePan) {
        CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:self];
        return _presented && fabs(v.x) > fabs(v.y);
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != _edgePan) return YES;
    CGFloat x = [touch locationInView:self].x;
    return _edgeRight ? x >= self.bounds.size.width - edge_strip : x <= edge_strip;
}
@end

// Returns the drawer in front under [v]: the last in tree order, looking
// into an open drawer's panel and a closed one's content.
static VXUIDrawerView *front_drawer(UIView *v) {
    VXUIDrawerView *found = nil;
    if ([v isKindOfClass:[VXUIDrawerView class]]) {
        VXUIDrawerView *d = (VXUIDrawerView *)v;
        UIView *part = d.presented ? d.panel : d.content;
        VXUIDrawerView *inner = part != nil ? front_drawer(part) : nil;
        return inner ?: d;
    }
    NSArray<UIView *> *screens = vxui_ios_stack_screens(v);
    if (screens != nil) return screens.lastObject != nil ? front_drawer(screens.lastObject) : nil;
    for (UIView *child in vxui_ios_children(v)) {
        uint32_t id = (uint32_t)child.tag;
        if (id == 0 || vxui_ios_view(id) != child) continue;
        VXUIDrawerView *d = front_drawer(child);
        if (d != nil) found = d;
    }
    return found;
}

bool vxui_ios_close_drawer(void) {
    UIView *root = vxui_ios_view(0);
    VXUIDrawerView *d = root != nil ? front_drawer(root) : nil;
    if (d == nil || !d.presented) return false;
    return [d accessibilityPerformEscape];
}

bool vxui_ios_swipe_drawer(bool open) {
    UIView *root = vxui_ios_view(0);
    VXUIDrawerView *d = root != nil ? front_drawer(root) : nil;
    if (d == nil || d.presented == open) return false;
    [d userSet:open from:open ? 0 : 1];
    return true;
}
