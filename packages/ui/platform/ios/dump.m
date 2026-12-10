// The native tree read back from the UIKit views, printed as the headless
// backend prints its own, for the contract and view tests.
#import "vxui_ios.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

// Returns [v] with no decimal point when it is whole, else in the fewest
// digits that read back as [v].
static NSString *number(double v) {
    if (v == floor(v) && fabs(v) < 1e15) return [NSString stringWithFormat:@"%lld", (long long)v];
    char buf[32];
    for (int digits = 1; digits <= 17; digits++) {
        snprintf(buf, sizeof buf, "%.*g", digits, v);
        if (strtod(buf, NULL) == v) break;
    }
    return @(buf);
}

static NSString *quoted(NSString *s) {
    s = [s ?: @"" stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    return [NSString stringWithFormat:@"\"%@\"", s];
}

// Returns the patch colour [c] in its printed form.
static NSString *patch_color(vxui_color c) {
    if (c.semantic != 0) {
        NSString *s = [NSString stringWithFormat:@"semantic(%u)", c.semantic];
        return c.a == 1 ? s : [s stringByAppendingFormat:@"@%@", number(c.a)];
    }
    return [NSString stringWithFormat:@"rgba(%@,%@,%@,%@)", number(c.r), number(c.g), number(c.b), number(c.a)];
}

// Returns [g] in its printed form, as the headless backend prints the
// record.
static NSString *gradient(VXUIGradient *g) {
    static NSString *const kinds[] = {@"linear", @"radial", @"angular"};
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@(%@,%@,%@,%@", kinds[g.kind], number([g geometry:0]),
                                                           number([g geometry:1]), number([g geometry:2]),
                                                           number([g geometry:3])];
    for (uint32_t i = 0; i < g.count; i++) {
        float at;
        vxui_color light, dark;
        [g stop:i location:&at light:&light dark:&dark];
        NSString *c = memcmp(&light, &dark, sizeof light) == 0
                          ? patch_color(light)
                          : [NSString stringWithFormat:@"dynamic(%@,%@)", patch_color(light), patch_color(dark)];
        [s appendFormat:@";%@@%@", c, number(at)];
    }
    [s appendString:@")"];
    return s;
}

// Returns the vector [x], [y] in its printed form.
static NSString *vector(double x, double y) {
    return [NSString stringWithFormat:@"%@x%@", number(x), number(y)];
}

static NSString *color(UIColor *c) {
    vxui_color light, dark;
    if (vxui_ios_color_source(c, &light, &dark)) {
        if (memcmp(&light, &dark, sizeof light) == 0) return patch_color(light);
        return [NSString stringWithFormat:@"dynamic(%@,%@)", patch_color(light), patch_color(dark)];
    }
    for (uint32_t semantic = VXUI_COLOR_label; semantic <= VXUI_COLOR_onAccent; semantic++) {
        vxui_color probe = {0, 0, 0, 1, semantic};
        if ([c isEqual:vxui_ios_color(probe)]) return [NSString stringWithFormat:@"semantic(%u)", semantic];
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"rgba(%@,%@,%@,%@)", number((float)r), number((float)g), number((float)b),
                                      number((float)a)];
}

// Returns the encoded spans [d] in their printed form, as the headless
// backend prints them.
static NSString *spans(NSData *d) {
    const uint8_t *p = d.bytes;
    int64_t len = (int64_t)d.length, count = vxui_spans_count(p, len, -1);
    if (count < 0) return [NSString stringWithFormat:@"malformed(%lld)", (long long)len];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (int64_t i = 0; i < count; i++) {
        vxui_span s = vxui_spans_get(p, len, i);
        if (s.set == 0) continue;
        NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%u..%u", s.start, s.end]];
        if (s.set & VXUI_SPAN_size) {
            [parts addObject:[NSString stringWithFormat:@"size=%@", number(s.size)]];
            if (s.weight != 400) [parts addObject:[NSString stringWithFormat:@"w%u", s.weight]];
            if (s.design != 0) [parts addObject:[NSString stringWithFormat:@"design=%u", s.design]];
        }
        if (s.set & VXUI_SPAN_italic) [parts addObject:@"italic"];
        const char *family = vxui_spans_family(p, len, i);
        if (family != NULL) [parts addObject:[NSString stringWithFormat:@"family=%@", quoted(@(family))]];
        if (s.set & VXUI_SPAN_darkColor) {
            [parts addObject:[NSString stringWithFormat:@"color=dynamic(%@,%@)", patch_color(s.color),
                                                        patch_color(s.dark_color)]];
        } else if (s.set & VXUI_SPAN_color) {
            [parts addObject:[NSString stringWithFormat:@"color=%@", patch_color(s.color)]];
        }
        if (s.set & VXUI_SPAN_underline) [parts addObject:@"underline"];
        if (s.set & VXUI_SPAN_strikethrough) [parts addObject:@"strikethrough"];
        if (s.set & VXUI_SPAN_link) [parts addObject:@"link"];
        [out addObject:[parts componentsJoinedByString:@" "]];
    }
    return [NSString stringWithFormat:@"[%@]", [out componentsJoinedByString:@", "]];
}

// Returns the name of case [c] of the property [prop].
static NSString *case_name(uint16_t prop, uint32_t c) {
    const char *name = vxui_case_name(prop, c);
    return name != NULL ? @(name) : [NSString stringWithFormat:@"%u", c];
}

// Returns a bullet for each character of [s], as a secure field shows it.
static NSString *masked(NSString *s) {
    NSMutableString *out = [NSMutableString string];
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length)
                          options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *c, NSRange r, NSRange e, BOOL *stop) {
                           (void)c;
                           (void)r;
                           (void)e;
                           (void)stop;
                           [out appendString:@"\u2022"];
                       }];
    return out;
}

