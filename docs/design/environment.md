# Environment

Status: proposed (2026-12-03). U-208. The public names below need approval.

Values that a view reads from the views around it rather than from its own fields: the window's colour scheme, locale, layout direction, text scale, safe area and app phase, which the platform reports, and the font and foreground colour that a modifier sets for a subtree. Elements and `body` are defined in the [view model](view-model.md); reads follow the [state model](state-core.md).

## Reading a value

```swift
struct Greeting: View {
    fn body() -> View {
        let env = Environment.current()
        return Text(if env.colorScheme == .dark { "Good evening" } else { "Good morning" })
    }
}
```

`Environment.current()` returns the environment of the view whose `body` is running. Each of its getters is a read of one value, so the view becomes a reader of that value only: a change to the colour scheme rebuilds `Greeting`, a change to the text scale doesn't.

| Getter | Type | Comes from |
|---|---|---|
| `colorScheme` | `ColorScheme` (`light`, `dark`) | the platform |
| `locale` | `string`, a BCP 47 tag such as `"en-GB"` | the platform |
| `layoutDirection` | `LayoutDirection` | the platform, or `.layoutDirection(...)` |
| `textScale` | `float`, 1 at the platform's default size | the platform |
| `safeArea` | `EdgeInsets`, leading and trailing already resolved | the platform |
| `phase` | `AppPhase` (`active`, `inactive`, `background`), as `.onPhaseChange` sees it (U-209) | the platform |
| `font` | `Font` | `.font(...)` |
| `foregroundColor` | `Color?`, nil for the platform's text colour | `.foregroundColor(...)` |
| `value(key)` | the key's type | `.environment(key, value:)` |

- `Environment.current()` resolves through the current reader, the view whose `body` is running. Called where there is none, such as in an action, a task or an effect, it gives the window's values with no overrides, not those of the view's subtree, and makes nothing a reader. A handler that needs a value reads it in `body` and captures it:

  ```swift
  fn body() -> View {
      let theme = Environment.current().value(themeKey)
      return Button("Share") { share(with: theme) }    // not Environment.current() in here
  }
  ```
- A primitive reads the environment too: `Text`, `Button` and `TextField` read the font and foreground colour, so a change to them updates exactly the native views that show them, and a primitive that reads a binding is a reader of its own (see below).

## Setting a value for a subtree

```swift
Column {
    Text("Title")
    Text("Subtitle").foregroundColor(.secondary)
}
.font(Font(size: 20))
```

A modifier sets a value for the view it wraps and everything below it; the nearest one wins. Built-in values with a modifier:

| Modifier | Sets |
|---|---|
| `.font(font: Font)` | `font` |
| `.foregroundColor(color: Color)` | `foregroundColor` |
| `.layoutDirection(direction: LayoutDirection)` | `layoutDirection`, and lays the subtree out in that direction |
| `.environment<T: Equatable>(key: EnvironmentKey<T>, value: T)` | the value of an app's own key |

The colour scheme, locale, text scale, safe area and phase are the platform's and have no modifier: semantic colours resolve in the platform, which can't be told to draw one subtree dark. A modifier for one of them is added when the platform layers can honour it.

## Keys for apps

```swift
struct Theme: Equatable {
    accent: Color
    corner: float
}

let themeKey = EnvironmentKey(Theme(accent: .accent, corner: 8))

struct Card: View {
    fn body() -> View {
        let theme = Environment.current().value(themeKey)
        return Text("Hi").background(theme.accent)
    }
}

fn body() -> View => Card().environment(themeKey, value: Theme(accent: .success, corner: 12))
```

- `EnvironmentKey<T: Equatable>` holds the value used where no view above sets one, as its first field, `defaultValue`.
- A key is identified by the instance, not its type or value, so each key is declared once, as a top-level `let`. A key made inside `body` is a new key on every run, and reading it always gives its default.
- `T` is `Equatable` so a value reported or set again unchanged marks no readers; a closure is kept in a struct that compares as the app wants.

## How it works

