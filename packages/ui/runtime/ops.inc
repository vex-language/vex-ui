// The table of patch operations, value kinds, native kinds, properties, event
// kinds, event phases and semantic colours shared by the core and every
// backend.
//
// The C header expands it with X-macros, and tools/opsgen.sh writes the Vex
// enums in ops.vx, the Kotlin constants in Ops.kt and the table hash in
// ops_hash.h from it. Every entry stays on one line. A comment line directly
// above an entry is its doc comment. Including this file expands the macros
// the includer defines and ignores the rest. Its .inc name puts it in the
// header hash vex keys cached C objects on, so a change here rebuilds them.
//
// An entry's number is its position in its section: ops, native kinds,
// properties, events, phases, colours and commands count from 1, so 0 is
// none; value kinds, the cases of each VXUI_CASES group, span bits, menu
// kinds and menu flag bits count from 0. Entries are only ever appended to
// their section. A removed entry becomes VXUI_RETIRED_<section>(name), or
// VXUI_RETIRED_CASE(property, name), which keeps its number and is rejected
// on decode until the next major version. tools/opscheck.sh checks this
// against the last released table: adding an entry is a minor version bump,
// changing, moving or dropping a released one a major bump. A released
// property's or event's native kinds may widen in a minor bump only with
// kinds new in that version.
//
// VXUI_VERSION(major, minor)
// VXUI_OP(name, payload, since)
// VXUI_VALUE(name, since)
// VXUI_KIND(name, mask, since)
// VXUI_PROP(name, value kind, native kinds, affects layout, default, since)
// VXUI_EVENT(name, native kinds, since)
// VXUI_PHASE(name, since)
// VXUI_COLOR(name, since)
// VXUI_COMMAND(name, since)
// VXUI_CASES(property), starting the cases of an enum property
// VXUI_CASE(property, name, since)
// VXUI_SPAN(name, since)
// VXUI_MENU(name, since)
// VXUI_MENU_FLAG(name, since)

#ifndef VXUI_VERSION
#define VXUI_VERSION(major, minor)
#endif
#ifndef VXUI_OP
#define VXUI_OP(name, payload, since)
#endif
#ifndef VXUI_RETIRED_OP
#define VXUI_RETIRED_OP(name)
#endif
#ifndef VXUI_VALUE
#define VXUI_VALUE(name, since)
#endif
#ifndef VXUI_RETIRED_VALUE
#define VXUI_RETIRED_VALUE(name)
#endif
#ifndef VXUI_KIND
#define VXUI_KIND(name, mask, since)
#endif
#ifndef VXUI_RETIRED_KIND
#define VXUI_RETIRED_KIND(name)
#endif
#ifndef VXUI_PROP
#define VXUI_PROP(name, value, kinds, layout, initial, since)
#endif
#ifndef VXUI_RETIRED_PROP
#define VXUI_RETIRED_PROP(name)
#endif
#ifndef VXUI_EVENT
#define VXUI_EVENT(name, kinds, since)
#endif
#ifndef VXUI_RETIRED_EVENT
#define VXUI_RETIRED_EVENT(name)
#endif
#ifndef VXUI_PHASE
#define VXUI_PHASE(name, since)
#endif
#ifndef VXUI_RETIRED_PHASE
#define VXUI_RETIRED_PHASE(name)
#endif
#ifndef VXUI_COLOR
#define VXUI_COLOR(name, since)
#endif
#ifndef VXUI_RETIRED_COLOR
#define VXUI_RETIRED_COLOR(name)
#endif
#ifndef VXUI_COMMAND
#define VXUI_COMMAND(name, since)
#endif
#ifndef VXUI_RETIRED_COMMAND
#define VXUI_RETIRED_COMMAND(name)
#endif
#ifndef VXUI_CASES
#define VXUI_CASES(property)
#endif
#ifndef VXUI_CASE
#define VXUI_CASE(property, name, since)
#endif
#ifndef VXUI_RETIRED_CASE
#define VXUI_RETIRED_CASE(property, name)
#endif
#ifndef VXUI_SPAN
#define VXUI_SPAN(name, since)
#endif
#ifndef VXUI_RETIRED_SPAN
#define VXUI_RETIRED_SPAN(name)
#endif
#ifndef VXUI_MENU
#define VXUI_MENU(name, since)
#endif
#ifndef VXUI_RETIRED_MENU
#define VXUI_RETIRED_MENU(name)
#endif
#ifndef VXUI_MENU_FLAG
#define VXUI_MENU_FLAG(name, since)
#endif
#ifndef VXUI_RETIRED_MENU_FLAG
#define VXUI_RETIRED_MENU_FLAG(name)
#endif

VXUI_VERSION(3, 0)

// Creates the view [id] of the native kind in [arg]; a platform view carries its factory name as a string.
VXUI_OP(create, VALUE, 0x10000)
// Destroys the view [id] and its descendants.
VXUI_OP(destroy, NONE, 0x10000)
// Inserts the view [id] into the parent in [arg], before the anchor in the payload, or last for anchor 0.
VXUI_OP(insert, ANCHOR, 0x10000)
// Moves the view [id] within the parent in [arg], before the anchor in the payload, or last for anchor 0.
VXUI_OP(move, ANCHOR, 0x10000)
// Sets the property in [arg] of the view [id] to the value in the payload.
VXUI_OP(set, VALUE, 0x10000)
// Sets the frame of the view [id]: x, y, width and height, relative to its nearest native ancestor.
VXUI_OP(frame, RECT, 0x10000)
// Switches the event kind in [arg] of the view [id] on or off, by bit 0 of the flags.
VXUI_OP(event, NONE, 0x10000)
// Interns the string payload as the name numbered [arg], for platform view properties and events.
VXUI_OP(intern, VALUE, 0x10000)
// Runs the one-off action in [arg] on the view [id], or on the window for id 0, with the value in the payload.
VXUI_OP(command, VALUE, 0x20000)

// No payload.
VXUI_VALUE(none, 0x10000)
// A signed 64-bit integer.
VXUI_VALUE(int, 0x10000)
// A 64-bit float.
VXUI_VALUE(float, 0x10000)
// A boolean, stored as a 64-bit 0 or 1.
VXUI_VALUE(bool, 0x10000)
// UTF-8 text: a 32-bit byte count, the bytes and a NUL.
VXUI_VALUE(string, 0x10000)
// Red, green, blue and alpha as 32-bit floats in extended sRGB, then a 32-bit semantic colour; a semantic colour's alpha multiplies the alpha it resolves to.
VXUI_VALUE(color, 0x10000)
// A 32-bit byte count and the bytes.
VXUI_VALUE(bytes, 0x10000)
// A 32-bit case of an enumerated property.
VXUI_VALUE(enum, 0x10000)
// A start and an end as signed 64-bit integers, such as a selection's UTF-8 offsets.
VXUI_VALUE(range, 0x10001)
// Two colours, each as a color payload without its padding, shown in light mode and in dark mode; taken wherever a color is.
VXUI_VALUE(dynamicColor, 0x20000)
// Two 64-bit floats, x then y, such as an offset.
VXUI_VALUE(vector, 0x20000)
// Four 64-bit floats: top, leading, bottom and trailing, such as a scroll view's content inset.
VXUI_VALUE(insets, 0x20000)
// A 32-bit count of strings, a 32-bit byte count, then that many bytes holding each string as UTF-8 and a NUL.
VXUI_VALUE(strings, 0x20000)
// A gradient, taken by background, fill and a label's color wherever a color is: a 32-bit kind (0 linear, 1 radial, 2 angular), a 32-bit stop count, four 32-bit floats (linear: start x and y, end x and y as fractions of the frame from its top-left corner; radial: centre x and y, start and end radius in points or dp, a negative end radius reaching half the shorter side; angular: centre x and y, start and end angle in degrees clockwise from the right), mirrored in right-to-left layouts, then each stop: its 32-bit float location from 0 to 1, its light and dark colours as color payloads without their padding, and 4 bytes of padding.
VXUI_VALUE(gradient, 0x20000)

