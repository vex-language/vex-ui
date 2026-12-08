# iOS layer

Status: proposed (2026-12-03). U-301 to U-310.

How Vex UI runs on iOS: the host that owns the process and the main run loop, the UIKit backend that turns patch records into views and UIKit callbacks into events, how an app build finds both, the app's Xcode project, and how the view tests run on the simulator. The interface the backend implements is the [platform contract](platform-contract.md) (U-108); the run loop rules are the [event model](events.md)'s (U-107). Choices open for review are marked **Proposal**.

## Where the code lives

The iOS layer is Objective-C with ARC in `packages/ui/platform/ios/`, inside the package because a package's `[c]` sources must be in its folder ([architecture](architecture.md), Module and package layout). It is built into the app by `vex build` from the package's `[c.ios]` section, next to the C runtime from `[c]`:

```toml
[c.ios]
sources = ["platform/ios/backend.m", "platform/ios/measure.m", "platform/ios/dump.m",
           "platform/ios/events.m", "platform/ios/host.m"]
frameworks = ["UIKit", "QuartzCore", "CoreGraphics"]
flags = ["-Wall", "-Wextra", "-Werror", "-Werror=deprecated-declarations",
         "-Werror=unguarded-availability-new"]
```

| File | Task | Holds |
|---|---|---|
| `vxui_ios.h` | | The few functions the host, the backend and the tests share; not seen by apps |
| `backend.m` | U-302, U-304 | The `vxui_backend`, the id table, `create` to `intern`, properties, frames |
| `measure.m` | U-303 | `measure_text` and `measure_control`, with sizing instances |
| `dump.m` | U-309 | The native tree read back from the views, in the headless printed form |
| `events.m` | U-305 | Target-actions, gesture recognisers and the text field delegate, into `vxui_send_event` |
| `paint.m` | U-539, U-540 | Gradients as layers and pattern colours, and transforms as layer transforms |
| `host.m` | U-301, U-306 | `vxui_ios_main`, the app and scene delegates, the root view controller, the run loop, the environment |
| `tests/` | U-302, U-303 | The backend's simulator tests, built by `tools/ios-check.sh` |

`[c.ios]` holds what every iOS target builds; a section such as `[c.ios-sim-arm64]` could add to one target, and none is needed. Package sources are compiled by `vex build` for the target with the package's flags only (V-614, V-300), so these files are built once per target and build mode and cached. Each builds with `-Werror` and the deprecation errors of [platform versions](platform-versions.md), against the current iOS SDK with the SDK's minimum as deployment target, so an API newer than that minimum needs an `@available` check to compile.

## The host (U-301)

### Start-up

The app's Xcode project (below) holds one Objective-C file, `main.m`, which only calls into the package:

```objc
int vxui_ios_main(int argc, char *argv[]);

int main(int argc, char *argv[]) {
    return vxui_ios_main(argc, argv);
}
```

`vxui_ios_main` in `host.m` calls `vex_start()` on the main thread, which runs the program's `main`, where `app(root)` registers the core's handlers and returns; then it calls `UIApplicationMain` with `VXUIAppDelegate`. The app delegate returns a scene configuration naming `VXUISceneDelegate` from `application:configurationForConnectingSceneSession:options:`, so the Info.plist needs no class names and the classes can't be stripped. The app is scene-based, as the iOS 26 SDK requires of new apps, with one scene (`UIApplicationSupportsMultipleScenes` false).

When the scene connects, the scene delegate makes a `UIWindow` for it with `VXUIViewController` as its root. That controller's view is the backend's root, id 0: a container that fills the whole window, safe area included, since layout places content inside the safe region itself. The first `viewIsAppearing:` builds the first environment and calls `vxui_attach`, which mounts the root and commits the first frame before the view is on screen, so the launch screen gives way to a complete first screen. `sceneDidDisconnect:` calls `vxui_detach`; a new scene attaches again and the core replays the tree, so the app's state carries on. The core has one window: a new scene's controller that appears while another is attached detaches that one first and takes the window, and the old scene's later disconnect detaches nothing, since its controller no longer holds the window.

**Proposal:** the host lives in the package, as `[c.ios]` sources, not in the app's Xcode project. It is versioned and tested with the backend it drives, the user's `main.m` stays one line that never changes, and a framework update changes the host with no edit to the user's project.

### The run loop

The host drives the Vex loop from the main `CFRunLoop`, in the common modes so nothing stops while a scroll view tracks a finger:

```objc
// Runs the Vex tasks and timers that are ready and arms the pump timer for
// the next one.
static void pump(void) {
    int64_t ms = vex_poll();
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    CFRunLoopTimerSetNextFireDate(timer, ms < 0 ? now + 1e9 : now + (double)ms / 1000.0);
}

// At beforeWaiting, ordered before Core Animation's commit.
static void observe(CFRunLoopObserverRef o, CFRunLoopActivity a, void *info) {
    if (!vxui_ios_take_delivered() && !vxui_frame_requested()) return;
    pump();
    if (vxui_frame_requested()) {
        vxui_frame(CACurrentMediaTime());
        pump();
    }
}
```

