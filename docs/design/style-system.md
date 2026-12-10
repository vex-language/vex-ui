# Style system

Status: approved (2026-12-10) by the head of development, with the review decisions at the end. PF4, foundation F4 of the plan.

Customising a control today stops at a few knobs: a look from `Style` (`filled`, `outlined`, `bordered`, ...), one `tint`, the environment's `font` and `foregroundColor`, and a theme of 14 colours, 9 fonts, 3 radii and 5 spacings ([text and styling](text-and-styling.md), U-504). There is no way to give a pressed button another colour, to style every field of an app in one place, to round one corner, to draw a border on one side, or to put a label, helper or error on a text field. This doc adds:

1. **Per-state values**: one type, `ByState<T>`, for a colour, border, shadow or text look that changes when a control is pressed, hovered, focused, disabled, selected or in error.
2. **Component styles**: `ButtonStyle`, `FieldStyle`, `ToggleStyle`, `RowStyle` and others, set for a subtree through the environment and app-wide through the theme, with one override order.
3. **The app theme**: more colour roles, light and dark palettes in one call, component styles, corner style.
4. **Decoration**: per-corner radii, per-side and dashed borders, several exact shadows, with the gradients and background views that exist.
5. **Field decoration**: label, placeholder, helper, error, counter, prefix and suffix, outlined, filled and underlined, finishing #192 and P3.12.
6. **The native strategy**: how each control takes a resolved style, and where the backend draws instead.
7. **Custom-drawn views**: how decorations and per-state styles compose with the paint layer.

