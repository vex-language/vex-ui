// Platform values: the writer, the reader and the checker of their tagged
// encoding, and the patch records of platform views that carry them.
#include "vxui.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct vxui_pvalue {
    uint8_t *data;
    size_t len;
    size_t cap;
};

struct vxui_pvalue_reader {
    const uint8_t *p;
    size_t len;
    size_t pos;
    bool failed;
    int32_t tag;
    int64_t i;
    double f;
    vxui_color color;
    const uint8_t *bytes;
    int64_t count;
    char *text;
    size_t text_cap;
};

// Platform values nest at most this deep.
#define MAX_DEPTH 64

static void fail(const char *message) {
    fprintf(stderr, "vxui: %s\n", message);
    abort();
}

static uint32_t get32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof v);
    return v;
}

static uint8_t *room(vxui_pvalue *w, size_t n) {
    if (n > SIZE_MAX / 2 - w->len) fail("platform value too large");
    if (w->len + n > w->cap) {
        size_t cap = w->cap == 0 ? 256 : w->cap;
        while (cap < w->len + n) cap *= 2;
        uint8_t *data = realloc(w->data, cap);
        if (data == NULL) fail("out of memory for a platform value");
        w->data = data;
        w->cap = cap;
    }
    uint8_t *p = w->data + w->len;
    w->len += n;
    return p;
}

static void put_tag(vxui_pvalue *w, uint8_t tag) {
    *room(w, 1) = tag;
}

static void put_u32(vxui_pvalue *w, int64_t v) {
    if (v < 0 || v > UINT32_MAX) fail("platform value count out of range");
    uint32_t u = (uint32_t)v;
    memcpy(room(w, 4), &u, 4);
}

static void put_counted(vxui_pvalue *w, const void *p, size_t len) {
    put_u32(w, (int64_t)len);
    if (len > 0) memcpy(room(w, len), p, len);
}

vxui_pvalue *vxui_pvalue_new(void) {
    vxui_pvalue *w = calloc(1, sizeof *w);
    if (w == NULL) fail("out of memory for a platform value");
    return w;
}

void vxui_pvalue_free(vxui_pvalue *w) {
    if (w == NULL) return;
    free(w->data);
    free(w);
}

void vxui_pvalue_reset(vxui_pvalue *w) {
    w->len = 0;
}

void vxui_pvalue_none(vxui_pvalue *w) {
    put_tag(w, VXUI_VALUE_none);
}

void vxui_pvalue_int(vxui_pvalue *w, int64_t v) {
    put_tag(w, VXUI_VALUE_int);
    memcpy(room(w, 8), &v, 8);
}

void vxui_pvalue_float(vxui_pvalue *w, double v) {
    put_tag(w, VXUI_VALUE_float);
    memcpy(room(w, 8), &v, 8);
}

void vxui_pvalue_bool(vxui_pvalue *w, bool v) {
    put_tag(w, VXUI_VALUE_bool);
    *room(w, 1) = v ? 1 : 0;
}

void vxui_pvalue_string(vxui_pvalue *w, const char *s) {
    vxui_pvalue_string_n(w, s, strlen(s));
}

void vxui_pvalue_string_n(vxui_pvalue *w, const char *s, size_t len) {
    put_tag(w, VXUI_VALUE_string);
    put_counted(w, s, len);
}

void vxui_pvalue_color(vxui_pvalue *w, vxui_color c) {
    put_tag(w, VXUI_VALUE_color);
    uint8_t *p = room(w, 20);
    memcpy(p, &c.r, 4);
    memcpy(p + 4, &c.g, 4);
    memcpy(p + 8, &c.b, 4);
    memcpy(p + 12, &c.a, 4);
    memcpy(p + 16, &c.semantic, 4);
}

void vxui_pvalue_bytes(vxui_pvalue *w, const uint8_t *p, int64_t len) {
    if (len < 0) fail("platform value bytes of negative length");
    put_tag(w, VXUI_VALUE_bytes);
    put_counted(w, p, (size_t)len);
}

void vxui_pvalue_list(vxui_pvalue *w, int64_t count) {
    put_tag(w, VXUI_VALUE_list);
    put_u32(w, count);
}

void vxui_pvalue_record(vxui_pvalue *w, int64_t count) {
    put_tag(w, VXUI_VALUE_record);
    put_u32(w, count);
}

