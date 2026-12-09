// The controls UIKit has no single view for: toggles, sliders that keep
// exact values, steppers with their titles and progress indicators.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

#include <math.h>

// The space between a control and its title.
static const CGFloat gap = 8;
// The side of a checkbox's box.
static const CGFloat box_side = 24;

// Returns whether [length] is a length offered, not the unbounded one.
static bool offered(CGFloat length) {
    return length < CGFLOAT_MAX / 2;
}

static bool right_to_left(UIView *v) {
    return v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

// Returns [r] mirrored in [bounds] when [rtl].
static CGRect flipped(CGRect r, CGRect bounds, bool rtl) {
    if (rtl) r.origin.x = bounds.size.width - r.origin.x - r.size.width;
    return r;
}

@interface VXUIToggle () <UIGestureRecognizerDelegate>
@end

@implementation VXUIToggle {
    UISwitch *_switch;
    UIButton *_box;
    // Flips a checkbox when its title is tapped.
    UITapGestureRecognizer *_titleTap;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _title = @"";
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:16];
        _label.textColor = [UIColor labelColor];
        _label.numberOfLines = 0;
        _switch = [UISwitch new];
        [_switch addTarget:self action:@selector(switched) forControlEvents:UIControlEventValueChanged];
        UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
        c.contentInsets = NSDirectionalEdgeInsetsZero;
        _box = [UIButton buttonWithConfiguration:c primaryAction:nil];
        [_box addTarget:self action:@selector(boxed) forControlEvents:UIControlEventPrimaryActionTriggered];
        [self addSubview:_label];
        [self addSubview:_switch];
        [self addSubview:_box];
        _titleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(titleTapped)];
        _titleTap.delegate = self;
        [self addGestureRecognizer:_titleTap];
        self.isAccessibilityElement = YES;
        [self restyle];
    }
    return self;
}

- (bool)checkbox {
    return self.look == VXUI_CASE_toggleStyle_checkbox;
}

- (void)restyle {
    _label.text = self.title;
    _label.textColor = self.titleColor ?: [UIColor labelColor];
    _switch.hidden = [self checkbox];
    _box.hidden = ![self checkbox];
    _titleTap.enabled = [self checkbox];
    _switch.on = self.on;
    UIButtonConfiguration *c = _box.configuration;
    UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:20];
    c.image = [UIImage systemImageNamed:self.on ? @"checkmark.square.fill" : @"square" withConfiguration:size];
    _box.configuration = c;
    [self setNeedsLayout];
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    [self restyle];
}

- (void)setTitleColor:(UIColor *)titleColor {
    _titleColor = titleColor;
    [self restyle];
}

- (void)setLook:(uint32_t)look {
    _look = look;
    [self restyle];
}

- (void)setOn:(BOOL)on {
    _on = on;
    [self restyle];
}

- (void)setTintColor:(UIColor *)tintColor {
    [super setTintColor:tintColor];
    _switch.onTintColor = tintColor;
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    _switch.enabled = enabled;
    _box.enabled = enabled;
    _label.enabled = enabled;
}

- (void)flip:(BOOL)on {
    self.on = on;
    vxui_ios_send_value(self, on ? 1 : 0, 0);
}

