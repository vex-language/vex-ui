# Add to app

Status: proposed (2026-12-08). U-1218 to U-1233.

Vex UI inside apps that already exist: one Vex screen in a UIKit or Android app, a whole Vex app hosted by one, and the same inside an app built with a framework that draws its own pixels. This doc fixes how a host gets the Vex code (one dependency, built by `vex build`), the host API, several Vex roots alive at once, typed messages between host and Vex, lifecycle, the runtime's cost to the host, theming, hot reload, DevTools and tests. New public API is listed at the end for approval; choices open for review are marked **Proposal**.

## Goals

- **One dependency, one line of code.** The host adds one Swift package or one Gradle dependency and opens a screen with one call. No changes to the app delegate or `Application`, no plugin registration, no build scripts, no engine to create, cache or warm up, no extra Maven repository, no CocoaPods.
- **Native in the host.** Vex screens are UIKit and Android views, so they inherit the host's tint, theme, light and dark, fonts and accessibility settings, and join the host's navigation stack instead of drawing a copy of it.
- **Cheap to have.** The runtime starts once per process in milliseconds, does nothing while every root is hidden, and adds only compiled code to the host.
- **Typed both ways.** Messages and arguments are `Codable` Vex types with generated Swift and Kotlin twins; a mismatch is a build error, not a crash.
- **The same tools.** Hot reload, DevTools and `vex test` work while the Vex code runs inside the host.

## Scenarios

| | What the host does | Vex side |
|---|---|---|
| 1. One screen | Pushes or presents a `VexViewController`, starts a `VexActivity` or adds a `VexFragment`; or puts a `VexView` in a layout | An entry that returns a screen |
| 2. A full app | Same types, entry `main`; opens and closes it like any screen | `app(root)` with its own stacks, tabs and stores |
| 3. Inside a drawing-engine app | One call in the host framework's language opens a Vex screen on top; an embedded view where sensible | Unchanged |

Scenarios 1 and 2 are the same mechanism: a *root* is one entry mounted in one host container. A full app is a root whose entry is `main`.

## Entry points

The Vex program declares its entries in `main`. `app(root)` stays the entry named `main`; `entry` adds named ones:

```vex
fn main() {
    app(Shop())                                         // entry "main"
    entry("checkout") { (args: CheckoutArgs) in Checkout(order: args.orderId) }
    entry("profile") { Profile() }
}
```

- `entry<A: Codable>(name: string, build: fn(A) -> View)` and `entry(name: string, build: fn() -> View)`. Names are strings, not type names, so obfuscation (U-1215) can't break them. A duplicate name is a runtime error at start in debug and a build error once the language can list entries (V-930).
- An entry's closure runs once per root, when the root mounts. Arguments are decoded with `Codable`; a host that passes the wrong shape gets a typed error from the host call, never a half-built screen.
- A program built as an app keeps working unchanged: its entry is `main`.

## Building the dependency

A *module* is a Vex project built for a host. Module projects go through the framework's extension as apps do: a `[module]` table in `package.toml` claims the project, as `[app]` does (vex-lang V-929 widens V-515's claim to `[project] tables = ["app", "module"]`), so `vex build`, `vex run`, `vex test` and `vex clean` are handed to the extension. `vex new --module` (an extension template flag), the `--format package|xcframework|aar` values and `vex run --attach` are the extension's, not built-ins. Any app project can also be built as a module; `vex new --module <name>` (V-515 template flag) makes a project with only `lib/`, `test/` and a `package.toml` holding `[app]` and `[module]`, and no `ios/` or `android/` folders.

```toml
[module]
name = "ShopVex"            # Swift module, Gradle artifact and library name
group = "com.example"       # Maven group
```

**The extension's flags, on the claimed `build`:**

```sh
vex build --target ios --format package [--debug | --release] [--out <dir>]
vex build --target ios --format xcframework [--debug | --release] [--out <dir>]
vex build --target android --format aar [--debug | --release] [--out <dir>]
```

| Format | Output in `build/` | For |
|---|---|---|
| `package` | `ios-package/`: `Package.swift`, `ShopVex.xcframework` (device and simulator slices), the Swift API as source, the generated message types | Swift Package Manager, local or published from CI to a git repository |
| `xcframework` | `ios-xcframework/ShopVex.xcframework` and `ShopVexAPI.swift` | Hosts that link frameworks by hand or use another dependency manager |
| `aar` | `android-aar/`: a local Maven repository with `com.example:shopvex:<version>`, its `.module` metadata and its POM | Gradle, `implementation(...)` |

