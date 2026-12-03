// Fuzz-style tests of the encoding with a fixed seed: random op sequences
// must decode to what was written, and random damage to a buffer must never
// make the decoder read out of bounds or return an invalid record.
#include "../vxui.h"
#include "check.h"

#include <stdlib.h>
#include <string.h>

static uint64_t state = 0x5eed2026u;

static uint32_t next(void) {
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return (uint32_t)(state >> 16);
}

static uint32_t below(uint32_t n) {
    return next() % n;
}

static uint32_t random_id(void) {
    return (below(256) << 24) | (1 + below(1000));
}

// One record as written, kept to compare with what is decoded.
typedef struct {
    uint16_t op;
    uint8_t value;
    uint8_t flags;
    uint32_t id, arg;
    int64_t i;
    double f[4];
    vxui_color color;
    uint32_t e;
    char text[80];
    uint32_t len;
} expected;

// Fills [s] with random UTF-8 of one- to four-byte characters, NULs included, and returns its length.
static uint32_t random_utf8(char *s, uint32_t cap) {
    static const char *pieces[] = {"a", "Z", "\0", " ", "\xc3\xa9", "\xe2\x82\xac", "\xf0\x9f\x98\x80", "\xd7\x90"};
    uint32_t n = 0;
    uint32_t want = below(cap - 5);
    while (n < want) {
        const char *p = pieces[below(8)];
        size_t len = p[0] == '\0' ? 1 : strlen(p);
        memcpy(s + n, p, len);
        n += (uint32_t)len;
    }
    s[n] = '\0';
    return n;
}

static void write_random(vxui_buffer *b, expected *x) {
    memset(x, 0, sizeof *x);
    x->id = random_id();
    switch (below(13)) {
    case 0:
        x->op = VXUI_OP_create;
        x->arg = 1 + below(6);
        vxui_create(b, x->id, (uint16_t)x->arg);
        break;
    case 1:
        x->op = VXUI_OP_create;
        x->arg = VXUI_KIND_platform;
        x->value = VXUI_VALUE_string;
        x->len = random_utf8(x->text, sizeof x->text);
        if (memchr(x->text, '\0', x->len) != NULL) x->len = (uint32_t)strlen(x->text);
        vxui_create_platform(b, x->id, x->text);
        break;
    case 2:
        x->op = VXUI_OP_destroy;
        vxui_destroy(b, x->id);
        break;
    case 3:
    case 4:
        x->op = below(2) ? VXUI_OP_insert : VXUI_OP_move;
        x->arg = below(4) == 0 ? 0 : x->id + 1;
        x->e = below(3) == 0 ? 0 : x->id + 2;
        if (x->op == VXUI_OP_insert) vxui_insert(b, x->id, x->arg, x->e);
        else vxui_move(b, x->id, x->arg, x->e);
        break;
    case 5:
        x->op = VXUI_OP_set;
        x->value = VXUI_VALUE_int;
        x->arg = below(65536);
        x->i = (int64_t)(((uint64_t)next() << 32) | next());
        vxui_set_int(b, x->id, (uint16_t)x->arg, x->i);
        break;
    case 6:
        x->op = VXUI_OP_set;
        x->value = VXUI_VALUE_float;
        x->arg = below(65536);
        x->f[0] = (double)(int32_t)next() / 7.0;
        vxui_set_float(b, x->id, (uint16_t)x->arg, x->f[0]);
        break;
    case 7:
        x->op = VXUI_OP_set;
        x->value = VXUI_VALUE_bool;
        x->arg = VXUI_PROP_hidden;
        x->i = below(2);
        vxui_set_bool(b, x->id, (uint16_t)x->arg, x->i == 1);
        break;
    case 8:
        x->op = VXUI_OP_set;
        x->value = VXUI_VALUE_string;
        x->arg = VXUI_PROP_text;
        x->len = random_utf8(x->text, sizeof x->text);
        vxui_set_string_n(b, x->id, (uint16_t)x->arg, x->text, x->len);
        break;
    case 9:
        x->op = VXUI_OP_set;
        x->value = VXUI_VALUE_color;
        x->arg = VXUI_PROP_background;
        x->color = (vxui_color){(float)below(1000) / 999.0f, (float)below(3), -0.5f, 1, below(5)};
        vxui_set_color(b, x->id, (uint16_t)x->arg, x->color);
        break;
    case 10:
        x->op = VXUI_OP_set;
        if (below(2)) {
            x->value = VXUI_VALUE_bytes;
            x->len = below(sizeof x->text);
            for (uint32_t k = 0; k < x->len; k++) x->text[k] = (char)next();
            vxui_set_bytes(b, x->id, 9, (const uint8_t *)x->text, x->len);
        } else {
            x->value = VXUI_VALUE_enum;
            x->e = next();
            vxui_set_enum(b, x->id, 10, x->e);
        }
        x->arg = x->value == VXUI_VALUE_bytes ? 9 : 10;
        break;
    case 11:
        x->op = VXUI_OP_frame;
        for (int k = 0; k < 4; k++) x->f[k] = (double)below(100000) / 4.0;
        vxui_set_frame(b, x->id, x->f[0], x->f[1], x->f[2], x->f[3]);
        break;
    default:
        if (below(2)) {
            x->op = VXUI_OP_event;
            x->arg = 1 + below(8);
            x->flags = below(2) ? VXUI_EVENT_ON : 0;
            vxui_set_event(b, x->id, (uint16_t)x->arg, x->flags != 0);
        } else {
            x->op = VXUI_OP_intern;
            x->id = 0;
            x->arg = 1 + below(100);
            x->value = VXUI_VALUE_string;
            x->len = random_utf8(x->text, sizeof x->text);
            x->len = (uint32_t)strlen(x->text);
            vxui_intern(b, x->arg, x->text);
        }
        break;
    }
}

