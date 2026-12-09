// Tests of the patch buffer writer and the encoding it produces.
#include "../vxui.h"
#include "check.h"

#include <string.h>

static uint32_t get32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, 4);
    return v;
}

static int64_t get64(const uint8_t *p) {
    int64_t v;
    memcpy(&v, p, 8);
    return v;
}

// Writes one record of every op, decodes them and checks each field.
static void test_every_op_round_trips(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_create(b, 1, VXUI_KIND_label);
    vxui_create_platform(b, 2, "maps.view");
    vxui_destroy(b, 3);
    vxui_insert(b, 1, 0, 2);
    vxui_move(b, 2, 5, 0);
    vxui_set_int(b, 1, 7, -42);
    vxui_set_float(b, 1, 8, 2.5);
    vxui_set_bool(b, 1, VXUI_PROP_hidden, true);
    vxui_set_string(b, 1, VXUI_PROP_text, "Count: 1");
    vxui_color c = {0.25f, 0.5f, 0.75f, 1.0f, VXUI_COLOR_accent};
    vxui_set_color(b, 1, VXUI_PROP_color, c);
    const uint8_t raw[] = {0, 1, 2, 255, 0};
    vxui_set_bytes(b, 4, 9, raw, sizeof raw);
    vxui_set_enum(b, 1, 10, 3);
    vxui_set_range(b, 1, VXUI_PROP_selection, 2, -5);
    vxui_set_frame(b, 1, 16, 63.5, 64, 20);
    vxui_set_event(b, 3, VXUI_EVENT_tap, true);
    vxui_set_event(b, 3, VXUI_EVENT_tap, false);
    vxui_intern(b, 1, "zoom");
    vxui_command_string(b, 0, VXUI_COMMAND_openUrl, "https://example.com");
    vxui_pvalue *w = vxui_pvalue_new();
    vxui_pvalue_record(w, 1);
    vxui_pvalue_key(w, "title");
    vxui_pvalue_string(w, "Shop");
    vxui_platform_set_item(b, 2, 3, "shop", w);
    vxui_platform_remove_item(b, 2, 3, "old");
    vxui_pvalue_free(w);
    CHECK(vxui_buffer_count(b) == 20);

    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    CHECK(d.abi == VXUI_ABI);
    vxui_decoded r;
    bool seen[256] = {false};

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_create && r.id == 1 && r.arg == VXUI_KIND_label && r.value == VXUI_VALUE_none);
    CHECK(r.size == 16);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_create && r.arg == VXUI_KIND_platform && r.value == VXUI_VALUE_string);
    CHECK(r.as.str.len == 9 && strcmp(r.as.str.data, "maps.view") == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_destroy && r.id == 3 && r.size == 16);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_insert && r.id == 1 && r.arg == 0 && r.as.anchor == 2 && r.size == 24);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_move && r.id == 2 && r.arg == 5 && r.as.anchor == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_set && r.value == VXUI_VALUE_int && r.arg == 7 && r.as.i == -42);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_float && r.as.f == 2.5);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_bool && r.as.b && r.arg == VXUI_PROP_hidden);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_string && r.arg == VXUI_PROP_text && strcmp(r.as.str.data, "Count: 1") == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_color && memcmp(&r.as.color, &c, sizeof c) == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_bytes && r.as.bytes.len == sizeof raw);
    CHECK(memcmp(r.as.bytes.data, raw, sizeof raw) == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_enum && r.as.e == 3);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_range && r.size == 32 && r.as.range.start == 2 && r.as.range.end == -5);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_frame && r.size == 48);
    CHECK(r.as.rect.x == 16 && r.as.rect.y == 63.5 && r.as.rect.width == 64 && r.as.rect.height == 20);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_event && r.arg == VXUI_EVENT_tap && r.flags == VXUI_EVENT_ON);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_event && r.flags == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_intern && r.id == 0 && r.arg == 1 && strcmp(r.as.str.data, "zoom") == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_command && r.id == 0 && r.arg == VXUI_COMMAND_openUrl && r.value == VXUI_VALUE_string);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_setItem && r.id == 2 && r.arg == 3 && r.value == VXUI_VALUE_record);
    CHECK(r.key_len == 4 && strcmp(r.key, "shop") == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    seen[r.op] = true;
    CHECK(r.op == VXUI_OP_removeItem && r.arg == 3 && strcmp(r.as.str.data, "old") == 0);

    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);

#define VXUI_OP(name, number, payload, since) CHECK(seen[number]);
#include "../ops.inc"
    vxui_buffer_free(b);
}

