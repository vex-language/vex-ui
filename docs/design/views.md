# Views and styling

Status: proposed (2026-12-04). U-501 to U-529. The public names in this doc and the five it introduces need approval before any of them is built.

The views a typical app needs beyond today's `Text`, `Button`, `Image`, `TextField`, stacks, padding and frames: fonts and colours, a theme, visual modifiers and shapes; buttons, toggles, sliders, pickers, progress and menus; text input, focus and forms; scrolling, grids and lists with recycled native cells; images, icons and the assets pipeline. Each is drawn with the platform's own widget wherever one exists. Names follow the [API conventions](conventions.md); views are primitives of the [view model](view-model.md); layout is the [layout model](layout.md)'s; values read from above come from the [environment](environment.md); everything crosses to the platform through the [platform contract](platform-contract.md).

The design is split by group, one doc each:

| Doc | Tasks |
|---|---|
| [Text and styling](text-and-styling.md) | U-501 fonts, U-502 text options, U-503 colours, U-504 theme, U-505 visual modifiers, U-506 shapes |
| [Controls](controls.md) | U-507 buttons, U-508 toggle and checkbox, U-509 slider and stepper, U-510 pickers, U-511 date and time pickers, U-512 progress, U-513 menus and links |
| [Input](input.md) | U-514 text fields, U-515 secure fields and text editors, U-516 focus, U-517 forms |
| [Scrolling and lists](scrolling-and-lists.md) | U-518 scroll views, U-519 grids, U-520 divider, safe area and size reading, U-521 lists, U-522 sections, U-523 swipe actions, delete and reorder, U-524 refresh and loading more, U-525 selection and edit mode |
| [Images](images.md) | U-526 images from assets, U-527 images from URLs, U-528 icons, U-529 the assets pipeline |

This doc holds what they share: the rules every new view follows, the additions to the ABI, accessibility defaults, the build slices, the open questions and the language features missing.

## Rules every new view follows

- **One primitive per native widget.** Each new view that the platform draws is a struct implementing `Primitive` and `NativePrimitive`, with one native kind in `ops.def`. A view whose platform widget changes with a style (a picker shown as a menu, segments or a wheel) keeps one native kind; the backend builds the widget for the style inside the view it created for that id, and builds it again when the style changes. The core never sees a kind change, so the element and its id stay.
- **Composed where the platform has nothing.** A view with no platform widget (a divider, a form section, a label with an icon) is composed from primitives in Vex, so it needs no backend work and looks the same in tests and on devices.
- **Subject first, options as methods.** The constructor takes the subject positionally and the rest named, as today: `Toggle("Wi-Fi", isOn: wifi)`. An option that only one kind of view has is a method of that view's struct returning a changed copy (`self.copy(...)` on a field other modules can't see), so the compiler rejects it elsewhere: `Text("Hi").lineLimit(2)`, `Button("Save") { }.style(.filled)`. An option that several kinds of view share, or that a whole subtree should take at once, is an environment modifier on `View`: `.disabled()`, `.tint(.error)`, `.keyboard(.email)`.
- **Bindings for values the user changes.** Controls take a `Binding<T>` named for what it holds (`isOn`, `value`, `selection`, `text`) and are readers of it, as `TextField` is: a write from elsewhere updates the native control alone. Each change the user makes writes the binding in the event's batch; a value the binding refuses or adjusts is sent back to the control.
- **Styles are enums.** Each view with more than one look has a style enum whose default is the platform's own default look, or `automatic` where that depends on the view's other inputs (`ProgressStyle`). The sets are complete now, since adding a case later breaks exhaustive matches in apps (see Language features missing).
- **Colours and fonts come from the environment.** Every primitive that shows text reads the font and foreground colour as today; every control reads the tint, the enabled flag and the theme. Semantic colours go to the platform unresolved, so light and dark switch with no frame.
- **Platform defaults first.** A property left at its default is never sent; every new property's default in `ops.def` is what the platform's own widget does when created, so an app that sets nothing looks native on each platform.

## Environment additions

New getters on `Environment`, each a separate value with its own readers:

| Getter | Type | Comes from | Doc |
|---|---|---|---|
| `theme` | `Theme` | `.theme(...)` | text-and-styling |
| `tint` | `Color?`, nil for the theme's accent | `.tint(...)` | text-and-styling |
| `isEnabled` | `bool` | `.disabled(...)` | text-and-styling |
| `displayScale` | `float`, pixels per point | the platform | scrolling-and-lists |
| `keyboardHeight` | `float`, the keyboard's overlap from the bottom edge, 0 when hidden | the platform | input |
| `platform` | `Platform` (`ios`, `android`) | the backend; the headless backend reports its own `platform` field, `ios` unless a test sets it | input |