static bool matches(const expected *x, const vxui_decoded *r) {
    if (r->op != x->op || r->value != x->value || r->flags != x->flags || r->id != x->id || r->arg != x->arg) {
        return false;
    }
    switch (r->op) {
    case VXUI_OP_insert:
    case VXUI_OP_move:
        return r->as.anchor == x->e;
    case VXUI_OP_frame:
        return r->as.rect.x == x->f[0] && r->as.rect.y == x->f[1] && r->as.rect.width == x->f[2] &&
               r->as.rect.height == x->f[3];
    default:
        break;
    }
    switch (r->value) {
    case VXUI_VALUE_int: return r->as.i == x->i;
    case VXUI_VALUE_float: return r->as.f == x->f[0];
    case VXUI_VALUE_bool: return r->as.b == (x->i == 1);
    case VXUI_VALUE_enum: return r->as.e == x->e;
    case VXUI_VALUE_color: return memcmp(&r->as.color, &x->color, sizeof x->color) == 0;
    case VXUI_VALUE_string:
        return r->as.str.len == x->len && memcmp(r->as.str.data, x->text, x->len) == 0 &&
               r->as.str.data[x->len] == '\0';
    case VXUI_VALUE_bytes: return r->as.bytes.len == x->len && memcmp(r->as.bytes.data, x->text, x->len) == 0;
    default: return true;
    }
}

// Writes random sequences, decodes them and compares record by record.
static void test_random_sequences_round_trip(void) {
    vxui_buffer *b = vxui_buffer_new();
    static expected xs[300];
    int bad = 0;
    for (int round = 0; round < 1000; round++) {
        vxui_buffer_reset(b);
        int n = (int)below(300);
        for (int i = 0; i < n; i++) write_random(b, &xs[i]);
        vxui_decoder d;
        vxui_decoded r;
        CHECK(vxui_decoder_init(&d, vxui_buffer_data(b), (size_t)vxui_buffer_size(b)));
        int i = 0;
        vxui_decode_status s;
        while ((s = vxui_decode_next(&d, &r)) == VXUI_DECODE_RECORD) {
            if (i >= n || !matches(&xs[i], &r)) bad++;
            i++;
        }
        if (s != VXUI_DECODE_END || i != n) {
            bad++;
            fprintf(stderr, "round %d: status %d after %d of %d records: %s\n", round, s, i, n,
                    d.error != NULL ? d.error : "");
        }
    }
    CHECK(bad == 0);
    vxui_buffer_free(b);
}

