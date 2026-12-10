# App skeleton

Status: approved (2026-12-10) by the head of development, with the four changes under Decided in review. P3.7b (U-603 tabs, U-604 sheets, U-605 alerts, confirmations and toasts, U-606 toolbars), with P3.28 (back handling, U-607), P3.29 (action sheets and full-screen covers) and P3.30 (nested navigation). Due Dec 18 (M3).

The [navigation](navigation.md) design (approved 2026-12-04) fixed the model: every presentation is a value in a store, and the platform's own dismissals write back into it. This doc turns its slices 2 to 6 into what ships for M3: the final public signatures with every Must option of the property tables, the parity rows, the native mapping per platform, the op table entries appended after ABI 3.0, the performance budgets, the accessibility each piece needs from F3's S0 subset, the real-app acceptance per platform, and the dated build plan. Where this doc and navigation.md differ, this doc wins; navigation.md's sections stay the reference for behaviour not repeated here.

It uses the merged foundations as they will stand on Dec 18: [controllers](controllers.md) (F5: ABI 3.0, positional op numbers, moved to Dec 13), [style system](style-system.md) (F4: slice 1 Dec 15 to 16; bar, sheet, dialog and toast styles are slice 2, after M3), [animation](animation.md) (F1: A1 Dec 15 to 18; its Android busy-main-thread P5 measurement is due Dec 20), [gestures](gestures.md) (F2: G0 inside M3, G1 onward in M3b) and [semantics](semantics.md) (F3: S0 by Dec 18).

## Goals

- **Native first.** Every piece uses the platform's own container where one exists: `UITabBarController`, `UINavigationBar` items, `UISheetPresentationController`, `UIAlertController`, `UIMenu`. On Android, which has none of these without AndroidX, the backend's own views follow the platform's look, with the platform `android.widget.Toolbar` and `android.app.AlertDialog` where they exist.
- **Nothing waits on M3b.** Sheet drags, drawer-style slides and toast fades are animated inside the native views, as the code field's are (P3.21), so no M3 piece needs F1 or F2 beyond G0. M3b replaces the Android curves with F1's springs without changing any public signature.
- **Must options, not a minimum.** Each piece ships the Must rows of its property table; Should rows are listed with the task that owns them.
- **No ops before ABI 3.0.** Every table entry here is appended after ABI 3.0's slice 0 (Dec 13). No piece merges before it; each merges as it finishes after it.

## What exists

`NavigationStack` (slice 1, P3.7a) is built on headless, iOS and Android: kinds `navStack` and `screen`, `title`, `titleDisplay`, `barHidden`, the status and navigation bar properties, events `pop` and `reveal`, the `skipAnimation` command, `measure_screen` and `vxui_screen_changed` (`packages/ui/lib/src/views/navigation.vx`, `packages/ui/runtime/ops.inc`, ABI 2.2). Nothing of the back target, toolbars, tabs, sheets, dialogs or toasts is built. `Button` with `ButtonRole`, `Menu` with `MenuItem` and `MenuSection`, and the `longPress` event exist and are reused.

## Public API

Names marked **new** are not in navigation.md and need approval with this doc; the rest were approved there and are repeated so the M3 surface reads in one place.

### Tabs (U-603, P3.30)

```swift
/// Top-level sections of an app, one shown at a time, switched with a tab bar.
pub struct TabView<T: Hashable>: Primitive {
    /// The value of the tab shown.
    pub selection: Binding<T>
    /// Which tabs show their titles under their icons.
    pub labels: TabLabels = .always          // new
    pub tabs: [Tab<T>]
}

/// One section of a [TabView].
pub struct Tab<T: Hashable> {
    pub title: string
    pub icon: IconName
    /// The value [TabView.selection] holds while this tab is shown.
    pub value: T
    /// The badge shown on the tab, or nil for none.
    pub badge: Badge? = nil
    /// Returns the tab's content, built when the tab is first shown.
    pub content: fn() -> View
}

/// A mark on a tab that asks for attention.
@nonExhaustive
pub enum Badge: Hashable {
    /// A number; 0 shows no badge, more than 99 shows "99+".
    count(n: int)
    /// A dot with no number.
    dot
    /// A short text such as "New".
    text(label: string)                      // new
}

/// Which tabs of a [TabView] show their titles.  // new
@nonExhaustive
pub enum TabLabels {
    /// Every tab.
    always
    /// Only the selected tab.
    selected
    /// None; titles are still each tab's accessibility label.
    never
}
```

