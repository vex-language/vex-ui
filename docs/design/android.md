# Android layer

Status: proposed (2026-12-04). U-401 to U-410.

How Vex UI runs on Android: the host activity that owns the window and drives the Vex loop from the main `Looper`, the JNI half in C and the Kotlin backend that turns patch records into Android views and listeners into events, how `vex build` compiles the app for each ABI, the app's Gradle project with the framework's Gradle plugin, and how the backend is tested on the emulator. The interface the backend implements is the [platform contract](platform-contract.md) (U-108); the loop rules are the [event model](events.md)'s (U-107). The [iOS layer](ios.md) is the model: where the two differ, this doc says why. Choices open for review are marked **Proposal**.

## Where the code lives

The Android layer lives in `packages/ui/platform/android/`, inside the package for the same reason as iOS: a package's native sources must be in its folder ([architecture](architecture.md), Module and package layout).

| Path | Task | Holds |
|---|---|---|
| `jni/vxui_android.h` | | What the JNI files share; not seen by apps |
| `jni/host.c` | U-401 | `JNI_OnLoad`, the native methods, `vex_start`, the pump `timerfd` and the wake descriptor on the main `ALooper` |
| `jni/backend.c` | U-402, U-403 | The `vxui_backend`: `apply` checking each buffer and keeping it for Kotlin, `measure_text` and `measure_control` calling into Kotlin, `request_frame`, the shared buffers |
| `jni/test.c` | U-408 | The test host: `vxui_test_host` over the Kotlin `TestHost`, and the thread the view tests run on |
| `kotlin/org/vexlang/ui/VexActivity.kt` | U-401, U-405 | The host activity apps subclass: start-up, the root view, attach and detach, the `Choreographer` frame callback, the environment, back |
| `kotlin/org/vexlang/ui/Attachment.kt` | U-401 | Which activity holds the core's one window; plain Kotlin, tested on the JVM by `tests/AttachmentTest.kt` in `tools/check.sh` |
| `kotlin/org/vexlang/ui/Native.kt` | U-401 | The `external` functions `host.c` registers, the methods it calls back, and the shared buffers |
| `kotlin/org/vexlang/ui/Backend.kt` | U-402 | The id table, reading the patch buffer, `create` to `intern`, properties, frames, frame requests |
| `kotlin/org/vexlang/ui/Views.kt` | U-402 | The view classes of each native kind and their container |
| `kotlin/org/vexlang/ui/Measure.kt` | U-403 | Sizing instances for text and controls |
| `kotlin/org/vexlang/ui/Text.kt` | U-501, U-502 | Typefaces, spans as a `SpannableString`, links, the cache of laid-out text |
| `kotlin/org/vexlang/ui/Colors.kt` | U-503 | Colour values, fixed, semantic and dynamic, resolved for the current night mode |
| `kotlin/org/vexlang/ui/Paint.kt` | U-505, U-506, U-540 | Each view's paint state: fill, border, outline, shadow and transform |
| `kotlin/org/vexlang/ui/Gradient.kt` | U-539 | Gradients as the records gave them, built into shaders for a size and appearance |
| `kotlin/org/vexlang/ui/Events.kt` | U-404 | The shared listeners, text field callbacks and input connection, into `nativeEvent` |
| `kotlin/org/vexlang/ui/Ops.kt` | | Generated from `ops.def` by `tools/opsgen.sh --kotlin` and checked by `tools/check.sh`, as `ops.vx` is |
| `kotlin/org/vexlang/ui/Dump.kt` | U-408 | The native tree read back from the views, in the headless printed form |
| `kotlin/org/vexlang/ui/TestHost.kt` | U-408 | The Kotlin half of the test host: attach, taps, link taps and the read-back |
| `gradle/` | U-410 | The Gradle plugin `org.vexlang.ui`, which an app includes as a build from a copy under its `build/android` |
| `wrapper/` | U-410 | The Gradle wrapper scripts and jar that creating an app copies into `android/` |
| `proguard-rules.pro` | U-410 | The rules the code shrinker needs for the classes and methods JNI names |
| `tests/` | U-402 to U-404 | The backend's emulator tests, built by `tools/android-check.sh` |

The C half is compiled into the app's library by `vex build`, from the package's `[c.android]` section, beside the C runtime from `[c]`:

```toml
[c.android]
sources = ["platform/entry.c", "platform/android/jni/host.c", "platform/android/jni/backend.c",
           "platform/android/jni/test.c"]
libs = ["android", "log"]
exports = ["JNI_OnLoad"]
flags = ["-Wall", "-Wextra", "-Werror", "-Werror=deprecated-declarations",
         "-Werror=unguarded-availability"]
```

The Kotlin half isn't compiled by `vex`: the Gradle plugin adds `platform/android/kotlin` to the app's sources, so Gradle compiles it with the app's Kotlin, against the app's `compileSdk`, and shrinks it with the app's code.

**Proposal:** `entry.h` and `entry.c` move from `platform/ios/` to `platform/`, since both hosts drive the core through the same `vxui_entry` table. They stay out of `runtime/`, whose files every C runtime test links, since the table names `vex_start` and the other entry points only a program build has. iOS lists `platform/entry.c` in `[c.ios]`.

## The host (U-401)

### Start-up

The app's `MainActivity` is one line, as the template already has it:

```kotlin
class MainActivity : VexActivity()
```

`VexActivity` is a plain `android.app.Activity`: the app takes no AndroidX library, since at API 29 the platform has everything the host needs (edge-to-edge, window insets, back, colours and drawables through `Context.getColor` and `getDrawable`). Its companion object loads the library with `System.loadLibrary("app")` when the class is first used, so the library is loaded before the first `onCreate` and once per process. `JNI_OnLoad` caches the `JavaVM`, finds `org.vexlang.ui.Native` and registers its methods with `RegisterNatives`, so no `Java_` symbol is exported and the shrinker only has to keep that class's names (`proguard-rules.pro`).

`onCreate`:

1. Draws behind the system bars on every API level, as API 35 and later do anyway for apps targeting them: transparent status and navigation bars without contrast scrims, `layoutInDisplayCutoutMode` `ALWAYS` (`SHORT_EDGES` on API 29), and `setDecorFitsSystemWindows(false)` on API 30 and later or the `LAYOUT_STABLE`, `LAYOUT_FULLSCREEN` and `LAYOUT_HIDE_NAVIGATION` system UI flags on 29. The bars' icons are dark in light mode and light in dark mode (`WindowInsetsController.setSystemBarsAppearance`, or the `LIGHT_STATUS_BAR` and `LIGHT_NAVIGATION_BAR` flags on 29), set again when the night mode changes. Layout places content inside the safe area itself, as on iOS.
2. `Native.start(Ops.ABI, config)` once per process. The C half checks that the Kotlin half's generated `Ops.ABI` equals its own `VXUI_ABI` and stops with both versions otherwise, the platform contract's check against a stale build; then it records the main thread's `JNIEnv` and `ALooper`, calls `vex_start()` (which points standard output and error at logcat, tagged with the package's name, and runs the program's `main`, where `app(root)` registers the core's handlers and returns), registers the pump `timerfd` and the wake descriptor on the `ALooper` and pumps once. It returns whether the library is a debug build (`VEX_DEBUG`), which the backend's checks follow.
3. `setContentView(root)`, where `root` is the backend's view of id 0, a `VexRootView` filling the window, safe area included.

**The first frame.** The core attaches once the window has a size and insets. A one-shot `OnPreDrawListener` on the root does it: by the first draw the first traversal has measured the root and dispatched the window insets, so the host builds the environment, calls `nativeAttach`, applies the buffer the attach committed and returns `false`, which cancels that draw and runs the traversal again with the new views. The first frame shown is complete, and the window's background (the theme's, or the splash screen's) stays until then, as the launch screen does on iOS.

