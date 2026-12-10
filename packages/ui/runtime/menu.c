// Encoded menus: the entries of a menu, depth first, as the VXUI_MENU
// entries of ops.inc lay them out.
#include "vxui.h"

#include <string.h>

enum {
    KINDS = 0
#define VXUI_MENU(name, since) | (1u << VXUI_MENU_##name)
#include "ops.inc"
};

enum {
    FLAGS = 0
#define VXUI_MENU_FLAG(name, since) | VXUI_MENU_FLAG_##name
#include "ops.inc"
};

// Reads a NUL-terminated string at [*pos] of the [len] bytes at [p] and
// moves [*pos] past it; NULL when it runs past the end.
static const char *read_string(const uint8_t *p, size_t len, size_t *pos) {
    const uint8_t *end = memchr(p + *pos, 0, len - *pos);
    if (end == NULL) return NULL;
    const char *s = (const char *)(p + *pos);
    *pos = (size_t)(end - p) + 1;
    return s;
}

static bool valid_utf8(const char *s) {
    const uint8_t *u = (const uint8_t *)s;
    while (*u != 0) {
        size_t extra = *u < 0x80 ? 0 : (*u & 0xe0) == 0xc0 ? 1 : (*u & 0xf0) == 0xe0 ? 2 : (*u & 0xf8) == 0xf0 ? 3 : 9;
        if (extra == 9 || (extra == 1 && *u < 0xc2) || (extra == 3 && *u > 0xf4)) return false;
        for (size_t k = 1; k <= extra; k++) {
            if ((u[k] & 0xc0) != 0x80) return false;
        }
        u += extra + 1;
    }
    return true;
}

// Reads the entry at [*pos] into [out] and moves [*pos] past it; false when
// it is malformed.
static bool read_entry(const uint8_t *p, size_t len, size_t *pos, vxui_menu_entry *out) {
    if (len - *pos < 4) return false;
    out->kind = p[*pos];
    out->flags = p[*pos + 1];
    memcpy(&out->children, p + *pos + 2, 2);
    *pos += 4;
    if (out->kind > 31 || !(KINDS & (1u << out->kind)) || (out->flags & ~(unsigned)FLAGS)) return false;
    if (out->kind == VXUI_MENU_item && out->children != 0) return false;
    out->title = read_string(p, len, pos);
    if (out->title == NULL) return false;
    out->icon = read_string(p, len, pos);
    return out->icon != NULL && valid_utf8(out->title) && valid_utf8(out->icon);
}

int64_t vxui_menu_count(const uint8_t *p, int64_t len) {
    if (p == NULL || len < 4) return len == 0 ? 0 : -1;
    uint32_t count;
    memcpy(&count, p, 4);
    size_t pos = 4;
    // The entries still owed to each section or submenu open around the
    // entry read next, innermost last.
    uint16_t owed[64];
    int depth = 0;
    for (uint32_t i = 0; i < count; i++) {
        vxui_menu_entry e;
        if (!read_entry(p, (size_t)len, &pos, &e)) return -1;
        if (depth > 0) owed[depth - 1]--;
        if (e.children > 0) {
            if (depth == 64) return -1;
            owed[depth++] = e.children;
        }
        while (depth > 0 && owed[depth - 1] == 0) depth--;
    }
    if (pos != (size_t)len || depth != 0) return -1;
    return count;
}

vxui_menu_entry vxui_menu_get(const uint8_t *p, int64_t len, int64_t i) {
    vxui_menu_entry e = {VXUI_MENU_item, 0, 0, "", ""};
    if (p == NULL || len < 4 || i < 0) return e;
    uint32_t count;
    memcpy(&count, p, 4);
    if (i >= count) return e;
    size_t pos = 4;
    for (int64_t k = 0; k <= i; k++) {
        if (!read_entry(p, (size_t)len, &pos, &e)) return (vxui_menu_entry){VXUI_MENU_item, 0, 0, "", ""};
    }
    return e;
}