- `--format` already chooses between `aab` and `apk` (tool.md, Building for the stores), so a host format is one more value, not a new flag.
- **Both variants by default.** Without `--debug` or `--release` the output holds the debug and the release build, and the host's build configuration picks one: on Android through Gradle module metadata variants keyed by build type, so one `implementation` line covers debug and release and other build types fall back by `matchingFallbacks`; on iOS through linker settings conditioned on the configuration in `Package.swift`. `--debug` builds only the debug variant, for the edit loop. A release archive that would link the debug variant is a build error. **Proposal**, with a spike first (U-1219): if per-configuration linking of a binary target proves unreliable in Xcode, the fallback is two packages, `ShopVex` and `ShopVexDebug`, which is still one line to switch.
- **Everything inside.** The XCFramework holds the program, the C runtime, the iOS layer and the packages' native code; Swift and Maven dependencies declared by packages (U-1104) become dependencies of the generated `Package.swift` and POM, so they resolve transitively. The Kotlin host of `package:ui` is inside the AAR; nothing is fetched from a framework-specific repository.
- **The Swift API ships as source** in the package, compiled by the host's own Swift compiler, so there is no Swift module stability problem across Xcode versions.
- **Names that don't collide.** The library is `libshopvex.so` and the framework `ShopVex`, never the app template's `libapp.so` or `App.framework`, and every Objective-C class and C symbol stays under the `VX` and `vxui_` prefixes with hidden visibility, as release hardening already requires (U-1211).
- **Platform floors.** The module keeps the SDK's levels ([platform versions](platform-versions.md)). A host whose minimum is lower links it anyway: the AAR's manifest is merged with `tools:overrideLibrary`, which the integration guide gives, and the Swift package declares the floor with `@available`; on an older system `VexRuntime.isSupported` is false and every open call returns an error the host shows a fallback for. **Proposal**: this is the one place the window rule bends, and only for hosts; the Vex code itself never runs below the floor.
- **One module per process.** One process holds one Vex runtime. Two teams' Vex features ship as one module: a module package that depends on both, each team's entries prefixed by its package. Linking two Vex modules into one host is a load-time error naming both libraries (V-931).

## Integration steps

**iOS**

1. In the module: `vex build --target ios --format package`.
2. In Xcode: Add Package Dependencies, Add Local, choose `build/ios-package` (or the git URL CI publishes it to); add the `ShopVex` product to the app target.
3. In code:

```swift
import ShopVex

navigationController?.pushViewController(VexViewController(entry: "checkout", arguments: CheckoutArgs(orderId: 42)), animated: true)
```

**Android**

1. In the module: `vex build --target android --format aar`.
2. In `settings.gradle.kts`: `maven { url = uri("../shop/build/android-aar") }`; in the app's `build.gradle.kts`: `implementation("com.example:shopvex:1.0.0")`.
3. In code:

```kotlin
startActivity(VexActivity.intent(this, entry = "checkout", arguments = CheckoutArgs(orderId = 42)))
```

## The host API