void vxui_pvalue_key(vxui_pvalue *w, const char *key) {
    vxui_pvalue_key_n(w, key, strlen(key));
}

void vxui_pvalue_key_n(vxui_pvalue *w, const char *key, size_t len) {
    put_counted(w, key, len);
}

const uint8_t *vxui_pvalue_data(const vxui_pvalue *w) {
    return w->data;
}

int64_t vxui_pvalue_size(const vxui_pvalue *w) {
    return (int64_t)w->len;
}

static bool valid_utf8(const uint8_t *s, size_t n) {
    size_t i = 0;
    while (i < n) {
        uint8_t c = s[i];
        if (c < 0x80) {
            i++;
            continue;
        }
        size_t extra;
        uint32_t cp;
        if (c >= 0xc2 && c <= 0xdf) {
            extra = 1;
            cp = c & 0x1f;
        } else if (c >= 0xe0 && c <= 0xef) {
            extra = 2;
            cp = c & 0x0f;
        } else if (c >= 0xf0 && c <= 0xf4) {
            extra = 3;
            cp = c & 0x07;
        } else {
            return false;
        }
        if (n - i <= extra) return false;
        for (size_t k = 1; k <= extra; k++) {
            if ((s[i + k] & 0xc0) != 0x80) return false;
            cp = (cp << 6) | (s[i + k] & 0x3f);
        }
        if ((extra == 2 && cp < 0x800) || (extra == 3 && (cp < 0x10000 || cp > 0x10ffff)) ||
            (cp >= 0xd800 && cp <= 0xdfff)) {
            return false;
        }
        i += extra + 1;
    }
    return true;
}

// Checks a counted run at [*pos], UTF-8 when [text], and moves past it.
static bool skip_counted(const uint8_t *p, size_t len, size_t *pos, bool text) {
    if (len - *pos < 4) return false;
    uint32_t n = get32(p + *pos);
    *pos += 4;
    if (n > len - *pos) return false;
    if (text && !valid_utf8(p + *pos, n)) return false;
    *pos += n;
    return true;
}

// Checks one value at [*pos] and moves past it.
static bool skip_value(const uint8_t *p, size_t len, size_t *pos, int depth) {
    if (depth > MAX_DEPTH || *pos >= len) return false;
    uint8_t tag = p[(*pos)++];
    size_t left = len - *pos;
    switch (tag) {
    case VXUI_VALUE_none:
        return true;
    case VXUI_VALUE_int:
    case VXUI_VALUE_float:
        if (left < 8) return false;
        *pos += 8;
        return true;
    case VXUI_VALUE_bool:
        if (left < 1 || p[*pos] > 1) return false;
        *pos += 1;
        return true;
    case VXUI_VALUE_color:
        if (left < 20) return false;
        *pos += 20;
        return true;
    case VXUI_VALUE_string:
    case VXUI_VALUE_bytes:
        return skip_counted(p, len, pos, tag == VXUI_VALUE_string);
    case VXUI_VALUE_list:
    case VXUI_VALUE_record: {
        if (left < 4) return false;
        uint32_t n = get32(p + *pos);
        *pos += 4;
        for (uint32_t i = 0; i < n; i++) {
            if (tag == VXUI_VALUE_record && !skip_counted(p, len, pos, true)) return false;
            if (!skip_value(p, len, pos, depth + 1)) return false;
        }
        return true;
    }
    default:
        return false;
    }
}

bool vxui_pvalue_valid(const uint8_t *p, size_t len) {
    size_t pos = 0;
    return p != NULL && skip_value(p, len, &pos, 0) && pos == len;
}

vxui_pvalue_reader *vxui_pvalue_reader_new(const uint8_t *p, int64_t len) {
    vxui_pvalue_reader *r = calloc(1, sizeof *r);
    if (r == NULL) fail("out of memory for a platform value reader");
    r->p = p;
    r->len = p != NULL && len > 0 ? (size_t)len : 0;
    return r;
}

void vxui_pvalue_reader_free(vxui_pvalue_reader *r) {
    if (r == NULL) return;
    free(r->text);
    free(r);
}

