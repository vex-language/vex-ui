// Tests that the decoder rejects malformed buffers and skips unknown records.
#include "../vxui.h"
#include "check.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static void put32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, 4);
}

// Returns the status the decoder ends with on the [len] bytes at [buf]: END
// when every record decodes, otherwise ERROR. The bytes are copied to a block
// of exactly [len] so any read past the end is caught by the address sanitizer.
static vxui_decode_status decode_all(const uint8_t *buf, size_t len) {
    uint8_t *copy = malloc(len == 0 ? 1 : len);
    if (len > 0) memcpy(copy, buf, len);
    vxui_decoder d;
    vxui_decode_status s = VXUI_DECODE_ERROR;
    if (vxui_decoder_init(&d, copy, len)) {
        vxui_decoded r;
        do {
            s = vxui_decode_next(&d, &r);
        } while (s == VXUI_DECODE_RECORD || s == VXUI_DECODE_UNKNOWN);
    }
    free(copy);
    return s;
}

// Returns a buffer holding a sample of every op; the caller frees it.
static vxui_buffer *sample(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_create(b, 1, VXUI_KIND_label);
    vxui_create_platform(b, 2, "maps.view");
    vxui_set_string(b, 1, VXUI_PROP_text, "Buy milk");
    vxui_set_color(b, 1, VXUI_PROP_color, (vxui_color){1, 0, 0, 1, 0});
    vxui_set_bool(b, 1, VXUI_PROP_hidden, false);
    uint8_t raw[3] = {1, 2, 3};
    vxui_set_bytes(b, 2, 9, raw, 3);
    vxui_insert(b, 1, 0, 0);
    vxui_move(b, 2, 0, 1);
    vxui_set_frame(b, 1, 0, 0, 10, 10);
    vxui_set_event(b, 1, VXUI_EVENT_tap, true);
    vxui_intern(b, 1, "zoom");
    vxui_destroy(b, 2);
    return b;
}

// Copies the buffer [b] into a new block the caller frees.
static uint8_t *copy_of(const vxui_buffer *b) {
    size_t n = (size_t)vxui_buffer_size(b);
    uint8_t *p = malloc(n);
    memcpy(p, vxui_buffer_data(b), n);
    return p;
}

// Checks that every proper prefix of a valid buffer is rejected.
static void test_truncated(void) {
    vxui_buffer *b = sample();
    size_t n = (size_t)vxui_buffer_size(b);
    CHECK(decode_all(vxui_buffer_data(b), n) == VXUI_DECODE_END);
    for (size_t len = 0; len < n; len++) {
        CHECK(decode_all(vxui_buffer_data(b), len) == VXUI_DECODE_ERROR);
    }
    // A prefix whose header is rewritten to match its length still ends in the middle of a record.
    uint8_t *p = copy_of(b);
    for (size_t len = 24; len < n; len += 8) {
        put32(p + 4, (uint32_t)len);
        CHECK(decode_all(p, len) == VXUI_DECODE_ERROR);
    }
    free(p);
    vxui_buffer_free(b);
}

// Checks the buffer header rules.
static void test_bad_header(void) {
    vxui_buffer *b = sample();
    size_t n = (size_t)vxui_buffer_size(b);
    uint8_t *p = copy_of(b);
    vxui_decoder d;
    CHECK(!vxui_decoder_init(&d, NULL, 0));

    put32(p, (uint32_t)(VXUI_ABI_MAJOR + 1) << 16);
    CHECK(!vxui_decoder_init(&d, p, n) && strstr(d.error, "major") != NULL);
    put32(p, VXUI_ABI + 1); // a newer minor still decodes
    CHECK(vxui_decoder_init(&d, p, n));
    put32(p, VXUI_ABI);

    put32(p + 4, (uint32_t)n + 8);
    CHECK(decode_all(p, n) == VXUI_DECODE_ERROR);
    put32(p + 4, (uint32_t)n);

    put32(p + 8, vxui_buffer_count(b) + 1);
    CHECK(decode_all(p, n) == VXUI_DECODE_ERROR);
    put32(p + 8, vxui_buffer_count(b) - 1);
    CHECK(decode_all(p, n) == VXUI_DECODE_ERROR);
    put32(p + 8, (uint32_t)vxui_buffer_count(b));

    put32(p + 12, 1);
    CHECK(decode_all(p, n) == VXUI_DECODE_ERROR);
    put32(p + 12, 0);
    CHECK(decode_all(p, n) == VXUI_DECODE_END);
    free(p);
    vxui_buffer_free(b);
}