- (BOOL)touch:(BOOL)on {
    UIControl *part = [self checkbox] ? _box : _switch;
    CGPoint middle = CGPointMake(CGRectGetMidX(part.bounds), CGRectGetMidY(part.bounds));
    if (!self.enabled || !vxui_ios_reaches(part, middle)) return NO;
    if (on == self.on) return YES;
    if (part == _switch) {
        [_switch setOn:on animated:NO];
        [_switch sendActionsForControlEvents:UIControlEventValueChanged];
    } else {
        [_box sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    }
    return YES;
}

- (void)switched {
    [self flip:_switch.on];
}

- (void)boxed {
    [self flip:!self.on];
}

- (void)titleTapped {
    if (self.enabled) [self flip:!self.on];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:_box];
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize text = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    if ([self checkbox]) return CGSizeMake(box_side + gap + ceil(text.width), MAX(box_side, ceil(text.height)));
    CGSize control = [_switch sizeThatFits:CGSizeZero];
    CGFloat width = offered(size.width) ? size.width : ceil(text.width) + gap + control.width;
    return CGSizeMake(width, MAX(control.height, ceil(text.height)));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    bool rtl = right_to_left(self);
    if ([self checkbox]) {
        CGFloat x = box_side + gap;
        _box.frame = flipped(CGRectMake(0, (b.size.height - box_side) / 2, box_side, box_side), b, rtl);
        _label.frame = flipped(CGRectMake(x, 0, MAX(b.size.width - x, 0), b.size.height), b, rtl);
        return;
    }
    CGSize control = [_switch sizeThatFits:CGSizeZero];
    _switch.frame = flipped(CGRectMake(b.size.width - control.width, (b.size.height - control.height) / 2,
                                       control.width, control.height),
                            b, rtl);
    _label.frame = flipped(CGRectMake(0, 0, MAX(b.size.width - control.width - gap, 0), b.size.height), b, rtl);
    _label.textAlignment = NSTextAlignmentNatural;
}

// Gives the switch or box the touches within the smallest touch area
// around it.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    return vxui_ios_hit_control(self, [self checkbox] ? _box : _switch, p, event) ?: [super hitTest:p withEvent:event];
}

- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: self.title;
}

- (UIAccessibilityTraits)accessibilityTraits {
    // A switch's own trait is the system's, there only while assistive
    // technologies run.
    UIAccessibilityTraits t = [self checkbox] ? UIAccessibilityTraitButton | UIAccessibilityTraitToggleButton
                                               : UIAccessibilityTraitButton | _switch.accessibilityTraits;
    return self.enabled ? t : t | UIAccessibilityTraitNotEnabled;
}

- (NSString *)accessibilityValue {
    return self.on ? @"1" : @"0";
}

- (BOOL)accessibilityActivate {
    if (!self.enabled) return NO;
    [self flip:!self.on];
    return YES;
}
@end

@interface VXUISlider ()
- (void)began;
- (void)ended;
- (void)cancelled;
- (void)send:(uint8_t)phase;
@end

@implementation VXUISlider
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _high = 1;
        [self addTarget:self action:@selector(began) forControlEvents:UIControlEventTouchDown];
        [self addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        [self addTarget:self
                      action:@selector(ended)
            forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
        [self addTarget:self action:@selector(cancelled) forControlEvents:UIControlEventTouchCancel];
    }
    return self;
}

- (void)show:(double)v {
    _current = v;
    self.value = (float)v;
}

- (void)setLow:(double)low {
    _low = low;
    self.minimumValue = (float)low;
}

- (void)setHigh:(double)high {
    _high = high;
    self.maximumValue = (float)high;
}

// Sends the value in [phase], keeping the exact value when the slider still
// shows it.
- (void)send:(uint8_t)phase {
    if ((float)_current != self.value) _current = self.value;
    vxui_ios_send_value(self, _current, phase);
}

- (void)began {
    [self send:VXUI_PHASE_began];
}

- (void)changed {
    [self send:self.tracking ? VXUI_PHASE_changed : 0];
}

- (void)ended {
    [self send:VXUI_PHASE_ended];
}

- (void)cancelled {
    [self send:VXUI_PHASE_cancelled];
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize own = [super sizeThatFits:size];
    return CGSizeMake(offered(size.width) ? size.width : 200, own.height);
}

- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    return vxui_ios_in_target(self, p);
}

