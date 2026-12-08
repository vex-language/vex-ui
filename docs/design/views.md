# Views and styling

Status: approved (2026-12-04) by the language owner for the owner, with the decisions recorded under Decisions below. U-501 to U-529.

The views a typical app needs beyond today's `Text`, `Button`, `Image`, `TextField`, stacks, padding and frames: fonts and colours, a theme, visual modifiers and shapes; buttons, toggles, sliders, pickers, progress and menus; text input, focus and forms; scrolling, grids and lists with recycled native cells; images, icons and the assets pipeline. Each is drawn with the platform's own widget wherever one exists. Names follow the [API conventions](conventions.md); views are primitives of the [view model](view-model.md); layout is the [layout model](layout.md)'s; values read from above come from the [environment](environment.md); everything crosses to the platform through the [platform contract](platform-contract.md).

The design is split by group, one doc each:

| Doc | Tasks |
|---|---|
| [Text and styling](text-and-styling.md) | U-501 fonts, U-502 text options, U-503 colours, U-504 theme, U-505 visual modifiers, U-506 shapes |
| [Controls](controls.md) | U-507 buttons, U-508 toggle and checkbox, U-509 slider and stepper, U-510 pickers, U-511 date and time pickers, U-512 progress, U-513 menus and links |
| [Input](input.md) | U-514 text fields, U-515 secure fields and text editors, U-516 focus, U-517 forms |
| [Scrolling and lists](scrolling-and-lists.md) | U-518 scroll views, U-519 grids, U-520 divider, safe area and size reading, U-521 lists, U-522 sections, U-523 swipe actions, delete and reorder, U-524 refresh and loading more, U-525 selection and edit mode |
| [Images](images.md) | U-526 images from assets, U-527 images from URLs, U-528 icons, U-529 the assets pipeline |

This doc holds what they share: the rules every new view follows, the additions to the ABI, accessibility defaults, the build slices, the decisions and the language features missing.

## Rules every new view follows

- **One primitive per native widget.** Each new view that the platform draws is a struct implementing `Primitive` and `NativePrimitive`, with one native kind in `ops.def`. A view whose platform widget changes with a style (a picker shown as a menu, segments or a wheel) keeps one native kind; the backend builds the widget for the style inside the view it created for that id, and builds it again when the style changes. The core never sees a kind change, so the element and its id stay.
- **Composed where the platform has nothing.** A view with no platform widget (a divider, a form section, a label with an icon) is composed from primitives in Vex, so it needs no backend work and looks the same in tests and on devices.
- **Subject first, options as methods.** The constructor takes the subject positionally and the rest named, as today: `Toggle("Wi-Fi", isOn: wifi)`. An option that only one kind of view has is a method of that view's struct returning a changed copy (`self.copy(...)` on a field other modules can't see), so the compiler rejects it elsewhere: `Text("Hi").lineLimit(2)`, `Button("Delete") { }.role(.destructive)`. An option that several kinds of view share, or that a whole subtree should take at once, is an environment modifier on `View`: `.style(.filled)`, `.disabled()`, `.tint(.error)`, `.keyboard(.email)`.
- **Bindings for values the user changes.** Controls take a `Binding<T>` named for what it holds (`isOn`, `value`, `selection`, `text`) and are readers of it, as `TextField` is: a write from elsewhere updates the native control alone. Each change the user makes writes the binding in the event's batch; a value the binding refuses or adjusts is sent back to the control.
- **Styles are one modifier.** Every look is set with `.style(...)`, an environment modifier: on a button it styles that button, on a container every button below it, and the nearest one wins. See Styles below.
- **Colours and fonts come from the environment.** Every primitive that shows text reads the font and foreground colour as today; every control reads the tint, the enabled flag and the theme. Semantic colours go to the platform unresolved, so light and dark switch with no frame.
- **Platform defaults first.** A property left at its default is never sent; every new property's default in `ops.def` is what the platform's own widget does when created, so an app that sets nothing looks native on each platform.

## Styles

