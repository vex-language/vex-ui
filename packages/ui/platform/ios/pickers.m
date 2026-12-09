// Pickers, date pickers, menu buttons and the menus of other views, built
// from the platform's own controls and menus.
#import "vxui_ios.h"

#import <objc/runtime.h>

#include <math.h>

// The space between a title and its control.
static const CGFloat gap = 8;

// Returns whether [length] is a length offered, not the unbounded one.
static bool offered(CGFloat length) {
    return length > 0 && length < CGFLOAT_MAX / 2;
}

static bool right_to_left(UIView *v) {
    return v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
}

#pragma mark - Menus

static char menuKey;

// The encoded menu of a view and the actions of its items by index, kept
// so a test chooses an item through the action the menu runs.
@interface VXUIMenuData : NSObject
@property(nonatomic, copy) NSData *bytes;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, void (^)(void)> *choices;
@end

@implementation VXUIMenuData
@end

static VXUIMenuData *menu_data(UIView *v) {
    return objc_getAssociatedObject(v, &menuKey);
}

// Returns the entries from [*at] on, [count] of them with those inside
// them, of the menu [d] of [v] as menu elements, moving [*at] past them.
static NSArray<UIMenuElement *> *elements(UIView *v, VXUIMenuData *d, int64_t *at, int64_t count) {
    const uint8_t *p = d.bytes.bytes;
    int64_t len = (int64_t)d.bytes.length;
    NSMutableArray<UIMenuElement *> *out = [NSMutableArray array];
    __weak UIView *weak = v;
    for (int64_t n = 0; n < count; n++) {
        int64_t index = *at;
        vxui_menu_entry e = vxui_menu_get(p, len, index);
        (*at)++;
        NSString *title = @(e.title);
        UIImage *image = e.icon[0] != 0 ? [UIImage systemImageNamed:@(e.icon)] : nil;
        if (e.kind == VXUI_MENU_item) {
            void (^choose)(void) = ^{
              UIView *s = weak;
              if (s != nil) vxui_ios_send_menu(s, index);
            };
            UIAction *a = [UIAction actionWithTitle:title
                                              image:image
                                         identifier:nil
                                            handler:^(UIAction *action) {
                                              (void)action;
                                              choose();
                                            }];
            if (e.flags & VXUI_MENU_FLAG_destructive) a.attributes |= UIMenuElementAttributesDestructive;
            if (e.flags & VXUI_MENU_FLAG_disabled) {
                a.attributes |= UIMenuElementAttributesDisabled;
            } else {
                d.choices[@(index)] = choose;
            }
            if (e.flags & VXUI_MENU_FLAG_checked) a.state = UIMenuElementStateOn;
            [out addObject:a];
            continue;
        }
        NSArray<UIMenuElement *> *inner = elements(v, d, at, e.children);
        UIMenuOptions options = e.kind == VXUI_MENU_section ? UIMenuOptionsDisplayInline : 0;
        [out addObject:[UIMenu menuWithTitle:title image:image identifier:nil options:options children:inner]];
    }
    return out;
}

// Returns the menu [v] shows, built again from its encoded entries, or nil
// when it has none.
static UIMenu *build_menu(UIView *v) {
    VXUIMenuData *d = menu_data(v);
    if (d == nil) return nil;
    d.choices = [NSMutableDictionary dictionary];
    int64_t count = vxui_menu_count(d.bytes.bytes, (int64_t)d.bytes.length);
    int64_t at = 0;
    NSMutableArray<UIMenuElement *> *top = [NSMutableArray array];
    // The top level is read entry by entry, since a count covers every
    // entry and the top level holds only some of them.
    while (at < count) [top addObjectsFromArray:elements(v, d, &at, 1)];
    return [UIMenu menuWithChildren:top];
}

// Opens the menu of a view that isn't a menu's button when long-pressed.
@interface VXUIContextMenus : NSObject <UIContextMenuInteractionDelegate>
@end

@implementation VXUIContextMenus
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    UIView *v = interaction.view;
    if (menu_data(v) == nil) return nil;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
                                                      (void)suggested;
                                                      return build_menu(v);
                                                    }];
}
@end

