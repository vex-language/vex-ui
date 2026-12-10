// Tests of the UIKit backend on a simulator: patch buffers encoded with the
// runtime's writer are committed to a real window, and the views checked.
#import "../vxui_ios.h"

#include "../../../runtime/tests/check.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static UIView *root;
static vxui_buffer *buf;

// The list calls of a program, made up for the list tests: every row is a
// label reading "Row <item>", 40 points high, or 60 for every third row.
static uint32_t fake_next;
static NSMutableDictionary<NSNumber *, NSNumber *> *fake_labels;
static int fake_binds, fake_creates, fake_unbinds, fake_reentries;
static vxui_buffer *bind_buf;
// The item given a height of its own, or -1, and that height.
static int fake_tall = -1;
static double fake_tall_height;

static uint32_t fake_cell_type(uint32_t list, int32_t section, int32_t item) {
    (void)list;
    (void)section;
    (void)item;
    if (vxui_ios_applying()) fake_reentries++;
    return 1;
}

static double fake_bind(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width) {
    (void)list;
    (void)section;
    if (vxui_ios_applying()) fake_reentries++;
    fake_binds++;
    if (cell == 0) {
        cell = fake_next++;
        uint32_t label = fake_next++;
        vxui_create(bind_buf, cell, VXUI_KIND_listCell);
        vxui_create(bind_buf, label, VXUI_KIND_label);
        vxui_insert(bind_buf, label, cell, 0);
        fake_labels[@(cell)] = @(label);
        fake_creates++;
    }
    uint32_t label = fake_labels[@(cell)].unsignedIntValue;
    char text[32];
    snprintf(text, sizeof text, "Row %d", item);
    double h = item == fake_tall ? fake_tall_height : item % 3 == 2 ? 60 : 40;
    vxui_set_string(bind_buf, label, VXUI_PROP_text, text);
    vxui_set_frame(bind_buf, cell, 0, 0, width, h);
    vxui_set_frame(bind_buf, label, 16, 10, width - 32, 20);
    vxui_commit(bind_buf);
    return h;
}

static void fake_unbind(uint32_t list, uint32_t cell) {
    (void)list;
    (void)cell;
    if (vxui_ios_applying()) fake_reentries++;
    fake_unbinds++;
}

// The core as the host would give it to the backend: this app links the C
// runtime without a Vex program or the host, so the table holds the
// runtime's calls and none of the program's, and made-up list calls.
static const vxui_entry runtime_core = {
    .version = VXUI_ENTRY_VERSION,
    .abi = VXUI_ABI,
    .table_hash = VXUI_TABLE_HASH,
    .attach = vxui_attach,
    .environment_changed = vxui_environment_changed,
    .send_event = vxui_send_event,
    .frame = vxui_frame,
    .detach = vxui_detach,
    .frame_requested = vxui_frame_requested,
    .list_cell_type = fake_cell_type,
    .list_bind = fake_bind,
    .list_unbind = fake_unbind,
    .screen_changed = vxui_screen_changed,
};

const vxui_entry *vxui_ios_core(void) {
    return &runtime_core;
}

// Returns the id of index [index] and generation [generation].
static uint32_t id_of(uint32_t index, uint32_t generation) {
    return index | (generation << 24);
}

static void attach(void) {
    CGSize s = root.bounds.size;
    vxui_environment env = {s.width, s.height, root.traitCollection.displayScale, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0,
                            {34, 28, 22, 17, 17, 16, 15, 13, 12}};
    vxui_attach(vxui_ios_backend(root), &env, "en");
    buf = vxui_buffer_new();
}

static void detach(void) {
    vxui_shutdown();
    vxui_buffer_free(buf);
    buf = NULL;
}

static bool same(double a, double b) {
    return fabs(a - b) < 0.001;
}

static bool same_rect(CGRect a, CGRect b) {
    return same(a.origin.x, b.origin.x) && same(a.origin.y, b.origin.y) && same(a.size.width, b.size.width) &&
           same(a.size.height, b.size.height);
}

// Returns the dump without its window line.
static NSString *tree(void) {
    NSString *d = vxui_ios_dump();
    NSRange nl = [d rangeOfString:@"\n"];
    return nl.location == NSNotFound ? @"" : [d substringFromIndex:nl.location + 1];
}

static void test_kinds(void) {
    attach();
    uint16_t kinds[] = {VXUI_KIND_container, VXUI_KIND_label, VXUI_KIND_button,
                        VXUI_KIND_image,     VXUI_KIND_textField, VXUI_KIND_scroll};
    for (uint32_t i = 0; i < 6; i++) {
        vxui_create(buf, i + 1, kinds[i]);
        vxui_insert(buf, i + 1, 0, 0);
    }
    vxui_commit(buf);
    CHECK([vxui_ios_view(1) isMemberOfClass:[VXUIContainerView class]]);
    UILabel *l = (UILabel *)vxui_ios_view(2);
    CHECK([l isKindOfClass:[UILabel class]]);
    CHECK(l.font.pointSize == 16 && l.numberOfLines == 0);
    CHECK([l.textColor isEqual:[UIColor labelColor]]);
    CHECK(l.backgroundColor == nil || CGColorGetAlpha(l.backgroundColor.CGColor) == 0);
    UIButton *b = (UIButton *)vxui_ios_view(3);
    CHECK([b isKindOfClass:[UIButton class]]);
    // With no look set, a button is tinted text.
    CHECK(b.configuration.baseForegroundColor == nil);
    CHECK([vxui_ios_view(4) isKindOfClass:[UIImageView class]]);
    UITextField *f = (UITextField *)vxui_ios_view(5);
    CHECK([f isKindOfClass:[UITextField class]]);
    CHECK(f.font.pointSize == 16 && f.borderStyle == UITextBorderStyleRoundedRect);
    CHECK([vxui_ios_view(6) isKindOfClass:[UIScrollView class]]);
    CHECK(root.subviews.count == 6);
    for (uint32_t i = 0; i < root.subviews.count; i++) CHECK(root.subviews[i] == vxui_ios_view(i + 1));
    CHECK([tree() isEqualToString:@"  container 0,0 0x0\n  label 0,0 0x0\n  button traits=button 0,0 0x0\n  image 0,0 0x0\n"
                                  @"  textField 0,0 0x0\n  scroll 0,0 0x0"]);
    detach();
    CHECK(root.subviews.count == 0);
}

static void test_properties(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Buy milk");
    vxui_set_color(buf, 1, VXUI_PROP_color, (vxui_color){1, 0, 0, 1, 0});
    vxui_set_color(buf, 1, VXUI_PROP_background, (vxui_color){0, 0, 0, 1, VXUI_COLOR_surface});
    vxui_set_bool(buf, 1, VXUI_PROP_hidden, true);
    vxui_set_string(buf, 1, VXUI_PROP_accessibilityLabel, "Item");
    vxui_set_float(buf, 1, VXUI_PROP_fontSize, 20);
    vxui_create(buf, 2, VXUI_KIND_button);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Save");
    vxui_set_bool(buf, 2, VXUI_PROP_enabled, false);
    vxui_set_color(buf, 2, VXUI_PROP_color, (vxui_color){0, 0, 0, 1, VXUI_COLOR_accent});
    vxui_set_float(buf, 2, VXUI_PROP_fontSize, 18);
    vxui_create(buf, 3, VXUI_KIND_textField);
    vxui_set_string(buf, 3, VXUI_PROP_placeholder, "Name");
    vxui_set_string(buf, 3, VXUI_PROP_text, "Ada");
    vxui_create(buf, 4, VXUI_KIND_image);
    vxui_set_string(buf, 4, VXUI_PROP_asset, "missing");
    vxui_set_string(buf, 4, VXUI_PROP_url, "https://example.com/a.png");
    for (uint32_t i = 1; i <= 4; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    UILabel *l = (UILabel *)vxui_ios_view(1);
    CHECK([l.text isEqualToString:@"Buy milk"]);
    CHECK([l.textColor isEqual:[UIColor colorWithRed:1 green:0 blue:0 alpha:1]]);
    CHECK([l.backgroundColor isEqual:[UIColor secondarySystemBackgroundColor]]);
    CHECK(l.hidden && [l.accessibilityLabel isEqualToString:@"Item"] && l.font.pointSize == 20);
    UIButton *b = (UIButton *)vxui_ios_view(2);
    [b layoutIfNeeded];
    CHECK([b.titleLabel.text isEqualToString:@"Save"]);
    CHECK(b.titleLabel.font.pointSize == 18);
    CHECK(!b.enabled);
    CHECK([b.configuration.baseForegroundColor isEqual:[UIColor tintColor]]);
    UITextField *f = (UITextField *)vxui_ios_view(3);
    CHECK([f.text isEqualToString:@"Ada"] && [f.placeholder isEqualToString:@"Name"]);
    VXUIImageView *i = (VXUIImageView *)vxui_ios_view(4);
    CHECK(i.image == nil && [i.asset isEqualToString:@"missing"]);
    CHECK([tree() isEqualToString:@"  label \"Buy milk\" accessibilityLabel=\"Item\" background=semantic(6) "
                                  @"color=rgba(1,0,0,1) fontSize=20 hidden=true 0,0 0x0\n"
                                  @"  button \"Save\" color=semantic(4) enabled=false fontSize=18 traits=button 0,0 0x0\n"
                                  @"  textField \"Ada\" placeholder=\"Name\" 0,0 0x0\n"
                                  @"  image asset=\"missing\" url=\"https://example.com/a.png\" 0,0 0x0"]);

    // Setting a property back to its default shows the default and is still printed.
    vxui_set_bool(buf, 1, VXUI_PROP_hidden, false);
    vxui_set_color(buf, 1, VXUI_PROP_color, (vxui_color){0, 0, 0, 1, VXUI_COLOR_label});
    vxui_set_color(buf, 1, VXUI_PROP_background, (vxui_color){0.5f, 0.25f, 0, 0.75f, 0});
    vxui_commit(buf);
    CHECK(!l.hidden && [l.textColor isEqual:[UIColor labelColor]]);
    CHECK([[tree() componentsSeparatedByString:@"\n"][0]
        isEqualToString:@"  label \"Buy milk\" accessibilityLabel=\"Item\" background=rgba(0.5,0.25,0,0.75) "
                        @"color=semantic(1) fontSize=20 hidden=false 0,0 0x0"]);
    detach();
}

static void test_font_and_corners(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_string(buf, 1, VXUI_PROP_text, "0.8ms");
    vxui_set_int(buf, 1, VXUI_PROP_fontWeight, 600);
    vxui_set_int(buf, 1, VXUI_PROP_fontDesign, 3);
    vxui_create(buf, 2, VXUI_KIND_button);
    vxui_set_string(buf, 2, VXUI_PROP_text, "+");
    vxui_set_float(buf, 2, VXUI_PROP_fontSize, 28);
    vxui_set_int(buf, 2, VXUI_PROP_fontWeight, 500);
    vxui_set_enum(buf, 2, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_roundedRectangle);
    vxui_set_float(buf, 2, VXUI_PROP_cornerRadius, 40);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_set_frame(buf, 2, 0, 0, 56, 56);
    vxui_commit(buf);

    UILabel *l = (UILabel *)vxui_ios_view(1);
    CHECK([l.font isEqual:vxui_ios_font(16, nil, 600, false, 3)]);
    UIButton *b = (UIButton *)vxui_ios_view(2);
    [b layoutIfNeeded];
    CHECK(b.titleLabel.font.pointSize == 28);
    // The radius is limited to half the shorter side, a circle here.
    CHECK(b.layer.cornerRadius == 28 && b.clipsToBounds);
    CHECK([tree() isEqualToString:@"  label \"0.8ms\" fontDesign=3 fontWeight=600 0,0 0x0\n"
                                  @"  button \"+\" clipOutline=roundedRectangle cornerRadius=40 fontSize=28 fontWeight=500 traits=button 0,0 56x56"]);

    // Text measured in a weight and design matches the label drawing it.
    vxui_text_request req = {16, 0, 600, 0, 0, 0, 3, 0, NULL, 0};
    vxui_text_metrics m = vxui_ios_measure_text(NULL, &req, "0.8ms", 5);
    CHECK(fabs(m.width - [l sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width) < 0.5);
    detach();
}

static void test_structure(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_container);
    vxui_insert(buf, 1, 0, 0);
    for (uint32_t i = 2; i <= 4; i++) vxui_create(buf, i, VXUI_KIND_label);
    vxui_insert(buf, 2, 1, 0);
    vxui_insert(buf, 3, 1, 0);
    vxui_insert(buf, 4, 1, 2);
    vxui_commit(buf);
    UIView *c = vxui_ios_view(1);
    CHECK(c.subviews.count == 3 && c.subviews[0] == vxui_ios_view(4) && c.subviews[1] == vxui_ios_view(2) &&
          c.subviews[2] == vxui_ios_view(3));
    vxui_move(buf, 3, 1, 4);
    vxui_commit(buf);
    CHECK(c.subviews[0] == vxui_ios_view(3) && c.subviews[1] == vxui_ios_view(4) && c.subviews[2] == vxui_ios_view(2));
    vxui_move(buf, 4, 1, 0);
    vxui_commit(buf);
    CHECK(c.subviews[0] == vxui_ios_view(3) && c.subviews[1] == vxui_ios_view(2) && c.subviews[2] == vxui_ios_view(4));

    // A nested container moves with its children.
    vxui_create(buf, 5, VXUI_KIND_container);
    vxui_create(buf, 6, VXUI_KIND_label);
    vxui_insert(buf, 6, 5, 0);
    vxui_insert(buf, 5, 0, 1);
    vxui_commit(buf);
    CHECK(root.subviews[0] == vxui_ios_view(5) && vxui_ios_view(6).superview == vxui_ios_view(5));

    // Destroying a container forgets its descendants; their indexes come back with a new generation.
    UIView *old = vxui_ios_view(2);
    vxui_destroy(buf, 1);
    vxui_commit(buf);
    CHECK(c.superview == nil && root.subviews.count == 1);
    CHECK(vxui_ios_view(1) == nil && vxui_ios_view(2) == nil && vxui_ios_view(3) == nil && vxui_ios_view(4) == nil);
    CHECK(vxui_ios_view(5) != nil && vxui_ios_view(6) != nil);
    vxui_create(buf, id_of(2, 1), VXUI_KIND_label);
    vxui_insert(buf, id_of(2, 1), 5, 6);
    vxui_commit(buf);
    UIView *reused = vxui_ios_view(id_of(2, 1));
    CHECK(reused != nil && reused != old && vxui_ios_view(2) == nil);
    CHECK(reused.tag == (NSInteger)id_of(2, 1) && vxui_ios_view(5).subviews[0] == reused);
    detach();
}

static void test_frames(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_container);
    vxui_create(buf, 2, VXUI_KIND_label);
    vxui_create(buf, 3, VXUI_KIND_scroll);
    vxui_create(buf, 4, VXUI_KIND_label);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 1, 0);
    vxui_insert(buf, 3, 0, 0);
    vxui_insert(buf, 4, 3, 0);
    vxui_set_frame(buf, 1, 10, 20, 300, 200);
    vxui_set_frame(buf, 2, 16, 8, 100.5, 20.25);
    vxui_set_frame(buf, 3, 0, 300, 390, 400);
    vxui_set_frame(buf, 4, 0, 600, 390, 20);
    vxui_commit(buf);
    UIView *l = vxui_ios_view(2);
    CHECK(same_rect(vxui_ios_view(1).frame, CGRectMake(10, 20, 300, 200)));
    CHECK(same_rect(l.frame, CGRectMake(16, 8, 100.5, 20.25)));
    CHECK(same_rect([l convertRect:l.bounds toView:root], CGRectMake(26, 28, 100.5, 20.25)));

    // A scroll view keeps its offset when its frame changes, and places children on its content.
    UIScrollView *s = (UIScrollView *)vxui_ios_view(3);
    s.contentSize = CGSizeMake(390, 1000);
    s.contentOffset = CGPointMake(0, 50);
    vxui_set_frame(buf, 3, 0, 280, 390, 420);
    vxui_commit(buf);
    CHECK(same(s.contentOffset.y, 50) && same_rect(s.frame, CGRectMake(0, 280, 390, 420)));
    CHECK(same_rect(vxui_ios_view(4).frame, CGRectMake(0, 600, 390, 20)));
    CHECK([tree() isEqualToString:@"  container 10,20 300x200\n    label 16,8 100.5x20.25\n  scroll offset=0,50 0,280 390x420\n"
                                  @"    label 0,600 390x20"]);

    // A transform doesn't change the frame a record sets.
    l.transform = CGAffineTransformMakeScale(2, 2);
    vxui_set_frame(buf, 2, 4, 4, 50, 10);
    vxui_commit(buf);
    CHECK(same(l.bounds.size.width, 50) && same(l.center.x, 29) && same(l.center.y, 9));
    detach();
}

static void test_text_serial(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_set_string(buf, 1, VXUI_PROP_text, "a");
    vxui_insert(buf, 1, 0, 0);
    vxui_commit(buf);
    VXUITextField *f = (VXUITextField *)vxui_ios_view(1);
    CHECK([f.text isEqualToString:@"a"]);
    // The user has made edit 2, which the core hasn't seen.
    f.text = @"ab";
    f.serial = 2;
    vxui_set_int(buf, 1, VXUI_PROP_textSerial, 1);
    vxui_set_string(buf, 1, VXUI_PROP_text, "A");
    vxui_commit(buf);
    CHECK([f.text isEqualToString:@"ab"] && f.textSerial == 1);
    vxui_set_int(buf, 1, VXUI_PROP_textSerial, 2);
    vxui_set_string(buf, 1, VXUI_PROP_text, "AB");
    vxui_commit(buf);
    CHECK([f.text isEqualToString:@"AB"]);
    // A field the user edited shows its text and cursor in the tree.
    NSString *t = tree();
    CHECK([t hasPrefix:@"  textField \"AB\" selection="] && [t hasSuffix:@" textSerial=2 0,0 0x0"]);
    detach();
}

// Returns the selection of [f] as UTF-16 offsets.
static NSRange selected(UITextField *f) {
    UITextRange *r = f.selectedTextRange;
    NSInteger start = [f offsetFromPosition:f.beginningOfDocument toPosition:r.start];
    NSInteger end = [f offsetFromPosition:f.beginningOfDocument toPosition:r.end];
    return NSMakeRange((NSUInteger)start, (NSUInteger)(end - start));
}

static void test_text_kept(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_set_string(buf, 1, VXUI_PROP_text, "hello");
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 300, 40);
    vxui_commit(buf);
    UITextField *f = (UITextField *)vxui_ios_view(1);
    [f becomeFirstResponder];
    vxui_set_range(buf, 1, VXUI_PROP_selection, 1, 3);
    vxui_commit(buf);
    CHECK(NSEqualRanges(selected(f), NSMakeRange(1, 2)));

    // The text the field already shows leaves the selection alone.
    vxui_set_string(buf, 1, VXUI_PROP_text, "hello");
    vxui_commit(buf);
    CHECK([f.text isEqualToString:@"hello"] && NSEqualRanges(selected(f), NSMakeRange(1, 2)));

    // Marked text of an input method survives a text set during the composition.
    f.selectedTextRange = [f textRangeFromPosition:f.endOfDocument toPosition:f.endOfDocument];
    [f setMarkedText:@"\u304b" selectedRange:NSMakeRange(1, 0)];
    CHECK(f.markedTextRange != nil);
    vxui_set_string(buf, 1, VXUI_PROP_text, "HELLO");
    vxui_commit(buf);
    CHECK(f.markedTextRange != nil && [f.text isEqualToString:@"hello\u304b"]);
    [f unmarkText];
    [f resignFirstResponder];
    detach();
}