```swift
pub extension View {
    /// Returns this view with [style] for itself and every view below it
    /// that has that look, unless a nearer `.style` sets another.
    fn style(style: Style) -> View
}

/// A look of a control, for the controls that have it.
pub enum Style {
    // Buttons
    text
    tinted
    filled
    outlined
    plain
    // Toggles
    switch
    checkbox
    // Pickers; wheel also for date pickers
    menu
    segmented
    wheel
    // Date pickers
    compact
    inline
    // Progress
    spinner
    bar
    // Text fields
    bordered
    borderless
    // Lists; plain also for buttons
    inset
    grouped
}
```

```swift
Button("Save") { save() }.style(.filled)
Row(spacing: 8) {
    Button("Cut") { cut() }
    Button("Copy") { copy() }
}
.style(.tinted)                                      // both buttons
Toggle("Remember me", isOn: remember).style(.checkbox)
List { ... }.style(.inset)
```

- **One enum, one method.** Vex has no overloading, and `.filled` can only be found where an enum or struct is expected, not an interface of several style enums, so the looks of every control are cases of one `Style`. Each case belongs to the families that have that look: `text`, `tinted`, `filled`, `outlined` and `plain` to buttons; `switch` and `checkbox` to toggles; `menu`, `segmented` and `wheel` to pickers, and `wheel`, `compact` and `inline` to date pickers; `spinner` and `bar` to progress; `bordered` and `borderless` to text fields; `plain`, `inset` and `grouped` to lists.
- **One environment value per family.** `.style(.filled)` writes the button family's value only, so a container can set a button style and a toggle style without one replacing the other. Each control reads its family's value; a case that belongs to no family below it does nothing.
- **Unset means the platform's default**, which is what an app gets with no `.style` anywhere: on iOS tinted text buttons, switches, menu pickers, compact date pickers, rounded fields and plain lists; on Android the backend's own defaults on platform widgets (filled buttons, switches, drop-down pickers, compact date pickers, underlined fields, plain lists). Progress without a style is a spinner without a value and a bar with one.
- Styles are not methods of each struct: one mechanism serves single views and subtrees.

## Environment additions

New getters on `Environment`, each a separate value with its own readers:

| Getter | Type | Comes from | Doc |
|---|---|---|---|
| `theme` | `Theme` | `.theme(...)` | text-and-styling |
| `tint` | `Color?`, nil for the theme's accent | `.tint(...)` | text-and-styling |
| `isEnabled` | `bool` | `.disabled(...)` | text-and-styling |
| `style` | none public: one internal value per family | `.style(...)` | this doc |
| `displayScale` | `float`, pixels per point | the platform | scrolling-and-lists |
| `keyboardHeight` | `float`, the keyboard's overlap from the bottom edge, 0 when hidden | the platform | input |
| `platform` | `Platform` (`ios`, `android`) | the backend; the headless backend reports `ios` unless the test sets `ViewTester(root, platform: .android)` | input |

Input traits (keyboard type, submit label, autofill type, capitalisation, correction, length limit, submit handler) are environment values with modifiers but no public getters, since only text inputs read them ([input](input.md)).

## ABI 2.0

Every contract change of Phase 5 ships under one version, 2.0: the major number moves in slice 1 and stays there for the whole phase, with no 2.1. Later slices add their entries to 2.0 in every backend in the same pull request, as the platform contract's rule for adding operations asks, which is safe because the core and all backends ship together in one SDK and no SDK release is cut between slices. 2.0 holds:

**Struct changes**, the reason for the major number:

```c
typedef struct {
    // ... every field of 1.x, unchanged ...
    double text_style_sizes[9];   // the size of each TextStyle at the user's text size
} vxui_environment;

typedef struct {
    // ... every field of 1.x, unchanged ...
    const uint8_t *spans;         // encoded spans, or NULL for one style
    uint32_t spans_len;
} vxui_text_request;
```

- `text_style_sizes` gives each text style's size as the platform scales it for the user's text size setting, so text styles grow as they do in native apps: a title less than body text at the largest settings on iOS, and by Android's non-linear font scale on Android ([text and styling](text-and-styling.md), U-501).
- `spans` lets text with mixed styles be measured as it is drawn (U-502).