static NSString *text_of(UIView *v, uint16_t kind) {
    if (kind == VXUI_KIND_picker) return ((VXUIPicker *)v).title;
    if (kind == VXUI_KIND_datePicker) return ((VXUIDatePicker *)v).title;
    if (kind == VXUI_KIND_label) return ((VXUILabel *)v).plain;
    if (kind == VXUI_KIND_button) return ((VXUIButton *)v).title;
    if (kind == VXUI_KIND_toggle) return ((VXUIToggle *)v).title;
    if (kind == VXUI_KIND_stepper) return ((VXUIStepper *)v).title;
    if (kind == VXUI_KIND_progress) return ((VXUIProgress *)v).title;
    if (kind == VXUI_KIND_textEditor) return ((UITextView *)v).text;
    UITextField *f = (UITextField *)v;
    // A secure field's text is never read back plainly.
    return f.secureTextEntry ? masked(f.text ?: @"") : f.text;
}

// Returns the colour of the text of [v] of [kind], or nil for the primary
// colour.
static UIColor *text_color(UIView *v, uint16_t kind) {
    switch (kind) {
    case VXUI_KIND_label: return ((VXUILabel *)v).plainColor;
    case VXUI_KIND_button: return ((VXUIButton *)v).titleColor;
    case VXUI_KIND_toggle: return ((VXUIToggle *)v).titleColor;
    case VXUI_KIND_stepper: return ((VXUIStepper *)v).titleColor;
    case VXUI_KIND_picker: return ((VXUIPicker *)v).titleColor;
    case VXUI_KIND_datePicker: return ((VXUIDatePicker *)v).titleColor;
    case VXUI_KIND_image: return ((VXUIImageView *)v).symbolColor;
    case VXUI_KIND_textEditor: return ((UITextView *)v).textColor;
    default: return ((UITextField *)v).textColor;
    }
}

// Returns the value of the property [prop], one of the value, bounds and
// step of a slider or stepper [v] of [kind].
static double range_value(UIView *v, uint16_t kind, uint16_t prop) {
    if (kind == VXUI_KIND_slider) {
        VXUISlider *s = (VXUISlider *)v;
        return prop == VXUI_PROP_value ? s.current : prop == VXUI_PROP_minValue ? s.low : prop == VXUI_PROP_maxValue ? s.high : s.stride;
    }
    VXUIStepper *s = (VXUIStepper *)v;
    return prop == VXUI_PROP_value ? s.value : prop == VXUI_PROP_minValue ? s.low : prop == VXUI_PROP_maxValue ? s.high : s.stride;
}

// Returns [secs], seconds since 1970, as local ISO 8601 text with no
// offset and the fewest fraction digits of milli- or microseconds, or
// `nan` for no moment.
static NSString *local_iso(double secs) {
    if (isnan(secs)) return @"nan";
    static NSDateFormatter *f;
    if (f == nil) {
        f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
        f.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";
    }
    f.timeZone = [NSTimeZone localTimeZone];
    long long micros = llround(secs * 1e6);
    long long whole = micros >= 0 ? micros / 1000000 : -((-micros + 999999) / 1000000);
    long long frac = micros - whole * 1000000;
    NSString *text = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:(double)whole]];
    if (frac % 1000 != 0) return [text stringByAppendingFormat:@".%06lld", frac];
    if (frac != 0) return [text stringByAppendingFormat:@".%03lld", frac / 1000];
    return text;
}