**The launch splash and the icon.** The template's launch looks the same as on iOS: the mark alone, centred, on the window's background, light or dark as the system is, until the first frame replaces it with nothing in between.

- On API 31 and later the theme (`values-v31/themes.xml`, on the application, so the launching activity has it) sets `windowSplashScreenBackground` to the window's background and `windowSplashScreenAnimatedIcon` to `drawable/splash_icon`, a vector of the mark alone. With no `windowSplashScreenIconBackgroundColor` the system draws no plate and shows the icon at 192 dp: the drawable spans a 288 dp canvas whose centre 192 dp circle shows, and the mark, 112 dp wide, fits inside it. A plain vector is used rather than an adaptive icon, whose background layer the system would draw as a plate.
- `VexActivity` sets an exit listener that removes the splash at once, so the system hands it to the app instead of fading it, and the first draw it waits for is the second traversal, which already holds the first frame's views.
- The launcher icon is an adaptive icon of vectors: the mark inside the 66 dp safe zone of the 108 dp foreground, a white background as the iOS app icon has, and a `monochrome` layer of the mark's outline for themed icons on API 33 and later. `minSdk` 29 always takes the adaptive icon, so no bitmap mipmaps ship.
- APIs 29 and 30 have no splash API; the window's background shows until the first frame.

The earlier template's icon layers were bitmaps whose foreground carried an opaque white 72 dp square behind the mark, and whose monochrome layer was that square filled. The splash icon used that foreground, so the splash showed the white square on the dark window, on every device, and a themed icon was a blank square.

**Approved:** the host lives in the package, as on iOS: Kotlin sources the plugin adds and the C half in `[c.android]`, which mirrors `[c.ios]`, not code in the app's `android/` folder. The app's activity stays one line that never changes, and a framework update changes the host with no edit to the user's project.

### Driving the loop from the main Looper

The C half drives the Vex loop with no Kotlin in the path, through the native side of the main `Looper`:

```c
// Runs the Vex tasks and timers that are ready and arms the timer for the
// next one; -1 means nothing is pending.
static void pump(void) {
    int64_t ms = core->poll();
    struct itimerspec t = {0};
    if (ms >= 0) {
        t.it_value.tv_sec = ms / 1000;
        t.it_value.tv_nsec = ms % 1000 * 1000000 + (ms == 0);
    }
    timerfd_settime(timer, 0, &t, NULL);
}
```

- **Pump timer.** A `timerfd` on `CLOCK_MONOTONIC`, registered with `ALooper_addFd(looper, fd, ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, ...)`. Its callback reads the expiry count and pumps; `pump` re-arms it with the delay `vex_poll` returns (a zero delay is armed as one nanosecond, since zero disarms it), and disarms it when nothing is pending.
- **Wake descriptor.** `vex_wake_fd()` (V-617), an epoll descriptor on Linux and Android, registered on the same `ALooper` the same way; its callback pumps, and `vex_poll` drains it. Isolate results, channel messages and `async fn` callbacks from C threads wake the loop with no polling.
- **Frames.** `request_frame` only records the request, since it is often called from an action, which runs on a Vex task's stack, where the Java runtime takes any call into Java for a stack overflow. At the end of every native call and pump, back on the main thread's own stack, the C half passes a recorded request to `Native.requestFrame()`, which posts one `Choreographer.FrameCallback` unless one is posted. The callback calls `Native.frame(frameTimeNanos)`, in which the C half pumps, calls `vxui_frame` with the time in seconds and pumps again, and returns the bytes the commit left in the patch buffer, which Kotlin then applies. `Choreographer` runs frame callbacks before the traversal of the same vsync, so the views the frame changed are measured, laid out and drawn in that vsync.

  **Temporary:** Java calls from Vex task stacks abort under ART's stack check, so the host hands frame requests to Java after each pump, on the main stack. This goes away once the runtime routes extern calls into a package's Android code through the thread's own stack.
- **Events** cross in `Native.event(...)`, which calls `vxui_send_event` and pumps before it returns, so a handler's tasks run in the same turn; the frame it requests runs at the next vsync.
- **Times** are all `CLOCK_MONOTONIC` seconds: `frameTimeNanos`, `System.nanoTime()` and `MotionEvent.getEventTime()` (in milliseconds) share that clock.

**Resizing.** Rotation, window resizing and folding change the root's size during a traversal. The root's `onMeasure`, when the size differs from the one reported, reports the new environment and calls `Native.frame` right away, applying the result before it measures its children, so the same traversal lays out the new frames and a rotation never shows one frame of the old layout, as the contract asks.

**Proposal:** frames come from `Choreographer`, posted only when the core asks, not from a callback that runs every vsync. An idle app gets no callbacks and no JNI crossings, which `tools/android-check.sh` checks as the iOS ticker test does.

### The shared buffers

Two direct `ByteBuffer`s over memory the C half owns, little-endian, are the only data path between the halves besides the arguments of the native methods:

- **Patches.** The backend's `apply` checks each buffer the core commits with the shared C decoder and copies it to the end of the patch buffer, so a crossing that commits twice (an attach, a frame with a replay) hands Kotlin both, in order, each with its own buffer header. The crossing returns the bytes used; Kotlin reads them after the call returns, so applying costs no call back into Kotlin. A commit outside a crossing, which the core doesn't make today, is handed to `Native.apply` at once.
- **Scratch** carries what goes with a call: the environment and locale, an event's text, a measurement's request and its answer.
- **Growing.** When a buffer doesn't fit, the C half allocates a larger one and calls `Native.setBuffers` before it writes, so Kotlin never reads freed memory; Kotlin asks for more scratch with `Native.reserve` before writing a long text.
- **Text** crosses as UTF-8 bytes in the scratch buffer, decoded with `Charsets.UTF_8`, since JNI's modified UTF-8 mangles characters outside the Basic Multilingual Plane. Measurement results come back as doubles written in the scratch buffer, so a measurement allocates no Kotlin objects.
- **References.** The host object and the buffer are the only global references. `JNIEnv` is the main thread's, cached in `start`; method ids are looked up once in `JNI_OnLoad`.

The native methods:

| Method | Called by | Does |
|---|---|---|
| `start(abi: Int, config: Int): Int` | `onCreate`, once per process | the version check, `vex_start`, the loop sources; returns flags |
| `attach(): Int` | the first pre-draw of a root, and `onResume` of an activity taking the window back | `vxui_attach` with the environment in scratch; returns the patch bytes |
| `environment()` | each change notice | `vxui_environment_changed` with the environment in scratch, and a pump |
| `frame(timeNanos: Long): Int` | the `Choreographer` callback, resizing | pump, `vxui_frame`, pump; returns the patch bytes |
| `event(id, kind, phase, flags, x, y, dx, dy, value, start, end, serial, timeNanos, textLength): Int` | the backend's listeners | `vxui_send_event` and a pump; returns the patch bytes, normally 0 |
| `reserve(size: Int)` | Kotlin, before writing a long text | grows scratch |
| `detach()` | `onDestroy` of the activity holding the window, and a newer activity's attach | `vxui_detach` |

The environment travels as doubles and bytes in scratch, in `vxui_environment`'s field order, with the locale after it.

The methods C calls back are `setBuffers`, `apply`, `requestFrame`, `measureText`, `measureControl` and `release`, static methods of `Native` whose ids `JNI_OnLoad` looks up once.

### Threading