static UIContextMenuInteraction *context_interaction(UIView *v) {
    for (id<UIInteraction> i in v.interactions) {
        if ([(NSObject *)i isKindOfClass:[UIContextMenuInteraction class]]) return (UIContextMenuInteraction *)i;
    }
    return nil;
}

void vxui_ios_set_menu(UIView *v, uint16_t kind, const uint8_t *p, int64_t len) {
    VXUIMenuData *d = nil;
    if (len > 0) {
        d = [VXUIMenuData new];
        d.bytes = [NSData dataWithBytes:p length:(NSUInteger)len];
    }
    objc_setAssociatedObject(v, &menuKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (kind == VXUI_KIND_menuButton) {
        UIButton *b = (UIButton *)v;
        b.menu = build_menu(v) ?: [UIMenu menuWithChildren:@[]];
        return;
    }
    static VXUIContextMenus *delegate;
    if (delegate == nil) delegate = [VXUIContextMenus new];
    UIContextMenuInteraction *i = context_interaction(v);
    if (d != nil && i == nil) {
        [v addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:delegate]];
    } else if (d == nil && i != nil) {
        [v removeInteraction:i];
    }
    if (d != nil) build_menu(v);
    // Labels and images take touches only while something listens.
    if (kind == VXUI_KIND_label || kind == VXUI_KIND_image) {
        v.userInteractionEnabled = d != nil || v.gestureRecognizers.count > 0;
    }
}

bool vxui_ios_has_menu(UIView *v) {
    return menu_data(v) != nil;
}

NSString *vxui_ios_menu_text(UIView *v) {
    VXUIMenuData *d = menu_data(v);
    const uint8_t *p = d.bytes.bytes;
    int64_t len = (int64_t)d.bytes.length;
    int64_t count = vxui_menu_count(p, len);
    if (count < 0) return [NSString stringWithFormat:@"malformed(%lld)", (long long)len];
    // Each open list holds the printed entries of a section or submenu and
    // how many of its entries are still to come.
    NSMutableArray<NSMutableArray<NSString *> *> *lists = [NSMutableArray arrayWithObject:[NSMutableArray array]];
    NSMutableArray<NSNumber *> *left = [NSMutableArray arrayWithObject:@(-1)];
    NSMutableArray<NSString *> *heads = [NSMutableArray arrayWithObject:@""];
    for (int64_t i = 0; i < count; i++) {
        vxui_menu_entry e = vxui_menu_get(p, len, i);
        NSString *title = @(e.title);
        if (e.kind == VXUI_MENU_item) {
            NSMutableString *s = [title mutableCopy];
            if (e.flags & VXUI_MENU_FLAG_checked) [s appendString:@" ✓"];
            if (e.flags & VXUI_MENU_FLAG_destructive) [s appendString:@" !"];
            if (e.flags & VXUI_MENU_FLAG_disabled) [s appendString:@" ~"];
            [lists.lastObject addObject:s];
        } else {
            NSString *head = e.kind == VXUI_MENU_section
                                 ? (title.length > 0 ? [NSString stringWithFormat:@"— %@", title] : @"—")
                                 : title;
            [lists addObject:[NSMutableArray array]];
            [left addObject:@(e.children + 1)];
            [heads addObject:e.kind == VXUI_MENU_section ? [@"|" stringByAppendingString:head] : head];
        }
        // Closes the lists whose entries have all come.
        for (;;) {
            NSInteger top = (NSInteger)left.count - 1;
            if (top == 0) break;
            left[top] = @(left[top].longLongValue - 1);
            if (left[top].longLongValue > 0) break;
            NSArray<NSString *> *inner = lists.lastObject;
            NSString *head = heads.lastObject;
            [lists removeLastObject];
            [left removeLastObject];
            [heads removeLastObject];
            if ([head hasPrefix:@"|"]) {
                [lists.lastObject addObject:[head substringFromIndex:1]];
                [lists.lastObject addObjectsFromArray:inner];
            } else {
                [lists.lastObject addObject:[NSString stringWithFormat:@"%@ >[%@]", head,
                                                                         [inner componentsJoinedByString:@", "]]];
            }
        }
    }
    return [NSString stringWithFormat:@"[%@]", [lists.firstObject componentsJoinedByString:@", "]];
}

