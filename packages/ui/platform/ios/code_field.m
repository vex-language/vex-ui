// The code field: boxes drawn with layers over the hidden text of the text
// field it is, animated by Core Animation without the core.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

#include <math.h>

// The duration of entry animations and state changes.
static const CFTimeInterval change_time = 0.18;
// Half the period of the cursor's blink.
static const CFTimeInterval blink_time = 0.45;
static NSString *const blink_key = @"vxui.blink";
static NSString *const shake_key = @"vxui.shake";
static NSString *const entry_key = @"vxui.entry";

// The box states, in the order of the boxes' properties.
enum { idle, focused, filled, failed, disabled, states };

static bool reduce_motion(void) {
    return UIAccessibilityIsReduceMotionEnabled();
}

// Returns the characters of [text] as the user sees them.
static NSArray<NSString *> *characters(NSString *text) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *c, NSRange r, NSRange e, BOOL *stop) {
                            (void)r;
                            (void)e;
                            (void)stop;
                            [out addObject:c];
                          }];
    return out;
}

@implementation VXUICodeField {
    UIColor *_fills[states];
    UIColor *_borders[states];
    CGFloat _widths[states];
    CALayer *_row;
    NSMutableArray<CAShapeLayer *> *_boxes;
    NSMutableArray<CATextLayer *> *_texts;
    CATextLayer *_cursor;
    // The cursor's box, or -1 while it is hidden.
    NSInteger _cursorAt;
    // The characters drawn.
    NSArray<NSString *> *_shown;
    UISelectionFeedbackGenerator *_tick;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    _length = 6;
    _box = CGSizeMake(48, 56);
    _spacing = 8;
    _outline = VXUI_CASE_outline_roundedRectangle;
    _radius = 8;
    _cursorStyle = VXUI_CASE_codeCursor_bar;
    _entry = VXUI_CASE_codeEntry_scale;
    _message = @"";
    _obscure = @"";
    _hint = @"";
    _haptics = VXUI_CASE_codeHaptics_selection;
    _dismissOnComplete = YES;
    _characters = VXUI_CASE_codeCharacters_digits;
    _customCharacters = @"";
    _cursorBlinks = YES;
    // The core sends the layout direction.
    self.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    _digitColor = [UIColor labelColor];
    _cursorColor = [UIColor labelColor];
    _tint = [UIColor systemBlueColor];
    for (int i = 0; i < states; i++) {
        _fills[i] = [UIColor clearColor];
        _borders[i] = [UIColor separatorColor];
        _widths[i] = 1;
    }
    _borders[focused] = nil; // the tint
    _widths[focused] = 2;
    _borders[failed] = [UIColor systemRedColor];
    _shown = @[];
    _cursorAt = -1;
    // The text input stays, unseen: its text, caret and selection are clear.
    self.borderStyle = UITextBorderStyleNone;
    self.textColor = [UIColor clearColor];
    self.tintColor = [UIColor clearColor];
    self.font = [UIFont systemFontOfSize:16];
    self.keyboardType = UIKeyboardTypeNumberPad;
    self.textContentType = UITextContentTypeOneTimeCode;
    self.askedCorrection = UITextAutocorrectionTypeNo;
    self.askedCapitalization = UITextAutocapitalizationTypeNone;
    [self setSecure:NO];
    self.spellCheckingType = UITextSpellCheckingTypeNo;
    _row = [CALayer layer];
    _boxes = [NSMutableArray array];
    _texts = [NSMutableArray array];
    _cursor = [CATextLayer layer];
    _cursor.alignmentMode = kCAAlignmentCenter;
    _cursor.hidden = YES;
    [self.layer addSublayer:_row];
    [self makeBoxes];
    [_row addSublayer:_cursor];
    __weak VXUICodeField *weak = self;
    [self registerForTraitChanges:@[ UITraitUserInterfaceStyle.class, UITraitDisplayScale.class ]
                      withHandler:^(id<UITraitEnvironment> env, UITraitCollection *previous) {
                        (void)env;
                        (void)previous;
                        [weak refresh:NO];
                      }];
    return self;
}

- (NSArray<CAShapeLayer *> *)boxLayers {
    return _boxes;
}

- (NSArray<CATextLayer *> *)textLayers {
    return _texts;
}

- (CATextLayer *)cursorLayer {
    return _cursor;
}

- (CALayer *)rowLayer {
    return _row;
}

- (UIColor *)fillOf:(NSInteger)state {
    return _fills[state];
}

