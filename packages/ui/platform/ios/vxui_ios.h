// The functions the iOS host, the UIKit backend and its tests share. Apps
// never include it.
#ifndef VXUI_IOS_H
#define VXUI_IOS_H

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

#include "../../runtime/vxui.h"
#include "../entry.h"

// A plain view that holds children and leaves their frames alone.
@interface VXUIContainerView : UIView
@end

// A scroll view, with where it comes to rest when a drag ends.
@interface VXUIScrollView : UIScrollView
// The scrollSnap case.
@property(nonatomic) uint32_t snap;
// The offsets it snaps to along its main axis, from the content's place at
// rest, ascending.
@property(nonatomic, copy) NSArray<NSNumber *> *snapOffsets;
@end

// A gradient as a record set it, kept to draw it again when the bounds or
// the appearance change, and to read it back.
@interface VXUIGradient : NSObject
// The kind: 0 linear, 1 radial, 2 angular.
@property(nonatomic, readonly) uint32_t kind;
@property(nonatomic, readonly) uint32_t count;
- (instancetype)initWithRecord:(const vxui_gradient *)g;
// Returns the number [i], 0 to 3, of the geometry, as the record gave it.
- (float)geometry:(int)i;
// Reads the stop [i] as the record gave it.
- (void)stop:(uint32_t)i location:(float *)at light:(vxui_color *)light dark:(vxui_color *)dark;
// The first colour, for what can't draw a gradient.
- (UIColor *)firstColor;
// Sets [layer] to draw the gradient over [size] for [traits], mirrored when
// [rtl].
- (void)applyTo:(CAGradientLayer *)layer size:(CGSize)size traits:(UITraitCollection *)traits rtl:(bool)rtl;
// Returns the gradient drawn over [size] for [traits], mirrored when [rtl].
- (UIImage *)imageOfSize:(CGSize)size traits:(UITraitCollection *)traits rtl:(bool)rtl;
@end

// A label that keeps what its properties set, so its text can be drawn with
// spans, its links found under a touch and its text copied.
@interface VXUILabel : UILabel
// The text, without spans.
@property(nonatomic, copy) NSString *plain;
// The encoded spans, or nil for one style.
@property(nonatomic, copy) NSData *spans;
// The colour of the text, kept apart from the attributed text's.
@property(nonatomic, strong) UIColor *plainColor;
// The gradient the text is drawn in, or nil for [plainColor].
@property(nonatomic, strong) VXUIGradient *gradient;
// The font of the text, kept apart from the attributed text's, whose first
// span's font the label would report.
@property(nonatomic, strong) UIFont *plainFont;
// The alignment the core asked for: leading 0, center 1, trailing 2.
@property(nonatomic) uint32_t alignment;
// Whether the user can copy the text.
@property(nonatomic) BOOL selectable;
// Draws the text again from the properties above and the font.
- (void)refresh;
// The index of each link span mapped to its UTF-16 range in the text.
@property(nonatomic, readonly) NSDictionary<NSNumber *, NSValue *> *links;
// Returns the index of the link span under [point], or -1.
- (NSInteger)linkAtPoint:(CGPoint)point;
// Returns the rectangle the characters of [range] are drawn in, in the
// label's coordinates.
- (CGRect)rectForRange:(NSRange)range;
@end

// A view that draws an outline, filled and stroked, over its bounds; it takes
// no touches, since it is decoration.
@interface VXUIShapeView : UIView
// The outline drawn, as the outline property numbers it.
@property(nonatomic) uint32_t outline;
// The radius of a rounded rectangle's corners.
@property(nonatomic) double outlineRadius;
@property(nonatomic, strong) UIColor *fill;
// The gradient inside the outline, or nil for [fill].
@property(nonatomic, strong) VXUIGradient *fillGradient;
@property(nonatomic, strong) UIColor *strokeColor;
@property(nonatomic) double strokeWidth;
// Builds the path again for the bounds and resolves the colours for the
// current appearance.
- (void)redraw;
@end

