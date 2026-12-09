# Controls

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-507 to U-513.

Buttons, toggles and checkboxes, sliders and steppers, pickers, date and time pickers, progress, menus and links. Each is the platform's own control. The shared rules, the ABI changes and the build slices are in [views and styling](views.md); colours, fonts, `disabled` and `tint` are [text and styling](text-and-styling.md)'s; icon names are [images](images.md)' (U-528).

Every control here:

- takes its look from `.style(...)`, the environment modifier that [views and styling](views.md) defines (Styles), and draws the platform's default look when none is set;
- reads `isEnabled`, `tint`, the font and the theme from the environment, and sends `enabled`, `tint` and its font only when they differ from the defaults;
- takes a binding for what the user changes, is a reader of it, writes it in the event's batch, and sends the value back when the binding refuses or adjusts it;
- reports user changes with `valueChange` (new event), whose `value` field holds the new value or index;
- is measured by description (`measure_control`) from its size-affecting properties, with the fixed headless sizes given below. A style left unset is not sent and not printed; headless sizes are those of the iOS look unless the test sets `ViewTester(root, platform: .android)`.

## U-507 Buttons

### API

```swift
pub struct Button: Primitive {
    pub title: string
    /// The icon shown before the title, or nil for none.
    pub icon: IconName? = nil
    pub action: async fn() throws

    // Button.content(action:label:) as today.

    /// Returns this button with [role], which colours it and places it in
    /// dialogs and menus.
    pub fn role(role: ButtonRole) -> Button
    /// Returns this button showing only its icon, its title read by
    /// assistive technologies.
    pub fn iconOnly(on: bool = true) -> Button
}

/// What a button does, for its colour and its place in dialogs and menus.
pub enum ButtonRole { normal, destructive, cancel }
```

```swift
Button("Save") { await model.save() }.style(.filled)
Button("Delete", icon: .trash) { remove() }.role(.destructive)
Button("Share", icon: .share) { share() }.iconOnly()
Button.content(action: openProfile) {
    Image("avatar").resizable(mode: .fill).frame(width: 32, height: 32).clipShape(.circle)
    Text(user.name)
}
.style(.plain)
```

- **Button looks** are the `Style` cases `text` (the title in the tint colour, no shape), `tinted` (a tinted shape, lighter than filled), `filled` (a shape in the tint colour, the title in the colour on it), `outlined` (a tint-coloured outline) and `plain` (the title or content as given, in the foreground colour, no tint and no shape, for buttons whose look comes from modifiers). `.style(...)` on a button styles it; on a container, every button below.
- **The default**, with no style set, is the platform's: tinted text on iOS (`text`), and a filled capsule on Android (`filled`), drawn by the backend. Today's buttons draw in the label colour; the template's `+` button sets its colours and shape explicitly, so it becomes `.style(.plain)` with `.clipShape(.circle)` to keep its look.
- `destructive` draws the title (or fill) in the palette's error colour; `cancel` changes nothing on its own and is read by dialogs and menus (U-605, U-513).
- **Corners.** `filled`, `tinted` and `outlined` take their corner from, in order: a `clipShape` on the button, whose outline is the shape, the background's own corner dropped; the theme's `radius.small` when the theme sets it, any value, 6 included; the platform's own corner, when `radius.small` is nil, as in the default theme. The radius goes to the button as the `buttonRadius` property (float, no, NaN for the platform's corner), sent only while the theme sets one; the clip goes as the clip shape's own properties, and the platform puts it first.
- `disabled()` and `tint()` come from the environment (U-505).
- **Content.** A button made with `Button.content` is sent `content` (bool, no layout) as its first property, in the buffer that creates it, before any view is inserted into it. Only such a button takes children: iOS keeps them in its `UIButton`; Android puts a container drawing the button's look in its place.

### Platforms