// Returns the value of the property [prop] that [v] of [kind] shows, in its
// printed form.
// Returns the printed value of the code field property [prop] of [c], or
// nil for one it shares with text fields.
static NSString *code_value(VXUICodeField *c, uint16_t prop) {
    if (prop >= VXUI_PROP_codeIdleFill && prop <= VXUI_PROP_codeDisabledBorderWidth) {
        int i = prop - VXUI_PROP_codeIdleFill;
        if (i % 3 == 0) return color([c fillOf:i / 3]);
        if (i % 3 == 1) return color([c borderOf:i / 3]);
        return number([c widthOf:i / 3]);
    }
    switch (prop) {
    case VXUI_PROP_codeLength:
        return [NSString stringWithFormat:@"%ld", (long)c.length];
    case VXUI_PROP_codeBox:
        return [NSString stringWithFormat:@"%@x%@", number(c.box.width), number(c.box.height)];
    case VXUI_PROP_codeSpacing:
        return number(c.spacing);
    case VXUI_PROP_outline:
        return case_name(prop, c.outline);
    case VXUI_PROP_outlineRadius:
        return number(c.radius);
    case VXUI_PROP_codeCursor:
        return case_name(prop, c.cursorStyle);
    case VXUI_PROP_codeEntry:
        return case_name(prop, c.entry);
    case VXUI_PROP_codeError:
        return c.error ? @"true" : @"false";
    case VXUI_PROP_codeErrorMessage:
        return quoted(c.message);
    case VXUI_PROP_codeObscure:
        return quoted(c.obscure);
    case VXUI_PROP_codePlaceholder:
        return quoted(c.hint);
    case VXUI_PROP_codeHaptics:
        return case_name(prop, c.haptics);
    case VXUI_PROP_codeDismissOnComplete:
        return c.dismissOnComplete ? @"true" : @"false";
    case VXUI_PROP_codeCharacters:
        return case_name(prop, c.characters);
    case VXUI_PROP_codeCustomCharacters:
        return quoted(c.customCharacters);
    case VXUI_PROP_codeCursorColor:
        return color(c.cursorColor);
    case VXUI_PROP_codeCursorBlinks:
        return c.cursorBlinks ? @"true" : @"false";
    case VXUI_PROP_codeReadOnly:
        return c.readOnly ? @"true" : @"false";
    case VXUI_PROP_codeRightToLeft:
        return c.semanticContentAttribute == UISemanticContentAttributeForceRightToLeft ? @"true" : @"false";
    case VXUI_PROP_color:
        return color(c.digitColor);
    case VXUI_PROP_tint:
        return color(c.tint);
    default:
        return nil;
    }
}