// What the paint properties of a view set, kept to resolve its layer's
// colours again when the appearance changes, and for reading back.
@interface VXUIPaint : NSObject
@property(nonatomic, strong) UIColor *borderColor;
@property(nonatomic, strong) UIColor *shadowColor;
// The blur asked for, which the layer takes at half.
@property(nonatomic) double shadowRadius;
@property(nonatomic) CGSize shadowOffset;
// The outline the view is clipped to, as the clipOutline property numbers it.
@property(nonatomic) uint32_t clipOutline;
// The background gradient, drawn by [backgroundLayer] behind the children,
// or nil.
@property(nonatomic, strong) VXUIGradient *background;
@property(nonatomic, strong) CAGradientLayer *backgroundLayer;
// The transform, as the scale, rotation, tilt, perspective and anchor
// properties set it.
@property(nonatomic) double scaleX;
@property(nonatomic) double scaleY;
@property(nonatomic) double rotation;
@property(nonatomic) double rotationX;
@property(nonatomic) double rotationY;
@property(nonatomic) double perspective;
@property(nonatomic) CGPoint anchor;
@end

// A push button that keeps what its properties set and builds its
// configuration from them.
@interface VXUIButton : UIButton
@property(nonatomic) CGFloat fontSize;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) UIFont *titleFont;
// The colour of the title, or nil for the look's own.
@property(nonatomic, strong) UIColor *titleColor;
// The look, as the buttonStyle property numbers it.
@property(nonatomic) uint32_t look;
// What the button does, as the role property numbers it.
@property(nonatomic) uint32_t actionRole;
// The name of the symbol shown before the title, or "" for none.
@property(nonatomic, copy) NSString *icon;
@property(nonatomic) BOOL iconOnly;
// The corner radius of the button's shape, or NAN for the platform's own.
@property(nonatomic) double radius;
// Whether a button with no shape drops its leading and trailing insets.
@property(nonatomic) BOOL flush;
// Whether the button shows views placed in it rather than a title and icon.
@property(nonatomic) BOOL content;
// Builds the configuration again from the properties above.
- (void)restyle;
@end

// An image view that keeps the asset name, bytes, address or symbol it
// shows; an asset or bytes are drawn in a sublayer laid out by the image
// properties.
@interface VXUIImageView : UIImageView
@property(nonatomic, copy) NSString *asset;
@property(nonatomic, copy) NSString *url;
@property(nonatomic, copy) NSString *symbol;
// The colour of a symbol or template image, or nil for the primary colour.
@property(nonatomic, strong) UIColor *symbolColor;
// The encoded image shown, decoded off the main thread at the drawn size.
@property(nonatomic, copy) NSData *data;
@property(nonatomic) BOOL resizable;
@property(nonatomic) BOOL templated;
@property(nonatomic) BOOL flipsForRightToLeft;
// The contentMode, imageAlignment, tile, blendMode, interpolation and
// animation cases.
@property(nonatomic) uint32_t mode;
@property(nonatomic) uint32_t alignment;
@property(nonatomic) uint32_t tile;
@property(nonatomic) uint32_t blendMode;
@property(nonatomic) uint32_t interpolation;
@property(nonatomic) uint32_t animation;
// The cap insets in points, left for leading and right for trailing.
@property(nonatomic) UIEdgeInsets capInsets;
// The colour blended over the image, or nil for none.
@property(nonatomic, strong) UIColor *blendColor;
@property(nonatomic) CGFloat imageScale;
@property(nonatomic, copy) NSString *file;
// The loadTransition case.
@property(nonatomic) uint32_t loadTransition;
// The image's own size in points, whatever size it was decoded at.
@property(nonatomic, readonly) CGSize naturalSize;
// Draws the symbol again in the font its properties set.
- (void)refreshSymbol;
// Shows the asset [name], or nothing for "".
- (void)showAsset:(NSString *)name;
// Shows [source], blended by the blend colour when one is set.
- (void)showSource:(UIImage *)source;
// Draws the blended copy again, keeping what is shown until it lands.
- (void)reblend;
// Takes new bytes to show, dropping any decode still running.
- (void)takeData:(NSData *)data;
// Shows the image file at [path], read and decoded off the main thread.
- (void)takeFile:(NSString *)path;
// Shows the image at [url], loaded through the shared cached session and
// decoded off the main thread.
- (void)takeURL:(NSString *)url;
// Decodes the bytes again at the next layout.
- (void)redecode;
// Stops an animation and plays it again if its settings allow.
- (void)restartAnimation;
@end