Swift module `ShopVex` (the module's name; the types are the same in every module):

| Type | What it is |
|---|---|
| `VexViewController(entry:arguments:)` | A `UIViewController` showing one root; push, present, add as a child, put in a tab |
| `VexView(entry:arguments:)` | A `UIView` showing one root, for a part of a layout; sized by Auto Layout, or by its content when `sizing = .content` |
| `VexScreen(entry:arguments:)` | A SwiftUI `View` wrapping `VexViewController` |
| `VexRuntime` | `isSupported`, `start()` (optional; the first root starts it), `stop()`, process-wide messages |

Kotlin package `org.vexlang.ui`:

| Type | What it is |
|---|---|
| `VexActivity.intent(context, entry, arguments)` | The existing host activity, started on one entry |
| `VexFragment.of(entry, arguments)` | An AndroidX `Fragment` showing one root |
| `VexView(context, entry, arguments)` | A plain `View` for layouts, also usable from XML with `app:entry` |
| `VexContent(entry, arguments, modifier)` | A Compose function wrapping `VexView` |
| `VexRuntime` | As on iOS |

- **Proposal: AndroidX only where needed.** `VexActivity` and `VexView` need no AndroidX, as today. `VexFragment` and `VexContent` live in a second artifact, `com.example:shopvex-androidx`, generated beside the first, so a host without Compose pulls no Compose. The alternative, one artifact depending on AndroidX Fragment and Compose, costs every host those libraries even when unused.
- **Results.** A root can end with a value: `let picked: Color? = try await VexViewController.present(entry: "picker", from: self)` on iOS, and `VexActivity.contract<Color>("picker")` with the Activity Result API on Android.
- **Main thread.** The API is `@MainActor` in Swift and `@MainThread` in Kotlin; `send` from any thread hops to the main thread.
- The root's sizing, background (transparent by default for `VexView`) and safe-area handling are properties of the container, never global settings.

## Navigation inside the host

- **Joining the host's stack.** A `VexViewController` pushed onto a `UINavigationController` whose entry's root is a `NavStack` pushes the stack's screens onto the host's controller, under the host's bar, with its back button and swipe; popping back past the first Vex screen returns to the host's screen. iOS doesn't allow a navigation controller inside another one, and a second bar drawn inside the screen is what people notice first. Presented modally, the same entry gets its own `UINavigationController`.
- **Android.** Inside a `VexFragment` or `VexView`, the root's `back` handler registers an `OnBackPressedCallback` with the host activity's dispatcher while the root wants back, so the predictive back gesture still knows in advance; with no handler the host handles back.
- **Tabs.** A full app's `TabView` inside a host's tab bar is the host's choice: the Vex tabs show as nested tabs. The host can instead open one entry per host tab, all sharing the program's stores.
- **Closing.** Vex calls `host.close(result:)`. By default the container dismisses itself (pops if pushed, dismisses if presented, finishes its activity, removes its fragment); `onCloseRequest` lets the host decide.

## Several roots

Today the core has one window: `app(root)` records one root, one renderer is attached, and a new window replaces the old one ([platform contract](platform-contract.md), Detach, attach and teardown; [Android layer](android.md), one process, one program, one window; [iOS layer](ios.md), the scene delegate). Hosts need several roots at once: a Vex banner in the host's feed, a Vex screen pushed above it, the same entry twice.

- **Program and state per process, trees per root.** The program, its stores and `State` in stores, and its tasks stay the process's, as now. Each root owns an element tree, a layout tree, a renderer and an environment (its size, safe area and traits differ from the others').
- **ABI 3.0.** `vxui_attach` takes a root handle: `vxui_root_open(entry, args, len)` returns a root id; `vxui_attach(root, backend, env, locale)`, `vxui_detach(root)`, `vxui_environment_changed(root, ...)` and `vxui_root_close(root)`. The native id space stays one table shared by every root, so the backend's table and the patch buffer are unchanged; each root's top view is a native id the backend creates for its container, replacing the fixed id 0.
- **One frame for all.** `vxui_frame` runs every visible root that is dirty, in one pass and one buffer, so a store change shown in two roots costs one commit. Hidden roots are skipped entirely and catch up when shown.
- **The full app keeps its rule.** The `main` root keeps "the newest activity or scene holds it": a new `VexActivity` on `main` takes that root and the tree is replayed. Other entries get a root each.
- **Closing a root** disposes its elements and cancels the tasks its views started (task scopes, Language dependencies). The program keeps running; `VexRuntime.stop()` ends it (`vex_stop`, V-500) when the host wants the memory back.
- **Reload and restart** apply to every root: a restart runs `main` again and remounts each open root from its entry name and arguments; a reload keeps each root's states, keyed by root.

These change [platform contract](platform-contract.md), [Android layer](android.md) and [iOS layer](ios.md) when U-1220 is built; the docs are updated in that branch.

## Messages between host and Vex

Messages are declared once in Vex, as typed values with string names:

```vex
/// Sent when the cart changes.
pub let cartChanged = ToHost<Cart>("cartChanged")
/// Sent by the host when the user signs in.
pub let signedIn = FromHost<User>("signedIn")
/// Asks the host for a fresh access token.
pub let token = HostRequest<Scope, Token>("token")
```