// Moves the value by [direction] steps for assistive technologies: by the
// step, or a tenth of the range without one.
- (void)adjust:(double)direction {
    double by = self.stride > 0 ? self.stride : (self.high - self.low) / 10;
    double v = fmin(fmax(self.current + direction * by, self.low), self.high);
    [self show:v];
    vxui_ios_send_value(self, v, 0);
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (UIAccessibilityTraits)accessibilityTraits {
    UIAccessibilityTraits t = UIAccessibilityTraitAdjustable;
    return self.enabled ? t : t | UIAccessibilityTraitNotEnabled;
}

// The value as a percentage of the range, as the platform reads sliders.
- (NSString *)accessibilityValue {
    double span = self.high - self.low;
    double fraction = span > 0 ? (self.current - self.low) / span : 0;
    return [NSNumberFormatter localizedStringFromNumber:@(fraction) numberStyle:NSNumberFormatterPercentStyle];
}

- (void)accessibilityIncrement {
    [self adjust:1];
}

- (void)accessibilityDecrement {
    [self adjust:-1];
}
@end

@implementation VXUIStepper
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _title = @"";
        _high = 100;
        _stride = 1;
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:16];
        _label.textColor = [UIColor labelColor];
        _label.numberOfLines = 0;
        _stepper = [UIStepper new];
        [_stepper addTarget:self action:@selector(stepped) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_label];
        [self addSubview:_stepper];
        self.isAccessibilityElement = YES;
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.text = _title;
    [self setNeedsLayout];
}

- (void)setTitleColor:(UIColor *)titleColor {
    _titleColor = titleColor;
    _label.textColor = titleColor ?: [UIColor labelColor];
}

- (void)setValue:(double)value {
    _value = value;
    _stepper.value = value;
}

// Gives the stepper the bounds kept, which it needs in order: its least
// value always below its greatest.
- (void)applyRange {
    double hi = self.high > self.low ? self.high : self.low + 1;
    _stepper.maximumValue = DBL_MAX;
    _stepper.minimumValue = self.low;
    _stepper.maximumValue = hi;
    _stepper.value = self.value;
}

- (void)setLow:(double)low {
    _low = low;
    [self applyRange];
}

- (void)setHigh:(double)high {
    _high = high;
    [self applyRange];
}

- (void)setStride:(double)stride {
    _stride = stride;
    _stepper.stepValue = stride > 0 ? stride : 1;
}

- (void)setTintColor:(UIColor *)tintColor {
    [super setTintColor:tintColor];
    _stepper.tintColor = tintColor;
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    _stepper.enabled = enabled;
    _label.enabled = enabled;
}

- (void)step:(double)v {
    self.value = v;
    vxui_ios_send_value(self, _stepper.value, 0);
}

- (void)stepped {
    _value = _stepper.value;
    vxui_ios_send_value(self, _value, 0);
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize text = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGSize control = [_stepper sizeThatFits:CGSizeZero];
    CGFloat width = offered(size.width) ? size.width : ceil(text.width) + gap + control.width;
    return CGSizeMake(width, MAX(control.height, ceil(text.height)));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    bool rtl = right_to_left(self);
    CGSize control = [_stepper sizeThatFits:CGSizeZero];
    _stepper.frame = flipped(CGRectMake(b.size.width - control.width, (b.size.height - control.height) / 2,
                                        control.width, control.height),
                             b, rtl);
    _label.frame = flipped(CGRectMake(0, 0, MAX(b.size.width - control.width - gap, 0), b.size.height), b, rtl);
}

// Gives the stepper the touches within the smallest touch area around it.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    return vxui_ios_hit_control(self, _stepper, p, event) ?: [super hitTest:p withEvent:event];
}

- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: self.title;
}

- (UIAccessibilityTraits)accessibilityTraits {
    UIAccessibilityTraits t = UIAccessibilityTraitAdjustable;
    return self.enabled ? t : t | UIAccessibilityTraitNotEnabled;
}

- (NSString *)accessibilityValue {
    return [NSNumberFormatter localizedStringFromNumber:@(self.value) numberStyle:NSNumberFormatterDecimalStyle];
}

- (void)accessibilityIncrement {
    double v = fmin(self.value + _stepper.stepValue, _stepper.maximumValue);
    if (v != self.value) [self step:v];
}

- (void)accessibilityDecrement {
    double v = fmax(self.value - _stepper.stepValue, _stepper.minimumValue);
    if (v != self.value) [self step:v];
}
@end

// A ring that fills up with a progress, since the platform has no
// determinate spinner.
@interface VXUIProgressRing : UIView
@property(nonatomic) double progress;
@end

