// Encoded spans: the runs of a label's text with styles of their own, as the
// VXUI_SPAN entries of ops.inc lay them out.
#include "vxui.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum {
    KNOWN = 0
#define VXUI_SPAN(name, bit, since) | (1u << (bit))
#include "ops.inc"
};

struct vxui_spans {
    uint8_t *data;
    size_t len, cap;
    uint32_t count;
};

static uint32_t get32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof v);
    return v;
}

static void put32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, sizeof v);
}

static size_t pad4(size_t n) {
    return (n + 3) & ~(size_t)3;
}

static void read_color(vxui_color *c, const uint8_t *p) {
    memcpy(&c->r, p, 4);
    memcpy(&c->g, p + 4, 4);
    memcpy(&c->b, p + 8, 4);
    memcpy(&c->a, p + 12, 4);
    c->semantic = get32(p + 16);
}

// Reads the span at [*pos] of the [len] bytes at [p] into [out], with its
// family's offset in [family] or 0, and moves [*pos] past it; false when it
// is truncated or sets unknown bits.
static bool read_span(const uint8_t *p, size_t len, size_t *pos, vxui_span *out, size_t *family) {
    size_t at = *pos;
    memset(out, 0, sizeof *out);
    *family = 0;
    if (len - at < 12) return false;
    out->start = get32(p + at);
    out->end = get32(p + at + 4);
    out->set = get32(p + at + 8);
    at += 12;
    if (out->set & ~(uint32_t)KNOWN) return false;
    if (out->set & VXUI_SPAN_size) {
        if (len - at < 8) return false;
        memcpy(&out->size, p + at, 8);
        at += 8;
    }
    if (out->set & VXUI_SPAN_weight) {
        if (len - at < 4) return false;
        out->weight = (uint16_t)get32(p + at);
        at += 4;
    }
    if (out->set & VXUI_SPAN_design) {
        if (len - at < 4) return false;
        out->design = (uint8_t)get32(p + at);
        at += 4;
    }
    if (out->set & VXUI_SPAN_family) {
        if (len - at < 4) return false;
        size_t n = get32(p + at);
        size_t used = pad4(4 + n + 1);
        if (n > len || len - at < used || p[at + 4 + n] != 0) return false;
        *family = at + 4;
        at += used;
    }
    if (out->set & VXUI_SPAN_color) {
        if (len - at < 20) return false;
        read_color(&out->color, p + at);
        at += 20;
    }
    if (out->set & VXUI_SPAN_darkColor) {
        if (!(out->set & VXUI_SPAN_color) || len - at < 20) return false;
        read_color(&out->dark_color, p + at);
        at += 20;
    }
    *pos = at;
    return true;
}

int64_t vxui_spans_count(const uint8_t *p, int64_t len, int64_t text_len) {
    if (p == NULL || len < 4) return -1;
    uint32_t count = get32(p);
    size_t pos = 4;
    uint32_t last = 0;
    for (uint32_t i = 0; i < count; i++) {
        vxui_span s;
        size_t family;
        if (!read_span(p, (size_t)len, &pos, &s, &family)) return -1;
        if (s.start > s.end || s.start < last) return -1;
        if (text_len >= 0 && s.end > (uint64_t)text_len) return -1;
        last = s.end;
    }
    return pos == (size_t)len ? (int64_t)count : -1;
}

// Finds span [i] of the [len] bytes at [p] and its family offset; false when
// there is none.
static bool find(const uint8_t *p, int64_t len, int64_t i, vxui_span *out, size_t *family) {
    memset(out, 0, sizeof *out);
    *family = 0;
    if (p == NULL || len < 4 || i < 0 || i >= get32(p)) return false;
    size_t pos = 4;
    for (int64_t k = 0; k <= i; k++) {
        if (!read_span(p, (size_t)len, &pos, out, family)) return false;
    }
    return true;
}

vxui_span vxui_spans_get(const uint8_t *p, int64_t len, int64_t i) {
    vxui_span s;
    size_t family;
    if (!find(p, len, i, &s, &family)) memset(&s, 0, sizeof s);
    return s;
}

const char *vxui_spans_family(const uint8_t *p, int64_t len, int64_t i) {
    vxui_span s;
    size_t family;
    if (!find(p, len, i, &s, &family) || family == 0) return NULL;
    return (const char *)(p + family);
}

vxui_spans *vxui_spans_new(void) {
    vxui_spans *s = calloc(1, sizeof *s);
    if (s == NULL) {
        fprintf(stderr, "vxui: out of memory for spans\n");
        abort();
    }
    vxui_spans_reset(s);
    return s;
}

void vxui_spans_free(vxui_spans *s) {
    if (s == NULL) return;
    free(s->data);
    free(s);
}

// Returns room for [n] more bytes at the end of [s], zeroed.
static uint8_t *grow(vxui_spans *s, size_t n) {
    if (s->len + n > s->cap) {
        size_t cap = s->cap == 0 ? 64 : s->cap;
        while (cap < s->len + n) cap *= 2;
        uint8_t *d = realloc(s->data, cap);
        if (d == NULL) {
            fprintf(stderr, "vxui: out of memory for spans\n");
            abort();
        }
        s->data = d;
        s->cap = cap;
    }
    uint8_t *p = s->data + s->len;
    memset(p, 0, n);
    s->len += n;
    return p;
}

void vxui_spans_reset(vxui_spans *s) {
    s->len = 0;
    s->count = 0;
    grow(s, 4);
}

static void put_color(vxui_spans *s, vxui_color c) {
    uint8_t *p = grow(s, 20);
    memcpy(p, &c.r, 4);
    memcpy(p + 4, &c.g, 4);
    memcpy(p + 8, &c.b, 4);
    memcpy(p + 12, &c.a, 4);
    put32(p + 16, c.semantic);
}

void vxui_spans_add(vxui_spans *s, vxui_span span, const char *family) {
    uint32_t set = span.set & (uint32_t)KNOWN;
    if (family == NULL) set &= ~(uint32_t)VXUI_SPAN_family;
    if (!(set & VXUI_SPAN_color)) set &= ~(uint32_t)VXUI_SPAN_darkColor;
    uint8_t *h = grow(s, 12);
    put32(h, span.start);
    put32(h + 4, span.end);
    put32(h + 8, set);
    if (set & VXUI_SPAN_size) memcpy(grow(s, 8), &span.size, 8);
    if (set & VXUI_SPAN_weight) put32(grow(s, 4), span.weight);
    if (set & VXUI_SPAN_design) put32(grow(s, 4), span.design);
    if (set & VXUI_SPAN_family) {
        size_t n = strlen(family);
        uint8_t *p = grow(s, pad4(4 + n + 1));
        put32(p, (uint32_t)n);
        memcpy(p + 4, family, n);
    }
    if (set & VXUI_SPAN_color) put_color(s, span.color);
    if (set & VXUI_SPAN_darkColor) put_color(s, span.dark_color);
    s->count++;
    put32(s->data, s->count);
}

const uint8_t *vxui_spans_data(const vxui_spans *s) {
    return s->data;
}

int64_t vxui_spans_size(const vxui_spans *s) {
    return (int64_t)s->len;
}
