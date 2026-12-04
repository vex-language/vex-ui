// The UIKit backend: the id table, and patch records applied to UIKit views.
#import "vxui_ios.h"

#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// Whether a record of an op, kind or property this backend doesn't know
// stops the program, as in debug builds; release builds skip it.
#ifdef VEX_DEBUG
#define STOP_ON_UNKNOWN 1
#else
#define STOP_ON_UNKNOWN 0
#endif

@implementation VXUIContainerView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) self.autoresizesSubviews = NO;
    return self;
}

- (void)layoutSubviews {
}
@end

// The ribbon reading DEBUG across the top trailing corner of its bounds,
// clipped to them; it takes no touches, so they reach the views below.
@interface VXUIDebugBadge : UIView
@end

@implementation VXUIDebugBadge {
    UILabel *_ribbon;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        _ribbon = [UILabel new];
        _ribbon.attributedText = [[NSAttributedString alloc] initWithString:@"DEBUG" attributes:@{
            NSFontAttributeName : [UIFont systemFontOfSize:9 weight:UIFontWeightBold],
            NSForegroundColorAttributeName : [UIColor whiteColor],
            NSKernAttributeName : @0.9,
        }];
        _ribbon.textAlignment = NSTextAlignmentCenter;
        _ribbon.backgroundColor = [UIColor colorWithRed:0xEF / 255.0 green:0x44 / 255.0 blue:0x44 / 255.0 alpha:0.85];
        [self addSubview:_ribbon];
    }
    return self;
}

// Lays the band at 45 degrees, its centre 25 points in from the top and
// trailing edges.
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize s = self.bounds.size;
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    _ribbon.transform = CGAffineTransformIdentity;
    _ribbon.bounds = CGRectMake(0, 0, (s.width + s.height) * 1.5, 18);
    _ribbon.center = CGPointMake(rtl ? 25 : s.width - 25, 25);
    _ribbon.transform = CGAffineTransformMakeRotation(rtl ? -M_PI_4 : M_PI_4);
}
@end

static void round_corners(UIView *v);
double vxui_ios_corner_radius(UIView *v);

@implementation VXUIButton
// The button's configuration sets the layer's corners when it lays out, so
// the radius set on it is applied again after.
- (void)layoutSubviews {
    [super layoutSubviews];
    if (vxui_ios_corner_radius(self) > 0) round_corners(self);
}
@end

@implementation VXUIImageView
@end

@implementation VXUITextField
@end

// What the table knows about a live view besides the view itself.
typedef struct {
    uint32_t id; // the full id, 0 when the slot is free
    uint16_t kind;
    uint32_t events;
    uint64_t props;
} slot;

static UIView *root;
static NSMutableArray *views;
static slot *slots;
static size_t capacity;
static NSMutableDictionary<NSNumber *, NSString *> *interned;
static bool applying;

static void fail(const vxui_decoded *r, const char *message) {
    const char *op = vxui_op_name(r->op);
    fprintf(stderr, "vxui ios: %s %u %u: %s\n", op != NULL ? op : "?", r->id, r->arg, message);
    abort();
}

static void unknown(const vxui_decoded *r, const char *what) {
    if (STOP_ON_UNKNOWN) fail(r, what);
}

static void grow(size_t index) {
    if (index < capacity) return;
    size_t n = capacity == 0 ? 64 : capacity;
    while (n <= index) n *= 2;
    slot *s = realloc(slots, n * sizeof *s);
    if (s == NULL) {
        fprintf(stderr, "vxui ios: out of memory\n");
        abort();
    }
    memset(s + capacity, 0, (n - capacity) * sizeof *s);
    slots = s;
    while (views.count < n) [views addObject:[NSNull null]];
    capacity = n;
}

static slot *slot_of(uint32_t id) {
    uint32_t i = id & VXUI_ID_INDEX;
    if (id == 0 || i >= capacity || slots[i].id != id) return NULL;
    return &slots[i];
}

UIView *vxui_ios_view(uint32_t id) {
    if (id == 0) return root;
    return slot_of(id) != NULL ? views[id & VXUI_ID_INDEX] : nil;
}