// Checks that every record starts on an 8-byte boundary and has a size that is a multiple of 8.
static void test_alignment(void) {
    vxui_buffer *b = vxui_buffer_new();
    for (int n = 0; n < 40; n++) {
        char s[64];
        memset(s, 'a', (size_t)n);
        s[n] = '\0';
        vxui_set_string(b, 1, VXUI_PROP_text, s);
        uint8_t raw[40] = {0};
        vxui_set_bytes(b, 1, 9, raw, n);
    }
    vxui_set_enum(b, 1, 10, 1);
    vxui_set_color(b, 1, VXUI_PROP_background, (vxui_color){0, 0, 0, 0, 0});
    const uint8_t *data = vxui_buffer_data(b);
    size_t size = (size_t)vxui_buffer_size(b);
    CHECK(size % 8 == 0);
    size_t pos = sizeof(vxui_buffer_header);
    int count = 0;
    while (pos < size) {
        uint32_t len = get32(data + pos + 4);
        CHECK(pos % 8 == 0);
        CHECK(len % 8 == 0 && len >= 16);
        pos += len;
        count++;
    }
    CHECK(pos == size);
    CHECK(count == vxui_buffer_count(b));
    vxui_buffer_free(b);
}

// Checks the exact bytes of the buffer header, a string record and a colour record.
static void test_string_and_color_bytes(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_string(b, 7, VXUI_PROP_text, "h\xc3\xa9llo");
    const uint8_t *p = vxui_buffer_data(b);
    CHECK(get32(p) == VXUI_ABI);
    CHECK(get32(p + 4) == 16 + 32);
    CHECK(get32(p + 8) == 1);
    CHECK(get32(p + 12) == 0);
    p += 16;
    CHECK(p[0] == VXUI_OP_set && p[1] == 0);
    CHECK(p[2] == VXUI_VALUE_string && p[3] == 0);
    CHECK(get32(p + 4) == 32); // 16 header + 4 count + 6 bytes + NUL, padded to 32
    CHECK(get32(p + 8) == 7);
    CHECK(get32(p + 12) == VXUI_PROP_text);
    CHECK(get32(p + 16) == 6);
    CHECK(memcmp(p + 20, "h\xc3\xa9llo", 6) == 0);
    for (int i = 26; i < 32; i++) CHECK(p[i] == 0);

    vxui_buffer_reset(b);
    vxui_set_string(b, 7, VXUI_PROP_text, "");
    p = vxui_buffer_data(b) + 16;
    CHECK(get32(p + 4) == 24 && get32(p + 16) == 0 && p[20] == 0);

    vxui_buffer_reset(b);
    vxui_color c = {1.5f, -0.25f, 0.0f, 0.5f, VXUI_COLOR_label};
    vxui_set_color(b, 9, VXUI_PROP_color, c);
    p = vxui_buffer_data(b) + 16;
    CHECK(p[2] == VXUI_VALUE_color && get32(p + 4) == 40);
    float f[4];
    memcpy(f, p + 16, sizeof f);
    CHECK(f[0] == 1.5f && f[1] == -0.25f && f[2] == 0.0f && f[3] == 0.5f);
    CHECK(get32(p + 32) == VXUI_COLOR_label);
    CHECK(get32(p + 36) == 0);

    vxui_buffer_reset(b);
    vxui_set_bool(b, 1, VXUI_PROP_enabled, false);
    vxui_set_bool(b, 1, VXUI_PROP_enabled, true);
    p = vxui_buffer_data(b) + 16;
    CHECK(get64(p + 16) == 0 && get64(p + 24 + 16) == 1);

    vxui_buffer_reset(b);
    vxui_set_string_n(b, 1, VXUI_PROP_text, "a\0b", 3);
    vxui_decoder d;
    vxui_decoded r;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.as.str.len == 3 && memcmp(r.as.str.data, "a\0b", 4) == 0);
    vxui_buffer_free(b);
}

// Checks that a reset empties the buffer and keeps it usable, and that it grows past its first block.
static void test_reset_and_growth(void) {
    vxui_buffer *b = vxui_buffer_new();
    CHECK(vxui_buffer_size(b) == 16 && vxui_buffer_count(b) == 0);
    for (uint32_t i = 1; i <= 2000; i++) vxui_set_frame(b, i, i, i, 1, 1);
    CHECK(vxui_buffer_count(b) == 2000);
    CHECK(vxui_buffer_size(b) == 16 + 2000 * 48);
    vxui_decoder d;
    vxui_decoded r;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    uint32_t n = 0;
    while (vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD) {
        n++;
        CHECK(r.id == n && r.as.rect.x == n);
    }
    CHECK(n == 2000 && d.error == NULL);

    vxui_buffer_reset(b);
    CHECK(vxui_buffer_size(b) == 16 && vxui_buffer_count(b) == 0);
    CHECK(get32(vxui_buffer_data(b) + 4) == 16 && get32(vxui_buffer_data(b) + 8) == 0);
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), 16));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);

    char big[10000];
    memset(big, 'x', sizeof big - 1);
    big[sizeof big - 1] = '\0';
    vxui_set_string(b, 1, VXUI_PROP_text, big);
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.as.str.len == sizeof big - 1 && strcmp(r.as.str.data, big) == 0);
    vxui_buffer_free(b);
}