**Calls from backend to core** for lists, synchronous, from the platform's cell callbacks only, under the re-entry guard ([platform contract](platform-contract.md), [scrolling and lists](scrolling-and-lists.md), U-521):

```c
uint32_t vxui_list_cell_type(uint32_t list, int32_t section, int32_t item);
double   vxui_list_bind(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width);
void     vxui_list_unbind(uint32_t list, uint32_t cell);
```

**Table entries:**

| Kind of entry | New entries |
|---|---|
| Ops | `command` (one-off actions with one value: focus, blur, scroll to, scroll to item, open a URL, end refreshing), `listUpdate` (a batch of section and item changes) |
| Value kinds | `strings` (a count and that many strings), `vector` (two `float64`), `insets` (four `float64`), `dynamicColor` (two colours, light then dark) |
| Native kinds | `shape`, `toggle`, `slider`, `stepper`, `picker`, `datePicker`, `progress`, `menuButton`, `textEditor`, `list`, `listCell` |
| Properties | each doc's tables, among them `imageData`, `imageId` and `decodeSize` for images from bytes and URLs (U-526, U-527) |
| Events | `valueChange` (controls; with phases for sliders), `link` (a link span tapped), `menuSelect`, `refresh`, `swipeAction`, `listEdit` (delete and move), `cellSelect`, `imageLoad` |

Properties are listed in each doc with their value kind, the kinds that take them, whether they affect layout and their default.

## Accessibility defaults

Phase 5 gives every view the label, role, value and text scaling that "Done for a view or modifier" asks for, without any accessibility modifier: the modifiers to change them are U-810, the checks U-811.

| View | Role | Label | Value |
|---|---|---|---|
| `Text` | static text | its text | none |
| `Text` with links | static text, each link an element of its own with the link role | its text; each link's text | none |
| `Button` | button | its title, or the text of its content | none |
| `Toggle` (switch) | switch | its title | on or off |
| `Toggle` (checkbox) | checkbox (iOS: toggle button) | its title | checked or not |
| `Slider` | adjustable | its title | the value, as the platform formats it |
| `Stepper` | adjustable (iOS); two buttons, "Decrease" and "Increase" with the title (Android) | its title | the value |
| `Picker` | by style: pop-up button, segments with the selected one marked, adjustable wheel | its title | the selected option |
| `DatePicker` | the platform's | its title | the date, as the platform formats it |
| `Progress` | progress indicator | its title | the fraction as a percentage, or busy |
| `Menu` | pop-up button | its title | none |
| `Link` | link | its title | none |
| `TextField`, `TextEditor` | text field | its placeholder | its text, or "secure text" for secure fields |
| `Image` | image | its `label`; an image without one is hidden from assistive technologies | none |
| `Icon` | image | its `label`; hidden without one | none |
| `Shape`, `Divider` | none: hidden | | |
| `List` | list (Android: collection with row and column counts) | none | none |
| `List` row | the row's content combined into one element; swipe actions as custom actions | its texts | selected, when selection is on |
| `Section` header | header | its title | none |

- **Text size.** Every font scales with the user's text size: text styles by the platform's curve, fixed sizes in proportion to body text unless made with `relativeTo: nil` ([text and styling](text-and-styling.md)). Controls are measured with their scaled fonts, so layout follows.
- **Tap targets.** Buttons and controls smaller than the platform's minimum, 44 points on iOS and 48 dp on Android, take touches in an area grown to it around their frame; the frame stays as measured, so layout reserves no extra space ([controls](controls.md)).
- **Disabled.** `.disabled()` reaches the native `enabled` flag, which both platforms announce.
- **Right-to-left.** Leading and trailing everywhere; native controls take the view's direction, so a slider fills from the right and a checkbox sits on the right in right-to-left layouts.

## Headless printing

The headless backend prints each new kind the way it prints today's: the kind, the view type, test ids, the text, the other properties sorted by name as `name=value`, the events switched on, and the frame. Values of the new value kinds print as `["Newest","Oldest"]` (strings), `390x1200` (vector), `0,16,34,16` (insets, top, leading, bottom, trailing) and `dynamic(rgba(...),rgba(...))`; encoded properties (spans, menus, swipe actions) print decoded, as described in each doc. Fixed metrics for each new control are listed in its doc, so frames in tests stay whole numbers on every machine.

