// The C interface between the Vex UI core and its backends: the patch buffer
// and its writer, the shared decoder, native ids, and the entry points a host
// or backend calls on the main thread.
#ifndef VXUI_H
#define VXUI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
#error "the patch buffer is little-endian and only little-endian targets are supported"
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define VXUI_VERSION(major, minor) enum { VXUI_ABI_MAJOR = (major), VXUI_ABI_MINOR = (minor) };
#include "ops.inc"

// The ABI version, major << 16 | minor.
#define VXUI_ABI (((uint32_t)VXUI_ABI_MAJOR << 16) | (uint32_t)VXUI_ABI_MINOR)

// A patch operation.
typedef enum {
#define VXUI_OP(name, number, payload, since) VXUI_OP_##name = (number),
#include "ops.inc"
} vxui_op;

// The kind of value a record's payload holds.
typedef enum {
#define VXUI_VALUE(name, number, since) VXUI_VALUE_##name = (number),
#include "ops.inc"
} vxui_value;

// A kind of native view.
typedef enum {
#define VXUI_KIND(name, mask, number, since) VXUI_KIND_##name = (number),
#include "ops.inc"
} vxui_kind;

// A property of a native view.
typedef enum {
#define VXUI_PROP(name, number, value, kinds, layout, initial, since) VXUI_PROP_##name = (number),
#include "ops.inc"
} vxui_prop;

// A kind of event a backend sends.
typedef enum {
#define VXUI_EVENT(name, number, kinds, since) VXUI_EVENT_##name = (number),
#include "ops.inc"
} vxui_event_kind;

// The phase of a continuous event; discrete events have phase 0.
typedef enum {
#define VXUI_PHASE(name, number, since) VXUI_PHASE_##name = (number),
#include "ops.inc"
} vxui_phase;

// A colour the platform resolves, so it follows light and dark; 0 is fixed.
typedef enum {
#define VXUI_COLOR(name, number, since) VXUI_COLOR_##name = (number),
#include "ops.inc"
} vxui_semantic_color;

// A one-off action of a command record.
typedef enum {
#define VXUI_COMMAND(name, number, since) VXUI_COMMAND_##name = (number),
#include "ops.inc"
} vxui_command;

// The cases of the enumerated properties, as VXUI_CASE_<property>_<name>.
typedef enum {
#define VXUI_CASE(property, name, number, since) VXUI_CASE_##property##_##name = (number),
#include "ops.inc"
} vxui_case;

// The bits of an encoded span's attributes, as VXUI_SPAN_<name>.
typedef enum {
#define VXUI_SPAN(name, bit, since) VXUI_SPAN_##name = 1u << (bit),
#include "ops.inc"
} vxui_span_attribute;

// The kinds of an encoded menu's entries, as VXUI_MENU_<name>.
typedef enum {
#define VXUI_MENU(name, number, since) VXUI_MENU_##name = (number),
#include "ops.inc"
} vxui_menu_kind;

// The bits of an encoded menu entry's flags, as VXUI_MENU_FLAG_<name>.
typedef enum {
#define VXUI_MENU_FLAG(name, bit, since) VXUI_MENU_FLAG_##name = 1u << (bit),
#include "ops.inc"
} vxui_menu_flag;

// The shape of an op's payload.
typedef enum {
    VXUI_PAYLOAD_NONE,   // nothing after the header
    VXUI_PAYLOAD_VALUE,  // one value of the kind in the header's value field
    VXUI_PAYLOAD_ANCHOR, // a uint32 anchor id, padded to 8 bytes
    VXUI_PAYLOAD_RECT,   // x, y, width and height as float64
    VXUI_PAYLOAD_ITEM,   // a key as a string payload, padded to 8, then one value of the kind in the header's value field
} vxui_payload;

// The event flag bit of an event record that switches the event on.
#define VXUI_EVENT_ON 1u
// The event flag bit of an event record whose arg is the interned name of
// a platform view's event.
#define VXUI_EVENT_NAMED 2u
// The flag bit of a set record whose arg is the interned name of a platform
// view's property.
#define VXUI_SET_NAMED 1u
// The flag bit, with VXUI_SET_NAMED, of a set record of a creation
// property, which follows the platform view's create.
#define VXUI_SET_CREATION 2u

// One change of a listUpdate command's payload, which is a uint32 count
// followed by that many changes. The changes of one payload are a batch:
// removes name items by their index before the batch, inserts and the
// targets of moves by their index after it, as a platform's batch updates
// take them. A batch that starts with VXUI_LIST_SECTIONS replaces the
// list's whole data and holds no removes, inserts or moves.
typedef struct {
    uint32_t kind;    // a VXUI_LIST_ value
    int32_t section;  // the section the change is in
    int32_t item;     // the item: its old index for a remove or a move, its new one for an insert; the count for VXUI_LIST_COUNT; the section count for VXUI_LIST_SECTIONS
    int32_t to;       // the new index of a moved item; 0 for the others
} vxui_list_change;

