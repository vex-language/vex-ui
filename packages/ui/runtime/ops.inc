// The table of patch operations, value kinds, native kinds, properties, event
// kinds, event phases and semantic colours shared by the core and every
// backend.
//
// The C header expands it with X-macros, and tools/opsgen.sh writes the Vex
// enums in ops.vx from it, so each number is written here once. Every entry
// stays on one line. Numbers are never reused; adding an entry is a minor
// version bump, changing one a major bump. A comment line directly above an
// entry is its doc comment. Including this file expands the macros the
// includer defines and ignores the rest. Its .inc name puts it in the
// header hash vex keys cached C objects on, so a change here rebuilds them.
//
// VXUI_VERSION(major, minor)
// VXUI_OP(name, number, payload, since)
// VXUI_VALUE(name, number, since)
// VXUI_KIND(name, mask, number, since)
// VXUI_PROP(name, number, value kind, native kinds, affects layout, default, since)
// VXUI_EVENT(name, number, native kinds, since)
// VXUI_PHASE(name, number, since)
// VXUI_COLOR(name, number, since)
// VXUI_COMMAND(name, number, since)
// VXUI_CASE(property, name, number, since)
// VXUI_SPAN(name, bit, since)
// VXUI_MENU(name, number, since)
// VXUI_MENU_FLAG(name, bit, since)

#ifndef VXUI_VERSION
#define VXUI_VERSION(major, minor)
#endif
#ifndef VXUI_OP
#define VXUI_OP(name, number, payload, since)
#endif
#ifndef VXUI_VALUE
#define VXUI_VALUE(name, number, since)
#endif
#ifndef VXUI_KIND
#define VXUI_KIND(name, mask, number, since)
#endif
#ifndef VXUI_PROP
#define VXUI_PROP(name, number, value, kinds, layout, initial, since)
#endif
#ifndef VXUI_EVENT
#define VXUI_EVENT(name, number, kinds, since)
#endif
#ifndef VXUI_PHASE
#define VXUI_PHASE(name, number, since)
#endif
#ifndef VXUI_COLOR
#define VXUI_COLOR(name, number, since)
#endif
#ifndef VXUI_COMMAND
#define VXUI_COMMAND(name, number, since)
#endif
#ifndef VXUI_CASE
#define VXUI_CASE(property, name, number, since)
#endif
#ifndef VXUI_SPAN
#define VXUI_SPAN(name, bit, since)
#endif
#ifndef VXUI_MENU
#define VXUI_MENU(name, number, since)
#endif
#ifndef VXUI_MENU_FLAG
#define VXUI_MENU_FLAG(name, bit, since)
#endif

VXUI_VERSION(2, 2)

// Creates the view [id] of the native kind in [arg]; a platform view carries its factory name as a string.
VXUI_OP(create, 1, VALUE, 0x10000)
// Destroys the view [id] and its descendants.
VXUI_OP(destroy, 2, NONE, 0x10000)
// Inserts the view [id] into the parent in [arg], before the anchor in the payload, or last for anchor 0.
VXUI_OP(insert, 3, ANCHOR, 0x10000)
// Moves the view [id] within the parent in [arg], before the anchor in the payload, or last for anchor 0.
VXUI_OP(move, 4, ANCHOR, 0x10000)
// Sets the property in [arg] of the view [id] to the value in the payload.
VXUI_OP(set, 5, VALUE, 0x10000)
// Sets the frame of the view [id]: x, y, width and height, relative to its nearest native ancestor.
VXUI_OP(frame, 6, RECT, 0x10000)
// Switches the event kind in [arg] of the view [id] on or off, by bit 0 of the flags.
VXUI_OP(event, 7, NONE, 0x10000)
// Interns the string payload as the name numbered [arg], for platform view properties and events.
VXUI_OP(intern, 8, VALUE, 0x10000)
// Runs the one-off action in [arg] on the view [id], or on the window for id 0, with the value in the payload.
VXUI_OP(command, 9, VALUE, 0x20000)

// No payload.
VXUI_VALUE(none, 0, 0x10000)
// A signed 64-bit integer.
VXUI_VALUE(int, 1, 0x10000)
// A 64-bit float.
VXUI_VALUE(float, 2, 0x10000)
// A boolean, stored as a 64-bit 0 or 1.
VXUI_VALUE(bool, 3, 0x10000)
// UTF-8 text: a 32-bit byte count, the bytes and a NUL.
VXUI_VALUE(string, 4, 0x10000)
// Red, green, blue and alpha as 32-bit floats in extended sRGB, then a 32-bit semantic colour; a semantic colour's alpha multiplies the alpha it resolves to.
VXUI_VALUE(color, 5, 0x10000)
// A 32-bit byte count and the bytes.
VXUI_VALUE(bytes, 6, 0x10000)
// A 32-bit case of an enumerated property.
VXUI_VALUE(enum, 7, 0x10000)
// A start and an end as signed 64-bit integers, such as a selection's UTF-8 offsets.
VXUI_VALUE(range, 8, 0x10001)
// Two colours, each as a color payload without its padding, shown in light mode and in dark mode; taken wherever a color is.
VXUI_VALUE(dynamicColor, 9, 0x20000)
// Two 64-bit floats, x then y, such as an offset.
VXUI_VALUE(vector, 10, 0x20000)
// Four 64-bit floats: top, leading, bottom and trailing, such as a scroll view's content inset.
VXUI_VALUE(insets, 11, 0x20000)
// A 32-bit count of strings, a 32-bit byte count, then that many bytes holding each string as UTF-8 and a NUL.
VXUI_VALUE(strings, 12, 0x20000)
// A gradient, taken by background, fill and a label's color wherever a color is: a 32-bit kind (0 linear, 1 radial, 2 angular), a 32-bit stop count, four 32-bit floats (linear: start x and y, end x and y as fractions of the frame from its top-left corner; radial: centre x and y, start and end radius in points or dp, a negative end radius reaching half the shorter side; angular: centre x and y, start and end angle in degrees clockwise from the right), mirrored in right-to-left layouts, then each stop: its 32-bit float location from 0 to 1, its light and dark colours as color payloads without their padding, and 4 bytes of padding.
VXUI_VALUE(gradient, 13, 0x20000)