static NSString *value(UIView *v, uint16_t kind, uint16_t prop) {
    if (kind == VXUI_KIND_codeField) {
        NSString *s = code_value((VXUICodeField *)v, prop);
        if (s != nil) return s;
        kind = VXUI_KIND_textField;
    }
    // A menu's button is a button in all else.
    if (kind == VXUI_KIND_menuButton) kind = VXUI_KIND_button;
    switch (prop) {
    case VXUI_PROP_options: {
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        for (NSString *o in ((VXUIPicker *)v).options) [out addObject:quoted(o)];
        return [NSString stringWithFormat:@"[%@]", [out componentsJoinedByString:@","]];
    }
    case VXUI_PROP_selectedIndex:
        return [NSString stringWithFormat:@"%lld", (long long)((VXUIPicker *)v).chosen];
    case VXUI_PROP_pickerStyle:
        return case_name(prop, ((VXUIPicker *)v).look);
    case VXUI_PROP_showsTitle:
        return ((VXUIPicker *)v).showsTitle ? @"true" : @"false";
    case VXUI_PROP_date:
        return local_iso(((VXUIDatePicker *)v).date);
    case VXUI_PROP_minDate:
        return local_iso(((VXUIDatePicker *)v).minDate);
    case VXUI_PROP_maxDate:
        return local_iso(((VXUIDatePicker *)v).maxDate);
    case VXUI_PROP_dateComponents:
        return case_name(prop, ((VXUIDatePicker *)v).components);
    case VXUI_PROP_datePickerStyle:
        return case_name(prop, ((VXUIDatePicker *)v).look);
    case VXUI_PROP_menu:
        return vxui_ios_menu_text(v);
    case VXUI_PROP_text:
        return quoted(text_of(v, kind));
    case VXUI_PROP_background:
        if (vxui_ios_paint(v).background != nil) return gradient(vxui_ios_paint(v).background);
        return color(v.backgroundColor ?: [UIColor clearColor]);
    case VXUI_PROP_hidden:
        return v.hidden ? @"true" : @"false";
    case VXUI_PROP_color:
        if (kind == VXUI_KIND_label && ((VXUILabel *)v).gradient != nil) return gradient(((VXUILabel *)v).gradient);
        return color(text_color(v, kind) ?: [UIColor labelColor]);
    case VXUI_PROP_enabled:
        if (kind == VXUI_KIND_textEditor) return ((VXUITextView *)v).enabled ? @"true" : @"false";
        return ((UIControl *)v).enabled ? @"true" : @"false";
    case VXUI_PROP_accessibilityLabel:
        return quoted(v.accessibilityLabel);
    case VXUI_PROP_testId:
        return quoted(v.accessibilityIdentifier);
    case VXUI_PROP_placeholder:
        if (kind == VXUI_KIND_textEditor) return quoted(((VXUITextView *)v).placeholder);
        return quoted(((UITextField *)v).placeholder);
    case VXUI_PROP_asset:
        return quoted(((VXUIImageView *)v).asset);
    case VXUI_PROP_url:
        return quoted(((VXUIImageView *)v).url);
    case VXUI_PROP_imageData:
        return [NSString stringWithFormat:@"bytes(%lu)", (unsigned long)((VXUIImageView *)v).data.length];
    case VXUI_PROP_contentMode:
        return case_name(prop, ((VXUIImageView *)v).mode);
    case VXUI_PROP_imageAlignment:
        return case_name(prop, ((VXUIImageView *)v).alignment);
    case VXUI_PROP_tile:
        return case_name(prop, ((VXUIImageView *)v).tile);
    case VXUI_PROP_capInsets: {
        UIEdgeInsets c = ((VXUIImageView *)v).capInsets;
        return [NSString stringWithFormat:@"%@,%@,%@,%@", number(c.top), number(c.left), number(c.bottom), number(c.right)];
    }
    case VXUI_PROP_blendColor: {
        UIColor *c = ((VXUIImageView *)v).blendColor;
        return c != nil ? color(c) : @"rgba(0,0,0,0)";
    }
    case VXUI_PROP_blendMode:
        return case_name(prop, ((VXUIImageView *)v).blendMode);
    case VXUI_PROP_interpolation:
        return case_name(prop, ((VXUIImageView *)v).interpolation);
    case VXUI_PROP_flipsForRightToLeft:
        return ((VXUIImageView *)v).flipsForRightToLeft ? @"true" : @"false";
    case VXUI_PROP_animation:
        return case_name(prop, ((VXUIImageView *)v).animation);
    case VXUI_PROP_file:
        return quoted(((VXUIImageView *)v).file);
    case VXUI_PROP_loadTransition:
        return case_name(prop, ((VXUIImageView *)v).loadTransition);
    case VXUI_PROP_imageScale:
        return number(((VXUIImageView *)v).imageScale);
    case VXUI_PROP_resizable:
        return ((VXUIImageView *)v).resizable ? @"true" : @"false";
    case VXUI_PROP_template:
        return ((VXUIImageView *)v).templated ? @"true" : @"false";
    case VXUI_PROP_textSerial:
        return [NSString stringWithFormat:@"%lld", (long long)((UIView<VXUITextInput> *)v).textSerial];
    case VXUI_PROP_selection: {
        UIView<UITextInput> *f = (UIView<UITextInput> *)v;
        UITextRange *r = f.selectedTextRange;
        NSString *t = vxui_ios_input_text(f);
        NSInteger start = r != nil ? [f offsetFromPosition:f.beginningOfDocument toPosition:r.start] : 0;
        NSInteger end = r != nil ? [f offsetFromPosition:f.beginningOfDocument toPosition:r.end] : 0;
        return [NSString stringWithFormat:@"%lld..%lld", (long long)vxui_ios_utf8_offset(t, (NSUInteger)start),
                                          (long long)vxui_ios_utf8_offset(t, (NSUInteger)end)];
    }
    case VXUI_PROP_fontSize: {
        if (kind == VXUI_KIND_label) return number(((VXUILabel *)v).plainFont.pointSize);
        if (kind == VXUI_KIND_button) return number(((VXUIButton *)v).fontSize);
        if (kind == VXUI_KIND_textField) return number(((UITextField *)v).font.pointSize);
        if (kind == VXUI_KIND_textEditor) return number(((UITextView *)v).font.pointSize);
        double size;
        int64_t weight, design;
        vxui_ios_text_style(v, &size, &weight, &design);
        return number(size);
    }
    case VXUI_PROP_fontWeight:
    case VXUI_PROP_fontDesign: {
        double size;
        int64_t weight, design;
        vxui_ios_text_style(v, &size, &weight, &design);
        return [NSString stringWithFormat:@"%lld", (long long)(prop == VXUI_PROP_fontWeight ? weight : design)];
    }
    case VXUI_PROP_cornerRadius:
        return number(vxui_ios_corner_radius(v));
    case VXUI_PROP_italic:
    case VXUI_PROP_fontFamily: {
        NSString *family;
        bool italic = vxui_ios_text_italic(v, &family);
        if (prop == VXUI_PROP_fontFamily) return quoted(family);
        return italic ? @"true" : @"false";
    }
    case VXUI_PROP_lineLimit:
        return [NSString stringWithFormat:@"%lld", (long long)((UILabel *)v).numberOfLines];
    case VXUI_PROP_textAlignment:
        return case_name(prop, ((VXUILabel *)v).alignment);
    case VXUI_PROP_truncation: {
        NSLineBreakMode m = ((UILabel *)v).lineBreakMode;
        return case_name(prop, m == NSLineBreakByTruncatingHead     ? VXUI_CASE_truncation_head
                               : m == NSLineBreakByTruncatingMiddle ? VXUI_CASE_truncation_middle
                                                                    : VXUI_CASE_truncation_tail);
    }
    case VXUI_PROP_selectable:
        return ((VXUILabel *)v).selectable ? @"true" : @"false";
    case VXUI_PROP_spans:
        return spans(((VXUILabel *)v).spans);
    case VXUI_PROP_borderColor:
        return color(vxui_ios_paint(v).borderColor ?: [UIColor clearColor]);
    case VXUI_PROP_borderWidth:
        return number(v.layer.borderWidth);
    case VXUI_PROP_shadowColor:
        return color(vxui_ios_paint(v).shadowColor ?: [UIColor clearColor]);
    case VXUI_PROP_shadowRadius:
        return number(vxui_ios_paint(v).shadowRadius);
    case VXUI_PROP_shadowOffset: {
        CGSize o = vxui_ios_paint(v).shadowOffset;
        return [NSString stringWithFormat:@"%@x%@", number(o.width), number(o.height)];
    }
    case VXUI_PROP_alpha:
        return number(v.alpha);
    case VXUI_PROP_clipOutline:
        return case_name(prop, vxui_ios_paint(v).clipOutline);
    case VXUI_PROP_tint:
        return color(v.tintColor);
    case VXUI_PROP_outline:
        return case_name(prop, ((VXUIShapeView *)v).outline);
    case VXUI_PROP_outlineRadius:
        return number(((VXUIShapeView *)v).outlineRadius);
    case VXUI_PROP_fill:
        if (((VXUIShapeView *)v).fillGradient != nil) return gradient(((VXUIShapeView *)v).fillGradient);
        return color(((VXUIShapeView *)v).fill);
    case VXUI_PROP_scale:
        return vector(vxui_ios_paint(v).scaleX, vxui_ios_paint(v).scaleY);
    case VXUI_PROP_rotation:
        return number(vxui_ios_paint(v).rotation);
    case VXUI_PROP_tilt:
        return vector(vxui_ios_paint(v).rotationX, vxui_ios_paint(v).rotationY);
    case VXUI_PROP_perspective:
        return number(vxui_ios_paint(v).perspective);
    case VXUI_PROP_anchor:
        return vector(vxui_ios_paint(v).anchor.x, vxui_ios_paint(v).anchor.y);
    case VXUI_PROP_strokeColor:
        return color(((VXUIShapeView *)v).strokeColor ?: [UIColor clearColor]);
    case VXUI_PROP_strokeWidth:
        return number(((VXUIShapeView *)v).strokeWidth);
    case VXUI_PROP_buttonStyle:
        return case_name(prop, ((VXUIButton *)v).look);
    case VXUI_PROP_role:
        return case_name(prop, ((VXUIButton *)v).actionRole);
    case VXUI_PROP_icon:
        return quoted(((VXUIButton *)v).icon);
    case VXUI_PROP_flush:
        return ((VXUIButton *)v).flush ? @"true" : @"false";
    case VXUI_PROP_content:
        return ((VXUIButton *)v).content ? @"true" : @"false";
    case VXUI_PROP_iconOnly:
        return ((VXUIButton *)v).iconOnly ? @"true" : @"false";
    case VXUI_PROP_symbol:
        return quoted(((VXUIImageView *)v).symbol);
    case VXUI_PROP_isOn:
        return ((VXUIToggle *)v).on ? @"true" : @"false";
    case VXUI_PROP_toggleStyle:
        return case_name(prop, ((VXUIToggle *)v).look);
    case VXUI_PROP_value:
    case VXUI_PROP_minValue:
    case VXUI_PROP_maxValue:
    case VXUI_PROP_step:
        return number(range_value(v, kind, prop));
    case VXUI_PROP_progress:
        return number(((VXUIProgress *)v).progress);
    case VXUI_PROP_progressStyle:
        return case_name(prop, ((VXUIProgress *)v).look);
    case VXUI_PROP_buttonRadius:
        return number(((VXUIButton *)v).radius);
    case VXUI_PROP_keyboardType: {
        UIKeyboardType k = ((UIView<UITextInputTraits> *)v).keyboardType;
        return case_name(prop, k == UIKeyboardTypeNumberPad      ? VXUI_CASE_keyboardType_number
                               : k == UIKeyboardTypeDecimalPad   ? VXUI_CASE_keyboardType_decimal
                               : k == UIKeyboardTypePhonePad     ? VXUI_CASE_keyboardType_phone
                               : k == UIKeyboardTypeEmailAddress ? VXUI_CASE_keyboardType_email
                               : k == UIKeyboardTypeURL          ? VXUI_CASE_keyboardType_url
                                                                 : VXUI_CASE_keyboardType_text);
    }
    case VXUI_PROP_submitLabel: {
        UIReturnKeyType k = ((UIView<UITextInputTraits> *)v).returnKeyType;
        return case_name(prop, k == UIReturnKeyDone     ? VXUI_CASE_submitLabel_done
                               : k == UIReturnKeyGo     ? VXUI_CASE_submitLabel_go
                               : k == UIReturnKeyNext   ? VXUI_CASE_submitLabel_next
                               : k == UIReturnKeySearch ? VXUI_CASE_submitLabel_search
                               : k == UIReturnKeySend   ? VXUI_CASE_submitLabel_send
                                                        : VXUI_CASE_submitLabel_automatic);
    }
    case VXUI_PROP_contentType:
        return quoted(((UIView<UITextInputTraits> *)v).textContentType);
    case VXUI_PROP_capitalization: {
        UITextAutocapitalizationType a = kind == VXUI_KIND_textField
                                             ? ((VXUITextField *)v).askedCapitalization
                                             : ((UIView<UITextInputTraits> *)v).autocapitalizationType;
        return case_name(prop, a == UITextAutocapitalizationTypeNone            ? VXUI_CASE_capitalization_none
                               : a == UITextAutocapitalizationTypeWords         ? VXUI_CASE_capitalization_words
                               : a == UITextAutocapitalizationTypeAllCharacters ? VXUI_CASE_capitalization_characters
                                                                                : VXUI_CASE_capitalization_sentences);
    }
    case VXUI_PROP_autocorrection: {
        UITextAutocorrectionType a = kind == VXUI_KIND_textField ? ((VXUITextField *)v).askedCorrection
                                                                 : ((UIView<UITextInputTraits> *)v).autocorrectionType;
        return a == UITextAutocorrectionTypeNo ? @"false" : @"true";
    }
    case VXUI_PROP_fieldStyle:
        return case_name(prop, ((VXUITextField *)v).look);
    case VXUI_PROP_listStyle:
        return case_name(prop, ((VXUIListView *)v).look);
    case VXUI_PROP_columns:
        return [NSString stringWithFormat:@"%ld", (long)((VXUIListView *)v).columns];
    case VXUI_PROP_scrollSnap:
        return case_name(prop, kind == VXUI_KIND_list ? ((VXUIListView *)v).snap : ((VXUIScrollView *)v).snap);
    case VXUI_PROP_snapOffsets: {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSNumber *n in ((VXUIScrollView *)v).snapOffsets) [parts addObject:number(n.doubleValue)];
        return [parts componentsJoinedByString:@","];
    }
    case VXUI_PROP_rowHeight:
        return number(((VXUIListCell *)v).rowHeight);
    case VXUI_PROP_secure:
        return ((UITextField *)v).secureTextEntry ? @"true" : @"false";
    case VXUI_PROP_contentSize: {
        CGSize c = ((UIScrollView *)v).contentSize;
        return [NSString stringWithFormat:@"%@x%@", number(c.width), number(c.height)];
    }
    case VXUI_PROP_contentInset: {
        UIEdgeInsets i = ((UIScrollView *)v).contentInset;
        bool rtl = v.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        return [NSString stringWithFormat:@"%@,%@,%@,%@", number(i.top), number(rtl ? i.right : i.left),
                                          number(i.bottom), number(rtl ? i.left : i.right)];
    }
    case VXUI_PROP_scrollAxes: {
        UIScrollView *s = (UIScrollView *)v;
        return case_name(prop, !s.alwaysBounceHorizontal ? VXUI_CASE_scrollAxes_vertical
                               : !s.alwaysBounceVertical ? VXUI_CASE_scrollAxes_horizontal
                                                         : VXUI_CASE_scrollAxes_both);
    }
    case VXUI_PROP_title:
        return quoted(vxui_ios_screen_title(v));
    case VXUI_PROP_titleDisplay:
        return case_name(prop, vxui_ios_screen_display(v));
    case VXUI_PROP_barHidden:
        return vxui_ios_screen_bar_hidden(v) ? @"true" : @"false";
    case VXUI_PROP_statusBarHidden:
        return vxui_ios_screen_status(v, prop) ? @"true" : @"false";
    case VXUI_PROP_statusBarStyle:
    case VXUI_PROP_statusBarAnimation:
    case VXUI_PROP_navBarStyle:
        return case_name(prop, vxui_ios_screen_status(v, prop));
    case VXUI_PROP_showsIndicators:
        return ((UIScrollView *)v).showsVerticalScrollIndicator ? @"true" : @"false";
    case VXUI_PROP_scrollEnabled:
        return ((UIScrollView *)v).scrollEnabled ? @"true" : @"false";
    case VXUI_PROP_keyboardDismiss: {
        UIScrollViewKeyboardDismissMode m = ((UIScrollView *)v).keyboardDismissMode;
        return case_name(prop, m == UIScrollViewKeyboardDismissModeOnDrag        ? VXUI_CASE_keyboardDismiss_onDrag
                               : m == UIScrollViewKeyboardDismissModeInteractive ? VXUI_CASE_keyboardDismiss_interactive
                                                                                 : VXUI_CASE_keyboardDismiss_never);
    }
    default:
        return @"?";
    }
}