It builds on the [environment](environment.md), the [controls](controls.md), [input](input.md), [text and styling](text-and-styling.md) (theme, visual modifiers, shapes, continuous corners from #205) and the patch ABI in `packages/ui/runtime/ops.inc`. Controller lifetimes and the extensible op table, which the new properties use, are in [controllers](controllers.md) (F5).

## Goals

- **Native controls stay native.** A styled button is still a `UIButton` and an `android.widget.Button`, with the platform's accessibility, haptics, focus and keyboard behaviour. Styles change how the platform's control is configured and what is drawn behind it, never replace the control with a drawn copy.
- **No Vex work on a press.** Pressed, hovered, focused, selected and disabled looks are sent to the platform once as a table; the platform switches between them itself. A press costs no patch, no `body` and no allocation.
- **One way to say each thing.** A look (`Style`) picks the family's base drawing; a style struct adjusts it; a modifier on one view adjusts that view. Each has its own job.
- **Nothing changes for apps that set nothing.** The default theme and no styles send exactly what today's views send.

## 1. Per-state values

### API

```swift
/// A state a control can be in, for values that differ between states.
pub enum ControlState {
    /// A finger, pointer or key is holding the control down.
    pressed
    /// A pointer is over the control (iPad pointer, mouse on Android).
    hovered
    /// The control has the keyboard or accessibility focus.
    focused
    /// The control is turned off with [View.disabled].
    disabled
    /// The control is on, chosen or current: a toggle that is on, a selected
    /// segment, row or tab.
    selected
    /// The control's value is invalid, set with [View.error].
    error
}

/// A set of [ControlState]s, as a value is looked up with.
pub struct ControlStates: Equatable, Hashable {
    /// The states in the set, one bit each.
    let bits: int = 0

    /// Returns whether [state] is in the set.
    pub fn contains(state: ControlState) -> bool
    /// Returns this set with [state] added.
    pub fn adding(state: ControlState) -> ControlStates
    /// Returns the set holding [states].
    pub static fn of(states: [ControlState]) -> ControlStates
}

/// A value of [T] for a control in a set of states: a plain value, which is
/// the same in every state, or a [ByState].
///
/// [Color], [BorderSide], [Shadow] and [TextLook] implement it by returning
/// themselves, so a plain value goes wherever a state value does.
pub interface StateValue<T>: Equatable {
    /// Returns the value for a control in [states].
    fn resolve(states: ControlStates) -> T
    /// Returns whether [other] is the same value, for styles to compare.
    fn same(other: StateValue<T>?) -> bool => if let o = other as? Self { o == self } else { false }
}

/// A value of [T] that depends on the states of the control showing it.
///
/// [normal] is used when no other given value applies. When several states
/// hold at once, the first given value in this order wins: a [rule] whose
/// states all hold, then [disabled], [error], [pressed], [hovered],
/// [focused], [selected].
pub struct ByState<T: Equatable>: Equatable, StateValue<T> {
    /// The value when no other given value applies.
    pub normal: T
    pub pressed: T? = nil
    pub hovered: T? = nil
    pub focused: T? = nil
    pub disabled: T? = nil
    pub selected: T? = nil
    pub error: T? = nil
    /// Values for combinations of states, checked first, in order.
    pub rules: [StateRule<T>] = []

    /// Returns the value for [states].
    pub fn resolve(states: ControlStates) -> T
    /// Returns this value with each given value of [over] in place of its own.
    pub fn merged(over: ByState<T>) -> ByState<T>
}

/// A value used when every state of [states] holds.
pub struct StateRule<T: Equatable>: Equatable {
    pub states: ControlStates
    pub value: T
}
```

```swift
let fill = ByState(Color.accent, pressed: Color.accent.opacity(0.8), disabled: .fill)
let ring = ByState(BorderSide(.separator), focused: BorderSide(.accent, width: 2),
                   error: BorderSide(.error, width: 2))
let lift = ByState(Shadow(radius: 4, y: 2), pressed: Shadow(radius: 1, y: 1))
let label = ByState(TextLook(font: .body), selected: TextLook(font: Font(weight: .semibold, textStyle: .body)))
let segment = ByState(Color.clear, selected: Color.surface,
                      rules: [StateRule(states: .of([.selected, .pressed]), value: Color.fill)])
```

- **One interface for every styled value.** A style field or modifier that can vary by state takes `StateValue<T>`: `Color` (gradients included, since a gradient is a `Color`), `BorderSide`, `Shadow` and `TextLook` implement it by returning themselves, and `ByState<T>` by resolving. So `background: Color.accent` and `background: ByState(Color.accent, pressed: ...)` are both accepted, with no conversion. A field that can't vary (padding, icon placement) is plain.
- **`resolve` takes a set of states**, not one state, because the precedence below needs to know every state that holds at once.
- **Comparing.** Values of an interface type have no `==` in Vex, so `StateValue` carries `same(other:)` (a default comparing through `Self`), and the style structs write their `operator ==` with it; equal styles mark no readers, as the theme does today.
- **The fixed precedence** is the order a person expects: a disabled control looks disabled whatever else holds; an invalid one shows its error while pressed; pressed beats hovered beats focused; selected is the weakest, so a selected row still darkens when pressed. Combinations that need their own value use `rules`.
- **Toolchain check (757231c, `vex check` of a scratch file).** `StateValue<T>: Equatable` with the `same` default, `Color` and `ByState<T>` implementing it, a `background(color: StateValue<Color>)` method and a style struct with `StateValue<Color>?` fields and its own `operator ==` all type-check, and these calls pass: `.background(Color.blue)`, `.background(ByState(Color.blue, pressed: Color.navy))`, `.background(ByState<Color>(.blue, pressed: .navy))`. Two forms fail: `.background(.blue)` (a `.member` shorthand isn't looked up against an interface parameter's type argument) and `ByState(.blue, pressed: .navy)` (`T` can't be inferred from shorthands). Conformance has to be written on the type's declaration; an `extension Color: StateValue<Color>` doesn't parse. So the colour modifiers that exist today (`background`, `foregroundColor`, `tint`, `border`, `shadow`'s colour) keep their `Color` parameter until the shorthand resolves, because changing them now would break every `.background(.surface)` in apps; stated values reach any view through `.stateDecoration` and every style field in the meantime. When the shorthand resolves, those parameters become `StateValue<Color>` with no call site changing.
- **`View.error(_ message: string?)`** is new: an environment value, nil for valid, read by `TextField`, `TextEditor`, `OneTimeCodeField`, `Toggle`, `Picker` and `DatePicker`. It sets the `error` state and is the message fields show and screen readers announce. It replaces #214's `.error(on:message:)` (Migration).
- **States come from two places.** `pressed`, `hovered`, `focused`, `selected` (for controls the user flips: toggles, segments) and `disabled` are *native* states: the platform knows them first and the platform switches looks. `error` and `selected` set by the app (a selected row or tab) are *core* states: the core folds them into the table it sends. So the table that crosses holds at most the 5 native bits.

### How a `ByState` crosses

A new value kind, `stated`, wraps a value of any other kind: a count, then entries of a required native-state mask and a value, in priority order, the last with mask 0. The core builds it from a `ByState` after folding in the core states, dropping entries that can't apply and collapsing a value equal for all states to the plain kind, so most properties still cross as a plain colour.

```
stated(color): [disabled → semantic(fill); pressed → rgba(...0.8); * → semantic(accent)]
```

This is the shape the platforms already use for state-dependent values (an Android `ColorStateList` is the same ordered list of state sets; iOS reads it in the control's update handler), so the backends decode it once into their own object and keep it until the property changes.

## 2. Component styles

### API

Each family of controls gets a style struct. Every field is optional; nil means "take the next level's value" (Override order). Fields are the family's options, from the parity table below.

```swift
/// How buttons look, over the look [Style] picks.
pub struct ButtonStyle: Equatable {
    pub background: StateValue<Color>? = nil
    pub foreground: StateValue<Color>? = nil
    pub iconColor: StateValue<Color>? = nil
    pub border: StateValue<BorderSide>? = nil
    pub shape: Outline? = nil
    /// Shadows drawn under the button, each by state.
    pub shadows: [StateValue<Shadow>] = []
    pub text: StateValue<TextLook>? = nil
    /// Space between the edges and the content.
    pub padding: EdgeInsets? = nil
    pub minSize: layout.Size? = nil
    pub maxSize: layout.Size? = nil
    pub iconSize: float? = nil
    pub iconPlacement: IconPlacement? = nil
    pub iconSpacing: float? = nil
    pub alignment: layout.Alignment? = nil
    /// What a press draws over the button.
    pub feedback: PressFeedback? = nil

    /// Returns this style with each given field of [over] in place of its own.
    pub fn merged(over: ButtonStyle) -> ButtonStyle
}

/// Where a button's icon sits against its title.
pub enum IconPlacement { leading, trailing, top, bottom }

/// What a control draws while it is pressed.
pub enum PressFeedback {
    /// The platform's own: a highlight on iOS, a ripple on Android.
    platform
    /// A wash of [color] over the control while pressed.
    highlight(color: Color)
    /// A ripple of [color] spreading from the touch, on both platforms.
    ripple(color: Color)
    /// Nothing beyond the pressed values of the style.
    none
}

/// The look of a run of text: each nil field takes the environment's.
pub struct TextLook: Equatable, StateValue<TextLook> {
    pub font: Font? = nil
    pub color: Color? = nil
    pub lineHeight: LineHeight? = nil
    pub letterSpacing: float? = nil
}

pub struct FieldStyle: Equatable { /* section 5 */ }

/// How toggles look: the switch and the checkbox.
pub struct ToggleStyle: Equatable {
    pub track: StateValue<Color>? = nil       // switch track; `selected` is on
    pub thumb: StateValue<Color>? = nil
    pub trackBorder: StateValue<BorderSide>? = nil
    pub box: StateValue<Color>? = nil         // checkbox fill
    pub boxBorder: StateValue<BorderSide>? = nil
    pub check: StateValue<Color>? = nil       // checkbox mark
    pub boxShape: Outline? = nil
    pub fn merged(over: ToggleStyle) -> ToggleStyle
}

/// How list rows look: the list row view of M3.
pub struct RowStyle: Equatable {
    pub background: StateValue<Color>? = nil
    pub foreground: StateValue<Color>? = nil
    pub iconColor: StateValue<Color>? = nil
    pub title: StateValue<TextLook>? = nil
    pub subtitle: StateValue<TextLook>? = nil
    pub padding: EdgeInsets? = nil
    pub minHeight: float? = nil
    pub shape: Outline? = nil
    pub dense: bool? = nil
    pub feedback: PressFeedback? = nil
    pub fn merged(over: RowStyle) -> RowStyle
}

// SliderStyle, ProgressStyle, PickerStyle (segments), BarStyle (navigation and tab
// bars), SheetStyle, DialogStyle, ToastStyle, ChipStyle, CardStyle, DividerStyle,
// MenuStyle, SelectionStyle (caret, selection, handles) follow the same pattern;
// each lands with its view or in M3d (Slices).

pub extension View {
    /// Returns this view with [style] merged over the button style above it,
    /// for every button in it.
    fn buttonStyle(style: ButtonStyle) -> View
    fn fieldStyle(style: FieldStyle) -> View
    fn toggleStyle(style: ToggleStyle) -> View
    fn rowStyle(style: RowStyle) -> View
    /// Returns this view in the error state with [message], nil when valid.
    fn error(message: string?) -> View
}
```

```swift
// A pressed and a disabled state, on one button and on a whole screen.
let primary = ButtonStyle(
    background: ByState(Color.accent, pressed: Color.accent.opacity(0.8), disabled: .fill),
    foreground: ByState(Color.onAccent, disabled: .tertiary),
    shape: .capsule,
    text: TextLook(font: Font(textStyle: .headline)),
    padding: EdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24),
    feedback: .none
)

struct Checkout: View {
    ready = State(false)

    fn body() -> View => Column(spacing: 12) {
        Button("Pay") { await pay() }.style(.filled).buttonStyle(primary).disabled(!ready.value)
        Button("Cancel") { dismiss() }.style(.text)
    }
}
```

### Look and style

`Style` stays the one way to pick a button's, toggle's, picker's or list's base drawing (`text`, `tinted`, `filled`, `outlined`, `plain` for buttons). Fields have their own look type, `FieldLook` (`outlined`, `filled`, `underlined`, `plain`; section 5), whose names match a button look's where the meaning matches, set as `FieldStyle.look`, so styling a form's fields never restyles its buttons. A button style struct has no look field: it adjusts whatever look applies, so `.style(.filled)` on a screen and `.buttonStyle(...)` on a row don't fight. The theme can hold a style per look (`Theme.buttons.filled`), since a filled and a text button want different padding.

### Override order

From weakest to strongest, for each field separately:

1. The platform's look for the family and the `Style` case (today's defaults).
2. The palette and `tint`: the look's colours are derived from the tint (or the palette's accent) as today.
3. `Theme.<family>.all`, then `Theme.<family>.<look>` (for families with looks).
4. Each `.buttonStyle(...)` above the control, outermost first, each merged over the one above.
5. The control's own modifiers that name it alone: `.clipShape` on the button is its shape; `.role(.destructive)` sets the error colour as foreground.