@implementation VXUIProgressRing {
    CAShapeLayer *_track;
    CAShapeLayer *_arc;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _track = [CAShapeLayer layer];
        _arc = [CAShapeLayer layer];
        for (CAShapeLayer *l in @[ _track, _arc ]) {
            l.fillColor = nil;
            l.lineWidth = 3;
            l.lineCap = kCALineCapRound;
            [self.layer addSublayer:l];
        }
        [self registerForTraitChanges:@[ UITraitUserInterfaceStyle.class, UITraitAccessibilityContrast.class ]
                           withAction:@selector(redraw)];
    }
    return self;
}

- (void)setProgress:(double)progress {
    _progress = progress;
    [self redraw];
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    [self redraw];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self redraw];
}

- (void)redraw {
    CGRect b = self.bounds;
    CGFloat r = MAX(MIN(b.size.width, b.size.height) / 2 - 1.5, 0);
    CGPoint c = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    UIBezierPath *p = [UIBezierPath bezierPathWithArcCenter:c radius:r startAngle:-M_PI_2 endAngle:3 * M_PI_2 clockwise:YES];
    UITraitCollection *t = self.traitCollection;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _track.path = p.CGPath;
    _arc.path = p.CGPath;
    _track.strokeColor = [[UIColor systemFillColor] resolvedColorWithTraitCollection:t].CGColor;
    _arc.strokeColor = [self.tintColor resolvedColorWithTraitCollection:t].CGColor;
    _arc.strokeEnd = self.progress;
    [CATransaction commit];
}
@end

// The kinds of indicator a progress view builds.
typedef enum { indicator_none, indicator_spinner, indicator_ring, indicator_bar } indicator_kind;

// The name of the moving segment's animation in an indeterminate bar.
static NSString *const sweep_name = @"vxui.sweep";

@implementation VXUIProgress {
    indicator_kind _kind;
    UIView *_indicator;
    CALayer *_segment;
    BOOL _tinted;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _progress = NAN;
        _title = @"";
        self.isAccessibilityElement = YES;
        [self refresh];
    }
    return self;
}

- (indicator_kind)wanted {
    if (self.look == VXUI_CASE_progressStyle_bar) return indicator_bar;
    if (self.look == VXUI_CASE_progressStyle_spinner) return isnan(self.progress) ? indicator_spinner : indicator_ring;
    return isnan(self.progress) ? indicator_spinner : indicator_bar;
}

- (void)setProgress:(double)progress {
    _progress = progress;
    [self refresh];
}

- (void)setLook:(uint32_t)look {
    _look = look;
    [self refresh];
}

- (void)setTintColor:(UIColor *)tintColor {
    [super setTintColor:tintColor];
    _tinted = tintColor != nil;
    [self applyTint];
}

- (void)applyTint {
    if (_kind == indicator_spinner) {
        ((UIActivityIndicatorView *)_indicator).color = _tinted ? self.tintColor : nil;
    } else if (_kind == indicator_bar) {
        ((UIProgressView *)_indicator).progressTintColor = _tinted ? self.tintColor : nil;
        _segment.backgroundColor = [self.tintColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
    }
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    [self applyTint];
}

- (void)refresh {
    indicator_kind kind = [self wanted];
    if (kind != _kind) {
        [_indicator removeFromSuperview];
        _segment = nil;
        _kind = kind;
        if (kind == indicator_spinner) {
            UIActivityIndicatorView *a =
                [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            [a startAnimating];
            _indicator = a;
        } else if (kind == indicator_ring) {
            _indicator = [VXUIProgressRing new];
        } else {
            UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
            bar.clipsToBounds = YES;
            bar.layer.cornerRadius = 2;
            _indicator = bar;
        }
        _indicator.isAccessibilityElement = NO;
        [self addSubview:_indicator];
        [self applyTint];
        [self setNeedsLayout];
    }
    bool known = !isnan(self.progress);
    if (kind == indicator_ring) ((VXUIProgressRing *)_indicator).progress = self.progress;
    if (kind == indicator_bar) {
        UIProgressView *bar = (UIProgressView *)_indicator;
        bar.progress = known ? (float)self.progress : 0;
        if (known) {
            [_segment removeFromSuperlayer];
            _segment = nil;
        } else if (_segment == nil) {
            _segment = [CALayer layer];
            [bar.layer addSublayer:_segment];
            [self applyTint];
            [self setNeedsLayout];
        }
    }
}

- (CGSize)sizeThatFits:(CGSize)size {
    if ([self wanted] == indicator_bar) return CGSizeMake(offered(size.width) ? size.width : 200, 4);
    return CGSizeMake(20, 20);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (_kind == indicator_bar) {
        _indicator.frame = CGRectMake(0, (b.size.height - 4) / 2, b.size.width, 4);
    } else {
        _indicator.frame = CGRectMake((b.size.width - 20) / 2, (b.size.height - 20) / 2, 20, 20);
    }
    if (_segment != nil) {
        // An indeterminate bar sweeps a third of its width across it.
        CGFloat w = b.size.width / 3;
        _segment.frame = CGRectMake(-w, 0, w, 4);
        _segment.cornerRadius = 2;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
        a.fromValue = @(-w / 2);
        a.toValue = @(b.size.width + w / 2);
        a.duration = 1.2;
        a.repeatCount = HUGE_VALF;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_segment addAnimation:a forKey:sweep_name];
    }
}

- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: (self.title.length > 0 ? self.title : nil);
}