// A plain view that holds children.
VXUI_KIND(container, CONTAINER, 0x10000)
// A text label.
VXUI_KIND(label, LABEL, 0x10000)
// A push button.
VXUI_KIND(button, BUTTON, 0x10000)
// An image.
VXUI_KIND(image, IMAGE, 0x10000)
// A single-line editable text field.
VXUI_KIND(textField, TEXT_FIELD, 0x10000)
// A scroll view.
VXUI_KIND(scroll, SCROLL, 0x10000)
// A view made by a registered platform view factory.
VXUI_KIND(platform, PLATFORM, 0x10000)
// The ribbon reading DEBUG that debug builds draw across the top trailing corner of its frame, over everything, letting touches through.
VXUI_KIND(debugBadge, DEBUG_BADGE, 0x10004)
// A view that draws an outline, filled and stroked, over its whole frame; it takes no children.
VXUI_KIND(shape, SHAPE, 0x20000)
// A control that turns a value on and off: a switch or a checkbox, with its title.
VXUI_KIND(toggle, TOGGLE, 0x20000)
// A control that picks a value in a range by dragging.
VXUI_KIND(slider, SLIDER, 0x20000)
// A control that moves a value through a range with two buttons, with its title.
VXUI_KIND(stepper, STEPPER, 0x20000)
// A view that shows work going on, as a spinner or a bar.
VXUI_KIND(progress, PROGRESS, 0x20000)
// An editable text over many lines, growing with its text and scrolling once its frame is shorter.
VXUI_KIND(textEditor, TEXT_EDITOR, 0x20000)
// A control that picks one of its options: a button opening a menu, segments or a wheel, by its pickerStyle.
VXUI_KIND(picker, PICKER, 0x20000)
// A control that picks a moment, its date, its time or both: compact, inline or wheels, by its datePickerStyle.
VXUI_KIND(datePicker, DATE_PICKER, 0x20000)
// A button that opens its menu when tapped.
VXUI_KIND(menuButton, MENU_BUTTON, 0x20000)
// A scrolling list of rows in cells the platform recycles; it holds listCells, which the platform makes and the core names in vxui_list_bind.
VXUI_KIND(list, LIST, 0x20000)
// A cell of a list, made by the platform; it holds the native views of the row the core last bound to it, at their frames.
VXUI_KIND(listCell, LIST_CELL, 0x20000)
// A stack of screens, the last one shown, with the platform's bar, back button, back gesture and transitions; it holds screens, bottom first, and makes its stack match them once per buffer, after the apply that changed them returns.
VXUI_KIND(navStack, NAV_STACK, 0x20000)
// A screen of a stack: a layout root whose frame and safe area the platform gives, reported through vxui_screen_changed; it never takes a frame record.
VXUI_KIND(screen, SCREEN, 0x20000)
// A row of boxes for a short code, one character a box, over a hidden single-line text input whose text it shows; it draws and animates the boxes itself.
VXUI_KIND(codeField, CODE_FIELD, 0x30000)