// A switch or a checkbox with its title, one control for assistive
// technologies.
@interface VXUIToggle : UIControl
@property(nonatomic, readonly) UILabel *label;
@property(nonatomic, copy) NSString *title;
// The colour of the title, or nil for the primary colour.
@property(nonatomic, strong) UIColor *titleColor;
// The look, as the toggleStyle property numbers it.
@property(nonatomic) uint32_t look;
// Whether it is on; setting it sends nothing.
@property(nonatomic, getter=isOn) BOOL on;
// Turns it on or off as the user does, sending the change.
- (void)flip:(BOOL)on;
// Turns it on or off through the switch or box and its action, as a tap
// does; returns NO when a tap at its middle wouldn't reach it.
- (BOOL)touch:(BOOL)on;
@end

// A slider that keeps the exact values its properties set, which the
// platform's slider holds in single precision.
@interface VXUISlider : UISlider
@property(nonatomic) double current;
@property(nonatomic) double low;
@property(nonatomic) double high;
// The distance between allowed values; 0 for any value.
@property(nonatomic) double stride;
// Shows [v] as the value, sending nothing.
- (void)show:(double)v;
@end

// A title and the platform's stepper, one adjustable control for assistive
// technologies.
@interface VXUIStepper : UIControl
@property(nonatomic, readonly) UILabel *label;
@property(nonatomic, readonly) UIStepper *stepper;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) UIColor *titleColor;
@property(nonatomic) double value;
@property(nonatomic) double low;
@property(nonatomic) double high;
@property(nonatomic) double stride;
// Moves to [v] as the user does, sending the change.
- (void)step:(double)v;
@end

// A progress indicator that builds the platform's spinner, ring or bar for
// its look and progress.
@interface VXUIProgress : UIView
// How much is done, from 0 to 1, or NaN when that isn't known.
@property(nonatomic) double progress;
// The look, as the progressStyle property numbers it.
@property(nonatomic) uint32_t look;
@property(nonatomic, copy) NSString *title;
// Builds the indicator again when its kind changed, and shows the progress.
- (void)refresh;
@end

// A picker of one option among several: a button opening a menu of them,
// segments side by side, or a wheel, rebuilt when its look changes.
@interface VXUIPicker : UIControl <UIPickerViewDataSource, UIPickerViewDelegate>
// Read by assistive technologies, not drawn.
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSArray<NSString *> *options;
// The index of the option shown selected, or -1 for none.
@property(nonatomic) NSInteger chosen;
// The look, as the pickerStyle property numbers it.
@property(nonatomic) uint32_t look;
// The colour of the options' text, or nil for the look's own.
@property(nonatomic, strong) UIColor *titleColor;
@property(nonatomic, strong) UIFont *font;
// Whether a menu picker draws its title on its leading edge and fills the
// width offered, as a form's row label.
@property(nonatomic) BOOL showsTitle;
// Chooses the option [index] as the user does, sending the change.
- (void)choose:(NSInteger)index;
// Chooses the option [index] through the segment, wheel or menu and its
// action, as a tap does; returns NO when a tap wouldn't reach it.
- (BOOL)touch:(NSInteger)index;
@end

// A date picker with its title, drawn beside a compact picker.
@interface VXUIDatePicker : UIControl
@property(nonatomic, readonly) UILabel *label;
@property(nonatomic, readonly) UIDatePicker *picker;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, strong) UIColor *titleColor;
@property(nonatomic, strong) UIFont *font;
// The moments shown and allowed, in seconds since 1970; NaN for no bound.
@property(nonatomic) double date;
@property(nonatomic) double minDate;
@property(nonatomic) double maxDate;
// The parts shown, as the dateComponents property numbers them.
@property(nonatomic) uint32_t components;
// The look, as the datePickerStyle property numbers it.
@property(nonatomic) uint32_t look;
// Shows [date] as the user picks it, sending the change.
- (void)pick:(double)date;
@end