bool vxui_ios_choose_menu(UIView *v, NSInteger index) {
    uint32_t id = (uint32_t)v.tag;
    if (!(vxui_ios_events_on(id) & (1u << VXUI_EVENT_menuSelect))) return false;
    VXUIMenuData *d = menu_data(v);
    void (^choose)(void) = d.choices[@(index)];
    if (choose == nil) return false;
    choose();
    return true;
}

#pragma mark - Pickers

@implementation VXUIPicker {
    UILabel *_label;
    UIButton *_button;
    UISegmentedControl *_segments;
    UIPickerView *_wheel;
    // The options the wheel shows, or nil when its rows load again.
    NSArray<NSString *> *_wheelOptions;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _title = @"";
        _options = @[];
        _chosen = -1;
        _font = [UIFont systemFontOfSize:16];
        _label = [UILabel new];
        _label.isAccessibilityElement = NO;
        [self addSubview:_label];
        [self rebuild];
    }
    return self;
}

- (bool)menuLook {
    return self.look != VXUI_CASE_pickerStyle_segmented && self.look != VXUI_CASE_pickerStyle_wheel;
}

// Makes the platform control for the look, dropping the others.
- (void)rebuild {
    [_button removeFromSuperview];
    [_segments removeFromSuperview];
    [_wheel removeFromSuperview];
    _button = nil;
    _segments = nil;
    _wheel = nil;
    _wheelOptions = nil;
    if (self.look == VXUI_CASE_pickerStyle_segmented) {
        _segments = [UISegmentedControl new];
        [_segments addTarget:self action:@selector(segmented) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_segments];
    } else if (self.look == VXUI_CASE_pickerStyle_wheel) {
        _wheel = [UIPickerView new];
        _wheel.dataSource = self;
        _wheel.delegate = self;
        _wheel.isAccessibilityElement = NO;
        [self addSubview:_wheel];
    } else {
        _button = [UIButton buttonWithConfiguration:[UIButtonConfiguration plainButtonConfiguration] primaryAction:nil];
        _button.showsMenuAsPrimaryAction = YES;
        _button.isAccessibilityElement = NO;
        [self addSubview:_button];
    }
    self.isAccessibilityElement = !_segments;
    [self refresh];
}

// Whether the title is drawn: by a menu picker asked to.
- (bool)titled {
    return self.showsTitle && _button != nil;
}

// Shows the options, the selection, the font and the colours again.
- (void)refresh {
    _label.text = self.title;
    _label.font = self.font;
    _label.textColor = self.titleColor ?: [UIColor labelColor];
    _label.enabled = self.enabled;
    _label.hidden = ![self titled];
    if (_segments != nil) {
        // Segments made again mid-tap lose the tap, so unchanged ones stay.
        if (![[self segmentTitles] isEqualToArray:self.options]) {
            [_segments removeAllSegments];
            for (NSUInteger i = 0; i < self.options.count; i++) {
                [_segments insertSegmentWithTitle:self.options[i] atIndex:i animated:NO];
            }
        }
        _segments.selectedSegmentIndex = self.chosen >= 0 && self.chosen < (NSInteger)self.options.count
                                             ? self.chosen
                                             : UISegmentedControlNoSegment;
        NSMutableDictionary *a = [NSMutableDictionary dictionaryWithObject:self.font forKey:NSFontAttributeName];
        if (self.titleColor != nil) a[NSForegroundColorAttributeName] = self.titleColor;
        [_segments setTitleTextAttributes:a forState:UIControlStateNormal];
        _segments.selectedSegmentTintColor = nil;
        _segments.enabled = self.enabled;
        _segments.accessibilityLabel = self.title;
        _segments.accessibilityValue = _segments.selectedSegmentIndex == UISegmentedControlNoSegment ? nil : self.options[self.chosen];
    } else if (_wheel != nil) {
        // A wheel loaded or turned again stops where a user's swipe left
        // it, so it is only when its rows or row change.
        if (![_wheelOptions isEqualToArray:self.options]) {
            _wheelOptions = [self.options copy];
            [_wheel reloadAllComponents];
        }
        if (self.chosen >= 0 && self.chosen < (NSInteger)self.options.count &&
            [_wheel selectedRowInComponent:0] != self.chosen) {
            [_wheel selectRow:self.chosen inComponent:0 animated:NO];
        }
        _wheel.userInteractionEnabled = self.enabled;
    } else {
        _button.configuration = [self buttonConfiguration:[self shownTitle]];
        NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
        __weak VXUIPicker *weak = self;
        for (NSUInteger i = 0; i < self.options.count; i++) {
            UIAction *a = [UIAction actionWithTitle:self.options[i]
                                              image:nil
                                         identifier:nil
                                            handler:^(UIAction *action) {
                                              (void)action;
                                              [weak choose:(NSInteger)i];
                                            }];
            if ((NSInteger)i == self.chosen) a.state = UIMenuElementStateOn;
            [actions addObject:a];
        }
        // The platform marks the chosen option itself only while one is,
        // and stops the app for a menu with none.
        bool chosen = self.chosen >= 0 && self.chosen < (NSInteger)self.options.count;
        _button.changesSelectionAsPrimaryAction = NO;
        _button.menu = [UIMenu menuWithChildren:actions];
        _button.changesSelectionAsPrimaryAction = chosen;
        _button.enabled = self.enabled;
    }
    [self setNeedsLayout];
}