// Checks the Vex-facing reader over the same records.
static void test_reader(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_string(b, 3, VXUI_PROP_accessibilityLabel, "Save");
    vxui_insert(b, 3, 1, 2);
    vxui_set_frame(b, 3, 1, 2, 3, 4);
    vxui_set_range(b, 3, VXUI_PROP_selection, 4, 7);
    vxui_reader *r = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(r) == VXUI_DECODE_RECORD);
    vxui_record h = vxui_reader_record(r);
    CHECK(h.op == VXUI_OP_set && h.id == 3 && h.arg == VXUI_PROP_accessibilityLabel);
    CHECK(strcmp(vxui_reader_string(r), "Save") == 0 && vxui_reader_length(r) == 4);
    CHECK(vxui_reader_int(r) == 0 && vxui_reader_bytes(r) == NULL);
    CHECK(vxui_reader_next(r) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_anchor(r) == 2 && vxui_reader_record(r).arg == 1);
    CHECK(vxui_reader_next(r) == VXUI_DECODE_RECORD);
    vxui_rect rect = vxui_reader_rect(r);
    CHECK(rect.x == 1 && rect.y == 2 && rect.width == 3 && rect.height == 4);
    CHECK(vxui_reader_range(r).start == 0 && vxui_reader_range(r).end == 0);
    CHECK(vxui_reader_next(r) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_range(r).start == 4 && vxui_reader_range(r).end == 7);
    CHECK(vxui_reader_next(r) == VXUI_DECODE_END);
    CHECK(strcmp(vxui_reader_error(r), "") == 0);
    vxui_reader_free(r);

    r = vxui_reader_new(vxui_buffer_data(b), 8);
    CHECK(vxui_reader_next(r) == VXUI_DECODE_ERROR);
    CHECK(strcmp(vxui_reader_error(r), "") != 0);
    vxui_reader_free(r);
    vxui_buffer_free(b);
}