- In Vex, the root's host is an environment value: `env.host.send(cartChanged, cart)`, `env.host.on(signedIn) { u in session.value = u }`, `let t = await env.host.request(token, .read)`. `Host.process` reaches every root, for process-wide events such as signing out.
- On the host, the build generates the twins: Swift `Codable` structs and Kotlin classes for every type the declarations reach, and constants for the declarations themselves, so the host writes `vex.on(Messages.cartChanged) { cart in ... }`, `vex.send(Messages.signedIn, user)` and answers requests with `vex.handle(Messages.token) { scope in try await auth.token(scope) }`. Kotlin's encoder uses the platform's `org.json`, so the AAR adds no serialisation library.
- **Wire format.** JSON from Vex's `Codable` and the generated coders, decoded on the main thread. Messages are not a per-frame path; a payload over 64 KB is decoded on a worker isolate on the Vex side. **Proposal**: a binary format replaces JSON only if U-1233 measures JSON as a cost a host notices.
- **Requests** are `async` on both sides, with cancellation when the root closes; an unhandled request fails with a typed error after the host's timeout.
- Arguments of an entry use the same machinery: `CheckoutArgs` is generated for the host.
- Generating the twins needs the shape of public `Codable` types and the declared messages from the compiler (V-930).

## Lifecycle and backgrounding

- A root is **visible** while its container is in a window and shown: `viewIsAppearing:` to `viewDidDisappear:`, `didMoveToWindow`; a fragment between `onStart` and `onStop`; a view while attached and visible.
- **Hidden roots do no work at all**, as [performance](performance.md) section 12 requires for detached windows: writes queue, no rebuild, no layout (not even when the environment changes: rotation, traits or text size are only recorded), no flush, no frame request; when shown, one rebuild, layout and flush with the latest environment. A host keeping five Vex screens on its stack pays for one.
- **Backgrounded process:** every root is hidden, and the app phase every root reads is `background`. With no visible root and no task running, the runtime waits on its wake descriptor and uses no CPU.
- A root's native views are dropped when its container is destroyed, its tree when the root closes; a container that is only hidden keeps its views, so showing it again costs no replay.

## Runtime, threads, memory and size

- **Starts once, on first use.** The first root's first call into the library starts the runtime (V-933), which runs the compiled program's `main`; there is no virtual machine, snapshot or engine to load. From `main` to the first frame is 10 to 30 ms on the simulator today ([iOS layer](ios.md), Measurements), so no warm-up is needed; `VexRuntime.start()` exists for hosts that want even that off the first tap.
- **Threads.** Vex runs on the host's main thread, from its run loop and `Looper` ([event model](events.md)), with worker isolates for background work. It starts no render or raster thread.
- **Memory.** One heap for the program; each root adds its elements and its native views. **Gates** (U-1232): an empty `profile` entry open adds at most 4 MB of resident memory to the host, a second root of the same entry at most 1 MB more, and closing both returns to within 512 KB of the start.
- **Size.** The host gains the compiled program, the C runtime and the platform layer, stripped (U-1211), per ABI on Android and per slice on iOS. **Gate** (U-1232): the template counter screen adds at most 1.5 MB to the iOS download size and at most 1.5 MB per ABI to the Android download size. Same-device comparisons with other frameworks are measured as the competition notes describe and kept outside the repository.

## Theming that follows the host

- **Inherited by the platform.** Vex views sit in the host's view hierarchy: on iOS they inherit `tintColor` and `overrideUserInterfaceStyle`; on Android they are created with the host activity's context, so night mode and the theme's colours apply. The `ContextThemeWrapper` over `Theme.DeviceDefault.DayNight` ([Android layer](android.md)) becomes the default only for `VexActivity` started by Vex apps; in a host it wraps the host's own theme.
- **Read into the environment.** The host's accent (iOS `tintColor`, Android `colorPrimary`/`colorAccent` resolved from the theme by name, so no Material dependency) becomes the environment's accent, which styles default to. The host's text styles can be given once: `VexRuntime.theme = VexTheme(font: ..., cornerRadius: ...)`, read by `package:ui`'s styles as defaults.
- Light and dark, text size, contrast, locale and direction come from the root's own traits and configuration, so a host that forces dark for one screen gets dark Vex content there.

## Hot reload and DevTools while embedded