// The kinds of vxui_list_change.
#define VXUI_LIST_SECTIONS 1u // the list has [item] sections, each empty until a VXUI_LIST_COUNT
#define VXUI_LIST_COUNT 2u    // section [section] holds [item] items
#define VXUI_LIST_REMOVE 3u   // the item [item] of [section] is removed
#define VXUI_LIST_INSERT 4u   // an item is inserted at [item] in [section]
#define VXUI_LIST_MOVE 5u     // the item [item] of [section] moves to [to]

// What a list bind interrupted, when a backend called it from inside a call
// of the core into the backend: the re-entry guard.
#define VXUI_GUARD_NONE 0
#define VXUI_GUARD_APPLY 1
#define VXUI_GUARD_MEASURE_TEXT 2
#define VXUI_GUARD_MEASURE_CONTROL 3
#define VXUI_GUARD_REQUEST_FRAME 4
#define VXUI_GUARD_MEASURE_SCREEN 5

// The flag bit of a scrollTo or scrollToItem command that animates the
// scroll.
#define VXUI_SCROLL_ANIMATED 1u
// The flag bits of a scrollToItem command that place the item in the middle
// of the list's visible area or at its bottom, at most one of them; its top
// without.
#define VXUI_SCROLL_CENTER 2u
#define VXUI_SCROLL_BOTTOM 4u

// The flag bit of a textChange event sent while a composition is open.
#define VXUI_EVENT_COMPOSING 1u

// The bits of vxui_environment.flags.
#define VXUI_ENV_REDUCE_MOTION 1u        // the user asked for less motion
#define VXUI_ENV_BOLD_TEXT 2u            // the user asked for bold text
#define VXUI_ENV_REDUCE_TRANSPARENCY 4u  // the user asked for fewer translucent surfaces
#define VXUI_ENV_DIFFERENTIATE 8u        // the user asked for shapes as well as colours to tell states apart

// The bits of an id that index the id table; the top 8 bits are its generation.
#define VXUI_ID_INDEX 0xffffffu

// The header at the start of every patch buffer.
typedef struct {
    uint32_t abi;      // VXUI_ABI of the writer
    uint32_t size;     // the whole buffer in bytes, this header included
    uint32_t count;    // the number of records
    uint32_t reserved; // 0
} vxui_buffer_header;

// The header of every record, followed by its payload.
typedef struct {
    uint16_t op;   // vxui_op
    uint8_t value; // vxui_value: the kind of payload
    uint8_t flags;
    uint32_t size; // the whole record in bytes, a multiple of 8
    uint32_t id;
    uint32_t arg;
} vxui_record;

// A colour in extended sRGB, with the semantic colour that replaces it when
// it isn't 0.
typedef struct {
    float r, g, b, a;
    uint32_t semantic;
} vxui_color;

// A colour shown in light mode and another shown in dark mode.
typedef struct {
    vxui_color light, dark;
} vxui_dynamic_color;

// A gradient as a record carries it: its kind, stop count and four numbers
// of geometry, with its stops left in the buffer for
// [vxui_gradient_stop_at].
typedef struct {
    uint32_t kind;   // 0 linear, 1 radial, 2 angular
    uint32_t count;  // the number of stops
    float geometry[4];
    const uint8_t *stops; // inside the buffer, 48 bytes each
} vxui_gradient;

// A frame relative to the nearest native ancestor.
typedef struct {
    double x, y, width, height;
} vxui_rect;

// A start and an end, such as a selection's UTF-8 offsets.
typedef struct {
    int64_t start, end;
} vxui_range;

// Two lengths, such as an offset.
typedef struct {
    double x, y;
} vxui_vector;

// Four lengths inset from the edges of a rectangle, leading and trailing
// rather than left and right.
typedef struct {
    double top, leading, bottom, trailing;
} vxui_insets;

// The facts ops.inc gives about a property.
typedef struct {
    const char *name;
    uint16_t number;
    uint8_t value;      // vxui_value
    uint8_t layout;     // 1 when a change affects layout
    uint32_t kinds;     // a bit (1 << kind) for each native kind that takes it
    const char *initial; // the default, in text form
    uint32_t since;     // the ABI version that added it
} vxui_prop_info;

// Returns the name of [op], or NULL when ops.inc has no such op.
const char *vxui_op_name(uint16_t op);
// Returns the payload shape of [op], or -1 when ops.inc has no such op.
int vxui_op_payload(uint16_t op);
// Returns the name of the value kind [value], or NULL when it is unknown.
const char *vxui_value_name(uint8_t value);
// Returns the name of the native kind [kind], or NULL when it is unknown.
const char *vxui_kind_name(uint16_t kind);
// Returns the name of the event kind [kind], or NULL when it is unknown.
const char *vxui_event_name(uint16_t kind);
// Returns the bits of the native kinds that send the event [kind], or 0 when it is unknown.
uint32_t vxui_event_kinds(uint16_t kind);
// Returns what ops.inc says about the property [prop], or NULL when it is unknown.
const vxui_prop_info *vxui_prop_lookup(uint16_t prop);
// Returns the value kind of the property [prop], or VXUI_VALUE_none when it is unknown.
uint8_t vxui_prop_value_kind(uint16_t prop);
// Returns whether a property whose value kind is [prop] takes a value of
// kind [value]: the same kind, or a dynamic colour or gradient for a
// colour.
bool vxui_value_fits(uint8_t prop, uint8_t value);
// Returns the name of the case [c] of the enumerated property [prop], or NULL
// when ops.inc has no such case.
const char *vxui_case_name(uint16_t prop, uint32_t c);
// Returns the name of the command [command], or NULL when it is unknown.
const char *vxui_command_name(uint32_t command);
// Returns whether a backend of version [backend] can apply buffers of a core
// of version [core]: the same major and a minor at least the core's.
bool vxui_abi_compatible(uint32_t backend, uint32_t core);