Everything runs on the main thread, the one that called `vex_start` and the main isolate's. Android calls listeners, lifecycle methods, `Choreographer` callbacks and `ALooper` callbacks there. A factory or SDK callback that arrives on another thread posts to `Handler(Looper.getMainLooper())` before it calls in (U-108, Threading).

### The activity's lifecycle

- **One process, one program, one window.** The program and its element tree belong to the process, which starts the program once. Activities come and go around it: each attaches its root to the core while it holds the window, and only the native views are made for it. The app's state (`State`, stores, tasks) is the process's and outlives every activity.
- **The newest activity holds the window.** Android creates a new activity before it destroys the old one: a launch with `NEW_TASK | CLEAR_TASK`, a shortcut or a notification, a second instance in multi-window mode, or a configuration change the manifest doesn't declare. `Attachment` keeps the activity holding the window, compared by identity. An activity attaches at its first pre-draw: if another one holds the window, it detaches that one first (`Native.detach`, which drops the old root's views), then attaches its own root, and the core replays the tree into it (U-108, Detach, attach and teardown). The screen comes back as it was, with the same state.
- **Detach.** `onDestroy` detaches only when its activity still holds the window. The old activity's `onDestroy`, which comes after the new one attached, finds another owner and leaves the new attachment alone. An activity that loses the window and is shown again later (the newer one finished) takes the window back in `onResume`.
- **Configuration changes** don't recreate the activity: the template's manifest declares `configChanges` for orientation, screen size, smallest screen size, layout, keyboard, UI mode, density, font scale, locale and layout direction, so each change reaches `onConfigurationChanged` and becomes an environment change. A change it doesn't declare recreates the activity, which is the handover above.
- **Process death.** When Android ends a process in the background and later restores the activity, the program starts again from `main` and mounts a new tree; the state Android saves for views is ignored, since views hold no state of their own. Restoring app state is navigation's design (U-601).
- **Launch mode.** The template doesn't set one; apps that want one instance set `singleTask` themselves.

### The environment (U-405)

`VexActivity` builds the whole `vxui_environment` on each change notice and reports it only when a field or the locale differs from the last report:

| Field | Source | Change notice |
|---|---|---|
| `width`, `height` | the root's size in pixels over the density | the root's `onMeasure` |
| `scale` | `resources.displayMetrics.density` | `onConfigurationChanged` |
| `safe_*` | `WindowInsets.getInsets` of `systemBars()` and `displayCutout()` on API 30 and later; on 29 the stable insets combined with the display cutout's safe insets; in dp, physical edges | the root's `OnApplyWindowInsetsListener` |
| `keyboard` | the `ime()` inset's bottom less the bottom bar's, in dp; on API 29 the system window insets' bottom, which holds the keyboard, less the stable one | the insets listener; `WindowInsetsAnimation.Callback.onStart` (API 30 and later) first sends the `keyboard` event (id 0) with the target overlap, the animation's duration and the curve |
| `text_scale` | `TypedValue.applyDimension(COMPLEX_UNIT_SP, 16, metrics)` over 16 dp, which follows the non-linear font scaling of API 34 and later | `onConfigurationChanged` (`fontScale`) |
| `color_scheme` | `configuration.uiMode` night bits | `onConfigurationChanged` (`uiMode`) |
| `contrast` | `UiModeManager.getContrast()` above 0.5 on API 34 and later; standard before | `UiModeManager.addContrastChangeListener` |
| `direction` | `configuration.layoutDirection` | `onConfigurationChanged` |
| `phase` | `onResume` active, `onPause` inactive, `onStop` background | the lifecycle |
| `flags` | `VXUI_ENV_REDUCE_MOTION` when `ValueAnimator.areAnimatorsEnabled()` is false; `VXUI_ENV_BOLD_TEXT` when `configuration.fontWeightAdjustment` is above 0 (API 31 and later); the other two bits have no Android setting and stay 0 | a `ContentObserver` on the animator duration scale; `onConfigurationChanged` |
| locale | `configuration.locales[0].toLanguageTag()` | `onConfigurationChanged` (`locale`) |

The same fields reach the core as on iOS, and the same ones stop there for now: the keyboard overlap, contrast and flags have no getter until the work that uses them (U-518 for the keyboard), and the text scale doesn't scale fonts until U-501.

**Back.** A `back` event kind for id 0 joins `ops.def` (a minor ABI bump), as the [event model](events.md) specifies it. On API 33 and later the host registers one callback with the window's `OnBackInvokedDispatcher` while the core has `back` switched on for id 0, and unregisters it when it goes off, so the platform knows before a predictive back gesture starts whether the app will handle it; on API 34 and later the callback is an `OnBackAnimationCallback`, whose `onBackStarted`, `onBackProgressed` and `onBackCancelled` give the gesture's phases. `onBackInvoked` sends `back` with phase `ended`; the progress and the predictive animations are U-607's. Before API 33 the activity's `onBackPressed` sends `back` while it is on and otherwise calls the platform's, which finishes the activity. The template's manifest sets `android:enableOnBackInvokedCallback="true"`. With no handler, nothing is registered and the system finishes the activity as usual. iOS never sends `back`.

## The backend (U-402 to U-404)

### Views and the id table

The id table is an `Array<View?>` indexed by the id's index, beside an `IntArray` of the full ids for the generation checks, both growing by doubling. Each backend view is one of the layer's own subclasses, which holds its full id in a field, so a listener finds the id from the view it is given with no adaptor object per view and without `setTag` or `setId`, which belong to apps and to Android. `destroy` removes the view from its parent and clears its slot and those of its descendants; nothing else holds a view.

Views are created with a `ContextThemeWrapper` over the activity with the platform's `Theme.DeviceDefault.DayNight`, so every view follows light and dark and the device maker's text colours and accent, whatever theme the app gives its window. The theme exists from API 29, which is `package:ui`'s floor (`android-min = 29` in its `package.toml`, enforced by the Gradle plugin), so no older fallback is needed; the template's `Theme.App` uses the same parent.

**No Material Components.** The backend uses only the platform's own widgets (`android.widget.*`) and draws every look itself from Vex UI's styles, theme, tint and clip shape. The Material Components library (`com.google.android.material`) is not a dependency: in a release APK it was about three quarters of the size (Release size below), and its defaults (insets, minimum sizes, shapes, state layers) fought the core's styling. It may come back later as an opt-in package; nothing in the backend depends on it. AndroidX isn't a dependency either: the host's activity, insets and back are the platform's own (Start-up), and `tools/template-check.sh` fails if a release build brings any Material or AndroidX library. Either may come back as opt-in packages.

| Native kind | Android view | Created with |
|---|---|---|
| `container` | `VexContainer`, a `ViewGroup` that places children at their frames | no padding, `clipChildren` and `clipToPadding` off |
| `label` | `VexText`, a `TextView` | 16 dp, the `label` colour, no line limit, start alignment, end ellipsis, `includeFontPadding` off |
| `button` | `VexButton`, an `android.widget.Button` created with no style, its look drawn by the backend (Buttons below) | 16 dp title, no capitals, the `automatic` look, a 48 dp touch area |
| `image` | `VexImage`, an `ImageView` | `FIT_CENTER`, not clickable unless tap or long press is on |
| `textField` | `VexField`, an `EditText` | single line, `imeOptions` done, 16 dp, the `label` colour, the shared listeners |
| `scroll` | `VexScroll`, a `ViewGroup` with an `OverScroller` and edge effects on both axes | children placed relative to its content; the full behaviour is U-518's |
| `platform` | the registered factory's view (U-1102) | until factories exist, a `create` of it stops the program |
| `debugBadge` | `VexBadge`, a clipping `FrameLayout` holding a `TextView` rotated 45° as the band ([debug badge](debug-banner.md)) | not clickable or focusable, so touches reach the views below |

