// The patch buffer writer: records appended to one growable buffer per frame.
#include "vxui.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(vxui_record) == 16, "a record header is 16 bytes");
_Static_assert(sizeof(vxui_buffer_header) == 16, "a buffer header is 16 bytes");

struct vxui_buffer {
    uint8_t *data;
    size_t len;
    size_t cap;
    uint32_t count;
    // The offset of the payload of the last gradient appended, and its stop
    // count.
    size_t gradient;
    uint32_t stops;
};

// The largest buffer, as its size must fit the header's uint32.
#define MAX_SIZE ((size_t)UINT32_MAX - 7)

static void fail(const char *message) {
    fprintf(stderr, "vxui: %s\n", message);
    abort();
}

static size_t pad8(size_t n) {
    return (n + 7) & ~(size_t)7;
}

static void put32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, sizeof v);
}

static void write_header(vxui_buffer *b) {
    vxui_buffer_header h = {VXUI_ABI, (uint32_t)b->len, b->count, 0};
    memcpy(b->data, &h, sizeof h);
}

vxui_buffer *vxui_buffer_new(void) {
    vxui_buffer *b = calloc(1, sizeof *b);
    if (b == NULL) fail("out of memory for a patch buffer");
    b->cap = 4096;
    b->data = malloc(b->cap);
    if (b->data == NULL) fail("out of memory for a patch buffer");
    b->len = sizeof(vxui_buffer_header);
    write_header(b);
    return b;
}

void vxui_buffer_free(vxui_buffer *b) {
    if (b == NULL) return;
    free(b->data);
    free(b);
}

void vxui_buffer_reset(vxui_buffer *b) {
    b->len = sizeof(vxui_buffer_header);
    b->count = 0;
    b->gradient = 0;
    b->stops = 0;
    write_header(b);
}

const uint8_t *vxui_buffer_data(const vxui_buffer *b) {
    return b->data;
}

int64_t vxui_buffer_size(const vxui_buffer *b) {
    return (int64_t)b->len;
}

int64_t vxui_buffer_count(const vxui_buffer *b) {
    return b->count;
}

// Appends a record header with room for [payload] bytes, zeroed and padded to
// 8, and returns where the payload goes.
static uint8_t *append(vxui_buffer *b, uint16_t op, uint8_t value, uint8_t flags, uint32_t id, uint32_t arg,
                       size_t payload) {
    if (payload > MAX_SIZE - sizeof(vxui_record)) fail("patch record too large");
    size_t size = sizeof(vxui_record) + pad8(payload);
    if (size > MAX_SIZE - b->len) fail("patch buffer too large");
    if (b->len + size > b->cap) {
        size_t cap = b->cap;
        while (cap < b->len + size) cap = cap > MAX_SIZE / 2 ? MAX_SIZE + 7 : cap * 2;
        uint8_t *data = realloc(b->data, cap);
        if (data == NULL) fail("out of memory for a patch buffer");
        b->data = data;
        b->cap = cap;
    }
    uint8_t *p = b->data + b->len;
    vxui_record r = {op, value, flags, (uint32_t)size, id, arg};
    memcpy(p, &r, sizeof r);
    memset(p + sizeof r, 0, size - sizeof r);
    b->len += size;
    b->count++;
    write_header(b);
    return p + sizeof r;
}

static void append_string(vxui_buffer *b, uint16_t op, uint32_t id, uint32_t arg, const char *s, size_t len) {
    if (len > UINT32_MAX) fail("patch string too long");
    uint8_t *p = append(b, op, VXUI_VALUE_string, 0, id, arg, 4 + len + 1);
    put32(p, (uint32_t)len);
    if (len > 0) memcpy(p + 4, s, len);
}

void vxui_create(vxui_buffer *b, uint32_t id, uint16_t kind) {
    append(b, VXUI_OP_create, VXUI_VALUE_none, 0, id, kind, 0);
}

void vxui_create_platform(vxui_buffer *b, uint32_t id, const char *factory) {
    append_string(b, VXUI_OP_create, id, VXUI_KIND_platform, factory, strlen(factory));
}