static void test_selection(void) {
    // "h", "é" (2 bytes), "llo ", then a thumb with a skin tone: two scalars of 4 bytes, one character.
    NSString *s = @"héllo \U0001F44D\U0001F3FD!";
    CHECK(vxui_ios_utf16_index(s, 0) == 0);
    CHECK(vxui_ios_utf16_index(s, 1) == 1);
    CHECK(vxui_ios_utf16_index(s, 2) == 1);
    CHECK(vxui_ios_utf16_index(s, 3) == 2);
    CHECK(vxui_ios_utf16_index(s, 7) == 6);
    CHECK(vxui_ios_utf16_index(s, 11) == 6);
    CHECK(vxui_ios_utf16_index(s, 15) == 10);
    CHECK(vxui_ios_utf16_index(s, 100) == s.length);
    CHECK(vxui_ios_utf8_offset(s, 2) == 3);
    CHECK(vxui_ios_utf8_offset(s, 10) == 15);

    attach();
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_set_string(buf, 1, VXUI_PROP_text, "h\xc3\xa9llo \xf0\x9f\x91\x8d\xf0\x9f\x8f\xbd!");
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 300, 40);
    vxui_commit(buf);
    UITextField *f = (UITextField *)vxui_ios_view(1);
    [f becomeFirstResponder];
    vxui_set_range(buf, 1, VXUI_PROP_selection, 3, 11);
    vxui_commit(buf);
    UITextRange *r = f.selectedTextRange;
    CHECK([f offsetFromPosition:f.beginningOfDocument toPosition:r.start] == 2);
    CHECK([f offsetFromPosition:f.beginningOfDocument toPosition:r.end] == 6);
    CHECK([tree() hasPrefix:@"  textField \"héllo \U0001F44D\U0001F3FD!\" focused=true selection=3..7 "]);
    [f resignFirstResponder];
    detach();
}

static void test_events_recorded(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_event(buf, 1, VXUI_EVENT_tap, true);
    vxui_set_event(buf, 1, VXUI_EVENT_longPress, true);
    vxui_commit(buf);
    CHECK(vxui_ios_events_on(1) == ((1u << VXUI_EVENT_tap) | (1u << VXUI_EVENT_longPress)));
    vxui_set_event(buf, 1, VXUI_EVENT_longPress, false);
    vxui_intern(buf, 7, "zoom");
    vxui_commit(buf);
    CHECK([tree() isEqualToString:@"  button traits=button on=tap 0,0 0x0"]);
    CHECK([vxui_ios_interned(7) isEqualToString:@"zoom"]);
    detach();
}

// The events the sink received, with their texts.
static vxui_event received[16];
static NSString *received_text[16];
static int received_count;

static void sink(void *ctx, vxui_event e, const char *text) {
    (void)ctx;
    if (received_count < 16) {
        received_text[received_count] = text != NULL ? @(text) : nil;
        received[received_count++] = e;
    }
}

static void test_button_events(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_insert(buf, 1, 0, 0);
    vxui_commit(buf);
    UIButton *b = (UIButton *)vxui_ios_view(1);
    [b sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    CHECK(received_count == 0);
    vxui_set_event(buf, 1, VXUI_EVENT_tap, true);
    vxui_commit(buf);
    [b sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    CHECK(received_count == 1 && received[0].id == 1 && received[0].kind == VXUI_EVENT_tap);
    CHECK(received[0].phase == 0 && received[0].time > 0 && received_text[0] == nil);
    vxui_set_event(buf, 1, VXUI_EVENT_tap, false);
    vxui_commit(buf);
    [b sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    CHECK(received_count == 1);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_gesture_switches(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_create(buf, 2, VXUI_KIND_container);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_set_event(buf, 1, VXUI_EVENT_tap, true);
    vxui_set_event(buf, 2, VXUI_EVENT_longPress, true);
    vxui_commit(buf);
    UIView *l = vxui_ios_view(1), *c = vxui_ios_view(2);
    CHECK(l.userInteractionEnabled && l.gestureRecognizers.count == 1);
    CHECK([l.gestureRecognizers[0] isKindOfClass:[UITapGestureRecognizer class]]);
    CHECK([c.gestureRecognizers[0] isKindOfClass:[UILongPressGestureRecognizer class]]);
    // Switching an event on twice attaches one recogniser.
    vxui_set_event(buf, 1, VXUI_EVENT_tap, true);
    vxui_commit(buf);
    CHECK(l.gestureRecognizers.count == 1);
    vxui_set_event(buf, 1, VXUI_EVENT_tap, false);
    vxui_set_event(buf, 2, VXUI_EVENT_longPress, false);
    vxui_commit(buf);
    CHECK(!l.userInteractionEnabled && l.gestureRecognizers.count == 0 && c.gestureRecognizers.count == 0);
    detach();
}

static void test_field_events(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 300, 40);
    uint16_t kinds[] = {VXUI_EVENT_textChange, VXUI_EVENT_selectionChange, VXUI_EVENT_submit, VXUI_EVENT_focus};
    for (int i = 0; i < 4; i++) vxui_set_event(buf, 1, kinds[i], true);
    vxui_commit(buf);
    VXUITextField *f = (VXUITextField *)vxui_ios_view(1);

    [f becomeFirstResponder];
    CHECK(received_count >= 1 && received[0].kind == VXUI_EVENT_focus && received[0].phase == VXUI_PHASE_began);

    // A user edit: the field shows the new text, then reports it with the next serial. Setting the
    // text moves the cursor first, as typing does, so a selection change may come before it.
    received_count = 0;
    f.text = @"hé";
    [f sendActionsForControlEvents:UIControlEventEditingChanged];
    CHECK(received_count >= 1);
    vxui_event change = received[received_count - 1];
    CHECK(change.kind == VXUI_EVENT_textChange && change.serial == 1 && change.flags == 0 && f.serial == 1);
    CHECK([received_text[received_count - 1] isEqualToString:@"hé"] && change.start == 3 && change.end == 3);

    // Text and selection the core sets come back as no events.
    received_count = 0;
    vxui_set_int(buf, 1, VXUI_PROP_textSerial, 1);
    vxui_set_string(buf, 1, VXUI_PROP_text, "HE");
    vxui_set_range(buf, 1, VXUI_PROP_selection, 0, 1);
    vxui_commit(buf);
    CHECK(received_count == 0 && [f.text isEqualToString:@"HE"]);

    // The user moving the cursor is reported, with UTF-8 offsets.
    f.selectedTextRange = [f textRangeFromPosition:f.endOfDocument toPosition:f.endOfDocument];
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_selectionChange);
    CHECK(received[0].start == 2 && received[0].end == 2 && received[0].serial == 1);

    received_count = 0;
    CHECK([f.delegate textFieldShouldReturn:f]);
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_submit && [received_text[0] isEqualToString:@"HE"]);

    received_count = 0;
    [f resignFirstResponder];
    CHECK(received_count >= 1 && received[received_count - 1].kind == VXUI_EVENT_focus);
    CHECK(received[received_count - 1].phase == VXUI_PHASE_ended);

    // A destroyed field sends nothing.
    received_count = 0;
    vxui_destroy(buf, 1);
    vxui_commit(buf);
    [f sendActionsForControlEvents:UIControlEventEditingChanged];
    CHECK(received_count == 0);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

typedef struct {
    const char *text;
    double size;
    uint16_t weight;
    double width; // 0 for one line per paragraph
    int32_t limit;
    int32_t lines;
} text_case;

static void test_measure_text(void) {
    attach();
    text_case cases[] = {
        {"Buy milk", 16, 400, 0, 0, 1},
        {"Buy milk", 12, 400, 0, 0, 1},
        {"Buy milk", 28, 700, 0, 0, 1},
        {"a\nb\nc", 16, 400, 0, 0, 3},
        {"The quick brown fox jumps over the lazy dog, twice over and again", 16, 400, 120, 0, 0},
        {"The quick brown fox jumps over the lazy dog, twice over and again", 17, 400, 200, 2, 2},
        {"\xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e \xd8\xa7\xd9\x84\xd8\xb9\xd8\xb1\xd8\xa8\xd9\x8a\xd8\xa9 "
         "\xf0\x9f\x91\x8d",
         16, 400, 0, 0, 1},
        {"", 16, 400, 0, 0, 1},
    };
    uint32_t next = 1;
    for (size_t k = 0; k < sizeof cases / sizeof cases[0]; k++) {
        text_case c = cases[k];
        vxui_text_request req = {c.size, 0, c.weight, 0, c.width > 0, c.limit, 0, c.width, NULL, 0};
        vxui_text_metrics m = vxui_measure_text(req, c.text, (int64_t)strlen(c.text), NULL, 0);
        UIFont *font = vxui_ios_font(c.size, nil, c.weight, false, 0);
        CHECK(isfinite(m.width) && isfinite(m.height) && m.width >= 0 && m.height > 0);
        CHECK(m.first_baseline > 0 && m.first_baseline <= m.last_baseline && m.last_baseline <= m.height);
        if (c.width > 0) CHECK(m.width <= c.width);
        if (c.lines > 0) CHECK(m.line_count == c.lines);
        if (c.width > 0 && c.limit == 0) CHECK(m.line_count > 1);
        CHECK(fabs(m.height - font.lineHeight * m.line_count) < 1);

        // A label on screen at the measured size wants exactly that size, so it draws the text whole.
        if (strlen(c.text) == 0 || c.limit > 0 || c.weight != 400) continue;
        uint32_t id = next++;
        vxui_create(buf, id, VXUI_KIND_label);
        vxui_set_string(buf, id, VXUI_PROP_text, c.text);
        vxui_set_float(buf, id, VXUI_PROP_fontSize, c.size);
        vxui_insert(buf, id, 0, 0);
        vxui_set_frame(buf, id, 0, 0, m.width, m.height);
        vxui_commit(buf);
        UILabel *l = (UILabel *)vxui_ios_view(id);
        CGSize want = [l sizeThatFits:CGSizeMake(c.width > 0 ? c.width : CGFLOAT_MAX, CGFLOAT_MAX)];
        CHECK(same(want.width, m.width) && same(want.height, m.height));
        CGRect drawn = [l textRectForBounds:l.bounds limitedToNumberOfLines:0];
        CHECK(drawn.size.width <= m.width + 0.001 && drawn.size.height <= m.height + 0.001);
        CGSize atWidth = [l sizeThatFits:CGSizeMake(m.width, CGFLOAT_MAX)];
        CHECK(same(atWidth.height, m.height));
    }

    // A line limit measures what a label limited to those lines draws.
    UILabel *limited = [UILabel new];
    limited.font = vxui_ios_font(17, nil, 400, false, 0);
    limited.numberOfLines = 2;
    limited.lineBreakMode = NSLineBreakByTruncatingTail;
    limited.text = @(cases[5].text);
    CGSize want = [limited sizeThatFits:CGSizeMake(200, CGFLOAT_MAX)];
    vxui_text_request req = {17, 0, 400, 0, 1, 2, 0, 200, NULL, 0};
    vxui_text_metrics m = vxui_measure_text(req, cases[5].text, (int64_t)strlen(cases[5].text), NULL, 0);
    CHECK(same(want.width, m.width) && same(want.height, m.height));
    detach();
}

// Returns a description buffer holding the text [text] and, when [size] isn't 0, the font size.
static vxui_buffer *description(const char *text, double size) {
    vxui_buffer *d = vxui_buffer_new();
    if (text != NULL) vxui_set_string(d, 0, VXUI_PROP_text, text);
    if (size != 0) vxui_set_float(d, 0, VXUI_PROP_fontSize, size);
    return d;
}

static vxui_size measure(uint16_t kind, vxui_buffer *d, double width, double height) {
    vxui_size p = {width, height};
    vxui_size s = vxui_measure_control(kind, vxui_buffer_data(d), vxui_buffer_size(d), p);
    vxui_buffer_free(d);
    return s;
}

static void test_measure_control(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Save");
    vxui_create(buf, 2, VXUI_KIND_button);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Save");
    vxui_set_float(buf, 2, VXUI_PROP_fontSize, 24);
    vxui_create(buf, 3, VXUI_KIND_textField);
    vxui_set_string(buf, 3, VXUI_PROP_placeholder, "Your name");
    for (uint32_t i = 1; i <= 3; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    vxui_size small = measure(VXUI_KIND_button, description("Save", 0), -1, -1);
    CGSize want = [vxui_ios_view(1) sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(small.width > 0 && same(small.width, want.width) && same(small.height, want.height));
    vxui_size large = measure(VXUI_KIND_button, description("Save", 24), -1, -1);
    want = [vxui_ios_view(2) sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(same(large.width, want.width) && same(large.height, want.height));
    CHECK(large.width > small.width && large.height > small.height);

    vxui_buffer *d = vxui_buffer_new();
    vxui_set_string(d, 0, VXUI_PROP_placeholder, "Your name");
    vxui_size field = measure(VXUI_KIND_textField, d, 200, -1);
    want = [vxui_ios_view(3) sizeThatFits:CGSizeMake(200, CGFLOAT_MAX)];
    CHECK(same(field.width, 200) && field.height > 0 && same(field.height, want.height));
    d = vxui_buffer_new();
    vxui_set_string(d, 0, VXUI_PROP_placeholder, "Your name");
    vxui_size natural = measure(VXUI_KIND_textField, d, -1, -1);
    want = [vxui_ios_view(3) sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(same(natural.width, want.width) && natural.width < 200);

    d = vxui_buffer_new();
    vxui_set_string(d, 0, VXUI_PROP_url, "https://example.com/a.png");
    vxui_size url = measure(VXUI_KIND_image, d, 100, -1);
    CHECK(url.width == 100 && url.height == 0);
    vxui_size none = measure(VXUI_KIND_image, description(NULL, 0), 100, 100);
    CHECK(none.width == 0 && none.height == 0);
    detach();
}

static void test_text_options(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Very long path name");
    vxui_set_int(buf, 1, VXUI_PROP_lineLimit, 1);
    vxui_set_enum(buf, 1, VXUI_PROP_textAlignment, VXUI_CASE_textAlignment_trailing);
    vxui_set_enum(buf, 1, VXUI_PROP_truncation, VXUI_CASE_truncation_middle);
    vxui_set_bool(buf, 1, VXUI_PROP_selectable, true);
    vxui_set_bool(buf, 1, VXUI_PROP_italic, true);
    vxui_set_string(buf, 1, VXUI_PROP_fontFamily, "Georgia");
    vxui_insert(buf, 1, 0, 0);
    vxui_commit(buf);
    VXUILabel *l = (VXUILabel *)vxui_ios_view(1);
    CHECK(l.numberOfLines == 1 && l.lineBreakMode == NSLineBreakByTruncatingMiddle);
    CHECK(l.textAlignment == NSTextAlignmentRight);
    CHECK(l.selectable && l.userInteractionEnabled && l.canBecomeFirstResponder);
    CHECK([l canPerformAction:@selector(copy:) withSender:nil]);
    CHECK([l.font.familyName isEqualToString:@"Georgia"]);
    CHECK(l.font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitItalic);
    CHECK([tree() isEqualToString:@"  label \"Very long path name\" fontFamily=\"Georgia\" italic=true lineLimit=1 "
                                  @"selectable=true textAlignment=trailing truncation=middle 0,0 0x0"]);
    [l copy:nil];
    CHECK([[UIPasteboard generalPasteboard].string isEqualToString:@"Very long path name"]);

    // Back to the defaults.
    vxui_set_int(buf, 1, VXUI_PROP_lineLimit, 0);
    vxui_set_enum(buf, 1, VXUI_PROP_textAlignment, VXUI_CASE_textAlignment_center);
    vxui_set_enum(buf, 1, VXUI_PROP_truncation, VXUI_CASE_truncation_head);
    vxui_set_bool(buf, 1, VXUI_PROP_selectable, false);
    vxui_set_string(buf, 1, VXUI_PROP_fontFamily, "");
    vxui_commit(buf);
    CHECK(l.numberOfLines == 0 && l.lineBreakMode == NSLineBreakByTruncatingHead);
    CHECK(l.textAlignment == NSTextAlignmentCenter && !l.selectable && !l.userInteractionEnabled);
    CHECK(![l.font.familyName isEqualToString:@"Georgia"]);
    detach();
}

static void test_colors(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_color(buf, 1, VXUI_PROP_color, (vxui_color){0, 0, 0, 0.5f, VXUI_COLOR_secondaryLabel});
    vxui_set_dynamic_color(buf, 1, VXUI_PROP_background, (vxui_color){1, 1, 1, 1, 0},
                           (vxui_color){0, 0, 0, 1, VXUI_COLOR_groupedBackground});
    vxui_create(buf, 2, VXUI_KIND_label);
    vxui_set_color(buf, 2, VXUI_PROP_color, (vxui_color){0, 0, 0, 1, VXUI_COLOR_onAccent});
    vxui_set_color(buf, 2, VXUI_PROP_background, (vxui_color){0, 0, 0, 1, VXUI_COLOR_fill});
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_commit(buf);
    UILabel *l = (UILabel *)vxui_ios_view(1);
    UITraitCollection *light = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleLight];
    UITraitCollection *dark = [UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark];
    UIColor *secondary = [[UIColor secondaryLabelColor] resolvedColorWithTraitCollection:light];
    UIColor *half = [l.textColor resolvedColorWithTraitCollection:light];
    CHECK(same(CGColorGetAlpha(half.CGColor), CGColorGetAlpha(secondary.CGColor) * 0.5));
    CHECK([[l.backgroundColor resolvedColorWithTraitCollection:light] isEqual:[UIColor colorWithRed:1 green:1 blue:1 alpha:1]]);
    CHECK([[l.backgroundColor resolvedColorWithTraitCollection:dark]
        isEqual:[[UIColor systemGroupedBackgroundColor] resolvedColorWithTraitCollection:dark]]);
    UILabel *m = (UILabel *)vxui_ios_view(2);
    CHECK([[m.textColor resolvedColorWithTraitCollection:dark] isEqual:[UIColor colorWithWhite:1 alpha:1]] ||
          [[m.textColor resolvedColorWithTraitCollection:dark] isEqual:[UIColor whiteColor]]);
    CHECK([tree() isEqualToString:@"  label background=dynamic(rgba(1,1,1,1),semantic(12)) color=semantic(2)@0.5 0,0 0x0\n"
                                  @"  label background=semantic(11) color=semantic(14) 0,0 0x0"]);
    detach();
}

static void test_paint(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_container);
    vxui_set_color(buf, 1, VXUI_PROP_borderColor, (vxui_color){0, 0, 0, 1, VXUI_COLOR_separator});
    vxui_set_float(buf, 1, VXUI_PROP_borderWidth, 2);
    vxui_set_dynamic_color(buf, 1, VXUI_PROP_shadowColor, (vxui_color){0, 0, 0, 0.25f, 0}, (vxui_color){1, 1, 1, 0.5f, 0});
    vxui_set_float(buf, 1, VXUI_PROP_shadowRadius, 12);
    vxui_set_vector(buf, 1, VXUI_PROP_shadowOffset, 0, 4);
    vxui_set_float(buf, 1, VXUI_PROP_alpha, 0.5);
    vxui_create(buf, 2, VXUI_KIND_label);
    vxui_set_enum(buf, 2, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_capsule);
    vxui_set_color(buf, 2, VXUI_PROP_tint, (vxui_color){0, 0, 0, 1, VXUI_COLOR_error});
    vxui_create(buf, 3, VXUI_KIND_image);
    vxui_set_enum(buf, 3, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_circle);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_insert(buf, 3, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 100, 50);
    vxui_set_frame(buf, 2, 0, 0, 60, 20);
    vxui_set_frame(buf, 3, 0, 0, 40, 20);
    vxui_commit(buf);

    UIView *c = vxui_ios_view(1);
    CHECK(c.layer.borderWidth == 2 && c.layer.shadowRadius == 6 && c.layer.shadowOpacity == 1);
    CHECK(CGSizeEqualToSize(c.layer.shadowOffset, CGSizeMake(0, 4)) && c.alpha == 0.5 && !c.clipsToBounds);
    CHECK(same(CGColorGetAlpha(c.layer.shadowColor), 0.25));
    UIView *l = vxui_ios_view(2);
    // A capsule takes half the shorter side; a circle in a frame that isn't
    // square takes a mask.
    CHECK(l.clipsToBounds && l.layer.cornerRadius == 10 && l.layer.mask == nil);
    UIView *i = vxui_ios_view(3);
    CHECK(i.clipsToBounds && i.layer.mask != nil);
    CHECK([tree() isEqualToString:@"  container alpha=0.5 borderColor=semantic(7) borderWidth=2 "
                                  @"shadowColor=dynamic(rgba(0,0,0,0.25),rgba(1,1,1,0.5)) shadowOffset=0x4 shadowRadius=12 0,0 100x50\n"
                                  @"  label clipOutline=capsule tint=semantic(8) 0,0 60x20\n"
                                  @"  image clipOutline=circle 0,0 40x20"]);

    // A square frame clips the circle with corners, and no clip undoes it.
    vxui_set_frame(buf, 3, 0, 0, 20, 20);
    vxui_set_enum(buf, 2, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_none);
    vxui_commit(buf);
    CHECK(i.layer.mask == nil && i.layer.cornerRadius == 10);
    CHECK(!l.clipsToBounds && l.layer.cornerRadius == 0);
    detach();
}

// Returns the red and blue of the pixel at [x], [y] of [layer] drawn over
// [size], from 0 to 255.
static void pixel(CALayer *layer, CGSize size, int x, int y, int *red, int *blue) {
    int w = (int)size.width, h = (int)size.height;
    uint8_t *data = calloc((size_t)(w * h * 4), 1);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(data, (size_t)w, (size_t)h, 8, (size_t)w * 4, rgb,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    // Bitmap rows run bottom up; flip so y grows downwards as in UIKit.
    CGContextTranslateCTM(c, 0, h);
    CGContextScaleCTM(c, 1, -1);
    [layer renderInContext:c];
    uint8_t *p = data + (y * w + x) * 4;
    *red = p[0];
    *blue = p[2];
    CGContextRelease(c);
    CGColorSpaceRelease(rgb);
    free(data);
}

static void test_gradients(void) {
    attach();
    vxui_color red = {1, 0, 0, 1, 0}, blue = {0, 0, 1, 1, 0};
    vxui_create(buf, 1, VXUI_KIND_container);
    vxui_set_gradient(buf, 1, VXUI_PROP_background, 0, 2, 0.5f, 0, 0.5f, 1);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, blue);
    vxui_create(buf, 2, VXUI_KIND_shape);
    vxui_set_gradient(buf, 2, VXUI_PROP_fill, 1, 2, 0.5f, 0.5f, 10, 20);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, (vxui_color){0, 0, 0, 1, VXUI_COLOR_label});
    vxui_set_color(buf, 2, VXUI_PROP_strokeColor, red);
    vxui_set_float(buf, 2, VXUI_PROP_strokeWidth, 2);
    vxui_create(buf, 3, VXUI_KIND_label);
    vxui_set_string(buf, 3, VXUI_PROP_text, "Hi");
    vxui_set_gradient(buf, 3, VXUI_PROP_color, 2, 2, 0.5f, 0.5f, 0, 360);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, blue);
    vxui_create(buf, 4, VXUI_KIND_container);
    vxui_set_gradient(buf, 4, VXUI_PROP_borderColor, 0, 1, 0, 0, 1, 1);
    vxui_gradient_stop(buf, 0, 0, blue, blue);
    for (uint32_t i = 1; i <= 4; i++) vxui_insert(buf, i, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 100, 50);
    vxui_set_frame(buf, 2, 0, 0, 40, 40);
    vxui_set_frame(buf, 3, 0, 0, 40, 20);
    vxui_set_frame(buf, 4, 0, 0, 10, 10);
    vxui_commit(buf);

    UIView *c = vxui_ios_view(1);
    CAGradientLayer *g = vxui_ios_paint(c).backgroundLayer;
    CHECK(g != nil && c.layer.sublayers[0] == g && same_rect(g.frame, CGRectMake(0, 0, 100, 50)));
    CHECK([g.type isEqualToString:kCAGradientLayerAxial] && g.colors.count == 2 && g.locations[1].doubleValue == 1);
    CHECK(CGPointEqualToPoint(g.startPoint, CGPointMake(0.5, 0)) && CGPointEqualToPoint(g.endPoint, CGPointMake(0.5, 1)));
    int r, b;
    pixel(c.layer, CGSizeMake(100, 50), 50, 2, &r, &b);
    CHECK(r > 200 && b < 50);
    pixel(c.layer, CGSizeMake(100, 50), 50, 47, &r, &b);
    CHECK(r < 50 && b > 200);
    // A new frame stretches the gradient with it.
    vxui_set_frame(buf, 1, 0, 0, 80, 30);
    vxui_commit(buf);
    CHECK(same_rect(g.frame, CGRectMake(0, 0, 80, 30)));

    VXUIShapeView *shape = (VXUIShapeView *)vxui_ios_view(2);
    CAGradientLayer *fill = (CAGradientLayer *)shape.layer.sublayers[0];
    CHECK([fill isKindOfClass:[CAGradientLayer class]] && [fill.type isEqualToString:kCAGradientLayerRadial]);
    CHECK(fill.mask != nil && ((CAShapeLayer *)shape.layer).fillColor == NULL && shape.layer.sublayers.count == 2);
    // The radius runs from 10 to 20 points: the end point is 20 points out,
    // and the stops start halfway.
    CHECK(same(fill.endPoint.x, 1) && same(fill.locations[0].doubleValue, 0.5) && same(fill.locations[1].doubleValue, 1));
    // With no end radius it reaches half the shorter side.
    vxui_set_gradient(buf, 2, VXUI_PROP_fill, 1, 2, 0.5f, 0.5f, 0, -1);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, blue);
    vxui_commit(buf);
    CHECK(same(fill.endPoint.x, 1) && same(fill.endPoint.y, 1) && same(fill.locations[0].doubleValue, 0));
    vxui_set_gradient(buf, 2, VXUI_PROP_fill, 1, 2, 0.5f, 0.5f, 10, 20);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, (vxui_color){0, 0, 0, 1, VXUI_COLOR_label});
    vxui_commit(buf);

    UILabel *l = (UILabel *)vxui_ios_view(3);
    [l layoutIfNeeded];
    CGFloat pr, pg, pb, pa;
    CHECK(l.textColor != nil && ![l.textColor getRed:&pr green:&pg blue:&pb alpha:&pa]);

    // A colour that takes no gradient takes the first colour.
    CHECK([[vxui_ios_paint(vxui_ios_view(4)).borderColor resolvedColorWithTraitCollection:root.traitCollection]
        isEqual:[UIColor colorWithRed:0 green:0 blue:1 alpha:1]]);

    CHECK([tree() isEqualToString:@"  container background=linear(0.5,0,0.5,1;rgba(1,0,0,1)@0;rgba(0,0,1,1)@1) 0,0 80x30\n"
                                  @"  shape fill=radial(0.5,0.5,10,20;rgba(1,0,0,1)@0;dynamic(rgba(0,0,1,1),semantic(1))@1) "
                                  @"strokeColor=rgba(1,0,0,1) strokeWidth=2 0,0 40x40\n"
                                  @"  label \"Hi\" color=angular(0.5,0.5,0,360;rgba(1,0,0,1)@0;rgba(0,0,1,1)@1) 0,0 40x20\n"
                                  @"  container borderColor=rgba(0,0,1,1) 0,0 10x10"]);

    // An angular gradient turns clockwise from the right: just below the
    // right of the centre it is still red, just above it nearly blue.
    vxui_set_gradient(buf, 1, VXUI_PROP_background, 2, 2, 0.5f, 0.5f, 0, 360);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, blue);
    vxui_set_frame(buf, 1, 0, 0, 100, 100);
    vxui_commit(buf);
    pixel(c.layer, CGSizeMake(100, 100), 90, 53, &r, &b);
    CHECK(r > 200 && b < 50);
    pixel(c.layer, CGSizeMake(100, 100), 90, 47, &r, &b);
    CHECK(r < 50 && b > 200);

    // Right to left mirrors the gradient.
    c.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    vxui_set_gradient(buf, 1, VXUI_PROP_background, 0, 2, 0, 0, 1, 0);
    vxui_gradient_stop(buf, 0, 0, red, red);
    vxui_gradient_stop(buf, 1, 1, blue, blue);
    vxui_commit(buf);
    CHECK(CGPointEqualToPoint(g.startPoint, CGPointMake(1, 0)) && CGPointEqualToPoint(g.endPoint, CGPointMake(0, 0)));

    // A plain colour takes the gradient away.
    vxui_set_color(buf, 1, VXUI_PROP_background, red);
    vxui_set_color(buf, 2, VXUI_PROP_fill, blue);
    vxui_commit(buf);
    CHECK(vxui_ios_paint(c).backgroundLayer == nil && g.superlayer == nil && c.backgroundColor != nil);
    CHECK(shape.layer.sublayers.count == 0 && ((CAShapeLayer *)shape.layer).fillColor != NULL);
    detach();
}