A style field beats the generic environment values (`font`, `foregroundColor`, `tint`) whatever their nesting: a field is the family's specific answer, and a `.font(...)` on a screen is not meant to undo a button style's font. A field the style leaves nil still follows them.

**Merging, not replacing.** Each `.buttonStyle` setter reads the style above it and stores the merge, so a screen can set padding and a row inside it a colour, and both apply. The setter is a reader of the style above, so a theme change re-merges each setter once, not each button.

### How it works

- Each family has one environment key holding its merged style; the theme's styles are the key's default, so the key is read once per control.
- A control primitive resolves its style when it is mounted and when the style, the theme or a core state (`error`, app `selected`) changes, which are reads of the environment: the [leaf update](environment.md) path, with no `body` above it. Resolution produces the native properties (plain or `stated` values) and compares them with the last ones sent; only changed ones cross.
- Resolved styles are cached by the style value and the core-state bits, so a list of 1,000 rows with one style resolves once.

## 3. The app theme

### API

```swift
pub struct Theme: Equatable {
    pub colors: Palette = Palette()
    pub typography: Typography = Typography()
    pub radius: Radii = Radii()
    pub spacing: Spacing = Spacing()
    /// The curve of every rounded corner the theme's radii give (#205).
    pub cornerStyle: CornerStyle = .circular
    pub buttons: ButtonStyles = ButtonStyles()
    pub fields: FieldStyles = FieldStyles()
    pub toggles: ToggleStyle = ToggleStyle()
    pub rows: RowStyle = RowStyle()
    // sliders, progress, segments, bars, sheets, dialogs, toasts, chips, cards,
    // dividers, menus and selection join as their views and slices land.
}

/// Button styles of a theme: one for every button, then one per look.
pub struct ButtonStyles: Equatable {
    pub all: ButtonStyle = ButtonStyle()
    pub text: ButtonStyle = ButtonStyle()
    pub tinted: ButtonStyle = ButtonStyle()
    pub filled: ButtonStyle = ButtonStyle()
    pub outlined: ButtonStyle = ButtonStyle()
    pub plain: ButtonStyle = ButtonStyle()
}

/// Field styles of a theme: one for every field, then one per look.
pub struct FieldStyles: Equatable {
    pub all: FieldStyle = FieldStyle()
    pub outlined: FieldStyle = FieldStyle()
    pub filled: FieldStyle = FieldStyle()
    pub underlined: FieldStyle = FieldStyle()
    pub plain: FieldStyle = FieldStyle()
}

pub struct Palette: Equatable {
    // the 14 roles of U-504, then:
    /// A quieter surface in the accent's hue: tinted buttons, selected chips.
    pub accentContainer: Color = .accentContainer
    pub onAccentContainer: Color = .onAccentContainer
    pub onError: Color = .onError
    pub errorContainer: Color = .errorContainer
    /// Borders of fields, outlined buttons and cards; stronger than [separator].
    pub outline: Color = .outline
    /// A surface raised above [surface]: menus, sheets, cards on a surface.
    pub raisedSurface: Color = .raisedSurface
    /// The surface of a toast or snackbar, inverted against the scheme.
    pub inverseSurface: Color = .inverseSurface
    pub onInverseSurface: Color = .onInverseSurface
    /// The dimming behind sheets and dialogs.
    pub scrim: Color = .scrim
    pub shadow: Color = .shadow

    /// Returns a palette that is [light] in light mode and [dark] in dark mode,
    /// each role a dynamic colour of the two.
    pub static fn dynamic(light: Palette, dark: Palette) -> Palette
}
```

```swift
// An app theme with light and dark.
let brand = Theme(
    colors: Palette.dynamic(
        light: Palette(background: .hex(0xFFFBF5), surface: .white, accent: .hex(0xEA580C),
                       outline: .hex(0xD6D3D1)),
        dark: Palette(background: .hex(0x1C1917), surface: .hex(0x292524), accent: .hex(0xFB923C),
                      outline: .hex(0x57534E))
    ),
    radius: Radii(small: 10, medium: 14, large: 24),
    cornerStyle: .continuous,
    buttons: ButtonStyles(
        all: ButtonStyle(padding: EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)),
        filled: ButtonStyle(background: ByState(Color.accent, pressed: Color.accent.opacity(0.85)),
                            shape: .capsule, feedback: .none)
    ),
    fields: FieldStyles(all: FieldStyle(shape: .roundedRectangle(12), labelPlacement: .above))
)

fn main() {
    app(Shop().theme(brand))
}
```

- **New palette roles are semantic colours** (new `VXUI_COLOR` entries), so the default theme follows the platform's light, dark and high contrast as the existing roles do:

  | Role | iOS | Android (framework only) |
  |---|---|---|
  | `accentContainer`, `onAccentContainer` | the tint at 15% over `systemBackground`; `tintColor` | `colorAccent` at 15% over the window background; `colorAccent` |
  | `onError`, `errorContainer` | white; `systemRed` at 15% | white; `holo_red` resolved from the theme's `colorError` at 15% |
  | `outline` | `opaqueSeparator` | `textColorSecondary` at 38% |
  | `raisedSurface` | `secondarySystemBackground` | `colorBackgroundFloating` |
  | `inverseSurface`, `onInverseSurface` | `label`, `systemBackground` | `textColorPrimary`, `colorBackground` |
  | `scrim`, `shadow` | black at 40%, black | black at 32%, black |