void vxui_destroy(vxui_buffer *b, uint32_t id) {
    append(b, VXUI_OP_destroy, VXUI_VALUE_none, 0, id, 0, 0);
}

void vxui_insert(vxui_buffer *b, uint32_t id, uint32_t parent, uint32_t anchor) {
    put32(append(b, VXUI_OP_insert, VXUI_VALUE_none, 0, id, parent, 4), anchor);
}

void vxui_move(vxui_buffer *b, uint32_t id, uint32_t parent, uint32_t anchor) {
    put32(append(b, VXUI_OP_move, VXUI_VALUE_none, 0, id, parent, 4), anchor);
}

void vxui_set_int(vxui_buffer *b, uint32_t id, uint16_t prop, int64_t v) {
    memcpy(append(b, VXUI_OP_set, VXUI_VALUE_int, 0, id, prop, 8), &v, 8);
}

void vxui_set_float(vxui_buffer *b, uint32_t id, uint16_t prop, double v) {
    memcpy(append(b, VXUI_OP_set, VXUI_VALUE_float, 0, id, prop, 8), &v, 8);
}

void vxui_set_bool(vxui_buffer *b, uint32_t id, uint16_t prop, bool v) {
    int64_t n = v ? 1 : 0;
    memcpy(append(b, VXUI_OP_set, VXUI_VALUE_bool, 0, id, prop, 8), &n, 8);
}

void vxui_set_string(vxui_buffer *b, uint32_t id, uint16_t prop, const char *s) {
    append_string(b, VXUI_OP_set, id, prop, s, strlen(s));
}

void vxui_set_string_n(vxui_buffer *b, uint32_t id, uint16_t prop, const char *s, size_t len) {
    append_string(b, VXUI_OP_set, id, prop, s, len);
}

void vxui_set_color(vxui_buffer *b, uint32_t id, uint16_t prop, vxui_color c) {
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_color, 0, id, prop, 20);
    memcpy(p, &c.r, 4);
    memcpy(p + 4, &c.g, 4);
    memcpy(p + 8, &c.b, 4);
    memcpy(p + 12, &c.a, 4);
    put32(p + 16, c.semantic);
}

void vxui_set_dynamic_color(vxui_buffer *b, uint32_t id, uint16_t prop, vxui_color light, vxui_color dark) {
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_dynamicColor, 0, id, prop, 40);
    const vxui_color *c[2] = {&light, &dark};
    for (int i = 0; i < 2; i++, p += 20) {
        memcpy(p, &c[i]->r, 4);
        memcpy(p + 4, &c[i]->g, 4);
        memcpy(p + 8, &c[i]->b, 4);
        memcpy(p + 12, &c[i]->a, 4);
        put32(p + 16, c[i]->semantic);
    }
}

static void put_color(uint8_t *p, const vxui_color *c) {
    memcpy(p, &c->r, 4);
    memcpy(p + 4, &c->g, 4);
    memcpy(p + 8, &c->b, 4);
    memcpy(p + 12, &c->a, 4);
    put32(p + 16, c->semantic);
}

void vxui_set_gradient(vxui_buffer *b, uint32_t id, uint16_t prop, uint32_t kind, uint32_t count, float x0, float y0,
                       float x1, float y1) {
    if (count == 0 || count > 1024) fail("gradient stop count out of range");
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_gradient, 0, id, prop, 24 + 48 * (size_t)count);
    put32(p, kind);
    put32(p + 4, count);
    float g[4] = {x0, y0, x1, y1};
    memcpy(p + 8, g, 16);
    b->gradient = (size_t)(p - b->data);
    b->stops = count;
}

void vxui_gradient_stop(vxui_buffer *b, uint32_t index, float location, vxui_color light, vxui_color dark) {
    if (b->gradient == 0 || index >= b->stops) fail("gradient stop out of range");
    uint8_t *p = b->data + b->gradient + 24 + 48 * (size_t)index;
    memcpy(p, &location, 4);
    put_color(p + 4, &light);
    put_color(p + 24, &dark);
}