// Returns the titles of the segments shown.
- (NSArray<NSString *> *)segmentTitles {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSUInteger i = 0; i < _segments.numberOfSegments; i++) {
        [titles addObject:[_segments titleForSegmentAtIndex:i] ?: @""];
    }
    return titles;
}

// Returns the title of the selected option, or "" when none is.
- (NSString *)shownTitle {
    return self.chosen >= 0 && self.chosen < (NSInteger)self.options.count ? self.options[self.chosen] : @"";
}

- (UIButtonConfiguration *)buttonConfiguration:(NSString *)title {
    UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
    c.title = title;
    c.baseForegroundColor = self.titleColor;
    c.indicator = UIButtonConfigurationIndicatorPopup;
    UIFont *font = self.font;
    c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *in) {
      NSMutableDictionary *out = [in mutableCopy];
      out[NSFontAttributeName] = font;
      return out;
    };
    return c;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    [self refresh];
}

- (void)setShowsTitle:(BOOL)showsTitle {
    _showsTitle = showsTitle;
    [self refresh];
}

- (void)setOptions:(NSArray<NSString *> *)options {
    _options = [options copy];
    [self refresh];
}

- (void)setChosen:(NSInteger)chosen {
    _chosen = chosen;
    [self refresh];
}

- (void)setLook:(uint32_t)look {
    if (look == _look) return;
    _look = look;
    [self rebuild];
}

- (void)setTitleColor:(UIColor *)titleColor {
    _titleColor = titleColor;
    _wheelOptions = nil;
    [self refresh];
}

- (void)setFont:(UIFont *)font {
    _font = font;
    _wheelOptions = nil;
    [self refresh];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self refresh];
}

- (void)choose:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.options.count) return;
    self.chosen = index;
    vxui_ios_send_value(self, (double)index, 0);
}

- (BOOL)touch:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.options.count || !self.enabled) return NO;
    if (_segments != nil) {
        CGRect b = _segments.bounds;
        CGFloat w = b.size.width / (CGFloat)self.options.count;
        CGFloat x = w * ((CGFloat)index + 0.5);
        if (right_to_left(self)) x = b.size.width - x;
        if (!vxui_ios_reaches(_segments, CGPointMake(x, CGRectGetMidY(b)))) return NO;
        _segments.selectedSegmentIndex = index;
        [_segments sendActionsForControlEvents:UIControlEventValueChanged];
        return YES;
    }
    UIView *part = _wheel ?: (UIView *)_button;
    if (!vxui_ios_reaches(part, CGPointMake(CGRectGetMidX(part.bounds), CGRectGetMidY(part.bounds)))) return NO;
    if (_wheel != nil) {
        [_wheel selectRow:index inComponent:0 animated:NO];
        [self pickerView:_wheel didSelectRow:index inComponent:0];
    } else {
        [self choose:index];
    }
    return YES;
}