- (UIColor *)borderOf:(NSInteger)state {
    return _borders[state] ?: _tint;
}

- (CGFloat)widthOf:(NSInteger)state {
    return _widths[state];
}

// Makes a box layer and a character layer for each box.
- (void)makeBoxes {
    while ((NSInteger)_boxes.count > _length) {
        [_boxes.lastObject removeFromSuperlayer];
        [_texts.lastObject removeFromSuperlayer];
        [_boxes removeLastObject];
        [_texts removeLastObject];
    }
    while ((NSInteger)_boxes.count < _length) {
        CAShapeLayer *b = [CAShapeLayer layer];
        CATextLayer *t = [CATextLayer layer];
        t.alignmentMode = kCAAlignmentCenter;
        [_row insertSublayer:b atIndex:(unsigned)_boxes.count];
        [_row addSublayer:t];
        [_boxes addObject:b];
        [_texts addObject:t];
    }
    [_row addSublayer:_cursor];
}

// Right to left, the row mirrors: the first character is in the rightmost
// box.
- (CGRect)frameOf:(NSInteger)i {
    CGFloat x = i * (_box.width + _spacing);
    if (self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft) {
        x = _length * _box.width + (_length - 1) * _spacing - x - _box.width;
    }
    return CGRectMake(x, (self.bounds.size.height - _box.height) / 2, _box.width, _box.height);
}

- (UIBezierPath *)pathIn:(CGSize)size width:(CGFloat)width {
    CGRect r = CGRectInset(CGRectMake(0, 0, size.width, size.height), width / 2, width / 2);
    CGFloat shorter = fmin(r.size.width, r.size.height);
    switch (_outline) {
    case VXUI_CASE_outline_rectangle:
        return [UIBezierPath bezierPathWithRect:r];
    case VXUI_CASE_outline_circle: {
        CGRect c = CGRectMake(CGRectGetMidX(r) - shorter / 2, CGRectGetMidY(r) - shorter / 2, shorter, shorter);
        return [UIBezierPath bezierPathWithOvalInRect:c];
    }
    case VXUI_CASE_outline_capsule:
        return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:shorter / 2];
    default:
        return [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:fmin(fmax(_radius - width / 2, 0), shorter / 2)];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _row.frame = self.bounds;
    [CATransaction commit];
    [self refresh:NO];
}

// The number of characters entered.
- (NSInteger)count {
    return (NSInteger)characters(self.text ?: @"").count;
}

- (BOOL)hasFocus {
    return self.isFirstResponder && self.enabled;
}

- (NSInteger)stateOf:(NSInteger)i {
    if (!self.enabled) return disabled;
    if (_error) return failed;
    if (self.hasFocus && i == MIN(self.count, _length - 1)) return focused;
    if (i < self.count) return filled;
    return idle;
}

- (CGColorRef)resolve:(UIColor *)c {
    return [c resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}

// Redraws the boxes, their characters and the cursor; with [animated] the
// box colours and widths change over the state change time, unless Reduce
// Motion is on.
- (void)refresh:(BOOL)animated {
    NSArray<NSString *> *chars = characters(self.text ?: @"");
    UIFont *font = self.font ?: [UIFont systemFontOfSize:16];
    CGFloat scale = self.traitCollection.displayScale > 0 ? self.traitCollection.displayScale : 2;
    CGFloat line = ceil(font.lineHeight);
    [CATransaction begin];
    if (animated && !reduce_motion()) {
        [CATransaction setAnimationDuration:change_time];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]];
    } else {
        [CATransaction setDisableActions:YES];
    }
    for (NSInteger i = 0; i < _length; i++) {
        NSInteger s = [self stateOf:i];
        CAShapeLayer *b = _boxes[i];
        CGRect f = [self frameOf:i];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        b.frame = f;
        [CATransaction commit];
        b.fillColor = [self resolve:_fills[s]];
        b.strokeColor = [self resolve:[self borderOf:s]];
        b.lineWidth = _widths[s];
        b.path = [self pathIn:f.size width:_widths[s]].CGPath;
    }
    [CATransaction commit];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    UIColor *placeholder = [UIColor placeholderTextColor];
    for (NSInteger i = 0; i < _length; i++) {
        CATextLayer *t = _texts[i];
        CGRect f = [self frameOf:i];
        t.frame = CGRectMake(f.origin.x, f.origin.y + (f.size.height - line) / 2, f.size.width, line);
        t.contentsScale = scale;
        t.font = (__bridge CFTypeRef)font;
        t.fontSize = font.pointSize;
        bool entered = i < (NSInteger)chars.count;
        NSString *shown = entered ? (_obscure.length > 0 ? _obscure : chars[i]) : (_hint.length > 0 ? _hint : nil);
        t.string = shown;
        UIColor *c = entered ? _digitColor : placeholder;
        if (!self.enabled) c = [c colorWithAlphaComponent:0.4];
        t.foregroundColor = [self resolve:c];
    }
    [CATransaction commit];
    [self placeCursor:(NSInteger)chars.count font:font line:line scale:scale];
}

