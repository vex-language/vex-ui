// Labels drawn from their properties: one style, or spans laid over the text,
// with links found under a touch and text the user can copy.
#import "vxui_ios.h"

#import <objc/runtime.h>

static NSString *const copy_name = @"vxui.copy";

// Returns the UTF-16 index of each UTF-8 offset of [text], one past its end
// included.
static NSData *utf16_offsets(NSString *text, size_t *count) {
    const char *u = text.UTF8String;
    size_t n = strlen(u);
    NSMutableData *d = [NSMutableData dataWithLength:(n + 1) * sizeof(NSUInteger)];
    NSUInteger *at = d.mutableBytes, k = 0;
    for (size_t i = 0; i < n;) {
        uint8_t c = (uint8_t)u[i];
        size_t len = c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        for (size_t j = 0; j < len && i + j <= n; j++) at[i + j] = k;
        i += len;
        k += len == 4 ? 2 : 1;
    }
    at[n] = k;
    *count = n;
    return d;
}

NSAttributedString *vxui_ios_attributed(NSString *text, const uint8_t *spans, size_t len, UIFont *font,
                                        UIColor *color, UIColor *tint,
                                        NSMutableDictionary<NSNumber *, NSValue *> *links) {
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc]
        initWithString:text
            attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}];
    size_t bytes;
    NSData *offsets = utf16_offsets(text, &bytes);
    const NSUInteger *at = offsets.bytes;
    int64_t count = vxui_spans_count(spans, (int64_t)len, (int64_t)bytes);
    for (int64_t i = 0; i < count; i++) {
        vxui_span s = vxui_spans_get(spans, (int64_t)len, i);
        NSRange r = NSMakeRange(at[s.start], at[s.end] - at[s.start]);
        if (r.length == 0) continue;
        uint32_t fontBits = VXUI_SPAN_size | VXUI_SPAN_weight | VXUI_SPAN_design | VXUI_SPAN_italic | VXUI_SPAN_family;
        if (s.set & fontBits) {
            const char *family = vxui_spans_family(spans, (int64_t)len, i);
            double size = (s.set & VXUI_SPAN_size) ? s.size : font.pointSize;
            UIFont *f = vxui_ios_font(size, family != NULL ? @(family) : nil, s.weight, (s.set & VXUI_SPAN_italic) != 0,
                                      s.design);
            [a addAttribute:NSFontAttributeName value:f range:r];
        }
        if (s.set & VXUI_SPAN_color) {
            UIColor *c = (s.set & VXUI_SPAN_darkColor) ? vxui_ios_dynamic_color(s.color, s.dark_color)
                                                       : vxui_ios_color(s.color);
            [a addAttribute:NSForegroundColorAttributeName value:c range:r];
        } else if (s.set & VXUI_SPAN_link) {
            [a addAttribute:NSForegroundColorAttributeName value:tint range:r];
        }
        if (s.set & VXUI_SPAN_underline) [a addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        if (s.set & VXUI_SPAN_strikethrough) {
            [a addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        }
        if ((s.set & VXUI_SPAN_link) && links != nil) links[@(i)] = [NSValue valueWithRange:r];
    }
    return a;
}

// A link inside a label, read and activated on its own by assistive
// technologies.
@interface VXUILinkElement : UIAccessibilityElement
@property(nonatomic) NSInteger index;
@property(nonatomic) NSRange range;
@end

@implementation VXUILinkElement
- (CGRect)accessibilityFrameInContainerSpace {
    return [(VXUILabel *)self.accessibilityContainer rectForRange:self.range];
}

- (BOOL)accessibilityActivate {
    VXUILabel *l = self.accessibilityContainer;
    CGRect r = [l rectForRange:self.range];
    return vxui_ios_send_link(l, self.index, CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)));
}
@end

@interface VXUILabel () <UIEditMenuInteractionDelegate>
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSValue *> *linkRanges;
@property(nonatomic, strong) UIEditMenuInteraction *menu;
@end

@implementation VXUILabel {
    // The size the gradient of the text was last drawn at.
    CGSize _patternSize;
}