- **`vex run --attach`**, the extension's, in the module project. It builds the debug variant, waits for the host app (launched from Xcode or Android Studio as usual) to load it, connects, and gives the same reload, restart, logs and DevTools as `vex run`. The debug variant is built as a reloadable library (hot-reload.md, What is reloadable and what is the host), so reload swaps code inside the host's process and keeps every root's state; the host's own code is untouched.
- The debug variant starts the DevTools server on loopback with a token written at build time to the run file the CLI reads ([DevTools](devtools.md), Attaching); release variants have no server, as [security](security.md) requires.
- DevTools lists each root as its own tree, named by entry and container (`checkout in VexViewController`), shows the host messages sent and received with their payloads, and inspects the stores shared between roots.
- `attach` stays a flag of `run`, not a new top-level command, keeping the extension's names to the two tool.md fixes.

## Inside drawing-engine apps

Apps built with frameworks that draw their own pixels are hosts too. Vex UI ships a plugin for the most used of them, published to that framework's package registry, built on the iOS and Android APIs above.

- **A screen in one line.** `VexScreen.open(context, "checkout", arguments)` pushes a native `VexViewController` or `VexActivity` above the framework's own view and returns the result as a future. Both run at full speed: the engine's view is covered and idle, and Vex views are ordinary native views with no compositing cost. This is the recommended way.
- **Messages** use the same declarations; the plugin generates classes in that framework's language from them, carried over its platform channel.
- **Embedded view, where sensible.** `VexEmbed(entry:)` shows a root inside the framework's layout as one of its platform views. The cost is the framework's, not Vex's, and is stated in the plugin's docs:
  - iOS: each platform view splits the engine's composition into layers above and below it, adds overlay surfaces and GPU memory, and ties the engine's frames to the platform thread while it is shown.
  - Android: the modes trade correctness for speed. Showing the native view in the real view hierarchy is correct for input, text and accessibility but slows the engine's frames, worst on older Android versions; drawing it into a texture is faster but breaks views that draw into their own surface and some text input. The plugin uses the mode that keeps text input and accessibility right.
  - Gestures cross two arbitration systems, so a scrolling Vex list inside the framework's scroll view is not supported; embedded roots are for blocks that size to their content.
- Both runtimes are in memory while the plugin is used: the engine's and Vex's, which is small next to it.

## Testing

- **Entries are views.** `vex test` mounts any entry headless with its arguments, as any view ([testing](testing.md)). `testing.FakeHost` records what the root sends, delivers host messages and answers requests, so message flows are tested without a host.
- **Several roots, headless.** Core tests open, show, hide and close roots in every order and check the dumps, frame counts (none for hidden roots) and replay; the contract tests run them on both backends.
- **Host tests.** The Swift package and the AAR include `VexTesting`: `VexViewController.debugDump()` returns the root's tree in the headless form, so host XCTest and instrumented tests assert on Vex content with the same text the view tests use.
- **Sample hosts** in `examples/add-to-app/`: a UIKit and SwiftUI app, an Android Views and Compose app, and a drawing-engine app with the plugin, each opening a screen, embedding a view and hosting the full todo app. They are built and run on the simulator and on the owner's phone before each release (U-1231).

## Parity audit

What other frameworks offer for adding them to existing apps, from their documentation and source, and what this design does instead.