// Sets the [len] bytes of the encoded menu at [p] as the menu of [v] of
// [kind], or none for 0: a menu's button opens it when tapped, other views
// when long-pressed.
void vxui_ios_set_menu(UIView *v, uint16_t kind, const uint8_t *p, int64_t len);
// Returns whether [v] has a menu.
bool vxui_ios_has_menu(UIView *v);
// Returns the menu of [v] in the headless backend's printed form.
NSString *vxui_ios_menu_text(UIView *v);
// Sends the choice of the menu entry [index] of [v], counted depth first.
void vxui_ios_send_menu(UIView *v, int64_t index);
// Sends the imageLoad event of the image view [v]: decoded at [width] by
// [height] pixels, or failed for [why], as the event's serial numbers it.
void vxui_ios_send_image_load(UIView *v, bool decoded, double width, double height, int64_t why);
// Returns the number of image reads and decodes started and not landed yet.
int vxui_ios_images_pending(void);
// Chooses the menu entry [index] of [v] through the action its menu runs,
// as a test does; returns false when it is no item that can be chosen.
bool vxui_ios_choose_menu(UIView *v, NSInteger index);

// A text input with the serial of the user's latest edit, the serial the
// core last saw, and whether an input method holds uncommitted text.
@protocol VXUITextInput <UITextInput>
@property(nonatomic) int64_t serial;
@property(nonatomic) int64_t textSerial;
@property(nonatomic) BOOL composing;
@end

// A single-line text input that takes touches within the smallest touch
// area around a shorter frame.
@interface VXUITextField : UITextField <VXUITextInput>
@property(nonatomic) int64_t serial;
@property(nonatomic) int64_t textSerial;
@property(nonatomic) BOOL composing;
// The look, as the fieldStyle property numbers it.
@property(nonatomic) uint32_t look;
// The correction and capitalisation the core asked for, which a secure
// field turns off.
@property(nonatomic) UITextAutocorrectionType askedCorrection;
@property(nonatomic) UITextAutocapitalizationType askedCapitalization;
// Turns secure entry on or off, with the correction and capitalisation it
// allows.
- (void)setSecure:(BOOL)secure;
@end

// A code field: a row of boxes drawn with layers over its own hidden text,
// one character a box, with a blinking cursor, entry animations, animated
// state changes and an error shake, all run by Core Animation.
@interface VXUICodeField : VXUITextField
// Applies the code field property of [r]; returns false for a property it
// leaves to the text field it is.
- (BOOL)setCode:(const vxui_decoded *)r;
// Redraws after the property [prop] changed.
- (void)changed:(uint16_t)prop;
// Takes an edit by the user: animates the new characters and taps. Returns
// whether the edit filled the last box.
- (BOOL)userEdited;
// Returns [text] as the field keeps it: the characters of its allowed
// set, cut to its boxes.
- (NSString *)kept:(NSString *)text;
// What the properties set, read back by the dump.
@property(nonatomic, readonly) NSInteger length;
@property(nonatomic, readonly) CGSize box;
@property(nonatomic, readonly) CGFloat spacing;
@property(nonatomic, readonly) uint32_t outline;
@property(nonatomic, readonly) CGFloat radius;
@property(nonatomic, readonly) uint32_t cursorStyle;
@property(nonatomic, readonly) uint32_t entry;
@property(nonatomic, readonly) BOOL error;
@property(nonatomic, readonly, copy) NSString *message;
@property(nonatomic, readonly, copy) NSString *obscure;
@property(nonatomic, readonly, copy) NSString *hint;
@property(nonatomic, readonly) uint32_t haptics;
@property(nonatomic, readonly) BOOL dismissOnComplete;
@property(nonatomic, readonly) uint32_t characters;
@property(nonatomic, readonly, copy) NSString *customCharacters;
@property(nonatomic, readonly) BOOL cursorBlinks;
@property(nonatomic, readonly) BOOL readOnly;
@property(nonatomic, readonly) UIColor *tint;
@property(nonatomic, readonly) UIColor *digitColor;
@property(nonatomic, readonly) UIColor *cursorColor;
// The fill, border colour and border width of the box state [state], as
// the boxes' properties number them from idle.
- (UIColor *)fillOf:(NSInteger)state;
- (UIColor *)borderOf:(NSInteger)state;
- (CGFloat)widthOf:(NSInteger)state;
// Returns the state the box [index] is drawn in.
- (NSInteger)stateOf:(NSInteger)index;
// The layers drawn, for tests: the boxes, their characters, the cursor
// and the row that shakes.
@property(nonatomic, readonly) NSArray<CAShapeLayer *> *boxLayers;
@property(nonatomic, readonly) NSArray<CATextLayer *> *textLayers;
@property(nonatomic, readonly) CATextLayer *cursorLayer;
@property(nonatomic, readonly) CALayer *rowLayer;
@end

