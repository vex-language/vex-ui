// UIKit callbacks turned into events: target-actions, gesture recognisers and
// the text field delegate, one object for every view, which finds the view's
// id in its tag.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>

static NSString *const tap_name = @"vxui.tap";
static NSString *const long_press_name = @"vxui.longPress";
static NSString *const link_name = @"vxui.link";

// Receives the callbacks of every view.
@interface VXUIEventTarget : NSObject <UITextFieldDelegate, UITextViewDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate>
@end

static VXUIEventTarget *target(void) {
    static VXUIEventTarget *t;
    if (t == nil) t = [VXUIEventTarget new];
    return t;
}

// Set while a test prepares a field for its edit, whose focus and cursor
// moves aren't the user's.
static bool preparing;

// Returns whether [v] is a live view with the event [kind] switched on, and
// no buffer is being applied.
static bool wanted(UIView *v, uint16_t kind) {
    uint32_t id = (uint32_t)v.tag;
    return !vxui_ios_applying() && !preparing && id != 0 && vxui_ios_view(id) == v &&
           (vxui_ios_events_on(id) & (1u << kind));
}

static vxui_event event_for(UIView *v, uint16_t kind) {
    vxui_event e;
    memset(&e, 0, sizeof e);
    e.id = (uint32_t)v.tag;
    e.kind = kind;
    e.time = CACurrentMediaTime();
    return e;
}

// Whether an event was delivered since the host last asked.
static bool delivered;

static void send(const vxui_event *e, NSString *text) {
    const char *s = text != nil ? text.UTF8String : NULL;
    vxui_ios_core()->send_event(e, s, s != NULL ? strlen(s) : 0);
    delivered = true;
}

void vxui_ios_send(const vxui_event *e) {
    send(e, nil);
}

bool vxui_ios_take_delivered(void) {
    bool d = delivered;
    delivered = false;
    return d;
}

// Fills the selection of the text input [f] into [e] as UTF-8 offsets.
static void selection(UIView<UITextInput> *f, vxui_event *e) {
    UITextRange *r = f.selectedTextRange;
    if (r == nil) return;
    NSString *t = vxui_ios_input_text(f);
    NSInteger start = [f offsetFromPosition:f.beginningOfDocument toPosition:r.start];
    NSInteger end = [f offsetFromPosition:f.beginningOfDocument toPosition:r.end];
    e->start = vxui_ios_utf8_offset(t, (NSUInteger)start);
    e->end = vxui_ios_utf8_offset(t, (NSUInteger)end);
}

static uint8_t phase_of(UIGestureRecognizerState s) {
    switch (s) {
    case UIGestureRecognizerStateBegan: return VXUI_PHASE_began;
    case UIGestureRecognizerStateChanged: return VXUI_PHASE_changed;
    case UIGestureRecognizerStateEnded: return VXUI_PHASE_ended;
    default: return VXUI_PHASE_cancelled;
    }
}

// The scroll views that scrolled since the last frame with their scroll
// event on.
static NSHashTable<UIScrollView *> *scrolled;

static void send_scroll(UIScrollView *s, uint16_t kind, uint8_t phase) {
    vxui_event e = event_for(s, kind);
    CGPoint at = vxui_ios_rest_offset(s);
    e.phase = phase;
    e.dx = at.x;
    e.dy = at.y;
    send(&e, nil);
}

void vxui_ios_flush_scrolls(void) {
    if (scrolled.count == 0) return;
    for (UIScrollView *s in scrolled) {
        if (wanted(s, VXUI_EVENT_scroll)) send_scroll(s, VXUI_EVENT_scroll, VXUI_PHASE_changed);
    }
    [scrolled removeAllObjects];
}

// Returns whether [s] is a scroll view or a list, not a text view.
static bool reports_scrolls(UIScrollView *s) {
    uint16_t kind = (uint16_t)vxui_ios_kind((uint32_t)s.tag);
    return kind == VXUI_KIND_scroll || kind == VXUI_KIND_list;
}

void vxui_ios_scrolled(UIScrollView *s) {
    if (!wanted(s, VXUI_EVENT_scroll) || !reports_scrolls(s)) return;
    // Sent once per frame, with the latest offset, by the host's frame.
    if (scrolled == nil) scrolled = [NSHashTable weakObjectsHashTable];
    [scrolled addObject:s];
    delivered = true;
}