- (UIAccessibilityTraits)accessibilityTraits {
    return UIAccessibilityTraitUpdatesFrequently;
}

- (NSString *)accessibilityValue {
    if (isnan(self.progress)) return NSLocalizedString(@"In progress", nil);
    return [NSNumberFormatter localizedStringFromNumber:@(self.progress) numberStyle:NSNumberFormatterPercentStyle];
}
@end

bool vxui_ios_reaches(UIView *part, CGPoint p) {
    UIWindow *w = part.window;
    if (w == nil) return false;
    UIView *own = [part hitTest:p withEvent:nil];
    return own != nil && [w hitTest:[part convertPoint:p toView:w] withEvent:nil] == own;
}

bool vxui_ios_touch_value(UIView *v, double value, uint8_t phase) {
    uint32_t id = (uint32_t)v.tag;
    uint16_t kind = vxui_ios_kind(id);
    if (!(vxui_ios_events_on(id) & (1u << VXUI_EVENT_valueChange))) return false;
    // A real touch lands only after the views are laid out.
    [v.window layoutIfNeeded];
    if (kind == VXUI_KIND_toggle) return [(VXUIToggle *)v touch:value != 0];
    if (kind == VXUI_KIND_picker) return [(VXUIPicker *)v touch:(NSInteger)value];
    return vxui_ios_change_value(v, value, phase);
}

bool vxui_ios_change_value(UIView *v, double value, uint8_t phase) {
    uint32_t id = (uint32_t)v.tag;
    uint16_t kind = vxui_ios_kind(id);
    if (!(vxui_ios_events_on(id) & (1u << VXUI_EVENT_valueChange))) return false;
    if (kind == VXUI_KIND_toggle) {
        [(VXUIToggle *)v flip:value != 0];
        return true;
    }
    if (kind == VXUI_KIND_stepper) {
        [(VXUIStepper *)v step:value];
        return true;
    }
    if (kind == VXUI_KIND_picker) {
        VXUIPicker *p = (VXUIPicker *)v;
        NSInteger index = (NSInteger)value;
        if (index < 0 || index >= (NSInteger)p.options.count) return false;
        [p choose:index];
        return true;
    }
    if (kind == VXUI_KIND_datePicker) {
        [(VXUIDatePicker *)v pick:value];
        return true;
    }
    if (kind != VXUI_KIND_slider) return false;
    VXUISlider *s = (VXUISlider *)v;
    if (phase != VXUI_PHASE_began) [s show:value];
    switch (phase) {
    case VXUI_PHASE_began: [s began]; break;
    case VXUI_PHASE_ended: [s ended]; break;
    case VXUI_PHASE_cancelled: [s cancelled]; break;
    default: [s send:phase == VXUI_PHASE_changed ? VXUI_PHASE_changed : 0]; break;
    }
    return true;
}