static void test_transforms(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_container);
    vxui_create(buf, 2, VXUI_KIND_container);
    vxui_create(buf, 3, VXUI_KIND_label);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 1, 0);
    vxui_insert(buf, 3, 1, 0);
    vxui_set_frame(buf, 1, 0, 0, 200, 200);
    vxui_set_frame(buf, 2, 10, 10, 40, 20);
    vxui_set_frame(buf, 3, 0, 100, 40, 20);
    vxui_commit(buf);
    UIView *parent = vxui_ios_view(1);
    UIView *v = vxui_ios_view(2);
    CHECK([parent hitTest:CGPointMake(70, 40) withEvent:nil] == parent);

    vxui_set_vector(buf, 2, VXUI_PROP_scale, 2, 2);
    vxui_set_vector(buf, 2, VXUI_PROP_anchor, 0, 0);
    vxui_set_float(buf, 3, VXUI_PROP_rotation, 90);
    vxui_set_vector(buf, 3, VXUI_PROP_tilt, 20, -10);
    vxui_set_float(buf, 3, VXUI_PROP_perspective, 400);
    vxui_commit(buf);
    // The frame layout gave stays: the bounds and the anchor's place.
    CHECK(CGPointEqualToPoint(v.layer.anchorPoint, CGPointZero) && CGPointEqualToPoint(v.center, CGPointMake(10, 10)));
    CHECK(same_rect(v.bounds, CGRectMake(0, 0, 40, 20)));
    CHECK(CATransform3DEqualToTransform(v.layer.transform, CATransform3DMakeScale(2, 2, 1)));
    // Touches follow what is drawn.
    CHECK([parent hitTest:CGPointMake(70, 40) withEvent:nil] == v);
    // A new frame keeps the anchor.
    vxui_set_frame(buf, 2, 20, 10, 40, 20);
    vxui_commit(buf);
    CHECK(CGPointEqualToPoint(v.center, CGPointMake(20, 10)));

    UIView *l = vxui_ios_view(3);
    CATransform3D t = CATransform3DMakeRotation(M_PI / 2, 0, 0, 1);
    t = CATransform3DConcat(t, CATransform3DMakeRotation(-10 * M_PI / 180, 0, 1, 0));
    t = CATransform3DConcat(t, CATransform3DMakeRotation(20 * M_PI / 180, 1, 0, 0));
    CATransform3D eye = CATransform3DIdentity;
    eye.m34 = -1.0 / 400;
    t = CATransform3DConcat(t, eye);
    CATransform3D got = l.layer.transform;
    CHECK(same(got.m11, t.m11) && same(got.m12, t.m12) && same(got.m21, t.m21) && same(got.m34, t.m34) &&
          same(got.m33, t.m33));
    CHECK(CGPointEqualToPoint(l.center, CGPointMake(20, 110)));
    CHECK([tree() isEqualToString:@"  container 0,0 200x200\n"
                                  @"    container anchor=0x0 scale=2x2 20,10 40x20\n"
                                  @"    label perspective=400 rotation=90 tilt=20x-10 0,100 40x20"]);

    // Back to the identity.
    vxui_set_vector(buf, 2, VXUI_PROP_scale, 1, 1);
    vxui_set_vector(buf, 2, VXUI_PROP_anchor, 0.5, 0.5);
    vxui_commit(buf);
    CHECK(CATransform3DIsIdentity(v.layer.transform) && CGPointEqualToPoint(v.center, CGPointMake(40, 20)));
    detach();
}

static void test_shadow_paths(void) {
    attach();
    // A clipped view with a shadow, a shadow container around a clipped
    // view, and a shadow with no outline.
    vxui_color shadow = {0, 0, 0, 0.2f, 0};
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_enum(buf, 1, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_roundedRectangle);
    vxui_set_float(buf, 1, VXUI_PROP_cornerRadius, 12);
    vxui_set_color(buf, 1, VXUI_PROP_shadowColor, shadow);
    vxui_create(buf, 2, VXUI_KIND_container);
    vxui_set_color(buf, 2, VXUI_PROP_shadowColor, shadow);
    vxui_create(buf, 3, VXUI_KIND_label);
    vxui_set_enum(buf, 3, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_circle);
    vxui_create(buf, 4, VXUI_KIND_label);
    vxui_set_color(buf, 4, VXUI_PROP_shadowColor, shadow);
    vxui_insert(buf, 3, 2, 0);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_insert(buf, 4, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 100, 40);
    vxui_set_frame(buf, 2, 0, 50, 40, 40);
    vxui_set_frame(buf, 3, 0, 0, 40, 40);
    vxui_set_frame(buf, 4, 0, 100, 40, 20);
    vxui_commit(buf);
    CGPathRef own = vxui_ios_view(1).layer.shadowPath;
    CHECK(own != NULL && same_rect(CGPathGetBoundingBox(own), CGRectMake(0, 0, 100, 40)));
    CGPathRef around = vxui_ios_view(2).layer.shadowPath;
    CHECK(around != NULL && same_rect(CGPathGetBoundingBox(around), CGRectMake(0, 0, 40, 40)));
    CHECK(vxui_ios_view(4).layer.shadowPath == NULL);

    // The path follows a new frame, and goes when the child stops clipping.
    vxui_set_frame(buf, 1, 0, 0, 120, 40);
    vxui_set_enum(buf, 3, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_none);
    vxui_commit(buf);
    CHECK(same_rect(CGPathGetBoundingBox(vxui_ios_view(1).layer.shadowPath), CGRectMake(0, 0, 120, 40)));
    CHECK(vxui_ios_view(2).layer.shadowPath == NULL);
    detach();
}

static void test_shape(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_shape);
    vxui_set_enum(buf, 1, VXUI_PROP_outline, VXUI_CASE_outline_roundedRectangle);
    vxui_set_float(buf, 1, VXUI_PROP_outlineRadius, 12);
    vxui_set_color(buf, 1, VXUI_PROP_fill, (vxui_color){0, 0, 0, 0, 0});
    vxui_set_color(buf, 1, VXUI_PROP_strokeColor, (vxui_color){0, 0, 0, 1, VXUI_COLOR_separator});
    vxui_set_float(buf, 1, VXUI_PROP_strokeWidth, 2);
    vxui_create(buf, 2, VXUI_KIND_shape);
    vxui_set_enum(buf, 2, VXUI_PROP_outline, VXUI_CASE_outline_circle);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 100, 50);
    vxui_set_frame(buf, 2, 0, 0, 40, 20);
    vxui_commit(buf);

    VXUIShapeView *a = (VXUIShapeView *)vxui_ios_view(1);
    CAShapeLayer *layer = (CAShapeLayer *)a.layer;
    CHECK([a isKindOfClass:[VXUIShapeView class]] && !a.userInteractionEnabled);
    CHECK(layer.lineWidth == 2 && CGColorGetAlpha(layer.fillColor) == 0);
    // The stroke is drawn inside the frame.
    CHECK(same_rect(CGPathGetBoundingBox(layer.path), CGRectMake(1, 1, 98, 48)));
    VXUIShapeView *b = (VXUIShapeView *)vxui_ios_view(2);
    // The circle is the largest centred in the frame, filled with the
    // primary colour by default.
    CHECK(same_rect(CGPathGetBoundingBox(((CAShapeLayer *)b.layer).path), CGRectMake(10, 0, 20, 20)));
    CHECK([b.fill isEqual:[UIColor labelColor]]);
    CHECK([tree() isEqualToString:@"  shape fill=rgba(0,0,0,0) outline=roundedRectangle outlineRadius=12 strokeColor=semantic(7) "
                                  @"strokeWidth=2 0,0 100x50\n"
                                  @"  shape outline=circle 0,0 40x20"]);
    detach();
}