- **Frame observer.** A `CFRunLoopObserver` for `kCFRunLoopBeforeWaiting`, order 1999000, just before Core Animation's commit observer (2000000), so the frame's views are committed in the same turn and drawn in the next display refresh. `request_frame` calls `CFRunLoopWakeUp` on the main loop, so a request made off a loop source (a pump, a timer) still reaches the observer at once. The flag is the runtime's (`vxui_frame_requested`), so the backend keeps none. The observer pumps only in a turn that delivered an event or requested a frame: UIKit turns the loop for its own work about a hundred times a second on the simulator, and an idle app must not call `vex_poll` each time.
- **Pump timer.** A `CFRunLoopTimer` in the common modes, re-armed after every pump with the delay `vex_poll` returns, for `time.sleep` and timeouts. Events need no pump of their own: they arrive from loop sources in the same turn, mark it, and the observer pumps before it runs the frame. The host also pumps after attaching and after each environment report.
- **Wake descriptor.** `vex_wake_fd()` (V-617) watched by a `dispatch_source` of type read on the main queue, which the run loop serves in the common modes; its handler pumps, and `vex_poll` drains the descriptor. A `CFFileDescriptor` run loop source never fires for it (it is a kqueue), which the simulator tests showed. Isolate results, channel messages and `async fn` callbacks from C threads then wake the loop with no polling.
- **Resizing.** `viewWillTransitionToSize:withTransitionCoordinator:` reports the new environment and calls `vxui_frame` inside the coordinator's animation block, so a rotation never shows a frame of the old layout.

**Proposal:** frames run from the observer, not from a `CADisplayLink`. A display link fires at the next refresh and its changes are drawn at the one after, a frame of latency for every tap; the observer commits in the same turn as the event. Several turns between two refreshes can run several frames, each doing only what changed since the last.

### Threading

Everything in `platform/ios/` runs on the main thread, which is the thread that called `vex_start`, the main isolate's. UIKit calls the delegates, actions and observers there. A factory or SDK callback that arrives elsewhere hops with `dispatch_async(dispatch_get_main_queue(), ...)` before it calls in (U-108, Threading).

### The environment (U-306)

The root view controller builds the whole `vxui_environment` on each change notice below and reports it with `vxui_environment_changed` only when a field or the locale differs from the last report:

| Field | Source | Change notice |
|---|---|---|
| `width`, `height` | the root view's bounds | `viewWillTransitionToSize:`, first layout |
| `scale` | `traitCollection.displayScale` | trait registration |
| `safe_*` | the root view's `safeAreaInsets`, physical edges | `viewSafeAreaInsetsDidChange` |
| `keyboard` | the keyboard's end frame converted to the root view, overlap from the bottom | `UIKeyboardWillChangeFrameNotification`, which first sends the `keyboard` event (id 0) with the overlap, the system's duration and its curve, then reports the environment and runs the frame inside a `UIView` animation with that duration and curve, so the frame's changes move with the keyboard; views that frame creates get their first frames at once |
| `text_scale` | `UIFontMetrics` scaling of 16 points for `preferredContentSizeCategory`, divided by 16 | trait registration |
| `color_scheme`, `contrast` | `userInterfaceStyle`, `accessibilityContrast` | trait registration |
| `direction` | `effectiveUserInterfaceLayoutDirection` | trait registration |
| `phase` | `sceneDidBecomeActive:` active, `sceneWillResignActive:` inactive, `sceneDidEnterBackground:` background | the scene delegate |
| `flags` | `VXUI_ENV_` bits from `UIAccessibilityIsReduceMotionEnabled`, `IsBoldTextEnabled`, `IsReduceTransparencyEnabled` and `ShouldDifferentiateWithoutColor` | their notifications |
| locale | `NSLocale.preferredLanguages[0]` | `NSCurrentLocaleDidChangeNotification` |

Trait changes use `registerForTraitChanges:withAction:`, since `traitCollectionDidChange:` is deprecated in iOS 17 and the layer builds with deprecations as errors.

The core reads the colour scheme, text scale, locale, direction, safe area and phase into `Environment`. The keyboard overlap, contrast and flags reach the core's record but no getter yet: those getters are new public API, added with the work that uses them (U-518 for the keyboard). The text scale doesn't scale fonts until U-501.

## The backend (U-302 to U-305)

### The id table and native kinds

The id table is an `NSMutableArray` of views indexed by the id's index, holding `NSNull` in free slots and growing by doubling, beside a C array of the full ids for the generation checks. Each view's `tag` holds its full id, so an action or a recogniser finds the id from its sender with no adaptor object per view. `destroy` removes the view from its parent and clears its slot and those of its descendants; nothing else holds a view.