// Checks a decoded record's invariants: its payload lies inside the buffer.
static bool inside(const vxui_decoded *r, const uint8_t *buf, size_t len) {
    if (r->value == VXUI_VALUE_string && r->as.str.data != NULL) {
        const uint8_t *p = (const uint8_t *)r->as.str.data;
        return p >= buf && p + r->as.str.len < buf + len && p[r->as.str.len] == 0;
    }
    if (r->value == VXUI_VALUE_bytes && r->as.bytes.data != NULL) {
        return r->as.bytes.data >= buf && r->as.bytes.data + r->as.bytes.len <= buf + len;
    }
    return true;
}

// Damages valid buffers at random (flipped bytes, truncation, growth with
// random bytes, a resized header) and decodes each from an exact-size copy.
static void test_mutations_never_crash(void) {
    vxui_buffer *b = vxui_buffer_new();
    expected x;
    int outside = 0;
    int ends = 0, errors = 0;
    for (int round = 0; round < 20000; round++) {
        vxui_buffer_reset(b);
        int n = 1 + (int)below(20);
        for (int i = 0; i < n; i++) write_random(b, &x);
        size_t len = (size_t)vxui_buffer_size(b);
        size_t cap = len + 64;
        uint8_t *p = malloc(cap);
        memcpy(p, vxui_buffer_data(b), len);
        switch (below(4)) {
        case 0: {
            int flips = 1 + (int)below(8);
            for (int k = 0; k < flips; k++) p[below((uint32_t)len)] ^= (uint8_t)(1 + below(255));
            break;
        }
        case 1:
            len = below((uint32_t)len);
            break;
        case 2: {
            size_t extra = 1 + below(64);
            for (size_t k = 0; k < extra; k++) p[len + k] = (uint8_t)next();
            len += extra;
            break;
        }
        default: {
            // Keep the header consistent so the damage reaches the records.
            p[16 + below((uint32_t)len - 16)] = (uint8_t)next();
            uint32_t size = (uint32_t)len;
            memcpy(p + 4, &size, 4);
            break;
        }
        }
        uint8_t *exact = malloc(len == 0 ? 1 : len);
        memcpy(exact, p, len);
        free(p);
        vxui_decoder d;
        vxui_decoded r;
        if (vxui_decoder_init(&d, exact, len)) {
            vxui_decode_status s;
            int steps = 0;
            while ((s = vxui_decode_next(&d, &r)) == VXUI_DECODE_RECORD || s == VXUI_DECODE_UNKNOWN) {
                if (s == VXUI_DECODE_RECORD && !inside(&r, exact, len)) outside++;
                if (++steps > 10000) break;
            }
            if (s == VXUI_DECODE_END) ends++;
            else errors++;
            CHECK(steps <= 10000);
        } else {
            errors++;
        }
        free(exact);
    }
    CHECK(outside == 0);
    CHECK(errors > 0 && ends > 0);
    printf("mutations: %d decoded to the end, %d rejected\n", ends, errors);
    vxui_buffer_free(b);
}

// Decodes buffers of random bytes behind a valid header.
static void test_random_bytes(void) {
    for (int round = 0; round < 20000; round++) {
        size_t len = 16 + 8 * below(16);
        uint8_t *p = malloc(len);
        for (size_t k = 16; k < len; k++) p[k] = (uint8_t)next();
        vxui_buffer_header h = {VXUI_ABI, (uint32_t)len, below(4), 0};
        memcpy(p, &h, sizeof h);
        vxui_decoder d;
        vxui_decoded r;
        CHECK(vxui_decoder_init(&d, p, len));
        vxui_decode_status s;
        while ((s = vxui_decode_next(&d, &r)) == VXUI_DECODE_RECORD || s == VXUI_DECODE_UNKNOWN) {
            CHECK(s != VXUI_DECODE_RECORD || inside(&r, p, len));
        }
        free(p);
    }
}

int main(void) {
    printf("seed %#llx\n", (unsigned long long)state);
    RUN(test_random_sequences_round_trip);
    RUN(test_mutations_never_crash);
    RUN(test_random_bytes);
    return finish();
}
