// The shared patch buffer decoder, which checks every record before returning it.
#include "vxui.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static uint32_t get32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof v);
    return v;
}

static size_t pad8(size_t n) {
    return (n + 7) & ~(size_t)7;
}

static bool zeroes(const uint8_t *p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (p[i] != 0) return false;
    }
    return true;
}

// Returns whether an id is 0 or has a nonzero index.
static bool valid_id(uint32_t id) {
    return id == 0 || (id & VXUI_ID_INDEX) != 0;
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

static vxui_decode_status fail(vxui_decoder *d, const char *message) {
    d->error = message;
    return VXUI_DECODE_ERROR;
}

bool vxui_decoder_init(vxui_decoder *d, const uint8_t *buf, size_t len) {
    memset(d, 0, sizeof *d);
    d->buf = buf;
    d->len = len;
    d->pos = sizeof(vxui_buffer_header);
    if (buf == NULL || len < sizeof(vxui_buffer_header)) {
        d->error = "buffer shorter than its header";
        return false;
    }
    vxui_buffer_header h;
    memcpy(&h, buf, sizeof h);
    d->abi = h.abi;
    d->count = h.count;
    if ((h.abi >> 16) != VXUI_ABI_MAJOR) {
        d->error = "buffer of another major version";
    } else if (h.size != len) {
        d->error = "buffer size differs from its header";
    } else if (len % 8 != 0) {
        d->error = "buffer size not a multiple of 8";
    } else if (h.reserved != 0) {
        d->error = "reserved header field not 0";
    }
    return d->error == NULL;
}

static void read_color(vxui_color *c, const uint8_t *p) {
    memcpy(&c->r, p, 4);
    memcpy(&c->g, p + 4, 4);
    memcpy(&c->b, p + 8, 4);
    memcpy(&c->a, p + 12, 4);
    c->semantic = get32(p + 16);
}

// Checks and decodes a value payload of [n] bytes at [p] into [r].
static vxui_decode_status decode_value(vxui_decoder *d, vxui_decoded *r, const uint8_t *p, size_t n) {
    switch (r->value) {
    case VXUI_VALUE_none:
        if (n != 0) return fail(d, "payload on a record with no value");
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_int:
    case VXUI_VALUE_float:
    case VXUI_VALUE_bool:
        if (n != 8) return fail(d, "number payload not 8 bytes");
        if (r->value == VXUI_VALUE_int) {
            memcpy(&r->as.i, p, 8);
        } else if (r->value == VXUI_VALUE_float) {
            memcpy(&r->as.f, p, 8);
        } else {
            int64_t v;
            memcpy(&v, p, 8);
            if (v != 0 && v != 1) return fail(d, "boolean neither 0 nor 1");
            r->as.b = v == 1;
        }
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_enum:
        if (n != 8) return fail(d, "enum payload not 8 bytes");
        if (!zeroes(p + 4, 4)) return fail(d, "padding not 0");
        r->as.e = get32(p);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_color:
        if (n != 24) return fail(d, "colour payload not 24 bytes");
        if (!zeroes(p + 20, 4)) return fail(d, "padding not 0");
        read_color(&r->as.color, p);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_dynamicColor:
        if (n != 40) return fail(d, "dynamic colour payload not 40 bytes");
        read_color(&r->as.dynamic.light, p);
        read_color(&r->as.dynamic.dark, p + 20);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_gradient: {
        if (n < 24) return fail(d, "gradient payload shorter than its header");
        uint32_t kind = get32(p), count = get32(p + 4);
        if (kind > 2) return fail(d, "gradient of an unknown kind");
        if (count == 0 || (size_t)count > (n - 24) / 48 || 24 + 48 * (size_t)count != n) {
            return fail(d, "gradient payload size differs from its stop count");
        }
        for (uint32_t i = 0; i < count; i++) {
            if (!zeroes(p + 24 + 48 * (size_t)i + 44, 4)) return fail(d, "padding not 0");
        }
        r->as.gradient.kind = kind;
        r->as.gradient.count = count;
        memcpy(r->as.gradient.geometry, p + 8, 16);
        r->as.gradient.stops = p + 24;
        return VXUI_DECODE_RECORD;
    }
    case VXUI_VALUE_range:
        if (n != 16) return fail(d, "range payload not 16 bytes");
        memcpy(&r->as.range.start, p, 8);
        memcpy(&r->as.range.end, p + 8, 8);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_vector:
        if (n != 16) return fail(d, "vector payload not 16 bytes");
        memcpy(&r->as.vector.x, p, 8);
        memcpy(&r->as.vector.y, p + 8, 8);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_insets:
        if (n != 32) return fail(d, "insets payload not 32 bytes");
        memcpy(&r->as.insets.top, p, 8);
        memcpy(&r->as.insets.leading, p + 8, 8);
        memcpy(&r->as.insets.bottom, p + 16, 8);
        memcpy(&r->as.insets.trailing, p + 24, 8);
        return VXUI_DECODE_RECORD;
    case VXUI_VALUE_string:
    case VXUI_VALUE_bytes: {
        if (n < 8) return fail(d, "payload shorter than its count");
        uint32_t count = get32(p);
        size_t used = 4 + (size_t)count + (r->value == VXUI_VALUE_string ? 1 : 0);
        if ((size_t)count > n || pad8(used) != n) return fail(d, "payload size differs from its count");
        if (!zeroes(p + 4 + count, n - 4 - count)) return fail(d, "padding not 0");
        if (r->value == VXUI_VALUE_string) {
            if (!valid_utf8(p + 4, count)) return fail(d, "string not valid UTF-8");
            r->as.str.data = (const char *)(p + 4);
            r->as.str.len = count;
        } else {
            r->as.bytes.data = p + 4;
            r->as.bytes.len = count;
        }
        return VXUI_DECODE_RECORD;
    }
    case VXUI_VALUE_strings: {
        if (n < 8) return fail(d, "strings payload shorter than its counts");
        uint32_t count = get32(p), size = get32(p + 4);
        if ((size_t)size > n - 8 || pad8(8 + (size_t)size) != n) return fail(d, "payload size differs from its count");
        if (!zeroes(p + 8 + size, n - 8 - size)) return fail(d, "padding not 0");
        if (!valid_utf8(p + 8, size)) return fail(d, "strings not valid UTF-8");
        if (size > 0 && p[8 + size - 1] != 0) return fail(d, "strings not NUL-terminated");
        uint32_t nuls = 0;
        for (uint32_t i = 0; i < size; i++) nuls += p[8 + i] == 0;
        if (nuls != count) return fail(d, "strings differ from their count");
        r->as.strings.data = (const char *)(p + 8);
        r->as.strings.len = size;
        r->as.strings.count = count;
        return VXUI_DECODE_RECORD;
    }
    case VXUI_VALUE_list:
    case VXUI_VALUE_record: {
        if (n < 8) return fail(d, "payload shorter than its count");
        uint32_t count = get32(p);
        if ((size_t)count > n - 4 || pad8(4 + (size_t)count) != n) return fail(d, "payload size differs from its count");
        if (!zeroes(p + 4 + count, n - 4 - count)) return fail(d, "padding not 0");
        if (count == 0 || p[4] != r->value || !vxui_pvalue_valid(p + 4, count)) return fail(d, "malformed platform value");
        r->as.bytes.data = p + 4;
        r->as.bytes.len = count;
        return VXUI_DECODE_RECORD;
    }
    default:
        return VXUI_DECODE_UNKNOWN;
    }
}

// Decodes a setItem payload: its key, then a value payload.
static vxui_decode_status decode_item(vxui_decoder *d, vxui_decoded *r, const uint8_t *p, size_t n) {
    if (n < 8) return fail(d, "item payload shorter than its key");
    uint32_t count = get32(p);
    if ((size_t)count > n - 5) return fail(d, "item key longer than its payload");
    size_t head = pad8(4 + (size_t)count + 1);
    if (head > n) return fail(d, "item key longer than its payload");
    if (!zeroes(p + 4 + count, head - 4 - count)) return fail(d, "padding not 0");
    if (!valid_utf8(p + 4, count)) return fail(d, "item key not valid UTF-8");
    r->key = (const char *)(p + 4);
    r->key_len = count;
    if (r->value == VXUI_VALUE_dynamicColor || r->value == VXUI_VALUE_gradient || r->value == VXUI_VALUE_enum ||
        r->value == VXUI_VALUE_range || r->value == VXUI_VALUE_vector || r->value == VXUI_VALUE_insets ||
        r->value == VXUI_VALUE_strings) {
        return fail(d, "item of a value kind platform values lack");
    }
    return decode_value(d, r, p + head, n - head);
}

static vxui_decode_status decode_payload(vxui_decoder *d, vxui_decoded *r, const uint8_t *p, size_t n) {
    switch (vxui_op_payload(r->op)) {
    case VXUI_PAYLOAD_NONE:
        if (r->value != VXUI_VALUE_none || n != 0) return fail(d, "payload on an op that takes none");
        return VXUI_DECODE_RECORD;
    case VXUI_PAYLOAD_ANCHOR:
        if (r->value != VXUI_VALUE_none || n != 8) return fail(d, "anchor payload not 8 bytes");
        if (!zeroes(p + 4, 4)) return fail(d, "padding not 0");
        r->as.anchor = get32(p);
        if (!valid_id(r->as.anchor)) return fail(d, "anchor id with index 0");
        if (r->as.anchor == r->id || r->arg == r->id) return fail(d, "view placed relative to itself");
        return VXUI_DECODE_RECORD;
    case VXUI_PAYLOAD_RECT:
        if (r->value != VXUI_VALUE_none || n != 32) return fail(d, "frame payload not 32 bytes");
        memcpy(&r->as.rect.x, p, 8);
        memcpy(&r->as.rect.y, p + 8, 8);
        memcpy(&r->as.rect.width, p + 16, 8);
        memcpy(&r->as.rect.height, p + 24, 8);
        if (!isfinite(r->as.rect.x) || !isfinite(r->as.rect.y) || !isfinite(r->as.rect.width) ||
            !isfinite(r->as.rect.height)) {
            return fail(d, "frame not finite");
        }
        return VXUI_DECODE_RECORD;
    case VXUI_PAYLOAD_VALUE:
        if (r->op == VXUI_OP_create && r->value != VXUI_VALUE_none && r->value != VXUI_VALUE_string) {
            return fail(d, "create with a value other than a factory name");
        }
        if (r->op == VXUI_OP_set && r->value == VXUI_VALUE_none && (r->flags & VXUI_SET_NAMED) == 0) {
            return fail(d, "set with no value");
        }
        if (r->op == VXUI_OP_removeItem && r->value != VXUI_VALUE_string) return fail(d, "removeItem without a key");
        if (r->op == VXUI_OP_intern && r->value != VXUI_VALUE_string) return fail(d, "intern without a name");
        if (r->op == VXUI_OP_command && r->arg == 0) return fail(d, "command 0");
        return decode_value(d, r, p, n);
    case VXUI_PAYLOAD_ITEM:
        return decode_item(d, r, p, n);
    default:
        return VXUI_DECODE_UNKNOWN;
    }
}

// Returns the flag bits a record with the header [h] may set.
static uint8_t known_flags(const vxui_record *h) {
    if (h->op == VXUI_OP_event) return VXUI_EVENT_ON | VXUI_EVENT_NAMED;
    if (h->op == VXUI_OP_set) return (h->flags & VXUI_SET_NAMED) != 0 ? VXUI_SET_NAMED | VXUI_SET_CREATION : 0;
    if (h->op != VXUI_OP_command) return 0;
    if (h->arg == VXUI_COMMAND_scrollTo) return VXUI_SCROLL_ANIMATED;
    if (h->arg != VXUI_COMMAND_scrollToItem) return 0;
    return VXUI_SCROLL_ANIMATED | ((h->flags & VXUI_SCROLL_CENTER) != 0 ? VXUI_SCROLL_CENTER : VXUI_SCROLL_BOTTOM);
}

vxui_decode_status vxui_decode_next(vxui_decoder *d, vxui_decoded *r) {
    if (d->error != NULL) return VXUI_DECODE_ERROR;
    memset(r, 0, sizeof *r);
    size_t left = d->len - d->pos;
    if (left == 0) {
        if (d->seen != d->count) return fail(d, "fewer records than the header counts");
        return VXUI_DECODE_END;
    }
    if (d->seen == d->count) return fail(d, "more records than the header counts");
    if (left < sizeof(vxui_record)) return fail(d, "record header truncated");
    const uint8_t *p = d->buf + d->pos;
    vxui_record h;
    memcpy(&h, p, sizeof h);
    r->op = h.op;
    r->value = h.value;
    r->flags = h.flags;
    r->size = h.size;
    r->id = h.id;
    r->arg = h.arg;
    if (h.size < sizeof(vxui_record) || h.size % 8 != 0) return fail(d, "record size invalid");
    if (h.size > left) return fail(d, "record truncated");
    d->pos += h.size;
    d->seen++;
    if (vxui_op_name(h.op) == NULL) return VXUI_DECODE_UNKNOWN;
    if ((h.flags & ~known_flags(&h)) != 0) return fail(d, "unknown flags");
    if (!valid_id(h.id)) return fail(d, "id with index 0");
    switch (h.op) {
    case VXUI_OP_create:
    case VXUI_OP_destroy:
    case VXUI_OP_insert:
    case VXUI_OP_move:
    case VXUI_OP_frame:
        if (h.id == 0) return fail(d, "op on the root view");
        break;
    case VXUI_OP_intern:
        if (h.id != 0 || h.arg == 0) return fail(d, "intern needs id 0 and a nonzero number");
        break;
    case VXUI_OP_setItem:
    case VXUI_OP_removeItem:
        if (h.id == 0 || h.arg == 0) return fail(d, "item op needs a view and a collection");
        break;
    default:
        break;
    }
    if ((h.op == VXUI_OP_insert || h.op == VXUI_OP_move) && !valid_id(h.arg)) {
        return fail(d, "parent id with index 0");
    }
    return decode_payload(d, r, p + sizeof h, h.size - sizeof h);
}

struct vxui_reader {
    vxui_decoder d;
    vxui_decoded r;
};

vxui_reader *vxui_reader_new(const uint8_t *buf, int64_t len) {
    vxui_reader *x = calloc(1, sizeof *x);
    if (x == NULL) abort();
    vxui_decoder_init(&x->d, buf, len < 0 ? 0 : (size_t)len);
    return x;
}

void vxui_reader_free(vxui_reader *r) {
    free(r);
}

int32_t vxui_reader_next(vxui_reader *r) {
    return vxui_decode_next(&r->d, &r->r);
}

vxui_record vxui_reader_record(const vxui_reader *r) {
    vxui_record h = {r->r.op, r->r.value, r->r.flags, r->r.size, r->r.id, r->r.arg};
    return h;
}

int64_t vxui_reader_int(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_int ? r->r.as.i : 0;
}

double vxui_reader_float(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_float ? r->r.as.f : 0;
}

bool vxui_reader_bool(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_bool && r->r.as.b;
}

uint32_t vxui_reader_enum(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_enum ? r->r.as.e : 0;
}

uint32_t vxui_reader_anchor(const vxui_reader *r) {
    return vxui_op_payload(r->r.op) == VXUI_PAYLOAD_ANCHOR ? r->r.as.anchor : 0;
}

vxui_color vxui_reader_color(const vxui_reader *r) {
    vxui_color none = {0, 0, 0, 0, 0};
    return r->r.value == VXUI_VALUE_color || r->r.value == VXUI_VALUE_dynamicColor ? r->r.as.color : none;
}

vxui_color vxui_reader_dark_color(const vxui_reader *r) {
    vxui_color none = {0, 0, 0, 0, 0};
    return r->r.value == VXUI_VALUE_dynamicColor ? r->r.as.dynamic.dark : none;
}

void vxui_gradient_stop_at(const vxui_gradient *g, uint32_t i, float *location, vxui_color *light, vxui_color *dark) {
    const uint8_t *p = g->stops + 48 * (size_t)i;
    memcpy(location, p, 4);
    read_color(light, p + 4);
    read_color(dark, p + 24);
}

uint32_t vxui_reader_gradient_kind(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_gradient ? r->r.as.gradient.kind : 0;
}

int64_t vxui_reader_gradient_count(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_gradient ? r->r.as.gradient.count : 0;
}

double vxui_reader_gradient_geometry(const vxui_reader *r, int64_t i) {
    return r->r.value == VXUI_VALUE_gradient && i >= 0 && i < 4 ? r->r.as.gradient.geometry[i] : 0;
}

// Reads the stop [i] of the gradient the record holds; returns false when
// there is none.
static bool reader_stop(const vxui_reader *r, int64_t i, float *location, vxui_color *light, vxui_color *dark) {
    if (r->r.value != VXUI_VALUE_gradient || i < 0 || i >= r->r.as.gradient.count) return false;
    vxui_gradient_stop_at(&r->r.as.gradient, (uint32_t)i, location, light, dark);
    return true;
}

double vxui_reader_gradient_location(const vxui_reader *r, int64_t i) {
    float at = 0;
    vxui_color light, dark;
    return reader_stop(r, i, &at, &light, &dark) ? at : 0;
}

vxui_color vxui_reader_gradient_color(const vxui_reader *r, int64_t i) {
    float at;
    vxui_color light = {0, 0, 0, 0, 0}, dark;
    reader_stop(r, i, &at, &light, &dark);
    return light;
}

vxui_color vxui_reader_gradient_dark_color(const vxui_reader *r, int64_t i) {
    float at;
    vxui_color light, dark = {0, 0, 0, 0, 0};
    reader_stop(r, i, &at, &light, &dark);
    return dark;
}

vxui_rect vxui_reader_rect(const vxui_reader *r) {
    vxui_rect none = {0, 0, 0, 0};
    return r->r.op == VXUI_OP_frame ? r->r.as.rect : none;
}

vxui_range vxui_reader_range(const vxui_reader *r) {
    vxui_range none = {0, 0};
    return r->r.value == VXUI_VALUE_range ? r->r.as.range : none;
}

vxui_vector vxui_reader_vector(const vxui_reader *r) {
    vxui_vector none = {0, 0};
    return r->r.value == VXUI_VALUE_vector ? r->r.as.vector : none;
}

vxui_insets vxui_reader_insets(const vxui_reader *r) {
    vxui_insets none = {0, 0, 0, 0};
    return r->r.value == VXUI_VALUE_insets ? r->r.as.insets : none;
}

int64_t vxui_reader_strings_count(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_strings ? r->r.as.strings.count : 0;
}

const char *vxui_reader_strings_at(const vxui_reader *r, int64_t i) {
    if (r->r.value != VXUI_VALUE_strings || i < 0 || i >= r->r.as.strings.count) return "";
    const char *s = r->r.as.strings.data;
    for (int64_t k = 0; k < i; k++) s += strlen(s) + 1;
    return s;
}

const char *vxui_reader_string(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_string && r->r.as.str.data != NULL ? r->r.as.str.data : "";
}

const uint8_t *vxui_reader_bytes(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_bytes ? r->r.as.bytes.data : NULL;
}

int64_t vxui_reader_length(const vxui_reader *r) {
    if (r->r.value == VXUI_VALUE_string) return r->r.as.str.len;
    if (r->r.value == VXUI_VALUE_bytes || r->r.value == VXUI_VALUE_list || r->r.value == VXUI_VALUE_record) {
        return r->r.as.bytes.len;
    }
    return 0;
}

const uint8_t *vxui_reader_value_bytes(const vxui_reader *r) {
    return r->r.value == VXUI_VALUE_list || r->r.value == VXUI_VALUE_record ? r->r.as.bytes.data : NULL;
}

const char *vxui_reader_key(const vxui_reader *r) {
    return r->r.key != NULL ? r->r.key : "";
}

const char *vxui_reader_error(const vxui_reader *r) {
    return r->d.error != NULL ? r->d.error : "";
}