| Style | iOS | Android |
|---|---|---|
| `text` | `UIButtonConfiguration.plainButtonConfiguration` with `baseForegroundColor` the tint | `VexButton` (an unstyled `android.widget.Button`), the title in the tint, no background |
| `tinted` | `tintedButtonConfiguration` | the shape in the tint at 16% |
| `filled` | `filledButtonConfiguration` | the shape in the tint, the title `onAccent` |
| `outlined` | `plainButtonConfiguration` with a `background.strokeColor` of the tint and `strokeWidth` 1 | the shape with a 1 dp stroke in the tint |
| `plain` | `plainButtonConfiguration`, foreground the label colour, no insets added beyond today's | no background of its own, the title in `label` |

On Android every look is a `GradientDrawable` of the shape, and a press dims the button ([Android layer](android.md), Buttons); no Material Components library is used.

- **Icon baseline.** An `Icon`, alone or in a `Label`, has its baseline 0.8 of its height down (`iconBaseline`), a chosen ratio about where text of the icon's font sits, so baseline alignment lines it up with text beside it ([images](images.md)).
- **Icons.** iOS sets the configuration's `image` to the symbol (U-528) with `imagePadding` 6; Android a compound drawable at the start of the title (`setCompoundDrawablesRelative`) with 6 dp of padding. `iconOnly` drops the title from the drawn button and sends it as the accessibility label.
- **Content buttons.** iOS: the `UIButton` holds the content's views, with the style's background drawn behind them, and takes every touch over them, so the whole button is tappable whatever its content holds. Android's `Button` can't hold views, so a content button is a container instead: a `VexContainer` whose background is the style's drawn look, the same `GradientDrawable`, dimmed when pressed as a button is.
- **Touch area.** A button or control whose frame is less than 44 points on a side takes touches in an area grown evenly around it to 44 points (48 dp on Android); its frame and drawing stay as laid out, so layout reserves no extra space. On iOS a toggle, slider or stepper hands the touches of that area to its switch, box, track or buttons. The area reaches only as far as the parent's bounds, where touches go, and a later sibling over it takes them first.
- **New properties** for `button`: `buttonStyle` (enum, affects layout, default `automatic`, the platform's own; the core sends the button family's style when one is set), `role` (enum, no, `normal`), `icon` (string, the platform's symbol name, affects layout, `""`), `iconOnly` (bool, affects layout, `false`), `tint`, `enabled`.

### Headless

`button (Button) "Delete" icon="trash" role=destructive traits=button on=tap 0,0 96x36`. Sizes: title width plus 24 by 36, plus 24 for an icon; `iconOnly` 44 by 44.

### Accessibility

Button role; label from the title, from the icon-only title, or for a content button the texts of its content in order, which the core joins with ", " and sends as `accessibilityLabel` again whenever one of them changes. A text counts its text, an icon or image its label, and a `Label` its title; views read as nothing are left out. Disabled buttons are announced as dimmed.

Every printed line of a control carries `traits=`, the traits the platform reads it with, comma-separated and sorted: `button`; `switch`; `button,toggleButton` for a checkbox; `adjustable` for a slider or stepper; `updatesFrequently` for progress; `staticText` for a container read as one element. It is printed among the properties, by name, though no property sets it: the headless backend gives each kind its platform's traits, and on a platform the read-back prints those the views give, so a test on the platform checks them. Being disabled shows as `enabled=false`, not as a trait.

## U-508 Toggle and checkbox

### API

```swift
/// A control that turns [isOn] on and off, labelled with [title].
pub struct Toggle: Primitive {
    pub title: string
    pub isOn: Binding<bool>
}
```

```swift
Toggle("Wi-Fi", isOn: wifi)
Toggle("Remember me", isOn: remember).style(.checkbox)
```

- One view with two looks, the `Style` cases `switch` (a sliding switch after the title, the default on both platforms) and `checkbox` (a box with a check mark before the title), since both edit a `bool` with a title. The switch puts its title on the leading side and the switch at the trailing edge, filling the width offered; the checkbox puts the box first and hugs its title, and a tap on the title flips it as a tap on the box does (iOS: a tap recogniser on the view; Android: the `CheckBox` takes taps on its text). A switch's title flips it only on Android, where `Switch` takes taps on its text too.
- An empty title draws the control alone; give it a label with U-810 then.

### Platforms

New native kind `toggle`:

| | iOS | Android |
|---|---|---|
| switch | `VXUIToggle`: a view holding a `UILabel` and a `UISwitch` (`onTintColor` the tint), the label leading and the switch trailing | `android.widget.Switch` with its text, the switch at the end, `thumbTintList` and `trackTintList` from the tint |
| checkbox | the same view with a `UIButton` showing the `checkmark.square.fill` or `square` symbol in the tint before the label, since UIKit has no checkbox | `android.widget.CheckBox` with its text, `buttonTintList` from the tint |

Properties: `text`, font, `isOn` (bool, no, `false`), `toggleStyle` (enum, affects layout, `automatic`, a switch), `tint`, `enabled`. A flip sends `valueChange` with `value` 1 or 0; the core writes the binding and, when the binding kept its old value, sends `isOn` back.

### Headless

`toggle (Toggle) "Wi-Fi" isOn=true traits=switch on=valueChange 0,0 390x31`. A switch fills the width offered (or the title's width plus 59 with none) and is 31 tall; a checkbox is the title's width plus 32 by 24. `tester.toggle(finder)` sends the flip.

### Accessibility

A switch is read as "Wi-Fi, switch, on" (iOS: the view is one element with the switch's traits and value, its label the title, flipped by a double tap; Android: the `Switch` node, its `stateDescription` on or off). A checkbox is a toggle button on iOS (`UIAccessibilityTraitToggleButton`, iOS 17) and a checkbox on Android, each with its checked state. Its value is "1" or "0" on iOS, as the system's switch gives, and a double tap flips it.

## U-509 Slider and stepper

### API

```swift
/// A control that picks [value] between [min] and [max] by dragging.
pub struct Slider: Primitive {
    /// What the slider sets, read by assistive technologies but not drawn.
    pub title: string
    pub value: Binding<float>
    pub min: float = 0
    pub max: float = 1
    /// The distance between allowed values, or nil for any value.
    pub step: float? = nil

    /// Returns this slider running [action] when the user lets go of it.
    pub fn onRelease(action: fn()) -> Slider
}

/// A control that moves [value] through [range] by [step] with two buttons,
/// labelled with [title].
pub struct Stepper: Primitive {
    pub title: string
    pub value: Binding<int>
    pub range: Range = 0..=100
    pub step: int = 1
}
```

```swift
Slider("Volume", value: volume)
Slider("Font size", value: size, min: 12, max: 32, step: 1).onRelease { prefs.save() }
Stepper("Guests: {guests.value}", value: guests, range: 1..=12)
```

- The slider writes its binding continuously while dragged; `onRelease` runs once the drag ends, for work that should wait for the final value. A value outside the bounds, or between steps, is snapped by the core before it is written, and the snapped value is sent back.
- The stepper's title is drawn and usually shows the value, as above; the buttons stop at the range's ends and are disabled there.

### Platforms

| | iOS | Android |
|---|---|---|
| `slider` | `UISlider` (`minimumTrackTintColor` the tint); continuous `valueChanged` events, and the release from `UIControlEventTouchUpInside` and `TouchUpOutside` | `android.widget.SeekBar`, the range mapped onto integer steps of `max`, `progressTintList` and `thumbTintList` from the tint; `OnSeekBarChangeListener`'s `onStopTrackingTouch` for the release |
| `stepper` | `VXUIStepper`: a `UILabel` and a `UIStepper` (`minimumValue`, `maximumValue`, `stepValue`), title leading, stepper trailing | no platform stepper: a `VexContainer` holding the title and two `VexButton`s, `outlined` capsules showing remove and add icons |

Properties: `value` (float), `minValue`, `maxValue` (float), `step` (float; 0 for none) for both kinds, none affecting layout, sent whole when the control is made, but a step of 0; the slider's title as `accessibilityLabel`; the stepper's `text` and font affect layout. `valueChange` carries the value; for a slider with the phases `began`, `changed` and `ended`, the last one running `onRelease`.

### Headless

`slider (Slider) accessibilityLabel="Volume" maxValue=1 minValue=0 traits=adjustable value=0.5 on=valueChange 0,0 390x31`: a slider fills the width offered (200 with none) and is 31 tall. `stepper (Stepper) "Guests: 2" maxValue=12 minValue=1 step=1 traits=adjustable value=2 on=valueChange 0,0 390x32`: the title's width plus 102 with none, 32 tall. `tester.slide(finder, to: 0.8)`, `tester.increment(finder)` and `tester.decrement(finder)` send the events; the last two do nothing at the end of the range.

### Accessibility

A slider's value is read as a percentage of its range, a stepper's as its number. Both are adjustable: swiping up and down (iOS) or the volume keys and scroll actions (Android) move them by one step, or by a tenth of the range for a slider without steps, and announce the value. On iOS the stepper view is one adjustable element; on Android its two buttons are labelled "Decrease Guests: 2" and "Increase Guests: 2" from the title.

## U-510 Pickers

### API

```swift
/// A control that picks [selection] from [options], each shown by [label].
pub struct Picker<T: Hashable>: Primitive {
    pub title: string
    pub selection: Binding<T>
    pub options: [T]
    pub label: fn(T) -> string
}
```

```swift
enum Sort { newest, oldest, title }

Picker("Sort by", selection: sort, options: Sort.cases) { s in
    match s {
        newest => "Newest"
        oldest => "Oldest"
        title => "Title"
    }
}

Picker("Show", selection: filter, options: [Filter.all, .open, .done], label: Filter.title).style(.segmented)
Picker<string?>("Country", selection: country, options: [nil, ...countries]) { c in c ?? "None" }
```

- Generic over any `Hashable` value; `T` is inferred from the binding and options. An optional `T` gives a "none" option.
- Labels are strings because every platform widget here shows text. Icons in options are for menus (U-513).
- A selection that isn't among the options shows nothing selected, with a debug-build warning naming the picker.
- Its looks are the `Style` cases `menu` (a button showing the selection, opening a menu of the options; the default), `segmented` (the options side by side, the selected one marked, for two to five short options) and `wheel` (a spinning wheel).

### Platforms

New native kind `picker`; the backend builds the widget for the style inside it and builds it again when the style changes.

| Style | iOS | Android |
|---|---|---|
| `menu` | `UIButton` with a `UIMenu` of `UIAction`s, `showsMenuAsPrimaryAction` and `changesSelectionAsPrimaryAction`, so it shows the selected title | a `VexButton` (outlined) showing the selection and a drop-down icon, opening a `PopupMenu` with one checkable group |
| `segmented` | `UISegmentedControl`, `selectedSegmentTintColor` from the tint | a row of `VexButton`s drawn as one outlined segmented shape, the selected one tinted, one always selected |
| `wheel` | `UIPickerView` with one component | `NumberPicker` with `displayedValues` |

Properties: `text` (the title; read by assistive technologies, and drawn only by a menu picker in a form's row), `options` (new value kind `strings`, affects layout), `selectedIndex` (int, no, -1 for none), `pickerStyle` (enum, affects layout, `automatic`, a menu), font, `tint`, `enabled`. A choice sends `valueChange` with the index in `value`; the core writes `options[index]`.

### Headless

A menu picker that is a `Form` row itself also gets `showsTitle` (bool, affects layout): it draws its title on the leading edge as the row's label, the button on the trailing edge, and fills the width offered. Standing alone, or laid out with other views in a row (`Row { Text(...); Spacer(); Picker(...) }`), it draws no title, since the row already labels it.

`picker (Picker<Sort>) "Sort by" options=["Newest","Oldest","Title"] selectedIndex=0 traits=button on=valueChange 0,0 ...`. Sizes: menu, the widest label plus 40 by 36; segmented, the widest label plus 24 for each option by 32, or the width offered when wider; wheel, the width offered (320 with none) by 216. `tester.pick("Oldest", within: finder)` sends the choice (`in` is a keyword).

### Accessibility

Menu: a pop-up button labelled with the title, its value the selected option. Segmented: each segment a button, the selected one marked selected, read with its position ("Open, 2 of 3"). Wheel: adjustable, its value the option under the selection line.

## U-511 Date and time pickers

### API

```swift
/// A control that picks a moment, its date, its time, or both.
pub struct DatePicker: Primitive {
    pub title: string
    pub selection: Binding<datetime.DateTime>
    pub components: DateComponents = .date
    /// The earliest moment allowed, or nil for no limit.
    pub min: datetime.DateTime? = nil
    /// The latest moment allowed, or nil for no limit.
    pub max: datetime.DateTime? = nil
}

/// Which parts of a moment a [DatePicker] shows and sets.
pub enum DateComponents { date, time, dateAndTime }

```

```swift
DatePicker("Due", selection: due, min: datetime.now())
DatePicker("Alarm", selection: alarm, components: .time).style(.wheel)
```

- Moments are local times (`datetime.local`); a date-only picker sets local midnight of the chosen day, and a time-only picker keeps the selection's date. A calendar date type is needed to do better (Language features missing).
- Its looks are the `Style` cases `compact` (the title and the selection as a button that opens a calendar or clock; the default on both platforms), `inline` (a calendar or clock in place) and `wheel` (spinning wheels). `.style(.wheel)` on a container applies to its pickers and date pickers alike.

### Platforms

New native kind `datePicker`:

| Style | iOS | Android |
|---|---|---|
| `compact` | `UIDatePicker`, `preferredDatePickerStyle` compact | a `VexButton` showing the selection formatted by the platform's `DateFormat`, opening `DatePickerDialog` and then `TimePickerDialog` |
| `inline` | `UIDatePicker`, inline | `CalendarView` for dates, `TimePicker` in clock mode for times, stacked for both |
| `wheel` | `UIDatePicker`, wheels | `DatePicker` and `TimePicker` in spinner mode |

`datePickerMode` follows `components` on iOS (`date`, `time`, `dateAndTime`). Properties: `text` (the title), `date`, `minDate`, `maxDate` (float, seconds since 1970 in UTC, which keeps microseconds for any date an app shows; `minDate` and `maxDate` NaN for none), `dateComponents` (enum, affects layout), `datePickerStyle` (enum, affects layout, `automatic`, compact), `tint`, `enabled`. A change sends `valueChange` with the seconds in `value`; the core makes the local `DateTime`.

### Headless

`datePicker (DatePicker) "Due" date=2026-12-04T00:00:00 on=valueChange 0,0 ...`, the dates printed as local ISO text, `dateComponents` only when not `date`. Sizes: compact, the width offered (the title's width plus 128 with none) by 36; inline, the width offered (320 with none) by 330 (date), 216 (time) or 376 (date and time), headless only, since iOS measures the platform's own picker; wheel, the width offered (320 with none) by 216. `tester.pickDate(..., within: finder)` sends the change.

### Accessibility

Each platform's picker is accessible as built: buttons announcing the formatted date, adjustable wheels, calendar days as buttons. The title is the picker's label.

## U-512 Progress

### API

```swift
/// A view that shows work going on: how much of it is done when [value]
/// is given, from 0 to 1, or that it is under way when nil.
pub struct Progress: Primitive {
    /// What is in progress, read by assistive technologies but not drawn.
    pub title: string = ""
    pub value: float? = nil
}
```

```swift
Progress()                                    // a spinner
Progress("Uploading", value: upload.fraction)  // a bar
Progress(value: 0.3).style(.spinner)          // a ring filling up
```

- Its looks are the `Style` cases `spinner` and `bar`; with none set it is a spinner without a value and a bar with one.
- Values outside 0 to 1 are clamped.

### Platforms

New native kind `progress`; the backend builds the indicator for the style:

| | iOS | Android |
|---|---|---|
| spinner, no value | `UIActivityIndicatorView`, medium, animating, `color` the tint | `ProgressBar`, indeterminate |
| spinner, with value | `VXUIProgressRing`, a `CAShapeLayer` track and arc, since UIKit has no determinate spinner | a ring the backend draws, since the platform has no determinate spinner |
| bar | `UIProgressView`, `progressTintColor` the tint; indeterminate bars animate a moving segment in the same view | `ProgressBar` in `progressBarStyleHorizontal`, determinate or indeterminate |

Properties: `progress` (float, no, NaN for none), `progressStyle` (enum, affects layout, `automatic`), `text` (the title, no), `tint`.

### Headless

`progress (Progress) "Uploading" progress=0.4 traits=updatesFrequently 0,0 390x4`. A spinner is 20 by 20; a bar fills the width offered (200 with none) and is 4 tall.

### Accessibility

A progress indicator labelled with its title; its value is the percentage, or "in progress" without one. Spinners keep spinning with Reduce Motion, as on both platforms.

## U-513 Menus and links

### API

```swift
/// A button showing [title] that opens a menu of [entries].
pub struct Menu: Primitive, MenuEntry {
    pub title: string
    pub icon: IconName? = nil
    pub entries: [MenuEntry]

    /// Returns this menu's button showing only its icon.
    pub fn iconOnly(on: bool = true) -> Menu
}

/// Something a menu shows: an item, a section, or a nested [Menu].
pub sealed interface MenuEntry {}

/// A menu entry that runs [action] when chosen.
pub struct MenuItem: MenuEntry {
    pub title: string
    pub icon: IconName? = nil
    pub action: async fn() throws

    /// Returns this item with [role].
    pub fn role(role: ButtonRole) -> MenuItem
    /// Returns this item with a check mark when [on].
    pub fn checked(on: bool = true) -> MenuItem
    /// Returns this item shown dimmed and not chosen when [on].
    pub fn disabled(on: bool = true) -> MenuItem
}

/// A group of entries, set apart from the others, with an optional title.
pub struct MenuSection: MenuEntry {
    pub title: string = ""
    pub entries: [MenuEntry]
}

pub extension View {
    /// Returns this view opening a menu of [entries] when long-pressed.
    fn contextMenu(entries: [MenuEntry]) -> View
}

/// A control that opens [url] when tapped, showing [title].
pub struct Link: Primitive {
    pub title: string
    pub url: string
}

/// Opens URLs for links and link spans: the platform's opener unless a view
/// above sets another.
pub struct UrlOpener: Equatable {
    pub open: fn(string)
}

pub extension View {
    /// Returns this view opening the URLs of its links with [opener].
    fn urlOpener(opener: UrlOpener) -> View
}
```

```swift
Menu("More", icon: .more) {
    MenuItem("Rename", icon: .edit) { renaming.value = true }
    MenuItem("Pin", icon: .pin) { togglePin() }.checked(task.pinned)
    MenuSection {
        MenuItem("Delete", icon: .trash) { remove() }.role(.destructive)
    }
    Menu("Move to") {
        for p in projects { MenuItem(p.name) { move(to: p) } }
    }
}
.iconOnly()

TaskRow(task: t).contextMenu {
    MenuItem("Copy title", icon: .copy) { clipboard.copy(t.title) }
}

Link("Terms of service", url: "https://example.com/terms")
```

- Entries are their own types, not views, so a menu can hold only what a native menu shows and the compiler checks it. `Menu` is both a view and an entry, for submenus.
- Entries are built when the menu's view is, and sent with it; the action that runs is the one in the latest view.
- **Links and the opener.** `Link` and link spans call the environment's `UrlOpener`; the default sends the `openUrl` command (new `command` op) to the window, which the platform opens (iOS `UIApplication openURL:options:completionHandler:`, Android an `ACTION_VIEW` intent). Tests and apps set their own opener with `.urlOpener(...)` to keep links in the app; U-803 adds opening URLs from actions on the same command. A `Link` is drawn as a `text` button in the tint colour.

### Platforms

New native kind `menuButton`, and a `menu` property (bytes) that also goes on any kind with a context menu:

| | iOS | Android |
|---|---|---|
| `menuButton` | `UIButton` with `menu` and `showsMenuAsPrimaryAction`; a plain configuration with the title and icon | a `VexButton` opening a `PopupMenu` (icons shown with `setForceShowIcon`, API 29) |
| sections | a `UIMenu` with `UIMenuOptionsDisplayInline` and its title | a menu group, with `setGroupDividerEnabled` (API 28) |
| nested menus | a child `UIMenu` | a `SubMenu` |
| checked, destructive, disabled | `UIMenuElementStateOn`, `UIMenuElementAttributesDestructive`, `Disabled` | `setCheckable` and `setChecked`, the title in the error colour, `setEnabled(false)` |
| context menu | `UIContextMenuInteraction` on the view | a `PopupMenu` anchored to the view on long press |

The `menu` bytes encode the tree depth first after a 32-bit count of entries: for each entry its kind and flags (a byte each), the number of entries directly inside it (16 bits), then its title and icon name, each ending in a NUL (`ops.def` has the layout). A `Link` sets the `role` property to the new case `link`, which gives it the link trait. On iOS a view with a `menu` but no `menuButton` kind gets a `UIContextMenuInteraction`; the menu is limited to the kinds that take `menuSelect`: container, label, button, image, shape and `menuButton`. Choosing an entry sends `menuSelect` (new event, for `menuButton` and for every kind with a `menu`) with the entry's index in that order in `serial`; the core runs its action.

### Headless

```
menuButton (Menu) "More" icon="ellipsis" iconOnly=true menu=[Rename, Pin ✓, —, Delete !, Move to >[Inbox, Later ~]] traits=button on=menuSelect 0,0 44x44
button (Link) "Terms of service" buttonStyle=text role=link traits=link on=tap 0,0 152x36
```

Menus print their entries in order: `✓` checked, `!` destructive, `~` disabled, `—` a section break, `>[...]` a submenu. A titled section prints as `— title`. `tester.chooseMenu("Delete", within: finder)` sends the selection, and stops the test for a disabled item; `tester.openedUrls` lists what the default test opener received.

### Accessibility

A menu button is a pop-up button (iOS `UIAccessibilityTraitButton` with the menu's own announcement; Android the "double tap to open menu" hint of `PopupMenu`); entries are read by the platform's menu. A context menu is offered as an accessibility action. A link has the link trait on iOS and the role description "Link" on Android.

## Parity

Every capability the leading cross-platform framework offers for these controls, compared by what an app can do rather than by name. A look that only belongs to that framework's own design language is not a gap when the platform's own look is drawn instead. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Button

| Capability | Status | Notes |
|---|---|---|
| Text, tinted, filled, outlined and plain looks | have | `Style` |
| Icon and title, icon only, any content | have | `icon`, `iconOnly`, `Button.content` |
| Destructive and cancel roles | have | |
| Disabled, tint, corner from the theme or a clip | have | |
| Pressed, focused and disabled states | have | drawn by the platform; per-state colours are left to it |
| Long press action | missing U-547 | `UILongPressGestureRecognizer` on the button; `setOnLongClickListener` |
| Sizes: small, regular, large | missing U-546 | `UIButton.Configuration.buttonSize`; text style and padding of the Android looks |
| A floating action button | not a gap | a filled button placed in a `Stack` |
| A row of toggle buttons, one or several selected | missing U-550 | as a segmented picker that selects several; composed from tinted buttons on both platforms |

### Toggle

| Capability | Status | Notes |
|---|---|---|
| Switch and checkbox, with a title | have | `Style.switch`, `Style.checkbox` |
| On colour | have | `tint` |
| Mixed (indeterminate) checkbox | missing U-548 | the iOS checkbox is drawn by the host; an indeterminate button drawable on `CheckBox` |
| Radio buttons choosing one of several values | missing U-548 | a picker look, `Style.radio`: `RadioGroup` on Android; rows with a check mark, the platform's pattern, on iOS |
| Images and icons in the switch thumb | not a gap | the other framework's own design language |

### Slider

| Capability | Status | Notes |
|---|---|---|
| Value, bounds, steps; continuous writes | have | |
| End of drag | have | `onRelease` |
| Start of drag | missing U-549 | `touchDown`, `onStartTrackingTouch` |
| Secondary (buffered) track value | missing U-549 | `secondaryProgress` on Android; a second track layer under a clear minimum track on iOS |
| A range with two thumbs | missing U-549 | neither platform has one without AndroidX: a control of the host's own on both, drawn like the platform's slider. Each thumb is its own accessibility element with adjustable actions |
| A value bubble over the thumb while dragging | infeasible | neither platform's slider has one; the title shows the value |
| Accessibility value text | planned U-810 | |

### Stepper

| Capability | Status | Notes |
|---|---|---|
| Integer value, range, step | have | the other framework has no stepper control; its step-by-step wizard is composed from views |

### Picker

| Capability | Status | Notes |
|---|---|---|
| Menu, segmented and wheel looks | have | |
| An optional value ("none") | have | |
| Several wheels side by side | have | wheel pickers in a `Row` |
| Icons in menu and segmented options | missing U-550 | `UIAction.image`, segment images; an icon in the Android menu and segment views. Wheels stay text: `NumberPicker` shows strings only |
| Disabled options | missing U-550 | `UIAction` attributes, `setEnabled(_:forSegmentAt:)`; adapter `isEnabled` and disabled segment views on Android |
| Several selected values | missing U-550 | segmented and menu looks; a menu keeps open with checked items |
| Radio look | missing U-548 | |
| A menu filtered as the user types | missing U-558 | a field with suggestions, in input |

### Date and time picker

| Capability | Status | Notes |
|---|---|---|
| Date, time, both; compact, inline, wheel; bounds | have | |
| A range of dates | missing U-551 | each end is its own accessibility element with adjustable actions. `UICalendarView` with a selection of the host's own that keeps a start and end; a calendar grid of the host's own on Android, whose `DatePicker` selects one day |
| 24-hour clock regardless of locale | missing U-551 | the picker's `locale`; `TimePicker.setIs24HourView` |
| A duration (countdown) picker | missing U-551 | `UIDatePicker` `.countDownTimer`; two `NumberPicker`s on Android |
| Minute intervals | infeasible | Android's `TimePicker` has none, and a wheel of our own would lose the platform's look |
| Disabling single days | infeasible | neither `UIDatePicker` nor Android's `DatePicker` takes a per-day rule |

### Progress

| Capability | Status | Notes |
|---|---|---|
| Spinner and bar, determinate and indeterminate, tint | have | |
| Spinner sizes | missing U-546 | `UIActivityIndicatorView.Style.large`; the large and small `ProgressBar` styles |
| Track colour, thickness, rounded ends | not a gap | drawn by the platform |

### Menus and context menus

| Capability | Status | Notes |
|---|---|---|
| Items with icons, sections, submenus, checked, destructive, disabled | have | |
| Opening on tap or on long press | have | `Menu`, `contextMenu`; a secondary click opens the context menu on both |
| A menu button with any content as its label | missing U-547 | `Menu.content`, as `Button.content`: a button with `showsMenuAsPrimaryAction`; a `PopupMenu` anchored to the content |
| A preview above the context menu | missing U-552 | iOS `previewProvider`; Android's floating context menu has none, so it is ignored there |
| Keyboard shortcuts on items | planned | after 1.0, with pointer and keyboard input on tablets |
| A desktop menu bar | not a gap | phones and tablets only |

### Link

| Capability | Status | Notes |
|---|---|---|
| A tappable link, a link run in text, an app-wide opener | have | the other framework leaves links to a package |
| Opening in an in-app browser | planned U-803 | |

## Language features used

- Generic structs as primitives (`Picker<T: Hashable>`), with `T` inferred from arguments; optionals of hashable types as options.
- `Type.cases` for options, tear-offs for labels (`label: Filter.title`).
- A sealed interface for menu entries, with builder blocks of its structs and `for` inside them; a struct implementing both `View` and `MenuEntry`.
- `Range` for stepper bounds; `vex:datetime` moments and `fromUnixMicros` for dates.
- Closures compared by identity in `Equatable` structs (`UrlOpener`), V-198.

## Language features missing

- **A calendar date** (Next; [views and styling](views.md)): `DatePicker` with `components: .date` stores local midnight as a moment, which names another day after a time zone change.
- **Enums that can grow** (before 1.0, syntax pending; [views and styling](views.md)): `ButtonRole` and `DateComponents`, like `Style`, must be complete until it lands.