static void test_button_looks(void) {
    attach();
    uint32_t looks[] = {VXUI_CASE_buttonStyle_text, VXUI_CASE_buttonStyle_tinted, VXUI_CASE_buttonStyle_filled,
                        VXUI_CASE_buttonStyle_outlined, VXUI_CASE_buttonStyle_plain};
    for (uint32_t i = 0; i < 5; i++) {
        vxui_create(buf, i + 1, VXUI_KIND_button);
        vxui_set_enum(buf, i + 1, VXUI_PROP_buttonStyle, looks[i]);
        vxui_set_string(buf, i + 1, VXUI_PROP_text, "Go");
        vxui_insert(buf, i + 1, 0, 0);
    }
    vxui_create(buf, 6, VXUI_KIND_button);
    vxui_set_string(buf, 6, VXUI_PROP_text, "Delete");
    vxui_set_string(buf, 6, VXUI_PROP_icon, "trash");
    vxui_set_enum(buf, 6, VXUI_PROP_role, VXUI_CASE_role_destructive);
    vxui_create(buf, 7, VXUI_KIND_button);
    vxui_set_string(buf, 7, VXUI_PROP_text, "Share");
    vxui_set_string(buf, 7, VXUI_PROP_icon, "square.and.arrow.up");
    vxui_set_bool(buf, 7, VXUI_PROP_iconOnly, true);
    vxui_insert(buf, 6, 0, 0);
    vxui_insert(buf, 7, 0, 0);
    vxui_commit(buf);

    UIButton *tinted = (UIButton *)vxui_ios_view(2), *filled = (UIButton *)vxui_ios_view(3);
    UIButton *outlined = (UIButton *)vxui_ios_view(4), *plain = (UIButton *)vxui_ios_view(5);
    // A tinted and a filled button draw a shape; an outlined one a stroke.
    CHECK(tinted.configuration.background.backgroundColor != nil || tinted.configuration.baseBackgroundColor == nil);
    CHECK(outlined.configuration.background.strokeWidth == 1 && outlined.configuration.background.strokeColor != nil);
    CHECK([plain.configuration.baseForegroundColor isEqual:[UIColor labelColor]]);
    CHECK(filled.configuration.baseForegroundColor == nil);
    UIButton *destructive = (UIButton *)vxui_ios_view(6);
    CHECK([destructive.configuration.baseForegroundColor isEqual:[UIColor systemRedColor]]);
    CHECK(destructive.configuration.image != nil && destructive.role == UIButtonRoleDestructive);
    UIButton *share = (UIButton *)vxui_ios_view(7);
    // An icon-only button draws no title and is read by it.
    CHECK(share.configuration.title == nil && [share.accessibilityLabel isEqualToString:@"Share"]);
    CGSize s = [share sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(s.width >= 44 && s.height >= 44);
    CHECK([tree() isEqualToString:@"  button \"Go\" buttonStyle=text traits=button 0,0 0x0\n"
                                  @"  button \"Go\" buttonStyle=tinted traits=button 0,0 0x0\n"
                                  @"  button \"Go\" buttonStyle=filled traits=button 0,0 0x0\n"
                                  @"  button \"Go\" buttonStyle=outlined traits=button 0,0 0x0\n"
                                  @"  button \"Go\" buttonStyle=plain traits=button 0,0 0x0\n"
                                  @"  button \"Delete\" icon=\"trash\" role=destructive traits=button 0,0 0x0\n"
                                  @"  button \"Share\" icon=\"square.and.arrow.up\" iconOnly=true traits=button 0,0 0x0"]);
    detach();
}

static void test_code_field(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_codeField);
    vxui_set_int(buf, 1, VXUI_PROP_codeLength, 4);
    vxui_set_vector(buf, 1, VXUI_PROP_codeBox, 52, 60);
    vxui_set_float(buf, 1, VXUI_PROP_outlineRadius, 12);
    vxui_set_string(buf, 1, VXUI_PROP_accessibilityLabel, "Code");
    vxui_set_bool(buf, 1, VXUI_PROP_codeDismissOnComplete, false);
    vxui_set_color(buf, 1, VXUI_PROP_codeFilledFill, (vxui_color){1, 0.5, 0, 1, 0});
    vxui_set_event(buf, 1, VXUI_EVENT_textChange, true);
    vxui_set_event(buf, 1, VXUI_EVENT_complete, true);
    vxui_set_event(buf, 1, VXUI_EVENT_focus, true);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 232, 60);
    vxui_commit(buf);

    VXUICodeField *c = (VXUICodeField *)vxui_ios_view(1);
    [c layoutIfNeeded];
    // One box, character and cursor layer set; the text input stays unseen.
    CHECK([c isKindOfClass:[UITextField class]] && c.boxLayers.count == 4 && c.textLayers.count == 4);
    CHECK(c.keyboardType == UIKeyboardTypeNumberPad && [c.textContentType isEqualToString:UITextContentTypeOneTimeCode]);
    CHECK(CGColorGetAlpha(c.textColor.CGColor) == 0 && CGColorGetAlpha(c.tintColor.CGColor) == 0);
    CHECK(same_rect(c.boxLayers[1].frame, CGRectMake(60, 0, 52, 60)) && c.boxLayers[0].lineWidth == 1);
    CHECK(c.cursorLayer.hidden);
    CHECK([tree() isEqualToString:@"  codeField accessibilityLabel=\"Code\" codeBox=52x60 codeDismissOnComplete=false "
                                  @"codeFilledFill=rgba(1,0.5,0,1) codeLength=4 outlineRadius=12 "
                                  @"on=complete,focus,textChange 0,100 232x60"]);

    // Typing focuses it, fills the boxes and moves the blinking cursor.
    CHECK(vxui_ios_enter_text(c, @"12"));
    CHECK(received[received_count - 1].kind == VXUI_EVENT_textChange && [received_text[received_count - 1] isEqualToString:@"12"]);
    CHECK([c.textLayers[0].string isEqual:@"1"] && [c.textLayers[1].string isEqual:@"2"] && c.textLayers[2].string == nil);
    CHECK(!c.cursorLayer.hidden && same(c.cursorLayer.frame.origin.x, 120) && [c.cursorLayer.string isEqual:@"|"]);
    CABasicAnimation *blink = (CABasicAnimation *)[c.cursorLayer animationForKey:@"vxui.blink"];
    CHECK(UIAccessibilityIsReduceMotionEnabled() ||
          (blink != nil && blink.duration == 0.45 && blink.autoreverses && [blink.fromValue isEqual:@0]));
    CHECK([c stateOf:0] == 2 && [c stateOf:2] == 1 && [c stateOf:3] == 0);
    CHECK(c.boxLayers[2].lineWidth == 2);
    // Two digits in, read one by one, with the count as the hint.
    CHECK([c.accessibilityLabel isEqualToString:@"Code"] && [c.accessibilityValue isEqualToString:@"12"]);
    CHECK([c.accessibilityHint isEqualToString:@"4 digits, 2 entered"]);

    // Letters are dropped and the code is cut to the boxes; the edit that
    // fills the last box is reported once, after its text.
    received_count = 0;
    CHECK(vxui_ios_enter_text(c, @"12a3456"));
    CHECK([c.text isEqualToString:@"1234"]);
    CHECK(received_count == 2 && received[0].kind == VXUI_EVENT_textChange && received[1].kind == VXUI_EVENT_complete);
    CHECK([received_text[1] isEqualToString:@"1234"]);
    // Complete, the last box keeps the focus look and the cursor goes.
    CHECK(c.cursorLayer.hidden && [c stateOf:3] == 1);
    received_count = 0;
    CHECK(vxui_ios_enter_text(c, @"1234"));
    CHECK(received_count == 1);

    // A paste through the delegate keeps only the digits.
    received_count = 0;
    c.text = @"";
    UITextRange *all = [c textRangeFromPosition:c.beginningOfDocument toPosition:c.endOfDocument];
    (void)all;
    CHECK(![c.delegate textField:c shouldChangeCharactersInRange:NSMakeRange(0, 0) replacementString:@"65-43-21"]);
    CHECK([c.text isEqualToString:@"6543"] && received[received_count - 1].kind == VXUI_EVENT_complete);

    // The core's write redraws without an event.
    received_count = 0;
    vxui_set_int(buf, 1, VXUI_PROP_textSerial, c.serial);
    vxui_set_string(buf, 1, VXUI_PROP_text, "");
    vxui_commit(buf);
    CHECK(received_count == 0 && c.textLayers[0].string == nil);

    // The error state colours every box, shakes the row and announces.
    vxui_set_string(buf, 1, VXUI_PROP_codeErrorMessage, "Wrong code");
    vxui_set_bool(buf, 1, VXUI_PROP_codeError, true);
    vxui_commit(buf);
    CHECK([c stateOf:0] == 3 && [c stateOf:3] == 3 && [c.message isEqualToString:@"Wrong code"]);
    CHECK(UIAccessibilityIsReduceMotionEnabled() == ([c.rowLayer animationForKey:@"vxui.shake"] == nil));
    CHECK([[c borderOf:3] isEqual:[UIColor systemRedColor]]);

    // Obscured, filled boxes show the character and nothing is read.
    vxui_set_string(buf, 1, VXUI_PROP_codeObscure, "*");
    vxui_set_bool(buf, 1, VXUI_PROP_codeError, false);
    vxui_commit(buf);
    CHECK(vxui_ios_enter_text(c, @"98"));
    CHECK([c.textLayers[0].string isEqual:@"*"] && [c.accessibilityValue isEqualToString:@""]);

    // A tap anywhere leaves the insertion point after the last digit.
    c.selectedTextRange = [c textRangeFromPosition:c.beginningOfDocument toPosition:c.beginningOfDocument];
    CHECK([c offsetFromPosition:c.beginningOfDocument toPosition:c.selectedTextRange.start] == 2);

    // Letters pass with the alphanumeric set.
    vxui_set_enum(buf, 1, VXUI_PROP_codeCharacters, VXUI_CASE_codeCharacters_alphanumeric);
    vxui_commit(buf);
    CHECK([[c kept:@"a-B12c"] isEqualToString:@"aB12"]);
    vxui_set_string(buf, 1, VXUI_PROP_codeCustomCharacters, "AB");
    vxui_set_enum(buf, 1, VXUI_PROP_codeCharacters, VXUI_CASE_codeCharacters_custom);
    vxui_commit(buf);
    CHECK([[c kept:@"AxB1A"] isEqualToString:@"ABA"]);

    // Read-only, it keeps the focus but takes no edit and shows no keyboard.
    vxui_set_bool(buf, 1, VXUI_PROP_codeReadOnly, true);
    vxui_commit(buf);
    CHECK(c.inputView != nil && vxui_ios_enter_text(c, @"AB") && [c.text isEqualToString:@"98"]);
    CHECK(![c.delegate textField:c shouldChangeCharactersInRange:NSMakeRange(2, 0) replacementString:@"A"]);
    vxui_set_bool(buf, 1, VXUI_PROP_codeReadOnly, false);
    vxui_commit(buf);

    // Completing gives up the focus when asked to.
    vxui_set_enum(buf, 1, VXUI_PROP_codeCharacters, VXUI_CASE_codeCharacters_digits);
    vxui_set_bool(buf, 1, VXUI_PROP_codeDismissOnComplete, true);
    vxui_commit(buf);
    CHECK(vxui_ios_enter_text(c, @"9876") && !c.isFirstResponder);
    CHECK(vxui_ios_enter_text(c, @"98"));

    // Right to left, the first box is the rightmost.
    vxui_set_bool(buf, 1, VXUI_PROP_codeRightToLeft, true);
    vxui_commit(buf);
    [c layoutIfNeeded];
    CHECK(same_rect(c.boxLayers[0].frame, CGRectMake(180, 0, 52, 60)));
    vxui_set_bool(buf, 1, VXUI_PROP_codeRightToLeft, false);
    vxui_commit(buf);
    [c layoutIfNeeded];
    CHECK(same_rect(c.boxLayers[0].frame, CGRectMake(0, 0, 52, 60)));

    // Disabled, every box takes the disabled look and the cursor hides.
    vxui_set_bool(buf, 1, VXUI_PROP_enabled, false);
    vxui_commit(buf);
    CHECK([c stateOf:0] == 4 && c.cursorLayer.hidden);
    [c resignFirstResponder];
    detach();
}

static void test_controls(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_toggle);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Wi-Fi");
    vxui_set_bool(buf, 1, VXUI_PROP_isOn, true);
    vxui_set_color(buf, 1, VXUI_PROP_tint, (vxui_color){0, 0, 0, 1, VXUI_COLOR_success});
    vxui_set_event(buf, 1, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 2, VXUI_KIND_toggle);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Remember me");
    vxui_set_enum(buf, 2, VXUI_PROP_toggleStyle, VXUI_CASE_toggleStyle_checkbox);
    vxui_create(buf, 3, VXUI_KIND_slider);
    vxui_set_float(buf, 3, VXUI_PROP_minValue, 12);
    vxui_set_float(buf, 3, VXUI_PROP_maxValue, 32);
    vxui_set_float(buf, 3, VXUI_PROP_step, 2);
    vxui_set_float(buf, 3, VXUI_PROP_value, 12.1);
    vxui_set_event(buf, 3, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 4, VXUI_KIND_stepper);
    vxui_set_string(buf, 4, VXUI_PROP_text, "Guests: 150");
    vxui_set_float(buf, 4, VXUI_PROP_minValue, 150);
    vxui_set_float(buf, 4, VXUI_PROP_maxValue, 200);
    vxui_set_float(buf, 4, VXUI_PROP_step, 5);
    vxui_set_float(buf, 4, VXUI_PROP_value, 150);
    vxui_set_bool(buf, 4, VXUI_PROP_enabled, false);
    for (uint32_t i = 1; i <= 4; i++) vxui_insert(buf, i, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 31);
    vxui_commit(buf);

    VXUIToggle *t = (VXUIToggle *)vxui_ios_view(1);
    [t layoutIfNeeded];
    CHECK([t isKindOfClass:[VXUIToggle class]] && t.on && [t.label.text isEqualToString:@"Wi-Fi"]);
    CHECK(t.isAccessibilityElement && [t.accessibilityLabel isEqualToString:@"Wi-Fi"]);
    VXUIToggle *box = (VXUIToggle *)vxui_ios_view(2);
    CGSize checkbox = [box sizeThatFits:CGSizeMake(300, CGFLOAT_MAX)];
    // A checkbox hugs its title; a switch fills the width offered.
    CHECK(checkbox.width < 300 && checkbox.height >= 24);
    CHECK(same([t sizeThatFits:CGSizeMake(300, CGFLOAT_MAX)].width, 300));
    VXUISlider *sl = (VXUISlider *)vxui_ios_view(3);
    // The exact value is kept, though the slider holds a float.
    CHECK(sl.current == 12.1 && sl.minimumValue == 12 && sl.maximumValue == 32);
    VXUIStepper *st = (VXUIStepper *)vxui_ios_view(4);
    // A range above the stepper's default bounds is taken whole.
    CHECK(st.stepper.minimumValue == 150 && st.stepper.maximumValue == 200 && st.stepper.value == 150);
    CHECK(st.stepper.stepValue == 5 && !st.stepper.enabled);
    CHECK([tree() isEqualToString:@"  toggle \"Wi-Fi\" isOn=true tint=semantic(9) traits=switch on=valueChange 0,0 300x31\n"
                                  @"  toggle \"Remember me\" toggleStyle=checkbox traits=button,toggleButton 0,0 0x0\n"
                                  @"  slider maxValue=32 minValue=12 step=2 traits=adjustable value=12.1 on=valueChange 0,0 0x0\n"
                                  @"  stepper \"Guests: 150\" enabled=false maxValue=200 minValue=150 step=5 traits=adjustable value=150 0,0 0x0"]);

    // A user's change is sent, and read back once made.
    CHECK(vxui_ios_change_value(t, 0, 0));
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_valueChange && received[0].value == 0 && !t.on);
    CHECK(!vxui_ios_change_value(box, 1, 0));
    CHECK(vxui_ios_change_value(sl, 0, VXUI_PHASE_began));
    CHECK(vxui_ios_change_value(sl, 17.25, VXUI_PHASE_changed));
    CHECK(vxui_ios_change_value(sl, 17.25, VXUI_PHASE_ended));
    CHECK(received_count == 4 && received[1].phase == VXUI_PHASE_began && received[1].value == 12.1);
    CHECK(received[2].phase == VXUI_PHASE_changed && received[2].value == 17.25 && received[3].phase == VXUI_PHASE_ended);
    CHECK([tree() hasPrefix:@"  toggle \"Wi-Fi\" isOn=false "]);
    CHECK([tree() containsString:@" value=17.25 "]);
    // Values the core sets are sent nowhere.
    vxui_set_bool(buf, 1, VXUI_PROP_isOn, true);
    vxui_set_float(buf, 3, VXUI_PROP_value, 18);
    vxui_commit(buf);
    CHECK(received_count == 4 && t.on && sl.current == 18);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

// Appends one entry of an encoded menu to [out].
static void menu_entry(NSMutableData *out, uint8_t kind, uint8_t flags, uint16_t children, const char *title,
                       const char *icon) {
    uint8_t head[4] = {kind, flags, (uint8_t)(children & 0xff), (uint8_t)(children >> 8)};
    [out appendBytes:head length:4];
    [out appendBytes:title length:strlen(title) + 1];
    [out appendBytes:icon length:strlen(icon) + 1];
}

// Returns how many context menu interactions [v] has.
static int context_menus(UIView *v) {
    int n = 0;
    for (id<UIInteraction> i in v.interactions) n += [(NSObject *)i isKindOfClass:[UIContextMenuInteraction class]];
    return n;
}