uint16_t vxui_ios_kind(uint32_t id) {
    if (id == 0) return root != nil ? VXUI_KIND_container : 0;
    slot *s = slot_of(id);
    return s != NULL ? s->kind : 0;
}

uint64_t vxui_ios_props_set(uint32_t id) {
    slot *s = slot_of(id);
    return s != NULL ? s->props : 0;
}

uint32_t vxui_ios_events_on(uint32_t id) {
    slot *s = slot_of(id);
    return s != NULL ? s->events : 0;
}

NSString *vxui_ios_interned(uint32_t number) {
    return interned[@(number)];
}

bool vxui_ios_applying(void) {
    return applying;
}

// Returns the live view the record [r] names in [id], stopping the program
// when there is none.
static UIView *live(const vxui_decoded *r, uint32_t id) {
    UIView *v = vxui_ios_view(id);
    if (v == nil) fail(r, "the view isn't live");
    return v;
}

static bool takes_children(uint32_t id) {
    uint16_t kind = vxui_ios_kind(id);
    return kind == VXUI_KIND_container || kind == VXUI_KIND_scroll;
}

// The font a label, button or text field shows, as its properties set it.
@interface VXUITextStyle : NSObject
@property(nonatomic) double size;
@property(nonatomic) int64_t weight;
@property(nonatomic) int64_t design;
@end

@implementation VXUITextStyle
@end

static char textStyleKey, cornerRadiusKey;