Every view gets the defaults `ops.def` lists in `create`. Text sizes are set in pixels (`setTextSize(COMPLEX_UNIT_PX, size * density)`), so the system font scale isn't applied a second time on top of the core's (U-501).

### Properties

| Property | Applied as |
|---|---|
| `text` | `setText`; for a field, dropped when the field's edit serial is past its `textSerial`, equal to what it shows, or while it has a composing region |
| `background` | `setBackgroundColor`; on a button the bottom layer of its drawn look, under the shape |
| `hidden` | `visibility` `INVISIBLE` or `VISIBLE`; the frame stays |
| `color` | `setTextColor` |
| `enabled` | `isEnabled` |
| `accessibilityLabel` | `contentDescription`, null when empty; a button's falls back to its title |
| `placeholder` | `hint` |
| `asset` | the drawable resource of that name in the app's `android/` project, else of the name lowercased with characters a resource name can't hold as underscores (`VexMark` finds `vexmark`), as iOS reads the asset catalogue of `ios/`; the assets pipeline replaces both (U-529) |
| `url` | stored; loading images from the network is U-527's |
| `textSerial` | stored on the field, for the `text` check |
| `selection` | `setSelection`, UTF-8 offsets turned into UTF-16 indexes and moved back to a character boundary |
| `fontSize`, `fontWeight`, `fontDesign` | One `Typeface` from the three, kept on the view: `Typeface.create(family, weight, italic)` with `sans-serif` for standard and rounded, `serif` and `monospace`, as the [debug badge](debug-banner.md) design maps them |
| `clipOutline`, `cornerRadius` | `VexOutline`, an outline provider giving the frame, a rounded rectangle of at most half the shorter side, the centred circle or a capsule, with `clipToOutline` while the case isn't `none`; Android rebuilds the outline when the size changes. A circle is always square, so the platform can clip to it from API 29 |
| `alpha` | `alpha` |
| `italic`, `fontFamily` | the same `Typeface`, from the family when one is installed |
| `lineLimit`, `truncation`, `textAlignment`, `selectable` | `maxLines`, `ellipsize`, `gravity` and `textAlignment`, `setTextIsSelectable` |
| `spans` | a `SpannableString`: `AbsoluteSizeSpan`, `TypefaceSpan`, `ForegroundColorSpan`, underline, strikethrough and a `ClickableSpan` per link, which sends `link` with the span's index |
| `borderColor`, `borderWidth` | stroked by `VexPaint`, the view's background drawable, along the clip outline |
| `shadowColor`, `shadowRadius`, `shadowOffset` | a `RenderNode` per view, the parent's to draw (Shadows below); offsets ignored, since Android places its light itself |
| `outline`, `outlineRadius`, `fill`, `strokeColor`, `strokeWidth` | a shape view, `VexShape`, drawn by `VexPaint` |
| `tint`, `buttonStyle`, `role`, `buttonRadius` | on a button, the drawn look (Buttons below) |

**Colours.** A fixed colour is `Color.valueOf(r, g, b, a, ColorSpace.get(EXTENDED_SRGB)).toArgb()`, clamped to sRGB, since views take 8-bit colours. A semantic colour resolves through the views' themed context, so the platform theme decides it in light and dark:

| Semantic | Android |
|---|---|
| `label` | `android.R.attr.textColorPrimary` |
| `secondaryLabel` | `textColorSecondary` |
| `tertiaryLabel` | `textColorTertiary` |
| `background` | `colorBackground` |
| `groupedBackground` | `label` over `background` at 4% |
| `surface`, `groupedSurface` | `label` over `background` at 6% in light, 10% in dark |
| `fill` | `label` over `background` at 12% in light, 18% in dark |
| `separator` | `label` at 12% opacity (`listDivider` is a drawable, not a colour) |
| `accent` | API 31 and later: the system's dynamic colour, `android.R.color.system_accent1_600` in light and `system_accent1_200` in dark. Before 31: the theme's `colorAccent`, the device maker's default accent |
| `onAccent` | white; `system_accent1_800` in dark on API 31 and later, so the title stays readable on the lighter dark accent |
| `error` | `colorError` (API 26) |
| `success`, `warning` | fixed green and orange pairs for light and dark, since the platform has no such colours |

The platform theme has no surface or fill colours, so those mix the theme's own text and background colours; they follow whatever the device maker sets for both.

Android views don't change colour by themselves when the night mode changes with the activity kept, as UIKit's dynamic colours do. The backend keeps, for each view, which of its colour properties are semantic (one small `Int` per view), and on a `uiMode` change it makes a new themed context for the new configuration and applies those colours again, before the environment is reported. That is what the views show, not app state, so the contract's rule against backend state holds; no frame is needed for colours, as on iOS.

### Buttons

A button is a `VexButton`, an `android.widget.Button` made with no default style (`Button(context, null, 0, 0)`), so it brings no background, padding, minimum size, capitals or elevation animator of its own. The backend draws its look as its background:

| Look | Content | Title |
|---|---|---|
| `automatic`, `filled` | a `GradientDrawable` of the shape in the tint | `onAccent` |
| `tinted` | the shape in the tint at 16% | the tint |
| `outlined` | the shape with a 1 dp stroke in the tint, no fill | the tint |
| `text` | nothing | the tint |
| `plain` | nothing | `label` |

- **The default.** `automatic` is `filled` on Android, as the core documents it, with 24 dp of padding at the sides and 40 dp of height; `text` has 12 dp at the sides; `plain` adds 12 dp at the sides and 6 dp above and below, and no minimum height.
- **Shape.** A clip shape on the button is its shape; else, for the looks with a shape, a rounded rectangle of `buttonRadius`, or a capsule when it is NaN, the platform's corner. `plain` with no clip shape uses its frame.
- **Colours.** The tint is `tint` when set, else `error` for the destructive role, else `accent`. A colour set with `color` replaces the title's. The background colour, when set, is the bottom layer, so `plain` with a background and a clip shape, as the template's round buttons are, draws a filled circle.
- **Press.** A press dims the whole button to 55% of its opacity at once, and its release fades it back over 150 ms with a `ViewPropertyAnimator` on its alpha, so the press stays within the button's own drawing and shape. The button reports no overlapping rendering, so the alpha applies to each thing it draws, with no offscreen layer. A press costs one frame and the fade one frame per interval for 150 ms, each changing only the view's alpha: no Vex call, no new display list. A `RippleDrawable` costed about 47 frames over 380 ms for a lone tap on a 120 Hz phone and drew its first frames late while the GPU prepared its shader; the platform has no public animator that runs on the render thread for a view's own properties (`ViewPropertyAnimator` lost its render thread path), so the fade is the cheapest feedback that still moves. The platform draws its own focus highlight. Disabled buttons draw their title, shape and background at 38%.
- **Touch area.** A button smaller than 48 dp on a side takes touches in an area grown evenly to 48 dp, while its frame and drawing stay as laid out, as iOS does at 44 points ([controls](controls.md), Touch area): a `VexContainer` whose child frames don't hold a touch going down gives the gesture to the topmost enabled button whose grown area does, at the nearest point of its frame. The area reaches only as far as the container's bounds, and a later sibling's frame takes the touch first.
- **Accessibility.** `Button`'s class name gives the button role; `contentDescription` is set explicitly, to `accessibilityLabel` when set, else to the title. Disabled buttons are read as disabled through `isEnabled`. The Android tree printout (`Dump.kt`, U-408) prints `traits=button` for it, as iOS does.

### Controls

