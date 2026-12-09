# Debug badge and the template's home screen

Status: approved (2026-12-03); the badge replaces the stats pill by the owner's decision of 2026-12-04. U-1014, U-530, U-531, U-312.

Two pieces of work that shared their new primitives: a badge that debug builds show over every app, and the counter screen that a new app starts with. The badge's place in the window follows the [layout model](layout.md); its drawing is the [iOS layer](ios.md)'s.

## The owner's decision (2026-12-04)

The first version was a pill in the top trailing corner of the safe area with live frame statistics, opening to a panel with renders, layout time and memory. On a phone the open panel spread across the top of the screen, covered the app's title bar and its rows didn't line up. The owner chose a plain corner badge instead: it says only that the build is a debug build, takes no space in the app's layout, and never blocks a control. The pill, its panel, their refresh timer and their display formats are gone.

## What it looks like

A diagonal ribbon across the top trailing corner of the window, reading `DEBUG`:

- **Band.** 18 points tall at 45°, its centre line passing 25 points in from the top edge and 25 from the trailing edge, clipped to a 65-point square in the corner, so it shows as a band cut off by both edges.
- **Text.** `DEBUG` in the system font at 9 points, bold, white, with 0.9 points of letter spacing, centred on the band.
- **Colour.** Vex red, `#EF4444` at 85% opacity, so it stands out from any app. Vex blue, `#2563EB`, is the alternative if the owner prefers it; the colour is one line in the iOS layer.
- **Place.** The window's corner, not the safe area's: on a phone with a notch or island it lies over the corner of the status bar, where nothing of the app is. In right-to-left layouts it is in the top left corner, mirrored.
- **Touches.** None: it ignores them, so a control under it still gets its taps.

## Turning it on and off

```swift
fn main() {
    app(App(), config: AppConfig(debugBanner: false))
}
```

The field on [AppConfig] stays as it was; only its doc changes:

```swift
/// Whether debug builds show a badge reading `DEBUG` across the top
/// trailing corner of the window. Release builds never show it, whatever
/// this says.
pub debugBanner: bool = true
```