// Shows the cursor in the box [at] while the field has the focus and a box
// is empty, blinking from clear unless Reduce Motion is on; a move starts
// the blink again.
- (void)placeCursor:(NSInteger)at font:(UIFont *)font line:(CGFloat)line scale:(CGFloat)scale {
    bool shown = self.hasFocus && at < _length && _cursorStyle != VXUI_CASE_codeCursor_none;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _cursor.hidden = !shown;
    if (!shown) {
        [_cursor removeAnimationForKey:blink_key];
        _cursorAt = -1;
        [CATransaction commit];
        return;
    }
    CGRect f = [self frameOf:at];
    _cursor.contentsScale = scale;
    if (_cursorStyle == VXUI_CASE_codeCursor_underline) {
        _cursor.string = nil;
        _cursor.backgroundColor = [self resolve:_cursorColor];
        _cursor.frame = CGRectMake(f.origin.x + f.size.width / 4, CGRectGetMaxY(f) - 10, f.size.width / 2, 2);
    } else {
        // A bar is the '|' glyph of the digits' font.
        _cursor.backgroundColor = NULL;
        _cursor.string = @"|";
        _cursor.font = (__bridge CFTypeRef)font;
        _cursor.fontSize = font.pointSize;
        _cursor.foregroundColor = [self resolve:_cursorColor];
        _cursor.frame = CGRectMake(f.origin.x, f.origin.y + (f.size.height - line) / 2, f.size.width, line);
    }
    [CATransaction commit];
    if (reduce_motion() || !_cursorBlinks) {
        [_cursor removeAnimationForKey:blink_key];
    } else if (_cursorAt != at || [_cursor animationForKey:blink_key] == nil) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @0;
        a.toValue = @1;
        a.duration = blink_time;
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.removedOnCompletion = NO;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [_cursor addAnimation:a forKey:blink_key];
    }
    _cursorAt = at;
}

// Runs the entry animation forward on [layer], or in reverse on a copy of
// it showing [gone] when [out], over the change time, eased in.
- (void)enter:(CATextLayer *)layer out:(BOOL)out gone:(NSString *)gone {
    if (_entry == VXUI_CASE_codeEntry_none || reduce_motion()) return;
    CATextLayer *target = layer;
    if (out) {
        target = [CATextLayer layer];
        target.frame = layer.frame;
        target.contentsScale = layer.contentsScale;
        target.font = layer.font;
        target.fontSize = layer.fontSize;
        target.alignmentMode = kCAAlignmentCenter;
        target.foregroundColor = [self resolve:_digitColor];
        target.string = _obscure.length > 0 ? _obscure : gone;
        target.opacity = 0;
        [_row addSublayer:target];
    }
    NSString *path = @"opacity";
    NSNumber *start = @0;
    if (_entry == VXUI_CASE_codeEntry_scale) {
        path = @"transform.scale";
    } else if (_entry == VXUI_CASE_codeEntry_slide) {
        // From 0.8 of the box's width on the trailing side.
        bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        path = @"transform.translation.x";
        start = @(layer.bounds.size.width * (rtl ? -0.8 : 0.8));
    } else if (_entry == VXUI_CASE_codeEntry_rotation) {
        path = @"transform.rotation.z";
        start = @(-2 * M_PI);
    }
    bool scale = _entry != VXUI_CASE_codeEntry_fade;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:path];
    NSNumber *rest = [path isEqualToString:@"opacity"] || [path isEqualToString:@"transform.scale"] ? @1 : @0;
    a.fromValue = out ? rest : start;
    a.toValue = out ? start : rest;
    a.duration = change_time;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
    if (out) {
        a.removedOnCompletion = NO;
        a.fillMode = kCAFillModeForwards;
        target.opacity = scale ? 1 : 0;
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
          [target removeFromSuperlayer];
        }];
        [target addAnimation:a forKey:entry_key];
        [CATransaction commit];
    } else {
        [target addAnimation:a forKey:entry_key];
    }
}