// The writer: a growable buffer holding one frame's records.
typedef struct vxui_buffer vxui_buffer;

// Returns a new, empty buffer; stops the program when memory runs out.
vxui_buffer *vxui_buffer_new(void);
// Frees [b] and its memory.
void vxui_buffer_free(vxui_buffer *b);
// Empties [b] for the next frame, keeping its memory.
void vxui_buffer_reset(vxui_buffer *b);
// Returns the bytes of [b], header included, valid until the next write or reset.
const uint8_t *vxui_buffer_data(const vxui_buffer *b);
// Returns the size of [b] in bytes, header included.
int64_t vxui_buffer_size(const vxui_buffer *b);
// Returns the number of records in [b].
int64_t vxui_buffer_count(const vxui_buffer *b);

// Appends a create record for a view [id] of the native [kind].
void vxui_create(vxui_buffer *b, uint32_t id, uint16_t kind);
// Appends a create record for a platform view [id] made by [factory].
void vxui_create_platform(vxui_buffer *b, uint32_t id, const char *factory);
// Appends a destroy record for [id] and its descendants.
void vxui_destroy(vxui_buffer *b, uint32_t id);
// Appends an insert of [id] into [parent] before [anchor], or last for anchor 0.
void vxui_insert(vxui_buffer *b, uint32_t id, uint32_t parent, uint32_t anchor);
// Appends a move of [id] within [parent] before [anchor], or last for anchor 0.
void vxui_move(vxui_buffer *b, uint32_t id, uint32_t parent, uint32_t anchor);
// Appends a set of the integer property [prop] of [id].
void vxui_set_int(vxui_buffer *b, uint32_t id, uint16_t prop, int64_t v);
// Appends a set of the float property [prop] of [id].
void vxui_set_float(vxui_buffer *b, uint32_t id, uint16_t prop, double v);
// Appends a set of the boolean property [prop] of [id].
void vxui_set_bool(vxui_buffer *b, uint32_t id, uint16_t prop, bool v);
// Appends a set of the string property [prop] of [id] to the NUL-terminated UTF-8 [s].
void vxui_set_string(vxui_buffer *b, uint32_t id, uint16_t prop, const char *s);
// Appends a set of the string property [prop] of [id] to [len] bytes of UTF-8 at [s].
void vxui_set_string_n(vxui_buffer *b, uint32_t id, uint16_t prop, const char *s, size_t len);
// Appends a set of the colour property [prop] of [id].
void vxui_set_color(vxui_buffer *b, uint32_t id, uint16_t prop, vxui_color c);
// Appends a set of the colour property [prop] of [id] to [light] in light
// mode and [dark] in dark mode.
void vxui_set_dynamic_color(vxui_buffer *b, uint32_t id, uint16_t prop, vxui_color light, vxui_color dark);
// Appends a set of the colour property [prop] of [id] to a gradient of
// [kind] with [count] stops, all clear until [vxui_gradient_stop] sets them,
// and the geometry [x0], [y0], [x1] and [y1] that ops.inc describes.
void vxui_set_gradient(vxui_buffer *b, uint32_t id, uint16_t prop, uint32_t kind, uint32_t count, float x0, float y0,
                       float x1, float y1);
// Sets the stop [index] of the gradient [vxui_set_gradient] appended last
// to [location], [light] in light mode and [dark] in dark mode.
void vxui_gradient_stop(vxui_buffer *b, uint32_t index, float location, vxui_color light, vxui_color dark);
// Appends a set of the bytes property [prop] of [id] to [len] bytes at [p].
void vxui_set_bytes(vxui_buffer *b, uint32_t id, uint16_t prop, const uint8_t *p, int64_t len);
// Appends a set of the strings property [prop] of [id] to the [len] bytes at
// [p]: each string's UTF-8 followed by a NUL.
void vxui_set_strings(vxui_buffer *b, uint32_t id, uint16_t prop, const uint8_t *p, int64_t len);
// Appends a set of the enumerated property [prop] of [id] to case [c].
void vxui_set_enum(vxui_buffer *b, uint32_t id, uint16_t prop, uint32_t c);
// Appends a set of the range property [prop] of [id] to [start] and [end].
void vxui_set_range(vxui_buffer *b, uint32_t id, uint16_t prop, int64_t start, int64_t end);
// Appends a set of the vector property [prop] of [id] to [x] and [y].
void vxui_set_vector(vxui_buffer *b, uint32_t id, uint16_t prop, double x, double y);
// Appends a set of the insets property [prop] of [id].
void vxui_set_insets(vxui_buffer *b, uint32_t id, uint16_t prop, double top, double leading, double bottom,
                     double trailing);