| Native kind | UIKit view | Created with |
|---|---|---|
| `container` | `VXUIContainerView`, a `UIView` whose `layoutSubviews` does nothing | `autoresizesSubviews` off, `clipsToBounds` off |
| `label` | `UILabel` | 16-point system font, `labelColor`, no line limit, natural alignment, tail truncation |
| `button` | `VXUIButton`, a `UIButton` that keeps its title, font, colour, look, role and icon and builds its `UIButtonConfiguration` from them | the plain configuration with the tint as its foreground, title font 16 points |
| `image` | `VXUIImageView`, a `UIImageView` that keeps its asset, address and symbol | `scaleAspectFit`, user interaction on only with a tap or long press |
| `textField` | `VXUITextField`, a `UITextField` that keeps its edit serials, its look and the correction and capitalisation asked for, which secure entry turns off | rounded border style, 16-point system font, `labelColor`, the shared delegate |
| `textEditor` | `VXUITextView`, a `UITextView` with `textContainerInset` zero and `lineFragmentPadding` 0, a `UILabel` placeholder shown while it is empty, and the edit serials of a field | 16-point system font, `labelColor`, no background, the shared delegate |
| `scroll` | `UIScrollView` | `contentInsetAdjustmentBehavior` never; children placed relative to its content; offsets in records and events count from the content's place at rest, `contentOffset` plus the top and left insets; its offsets of a frame go as one `scroll` event, sent at `beforeWaiting` before the frame |
| `platform` | the registered factory's view (U-1102) | until factories exist, a `create` of it stops the program |
| `shape` | `VXUIShapeView`, a `UIView` whose layer is a `CAShapeLayer` | rectangle outline filled with `labelColor`, user interaction off |
| `toggle` | `VXUIToggle`, a `UIControl` holding a `UILabel`, a `UISwitch` and a `UIButton` drawing the `checkmark.square.fill` or `square` symbol, one of the two shown by the look; one accessibility element with the switch's traits, or a toggle button's for a checkbox | off, a switch, an empty 16-point title |
| `slider` | `VXUISlider`, a `UISlider` that keeps the exact value and bounds, which `UISlider` holds as floats | 0 to 1, made with no frame, since a `UISlider` made with `init` takes a size of its own |
| `stepper` | `VXUIStepper`, a `UIControl` holding a `UILabel` and a `UIStepper`; one adjustable accessibility element | 0 to 100 by 1, an empty 16-point title |
| `progress` | `VXUIProgress`, a `UIView` holding the indicator for its look and progress: a medium `UIActivityIndicatorView`, animating; `VXUIProgressRing`, a track and an arc on `CAShapeLayer`s; or a `UIProgressView`, which without a progress sweeps a segment across it | a spinner |
| `debugBadge` | `VXUIDebugBadge`, a `UIView` holding a label rotated 45° as the band ([debug badge](debug-banner.md)) | `clipsToBounds` on, user interaction off, so touches reach the views below |

Every view gets the defaults `ops.def` lists in `create`, and `translatesAutoresizingMaskIntoConstraints` stays on with no constraints, so nothing but `frame` records moves a view. The fixed 16-point default is `ops.def`'s `fontSize`, applied without Dynamic Type scaling, since the core applies the text scale (U-501).

### Properties