static void test_pickers_and_menus(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    static const char options[] = "Newest\0Oldest\0Title";
    vxui_create(buf, 1, VXUI_KIND_picker);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Sort by");
    vxui_set_strings(buf, 1, VXUI_PROP_options, (const uint8_t *)options, sizeof options);
    vxui_set_int(buf, 1, VXUI_PROP_selectedIndex, 1);
    vxui_set_event(buf, 1, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 2, VXUI_KIND_picker);
    vxui_set_enum(buf, 2, VXUI_PROP_pickerStyle, VXUI_CASE_pickerStyle_segmented);
    vxui_set_strings(buf, 2, VXUI_PROP_options, (const uint8_t *)options, sizeof options);
    vxui_set_int(buf, 2, VXUI_PROP_selectedIndex, 0);
    vxui_create(buf, 3, VXUI_KIND_picker);
    vxui_set_enum(buf, 3, VXUI_PROP_pickerStyle, VXUI_CASE_pickerStyle_wheel);
    vxui_set_strings(buf, 3, VXUI_PROP_options, (const uint8_t *)options, sizeof options);
    vxui_create(buf, 4, VXUI_KIND_datePicker);
    vxui_set_string(buf, 4, VXUI_PROP_text, "Due");
    // Local noon of a day, so the day is the same in every time zone.
    NSDateComponents *c = [NSDateComponents new];
    c.year = 2026;
    c.month = 12;
    c.day = 4;
    c.hour = 12;
    double noon = [[NSCalendar currentCalendar] dateFromComponents:c].timeIntervalSince1970;
    vxui_set_float(buf, 4, VXUI_PROP_date, noon);
    vxui_set_float(buf, 4, VXUI_PROP_minDate, noon - 86400);
    vxui_set_event(buf, 4, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 5, VXUI_KIND_menuButton);
    vxui_set_string(buf, 5, VXUI_PROP_text, "More");
    vxui_set_string(buf, 5, VXUI_PROP_icon, "ellipsis");
    vxui_set_bool(buf, 5, VXUI_PROP_iconOnly, true);
    NSMutableData *menu = [NSMutableData data];
    uint32_t count = 6;
    [menu appendBytes:&count length:4];
    menu_entry(menu, VXUI_MENU_item, VXUI_MENU_FLAG_checked, 0, "Pin", "");
    menu_entry(menu, VXUI_MENU_section, 1, 1, "", "");
    menu_entry(menu, VXUI_MENU_item, VXUI_MENU_FLAG_destructive, 0, "Delete", "trash");
    menu_entry(menu, VXUI_MENU_submenu, 0, 2, "Move to", "");
    menu_entry(menu, VXUI_MENU_item, 0, 0, "Inbox", "");
    menu_entry(menu, VXUI_MENU_item, VXUI_MENU_FLAG_disabled, 0, "Later", "");
    vxui_set_bytes(buf, 5, VXUI_PROP_menu, menu.bytes, (int64_t)menu.length);
    vxui_set_event(buf, 5, VXUI_EVENT_menuSelect, true);
    vxui_create(buf, 6, VXUI_KIND_label);
    vxui_set_string(buf, 6, VXUI_PROP_text, "Row");
    NSMutableData *copy = [NSMutableData data];
    count = 1;
    [copy appendBytes:&count length:4];
    menu_entry(copy, VXUI_MENU_item, 0, 0, "Copy", "doc.on.doc");
    vxui_set_bytes(buf, 6, VXUI_PROP_menu, copy.bytes, (int64_t)copy.length);
    vxui_set_event(buf, 6, VXUI_EVENT_menuSelect, true);
    vxui_create(buf, 7, VXUI_KIND_button);
    vxui_set_string(buf, 7, VXUI_PROP_text, "Terms");
    vxui_set_enum(buf, 7, VXUI_PROP_buttonStyle, VXUI_CASE_buttonStyle_text);
    vxui_set_enum(buf, 7, VXUI_PROP_role, VXUI_CASE_role_link);
    for (uint32_t i = 1; i <= 7; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    VXUIPicker *p = (VXUIPicker *)vxui_ios_view(1);
    CHECK([p isKindOfClass:[VXUIPicker class]] && p.options.count == 3 && p.chosen == 1);
    CHECK([p.accessibilityLabel isEqualToString:@"Sort by"] && [p.accessibilityValue isEqualToString:@"Oldest"]);
    // A menu picker is as wide as its widest option, whichever is chosen.
    CGSize menuSize = [p sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    p.chosen = 0;
    CHECK(same([p sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width, menuSize.width) && menuSize.height >= 36);
    p.chosen = 1;
    // In a form's row it draws its title and fills the width offered.
    p.showsTitle = YES;
    CGSize titled = [p sizeThatFits:CGSizeMake(326, CGFLOAT_MAX)];
    CHECK(same(titled.width, 326) && [p sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width > menuSize.width);
    p.showsTitle = NO;
    VXUIPicker *segments = (VXUIPicker *)vxui_ios_view(2);
    UISegmentedControl *sc = (UISegmentedControl *)segments.subviews.lastObject;
    CHECK([sc isKindOfClass:[UISegmentedControl class]] && sc.numberOfSegments == 3 && sc.selectedSegmentIndex == 0);
    CHECK([sc.accessibilityValue isEqualToString:[sc titleForSegmentAtIndex:0]]);
    CHECK(same([segments sizeThatFits:CGSizeMake(390, CGFLOAT_MAX)].width, 390));
    VXUIPicker *wheel = (VXUIPicker *)vxui_ios_view(3);
    CHECK([wheel.subviews.lastObject isKindOfClass:[UIPickerView class]]);
    CHECK(same([wheel sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width, 320));
    VXUIDatePicker *dp = (VXUIDatePicker *)vxui_ios_view(4);
    CHECK(dp.picker.datePickerMode == UIDatePickerModeDate && dp.picker.preferredDatePickerStyle == UIDatePickerStyleCompact);
    CHECK(same(dp.picker.date.timeIntervalSince1970, noon) && same(dp.picker.minimumDate.timeIntervalSince1970, noon - 86400));
    CHECK(dp.picker.maximumDate == nil && [dp.label.text isEqualToString:@"Due"]);
    // An inline picker is as tall as the platform's own, whatever its parts.
    dp.look = VXUI_CASE_datePickerStyle_inline;
    dp.components = VXUI_CASE_dateComponents_dateAndTime;
    CGFloat own = ceil([dp.picker sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].height);
    CHECK(own > 0 && same([dp sizeThatFits:CGSizeMake(390, CGFLOAT_MAX)].height, own));
    dp.look = VXUI_CASE_datePickerStyle_automatic;
    dp.components = VXUI_CASE_dateComponents_date;
    VXUIButton *more = (VXUIButton *)vxui_ios_view(5);
    CHECK(more.showsMenuAsPrimaryAction && more.menu.children.count == 3);
    UIAction *pin = (UIAction *)more.menu.children[0];
    CHECK([pin isKindOfClass:[UIAction class]] && pin.state == UIMenuElementStateOn);
    UIMenu *section = (UIMenu *)more.menu.children[1];
    CHECK([section isKindOfClass:[UIMenu class]] && (section.options & UIMenuOptionsDisplayInline));
    UIAction *del = (UIAction *)section.children[0];
    CHECK((del.attributes & UIMenuElementAttributesDestructive) && del.image != nil);
    UIMenu *move = (UIMenu *)more.menu.children[2];
    CHECK([move.title isEqualToString:@"Move to"] && move.children.count == 2);
    CHECK(((UIAction *)move.children[1]).attributes & UIMenuElementAttributesDisabled);
    UIView *row = vxui_ios_view(6);
    CHECK(row.userInteractionEnabled && context_menus(row) == 1);
    VXUIButton *link = (VXUIButton *)vxui_ios_view(7);
    CHECK(link.accessibilityTraits & UIAccessibilityTraitLink);
    // A flush button's title starts at its leading edge.
    CGFloat inset = link.configuration.contentInsets.leading;
    CGFloat wide = [link sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width;
    link.flush = YES;
    [link restyle];
    CHECK(inset > 0 && link.configuration.contentInsets.leading == 0 && link.configuration.contentInsets.trailing == 0);
    CHECK(same([link sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)].width, wide - 2 * inset));
    link.flush = NO;
    [link restyle];
    // A compact date picker draws its title on the leading edge and the
    // picker on the trailing edge.
    dp.frame = CGRectMake(0, 0, 326, 36);
    [dp layoutIfNeeded];
    CHECK(!dp.label.hidden && dp.label.frame.size.width >= [dp.label sizeThatFits:CGSizeZero].width);
    CHECK(dp.picker.frame.origin.x > dp.label.frame.origin.x && same(CGRectGetMaxX(dp.picker.frame), 326));

    NSString *t = tree();
    CHECK([t hasPrefix:@"  picker \"Sort by\" options=[\"Newest\",\"Oldest\",\"Title\"] selectedIndex=1 traits=button on=valueChange "]);
    CHECK([t containsString:@"\n  picker options=[\"Newest\",\"Oldest\",\"Title\"] pickerStyle=segmented selectedIndex=0 0,0 0x0\n"]);
    CHECK([t containsString:@"\n  picker options=[\"Newest\",\"Oldest\",\"Title\"] pickerStyle=wheel traits=adjustable 0,0 0x0\n"]);
    CHECK([t containsString:@"\n  datePicker \"Due\" date=2026-12-04T12:00:00 minDate=2026-12-03T12:00:00 on=valueChange "]);
    CHECK([t containsString:@"\n  menuButton \"More\" icon=\"ellipsis\" iconOnly=true menu=[Pin ✓, —, Delete !, Move to >[Inbox, Later ~]] traits=button on=menuSelect "]);
    CHECK([t containsString:@"\n  label \"Row\" menu=[Copy] on=menuSelect "]);
    CHECK([t containsString:@"\n  button \"Terms\" buttonStyle=text role=link traits=link "]);

    // A user's choices are sent, and read back once made.
    CHECK(vxui_ios_change_value(p, 2, 0));
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_valueChange && received[0].value == 2 && p.chosen == 2);
    CHECK(!vxui_ios_change_value(p, 5, 0));
    CHECK(vxui_ios_change_value(dp, noon + 3600, 0));
    CHECK(received_count == 2 && received[1].value == noon + 3600);
    CHECK([tree() containsString:@" date=2026-12-04T13:00:00 "]);
    CHECK(vxui_ios_choose_menu(more, 2));
    CHECK(received_count == 3 && received[2].kind == VXUI_EVENT_menuSelect && received[2].serial == 2);
    CHECK(vxui_ios_choose_menu(row, 0) && received_count == 4 && received[3].id == 6);
    // Sections, submenus and disabled items can't be chosen.
    CHECK(!vxui_ios_choose_menu(more, 1) && !vxui_ios_choose_menu(more, 3) && !vxui_ios_choose_menu(more, 5));
    CHECK(received_count == 4);
    // Values the core sets are sent nowhere; an empty menu takes the
    // interaction away.
    vxui_set_int(buf, 1, VXUI_PROP_selectedIndex, 0);
    vxui_set_bytes(buf, 6, VXUI_PROP_menu, NULL, 0);
    vxui_commit(buf);
    CHECK(received_count == 4 && p.chosen == 0 && context_menus(row) == 0 && !row.userInteractionEnabled);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_progress_and_icons(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_progress);
    vxui_create(buf, 2, VXUI_KIND_progress);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Uploading");
    vxui_set_float(buf, 2, VXUI_PROP_progress, 0.4);
    vxui_create(buf, 3, VXUI_KIND_progress);
    vxui_set_enum(buf, 3, VXUI_PROP_progressStyle, VXUI_CASE_progressStyle_spinner);
    vxui_set_float(buf, 3, VXUI_PROP_progress, 0.3);
    vxui_create(buf, 4, VXUI_KIND_image);
    vxui_set_string(buf, 4, VXUI_PROP_symbol, "bell");
    vxui_set_float(buf, 4, VXUI_PROP_fontSize, 32);
    vxui_set_int(buf, 4, VXUI_PROP_fontWeight, 700);
    vxui_set_color(buf, 4, VXUI_PROP_color, (vxui_color){0, 0, 0, 1, VXUI_COLOR_error});
    for (uint32_t i = 1; i <= 4; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    VXUIProgress *spinner = (VXUIProgress *)vxui_ios_view(1);
    CHECK([spinner.subviews.firstObject isKindOfClass:[UIActivityIndicatorView class]]);
    CHECK(((UIActivityIndicatorView *)spinner.subviews.firstObject).isAnimating);
    CHECK(same([spinner sizeThatFits:CGSizeMake(300, CGFLOAT_MAX)].width, 20));
    VXUIProgress *bar = (VXUIProgress *)vxui_ios_view(2);
    UIProgressView *pv = (UIProgressView *)bar.subviews.firstObject;
    CHECK([pv isKindOfClass:[UIProgressView class]] && same(pv.progress, 0.4));
    CHECK(same([bar sizeThatFits:CGSizeMake(300, CGFLOAT_MAX)].width, 300));
    CHECK([bar.accessibilityLabel isEqualToString:@"Uploading"]);
    VXUIProgress *ring = (VXUIProgress *)vxui_ios_view(3);
    CHECK(![ring.subviews.firstObject isKindOfClass:[UIProgressView class]] &&
          ![ring.subviews.firstObject isKindOfClass:[UIActivityIndicatorView class]]);
    // Losing its progress turns a bar without a look into a spinner.
    vxui_set_float(buf, 2, VXUI_PROP_progress, NAN);
    vxui_commit(buf);
    CHECK([bar.subviews.firstObject isKindOfClass:[UIActivityIndicatorView class]] && bar.subviews.count == 1);

    VXUIImageView *icon = (VXUIImageView *)vxui_ios_view(4);
    CHECK(icon.image != nil && icon.image.symbolConfiguration != nil);
    CHECK([icon.tintColor isEqual:[UIColor systemRedColor]]);
    CHECK([tree() isEqualToString:@"  progress traits=updatesFrequently 0,0 0x0\n"
                                  @"  progress \"Uploading\" progress=nan traits=updatesFrequently 0,0 0x0\n"
                                  @"  progress progress=0.3 progressStyle=spinner traits=updatesFrequently 0,0 0x0\n"
                                  @"  image color=semantic(8) fontSize=32 fontWeight=700 symbol=\"bell\" 0,0 0x0"]);
    detach();
}

static void test_content_button(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_set_bool(buf, 1, VXUI_PROP_content, true);
    vxui_set_enum(buf, 1, VXUI_PROP_buttonStyle, VXUI_CASE_buttonStyle_tinted);
    vxui_set_string(buf, 1, VXUI_PROP_accessibilityLabel, "Inbox, 3 new");
    vxui_create(buf, 2, VXUI_KIND_container);
    vxui_create(buf, 3, VXUI_KIND_image);
    vxui_set_string(buf, 3, VXUI_PROP_symbol, "envelope");
    vxui_create(buf, 4, VXUI_KIND_label);
    vxui_set_string(buf, 4, VXUI_PROP_text, "Inbox");
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 1, 0);
    vxui_insert(buf, 3, 2, 0);
    vxui_insert(buf, 4, 2, 0);
    vxui_set_frame(buf, 1, 10, 10, 120, 40);
    vxui_set_frame(buf, 2, 0, 0, 120, 40);
    vxui_set_frame(buf, 3, 0, 10, 20, 20);
    vxui_set_frame(buf, 4, 28, 10, 60, 20);
    vxui_commit(buf);

    UIButton *b = (UIButton *)vxui_ios_view(1);
    // The button holds its content's views and takes their touches.
    CHECK(vxui_ios_view(2).superview == b && vxui_ios_view(4).superview == vxui_ios_view(2));
    UIView *root = vxui_ios_view(0);
    CHECK([root hitTest:CGPointMake(20, 30) withEvent:nil] == b);
    CHECK([root hitTest:CGPointMake(60, 30) withEvent:nil] == b);
    CHECK([root hitTest:CGPointMake(125, 45) withEvent:nil] == b);
    CHECK([root hitTest:CGPointMake(200, 30) withEvent:nil] != b);
    CHECK(b.isAccessibilityElement && [b.accessibilityLabel isEqualToString:@"Inbox, 3 new"]);
    CHECK([tree() isEqualToString:@"  button accessibilityLabel=\"Inbox, 3 new\" buttonStyle=tinted content=true traits=button 10,10 120x40\n"
                                  @"    container 0,0 120x40\n"
                                  @"      image symbol=\"envelope\" 0,10 20x20\n"
                                  @"      label \"Inbox\" 28,10 60x20"]);
    detach();
}

static void test_test_ids(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Sign up");
    vxui_set_string(buf, 1, VXUI_PROP_testId, "login-signup");
    vxui_create(buf, 2, VXUI_KIND_label);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Welcome");
    vxui_set_string(buf, 2, VXUI_PROP_accessibilityLabel, "Hello");
    vxui_set_string(buf, 2, VXUI_PROP_testId, "greeting");
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_commit(buf);

    UIButton *b = (UIButton *)vxui_ios_view(1);
    UIView *l = vxui_ios_view(2);
    CHECK([b.accessibilityIdentifier isEqualToString:@"login-signup"]);
    // VoiceOver reads the title and label as before.
    CHECK([b.accessibilityLabel isEqualToString:@"Sign up"]);
    CHECK([l.accessibilityIdentifier isEqualToString:@"greeting"] && [l.accessibilityLabel isEqualToString:@"Hello"]);
    CHECK([tree() isEqualToString:@"  button \"Sign up\" testId=\"login-signup\" traits=button 0,0 0x0\n"
                                  @"  label \"Welcome\" accessibilityLabel=\"Hello\" testId=\"greeting\" 0,0 0x0"]);

    vxui_set_string(buf, 1, VXUI_PROP_testId, "");
    vxui_commit(buf);
    CHECK(b.accessibilityIdentifier == nil && [b.accessibilityLabel isEqualToString:@"Sign up"]);
    detach();
}

static void test_touch_targets(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_set_string(buf, 1, VXUI_PROP_text, "x");
    vxui_create(buf, 2, VXUI_KIND_toggle);
    vxui_set_enum(buf, 2, VXUI_PROP_toggleStyle, VXUI_CASE_toggleStyle_checkbox);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Remember me");
    vxui_create(buf, 3, VXUI_KIND_slider);
    vxui_create(buf, 4, VXUI_KIND_stepper);
    vxui_create(buf, 5, VXUI_KIND_toggle);
    for (uint32_t i = 1; i <= 5; i++) vxui_insert(buf, i, 0, 0);
    vxui_set_frame(buf, 1, 100, 100, 20, 20);
    vxui_set_frame(buf, 2, 100, 200, 140, 24);
    vxui_set_frame(buf, 3, 100, 300, 200, 31);
    vxui_set_frame(buf, 4, 100, 400, 200, 32);
    vxui_set_frame(buf, 5, 100, 500, 200, 31);
    vxui_commit(buf);
    UIView *root = vxui_ios_view(0);
    for (uint32_t i = 2; i <= 5; i++) [vxui_ios_view(i) layoutIfNeeded];

    // A small button takes touches in a 44-point square around its centre,
    // though its frame stays as laid out.
    UIView *b = vxui_ios_view(1);
    CHECK(same(b.frame.size.width, 20) && same(b.frame.size.height, 20));
    CHECK([root hitTest:CGPointMake(89, 89) withEvent:nil] == b);
    CHECK([root hitTest:CGPointMake(131, 131) withEvent:nil] == b);
    CHECK([root hitTest:CGPointMake(87, 110) withEvent:nil] != b);
    // A checkbox's box takes touches 10 points above it.
    VXUIToggle *box = (VXUIToggle *)vxui_ios_view(2);
    UIView *hit = [root hitTest:CGPointMake(112, 191) withEvent:nil];
    CHECK([hit isKindOfClass:[UIButton class]] && hit.superview == box);
    // Its title takes touches too, and a tap there flips it.
    CHECK([root hitTest:CGPointMake(200, 212) withEvent:nil] == box);
    UIGestureRecognizer *tap = box.gestureRecognizers.firstObject;
    CHECK([tap isKindOfClass:[UITapGestureRecognizer class]] && tap.enabled);
    // A slider takes touches above and below its 31 points.
    CHECK([root hitTest:CGPointMake(200, 297) withEvent:nil] == vxui_ios_view(3));
    // A stepper's buttons take touches above them.
    VXUIStepper *st = (VXUIStepper *)vxui_ios_view(4);
    hit = [root hitTest:CGPointMake(290, 395) withEvent:nil];
    CHECK(hit == [st.stepper hitTest:[root convertPoint:CGPointMake(290, 400) toView:st.stepper] withEvent:nil]);
    // A switch takes touches above it, in the part of it that flips it, the
    // one it picks itself for a touch within its frame.
    UIView *sw = vxui_ios_view(5).subviews[1];
    hit = [root hitTest:CGPointMake(280, 497) withEvent:nil];
    CHECK([sw isKindOfClass:[UISwitch class]] && [hit isDescendantOfView:sw]);
    CHECK(hit == [sw hitTest:[root convertPoint:CGPointMake(280, 515) toView:sw] withEvent:nil]);
    // A switch's title doesn't flip it.
    CHECK(!vxui_ios_view(5).gestureRecognizers.firstObject.enabled);
    // Hidden or untouchable controls take none.
    vxui_set_bool(buf, 1, VXUI_PROP_hidden, true);
    vxui_commit(buf);
    CHECK([root hitTest:CGPointMake(110, 110) withEvent:nil] != b);
    detach();
}

// A test's change reaches a switch, a checkbox and segments only where a
// real touch would, and through the platform control's own action.
static void test_touched_like_a_user(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    static const char options[] = "S\0M\0L";
    vxui_create(buf, 1, VXUI_KIND_toggle);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Wi-Fi");
    vxui_set_event(buf, 1, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 2, VXUI_KIND_toggle);
    vxui_set_enum(buf, 2, VXUI_PROP_toggleStyle, VXUI_CASE_toggleStyle_checkbox);
    vxui_set_string(buf, 2, VXUI_PROP_text, "Remember me");
    vxui_set_event(buf, 2, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 3, VXUI_KIND_picker);
    vxui_set_enum(buf, 3, VXUI_PROP_pickerStyle, VXUI_CASE_pickerStyle_segmented);
    vxui_set_strings(buf, 3, VXUI_PROP_options, (const uint8_t *)options, sizeof options);
    vxui_set_int(buf, 3, VXUI_PROP_selectedIndex, 0);
    vxui_set_event(buf, 3, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 4, VXUI_KIND_container);
    for (uint32_t i = 1; i <= 4; i++) vxui_insert(buf, i, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 300, 31);
    vxui_set_frame(buf, 2, 0, 200, 200, 24);
    vxui_set_frame(buf, 3, 0, 300, 300, 32);
    vxui_commit(buf);
    for (uint32_t i = 1; i <= 3; i++) [vxui_ios_view(i) layoutIfNeeded];

    VXUIToggle *t = (VXUIToggle *)vxui_ios_view(1);
    CHECK(vxui_ios_touch_value(t, 1, 0));
    CHECK(t.on && received_count == 1 && received[0].value == 1);
    CHECK(((UISwitch *)t.subviews[1]).on);
    CHECK(vxui_ios_touch_value(vxui_ios_view(2), 1, 0) && received_count == 2);
    VXUIPicker *p = (VXUIPicker *)vxui_ios_view(3);
    CHECK(vxui_ios_touch_value(p, 2, 0));
    CHECK(p.chosen == 2 && received_count == 3 && received[2].value == 2);
    CHECK(vxui_ios_touch_value(p, 1, 0) && p.chosen == 1);

    // A view laid over a control takes the touch, so the change is refused.
    vxui_set_frame(buf, 4, 0, 90, 320, 260);
    vxui_commit(buf);
    CHECK(!vxui_ios_touch_value(t, 0, 0) && t.on);
    CHECK(!vxui_ios_touch_value(p, 0, 0) && p.chosen == 1);
    CHECK(received_count == 4);
    detach();
}

static void test_accessibility(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_toggle);
    vxui_set_string(buf, 1, VXUI_PROP_text, "Wi-Fi");
    vxui_set_event(buf, 1, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 2, VXUI_KIND_toggle);
    vxui_set_enum(buf, 2, VXUI_PROP_toggleStyle, VXUI_CASE_toggleStyle_checkbox);
    vxui_set_bool(buf, 2, VXUI_PROP_isOn, true);
    vxui_create(buf, 3, VXUI_KIND_slider);
    vxui_set_string(buf, 3, VXUI_PROP_accessibilityLabel, "Volume");
    vxui_set_float(buf, 3, VXUI_PROP_value, 0.5);
    vxui_set_event(buf, 3, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 4, VXUI_KIND_stepper);
    vxui_set_string(buf, 4, VXUI_PROP_text, "Guests");
    vxui_set_float(buf, 4, VXUI_PROP_value, 2);
    vxui_set_event(buf, 4, VXUI_EVENT_valueChange, true);
    vxui_create(buf, 5, VXUI_KIND_container);
    vxui_set_string(buf, 5, VXUI_PROP_accessibilityLabel, "Due tomorrow");
    for (uint32_t i = 1; i <= 5; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    VXUIToggle *t = (VXUIToggle *)vxui_ios_view(1);
    CHECK(t.isAccessibilityElement && [t.accessibilityLabel isEqualToString:@"Wi-Fi"]);
    CHECK([t.accessibilityValue isEqualToString:@"0"]);
    CHECK([t accessibilityActivate] && t.on && received_count == 1 && received[0].value == 1);
    CHECK([t.accessibilityValue isEqualToString:@"1"]);
    VXUIToggle *box = (VXUIToggle *)vxui_ios_view(2);
    CHECK((box.accessibilityTraits & UIAccessibilityTraitToggleButton) && [box.accessibilityValue isEqualToString:@"1"]);

    VXUISlider *sl = (VXUISlider *)vxui_ios_view(3);
    CHECK((sl.accessibilityTraits & UIAccessibilityTraitAdjustable) && sl.accessibilityValue.length > 0);
    // Without a step, a slider moves by a tenth of its range.
    [sl accessibilityIncrement];
    CHECK(received_count == 2 && same(received[1].value, 0.6) && same(sl.current, 0.6));
    [sl accessibilityDecrement];
    CHECK(received_count == 3 && same(received[2].value, 0.5));

    VXUIStepper *st = (VXUIStepper *)vxui_ios_view(4);
    CHECK(st.isAccessibilityElement && (st.accessibilityTraits & UIAccessibilityTraitAdjustable));
    CHECK([st.accessibilityLabel isEqualToString:@"Guests"] && [st.accessibilityValue isEqualToString:@"2"]);
    [st accessibilityIncrement];
    CHECK(received_count == 4 && received[3].value == 3 && [st.accessibilityValue isEqualToString:@"3"]);
    [st accessibilityDecrement];
    CHECK(received_count == 5 && received[4].value == 2);

    // A container with a label is one element, hiding the views it holds.
    UIView *group = vxui_ios_view(5);
    CHECK(group.isAccessibilityElement && group.accessibilityTraits == UIAccessibilityTraitStaticText);
    vxui_set_string(buf, 5, VXUI_PROP_accessibilityLabel, "");
    vxui_commit(buf);
    CHECK(!group.isAccessibilityElement);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_button_radius(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_button);
    vxui_set_enum(buf, 1, VXUI_PROP_buttonStyle, VXUI_CASE_buttonStyle_filled);
    vxui_insert(buf, 1, 0, 0);
    vxui_commit(buf);
    VXUIButton *b = (VXUIButton *)vxui_ios_view(1);
    // With no radius set, the platform's own corner.
    CHECK(b.configuration.cornerStyle != UIButtonConfigurationCornerStyleFixed);
    vxui_set_float(buf, 1, VXUI_PROP_buttonRadius, 6);
    vxui_commit(buf);
    CHECK(b.configuration.cornerStyle == UIButtonConfigurationCornerStyleFixed);
    CHECK(b.configuration.background.cornerRadius == 6);
    vxui_set_float(buf, 1, VXUI_PROP_buttonRadius, 12);
    vxui_commit(buf);
    CHECK(b.configuration.cornerStyle == UIButtonConfigurationCornerStyleFixed);
    CHECK(b.configuration.background.cornerRadius == 12);
    CHECK([tree() isEqualToString:@"  button buttonRadius=12 buttonStyle=filled traits=button 0,0 0x0"]);
    // A clip outline is the button's shape in place of the radius.
    vxui_set_enum(buf, 1, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_capsule);
    vxui_commit(buf);
    CHECK(b.configuration.background.cornerRadius == 0);
    vxui_set_enum(buf, 1, VXUI_PROP_clipOutline, VXUI_CASE_clipOutline_none);
    vxui_set_float(buf, 1, VXUI_PROP_buttonRadius, NAN);
    vxui_commit(buf);
    CHECK(b.configuration.cornerStyle != UIButtonConfigurationCornerStyleFixed);
    detach();
}

// Returns spans with a bold run over [0, 4) and a link over [link, end).
static NSData *encoded_spans(uint32_t link, uint32_t end) {
    vxui_spans *w = vxui_spans_new();
    vxui_span bold = {0};
    bold.start = 0;
    bold.end = 4;
    bold.set = VXUI_SPAN_size | VXUI_SPAN_weight | VXUI_SPAN_design;
    bold.size = 24;
    bold.weight = 700;
    vxui_spans_add(w, bold, NULL);
    vxui_span plain = {0};
    plain.start = 4;
    plain.end = link;
    vxui_spans_add(w, plain, NULL);
    vxui_span tapped = {0};
    tapped.start = link;
    tapped.end = end;
    tapped.set = VXUI_SPAN_link | VXUI_SPAN_underline;
    vxui_spans_add(w, tapped, NULL);
    NSData *d = [NSData dataWithBytes:vxui_spans_data(w) length:(NSUInteger)vxui_spans_size(w)];
    vxui_spans_free(w);
    return d;
}

static void test_spans_and_links(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    const char *text = "Bold and the terms";
    NSData *d = encoded_spans(13, 18);
    vxui_create(buf, 1, VXUI_KIND_label);
    vxui_set_string(buf, 1, VXUI_PROP_text, text);
    vxui_set_bytes(buf, 1, VXUI_PROP_spans, d.bytes, d.length);
    vxui_set_event(buf, 1, VXUI_EVENT_link, true);
    vxui_insert(buf, 1, 0, 0);
    vxui_commit(buf);
    VXUILabel *l = (VXUILabel *)vxui_ios_view(1);
    CHECK([l.attributedText.string isEqualToString:@(text)]);
    UIFont *bold = [l.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
    CHECK(bold.pointSize == 24 && (bold.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold));
    UIFont *rest = [l.attributedText attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL];
    CHECK(rest.pointSize == 16);
    CHECK([[l.attributedText attribute:NSUnderlineStyleAttributeName atIndex:14 effectiveRange:NULL] integerValue] ==
          NSUnderlineStyleSingle);
    CHECK([[l.attributedText attribute:NSForegroundColorAttributeName atIndex:14 effectiveRange:NULL] isEqual:l.tintColor]);
    CHECK(l.links.count == 1 && NSEqualRanges(l.links[@2].rangeValue, NSMakeRange(13, 5)));
    // Drawing again keeps the text's own font where no span sets one.
    vxui_set_color(buf, 1, VXUI_PROP_color, (vxui_color){0, 0, 1, 1, 0});
    vxui_commit(buf);
    CHECK([[l.attributedText attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL] pointSize] == 16);
    CHECK([[l.attributedText attribute:NSFontAttributeName atIndex:5 effectiveRange:NULL] isEqual:[UIFont systemFontOfSize:16]]);
    CHECK([tree() isEqualToString:@"  label \"Bold and the terms\" color=rgba(0,0,1,1) "
                                  @"spans=[0..4 size=24 w700, 13..18 underline link] on=link 0,0 0x0"]);

    // Text measured with the spans is as tall as the bold run and fits the label.
    vxui_text_request req = {16, 0, 400, 0, 0, 0, 0, 0, d.bytes, (uint32_t)d.length};
    vxui_text_metrics m = vxui_measure_text(req, text, (int64_t)strlen(text), d.bytes, (int64_t)d.length);
    CGSize want = [l sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
    CHECK(same(m.width, want.width) && same(m.height, want.height) && m.line_count == 1);
    CHECK(m.height >= bold.lineHeight - 0.5);

    // A tap over the link sends its span index; one elsewhere sends nothing.
    vxui_set_frame(buf, 1, 0, 0, m.width, m.height);
    vxui_commit(buf);
    CGRect r = [l rectForRange:NSMakeRange(13, 5)];
    CHECK(r.size.width > 0 && CGRectGetMaxX(r) <= m.width + 0.5);
    CHECK([l linkAtPoint:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r))] == 2);
    CHECK([l linkAtPoint:CGPointMake(2, m.height / 2)] == -1);
    CHECK(l.userInteractionEnabled);

    // Assistive technologies see the whole text and the link, which they can
    // activate.
    CHECK(!l.isAccessibilityElement && l.accessibilityElements.count == 2);
    UIAccessibilityElement *link = l.accessibilityElements[1];
    CHECK([link.accessibilityLabel isEqualToString:@"terms"] && (link.accessibilityTraits & UIAccessibilityTraitLink));
    CHECK([link accessibilityActivate]);
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_link && received[0].serial == 2 && received[0].id == 1);

    // Without spans the label draws one style again.
    vxui_set_bytes(buf, 1, VXUI_PROP_spans, NULL, 0);
    vxui_set_event(buf, 1, VXUI_EVENT_link, false);
    vxui_commit(buf);
    CHECK(l.links.count == 0 && l.isAccessibilityElement && !l.userInteractionEnabled);
    CHECK([[l.attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] pointSize] == 16);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_input_settings(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_set_enum(buf, 1, VXUI_PROP_keyboardType, VXUI_CASE_keyboardType_email);
    vxui_set_enum(buf, 1, VXUI_PROP_submitLabel, VXUI_CASE_submitLabel_next);
    vxui_set_string(buf, 1, VXUI_PROP_contentType, "email");
    vxui_set_enum(buf, 1, VXUI_PROP_capitalization, VXUI_CASE_capitalization_none);
    vxui_set_bool(buf, 1, VXUI_PROP_autocorrection, false);
    vxui_create(buf, 2, VXUI_KIND_textField);
    vxui_set_bool(buf, 2, VXUI_PROP_secure, true);
    vxui_set_string(buf, 2, VXUI_PROP_contentType, "password");
    vxui_set_string(buf, 2, VXUI_PROP_text, "hunter2");
    vxui_create(buf, 3, VXUI_KIND_textField);
    vxui_set_enum(buf, 3, VXUI_PROP_fieldStyle, VXUI_CASE_fieldStyle_borderless);
    vxui_set_enum(buf, 3, VXUI_PROP_keyboardType, VXUI_CASE_keyboardType_decimal);
    for (uint32_t i = 1; i <= 3; i++) vxui_insert(buf, i, 0, 0);
    vxui_commit(buf);

    VXUITextField *f = (VXUITextField *)vxui_ios_view(1);
    CHECK(f.keyboardType == UIKeyboardTypeEmailAddress && f.returnKeyType == UIReturnKeyNext);
    CHECK([f.textContentType isEqualToString:UITextContentTypeEmailAddress]);
    CHECK(f.autocapitalizationType == UITextAutocapitalizationTypeNone);
    CHECK(f.autocorrectionType == UITextAutocorrectionTypeNo && f.spellCheckingType == UITextSpellCheckingTypeNo);
    // A secure field corrects and capitalises nothing, and never reads its text back.
    VXUITextField *p = (VXUITextField *)vxui_ios_view(2);
    CHECK(p.secureTextEntry && [p.textContentType isEqualToString:UITextContentTypePassword]);
    CHECK(p.autocorrectionType == UITextAutocorrectionTypeNo && p.autocapitalizationType == UITextAutocapitalizationTypeNone);
    vxui_set_bool(buf, 2, VXUI_PROP_autocorrection, true);
    vxui_commit(buf);
    CHECK(p.autocorrectionType == UITextAutocorrectionTypeNo);
    VXUITextField *b = (VXUITextField *)vxui_ios_view(3);
    CHECK(b.borderStyle == UITextBorderStyleNone && b.keyboardType == UIKeyboardTypeDecimalPad);
    NSString *t = tree();
    CHECK([t isEqualToString:@"  textField autocorrection=false capitalization=none contentType=\"email\" "
                             @"keyboardType=email submitLabel=next 0,0 0x0\n"
                             @"  textField \"•••••••\" autocorrection=true "
                             @"contentType=\"password\" secure=true 0,0 0x0\n"
                             @"  textField fieldStyle=borderless keyboardType=decimal 0,0 0x0"]);
    CHECK([t rangeOfString:@"hunter2"].location == NSNotFound);
    // The shared kinds of value name the platform's own.
    NSDictionary<NSString *, NSString *> *names = @{
        @"username" : UITextContentTypeUsername,
        @"password" : UITextContentTypePassword,
        @"new-password" : UITextContentTypeNewPassword,
        @"one-time-code" : UITextContentTypeOneTimeCode,
        @"email" : UITextContentTypeEmailAddress,
        @"tel" : UITextContentTypeTelephoneNumber,
        @"name" : UITextContentTypeName,
        @"given-name" : UITextContentTypeGivenName,
        @"family-name" : UITextContentTypeFamilyName,
        @"street-address" : UITextContentTypeFullStreetAddress,
        @"postal-code" : UITextContentTypePostalCode,
        @"address-level2" : UITextContentTypeAddressCity,
        @"country-name" : UITextContentTypeCountryName,
        @"cc-number" : UITextContentTypeCreditCardNumber,
        @"url" : UITextContentTypeURL,
    };
    for (NSString *name in names) CHECK([name isEqualToString:names[name]]);
    detach();
}

static void test_text_editor(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_textEditor);
    vxui_set_string(buf, 1, VXUI_PROP_placeholder, "Notes");
    vxui_set_float(buf, 1, VXUI_PROP_fontSize, 17);
    vxui_set_bool(buf, 1, VXUI_PROP_autocorrection, false);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 100, 300, 120);
    uint16_t kinds[] = {VXUI_EVENT_textChange, VXUI_EVENT_selectionChange, VXUI_EVENT_composition, VXUI_EVENT_focus};
    for (int i = 0; i < 4; i++) vxui_set_event(buf, 1, kinds[i], true);
    vxui_commit(buf);
    VXUITextView *t = (VXUITextView *)vxui_ios_view(1);
    CHECK([t isKindOfClass:[UITextView class]] && t.font.pointSize == 17);
    CHECK(UIEdgeInsetsEqualToEdgeInsets(t.textContainerInset, UIEdgeInsetsZero) && t.textContainer.lineFragmentPadding == 0);
    CHECK(!t.placeholderLabel.hidden && [t.placeholderLabel.text isEqualToString:@"Notes"]);
    CHECK(t.autocorrectionType == UITextAutocorrectionTypeNo);
    // Labelled by its placeholder, its text its value.
    CHECK([t.accessibilityLabel isEqualToString:@"Notes"]);

    // The core's text hides the placeholder and sends nothing back.
    vxui_set_string(buf, 1, VXUI_PROP_text, "One\nTwo");
    vxui_commit(buf);
    CHECK(received_count == 0 && t.placeholderLabel.hidden);

    // A user's edit is reported with its serial and cursor.
    CHECK(vxui_ios_enter_text(t, @"One\nTwo\nThree"));
    CHECK(received_count >= 2 && received[0].kind == VXUI_EVENT_focus && received[0].phase == VXUI_PHASE_began);
    vxui_event change = received[received_count - 1];
    CHECK(change.kind == VXUI_EVENT_textChange && change.serial == 1 && change.start == 13 && change.end == 13);
    CHECK([received_text[received_count - 1] isEqualToString:@"One\nTwo\nThree"]);
    CHECK([tree() hasPrefix:@"  textEditor \"One\\nTwo\\nThree\" autocorrection=false focused=true fontSize=17 "
                            @"placeholder=\"Notes\" selection=13..13 on=composition,focus,selectionChange,textChange "
                            @"0,100 300x120"]);
    received_count = 0;
    [t resignFirstResponder];
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_focus && received[0].phase == VXUI_PHASE_ended);

    // A disabled editor takes no edits.
    vxui_set_bool(buf, 1, VXUI_PROP_enabled, false);
    vxui_commit(buf);
    CHECK(!t.editable);

    // Measured as its text wrapped at the width offered, at least one line.
    vxui_buffer *d = vxui_buffer_new();
    vxui_set_float(d, 0, VXUI_PROP_fontSize, 17);
    vxui_size empty = measure(VXUI_KIND_textEditor, d, 300, -1);
    UIFont *font = [UIFont systemFontOfSize:17];
    CHECK(same(empty.width, 300) && empty.height >= font.lineHeight && empty.height < 2 * font.lineHeight);
    vxui_size three = measure(VXUI_KIND_textEditor, description("One\nTwo\nThree", 17), 300, -1);
    CHECK(three.height > 2.5 * font.lineHeight && three.height < 3.5 * font.lineHeight);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_focus_commands(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    for (uint32_t i = 1; i <= 2; i++) {
        vxui_create(buf, i, VXUI_KIND_textField);
        vxui_set_event(buf, i, VXUI_EVENT_focus, true);
        vxui_insert(buf, i, 0, 0);
        vxui_set_frame(buf, i, 0, 100 * i, 300, 34);
    }
    vxui_command_none(buf, 1, VXUI_COMMAND_focus);
    vxui_commit(buf);
    UITextField *a = (UITextField *)vxui_ios_view(1), *b = (UITextField *)vxui_ios_view(2);
    // Focus the core moves reports no events.
    CHECK(a.isFirstResponder && received_count == 0);
    CHECK([tree() hasPrefix:@"  textField focused=true on=focus "]);
    vxui_command_none(buf, 2, VXUI_COMMAND_focus);
    vxui_commit(buf);
    CHECK(b.isFirstResponder && !a.isFirstResponder && received_count == 0);
    vxui_command_none(buf, 2, VXUI_COMMAND_blur);
    vxui_commit(buf);
    CHECK(!b.isFirstResponder && received_count == 0);
    vxui_command_none(buf, 1, VXUI_COMMAND_focus);
    vxui_command_none(buf, 0, VXUI_COMMAND_blur);
    vxui_commit(buf);
    CHECK(!a.isFirstResponder && received_count == 0);

    // The return key without a handler hides the keyboard, which the user did.
    [a becomeFirstResponder];
    received_count = 0;
    CHECK(vxui_ios_submit(a));
    CHECK(!a.isFirstResponder && received_count == 1 && received[0].kind == VXUI_EVENT_focus);
    CHECK(received[0].phase == VXUI_PHASE_ended);
    // With one, it reports the return key and keeps the keyboard.
    vxui_set_event(buf, 1, VXUI_EVENT_submit, true);
    vxui_commit(buf);
    [a becomeFirstResponder];
    received_count = 0;
    CHECK(vxui_ios_submit(a));
    CHECK(a.isFirstResponder && received_count == 1 && received[0].kind == VXUI_EVENT_submit);
    [a resignFirstResponder];
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_return_key(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    vxui_create(buf, 1, VXUI_KIND_textEditor);
    vxui_create(buf, 2, VXUI_KIND_textField);
    for (uint32_t i = 1; i <= 2; i++) {
        vxui_set_event(buf, i, VXUI_EVENT_textChange, true);
        vxui_set_event(buf, i, VXUI_EVENT_focus, true);
        vxui_insert(buf, i, 0, 0);
        vxui_set_frame(buf, i, 0, 100 * i, 300, 60);
    }
    vxui_commit(buf);
    // The return key in an editor inserts a line and keeps the keyboard.
    UITextView *t = (UITextView *)vxui_ios_view(1);
    [t becomeFirstResponder];
    received_count = 0;
    [t insertText:@"a"];
    [t insertText:@"\n"];
    [t insertText:@"b"];
    CHECK([t.text isEqualToString:@"a\nb"] && t.isFirstResponder);
    CHECK(received_count == 3 && received[2].kind == VXUI_EVENT_textChange);
    CHECK([received_text[2] isEqualToString:@"a\nb"]);
    // In a field with no submit handler it inserts nothing and hides the
    // keyboard.
    UITextField *f = (UITextField *)vxui_ios_view(2);
    [f becomeFirstResponder];
    received_count = 0;
    CHECK(vxui_ios_submit(f));
    CHECK(f.text.length == 0 && !f.isFirstResponder);
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_focus && received[0].phase == VXUI_PHASE_ended);
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_scroll_view(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    vxui_ios_set_scroll_animations(false);
    received_count = 0;
    vxui_create(buf, 1, VXUI_KIND_scroll);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 400);
    vxui_set_vector(buf, 1, VXUI_PROP_contentSize, 300, 1000);
    vxui_set_insets(buf, 1, VXUI_PROP_contentInset, 50, 0, 30, 0);
    vxui_set_enum(buf, 1, VXUI_PROP_keyboardDismiss, VXUI_CASE_keyboardDismiss_interactive);
    vxui_set_bool(buf, 1, VXUI_PROP_showsIndicators, false);
    vxui_create(buf, 2, VXUI_KIND_label);
    vxui_insert(buf, 2, 1, 0);
    vxui_set_frame(buf, 2, 0, 900, 300, 20);
    vxui_commit(buf);
    UIScrollView *s = (UIScrollView *)vxui_ios_view(1);
    // At rest the content sits inside the insets.
    CHECK(same(s.contentOffset.y, -50) && same(vxui_ios_rest_offset(s).y, 0));
    CHECK(s.keyboardDismissMode == UIScrollViewKeyboardDismissModeInteractive && !s.showsVerticalScrollIndicator);
    CHECK([tree() hasPrefix:@"  scroll contentInset=50,0,30,0 contentSize=300x1000 keyboardDismiss=interactive "
                            @"showsIndicators=false 0,0 300x400"]);
    // A scroll is clamped to the content: 1000 - (400 - 80) at most.
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollTo, 0, 5000, 0);
    vxui_commit(buf);
    CHECK(same(vxui_ios_rest_offset(s).y, 680) && received_count == 0);
    CHECK([tree() containsString:@" offset=0,680 "]);
    // With dragging off, the app can still scroll it.
    vxui_set_bool(buf, 1, VXUI_PROP_scrollEnabled, false);
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollTo, 0, 100, 0);
    vxui_commit(buf);
    CHECK(!s.scrollEnabled && same(vxui_ios_rest_offset(s).y, 100) && [tree() containsString:@" scrollEnabled=false "]);
    vxui_set_bool(buf, 1, VXUI_PROP_scrollEnabled, true);
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollTo, 0, 680, 0);
    vxui_commit(buf);
    CHECK(s.scrollEnabled && same(vxui_ios_rest_offset(s).y, 680));

    // With its scroll event off, scrolling reports only where it rests.
    received_count = 0;
    CHECK(vxui_ios_drag_scroll(s, CGPointMake(0, 100)));
    CHECK(received_count == 0);
    vxui_set_event(buf, 1, VXUI_EVENT_scrollEnd, true);
    vxui_commit(buf);
    CHECK(vxui_ios_drag_scroll(s, CGPointMake(0, 120)));
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_scrollEnd && same(received[0].dy, 120));
    // With it on, the offsets of a frame go as one event, then the rest.
    vxui_set_event(buf, 1, VXUI_EVENT_scroll, true);
    vxui_commit(buf);
    received_count = 0;
    s.contentOffset = CGPointMake(0, 10);
    s.contentOffset = CGPointMake(0, 20);
    s.contentOffset = CGPointMake(0, 30);
    CHECK(received_count == 0);
    vxui_ios_flush_scrolls();
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_scroll && same(received[0].dy, 80));
    vxui_ios_flush_scrolls();
    CHECK(received_count == 1);

    // Smaller insets keep the content inside its range.
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollTo, 0, 680, 0);
    vxui_set_insets(buf, 1, VXUI_PROP_contentInset, 50, 0, 0, 0);
    vxui_commit(buf);
    CHECK(same(vxui_ios_rest_offset(s).y, 650));
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_input_targets(void) {
    attach();
    vxui_create(buf, 1, VXUI_KIND_textField);
    vxui_set_enum(buf, 1, VXUI_PROP_fieldStyle, VXUI_CASE_fieldStyle_borderless);
    vxui_create(buf, 2, VXUI_KIND_textEditor);
    vxui_insert(buf, 1, 0, 0);
    vxui_insert(buf, 2, 0, 0);
    vxui_set_frame(buf, 1, 100, 100, 200, 20);
    vxui_set_frame(buf, 2, 100, 300, 200, 20);
    vxui_commit(buf);
    UIView *root = vxui_ios_view(0);
    // A field shorter than 44 points takes touches 12 points above and below it.
    CHECK([root hitTest:CGPointMake(150, 89) withEvent:nil] == vxui_ios_view(1));
    CHECK([root hitTest:CGPointMake(150, 131) withEvent:nil] == vxui_ios_view(1));
    CHECK([root hitTest:CGPointMake(150, 86) withEvent:nil] != vxui_ios_view(1));
    UIView *hit = [root hitTest:CGPointMake(150, 290) withEvent:nil];
    CHECK(hit == vxui_ios_view(2) || [hit isDescendantOfView:vxui_ios_view(2)]);
    detach();
}