// Checks the tables generated from ops.inc.
static void test_tables(void) {
    CHECK(strcmp(vxui_op_name(VXUI_OP_insert), "insert") == 0);
    CHECK(vxui_op_name(0) == NULL && vxui_op_payload(999) == -1);
    CHECK(vxui_op_payload(VXUI_OP_frame) == VXUI_PAYLOAD_RECT);
    CHECK(strcmp(vxui_value_name(VXUI_VALUE_enum), "enum") == 0);
    CHECK(strcmp(vxui_kind_name(VXUI_KIND_textField), "textField") == 0);
    CHECK(strcmp(vxui_event_name(VXUI_EVENT_tap), "tap") == 0);
    CHECK(vxui_event_kinds(VXUI_EVENT_tap) & (1u << VXUI_KIND_button));
    const vxui_prop_info *text = vxui_prop_lookup(VXUI_PROP_text);
    CHECK(text != NULL && text->value == VXUI_VALUE_string && text->layout == 1);
    CHECK(text->kinds == ((1u << VXUI_KIND_label) | (1u << VXUI_KIND_button) | (1u << VXUI_KIND_textField) |
                          (1u << VXUI_KIND_toggle) | (1u << VXUI_KIND_stepper) | (1u << VXUI_KIND_progress) |
                          (1u << VXUI_KIND_textEditor) | (1u << VXUI_KIND_picker) |
                          (1u << VXUI_KIND_datePicker) | (1u << VXUI_KIND_menuButton)));
    CHECK(strcmp(vxui_prop_lookup(VXUI_PROP_color)->initial, "label") == 0);
    CHECK(vxui_prop_lookup(VXUI_PROP_hidden)->value == VXUI_VALUE_bool);
    CHECK(vxui_prop_lookup(VXUI_PROP_enabled)->since == 0x10000);
    CHECK(vxui_prop_lookup(VXUI_PROP_accessibilityLabel) != NULL);
    CHECK(vxui_prop_lookup(VXUI_PROP_background)->value == VXUI_VALUE_color);
    CHECK(vxui_prop_lookup(999) == NULL);
    CHECK(vxui_prop_lookup(VXUI_PROP_selection)->value == VXUI_VALUE_range);
    CHECK(vxui_prop_lookup(VXUI_PROP_selection)->since == 0x10001);
    CHECK(VXUI_ABI == 0x20002u);
    CHECK(vxui_prop_lookup(VXUI_PROP_testId)->value == VXUI_VALUE_string && vxui_prop_lookup(VXUI_PROP_testId)->since == 0x20001);
    CHECK(vxui_prop_lookup(VXUI_PROP_spans)->value == VXUI_VALUE_bytes);
    CHECK(vxui_prop_lookup(VXUI_PROP_spans)->since == 0x20000);
    CHECK(vxui_prop_lookup(VXUI_PROP_lineLimit)->kinds == (1u << VXUI_KIND_label));
    CHECK(strcmp(vxui_prop_lookup(VXUI_PROP_truncation)->initial, "tail") == 0);
    CHECK(vxui_value_fits(VXUI_VALUE_color, VXUI_VALUE_dynamicColor));
    CHECK(vxui_value_fits(VXUI_VALUE_int, VXUI_VALUE_int) && !vxui_value_fits(VXUI_VALUE_dynamicColor, VXUI_VALUE_color));
    CHECK(strcmp(vxui_case_name(VXUI_PROP_truncation, VXUI_CASE_truncation_middle), "middle") == 0);
    CHECK(strcmp(vxui_case_name(VXUI_PROP_textAlignment, 0), "leading") == 0);
    CHECK(vxui_case_name(VXUI_PROP_textAlignment, 3) == NULL && vxui_case_name(VXUI_PROP_text, 0) == NULL);
    CHECK(strcmp(vxui_command_name(VXUI_COMMAND_openUrl), "openUrl") == 0 && vxui_command_name(0) == NULL);
    CHECK(vxui_prop_value_kind(VXUI_PROP_buttonStyle) == VXUI_VALUE_enum && vxui_prop_value_kind(999) == VXUI_VALUE_none);
    CHECK(strcmp(vxui_case_name(VXUI_PROP_toggleStyle, VXUI_CASE_toggleStyle_switch), "switch") == 0);
    CHECK(vxui_event_kinds(VXUI_EVENT_valueChange) ==
          ((1u << VXUI_KIND_toggle) | (1u << VXUI_KIND_slider) | (1u << VXUI_KIND_stepper) |
           (1u << VXUI_KIND_picker) | (1u << VXUI_KIND_datePicker)));
    CHECK(vxui_event_kinds(VXUI_EVENT_link) == (1u << VXUI_KIND_label));
    CHECK(VXUI_COLOR_onAccent == 14 && VXUI_SPAN_link == 512);
    CHECK(vxui_event_kinds(VXUI_EVENT_keyboard) == 0 && vxui_event_name(VXUI_EVENT_keyboard) != NULL);
    CHECK(vxui_event_kinds(VXUI_EVENT_submit) == (1u << VXUI_KIND_textField));
    CHECK(vxui_event_kinds(VXUI_EVENT_focus) == ((1u << VXUI_KIND_textField) | (1u << VXUI_KIND_textEditor)));
    CHECK(vxui_prop_lookup(VXUI_PROP_secure)->kinds == (1u << VXUI_KIND_textField));
    CHECK(vxui_prop_lookup(VXUI_PROP_fieldStyle)->layout == 1 && vxui_prop_lookup(VXUI_PROP_keyboardType)->layout == 0);
    CHECK(strcmp(vxui_case_name(VXUI_PROP_capitalization, VXUI_CASE_capitalization_none), "none") == 0);
    CHECK(strcmp(vxui_prop_lookup(VXUI_PROP_capitalization)->initial, "sentences") == 0);
    CHECK(strcmp(vxui_command_name(VXUI_COMMAND_blur), "blur") == 0);
}