// Copies [n] bytes at [s] into [r]'s text, NUL-terminated.
static const char *keep_text(vxui_pvalue_reader *r, const uint8_t *s, size_t n) {
    if (n + 1 > r->text_cap) {
        size_t cap = r->text_cap == 0 ? 64 : r->text_cap;
        while (cap < n + 1) cap *= 2;
        char *t = realloc(r->text, cap);
        if (t == NULL) fail("out of memory for a platform value reader");
        r->text = t;
        r->text_cap = cap;
    }
    if (n > 0) memcpy(r->text, s, n);
    r->text[n] = 0;
    return r->text;
}

static int32_t broken(vxui_pvalue_reader *r) {
    r->failed = true;
    r->tag = -1;
    return -1;
}

// Reads a counted run into the reader's bytes and count.
static bool read_counted(vxui_pvalue_reader *r, bool text) {
    if (r->len - r->pos < 4) return false;
    uint32_t n = get32(r->p + r->pos);
    r->pos += 4;
    if (n > r->len - r->pos) return false;
    if (text && !valid_utf8(r->p + r->pos, n)) return false;
    r->bytes = r->p + r->pos;
    r->count = n;
    r->pos += n;
    return true;
}

int32_t vxui_pvalue_next(vxui_pvalue_reader *r) {
    if (r->failed || r->pos >= r->len) return broken(r);
    uint8_t tag = r->p[r->pos++];
    size_t left = r->len - r->pos;
    r->bytes = NULL;
    r->count = 0;
    switch (tag) {
    case VXUI_VALUE_none:
        break;
    case VXUI_VALUE_int:
        if (left < 8) return broken(r);
        memcpy(&r->i, r->p + r->pos, 8);
        r->pos += 8;
        break;
    case VXUI_VALUE_float:
        if (left < 8) return broken(r);
        memcpy(&r->f, r->p + r->pos, 8);
        r->pos += 8;
        break;
    case VXUI_VALUE_bool:
        if (left < 1 || r->p[r->pos] > 1) return broken(r);
        r->i = r->p[r->pos++];
        break;
    case VXUI_VALUE_color:
        if (left < 20) return broken(r);
        memcpy(&r->color.r, r->p + r->pos, 4);
        memcpy(&r->color.g, r->p + r->pos + 4, 4);
        memcpy(&r->color.b, r->p + r->pos + 8, 4);
        memcpy(&r->color.a, r->p + r->pos + 12, 4);
        r->color.semantic = get32(r->p + r->pos + 16);
        r->pos += 20;
        break;
    case VXUI_VALUE_string:
    case VXUI_VALUE_bytes:
        if (!read_counted(r, tag == VXUI_VALUE_string)) return broken(r);
        break;
    case VXUI_VALUE_list:
    case VXUI_VALUE_record:
        if (left < 4) return broken(r);
        r->count = get32(r->p + r->pos);
        r->pos += 4;
        break;
    default:
        return broken(r);
    }
    r->tag = tag;
    return tag;
}

const char *vxui_pvalue_next_key(vxui_pvalue_reader *r) {
    if (r->failed || !read_counted(r, true)) {
        broken(r);
        return NULL;
    }
    return keep_text(r, r->bytes, (size_t)r->count);
}

int64_t vxui_pvalue_get_int(const vxui_pvalue_reader *r) {
    return r->tag == VXUI_VALUE_int ? r->i : 0;
}

double vxui_pvalue_get_float(const vxui_pvalue_reader *r) {
    return r->tag == VXUI_VALUE_float ? r->f : 0;
}

bool vxui_pvalue_get_bool(const vxui_pvalue_reader *r) {
    return r->tag == VXUI_VALUE_bool && r->i == 1;
}

vxui_color vxui_pvalue_get_color(const vxui_pvalue_reader *r) {
    vxui_color none = {0, 0, 0, 0, 0};
    return r->tag == VXUI_VALUE_color ? r->color : none;
}

const char *vxui_pvalue_get_string(const vxui_pvalue_reader *r) {
    if (r->tag != VXUI_VALUE_string) return "";
    return keep_text((vxui_pvalue_reader *)r, r->bytes, (size_t)r->count);
}

const uint8_t *vxui_pvalue_get_bytes(const vxui_pvalue_reader *r) {
    return r->tag == VXUI_VALUE_bytes ? r->bytes : NULL;
}

int64_t vxui_pvalue_get_count(const vxui_pvalue_reader *r) {
    return r->count;
}
