# Debug banner and the template's home screen

Status: approved (2026-12-03). U-1014, U-530, U-531, U-312. The public names below need approval.

Two pieces of work that share their new primitives: a banner that debug builds show over every app, giving live numbers from the framework's own frame loop instead of a plain "debug" mark, and the counter screen that a new app starts with. Frames and their stages are the [render pipeline](render-pipeline.md)'s; the overlay's place in the window follows the [layout model](layout.md); colours resolve as in the [iOS layer](ios.md).

## What it looks like

A small rounded pill in the top trailing corner of the safe area, 10 points below its top and 20 in from its trailing edge, over everything the app shows:

```text
● DEBUG  0.8ms · 60fps
```

Tapping it opens a panel in the same place:

```text
● DEBUG          ui 0.1.0
frame     0.8 ms
renders   2 /s
layout    0.1 ms
memory    12 MB
                     hide
```

Tapping the panel closes it again. Tapping `hide` removes the banner until the process ends.

- **Header.** `ui` and the framework's [version] constant, and nothing else. The mockup asked for the Vex version, which no API gives yet; vex-lang is adding `runtime.version` (see Language features missing), and the header shows it once it lands.
- **Reload row.** Left out until hot reload exists (U-1005, V-500). It is then added with the reload's real state (`ready`, `reloading`, `failed`), never shown as a placeholder. Its texts are in [hot reload](hot-reload.md) (U-1020).
- **Look.** Text in the system monospaced font at 10 points: `DEBUG` medium in near-white (`#F8FAFC`), the numbers regular in slate (`#94A3B8`), on dark slate (`#0F172A`) at 92% opacity, so it reads the same over light and dark screens. A 6-point green dot (`#34D399`) leads it.
- **Hiding.** The design asked for a long press. The event system has a `longPress` event kind but no public modifier yet; adding one is gesture API that belongs to U-902. **Proposal:** the panel's `hide` button, a tap, until U-902 adds `onLongPress`, after which a long press on the pill hides it too.

## Turning it on and off

```swift
fn main() {
    app(App(), config: AppConfig(debugBanner: false))
}
```

**Proposal:** a new field on [AppConfig]:

```swift
/// Whether debug builds show the banner with live frame statistics over
/// the app. Release builds never show it, whatever this says.
pub debugBanner: bool = true
```

