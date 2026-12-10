// Lookup tables built from ops.inc.
#include "vxui.h"

#include <stddef.h>

enum {
#define VXUI_KIND(name, mask, since) mask = 1u << VXUI_KIND_##name,
#include "ops.inc"
};

const char *vxui_op_name(uint16_t op) {
    switch (op) {
#define VXUI_OP(name, payload, since) \
    case VXUI_OP_##name: return #name;
#include "ops.inc"
    default: return NULL;
    }
}

int vxui_op_payload(uint16_t op) {
    switch (op) {
#define VXUI_OP(name, payload, since) \
    case VXUI_OP_##name: return VXUI_PAYLOAD_##payload;
#include "ops.inc"
    default: return -1;
    }
}

const char *vxui_value_name(uint8_t value) {
    switch (value) {
#define VXUI_VALUE(name, since) \
    case VXUI_VALUE_##name: return #name;
#include "ops.inc"
    default: return NULL;
    }
}

const char *vxui_kind_name(uint16_t kind) {
    switch (kind) {
#define VXUI_KIND(name, mask, since) \
    case VXUI_KIND_##name: return #name;
#include "ops.inc"
    default: return NULL;
    }
}

const char *vxui_event_name(uint16_t kind) {
    switch (kind) {
#define VXUI_EVENT(name, kinds, since) \
    case VXUI_EVENT_##name: return #name;
#include "ops.inc"
    default: return NULL;
    }
}

uint32_t vxui_event_kinds(uint16_t kind) {
    switch (kind) {
#define VXUI_EVENT(name, kinds, since) \
    case VXUI_EVENT_##name: return (kinds);
#include "ops.inc"
    default: return 0;
    }
}

static const vxui_prop_info props[] = {
#define VXUI_PROP(name, value, kinds, layout, initial, since) \
    {#name, VXUI_PROP_##name, VXUI_VALUE_##value, (layout), (kinds), initial, (since)},
#include "ops.inc"
};

const vxui_prop_info *vxui_prop_lookup(uint16_t prop) {
    for (size_t i = 0; i < sizeof props / sizeof props[0]; i++) {
        if (props[i].number == prop) return &props[i];
    }
    return NULL;
}

uint8_t vxui_prop_value_kind(uint16_t prop) {
    const vxui_prop_info *info = vxui_prop_lookup(prop);
    return info != NULL ? info->value : VXUI_VALUE_none;
}

bool vxui_abi_compatible(uint32_t backend, uint32_t core) {
    return (backend >> 16) == (core >> 16) && (backend & 0xffffu) >= (core & 0xffffu);
}

bool vxui_value_fits(uint8_t prop, uint8_t value) {
    return prop == value || (prop == VXUI_VALUE_color && (value == VXUI_VALUE_dynamicColor || value == VXUI_VALUE_gradient));
}

const char *vxui_case_name(uint16_t prop, uint32_t c) {
#define VXUI_CASE(property, name, since) \
    if (prop == VXUI_PROP_##property && c == VXUI_CASE_##property##_##name) return #name;
#include "ops.inc"
    return NULL;
}

const char *vxui_command_name(uint32_t command) {
    switch (command) {
#define VXUI_COMMAND(name, since) \
    case VXUI_COMMAND_##name: return #name;
#include "ops.inc"
    default: return NULL;
    }
}
