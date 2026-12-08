// Text and control measurement, on sizing views set up as the drawn ones.
#import "vxui_ios.h"

#include <math.h>

static UIFontWeight weight_of(uint16_t w) {
    if (w == 0) return UIFontWeightRegular;
    if (w <= 150) return UIFontWeightUltraLight;
    if (w <= 250) return UIFontWeightThin;
    if (w <= 350) return UIFontWeightLight;
    if (w <= 450) return UIFontWeightRegular;
    if (w <= 550) return UIFontWeightMedium;
    if (w <= 650) return UIFontWeightSemibold;
    if (w <= 750) return UIFontWeightBold;
    if (w <= 850) return UIFontWeightHeavy;
    return UIFontWeightBlack;
}

static UIFontDescriptorSystemDesign design_of(uint8_t d) {
    switch (d) {
    case 1: return UIFontDescriptorSystemDesignSerif;
    case 2: return UIFontDescriptorSystemDesignRounded;
    case 3: return UIFontDescriptorSystemDesignMonospaced;
    default: return UIFontDescriptorSystemDesignDefault;
    }
}

UIFont *vxui_ios_font(double size, NSString *family, uint16_t weight, bool italic, uint8_t design) {
    UIFont *font = nil;
    if (family.length > 0) font = [UIFont fontWithName:family size:size];
    if (font == nil) {
        UIFontWeight w = weight_of(weight);
        font = w == UIFontWeightRegular ? [UIFont systemFontOfSize:size] : [UIFont systemFontOfSize:size weight:w];
        if (design != 0) {
            UIFontDescriptor *d = [font.fontDescriptor fontDescriptorWithDesign:design_of(design)];
            if (d != nil) font = [UIFont fontWithDescriptor:d size:size];
        }
    }
    if (italic) {
        UIFontDescriptor *d = [font.fontDescriptor
            fontDescriptorWithSymbolicTraits:font.fontDescriptor.symbolicTraits | UIFontDescriptorTraitItalic];
        if (d != nil) font = [UIFont fontWithDescriptor:d size:size];
    }
    return font;
}

// Returns [v] when it is a finite, positive length, else 0.
static double length_of(double v) {
    return isfinite(v) && v > 0 ? v : 0;
}