- (BOOL)userEdited {
    NSArray<NSString *> *was = _shown;
    NSArray<NSString *> *now = characters(self.text ?: @"");
    _shown = now;
    [self refresh:YES];
    NSInteger same = 0;
    while (same < (NSInteger)was.count && same < (NSInteger)now.count && [was[same] isEqualToString:now[same]]) same++;
    for (NSInteger i = same; i < (NSInteger)now.count && i < _length; i++) [self enter:_texts[i] out:NO gone:nil];
    for (NSInteger i = same; i < (NSInteger)was.count && i < _length; i++) {
        if (i >= (NSInteger)now.count) [self enter:_texts[i] out:YES gone:was[i]];
    }
    bool changed = ![was isEqualToArray:now];
    if (changed) [self tap];
    return changed && (NSInteger)now.count == _length;
}

// Gives the feedback of an edit.
- (void)tap {
    switch (_haptics) {
    case VXUI_CASE_codeHaptics_none:
        return;
    case VXUI_CASE_codeHaptics_selection:
        if (_tick == nil) _tick = [UISelectionFeedbackGenerator new];
        [_tick selectionChanged];
        [_tick prepare];
        return;
    default: {
        UIImpactFeedbackStyle style = _haptics == VXUI_CASE_codeHaptics_light    ? UIImpactFeedbackStyleLight
                                      : _haptics == VXUI_CASE_codeHaptics_medium ? UIImpactFeedbackStyleMedium
                                                                                 : UIImpactFeedbackStyleHeavy;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:style] impactOccurred];
    }
    }
}

// Returns whether the allowed set holds the character [c].
- (BOOL)allows:(NSString *)c {
    unichar u = c.length == 1 ? [c characterAtIndex:0] : 0;
    bool digit = u >= '0' && u <= '9';
    switch (_characters) {
    case VXUI_CASE_codeCharacters_digits:
        return digit;
    case VXUI_CASE_codeCharacters_alphanumeric:
        return digit || (u >= 'a' && u <= 'z') || (u >= 'A' && u <= 'Z');
    default:
        return [characters(_customCharacters) containsObject:c];
    }
}

- (NSString *)kept:(NSString *)text {
    NSMutableString *out = [NSMutableString string];
    NSInteger n = 0;
    for (NSString *c in characters(text ?: @"")) {
        if (n >= _length) break;
        if (![self allows:c]) continue;
        [out appendString:c];
        n++;
    }
    return out;
}

// Shakes the row, buzzes and announces [message], as the error state turns
// on; Reduce Motion keeps the row still.
- (void)fail {
    if (!reduce_motion()) {
        CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
        a.values = @[ @0, @-10, @10, @-6, @6, @-2, @0 ];
        a.additive = YES;
        a.duration = 0.4;
        [_row addAnimation:a forKey:shake_key];
    }
    if (_haptics != VXUI_CASE_codeHaptics_none) {
        UINotificationFeedbackGenerator *g = [UINotificationFeedbackGenerator new];
        [g notificationOccurred:UINotificationFeedbackTypeError];
    }
    if (_message.length > 0) UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _message);
}

static NSString *string_of(const vxui_decoded *r) {
    return [[NSString alloc] initWithBytes:r->as.str.data length:r->as.str.len encoding:NSUTF8StringEncoding] ?: @"";
}