// Returns the text style kept on [v], made at the defaults on first use.
static VXUITextStyle *text_style(UIView *v) {
    VXUITextStyle *t = objc_getAssociatedObject(v, &textStyleKey);
    if (t == nil) {
        t = [VXUITextStyle new];
        t.size = 16;
        t.weight = 400;
        objc_setAssociatedObject(v, &textStyleKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return t;
}

void vxui_ios_text_style(UIView *v, double *size, int64_t *weight, int64_t *design) {
    VXUITextStyle *t = text_style(v);
    *size = t.size;
    *weight = t.weight;
    *design = t.design;
}

double vxui_ios_corner_radius(UIView *v) {
    return [objc_getAssociatedObject(v, &cornerRadiusKey) doubleValue];
}

// Rounds the corners of [v] to its radius, at most half its shorter side.
static void round_corners(UIView *v) {
    double r = vxui_ios_corner_radius(v);
    CGSize s = v.bounds.size;
    double most = MIN(s.width, s.height) / 2;
    v.layer.cornerRadius = r < most ? r : most;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = r > 0;
}

// Returns [c] with its title in [font].
static UIButtonConfiguration *button_configuration(UIButtonConfiguration *c, UIFont *font) {
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = font;
        return m;
    };
    return c;
}

UIView *vxui_ios_make(uint16_t kind) {
    switch (kind) {
    case VXUI_KIND_container:
        return [VXUIContainerView new];
    case VXUI_KIND_label: {
        UILabel *l = [UILabel new];
        l.font = [UIFont systemFontOfSize:16];
        l.textColor = [UIColor labelColor];
        l.numberOfLines = 0;
        l.textAlignment = NSTextAlignmentNatural;
        l.lineBreakMode = NSLineBreakByTruncatingTail;
        return l;
    }
    case VXUI_KIND_button: {
        UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
        c.title = @"";
        c.baseForegroundColor = [UIColor labelColor];
        VXUIButton *b = [VXUIButton buttonWithConfiguration:button_configuration(c, [UIFont systemFontOfSize:16]) primaryAction:nil];
        b.fontSize = 16;
        return b;
    }
    case VXUI_KIND_image: {
        VXUIImageView *v = [VXUIImageView new];
        v.contentMode = UIViewContentModeScaleAspectFit;
        v.asset = @"";
        v.url = @"";
        return v;
    }
    case VXUI_KIND_textField: {
        VXUITextField *f = [VXUITextField new];
        f.borderStyle = UITextBorderStyleRoundedRect;
        f.font = [UIFont systemFontOfSize:16];
        f.textColor = [UIColor labelColor];
        return f;
    }
    case VXUI_KIND_scroll: {
        UIScrollView *s = [UIScrollView new];
        s.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        return s;
    }
    case VXUI_KIND_debugBadge:
        return [VXUIDebugBadge new];
    default:
        return nil;
    }
}

UIColor *vxui_ios_color(vxui_color c) {
    switch (c.semantic) {
    case VXUI_COLOR_label: return [UIColor labelColor];
    case VXUI_COLOR_secondaryLabel: return [UIColor secondaryLabelColor];
    case VXUI_COLOR_tertiaryLabel: return [UIColor tertiaryLabelColor];
    case VXUI_COLOR_background: return [UIColor systemBackgroundColor];
    case VXUI_COLOR_surface: return [UIColor secondarySystemBackgroundColor];
    case VXUI_COLOR_separator: return [UIColor separatorColor];
    case VXUI_COLOR_accent: return [UIColor tintColor];
    case VXUI_COLOR_error: return [UIColor systemRedColor];
    case VXUI_COLOR_success: return [UIColor systemGreenColor];
    case VXUI_COLOR_warning: return [UIColor systemOrangeColor];
    default: return [UIColor colorWithRed:c.r green:c.g blue:c.b alpha:c.a];
    }
}

NSUInteger vxui_ios_utf16_index(NSString *s, int64_t offset) {
    NSUInteger n = s.length, i = 0;
    int64_t bytes = 0;
    while (i < n) {
        unichar c = [s characterAtIndex:i];
        bool pair = CFStringIsSurrogateHighCharacter(c) && i + 1 < n;
        int64_t size = c < 0x80 ? 1 : c < 0x800 ? 2 : pair ? 4 : 3;
        if (bytes + size > offset) break;
        bytes += size;
        i += pair ? 2 : 1;
    }
    return i < n ? [s rangeOfComposedCharacterSequenceAtIndex:i].location : n;
}

int64_t vxui_ios_utf8_offset(NSString *s, NSUInteger index) {
    if (index > s.length) index = s.length;
    return (int64_t)[[s substringToIndex:index] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

static void set_selection(UITextField *f, vxui_range r) {
    NSString *text = f.text ?: @"";
    NSUInteger start = vxui_ios_utf16_index(text, r.start);
    NSUInteger end = vxui_ios_utf16_index(text, r.end < r.start ? r.start : r.end);
    UITextPosition *from = [f positionFromPosition:f.beginningOfDocument offset:(NSInteger)start];
    UITextPosition *to = [f positionFromPosition:f.beginningOfDocument offset:(NSInteger)end];
    if (from != nil && to != nil) f.selectedTextRange = [f textRangeFromPosition:from toPosition:to];
}

static NSString *string_of(const vxui_decoded *r) {
    return [[NSString alloc] initWithBytes:r->as.str.data length:r->as.str.len encoding:NSUTF8StringEncoding] ?: @"";
}

void vxui_ios_set(UIView *v, uint16_t kind, const vxui_decoded *r) {
    switch (r->arg) {
    case VXUI_PROP_text: {
        NSString *s = string_of(r);
        if (kind == VXUI_KIND_label) {
            ((UILabel *)v).text = s;
        } else if (kind == VXUI_KIND_button) {
            UIButtonConfiguration *c = ((UIButton *)v).configuration;
            c.title = s;
            ((UIButton *)v).configuration = c;
        } else {
            VXUITextField *f = (VXUITextField *)v;
            // A field edited since the core's last look keeps the user's text.
            // Assigning text moves the cursor and cancels marked text, so the
            // same text, or any text during a composition, isn't assigned.
            if (f.serial <= f.textSerial && f.markedTextRange == nil && ![f.text isEqualToString:s]) f.text = s;
        }
        break;
    }
    case VXUI_PROP_background:
        v.backgroundColor = vxui_ios_color(r->as.color);
        break;
    case VXUI_PROP_hidden:
        v.hidden = r->as.b;
        break;
    case VXUI_PROP_color: {
        UIColor *c = vxui_ios_color(r->as.color);
        if (kind == VXUI_KIND_label) {
            ((UILabel *)v).textColor = c;
        } else if (kind == VXUI_KIND_button) {
            UIButtonConfiguration *conf = ((UIButton *)v).configuration;
            conf.baseForegroundColor = c;
            ((UIButton *)v).configuration = conf;
        } else {
            ((UITextField *)v).textColor = c;
        }
        break;
    }
    case VXUI_PROP_enabled:
        ((UIControl *)v).enabled = r->as.b;
        break;
    case VXUI_PROP_accessibilityLabel: {
        NSString *s = string_of(r);
        v.accessibilityLabel = s.length > 0 ? s : nil;
        break;
    }
    case VXUI_PROP_placeholder:
        ((UITextField *)v).placeholder = string_of(r);
        break;
    case VXUI_PROP_asset: {
        VXUIImageView *i = (VXUIImageView *)v;
        i.asset = string_of(r);
        i.image = i.asset.length > 0 ? [UIImage imageNamed:i.asset] : nil;
        break;
    }
    case VXUI_PROP_url:
        ((VXUIImageView *)v).url = string_of(r);
        break;
    case VXUI_PROP_textSerial:
        ((VXUITextField *)v).textSerial = r->as.i;
        break;
    case VXUI_PROP_selection:
        set_selection((UITextField *)v, r->as.range);
        break;
    case VXUI_PROP_fontSize:
    case VXUI_PROP_fontWeight:
    case VXUI_PROP_fontDesign: {
        VXUITextStyle *t = text_style(v);
        if (r->arg == VXUI_PROP_fontSize) t.size = r->as.f;
        else if (r->arg == VXUI_PROP_fontWeight) t.weight = r->as.i;
        else t.design = r->as.i;
        UIFont *font = vxui_ios_font(t.size, 0, (uint16_t)t.weight, false, (uint8_t)t.design);
        if (kind == VXUI_KIND_label) {
            ((UILabel *)v).font = font;
        } else if (kind == VXUI_KIND_button) {
            VXUIButton *b = (VXUIButton *)v;
            b.fontSize = t.size;
            b.configuration = button_configuration(b.configuration, font);
        } else {
            ((UITextField *)v).font = font;
        }
        break;
    }
    case VXUI_PROP_cornerRadius:
        objc_setAssociatedObject(v, &cornerRadiusKey, @(r->as.f), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        round_corners(v);
        break;
    default:
        break;
    }
}

// Clears the table entries of [v] and of its descendants that are in it.
static void forget(UIView *v) {
    for (UIView *child in v.subviews) {
        uint32_t id = (uint32_t)child.tag;
        if (slot_of(id) != NULL && views[id & VXUI_ID_INDEX] == child) forget(child);
    }
    uint32_t i = (uint32_t)v.tag & VXUI_ID_INDEX;
    slots[i] = (slot){0};
    views[i] = [NSNull null];
}

static void create(const vxui_decoded *r) {
    uint32_t i = r->id & VXUI_ID_INDEX;
    grow(i);
    if (slots[i].id != 0) fail(r, "the id is live");
    if (r->arg == VXUI_KIND_platform) fail(r, "platform views need a factory, and none is registered");
    UIView *v = vxui_ios_make((uint16_t)r->arg);
    uint16_t kind = (uint16_t)r->arg;
    if (v == nil) {
        unknown(r, "unknown native kind");
        v = [VXUIContainerView new];
        kind = VXUI_KIND_container;
    }
    v.tag = (NSInteger)r->id;
    views[i] = v;
    slots[i] = (slot){r->id, kind, 0, 0};
    if (kind == VXUI_KIND_textField) vxui_ios_watch_field((UITextField *)v);
}

static void place(const vxui_decoded *r) {
    UIView *child = live(r, r->id);
    UIView *parent = live(r, r->arg);
    if (!takes_children(r->arg)) fail(r, "the parent's kind takes no children");
    if (r->op == VXUI_OP_insert && child.superview != nil) fail(r, "the view already has a parent");
    if (r->op == VXUI_OP_move && child.superview != parent) fail(r, "the view isn't a child of the parent");
    if (r->as.anchor == 0) {
        [parent addSubview:child];
        return;
    }
    UIView *anchor = live(r, r->as.anchor);
    if (anchor.superview != parent) fail(r, "the anchor isn't a child of the parent");
    [parent insertSubview:child belowSubview:anchor];
}

static void set(const vxui_decoded *r) {
    UIView *v = live(r, r->id);
    uint16_t kind = vxui_ios_kind(r->id);
    const vxui_prop_info *info = vxui_prop_lookup((uint16_t)r->arg);
    if (info == NULL) {
        unknown(r, "unknown property");
        return;
    }
    if ((info->kinds & (1u << kind)) == 0) fail(r, "the view's kind doesn't take the property");
    if (info->value != r->value) fail(r, "the value is of another kind than the property's");
    vxui_ios_set(v, kind, r);
    slot *s = slot_of(r->id);
    if (s != NULL && r->arg < 64) s->props |= 1ull << r->arg;
}

// Sets the frame of [v] through its bounds and center, which a transform
// leaves alone, keeping the bounds' origin, a scroll view's offset.
static void frame(UIView *v, vxui_rect f) {
    CGRect b = v.bounds;
    b.size = CGSizeMake(f.width, f.height);
    v.bounds = b;
    CGPoint a = v.layer.anchorPoint;
    v.center = CGPointMake(f.x + f.width * a.x, f.y + f.height * a.y);
    if (vxui_ios_corner_radius(v) > 0) round_corners(v);
}

static void event(const vxui_decoded *r) {
    live(r, r->id);
    uint32_t kinds = vxui_event_kinds((uint16_t)r->arg);
    if (kinds == 0) {
        unknown(r, "unknown event kind");
        return;
    }
    slot *s = slot_of(r->id);
    if (s == NULL || (kinds & (1u << s->kind)) == 0) fail(r, "the view's kind doesn't send the event");
    bool on = (r->flags & VXUI_EVENT_ON) != 0;
    uint32_t bit = r->arg < 32 ? 1u << r->arg : 0;
    s->events = on ? (s->events | bit) : (s->events & ~bit);
    vxui_ios_switch_event(views[r->id & VXUI_ID_INDEX], s->kind, (uint16_t)r->arg, on);
}

static void apply_record(const vxui_decoded *r) {
    switch (r->op) {
    case VXUI_OP_create:
        create(r);
        break;
    case VXUI_OP_destroy: {
        UIView *v = live(r, r->id);
        [v removeFromSuperview];
        forget(v);
        break;
    }
    case VXUI_OP_insert:
    case VXUI_OP_move:
        place(r);
        break;
    case VXUI_OP_set:
        set(r);
        break;
    case VXUI_OP_frame:
        frame(live(r, r->id), r->as.rect);
        break;
    case VXUI_OP_event:
        event(r);
        break;
    case VXUI_OP_intern:
        interned[@(r->arg)] = string_of(r);
        break;
    default:
        unknown(r, "unknown op");
        break;
    }
}

static void apply(void *ctx, const uint8_t *buf, size_t len) {
    (void)ctx;
    vxui_decoder d;
    if (!vxui_decoder_init(&d, buf, len)) {
        fprintf(stderr, "vxui ios: malformed patch buffer: %s\n", d.error);
        abort();
    }
    vxui_decoder *dp = &d;
    // Nothing in the block throws: every failure aborts the program, and an
    // Objective-C exception ends it too, so applying is never left set.
    applying = true;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        vxui_decoded r;
        vxui_decode_status s;
        while ((s = vxui_decode_next(dp, &r)) != VXUI_DECODE_END) {
            if (s == VXUI_DECODE_ERROR) {
                fprintf(stderr, "vxui ios: malformed patch buffer: %s\n", dp->error);
                abort();
            }
            if (s == VXUI_DECODE_UNKNOWN) {
                unknown(&r, "unknown record");
                continue;
            }
            apply_record(&r);
        }
    }];
    [CATransaction commit];
    applying = false;
}

static void request_frame(void *ctx) {
    (void)ctx;
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void release(void *ctx) {
    (void)ctx;
    for (size_t i = 0; i < capacity; i++) {
        if (slots[i].id != 0) [views[i] removeFromSuperview];
    }
    free(slots);
    slots = NULL;
    capacity = 0;
    views = nil;
    interned = nil;
    root = nil;
}

static const vxui_backend backend = {VXUI_ABI, "ios", NULL, apply, vxui_ios_measure_text, vxui_ios_measure_control,
                                     request_frame, release};

const vxui_backend *vxui_ios_backend(UIView *view) {
    root = view;
    root.tag = 0;
    views = [NSMutableArray array];
    interned = [NSMutableDictionary dictionary];
    return &backend;
}