// A plain view that holds children.
VXUI_KIND(container, CONTAINER, 1, 0x10000)
// A text label.
VXUI_KIND(label, LABEL, 2, 0x10000)
// A push button.
VXUI_KIND(button, BUTTON, 3, 0x10000)
// An image.
VXUI_KIND(image, IMAGE, 4, 0x10000)
// A single-line editable text field.
VXUI_KIND(textField, TEXT_FIELD, 5, 0x10000)
// A scroll view.
VXUI_KIND(scroll, SCROLL, 6, 0x10000)
// A view made by a registered platform view factory.
VXUI_KIND(platform, PLATFORM, 7, 0x10000)
// The ribbon reading DEBUG that debug builds draw across the top trailing corner of its frame, over everything, letting touches through.
VXUI_KIND(debugBadge, DEBUG_BADGE, 8, 0x10004)
// A view that draws an outline, filled and stroked, over its whole frame; it takes no children.
VXUI_KIND(shape, SHAPE, 9, 0x20000)
// A control that turns a value on and off: a switch or a checkbox, with its title.
VXUI_KIND(toggle, TOGGLE, 10, 0x20000)
// A control that picks a value in a range by dragging.
VXUI_KIND(slider, SLIDER, 11, 0x20000)
// A control that moves a value through a range with two buttons, with its title.
VXUI_KIND(stepper, STEPPER, 12, 0x20000)
// A view that shows work going on, as a spinner or a bar.
VXUI_KIND(progress, PROGRESS, 13, 0x20000)
// An editable text over many lines, growing with its text and scrolling once its frame is shorter.
VXUI_KIND(textEditor, TEXT_EDITOR, 14, 0x20000)
// A control that picks one of its options: a button opening a menu, segments or a wheel, by its pickerStyle.
VXUI_KIND(picker, PICKER, 15, 0x20000)
// A control that picks a moment, its date, its time or both: compact, inline or wheels, by its datePickerStyle.
VXUI_KIND(datePicker, DATE_PICKER, 16, 0x20000)
// A button that opens its menu when tapped.
VXUI_KIND(menuButton, MENU_BUTTON, 17, 0x20000)
// A scrolling list of rows in cells the platform recycles; it holds listCells, which the platform makes and the core names in vxui_list_bind.
VXUI_KIND(list, LIST, 18, 0x20000)
// A cell of a list, made by the platform; it holds the native views of the row the core last bound to it, at their frames.
VXUI_KIND(listCell, LIST_CELL, 19, 0x20000)
// A stack of screens, the last one shown, with the platform's bar, back button, back gesture and transitions; it holds screens, bottom first, and makes its stack match them once per buffer, after the apply that changed them returns.
VXUI_KIND(navStack, NAV_STACK, 20, 0x20000)
// A screen of a stack: a layout root whose frame and safe area the platform gives, reported through vxui_screen_changed; it never takes a frame record.
VXUI_KIND(screen, SCREEN, 21, 0x20000)
// A row of boxes for a short code, one character a box, over a hidden single-line text input whose text it shows; it draws and animates the boxes itself.
VXUI_KIND(codeField, CODE_FIELD, 22, 0x20002)