The controls use platform widgets, styled from the tint like the button, with no Material Components (`Controls.kt`, `Pickers.kt`):

| Kind | Android widget |
|---|---|
| `toggle`, switch | `android.widget.Switch` with its title, `thumbTintList` and `trackTintList` from the tint; it fills the width offered |
| `toggle`, checkbox | `android.widget.CheckBox` with its title, `buttonTintList` from the tint |
| `slider` | `android.widget.SeekBar`, the range mapped onto integer steps (the step count, or 1,000 with no step), `progressTintList` and `thumbTintList` from the tint; it keeps the exact value it was given while it shows it |
| `stepper` | the title and two `VexButton`s (`outlined`, capsule) showing − and +, each disabled at its end of the range |
| `progress` | `android.widget.ProgressBar`: indeterminate for a spinner, `progressBarStyleHorizontal` for a bar, determinate or not; a ring drawn by the backend for a spinner with a value, which the platform lacks |
| `picker` | a `VexButton` (outlined) showing the selection and the `expand_more` icon, opening a `PopupMenu` with one checkable group; a row of `VexButton`s, the selected one filled, for segments; a `NumberPicker` with `displayedValues` for a wheel |
| `datePicker` | compact: a `VexButton` showing the moment as `DateFormat` formats it, opening `DatePickerDialog`, then `TimePickerDialog`; inline: `CalendarView` and `TimePicker`; wheel: `DatePicker` in spinner mode and two `NumberPicker`s for the hour and minute, since the platform has no public spinner style for `TimePicker` |
| `button` with content | a `VexContentButton`, a container drawing the look of a `VexButton` it keeps unshown as its background, under the views Vex places in it; put in the button's place when the core sets `content`, right after creating it |
| `menuButton`, `menu` | a `VexButton` opening a `PopupMenu`; any other view with a menu opens it on a long press. Sections are groups with dividers, nested menus `SubMenu`s, destructive titles in `error` |

Each control is a `VexControl`: one smaller than 48 dp on a side takes touches in an area grown evenly to 48 dp, as buttons do. Each reads its state to assistive technologies with `stateDescription` (API 30 and later): "on" or "off", the slider's value as a percentage, the stepper's value, "In progress" or the progress as a percentage.

**Icons** are vector drawables the Gradle plugin writes from the path data in `platform/android/icons/symbols.txt` (Material Symbols, outlined, Apache 2.0), one `vxi_<name>` per name of the shared set, with a keep rule for the resource shrinker. The whole shared set ships with every app for now, about 21 KB of path data; collecting only the names an app uses is a later step. An `Icon` measures as a square of its font's line height, or empty when the app has no drawable of its name, and is tinted with its foreground colour; a button's icon is a compound drawable at the start of its title, 6 dp before it, in the title's colour.

### Text input

`textField` and `textEditor` are a `VexField`, an `EditText` with no background drawable of the theme's:

- **Looks** are drawn by the field under its text: `automatic` a rounded box (8 dp) filled with `fill`, `bordered` a 1 dp outline in `tertiaryLabel`, either outlined 2 dp in the tint while focused; `borderless` and editors draw nothing and have no padding. 12 dp of padding at the sides and 10 dp above and below otherwise.
- **Settings** map onto `inputType` (`TYPE_CLASS_TEXT`, `NUMBER`, `NUMBER` with `FLAG_DECIMAL`, `PHONE`, the email and URI variations; the capitalisation flags; `AUTO_CORRECT` or `NO_SUGGESTIONS`; `TYPE_TEXT_VARIATION_PASSWORD` for a secure field; `MULTI_LINE` for an editor), `imeOptions` (the submit label, and no full-screen editor) and `setAutofillHints`.
- **Events** (U-404): a `TextWatcher` counts each edit the user makes and sends `textChange` with the text, the UTF-8 selection and whether a composition is open (`BaseInputConnection.getComposingSpanStart`), then `composition` while one is; selection moves within an edit are reported with it and not again. `onSelectionChanged` sends `selectionChange`, `onFocusChanged` `focus`, and the editor action `submit`, or without a handler hides the keyboard and takes the focus away. Text the core sends replaces the field's only when the core has seen every edit (`textSerial`) and no composition is open.
- **Focus** commands run once the buffer is applied, still applying, so they report nothing: `requestFocus` and `InputMethodManager.showSoftInput`, or `clearFocus` and `hideSoftInputFromWindow`. The root view is focusable in touch mode, so a field that gives up the focus never hands it to another field.
- **Decorations** (U-553) are drawn by the field over its padding, which grows to make room for them: the leading icon and text at the start, then from the end the reveal button, the clear button, the trailing icon and the trailing text, in `secondaryLabel`, icons at 1.25 times the text size with 6 dp between items, mirrored right to left. The clear button's room is kept while it is hidden, so the text never moves; it shows while the field is focused and holds text, and clears with `setText("")`, an edit like any other. Icons are the shared set's drawables (`close`, `visibility`, `visibility_off`). Touches on the buttons are taken by `onTouchEvent`, so they never move the caret; assistive technologies get them as the field's own accessibility actions. A revealed password is `TYPE_TEXT_VARIATION_VISIBLE_PASSWORD`, so no suggestions learn it, and switching the variation keeps the selection.
- **Composition ends** that leave the text as it was (`finishComposingText`, the focus leaving) reach no `TextWatcher`; the field's `InputConnectionWrapper` and `onFocusChanged` report them as `composition` ended.
- **Keyboard** (U-405): when the window's IME insets change, the host sends the `keyboard` event with the overlap above the safe area's bottom edge and a duration of 0.25 seconds, then reports the environment with the new overlap. The keyboard isn't animated with the frame yet.

### Scrolling

A `scroll` view is a `VexScroll` holding the platform's `ScrollView`, a `HorizontalScrollView`, or a `ScrollView` around a `HorizontalScrollView` for both axes, rebuilt when the axes change. Their one child is the content, a `VexContainer` measured at `contentSize`, which holds the views Vex places in the scroll view. `contentInset` pads the scroll views with `clipToPadding` off, so an offset of 0 is the content at rest inside its insets, and `showsIndicators` sets the scroll bars.

The platform scrolls and flings with no Vex work. While the app reads the offset (`scroll` switched on) a frame callback reports it at most once a frame; once no finger is down and the offset holds for a frame, `scrollEnd` reports where it came to rest. Offsets the backend sets, and those the platform's layout clamps to a new range, report nothing. `scrollTo` waits for the content's next layout when its size changed in the same buffer, and animates with `smoothScrollTo` when asked. `onDrag` and `interactive` keyboard dismissal hide the keyboard when a drag starts. Horizontal offsets count from the physical left in both directions, as on iOS.

### Release size

The template app, release build with R8 (`isMinifyEnabled`), signed, before (`main` at 5400288, with Material Components) and after, in bytes. "All ABIs" is the universal APK; "ARM64" packs only `arm64-v8a`, about what a phone downloads from a split; `gzip -9` of the APK stands in for the compressed download.

| Build | Before | After | Change |
|---|---:|---:|---:|
| All ABIs | 3,966,547 | 1,731,532 | −56% |
| All ABIs, `isShrinkResources` | 2,715,676 | 1,659,748 | −39% |
| ARM64 | 3,032,522 (gzip 1,313,049) | 793,411 (gzip 367,962) | −74% |
| ARM64, `isShrinkResources` | 1,777,555 (gzip 775,355) | 725,723 (gzip 333,158) | −59% |