void vxui_ios_scroll_ended(UIScrollView *s) {
    if (!reports_scrolls(s)) return;
    vxui_ios_flush_scrolls();
    if (wanted(s, VXUI_EVENT_scrollEnd)) send_scroll(s, VXUI_EVENT_scrollEnd, 0);
}

// The speed in points per millisecond above which a drag's end is a fling,
// which snaps on to the next offset rather than back.
static const CGFloat fling_speed = 0.3;

CGFloat vxui_ios_snap_pick(NSArray<NSNumber *> *offsets, CGFloat current, CGFloat natural, CGFloat velocity) {
    if (offsets.count == 0) return natural;
    CGFloat best = offsets[0].doubleValue;
    for (NSNumber *n in offsets) {
        if (fabs(n.doubleValue - natural) < fabs(best - natural)) best = n.doubleValue;
    }
    if (velocity > fling_speed && best <= current + 0.5) {
        for (NSNumber *n in offsets) {
            if (n.doubleValue > current + 0.5) return n.doubleValue;
        }
    } else if (velocity < -fling_speed && best >= current - 0.5) {
        for (NSNumber *n in [offsets reverseObjectEnumerator]) {
            if (n.doubleValue < current - 0.5) return n.doubleValue;
        }
    }
    return best;
}

void vxui_ios_snap_target(UIScrollView *s, CGPoint velocity, CGPoint *target) {
    uint16_t kind = (uint16_t)vxui_ios_kind((uint32_t)s.tag);
    if (kind == VXUI_KIND_list) {
        VXUIListView *l = (VXUIListView *)s;
        if (l.snap < VXUI_CASE_scrollSnap_start) return;
        CGFloat top = s.adjustedContentInset.top;
        NSArray<NSNumber *> *offsets = vxui_ios_list_snap_offsets(l, target->y + top);
        target->y = vxui_ios_snap_pick(offsets, s.contentOffset.y + top, target->y + top, velocity.y) - top;
        return;
    }
    if (kind != VXUI_KIND_scroll) return;
    VXUIScrollView *v = (VXUIScrollView *)s;
    if (v.snap < VXUI_CASE_scrollSnap_start || v.snapOffsets.count == 0) return;
    UIEdgeInsets i = s.contentInset;
    if (s.alwaysBounceVertical) {
        target->y = vxui_ios_snap_pick(v.snapOffsets, s.contentOffset.y + i.top, target->y + i.top, velocity.y) - i.top;
    } else {
        target->x = vxui_ios_snap_pick(v.snapOffsets, s.contentOffset.x + i.left, target->x + i.left, velocity.x) - i.left;
    }
}

@implementation VXUIEventTarget
- (void)tapped:(UIControl *)sender forEvent:(UIEvent *)event {
    if (!wanted(sender, VXUI_EVENT_tap)) return;
    vxui_event e = event_for(sender, VXUI_EVENT_tap);
    UITouch *touch = event.allTouches.anyObject;
    CGPoint p = touch != nil ? [touch locationInView:sender] : CGPointZero;
    e.x = p.x;
    e.y = p.y;
    send(&e, nil);
}

- (void)gesture:(UIGestureRecognizer *)g {
    bool tap = [g.name isEqualToString:tap_name];
    uint16_t kind = tap ? VXUI_EVENT_tap : VXUI_EVENT_longPress;
    if (!wanted(g.view, kind)) return;
    vxui_event e = event_for(g.view, kind);
    e.phase = tap ? 0 : phase_of(g.state);
    CGPoint p = [g locationInView:g.view];
    e.x = p.x;
    e.y = p.y;
    send(&e, nil);
}

- (void)link:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:g.view];
    NSInteger i = [(VXUILabel *)g.view linkAtPoint:p];
    if (i >= 0) vxui_ios_send_link(g.view, i, p);
}

// A link tap begins only over a link, so a tap elsewhere goes to the label.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g.name isEqualToString:link_name]) return YES;
    return [(VXUILabel *)g.view linkAtPoint:[g locationInView:g.view]] >= 0;
}