// Appends the frame of [id].
void vxui_set_frame(vxui_buffer *b, uint32_t id, double x, double y, double width, double height);
// Appends a record switching the event [kind] of [id] on or off.
void vxui_set_event(vxui_buffer *b, uint32_t id, uint16_t kind, bool on);
// Appends a record interning [name] as [number].
void vxui_intern(vxui_buffer *b, uint32_t number, const char *name);
// Appends a command record running [command] on [id], or on the window for
// id 0, with the NUL-terminated UTF-8 [s].
void vxui_command_string(vxui_buffer *b, uint32_t id, uint32_t command, const char *s);
// Appends a command record running [command] on [id], or on the window for
// id 0, with no payload.
void vxui_command_none(vxui_buffer *b, uint32_t id, uint32_t command);
// Appends a command record running [command] on [id] with [len] bytes at
// [data].
void vxui_command_bytes(vxui_buffer *b, uint32_t id, uint32_t command, const uint8_t *data, int64_t len);
// Appends a command record running [command] on [id] with the vector [x],
// [y] and [flags] in the record's flags.
void vxui_command_vector(vxui_buffer *b, uint32_t id, uint32_t command, double x, double y, uint8_t flags);

// A record read by the decoder, its payload decoded in place.
typedef struct {
    uint16_t op;
    uint8_t value;
    uint8_t flags;
    uint32_t size;
    uint32_t id;
    uint32_t arg;
    union {
        int64_t i;
        double f;
        bool b;
        uint32_t e;
        uint32_t anchor;
        vxui_color color; // also the light colour of a dynamic colour
        vxui_dynamic_color dynamic;
        vxui_gradient gradient;
        vxui_rect rect;
        vxui_range range;
        vxui_vector vector;
        vxui_insets insets;
        struct {
            const char *data; // NUL-terminated, inside the buffer
            uint32_t len;
        } str;
        struct {
            const uint8_t *data; // inside the buffer
            uint32_t len;
        } bytes;
        struct {
            const char *data; // each string NUL-terminated, one after another, inside the buffer
            uint32_t len;     // the bytes of all of them, NULs included
            uint32_t count;
        } strings;
    } as;
    // The key of a setItem record, NUL-terminated inside the buffer; NULL
    // for other records.
    const char *key;
    uint32_t key_len;
} vxui_decoded;

// Decoder results.
typedef enum {
    VXUI_DECODE_ERROR = -1,  // the buffer is malformed; see the decoder's error
    VXUI_DECODE_END = 0,     // every record was read
    VXUI_DECODE_RECORD = 1,  // a record was read
    VXUI_DECODE_UNKNOWN = 2, // a record of an op or value kind this build doesn't know, skipped by its size
} vxui_decode_status;

// A reader over one patch buffer that checks every record it returns.
typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t pos;
    uint32_t abi;
    uint32_t count;
    uint32_t seen;
    const char *error;
} vxui_decoder;

// Starts [d] on the [len] bytes at [buf]; false, with the reason in [d]'s
// error, when the buffer header is malformed or of another major version.
bool vxui_decoder_init(vxui_decoder *d, const uint8_t *buf, size_t len);
// A writer of platform values, described below.
typedef struct vxui_pvalue vxui_pvalue;

// Appends a set of the platform view property named [name] of [id] to the
// one tagged value [w] holds; a creation property when [creation].
void vxui_platform_set(vxui_buffer *b, uint32_t id, uint32_t name, bool creation, const vxui_pvalue *w);
// Appends a setItem of [key] in the collection named [collection] of the
// platform view [id] to the one tagged value [w] holds.
void vxui_platform_set_item(vxui_buffer *b, uint32_t id, uint32_t collection, const char *key,
                            const vxui_pvalue *w);
// Appends a removeItem of [key] from the collection named [collection] of
// the platform view [id].
void vxui_platform_remove_item(vxui_buffer *b, uint32_t id, uint32_t collection, const char *key);
// Appends a record switching the event named [name] of the platform view
// [id] on or off.
void vxui_platform_event(vxui_buffer *b, uint32_t id, uint32_t name, bool on);