- (void)segmented {
    [self choose:_segments.selectedSegmentIndex];
}

- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)p {
    return 1;
}

- (NSInteger)pickerView:(UIPickerView *)p numberOfRowsInComponent:(NSInteger)c {
    return (NSInteger)self.options.count;
}

- (NSAttributedString *)pickerView:(UIPickerView *)p attributedTitleForRow:(NSInteger)row forComponent:(NSInteger)c {
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithObject:self.font forKey:NSFontAttributeName];
    if (self.titleColor != nil) a[NSForegroundColorAttributeName] = self.titleColor;
    return [[NSAttributedString alloc] initWithString:self.options[(NSUInteger)row] attributes:a];
}

- (void)pickerView:(UIPickerView *)p didSelectRow:(NSInteger)row inComponent:(NSInteger)c {
    [self choose:row];
}

- (CGSize)sizeThatFits:(CGSize)size {
    if (_wheel != nil) {
        CGSize fit = [_wheel sizeThatFits:CGSizeZero];
        return CGSizeMake(offered(size.width) ? size.width : 320, fit.height > 0 ? fit.height : 216);
    }
    if (_segments != nil) {
        CGSize fit = [_segments sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        return CGSizeMake(offered(size.width) ? MAX(fit.width, size.width) : ceil(fit.width), ceil(fit.height));
    }
    // As wide as the widest option, so choosing doesn't move the views
    // around it.
    UIButton *sizer = [UIButton buttonWithConfiguration:[self buttonConfiguration:@""] primaryAction:nil];
    CGSize most = [sizer sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    for (NSString *o in self.options) {
        sizer.configuration = [self buttonConfiguration:o];
        CGSize s = [sizer sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        most = CGSizeMake(MAX(most.width, s.width), MAX(most.height, s.height));
    }
    CGSize button = CGSizeMake(ceil(most.width), MAX(ceil(most.height), 36));
    if (![self titled]) return button;
    CGSize text = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGFloat natural = ceil(text.width) + gap + button.width;
    return CGSizeMake(offered(size.width) ? MAX(natural, size.width) : natural, MAX(button.height, ceil(text.height)));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (_button != nil) {
        CGSize s = [_button sizeThatFits:b.size];
        CGFloat w = MIN(s.width, b.size.width);
        bool rtl = right_to_left(self);
        // The button keeps its own width: on the leading edge, or on the
        // trailing edge after the title.
        bool trailing = [self titled] != rtl;
        CGFloat x = trailing ? b.size.width - w : 0;
        _button.frame = CGRectMake(x, 0, w, b.size.height);
        CGFloat lw = MAX(b.size.width - w - gap, 0);
        _label.frame = CGRectMake(rtl ? b.size.width - lw : 0, 0, lw, b.size.height);
    } else {
        (_segments ?: (UIView *)_wheel).frame = b;
    }
}

// The segments are elements of their own; a menu is a button and a wheel
// is adjustable, read with the picker's title.
- (NSString *)accessibilityLabel {
    return [super accessibilityLabel] ?: self.title;
}

- (NSString *)accessibilityValue {
    return [self shownTitle];
}

- (UIAccessibilityTraits)accessibilityTraits {
    UIAccessibilityTraits t = _wheel != nil ? UIAccessibilityTraitAdjustable : UIAccessibilityTraitButton;
    return self.enabled ? t : t | UIAccessibilityTraitNotEnabled;
}

- (void)accessibilityIncrement {
    if (_wheel != nil && self.chosen + 1 < (NSInteger)self.options.count) [self choose:self.chosen + 1];
}

- (void)accessibilityDecrement {
    if (_wheel != nil && self.chosen > 0) [self choose:self.chosen - 1];
}

- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
    if (_button != nil) return vxui_ios_hit_control(self, _button, p, event) ?: [super hitTest:p withEvent:event];
    return [super hitTest:p withEvent:event];
}
@end

#pragma mark - Date pickers

@implementation VXUIDatePicker {
    UILabel *_label;
    UIDatePicker *_picker;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _title = @"";
        _minDate = NAN;
        _maxDate = NAN;
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:16];
        _label.textColor = [UIColor labelColor];
        _picker = [UIDatePicker new];
        _picker.datePickerMode = UIDatePickerModeDate;
        _picker.preferredDatePickerStyle = UIDatePickerStyleCompact;
        _picker.date = [NSDate dateWithTimeIntervalSince1970:0];
        [_picker addTarget:self action:@selector(picked) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_label];
        [self addSubview:_picker];
    }
    return self;
}