// The text a label, button, text field, text editor, toggle, stepper or menu button shows, or the title of a progress indicator, picker or date picker.
VXUI_PROP(text, string, LABEL | BUTTON | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 1, "", 0x10000)
// The background colour.
VXUI_PROP(background, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x10000)
// Whether the view is hidden; a hidden view keeps its frame.
VXUI_PROP(hidden, bool, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "false", 0x10000)
// The foreground colour of text, or of an icon.
VXUI_PROP(color, color, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 0, "label", 0x10000)
// Whether a control accepts input.
VXUI_PROP(enabled, bool, BUTTON | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | SLIDER | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 0, "true", 0x10000)
// The label read by assistive technologies.
VXUI_PROP(accessibilityLabel, string, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "", 0x10000)
// The text a field shows, dimmed, while it is empty.
VXUI_PROP(placeholder, string, TEXT_FIELD | TEXT_EDITOR, 1, "", 0x10001)
// The name of the asset an image shows.
VXUI_PROP(asset, string, IMAGE, 1, "", 0x10001)
// The address of an image loaded from the network.
VXUI_PROP(url, string, IMAGE, 1, "", 0x10001)
// The edit serial of the field's text the core last saw; a field edited since drops the next text set.
VXUI_PROP(textSerial, int, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "0", 0x10001)
// The selection of a field, as UTF-8 offsets; equal ends place the cursor.
VXUI_PROP(selection, range, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "0, 0", 0x10001)
// The size of the font of text or of an icon, in points or dp, text scale applied.
VXUI_PROP(fontSize, float, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "16", 0x10001)
// The radius of the corners of a view clipped to a rounded rectangle by clipOutline.
VXUI_PROP(cornerRadius, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x10003)
// The weight of the font of text, 100 (ultra light) to 900 (black) in steps of 100.
VXUI_PROP(fontWeight, int, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "400", 0x10003)
// The design of the system font of text: standard 0, serif 1, rounded 2, monospaced 3.
VXUI_PROP(fontDesign, int, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "0", 0x10003)
// Whether the letters of text slant.
VXUI_PROP(italic, bool, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "false", 0x20000)
// The family of a font bundled with the app or installed on the system; empty for the system font.
VXUI_PROP(fontFamily, string, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "", 0x20000)
// The most lines a label shows; 0 for as many as it needs.
VXUI_PROP(lineLimit, int, LABEL, 1, "0", 0x20000)
// How the lines of a label line up, flipping in right-to-left layouts.
VXUI_PROP(textAlignment, enum, LABEL, 0, "leading", 0x20000)
// Where a label's text that doesn't fit is cut, shown with an ellipsis.
VXUI_PROP(truncation, enum, LABEL, 0, "tail", 0x20000)
// Whether the user can select and copy a label's text.
VXUI_PROP(selectable, bool, LABEL, 0, "false", 0x20000)
// The runs of a label's text with styles of their own, encoded as the VXUI_SPAN entries describe; empty for one style.
VXUI_PROP(spans, bytes, LABEL, 1, "", 0x20000)
// The colour of a border drawn inside the view's edges, following its clip outline.
VXUI_PROP(borderColor, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x20000)
// The width of the view's border, in points or dp.
VXUI_PROP(borderWidth, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// The colour of the shadow the view casts, its alpha the shadow's opacity.
VXUI_PROP(shadowColor, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x20000)
// How far the view's shadow is blurred, in points or dp; Android sets it as the elevation.
VXUI_PROP(shadowRadius, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// How far the view's shadow is moved, x then y; Android ignores it.
VXUI_PROP(shadowOffset, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0x0", 0x20000)
// How opaque the view and its content are drawn, from 0 to 1.
VXUI_PROP(alpha, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1", 0x20000)
// The outline the view's content, background and border are clipped to.
VXUI_PROP(clipOutline, enum, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "none", 0x20000)
// The colour of a control's accents, a label's links and selection.
VXUI_PROP(tint, color, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "accent", 0x20000)
// The outline a shape draws, or each box of a code field draws, a code field starting from a rounded rectangle.
VXUI_PROP(outline, enum, SHAPE | CODE_FIELD, 0, "rectangle", 0x20000)
// The radius of the corners of a shape or code field box whose outline is a rounded rectangle; a code field starts from 8.
VXUI_PROP(outlineRadius, float, SHAPE | CODE_FIELD, 0, "0", 0x20000)
// The colour a shape is filled with.
VXUI_PROP(fill, color, SHAPE, 0, "label", 0x20000)
// The colour of a shape's stroke, drawn inside its outline.
VXUI_PROP(strokeColor, color, SHAPE, 0, "clear", 0x20000)
// The width of a shape's stroke, in points or dp.
VXUI_PROP(strokeWidth, float, SHAPE, 0, "0", 0x20000)
// The look of a button, of the buttonStyle cases.
VXUI_PROP(buttonStyle, enum, BUTTON, 1, "automatic", 0x20000)
// What a button does, for its colour and its place in dialogs and menus.
VXUI_PROP(role, enum, BUTTON, 0, "normal", 0x20000)
// The platform's name of the symbol a button or menu button shows before its title; empty for none.
VXUI_PROP(icon, string, BUTTON | MENU_BUTTON, 1, "", 0x20000)
// Whether a button or menu button shows only its icon, its title read by assistive technologies.
VXUI_PROP(iconOnly, bool, BUTTON | MENU_BUTTON, 1, "false", 0x20000)
// The platform's name of the symbol an image shows, sized and weighted by its font; empty for none.
VXUI_PROP(symbol, string, IMAGE, 1, "", 0x20000)
// Whether a toggle is on.
VXUI_PROP(isOn, bool, TOGGLE, 0, "false", 0x20000)
// The look of a toggle, of the toggleStyle cases.
VXUI_PROP(toggleStyle, enum, TOGGLE, 1, "automatic", 0x20000)
// The value a slider or stepper shows.
VXUI_PROP(value, float, SLIDER | STEPPER, 0, "0", 0x20000)
// The least value of a slider or stepper.
VXUI_PROP(minValue, float, SLIDER | STEPPER, 0, "0", 0x20000)
// The greatest value of a slider or stepper.
VXUI_PROP(maxValue, float, SLIDER | STEPPER, 0, "1", 0x20000)
// The distance between the values of a slider or stepper; 0 for any value.
VXUI_PROP(step, float, SLIDER | STEPPER, 0, "0", 0x20000)
// How much of the work a progress indicator shows is done, from 0 to 1; NaN when that isn't known.
VXUI_PROP(progress, float, PROGRESS, 0, "nan", 0x20000)
// The look of a progress indicator, of the progressStyle cases.
VXUI_PROP(progressStyle, enum, PROGRESS, 1, "automatic", 0x20000)
// The corner radius of a button's shape, or nan for the platform's own; a
// clip outline on the button takes its place.
VXUI_PROP(buttonRadius, float, BUTTON, 0, "nan", 0x20000)
// The keyboard a text input shows, of the keyboardType cases.
VXUI_PROP(keyboardType, enum, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "text", 0x20000)
// What the return key of a text field says it does, of the submitLabel cases.
VXUI_PROP(submitLabel, enum, TEXT_FIELD | CODE_FIELD, 0, "automatic", 0x20000)
// The platform's name of the kind of value a text input holds, for autofill; empty for none.
VXUI_PROP(contentType, string, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "", 0x20000)
// How a text input capitalises what is typed, of the capitalization cases.
VXUI_PROP(capitalization, enum, TEXT_FIELD | TEXT_EDITOR, 0, "sentences", 0x20000)
// Whether a text input corrects and checks the spelling of what is typed.
VXUI_PROP(autocorrection, bool, TEXT_FIELD | TEXT_EDITOR, 0, "true", 0x20000)
// The look of a text field, of the fieldStyle cases.
VXUI_PROP(fieldStyle, enum, TEXT_FIELD, 1, "automatic", 0x20000)
// Whether a text field hides what is typed; correction and capitalisation are then off whatever is set.
VXUI_PROP(secure, bool, TEXT_FIELD, 0, "false", 0x20000)
// The size of a scroll view's content, which its children are placed in.
VXUI_PROP(contentSize, vector, SCROLL, 0, "0x0", 0x20000)
// The space a scroll view adds around its content, past the bars and the keyboard it extends under; offsets count from the content's place at rest inside it.
VXUI_PROP(contentInset, insets, SCROLL | LIST, 0, "0, 0, 0, 0", 0x20000)
// The axes a scroll view scrolls along, of the scrollAxes cases.
VXUI_PROP(scrollAxes, enum, SCROLL, 0, "vertical", 0x20000)
// Whether a scroll view shows its indicators while it scrolls.
VXUI_PROP(showsIndicators, bool, SCROLL | LIST, 0, "true", 0x20000)
// When a scroll view hides the keyboard, of the keyboardDismiss cases.
VXUI_PROP(keyboardDismiss, enum, SCROLL | LIST, 0, "never", 0x20000)
// The labels of a picker's options, in order.
VXUI_PROP(options, strings, PICKER, 1, "", 0x20000)
// The index of the option a picker shows selected; -1 for none.
VXUI_PROP(selectedIndex, int, PICKER, 0, "-1", 0x20000)
// The look of a picker, of the pickerStyle cases.
VXUI_PROP(pickerStyle, enum, PICKER, 1, "automatic", 0x20000)
// The moment a date picker shows, in seconds since 1970 in UTC.
VXUI_PROP(date, float, DATE_PICKER, 0, "0", 0x20000)
// The earliest moment a date picker allows, in seconds since 1970 in UTC; NaN for no limit.
VXUI_PROP(minDate, float, DATE_PICKER, 0, "nan", 0x20000)
// The latest moment a date picker allows, in seconds since 1970 in UTC; NaN for no limit.
VXUI_PROP(maxDate, float, DATE_PICKER, 0, "nan", 0x20000)
// The parts of a moment a date picker shows and sets, of the dateComponents cases.
VXUI_PROP(dateComponents, enum, DATE_PICKER, 1, "date", 0x20000)
// The look of a date picker, of the datePickerStyle cases.
VXUI_PROP(datePickerStyle, enum, DATE_PICKER, 1, "automatic", 0x20000)
// The menu a menu button opens when tapped, or any other view when long-pressed, encoded as the VXUI_MENU entries describe; empty for none.
VXUI_PROP(menu, bytes, CONTAINER | LABEL | BUTTON | IMAGE | SHAPE | MENU_BUTTON, 0, "", 0x20000)
// Whether a menu picker draws its title on its leading edge, as a form's row label, and fills the width offered.
VXUI_PROP(showsTitle, bool, PICKER, 1, "false", 0x20000)
// Whether a button drawn with no shape drops its leading and trailing insets, so its title lines up with the text of the rows around it; set on a button that is a form's row.
VXUI_PROP(flush, bool, BUTTON, 1, "false", 0x20000)
// Whether a button shows views placed in it rather than a title and icon; sent once, in the buffer that creates the button and before its other properties.
VXUI_PROP(content, bool, BUTTON, 0, "false", 0x20000)
// How an image is drawn in its frame, of the contentMode cases.
VXUI_PROP(contentMode, enum, IMAGE, 0, "fit", 0x20000)
// Whether an image takes the size it is offered rather than its own.
VXUI_PROP(resizable, bool, IMAGE, 1, "false", 0x20000)
// Whether an image is drawn as a shape in the foreground colour, ignoring its own colours.
VXUI_PROP(template, bool, IMAGE, 0, "false", 0x20000)
// The encoded bytes of an image (PNG, JPEG, WebP or HEIC), decoded off the main thread at the size it is drawn; empty for none.
VXUI_PROP(imageData, bytes, IMAGE, 1, "", 0x20000)
// Where an image sits in its frame when it doesn't cover it or overflows it, of the imageAlignment cases; leading and trailing follow the layout direction.
VXUI_PROP(imageAlignment, enum, IMAGE, 0, "center", 0x20000)
// The axes an image repeats along at its own size, filling its frame from the top leading corner, of the tile cases.
VXUI_PROP(tile, enum, IMAGE, 0, "none", 0x20000)
// The edges of an image, in points, kept at their size while the middle stretches to fill the frame; zero for none.
VXUI_PROP(capInsets, insets, IMAGE, 0, "0, 0, 0, 0", 0x20000)
// The colour blended over an image by blendMode, clear for none.
VXUI_PROP(blendColor, color, IMAGE, 0, "clear", 0x20000)
// How blendColor meets an image's pixels, of the blendMode cases.
VXUI_PROP(blendMode, enum, IMAGE, 0, "multiply", 0x20000)
// How an image's pixels are sampled when it is drawn at another size, of the interpolation cases.
VXUI_PROP(interpolation, enum, IMAGE, 0, "low", 0x20000)
// Whether an image is drawn mirrored when the layout direction is right to left.
VXUI_PROP(flipsForRightToLeft, bool, IMAGE, 0, "false", 0x20000)
// Whether an animated image plays, of the animation cases.
VXUI_PROP(animation, enum, IMAGE, 0, "automatic", 0x20000)
// The pixels per point of an image from bytes.
VXUI_PROP(imageScale, float, IMAGE, 1, "1", 0x20000)
// The path of an image file shown, decoded off the main thread at the size it is drawn; "" for none.
VXUI_PROP(file, string, IMAGE, 1, "", 0x20000)
// How an image from a file or the network appears once decoded, of the loadTransition cases; none under reduced motion.
VXUI_PROP(loadTransition, enum, IMAGE, 0, "none", 0x20000)
// How much the view is drawn larger, x then y, around its anchor; layout and its frame are unchanged.
VXUI_PROP(scale, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1x1", 0x20000)
// How far the view is turned around its anchor, in degrees clockwise.
VXUI_PROP(rotation, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// How far the view is tilted in depth through its anchor, in degrees, x then y: the turn around its horizontal axis, top edge away, applied after the turn around its vertical axis, left edge nearer.
VXUI_PROP(tilt, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0x0", 0x20000)
// How far the eye is from the view for tilt, in points or dp.
VXUI_PROP(perspective, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1000", 0x20000)
// The point the view scales and turns around, x then y, as fractions of its frame from its top-left corner, mirrored in right-to-left layouts.
VXUI_PROP(anchor, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0.5x0.5", 0x20000)
// The look of a list, of the listStyle cases.
VXUI_PROP(listStyle, enum, LIST, 0, "automatic", 0x20000)
// The number of columns a list lays its cells out in, each an equal share of its width; 1 for rows.
VXUI_PROP(columns, int, LIST, 0, "1", 0x20000)
// The height of the row a cell shows, sent when a bound row's height changes after its bind; the list lays the cell out again at it.
VXUI_PROP(rowHeight, float, LIST_CELL, 0, "0", 0x20000)
// Where a scroll view or a list comes to rest when a drag ends, of the scrollSnap cases.
VXUI_PROP(scrollSnap, enum, SCROLL | LIST, 0, "none", 0x20000)
// The offsets along its main axis a scroll view that snaps to children comes to rest at, from the content's place at rest, ascending, each a little-endian signed 32-bit count of 1/256 points; empty for none.
VXUI_PROP(snapOffsets, bytes, SCROLL, 0, "", 0x20000)
// Whether a scroll view or a list scrolls when dragged; the app can still scroll it.
VXUI_PROP(scrollEnabled, bool, SCROLL | LIST, 0, "true", 0x20000)
// The title a screen shows in its bar, and its back button above it.
VXUI_PROP(title, string, SCREEN, 1, "", 0x20000)
// How a screen's title is shown in its bar, of the titleDisplay cases.
VXUI_PROP(titleDisplay, enum, SCREEN, 1, "automatic", 0x20000)
// Whether a screen hides its bar while it is the top one; its top inset then drops to the status bar.
VXUI_PROP(barHidden, bool, SCREEN, 1, "false", 0x20000)
// The id tests and automation tools find a view by, which assistive technologies don't read; empty for none.
VXUI_PROP(testId, string, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | TEXT_EDITOR | PICKER | DATE_PICKER | MENU_BUTTON | LIST | LIST_CELL | NAV_STACK | SCREEN, 0, "", 0x20001)
// The colour of the status bar's content while a screen is the visible one, of the statusBarStyle cases.
VXUI_PROP(statusBarStyle, enum, SCREEN, 0, "app", 0x20002)
// Whether the status bar is hidden while a screen is the visible one; the platform reports the safe area that gives back.
VXUI_PROP(statusBarHidden, bool, SCREEN, 0, "false", 0x20002)
// How the status bar changes when a screen becomes the visible one or changes its values, of the statusBarAnimation cases.
VXUI_PROP(statusBarAnimation, enum, SCREEN, 0, "fade", 0x20002)
// The colour of the system navigation bar's icons while a screen is the visible one, of the navBarStyle cases; Android only.
VXUI_PROP(navBarStyle, enum, SCREEN, 0, "app", 0x20002)
// The number of boxes of a code field, and the most characters it holds.
VXUI_PROP(codeLength, int, CODE_FIELD, 1, "6", 0x30000)
// The width and height of each box of a code field.
VXUI_PROP(codeBox, vector, CODE_FIELD, 1, "48x56", 0x30000)
// The gap between the boxes of a code field.
VXUI_PROP(codeSpacing, float, CODE_FIELD, 1, "8", 0x30000)
// The shape of a code field's cursor, in the box that takes the next character.
VXUI_PROP(codeCursor, enum, CODE_FIELD, 0, "bar", 0x30000)
// How a character entered in a code field appears in its box.
VXUI_PROP(codeEntry, enum, CODE_FIELD, 0, "scale", 0x30000)
// Whether a code field is drawn in its error state; turning it on shakes the row and announces codeErrorMessage.
VXUI_PROP(codeError, bool, CODE_FIELD, 0, "false", 0x30000)
// What assistive technologies announce when a code field's error state turns on; sent before codeError.
VXUI_PROP(codeErrorMessage, string, CODE_FIELD, 0, "", 0x30000)
// The character a code field shows in place of each entered one, or "" for the characters themselves.
VXUI_PROP(codeObscure, string, CODE_FIELD, 0, "", 0x30000)
// The character a code field shows in each empty box, in the placeholder colour, or "" for none.
VXUI_PROP(codePlaceholder, string, CODE_FIELD, 0, "", 0x30000)
// The haptic feedback a code field gives for each edit, of the codeHaptics cases; any but none also buzzes when it shakes.
VXUI_PROP(codeHaptics, enum, CODE_FIELD, 0, "selection", 0x30000)
// The fill of a code field's boxes in the idle state.
VXUI_PROP(codeIdleFill, color, CODE_FIELD, 0, "clear", 0x30000)
// The border colour of a code field's boxes in the idle state.
VXUI_PROP(codeIdleBorder, color, CODE_FIELD, 0, "separator", 0x30000)
// The border width of a code field's boxes in the idle state.
VXUI_PROP(codeIdleBorderWidth, float, CODE_FIELD, 0, "1", 0x30000)
// The fill of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedFill, color, CODE_FIELD, 0, "clear", 0x30000)
// The border colour of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedBorder, color, CODE_FIELD, 0, "accent", 0x30000)
// The border width of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedBorderWidth, float, CODE_FIELD, 0, "2", 0x30000)
// The fill of a code field's boxes in the filled state.
VXUI_PROP(codeFilledFill, color, CODE_FIELD, 0, "clear", 0x30000)
// The border colour of a code field's boxes in the filled state.
VXUI_PROP(codeFilledBorder, color, CODE_FIELD, 0, "separator", 0x30000)
// The border width of a code field's boxes in the filled state.
VXUI_PROP(codeFilledBorderWidth, float, CODE_FIELD, 0, "1", 0x30000)
// The fill of a code field's boxes in the error state.
VXUI_PROP(codeErrorFill, color, CODE_FIELD, 0, "clear", 0x30000)
// The border colour of a code field's boxes in the error state.
VXUI_PROP(codeErrorBorder, color, CODE_FIELD, 0, "error", 0x30000)
// The border width of a code field's boxes in the error state.
VXUI_PROP(codeErrorBorderWidth, float, CODE_FIELD, 0, "1", 0x30000)
// The fill of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledFill, color, CODE_FIELD, 0, "clear", 0x30000)
// The border colour of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledBorder, color, CODE_FIELD, 0, "separator", 0x30000)
// The border width of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledBorderWidth, float, CODE_FIELD, 0, "1", 0x30000)
// Whether a code field gives up the focus, hiding the keyboard, after the user's edit that fills its last box.
VXUI_PROP(codeDismissOnComplete, bool, CODE_FIELD, 0, "true", 0x30000)
// The characters a code field keeps, of the codeCharacters cases; others in an edit are dropped.
VXUI_PROP(codeCharacters, enum, CODE_FIELD, 0, "digits", 0x30000)
// The characters a code field keeps when codeCharacters is custom.
VXUI_PROP(codeCustomCharacters, string, CODE_FIELD, 0, "", 0x30000)
// The colour of a code field's cursor.
VXUI_PROP(codeCursorColor, color, CODE_FIELD, 0, "label", 0x30000)
// Whether a code field's cursor blinks; Reduce Motion stops it either way.
VXUI_PROP(codeCursorBlinks, bool, CODE_FIELD, 0, "true", 0x30000)
// Whether a code field takes the focus but no edits, showing no keyboard.
VXUI_PROP(codeReadOnly, bool, CODE_FIELD, 0, "false", 0x30000)
// Whether a code field's row of boxes runs right to left, the first character in the rightmost box.
VXUI_PROP(codeRightToLeft, bool, CODE_FIELD, 0, "false", 0x30000)

// A tap or click.
VXUI_EVENT(tap, CONTAINER | LABEL | BUTTON | IMAGE, 0x10000)
// A long press, with phases.
VXUI_EVENT(longPress, CONTAINER | LABEL | BUTTON | IMAGE, 0x10000)
// The text of a field changed; carries the whole text.
VXUI_EVENT(textChange, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The selection of a field changed.
VXUI_EVENT(selectionChange, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The return key was pressed in a field.
VXUI_EVENT(submit, TEXT_FIELD | CODE_FIELD, 0x10000)
// The view gained focus (began) or lost it (ended).
VXUI_EVENT(focus, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The scroll offset changed, with phases, once per frame at most; dx and dy carry the offset from the content's place at rest.
VXUI_EVENT(scroll, SCROLL | LIST, 0x10000)
// An event of a platform view, named by an interned number.
VXUI_EVENT(platform, PLATFORM, 0x10000)
// A field's input method began, changed or ended uncommitted text; carries its range.
VXUI_EVENT(composition, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10001)
// The keyboard is about to show (began), move (changed) or hide (ended), sent to id 0 before the environment that holds its overlap: value is the overlap, dx the duration in seconds and flags the platform's animation curve.
VXUI_EVENT(keyboard, 0, 0x10002)
// A link span of a label was tapped; serial is the span's index.
VXUI_EVENT(link, LABEL, 0x20000)
// The user changed a control's value, carried in value: 1 or 0 for a toggle, the number for a slider or stepper, the option's index for a picker, the seconds since 1970 in UTC for a date picker; a slider's drag has phases.
VXUI_EVENT(valueChange, TOGGLE | SLIDER | STEPPER | PICKER | DATE_PICKER, 0x20000)
// A scroll view came to rest after a drag, a deceleration or an animated scroll, or a list also after any scrollToItem or a change of its rows that moved its offset; dx and dy carry the offset from the content's place at rest.
VXUI_EVENT(scrollEnd, SCROLL | LIST, 0x20000)
// An entry of the view's menu was chosen; serial is its index among the encoded entries.
VXUI_EVENT(menuSelect, CONTAINER | LABEL | BUTTON | IMAGE | SHAPE | MENU_BUTTON, 0x20000)
// An image from a file or bytes finished decoding: phase ended with its pixel size in dx and dy, or cancelled with why in serial: 1 network, 2 decode, 3 notFound, 4 cancelled.
VXUI_EVENT(imageLoad, IMAGE, 0x20000)
// The platform popped screens of a stack by its back button or gesture or by system back; value is the number of screens left above the bottom one.
VXUI_EVENT(pop, NAV_STACK, 0x20000)
// A back gesture started on a stack and is about to show the screen below the top one; value is that screen's depth, 0 for the bottom one.
VXUI_EVENT(reveal, NAV_STACK, 0x20000)
// An edit by the user filled the last box of a code field; it carries the text.
VXUI_EVENT(complete, CODE_FIELD, 0x30000)

// A continuous event started.
VXUI_PHASE(began, 0x10000)
// A continuous event moved on.
VXUI_PHASE(changed, 0x10000)
// A continuous event finished.
VXUI_PHASE(ended, 0x10000)
// The platform took over a continuous event.
VXUI_PHASE(cancelled, 0x10000)

// The colour of primary text.
VXUI_COLOR(label, 0x10000)
// The colour of secondary text.
VXUI_COLOR(secondaryLabel, 0x10000)
// The colour of a screen's background.
VXUI_COLOR(background, 0x10000)
// The app's accent colour.
VXUI_COLOR(accent, 0x10000)
// The colour of placeholder text and disabled content.
VXUI_COLOR(tertiaryLabel, 0x10001)
// The colour of cards, grouped rows and sheets over the background.
VXUI_COLOR(surface, 0x10001)
// The colour of dividers and hairline borders.
VXUI_COLOR(separator, 0x10001)
// The colour of errors and destructive actions.
VXUI_COLOR(error, 0x10001)
// The colour of confirmations and completed states.
VXUI_COLOR(success, 0x10001)
// The colour of states that need attention but aren't errors.
VXUI_COLOR(warning, 0x10001)
// The colour of fills behind controls, such as a search field or a track.
VXUI_COLOR(fill, 0x20000)
// The colour of the background of grouped lists and forms.
VXUI_COLOR(groupedBackground, 0x20000)
// The colour of rows and cards on the grouped background.
VXUI_COLOR(groupedSurface, 0x20000)
// The colour of text and icons on the accent colour.
VXUI_COLOR(onAccent, 0x20000)

// Opens the URL in the string payload with the platform's handler for it; sent to the window.
VXUI_COMMAND(openUrl, 0x20000)
// Gives the text input [id] the keyboard focus, showing the keyboard; no payload.
VXUI_COMMAND(focus, 0x20000)
// Takes the keyboard focus from the text input [id], or from any text input for the window, hiding the keyboard; no payload.
VXUI_COMMAND(blur, 0x20000)
// Scrolls the scroll view [id] to the offset in the vector payload, from the content's place at rest, animated when bit 0 of the flags is set.
VXUI_COMMAND(scrollTo, 0x20000)
// Changes the sections and items of the list [id], applied as one batch after the call into the core that sent it returns; the bytes payload is described by vxui_list_change.
VXUI_COMMAND(listUpdate, 0x20000)
// Scrolls the list [id] so the item in the vector payload, section then item, is at the top of its visible area, in the middle when bit 1 of the flags is set or at the bottom when bit 2 is, as far as the content allows, animated when bit 0 is set; the first item at the top and the last at the bottom are the content's ends.
VXUI_COMMAND(scrollToItem, 0x20000)
// Makes the next change of the stack [id]'s screens in this buffer, and its bar, take effect at once, without a transition; no payload.
VXUI_COMMAND(skipAnimation, 0x20000)

VXUI_CASES(textAlignment)
// The lines line up on the leading edge.
VXUI_CASE(textAlignment, leading, 0x20000)
// Each line is centred.
VXUI_CASE(textAlignment, center, 0x20000)
// The lines line up on the trailing edge.
VXUI_CASE(textAlignment, trailing, 0x20000)

VXUI_CASES(truncation)
// The end of the text is cut.
VXUI_CASE(truncation, tail, 0x20000)
// The start of the text is cut.
VXUI_CASE(truncation, head, 0x20000)
// The middle of the text is cut.
VXUI_CASE(truncation, middle, 0x20000)

VXUI_CASES(clipOutline)
// Nothing is clipped.
VXUI_CASE(clipOutline, none, 0x20000)
// Clipped to the frame.
VXUI_CASE(clipOutline, rectangle, 0x20000)
// Clipped to a rectangle with corners of the radius in cornerRadius, at most half the shorter side.
VXUI_CASE(clipOutline, roundedRectangle, 0x20000)
// Clipped to the largest circle centred in the frame.
VXUI_CASE(clipOutline, circle, 0x20000)
// Clipped to a rounded rectangle whose radius is half its shorter side.
VXUI_CASE(clipOutline, capsule, 0x20000)

VXUI_CASES(outline)
// The frame.
VXUI_CASE(outline, rectangle, 0x20000)
// A rectangle with corners of the radius in outlineRadius, at most half the shorter side.
VXUI_CASE(outline, roundedRectangle, 0x20000)
// The largest circle centred in the frame.
VXUI_CASE(outline, circle, 0x20000)
// A rounded rectangle whose radius is half its shorter side.
VXUI_CASE(outline, capsule, 0x20000)

VXUI_CASES(buttonStyle)
// The platform's own look: tinted text on iOS, a filled button on Android.
VXUI_CASE(buttonStyle, automatic, 0x20000)
// The title in the tint colour, with no shape.
VXUI_CASE(buttonStyle, text, 0x20000)
// A shape lightly tinted, the title in the tint colour.
VXUI_CASE(buttonStyle, tinted, 0x20000)
// A shape in the tint colour, the title in the colour on it.
VXUI_CASE(buttonStyle, filled, 0x20000)
// An outline in the tint colour.
VXUI_CASE(buttonStyle, outlined, 0x20000)
// The title or content in the foreground colour, with no tint and no shape.
VXUI_CASE(buttonStyle, plain, 0x20000)

VXUI_CASES(role)
// An ordinary action.
VXUI_CASE(role, normal, 0x20000)
// An action that deletes or can't be undone, drawn in the error colour.
VXUI_CASE(role, destructive, 0x20000)
// An action that dismisses without changing anything.
VXUI_CASE(role, cancel, 0x20000)
// A link that opens a URL, read as a link.
VXUI_CASE(role, link, 0x20000)

VXUI_CASES(toggleStyle)
// The platform's own look, a switch.
VXUI_CASE(toggleStyle, automatic, 0x20000)
// A sliding switch after the title, filling the width offered.
VXUI_CASE(toggleStyle, switch, 0x20000)
// A box with a check mark before the title.
VXUI_CASE(toggleStyle, checkbox, 0x20000)

VXUI_CASES(progressStyle)
// A spinner without a progress, a bar with one.
VXUI_CASE(progressStyle, automatic, 0x20000)
// A spinner, or a ring filling up with a progress.
VXUI_CASE(progressStyle, spinner, 0x20000)
// A bar filling the width offered, moving to and fro without a progress.
VXUI_CASE(progressStyle, bar, 0x20000)

VXUI_CASES(keyboardType)
// The platform's keyboard for text.
VXUI_CASE(keyboardType, text, 0x20000)
// Digits only.
VXUI_CASE(keyboardType, number, 0x20000)
// Digits and the decimal separator.
VXUI_CASE(keyboardType, decimal, 0x20000)
// A phone dial pad.
VXUI_CASE(keyboardType, phone, 0x20000)
// Text with the at sign and the dot at hand.
VXUI_CASE(keyboardType, email, 0x20000)
// Text with the slash and the dot at hand.
VXUI_CASE(keyboardType, url, 0x20000)

VXUI_CASES(submitLabel)
// The platform's own return key.
VXUI_CASE(submitLabel, automatic, 0x20000)
// Done.
VXUI_CASE(submitLabel, done, 0x20000)
// Go.
VXUI_CASE(submitLabel, go, 0x20000)
// Next.
VXUI_CASE(submitLabel, next, 0x20000)
// Search.
VXUI_CASE(submitLabel, search, 0x20000)
// Send.
VXUI_CASE(submitLabel, send, 0x20000)

VXUI_CASES(capitalization)
// The first letter of each sentence.
VXUI_CASE(capitalization, sentences, 0x20000)
// Nothing is capitalised.
VXUI_CASE(capitalization, none, 0x20000)
// The first letter of each word.
VXUI_CASE(capitalization, words, 0x20000)
// Every letter.
VXUI_CASE(capitalization, characters, 0x20000)

VXUI_CASES(fieldStyle)
// The platform's own field: a rounded rectangle on iOS, a filled box on Android.
VXUI_CASE(fieldStyle, automatic, 0x20000)
// An outline around the text.
VXUI_CASE(fieldStyle, bordered, 0x20000)
// The text alone, for fields whose look comes from around them.
VXUI_CASE(fieldStyle, borderless, 0x20000)

VXUI_CASES(scrollAxes)
// Up and down only.
VXUI_CASE(scrollAxes, vertical, 0x20000)
// Leading and trailing only.
VXUI_CASE(scrollAxes, horizontal, 0x20000)
// Along both axes.
VXUI_CASE(scrollAxes, both, 0x20000)

VXUI_CASES(keyboardDismiss)
// Scrolling leaves the keyboard up.
VXUI_CASE(keyboardDismiss, never, 0x20000)
// A drag that scrolls hides the keyboard.
VXUI_CASE(keyboardDismiss, onDrag, 0x20000)
// The keyboard follows a drag down and hides when the drag carries it off; Android hides it when the drag starts.
VXUI_CASE(keyboardDismiss, interactive, 0x20000)

VXUI_CASES(listStyle)
// The platform's default look, plain rows on both platforms.
VXUI_CASE(listStyle, automatic, 0x20000)
// Rows from edge to edge with separators.
VXUI_CASE(listStyle, plain, 0x20000)
// Each section's rows on a rounded card inset from the edges.
VXUI_CASE(listStyle, inset, 0x20000)
// Sections on cards from edge to edge, on the grouped background.
VXUI_CASE(listStyle, grouped, 0x20000)

VXUI_CASES(pickerStyle)
// The platform's own look, a button opening a menu.
VXUI_CASE(pickerStyle, automatic, 0x20000)
// A button showing the selected option that opens a menu of them.
VXUI_CASE(pickerStyle, menu, 0x20000)
// The options side by side, the selected one marked.
VXUI_CASE(pickerStyle, segmented, 0x20000)
// A spinning wheel.
VXUI_CASE(pickerStyle, wheel, 0x20000)

VXUI_CASES(datePickerStyle)
// The platform's own look, compact.
VXUI_CASE(datePickerStyle, automatic, 0x20000)
// The title and the moment as a button that opens a calendar or clock.
VXUI_CASE(datePickerStyle, compact, 0x20000)
// A calendar or clock in place.
VXUI_CASE(datePickerStyle, inline, 0x20000)
// Spinning wheels.
VXUI_CASE(datePickerStyle, wheel, 0x20000)

VXUI_CASES(dateComponents)
// The day only; the time is local midnight.
VXUI_CASE(dateComponents, date, 0x20000)
// The time of day only; the date is kept.
VXUI_CASE(dateComponents, time, 0x20000)
// The day and the time of day.
VXUI_CASE(dateComponents, dateAndTime, 0x20000)

VXUI_CASES(contentMode)
// The largest size with the image's aspect ratio inside the frame, centred.
VXUI_CASE(contentMode, fit, 0x20000)
// The smallest size with the image's aspect ratio covering the frame, centred.
VXUI_CASE(contentMode, fill, 0x20000)
// The whole frame, the image's aspect ratio ignored.
VXUI_CASE(contentMode, stretch, 0x20000)
// The frame's width, with the image's aspect ratio, placed by imageAlignment.
VXUI_CASE(contentMode, fitWidth, 0x20000)
// The frame's height, with the image's aspect ratio, placed by imageAlignment.
VXUI_CASE(contentMode, fitHeight, 0x20000)
// The image's own size, placed by imageAlignment.
VXUI_CASE(contentMode, original, 0x20000)
// As fit, but never larger than the image's own size.
VXUI_CASE(contentMode, scaleDown, 0x20000)

VXUI_CASES(imageAlignment)
// At the top leading corner.
VXUI_CASE(imageAlignment, topLeading, 0x20000)
// At the top, centred across.
VXUI_CASE(imageAlignment, top, 0x20000)
// At the top trailing corner.
VXUI_CASE(imageAlignment, topTrailing, 0x20000)
// At the leading edge, centred down.
VXUI_CASE(imageAlignment, leading, 0x20000)
// In the centre.
VXUI_CASE(imageAlignment, center, 0x20000)
// At the trailing edge, centred down.
VXUI_CASE(imageAlignment, trailing, 0x20000)
// At the bottom leading corner.
VXUI_CASE(imageAlignment, bottomLeading, 0x20000)
// At the bottom, centred across.
VXUI_CASE(imageAlignment, bottom, 0x20000)
// At the bottom trailing corner.
VXUI_CASE(imageAlignment, bottomTrailing, 0x20000)

VXUI_CASES(tile)
// Drawn once.
VXUI_CASE(tile, none, 0x20000)
// Repeated across.
VXUI_CASE(tile, horizontal, 0x20000)
// Repeated down.
VXUI_CASE(tile, vertical, 0x20000)
// Repeated across and down.
VXUI_CASE(tile, both, 0x20000)

VXUI_CASES(blendMode)
// The colour times the pixel; transparent pixels take the colour.
VXUI_CASE(blendMode, multiply, 0x20000)
// The inverse of the inverses multiplied, which lightens.
VXUI_CASE(blendMode, screen, 0x20000)
// Multiply or screen by the pixel's lightness.
VXUI_CASE(blendMode, overlay, 0x20000)
// The darker of the colour and the pixel.
VXUI_CASE(blendMode, darken, 0x20000)
// The lighter of the colour and the pixel.
VXUI_CASE(blendMode, lighten, 0x20000)
// The colour where the image is opaque, over its pixels by the colour's alpha.
VXUI_CASE(blendMode, sourceAtop, 0x20000)

VXUI_CASES(interpolation)
// Smoothed between neighbouring pixels.
VXUI_CASE(interpolation, low, 0x20000)
// The nearest pixel, for pixel art.
VXUI_CASE(interpolation, none, 0x20000)
// Smoothed, with mipmaps when drawn much smaller.
VXUI_CASE(interpolation, high, 0x20000)

VXUI_CASES(animation)
// Plays unless the person asked for reduced motion.
VXUI_CASE(animation, automatic, 0x20000)
// Plays.
VXUI_CASE(animation, on, 0x20000)
// Shows the first frame.
VXUI_CASE(animation, off, 0x20000)

VXUI_CASES(loadTransition)
// Shown at once.
VXUI_CASE(loadTransition, none, 0x20000)
// Faded in over a quarter of a second.
VXUI_CASE(loadTransition, fade, 0x20000)

VXUI_CASES(scrollSnap)
// Wherever the drag and the deceleration leave it.
VXUI_CASE(scrollSnap, none, 0x20000)
// On a whole page: a multiple of the view's size, one page per drag.
VXUI_CASE(scrollSnap, paging, 0x20000)
// With a child's start at the start of the visible area: a list's row, or one of a scroll view's snapOffsets.
VXUI_CASE(scrollSnap, start, 0x20000)
// With a child's centre at the centre of the visible area.
VXUI_CASE(scrollSnap, center, 0x20000)
// With a child's end at the end of the visible area.
VXUI_CASE(scrollSnap, end, 0x20000)

VXUI_CASES(titleDisplay)
// Large at the bottom of a stack and in the bar above it, as the platform does.
VXUI_CASE(titleDisplay, automatic, 0x20000)
// Large below the bar, shrinking into it as the content scrolls.
VXUI_CASE(titleDisplay, large, 0x20000)
// In the bar.
VXUI_CASE(titleDisplay, inline, 0x20000)

VXUI_CASES(statusBarStyle)
// The app's default, from the [app] table, else automatic.
VXUI_CASE(statusBarStyle, app, 0x20002)
// Follows the colour scheme: light content in dark mode, dark in light.
VXUI_CASE(statusBarStyle, automatic, 0x20002)
// Light content, for dark backgrounds.
VXUI_CASE(statusBarStyle, light, 0x20002)
// Dark content, for light backgrounds.
VXUI_CASE(statusBarStyle, dark, 0x20002)

VXUI_CASES(navBarStyle)
// The app's default, from the [app] table, else automatic.
VXUI_CASE(navBarStyle, app, 0x20002)
// Follows the colour scheme: light icons in dark mode, dark in light.
VXUI_CASE(navBarStyle, automatic, 0x20002)
// Light icons, for dark backgrounds.
VXUI_CASE(navBarStyle, light, 0x20002)
// Dark icons, for light backgrounds.
VXUI_CASE(navBarStyle, dark, 0x20002)

VXUI_CASES(statusBarAnimation)
// Fades the bar in or out.
VXUI_CASE(statusBarAnimation, fade, 0x20002)
// Changes the bar at once.
VXUI_CASE(statusBarAnimation, none, 0x20002)
// Slides the bar off or onto the top edge.
VXUI_CASE(statusBarAnimation, slide, 0x20002)
VXUI_CASES(codeCursor)
// A bar where the next character goes.
VXUI_CASE(codeCursor, bar, 0x30000)
// A line along the bottom of the box.
VXUI_CASE(codeCursor, underline, 0x30000)
// No cursor.
VXUI_CASE(codeCursor, none, 0x30000)
VXUI_CASES(codeEntry)
// The character appears at once.
VXUI_CASE(codeEntry, none, 0x30000)
// The character fades in.
VXUI_CASE(codeEntry, fade, 0x30000)
// The character grows from 0.6 of its size.
VXUI_CASE(codeEntry, scale, 0x30000)
// The character slides in from the trailing side of its box.
VXUI_CASE(codeEntry, slide, 0x30000)
// The character turns once as it appears.
VXUI_CASE(codeEntry, rotation, 0x30000)
VXUI_CASES(codeHaptics)
// No feedback.
VXUI_CASE(codeHaptics, none, 0x30000)
// The platform's selection tick.
VXUI_CASE(codeHaptics, selection, 0x30000)
// A light impact.
VXUI_CASE(codeHaptics, light, 0x30000)
// A medium impact.
VXUI_CASE(codeHaptics, medium, 0x30000)
// A heavy impact.
VXUI_CASE(codeHaptics, heavy, 0x30000)
VXUI_CASES(codeCharacters)
// The digits 0 to 9.
VXUI_CASE(codeCharacters, digits, 0x30000)
// The ASCII letters and digits.
VXUI_CASE(codeCharacters, alphanumeric, 0x30000)
// The characters of codeCustomCharacters.
VXUI_CASE(codeCharacters, custom, 0x30000)

// Encoded spans are a 32-bit count, then for each span its start and end as
// UTF-8 offsets and the bits of the attributes it sets, all 32-bit, followed
// by the values of those attributes in the order of their bits. Every field
// is little-endian and 4-byte aligned.
//
// The font size, a 64-bit float.
VXUI_SPAN(size, 0x20000)
// The font weight, 100 to 900, 32-bit.
VXUI_SPAN(weight, 0x20000)
// The design of the system font, as fontDesign numbers it, 32-bit.
VXUI_SPAN(design, 0x20000)
// The letters slant; no value.
VXUI_SPAN(italic, 0x20000)
// The font family: a 32-bit byte count, the UTF-8 bytes and a NUL, padded to 4.
VXUI_SPAN(family, 0x20000)
// The colour of the text, as a color payload without its padding.
VXUI_SPAN(color, 0x20000)
// The colour of the text in dark mode, as a color payload without its padding, after color.
VXUI_SPAN(darkColor, 0x20000)
// The text is underlined; no value.
VXUI_SPAN(underline, 0x20000)
// The text is struck through; no value.
VXUI_SPAN(strikethrough, 0x20000)
// The span is a link, drawn in the tint colour unless it sets one; no value.
VXUI_SPAN(link, 0x20000)

// An encoded menu is a 32-bit count of entries, then each entry depth
// first: its kind, 8-bit; the bits of its flags, 8-bit; the number of
// entries directly inside it, 16-bit; its title and the platform's name of
// its icon, each UTF-8 and a NUL, the icon empty for none. Numbers are
// little-endian and nothing is padded. An entry's index is its place in
// this order, counting from 0.
//
// An item that runs an action.
VXUI_MENU(item, 0x20000)
// A group of entries set apart from the others, with a title or "".
VXUI_MENU(section, 0x20000)
// A nested menu.
VXUI_MENU(submenu, 0x20000)
// The item shows a check mark.
VXUI_MENU_FLAG(checked, 0x20000)
// The item deletes or can't be undone, drawn in the error colour.
VXUI_MENU_FLAG(destructive, 0x20000)
// The item is dimmed and can't be chosen.
VXUI_MENU_FLAG(disabled, 0x20000)

#undef VXUI_VERSION
#undef VXUI_OP
#undef VXUI_RETIRED_OP
#undef VXUI_VALUE
#undef VXUI_RETIRED_VALUE
#undef VXUI_KIND
#undef VXUI_RETIRED_KIND
#undef VXUI_PROP
#undef VXUI_RETIRED_PROP
#undef VXUI_EVENT
#undef VXUI_RETIRED_EVENT
#undef VXUI_PHASE
#undef VXUI_RETIRED_PHASE
#undef VXUI_COLOR
#undef VXUI_RETIRED_COLOR
#undef VXUI_COMMAND
#undef VXUI_RETIRED_COMMAND
#undef VXUI_CASES
#undef VXUI_CASE
#undef VXUI_RETIRED_CASE
#undef VXUI_SPAN
#undef VXUI_RETIRED_SPAN
#undef VXUI_MENU
#undef VXUI_RETIRED_MENU
#undef VXUI_MENU_FLAG
#undef VXUI_RETIRED_MENU_FLAG