// Checks gradients through the writer, decoder and reader, and that a
// malformed one is refused.
static void test_gradient(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_color red = {1, 0, 0, 1, 0}, blue = {0, 0, 1, 1, 0}, label = {0, 0, 0, 0.5f, VXUI_COLOR_label};
    vxui_set_gradient(b, 4, VXUI_PROP_background, 1, 2, 0.5f, 0.25f, 0, 40);
    vxui_gradient_stop(b, 0, 0, red, red);
    vxui_gradient_stop(b, 1, 1, label, blue);
    CHECK(vxui_value_fits(VXUI_VALUE_color, VXUI_VALUE_gradient) && !vxui_value_fits(VXUI_VALUE_gradient, VXUI_VALUE_color));
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    vxui_decoded r;
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_gradient && r.size == 16 + 24 + 96 && r.as.gradient.kind == 1 && r.as.gradient.count == 2);
    CHECK(r.as.gradient.geometry[0] == 0.5f && r.as.gradient.geometry[1] == 0.25f && r.as.gradient.geometry[3] == 40);
    float at;
    vxui_color light, dark;
    vxui_gradient_stop_at(&r.as.gradient, 1, &at, &light, &dark);
    CHECK(at == 1 && light.semantic == VXUI_COLOR_label && light.a == 0.5f && dark.b == 1);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);

    vxui_reader *x = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_gradient_kind(x) == 1 && vxui_reader_gradient_count(x) == 2);
    CHECK(vxui_reader_gradient_geometry(x, 3) == 40 && vxui_reader_gradient_geometry(x, 4) == 0);
    CHECK(vxui_reader_gradient_location(x, 1) == 1 && vxui_reader_gradient_color(x, 0).r == 1);
    CHECK(vxui_reader_gradient_dark_color(x, 1).b == 1 && vxui_reader_gradient_color(x, 2).a == 0);
    vxui_reader_free(x);

    // A stop count that disagrees with the payload's size is refused.
    uint8_t *data = (uint8_t *)vxui_buffer_data(b);
    uint32_t three = 3;
    memcpy(data + sizeof(vxui_buffer_header) + 16 + 4, &three, 4);
    CHECK(vxui_decoder_init(&d, data, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    vxui_buffer_free(b);
}

// Checks dynamic colours and commands through the writer, decoder and reader.
static void test_dynamic_color_and_command(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_color light = {1, 0.5f, 0, 1, 0}, dark = {0, 0, 0, 0.5f, VXUI_COLOR_label};
    vxui_set_dynamic_color(b, 1, VXUI_PROP_background, light, dark);
    vxui_command_string(b, 0, VXUI_COMMAND_openUrl, "https://example.com");
    vxui_command_none(b, 5, VXUI_COMMAND_focus);
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    vxui_decoded r;
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_set && r.value == VXUI_VALUE_dynamicColor && r.size == 56);
    CHECK(r.as.dynamic.light.g == 0.5f && r.as.dynamic.dark.a == 0.5f && r.as.dynamic.dark.semantic == VXUI_COLOR_label);
    CHECK(r.as.color.r == 1);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_command && r.id == 0 && r.arg == VXUI_COMMAND_openUrl);
    CHECK(strcmp(r.as.str.data, "https://example.com") == 0);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_command && r.id == 5 && r.arg == VXUI_COMMAND_focus && r.value == VXUI_VALUE_none);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);

    vxui_reader *x = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_color(x).r == 1 && vxui_reader_dark_color(x).semantic == VXUI_COLOR_label);
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_dark_color(x).semantic == 0);
    vxui_reader_free(x);
    vxui_buffer_free(b);
}

// Checks vectors through the writer, decoder and reader.
static void test_vector(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_vector(b, 3, VXUI_PROP_shadowOffset, -1.5, 4);
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    vxui_decoded r;
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_set && r.value == VXUI_VALUE_vector && r.size == 32);
    CHECK(r.as.vector.x == -1.5 && r.as.vector.y == 4);
    CHECK(vxui_prop_lookup(VXUI_PROP_shadowOffset)->value == VXUI_VALUE_vector);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);
    vxui_reader *x = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_vector(x).y == 4 && vxui_reader_range(x).start == 0);
    vxui_reader_free(x);
    vxui_buffer_free(b);
}