| Capability or pain point elsewhere | Here |
|---|---|
| A special module project type with hidden generated host projects that are rewritten on every build | Any app project builds as a module; `vex new --module` is a plain project with no hidden folders |
| iOS: one framework set per build mode (debug, profile, release), linked per configuration by hand in Xcode build settings | One package with both variants; the configuration picks |
| iOS: source integration through a dependency manager script hooked into the host's Podfile, and Swift Package Manager support for add-to-app plugins still missing in the build tool | Swift package first; an XCFramework for everything else; no dependency manager script |
| Plugin frameworks copied beside the main framework, each to be linked by the host | One XCFramework; package dependencies declared in `Package.swift` |
| Android: a local Maven repository plus the framework's own remote repository, `debugImplementation`, `profileImplementation` and `releaseImplementation` lines and a `profile` build type the host must add | One local repository, one `implementation` line, no extra build type |
| Android: source integration by including the module's Gradle script in the host's `settings` | Not needed; the AAR is rebuilt by `vex build` |
| An engine object per Vex-like program instance, created and cached by the host for start-up speed, tens of MB for the first one | No engine: the runtime starts in milliseconds on first use, nothing to cache |
| Engine groups that share resources so several instances cost less, each instance still an isolated program with no shared state | Several roots in one program, sharing stores directly |
| Several views on one engine supported on desktop and web, not on iOS and Android | Several roots on iOS and Android from the start |
| Entry points chosen by function name, kept from tree shaking with an annotation, plus an initial route string | Named entries declared in `main`, typed arguments |
| Untyped method and event channels; typed channels through a separate code generator the user installs and runs | Typed messages declared in Vex; the build generates the host's types |
| The framework's own drawn controls and theme, so a screen looks foreign unless styled to match the host | Native controls that inherit the host's tint, theme and traits |
| A screen pushed in a host navigation controller drawing its own bar and back behaviour | Joins the host's stack and bar |
| Lifecycle forwarded through a lifecycle channel; the engine keeps its threads when hidden unless the host pauses it | Hidden roots do no work by default; no extra threads exist |
| Hot reload by attaching the tool to a running host, with a per-run debug service address to discover | `vex run --attach`, same reload and DevTools |
| A full engine and runtime added to the host's size | Compiled code only |
| Platform views to embed native views in the framework's own screens, with the costs above | Vex views are native views; embedding in such apps is the plugin's one cost, avoided by opening screens |

## Build slices

1. **Entries and several roots, headless** (U-1218, U-1220): `entry`, root handles in the core, ABI 3.0, hidden roots, per-root reload; contract and headless tests.
2. **iOS host** (U-1221, U-1222, U-1219 spike): `--format package` and `xcframework`, `VexViewController`, `VexView`, `VexScreen`, joining the host's stack, the UIKit sample host.
3. **Android host** (U-1223, U-1224): `--format aar` with variants, `VexActivity.intent`, `VexView`, the AndroidX artifact with `VexFragment` and `VexContent`, back, the Android sample host.
4. **Messages** (U-1225, U-1226): `ToHost`, `FromHost`, `HostRequest`, `FakeHost`, generated Swift and Kotlin twins, results.
5. **Theming and lifecycle** (U-1227, U-1228).
6. **Tools** (U-1229, U-1230): `vex run --attach`, DevTools roots and messages, `VexTesting`.
7. **Drawing-engine plugin** (U-1231).
8. **Gates** (U-1232, U-1233): memory, size, start, message cost on the reference phones.

## New public API

For approval:

- Vex: `entry(name:build:)`, `ToHost<T>`, `FromHost<T>`, `HostRequest<Req, Res>`, `Host` (`env.host`, `Host.process`) with `send`, `on`, `request`, `close(result:)`; `testing.FakeHost`.
- Swift: `VexViewController`, `VexView`, `VexScreen`, `VexRuntime`, `VexTheme`, `VexTesting`.
- Kotlin: `VexActivity.intent`, `VexActivity.contract`, `VexFragment`, `VexView`, `VexContent`, `VexRuntime`, `VexTheme`.
- Plugin: `VexScreen.open`, `VexEmbed`.
- Commands: `vex new --module`, `vex build --format package|xcframework|aar`, `vex run --attach`; `[module]` in `package.toml`.

## Language features used

- `Codable` on value structs, generic functions and closures, `vex:json`, worker isolates.
- V-616 library outputs (`--archive`, `--shared`), V-500 `vex_stop` and the reloadable build, V-515 extension commands and templates, V-929 to V-933.

## For ../VEX/BACKLOG.md

Accepted by vex-lang:

- **V-929** Several project tables per extension: `[project] tables = ["app", "module"]`, so `[module]` claims a project as `[app]` does.
- **V-930** `vex build --emit-api`: JSON from the `vex doc` model, with public declarations, the fields of `Codable` types and the values of typed public `let`s (`ToHost<T>` and the others), for the generated host types and the entry checks.
- **V-931** An error naming both libraries when two Vex runtimes load in one process.
- **V-932** `vex build --archive --xcframework`: device and simulator slices in one XCFramework.
- **V-933** Lazy start: an `--archive` build linked into a host starts its runtime and runs `main` on the first export call, on that call's thread.