| Property | Applied as |
|---|---|
| `text` | `label.text`, the configuration's title, `field.text`, the title of a toggle or stepper, or a progress indicator's accessibility label; for a field, dropped when the field's own edit serial is past its `textSerial` |
| `background` | `backgroundColor` |
| `hidden` | `hidden`; the frame stays |
| `color` | `textColor`, the configuration's `baseForegroundColor` in every look, a symbol's `tintColor` |
| `enabled` | `enabled` |
| `accessibilityLabel` | `accessibilityLabel`, nil when empty |
| `placeholder` | `field.placeholder` |
| `asset` | `[UIImage imageNamed:]` from the app's bundle |
| `url` | stored; loading images from the network is U-527's |
| `textSerial` | stored on the field, for the `text` check |
| `selection` | `selectedTextRange`, UTF-8 offsets turned into UTF-16 ones and moved back to a grapheme boundary |
| `fontSize`, `fontWeight`, `fontDesign` | One font from the three, kept on the view: `systemFontOfSize:weight:`, its descriptor changed to the serif, rounded or monospaced system design; for a button through the configuration's title attributes |
| `clipOutline`, `cornerRadius` | `clipsToBounds` for any outline; `layer.cornerRadius` at most half the shorter side with continuous corners for a rounded rectangle, half the shorter side with circular corners for a capsule and a circle in a square frame, and a `CAShapeLayer` mask for a circle in any other frame; applied again with each frame. `cornerRadius` alone clips nothing |
| `borderColor`, `borderWidth` | `layer.borderColor`, resolved again on each change of appearance, and `layer.borderWidth` |
| `shadowColor`, `shadowRadius`, `shadowOffset` | `layer.shadowColor`, resolved again on each change of appearance, with `shadowOpacity` 1, so the colour's alpha is the shadow's; `layer.shadowRadius` at half the radius, which UIKit takes as the blur's half; `layer.shadowOffset`. `layer.shadowPath` is built for the bounds from the view's own `clipOutline`, or, on a container whose one child fills it and has a `clipOutline`, from the child's, which is how a shadow promoted around a clipped view is drawn; it is built again when either frame or outline changes. Only a view with no known outline has no path, as the fallback: the shadow then follows the content and is rendered offscreen on each frame |
| `alpha` | `alpha` |
| `tint` | `tintColor` on the view itself, never inherited; a label draws its links in it |
| `outline`, `outlineRadius`, `fill`, `strokeColor`, `strokeWidth` | a `VXUIShapeView`, whose `CAShapeLayer` path is built for the bounds inset by half the stroke on each frame, with its colours resolved again on each change of appearance; it takes no touches |
| `buttonRadius` | the configuration's `cornerStyle` fixed and `background.cornerRadius` for `tinted`, `filled` and `outlined`; NaN leaves the look's own corner; a `clipOutline` on the button takes its place, with a background corner of 0 |
| `accessibilityLabel` on a container | makes it one accessibility element with `UIAccessibilityTraitStaticText`, which hides the views it holds; an empty label undoes it |
| `buttonStyle` | the configuration: `plainButtonConfiguration` with the tint as its foreground for `text` and with none set, `tintedButtonConfiguration`, `filledButtonConfiguration`, `plainButtonConfiguration` with a background stroke of the tint 1 point wide and medium corners for `outlined`, and `plainButtonConfiguration` in `labelColor` for `plain` |
| `role` | `UIButton.role`; `destructive` also draws the title, or the shape of a tinted or filled button, in `systemRedColor` |
| `icon`, `iconOnly` | the configuration's `image`, `[UIImage systemImageNamed:]` in the title's font, with `imagePadding` 6; `iconOnly` drops the title from the configuration, reads the title as the accessibility label and keeps a 44-point square at least |
| `symbol` | `[UIImage systemImageNamed:withConfiguration:]` with a `UIImageSymbolConfiguration` of the font's point size and weight; a name the system lacks shows nothing and measures empty |
| `isOn`, `toggleStyle` | the switch's `on` or the checkbox's symbol, and which of the two is shown; the switch's `onTintColor` takes `tint` |
| `value`, `minValue`, `maxValue`, `step` | a slider's `value`, `minimumValue`, `maximumValue`, its step used for the adjustments of assistive technologies; a stepper's `UIStepper` bounds, set so its least value stays below its greatest, and `stepValue` |
| `progress`, `progressStyle` | the indicator built again when its kind changes, then the ring's arc or the bar's `progress` |
| `keyboardType`, `submitLabel` | `keyboardType` and `returnKeyType`, as [text input](input.md) lists them; a keyboard already up reloads its input views |
| `contentType` | `textContentType`, nil when empty |
| `capitalization`, `autocorrection` | `autocapitalizationType`, `autocorrectionType` and `spellCheckingType`; a secure field keeps them asked for but applies them off |
| `fieldStyle` | `borderStyle`: `RoundedRect` for automatic and bordered, `None` for borderless |
| `secure` | `secureTextEntry`; the read-back prints a `•` for each composed character in place of the text |
| `placeholder`, `enabled` on a text editor | the placeholder label, which is also its accessibility label unless one is set, and `editable` |

Buttons, toggles, sliders and steppers set `isAccessibilityElement` and `accessibilityTraits` themselves, since UIKit fills them in for its controls only while assistive technologies run, and the read-back prints them as `traits=`: button; switch, a button with the system's switch trait while it runs; button and toggle button for a checkbox; adjustable, with a slider's value as a percentage and a stepper's as its number, and `accessibilityIncrement` and `accessibilityDecrement` moving them by a step and sending `valueChange`; updates frequently for progress.

A button takes the touches of the views it holds, and a button or control smaller than 44 points on a side takes those in an area grown evenly to 44 around it (`vxui_ios_in_target`): a button and a slider through `pointInside:withEvent:`, a toggle and a stepper by giving their switch, box or `UIStepper` the hit (`vxui_ios_hit_control`). The frame stays as laid out.

A user's change of a toggle, slider or stepper sends `valueChange` with the value, a slider's with the phase from `UIControlEventTouchDown`, `ValueChanged`, `TouchUpInside` or `TouchUpOutside`, and `TouchCancel`; it also marks the value as set, so the view reads back with it as the headless tree does after the same change.

Colours: a semantic colour maps to the dynamic system colour (`label` to `labelColor`, `secondaryLabel`, `tertiaryLabel`, `background` to `systemBackgroundColor`, `surface` to `secondarySystemBackgroundColor`, `separator`, `accent` to `tintColor`, `error` to `systemRedColor`, `success` to `systemGreenColor`, `warning` to `systemOrangeColor`), so light and dark switch with no frame; a fixed one is `colorWithRed:green:blue:alpha:`, which takes extended sRGB.

### Applying a buffer (U-304)

`apply` decodes the buffer with the shared C decoder and applies each record in order, inside `[UIView performWithoutAnimation:]` and a `CATransaction` with actions disabled, with the backend's `applying` flag set so the delegate and actions send nothing. The whole buffer lands in one run loop turn, before Core Animation commits, so the screen shows all of a frame or none of it: that is the batching U-304 asks for, with no second pass.

A `frame` record sets `bounds` to the size and `center` to the middle of the rectangle, not `frame`, so a transform added later (U-505) doesn't distort it. The root's frame is the host's.