- Each element points to an *environment scope*. A scope is a chain: the window's scope at the top, which holds the platform's values, and one scope for each environment modifier, holding its one value. An element takes its parent's scope when it is mounted, and an environment modifier's element puts a new one in front of it. Adding or removing a modifier changes the type of the view in that place, which remounts the subtree, so an element's chain never changes while it is mounted.
- Each value in a scope keeps its readers, the way a state's storage does. A read walks the chain to the nearest scope holding the key and records the current element there; a key no scope holds gives its default and records nothing, since that can't change without a remount.
- When the platform reports a change, the readers of the values that changed are marked dirty, and only they rebuild. When a modifier's value changes, its view was rebuilt by its parent, and so is everything below it, readers included: unchanged views aren't skipped below a modifier whose value changed.
- A primitive that reads, such as a text's font or a text field's binding, is its own reader. When one of its values changes it is updated alone: its native view is compared with its view again, with no `body` run above it.

This replaces the inherited-style wrapper that `.font` and `.foregroundColor` used until now, and resolves the [known limit](events.md) of a text field with no composed view above it.

## Platform values

The backend reports the whole `vxui_environment` and the locale in `vxui_attach` and `vxui_environment_changed` ([platform contract](platform-contract.md)). The core compares each value with the window scope's and marks the readers of the ones that changed. The phase goes through the one entry point for phase changes, which also calls the `.onPhaseChange` handlers, so they and the readers of `phase` always see the same value. Changes are applied from the backend's call, never during a `body`. The window's size, display scale, direction and safe area also go to layout: the window proposes its content the safe region, and the window direction is where right-to-left starts ([layout](layout.md), sections 4 and 5). Safe-area edges arrive physical and become leading and trailing with the direction.

The keyboard overlap, contrast and accessibility flags are in the record, and the iOS host reports them (U-306), but the core doesn't read them yet; their getters are added with the work that uses them, such as U-518 for the keyboard. The text scale is reported but not yet applied to fonts (U-501).

## Headless

`HeadlessBackend` has a field for each value it reports: `width`, `height`, `scale`, the four `safe` insets, `direction`, `colorScheme`, `textScale`, `phase` and `locale`. They are sent in `attach()`; `reportEnvironment()` sends them again, as a platform does when one changes, and `setPhase(_:)` (U-209) sets the phase and sends them:

```swift
let h = HeadlessBackend()
h.attach()
h.colorScheme = .dark
h.reportEnvironment()
h.pump()
```

## Parity

Every capability the leading cross-platform framework offers for the app object and the values it publishes to views, compared by what an app can do rather than by name. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### App