- **Light and dark in one value.** `Palette.dynamic` zips two palettes into dynamic colours in Vex; nothing new crosses. Forcing one scheme for the app or a subtree stays U-544.
- **Typography** keeps its 9 slots. Line height and letter spacing per slot arrive with P3.18's values as `Typography.spacing` in M3d; a component style's `TextLook` already carries them.
- **Shapes** stay `Radii` (small, medium, large, each optional) plus `cornerStyle`. Component styles that take a `shape` override them per family.
- **Spacing** is unchanged.

## 4. Decoration

### API

```swift
/// A radius for each corner, leading and trailing flipping in right-to-left.
pub struct CornerRadii: Equatable {
    pub topLeading: float = 0
    pub topTrailing: float = 0
    pub bottomLeading: float = 0
    pub bottomTrailing: float = 0

    pub static fn all(radius: float) -> CornerRadii
    pub static fn top(radius: float) -> CornerRadii
    pub static fn bottom(radius: float) -> CornerRadii
    pub static fn leading(radius: float) -> CornerRadii
    pub static fn trailing(radius: float) -> CornerRadii
}

pub enum Outline {
    rectangle
    roundedRectangle(radius: float, style: CornerStyle = .circular)
    /// A rectangle with a radius per corner.
    corners(radii: CornerRadii, style: CornerStyle = .circular)
    circle
    capsule
    /// The largest ellipse in the frame (U-541).
    ellipse
}

/// One edge of a border.
pub struct BorderSide: Equatable, StateValue<BorderSide> {
    pub color: Color
    pub width: float = 1
    pub style: BorderStyle = .solid
    pub align: StrokeAlign = .inside
}

/// How a border's line is drawn.
pub enum BorderStyle {
    solid
    /// Dashes of [length] points with [gap] points between.
    dashed(length: float, gap: float)
    /// Round dots one width across, [gap] points apart.
    dotted(gap: float)
}

/// Where a border sits against the view's edge.
pub enum StrokeAlign { inside, center, outside }

/// A shadow cast by a view's outline.
pub struct Shadow: Equatable, StateValue<Shadow> {
    pub color: Color = Color.black.opacity(0.2)
    pub radius: float = 8
    pub x: float = 0
    pub y: float = 2
    /// Points the shadow grows past the outline before it is blurred.
    pub spread: float = 0
}

pub extension View {
    /// Returns this view with a border of [color] and [width] on [edges],
    /// drawn as [style]; several border modifiers on one view combine, the
    /// first one written winning an edge both name.
    fn border(color: Color, width: float = 1, style: BorderStyle = .solid,
              edges: [layout.Edge] = [.top, .leading, .bottom, .trailing]) -> View
    /// Returns this view casting a shadow; several shadow modifiers on one view
    /// all draw, the first one written nearest the view.
    fn shadow(radius: float = 8, x: float = 0, y: float = 2,
              color: Color = Color.black.opacity(0.2), spread: float = 0) -> View
    /// Returns this view raised to the platform's elevation [level] (0 to 5).
    fn elevation(level: int) -> View
    /// Returns this view with a background, border and shadows that change with
    /// its states; for views with a tap handler or focus that aren't controls.
    fn stateDecoration(background: StateValue<Color>? = nil, border: StateValue<BorderSide>? = nil,
                       shadows: [StateValue<Shadow>] = []) -> View
}
```

```swift
// A per-corner radius plus a per-side border.
Column { ... }
    .padding()
    .background(.surface)
    .clipShape(.corners(CornerRadii(topLeading: 20, topTrailing: 20, bottomTrailing: 4), style: .continuous))
    .border(.accent, width: 4, edges: [.leading])
    .border(.separator, edges: [.bottom])
    .shadow(radius: 2, y: 1, color: Color.black.opacity(0.12))
    .shadow(radius: 16, y: 8, color: Color.black.opacity(0.08), spread: -4)

Shape(.corners(.top(16)), fill: .raisedSurface)
Text("Draft").padding(6).border(.warning, style: .dashed(length: 4, gap: 3))
```

- **Corners are an outline case**, so `Shape`, `clipShape`, backgrounds, borders and shadows follow them as they follow `roundedRectangle`, with `CornerStyle` from #205. A radius larger than half a side is reduced in proportion with its neighbours so corners never overlap.
- **One `border` verb for every edge set.** The edges are its target, so a per-side border is one `.border` per colour, folded into one set of sides on the same native view as stacked shadows are; there is no second method. Per-side widths follow rounded corners when the colours are equal; different colours on a rounded outline stop debug builds with the reason (the join of two colours around a curve has no answer both platforms draw the same), and release builds draw every side in the top side's colour.
- **Several shadows.** Two `.shadow` modifiers on one view fold into one list on the same native view instead of a nested container. `.shadow` becomes an exact shadow on both platforms (blur, offset, spread, colour); `.elevation(level)` is the platform's own shadow (Android `elevation` and its light sources; iOS a preset shadow per level). This removes the "Several shadows on one view: infeasible" and "Android draws elevation only" rows of [text and styling](text-and-styling.md).
- **Gradients** stay `Color` values and work everywhere a colour does, `ByState<Color>` included. **Background images** stay `.backgroundContent { Image(...) }` with the image's own fit, alignment, tiling, cap insets, blend and opacity: the image pipeline (loading, caching, decoding off the main thread) is reused rather than copied into a decoration. Both are have rows.

### Native mapping

| Feature | iOS | Android (API 29+, no AndroidX) |
|---|---|---|
| Equal radii | `layer.cornerRadius`, `cornerCurve` (as today) | `GradientDrawable.setCornerRadius`, `Outline.setRoundRect` (as today) |
| Radii on some corners, one value | `layer.maskedCorners` with `cornerRadius` (fast path) | `setCornerRadii` |
| Different radii | a `CAShapeLayer` background and border with the path; content clip by a mask layer only when the view clips | `GradientDrawable.setCornerRadii(float[8])`; clip `Outline.setPath` (API 30), `setConvexPath` on 29 (always convex) |
| Continuous different radii | `UIBezierPath` per-corner continuous curve | the superellipse path of #205 per corner |
| Per-side borders | a `VXUIBorderLayer` (`CAShapeLayer` per distinct side colour, one for equal colours) above the content | a `BorderDrawable` drawing each side's path in the host view's `onDraw` over the background |
| Dashed and dotted | `lineDashPattern`, round caps for dots | `DashPathEffect`, round cap for dots |
| Exact shadows | one `CALayer` per shadow behind the view, each with `shadowPath` from the outline (spread insets the path), never offscreen | one cached bitmap per (outline, size, shadow list), drawn with `Paint.setShadowLayer` (hardware-accelerated for all shapes since API 28) when the key changes, shared by views with the same key, drawn behind the view |
| Elevation | `shadowRadius`/`shadowOpacity` preset per level | `setElevation`, `outlineSpotShadowColor` |