void vxui_set_bytes(vxui_buffer *b, uint32_t id, uint16_t prop, const uint8_t *data, int64_t len) {
    if (len < 0 || (uint64_t)len > UINT32_MAX) fail("patch bytes too long");
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_bytes, 0, id, prop, 4 + (size_t)len);
    put32(p, (uint32_t)len);
    if (len > 0) memcpy(p + 4, data, (size_t)len);
}

void vxui_set_strings(vxui_buffer *b, uint32_t id, uint16_t prop, const uint8_t *data, int64_t len) {
    if (len < 0 || (uint64_t)len > UINT32_MAX) fail("patch strings too long");
    if (len > 0 && data[len - 1] != 0) fail("patch strings not NUL-terminated");
    uint32_t count = 0;
    for (int64_t i = 0; i < len; i++) count += data[i] == 0;
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_strings, 0, id, prop, 8 + (size_t)len);
    put32(p, count);
    put32(p + 4, (uint32_t)len);
    if (len > 0) memcpy(p + 8, data, (size_t)len);
}

void vxui_set_enum(vxui_buffer *b, uint32_t id, uint16_t prop, uint32_t c) {
    put32(append(b, VXUI_OP_set, VXUI_VALUE_enum, 0, id, prop, 4), c);
}

void vxui_set_range(vxui_buffer *b, uint32_t id, uint16_t prop, int64_t start, int64_t end) {
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_range, 0, id, prop, 16);
    memcpy(p, &start, 8);
    memcpy(p + 8, &end, 8);
}

void vxui_set_vector(vxui_buffer *b, uint32_t id, uint16_t prop, double x, double y) {
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_vector, 0, id, prop, 16);
    memcpy(p, &x, 8);
    memcpy(p + 8, &y, 8);
}

void vxui_set_insets(vxui_buffer *b, uint32_t id, uint16_t prop, double top, double leading, double bottom,
                     double trailing) {
    uint8_t *p = append(b, VXUI_OP_set, VXUI_VALUE_insets, 0, id, prop, 32);
    memcpy(p, &top, 8);
    memcpy(p + 8, &leading, 8);
    memcpy(p + 16, &bottom, 8);
    memcpy(p + 24, &trailing, 8);
}

void vxui_set_frame(vxui_buffer *b, uint32_t id, double x, double y, double width, double height) {
    uint8_t *p = append(b, VXUI_OP_frame, VXUI_VALUE_none, 0, id, 0, 32);
    memcpy(p, &x, 8);
    memcpy(p + 8, &y, 8);
    memcpy(p + 16, &width, 8);
    memcpy(p + 24, &height, 8);
}

void vxui_set_event(vxui_buffer *b, uint32_t id, uint16_t kind, bool on) {
    append(b, VXUI_OP_event, VXUI_VALUE_none, on ? VXUI_EVENT_ON : 0, id, kind, 0);
}

void vxui_intern(vxui_buffer *b, uint32_t number, const char *name) {
    append_string(b, VXUI_OP_intern, 0, number, name, strlen(name));
}

void vxui_command_string(vxui_buffer *b, uint32_t id, uint32_t command, const char *s) {
    append_string(b, VXUI_OP_command, id, command, s, strlen(s));
}

void vxui_command_none(vxui_buffer *b, uint32_t id, uint32_t command) {
    append(b, VXUI_OP_command, VXUI_VALUE_none, 0, id, command, 0);
}

void vxui_command_bytes(vxui_buffer *b, uint32_t id, uint32_t command, const uint8_t *data, int64_t len) {
    if (len < 0 || (uint64_t)len > UINT32_MAX) fail("patch bytes too long");
    uint8_t *p = append(b, VXUI_OP_command, VXUI_VALUE_bytes, 0, id, command, 4 + (size_t)len);
    put32(p, (uint32_t)len);
    if (len > 0) memcpy(p + 4, data, (size_t)len);
}