Input traits (keyboard type, submit label, autofill type, capitalisation, correction, length limit, submit handler) are environment values with modifiers but no public getters, since only text inputs read them ([input](input.md)).

## ABI additions

All of these follow the platform contract's rule for adding operations: an entry in `ops.def`, every backend in the same pull request, and contract tests with a dump on each backend.

**One major version, 2.0, at the start of the first slice**, for the two struct changes Phase 5 needs, so the major number moves once:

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

- `text_style_sizes` gives each text style's size as the platform scales it for the user's text size setting, so text styles grow as they do in native apps: a title less than body text at the largest settings on iOS, and by Android's non-linear font scale on Android ([text and styling](text-and-styling.md), U-501). The alternative, scaling every size by `text_scale`, needs no ABI change but makes titles far too large at accessibility sizes.
- `spans` lets text with mixed styles be measured as it is drawn (U-502).

Minor additions, in the order the slices bring them:

| Kind of entry | New entries |
|---|---|
| Ops | `command` (one-off actions with one value: focus, blur, scroll to, open a URL, end refreshing), `listUpdate` (a batch of section and item changes) |
| Value kinds | `strings` (a count and that many strings), `vector` (two `float64`), `insets` (four `float64`), `dynamicColor` (two colours, light then dark) |
| Native kinds | `shape`, `toggle`, `slider`, `stepper`, `picker`, `datePicker`, `progress`, `menuButton`, `textEditor`, `list`, `listCell` |
| Events | `valueChange` (controls; with phases for sliders), `link` (a link span tapped), `menuSelect`, `refresh`, `swipeAction`, `listEdit` (delete and move), `cellSelect`, `imageLoad` |
| Calls from backend to core | `vxui_list_cell_type`, `vxui_list_bind`, `vxui_list_unbind`, synchronous, from the platform's cell callbacks only ([scrolling and lists](scrolling-and-lists.md), U-521) |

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
- **Tap targets.** Controls keep their platform's minimum size: 44 points on iOS and 48 dp on Android for buttons and toggles, through measurement, so layout reserves it.
- **Disabled.** `.disabled()` reaches the native `enabled` flag, which both platforms announce.
- **Right-to-left.** Leading and trailing everywhere; native controls take the view's direction, so a slider fills from the right and a checkbox sits on the right in right-to-left layouts.

## Headless printing

The headless backend prints each new kind the way it prints today's: the kind, the view type, test ids, the text, the other properties sorted by name as `name=value`, the events switched on, and the frame. Values of the new value kinds print as `["Newest","Oldest"]` (strings), `390x1200` (vector), `0,16,34,16` (insets, top, leading, bottom, trailing) and `dynamic(rgba(...),rgba(...))`; encoded properties (spans, menus, swipe actions) print decoded, as described in each doc. Fixed metrics for each new control are listed in its doc, so frames in tests stay whole numbers on every machine.

## Build slices

Each slice is shippable on its own: its views work on the headless backend and on iOS, with tests through the view tester, and an app can use them. A task is ticked when its slice also runs on Android, per "Done for a view or modifier"; the Android part of every slice lands with or after the Android backend (U-402), as for U-530 and U-531. Text, styling and the basic controls come first, since every app needs them.

| Slice | Tasks | What an app can build after it |
|---|---|---|
| 1. Text | ABI 2.0; U-503; U-501 without custom font files; U-502 | Screens of styled text that follow the user's text size, light and dark, with links |
| 2. Styling | U-505, U-506, U-504 | Cards, badges and branded screens from one theme |
| 3. Basic controls | U-507, U-528, U-508, U-512, U-509 | Buttons in every style with icons, switches, checkboxes, progress, sliders and steppers |
| 4. Text input | U-514, U-515, U-516 | Sign-in and compose screens with focus and the keyboard handled |
| 5. Scrolling | U-518, U-520, U-519 | Long screens that scroll, avoid the keyboard and adapt to the width |
| 6. Pickers, menus and forms | U-510, U-511, U-513, U-517 | A settings screen and a form |
| 7. Assets and images | U-529, U-526, custom fonts (rest of U-501), U-527 | Bundled images, fonts and files; images from the network |
| 8. Lists | U-521, U-522 | A long list and a photo grid, with sections |
| 9. List editing | U-523, U-524, U-525 | Swipe actions, delete, reorder, pull to refresh, paging, selection and edit mode |

- Icons (U-528) come with the controls, not the images, because buttons, menus and swipe actions show them, and they need no app assets: iOS draws the system's symbols and the Android library ships its own drawables.
- U-501 is split: text styles, weights, italic and scaling in slice 1; font files bundled with the app in slice 7, which brings the assets pipeline they need. It is ticked with slice 7.
- After slice 8 the Phase 5 goal holds: a settings screen, a form, a long list and a photo grid with no native code.

