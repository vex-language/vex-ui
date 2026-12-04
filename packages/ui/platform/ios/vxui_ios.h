// The functions the iOS host, the UIKit backend and its tests share. Apps
// never include it.
#ifndef VXUI_IOS_H
#define VXUI_IOS_H

#import <UIKit/UIKit.h>

#include "../../runtime/vxui.h"
#include "../entry.h"

// A plain view that holds children and leaves their frames alone.
@interface VXUIContainerView : UIView
@end

// A push button whose title font size is kept for reading back.
@interface VXUIButton : UIButton
@property(nonatomic) CGFloat fontSize;
@end

// An image view that keeps the asset name and address it shows.
@interface VXUIImageView : UIImageView
@property(nonatomic, copy) NSString *asset;
@property(nonatomic, copy) NSString *url;
@end

// A text field with the serial of the user's latest edit, the serial the
// core last saw, and whether an input method holds uncommitted text.
@interface VXUITextField : UITextField
@property(nonatomic) int64_t serial;
@property(nonatomic) int64_t textSerial;
@property(nonatomic) BOOL composing;
@end

// Starts the Vex program and then the app, whose window gets the backend;
// returns only when the app ends. The host project's main calls it.
int vxui_ios_main(int argc, char *argv[]);
// Returns the build of the core the host drives: the one linked into the
// app, or in debug simulator runs the library loaded last.
const vxui_entry *vxui_ios_core(void);
// Returns how many times the host has called vex_poll, so tests can tell an
// idle app from one that keeps waking.
uint64_t vxui_ios_pump_count(void);
// Returns the environment the host reported last.
vxui_environment vxui_ios_environment(void);

// Returns the backend, with [root] as the view of id 0.
const vxui_backend *vxui_ios_backend(UIView *root);
// Returns the live view of [id], or nil when there is none; id 0 is the root.
UIView *vxui_ios_view(uint32_t id);
// Returns the native kind of the live view [id], or 0 when there is none.
uint16_t vxui_ios_kind(uint32_t id);
// Returns the bits (1 << number) of the properties set on the live view [id].
uint64_t vxui_ios_props_set(uint32_t id);
// Returns the bits (1 << kind) of the events switched on for the live view [id].
uint32_t vxui_ios_events_on(uint32_t id);
// Returns the name interned as [number], or nil.
NSString *vxui_ios_interned(uint32_t number);
// Returns whether a patch buffer is being applied, when callbacks send nothing.
bool vxui_ios_applying(void);

// Makes the shared target and delegate receive the callbacks of the field [f].
void vxui_ios_watch_field(UITextField *f);
// Returns whether an event was delivered since the last call, whose handler
// may have started Vex tasks.
bool vxui_ios_take_delivered(void);
// Attaches or removes what reports the event [event] of [v] of [kind].
void vxui_ios_switch_event(UIView *v, uint16_t kind, uint16_t event, bool on);
// Taps [v] through its action or tap recogniser, as a test does; returns
// false when it has no tap handler.
bool vxui_ios_tap(UIView *v);
// Replaces the text of the field [v] with [text], cursor at the end, and
// sends its editing-changed action, as a test does; returns false when it
// isn't a text field taking edits.
bool vxui_ios_enter_text(UIView *v, NSString *text);

// Returns a new view of [kind] showing every property's default, or nil
// when the kind is unknown.
UIView *vxui_ios_make(uint16_t kind);
// Applies the decoded set record [r] to [v] of [kind].
void vxui_ios_set(UIView *v, uint16_t kind, const vxui_decoded *r);
// Returns the colour [c] stands for.
UIColor *vxui_ios_color(vxui_color c);
// Returns the font of [size] points, [weight] and [italic], in the interned
// [family] when it names an installed font, else the system font of
// [design] (standard 0, serif 1, rounded 2, monospaced 3).
UIFont *vxui_ios_font(double size, uint32_t family, uint16_t weight, bool italic, uint8_t design);
// Returns the font size, weight and design last set on the text view [v].
void vxui_ios_text_style(UIView *v, double *size, int64_t *weight, int64_t *design);
// Returns the corner radius last set on [v], before it is limited to half
// the shorter side.
double vxui_ios_corner_radius(UIView *v);
// Returns the UTF-16 index of the UTF-8 offset [offset] in [s], moved back
// to the start of the character it falls in.
NSUInteger vxui_ios_utf16_index(NSString *s, int64_t offset);
// Returns the UTF-8 offset of the UTF-16 index [index] in [s].
int64_t vxui_ios_utf8_offset(NSString *s, NSUInteger index);

// Measures text as a label draws it.
vxui_text_metrics vxui_ios_measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len);
// Measures a control of [kind] described by the set records at [props].
vxui_size vxui_ios_measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal);

// Returns the native tree read back from the views, in the headless
// backend's printed form without view types.
NSString *vxui_ios_dump(void);
// Returns the same tree with each line after the view's id and a tab, the
// window's id being 0.
NSString *vxui_ios_dump_ids(void);

#endif