Malformed buffers, a record for an id that isn't live with its generation, a `create` of a live id, an `insert` into a kind that takes no children (all but `container`, `scroll` and `button`, which holds a content button's views), and an `insert` or `move` before an anchor that isn't a child of that parent stop the program in every build, naming the record. A record of an op, kind or property the backend doesn't know stops debug builds, which define `VEX_DEBUG` for package sources, and is skipped in release builds.

### Measuring (U-303)

**Text** is measured by a sizing `UILabel` the backend keeps off screen, set up exactly as a drawn label: the font from the request (the system font of `size`, `weight` and `italic`, or the interned `family` when it names an installed font), `numberOfLines` from `line_limit`, tail truncation. `sizeThatFits:` with the request's width, or no limit when `wraps` is 0, gives the width of the widest line and the height; the line count is the height over the font's `lineHeight`, rounded; the first baseline is the font's `ascender` and the last one `lineHeight` further down per extra line. An empty text measures zero wide and one line high, as on the other backends. Since the answer comes from a label, a label given that frame draws the text it measured with no truncation; the tests check it against labels on screen.

**Controls** are measured on one sizing instance per kind, reset to the defaults and given the `set` records of the description: `sizeThatFits:` with the proposal, a negative length becoming no limit. A text field answers the width offered when there is one, and its fitting width otherwise. An image answers its asset's size, or for a `url` the proposal (zero on an axis with none), as the headless metrics do.

Answers are finite and not negative, in points; the core caches and rounds them.

### Events and text fields (U-305)

`event` records switch callbacks on and off on the view: `UIControlEventPrimaryActionTriggered` for a button's `tap`, `UITapGestureRecognizer` and `UILongPressGestureRecognizer` for containers, labels and images (user interaction turned on with them), and for text fields `UIControlEventEditingChanged` (`textChange`), `textFieldDidChangeSelection:` (`selectionChange`), `textFieldShouldReturn:` (`submit`), editing begin and end (`focus`) and the field's `markedTextRange` (`composition`, and the composing flag on `textChange`). One target object and one text field delegate serve every view; the id comes from the sender's `tag`.

