// Lookup tables built from ops.def.
#include "vxui.h"

#include <stddef.h>

enum {
#define VXUI_KIND(name, mask, number, since) mask = 1u << (number),
#include "ops.def"
};

const char *vxui_op_name(uint16_t op) {
    switch (op) {
#define VXUI_OP(name, number, payload, since) \
    case (number): return #name;
#include "ops.def"
    default: return NULL;
    }
}

int vxui_op_payload(uint16_t op) {
    switch (op) {
#define VXUI_OP(name, number, payload, since) \
    case (number): return VXUI_PAYLOAD_##payload;
#include "ops.def"
    default: return -1;
    }
}

const char *vxui_value_name(uint8_t value) {
    switch (value) {
#define VXUI_VALUE(name, number, since) \
    case (number): return #name;
#include "ops.def"
    default: return NULL;
    }
}

const char *vxui_kind_name(uint16_t kind) {
    switch (kind) {
#define VXUI_KIND(name, mask, number, since) \
    case (number): return #name;
#include "ops.def"
    default: return NULL;
    }
}

const char *vxui_event_name(uint16_t kind) {
    switch (kind) {
#define VXUI_EVENT(name, number, kinds, since) \
    case (number): return #name;
#include "ops.def"
    default: return NULL;
    }
}

uint32_t vxui_event_kinds(uint16_t kind) {
    switch (kind) {
#define VXUI_EVENT(name, number, kinds, since) \
    case (number): return (kinds);
#include "ops.def"
    default: return 0;
    }
}

static const vxui_prop_info props[] = {
#define VXUI_PROP(name, number, value, kinds, layout, initial, since) \
    {#name, (number), VXUI_VALUE_##value, (layout), (kinds), initial, (since)},
#include "ops.def"
};

const vxui_prop_info *vxui_prop_lookup(uint16_t prop) {
    for (size_t i = 0; i < sizeof props / sizeof props[0]; i++) {
        if (props[i].number == prop) return &props[i];
    }
    return NULL;
}

bool vxui_abi_compatible(uint32_t backend, uint32_t core) {
    return (backend >> 16) == (core >> 16) && (backend & 0xffffu) >= (core & 0xffffu);
}