// The text a label, button, text field, text editor, toggle, stepper or menu button shows, or the title of a progress indicator, picker or date picker.
VXUI_PROP(text, 1, string, LABEL | BUTTON | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 1, "", 0x10000)
// The background colour.
VXUI_PROP(background, 2, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x10000)
// Whether the view is hidden; a hidden view keeps its frame.
VXUI_PROP(hidden, 3, bool, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "false", 0x10000)
// The foreground colour of text, or of an icon.
VXUI_PROP(color, 4, color, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 0, "label", 0x10000)
// Whether a control accepts input.
VXUI_PROP(enabled, 5, bool, BUTTON | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | SLIDER | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 0, "true", 0x10000)
// The label read by assistive technologies.
VXUI_PROP(accessibilityLabel, 6, string, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "", 0x10000)
// The text a field shows, dimmed, while it is empty.
VXUI_PROP(placeholder, 7, string, TEXT_FIELD | TEXT_EDITOR, 1, "", 0x10001)
// The name of the asset an image shows.
VXUI_PROP(asset, 8, string, IMAGE, 1, "", 0x10001)
// The address of an image loaded from the network.
VXUI_PROP(url, 9, string, IMAGE, 1, "", 0x10001)
// The edit serial of the field's text the core last saw; a field edited since drops the next text set.
VXUI_PROP(textSerial, 10, int, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "0", 0x10001)
// The selection of a field, as UTF-8 offsets; equal ends place the cursor.
VXUI_PROP(selection, 11, range, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "0,0", 0x10001)
// The size of the font of text or of an icon, in points or dp, text scale applied.
VXUI_PROP(fontSize, 12, float, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "16", 0x10001)
// The radius of the corners of a view clipped to a rounded rectangle by clipOutline.
VXUI_PROP(cornerRadius, 13, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x10003)
// The weight of the font of text, 100 (ultra light) to 900 (black) in steps of 100.
VXUI_PROP(fontWeight, 14, int, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "400", 0x10003)
// The design of the system font of text: standard 0, serif 1, rounded 2, monospaced 3.
VXUI_PROP(fontDesign, 15, int, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "0", 0x10003)
// Whether the letters of text slant.
VXUI_PROP(italic, 16, bool, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "false", 0x20000)
// The family of a font bundled with the app or installed on the system; empty for the system font.
VXUI_PROP(fontFamily, 17, string, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | STEPPER | PICKER | DATE_PICKER | MENU_BUTTON, 1, "", 0x20000)
// The most lines a label shows; 0 for as many as it needs.
VXUI_PROP(lineLimit, 18, int, LABEL, 1, "0", 0x20000)
// How the lines of a label line up, flipping in right-to-left layouts.
VXUI_PROP(textAlignment, 19, enum, LABEL, 0, "leading", 0x20000)
// Where a label's text that doesn't fit is cut, shown with an ellipsis.
VXUI_PROP(truncation, 20, enum, LABEL, 0, "tail", 0x20000)
// Whether the user can select and copy a label's text.
VXUI_PROP(selectable, 21, bool, LABEL, 0, "false", 0x20000)
// The runs of a label's text with styles of their own, encoded as the VXUI_SPAN entries describe; empty for one style.
VXUI_PROP(spans, 22, bytes, LABEL, 1, "", 0x20000)
// The colour of a border drawn inside the view's edges, following its clip outline.
VXUI_PROP(borderColor, 23, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x20000)
// The width of the view's border, in points or dp.
VXUI_PROP(borderWidth, 24, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// The colour of the shadow the view casts, its alpha the shadow's opacity.
VXUI_PROP(shadowColor, 25, color, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "clear", 0x20000)
// How far the view's shadow is blurred, in points or dp; Android sets it as the elevation.
VXUI_PROP(shadowRadius, 26, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// How far the view's shadow is moved, x then y; Android ignores it.
VXUI_PROP(shadowOffset, 27, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0x0", 0x20000)
// How opaque the view and its content are drawn, from 0 to 1.
VXUI_PROP(alpha, 28, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1", 0x20000)
// The outline the view's content, background and border are clipped to.
VXUI_PROP(clipOutline, 29, enum, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | LIST | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "none", 0x20000)
// The colour of a control's accents, a label's links and selection.
VXUI_PROP(tint, 30, color, LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "accent", 0x20000)
// The outline a shape draws, or each box of a code field draws, a code field starting from a rounded rectangle.
VXUI_PROP(outline, 31, enum, SHAPE | CODE_FIELD, 0, "rectangle", 0x20000)
// The radius of the corners of a shape or code field box whose outline is a rounded rectangle; a code field starts from 8.
VXUI_PROP(outlineRadius, 32, float, SHAPE | CODE_FIELD, 0, "0", 0x20000)
// The colour a shape is filled with.
VXUI_PROP(fill, 33, color, SHAPE, 0, "label", 0x20000)
// The colour of a shape's stroke, drawn inside its outline.
VXUI_PROP(strokeColor, 34, color, SHAPE, 0, "clear", 0x20000)
// The width of a shape's stroke, in points or dp.
VXUI_PROP(strokeWidth, 35, float, SHAPE, 0, "0", 0x20000)
// The look of a button, of the buttonStyle cases.
VXUI_PROP(buttonStyle, 36, enum, BUTTON, 1, "automatic", 0x20000)
// What a button does, for its colour and its place in dialogs and menus.
VXUI_PROP(role, 37, enum, BUTTON, 0, "normal", 0x20000)
// The platform's name of the symbol a button or menu button shows before its title; empty for none.
VXUI_PROP(icon, 38, string, BUTTON | MENU_BUTTON, 1, "", 0x20000)
// Whether a button or menu button shows only its icon, its title read by assistive technologies.
VXUI_PROP(iconOnly, 39, bool, BUTTON | MENU_BUTTON, 1, "false", 0x20000)
// The platform's name of the symbol an image shows, sized and weighted by its font; empty for none.
VXUI_PROP(symbol, 40, string, IMAGE, 1, "", 0x20000)
// Whether a toggle is on.
VXUI_PROP(isOn, 41, bool, TOGGLE, 0, "false", 0x20000)
// The look of a toggle, of the toggleStyle cases.
VXUI_PROP(toggleStyle, 42, enum, TOGGLE, 1, "automatic", 0x20000)
// The value a slider or stepper shows.
VXUI_PROP(value, 43, float, SLIDER | STEPPER, 0, "0", 0x20000)
// The least value of a slider or stepper.
VXUI_PROP(minValue, 44, float, SLIDER | STEPPER, 0, "0", 0x20000)
// The greatest value of a slider or stepper.
VXUI_PROP(maxValue, 45, float, SLIDER | STEPPER, 0, "1", 0x20000)
// The distance between the values of a slider or stepper; 0 for any value.
VXUI_PROP(step, 46, float, SLIDER | STEPPER, 0, "0", 0x20000)
// How much of the work a progress indicator shows is done, from 0 to 1; NaN when that isn't known.
VXUI_PROP(progress, 47, float, PROGRESS, 0, "nan", 0x20000)
// The look of a progress indicator, of the progressStyle cases.
VXUI_PROP(progressStyle, 48, enum, PROGRESS, 1, "automatic", 0x20000)
// The corner radius of a button's shape, or nan for the platform's own; a
// clip outline on the button takes its place.
VXUI_PROP(buttonRadius, 49, float, BUTTON, 0, "nan", 0x20000)
// The keyboard a text input shows, of the keyboardType cases.
VXUI_PROP(keyboardType, 50, enum, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "text", 0x20000)
// What the return key of a text field says it does, of the submitLabel cases.
VXUI_PROP(submitLabel, 51, enum, TEXT_FIELD | CODE_FIELD, 0, "automatic", 0x20000)
// The platform's name of the kind of value a text input holds, for autofill; empty for none.
VXUI_PROP(contentType, 52, string, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0, "", 0x20000)
// How a text input capitalises what is typed, of the capitalization cases.
VXUI_PROP(capitalization, 53, enum, TEXT_FIELD | TEXT_EDITOR, 0, "sentences", 0x20000)
// Whether a text input corrects and checks the spelling of what is typed.
VXUI_PROP(autocorrection, 54, bool, TEXT_FIELD | TEXT_EDITOR, 0, "true", 0x20000)
// The look of a text field, of the fieldStyle cases.
VXUI_PROP(fieldStyle, 55, enum, TEXT_FIELD, 1, "automatic", 0x20000)
// Whether a text field hides what is typed; correction and capitalisation are then off whatever is set.
VXUI_PROP(secure, 56, bool, TEXT_FIELD, 0, "false", 0x20000)
// The size of a scroll view's content, which its children are placed in.
VXUI_PROP(contentSize, 57, vector, SCROLL, 0, "0x0", 0x20000)
// The space a scroll view adds around its content, past the bars and the keyboard it extends under; offsets count from the content's place at rest inside it.
VXUI_PROP(contentInset, 58, insets, SCROLL | LIST, 0, "0,0,0,0", 0x20000)
// The axes a scroll view scrolls along, of the scrollAxes cases.
VXUI_PROP(scrollAxes, 59, enum, SCROLL, 0, "vertical", 0x20000)
// Whether a scroll view shows its indicators while it scrolls.
VXUI_PROP(showsIndicators, 60, bool, SCROLL | LIST, 0, "true", 0x20000)
// When a scroll view hides the keyboard, of the keyboardDismiss cases.
VXUI_PROP(keyboardDismiss, 61, enum, SCROLL | LIST, 0, "never", 0x20000)
// The labels of a picker's options, in order.
VXUI_PROP(options, 62, strings, PICKER, 1, "", 0x20000)
// The index of the option a picker shows selected; -1 for none.
VXUI_PROP(selectedIndex, 63, int, PICKER, 0, "-1", 0x20000)
// The look of a picker, of the pickerStyle cases.
VXUI_PROP(pickerStyle, 64, enum, PICKER, 1, "automatic", 0x20000)
// The moment a date picker shows, in seconds since 1970 in UTC.
VXUI_PROP(date, 65, float, DATE_PICKER, 0, "0", 0x20000)
// The earliest moment a date picker allows, in seconds since 1970 in UTC; NaN for no limit.
VXUI_PROP(minDate, 66, float, DATE_PICKER, 0, "nan", 0x20000)
// The latest moment a date picker allows, in seconds since 1970 in UTC; NaN for no limit.
VXUI_PROP(maxDate, 67, float, DATE_PICKER, 0, "nan", 0x20000)
// The parts of a moment a date picker shows and sets, of the dateComponents cases.
VXUI_PROP(dateComponents, 68, enum, DATE_PICKER, 1, "date", 0x20000)
// The look of a date picker, of the datePickerStyle cases.
VXUI_PROP(datePickerStyle, 69, enum, DATE_PICKER, 1, "automatic", 0x20000)
// The menu a menu button opens when tapped, or any other view when long-pressed, encoded as the VXUI_MENU entries describe; empty for none.
VXUI_PROP(menu, 70, bytes, CONTAINER | LABEL | BUTTON | IMAGE | SHAPE | MENU_BUTTON, 0, "", 0x20000)
// Whether a menu picker draws its title on its leading edge, as a form's row label, and fills the width offered.
VXUI_PROP(showsTitle, 71, bool, PICKER, 1, "false", 0x20000)
// Whether a button drawn with no shape drops its leading and trailing insets, so its title lines up with the text of the rows around it; set on a button that is a form's row.
VXUI_PROP(flush, 72, bool, BUTTON, 1, "false", 0x20000)
// Whether a button shows views placed in it rather than a title and icon; sent once, in the buffer that creates the button and before its other properties.
VXUI_PROP(content, 73, bool, BUTTON, 0, "false", 0x20000)
// How an image is drawn in its frame, of the contentMode cases.
VXUI_PROP(contentMode, 74, enum, IMAGE, 0, "fit", 0x20000)
// Whether an image takes the size it is offered rather than its own.
VXUI_PROP(resizable, 75, bool, IMAGE, 1, "false", 0x20000)
// Whether an image is drawn as a shape in the foreground colour, ignoring its own colours.
VXUI_PROP(template, 76, bool, IMAGE, 0, "false", 0x20000)
// The encoded bytes of an image (PNG, JPEG, WebP or HEIC), decoded off the main thread at the size it is drawn; empty for none.
VXUI_PROP(imageData, 77, bytes, IMAGE, 1, "", 0x20000)
// Where an image sits in its frame when it doesn't cover it or overflows it, of the imageAlignment cases; leading and trailing follow the layout direction.
VXUI_PROP(imageAlignment, 78, enum, IMAGE, 0, "center", 0x20000)
// The axes an image repeats along at its own size, filling its frame from the top leading corner, of the tile cases.
VXUI_PROP(tile, 79, enum, IMAGE, 0, "none", 0x20000)
// The edges of an image, in points, kept at their size while the middle stretches to fill the frame; zero for none.
VXUI_PROP(capInsets, 80, insets, IMAGE, 0, "0,0,0,0", 0x20000)
// The colour blended over an image by blendMode, clear for none.
VXUI_PROP(blendColor, 81, color, IMAGE, 0, "clear", 0x20000)
// How blendColor meets an image's pixels, of the blendMode cases.
VXUI_PROP(blendMode, 82, enum, IMAGE, 0, "multiply", 0x20000)
// How an image's pixels are sampled when it is drawn at another size, of the interpolation cases.
VXUI_PROP(interpolation, 83, enum, IMAGE, 0, "low", 0x20000)
// Whether an image is drawn mirrored when the layout direction is right to left.
VXUI_PROP(flipsForRightToLeft, 84, bool, IMAGE, 0, "false", 0x20000)
// Whether an animated image plays, of the animation cases.
VXUI_PROP(animation, 85, enum, IMAGE, 0, "automatic", 0x20000)
// The pixels per point of an image from bytes.
VXUI_PROP(imageScale, 86, float, IMAGE, 1, "1", 0x20000)
// The path of an image file shown, decoded off the main thread at the size it is drawn; "" for none.
VXUI_PROP(file, 87, string, IMAGE, 1, "", 0x20000)
// How an image from a file or the network appears once decoded, of the loadTransition cases; none under reduced motion.
VXUI_PROP(loadTransition, 88, enum, IMAGE, 0, "none", 0x20000)
// How much the view is drawn larger, x then y, around its anchor; layout and its frame are unchanged.
VXUI_PROP(scale, 89, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1x1", 0x20000)
// How far the view is turned around its anchor, in degrees clockwise.
VXUI_PROP(rotation, 90, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0", 0x20000)
// How far the view is tilted in depth through its anchor, in degrees, x then y: the turn around its horizontal axis, top edge away, applied after the turn around its vertical axis, left edge nearer.
VXUI_PROP(tilt, 91, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0x0", 0x20000)
// How far the eye is from the view for tilt, in points or dp.
VXUI_PROP(perspective, 92, float, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "1000", 0x20000)
// The point the view scales and turns around, x then y, as fractions of its frame from its top-left corner, mirrored in right-to-left layouts.
VXUI_PROP(anchor, 93, vector, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | TEXT_EDITOR | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | PICKER | DATE_PICKER | MENU_BUTTON, 0, "0.5x0.5", 0x20000)
// The look of a list, of the listStyle cases.
VXUI_PROP(listStyle, 94, enum, LIST, 0, "automatic", 0x20000)
// The number of columns a list lays its cells out in, each an equal share of its width; 1 for rows.
VXUI_PROP(columns, 95, int, LIST, 0, "1", 0x20000)
// The height of the row a cell shows, sent when a bound row's height changes after its bind; the list lays the cell out again at it.
VXUI_PROP(rowHeight, 96, float, LIST_CELL, 0, "0", 0x20000)
// Where a scroll view or a list comes to rest when a drag ends, of the scrollSnap cases.
VXUI_PROP(scrollSnap, 97, enum, SCROLL | LIST, 0, "none", 0x20000)
// The offsets along its main axis a scroll view that snaps to children comes to rest at, from the content's place at rest, ascending, each a little-endian signed 32-bit count of 1/256 points; empty for none.
VXUI_PROP(snapOffsets, 98, bytes, SCROLL, 0, "", 0x20000)
// Whether a scroll view or a list scrolls when dragged; the app can still scroll it.
VXUI_PROP(scrollEnabled, 99, bool, SCROLL | LIST, 0, "true", 0x20000)
// The title a screen shows in its bar, and its back button above it.
VXUI_PROP(title, 100, string, SCREEN, 1, "", 0x20000)
// How a screen's title is shown in its bar, of the titleDisplay cases.
VXUI_PROP(titleDisplay, 101, enum, SCREEN, 1, "automatic", 0x20000)
// Whether a screen hides its bar while it is the top one; its top inset then drops to the status bar.
VXUI_PROP(barHidden, 102, bool, SCREEN, 1, "false", 0x20000)
// The id tests and automation tools find a view by, which assistive technologies don't read; empty for none.
VXUI_PROP(testId, 103, string, CONTAINER | LABEL | BUTTON | IMAGE | TEXT_FIELD | CODE_FIELD | SCROLL | PLATFORM | SHAPE | TOGGLE | SLIDER | STEPPER | PROGRESS | TEXT_EDITOR | PICKER | DATE_PICKER | MENU_BUTTON | LIST | LIST_CELL | NAV_STACK | SCREEN, 0, "", 0x20001)
// The colour of the status bar's content while a screen is the visible one, of the statusBarStyle cases.
VXUI_PROP(statusBarStyle, 104, enum, SCREEN, 0, "app", 0x20002)
// Whether the status bar is hidden while a screen is the visible one; the platform reports the safe area that gives back.
VXUI_PROP(statusBarHidden, 105, bool, SCREEN, 0, "false", 0x20002)
// How the status bar changes when a screen becomes the visible one or changes its values, of the statusBarAnimation cases.
VXUI_PROP(statusBarAnimation, 106, enum, SCREEN, 0, "fade", 0x20002)
// The colour of the system navigation bar's icons while a screen is the visible one, of the navBarStyle cases; Android only.
VXUI_PROP(navBarStyle, 107, enum, SCREEN, 0, "app", 0x20002)
// The number of boxes of a code field, and the most characters it holds.
VXUI_PROP(codeLength, 108, int, CODE_FIELD, 1, "6", 0x20002)
// The width and height of each box of a code field.
VXUI_PROP(codeBox, 109, vector, CODE_FIELD, 1, "48x56", 0x20002)
// The gap between the boxes of a code field.
VXUI_PROP(codeSpacing, 110, float, CODE_FIELD, 1, "8", 0x20002)
// The shape of a code field's cursor, in the box that takes the next character.
VXUI_PROP(codeCursor, 111, enum, CODE_FIELD, 0, "bar", 0x20002)
// How a character entered in a code field appears in its box.
VXUI_PROP(codeEntry, 112, enum, CODE_FIELD, 0, "scale", 0x20002)
// Whether a code field is drawn in its error state; turning it on shakes the row and announces codeErrorMessage.
VXUI_PROP(codeError, 113, bool, CODE_FIELD, 0, "false", 0x20002)
// What assistive technologies announce when a code field's error state turns on; sent before codeError.
VXUI_PROP(codeErrorMessage, 114, string, CODE_FIELD, 0, "", 0x20002)
// The character a code field shows in place of each entered one, or "" for the characters themselves.
VXUI_PROP(codeObscure, 115, string, CODE_FIELD, 0, "", 0x20002)
// The character a code field shows in each empty box, in the placeholder colour, or "" for none.
VXUI_PROP(codePlaceholder, 116, string, CODE_FIELD, 0, "", 0x20002)
// The haptic feedback a code field gives for each edit, of the codeHaptics cases; any but none also buzzes when it shakes.
VXUI_PROP(codeHaptics, 117, enum, CODE_FIELD, 0, "selection", 0x20002)
// The fill of a code field's boxes in the idle state.
VXUI_PROP(codeIdleFill, 118, color, CODE_FIELD, 0, "clear", 0x20002)
// The border colour of a code field's boxes in the idle state.
VXUI_PROP(codeIdleBorder, 119, color, CODE_FIELD, 0, "separator", 0x20002)
// The border width of a code field's boxes in the idle state.
VXUI_PROP(codeIdleBorderWidth, 120, float, CODE_FIELD, 0, "1", 0x20002)
// The fill of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedFill, 121, color, CODE_FIELD, 0, "clear", 0x20002)
// The border colour of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedBorder, 122, color, CODE_FIELD, 0, "accent", 0x20002)
// The border width of a code field's boxes in the focused state.
VXUI_PROP(codeFocusedBorderWidth, 123, float, CODE_FIELD, 0, "2", 0x20002)
// The fill of a code field's boxes in the filled state.
VXUI_PROP(codeFilledFill, 124, color, CODE_FIELD, 0, "clear", 0x20002)
// The border colour of a code field's boxes in the filled state.
VXUI_PROP(codeFilledBorder, 125, color, CODE_FIELD, 0, "separator", 0x20002)
// The border width of a code field's boxes in the filled state.
VXUI_PROP(codeFilledBorderWidth, 126, float, CODE_FIELD, 0, "1", 0x20002)
// The fill of a code field's boxes in the error state.
VXUI_PROP(codeErrorFill, 127, color, CODE_FIELD, 0, "clear", 0x20002)
// The border colour of a code field's boxes in the error state.
VXUI_PROP(codeErrorBorder, 128, color, CODE_FIELD, 0, "error", 0x20002)
// The border width of a code field's boxes in the error state.
VXUI_PROP(codeErrorBorderWidth, 129, float, CODE_FIELD, 0, "1", 0x20002)
// The fill of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledFill, 130, color, CODE_FIELD, 0, "clear", 0x20002)
// The border colour of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledBorder, 131, color, CODE_FIELD, 0, "separator", 0x20002)
// The border width of a code field's boxes in the disabled state.
VXUI_PROP(codeDisabledBorderWidth, 132, float, CODE_FIELD, 0, "1", 0x20002)
// Whether a code field gives up the focus, hiding the keyboard, after the user's edit that fills its last box.
VXUI_PROP(codeDismissOnComplete, 133, bool, CODE_FIELD, 0, "true", 0x20002)
// The characters a code field keeps, of the codeCharacters cases; others in an edit are dropped.
VXUI_PROP(codeCharacters, 134, enum, CODE_FIELD, 0, "digits", 0x20002)
// The characters a code field keeps when codeCharacters is custom.
VXUI_PROP(codeCustomCharacters, 135, string, CODE_FIELD, 0, "", 0x20002)
// The colour of a code field's cursor.
VXUI_PROP(codeCursorColor, 136, color, CODE_FIELD, 0, "label", 0x20002)
// Whether a code field's cursor blinks; Reduce Motion stops it either way.
VXUI_PROP(codeCursorBlinks, 137, bool, CODE_FIELD, 0, "true", 0x20002)
// Whether a code field takes the focus but no edits, showing no keyboard.
VXUI_PROP(codeReadOnly, 138, bool, CODE_FIELD, 0, "false", 0x20002)
// Whether a code field's row of boxes runs right to left, the first character in the rightmost box.
VXUI_PROP(codeRightToLeft, 139, bool, CODE_FIELD, 0, "false", 0x20002)

// A tap or click.
VXUI_EVENT(tap, 1, CONTAINER | LABEL | BUTTON | IMAGE, 0x10000)
// A long press, with phases.
VXUI_EVENT(longPress, 2, CONTAINER | LABEL | BUTTON | IMAGE, 0x10000)
// The text of a field changed; carries the whole text.
VXUI_EVENT(textChange, 3, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The selection of a field changed.
VXUI_EVENT(selectionChange, 4, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The return key was pressed in a field.
VXUI_EVENT(submit, 5, TEXT_FIELD | CODE_FIELD, 0x10000)
// The view gained focus (began) or lost it (ended).
VXUI_EVENT(focus, 6, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10000)
// The scroll offset changed, with phases, once per frame at most; dx and dy carry the offset from the content's place at rest.
VXUI_EVENT(scroll, 7, SCROLL | LIST, 0x10000)
// An event of a platform view, named by an interned number.
VXUI_EVENT(platform, 8, PLATFORM, 0x10000)
// A field's input method began, changed or ended uncommitted text; carries its range.
VXUI_EVENT(composition, 9, TEXT_FIELD | CODE_FIELD | TEXT_EDITOR, 0x10001)
// The keyboard is about to show (began), move (changed) or hide (ended), sent to id 0 before the environment that holds its overlap: value is the overlap, dx the duration in seconds and flags the platform's animation curve.
VXUI_EVENT(keyboard, 10, 0, 0x10002)
// A link span of a label was tapped; serial is the span's index.
VXUI_EVENT(link, 11, LABEL, 0x20000)
// The user changed a control's value, carried in value: 1 or 0 for a toggle, the number for a slider or stepper, the option's index for a picker, the seconds since 1970 in UTC for a date picker; a slider's drag has phases.
VXUI_EVENT(valueChange, 12, TOGGLE | SLIDER | STEPPER | PICKER | DATE_PICKER, 0x20000)
// A scroll view came to rest after a drag, a deceleration or an animated scroll, or a list also after any scrollToItem or a change of its rows that moved its offset; dx and dy carry the offset from the content's place at rest.
VXUI_EVENT(scrollEnd, 13, SCROLL | LIST, 0x20000)
// An entry of the view's menu was chosen; serial is its index among the encoded entries.
VXUI_EVENT(menuSelect, 14, CONTAINER | LABEL | BUTTON | IMAGE | SHAPE | MENU_BUTTON, 0x20000)
// An image from a file or bytes finished decoding: phase ended with its pixel size in dx and dy, or cancelled with why in serial: 1 network, 2 decode, 3 notFound, 4 cancelled.
VXUI_EVENT(imageLoad, 15, IMAGE, 0x20000)
// The platform popped screens of a stack by its back button or gesture or by system back; value is the number of screens left above the bottom one.
VXUI_EVENT(pop, 16, NAV_STACK, 0x20000)
// A back gesture started on a stack and is about to show the screen below the top one; value is that screen's depth, 0 for the bottom one.
VXUI_EVENT(reveal, 17, NAV_STACK, 0x20000)
// An edit by the user filled the last box of a code field; it carries the text.
VXUI_EVENT(complete, 18, CODE_FIELD, 0x20002)

// A continuous event started.
VXUI_PHASE(began, 1, 0x10000)
// A continuous event moved on.
VXUI_PHASE(changed, 2, 0x10000)
// A continuous event finished.
VXUI_PHASE(ended, 3, 0x10000)
// The platform took over a continuous event.
VXUI_PHASE(cancelled, 4, 0x10000)

// The colour of primary text.
VXUI_COLOR(label, 1, 0x10000)
// The colour of secondary text.
VXUI_COLOR(secondaryLabel, 2, 0x10000)
// The colour of a screen's background.
VXUI_COLOR(background, 3, 0x10000)
// The app's accent colour.
VXUI_COLOR(accent, 4, 0x10000)
// The colour of placeholder text and disabled content.
VXUI_COLOR(tertiaryLabel, 5, 0x10001)
// The colour of cards, grouped rows and sheets over the background.
VXUI_COLOR(surface, 6, 0x10001)
// The colour of dividers and hairline borders.
VXUI_COLOR(separator, 7, 0x10001)
// The colour of errors and destructive actions.
VXUI_COLOR(error, 8, 0x10001)
// The colour of confirmations and completed states.
VXUI_COLOR(success, 9, 0x10001)
// The colour of states that need attention but aren't errors.
VXUI_COLOR(warning, 10, 0x10001)
// The colour of fills behind controls, such as a search field or a track.
VXUI_COLOR(fill, 11, 0x20000)
// The colour of the background of grouped lists and forms.
VXUI_COLOR(groupedBackground, 12, 0x20000)
// The colour of rows and cards on the grouped background.
VXUI_COLOR(groupedSurface, 13, 0x20000)
// The colour of text and icons on the accent colour.
VXUI_COLOR(onAccent, 14, 0x20000)

// Opens the URL in the string payload with the platform's handler for it; sent to the window.
VXUI_COMMAND(openUrl, 1, 0x20000)
// Gives the text input [id] the keyboard focus, showing the keyboard; no payload.
VXUI_COMMAND(focus, 2, 0x20000)
// Takes the keyboard focus from the text input [id], or from any text input for the window, hiding the keyboard; no payload.
VXUI_COMMAND(blur, 3, 0x20000)
// Scrolls the scroll view [id] to the offset in the vector payload, from the content's place at rest, animated when bit 0 of the flags is set.
VXUI_COMMAND(scrollTo, 4, 0x20000)
// Changes the sections and items of the list [id], applied as one batch after the call into the core that sent it returns; the bytes payload is described by vxui_list_change.
VXUI_COMMAND(listUpdate, 5, 0x20000)
// Scrolls the list [id] so the item in the vector payload, section then item, is at the top of its visible area, in the middle when bit 1 of the flags is set or at the bottom when bit 2 is, as far as the content allows, animated when bit 0 is set; the first item at the top and the last at the bottom are the content's ends.
VXUI_COMMAND(scrollToItem, 6, 0x20000)
// Makes the next change of the stack [id]'s screens in this buffer, and its bar, take effect at once, without a transition; no payload.
VXUI_COMMAND(skipAnimation, 7, 0x20000)

// The lines line up on the leading edge.
VXUI_CASE(textAlignment, leading, 0, 0x20000)
// Each line is centred.
VXUI_CASE(textAlignment, center, 1, 0x20000)
// The lines line up on the trailing edge.
VXUI_CASE(textAlignment, trailing, 2, 0x20000)
// The end of the text is cut.
VXUI_CASE(truncation, tail, 0, 0x20000)
// The start of the text is cut.
VXUI_CASE(truncation, head, 1, 0x20000)
// The middle of the text is cut.
VXUI_CASE(truncation, middle, 2, 0x20000)
// Nothing is clipped.
VXUI_CASE(clipOutline, none, 0, 0x20000)
// Clipped to the frame.
VXUI_CASE(clipOutline, rectangle, 1, 0x20000)
// Clipped to a rectangle with corners of the radius in cornerRadius, at most half the shorter side.
VXUI_CASE(clipOutline, roundedRectangle, 2, 0x20000)
// Clipped to the largest circle centred in the frame.
VXUI_CASE(clipOutline, circle, 3, 0x20000)
// Clipped to a rounded rectangle whose radius is half its shorter side.
VXUI_CASE(clipOutline, capsule, 4, 0x20000)
// The frame.
VXUI_CASE(outline, rectangle, 0, 0x20000)
// A rectangle with corners of the radius in outlineRadius, at most half the shorter side.
VXUI_CASE(outline, roundedRectangle, 1, 0x20000)
// The largest circle centred in the frame.
VXUI_CASE(outline, circle, 2, 0x20000)
// A rounded rectangle whose radius is half its shorter side.
VXUI_CASE(outline, capsule, 3, 0x20000)
// The platform's own look: tinted text on iOS, a filled button on Android.
VXUI_CASE(buttonStyle, automatic, 0, 0x20000)
// The title in the tint colour, with no shape.
VXUI_CASE(buttonStyle, text, 1, 0x20000)
// A shape lightly tinted, the title in the tint colour.
VXUI_CASE(buttonStyle, tinted, 2, 0x20000)
// A shape in the tint colour, the title in the colour on it.
VXUI_CASE(buttonStyle, filled, 3, 0x20000)
// An outline in the tint colour.
VXUI_CASE(buttonStyle, outlined, 4, 0x20000)
// The title or content in the foreground colour, with no tint and no shape.
VXUI_CASE(buttonStyle, plain, 5, 0x20000)
// An ordinary action.
VXUI_CASE(role, normal, 0, 0x20000)
// An action that deletes or can't be undone, drawn in the error colour.
VXUI_CASE(role, destructive, 1, 0x20000)
// An action that dismisses without changing anything.
VXUI_CASE(role, cancel, 2, 0x20000)
// A link that opens a URL, read as a link.
VXUI_CASE(role, link, 3, 0x20000)
// The platform's own look, a switch.
VXUI_CASE(toggleStyle, automatic, 0, 0x20000)
// A sliding switch after the title, filling the width offered.
VXUI_CASE(toggleStyle, switch, 1, 0x20000)
// A box with a check mark before the title.
VXUI_CASE(toggleStyle, checkbox, 2, 0x20000)
// A spinner without a progress, a bar with one.
VXUI_CASE(progressStyle, automatic, 0, 0x20000)
// A spinner, or a ring filling up with a progress.
VXUI_CASE(progressStyle, spinner, 1, 0x20000)
// A bar filling the width offered, moving to and fro without a progress.
VXUI_CASE(progressStyle, bar, 2, 0x20000)
// The platform's keyboard for text.
VXUI_CASE(keyboardType, text, 0, 0x20000)
// Digits only.
VXUI_CASE(keyboardType, number, 1, 0x20000)
// Digits and the decimal separator.
VXUI_CASE(keyboardType, decimal, 2, 0x20000)
// A phone dial pad.
VXUI_CASE(keyboardType, phone, 3, 0x20000)
// Text with the at sign and the dot at hand.
VXUI_CASE(keyboardType, email, 4, 0x20000)
// Text with the slash and the dot at hand.
VXUI_CASE(keyboardType, url, 5, 0x20000)
// The platform's own return key.
VXUI_CASE(submitLabel, automatic, 0, 0x20000)
// Done.
VXUI_CASE(submitLabel, done, 1, 0x20000)
// Go.
VXUI_CASE(submitLabel, go, 2, 0x20000)
// Next.
VXUI_CASE(submitLabel, next, 3, 0x20000)
// Search.
VXUI_CASE(submitLabel, search, 4, 0x20000)
// Send.
VXUI_CASE(submitLabel, send, 5, 0x20000)
// The first letter of each sentence.
VXUI_CASE(capitalization, sentences, 0, 0x20000)
// Nothing is capitalised.
VXUI_CASE(capitalization, none, 1, 0x20000)
// The first letter of each word.
VXUI_CASE(capitalization, words, 2, 0x20000)
// Every letter.
VXUI_CASE(capitalization, characters, 3, 0x20000)
// The platform's own field: a rounded rectangle on iOS, a filled box on Android.
VXUI_CASE(fieldStyle, automatic, 0, 0x20000)
// An outline around the text.
VXUI_CASE(fieldStyle, bordered, 1, 0x20000)
// The text alone, for fields whose look comes from around them.
VXUI_CASE(fieldStyle, borderless, 2, 0x20000)
// Up and down only.
VXUI_CASE(scrollAxes, vertical, 0, 0x20000)
// Leading and trailing only.
VXUI_CASE(scrollAxes, horizontal, 1, 0x20000)
// Along both axes.
VXUI_CASE(scrollAxes, both, 2, 0x20000)
// Scrolling leaves the keyboard up.
VXUI_CASE(keyboardDismiss, never, 0, 0x20000)
// A drag that scrolls hides the keyboard.
VXUI_CASE(keyboardDismiss, onDrag, 1, 0x20000)
// The keyboard follows a drag down and hides when the drag carries it off; Android hides it when the drag starts.
VXUI_CASE(keyboardDismiss, interactive, 2, 0x20000)
// The platform's default look, plain rows on both platforms.
VXUI_CASE(listStyle, automatic, 0, 0x20000)
// Rows from edge to edge with separators.
VXUI_CASE(listStyle, plain, 1, 0x20000)
// Each section's rows on a rounded card inset from the edges.
VXUI_CASE(listStyle, inset, 2, 0x20000)
// Sections on cards from edge to edge, on the grouped background.
VXUI_CASE(listStyle, grouped, 3, 0x20000)
// The platform's own look, a button opening a menu.
VXUI_CASE(pickerStyle, automatic, 0, 0x20000)
// A button showing the selected option that opens a menu of them.
VXUI_CASE(pickerStyle, menu, 1, 0x20000)
// The options side by side, the selected one marked.
VXUI_CASE(pickerStyle, segmented, 2, 0x20000)
// A spinning wheel.
VXUI_CASE(pickerStyle, wheel, 3, 0x20000)
// The platform's own look, compact.
VXUI_CASE(datePickerStyle, automatic, 0, 0x20000)
// The title and the moment as a button that opens a calendar or clock.
VXUI_CASE(datePickerStyle, compact, 1, 0x20000)
// A calendar or clock in place.
VXUI_CASE(datePickerStyle, inline, 2, 0x20000)
// Spinning wheels.
VXUI_CASE(datePickerStyle, wheel, 3, 0x20000)
// The day only; the time is local midnight.
VXUI_CASE(dateComponents, date, 0, 0x20000)
// The time of day only; the date is kept.
VXUI_CASE(dateComponents, time, 1, 0x20000)
// The day and the time of day.
VXUI_CASE(dateComponents, dateAndTime, 2, 0x20000)
// The largest size with the image's aspect ratio inside the frame, centred.
VXUI_CASE(contentMode, fit, 0, 0x20000)
// The smallest size with the image's aspect ratio covering the frame, centred.
VXUI_CASE(contentMode, fill, 1, 0x20000)
// The whole frame, the image's aspect ratio ignored.
VXUI_CASE(contentMode, stretch, 2, 0x20000)
// The frame's width, with the image's aspect ratio, placed by imageAlignment.
VXUI_CASE(contentMode, fitWidth, 3, 0x20000)
// The frame's height, with the image's aspect ratio, placed by imageAlignment.
VXUI_CASE(contentMode, fitHeight, 4, 0x20000)
// The image's own size, placed by imageAlignment.
VXUI_CASE(contentMode, original, 5, 0x20000)
// As fit, but never larger than the image's own size.
VXUI_CASE(contentMode, scaleDown, 6, 0x20000)
// At the top leading corner.
VXUI_CASE(imageAlignment, topLeading, 0, 0x20000)
// At the top, centred across.
VXUI_CASE(imageAlignment, top, 1, 0x20000)
// At the top trailing corner.
VXUI_CASE(imageAlignment, topTrailing, 2, 0x20000)
// At the leading edge, centred down.
VXUI_CASE(imageAlignment, leading, 3, 0x20000)
// In the centre.
VXUI_CASE(imageAlignment, center, 4, 0x20000)
// At the trailing edge, centred down.
VXUI_CASE(imageAlignment, trailing, 5, 0x20000)
// At the bottom leading corner.
VXUI_CASE(imageAlignment, bottomLeading, 6, 0x20000)
// At the bottom, centred across.
VXUI_CASE(imageAlignment, bottom, 7, 0x20000)
// At the bottom trailing corner.
VXUI_CASE(imageAlignment, bottomTrailing, 8, 0x20000)
// Drawn once.
VXUI_CASE(tile, none, 0, 0x20000)
// Repeated across.
VXUI_CASE(tile, horizontal, 1, 0x20000)
// Repeated down.
VXUI_CASE(tile, vertical, 2, 0x20000)
// Repeated across and down.
VXUI_CASE(tile, both, 3, 0x20000)
// The colour times the pixel; transparent pixels take the colour.
VXUI_CASE(blendMode, multiply, 0, 0x20000)
// The inverse of the inverses multiplied, which lightens.
VXUI_CASE(blendMode, screen, 1, 0x20000)
// Multiply or screen by the pixel's lightness.
VXUI_CASE(blendMode, overlay, 2, 0x20000)
// The darker of the colour and the pixel.
VXUI_CASE(blendMode, darken, 3, 0x20000)
// The lighter of the colour and the pixel.
VXUI_CASE(blendMode, lighten, 4, 0x20000)
// The colour where the image is opaque, over its pixels by the colour's alpha.
VXUI_CASE(blendMode, sourceAtop, 5, 0x20000)
// Smoothed between neighbouring pixels.
VXUI_CASE(interpolation, low, 0, 0x20000)
// The nearest pixel, for pixel art.
VXUI_CASE(interpolation, none, 1, 0x20000)
// Smoothed, with mipmaps when drawn much smaller.
VXUI_CASE(interpolation, high, 2, 0x20000)
// Plays unless the person asked for reduced motion.
VXUI_CASE(animation, automatic, 0, 0x20000)
// Plays.
VXUI_CASE(animation, on, 1, 0x20000)
// Shows the first frame.
VXUI_CASE(animation, off, 2, 0x20000)
// Shown at once.
VXUI_CASE(loadTransition, none, 0, 0x20000)
// Faded in over a quarter of a second.
VXUI_CASE(loadTransition, fade, 1, 0x20000)
// Wherever the drag and the deceleration leave it.
VXUI_CASE(scrollSnap, none, 0, 0x20000)
// On a whole page: a multiple of the view's size, one page per drag.
VXUI_CASE(scrollSnap, paging, 1, 0x20000)
// With a child's start at the start of the visible area: a list's row, or one of a scroll view's snapOffsets.
VXUI_CASE(scrollSnap, start, 2, 0x20000)
// With a child's centre at the centre of the visible area.
VXUI_CASE(scrollSnap, center, 3, 0x20000)
// With a child's end at the end of the visible area.
VXUI_CASE(scrollSnap, end, 4, 0x20000)
// Large at the bottom of a stack and in the bar above it, as the platform does.
VXUI_CASE(titleDisplay, automatic, 0, 0x20000)
// Large below the bar, shrinking into it as the content scrolls.
VXUI_CASE(titleDisplay, large, 1, 0x20000)
// In the bar.
VXUI_CASE(titleDisplay, inline, 2, 0x20000)
// The app's default, from the [app] table, else automatic.
VXUI_CASE(statusBarStyle, app, 0, 0x20002)
// Follows the colour scheme: light content in dark mode, dark in light.
VXUI_CASE(statusBarStyle, automatic, 1, 0x20002)
// Light content, for dark backgrounds.
VXUI_CASE(statusBarStyle, light, 2, 0x20002)
// Dark content, for light backgrounds.
VXUI_CASE(statusBarStyle, dark, 3, 0x20002)
// The app's default, from the [app] table, else automatic.
VXUI_CASE(navBarStyle, app, 0, 0x20002)
// Follows the colour scheme: light icons in dark mode, dark in light.
VXUI_CASE(navBarStyle, automatic, 1, 0x20002)
// Light icons, for dark backgrounds.
VXUI_CASE(navBarStyle, light, 2, 0x20002)
// Dark icons, for light backgrounds.
VXUI_CASE(navBarStyle, dark, 3, 0x20002)
// Fades the bar in or out.
VXUI_CASE(statusBarAnimation, fade, 0, 0x20002)
// Changes the bar at once.
VXUI_CASE(statusBarAnimation, none, 1, 0x20002)
// Slides the bar off or onto the top edge.
VXUI_CASE(statusBarAnimation, slide, 2, 0x20002)
// A bar where the next character goes.
VXUI_CASE(codeCursor, bar, 0, 0x20002)
// A line along the bottom of the box.
VXUI_CASE(codeCursor, underline, 1, 0x20002)
// No cursor.
VXUI_CASE(codeCursor, none, 2, 0x20002)
// The character appears at once.
VXUI_CASE(codeEntry, none, 0, 0x20002)
// The character fades in.
VXUI_CASE(codeEntry, fade, 1, 0x20002)
// The character grows from 0.6 of its size.
VXUI_CASE(codeEntry, scale, 2, 0x20002)
// The character slides in from the trailing side of its box.
VXUI_CASE(codeEntry, slide, 3, 0x20002)
// The character turns once as it appears.
VXUI_CASE(codeEntry, rotation, 4, 0x20002)
// No feedback.
VXUI_CASE(codeHaptics, none, 0, 0x20002)
// The platform's selection tick.
VXUI_CASE(codeHaptics, selection, 1, 0x20002)
// A light impact.
VXUI_CASE(codeHaptics, light, 2, 0x20002)
// A medium impact.
VXUI_CASE(codeHaptics, medium, 3, 0x20002)
// A heavy impact.
VXUI_CASE(codeHaptics, heavy, 4, 0x20002)
// The digits 0 to 9.
VXUI_CASE(codeCharacters, digits, 0, 0x20002)
// The ASCII letters and digits.
VXUI_CASE(codeCharacters, alphanumeric, 1, 0x20002)
// The characters of codeCustomCharacters.
VXUI_CASE(codeCharacters, custom, 2, 0x20002)

// Encoded spans are a 32-bit count, then for each span its start and end as
// UTF-8 offsets and the bits of the attributes it sets, all 32-bit, followed
// by the values of those attributes in the order of their bits. Every field
// is little-endian and 4-byte aligned.
//
// The font size, a 64-bit float.
VXUI_SPAN(size, 0, 0x20000)
// The font weight, 100 to 900, 32-bit.
VXUI_SPAN(weight, 1, 0x20000)
// The design of the system font, as fontDesign numbers it, 32-bit.
VXUI_SPAN(design, 2, 0x20000)
// The letters slant; no value.
VXUI_SPAN(italic, 3, 0x20000)
// The font family: a 32-bit byte count, the UTF-8 bytes and a NUL, padded to 4.
VXUI_SPAN(family, 4, 0x20000)
// The colour of the text, as a color payload without its padding.
VXUI_SPAN(color, 5, 0x20000)
// The colour of the text in dark mode, as a color payload without its padding, after color.
VXUI_SPAN(darkColor, 6, 0x20000)
// The text is underlined; no value.
VXUI_SPAN(underline, 7, 0x20000)
// The text is struck through; no value.
VXUI_SPAN(strikethrough, 8, 0x20000)
// The span is a link, drawn in the tint colour unless it sets one; no value.
VXUI_SPAN(link, 9, 0x20000)

// An encoded menu is a 32-bit count of entries, then each entry depth
// first: its kind, 8-bit; the bits of its flags, 8-bit; the number of
// entries directly inside it, 16-bit; its title and the platform's name of
// its icon, each UTF-8 and a NUL, the icon empty for none. Numbers are
// little-endian and nothing is padded. An entry's index is its place in
// this order, counting from 0.
//
// An item that runs an action.
VXUI_MENU(item, 0, 0x20000)
// A group of entries set apart from the others, with a title or "".
VXUI_MENU(section, 1, 0x20000)
// A nested menu.
VXUI_MENU(submenu, 2, 0x20000)
// The item shows a check mark.
VXUI_MENU_FLAG(checked, 0, 0x20000)
// The item deletes or can't be undone, drawn in the error colour.
VXUI_MENU_FLAG(destructive, 1, 0x20000)
// The item is dimmed and can't be chosen.
VXUI_MENU_FLAG(disabled, 2, 0x20000)

#undef VXUI_VERSION
#undef VXUI_OP
#undef VXUI_VALUE
#undef VXUI_KIND
#undef VXUI_PROP
#undef VXUI_EVENT
#undef VXUI_PHASE
#undef VXUI_COLOR
#undef VXUI_COMMAND
#undef VXUI_CASE
#undef VXUI_SPAN
#undef VXUI_MENU
#undef VXUI_MENU_FLAG