- On by default in debug builds, off and absent in release builds: `app` mounts the badge only behind `os.isDebug`, which is a constant, so a release build compiles none of it ([vex-lang SYNTAX](https://github.com/vex-language/vex-lang/blob/main/docs/SYNTAX.md), `os.isDebug`).
- `ViewTester` turns it off, `ViewTester(root, config: AppConfig(debugBanner: false))` being the default, so printed trees don't change; the badge's own tests turn it on.

## Where it lives

- **Views.** `packages/ui/lib/src/debug/badge.vx`, nothing in it public. When the badge is on, the root that `app` mounts is the internal composed view `DebugRoot`, whose body is an internal layout with two children, the app's root and the badge:

  ```swift
  DebugCorner(insets: Environment.current().safeArea, children: [content, DebugBadge()])
  ```

- **Layout.** The window offers its child exactly the safe area. `DebugCorner` takes that size and places the app's root in it as the window does, centred at its own size, so the root is measured and placed exactly as without the badge. It places the badge, a fixed 65-point square, at the window's top trailing corner: `insets.trailing` past its own trailing edge and `insets.top` above its top. It reads the insets in its body, so a change of safe area, such as a rotation, moves the badge.
- **Native view.** `DebugBadge` is a native primitive of a new kind, `debugBadge` (ABI 1.4), with no properties. Its view comes after the app's, so it is drawn over it. The kind's view draws the ribbon itself: the rotation, text and colour are the platform's, not layout's, which knows no rotation.
- **iOS.** A view that clips to its bounds, with a label for the band rotated 45° by its transform (−45° in right-to-left layouts), its centre 28 points in from the top and trailing edges, and `userInteractionEnabled` off, so hit testing passes through it to the app's views. Android (U-402) will draw the same band with a rotated `TextView` in a clipping, non-clickable `FrameLayout`.
- **Headless** prints it like any kind, `debugBadge` with its frame, so tests see it.
- **Paths.** Paths in runtime error notes skip the wrapper and its layout, so "while building" still starts at the app's root.

## Frame statistics

The renderer still times each frame's stages in debug builds and keeps them in the internal `FrameLog` (frame and layout time as moving averages, frames and `body` runs in the last second), since they cost a few clock reads per frame and the tools to come will show them: `lastFrame()` and DevTools (U-1008, U-1010) in the [render pipeline](render-pipeline.md). Nothing reads them now. The banner's hooks into the log (its element, whose own frames didn't count, and its refresh after app frames) are gone with it.

The `reload` row the panel was to carry ([hot reload](hot-reload.md), U-1020) lost its place with the panel; where reload state shows is open, and is decided with U-1020.

## New primitives

Both pieces needed the same two (the badge no longer uses them), which are small slices of Phase 5 tasks and follow "Done for a view or modifier" on headless and iOS now; their Android part is done with the Android backend (U-402).

### Corner radius (U-530, part of U-505)

```swift
pub extension View {
    /// Returns this view with its corners rounded to [radius] points,
    /// clipping its background and content to the rounded shape.
    fn cornerRadius(radius: float) -> View
}
```

- A paint modifier, like `background`: it folds into the native view below it and is promoted to a container by the same rules ([render pipeline](render-pipeline.md), Modifier wrappers). `Text("a").background(.red).cornerRadius(6)` rounds the label itself; `Column { ... }.background(.surface).cornerRadius(12)` rounds the background's container.
- A new property in `ops.inc`, `cornerRadius`: `float`, for `container`, `label`, `button`, `image`, `textField` and `scroll`, not affecting layout, default 0. ABI 1.3.
- **Replaced in Phase 5.** `cornerRadius(radius:)` is removed by U-505 in favour of `clipShape(.roundedRectangle(r))`, which sets this property with `clipOutline` ([text and styling](text-and-styling.md)): `.cornerRadius(r)` becomes `.clipShape(.roundedRectangle(r))`, and the template's round `+` button `.clipShape(.circle)`.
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
- Two properties in `ops.inc`, both affecting layout, for `label`, `button` and `textField`: `fontWeight` (`int`, 100 to 900 in steps of 100 from `ultraLight` to `black`, default 400) and `fontDesign` (`int`: standard 0, serif 1, rounded 2, monospaced 3, default 0). Both are `int` so measuring controls needs no new [PlatformValue] case.
- Measuring: `vxui_text_request` already carries `weight`; `design` takes a `uint8_t` in the padding after `line_limit`, so no existing field moves and the struct keeps its size. ABI 1.3 with the corner radius.
- iOS: `systemFontOfSize:weight:` for the nine weights, with the system font's descriptor changed to `UIFontDescriptorSystemDesignSerif`, `Rounded` or `Monospaced` for the designs. Android (U-402) maps the weights to 100 to 900 and each design to the closest family it has (`serif`, `sans-serif` for rounded where no rounded face is installed, `monospace`), so a design can look different there. Headless metrics don't change with either, so frames in snapshots stay whole numbers.
- Italic, custom families and text styles stay with U-501.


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
                .clipShape(.circle)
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

On the headless backend, in `test/testing/debug_badge_test.vx` and `test/src/render/`:

- the badge is in the printed tree with `ViewTester(root, config: AppConfig(debugBanner: true))`, as a 65-point square at the window's top trailing corner over the safe area's top inset, and absent with the default and with `debugBanner: false`; the app's own views keep their frames either way;
- it comes last in the tree, over the app, and the app's button still works;
- it is in the top left corner in right-to-left layouts;
- paths start at the app's root with the badge on;
- the frame log's moving average and rates;
- `cornerRadius`, `weight` and `design` print and diff like other properties, fold and promote as `background` does, and change measurement requests as expected;
- the template's tests through `tools/template-check.sh`.

Then one screenshot of the template app on the simulator, in light mode, with the badge in the corner and the `+` button working.

## Language features used

- `os.isDebug` as a constant that removes the code behind it from release builds.
- `time.nanos()` for stage times.
- Structs with defaults, enums, extension methods on `View`, builder blocks.

## Language features missing

None.