// A text input editing many lines, with no insets and a placeholder shown
// while it is empty; it takes touches as a [VXUITextField] does.
@interface VXUITextView : UITextView <VXUITextInput>
@property(nonatomic) int64_t serial;
@property(nonatomic) int64_t textSerial;
@property(nonatomic) BOOL composing;
@property(nonatomic, readonly) UILabel *placeholderLabel;
@property(nonatomic, copy) NSString *placeholder;
// Whether the user can edit it, as the enabled property sets it.
@property(nonatomic) BOOL enabled;
// Shows the placeholder only while the text is empty.
- (void)refreshPlaceholder;
@end

// A list: a collection view whose cells show the rows the core binds, with
// the item counts the core sent and the changes waiting to be applied.
@interface VXUIListView : UICollectionView
// The look, as the listStyle property numbers it.
@property(nonatomic) uint32_t look;
// The number of cells on each line; 1 for rows.
@property(nonatomic) NSInteger columns;
// Where it comes to rest when a drag ends, a scrollSnap case.
@property(nonatomic) uint32_t snap;
// The background colour set, or nil for the look's own.
@property(nonatomic, strong) UIColor *background;
// The item count of each section.
@property(nonatomic, readonly) NSArray<NSNumber *> *counts;
// Reports that the list came to rest.
- (void)rest;
@end

// A cell of a list, holding the native views of the row last bound to it in
// its content view, at the height the core gave.
@interface VXUIListCell : UICollectionViewListCell
// The height of the row it shows; 0 before its first bind.
@property(nonatomic) double rowHeight;
@end

// Returns the cell the create record of the listCell [id] names: the cell
// being bound, or a new cell outside any list when no bind is in progress.
UIView *vxui_ios_claim_cell(uint32_t id);
// Lays the cell [cell] out again at the row height [height] once the
// current call into the core has returned.
void vxui_ios_resize_cell(UIView *cell, double height);
// Queues the listUpdate payload of [len] bytes at [p] for the list [list];
// returns false when the payload is malformed.
bool vxui_ios_list_update(UIView *list, const uint8_t *p, size_t len);
// Returns the offsets from the content's place at rest, ascending, at which
// the list [list] rests with a row at its snap alignment, for the rows
// laid out around [near] and the content's two ends.
NSArray<NSNumber *> *vxui_ios_list_snap_offsets(VXUIListView *list, CGFloat near);
// Queues a scroll of the list [list] to the item [item] of [section],
// placed and animated as [flags], a scrollToItem command's, say.
void vxui_ios_list_scroll(UIView *list, NSInteger section, NSInteger item, uint8_t flags);
// Applies the list changes queued while buffers were applied: data
// updates, scrolls and new widths, which make UIKit bind cells. The host
// calls it once each call into the core that applies buffers has returned.
void vxui_ios_flush_lists(void);
// Applies the queued list changes and lays the lists out, binding the
// cells they show, as before reading the views back.
void vxui_ios_settle_lists(void);
// Stops the list [list] calling the core, when its view is destroyed, and
// returns its cells, made or reused, whose ids are then forgotten.
NSArray<UIView *> *vxui_ios_drop_list(UIView *list);
// Stops every list calling the core, when the backend is released.
void vxui_ios_release_lists(void);
// Returns the views below [v] the id table may hold, in order: a list's
// bound cells by item, a cell's row views, or else its subviews.
NSArray<UIView *> *vxui_ios_children(UIView *v);
// Returns the view that holds the children inserted into [v]: a cell's
// content view, or else [v].
UIView *vxui_ios_content(UIView *v);
// Returns whether scrollTo and scrollToItem commands animate.
bool vxui_ios_scroll_animations(void);