// Returns the traits assistive technologies read [v] with, by the names the
// headless backend prints, comma-separated, or nil for none it names; being
// disabled shows as the enabled property instead.
static NSString *traits(UIView *v, uint16_t kind) {
    switch (kind) {
    case VXUI_KIND_button:
    case VXUI_KIND_menuButton:
    case VXUI_KIND_picker:
    case VXUI_KIND_toggle:
    case VXUI_KIND_slider:
    case VXUI_KIND_stepper:
    case VXUI_KIND_progress:
    case VXUI_KIND_container:
        break;
    default:
        return nil;
    }
    if (!v.isAccessibilityElement) return nil;
    UIAccessibilityTraits t = v.accessibilityTraits & ~UIAccessibilityTraitNotEnabled;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    static UIAccessibilityTraits switch_traits;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      switch_traits = [UISwitch new].accessibilityTraits;
    });
    // A switch is a button with the system's switch trait, which the system
    // sets only while assistive technologies run.
    if (kind == VXUI_KIND_toggle && ((VXUIToggle *)v).look != VXUI_CASE_toggleStyle_checkbox &&
        (t & UIAccessibilityTraitButton)) {
        [names addObject:@"switch"];
        t &= ~(switch_traits | UIAccessibilityTraitButton);
    }
    if (t & UIAccessibilityTraitAdjustable) [names addObject:@"adjustable"];
    if (t & UIAccessibilityTraitButton) [names addObject:@"button"];
    if (t & UIAccessibilityTraitLink) [names addObject:@"link"];
    if (t & UIAccessibilityTraitStaticText) [names addObject:@"staticText"];
    if (t & UIAccessibilityTraitToggleButton) [names addObject:@"toggleButton"];
    if (t & UIAccessibilityTraitUpdatesFrequently) [names addObject:@"updatesFrequently"];
    [names sortUsingSelector:@selector(compare:)];
    return names.count > 0 ? [names componentsJoinedByString:@","] : nil;
}