// Writes one record with [write], applies [garble] to its bytes (the record
// starts at offset 16) and returns what decoding gives.
static vxui_decode_status garbled(void (*write)(vxui_buffer *), void (*garble)(uint8_t *)) {
    vxui_buffer *b = vxui_buffer_new();
    write(b);
    uint8_t *p = copy_of(b);
    garble(p + 16);
    vxui_decode_status s = decode_all(p, (size_t)vxui_buffer_size(b));
    free(p);
    vxui_buffer_free(b);
    return s;
}

static void w_string(vxui_buffer *b) { vxui_set_string(b, 1, VXUI_PROP_text, "abc"); }
static void w_short(vxui_buffer *b) { vxui_set_string(b, 1, VXUI_PROP_text, "ab"); }
static void w_four(vxui_buffer *b) { vxui_set_string(b, 1, VXUI_PROP_text, "abcd"); }
static void w_bool(vxui_buffer *b) { vxui_set_bool(b, 1, VXUI_PROP_hidden, true); }
static void w_color(vxui_buffer *b) { vxui_set_color(b, 1, VXUI_PROP_color, (vxui_color){0, 0, 0, 1, 1}); }
static void w_enum(vxui_buffer *b) { vxui_set_enum(b, 1, 10, 2); }
static void w_insert(vxui_buffer *b) { vxui_insert(b, 2, 1, 3); }
static void w_frame(vxui_buffer *b) { vxui_set_frame(b, 1, 0, 0, 1, 1); }
static void w_create(vxui_buffer *b) { vxui_create(b, 1, VXUI_KIND_button); }
static void w_event(vxui_buffer *b) { vxui_set_event(b, 1, VXUI_EVENT_tap, true); }
static void w_intern(vxui_buffer *b) { vxui_intern(b, 4, "zoom"); }
static void w_bytes(vxui_buffer *b) {
    uint8_t raw[2] = {9, 9};
    vxui_set_bytes(b, 1, 9, raw, 2);
}

static void g_nothing(uint8_t *r) { (void)r; }
static void g_size_odd(uint8_t *r) { put32(r + 4, 20); }
static void g_size_small(uint8_t *r) { put32(r + 4, 8); }
static void g_size_huge(uint8_t *r) { put32(r + 4, 0xfffffff8u); }
static void g_count_long(uint8_t *r) { put32(r + 16, 100); }
static void g_count_short(uint8_t *r) { put32(r + 16, 1); }
static void g_nul(uint8_t *r) { r[23] = 'x'; }
static void g_padding(uint8_t *r) { r[23] = 1; }
static void g_utf8(uint8_t *r) { r[21] = 0xff; }
static void g_overlong(uint8_t *r) { r[20] = 0xc0, r[21] = 0x81; }
static void g_surrogate(uint8_t *r) { r[20] = 0xed, r[21] = 0xa0, r[22] = 0x80; }
static void g_bool_two(uint8_t *r) { r[16] = 2; }
static void g_color_padding(uint8_t *r) { r[39] = 1; }
static void g_enum_padding(uint8_t *r) { r[20] = 1; }
static void g_anchor_padding(uint8_t *r) { r[23] = 1; }
static void g_anchor_self(uint8_t *r) { put32(r + 16, 2); }
static void g_parent_self(uint8_t *r) { put32(r + 12, 2); }
static void g_anchor_index_zero(uint8_t *r) { put32(r + 16, 0x01000000u); }
static void g_id_index_zero(uint8_t *r) { put32(r + 8, 0x05000000u); }
static void g_id_zero(uint8_t *r) { put32(r + 8, 0); }
static void g_nan(uint8_t *r) {
    double v = NAN;
    memcpy(r + 16, &v, 8);
}
static void g_inf(uint8_t *r) {
    double v = INFINITY;
    memcpy(r + 40, &v, 8);
}
static void g_flags(uint8_t *r) { r[3] = 2; }
static void g_flag_on_set(uint8_t *r) { r[3] = 1; }
static void g_value_on_none(uint8_t *r) { r[2] = VXUI_VALUE_int; }
static void g_create_int(uint8_t *r) { r[2] = VXUI_VALUE_int; }
static void g_set_none(uint8_t *r) { r[2] = VXUI_VALUE_none; }
static void g_intern_id(uint8_t *r) { put32(r + 8, 1); }
static void g_intern_zero(uint8_t *r) { put32(r + 12, 0); }
static void g_string_as_bytes(uint8_t *r) { r[2] = VXUI_VALUE_bytes; }
static void g_unknown_op(uint8_t *r) { r[0] = 200; }
static void g_unknown_value(uint8_t *r) { r[2] = 99; }