- (NSDictionary<NSNumber *, NSValue *> *)links {
    return self.linkRanges ?: @{};
}

- (NSTextAlignment)drawnAlignment {
    bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    switch (self.alignment) {
    case VXUI_CASE_textAlignment_center: return NSTextAlignmentCenter;
    case VXUI_CASE_textAlignment_trailing: return rtl ? NSTextAlignmentLeft : NSTextAlignmentRight;
    default: return NSTextAlignmentNatural;
    }
}

- (void)refresh {
    NSString *text = self.plain ?: @"";
    UIColor *color = self.plainColor ?: [UIColor labelColor];
    CGSize size = self.bounds.size;
    _patternSize = size;
    if (self.gradient != nil && size.width > 0 && size.height > 0) {
        bool rtl = self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        color = [UIColor colorWithPatternImage:[self.gradient imageOfSize:size traits:self.traitCollection rtl:rtl]];
    }
    UIFont *font = self.plainFont ?: [UIFont systemFontOfSize:16];
    if (self.spans.length == 0) {
        self.linkRanges = nil;
        self.text = text;
        self.font = font;
        self.textColor = color;
    } else {
        self.linkRanges = [NSMutableDictionary dictionary];
        self.attributedText = vxui_ios_attributed(text, self.spans.bytes, self.spans.length, font, color,
                                                  self.tintColor, self.linkRanges);
    }
    self.textAlignment = [self drawnAlignment];
    [self updateAccessibility];
}

// Makes a label with links a container of the whole text and one element per
// link, in text order.
- (void)updateAccessibility {
    if (self.linkRanges.count == 0) {
        self.isAccessibilityElement = YES;
        self.accessibilityElements = nil;
        return;
    }
    self.isAccessibilityElement = NO;
    UIAccessibilityElement *whole = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
    whole.accessibilityLabel = self.accessibilityLabel ?: self.plain;
    whole.accessibilityTraits = UIAccessibilityTraitStaticText;
    whole.accessibilityFrameInContainerSpace = self.bounds;
    NSMutableArray *elements = [NSMutableArray arrayWithObject:whole];
    NSArray<NSNumber *> *order = [self.linkRanges keysSortedByValueUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        return a.rangeValue.location < b.rangeValue.location ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (NSNumber *i in order) {
        VXUILinkElement *e = [[VXUILinkElement alloc] initWithAccessibilityContainer:self];
        e.index = i.integerValue;
        e.range = self.linkRanges[i].rangeValue;
        e.accessibilityLabel = [self.attributedText.string substringWithRange:e.range];
        e.accessibilityTraits = UIAccessibilityTraitLink;
        [elements addObject:e];
    }
    self.accessibilityElements = elements;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // A gradient is drawn again for a new size.
    if (self.gradient != nil && !CGSizeEqualToSize(_patternSize, self.bounds.size)) [self refresh];
    UIAccessibilityElement *whole = self.accessibilityElements.firstObject;
    if (whole != nil) whole.accessibilityFrameInContainerSpace = self.bounds;
}

- (void)tintColorDidChange {
    [super tintColorDidChange];
    if (self.linkRanges.count > 0) [self refresh];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    // Trailing alignment flips with the layout direction.
    [self registerForTraitChanges:@[ UITraitLayoutDirection.class ] withAction:@selector(directionChanged)];
    [self registerForTraitChanges:@[ UITraitUserInterfaceStyle.class, UITraitAccessibilityContrast.class ]
                       withAction:@selector(appearanceChanged)];
    return self;
}

- (void)directionChanged {
    self.textAlignment = [self drawnAlignment];
    if (self.gradient != nil) [self refresh];
}

// Draws a gradient again in the new appearance's colours.
- (void)appearanceChanged {
    if (self.gradient != nil) [self refresh];
}

// Returns the text laid out as the label draws it, with its top left corner.
- (NSLayoutManager *)layoutWithOrigin:(CGPoint *)origin container:(NSTextContainer **)container {
    NSMutableAttributedString *a = [self.attributedText mutableCopy];
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.alignment = self.textAlignment;
    p.lineBreakMode = self.lineBreakMode;
    [a addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, a.length)];
    NSTextStorage *storage = [[NSTextStorage alloc] initWithAttributedString:a];
    NSLayoutManager *layout = [NSLayoutManager new];
    NSTextContainer *c = [[NSTextContainer alloc] initWithSize:self.bounds.size];
    c.lineFragmentPadding = 0;
    c.maximumNumberOfLines = (NSUInteger)self.numberOfLines;
    c.lineBreakMode = self.lineBreakMode;
    [layout addTextContainer:c];
    [storage addLayoutManager:layout];
    CGRect used = [layout usedRectForTextContainer:c];
    *origin = CGPointMake(0, (self.bounds.size.height - used.size.height) / 2);
    *container = c;
    // A layout manager doesn't keep its storage alive, so tie them together.
    objc_setAssociatedObject(layout, &copy_name, storage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return layout;
}

- (NSInteger)linkAtPoint:(CGPoint)point {
    if (self.linkRanges.count == 0) return -1;
    CGPoint origin;
    NSTextContainer *c;
    NSLayoutManager *layout = [self layoutWithOrigin:&origin container:&c];
    CGPoint p = CGPointMake(point.x - origin.x, point.y - origin.y);
    CGFloat fraction;
    NSUInteger glyph = [layout glyphIndexForPoint:p inTextContainer:c fractionOfDistanceThroughGlyph:&fraction];
    CGRect box = [layout boundingRectForGlyphRange:NSMakeRange(glyph, 1) inTextContainer:c];
    if (!CGRectContainsPoint(CGRectInset(box, -4, -4), p)) return -1;
    NSUInteger ch = [layout characterIndexForGlyphAtIndex:glyph];
    for (NSNumber *i in self.linkRanges) {
        if (NSLocationInRange(ch, self.linkRanges[i].rangeValue)) return i.integerValue;
    }
    return -1;
}

- (CGRect)rectForRange:(NSRange)range {
    CGPoint origin;
    NSTextContainer *c;
    NSLayoutManager *layout = [self layoutWithOrigin:&origin container:&c];
    NSRange glyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:NULL];
    CGRect r = [layout boundingRectForGlyphRange:glyphs inTextContainer:c];
    return CGRectOffset(r, origin.x, origin.y);
}