- Each tab holds its own `NavigationStack`, its path in the app's router, so each keeps its history (P3.30). Switching tabs keeps every visited tab mounted with its stack, state and tasks; re-selecting the shown tab pops its stack to the root, then scrolls the root's top scroll view to the top.
- At most five tabs on phones; more is a debug error. A selection no tab has is a debug error and is ignored in release builds.
- The count cap and badge colours, alignment and offset are P3c.4; tab bar colours, indicator and label colours are P3d.5 (F4 slice 2).

### Toolbars and bar buttons (U-606, P3.28)

```swift
pub extension View {
    /// Returns this view adding [items] to the bar of the screen it is in, at
    /// [placement].
    fn toolbar(placement: ToolbarPlacement = .trailing, items: [ToolbarItem]) -> View
    /// Returns this view hiding the back button of the screen it is in while
    /// [hidden]; leading items then take its place.   // new
    fn backButtonHidden(hidden: bool = true) -> View
}

/// Where toolbar items go.
@nonExhaustive
pub enum ToolbarPlacement {
    /// The leading end of the top bar, after the back button.
    leading
    /// The trailing end of the top bar.
    trailing
    /// A bar at the bottom of the screen.
    bottom
}

/// Something a toolbar shows: a [Button], a [Menu], or a [Spacer] between
/// items of a bottom bar.
pub sealed interface ToolbarItem {}
```

- Items are `Button`s and `Menu`s with a title, optional icon, `role`, `.style(.filled)` for the primary action and `.disabled()`. Arbitrary views are not offered (navigation.md, Alternatives).
- A custom back button is `.backButtonHidden()` plus a leading item; the edge swipe and system back keep working unless `.onBack` intercepts them.
- Bar background and foreground colours, elevation and title style are P3d.5 (F4 slice 2), after M3.

### Back (U-607, P3.28)

```swift
pub extension View {
    /// Returns this view running [action] instead of going back, while
    /// [enabled], when the user goes back from the screen or sheet it is in.
    fn onBack(enabled: bool = true, action: async fn()) -> View
}
```

- One handler catches the back button, the iOS edge swipe, pulling a sheet down, a tap outside a sheet, Android back and predictive back, and the escape gesture. A sheet or cover that must not be dismissed by the user is `.onBack { }`; its own buttons still write nil.
- The back target rules are navigation.md's section 6, unchanged.

### Sheets and full-screen covers (U-604, P3.29)

```swift
pub extension View {
    /// Returns this view presenting a sheet with the content for [item]
    /// while it isn't nil, resting at [detents].
    fn sheet<T: Hashable>(item: Binding<T?>, detents: [SheetDetent] = [.large],
                          dragIndicator: SheetIndicator = .automatic,  // new
                          onDismiss: (fn())? = nil, content: fn(T) -> View) -> View
    /// Returns this view presenting the content for [item] over the whole
    /// screen while it isn't nil.
    fn fullScreenCover<T: Hashable>(item: Binding<T?>, onDismiss: (fn())? = nil,
                                    content: fn(T) -> View) -> View
}

/// A height a sheet can rest at.
@nonExhaustive
pub enum SheetDetent: Hashable {
    /// About half the screen.
    medium
    /// Nearly the whole screen.
    large
    /// A fixed height in points.
    height(points: float)
    /// A fraction of the screen's height.
    fraction(of: float)
}

/// Whether a sheet shows its drag indicator.   // new
@nonExhaustive
pub enum SheetIndicator {
    /// Shown when the sheet has more than one detent.
    automatic
    visible
    hidden
}
```

- The content is a screen-like root: `.navigationTitle`, `.toolbar` and a `NavigationStack` inside it work as on a screen; its safe area includes the bottom inset, and `.ignoresSafeArea` reaches past it.
- A scroll view at the top of the content drags the sheet when scrolled to its top, and expands it to the next detent when scrolled up.
- The detent binding is P3b.9 (with F1); background, shape and corner radius are P3d.5.

### Alerts, confirmation dialogs and action sheets (U-605, P3.29)

```swift
pub extension View {
    /// Returns this view showing the alert for [item] while it isn't nil.
    fn alert<T: Hashable>(item: Binding<T?>, dialog: fn(T) -> Dialog) -> View
    /// Returns this view offering the choices for [item] while it isn't nil,
    /// as an action sheet anchored to this view where the platform anchors one.
    fn confirmationDialog<T: Hashable>(item: Binding<T?>, dialog: fn(T) -> Dialog) -> View
}

/// The content of an alert or a confirmation dialog.
pub struct Dialog {
    /// The title; empty shows none, which only a confirmation dialog allows.
    pub title: string
    pub message: string = ""
    /// Whether back, or a tap outside, dismisses without a choice.   // new
    pub dismissible: bool = true
    /// The buttons, each closing the dialog and then running its action.
    pub actions: [Button]
}
```