## 5. Field decoration

### API

```swift
pub extension TextField {
    /// Returns this field with [text] as its label, placed by the style.
    fn label(text: string) -> TextField
    /// Returns this field with [text] under it while it has no error.
    fn helper(text: string) -> TextField
    /// Returns this field showing how many characters it holds, out of its
    /// maximum length when it has one.
    fn counter(on: bool = true) -> TextField
    // leadingIcon, leadingText, trailingText, trailingIcon, clearButton and
    // revealButton(isRevealed:) as #192 proposes.
}
// TextEditor and OneTimeCodeField take label, helper and error the same way.

pub struct FieldStyle: Equatable {
    /// The field's base drawing.
    pub look: FieldLook? = nil
    pub fill: StateValue<Color>? = nil
    pub border: StateValue<BorderSide>? = nil
    pub shape: Outline? = nil
    pub padding: EdgeInsets? = nil
    pub minHeight: float? = nil
    pub labelPlacement: LabelPlacement? = nil
    pub label: StateValue<TextLook>? = nil
    pub text: StateValue<TextLook>? = nil
    pub placeholder: TextLook? = nil
    pub helper: TextLook? = nil
    pub errorText: TextLook? = nil
    pub counter: TextLook? = nil
    pub prefixColor: StateValue<Color>? = nil
    pub suffixColor: StateValue<Color>? = nil
    pub caret: Color? = nil
    pub fn merged(over: FieldStyle) -> FieldStyle
}

/// Where a field's label goes.
pub enum LabelPlacement {
    /// Above the box, always shown.
    above
    /// In the box before the text, on one line.
    leading
    /// In the box as the placeholder while empty and unfocused, moving to the
    /// box's top edge otherwise.
    floating
}

/// The base drawing of a text field, text editor or code field.
@nonExhaustive
pub enum FieldLook {
    /// A border all round, with the platform's corner or the theme's.
    outlined
    /// A fill with a bottom border that thickens on focus.
    filled
    /// A bottom border only.
    underlined
    /// No border and no fill.
    plain
}
```

```swift
// A text field with label, helper, error and prefix.
struct SignUp: View {
    email = State("")
    emailError: State<string?> = State(nil)

    fn body() -> View => Form {
        TextField("name@example.com", text: email)
            .label("Email")
            .helper("We send your receipt here")
            .error(emailError.value)
            .leadingIcon(.mail)
            .clearButton()
            .keyboard(.email)
            .contentType(.email)
            .onSubmit { emailError.value = validate(email.value) }
    }
    .fieldStyle(FieldStyle(
        look: .outlined,
        border: ByState(BorderSide(.outline), focused: BorderSide(.accent, width: 2),
                        error: BorderSide(.error, width: 2)),
        labelPlacement: .floating
    ))
}
```

- **The box is the native field; the text under it is core text.** The box (fill, border, shape, padding, prefix, suffix, placeholder, and a `leading` or `floating` label) is the field's native view, so the focus look and the floating label's move run on the platform with no Vex work, and the field measures once. The label `above`, the helper, the error and the counter are `Text`s the core places around the box in the `TextField`'s own layout: plain text, measured by the existing text path, changed by ordinary patches.
- **The error replaces the helper** in the same place, in the palette's `error` colour, and the box takes its `error` state values. The counter sits at the trailing end of that line, counts grapheme clusters as `maxLength` does, and turns to the error colour at the limit.
- **Accessibility.** The field's accessibility element carries all of it: label as its label, helper or error as its hint (iOS `accessibilityHint`; Android `AccessibilityNodeInfo.setHintText` and, in error, `setError` and `setContentInvalid`), the counter as part of the value; the core texts under the box are hidden from assistive technologies so nothing is read twice. A new error is announced (`UIAccessibility.post(.announcement)`; `announceForAccessibility`).
- **Platforms.** iOS: the field's `VXUITextField` (a `UITextField` subclass) draws the box in a `CAShapeLayer`, keeps #192's `leftView` and `rightView`, and moves the floating label (a `UILabel`) with a 150 ms `UIView` animation on focus and on emptiness changes, none with Reduce Motion. Android: the `VexEditText` host draws the box in `onDraw` (background, border with the label gap for `floating` + `outlined`), keeps #192's compound drawables, and moves the label with a `ValueAnimator`, scaled by the animator duration setting. No framework widget for this exists without AndroidX, so the host draws it.
- **P3.12 resumes on this design**; #192's prefix and suffix are unchanged.

## 6. How native controls take styles

The rule is to configure the platform's control with the platform's own state mechanism, and to draw only what it can't express, behind or around it.

| Family | iOS | Android |
|---|---|---|
| Button | `UIButton.Configuration` for the look; `configurationUpdateHandler` reads `button.state` (`.highlighted`, `.disabled`, `.selected`, `.focused`) and `isHovered` and picks each value from the decoded tables: `background.backgroundColor`, `background.strokeColor`/`strokeWidth`, `background.cornerRadius` or a `customView` for other outlines, `baseForegroundColor`, `titleTextAttributesTransformer` for the text look, `contentInsets`, `imagePlacement`, `imagePadding`. `feedback: .none` turns off `automaticallyUpdateForSelection` highlight; `.ripple` adds a `CAShapeLayer` circle animated from the touch point | the look's background becomes a `StateListDrawable` of the backend's decoration drawables, one per state set of the table (`state_pressed`, `state_hovered`, `state_focused`, `state_selected`, `-state_enabled`); text and icon colours a `ColorStateList`; `feedback: .platform` and `.ripple` wrap it in a framework `RippleDrawable(colorStateList, content, mask)`; `.highlight` is a pressed layer in the list. `refreshDrawableState` switches with no core call |
| Field | the box layer's colours chosen on `didBeginEditing`/`didEndEditing` and on `enabled` changes, from the tables | the box drawable's state set from the host's `onFocusChanged` and `drawableStateChanged` |
| Switch | `onTintColor` (selected track), `thumbTintColor`, the off track as `backgroundColor` with a capsule radius; pressed and disabled from `UIControl.State` via the table | `setThumbTintList`, `setTrackTintList` with `state_checked` as selected |
| Checkbox | already drawn by the backend: the table's values by state | `setButtonTintList`; a `boxShape` or `check` colour other than the tint replaces the button drawable with the backend's `StateListDrawable` |
| Row | the cell's `backgroundConfiguration` updated in `updateConfiguration(using:)` from the cell's `isHighlighted`/`isSelected` | a `StateListDrawable` background with `state_activated` for selected |
| Slider, progress, picker, date picker | `minimumTrackTintColor`, `maximumTrackTintColor`, `thumbTintColor`; segmented `selectedSegmentTintColor`, `setTitleTextAttributes(_:for:)`; date pickers keep the system look (tint only) | `setProgressTintList`, `setThumbTintList`, `setProgressBackgroundTintList`; date pickers keep the system look |