- The `tag` of a backend view belongs to the backend: apps and packages never set it.
- Platform views made by a package's factory (U-1101, U-1102) never get the shared target or delegate; the factory owns their callbacks and reports through its host object's `emit`, so a package's view can't be mistaken for a backend view or receive its events.
- Nothing is sent while `applying` is set, so programmatic text, selection and focus changes never come back as events.
- Each user edit increments the field's edit serial, sent as `serial` on `textChange` and `selectionChange`; a `set text` arriving with an older `textSerial` is dropped, and the edit already on its way settles the value ([event model](events.md), No echo loops). A `set text` equal to what the field shows, or arriving while an input method holds marked text, isn't applied either, since assigning `text` moves the cursor and cancels the composition.
- UTF-16 ranges become UTF-8 byte offsets before they are sent; `time` is `CACurrentMediaTime()`; long press phases map to `began`, `changed`, `ended` and `cancelled`.
- A text editor reports through `UITextViewDelegate`: `textViewDidChange:` (`textChange`, with the field's serial and composing rules), `textViewDidChangeSelection:` and editing begin and end (`focus`).
- The return key of a field with no `submit` handler resigns first responder, so it hides the keyboard as it does on Android; with one, it sends `submit` and keeps the keyboard.
- `focus` and `blur` commands become `becomeFirstResponder` and `resignFirstResponder` on a text input, and a `blur` on the window `endEditing:`; a command on a view that isn't a text input is ignored. They run after the buffer's transaction commits, still under `applying`, so the core hears nothing of them; the keyboard notifications they cause are reported once the buffer is applied.
- A field or editor shorter than 44 points takes touches in the area grown to 44 around it (`vxui_ios_in_target`).
- `scrollTo` commands become `setContentOffset:animated:`, clamped to the content; an animated one starts after the buffer's transaction commits. The test host turns scroll animations off so the read-back sees the end offset at once.
- The read-back prints `focused=true` on the first responder and `keyboard=N` on the window line while the keyboard is up.

## Building an app

**Proposal:** until V-515's `{ sdk = "ui" }` dependencies exist, an app and the framework's own examples depend on the package by path:

```toml
[dependencies]
ui = { path = "../../packages/ui" }
```

For each processor the build calls `vex build --target ios-arm64 --archive --min-os <the SDK's minimum>` (and `ios-sim-arm64`, `ios-sim-x64`) (V-300, V-616), which writes `lib<name>.a` and `<name>.h`; a program build for an iOS target is an error pointing to `--archive`. The archive holds the program, the runtime of `package:ui` from `[c]` and the iOS layer from `[c.ios]`, and exports `vex_start`, `vex_poll`, `vex_wake_fd` and `vxui_ios_main`; `vex build` prints the line to link it with (`-framework UIKit -framework QuartzCore -framework CoreGraphics -lm`), which `vex build --xcode` writes into `Generated.xcconfig`. Vex code tells iOS apart with `os.target == .ios` and the simulator with `os.isSimulator`; `os.run`, `os.output` and `vex:process` throw there. The archive is built inside Xcode's build by `vex build --xcode` (V-832), run by the app project's build phase (below), for only the SDK and architectures being built; two simulator architectures are joined with `lipo`.

Until `vex new --app` exists, `tools/create-app.sh <dir> [--name n] [--id id] [--ui-path path]` creates an app from `packages/ui/templates/app/`, with this path dependency (`{{ui}}` in the template) pointing at the repository's `packages/ui`, writes `ios/Vex` with `vex build --xcode "<app>" --platform iphonesimulator --archs arm64 --configuration Debug` and `VEX_ROOT` at the toolchain `tools/vex.sh` builds (`tools/vex.sh --root` prints its folder), so the first Xcode build links, writes `android/vex.properties`, and runs `git init`. `tools/template-check.sh` creates one, runs its tests and builds it for the simulator, so the template can't rot.

The migration is one line: `{ sdk = "ui", version = "0.2" }` resolves to the same package inside the installed extension, with the same `[c]` and `[c.ios]` sections, so nothing else in the build changes.

## The Xcode project (U-307, U-311)

Written once into the app's `ios/` folder when the app is created, committed, and owned by the user from then on, as [app commands](tool.md) decides (Native projects):

```
ios/
  Runner.xcodeproj/        one app target, Runner; the shared scheme Runner
  Runner/main.m            the five lines above
  Runner/Info.plist
  Runner/Assets.xcassets/  AppIcon, AccentColor and VexMark, a vector
  Runner/Base.lproj/LaunchScreen.storyboard  the mark, 112 points wide, centred on the system background
  Runner/PrivacyInfo.xcprivacy
  Vex/Debug.xcconfig       committed; includes Generated.xcconfig
  Vex/Release.xcconfig     committed; includes Generated.xcconfig
  Vex/.gitignore           committed; names what vex writes here
  Vex/Generated.xcconfig   git-ignored; written by vex
  Vex/lib<name>.a, <name>.h  git-ignored; the Vex library
```

- **Per-app values are ordinary build settings** in `project.pbxproj`, edited in Xcode: `PRODUCT_BUNDLE_IDENTIFIER` (from `--id`) and, once the user sets it, `DEVELOPMENT_TEAM`. The project's configurations are based on `Vex/Debug.xcconfig` and `Vex/Release.xcconfig` (Profile uses Release's), which include `Generated.xcconfig` with `#include?`, since Xcode 26 refuses a missing base configuration file, and set `IPHONEOS_DEPLOYMENT_TARGET = $(VEX_IOS_DEPLOYMENT_TARGET)` and `VEX_TEMPLATE_VERSION`. The project sets no version and no deployment target of its own; a value assigned after the include in those files replaces the generated one. Mac Catalyst is off (`SUPPORTS_MACCATALYST = NO`), since vex doesn't build for it.
- **`Generated.xcconfig`**, written by `vex build --xcode`, holds `VEX_ROOT`, `VEX_PROJECT`, `OTHER_LDFLAGS` (`$(inherited) -l<name>`, the frameworks and `-lm`), the library and header search paths for `ios/Vex`, and from the app's `package.toml` and the SDK `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` and `VEX_IOS_DEPLOYMENT_TARGET` ([app commands](tool.md), Versions and platform levels). A new version or deployment target never stops a build: vex writes it for the next build's settings.
- **The build phase** "Build Vex" runs before the link phase and declares `$(SRCROOT)/Vex/lib<name>.a` as its output. It runs `"$VEX_ROOT/bin/vex" build --xcode`, and fails with "run vex build ios once, or set VEX_ROOT" when `Generated.xcconfig` is missing. When the link flags in `Generated.xcconfig` change during a build, the phase stops and asks for one more build, since Xcode reads build settings only when a build starts.
- **Linking.** Debug builds link the static library: Runner's Frameworks phase links `Vex/lib<name>.a` as a file, which makes the library an input of Xcode's link step, so a `.vx` edit that rewrites it relinks the app; through `OTHER_LDFLAGS` alone Xcode wouldn't notice. `Debug.xcconfig` sets `VEX_LINK = phase`, which asks vex to leave `-l<name>` out of `OTHER_LDFLAGS`. Release and profile builds set `VEX_LINK = framework`: vex writes `Vex/App.framework`, a dynamic framework holding the program, the runtime and the package C, and `Vex/lib<name>-host.a`, which Runner links for the host files; `Release.xcconfig` leaves the static library out of the Frameworks phase with `EXCLUDED_SOURCE_FILE_NAMES` and silences the system libraries linked twice. The "Embed Vex" phase, after linking, runs `"$VEX_ROOT/bin/vex" build --xcode-embed`, which copies the framework into the app's `Frameworks` folder when it changed and signs it; with other `VEX_LINK` values it does nothing, so it stays in every configuration. The phase names the app's `Frameworks` folder as its output, so Xcode signs the app again after the framework changes even when Runner isn't relinked. `tools/template-check.sh` builds each configuration, edits a string in a `.vx` file, builds again and looks for it in the binary or the embedded framework.
- **The version phase** "Set Version" runs last, with `$(TARGET_BUILD_DIR)/$(INFOPLIST_PATH)` as its input, so it runs after Xcode writes the app's Info.plist and before signing: `"$VEX_ROOT/bin/vex" build --xcode-info-plist` sets `CFBundleShortVersionString` and `CFBundleVersion` in the built Info.plist, so a version bump in `package.toml` reaches the app in one build. A literal the user writes in `Runner/Info.plist` in place of `$(MARKETING_VERSION)` or `$(CURRENT_PROJECT_VERSION)` is left alone. The phase is always run, since `vex build` decides itself what is out of date, and user script sandboxing is off, which vex requires since it reads the app's sources and writes `ios/Vex`.
- **Info.plist** holds the display name (`CFBundleDisplayName`, from the package name), the other `CFBundle*` keys read from build settings, `UIApplicationSceneManifest` with one scene and no class names, `UILaunchStoryboardName`, the supported orientations, and whatever usage descriptions the user adds.
- **Building** is `xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug -destination <device> -derivedDataPath build/ios build`, so derived data stays out of `ios/`; device builds add `-allowProvisioningUpdates` (U-308), store builds `archive` and `-exportArchive`. Signing, capabilities, entitlements and schemes are the user's, set in Xcode. `vex run` installs and launches the app with `simctl install` and `simctl launch --console-pty`, whose output is the app's log, and with `devicectl` on a phone (tool.md, Devices).
- **Native dependencies** of packages (U-1104) are Swift packages: `vex get` or the upgrade step adds a Swift Package reference to Runner for each SDK a package declares in its `package.toml`. Swift Package Manager is built into Xcode and needs no extra tool, files or workspace in the user's project.
- **Upgrades** that need a change here raise `VEX_TEMPLATE_VERSION` and are documented as small patches to these files; the project is never regenerated.