- A button's `role(.destructive)` colours it and `role(.cancel)` places it; `.style(.filled)` marks the preferred action (bold on iOS, the positive button on Android). No new names are needed for default actions.
- A long message scrolls inside the platform's dialog on both platforms. Custom views inside an alert are not offered: neither platform's alert takes them; a sheet with a small detent is the way.

### Toasts (U-605)

```swift
pub extension View {
    /// Returns this view showing the toast for [item] while it isn't nil.
    fn toast<T: Hashable>(item: Binding<T?>, toast: fn(T) -> Toast) -> View
}

/// A short message that needs no answer, with at most one action.
pub struct Toast {
    pub message: string
    pub action: Button? = nil
    pub duration: ToastDuration = .short
    pub behavior: ToastBehavior = .floating   // new
}

/// How long a toast stays.
@nonExhaustive
pub enum ToastDuration {
    /// 4 seconds.
    short
    /// 10 seconds.
    long
    /// Until its action is chosen, it is replaced, or its item is set to nil.
    indefinite                               // new
    /// The given time, at least 2 seconds (`.custom(duration: .seconds(6))`).
    custom(duration: Duration)               // new
}

/// Where a toast sits.   // new
@nonExhaustive
pub enum ToastBehavior {
    /// A capsule inset from the edges, above bottom bars.
    floating
    /// A full-width bar on the bottom edge, above bottom bars.
    fixed
}
```

- `Duration` is `vex:datetime`'s, as in the animation API. With an action a toast stays at least 10 seconds, and while a screen reader runs until it is acted on or replaced. Swipe to dismiss is G4 (M3b); background colour and shape are P3d.5.

### Tester calls

`package:ui/testing` gains navigation.md's calls (`back`, `swipeBack`, `selectTab`, `dismissSheet`, `tapBarItem`, `barItem`, `chooseDialogButton`, `dismissDialog`, `tapToastAction`), each landing with its piece.

## Parity

Every item the leading framework offers for these pieces. **M3**: built and tested on headless, iOS and Android in the piece named; a later task where it waits on a foundation; **not offered** or **infeasible** with the reason.