// Platform values: the tagged encoding of list and record payloads and of
// platform view events. Each value is a byte tag, a vxui_value, followed
// by none: nothing; int: int64; float: float64; bool: one byte, 0 or 1;
// string and bytes: a uint32 byte count and the bytes; color: four float32
// and a uint32 semantic colour; list: a uint32 count and that many values;
// record: a uint32 count and that many entries, each a key as a string
// without its tag and a value. Numbers are little-endian and unaligned.
// Returns a new, empty platform value writer.
vxui_pvalue *vxui_pvalue_new(void);
// Frees [w].
void vxui_pvalue_free(vxui_pvalue *w);
// Empties [w], keeping its memory.
void vxui_pvalue_reset(vxui_pvalue *w);
// Appends a value of each kind to [w]; a list or record is followed by its
// [count] values, a record's each after its key.
void vxui_pvalue_none(vxui_pvalue *w);
void vxui_pvalue_int(vxui_pvalue *w, int64_t v);
void vxui_pvalue_float(vxui_pvalue *w, double v);
void vxui_pvalue_bool(vxui_pvalue *w, bool v);
void vxui_pvalue_string(vxui_pvalue *w, const char *s);
void vxui_pvalue_string_n(vxui_pvalue *w, const char *s, size_t len);
void vxui_pvalue_color(vxui_pvalue *w, vxui_color c);
void vxui_pvalue_bytes(vxui_pvalue *w, const uint8_t *p, int64_t len);
void vxui_pvalue_list(vxui_pvalue *w, int64_t count);
void vxui_pvalue_record(vxui_pvalue *w, int64_t count);
// Appends a record entry's key to [w].
void vxui_pvalue_key(vxui_pvalue *w, const char *key);
void vxui_pvalue_key_n(vxui_pvalue *w, const char *key, size_t len);
// Returns the bytes [w] holds, valid until its next write.
const uint8_t *vxui_pvalue_data(const vxui_pvalue *w);
// Returns the number of bytes [w] holds.
int64_t vxui_pvalue_size(const vxui_pvalue *w);
// Returns whether the [len] bytes at [p] hold exactly one well-formed
// platform value, its strings and keys valid UTF-8.
bool vxui_pvalue_valid(const uint8_t *p, size_t len);

// A reader over the platform values of a payload, for callers that walk
// them one at a time, such as Vex.
typedef struct vxui_pvalue_reader vxui_pvalue_reader;

// Returns a reader over the [len] bytes at [p], which must outlive it.
vxui_pvalue_reader *vxui_pvalue_reader_new(const uint8_t *p, int64_t len);
// Frees [r].
void vxui_pvalue_reader_free(vxui_pvalue_reader *r);
// Reads the next value's tag and scalar; returns the tag, or -1 at the end
// or on malformed bytes.
int32_t vxui_pvalue_next(vxui_pvalue_reader *r);
// Reads the next record entry's key, NUL-terminated, valid until the next
// read; NULL on malformed bytes.
const char *vxui_pvalue_next_key(vxui_pvalue_reader *r);
// Returns the scalar of the value read last.
int64_t vxui_pvalue_get_int(const vxui_pvalue_reader *r);
double vxui_pvalue_get_float(const vxui_pvalue_reader *r);
bool vxui_pvalue_get_bool(const vxui_pvalue_reader *r);
vxui_color vxui_pvalue_get_color(const vxui_pvalue_reader *r);
// Returns the string of the value read last, NUL-terminated, valid until
// the next read.
const char *vxui_pvalue_get_string(const vxui_pvalue_reader *r);
// Returns the bytes of the value read last, valid while the payload is.
const uint8_t *vxui_pvalue_get_bytes(const vxui_pvalue_reader *r);
// Returns the byte count of the string or bytes, or the count of the list
// or record, read last.
int64_t vxui_pvalue_get_count(const vxui_pvalue_reader *r);

// Reads the next record of [d] into [r]. After an error every later call
// returns the error again.
vxui_decode_status vxui_decode_next(vxui_decoder *d, vxui_decoded *r);
// Reads the stop [i] of [g], a decoded gradient: its [location] and its
// [light] and [dark] colours.
void vxui_gradient_stop_at(const vxui_gradient *g, uint32_t i, float *location, vxui_color *light, vxui_color *dark);

// A heap-allocated decoder for callers that can't hold a vxui_decoder, such as Vex.
typedef struct vxui_reader vxui_reader;