| Capability | Status | Notes |
|---|---|---|
| A root view, an error handler, the debug banner | have | `app`, `AppConfig` |
| A theme, light and dark | have | `.theme`, dynamic colours |
| Forcing light or dark | missing U-544 | |
| Title and colour in the app switcher | missing U-819 | the display name on iOS; `setTaskDescription` |
| Status bar style per screen, Android navigation bar icon style, hiding the status bar | planned P3.16 ([proposal](#system-bar-style-p316-part-of-u-817)), U-817 | `preferredStatusBarStyle`, `prefersStatusBarHidden`; `WindowInsetsController` appearance and `hide`. The innermost presented screen wins; two screens at the same level asking for different values stop debug builds |
| Locking the orientation | missing U-817 | `supportedInterfaceOrientations` with `setNeedsUpdateOfSupportedInterfaceOrientations`; `setRequestedOrientation`. Resolved like the status bar: the innermost presented screen wins, a conflict at one level stops debug builds |
| Translations and locale lists | planned U-807 | |
| Routes and navigation | planned U-602, U-608 | |
| Restoring state after the system ends the app | planned U-609 | |
| Performance and semantics overlays | planned | Phase 10, U-811 |

### Environment

| Capability | Status | Notes |
|---|---|---|
| Colour scheme, locale, layout direction, text scale, display scale | have | |
| Safe area insets, keyboard overlap, platform, app phase | have | |
| Theme, tint, enabled, font, foreground colour | have | |
| App-defined values | have | `EnvironmentKey` |
| The window size | missing U-818 | the root's size, without a `SizeReader` |
| Screen reader running | missing U-818 | `UIAccessibility.isVoiceOverRunning`; `AccessibilityManager.isTouchExplorationEnabled` |
| Bold text | missing U-818 | `isBoldTextEnabled`; `Configuration.fontWeightAdjustment` (API 31), regular weight before |
| Inverted colours | missing U-818 | `isInvertColorsEnabled`; the secure setting `accessibility_display_inversion_enabled` |
| Reduce transparency, high contrast flags | missing U-818 | `isReduceTransparencyEnabled`, `isDarkerSystemColorsEnabled`; Android reports false for transparency |
| Reduce motion | planned U-909 | |
| 24-hour time | missing U-818 | the locale's time format; `DateFormat.is24HourFormat` |
| System gesture insets | missing U-818 | `getSystemGestureInsets`; zero on iOS |
| Fold and hinge positions | deferred: check | the device side is an OEM system library that AndroidX only wraps; needs a spike to see whether the host can read it directly |

## System bar style (P3.16, part of U-817)

Status: proposed. The public names below need approval from the vex-lang session.

### API

```swift
/// The colour of the content a system bar draws.
pub enum BarStyle {
    /// Follows the colour scheme: light content in dark mode, dark in light.
    automatic
    /// Light content, for dark backgrounds.
    light
    /// Dark content, for light backgrounds.
    dark
}

extension View {
    /// Returns this screen with the status bar drawn in [style], hidden when
    /// [hidden] is true, the change animated by [animation] when the screen
    /// becomes the visible one.
    fn statusBar(style: BarStyle = .automatic, hidden: bool = false,
                 animation: BarAnimation = .fade) -> View
    /// Returns this screen with the system navigation bar's icons drawn in [style].
    fn systemNavigationBar(style: BarStyle) -> View
}

/// How a system bar changes when the visible screen changes.
pub enum BarAnimation { none, fade, slide }
```

```toml
[app]
status-bar-style = "auto"        # auto, light or dark; the default of every screen
navigation-bar-style = "auto"
```

- **Per screen.** The modifiers go on the root view of a `NavigationStack` screen or of a sheet, and set that screen's values; on any other view they are a debug error naming the view. A screen that sets nothing takes the app default from `[app]`, and an app that sets nothing there is `automatic`.
- **The innermost visible screen wins.** The visible screen is the top of the innermost stack of the topmost presented sheet or cover, else of the window's stack. A tab's value counts while it is selected. Two modifiers on one screen are a debug error; release builds take the last. Changes made while the screen is visible apply at once.
- **`hidden`** hides the bar and gives its height back to the screen's safe area; `slide` moves it off the edge, `fade` fades it, `none` cuts. iOS ignores `slide` on devices with a notch or island, where the bar is not hidden at all, and uses `fade`.
- **iOS.** Each screen's view controller overrides `preferredStatusBarStyle`, `prefersStatusBarHidden` and `preferredStatusBarUpdateAnimation`; the navigation controller and the sheet's presented controller return the visible screen from `childForStatusBarStyle` and `childForStatusBarHidden`, and a screen's change calls `setNeedsStatusBarAppearanceUpdate` inside an animation block. The host's Info.plist sets `UIViewControllerBasedStatusBarAppearance` to true. `automatic` is `.default`, `light` is `.lightContent` and `dark` is `.darkContent`. The navigation bar style has no iOS counterpart (the home indicator has no style) and is ignored there.
- **Android.** `Window.getInsetsController().setSystemBarsAppearance(flags, mask)` with `APPEARANCE_LIGHT_STATUS_BARS` and `APPEARANCE_LIGHT_NAVIGATION_BARS` from API 30; API 29 sets `View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR` and `SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR` on the decor view's `systemUiVisibility` instead. `WindowInsetsControllerCompat` is not used. A dark-content bar is "light" in the platform's flag, so the mapping is inverted and tested on the host. Hiding uses `WindowInsetsController.hide(statusBars())` from API 30, `SYSTEM_UI_FLAG_FULLSCREEN` before; Android has no animation setting for it, so `BarAnimation` is the platform's own and the parameter is ignored. The bars are transparent over the app's edge-to-edge window, so the style is the icon colour only, never a background.
- **Cost.** One property change on the screen record per screen change; no layout, no per-frame work. Resolved when the visible screen changes and on a colour-scheme change, never during a `body`.
- **Properties.** `statusBarStyle` (enum), `statusBarHidden` (bool, layout, because the safe area changes) and `statusBarAnimation` (enum) on `screen` and `sheet`; `navBarStyle` (enum) likewise. ABI minor bump.
- **Headless.** Printed on the screen: `screen "Detail" statusBarStyle=light statusBarHidden=true`. `ViewTester` reads the resolved values with `tester.statusBar`, so tests check the innermost-wins rule.

### Acceptance test

A `tools/e2e` test app with two screens: a root with a dark background and `statusBar(style: .light)`, pushes a second with a white background and `.dark`, then presents a sheet with `statusBar(hidden: true)`. On iOS (simulator) and Android (the phone), `tools/e2e.sh` takes a screenshot of each state and checks pixels in the status bar's clock or icon area: light pixels on the dark screen, dark on the white one, and a strip of the screen's own background where the hidden bar was. The app default is checked by a fourth screen that sets nothing under `status-bar-style = "dark"`.

### Parity

| Capability | Status | Notes |
|---|---|---|
| Light or dark icons | planned P3.16 | `BarStyle`; iOS `preferredStatusBarStyle`; Android appearance flags |
| Status bar background colour | infeasible | iOS has none; on Android 15 and later the bar is always transparent and the window draws behind it, so the screen's own background shows |
| Navigation bar icon style | planned P3.16 | Android only; the iOS home indicator has no style |
| Navigation bar colour and divider colour | infeasible | `setNavigationBarColor` is ignored once the window is edge-to-edge (API 35), and iOS has no bar; the screen draws behind it |
| Navigation bar contrast enforcement | infeasible | the platform's scrim setting, API 29 and later, can't be set without a theme attribute; the apps' templates turn it off, so the bar is never scrimmed |
| Status bar contrast enforcement | infeasible | same reason; no effect on iOS |
| Hiding the status bar | planned P3.16 | `hidden`; iOS `prefersStatusBarHidden`; Android `hide(statusBars())` |
| Animated change | planned P3.16 | `BarAnimation`; iOS honours it, Android's is the platform's |
| Full-screen modes (edge to edge, immersive, sticky immersive, lean back) | planned | edge to edge is the default already; hiding both bars is a later `systemBars(hidden:)` with U-817 |
| Style set for a subtree or screen, innermost wins | planned P3.16 | resolved by the core from the visible screen, not by layer ancestry; a style set on a view that is not a screen is a debug error |
| Several overlays at the same level | planned P3.16 | a debug error, not an order of painting |
| App default | planned P3.16 | `[app] status-bar-style`, `navigation-bar-style` |

## Alternatives

| Option | Why not chosen |
|---|---|
| A field wrapper (`scheme = EnvironmentValue(\.colorScheme)`) read like `State` | Needs key paths, which Vex doesn't have, and a second kind of field that `fields()` must list. A call in `body` is as short. |
| One getter that reads the whole environment | Every reader would rebuild on every change, such as each keyboard frame. |
| Keys as types with a static default | Vex has no static requirements on interface values, and generic structs can't have static variables. |
| An inherited-style wrapper looked up through the ancestors | What U-215 used until now: every leaf walked to the root, and a platform value had no wrapper to come from. |

## Language features used

- Generic structs with constrained type parameters (`EnvironmentKey<T: Equatable>`), generic methods on a struct (`value<T>`), and generic methods in interface extensions (`.environment<T>`, V-196).
- `as?` against an instance of a generic struct, to get a typed value back from the scope.
- Top-level `let` for keys, set up on first use, one per isolate.