- On by default in debug builds, off and absent in release builds. Everything the banner does sits behind `if os.isDebug { ... }`, which is a constant, so a release build compiles none of it: no views, no timing calls, no stored samples ([vex-lang SYNTAX](https://github.com/vex-language/vex-lang/blob/main/docs/SYNTAX.md), `os.isDebug`).
- `ViewTester` turns it off: tests compare printed trees, and a banner in every tree would change them all. **Proposal:** `ViewTester` takes the configuration too, `ViewTester(root, config: AppConfig(debugBanner: false))` being the default, so the banner's own tests turn it on and other tests can pass an `onError`:

  ```swift
  pub struct ViewTester {
      pub let root: View
      /// The configuration [root] runs with; the debug banner is off unless
      /// it turns it on.
      pub let config: AppConfig = AppConfig(debugBanner: false)
      pub let backend: HeadlessBackend = HeadlessBackend()
      ...
  }
  ```

Alternatives for the name: `showDebugBanner` (reads as an action), `debugStats` (says what it holds but not that it is shown), `debugOverlay` (the overlay is how, not what).

## Where it lives

- **Views.** `packages/ui/lib/src/debug/`: the banner is ordinary Vex views (a `Stack`, `Row`, `Column`, `Text`, `Button`, padding, background and the new corner radius), so it runs on the headless backend and its tests read its printed tree. Nothing in it is public.
- **Mounting.** When the banner is on, the root that `app` mounts is an internal composed view whose body is

  ```swift
  Stack {
      root
      DebugBanner().paddingEdges(top: 10, trailing: 20).fill(alignment: .topTrailing)
  }
  ```

  The window already offers its child exactly the safe area and centres it, and a stack offers each child its own offer, so the app's root is measured and placed exactly as without the banner. The banner comes last, so its native view is inserted after the app's and drawn over it. `Stack`, padding and `fill` have no native views, so the only native view the banner adds is the pill's (a container with a label inside): touches anywhere else reach the app. Paths in runtime error notes skip the wrapper, so "while building" still starts at the app's root.
- **`app`.** `app()` stays in `src/core`, which imports `src/debug` for the wrapper; modules of one package may import each other, as `core` and `reactive` already do.

## Where the numbers come from

All from the renderer's own frame (`Renderer.frame()` and the first frame in `mount`), timed with `time.nanos()` in debug builds only:

| Stage | Code it covers |
|---|---|
| build | `rebuildDirty`: the dirty elements' `body` runs and child matching |
| diff | `record`: patch records for the queued element changes |
| layout | `engine.layout()` and the `frame` records it appends |
| commit | `vxui_commit` (the backend applying the buffer) and `vxui_ids_commit` |

Effects that run after the commit are app code and not part of the frame.

| Shown | Meaning |
|---|---|
| `frame` (pill and panel) | build + diff + layout + commit, a moving average over app frames (each new frame weighs 0.2) |
| `fps` (pill) | app frames run in the last second. Frames run only when something changed, not at the display's rate, so a still app reads `idle`, never a made-up 60 |
| `renders` | `body` runs in the last second |
| `layout` | the layout stage alone, averaged as `frame` is |
| `memory` | `runtime.stats().heapBytes`: what the main isolate's Vex heap holds from the system. Native views and UIKit's memory aren't in it; a process figure needs a platform call and is left to U-1010 |

The samples live in an internal `FrameStats` record per frame (rebuilt elements, records, buffer bytes and the four stage times), which the render pipeline already names for DevTools. **Proposal:** it stays internal now and becomes public, as `lastFrame()`, with U-1008 and U-1010, so its shape is approved once, with its real users.

Display formats, each a pure function with its own tests:

| Value | Format |
|---|---|
| times | one decimal under 10 ms (`0.8ms`, `9.4ms`), whole above (`16ms`); `<0.1ms` under 0.05 ms |
| rates | whole numbers (`60fps`, `2 /s`); `idle` when no app frame ran in the last second |
| memory | one decimal under 10 MB (`8.4 MB`), whole above (`12 MB`), 1 MB being 1,048,576 bytes |

## The banner's own frames, and an idle app

The banner must not show up in its own numbers, nor wake an idle app.

- **Its frames don't count.** The banner's root element is marked. A frame whose dirty elements are all inside the banner (a refresh, opening, closing) is a banner frame: it adds no sample, doesn't count towards `fps` or `renders`, and its time isn't averaged in. A frame with any app element dirty is an app frame, timed whole; the banner's share in it is the patch of one label.
- **Refreshes follow app frames.** No timer runs on its own. After each app frame the renderer calls the banner's internal hook, and the banner arms one refresh, unless one is armed already: a task on its element that sleeps until 500 ms after the last refresh, then writes its state. So while the app animates or scrolls, the banner updates twice a second; it never runs per frame.
- **Writes only when something changed.** A refresh compares the formatted strings with those shown and writes nothing when they are equal, so a refresh that changes nothing runs no frame (core has no equality cutoff of its own).
- **Idle stays idle.** When app frames stop, one last refresh fires 1 second after the last app frame, when that frame leaves the one-second window, to show `idle`; nothing arms another. From then on the banner holds no timer and no task, `vex_poll` reports nothing to wait for, and the host's run loop sleeps as it does without the banner ([iOS layer](ios.md), The run loop).
- **Memory** is read only at those refreshes and when the panel opens, so it costs one `runtime.stats()` per refresh.
- **Hidden** removes the banner's views and its hook, so nothing is timed for it and nothing is armed. Timing of app frames continues, as it is a few clock reads per frame.

## New primitives

Both pieces need the same two, which are small slices of Phase 5 tasks and follow "Done for a view or modifier" on headless and iOS now; their Android part is done with the Android backend (U-402).

### Corner radius (U-530, part of U-505)

```swift
pub extension View {
    /// Returns this view with its corners rounded to [radius] points,
    /// clipping its background and content to the rounded shape.
    fn cornerRadius(radius: float) -> View
}
```

- A paint modifier, like `background`: it folds into the native view below it and is promoted to a container by the same rules ([render pipeline](render-pipeline.md), Modifier wrappers). `Text("a").background(.red).cornerRadius(6)` rounds the label itself; `Column { ... }.background(.surface).cornerRadius(12)` rounds the background's container.
- A new property in `ops.def`, `cornerRadius`: `float`, for `container`, `label`, `button`, `image`, `textField` and `scroll`, not affecting layout, default 0. ABI 1.3.
- iOS: `layer.cornerRadius` with `cornerCurve` continuous, and `clipsToBounds` while the radius is above 0. Headless prints `cornerRadius 28`.
- A radius above half the shorter side is clamped there by the backend, so `cornerRadius(28)` on a 56-point square is a circle.

### Font weight and design (U-531, part of U-501)

```swift
pub struct Font: Hashable {
    pub size: float = 16
    /// How thick the strokes are.
    pub weight: FontWeight = .regular
    /// The family of the system font: standard, serif, rounded, or
    /// monospaced, with every character the same width.
    pub design: FontDesign = .standard
}

/// How thick a font's strokes are, from the thinnest to the heaviest.
pub enum FontWeight { ultraLight, thin, light, regular, medium, semibold, bold, heavy, black }

/// The family of the system font a [Font] uses.
pub enum FontDesign { standard, serif, rounded, monospaced }
```

- The complete sets now, since adding a case later breaks exhaustive matches in apps: the nine weights of the system font and its four designs.
- Two properties in `ops.def`, both affecting layout, for `label`, `button` and `textField`: `fontWeight` (`int`, 100 to 900 in steps of 100 from `ultraLight` to `black`, default 400) and `fontDesign` (`int`: standard 0, serif 1, rounded 2, monospaced 3, default 0). Both are `int` so measuring controls needs no new [PlatformValue] case.
- Measuring: `vxui_text_request` already carries `weight`; `design` takes a `uint8_t` in the padding after `line_limit`, so no existing field moves and the struct keeps its size. ABI 1.3 with the corner radius.
- iOS: `systemFontOfSize:weight:` for the nine weights, with the system font's descriptor changed to `UIFontDescriptorSystemDesignSerif`, `Rounded` or `Monospaced` for the designs. Android (U-402) maps the weights to 100 to 900 and each design to the closest family it has (`serif`, `sans-serif` for rounded where no rounded face is installed, `monospace`), so a design can look different there. Headless metrics don't change with either, so frames in snapshots stay whole numbers.
- Italic, custom families and text styles stay with U-501.

Nothing else is new. Background colours with alpha use `Color(red:green:blue:alpha:)`, which exists, so the banner needs no opacity modifier.

## The template's home screen (U-312)

```text
┌───────────────────────────┐
│          {{Name}}         │  title, 17 pt semibold, 44 high, hairline below
├───────────────────────────┤
│                           │
│    You have tapped the    │  secondary colour
│  button this many times:  │
│             0             │  48 pt bold
│                           │
│                     ( + ) │  56-point circle, accent colour, 16 from the edges
└───────────────────────────┘
```

Built only from today's views and the two primitives above, written without the package prefix (on top of feature/unprefixed-imports):

```swift
/// The first screen: a count and a button that adds one to it.
pub struct Home: View {
    /// The number of taps so far.
    count = State(0)

    fn body() -> View => Column {
        TitleBar(title: "{{Name}}")
        Stack(alignment: .bottomTrailing) {
            Column(spacing: 8) {
                Text("You have tapped the").foregroundColor(.secondary)
                Text("button this many times:").foregroundColor(.secondary)
                Text("{count.value}").font(Font(size: 48, weight: .bold))
            }
            .fill()
            Button("+") { count.value += 1 }
                .font(Font(size: 28, weight: .medium))
                .foregroundColor(.white)
                .background(.accent)
                .cornerRadius(28)
                .fill()
                .frame(width: 56, height: 56)
                .padding(16)
        }
        .flex()
    }
}

/// A bar at the top of a screen showing its [title], centred.
struct TitleBar: View {
    /// The text shown.
    title: string

    fn body() -> View => Column {
        Text(title).font(Font(size: 17, weight: .semibold)).frame(height: 44).fill(axes: .horizontal)
        Spacer().frame(height: 0.5).fill(axes: .horizontal).background(.separator)
    }
}
```

- **Title bar.** A composed view in the template, not framework API: the native navigation bar comes with navigation (U-602). It sits on the window's system background, as an iOS bar does at the top of its content, so it looks right in light and dark.
- **Title.** The app's display name, `{{Name}}`, alone, as in Info.plist's `CFBundleDisplayName` and under the app's icon.
- **Centred message.** Wrapped text is aligned to the leading edge until text alignment arrives (U-502), so the two lines are two texts in a centred column. Alternative: add `Text.alignment` now as a third primitive; not proposed, to keep this minimal.
- **The button.** Background and corner radius fold into the native button, which `fill` and `frame` make exactly 56 points square, so the whole circle takes the tap and VoiceOver reads it as a button. The accent colour is the asset catalogue's `AccentColor` (empty, so the system blue), resolved by the platform in light and dark; white on it reads in both.
- **Files.** `lib/screens/home.vx.tmpl` (the screen and `TitleBar`), `lib/app.vx.tmpl` (unchanged but for the prefix), `test/main_test.vx.tmpl` and `integration_test/app_test.vx.tmpl` (the count starts at `0`; tapping `+` shows `1`, then `2`). The native files, icons and `package.toml.tmpl` are untouched.

## Tests

On the headless backend, in `test/src/debug/` and `test/testing/`:

- the banner's pill is in the printed tree with `ViewTester(root, config: AppConfig(debugBanner: true))`, absent with the default and with `debugBanner: false`, and the app's own views keep their frames either way;
- tapping the pill opens the panel, tapping the panel closes it, `hide` removes it and it stays gone across frames;
- formatting of times, rates and memory at the boundaries above;
- banner frames add no samples: tapping it leaves `fps` and `renders` unchanged;
- idle, with the banner on: after `settle()`, advancing the test clock by 10 seconds runs no frame (`backend.frames` and `backend.requests` unchanged), leaves no task pending and no timer for `vex_poll` to wait on (the host would make zero `vex_poll` calls), and the frames the banner ran while settling added no sample;
- an app frame arms exactly one refresh, and a burst of app frames refreshes at most twice a second of test clock;
- `cornerRadius`, `weight` and `design` print and diff like other properties, fold and promote as `background` does, and change measurement requests as expected;
- the template's tests through `tools/template-check.sh`.

Then one screenshot of the template app on the simulator, with the banner closed.

## Language features used

- `os.isDebug` as a constant that removes the code behind it from release builds.
- `time.nanos()` for stage times, `time.sleep` in a task for refreshes, and the test clock (V-516) for the idle tests.
- `runtime.stats()` from `vex:runtime` for `heapBytes`.
- Structs with defaults, enums, extension methods on `View`, builder blocks.

## Language features missing

- **The Vex version at run time.** No constant gives the version of the toolchain a program was built with, so the header shows only the framework's version. `runtime.version` is approved in vex-lang and coming; the header adds it then.