### Tabs

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Items with icon and label | `Tab(title, icon:)` | `UITab` | `VexTabBar` item | M3, tabs |
| Selected index, on-select callback | `selection` binding | `didSelectTab` sends `select` | tap sends `select` | M3, tabs |
| Badge: count, dot, label | `Badge.count`, `.dot`, `.text` | `badgeValue` | badge view drawn by `VexTabBar` | M3, tabs |
| Badge count cap, colours, alignment, offset | P3c.4 | `badgeColor` | the badge view's drawable | M3c |
| Label behaviour: always, selected only, never | `labels: TabLabels` | `always`, `never` (empty title, label kept for VoiceOver); `selected` shows all titles: `UITabBar` lays out every item with its title and clearing titles moves icons and labels | all three | M3, tabs |
| Keep tab state alive | visited tabs stay mounted | child controllers kept | content views kept, unselected `GONE` | M3, tabs |
| Nested navigator per tab | a `NavigationStack` per tab (P3.30) | `UINavigationController` per tab | `VexStack` per tab | M3, tabs |
| Pop to root on re-select, scroll to top | built in | UIKit's own | backend's | M3, tabs |
| Bar colours, indicator, label colours, elevation | P3d.5 | `UITabBarAppearance` | `VexTabBar` colours | M3d (F4 slice 2) |
| Swipe between tabs, scrollable top tabs | P3d.5 (top tab bar) | – | – | M3d |
| More than five tabs | not offered on phones (both platforms' limit) | – | – | – |
| Navigation rail, sidebar on tablets | later | `UITabBarController` sidebar | – | after 1.0 |

### Toolbars

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Trailing actions | `.toolbar(.trailing)` | `rightBarButtonItems` | `Toolbar` menu items, overflow | M3, toolbar |
| Leading items, implied back button | `.toolbar(.leading)`, `.backButtonHidden()` | `leftBarButtonItems`, `leftItemsSupplementBackButton`, `hidesBackButton` | items before the title; navigation icon hidden | M3, toolbar |
| Icon or text items, roles, primary, disabled | `Button` with `role`, `.style(.filled)`, `.disabled()` | `UIBarButtonItem` styles | tinted items | M3, toolbar |
| Menus in the bar | `Menu` | `UIBarButtonItem.menu` (`UIMenu`) | sub-menu | M3, toolbar |
| Bottom bar | `.toolbar(.bottom)` with `Spacer` | `toolbarItems` | `VexBottomBar` | M3, toolbar |
| Custom title view, arbitrary views in the bar | not offered (navigation.md, Alternatives) | – | – | – |
| Bar colours, elevation, title style, centred title | P3d.5 | `UINavigationBarAppearance` | `Toolbar` colours | M3d (F4 slice 2) |

### Sheets and covers

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Modal bottom sheet | `.sheet(item:)` | `UISheetPresentationController` | `VexSheet` layer | M3, sheets |
| Detents medium, large, custom | `SheetDetent` | `detents`, custom detents | `VexSheet` rest heights | M3, sheets |
| Drag handle | `dragIndicator` | `prefersGrabberVisible` | drawn handle | M3, sheets |
| Not dismissible (barrier and drag) | `.onBack { }` | `isModalInPresentation` | scrim tap and drag refused | M3, sheets |
| Drag disabled but tap outside dismisses | infeasible on iOS: `isModalInPresentation` blocks both together; not offered on Android either, so apps behave the same | – | – | – |
| Scroll-controlled content | top scroll view drags and expands the sheet | `prefersScrollingExpandsWhenScrolledToEdge` | nested scrolling of platform `View` | M3, sheets |
| Safe area | content's own safe area, `.ignoresSafeArea` | – | – | M3, sheets |
| Background, shape, corner radius, elevation | P3d.5 | `preferredCornerRadius`, background | `VexSheet` drawable | M3d (F4 slice 2) |
| Selected detent binding, undimmed detent | P3b.9 | `selectedDetentIdentifier`, `largestUndimmedDetentIdentifier` | – | M3b |
| Full-screen dialog route | `.fullScreenCover` | `UIModalPresentationFullScreen` | full-height layer | M3, sheets |
| Custom route transitions | P3b.9 | – | – | M3b |

### Alerts, action sheets, toasts

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Alert title, message, actions | `Dialog` | `UIAlertController` alert | `android.app.AlertDialog` | M3, dialogs |
| Destructive, cancel, default actions | `role`, `.style(.filled)` | action styles, `preferredAction` | button colours and slots | M3, dialogs |
| Barrier dismissible | `Dialog.dismissible` | iOS alerts have no outside tap; applies to back and iPad popovers | back and outside tap | M3, dialogs |
| Scrollable content | long messages scroll | UIKit's | platform's | M3, dialogs |
| Custom content views, shape, inset padding, alignment | infeasible in the platform alert; a sheet instead; styles P3d.5 | – | – | – |
| Action sheet with title, message, destructive, cancel | `.confirmationDialog` | action sheet style, iPad popover | `VexSheet` rows | M3, dialogs |
| Snackbar content, action, duration | `Toast` | `VXUIToastView` | `VexToast` | M3, dialogs |
| Floating or fixed | `behavior` | both layouts | both layouts | M3, dialogs |
| Snackbar colours, shape, close icon | P3d.5 | – | – | M3d |
| Swipe to dismiss a snackbar | G4 | – | – | M3b |
| Returning a result from a dialog | the action writes to a store; P3e.6 for route results | – | – | M3e |

### Back

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Pop interception (can pop, on pop invoked) | `.onBack(enabled:)` | `backAction`, gesture off, `isModalInPresentation` | `OnBackInvokedCallback` | M3, back |
| Custom leading or back button | `.backButtonHidden()` and a leading item | `hidesBackButton` | navigation icon hidden | M3, toolbar |
| Predictive back preview | built in | – | `OnBackAnimationCallback` (API 34) | M3, back |
| iOS edge swipe back | UIKit's, written back | `interactivePopGestureRecognizer` | – | have, slice 1 |
| Escape gesture | caught by `.onBack` | `accessibilityPerformEscape` | – | M3, back |

## Native mapping

Rows that differ from navigation.md are marked; the rest restate it.

| Piece | iOS | Android (no AndroidX) |
|---|---|---|
| Tabs | `UITabBarController` with `UITab`s (iOS 18), each a `VXUIScreenController` built on first selection; `badgeValue` from the core's formatted text, `""` for a dot | `VexTabs`: content `VexContainer`s above `VexTabBar`, a row of icon-over-title buttons; **badges are a `TextView` with a rounded `GradientDrawable` in `colorError`, drawn by `VexTabBar`** (navigation.md named Material's badge, which needs a library) |
| Toolbar | `UIBarButtonItem`s; menus as `UIMenu`; prominent style on iOS 26, done style before | platform `android.widget.Toolbar` menu items; **bottom bar is `VexBottomBar`, a horizontal row of image buttons** (navigation.md named Material's bottom app bar, which needs a library) |
| Back | `backAction`, `interactivePopGestureRecognizer.enabled`, `isModalInPresentation`, `presentationControllerDidAttemptToDismiss:` | one window `OnBackInvokedDispatcher` callback, `OnBackAnimationCallback` on 34+, `onBackPressed` before 33; predictive preview animated in `VexStack` |
| Sheets | `UIModalPresentationPageSheet` with `UISheetPresentationController` detents and grabber, presented from the top-most controller | `VexSheet` in `VexRootView`: scrim, handle, content; dragged by its own touch handling with `VelocityTracker`, settled with a `ValueAnimator` and the spec's emphasized curves (Android chrome metrics) until F1's spring replaces it in P3b.9; nested scrolling through the platform `View` nested-scroll calls |
| Covers | `UIModalPresentationFullScreen` | full-height `VexSheet` layer sliding up, no handle |
| Alerts | `UIAlertController` alert style; `preferredAction` from `.style(.filled)` | `android.app.AlertDialog.Builder` with the platform theme; three buttons at most (debug error past it); window copies `FLAG_SECURE` |
| Action sheets | `UIAlertController` action sheet; iPad popover anchored to the declaring view | `VexSheet` listing actions as rows, destructive rows in `colorError`, no cancel row |
| Toasts | `VXUIToastView`, a capsule (floating) or bar (fixed) `UIVisualEffectView`, faded by UIKit | `VexToast`, capsule or bar, faded by `ViewPropertyAnimator` |

## Android chrome metrics

`VexTabBar`, `VexBottomBar`, `VexSheet` and `VexToast` follow the platform's current design spec (Material 3) for sizes, motion and elevation. The reference values below are what each piece builds to; its pull request checks them against the spec as published that day and updates this table if the spec has moved. Elevation is drawn as the spec does: a tonal surface colour for the level, and a shadow only where the spec draws one.

| View | Metric | Reference value |
|---|---|---|
| `VexTabBar` | height | 80 dp above the bottom inset |
| | icon | 24 dp |
| | active indicator | 64 × 32 dp, fully rounded (16 dp) |
| | label | 12 sp, medium weight; 4 dp below the indicator |
| | item touch target | at least 48 × 48 dp |
| | elevation | level 2 (3 dp) as surface container colour, no shadow |
| | small badge (dot) | 6 dp |
| | large badge (count, text) | 16 dp high, at least 16 dp wide, 11 sp label, 4 dp side padding, `colorError` |
| | indicator motion | grows from the centre, 300 ms, emphasized (0.2, 0, 0, 1) |
| `VexBottomBar` | height | 80 dp above the bottom inset |
| | icon buttons | 24 dp icons in 48 dp targets, 4 dp leading and trailing padding, 16 dp before a trailing primary action |
| | elevation | level 2 (3 dp) as surface container colour, no shadow |
| | hide and show | slide, 250 ms in with emphasized decelerate, 200 ms out with emphasized accelerate |
| `VexSheet` | top corners | 28 dp |
| | drag handle | 32 × 4 dp, 22 dp from the top, in a 48 dp touch target |
| | maximum width | 640 dp, centred beyond it |
| | top margin at the largest detent | 72 dp on phones |
| | elevation | level 1 (1 dp) as surface container low colour |
| | scrim | black at 32% |
| | enter | 400 ms, emphasized decelerate (0.05, 0.7, 0.1, 1.0) |
| | exit | 200 ms, emphasized accelerate (0.3, 0, 0.8, 0.15) |
| | settle after a drag | 300 ms from the release velocity, emphasized decelerate |
| `VexToast` | height | 48 dp for one line, 68 dp for two |
| | corners | 4 dp (`floating`); 0 (`fixed`) |
| | margins (`floating`) | 16 dp from the sides, 8 dp above bottom bars or the inset |
| | padding | 16 dp start, 8 dp end around the action |
| | text and action | 14 sp body text in inverse on-surface; action in inverse primary |
| | elevation | level 3 (6 dp), with shadow |
| | enter and exit | fade and scale from 0.8, 150 ms in; fade, 75 ms out |

Interpolators are the platform's `PathInterpolator` with these control points; no library is used.

**Brand mode (PF7) ready.** Each view reads every metric, colour, corner and curve above from one resolved value set that the backend fills with these spec defaults; none comes from an Android theme attribute or a resource drawable. F4's slice 2 appends the properties that set them (`BarStyle`, sheet and toast styles, P3d.5), and PF7 then gives both platforms the same values; the headless printout shows the resolved set, so a pixel diff can be checked against it. On iOS the containers are UIKit's, so brand mode there maps the same values onto `UITabBarAppearance`, `UIToolbarAppearance` and `preferredCornerRadius` (PF7, M3d).

## Op table entries

Appended after ABI 3.0 (controllers.md, slice 0, moved to Dec 13), in this order, each in the pull request of its piece. Under 3.0 numbers come from position, so these entries carry none; each pull request rebases by appending only. Nothing here changes an existing entry, so each is a minor bump of 3.x.

| Piece | Kinds | Properties | Events | Commands, environment |
|---|---|---|---|---|
| Back | – | root (id 0): `backTarget` (int), `backIntercepted` (bool); `screen`: `backButtonHidden` (bool, layout) | `back` (id 0, phases began, changed, cancelled, ended, `value` progress) | – |
| Toolbar | – | `screen`: `barItems` (bytes, layout: per item placement, kind, title, icon, role, style, enabled; menus in the menu encoding) | `barSelect` (`screen`, `serial`) | – |
| Tabs | `tabs`, `tab` | `tabs`: `selected` (int), `tabLabels` (enum); `tab`: `title`, `icon`, `badge` (string, empty for none, already formatted), `badgeDot` (bool) | `select` (`tabs`, `value` index; a re-select sends the stack's `pop`) | `skipAnimation` mask gains `tabs` |
| Sheets | `sheet` | `sheetStyle` (enum: sheet, cover), `detents` (bytes), `dragIndicator` (enum) | `dismiss` (`sheet`), `detentChanged` (`sheet`, `value` index) | `skipAnimation` mask gains `sheet` |
| Dialogs and toasts | `alert`, `toast` | `alert`: `title`, `message`, `dialogStyle` (enum: alert, confirmation), `actions` (bytes: title, role, preferred), `dismissible` (bool); `toast`: `text`, `actionTitle`, `toastBehavior` (enum) | `dialogAction` (`alert`, `serial`, -1 for none), `toastAction` (`toast`) | environment flag `screenReader`, the entry F3's S1 then exposes as `Environment.screenReader` |

- `tabs`, `tab` and `sheet` are screen-like: the backend gives their frames, reported through `vxui_screen_changed`; a `frame` record for one is a debug error.
- F1's A1 and F4's slice 1 also append after 3.0 in the same week. Each piece rebases onto whatever has merged; appends at a section's end are the only shared lines.
- The contract tests gain one stream per piece: a toolbar change and `barSelect`; a tab switch and a re-select; a sheet with detents pulled down and its `destroy`; an alert choice; a toast's action and timeout; a replay after attach without animation.

## Performance

Measured on the headless backend in release builds, core time only, in `packages/ui/bench/navigation.vx` (N1 to N10 are navigation.md's; these are added):

| # | Case | Budget |
|---|---|---|
| N11 | Toolbar items of a screen rebuilt with the same items | 0 records; `barItems` compared byte for byte before sending |
| N12 | One badge changes | 1 `set` of `badge`; 0 `body` runs in any tab's content |
| N13 | Present a sheet of 200 views | the content's mount plus at most 20 µs; nothing below re-runs `body` |
| N14 | A native sheet drag on Android | 0 calls into Vex per drag frame; one `detentChanged` or `dismiss` at the end |
| N15 | Show and time out a toast | 1 insert, 1 `destroy`; the presenter's layout untouched |
| N16 | Alert shown | 1 insert of a frameless node; no layout pass |

- Android keeps unselected tabs `GONE`, so they cost no measure or draw; a tab switch costs one layout of the selected tab.
- On device, U-310's script gains tap-to-first-frame for a tab switch and a sheet presentation: within one display frame on the simulator and on the phone. Sheet drags are checked for 0 dropped frames at 120 Hz on the phone with FrameTimeline.

## Accessibility (F3 S0)

S0 (Dec 11 to 18) gives `accessibilityLabel`, `accessibilityHint`, `accessibilityHidden`, `accessibilityHeading`, `accessibilityLiveRegion`, `announce` and the headless `semanticsTree`. Each piece uses them as follows; everything else is the platform's own behaviour.

| Piece | Needs | From |
|---|---|---|
| Tabs | selected state and badge read with the tab | iOS UIKit's; Android `VexTabBar` sets `isSelected`, `TabWidget` class name and a description "Tasks, 3 new" itself |
| Toolbar | an icon item's title as its label | S0 `accessibilityLabel` on the native item; iOS `accessibilityLabel`, Android `contentDescription` |
| Back | escape gesture | iOS `accessibilityPerformEscape` in the backend |
| Sheets, covers | content below hidden while shown; drag handle actions | S0 `accessibilityHidden`'s native path (`noHideDescendants`); handle's expand, collapse and dismiss actions set by `VexSheet` itself (custom actions are S1) |
| Sheet and dialog titles | read as headings | S0 `accessibilityHeading` |
| Toasts | announced, reachable while shown, stay while a screen reader runs | S0 `announce` (iOS) and `accessibilityLiveRegion` polite (Android); the `screenReader` flag above |

Screen-change announcements for sheets and dialogs beyond the platforms' own are S2 (M3d).

## Acceptance

Each piece is done when its real-app test passes in a fresh app made with `vex new --app`, on the iOS simulator through idb and on the phone through adb and uiautomator, with screenshots and accessibility values checked (evidence in `notes/evidence/<task>/`, untracked). Headless tests pass first.

| Piece | iOS (idb) | Android (adb, uiautomator) |
|---|---|---|
| Back (P3.28) | an edit screen with `.onBack(enabled: dirty)`: the edge swipe and back button show a confirmation; confirm pops, cancel stays; with `dirty` false the swipe pops and the path shrinks | system back and the predictive gesture (abandoned, then completed) do the same; the preview shows the screen below |
| Toolbar | leading Cancel, trailing Save (filled, disabled until valid), a More menu with a destructive Delete, a bottom bar with Previous, spacer, Next; each tap fires once; a custom back button replaces the implied one | the same items in `Toolbar`, overflow, `VexBottomBar`; labels read through `contentDescription` |
| Tabs (P3.7b, P3.30) | three tabs with a count, a dot and a text badge; push twice in tab A, switch to B and back, A still shows its second screen; re-tap A pops to root; `labels: .never` keeps VoiceOver labels | the same, with uiautomator reading selected state and badge descriptions |
| Sheets and covers (P3.29) | a sheet at medium and large with grabber, dragged between detents and pulled down (binding nil, `onDismiss` once); a sheet with its own stack; `.onBack { }` refuses the pull; a cover dismissed only from its button | the same on `VexSheet`, plus back dismissing it; a list in the sheet scrolls, then drags the sheet at its top |
| Dialogs, action sheets, toasts (P3.29) | an alert with destructive and cancel returns the chosen action; an action sheet's choice; a toast with Undo stays 10 s and runs its action; a fixed toast above a tab bar | the same; outside tap on a dismissible alert runs cancel; TalkBack hears the toast |
| P3.7b as a whole | the tasks example with tabs, stacks, a sheet with its own stack, an alert, an action sheet, a toast and a guarded edit screen, driven end to end | the same app on the phone |

## Build plan, Dec 11 to 18

One pull request per piece, in the order the back target needs (sheets dismiss through it, tabs pop through it). All five add table entries, so none starts merging before F5's slice 0 (ABI 3.0), which is built Dec 11 to 12 on three backends and merges Dec 13 at 09:00. Each piece then merges the day after it is built, once its real-app test passes on the simulator.

| PR | Piece | Tasks | Built | Merges | Android evidence |
|---|---|---|---|---|---|
| 0 | ABI 3.0 (F5 slice 0) | PF5 | Dec 11–12 | Dec 13, 09:00 | contract tests Dec 12 |
| A | Back target, `.onBack`, predictive back | U-607, P3.28 | Dec 13 | Dec 14 | Dec 13 slot |
| B | Toolbars, `.backButtonHidden` | U-606, P3.28 | Dec 14 | Dec 15 | Dec 14 slot |
| C | Tabs, per-tab stacks | U-603, P3.30 | Dec 15 | Dec 16 | Dec 15 slot |
| D | Sheets and covers | U-604, P3.29 | Dec 16 | Dec 17 | Dec 17 slot |
| E | Alerts, action sheets, toasts | U-605, P3.29 | Dec 17 | Dec 18 | Dec 18 slot |
| – | P3.7b real-app sweep on both platforms | P3.7b | Dec 18 | – | Dec 18 slot |

- One heavy build at a time on the build Mac: simulator and Android builds run one after another; Vex-side code and headless tests for the next piece are written while the current one builds.
- The phone is used in one daily slot before the 18:00 status; every Android build of the day is batched into it.
- Foundations used: F5 slice 0 (all five), F3 S0 (B, D, E: labels, hidden, headings, announcements). Not needed by any piece: F1 A1, F2 beyond G0, F4 slice 1 (custom bar, tab, sheet, dialog and toast styling is F4 slice 2, P3d.5, after M3).
- F1 A1's device work moves to Dec 19–20 so the lane carries M3 first; its **Android busy-main-thread P5 measurement on the phone has a hard date of Dec 20**.

### Risks and fallbacks

| Risk | Fallback |
|---|---|
| ABI 3.0 can't merge Dec 13 | The pieces are built as a stack on the slice 0 branch and held. Each day the stack is rebased on slice 0 and `tools/check.sh` plus `tools/ios-check.sh` run on it. From 09:00 Dec 15 the stack merges bottom-up, slice 0 first, one pull request at a time, with the checks rerun between merges |
| `VexSheet` (drag, detents, nested scrolling) takes longer than a day on Android | M3 needs R on iOS; Android rows not R by Dec 18 go to the Android pending list for M5 (Dec 30), shipping one detent and no scroll handoff first |
| The phone slot is missed | The next day's slot runs both days' builds; Android-only gaps go to M5 |
| A compiler issue with generic modifiers in builder blocks (`sheet<T>`, `Tab<T>`) | Reported to the vex-lang session the same hour, as a language gap; the piece waits rather than working around it |
| The build lane is taken by other M3 work | Order holds: A and B before anything that is not on this plan; C to E before M3b work |
| Disk space (one simulator, under 12 GB free) | Build output removed after each pull request |

## New public API

For approval with this doc, beyond navigation.md's approved list: `TabView.labels`, `TabLabels`, `Badge.text`; `View.backButtonHidden`; the `dragIndicator` parameter of `View.sheet` and `SheetIndicator`; `Dialog.dismissible`; `Toast.behavior`, `ToastBehavior`, `ToastDuration.indefinite` and `ToastDuration.custom`. All approved 2026-12-10. `ToolbarPlacement`, `SheetDetent`, `ToastDuration` and `Badge` are `@nonExhaustive`, as navigation.md decided.

## Decisions

1. **Not dismissible is `.onBack { }`**, not a sheet parameter: one way to stop every kind of leaving, as navigation.md decided, and the platform cannot separate drag from tap outside on iOS.
2. **Preferred dialog actions reuse `.style(.filled)`**, as the toolbar's primary action does, so dialogs add no role.
3. **Android sheets and bottom bars are backend views**, not Material components, which need AndroidX; navigation.md's Android badge and bottom bar rows are corrected here.
4. **Native animation in M3, F1 in M3b.** `VexSheet`, `VexToast` and the predictive preview animate in the backend now; P3b.9 moves them to F1's springs with no API change.
5. **Every piece appends after ABI 3.0** and none merges before it.
6. **Android's own views follow the platform's current design spec** for sizes, motion and elevation, and take every metric from one set of values, so brand mode can drive them (Android chrome metrics, below).

## Decided in review (2026-12-10)

1. ABI 3.0 (F5 slice 0) merges Dec 13, and the pieces merge as each finishes after it; if Dec 13 can't hold, the daily rebase and bottom-up merge from Dec 15 under Risks applies.
2. `ToastDuration` is `short`, `long`, `indefinite` and `custom(duration: Duration)`, its payload labelled as every enum payload here is; every other new name is approved.
3. The A1 moves to Dec 19–20 are accepted; A1's Android busy-main-thread P5 measurement has a hard date of Dec 20.
4. Android's own tab bar, bottom bar, sheet and toast follow the platform's current design spec with a reference value per metric, and are brand mode (PF7) ready.

## Language features used

The ones navigation.md lists, checked there at `VEX_COMMIT`; plus enum cases with values added to `@nonExhaustive` enums (`Badge.text`, `ToastDuration.custom`). No language features are missing.

## Differences from the website

For the website session, beyond navigation.md's list: its tabs, sheets, dialogs and toasts pages take the signatures above, including tab label behaviour, text badges, the drag indicator, dismissible dialogs, fixed toasts and custom toast durations.