- (void)setSelectable:(BOOL)selectable {
    if (_selectable == selectable) return;
    _selectable = selectable;
    UIGestureRecognizer *press = nil;
    for (UIGestureRecognizer *g in self.gestureRecognizers) {
        if ([g.name isEqualToString:copy_name]) press = g;
    }
    if (selectable && press == nil) {
        press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(pressed:)];
        press.name = copy_name;
        [self addGestureRecognizer:press];
        self.menu = [[UIEditMenuInteraction alloc] initWithDelegate:self];
        [self addInteraction:self.menu];
    } else if (!selectable && press != nil) {
        [self removeGestureRecognizer:press];
        [self removeInteraction:self.menu];
        self.menu = nil;
    }
    self.userInteractionEnabled = self.gestureRecognizers.count > 0;
}

- (void)pressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self becomeFirstResponder];
    CGPoint p = [g locationInView:self];
    [self.menu presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:p]];
}

- (BOOL)canBecomeFirstResponder {
    return self.selectable;
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(copy:)) return self.selectable;
    (void)sender;
    return NO;
}

- (void)copy:(id)sender {
    (void)sender;
    [UIPasteboard generalPasteboard].string = self.plain ?: @"";
}
@end

bool vxui_ios_tap_link(UIView *v, NSInteger index) {
    if (![v isKindOfClass:[VXUILabel class]]) return false;
    VXUILabel *l = (VXUILabel *)v;
    NSValue *range = l.links[@(index)];
    if (range == nil) return false;
    CGRect r = [l rectForRange:range.rangeValue];
    CGPoint p = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    return [l linkAtPoint:p] == index && vxui_ios_send_link(l, index, p);
}