## Open questions

For the approver; each doc has the details.

1. **ABI 2.0** for text style sizes and spans (above), or linear scaling with no major bump.
2. **Styles as struct methods** (`Button(...).style(.filled)`), as the conventions say for single-kind options. The alternative is environment modifiers (`.buttonStyle(.filled)` on a toolbar styles every button in it), which costs a reader per control.
3. **Input traits as environment modifiers** (`.keyboard(.email)` on a view, so a form can set them for every field), shared by `TextField` and `TextEditor`, rather than methods of each struct.
4. **`cornerRadius` and `clipShape(.roundedRectangle(radius:))`** do the same thing. Keep `cornerRadius` (approved in U-530) as the one way and leave rounded rectangles out of `clipShape`, or deprecate it.
5. **Shadows on Android**, which can't take a blur radius or offset: `elevation` from the radius, offsets ignored, colour from API 28. The alternative is elevation levels on both platforms.
6. **Forms look native per platform** (inset grouped cards on iOS, flat sections on Android) by reading `Environment.platform`; the headless backend shows the iOS look unless a test chooses Android.
7. **Row state in lists** is kept by key in parked elements, with the least recently shown dropped past 1,000 rows; or row state lasts only while the row is on screen.
8. **Cell binding calls into the core synchronously** from the platform's cell callbacks, the one exception to the contract's "no re-entry" rule, so a cell never shows blank.
9. **Images from URLs load in Vex** (`vex:http`, one cache for both platforms, testable headless) and decode in the backend, which keeps a decoded-image cache: the one cache a backend may hold. The alternative is each platform's own loader.
10. **Icons on Android** as vector drawables for the shared set, shipped in the Android library, or the Material Symbols font (larger, but any name works).
11. **Asset options** in `assets/assets.toml` (no change to `package.toml`, whose `[app]` table holds only platform levels by the owner's decision), and the root folders `assets/images`, `assets/fonts`, `assets/files`.
12. **Defaults that change on devices.** `Button`'s default style becomes the platform's tinted text button (today it draws in the label colour), and the default font becomes `Font.body`, 17 points on iOS and 16 dp on Android (today 16 on both). Headless output doesn't change.
13. **Shorthands left out**, each a second way to write something: `List.of(items, id:) { row }` for `List { ForEach(items, id:) { row } }`, a bool form of `.focused`, custom section header views.

## Language features used

- Structs with defaults, `self.copy(...)` for options that return a changed struct, non-`pub` fields hidden from other modules' constructors (checked with the compiler at `VEX_COMMIT`: a struct method returning `self.copy(field: value)` for a private field).
- Generic structs (`ForEach<T, K>`, `Picker<T>`), generic methods on structs taking bindings of sets (`.multiSelection<K: Hashable>(binding: Binding<Set<K>>)`, checked with `as? K` on `AnyHashable` keys), generic methods in interface extensions (`.focused<T: Hashable>`, V-196).
- Builder blocks of a sealed interface's structs (`[MenuEntry]`, `[Span]`), checked with the compiler; trailing blocks for actions and rows.
- Static members found by `.name` (`Font.title`, `IconName.trash`, `ContentType.email`), V-619; `Type.cases` for picker options (V-166).
- `Range` for stepper bounds; `vex:datetime` for date pickers; `vex:http`, `vex:fs` and `vex:crypto` for the image cache; `AnyHashable` for scroll targets.

## Language features missing

For `../VEX/BACKLOG.md`. Nothing in these docs works around them.

- **Enums that can grow (new).** Every style, keyboard, submit label, text style and content mode enum in these docs must be complete before 1.0, because an app's exhaustive `match` over one stops compiling when the framework adds a case. Vex has no way to say that an enum from another module may gain cases, so the framework either freezes each set now or breaks apps later. Needed: a marker on a public enum that makes `match` statements in other modules need a `_` arm, while the enum's own module still matches exhaustively.
- **A calendar date (new).** `vex:datetime` has moments (`DateTime`) and lengths (`Duration`) but no date without a time or a time zone. A date-only picker (a birthday, a due date) has to store local midnight as a moment, which names a different day once the device's time zone changes. Needed: a `Date` of year, month and day, with conversions to and from `DateTime` in a given zone, comparisons and day arithmetic ([controls](controls.md), U-511).
- **TLS on Android (with V-400).** `vex:net` uses OpenSSL on Linux, Secure Transport on Apple systems and SChannel on Windows; Android's NDK has no public TLS library, so `vex:http` can't reach `https` URLs there and images from the network (U-527) can't load on Android. Needed when V-400 lands: TLS for `android-*` targets with the system's trust store, through a bundled TLS library or the platform's.