// Checks insets and a command with a vector and flags through the writer,
// decoder and reader.
static void test_insets_and_scroll_command(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_insets(b, 3, VXUI_PROP_contentInset, 47, 0, 336, 8);
    vxui_command_vector(b, 3, VXUI_COMMAND_scrollTo, 0, 640.5, VXUI_SCROLL_ANIMATED);
    vxui_command_vector(b, 3, VXUI_COMMAND_scrollToItem, 0, 12, VXUI_SCROLL_ANIMATED | VXUI_SCROLL_BOTTOM);
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    vxui_decoded r;
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_set && r.value == VXUI_VALUE_insets && r.size == 48);
    CHECK(r.as.insets.top == 47 && r.as.insets.leading == 0 && r.as.insets.bottom == 336 && r.as.insets.trailing == 8);
    CHECK(vxui_prop_lookup(VXUI_PROP_contentInset)->value == VXUI_VALUE_insets);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_command && r.arg == VXUI_COMMAND_scrollTo && r.flags == 1);
    CHECK(r.value == VXUI_VALUE_vector && r.as.vector.y == 640.5);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.arg == VXUI_COMMAND_scrollToItem && r.flags == (VXUI_SCROLL_ANIMATED | VXUI_SCROLL_BOTTOM) && r.as.vector.y == 12);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);
    CHECK(strcmp(vxui_command_name(VXUI_COMMAND_scrollTo), "scrollTo") == 0);
    CHECK(strcmp(vxui_case_name(VXUI_PROP_keyboardDismiss, VXUI_CASE_keyboardDismiss_interactive), "interactive") == 0);
    vxui_reader *x = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_insets(x).bottom == 336 && vxui_reader_vector(x).x == 0);
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_vector(x).y == 640.5 && vxui_reader_insets(x).top == 0);
    vxui_reader_free(x);

    // A truncated insets payload is malformed.
    vxui_buffer_reset(b);
    vxui_set_vector(b, 3, VXUI_PROP_contentSize, 1, 2);
    uint8_t *raw = (uint8_t *)vxui_buffer_data(b);
    raw[sizeof(vxui_buffer_header) + 2] = VXUI_VALUE_insets;
    CHECK(vxui_decoder_init(&d, raw, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    vxui_buffer_free(b);
}

// Checks strings through the writer, decoder and reader, and that a count
// that differs from the strings is malformed.
static void test_strings(void) {
    vxui_buffer *b = vxui_buffer_new();
    static const uint8_t opts[] = "Newest\0Oldest\0\0";
    vxui_set_strings(b, 3, VXUI_PROP_options, opts, sizeof opts - 1);
    vxui_set_strings(b, 3, VXUI_PROP_options, NULL, 0);
    vxui_decoder d;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    vxui_decoded r;
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_strings && r.as.strings.count == 3 && r.as.strings.len == 15);
    CHECK(strcmp(r.as.strings.data, "Newest") == 0);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD && r.as.strings.count == 0);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);
    CHECK(vxui_prop_lookup(VXUI_PROP_options)->value == VXUI_VALUE_strings);
    CHECK(strcmp(vxui_value_name(VXUI_VALUE_strings), "strings") == 0);
    vxui_reader *x = vxui_reader_new(vxui_buffer_data(b), vxui_buffer_size(b));
    CHECK(vxui_reader_next(x) == VXUI_DECODE_RECORD);
    CHECK(vxui_reader_strings_count(x) == 3);
    CHECK(strcmp(vxui_reader_strings_at(x, 1), "Oldest") == 0 && strcmp(vxui_reader_strings_at(x, 2), "") == 0);
    CHECK(strcmp(vxui_reader_strings_at(x, 3), "") == 0);
    vxui_reader_free(x);

    // A count of 2 for three strings is malformed.
    vxui_buffer_reset(b);
    vxui_set_strings(b, 3, VXUI_PROP_options, opts, sizeof opts - 1);
    uint8_t *raw = (uint8_t *)vxui_buffer_data(b);
    raw[sizeof(vxui_buffer_header) + sizeof(vxui_record)] = 2;
    CHECK(vxui_decoder_init(&d, raw, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    vxui_buffer_free(b);
}

// Appends a menu entry to [m] at [*n].
static void entry(uint8_t *m, size_t *n, uint8_t kind, uint8_t flags, uint16_t children, const char *title,
                  const char *icon) {
    m[(*n)++] = kind;
    m[(*n)++] = flags;
    memcpy(m + *n, &children, 2);
    *n += 2;
    memcpy(m + *n, title, strlen(title) + 1);
    *n += strlen(title) + 1;
    memcpy(m + *n, icon, strlen(icon) + 1);
    *n += strlen(icon) + 1;
}

// Checks that menus are read entry by entry, and that malformed ones are found.
static void test_menus(void) {
    uint8_t m[256];
    size_t n = 4;
    uint32_t count = 5;
    memcpy(m, &count, 4);
    entry(m, &n, VXUI_MENU_item, VXUI_MENU_FLAG_checked, 0, "Pin", "pin");
    entry(m, &n, VXUI_MENU_section, 0, 1, "", "");
    entry(m, &n, VXUI_MENU_item, VXUI_MENU_FLAG_destructive, 0, "Delete", "trash");
    entry(m, &n, VXUI_MENU_submenu, 0, 1, "Move to", "");
    entry(m, &n, VXUI_MENU_item, VXUI_MENU_FLAG_disabled, 0, "Inbox", "");
    CHECK(vxui_menu_count(m, (int64_t)n) == 5);
    vxui_menu_entry e = vxui_menu_get(m, (int64_t)n, 2);
    CHECK(e.kind == VXUI_MENU_item && e.flags == VXUI_MENU_FLAG_destructive && strcmp(e.title, "Delete") == 0);
    CHECK(strcmp(e.icon, "trash") == 0);
    e = vxui_menu_get(m, (int64_t)n, 3);
    CHECK(e.kind == VXUI_MENU_submenu && e.children == 1 && strcmp(e.title, "Move to") == 0);
    CHECK(strcmp(vxui_menu_get(m, (int64_t)n, 9).title, "") == 0);
    CHECK(vxui_menu_count(NULL, 0) == 0);
    // Truncated, owing an entry, or with an unknown flag.
    CHECK(vxui_menu_count(m, (int64_t)n - 1) == -1);
    count = 4;
    memcpy(m, &count, 4);
    CHECK(vxui_menu_count(m, (int64_t)n) == -1);
    count = 5;
    memcpy(m, &count, 4);
    m[5] = 0x80;
    CHECK(vxui_menu_count(m, (int64_t)n) == -1);
}

// Checks that spans written are read back, and that malformed ones are found.
static void test_spans(void) {
    vxui_spans *s = vxui_spans_new();
    CHECK(vxui_spans_size(s) == 4 && vxui_spans_count(vxui_spans_data(s), 4, 0) == 0);
    vxui_span plain = {.start = 0, .end = 3};
    vxui_span bold = {.start = 3, .end = 8, .set = VXUI_SPAN_size | VXUI_SPAN_weight | VXUI_SPAN_italic, .weight = 700, .size = 20.5};
    vxui_span link = {.start = 8, .end = 12, .set = VXUI_SPAN_family | VXUI_SPAN_color | VXUI_SPAN_darkColor | VXUI_SPAN_link | VXUI_SPAN_underline};
    link.color = (vxui_color){1, 0, 0, 1, 0};
    link.dark_color = (vxui_color){0, 0, 0, 1, VXUI_COLOR_accent};
    vxui_spans_add(s, plain, NULL);
    vxui_spans_add(s, bold, NULL);
    vxui_spans_add(s, link, "Inter");
    const uint8_t *p = vxui_spans_data(s);
    int64_t n = vxui_spans_size(s);
    CHECK(n == 4 + 12 + (12 + 8 + 4) + (12 + 12 + 20 + 20));
    CHECK(vxui_spans_count(p, n, 12) == 3);
    CHECK(vxui_spans_count(p, n, 11) == -1);
    CHECK(vxui_spans_count(p, n, -1) == 3);
    CHECK(vxui_spans_count(p, n - 1, -1) == -1);
    vxui_span a = vxui_spans_get(p, n, 0);
    CHECK(a.start == 0 && a.end == 3 && a.set == 0);
    vxui_span b = vxui_spans_get(p, n, 1);
    CHECK(b.set == (VXUI_SPAN_size | VXUI_SPAN_weight | VXUI_SPAN_italic) && b.size == 20.5 && b.weight == 700);
    vxui_span c = vxui_spans_get(p, n, 2);
    CHECK(c.color.r == 1 && c.dark_color.semantic == VXUI_COLOR_accent && (c.set & VXUI_SPAN_link));
    CHECK(strcmp(vxui_spans_family(p, n, 2), "Inter") == 0 && vxui_spans_family(p, n, 1) == NULL);
    CHECK(vxui_spans_get(p, n, 3).set == 0 && vxui_spans_family(p, n, -1) == NULL);

    // A family bit without a family, or a dark colour without a colour, is dropped.
    vxui_spans_reset(s);
    vxui_span odd = {.start = 0, .end = 1, .set = VXUI_SPAN_family | VXUI_SPAN_darkColor};
    vxui_spans_add(s, odd, NULL);
    CHECK(vxui_spans_get(vxui_spans_data(s), vxui_spans_size(s), 0).set == 0);

    // Out of order and unknown bits.
    uint8_t bad[28] = {2, 0, 0, 0, 4, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0};
    CHECK(vxui_spans_count(bad, sizeof bad, -1) == -1);
    uint8_t unknown[16] = {1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0x80};
    CHECK(vxui_spans_count(unknown, sizeof unknown, -1) == -1);
    CHECK(vxui_spans_count(NULL, 0, -1) == -1);
    vxui_spans_free(s);
}

// Writes a nested platform value and reads it back value by value.
static void test_platform_values(void) {
    vxui_pvalue *w = vxui_pvalue_new();
    vxui_pvalue_record(w, 3);
    vxui_pvalue_key(w, "target");
    vxui_pvalue_list(w, 2);
    vxui_pvalue_float(w, 25.2048);
    vxui_pvalue_float(w, 55.2708);
    vxui_pvalue_key(w, "zoom");
    vxui_pvalue_int(w, 15);
    vxui_pvalue_key(w, "flat");
    vxui_pvalue_bool(w, true);
    const uint8_t *p = vxui_pvalue_data(w);
    size_t n = (size_t)vxui_pvalue_size(w);
    CHECK(vxui_pvalue_valid(p, n));
    CHECK(!vxui_pvalue_valid(p, n - 1));

    vxui_pvalue_reader *r = vxui_pvalue_reader_new(p, (int64_t)n);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_record && vxui_pvalue_get_count(r) == 3);
    CHECK(strcmp(vxui_pvalue_next_key(r), "target") == 0);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_list && vxui_pvalue_get_count(r) == 2);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_float && vxui_pvalue_get_float(r) == 25.2048);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_float && vxui_pvalue_get_float(r) == 55.2708);
    CHECK(strcmp(vxui_pvalue_next_key(r), "zoom") == 0);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_int && vxui_pvalue_get_int(r) == 15);
    CHECK(strcmp(vxui_pvalue_next_key(r), "flat") == 0);
    CHECK(vxui_pvalue_next(r) == VXUI_VALUE_bool && vxui_pvalue_get_bool(r));
    CHECK(vxui_pvalue_next(r) == -1);
    vxui_pvalue_reader_free(r);

    vxui_pvalue_reset(w);
    vxui_pvalue_string(w, "\xff");
    CHECK(!vxui_pvalue_valid(vxui_pvalue_data(w), (size_t)vxui_pvalue_size(w)));
    vxui_pvalue_free(w);
}