// Returns a reader over the [len] bytes at [buf], which must outlive it; a
// malformed header makes its first read an error.
vxui_reader *vxui_reader_new(const uint8_t *buf, int64_t len);
// Frees [r].
void vxui_reader_free(vxui_reader *r);
// Reads the next record; returns a vxui_decode_status.
int32_t vxui_reader_next(vxui_reader *r);
// Returns the header of the record read last.
vxui_record vxui_reader_record(const vxui_reader *r);
// Returns the integer payload of the record read last.
int64_t vxui_reader_int(const vxui_reader *r);
// Returns the float payload of the record read last.
double vxui_reader_float(const vxui_reader *r);
// Returns the boolean payload of the record read last.
bool vxui_reader_bool(const vxui_reader *r);
// Returns the enum case payload of the record read last.
uint32_t vxui_reader_enum(const vxui_reader *r);
// Returns the anchor of the insert or move read last.
uint32_t vxui_reader_anchor(const vxui_reader *r);
// Returns the colour payload of the record read last, the light one of a
// dynamic colour.
vxui_color vxui_reader_color(const vxui_reader *r);
// Returns the dark colour of the dynamic colour payload read last.
vxui_color vxui_reader_dark_color(const vxui_reader *r);
// Returns the kind of the gradient the record holds, or 0.
uint32_t vxui_reader_gradient_kind(const vxui_reader *r);
// Returns the number of stops of the gradient the record holds, or 0.
int64_t vxui_reader_gradient_count(const vxui_reader *r);
// Returns the number [i], 0 to 3, of the gradient's geometry, or 0.
double vxui_reader_gradient_geometry(const vxui_reader *r, int64_t i);
// Returns the location of the gradient's stop [i], or 0.
double vxui_reader_gradient_location(const vxui_reader *r, int64_t i);
// Returns the light colour of the gradient's stop [i], or clear.
vxui_color vxui_reader_gradient_color(const vxui_reader *r, int64_t i);
// Returns the dark colour of the gradient's stop [i], or clear.
vxui_color vxui_reader_gradient_dark_color(const vxui_reader *r, int64_t i);
// Returns the frame of the frame record read last.
vxui_rect vxui_reader_rect(const vxui_reader *r);
// Returns the range payload of the record read last.
vxui_range vxui_reader_range(const vxui_reader *r);
// Returns the vector payload of the record read last.
vxui_vector vxui_reader_vector(const vxui_reader *r);
// Returns the insets payload of the record read last.
vxui_insets vxui_reader_insets(const vxui_reader *r);
// Returns the NUL-terminated string payload of the record read last, or "".
const char *vxui_reader_string(const vxui_reader *r);
// Returns the bytes payload of the record read last, or NULL.
const uint8_t *vxui_reader_bytes(const vxui_reader *r);
// Returns the number of strings in the strings payload read last.
int64_t vxui_reader_strings_count(const vxui_reader *r);
// Returns string [i] of the strings payload read last, or "".
const char *vxui_reader_strings_at(const vxui_reader *r, int64_t i);
// Returns the byte count of the string, bytes, list or record payload read
// last; a list or record payload's bytes are one tagged platform value.
int64_t vxui_reader_length(const vxui_reader *r);
// Returns the bytes of the list or record payload read last, or NULL.
const uint8_t *vxui_reader_value_bytes(const vxui_reader *r);
// Returns the key of the setItem record read last, or "".
const char *vxui_reader_key(const vxui_reader *r);
// Returns why the last read failed, or "" when it didn't.
const char *vxui_reader_error(const vxui_reader *r);

// The native id allocator: 24 bits of index, 8 of generation.
typedef struct vxui_ids vxui_ids;

// Returns a new allocator with no live ids.
vxui_ids *vxui_ids_new(void);
// Frees [t].
void vxui_ids_delete(vxui_ids *t);
// Returns a new id, reusing the lowest free index with its generation bumped;
// never 0. Stops the program when every index is live.
uint32_t vxui_id_alloc(vxui_ids *t);
// Frees [id], whose index is reused only after the next vxui_ids_commit;
// false when [id] isn't live.
bool vxui_id_free(vxui_ids *t, uint32_t id);
// Returns whether [id] is live with its generation.
bool vxui_id_live(const vxui_ids *t, uint32_t id);
// Makes the indexes freed since the last commit reusable.
void vxui_ids_commit(vxui_ids *t);
// Returns the number of live ids.
int64_t vxui_ids_live_count(const vxui_ids *t);

// One run of encoded spans, decoded.
typedef struct {
    uint32_t start, end;  // UTF-8 offsets into the text
    uint32_t set;         // the VXUI_SPAN_ bits of the attributes it sets
    uint16_t weight;      // 100 to 900
    uint8_t design;       // as the fontDesign property numbers it
    uint8_t reserved;
    double size;
    vxui_color color, dark_color;
} vxui_span;

// Returns the number of spans in the [len] encoded bytes at [p], or -1 when
// they are malformed: truncated, out of order, past [text_len] bytes of text
// when that isn't negative, or with unknown attribute bits.
int64_t vxui_spans_count(const uint8_t *p, int64_t len, int64_t text_len);
// Returns span [i] of the [len] encoded bytes at [p], which must be well
// formed; a span with no attributes when [i] is out of range.
vxui_span vxui_spans_get(const uint8_t *p, int64_t len, int64_t i);
// Returns the NUL-terminated family of span [i], inside [p], or NULL when it
// sets none.
const char *vxui_spans_family(const uint8_t *p, int64_t len, int64_t i);

// Writes encoded spans.
typedef struct vxui_spans vxui_spans;

// Returns a new, empty spans writer; stops the program when memory runs out.
vxui_spans *vxui_spans_new(void);
// Frees [s].
void vxui_spans_free(vxui_spans *s);
// Empties [s], keeping its memory.
void vxui_spans_reset(vxui_spans *s);
// Appends [span], with the NUL-terminated [family] when its family bit is set.
void vxui_spans_add(vxui_spans *s, vxui_span span, const char *family);
// Returns the encoded bytes of [s], valid until the next write or reset.
const uint8_t *vxui_spans_data(const vxui_spans *s);
// Returns the size of the encoded bytes of [s].
int64_t vxui_spans_size(const vxui_spans *s);

// One entry of an encoded menu, decoded.
typedef struct {
    uint8_t kind;      // vxui_menu_kind
    uint8_t flags;     // VXUI_MENU_FLAG_ bits
    uint16_t children; // the entries directly inside a section or submenu
    const char *title; // NUL-terminated, inside the menu
    const char *icon;  // NUL-terminated, inside the menu; "" for none
} vxui_menu_entry;