static void describe(UIView *v, int depth, bool ids, NSMutableArray<NSString *> *lines) {
    uint32_t id = (uint32_t)v.tag;
    uint16_t kind = vxui_ios_kind(id);
    NSMutableString *line = [NSMutableString string];
    if (ids) [line appendFormat:@"%u\t", id];
    for (int i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendString:@(vxui_kind_name(kind))];
    // An input the user edited shows its text and cursor, as the headless
    // backend's does, though the core never set them.
    bool input = vxui_ios_is_input(v);
    bool edited = input && ((UIView<VXUITextInput> *)v).serial > 0;
    if (edited || vxui_ios_prop_set(id, VXUI_PROP_text)) [line appendFormat:@" %@", value(v, kind, VXUI_PROP_text)];
    NSMutableArray<NSString *> *rest = [NSMutableArray array];
    for (uint16_t p = 0; p < 192; p++) {
        const vxui_prop_info *info = vxui_prop_lookup(p);
        bool shown = vxui_ios_prop_set(id, p) || (edited && p == VXUI_PROP_selection);
        if (p == VXUI_PROP_text || !shown || info == NULL) continue;
        [rest addObject:[NSString stringWithFormat:@"%s=%@", info->name, value(v, kind, p)]];
    }
    NSString *read = traits(v, kind);
    if (read != nil) [rest addObject:[NSString stringWithFormat:@"traits=%@", read]];
    if (input && v.isFirstResponder) [rest addObject:@"focused=true"];
    if (kind == VXUI_KIND_list) {
        NSMutableArray<NSString *> *counts = [NSMutableArray array];
        for (NSNumber *n in ((VXUIListView *)v).counts) [counts addObject:n.stringValue];
        [rest addObject:[NSString stringWithFormat:@"sections=[%@]", [counts componentsJoinedByString:@", "]]];
    }
    if (kind == VXUI_KIND_listCell && [v.superview isKindOfClass:[UICollectionView class]]) {
        NSIndexPath *ip = [(UICollectionView *)v.superview indexPathForCell:(UICollectionViewCell *)v];
        if (ip != nil) [rest addObject:[NSString stringWithFormat:@"item=%ld.%ld", (long)ip.section, (long)ip.item]];
    }
    if (kind == VXUI_KIND_scroll || kind == VXUI_KIND_list) {
        CGPoint at = vxui_ios_rest_offset((UIScrollView *)v);
        if (at.x != 0 || at.y != 0) [rest addObject:[NSString stringWithFormat:@"offset=%@,%@", number(at.x), number(at.y)]];
    }
    [rest sortUsingSelector:@selector(compare:)];
    for (NSString *s in rest) [line appendFormat:@" %@", s];
    NSMutableArray<NSString *> *events = [NSMutableArray array];
    uint32_t on = vxui_ios_events_on(id);
    for (uint16_t e = 1; e < 32; e++) {
        if ((on & (1u << e)) && vxui_event_name(e) != NULL) [events addObject:@(vxui_event_name(e))];
    }
    [events sortUsingSelector:@selector(compare:)];
    if (events.count > 0) [line appendFormat:@" on=%@", [events componentsJoinedByString:@","]];
    CGSize s = v.bounds.size;
    CGPoint a = v.layer.anchorPoint;
    [line appendFormat:@" %@,%@ %@x%@", number(v.center.x - s.width * a.x), number(v.center.y - s.height * a.y),
                       number(s.width), number(s.height)];
    [lines addObject:line];
    for (UIView *child in vxui_ios_children(v)) {
        uint32_t cid = (uint32_t)child.tag;
        if (cid != 0 && vxui_ios_view(cid) == child) describe(child, depth + 1, ids, lines);
    }
}

static NSString *dump(bool ids) {
    UIView *root = vxui_ios_view(0);
    if (root == nil) return @"";
    UIEdgeInsets safe = root.safeAreaInsets;
    bool rtl = root.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    CGSize size = root.bounds.size;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"%@window %@x%@ scale %@ %@ safe %@,%@,%@,%@", ids ? @"0\t" : @"",
                                                number(size.width), number(size.height),
                                                number(root.traitCollection.displayScale), rtl ? @"rtl" : @"ltr",
                                                number(safe.top), number(safe.left), number(safe.bottom),
                                                number(safe.right)]];
    for (UIView *child in root.subviews) {
        uint32_t id = (uint32_t)child.tag;
        if (id != 0 && vxui_ios_view(id) == child) describe(child, 1, ids, lines);
    }
    return [lines componentsJoinedByString:@"\n"];
}

NSString *vxui_ios_dump(void) {
    return dump(false);
}

NSString *vxui_ios_dump_ids(void) {
    return dump(true);
}