- (void)edited:(UIView<VXUITextInput> *)f {
    if (vxui_ios_applying()) return;
    f.serial++;
    bool composing = f.markedTextRange != nil;
    NSString *text = vxui_ios_input_text(f);
    if (wanted(f, VXUI_EVENT_textChange)) {
        vxui_event e = event_for(f, VXUI_EVENT_textChange);
        e.flags = composing ? VXUI_EVENT_COMPOSING : 0;
        e.serial = f.serial;
        selection(f, &e);
        send(&e, text);
    }
    if ((composing || f.composing) && wanted(f, VXUI_EVENT_composition)) {
        vxui_event e = event_for(f, VXUI_EVENT_composition);
        e.phase = !composing ? VXUI_PHASE_ended : f.composing ? VXUI_PHASE_changed : VXUI_PHASE_began;
        e.serial = f.serial;
        UITextRange *m = f.markedTextRange;
        if (m != nil) {
            UITextPosition *begin = f.beginningOfDocument;
            e.start = vxui_ios_utf8_offset(text, (NSUInteger)[f offsetFromPosition:begin toPosition:m.start]);
            e.end = vxui_ios_utf8_offset(text, (NSUInteger)[f offsetFromPosition:begin toPosition:m.end]);
        }
        send(&e, nil);
    }
    f.composing = composing;
}

- (void)focused:(UITextField *)f {
    [self input:f focused:f.isEditing];
}

// Reports the text input [v] gaining or losing the focus. A test's edit
// focuses the input as a user's tap does, so it is reported too.
- (void)input:(UIView *)v focused:(BOOL)on {
    bool was = preparing;
    preparing = false;
    bool want = wanted(v, VXUI_EVENT_focus);
    preparing = was;
    if (!want) return;
    vxui_event e = event_for(v, VXUI_EVENT_focus);
    e.phase = on ? VXUI_PHASE_began : VXUI_PHASE_ended;
    send(&e, nil);
}

- (void)selected:(UIView<VXUITextInput> *)f {
    if (!wanted(f, VXUI_EVENT_selectionChange)) return;
    vxui_event e = event_for(f, VXUI_EVENT_selectionChange);
    e.serial = f.serial;
    selection(f, &e);
    send(&e, nil);
}

- (void)textFieldDidChangeSelection:(UITextField *)f {
    [self selected:(VXUITextField *)f];
}

// The return key runs the action, or without one hides the keyboard, as it
// does on Android.
- (BOOL)textFieldShouldReturn:(UITextField *)f {
    if (wanted(f, VXUI_EVENT_submit)) {
        vxui_event e = event_for(f, VXUI_EVENT_submit);
        send(&e, f.text ?: @"");
    } else if (!vxui_ios_applying()) {
        [f resignFirstResponder];
    }
    return YES;
}

// A text view is a scroll view whose delegate this is too, so each callback
// checks the view is one of the scroll kind.
- (void)scrollViewDidScroll:(UIScrollView *)s {
    vxui_ios_scrolled(s);
}