**When the backend draws instead.** Only for chrome the platform has no setting for: per-side and dashed borders, different corner radii on a control's background, exact and multiple shadows, continuous corners on Android, the field box and floating label, the iOS checkbox. Drawing happens in the backend's layers and drawables, from the same tables, once per state change; Vex code paints nothing. Settings no platform has are infeasible rows below, not drawn copies.

## 7. Custom-drawn views

The paint layer (`Canvas`, a view whose content a painter records as a display list; [controllers](controllers.md) section 4 for its registration, repaint and lifetime, and [painting](painting.md) for the drawing API) is an ordinary native view to the style system:

```swift
struct Gauge: View {
    value: float
    fn body() -> View => Canvas.painter(GaugePainter(value: value))
        .frame(width: 120, height: 120)
        .stateDecoration(background: ByState(Color.surface, pressed: .fill))   // switched natively
        .clipShape(.corners(CornerRadii.all(24), style: .continuous))
        .shadow(radius: 12, y: 6)
        .onTap { cycle() }
}
```

- **Decorations fold onto the canvas's native view** like any other: background, borders, clip, shadows are drawn by the backend around the display list, which draws on top of the background and inside the clip.
- **Stated decorations work on any view with a tap or focus**, not only controls, through `.stateDecoration`: the native view tracks pressed and focused itself and switches the table, so a drawn card darkens on press with no repaint.
- **The painter's own content** can depend on state by taking a resolved value: a painter is given `ControlStates` from F2's press events when it asks for them (`Canvas.painter(painter).states(.pressedAndFocused)`), which costs one repaint per state change and stays within the interaction frame budget.

## Op and ABI impact

All additions are minor; they land in whichever ABI F5's generated table makes current (F5 proposes that numbers stop being written by hand).

- **Value kinds:** `stated` (a count, then entries of a native-state mask and a value of the wrapped kind), `corners` (four floats in top-leading, top-trailing, bottom-trailing, bottom-leading order, and a style), `sides` (four sides, each width, colour, style, dash and gap, align), `shadows` (a count, then colour, radius, offset, spread each). `vxui_value_fits` accepts `stated` wherever its wrapped kind fits.
- **Properties:** `cornerRadii` (corners) beside `cornerRadius`; `borderSides` (sides); `shadows` (shadows), which supersedes `shadowColor`/`shadowRadius`/`shadowOffset` (kept and decoded until the next major version); `elevation` (int); `buttonPadding` (insets, layout), `iconPlacement` (enum, layout), `iconSpacing` (float, layout), `pressFeedback` (enum) and `feedbackColor` (color); the `fieldStyle` property's cases `outlined`, `filled`, `underlined`, `plain` after `bordered` and `borderless`; `label` (string, layout), `labelPlacement` (enum, layout), `labelColor`, `placeholderColor`, `prefixColor`, `suffixColor`, `invalid` (bool) on `textField`, `textEditor` and `codeField`; `thumbColor`, `trackColor`, `boxColor`, `checkColor`, `boxOutline` on `toggle`. Every colour property may carry `stated`.
- **Kinds:** none new for styles. `canvas` comes with the paint layer (F5, PF6).
- **Measurement:** `measure_control` gains the button's padding, icon placement and spacing, and the field box's padding, minimum height and label placement, so both backends measure what they draw.

## Performance

Budgets from [performance](performance.md) section 4, at 120 Hz:

| Case | Budget |
|---|---|
| Press, hover or focus change on a styled control | 0 Vex work, 0 records, 0 allocations; the platform switches the table |
| A core state change (`error`, app-set `selected`, `disabled` toggled) | one leaf update, ≤ 1 record per changed property, within the interaction frame (Vex ≤ 3 ms) |
| Theme change | resolution once per style setter and control reading it; P6 theme-switch scenario ≤ 1 frame over budget on a 200-control screen |
| Mount of a styled control | ≤ 2 µs resolution with a warm cache; ≤ 3 allocations over an unstyled one |
| 1,000-row list with styled rows, fling (P2) | 0 frames over budget, p99 ≤ 2% over the same list unstyled; resolved styles shared, Android drawables share a `ConstantState`, shadow bitmaps shared by key |
| Exact shadows | no offscreen passes on iOS (every shadow has a path); Android draws a cached bitmap per frame, rebuilt only on size or shadow change |
| Different radii with a clip | iOS mask layers cost an offscreen pass, so the benchmark runs a 1,000-row list of clipped per-corner rows; if p99 rises more than 2%, rows clip with `maskedCorners` when at most one radius value is used and the doc records the limit |

Styles are resolved per state change, never per frame; nothing in this doc runs on a frame with no change.

## Test plan