// Sends the [n] list changes [c] to the list [list].
static void list_update(uint32_t list, const vxui_list_change *c, uint32_t n) {
    uint8_t data[4 + 8 * sizeof(vxui_list_change)];
    memcpy(data, &n, 4);
    memcpy(data + 4, c, n * sizeof *c);
    vxui_command_bytes(buf, list, VXUI_COMMAND_listUpdate, data, (int64_t)(4 + n * sizeof *c));
}

// Returns the cell of [list] showing [item], or nil.
static VXUIListCell *cell_at(VXUIListView *list, NSInteger item) {
    return (VXUIListCell *)[list cellForItemAtIndexPath:[NSIndexPath indexPathForItem:item inSection:0]];
}

// Returns the label of the row [cell] shows.
static UILabel *row_label(VXUIListCell *cell) {
    return cell.contentView.subviews.count == 1 ? (UILabel *)cell.contentView.subviews[0] : nil;
}

static void test_list(void) {
    attach();
    fake_next = 100;
    fake_labels = [NSMutableDictionary dictionary];
    fake_binds = fake_creates = fake_unbinds = fake_reentries = 0;
    bind_buf = vxui_buffer_new();
    vxui_create(buf, 1, VXUI_KIND_list);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 400);
    vxui_list_change load[] = {{VXUI_LIST_SECTIONS, 0, 1, 0}, {VXUI_LIST_COUNT, 0, 100, 0}};
    list_update(1, load, 2);
    vxui_commit(buf);
    VXUIListView *l = (VXUIListView *)vxui_ios_view(1);
    CHECK([l isKindOfClass:[VXUIListView class]] && l.prefetchingEnabled);
    // The data waits until the call that applied the buffer has returned.
    CHECK(l.counts.count == 0 && fake_binds == 0);
    vxui_ios_settle_lists();
    CHECK(l.counts.count == 1 && l.counts[0].integerValue == 100);
    CHECK(fake_binds > 0 && fake_reentries == 0);

    // A bound cell holds its row's views at the frames and height given.
    VXUIListCell *c0 = cell_at(l, 0), *c2 = cell_at(l, 2);
    CHECK(c0 != nil && vxui_ios_view((uint32_t)c0.tag) == c0 && vxui_ios_kind((uint32_t)c0.tag) == VXUI_KIND_listCell);
    UILabel *label = row_label(c0);
    CHECK([label.text isEqualToString:@"Row 0"] && same_rect(label.frame, CGRectMake(16, 10, 268, 20)));
    CHECK(same_rect(c0.frame, CGRectMake(0, 0, 300, 40)) && same_rect(c2.frame, CGRectMake(0, 80, 300, 60)));
    CHECK([tree() hasPrefix:@"  list sections=[100] 0,0 300x400\n    listCell item=0.0 0,0 300x40\n"
                            @"      label \"Row 0\" 16,10 268x20\n    listCell item=0.1 0,40 300x40\n"]);
    CHECK(c0.isAccessibilityElement && [c0.accessibilityLabel isEqualToString:@"Row 0"]);

    // Cells scrolled away are unbound and bound again to other rows, keeping
    // their views.
    NSMutableDictionary<NSNumber *, UILabel *> *labels = [NSMutableDictionary dictionary];
    for (UICollectionViewCell *c in l.visibleCells) labels[@(c.tag)] = row_label((VXUIListCell *)c);
    int created = fake_creates;
    for (int y = 100; y <= 2000; y += 100) {
        l.contentOffset = CGPointMake(0, y);
        vxui_ios_settle_lists();
    }
    CHECK(fake_unbinds > 0 && fake_reentries == 0);
    CHECK(fake_creates < created + 6);
    int reused = 0;
    for (NSIndexPath *ip in l.indexPathsForVisibleItems) {
        VXUIListCell *c = (VXUIListCell *)[l cellForItemAtIndexPath:ip];
        NSString *want = [NSString stringWithFormat:@"Row %ld", (long)ip.item];
        CHECK([row_label(c).text isEqualToString:want]);
        if (labels[@(c.tag)] != nil) {
            CHECK(labels[@(c.tag)] == row_label(c));
            reused++;
        }
    }
    CHECK(reused > 0);

    // Inserts, removes and moves reach the collection view as one batch
    // after the call returns.
    l.contentOffset = CGPointZero;
    vxui_ios_settle_lists();
    vxui_list_change batch[] = {{VXUI_LIST_REMOVE, 0, 0, 0}, {VXUI_LIST_INSERT, 0, 5, 0}, {VXUI_LIST_INSERT, 0, 6, 0}};
    list_update(1, batch, 3);
    vxui_commit(buf);
    CHECK(l.counts[0].integerValue == 100 && [l numberOfItemsInSection:0] == 100);
    vxui_ios_settle_lists();
    CHECK(l.counts[0].integerValue == 101 && [l numberOfItemsInSection:0] == 101 && fake_reentries == 0);

    // A row's new height lays its cell out again.
    VXUIListCell *c1 = cell_at(l, 1);
    vxui_set_float(buf, (uint32_t)c1.tag, VXUI_PROP_rowHeight, 90);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    CHECK(same(cell_at(l, 1).frame.size.height, 90) && same(cell_at(l, 2).frame.origin.y, cell_at(l, 1).frame.origin.y + 90));

    // A new width binds the cells again at it.
    vxui_set_frame(buf, 1, 0, 0, 200, 400);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    CHECK(same(cell_at(l, 0).frame.size.width, 200) && same(row_label(cell_at(l, 0)).frame.size.width, 168));

    // Scrolling to an item waits too.
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollToItem, 0, 60, 0);
    vxui_commit(buf);
    CHECK(l.contentOffset.y == 0);
    vxui_ios_settle_lists();
    CHECK(cell_at(l, 60) != nil && l.contentOffset.y > 0);

    // Columns lay the cells out side by side.
    vxui_set_int(buf, 1, VXUI_PROP_columns, 2);
    vxui_set_enum(buf, 1, VXUI_PROP_listStyle, VXUI_CASE_listStyle_inset);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    l.contentOffset = CGPointZero;
    vxui_ios_settle_lists();
    CHECK(same_rect(cell_at(l, 1).frame, CGRectMake(100, 0, 100, 40)));
    CHECK(same(row_label(cell_at(l, 1)).frame.size.width, 68));

    // Destroying the list forgets its cells and their views, pooled or not.
    NSArray<NSNumber *> *ids = fake_labels.allKeys;
    vxui_destroy(buf, 1);
    vxui_commit(buf);
    for (NSNumber *cell in ids) CHECK(vxui_ios_view(cell.unsignedIntValue) == nil && vxui_ios_view(fake_labels[cell].unsignedIntValue) == nil);
    CHECK(fake_reentries == 0);
    vxui_buffer_free(bind_buf);
    bind_buf = NULL;
    detach();
}