- (UILabel *)label {
    return _label;
}

- (UIDatePicker *)picker {
    return _picker;
}

// Whether the title is drawn: only beside a compact picker.
- (bool)titled {
    return _picker.preferredDatePickerStyle == UIDatePickerStyleCompact;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.text = title;
    _picker.accessibilityLabel = title;
    [self setNeedsLayout];
}

- (void)setTitleColor:(UIColor *)titleColor {
    _titleColor = titleColor;
    _label.textColor = titleColor ?: [UIColor labelColor];
}

- (void)setFont:(UIFont *)font {
    _label.font = font;
    [self setNeedsLayout];
}

- (UIFont *)font {
    return _label.font;
}

- (void)setDate:(double)date {
    _date = date;
    _picker.date = [NSDate dateWithTimeIntervalSince1970:date];
}

- (void)setMinDate:(double)minDate {
    _minDate = minDate;
    _picker.minimumDate = isnan(minDate) ? nil : [NSDate dateWithTimeIntervalSince1970:minDate];
}

- (void)setMaxDate:(double)maxDate {
    _maxDate = maxDate;
    _picker.maximumDate = isnan(maxDate) ? nil : [NSDate dateWithTimeIntervalSince1970:maxDate];
}

- (void)setComponents:(uint32_t)components {
    _components = components;
    _picker.datePickerMode = components == VXUI_CASE_dateComponents_time          ? UIDatePickerModeTime
                             : components == VXUI_CASE_dateComponents_dateAndTime ? UIDatePickerModeDateAndTime
                                                                                  : UIDatePickerModeDate;
    [self setNeedsLayout];
}

- (void)setLook:(uint32_t)look {
    _look = look;
    _picker.preferredDatePickerStyle = look == VXUI_CASE_datePickerStyle_inline ? UIDatePickerStyleInline
                                       : look == VXUI_CASE_datePickerStyle_wheel ? UIDatePickerStyleWheels
                                                                                 : UIDatePickerStyleCompact;
    _label.hidden = ![self titled];
    [self setNeedsLayout];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    _picker.enabled = enabled;
    _label.enabled = enabled;
}

- (void)setTintColor:(UIColor *)tintColor {
    [super setTintColor:tintColor];
    _picker.tintColor = tintColor;
}

- (void)pick:(double)date {
    self.date = date;
    vxui_ios_send_value(self, date, 0);
}

- (void)picked {
    [self pick:_picker.date.timeIntervalSince1970];
}

// Returns the size of a compact picker's own button, which, unlike the
// other looks, takes any width offered to it.
- (CGSize)compactSize {
    CGSize s = [_picker systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    return CGSizeMake(ceil(s.width), ceil(s.height));
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize fit = [self titled] ? [self compactSize] : [_picker sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    if (![self titled]) {
        return CGSizeMake(offered(size.width) ? size.width : MAX(ceil(fit.width), 320), ceil(fit.height));
    }
    CGSize text = [_label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CGFloat width = offered(size.width) ? size.width : ceil(text.width) + gap + ceil(fit.width);
    return CGSizeMake(width, MAX(ceil(fit.height), ceil(text.height)));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (![self titled]) {
        _picker.frame = b;
        return;
    }
    CGFloat w = MIN([self compactSize].width, b.size.width);
    bool rtl = right_to_left(self);
    _picker.frame = CGRectMake(rtl ? 0 : b.size.width - w, 0, w, b.size.height);
    CGFloat lw = MAX(b.size.width - w - gap, 0);
    _label.frame = CGRectMake(rtl ? b.size.width - lw : 0, 0, lw, b.size.height);
}
@end