// Writes the records of a platform view and checks how each carries its value.
static void test_platform_records(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_pvalue *w = vxui_pvalue_new();
    vxui_pvalue_bool(w, true);
    vxui_platform_set(b, 2, 7, true, w);
    vxui_pvalue_reset(w);
    vxui_pvalue_string(w, "hybrid");
    vxui_platform_set(b, 2, 8, false, w);
    vxui_pvalue_reset(w);
    vxui_pvalue_none(w);
    vxui_platform_set(b, 2, 8, false, w);
    vxui_pvalue_reset(w);
    vxui_pvalue_list(w, 1);
    vxui_pvalue_int(w, 4);
    vxui_platform_set(b, 2, 9, false, w);
    vxui_pvalue_reset(w);
    vxui_pvalue_float(w, 1.5);
    vxui_platform_set_item(b, 2, 10, "a-much-longer-key", w);
    vxui_platform_event(b, 2, 11, true);

    vxui_decoder d;
    vxui_decoded r;
    CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_set && r.flags == (VXUI_SET_NAMED | VXUI_SET_CREATION) && r.value == VXUI_VALUE_bool && r.as.b);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.flags == VXUI_SET_NAMED && r.arg == 8 && strcmp(r.as.str.data, "hybrid") == 0);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.flags == VXUI_SET_NAMED && r.value == VXUI_VALUE_none);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.value == VXUI_VALUE_list && r.as.bytes.len == 14 && r.as.bytes.data[0] == VXUI_VALUE_list);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_setItem && r.value == VXUI_VALUE_float && r.as.f == 1.5);
    CHECK(strcmp(r.key, "a-much-longer-key") == 0);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.op == VXUI_OP_event && r.flags == (VXUI_EVENT_ON | VXUI_EVENT_NAMED) && r.arg == 11);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);

    // A plain set may not carry none or the creation flag.
    vxui_buffer_reset(b);
    vxui_set_int(b, 2, 7, 1);
    uint8_t *raw = (uint8_t *)vxui_buffer_data(b);
    raw[sizeof(vxui_buffer_header) + 3] = VXUI_SET_CREATION;
    CHECK(vxui_decoder_init(&d, raw, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    vxui_pvalue_free(w);
    vxui_buffer_free(b);
}

int main(void) {
    RUN(test_every_op_round_trips);
    RUN(test_alignment);
    RUN(test_string_and_color_bytes);
    RUN(test_reset_and_growth);
    RUN(test_reader);
    RUN(test_tables);
    RUN(test_dynamic_color_and_command);
    RUN(test_gradient);
    RUN(test_vector);
    RUN(test_insets_and_scroll_command);
    RUN(test_spans);
    RUN(test_strings);
    RUN(test_menus);
    RUN(test_platform_values);
    RUN(test_platform_records);
    return finish();
}