// Returns the offset of the content of the scroll view [s] from its place
// at rest, inside its insets.
CGPoint vxui_ios_rest_offset(UIScrollView *s);
// Moves the content of the scroll view [s] to [offset] from its place at
// rest, kept within the content; animated when [animated], unless tests
// turned scroll animations off.
void vxui_ios_scroll_to(UIScrollView *s, CGPoint offset, bool animated);
// Turns the animation of scrollTo commands on or off, off for tests that
// read the views back at once.
void vxui_ios_set_scroll_animations(bool on);
// Returns the offset among [offsets], ascending, at which content moving at
// [velocity] from [current] comes to rest, given it would stop at
// [natural]: the nearest to [natural], or the next one on in the direction
// of a fling that would otherwise go back.
CGFloat vxui_ios_snap_pick(NSArray<NSNumber *> *offsets, CGFloat current, CGFloat natural, CGFloat velocity);
// Moves [target], where a drag of the scroll view or list [s] ending at
// [velocity] would leave the content, to where it snaps, if it does.
void vxui_ios_snap_target(UIScrollView *s, CGPoint velocity, CGPoint *target);
// Makes the shared event target the delegate of the scroll view [s].
void vxui_ios_watch_scroll(UIScrollView *s);
// Notes that the scroll view or list [s] scrolled, for the next
// [vxui_ios_flush_scrolls], when its scroll event is on.
void vxui_ios_scrolled(UIScrollView *s);
// Reports that the scroll view or list [s] came to rest: its last offset,
// then where it rests.
void vxui_ios_scroll_ended(UIScrollView *s);
// Sends one scroll event for each scroll view that scrolled since the last
// call, carrying its latest offset: at most one per frame.
void vxui_ios_flush_scrolls(void);
// Scrolls the scroll view or list [v] to [offset] from its content's place
// at rest as a user's drag does, reporting the events a drag reports;
// returns false when it doesn't scroll.
bool vxui_ios_drag_scroll(UIView *v, CGPoint offset);
// Makes the buffers applied until it is called with false animate along
// with the animation block around them, such as the keyboard's, instead of
// applying at once.
void vxui_ios_set_animated_apply(bool on);

// Returns the text of the text input [v], a field or a text view.
NSString *vxui_ios_input_text(UIView *v);
// Returns whether [v] is a text input: a field or a text view.
bool vxui_ios_is_input(UIView *v);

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
// Returns whether the property [prop] was set on the live view [id].
bool vxui_ios_prop_set(uint32_t id, uint16_t prop);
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
// Taps the middle of the link span [index] of the label [v], found under the
// touch as a user's tap finds it; false when [v] has no such link or takes
// no link taps.
bool vxui_ios_tap_link(UIView *v, NSInteger index);
// Sends the URLs the app asks to open to [handler] in place of the system,
// or to the system again when [handler] is NULL.
void vxui_ios_set_url_handler(void (*handler)(NSString *url));
// The smallest side of the area a control takes touches in, though its
// frame may be smaller.
#define VXUI_IOS_MIN_TARGET 44.0
// Returns whether [p], in [v]'s space, falls within [v]'s bounds grown
// evenly to at least [VXUI_IOS_MIN_TARGET] on each side.
bool vxui_ios_in_target(UIView *v, CGPoint p);
// Returns the part of [control], a subview of [v], that takes a touch at
// [p], in [v]'s space, when [p] falls within the touch area of [control]
// and [v] takes touches, or nil.
UIView *vxui_ios_hit_control(UIView *v, UIView *control, CGPoint p, UIEvent *event);
// Sends the change of the value of the control [v] to [value] in [phase],
// or 0 for a discrete change, and marks its value as set for reading back.
void vxui_ios_send_value(UIView *v, double value, uint8_t phase);
// Marks the property [prop] of the live view [id] as set, as when the user
// changed it.
void vxui_ios_mark_set(uint32_t id, uint16_t prop);
// Changes the value of the control [v] to [value] in [phase] as the user
// does, as a test does; returns false when it takes no changes.
bool vxui_ios_change_value(UIView *v, double value, uint8_t phase);
// Changes the value of the control [v] as [vxui_ios_change_value] does, but
// a switch, checkbox, segment or wheel only through the view a real touch
// reaches and the platform control's own action; returns false when a
// touch wouldn't reach it.
bool vxui_ios_touch_value(UIView *v, double value, uint8_t phase);
// Returns whether a touch at [p], in [part]'s space, reaches the view
// [part] itself hands it to: no other view covers it, and the views
// holding [part] don't take the touch from the parts handling it.
bool vxui_ios_reaches(UIView *part, CGPoint p);
// Replaces the text of the text input [v] with [text], cursor at the end,
// and reports the edit, as a test does, focusing it first as a user's tap
// does; returns false when it isn't a text input taking edits.
bool vxui_ios_enter_text(UIView *v, NSString *text);
// Gives the text input [v] the keyboard focus, as a user's tap does;
// returns false when it isn't a text input.
bool vxui_ios_focus(UIView *v);
// Presses the return key of the text field [v] as the keyboard does;
// returns false when it isn't a text field.
bool vxui_ios_submit(UIView *v);
// Makes the shared delegate receive the callbacks of the text view [t].
void vxui_ios_watch_text_view(UITextView *t);