vxui_text_metrics vxui_ios_measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len) {
    (void)ctx;
    static VXUILabel *label;
    if (label == nil) label = (VXUILabel *)vxui_ios_make(VXUI_KIND_label);
    NSString *family = r->family != 0 ? vxui_ios_interned(r->family) : nil;
    UIFont *font = vxui_ios_font(r->size, family, r->weight, r->italic != 0, r->design);
    label.plainFont = font;
    label.numberOfLines = r->line_limit > 0 ? r->line_limit : 0;
    label.plain = [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] ?: @"";
    label.spans = r->spans_len > 0 ? [NSData dataWithBytes:r->spans length:r->spans_len] : nil;
    [label refresh];
    // A line is as tall as the tallest font in it.
    __block CGFloat lineHeight = font.lineHeight, ascender = font.ascender;
    if (label.spans != nil) {
        [label.attributedText enumerateAttribute:NSFontAttributeName
                                         inRange:NSMakeRange(0, label.attributedText.length)
                                         options:0
                                      usingBlock:^(UIFont *f, NSRange range, BOOL *stop) {
                                          (void)range;
                                          (void)stop;
                                          if (f.lineHeight > lineHeight) lineHeight = f.lineHeight;
                                          if (f.ascender > ascender) ascender = f.ascender;
                                      }];
    }
    CGFloat width = r->wraps ? (CGFloat)r->width : CGFLOAT_MAX;
    CGSize s = [label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    if (r->wraps && s.width > r->width) s.width = r->width;
    // An empty text keeps the height of one line, as a text of one space does.
    if (len == 0) {
        label.spans = nil;
        label.plain = @" ";
        [label refresh];
        s = CGSizeMake(0, [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].height);
    }
    int32_t lines = (int32_t)lround(s.height / lineHeight);
    if (lines < 1) lines = 1;
    double first = ascender, last = first + (lines - 1) * lineHeight;
    vxui_text_metrics m = {length_of(s.width), length_of(s.height), first, last, lines};
    return m;
}

// Measures a text editor described by the set records at [props]: its text
// wrapped at the width offered, at least one line tall, on one sizing view
// set up afresh each time.
static vxui_size measure_editor(const uint8_t *props, size_t len, vxui_size proposal) {
    static UITextView *sizer;
    static UILabel *hint;
    if (sizer == nil) {
        sizer = (UITextView *)vxui_ios_make(VXUI_KIND_textEditor);
        hint = [UILabel new];
    }
    double size = 16;
    int64_t weight = 400, design = 0;
    bool italic = false;
    NSString *family = nil, *text = @"", *placeholder = @"";
    int icons = 0;
    vxui_decoder d;
    if (vxui_decoder_init(&d, props, len)) {
        vxui_decoded r;
        while (vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD) {
            if (r.op != VXUI_OP_set) continue;
            NSString *s = r.value == VXUI_VALUE_string
                              ? [[NSString alloc] initWithBytes:r.as.str.data length:r.as.str.len encoding:NSUTF8StringEncoding]
                              : nil;
            switch (r.arg) {
            case VXUI_PROP_text: text = s ?: @""; break;
            case VXUI_PROP_placeholder: placeholder = s ?: @""; break;
            case VXUI_PROP_leadingIcon:
            case VXUI_PROP_trailingIcon: icons += s.length > 0; break;
            case VXUI_PROP_fontSize: size = r.as.f; break;
            case VXUI_PROP_fontWeight: weight = r.as.i; break;
            case VXUI_PROP_fontDesign: design = r.as.i; break;
            case VXUI_PROP_italic: italic = r.as.b; break;
            case VXUI_PROP_fontFamily: family = s.length > 0 ? s : nil; break;
            default: break;
            }
        }
    }
    UIFont *font = vxui_ios_font(size, family, (uint16_t)weight, italic, (uint8_t)design);
    sizer.font = font;
    sizer.text = text;
    bool hasWidth = proposal.width >= 0;
    // Icons beside the first line keep every line clear of them.
    double clear = icons * (ceil(font.lineHeight) + 6);
    CGSize fit = [sizer sizeThatFits:CGSizeMake(hasWidth ? fmax(proposal.width - clear, 0) : CGFLOAT_MAX, CGFLOAT_MAX)];
    double width = fit.width + clear;
    if (hasWidth) {
        width = proposal.width;
    } else if (placeholder.length > 0) {
        hint.font = font;
        hint.text = placeholder;
        width = fmax(width, [hint sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width + clear);
    }
    vxui_size out = {length_of(width), fmax(length_of(fit.height), ceil(font.lineHeight))};
    return out;
}

vxui_size vxui_ios_measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal) {
    (void)ctx;
    vxui_size none = {0, 0};
    if (kind == VXUI_KIND_textEditor) return measure_editor(props, len, proposal);
    UIView *v = vxui_ios_make(kind);
    if (v == nil) return none;
    vxui_decoder d;
    if (vxui_decoder_init(&d, props, len)) {
        vxui_decoded r;
        while (vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD) {
            const vxui_prop_info *info = vxui_prop_lookup((uint16_t)r.arg);
            if (r.op == VXUI_OP_set && info != NULL && (info->kinds & (1u << kind)) &&
                vxui_value_fits(info->value, r.value)) {
                vxui_ios_set(v, kind, &r);
            }
        }
    }
    bool hasWidth = proposal.width >= 0, hasHeight = proposal.height >= 0;
    if (kind == VXUI_KIND_image) {
        VXUIImageView *i = (VXUIImageView *)v;
        if (i.url.length > 0) {
            vxui_size s = {hasWidth ? proposal.width : 0, hasHeight ? proposal.height : 0};
            return s;
        }
        CGSize s = i.symbol.length > 0 ? (i.image != nil ? i.image.size : CGSizeZero) : i.naturalSize;
        vxui_size out = {length_of(s.width), length_of(s.height)};
        return out;
    }
    CGSize fit = [v sizeThatFits:CGSizeMake(hasWidth ? proposal.width : CGFLOAT_MAX,
                                            hasHeight ? proposal.height : CGFLOAT_MAX)];
    // A text field takes the width it is offered.
    if (kind == VXUI_KIND_textField && hasWidth) fit.width = proposal.width;
    vxui_size out = {length_of(fit.width), length_of(fit.height)};
    return out;
}