## Build slices

Each slice is shippable on its own: its views work on the headless backend and on iOS, with tests through the view tester, and an app can use them. A task is ticked when its slice also runs on Android, per "Done for a view or modifier"; the Android part of every slice lands with or after the Android backend (U-402), as for U-530 and U-531. Text, styling and the basic controls come first, since every app needs them.

| Slice | Tasks | What an app can build after it |
|---|---|---|
| 1. Text | ABI 2.0 (the version and the text entries); U-503; U-501 without custom font files; U-502 | Screens of styled text that follow the user's text size, light and dark, with links |
| 2. Styling | U-505, U-506, U-504 | Cards, badges and branded screens from one theme |
| 3. Basic controls | U-507, U-528, U-508, U-512, U-509 | Buttons in every style with icons, switches, checkboxes, progress, sliders and steppers |
| 4. Text input | U-514, U-515, U-516 | Sign-in and compose screens with focus and the keyboard handled |
| 5. Scrolling | U-518, U-520, U-519 | Long screens that scroll, avoid the keyboard and adapt to the width |
| 6. Pickers, menus and forms | U-510, U-511, U-513, U-517 | A settings screen and a form |
| 7. Assets and images | U-529, U-526, custom fonts (rest of U-501), U-527 | Bundled images, fonts and files; images from the network (https on iOS and headless; on Android once `vex:net` has TLS there) |
| 8. Lists | U-521, U-522 | A long list and a photo grid, with sections |
| 9. List editing | U-523, U-524, U-525 | Swipe actions, delete, reorder, pull to refresh, paging, selection and edit mode |

- Icons (U-528) come with the controls, not the images, because buttons, menus and swipe actions show them, and they need no app assets: iOS draws the system's symbols, and on Android the Gradle plugin generates drawables for the icon names the app uses.
- U-501 is split: text styles, weights, italic and scaling in slice 1; font files bundled with the app in slice 7, which brings the assets pipeline they need. It is ticked with slice 7.
- After slice 8 the Phase 5 goal holds: a settings screen, a form, a long list and a photo grid with no native code.

## Decisions

The approver's answers of 2026-12-04 to this doc's open questions, worked into the docs:

1. **One ABI 2.0** carries every Phase 5 contract change: text styles, mixed-style measuring, the list bind calls, `imageData` and `imageLoad`. No 2.1 during the phase.
2. **Styles are one mechanism**, the environment modifier `.style(...)`: on a button it styles that button, on a container every button below it. There are no style methods on structs.
3. **Input settings are environment modifiers** (`.keyboard(.email)` and the rest).
4. **Only `clipShape`** rounds and clips, with `.roundedRectangle(12)`, `.circle` and `.capsule`; `cornerRadius` (U-530) is removed.
5. **Android shadows are elevation only**, the difference documented; headless prints the shadow asked for, not the elevation.
6. **`Environment.platform`** chooses per-platform looks such as forms; headless defaults to the iOS look and `ViewTester` can set Android.
7. **Row state** is kept for the 1,000 most recently shown rows, changed per list with `.keepRowState(500)`, where 0 keeps state only on screen.
8. **Synchronous cell binding** under three rules: structural list changes applied after `apply` returns, a re-entry guard in the core, and binds that only lay out synchronously ([scrolling and lists](scrolling-and-lists.md), [platform contract](platform-contract.md)).
9. **Images from URLs load in Vex** (`vex:http`) with a bounded cache of encoded bytes in Vex; the backend keeps the decoded cache, bounded by bytes and keyed by the core's image id; downloads run in a task scope owned by the loader.
10. **Android icons** are vector drawables generated at build time for the icon names the app uses only.
11. **Asset options** go in an `[assets]` table of `package.toml`; a separate file only if the table grows too large to read well.
12. **Platform defaults**: iOS has 17-point body text and tinted text buttons; Android the backend's defaults on platform widgets.
13. **Shorthands left out** of 1.0: `List.of(items, id:) { row }`, a bool form of `.focused`, custom section header views.