// Checks garbled records one rule at a time.
static void test_garbled_records(void) {
    CHECK(garbled(w_string, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_string, g_size_odd) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_size_small) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_size_huge) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_count_long) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_count_short) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_nul) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_short, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_short, g_padding) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_utf8) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_overlong) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_surrogate) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_id_index_zero) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_flag_on_set) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_set_none) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_string, g_unknown_value) == VXUI_DECODE_END);
    CHECK(garbled(w_string, g_unknown_op) == VXUI_DECODE_END);
    CHECK(garbled(w_string, g_id_zero) == VXUI_DECODE_END); // properties of the root view are allowed
    CHECK(garbled(w_bytes, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_four, g_string_as_bytes) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_bool, g_bool_two) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_color, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_color, g_color_padding) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_enum, g_enum_padding) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_insert, g_anchor_padding) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_anchor_self) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_parent_self) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_anchor_index_zero) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_id_zero) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_insert, g_value_on_none) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_frame, g_nan) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_frame, g_inf) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_frame, g_id_zero) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_create, g_create_int) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_create, g_id_zero) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_event, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_event, g_flags) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_event, g_value_on_none) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_intern, g_nothing) == VXUI_DECODE_END);
    CHECK(garbled(w_intern, g_intern_id) == VXUI_DECODE_ERROR);
    CHECK(garbled(w_intern, g_intern_zero) == VXUI_DECODE_ERROR);
}

// Checks that an unknown record is reported, skipped by its size, and the next one still decodes.
static void test_unknown_skipped(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_string(b, 1, VXUI_PROP_text, "first");
    vxui_set_int(b, 1, 7, 5);
    uint8_t *p = copy_of(b);
    p[16] = 200;
    vxui_decoder d;
    vxui_decoded r;
    CHECK(vxui_decoder_init(&d, p, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_UNKNOWN);
    CHECK(r.op == 200 && r.size == 32 && r.id == 1);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_RECORD);
    CHECK(r.as.i == 5);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_END);
    free(p);
    vxui_buffer_free(b);
}

// Checks that an error is sticky.
static void test_error_sticks(void) {
    vxui_buffer *b = vxui_buffer_new();
    vxui_set_bool(b, 1, VXUI_PROP_hidden, true);
    vxui_set_bool(b, 1, VXUI_PROP_hidden, false);
    uint8_t *p = copy_of(b);
    p[16 + 16] = 7;
    vxui_decoder d;
    vxui_decoded r;
    CHECK(vxui_decoder_init(&d, p, (size_t)vxui_buffer_size(b)));
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    CHECK(d.error != NULL);
    CHECK(vxui_decode_next(&d, &r) == VXUI_DECODE_ERROR);
    free(p);
    vxui_buffer_free(b);
}

int main(void) {
    RUN(test_truncated);
    RUN(test_bad_header);
    RUN(test_garbled_records);
    RUN(test_unknown_skipped);
    RUN(test_error_sticks);
    return finish();
}