// Scrolls the list [l] to [item] with [flags].
static void scroll_to(VXUIListView *l, int item, uint8_t flags) {
    vxui_command_vector(buf, (uint32_t)l.tag, VXUI_COMMAND_scrollToItem, 0, item, flags);
    vxui_commit(buf);
    vxui_ios_settle_lists();
}

// Sends [n] snap offsets in points to the scroll view [id].
static void set_snap_offsets(uint32_t id, const double *points, int n) {
    int32_t raw[16];
    for (int k = 0; k < n; k++) raw[k] = (int32_t)lround(points[k] * 256);
    vxui_set_bytes(buf, id, VXUI_PROP_snapOffsets, (const uint8_t *)raw, n * 4);
}

// Returns where a drag of [s] ending at [velocity], which would leave the
// content at the rest offset [natural], comes to rest.
static CGPoint snapped(UIScrollView *s, CGPoint velocity, CGPoint natural) {
    UIEdgeInsets i = s.adjustedContentInset;
    CGPoint target = CGPointMake(natural.x - i.left, natural.y - i.top);
    [s.delegate scrollViewWillEndDragging:s withVelocity:velocity targetContentOffset:&target];
    return CGPointMake(target.x + i.left, target.y + i.top);
}

static void test_scroll_snap(void) {
    attach();
    vxui_ios_set_scroll_animations(false);
    vxui_create(buf, 1, VXUI_KIND_scroll);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 200);
    vxui_set_enum(buf, 1, VXUI_PROP_scrollAxes, VXUI_CASE_scrollAxes_horizontal);
    vxui_set_vector(buf, 1, VXUI_PROP_contentSize, 1000, 200);
    vxui_set_enum(buf, 1, VXUI_PROP_scrollSnap, VXUI_CASE_scrollSnap_start);
    double offsets[] = {0, 100, 250, 700};
    set_snap_offsets(1, offsets, 4);
    vxui_commit(buf);
    UIScrollView *s = (UIScrollView *)vxui_ios_view(1);
    CHECK(!s.pagingEnabled);
    CHECK([tree() containsString:@" scrollSnap=start snapOffsets=0,100,250,700 "]);
    // A slow release rests at the nearest offset to where it would stop.
    CHECK(same(snapped(s, CGPointZero, CGPointMake(230, 0)).x, 250));
    CHECK(same(snapped(s, CGPointZero, CGPointMake(160, 0)).x, 100));
    // A fling goes on to the next offset rather than back.
    CHECK(same(snapped(s, CGPointMake(1, 0), CGPointMake(30, 0)).x, 100));
    vxui_command_vector(buf, 1, VXUI_COMMAND_scrollTo, 250, 0, 0);
    vxui_commit(buf);
    CHECK(same(snapped(s, CGPointMake(-1, 0), CGPointMake(240, 0)).x, 100));
    // A long fling rests at the offset nearest its natural end.
    CHECK(same(snapped(s, CGPointMake(3, 0), CGPointMake(650, 0)).x, 700));

    // Paging is the platform's own, a page the view's width.
    vxui_set_enum(buf, 1, VXUI_PROP_scrollSnap, VXUI_CASE_scrollSnap_paging);
    vxui_commit(buf);
    CHECK(s.pagingEnabled && [tree() containsString:@" scrollSnap=paging "]);
    CHECK(same(snapped(s, CGPointZero, CGPointMake(230, 0)).x, 230));
    vxui_set_enum(buf, 1, VXUI_PROP_scrollSnap, VXUI_CASE_scrollSnap_none);
    vxui_commit(buf);
    CHECK(!s.pagingEnabled && same(snapped(s, CGPointZero, CGPointMake(230, 0)).x, 230));

    // A vertical scroll view snaps along its height, inside its insets.
    vxui_create(buf, 2, VXUI_KIND_scroll);
    vxui_insert(buf, 2, 0, 0);
    vxui_set_frame(buf, 2, 0, 0, 300, 400);
    vxui_set_vector(buf, 2, VXUI_PROP_contentSize, 300, 2000);
    vxui_set_insets(buf, 2, VXUI_PROP_contentInset, 50, 0, 30, 0);
    vxui_set_enum(buf, 2, VXUI_PROP_scrollSnap, VXUI_CASE_scrollSnap_center);
    double rows[] = {0, 300, 600};
    set_snap_offsets(2, rows, 3);
    vxui_commit(buf);
    UIScrollView *v = (UIScrollView *)vxui_ios_view(2);
    CHECK(same(snapped(v, CGPointZero, CGPointMake(0, 420)).y, 300));
    detach();
}

static void test_list_snap(void) {
    attach();
    vxui_ios_set_scroll_animations(false);
    fake_next = 100;
    fake_labels = [NSMutableDictionary dictionary];
    fake_reentries = 0;
    fake_tall = -1;
    bind_buf = vxui_buffer_new();
    vxui_create(buf, 1, VXUI_KIND_list);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 400);
    vxui_set_enum(buf, 1, VXUI_PROP_scrollSnap, VXUI_CASE_scrollSnap_paging);
    vxui_list_change load[] = {{VXUI_LIST_SECTIONS, 0, 1, 0}, {VXUI_LIST_COUNT, 0, 100, 0}};
    list_update(1, load, 2);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    VXUIListView *l = (VXUIListView *)vxui_ios_view(1);
    CHECK(l.pagingEnabled && [tree() containsString:@" scrollSnap=paging "]);
    for (uint32_t c = VXUI_CASE_scrollSnap_start; c <= VXUI_CASE_scrollSnap_end; c++) {
        vxui_set_enum(buf, 1, VXUI_PROP_scrollSnap, c);
        vxui_commit(buf);
        CHECK(!l.pagingEnabled);
        CGFloat y = snapped(l, CGPointZero, CGPointMake(0, 1013)).y;
        [l setContentOffset:CGPointMake(0, y) animated:NO];
        // Rows bound on the way may differ from their estimates; the end of
        // the deceleration lines a row up again.
        [l.delegate scrollViewDidEndDecelerating:l];
        [l layoutIfNeeded];
        y = l.contentOffset.y;
        // Some row's start, centre or end lines up with the visible area's.
        bool lined = false;
        for (UICollectionViewCell *cell in l.visibleCells) {
            CGRect f = cell.frame;
            CGFloat edge = c == VXUI_CASE_scrollSnap_start ? f.origin.y - y
                           : c == VXUI_CASE_scrollSnap_center ? CGRectGetMidY(f) - y - 200
                                                               : CGRectGetMaxY(f) - y - 400;
            if (fabs(edge) < 0.5) lined = true;
        }
        CHECK(lined && fabs(y - 1013) < 200);
    }
    // The content's ends stay reachable.
    CHECK(same(snapped(l, CGPointMake(0, -2), CGPointMake(0, -40)).y, 0));
    vxui_set_event_sink(NULL, NULL);
    detach();
}

static void test_list_scroll(void) {
    attach();
    vxui_set_event_sink(sink, NULL);
    vxui_ios_set_scroll_animations(false);
    fake_next = 100;
    fake_labels = [NSMutableDictionary dictionary];
    fake_reentries = 0;
    fake_tall = 99;
    fake_tall_height = 1500;
    bind_buf = vxui_buffer_new();
    vxui_create(buf, 1, VXUI_KIND_list);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, 300, 400);
    vxui_list_change load[] = {{VXUI_LIST_SECTIONS, 0, 1, 0}, {VXUI_LIST_COUNT, 0, 100, 0}};
    list_update(1, load, 2);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    VXUIListView *l = (VXUIListView *)vxui_ios_view(1);

    // An item goes to the top, the middle or the bottom.
    received_count = 0;
    scroll_to(l, 50, 0);
    CHECK(cell_at(l, 50) != nil && same(cell_at(l, 50).frame.origin.y, l.contentOffset.y));
    scroll_to(l, 20, VXUI_SCROLL_BOTTOM);
    CHECK(cell_at(l, 20) != nil && same(CGRectGetMaxY(cell_at(l, 20).frame), l.contentOffset.y + 400));
    scroll_to(l, 70, VXUI_SCROLL_CENTER);
    CHECK(cell_at(l, 70) != nil && same(CGRectGetMidY(cell_at(l, 70).frame), l.contentOffset.y + 200));
    CHECK(received_count == 0);

    // The last item at the bottom is the content's end, though the item is
    // taller than the list, and the first at the top its start.
    vxui_set_event(buf, 1, VXUI_EVENT_scrollEnd, true);
    scroll_to(l, 99, VXUI_SCROLL_BOTTOM);
    CHECK(cell_at(l, 99) != nil && same(cell_at(l, 99).frame.size.height, 1500));
    CHECK(same(l.contentOffset.y, l.contentSize.height - 400) && same(CGRectGetMaxY(cell_at(l, 99).frame), l.contentSize.height));
    CHECK(received_count > 0 && received[received_count - 1].kind == VXUI_EVENT_scrollEnd &&
          same(received[received_count - 1].dy, l.contentOffset.y));
    scroll_to(l, 0, 0);
    CHECK(l.contentOffset.y == 0 && same(received[received_count - 1].dy, 0));

    // With its scroll event off, a drag reports only where it rests; with
    // it on, the offsets of a frame go as one event.
    received_count = 0;
    CHECK(vxui_ios_drag_scroll(l, CGPointMake(0, 120)));
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_scrollEnd && same(received[0].dy, 120));
    vxui_set_event(buf, 1, VXUI_EVENT_scroll, true);
    vxui_commit(buf);
    received_count = 0;
    l.contentOffset = CGPointMake(0, 130);
    l.contentOffset = CGPointMake(0, 140);
    CHECK(received_count == 0);
    vxui_ios_flush_scrolls();
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_scroll && same(received[0].dy, 140));

    // Rows that go take the offset with them, which is reported.
    received_count = 0;
    vxui_list_change few[] = {{VXUI_LIST_SECTIONS, 0, 1, 0}, {VXUI_LIST_COUNT, 0, 3, 0}};
    list_update(1, few, 2);
    vxui_commit(buf);
    vxui_ios_settle_lists();
    CHECK(l.contentOffset.y == 0 && received_count > 0 && received[received_count - 1].kind == VXUI_EVENT_scrollEnd &&
          same(received[received_count - 1].dy, 0));
    CHECK(fake_reentries == 0);
    fake_tall = -1;
    vxui_buffer_free(bind_buf);
    bind_buf = NULL;
    detach();
}