## Parity

Each view's design doc holds its parity table: every capability the leading cross-platform framework offers for it, marked have, missing (with its backlog task), planned or infeasible (with the reason), checked on UIKit and on Android views with no AndroidX.

| Area | Doc | Missing | Tasks |
|---|---|---|---|
| Text, fonts, colours, theme, visual modifiers, shapes | [text and styling](text-and-styling.md) | 29 | U-535 to U-545 |
| Buttons, toggles, sliders, pickers, date pickers, progress, menus, links | [controls](controls.md) | 19 | U-546 to U-552 |
| Text fields, focus, forms | [input](input.md) | 19 | U-553 to U-560 |
| Scroll views, grids, dividers | [scrolling and lists](scrolling-and-lists.md) | 12 | U-561 to U-565, U-567, U-568 |
| Stacks, sizes and layouts | [layout](layout.md) | 8 | U-540, U-566 to U-568 |
| Gestures and events | [events](events.md) | 4 | U-910 to U-913 |
| App and environment | [environment](environment.md) | 11 | U-544, U-817 to U-819 |

Two gaps cross every control: one size setting (`.controlSize`, U-546) and the platform's press feedback on any tappable view (U-910).

## Language features used

- Structs with defaults, one enum for every look (`Style`) since `.case` shorthand needs an enum or struct, not an interface (checked with the compiler: an interface parameter gives "'.filled' needs an enum or struct here"), `self.copy(...)` for options that return a changed struct, non-`pub` fields hidden from other modules' constructors (checked with the compiler at `VEX_COMMIT`: a struct method returning `self.copy(field: value)` for a private field).
- Generic structs (`ForEach<T, K>`, `Picker<T>`), generic methods on structs taking bindings of sets (`.multiSelection<K: Hashable>(binding: Binding<Set<K>>)`, checked with `as? K` on `AnyHashable` keys), generic methods in interface extensions (`.focused<T: Hashable>`, V-196).
- Builder blocks of a sealed interface's structs (`[MenuEntry]`, `[Span]`), checked with the compiler; trailing blocks for actions and rows.
- Static members found by `.name` (`Font.title`, `IconName.trash`, `ContentType.email`), V-619; `Type.cases` for picker options (V-166).
- `Range` for stepper bounds; `vex:datetime` for date pickers; `vex:http`, `vex:fs` and `vex:crypto` for the image cache; `AnyHashable` for scroll targets.

## Language features missing

For `../VEX/BACKLOG.md`, accepted by the language owner; the BACKLOG's Language dependencies list them. Nothing in these docs works around them.

- **Enums that can grow (before 1.0; syntax pending, the language owner's to choose).** Every enum in these docs (`Style`, keyboards, submit labels, text styles, outlines and the rest) must be complete before 1.0, because an app's exhaustive `match` over one stops compiling when the framework adds a case. Needed: a marker on a public enum that makes `match` statements in other modules need a `_` arm, while the enum's own module still matches exhaustively.
- **A calendar date (Next).** `vex:datetime` has moments (`DateTime`) and lengths (`Duration`) but no date without a time or a time zone. A date-only picker (a birthday, a due date) has to store local midnight as a moment, which names a different day once the device's time zone changes. Needed: a `Date` of year, month and day, with conversions to and from `DateTime` in a given zone, comparisons and day arithmetic ([controls](controls.md), U-511).
- **TLS on Android (Next, with V-400).** `vex:net` uses OpenSSL on Linux, Secure Transport on Apple systems and SChannel on Windows; Android's NDK has no public TLS library, so `vex:http` can't reach `https` URLs there. Images from https URLs (U-527) work on iOS and headless only until it lands.
- **Task scopes (Now, already filed).** The image loader owns its downloads in a task scope, so a download shared by several images isn't cancelled when one of them goes ([images](images.md), U-527).
- **Tables of `package.toml` owned by a package (merged at vex-lang 67ab7ec).** `package:ui` lists `owns = ["assets"]` in its `[package]`, so an app's `[assets]` tables pass `vex`'s checks and reach the framework's tools through `vex build --print-app-info --json`, under `sections` ([images](images.md), U-529).