## Testing on the simulator

### The backend's tests (now)

`tools/ios-check.sh` builds small test apps with `xcrun --sdk iphonesimulator clang` and no Xcode project. The first holds the C runtime, `platform/ios/` and the backend's tests, with the layer's flags. It writes each bundle's Info.plist, signs it ad hoc, installs it on a simulator (`VEXUI_SIMULATOR`, else a booted iPhone, else one it creates), launches it with `simctl launch --console-pty` and reads the results from its output, since `simctl` doesn't return the app's exit status. The other apps link a Vex program, built with `vex build --target ios-sim-arm64 --archive`, run by the host (`vxui_ios_main`) with a few lines of test code beside it:

- the counter example: the real core's first frame, laid out from UIKit's measurements, reaches the views, and taps re-render in the default and tracking modes;
- `tests/ticker`: a timer and a worker isolate's message re-render with no touch, and the settled app stops calling `vex_poll`;
- `tests/environment`, launched with `-AppleLanguages (fr)`: the colour scheme, text scale and locale reach the screen, and trait overrides on the window (dark, an accessibility text size, high contrast) and keyboard notifications reach the reported environment.
 The backend's tests encode patch buffers with the runtime's writer, as the C runtime's tests do, apply them through `vxui_attach` and `vxui_commit` on a real window, and check the UIKit views (classes, texts, colours, frames, order) and the tree `dump.m` prints, and compare measurements with `UILabel` and `sizeThatFits:` on views on screen. It stays out of `tools/check.sh`, which runs on any machine; CI runs it on macOS later.

### The view tests (U-309)