// Returns a new view of [kind] showing every property's default, or nil
// when the kind is unknown.
UIView *vxui_ios_make(uint16_t kind);
// Applies the decoded set record [r] to [v] of [kind].
void vxui_ios_set(UIView *v, uint16_t kind, const vxui_decoded *r);
// Returns the colour the colour or dynamic colour of [r] sets.
UIColor *vxui_ios_record_color(const vxui_decoded *r);
// Returns the colour [c] stands for; a semantic colour's alpha multiplies the
// alpha it resolves to.
UIColor *vxui_ios_color(vxui_color c);
// Returns a colour that is [light] in light mode and [dark] in dark mode.
UIColor *vxui_ios_dynamic_color(vxui_color light, vxui_color dark);
// Returns whether [c] was made from patch colours other than an opaque
// semantic one, filling them in: [dark] is the dark colour, or the light
// one again for a colour that isn't dynamic.
bool vxui_ios_color_source(UIColor *c, vxui_color *light, vxui_color *dark);
// Returns the font of [size] points, [weight] and [italic], in [family] when
// it names an installed font, else the system font of [design] (standard 0,
// serif 1, rounded 2, monospaced 3).
UIFont *vxui_ios_font(double size, NSString *family, uint16_t weight, bool italic, uint8_t design);
// Returns the font size, weight and design last set on the text view [v].
void vxui_ios_text_style(UIView *v, double *size, int64_t *weight, int64_t *design);
// Returns whether the font last set on the text view [v] is italic, and its
// family, or nil for the system font.
bool vxui_ios_text_italic(UIView *v, NSString **family);
// Sends a tap of the link span [index] of the label [v] at [at]; false when
// the label takes no link taps.
bool vxui_ios_send_link(UIView *v, NSInteger index, CGPoint at);
// Returns [text] drawn in [font] and [color] with the [len] bytes of encoded
// spans at [spans]; links take [tint] unless they set a colour. Maps the
// index of each link span to its UTF-16 range in [links] when given.
NSAttributedString *vxui_ios_attributed(NSString *text, const uint8_t *spans, size_t len, UIFont *font,
                                        UIColor *color, UIColor *tint,
                                        NSMutableDictionary<NSNumber *, NSValue *> *links);
// Returns the corner radius last set on [v], before it is limited to half
// the shorter side.
double vxui_ios_corner_radius(UIView *v);
// Returns what the paint properties set on [v], or nil when none was.
VXUIPaint *vxui_ios_paint(UIView *v);
// Draws [g] behind the children of [v], whose paint is [p], or stops
// drawing a gradient for nil.
void vxui_ios_set_background_gradient(UIView *v, VXUIPaint *p, VXUIGradient *g);
// Fits the background gradient of [v] to its bounds and appearance.
void vxui_ios_layout_paint(UIView *v);
// Sets the layer transform and anchor of [v] from its paint, keeping its
// frame.
void vxui_ios_apply_transform(UIView *v);
// Returns the UTF-16 index of the UTF-8 offset [offset] in [s], moved back
// to the start of the character it falls in.
NSUInteger vxui_ios_utf16_index(NSString *s, int64_t offset);
// Returns the UTF-8 offset of the UTF-16 index [index] in [s].
int64_t vxui_ios_utf8_offset(NSString *s, NSUInteger index);