void vxui_command_vector(vxui_buffer *b, uint32_t id, uint32_t command, double x, double y, uint8_t flags) {
    uint8_t *p = append(b, VXUI_OP_command, VXUI_VALUE_vector, flags, id, command, 16);
    memcpy(p, &x, 8);
    memcpy(p + 8, &y, 8);
}

// Returns the payload size of the set record carrying the one tagged value
// in the [len] bytes at [v], and its value kind in [kind].
static size_t value_payload_size(const uint8_t *v, size_t len, uint8_t *kind) {
    if (len == 0 || !vxui_pvalue_valid(v, len)) fail("malformed platform value");
    *kind = v[0];
    switch (v[0]) {
    case VXUI_VALUE_none:
        return 0;
    case VXUI_VALUE_int:
    case VXUI_VALUE_float:
    case VXUI_VALUE_bool:
        return 8;
    case VXUI_VALUE_color:
        return 20;
    case VXUI_VALUE_string: {
        uint32_t n;
        memcpy(&n, v + 1, 4);
        return 4 + (size_t)n + 1;
    }
    case VXUI_VALUE_bytes: {
        uint32_t n;
        memcpy(&n, v + 1, 4);
        return 4 + (size_t)n;
    }
    default:
        if (len > UINT32_MAX) fail("platform value too long");
        return 4 + len;
    }
}

// Writes the payload of the one tagged value in the [len] bytes at [v] at
// [p], as [value_payload_size] sized it.
static void write_value_payload(uint8_t *p, const uint8_t *v, size_t len) {
    switch (v[0]) {
    case VXUI_VALUE_none:
        return;
    case VXUI_VALUE_int:
    case VXUI_VALUE_float:
        memcpy(p, v + 1, 8);
        return;
    case VXUI_VALUE_bool: {
        int64_t n = v[1];
        memcpy(p, &n, 8);
        return;
    }
    case VXUI_VALUE_color:
        memcpy(p, v + 1, 20);
        return;
    case VXUI_VALUE_string:
    case VXUI_VALUE_bytes: {
        uint32_t n;
        memcpy(&n, v + 1, 4);
        memcpy(p, v + 1, 4 + (size_t)n);
        return;
    }
    default:
        put32(p, (uint32_t)len);
        memcpy(p + 4, v, len);
        return;
    }
}

void vxui_platform_set(vxui_buffer *b, uint32_t id, uint32_t name, bool creation, const vxui_pvalue *w) {
    const uint8_t *v = vxui_pvalue_data(w);
    size_t len = (size_t)vxui_pvalue_size(w);
    uint8_t kind;
    size_t n = value_payload_size(v, len, &kind);
    uint8_t flags = VXUI_SET_NAMED | (creation ? VXUI_SET_CREATION : 0);
    write_value_payload(append(b, VXUI_OP_set, kind, flags, id, name, n), v, len);
}

void vxui_platform_set_item(vxui_buffer *b, uint32_t id, uint32_t collection, const char *key, const vxui_pvalue *w) {
    const uint8_t *v = vxui_pvalue_data(w);
    size_t len = (size_t)vxui_pvalue_size(w);
    size_t key_len = strlen(key);
    if (key_len > UINT32_MAX) fail("item key too long");
    uint8_t kind;
    size_t n = value_payload_size(v, len, &kind);
    size_t head = pad8(4 + key_len + 1);
    uint8_t *p = append(b, VXUI_OP_setItem, kind, 0, id, collection, head + n);
    put32(p, (uint32_t)key_len);
    memcpy(p + 4, key, key_len);
    write_value_payload(p + head, v, len);
}

void vxui_platform_remove_item(vxui_buffer *b, uint32_t id, uint32_t collection, const char *key) {
    append_string(b, VXUI_OP_removeItem, id, collection, key, strlen(key));
}

void vxui_platform_event(vxui_buffer *b, uint32_t id, uint32_t name, bool on) {
    append(b, VXUI_OP_event, VXUI_VALUE_none, (on ? VXUI_EVENT_ON : 0) | VXUI_EVENT_NAMED, id, name, 0);
}