// Returns the navigation controller of the stack [id].
static UINavigationController *nav_of(uint32_t id) {
    UIView *v = vxui_ios_view(id).subviews.firstObject;
    return [v.nextResponder isKindOfClass:[UINavigationController class]] ? (UINavigationController *)v.nextResponder
                                                                          : nil;
}

// Runs the main run loop for [seconds].
static void spin(double seconds) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

// Runs the main run loop until the transition of [n] ends.
static void settle(UINavigationController *n) {
    for (int i = 0; i < 300 && n.transitionCoordinator != nil; i++) spin(0.01);
    spin(0.05);
}

// The screen geometries the core was told of, and the last one.
static int screen_reports;
static uint32_t screen_reported_id;
static vxui_screen_geometry screen_reported;

static void screen_handler(void *ctx, int64_t id, vxui_screen_geometry g) {
    (void)ctx;
    screen_reports++;
    screen_reported_id = (uint32_t)id;
    screen_reported = g;
}

// Adds the stack 1 to the window at its bounds, with its pop and reveal
// events on and the screen 2 titled "Tasks" holding the label 3.
static void add_stack(void) {
    CGSize s = root.bounds.size;
    vxui_create(buf, 1, VXUI_KIND_navStack);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, s.width, s.height);
    vxui_set_event(buf, 1, VXUI_EVENT_pop, true);
    vxui_set_event(buf, 1, VXUI_EVENT_reveal, true);
    vxui_command_none(buf, 1, VXUI_COMMAND_skipAnimation);
    vxui_create(buf, 2, VXUI_KIND_screen);
    vxui_insert(buf, 2, 1, 0);
    vxui_set_string(buf, 2, VXUI_PROP_title, "Tasks");
    vxui_create(buf, 3, VXUI_KIND_label);
    vxui_insert(buf, 3, 2, 0);
    vxui_set_string(buf, 3, VXUI_PROP_text, "Home");
    vxui_set_frame(buf, 3, 16, 200, 100, 20);
    vxui_commit(buf);
}

// Pushes the screen [id] titled [title], shown inline.
static void push(uint32_t id, const char *title) {
    vxui_create(buf, id, VXUI_KIND_screen);
    vxui_insert(buf, id, 1, 0);
    vxui_set_string(buf, id, VXUI_PROP_title, title);
    vxui_set_enum(buf, id, VXUI_PROP_titleDisplay, VXUI_CASE_titleDisplay_inline);
    vxui_commit(buf);
}

static void test_stack(void) {
    attach();
    vxui_ios_set_stack_animations(false);
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    add_stack();
    UINavigationController *n = nav_of(1);
    CGSize s = root.bounds.size;
    CHECK(n != nil && n.parentViewController == (UIViewController *)root.nextResponder);
    CHECK(n.viewControllers.count == 1 && [n.topViewController.navigationItem.title isEqualToString:@"Tasks"]);
    CHECK(n.topViewController.view == vxui_ios_view(2) && n.navigationBar.prefersLargeTitles);
    CHECK(n.topViewController.navigationItem.largeTitleDisplayMode == UINavigationItemLargeTitleDisplayModeAlways);
    NSString *size = [NSString stringWithFormat:@"0,0 %gx%g", s.width, s.height];
    NSString *want = [NSString stringWithFormat:@"  navStack on=pop,reveal %@\n    screen title=\"Tasks\" %@\n"
                                                @"      label \"Home\" 16,200 100x20",
                                                size, size];
    CHECK([tree() isEqualToString:want]);

    // A push shows the new screen over the covered one, which reads back
    // still.
    push(4, "Detail");
    CHECK(n.viewControllers.count == 2 && n.topViewController.view == vxui_ios_view(4));
    CHECK(n.topViewController.navigationItem.largeTitleDisplayMode == UINavigationItemLargeTitleDisplayModeNever);
    want = [want stringByAppendingFormat:@"\n    screen title=\"Detail\" titleDisplay=inline %@", size];
    CHECK([tree() isEqualToString:want]);
    CHECK(received_count == 0);

    // A pop the core makes sends nothing.
    vxui_destroy(buf, 4);
    vxui_commit(buf);
    CHECK(n.viewControllers.count == 1 && vxui_ios_view(4) == nil && received_count == 0);

    // A pop UIKit makes reveals the screen below, then sends pop with the
    // screens left above the bottom one; the core's destroy that follows
    // changes nothing.
    push(id_of(4, 1), "Detail");
    push(5, "More");
    CHECK(n.viewControllers.count == 3);
    CHECK(vxui_ios_back());
    CHECK(received_count == 2 && received[0].id == 1 && received[0].kind == VXUI_EVENT_reveal && received[0].value == 1);
    CHECK(received[1].id == 1 && received[1].kind == VXUI_EVENT_pop && received[1].value == 1);
    CHECK(n.viewControllers.count == 2);
    vxui_destroy(buf, 5);
    vxui_commit(buf);
    CHECK(n.viewControllers.count == 2 && received_count == 2);

    // A path that refuses the pop moves the popped screen back.
    CHECK(vxui_ios_back());
    CHECK(received_count == 4 && received[2].kind == VXUI_EVENT_reveal && received[3].kind == VXUI_EVENT_pop &&
          received[3].value == 0);
    CHECK(n.viewControllers.count == 1);
    vxui_move(buf, id_of(4, 1), 1, 0);
    vxui_commit(buf);
    CHECK(n.viewControllers.count == 2 && n.topViewController.view == vxui_ios_view(id_of(4, 1)));
    CHECK([tree() containsString:@"screen title=\"Detail\""]);

    // A hidden bar hides when its screen is the top one.
    vxui_set_bool(buf, id_of(4, 1), VXUI_PROP_barHidden, true);
    vxui_commit(buf);
    CHECK(n.navigationBarHidden && [tree() containsString:@" barHidden=true "]);
    vxui_destroy(buf, id_of(4, 1));
    vxui_commit(buf);
    CHECK(!n.navigationBarHidden && n.viewControllers.count == 1);
    CHECK(!vxui_ios_back() && received_count == 4);

    // Destroying the stack takes its controller out of the window's.
    vxui_destroy(buf, 1);
    vxui_commit(buf);
    CHECK(n.parentViewController == nil && n.view.superview == nil && n.viewControllers.count == 0);
    vxui_set_event_sink(NULL, NULL);
    vxui_ios_set_stack_animations(true);
    detach();
}

static void test_stack_animation(void) {
    attach();
    add_stack();
    UINavigationController *n = nav_of(1);
    // The first frame's stack shows at once; a push then animates from the
    // frame that sent it.
    CHECK(n.transitionCoordinator == nil && n.viewControllers.count == 1);
    push(4, "Detail");
    CHECK(n.transitionCoordinator != nil && n.viewControllers.count == 2);
    // A pop sent while the push runs waits for it.
    vxui_destroy(buf, 4);
    vxui_commit(buf);
    CHECK(n.viewControllers.count == 2);
    settle(n);
    settle(n);
    CHECK(n.viewControllers.count == 1);
    // With skipAnimation, a push shows at once.
    vxui_create(buf, 5, VXUI_KIND_screen);
    vxui_insert(buf, 5, 1, 0);
    vxui_command_none(buf, 1, VXUI_COMMAND_skipAnimation);
    vxui_commit(buf);
    CHECK(n.transitionCoordinator == nil && n.viewControllers.count == 2);
    detach();
}

static void test_swipe_back(void) {
    attach();
    vxui_ios_set_stack_animations(false);
    vxui_set_event_sink(sink, NULL);
    received_count = 0;
    add_stack();
    push(4, "Detail");
    UINavigationController *n = nav_of(1);
    // An abandoned swipe reveals the screen below and pops nothing.
    CHECK(vxui_ios_swipe_back(false));
    CHECK(received_count == 1 && received[0].kind == VXUI_EVENT_reveal && received[0].value == 0);
    CHECK(n.viewControllers.count == 2 && n.topViewController.view == vxui_ios_view(4));
    CGSize s = root.bounds.size;
    CHECK(same_rect(vxui_ios_view(4).frame, CGRectMake(0, 0, s.width, s.height)));
    // A completed one reveals it, then pops.
    CHECK(vxui_ios_swipe_back(true));
    CHECK(received_count == 3 && received[1].kind == VXUI_EVENT_reveal && received[2].kind == VXUI_EVENT_pop &&
          received[2].value == 0);
    CHECK(n.viewControllers.count == 1);
    vxui_set_event_sink(NULL, NULL);
    vxui_ios_set_stack_animations(true);
    detach();
}

// Returns the geometry measure_screen gives a screen with the title
// [title], titleDisplay [display] and bar hidden when [hidden] inside
// [container].
static vxui_screen_geometry measure_screen(const char *title, uint32_t display, bool hidden,
                                           vxui_screen_geometry container) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_string(b, 0, VXUI_PROP_title, title);
    vxui_set_enum(b, 0, VXUI_PROP_titleDisplay, display);
    if (hidden) vxui_set_bool(b, 0, VXUI_PROP_barHidden, true);
    vxui_screen_geometry g = vxui_measure_screen(VXUI_KIND_screen, vxui_buffer_data(b), vxui_buffer_size(b), container);
    vxui_buffer_free(b);
    return g;
}

static void test_screen_geometry(void) {
    attach();
    vxui_ios_set_stack_animations(false);
    vxui_set_screen_handler(screen_handler, NULL);
    screen_reports = 0;
    CGSize s = root.bounds.size;
    UIEdgeInsets i = root.safeAreaInsets;
    vxui_screen_geometry c = {s.width, s.height, i.top, i.left, i.bottom, i.right};
    vxui_screen_geometry large = measure_screen("Tasks", VXUI_CASE_titleDisplay_large, false, c);
    vxui_screen_geometry inline_ = measure_screen("Detail", VXUI_CASE_titleDisplay_inline, false, c);
    vxui_screen_geometry hidden = measure_screen("Bare", VXUI_CASE_titleDisplay_inline, true, c);
    CHECK(large.width == s.width && large.height == s.height && large.safe_bottom == i.bottom);
    CHECK(inline_.safe_top > i.top + 30 && large.safe_top > inline_.safe_top + 30 && hidden.safe_top == i.top);
    printf("bars on %s: inline %g, large %g\n", UIDevice.currentDevice.systemVersion.UTF8String,
           inline_.safe_top - i.top, large.safe_top - i.top);
    // The screens get what was measured, so no report follows.
    add_stack();
    UINavigationController *n = nav_of(1);
    [root layoutIfNeeded];
    spin(0.1);
    CHECK(same(n.topViewController.view.safeAreaInsets.top, large.safe_top));
    push(4, "Detail");
    [root layoutIfNeeded];
    spin(0.1);
    CHECK(same(n.topViewController.view.safeAreaInsets.top, inline_.safe_top));
    vxui_set_bool(buf, 4, VXUI_PROP_barHidden, true);
    vxui_commit(buf);
    [root layoutIfNeeded];
    spin(0.1);
    CHECK(same(n.topViewController.view.safeAreaInsets.top, hidden.safe_top));
    CHECK(screen_reports == 0);
    vxui_set_screen_handler(NULL, NULL);
    vxui_ios_set_stack_animations(true);
    detach();
}

// A large title over a scroll view that fills its screen, inset by the
// screen's top inset as the core insets it, collapses as the content
// scrolls without changing the geometry the core was told.
static void test_large_title(void) {
    attach();
    vxui_ios_set_stack_animations(false);
    vxui_set_screen_handler(screen_handler, NULL);
    screen_reports = 0;
    CGSize s = root.bounds.size;
    UIEdgeInsets i = root.safeAreaInsets;
    vxui_screen_geometry c = {s.width, s.height, i.top, i.left, i.bottom, i.right};
    vxui_screen_geometry large = measure_screen("Tasks", VXUI_CASE_titleDisplay_large, false, c);
    vxui_create(buf, 1, VXUI_KIND_navStack);
    vxui_insert(buf, 1, 0, 0);
    vxui_set_frame(buf, 1, 0, 0, s.width, s.height);
    vxui_create(buf, 2, VXUI_KIND_screen);
    vxui_insert(buf, 2, 1, 0);
    vxui_set_string(buf, 2, VXUI_PROP_title, "Tasks");
    vxui_create(buf, 3, VXUI_KIND_scroll);
    vxui_insert(buf, 3, 2, 0);
    vxui_set_frame(buf, 3, 0, 0, s.width, s.height);
    vxui_set_vector(buf, 3, VXUI_PROP_contentSize, s.width, 3000);
    vxui_set_insets(buf, 3, VXUI_PROP_contentInset, large.safe_top, 0, large.safe_bottom, 0);
    vxui_commit(buf);
    UINavigationController *n = nav_of(1);
    UIScrollView *scroll = (UIScrollView *)vxui_ios_view(3);
    spin(0.3);
    double expanded = n.navigationBar.frame.size.height;
    printf("large title: bar %g at rest, screen top %g\n", expanded, n.topViewController.view.safeAreaInsets.top);
    CHECK([n.topViewController contentScrollViewForEdge:NSDirectionalRectEdgeTop] == scroll);
    CHECK(same(i.top + expanded, large.safe_top));
    double top = scroll.contentOffset.y;
    int changes = 0;
    double last = n.topViewController.view.safeAreaInsets.top;
    for (int k = 10; k <= 120; k += 10) {
        scroll.contentOffset = CGPointMake(0, top + k);
        spin(0.02);
        double now = n.topViewController.view.safeAreaInsets.top;
        if (!same(now, last)) changes++;
        last = now;
    }
    printf("large title: bar %g scrolled, screen top changed %d times, %d reports\n", n.navigationBar.frame.size.height,
           changes, screen_reports);
    CHECK(n.navigationBar.frame.size.height < expanded - 30);
    CHECK(screen_reports == 0);
    vxui_set_screen_handler(NULL, NULL);
    vxui_ios_set_stack_animations(true);
    detach();
}

// The visible screen sets the status bar through its navigation controller
// and the window's root, a push and a pop pass it on, and the screen reads
// its values back.
static void test_status_bar(void) {
    attach();
    vxui_ios_set_stack_animations(false);
    add_stack();
    UINavigationController *n = nav_of(1);
    UIViewController *rootController = (UIViewController *)root.nextResponder;
    CHECK(vxui_ios_front_stack_controller(rootController) == n);
    CHECK(n.childViewControllerForStatusBarStyle == n.topViewController);
    CHECK(n.childViewControllerForStatusBarHidden == n.topViewController);
    // No [app] default in the test bundle: a screen that sets nothing is
    // automatic.
    CHECK(n.topViewController.preferredStatusBarStyle == UIStatusBarStyleDefault);
    CHECK(![tree() containsString:@"statusBar"]);

    vxui_set_enum(buf, 2, VXUI_PROP_statusBarStyle, VXUI_CASE_statusBarStyle_light);
    vxui_commit(buf);
    CHECK(n.topViewController.preferredStatusBarStyle == UIStatusBarStyleLightContent);
    CHECK([tree() containsString:@" statusBarStyle=light "]);

    push(4, "Detail");
    vxui_set_enum(buf, 4, VXUI_PROP_statusBarAnimation, VXUI_CASE_statusBarAnimation_slide);
    vxui_set_enum(buf, 4, VXUI_PROP_statusBarStyle, VXUI_CASE_statusBarStyle_dark);
    vxui_set_bool(buf, 4, VXUI_PROP_statusBarHidden, true);
    vxui_set_enum(buf, 4, VXUI_PROP_navBarStyle, VXUI_CASE_navBarStyle_light);
    vxui_commit(buf);
    UIViewController *top = n.childViewControllerForStatusBarStyle;
    CHECK(top.view == vxui_ios_view(4));
    CHECK(top.preferredStatusBarStyle == UIStatusBarStyleDarkContent && top.prefersStatusBarHidden);
    CHECK(top.preferredStatusBarUpdateAnimation == UIStatusBarAnimationSlide);
    CHECK([tree() containsString:@" navBarStyle=light statusBarAnimation=slide statusBarHidden=true statusBarStyle=dark "]);

    vxui_destroy(buf, 4);
    vxui_commit(buf);
    CHECK(n.childViewControllerForStatusBarStyle.preferredStatusBarStyle == UIStatusBarStyleLightContent);
    CHECK(!n.childViewControllerForStatusBarHidden.prefersStatusBarHidden);

    vxui_destroy(buf, 1);
    vxui_commit(buf);
    CHECK(vxui_ios_front_stack_controller(rootController) == nil);
    vxui_ios_set_stack_animations(true);
    detach();
}

static void run(void) {
    RUN(test_kinds);
    RUN(test_properties);
    RUN(test_font_and_corners);
    RUN(test_structure);
    RUN(test_frames);
    RUN(test_text_serial);
    RUN(test_text_kept);
    RUN(test_selection);
    RUN(test_events_recorded);
    RUN(test_button_events);
    RUN(test_gesture_switches);
    RUN(test_field_events);
    RUN(test_measure_text);
    RUN(test_measure_control);
    RUN(test_text_options);
    RUN(test_colors);
    RUN(test_spans_and_links);
    RUN(test_paint);
    RUN(test_shape);
    RUN(test_shadow_paths);
    RUN(test_button_looks);
    RUN(test_controls);
    RUN(test_progress_and_icons);
    RUN(test_pickers_and_menus);
    RUN(test_content_button);
    RUN(test_test_ids);
    RUN(test_touch_targets);
    RUN(test_touched_like_a_user);
    RUN(test_accessibility);
    RUN(test_button_radius);
    RUN(test_input_settings);
    RUN(test_text_editor);
    RUN(test_code_field);
    RUN(test_focus_commands);
    RUN(test_input_targets);
    RUN(test_return_key);
    RUN(test_scroll_view);
    RUN(test_list);
    RUN(test_list_scroll);
    RUN(test_scroll_snap);
    RUN(test_list_snap);
    RUN(test_gradients);
    RUN(test_transforms);
    RUN(test_stack);
    RUN(test_stack_animation);
    RUN(test_swipe_back);
    RUN(test_screen_geometry);
    RUN(test_large_title);
    RUN(test_status_bar);
    exit(finish());
}

// Puts a window on the scene, runs the tests once it is on screen and exits.
@interface TestScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation TestScene
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
    UIViewController *vc = [UIViewController new];
    vc.view = [VXUIContainerView new];
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    root = vc.view;
    // A run loop block rather than the main queue's, so the main queue's
    // work, such as UIKit's transitions, runs while a test spins the loop.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{
        run();
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}
@end

@interface TestApp : UIResponder <UIApplicationDelegate>
@end

@implementation TestApp
- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session
                                   options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [UISceneConfiguration configurationWithName:nil sessionRole:session.role];
    c.delegateClass = [TestScene class];
    return c;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([TestApp class]));
    }
}