// Measures text as a label draws it.
vxui_text_metrics vxui_ios_measure_text(void *ctx, const vxui_text_request *r, const char *text, size_t len);
// Measures a control of [kind] described by the set records at [props].
vxui_size vxui_ios_measure_control(void *ctx, uint16_t kind, const uint8_t *props, size_t len, vxui_size proposal);

// Returns a new navStack's view, which holds its navigation controller.
UIView *vxui_ios_make_stack(void);
// Returns the view of a new screen, whose controller it keeps.
UIView *vxui_ios_make_screen(void);
// Applies the decoded set record [r] of a bar property to the screen [v].
void vxui_ios_set_screen(UIView *v, const vxui_decoded *r);
// Returns the title, the titleDisplay case and whether the bar is hidden,
// as last set on the screen [v].
NSString *vxui_ios_screen_title(UIView *v);
uint32_t vxui_ios_screen_display(UIView *v);
bool vxui_ios_screen_bar_hidden(UIView *v);
// Returns the statusBarStyle, statusBarHidden, statusBarAnimation or
// navBarStyle value of the screen [v].
uint32_t vxui_ios_screen_status(UIView *v, uint16_t prop);
// Returns the status bar style of the statusBarStyle case [c], the app
// case taking the app's default.
UIStatusBarStyle vxui_ios_status_bar_style(uint32_t c);
// Returns the status bar animation of the statusBarAnimation case [c].
UIStatusBarAnimation vxui_ios_status_bar_animation(uint32_t c);
// Returns the navigation controller of the front stack among [root]'s
// children, which sets the status bar, or nil when no stack shows.
UIViewController *vxui_ios_front_stack_controller(UIViewController *root);
// Asks the window to read the visible screen's status bar again, animated
// as the statusBarAnimation case [c] says.
void vxui_ios_status_bar_changed(uint32_t c);
// Inserts the screen [screen] into the stack [stack] before [anchor], or
// last for nil, or moves it there when [move]; returns false when the
// record is malformed. The stack shows its screens once the buffer is
// applied.
bool vxui_ios_place_screen(UIView *stack, UIView *screen, UIView *anchor, bool move);
// Takes the screen [screen] out of its stack, when it is destroyed; UIKit
// slides it out once the buffer is applied.
void vxui_ios_drop_screen(UIView *screen);
// Lets go of the controllers of the stack or screen [v], when its view is
// destroyed or the backend released.
void vxui_ios_forget_navigation(UIView *v);
// Makes the next change of the stack [stack] in this buffer apply without
// a transition.
void vxui_ios_skip_animation(UIView *stack);
// Fits the navigation controller and the screens of [stack] to its bounds.
void vxui_ios_stack_resized(UIView *stack);
// Notes that the children of the screen [screen] changed.
void vxui_ios_screen_content_changed(UIView *screen);
// Makes each stack changed by the buffer just applied show its screens.
void vxui_ios_flush_stacks(void);
// Returns the screens of the stack [v], bottom first, or nil when [v] is no
// stack.
NSArray<UIView *> *vxui_ios_stack_screens(UIView *v);
// Returns the geometry a screen of [kind] described by the set records at
// [props] gets inside [container].
vxui_screen_geometry vxui_ios_measure_screen(void *ctx, uint16_t kind, const uint8_t *props, size_t len,
                                             const vxui_screen_geometry *container);
// Turns the transitions of stacks on or off, off for tests that read the
// views back at once.
void vxui_ios_set_stack_animations(bool on);
// Pops the top screen of the stack in front as its back button does, as a
// test does; returns false when no stack can go back.
bool vxui_ios_back(void);
// Swipes back on the stack in front through an interactive pop, as the edge
// swipe does, completing it when [completes] and abandoning it otherwise,
// as a test does; returns false when no stack can go back.
bool vxui_ios_swipe_back(bool completes);
// Sends the event [e] to the core and notes it was delivered.
void vxui_ios_send(const vxui_event *e);

// Returns the native tree read back from the views, in the headless
// backend's printed form without view types.
NSString *vxui_ios_dump(void);
// Returns the same tree with each line after the view's id and a tab, the
// window's id being 0.
NSString *vxui_ios_dump_ids(void);

#endif