// Returns the number of entries in the [len] bytes of an encoded menu at
// [p], or -1 when they are malformed: truncated, of an unknown kind or
// flag, not valid UTF-8, or with children past the end.
int64_t vxui_menu_count(const uint8_t *p, int64_t len);
// Returns entry [i] of the [len] bytes of an encoded menu at [p], which must
// be well formed; an item with an empty title when [i] is out of range.
vxui_menu_entry vxui_menu_get(const uint8_t *p, int64_t len, int64_t i);

// A size in points or dp.
typedef struct {
    double width, height;
} vxui_size;

// What to measure a text with.
typedef struct {
    double size;      // points or dp, text scale already applied
    uint32_t family;  // interned family name; 0 is the system font. The core
                      // sends families as spans, since it measures before the
                      // frame that would intern them is applied
    uint16_t weight;  // 100 to 900
    uint8_t italic;
    uint8_t wraps;    // 1 when width is set
    int32_t line_limit; // 0 for no limit
    uint8_t design;   // standard 0, serif 1, rounded 2, monospaced 3
    double width;     // the width to wrap at
    const uint8_t *spans; // encoded spans, or NULL for one style
    uint32_t spans_len;
} vxui_text_request;

// The number of text styles in vxui_environment.text_style_sizes.
#define VXUI_TEXT_STYLES 9

// The size and baselines of a measured text.
typedef struct {
    double width, height;
    double first_baseline, last_baseline;
    int32_t line_count;
} vxui_text_metrics;

// The window and the settings that views read.
typedef struct {
    double width, height, scale; // window in points or dp; pixels per point
    double safe_top, safe_left, safe_bottom, safe_right;
    double keyboard;             // overlap from the bottom edge
    double text_scale;           // 1 is the platform's default size
    uint8_t color_scheme;        // light, dark
    uint8_t contrast;            // standard, high
    uint8_t direction;           // leftToRight, rightToLeft
    uint8_t phase;               // active, inactive, background
    uint32_t flags;              // VXUI_ENV_ bits
    // The size of each text style at the user's text size: display, headline,
    // title, subtitle, body, callout, label, footnote and caption.
    double text_style_sizes[VXUI_TEXT_STYLES];
} vxui_environment;

// The size and safe area of a screen-like view, or of the container it is
// in, in points or dp.
typedef struct {
    double width, height;
    double safe_top, safe_left, safe_bottom, safe_right; // physical edges
} vxui_screen_geometry;

// An event a backend reports.
typedef struct {
    uint32_t id;    // native id with generation; 0 for the window
    uint16_t kind;  // vxui_event_kind
    uint8_t phase;  // vxui_phase; 0 if discrete
    uint8_t flags;  // textChange: VXUI_EVENT_COMPOSING while a composition is open
    double x, y;    // location in the view
    double dx, dy;  // translation, scroll offset
    double vx, vy;  // velocity per second
    double value;   // slider value, scale, ...
    int64_t start, end; // selection or composition, UTF-8 offsets
    int64_t serial; // text edit serial; interned name for platform events
    double time;    // monotonic seconds
} vxui_event;

// The functions a backend provides; any of them may be NULL to do nothing.
typedef struct {
    uint32_t abi;
    const char *name; // "headless", "ios", "android"
    void *ctx;
    void (*apply)(void *ctx, const uint8_t *buf, size_t len);
    vxui_text_metrics (*measure_text)(void *ctx, const vxui_text_request *r, const char *text, size_t len);
    vxui_size (*measure_control)(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal);
    void (*request_frame)(void *ctx);
    void (*release)(void *ctx);
    // Returns the geometry the platform will give a screen-like view of
    // [kind], described by the [len] bytes at [props] as for
    // measure_control, inside [container]: its bar's height and the status
    // bar come off its top inset.
    vxui_screen_geometry (*measure_screen)(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                           const vxui_screen_geometry *container);
} vxui_backend;

// Returns the backend in use before an attach and after a detach, which does nothing.
const vxui_backend *vxui_noop_backend(void);
// Returns the name of the backend in use.
const char *vxui_backend_name(void);

// Called by the host or backend, on the main thread.

// Attaches [b] with the first environment and locale and lets the core run its
// first frame, which mounts the root or, after a detach, replays the tree it
// kept; stops the program when [b]'s ABI version is incompatible. A backend
// already attached is detached first, as [vxui_detach] does, so a new window
// takes over from the old one.
void vxui_attach(const vxui_backend *b, const vxui_environment *env, const char *locale);
// Reports a new environment or locale.
void vxui_environment_changed(const vxui_environment *env, const char *locale);
// Delivers an event, with [len] bytes of UTF-8 [text] or NULL; an event that
// arrives during a frame is queued and delivered after it, in order. A
// platform view's event carries one tagged platform value in place of the
// text.
void vxui_send_event(const vxui_event *e, const char *text, size_t len);
// Returns the bytes of the text or platform value of the event being
// delivered, or NULL, valid while the core handles it.
const uint8_t *vxui_event_payload_data(void);
// Returns the byte count of the event payload being delivered.
int64_t vxui_event_payload_size(void);
// Runs the frame the core requested.
void vxui_frame(double time);