- (void)scrollViewWillEndDragging:(UIScrollView *)s
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)target {
    vxui_ios_snap_target(s, velocity, target);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)decelerate {
    if (!decelerate) vxui_ios_scroll_ended(s);
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
    vxui_ios_scroll_ended(s);
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s {
    vxui_ios_scroll_ended(s);
}

- (void)textViewDidChange:(UITextView *)t {
    [(VXUITextView *)t refreshPlaceholder];
    [self edited:(VXUITextView *)t];
}

- (void)textViewDidChangeSelection:(UITextView *)t {
    [self selected:(VXUITextView *)t];
}

- (void)textViewDidBeginEditing:(UITextView *)t {
    [self input:t focused:YES];
}

- (void)textViewDidEndEditing:(UITextView *)t {
    [self input:t focused:NO];
}
@end

bool vxui_ios_send_link(UIView *v, NSInteger index, CGPoint at) {
    if (!wanted(v, VXUI_EVENT_link)) return false;
    vxui_event e = event_for(v, VXUI_EVENT_link);
    e.serial = index;
    e.x = at.x;
    e.y = at.y;
    send(&e, nil);
    return true;
}

void vxui_ios_send_menu(UIView *v, int64_t index) {
    if (!wanted(v, VXUI_EVENT_menuSelect)) return;
    vxui_event e = event_for(v, VXUI_EVENT_menuSelect);
    e.serial = index;
    send(&e, nil);
}

void vxui_ios_send_image_load(UIView *v, bool decoded, double width, double height, int64_t why) {
    if (!wanted(v, VXUI_EVENT_imageLoad)) return;
    vxui_event e = event_for(v, VXUI_EVENT_imageLoad);
    e.phase = decoded ? VXUI_PHASE_ended : VXUI_PHASE_cancelled;
    e.dx = width;
    e.dy = height;
    e.serial = why;
    send(&e, nil);
}

void vxui_ios_send_value(UIView *v, double value, uint8_t phase) {
    uint32_t id = (uint32_t)v.tag;
    if (vxui_ios_applying() || id == 0 || vxui_ios_view(id) != v) return;
    uint16_t kind = vxui_ios_kind(id);
    vxui_ios_mark_set(id, kind == VXUI_KIND_toggle       ? VXUI_PROP_isOn
                          : kind == VXUI_KIND_picker     ? VXUI_PROP_selectedIndex
                          : kind == VXUI_KIND_datePicker ? VXUI_PROP_date
                                                         : VXUI_PROP_value);
    if (!wanted(v, VXUI_EVENT_valueChange)) return;
    vxui_event e = event_for(v, VXUI_EVENT_valueChange);
    e.value = value;
    e.phase = phase;
    send(&e, nil);
}

void vxui_ios_watch_field(UITextField *f) {
    VXUIEventTarget *t = target();
    f.delegate = t;
    [f addTarget:t action:@selector(edited:) forControlEvents:UIControlEventEditingChanged];
    [f addTarget:t
                  action:@selector(focused:)
        forControlEvents:UIControlEventEditingDidBegin | UIControlEventEditingDidEnd];
}

void vxui_ios_send_reveal(UITextField *f) {
    if (!wanted(f, VXUI_EVENT_revealText)) return;
    vxui_event e = event_for(f, VXUI_EVENT_revealText);
    send(&e, nil);
}

bool vxui_ios_field_button(UIView *v, int64_t button) {
    if (![v isKindOfClass:[VXUITextField class]]) return false;
    VXUITextField *f = (VXUITextField *)v;
    if (button == 2) {
        if (f.revealer == nil) return false;
        [f.revealer sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        return true;
    }
    // The clear button shows only while the field is edited and holds text.
    if (button != 1 || f.clearButtonMode == UITextFieldViewModeNever || !f.isEditing || f.text.length == 0) return false;
    if ([f.delegate respondsToSelector:@selector(textFieldShouldClear:)] && ![f.delegate textFieldShouldClear:f]) return true;
    f.text = @"";
    [f sendActionsForControlEvents:UIControlEventEditingChanged];
    return true;
}

bool vxui_ios_compose(UIView *v, NSString *text, bool commit) {
    uint32_t id = (uint32_t)v.tag;
    if (!vxui_ios_is_input(v) || !(vxui_ios_events_on(id) & (1u << VXUI_EVENT_textChange))) return false;
    UIView<UITextInput> *f = (UIView<UITextInput> *)v;
    if (commit) {
        if (f.markedTextRange == nil) return false;
        [f unmarkText];
        return true;
    }
    preparing = true;
    if (!f.isFirstResponder) [f becomeFirstResponder];
    if (f.markedTextRange == nil) {
        UITextPosition *end = f.endOfDocument;
        f.selectedTextRange = [f textRangeFromPosition:end toPosition:end];
    }
    preparing = false;
    [f setMarkedText:text selectedRange:NSMakeRange(text.length, 0)];
    return true;
}

void vxui_ios_watch_text_view(UITextView *t) {
    t.delegate = target();
}

static UIGestureRecognizer *recognizer(UIView *v, NSString *name) {
    for (UIGestureRecognizer *g in v.gestureRecognizers) {
        if ([g.name isEqualToString:name]) return g;
    }
    return nil;
}

void vxui_ios_switch_event(UIView *v, uint16_t kind, uint16_t event, bool on) {
    VXUIEventTarget *t = target();
    if (event == VXUI_EVENT_tap && kind == VXUI_KIND_button) {
        SEL action = @selector(tapped:forEvent:);
        UIControlEvents primary = UIControlEventPrimaryActionTriggered;
        if (on) {
            [(UIControl *)v addTarget:t action:action forControlEvents:primary];
        } else {
            [(UIControl *)v removeTarget:t action:action forControlEvents:primary];
        }
        return;
    }
    bool link = event == VXUI_EVENT_link && kind == VXUI_KIND_label;
    if (event != VXUI_EVENT_tap && event != VXUI_EVENT_longPress && !link) return;
    NSString *name = link ? link_name : event == VXUI_EVENT_tap ? tap_name : long_press_name;
    UIGestureRecognizer *g = recognizer(v, name);
    if (on && g == nil) {
        if (link) {
            g = [[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(link:)];
            g.delegate = t;
        } else if (event == VXUI_EVENT_tap) {
            g = [[UITapGestureRecognizer alloc] initWithTarget:t action:@selector(gesture:)];
        } else {
            g = [[UILongPressGestureRecognizer alloc] initWithTarget:t action:@selector(gesture:)];
        }
        g.name = name;
        [v addGestureRecognizer:g];
    } else if (!on && g != nil) {
        [v removeGestureRecognizer:g];
    }
    // A tap on a link is the link's, not the label's.
    UIGestureRecognizer *tap = recognizer(v, tap_name), *linkTap = recognizer(v, link_name);
    if (tap != nil && linkTap != nil) [tap requireGestureRecognizerToFail:linkTap];
    // Labels and images take touches only while a recogniser listens.
    if (kind == VXUI_KIND_label || kind == VXUI_KIND_image) {
        v.userInteractionEnabled = v.gestureRecognizers.count > 0 || vxui_ios_has_menu(v);
    }
}

bool vxui_ios_tap(UIView *v) {
    uint32_t id = (uint32_t)v.tag;
    if (!(vxui_ios_events_on(id) & (1u << VXUI_EVENT_tap))) return false;
    if (vxui_ios_kind(id) == VXUI_KIND_button) {
        [(UIControl *)v sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
        return true;
    }
    UIGestureRecognizer *g = recognizer(v, tap_name);
    if (g == nil) return false;
    [target() gesture:g];
    return true;
}

bool vxui_ios_enter_text(UIView *v, NSString *text) {
    uint32_t id = (uint32_t)v.tag;
    if (!vxui_ios_is_input(v) || !(vxui_ios_events_on(id) & (1u << VXUI_EVENT_textChange))) return false;
    UIView<UITextInput> *f = (UIView<UITextInput> *)v;
    preparing = true;
    // The cursor is read back only from the input being edited.
    if (!f.isFirstResponder) [f becomeFirstResponder];
    if ([v isKindOfClass:[UITextView class]]) {
        ((UITextView *)v).text = text;
    } else {
        ((UITextField *)v).text = text;
    }
    UITextPosition *end = f.endOfDocument;
    f.selectedTextRange = [f textRangeFromPosition:end toPosition:end];
    preparing = false;
    if ([v isKindOfClass:[UITextView class]]) {
        [target() textViewDidChange:(UITextView *)v];
    } else {
        [(UITextField *)v sendActionsForControlEvents:UIControlEventEditingChanged];
    }
    return true;
}

bool vxui_ios_focus(UIView *v) {
    if (!vxui_ios_is_input(v)) return false;
    [v becomeFirstResponder];
    return true;
}

bool vxui_ios_submit(UIView *v) {
    if (![v isKindOfClass:[VXUITextField class]]) return false;
    UITextField *f = (UITextField *)v;
    [f.delegate textFieldShouldReturn:f];
    return true;
}

void vxui_ios_watch_scroll(UIScrollView *s) {
    s.delegate = target();
}

bool vxui_ios_drag_scroll(UIView *v, CGPoint offset) {
    uint32_t id = (uint32_t)v.tag;
    if (id != 0 && vxui_ios_kind(id) == VXUI_KIND_list) {
        UIScrollView *s = (UIScrollView *)v;
        UIEdgeInsets i = s.adjustedContentInset;
        double maxY = fmax(0, s.contentSize.height - (s.bounds.size.height - i.top - i.bottom));
        s.contentOffset = CGPointMake(-i.left, fmin(fmax(offset.y, 0), maxY) - i.top);
        // Before the layout, which would report the change by itself.
        [(VXUIListView *)v rest];
        vxui_ios_settle_lists();
        return true;
    }
    if (id == 0 || vxui_ios_kind(id) != VXUI_KIND_scroll) return false;
    UIScrollView *s = (UIScrollView *)v;
    vxui_ios_scroll_to(s, offset, false);
    vxui_ios_scroll_ended(s);
    return true;
}