The template's release build type turns on both shrinkers, `isMinifyEnabled` (R8) and `isShrinkResources`. Measured again from `main` at 4040d22, ARM64, signed: 805,699 bytes (gzip 371,881) with R8 alone, 742,219 (gzip 345,621) with resource shrinking too, −7.9%: `resources.arsc` 53,368 to 8,196, `res/` 78,285 to 65,770 compressed, signatures 13,447 to 10,665; `classes.dex` and `libapp.so` are unchanged. `tools/template-check.sh` builds the release APK and checks that it still holds `drawable/vexmark`.

ARM64 parts, after (before): `libapp.so` 435,968 (434,640), `classes.dex` 167,184 (929,952), `resources.arsc` 53,372 (1,096,268), `res/` 78,285 (357,483), signatures 13,442 (76,649). With `isShrinkResources`: dex 167,236 (377,848), `resources.arsc` 7,764 (534,120), `res/` 61,742 (260,810).

After that, what remained besides `libapp.so` was mostly AndroidX, so `androidx.activity` and `androidx.core` went too (main at c72a3c7 before, the platform-only host after; `libapp.so` is about 442 KB in both):

| Build | With AndroidX | Platform only | Change |
|---|---:|---:|---:|
| ARM64 | 797,507 (gzip 370,803) | 588,426 (gzip 272,778) | −26% |
| ARM64, `isShrinkResources` | 729,819 (gzip 335,971) | 584,218 (gzip 264,256) | −20% |
| All ABIs | 1,735,628 | 1,542,931 | −11% |
| All ABIs, `isShrinkResources` | 1,667,940 | 1,534,627 | −8% |

`classes.dex` went from 167,240 to 34,664 bytes, `resources.arsc` from 53,372 to 3,096, `res/` from 78,285 to 65,770 and the signature files from 13,439 to 4,477. The APK is now `libapp.so` and about 140 KB besides.

Start and memory on a Samsung SM-S938B (API 37, dark mode), the ARM64 APK without `isShrinkResources`, each freshly installed: cold start is `am start -W` after `am force-stop`, hot start `am start -W` after the home key, median of 10 `TotalTime`s; memory is `dumpsys meminfo` total PSS two seconds after the last cold start.

| | Before | After |
|---|---:|---:|
| Cold start | 116.5 ms (two runs: 116.5, 116.5) | 109 ms (two runs: 108.5, 109) |
| Hot start | 17.5 ms | 17 ms |
| PSS | 66.7 to 67.1 MB | 63.8 to 64.9 MB |

### Applying a buffer and frames

`apply` reads the patch buffer record by record, with the numbers from the generated `Ops.kt`; the C half has already checked each buffer with the shared decoder, so Kotlin reads only well-formed records and checks what needs the id table (live ids, kinds, parents). It applies each record in order with the backend's `applying` flag set, so listeners send nothing. It runs inside the `Choreographer` callback, before the traversal of the same vsync, so the screen shows all of a frame or none of it. Android has no implicit animations to turn off.

A `frame` record stores the rectangle on the view, in pixels: each edge times the density, rounded, which is exact since layout put the edges on the pixel grid. Containers never decide anything: `onMeasure` measures each child exactly at its stored size and takes its own size from its own frame, and `onLayout` places each child at its stored rectangle. A child that asks for layout (a `TextView` whose text changed at the same size) goes through the normal `requestLayout` path, and the traversal of that vsync applies the same stored frames again, which costs a pass over the changed branch and no decisions. The root's frame is the window's.

**Approved:** containers let `requestLayout` through instead of absorbing it, and the platform contract says so. Absorbing it would leave a `TextView` that changed text at the same size with its old line layout, unless the backend measured and laid out that view itself on every `set text`; the traversal does exactly that, once per vsync, at the frames Vex gave.

Malformed buffers, a record for an id that isn't live with its generation, a `create` of a live id, an `insert` into a kind that takes no children, and an anchor that isn't a child of that parent stop the program in every build, naming the record. A record of an op, kind or property the backend doesn't know stops debug builds and is skipped in release builds. Stopping is an `IllegalStateException` with the record in its message, which ends the process with the message in logcat.

### Measuring (U-403)

**Text** is measured by a sizing `VexText` the backend keeps off screen, set up exactly as a drawn label by the same function: the typeface and pixel size from the request (the system families above, or the interned family when the app bundles a font of that name, U-501), `maxLines` from `line_limit`, end ellipsis, `includeFontPadding` off. It is measured with `MeasureSpec.AT_MOST` of the request's width in pixels when `wraps` is 1, else `UNSPECIFIED`, which gives the widest line's width and the height; the line count, `getLineBaseline(0)` and the last line's baseline come from its `Layout`. Pixels are divided by the density. An empty text measures zero wide and one line high, as on the other backends. Since the answer comes from a `TextView`, a label given that frame draws the text it measured with no ellipsis; the emulator tests check it against labels on screen.

**Controls** are measured on one sizing instance per kind, reset to the defaults and given the `set` records of the description: `measure` with `AT_MOST` of the proposal on each axis, or `UNSPECIFIED` where a length is negative. A field answers the width offered when there is one, and its fitting width otherwise; an image its drawable's size in dp, or for a `url` the proposal, as the other backends do.

Both cross from C to Kotlin once per measurement the core hasn't cached, inside the frame's crossing: the C half writes the request into scratch, calls `Native.measureText` or `Native.measureControl`, and reads the doubles back.

**Text layout is cached.** A label's `PrecomputedText` comes from a cache of 256 entries keyed by the text and checked against the view's `textMetricsParams`, so the sizing view and the label it sizes lay the text out once, and re-rendering an unchanged text lays out nothing.

### Shadows

A shadow is a `RenderNode` kept on the view, its outline the view's clip outline, its background's, or that of a single child filling it, with elevation equal to the radius and the shadow colours set on it. The parent draws it before the child, between `enableZ` and `disableZ`. Elevation on the view itself would also draw the shadow, but it reorders siblings by their Z, which the tree's order must decide. The outline comes from a provider, so no offscreen layer is drawn.

### Events and text fields (U-404)

`event` records switch listeners on and off on the view; one listener object of each type serves every view and finds the id from the view's field.

- **Tap and long press.** `setOnClickListener` and `setOnLongClickListener`, which keep Android's own touch handling, pressed state, accessibility actions and cancellation inside scrolling containers; the innermost clickable view consumes the touch, so a button inside a tappable row wins. A shared `OnTouchListener` that never consumes records where the touch went down, for `x` and `y`, and after a long click reports the `changed`, `ended` and `cancelled` phases of the same press.
- **Text fields.** `VexField` overrides `onTextChanged` and `onSelectionChanged` (`textChange`, `selectionChange`), and a shared `OnEditorActionListener` (`submit`) and `OnFocusChangeListener` (`focus`) serve every field. Edits made between `beginBatchEdit` and `endBatchEdit`, which input methods use, are sent as one `textChange` from `onEndBatchEdit`. The composing region (`BaseInputConnection.getComposingSpanStart`) gives `composition` and the composing flag on `textChange`.
- Nothing is sent while `applying` is set, so programmatic text, selection and focus changes never come back as events.
- Each user edit increments the field's edit serial, sent as `serial`; a `set text` with an older `textSerial` is dropped ([event model](events.md), No echo loops).
- UTF-16 indexes become UTF-8 byte offsets before they are sent; text crosses in scratch.
- Platform views made by a package's factory (U-1101, U-1102) never get the shared listeners; the factory reports through its host object's `emit`.

## Building an app

For each variant the Gradle plugin calls once (V-408):

```
vex build --gradle <app> -o <jniLibs> --abis arm64-v8a,armeabi-v7a,x86_64 --min-os <minSdk> --build-type <name> --lib-name app
```