// Reports that the platform gave the screen-like view [id] the geometry
// [g], which differs from what measure_screen answered or last reported,
// such as after a rotation or a bar that changed. Called during the
// platform's layout pass, it is followed by vxui_frame, so no frame of the
// old layout shows; one that arrives during a call of the core into the
// backend waits for it to return, as events do.
void vxui_screen_changed(uint32_t id, const vxui_screen_geometry *g);

// Called by the backend from its list cell callbacks, on the main thread,
// never from inside apply, measure_text, measure_control or request_frame
// (the re-entry guard). Returns the reuse group of the row [item] of
// [section] of the list [list]: a cell is reused only for rows of its group.
uint32_t vxui_list_cell_type(uint32_t list, int32_t section, int32_t item);
// Binds the cell [cell] of the list [list] to the row [item] of [section],
// laid out at [width], and returns the row's height. A cell the platform
// has just made is passed as 0: the core gives it an id with a create
// record of kind listCell, the first record of the buffer it applies before
// returning, which holds the row's native views and their frames.
double vxui_list_bind(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width);
// Tells the core the cell [cell] of [list] left the screen or went back to
// the platform's pool; it keeps its native views for the next bind.
void vxui_list_unbind(uint32_t list, uint32_t cell);
// Detaches the backend, which is then released; the core keeps its tree.
// Does nothing when no backend is attached.
void vxui_detach(void);
// Lets the core unmount everything, then releases the backend.
void vxui_shutdown(void);
// Returns the states of the mounted tree as bytes for the next build of the
// program, in memory the caller frees, with their count in [len]; NULL when
// there is nothing to carry. Debug builds of hot reload only.
uint8_t *vxui_save_state(size_t *len);
// Hands the core the [len] bytes at [data] saved by the previous build, for
// the next attach to adopt; called after the program starts.
void vxui_restore_state(const uint8_t *data, size_t len);
// Returns, as JSON, what the last attach adopted of the saved states: the
// count kept, those reset and why, or "" when none were given.
const char *vxui_state_report(void);

// Called by the core.

// Each handler's context is kept until another replaces it, which passes the
// previous context to vex_release.

// Registers the core's event sink.
void vxui_set_event_sink(void (*sink)(void *ctx, vxui_event e, const char *text), void *ctx);
// Registers the core's frame handler.
void vxui_set_frame_handler(void (*handler)(void *ctx, double time), void *ctx);
// Registers the core's attach handler, which mounts the root and runs the first frame.
void vxui_set_attach_handler(void (*handler)(void *ctx, vxui_environment env, const char *locale), void *ctx);
// Registers the core's environment handler.
void vxui_set_environment_handler(void (*handler)(void *ctx, vxui_environment env, const char *locale), void *ctx);
// Registers the core's detach handler.
void vxui_set_detach_handler(void (*handler)(void *ctx), void *ctx);
// Registers the core's shutdown handler.
void vxui_set_shutdown_handler(void (*handler)(void *ctx), void *ctx);
// Registers the core's handler that saves its states through vxui_keep_state.
void vxui_set_save_handler(void (*handler)(void *ctx), void *ctx);
// Registers the core's handler that receives the states of the previous build.
void vxui_set_restore_handler(void (*handler)(void *ctx, uint8_t *data, int64_t len), void *ctx);
// Keeps a copy of the [len] bytes at [data] as the saved states.
void vxui_keep_state(const uint8_t *data, int64_t len);
// Keeps a copy of [json] as the report of the last adoption.
void vxui_keep_state_report(const char *json);
// Registers the core's handler for vxui_screen_changed.
void vxui_set_screen_handler(void (*handler)(void *ctx, int64_t id, vxui_screen_geometry g), void *ctx);
// Asks the backend for one frame; repeated requests before the frame runs are dropped.
void vxui_request_frame(void);
// Returns whether an app runs and the calling thread isn't the one that
// registered its frame handler. May be called on any thread.
bool vxui_off_ui_thread(void);
// Returns whether a frame was requested and hasn't run yet.
bool vxui_frame_requested(void);
// Hands the records of [b] to the backend in one call and resets [b].
void vxui_commit(vxui_buffer *b);
// Measures [len] bytes of UTF-8 [text] through the backend, with the
// [spans_len] bytes of encoded spans at [spans], or NULL for one style.
vxui_text_metrics vxui_measure_text(vxui_text_request r, const char *text, int64_t len, const uint8_t *spans,
                                    int64_t spans_len);
// Measures a control of [kind] described by the [len] bytes at [props]: a patch
// buffer of set records with id 0, one for each size-affecting property not at
// its default. A negative length in [proposal] means no proposal on that axis.
vxui_size vxui_measure_control(uint16_t kind, const uint8_t *props, int64_t len, vxui_size proposal);
// Returns the geometry the backend will give a screen-like view of [kind]
// described by the [len] bytes at [props] inside [container], or
// [container] itself when the backend doesn't measure screens.
vxui_screen_geometry vxui_measure_screen(uint16_t kind, const uint8_t *props, int64_t len,
                                         vxui_screen_geometry container);

#ifdef __cplusplus
}
#endif

#endif