A test runner app, not XCTest: `vex-ui test --device <simulator>` builds each test module into a library with `vex_test_main`, links it into a host app (the app's own Runner when the project has `ios/`), runs it on the simulator and reports in `vex test`'s format. Inside, `ViewTester` uses the UIKit backend by default, reading views back through `dump.m` and checking every frame against the records. `tools/ios-check.sh` runs it on the examples and `package:ui/testing`'s tests. The design is in [testing](testing.md), On the iOS Simulator.

## Size, launch time and memory (U-310)

The counter and todo examples are the demos: each has the template's committed `ios/` project, kept identical to the template by `tools/template-check.sh`, and runs with `vex-ui run --device <id> examples/counter`. `tools/ios-measure.sh <app>` measures one:

- **Size:** the Release configuration built for devices (arm64, unsigned): the bundle, `Runner` (the host and the backend), `App.framework` (the Vex program, the core and the C runtime), the asset catalog, and the bundle zipped as an estimate of the download.
- **Launch:** the Release configuration on a simulator, launched cold several times with `VEXUI_LAUNCH_REPORT` set. With that variable set, the host prints how long the process took to reach the host's `main` and to apply the first frame, from the process's start time the kernel records, and the memory footprint at that point. The first frame's views are on screen at the Core Animation commit that ends that run loop turn. The first launch after installing is left out of the medians.
- **Memory:** the footprint at the first frame, from the host, and after a second of idling, from `vmmap --summary`.

Measured on 2026-12-04 at VEX_COMMIT 2ace86f, Xcode 26.4, an iPhone 16 simulator on iOS 26.4, on an Apple M3 Mac, medians of 10 launches (the plain app's column is from the first measurement, at 65ebaad):

| | Counter | Todo | Plain UIKit app |
|---|---|---|---|
| App bundle | 612 KB | 636 KB | |
| `Runner` | 148 KB | 148 KB | 72 KB |
| `App.framework/App` | 336 KB | 360 KB | |
| `Assets.car` (icon, the template's mark) | 84 KB | 84 KB | |
| Zipped bundle | 200 KB | 208 KB | |
| Process start to `main` | 508 ms | 459 ms | 470 ms |
| Process start to first frame | 626 ms | 598 ms | 577 ms |
| `main` to first frame | 123 ms | 140 ms | 105 ms |
| Footprint at the first frame | 14.5 MB | 14.9 MB | 13.3 MB |
| Footprint idle | 15.2 MB | 16.1 MB | 14.7 MB |

The plain UIKit app is a reference, not kept in the repository: one Objective-C file with the same scene setup, a label and a button, built with `clang -O2` and measured the same way. It shows what the simulator costs before any Vex code runs.

- The Vex code adds about 400 KB of executable code to an app: `App.framework` plus the host and backend in `Runner`. The todo app's extra views and state add 24 KB.
- Launch time before `main` is the simulator loading its system frameworks. It varied between 350 and 780 ms from one launch to the next and is the same for the plain app. From `main` to the first frame, starting the Vex runtime, running the app's `main`, building, laying out and applying the first frame takes 10 to 30 ms more than UIKit takes to show a plain window.
- Memory is 1 to 1.5 MB above the plain app.

These are simulator numbers on an Apple M3 Mac. They aren't comparable with the Mac baselines elsewhere in the design docs, which were measured on an M1.

Against the first measurement, at 65ebaad (counter 592 KB bundle, 128 KB `Runner`, 336 KB `App.framework`; todo 612, 128 and 356 KB): linking only the C of the modules the program calls (vex-lang f411282) left `App.framework` the same size. That linking leaves out a whole module's C when the program calls none of it, such as a heavy standard library module imported only for code under `if os.isDebug` in a release build. These apps call into the runtime of `package:ui`, so its C stays, and dead stripping already drops the runtime's functions nothing calls. The todo app's framework grew 4 KB with its own code. `Runner` grew 20 KB with the host and backend changes merged since, such as the hooks the view tests drive the views through and the entry table shared between hosts. Launch times and memory moved within the launch-to-launch noise.

Device numbers (launch on an iPhone, App Store thinning) come with device builds (U-308), and stored baselines with U-1305.

## Alternatives

| Option | Why not chosen |
|---|---|
| The host in the Xcode template | A second copy of start-up code per app, versioned with the template rather than with the backend it calls; a fix would need every app's project patched. |
| A generated host project in `build/ios/host/`, never committed (the first version of this design) | The owner chose committed, user-owned `ios/` folders, so apps can change their native project in Xcode (tool.md, Native projects). |
| `vex_start` in `application:didFinishLaunchingWithOptions:` | Allowed by V-616, but the architecture starts the core before `UIApplicationMain` so nothing UIKit does runs before the app's `main`, and the delegate stays free of Vex. |
| `CADisplayLink` for frames | One refresh of latency on every change; the observer commits in the same turn. |
| Text measured with `boundingRectWithSize:` or TextKit | Doesn't honour `numberOfLines` and truncation the way the label draws, so the two drift at line limits; the sizing label is right by construction. |
| One adaptor object per view, holding its id | An allocation per view and per event switch; `tag` holds the id for free, and one target serves every view. |
| Auto Layout in containers | The backend never decides layout (U-108); frames come from Vex. |
| XCTest for the view tests | Needs an `.xctest` bundle, a test scheme and `xcodebuild test`, slower to start and harder to drive from `vex test`; a runner app works the same on simulators and phones (`devicectl --console`) and reports in `vex test`'s format. |
| A project generator tool turning a spec file into the project on every build | A dependency, and edits made in Xcode would be lost at the next build. |
| The archive built outside Xcode and linked as an XCFramework | A second build path beside Xcode's: the build phase builds what Xcode is building, the same from Xcode, `xcodebuild` and `vex run`. |
| CocoaPods for native dependencies | An extra tool, a Podfile and a workspace in every app's project; Swift Package Manager ships with Xcode. |

## Language features used

- `vex build --archive` with `vex_start`, `vex_poll` and `vex_wake_fd` (V-616, V-617); `--target ios-arm64`, `ios-sim-arm64`, `ios-sim-x64` and `--min-os`, `os.target == .ios` and `os.isSimulator` (V-300, merged at vex-lang 0d92906; checked on the iOS 26.4 simulator, not yet on a device or with `ios-sim-x64`).
- A dependency's `[c]` and `[c.ios]` sections with `.m` sources, frameworks and flags (V-614, V-300); path dependencies (V-611).
- `VEX_DEBUG=1` on package C and Objective-C sources in debug builds, and `vex test --target <ios target> --archive` with `vex_test_main` for U-309 (vex-lang a925cd8).
- Plain `fn` callbacks kept by C and `extern struct`s, through the existing runtime; nothing new on the Vex side.

## Language features missing

- **SDK packages (V-515).** `{ sdk = "ui" }` replaces the path dependency above.