which writes `<jniLibs>/<abi>/libapp.so` for each ABI asked for (`android-arm64`, `android-armv7` and `android-x64`), rewrites only what changed and removes ABIs no longer asked for. The ABIs are Android Studio's `android.injected.build.abi` when it sets them, else all three. A build type whose name contains `debug` is a debug build; release builds send standard output and error to logcat only when `[app]` has `release-logs = true`. The library holds the program, the Vex runtime, the C runtime of `package:ui` from `[c]` and the JNI half from `[c.android]`, links `liblog` and `libandroid`, and exports `JNI_OnLoad` with the entry points every shared build exports. `--lib-name app` keeps the name `libapp.so`, so the host loads it by a fixed name whatever the package is called. Vex code tells Android apart with `os.target == .android`. 32-bit x86 isn't built: emulators on Intel machines run x86-64 images, and no supported phone uses it.

What V-400 has to do for this, which the language backlog holds:

- the three targets, compiled with the NDK's clang for `<cpu>-linux-android<api>` with the API level from `--min-os`, against the NDK's sysroot, as a shared library with `-Wl,-soname,libapp.so` and 16 KB page alignment (`-Wl,-z,max-page-size=16384`), which Google Play requires of apps targeting API 35 and later;
- finding the NDK: `$ANDROID_NDK_HOME`, else the newest `ndk/<version>` in the Android SDK (`$ANDROID_HOME`, `$ANDROID_SDK_ROOT`, the default SDK folder), with an error naming where it looked;
- `[c.android]` and per-target sections such as `[c.android-arm64]`, with `libs`, `flags` and `exports`, and `os.target == .android`;
- libraries left unstripped, with debug information in debug builds, so Gradle strips them and keeps `native-debug-symbols.zip` for crash reports;
- print, panics and the program's stop messages written to logcat on Android, since a process started by Android has nowhere to send standard output. `vex_start` does this, a line at a time under the library's name, so the host sets up nothing for it.

The library is built for only the ABI of the device being built for when Android Studio or `vex run` says which (`android.injected.build.abi`, which Studio passes), and for all three otherwise.

## The Gradle project (U-406, U-410)

The `android/` folder is written once when the app is created, committed and owned by the user from then on, as [app commands](tool.md) decides (Native projects). The template already has it; this phase makes it build:

```
android/
  settings.gradle.kts      includes app; copies the plugin found through vex.properties into build/android and includes it
  build.gradle.kts         moves Gradle's build folders to the app's build/android; loads the plugin
  gradle.properties        VEX_TEMPLATE_VERSION, JVM arguments
  gradle/wrapper/gradle-wrapper.properties  the pinned Gradle version and its checksum
  gradlew, gradlew.bat, gradle/wrapper/gradle-wrapper.jar   git-ignored; written by vex
  app/build.gradle.kts     namespace, applicationId; applies org.vexlang.ui
  app/src/main/AndroidManifest.xml  the activity, configChanges, adjustResize
  app/src/main/kotlin/<id>/MainActivity.kt  class MainActivity : VexActivity()
  app/src/main/res/        strings, theme, launch splash, adaptive launcher icon
  vex.properties           git-ignored; written by vex for this machine
  local.properties         git-ignored; sdk.dir, written by vex when missing
```

### vex.properties and local.properties