- (BOOL)setCode:(const vxui_decoded *)r {
    uint16_t p = (uint16_t)r->arg;
    if (p >= VXUI_PROP_codeIdleFill && p <= VXUI_PROP_codeDisabledBorderWidth) {
        int i = p - VXUI_PROP_codeIdleFill;
        int s = i / 3;
        if (i % 3 == 0) _fills[s] = vxui_ios_record_color(r);
        else if (i % 3 == 1) _borders[s] = vxui_ios_record_color(r);
        else _widths[s] = r->as.f;
        return YES;
    }
    switch (p) {
    case VXUI_PROP_codeLength:
        _length = r->as.i > 0 ? (NSInteger)r->as.i : 1;
        [self makeBoxes];
        return YES;
    case VXUI_PROP_codeBox:
        _box = CGSizeMake(r->as.vector.x, r->as.vector.y);
        return YES;
    case VXUI_PROP_codeSpacing:
        _spacing = r->as.f;
        return YES;
    case VXUI_PROP_outline:
        _outline = r->as.e;
        return YES;
    case VXUI_PROP_outlineRadius:
        _radius = r->as.f;
        return YES;
    case VXUI_PROP_codeCursor:
        _cursorStyle = r->as.e;
        return YES;
    case VXUI_PROP_codeEntry:
        _entry = r->as.e;
        return YES;
    case VXUI_PROP_codeErrorMessage:
        _message = string_of(r);
        return YES;
    case VXUI_PROP_codeError: {
        BOOL was = _error;
        _error = r->as.b;
        if (_error && !was) [self fail];
        return YES;
    }
    case VXUI_PROP_codeObscure:
        _obscure = string_of(r);
        return YES;
    case VXUI_PROP_codePlaceholder:
        _hint = string_of(r);
        return YES;
    case VXUI_PROP_codeHaptics:
        _haptics = r->as.e;
        return YES;
    case VXUI_PROP_codeDismissOnComplete:
        _dismissOnComplete = r->as.b;
        return YES;
    case VXUI_PROP_codeCharacters:
        _characters = r->as.e;
        return YES;
    case VXUI_PROP_codeCustomCharacters:
        _customCharacters = string_of(r);
        return YES;
    case VXUI_PROP_codeCursorColor:
        _cursorColor = vxui_ios_record_color(r);
        return YES;
    case VXUI_PROP_codeCursorBlinks:
        _cursorBlinks = r->as.b;
        return YES;
    case VXUI_PROP_codeRightToLeft:
        self.semanticContentAttribute = r->as.b ? UISemanticContentAttributeForceRightToLeft : UISemanticContentAttributeForceLeftToRight;
        [self setNeedsLayout];
        return YES;
    case VXUI_PROP_codeReadOnly:
        _readOnly = r->as.b;
        // No keyboard comes up for a field that takes no edits.
        self.inputView = _readOnly ? [[UIView alloc] initWithFrame:CGRectZero] : nil;
        if (self.isFirstResponder) [self reloadInputViews];
        return YES;
    case VXUI_PROP_color:
        _digitColor = vxui_ios_record_color(r);
        return YES;
    case VXUI_PROP_tint:
        _tint = vxui_ios_record_color(r);
        return YES;
    default:
        return NO;
    }
}

- (void)changed:(uint16_t)prop {
    if (prop == VXUI_PROP_text) _shown = characters(self.text ?: @"");
    bool states_change = prop == VXUI_PROP_codeError || prop == VXUI_PROP_enabled;
    [self refresh:states_change];
}

- (BOOL)becomeFirstResponder {
    BOOL on = [super becomeFirstResponder];
    if (on && _haptics == VXUI_CASE_codeHaptics_selection) {
        if (_tick == nil) _tick = [UISelectionFeedbackGenerator new];
        [_tick prepare];
    }
    [self refresh:YES];
    return on;
}

- (BOOL)resignFirstResponder {
    BOOL off = [super resignFirstResponder];
    [self refresh:YES];
    return off;
}

// The insertion point stays after the last character, wherever a tap lands.
- (void)setSelectedTextRange:(UITextRange *)range {
    (void)range;
    UITextPosition *end = self.endOfDocument;
    [super setSelectedTextRange:[self textRangeFromPosition:end toPosition:end]];
}

- (UITextPosition *)closestPositionToPoint:(CGPoint)point {
    (void)point;
    return self.endOfDocument;
}

// A read-only field offers no paste or cut.
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (_readOnly && (action == @selector(paste:) || action == @selector(cut:) || action == @selector(delete:))) return NO;
    return [super canPerformAction:action withSender:sender];
}

- (CGRect)caretRectForPosition:(UITextPosition *)position {
    (void)position;
    return CGRectZero;
}

- (NSArray<UITextSelectionRect *> *)selectionRectsForRange:(UITextRange *)range {
    (void)range;
    return @[];
}

// The entered characters, each spoken alone, or none while obscured.
- (NSString *)accessibilityValue {
    return _obscure.length > 0 ? @"" : (self.text ?: @"");
}

- (NSAttributedString *)accessibilityAttributedValue {
    return [[NSAttributedString alloc] initWithString:self.accessibilityValue
                                           attributes:@{UIAccessibilitySpeechAttributeSpellOut : @YES}];
}

- (NSString *)accessibilityHint {
    return [NSString stringWithFormat:@"%ld digits, %ld entered", (long)_length, (long)self.count];
}
@end