- **Headless.** Resolution order and merging as unit tests over `ByState`, styles and the theme (every precedence row above). The headless backend prints stated values and resolves them by its simulated state: `button (Button) "Pay" background=stated(disabled:semantic(fill);pressed:rgba(0.92,0.35,0.05,0.8);*:semantic(accent))`. `ViewTester.press(id)`, `hover(id)` and `focus(id)` set the simulated state and the printed `resolved=` values change; tests check that a press sends 0 records. Field decoration prints the label, helper, error and counter lines and the box's state.
- **Allocation tests** for a press (0) and a theme change, as [testing](testing.md) gates.
- **Backend tests** on the iOS simulator and the Android phone: each property decoded into the platform's object (configuration values, `ColorStateList` entries, drawable states) and read back in headless form.
- **R acceptance** (`tools/e2e`, a fresh `vex new --app`, iOS simulator and the phone RZCY21QK7MA):
  1. `style_button`: the Pay button above. Screenshots normal, pressed (idb/adb touch held), and disabled; pixel checks of the fill colour in each, within 2 units per channel.
  2. `style_field`: the sign-up field. Screenshots empty, focused (label floated, accent border 2 px), and in error (error text shown, red border); pixel checks of the border colour and the label's position; the accessibility value and hint read through idb and uiautomator.
  3. `style_theme`: the brand theme; screenshot in light and dark (simctl appearance, adb night mode); pixel checks of background, surface and accent.
  4. `style_decoration`: the per-corner and per-side card; pixel checks at each corner (background where the radius is, fill where it isn't), at the 4-point leading border and the 1-point bottom border, and the shadow's darkening below the card on both platforms.
  5. `style_list`: a 1,000-row list of styled rows flung on the phone, with P2's gates.

## Migration

- **Theme and Palette.** Additive: new fields with defaults equal to today. `Theme.cornerStyle` is #205's field. Apps that build a `Theme` by name keep compiling.
- **`Style`.** Unchanged for buttons, toggles, pickers, progress and lists. Its field cases `bordered` and `borderless` are deprecated for one release in favour of `FieldStyle(look: .outlined)` (the platform's own bordered look when nothing else is set) and `.plain`; `bordered` was the platform's own bordered look (`UITextField.borderStyle = .roundedRect`), `borderless` as none.
- **`buttonRadius`.** The theme's `radius.small` and a style's `shape` are sent as `cornerRadii` or the outline properties; `buttonRadius` stays decoded until the next major version, then goes.
- **`.shadow`.** Same call, now exact on Android; apps that want the old Android look write `.elevation(...)`. Android is Preview, so the visual change is noted in the release notes, not gated.
- **#192 field decorations.** Kept as proposed (`leadingIcon`, `leadingText`, `trailingText`, `trailingIcon`, `clearButton`, `revealButton`, `inputFilter`); their colours come from `FieldStyle.prefixColor`/`suffixColor` and the tint. P3.12's helper, error and counter move from "composed" to `.helper`, `.error`, `.counter`. Its property numbers are assigned by F5's generator, not by hand.
- **#214 one-time-code field.** `boxColors(state:fill:border:borderWidth:)` becomes `.fieldStyle(FieldStyle(fill: ..., border: ...))` with its box states mapped onto `ControlState` (`idle` normal, `focused`, `filled` selected, `error`, `disabled`), and `.error(on:message:)` becomes `.error(message)`. The per-state properties it adds become `stated` values of `background` and `borderSides`. Done in M3d; until then #214 ships as approved and the mapping is a rename.
- **Docs.** `text-and-styling.md`'s parity rows for several shadows, per-side borders and per-corner radii, and `input.md`'s helper and error rows point here when this is approved.

## Parity

Every capability the leading cross-platform framework offers for styling, by what an app can do. **have**: built; **F4**: this doc (slice in brackets); **later**: a later task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### State-dependent values

| Capability | Status | Notes |
|---|---|---|
| A value per state: pressed, hovered, focused, disabled, selected, error | F4 (1) | `ByState` |
| Dragged and scrolled-under states | later | dragged with F2's drag gesture; scrolled-under with bar styles (bars read their scroll view's offset) |
| A value for a combination of states | F4 (1) | `rules` |
| A value computed by a function of the states | infeasible | a closure can't cross to the platform, which switches states on its own; `rules` cover the finite set of combinations |
| One value for all states | F4 (1) | `ByState(value)`, collapsed to a plain value on the wire |

### Buttons

| Capability | Status | Notes |
|---|---|---|
| Background, foreground, icon colour per state | F4 (1) | `UIButton.Configuration` update handler; `StateListDrawable`, `ColorStateList` |
| Overlay or splash colour, splash kind | F4 (1) | `PressFeedback`; `RippleDrawable` and a drawn ripple on iOS |
| Shadow colour, elevation per state | F4 (2) | `shadows: [StateValue<Shadow>]` |
| A tint over the surface by elevation | infeasible | a colour rule of the other framework's own design language; set `background` per state |
| Text style per state | F4 (1) | `text: StateValue<TextLook>` |
| Padding, minimum, fixed and maximum size | F4 (1) | `padding`, `minSize`, `maxSize`; fixed size is `.frame` |
| Shape, side (border) per state | F4 (1) | `shape`, `border` |
| Icon size, placement, spacing | F4 (1) | `iconSize`, `iconPlacement`, `iconSpacing` |
| Content alignment | F4 (1) | `alignment` |
| Pointer cursor | infeasible | iOS pointer effects are the system's; Android `PointerIcon` exists, deferred with desktop out of scope |
| Visual density, tap target size | later U-546 | control sizes; the 44-point touch area exists |
| Animation duration between states | later F1 | the platforms' own transition until F1 |
| Feedback (haptic and sound) on press | later U-910 | |
| Background and foreground built from views | have | `Button.content` and `.backgroundContent` |
| App-wide and per-type button themes | F4 (1) | `Theme.buttons.all` and per look |

### Text field decoration

| Capability | Status | Notes |
|---|---|---|
| Icon outside the box | F4 (2) | an `HStack` with the field; a dedicated option would duplicate composition |
| Label text or view, label style, floating label style | F4 (1) text and style; (2) floating | `label`, `FieldStyle.label`; a view as label is composition with `above` |
| Floating label behaviour (never, auto, always) and alignment | F4 (2) | `LabelPlacement` `above` is "always", `floating` is auto, `leading` inline |
| Helper text or view, style, max lines | F4 (1) | `helper`, `FieldStyle.helper`; wraps |
| Placeholder (hint) text, style, max lines, direction | have text; F4 (1) style | `placeholder`; lines and direction follow the field |
| Error text or view, style, max lines | F4 (1) | `.error`, `FieldStyle.errorText` |
| Dense, collapsed, content padding, constraints | F4 (1) | `padding`, `minHeight`; collapsed is `FieldLook.plain` with zero padding |
| Prefix and suffix icon, text, view, colours, constraints | #192 + F4 (1) colours | views beyond icon and text are infeasible inside `leftView` on Android's `EditText`; composition covers them |
| Counter text or view, style, semantic counter text | F4 (1) | `.counter`; read in the value |
| Filled, fill colour, focus and hover colour | F4 (1) | `FieldLook.filled`, `FieldStyle.fill` by state |
| Border: enabled, focused, error, focused error, disabled, outline, underline, none | F4 (1) | `FieldStyle.border` by state with `rules` for focused and error; `FieldLook.outlined`, `underlined`, `plain` |
| App-wide field theme | F4 (1) | `Theme.fields` |
| Keep hint, label or helper height when absent | F4 (1) | the core reserves the helper line while an error can appear (`.helper(" ")` is not needed: a field with `.error` reserves it) |

### Selection controls and others

| Capability | Status | Notes |
|---|---|---|
| Switch track, thumb, track outline colour per state | F4 (3) | `ToggleStyle`; iOS off track via the switch's background |
| Switch thumb icon | infeasible on iOS | `UISwitch` has no thumb image since iOS 7; Android `setThumbDrawable` alone would split the API |
| Checkbox fill, check colour, side, shape per state | F4 (3) | `ToggleStyle.box`, `check`, `boxBorder`, `boxShape` |
| Radio colours | F4 (3) | with the radio view (M3c) |
| Slider active, inactive, thumb, overlay colour | F4 (3) | `SliderStyle` |
| Slider track height and thumb shape | later | `UISlider` track images; `setThumb`; M3d if a Must app needs them |
| Progress colour, track colour, stroke width, cap | F4 (3) | `ProgressStyle`; width and cap are Later in the gap table |
| Segmented control colours per state | F4 (3) | `PickerStyle` |
| Row (tile) colour, selected colour, icon colour, text styles, dense, padding, shape | F4 (1) | `RowStyle` |
| Navigation and tab bar colours, title style, elevation | F4 (2) | `BarStyle` with the M3 tabs and toolbar |
| Dialog, sheet, toast colours and shapes | F4 (2) | with their views (M3) |
| Chip, card, divider, menu, tooltip, badge styles | F4 (3) | with their views (M3c) |
| Caret, selection and handle colours | F4 (3) | `SelectionStyle`; handle colour is the tint on iOS |
| Date and time picker colours | infeasible beyond tint | system pickers |
| Page transition styles | later F1 | |

### Theme

| Capability | Status | Notes |
|---|---|---|
| Colour roles with on-colours, containers, outline, inverse, scrim, shadow | F4 (1) | new `Palette` roles |
| Fixed accent variants (fixed, fixed dim) and the full surface-container ladder | not a gap | roles of the other framework's own design language; `raisedSurface` plus app keys cover the use |
| A palette from a seed colour | not a gap | as [text and styling](text-and-styling.md) says |
| Light and dark palettes | F4 (1) | `Palette.dynamic(light:dark:)` |
| Force light or dark | later U-544 | |
| Text theme slots | have 9 | spacing per slot in M3d |
| Shapes app-wide | have | `Radii`, `cornerStyle` |
| Spacing tokens, app-defined tokens | have | `Spacing`, `EnvironmentKey` |
| Component themes | F4 | `Theme.buttons`, `fields`, `toggles`, `rows`, and per family as they land |
| Theme for a subtree | have | `.theme` |
| Animated theme change | later F1 | |

### Decoration

| Capability | Status | Notes |
|---|---|---|
| Colour, gradient, image background | have | `background`, gradient `Color`, `backgroundContent` |
| Background blend mode | infeasible | no public blend on a `CALayer` |
| Uniform border | have | |
| Per-side border colours and widths | F4 (2) | `border(edges:)`, combined |
| Border style (solid, none) and stroke align | F4 (2) | `BorderStyle`, `StrokeAlign`; dashed and dotted beyond parity |
| Per-corner radius | F4 (2) | `Outline.corners` |
| Elliptical corners (two radii per corner) | infeasible | `GradientDrawable.setCornerRadii` takes x and y, but iOS layer corners and continuous curves are circular; paths would split the fast path for a rare need |
| Several shadows with blur, offset, spread | F4 (2) | stacked `.shadow` |
| Inner (inset) shadows and blur styles | later | drawn by the backend with an even-odd path; no Must row needs it |
| Circle and other outline shapes | have | `Outline` |

## Slices

F5's slice 0 (ABI 3.0: positional numbers, the append-only check, the table hash) merges first, on Dec 13, then F1's slice A1 and this doc's slice 1; every property and value kind below is appended to the table after them.

| Slice | For | Scope |
|---|---|---|
| 1 | M3 (Dec 18), after F5's slice 0 (ABI 3.0, Dec 13): fields, buttons, rows | `ControlState`, `StateValue`, `ByState`, `stated` value kind on both platforms and headless; `.error`; `ButtonStyle` with every field but shadows; `FieldStyle` with `above` and `leading` labels, helper, error, counter, `FieldLook`; `RowStyle` with the list row view; theme `buttons`, `fields`, `rows`, new palette roles, `Palette.dynamic`; R acceptance 1, 2, 3 |
| 2 | M3 views and M3d (Jan 16) | floating label; `Outline.corners`, per-edge `border`, dashed borders, exact and stacked shadows, `elevation`; `BarStyle`, sheet, dialog and toast styles with their views; button shadows; R acceptance 4, 5 |
| 3 | M3d and M3c | `ToggleStyle`, `SliderStyle`, `ProgressStyle`, `PickerStyle`, `SelectionStyle`, chip, card, divider and menu styles; typography spacing; #214 migration; the `Canvas` composition of section 7 with the paint layer |

## Decisions

1. **`ByState<T>` behind a `StateValue<T>` interface** over a style method per state (`.when(.pressed, background:)`): one type serves every family and value, a plain value goes where a stated one does with no conversion, and a value can be stored, compared and themed.
2. **Tables sent to the platform**, not state events sent to Vex: presses never cross, which the tap scenario P1 needs.
3. **Merge, not replace**, at each style setter, so styles compose by subtree.
4. **Style fields beat environment font, colour and tint**, so a theme's button style isn't undone by a screen's `.font`.
5. **The field box is native, the text under it is core text**: the platform animates focus and label; plain text reuses the text path and keeps the native view small.
6. **`.shadow` is exact everywhere; `.elevation` is the platform's**, so the same code gives the same picture.

## Language features used

- Generic structs with an `Equatable` constraint (`ByState<T>`, `StateRule<T>`), a generic interface with a default comparing through `Self` (`StateValue<T>.same`), operators (`operator ==` on style structs), optional fields, `copy`, static functions on structs, enums with values and default payloads (`Outline.corners(radii:style:)`, as #205 already needs).
- `@nonExhaustive` on `ControlState`, `FieldLook`, `IconPlacement`, `LabelPlacement` and `BorderStyle`, so cases can be added later; `@deprecated` on the field cases of `Style`.

## Decided in review (2026-12-10)

1. `ByState<T>` is the name.
2. Field looks are their own type, `FieldLook` (`outlined`, `filled`, `underlined`, `plain`), names matching button looks where the meaning matches.
3. No implicit conversion: `StateValue<T>`, implemented by `Color`, `BorderSide`, `Shadow`, `TextLook` and `ByState<T>`; style fields take it, and the existing colour modifiers move to it once a `.member` shorthand resolves against it (toolchain check in section 1).
4. Same verb, different target: one `border` with its edges as the target, not a second method.
5. F4's slice 1 comes after F5's slice 0 (ABI 3.0, Dec 13) and appends its table entries.