`vex build --gradle` (and until it exists the extension's `vex build --config-only`, which `vex run` runs too) writes `android/vex.properties`, which nothing else writes and nobody edits:

| Key | Holds |
|---|---|
| `vex.sdk` | the toolchain's folder, holding `bin/vex` |
| `vex.ui` | `package:ui`'s folder, where the plugin, the Kotlin host and the wrapper are |
| `version.name`, `version.code` | from `package.toml`'s `version`, as `1.0.0` and `1` from `1.0.0+1` |
| `sdk.min`, `sdk.target`, `sdk.compile` | the resolved API levels ([platform versions](platform-versions.md)) |
| `ndk.version` | the NDK `vex` compiles with, so Gradle strips the libraries with the same one |

It also writes `android/local.properties` with `sdk.dir` when that file is missing, as Android Studio does, so a command-line build finds the SDK; a `local.properties` the user or Studio wrote is left alone.

**Gradle wrapper.** The template pins the Gradle version, the `bin` distribution, in `gradle-wrapper.properties`, committed, with `distributionSha256Sum` set to the checksum Gradle publishes for it, so the wrapper refuses any other download. The wrapper scripts and jar are kept out of the app's repository by its `.gitignore` and written by `vex` beside them from `package:ui`'s `platform/android/wrapper/`, the same three files for every app, whose jar the template check compares with the checksum Gradle publishes for that version. `vex build --config-only`, and so `vex run`, copies them.

### The Gradle plugin

`packages/ui/platform/android/gradle/` holds one plugin, `org.vexlang.ui`, written in Kotlin against the Android Gradle plugin's public API. The template's `settings.gradle.kts` finds it through `vex.ui`, copies its build scripts and sources into the app's `build/android/vex-gradle/`, refreshing only files that changed, and includes that copy as a build.

**Read-only SDK.** A build never writes into `package:ui` or the toolchain, so both can be installed read-only: the plugin's own build, its `.gradle` and `.kotlin` folders included, happens in the copy under the app's build folder; the plugin's tasks write only under the app's `layout.buildDirectory`; caches are Gradle's, under the Gradle user home. The Kotlin host, the keep rules and the wrapper are only read. The check builds an app against a copy of `package:ui` made read-only with `chmod -R a-w`.

**The Android Gradle plugin** is pinned in one place, the plugin's `build.gradle.kts`, as a dependency of the plugin: the template loads `org.vexlang.ui` in its root `build.gradle.kts` and applies `com.android.application` without a version, so an app builds with the version the framework's Kotlin was compiled against. The version is the newest stable release that both the pinned Gradle and the current stable Android Studio support (BACKLOG, Decisions log); a framework release that raises it raises the Gradle wrapper with it when needed.

Applied from `app/build.gradle.kts`, the plugin:

- **Offers the `vex` extension**, read from `vex.properties` when the plugin is applied, so the `android {}` block can use it: `vex.versionName`, `vex.versionCode`, `vex.minSdkVersion`, `vex.targetSdkVersion` and `vex.compileSdkVersion`. A missing file fails the build with "android/vex.properties is missing: run vex build --config-only once". A literal in the build file in place of any of them wins; a `minSdk` below `sdk.min` fails the build naming the floor, as platform versions requires.
- **Builds the Vex library** with one task per variant, `vexBuild<Variant>`, which runs `"$vex.sdk/bin/vex" build` for each ABI as above (debug variants as `vex run` builds, release variants as `vex build` does) and is registered as a generated `jniLibs` folder of the variant, so Gradle packages, strips and signs the libraries. The task always runs and `vex` decides what is out of date, as the Xcode phase does; its output under `build/android/app/vex/<variant>` is rewritten only when it changes. Compile errors are printed in Gradle's output with their file and line.
- **Adds the host**: `platform/android/kotlin` as a Kotlin source folder of every variant, no library dependencies, since the host uses only platform classes, and `proguard-rules.pro` as a rules file of every build type.
- **Keeps the drawables found by name.** An image's drawable is looked up by name with `Resources.getIdentifier`, from a name in the Vex code, which the resource shrinker can't see. One task per variant, `vexKeep<Variant>`, lists every drawable in the app's own resource folders in a generated `raw/vex_keep.xml` (`tools:keep="@drawable/vexmark,..."`), so the shrinker keeps them and drops the file itself. Libraries' drawables are shrunk as usual. Without it the template's release APK loses `drawable/vexmark` and the image draws nothing.
- **Sets `ndkVersion`** from `ndk.version`.

Gradle's outputs stay out of `android/`: the template's `build.gradle.kts` puts every project's build folder under the app's `build/android/`, so the debug APK is `build/android/app/outputs/apk/debug/app-debug.apk`, which `vex build --target android --format apk` copies to `build/android/<name>.apk` (tool.md). `vex run` installs it with `adb install -r` and starts it with `adb shell am start -n <id>/.MainActivity`.

The same project builds without `vex` once `vex.properties` exists: `./gradlew assembleDebug` in `android/`, or Run in Android Studio, runs the same plugin.

**Proposal:** the Kotlin host is compiled as part of the app module, not published as an Android library. A library module would need its own module and publishing step in the plugin's build; source folders need neither, and the code shrinker sees the host with the app.

**Template.** U-410 makes the template's `android/` build: `MainActivity` loses its comment saying the project doesn't build, `vex build --config-only` writes the wrapper files and `local.properties`, and `tools/template-check.sh` builds the debug APK when the Android SDK and the NDK are installed and checks that it holds `libapp.so` for each ABI and the host's classes. `VEX_TEMPLATE_VERSION` stays 1, since no app was ever created from a template whose Android project built.

**Signing and bundles** are U-407's: release builds sign with the upload key named by `signing.toml` or the `VEX_ANDROID_*` variables, which the plugin turns into a signing configuration, and `bundleRelease` gives the `.aab`.

## Testing

### The backend's tests

`tools/android-check.sh` builds a test app from `platform/android/tests/` with the same plugin, installs it on an emulator (`VEXUI_EMULATOR`, else the one running), starts it with `adb shell am start -W` and reads the results from logcat, as `tools/ios-check.sh` reads the simulator's console. Like the iOS tests, they:

- encode patch buffers with the runtime's writer, apply them through `vxui_attach` and the frame path on a real window, and check the Android views (classes, texts, colours, frames, order) and the tree `Dump.kt` prints;
- compare measurements with `TextView` and control sizes on screen;
- run the counter example: the real core's first frame, laid out from Android's measurements, reaches the views, and taps re-render;
- check that a timer and a worker isolate's message re-render with no touch, and that a settled app stops calling `vex_poll`;
- report environment changes made with `adb shell cmd uimode night yes`, `settings put system font_scale`, rotation and the keyboard.

They stay out of `tools/check.sh`, which runs on any machine.

### The view tests (U-408)

View tests run on a phone, not an emulator. `vex test --device <serial>` builds the project's tests with `vex test --archive` for the phone's ABI, links each into `libapp.so` with the NDK, and makes a host project from the app template in `build/android-test`, whose `vex.properties` names the prebuilt libraries in `vex.libs` so the plugin copies them instead of running `vex build`. It installs the debug APK with `adb -s`, starts it, streams the logcat tag the runtime writes standard output under, the package's name, which carries `vex test`'s own output, and uninstalls the app when the module ends.

The host knows a test library by its missing `start` entry. It then runs `vex_test_main` on a thread of its own with a 16 MB stack, so the tests' tasks don't run on the main thread's stack, which ART checks. Every call into the views is sent to the main thread through a pipe on its `ALooper`, and the test thread waits for it; events the views send while a test runs are queued and delivered on the test thread. The exit status is printed as the same note iOS prints; the runner stops the app once it reads it.

`ViewTester` attaches the Android backend instead of the headless one, and `printout()` reads the tree back through `Dump.kt`, after laying out what the frame ops asked for, so a test comparing a printout passes or fails the same way on all three backends.

## Alternatives

| Option | Why not chosen |
|---|---|
| The host in the app's `android/` folder | A second copy of start-up code per app, versioned with the template rather than with the backend it calls; a fix would need every app's project patched. |
| The JNI half as its own library, built by the Gradle plugin with the NDK | A second compile path and a second place that has to find the NDK. One library built by `vex` is what iOS does for debug builds; splitting the host out for hot reload on Android (U-1005) is a build change only, since the host already calls the core through `vxui_entry`. |
| Decoding in C and calling Kotlin once per record | A JNI crossing per record; the contract settled one crossing per frame with Kotlin reading the patch buffer. |
| A `Choreographer` callback every vsync | Callbacks and crossings while idle; frames are posted only when requested. |
| Pumping from a Kotlin `Handler` | A JNI crossing for every timer; the `timerfd` and the wake descriptor on the native `ALooper` cost none. |
| Text measured with `StaticLayout` directly | It has to repeat every `TextView` setting by hand and drifts from what the view draws at line limits and with fallback line spacing; the sizing `TextView` is right by construction, as the sizing label is on iOS. |
| `MaterialButton` and the Material Components library | First built that way. The library was about three quarters of the release APK (about 1 MB of `resources.arsc` and 700 KB of dex against 340 KB of `libapp.so`), its insets, minimum size and shape fought the core's clip shapes (the press highlight drew a pill inside round buttons), and its look overrides the device maker's. Platform widgets cost nothing and follow the device; the looks are drawn by the backend instead. |
| Absorbing `requestLayout` in containers | Leaves text views with stale line layouts unless the backend lays them out itself on every change; letting it through applies the same frames once per vsync. |
| A library module for the host, published as an `.aar` | Needs its own module in the plugin's build and a release process for the `.aar`; source folders compiled with the app need neither. |
| Committing the Gradle wrapper jar into each app | The template's `.gitignore` already keeps it out, so apps don't carry a binary; `vex` writes it with the other generated files. |

## Language features used

- `vex build --shared` with `vex_start`, `vex_poll` and `vex_wake_fd` (V-616, V-617); `--min-os`; a dependency's `[c]` section with `exports` (V-614, V-500); path dependencies (V-611).
- `VEX_DEBUG=1` on package C sources in debug builds.
- Plain `fn` callbacks kept by C and `extern struct`s, through the existing runtime; nothing new on the Vex side.

## Language features missing

For `../VEX/BACKLOG.md`. V-400 landed in vex-lang 2ace86f: the three targets through NDK r30, `--shared` with its soname, 16 KB pages and only the entry points and `[c]` exports, `[c.android]` and per-target sections, `os.target == .android`, the general TLS model, standard output and error to logcat, and unstripped debug builds. The template's app built with it runs on a phone (API 37, arm64). Still to come:

- **TLS and cryptography on Android (V-406).** `vex:net` TLS fails and `vex:crypto` doesn't build for Android, so `https` images (U-527) wait for it.
- **`vex test --target android-<abi> --shared` (V-407)** with `vex_test_main`, as for iOS, for U-408.
- **Hot reload on Android (later, U-1005).** A reloadable build for Android that keeps the JNI half in its own library and swaps `libapp.so` from the app's files folder.

## Open questions

- **Opt-in AndroidX.** An app can still add AndroidX libraries itself (with `android.useAndroidX=true` in its `gradle.properties`); whether `package:ui` should offer packages built on them is open. Lists don't need it: Android lists are the backend's own `VexListView`, with `RecyclerView` only as a gated fallback behind the same interface ([performance](performance.md), Large lists, The Android recycler).
- **Material as an opt-in package.** A later package could bring Material looks for apps that want them, as a style, without the backend depending on it.
- **Asset lookup.** Drawable resources by name need `Resources.getIdentifier`, which Android discourages; the plugin's `vexKeep` task keeps them from the resource shrinker. U-529's pipeline may replace both platforms' lookups sooner than planned, with a table of resource ids the shrinker sees.
- **Several windows.** Whether a second `VexActivity` should take over the window (as proposed) or the template should default to `singleTask`.
- **NDK floor.** Which NDK major the toolchain check (U-1210) requires; this design needs only one with API 29 sysroots and 16 KB page support, r27 or later.
