# Architecture

Status: proposed (2026-12-03). U-101.

How Vex UI is put together: its layers, where each part runs and in which language, how one frame travels from a touch to the screen, which thread and isolate owns what, and who owns memory on each side of the C boundary. It joins the Phase 1 design docs into one picture and collects the language work they wait on. Each doc keeps the detail; where this page and a doc disagree, the doc wins and this page is corrected. The language side of the split is in vex-lang's [architecture](https://github.com/vex-language/vex-lang/blob/main/docs/design/architecture.md) and [SDK](https://github.com/vex-language/vex-lang/blob/main/docs/design/sdk.md) docs.

## Principles

- **Plain Vex.** The compiler knows nothing about UI. Views, state and layout are ordinary structs, interfaces, closures and builder blocks; a missing language feature becomes a vex-lang task, never a workaround here.
- **Real native views.** UIKit on iOS, Android views on Android. No drawing engine and no bridge: Vex compiles to C and calls C directly.
- **Vex decides, platforms translate.** Every decision (what changed, where it goes, how big it is) is made in Vex, once, the same way on every platform. A backend turns patch records into native views and native callbacks into event records, and holds no app state.
- **One commit per frame.** A frame's structure, properties and frames cross to the platform in one buffer, through one call.
- **Headless first.** The headless backend goes through the same C interface as iOS and Android, so `vex test` on a Mac exercises the real pipeline.

## Layers

| Layer | Written in | Holds |
|---|---|---|
| App | Vex | Views, state, actions; `fn main() { app(Root()) }` |
| `package:ui` (the core) | Vex | Views and modifiers, elements, `State` and `Binding`, the scheduler, the diff, layout, the event router, when native ids are allocated and freed, `Environment`; `package:ui/state` and `package:ui/testing` (the view tester and the headless backend) |
| C runtime (`runtime/`) | C | `vxui.h` and `ops.inc`, the patch buffer and its encoder, the shared decoder, forwarding of events, frames and measurements to Vex closures, the frame request flag |
| Platform layers (`platform/ios/`, `platform/android/`) | Objective-C; Kotlin with a C half for JNI | The host (process, window, main run loop), the backend (native views, the id table, measuring, environment, events) |
| Toolchain and extension | Vex (the `ui` extension), vex-lang (`vex`) | `vex new`, `vex run`, `vex build`, `vex test`, `vex devices`, `vex logs`, `vex doctor` checks; the app template with its committed Xcode and Gradle projects |

```text
 app (.vx)                 views, State, actions
   │
 package:ui (Vex)          views ─► elements ─► diff ─► layout       state, scheduler,
                           router ◄─ events            id allocator    environment
   │  extern fn: vxui_set_*, vxui_commit       ▲ fn callbacks: sink, frame, measure
 C runtime (runtime/)      patch buffer · encoder · decoder · vxui.h · ops.inc
   │  vxui_backend.apply(buf)                  ▲ vxui_send_event, vxui_frame
 backends                  headless (Vex)  ·  iOS (Objective-C)  ·  Android (Kotlin + JNI)
   │                                              │                   │
 hosts                     view tester        UIApplicationMain    Activity, Looper
   │
 Vex runtime (vex-lang)    collector, isolates, tasks, vex_poll, runtime errors
   │
 native binary             clang · Xcode's iOS SDK · Android NDK

 toolchain: vex (vex-lang) + extension "ui" (vex-ui): new, run, build, test, devices, logs
```

## One frame, end to end

A tap on a Save button on iOS that writes one `State`:

1. **Event.** UIKit calls the button's target-action on the main thread. The backend's adaptor object, which holds the view's id, fills a `vxui_event` (id, `tap`, location, time) and calls `vxui_send_event` ([platform contract](platform-contract.md)).
2. **Into Vex.** The C runtime forwards the record to the event sink, the one Vex closure it keeps for the app's lifetime. The router takes the element for the id's index, checks the generation and that it is mounted, and drops the event otherwise ([event model](events.md)).
3. **Handler.** The handler comes from the element's current view, through the exhaustive `match` over primitives, and runs inside a batch. An `async` action runs to its first `await`; if it waits, its future is kept on the element and cancelled on unmount.
4. **Write.** `saving.value = true` stores the value, bumps the box's version and marks every element that read it during its last `body` as dirty. The first write in the batch requests a frame; further writes cost nothing more ([state model](state-core.md)).
5. **Pump.** Back in the host, `vex_poll` runs tasks that became ready. At `beforeWaiting`, ordered before Core Animation's commit, the run loop observer pumps, calls `vxui_frame` because a frame was requested, and pumps again.
6. **Flush.** The dirty queue is sorted by depth, parents first. Each dirty element runs `body`; the new children are matched to elements by type, key and position, mounted, updated or unmounted ([view model](view-model.md)).
7. **Diff.** Each primitive's diff arm compares fields and appends a `set` record for each one that changed; mounts append `create`, `insert` and `event` records, unmounts `destroy`. Nothing is applied yet ([render pipeline](render-pipeline.md)).
8. **Layout.** Layout runs on the layout-dirty subtrees only. Text and native controls are measured by description (the string and font, or the native kind and its size-affecting properties) through `measure_text` and `measure_control`, answered from the Vex cache when possible. Frames that changed are appended as `frame` records, relative to the nearest native ancestor and on the pixel grid ([layout model](layout.md)).
9. **Commit.** `vxui_commit` hands the whole buffer to the backend's `apply` in one call. The backend decodes it with the shared C decoder and applies every record in order, without animation and with its own callbacks suppressed.
10. **After.** Effects that wait for the commit run (appear, U-207); their writes request the next frame. Core Animation draws the button disabled in the same display refresh.

With `VEXUI_TRACE=1` every backend prints the records it decodes. A counter going from 0 to 1 sends one record, and no `frame`, because "Count: 1" measures the same as "Count: 0":

```text
set 12 text "Count: 1"
commit
```

On Android the same steps run inside two JNI crossings: `nativeEvent` for the tap, and `nativeFrame` from the `Choreographer` callback, which returns the buffer's length for Kotlin to decode from a direct `ByteBuffer`. Headless, the view tester sends the event and `pump()` runs the frame.

## Start-up and teardown

1. **Entry.** The app is a library on both platforms. The host calls `vex_start()` on the main thread (V-616), which runs the program's `main`, where `app(root)` records the root and returns: on iOS from the host's Objective-C `main` before `UIApplicationMain`, on Android from a JNI call when the `Activity` starts. The view tester does the same in-process.
2. **Attach.** When the host has a window, its backend calls `vxui_attach` with its `vxui_backend`, the first environment and the locale. The core checks the ABI version (same major, a backend minor at least the core's) and the op table hash (equal) and stops with both versions in the message otherwise.
3. **First frame.** The core mounts the root and runs the first frame inside `vxui_attach`, so the first screen is complete before the launch screen goes.
4. **Environment.** Rotation, safe area, keyboard, colour scheme, text scale, locale, direction and app phase arrive through `vxui_environment_changed`, always as the whole struct; the core marks only the readers of the fields that changed (U-208).
5. **Detach and attach.** When the window goes and the process stays, the backend calls `vxui_detach` and drops every native view; elements, state and tasks stay. The next `vxui_attach` replays the tree with the same ids.
6. **Shutdown.** `vxui_shutdown` unmounts everything, running disappear effects and cancelling tasks. The view tester calls it after every test; on a device the process usually ends without it.

The backend is chosen at run time by whichever host calls `vxui_attach`, not by what is linked, so a test binary and an app need no build switch.

## Threading and isolates

- **One thread.** The core, the C runtime, every backend call and every callback into Vex run on the platform's main thread, which is the main isolate's thread. Native views are touched only there.
- **The host owns the loop.** `CFRunLoop` on iOS, the main `Looper` on Android, the test's own Vex loop on headless. The Vex loop never blocks that thread; the host pumps it with `vex_poll()` after each event, when its pump timer fires, and around each frame ([event model](events.md)).
- **Wake-ups.** Work finished off the main thread (an `isolate.run` result, a channel message, an `async fn` callback from a C thread) can't yet wake a loop the runtime doesn't own; the previews honour `vex_poll`'s request to be called again in 10 ms, and 1.0 waits for `vex_wake_fd`.
- **Isolates.** Elements, views, state and the patch buffer belong to the main isolate; other isolates can't reach them, since closures and handles aren't copied. Heavy work runs on an isolate and sends its result over a channel; the awaiting task resumes in the next pump and writes state.
- **Native threads.** A native callback that arrives on another thread (an SDK, a sensor) hops to the main thread with `dispatch_async` or `Handler.post` before it calls in. Plain `fn` callbacks stop the program if called from another thread.
- **No re-entry.** A backend never calls the core from `apply`, a measurement or `request_frame`; an event that arrives during a frame is queued and delivered after the commit. A handler can't run a frame.

## Ownership across the C boundary

| What | Owned by | Rule |
|---|---|---|
| Elements, views, state, closures | The Vex collector, main isolate | Elements are long-lived (old generation); each frame's garbage is the rebuilt views and their strings |
| Native view ids | The element tree | 24 bits of index, 8 of generation; allocated by the C runtime (`runtime/ids.c`) when the Vex core asks, reused only after the destroying frame is committed |
| Native views | The backend's id table | A plain array indexed by the id's index (`UIView` on iOS, `View?` on Android, a Vex list headless). `destroy` drops the view and its descendants; nothing else keeps them alive. Vex never holds a native pointer |
| The patch buffer | The C runtime | One per frame, in C memory, reset rather than freed. Strings are copied in once by `vxui_set_*`; decoded strings are copied out with `copyString()` |
| The event sink and other callbacks | Vex, kept by C | Registered once at start-up and held for the app's lifetime; no closure per view or per handler crosses to C, so no `vex_release` per view |
| `PlatformView` native views | The package's factory | A factory receives only the views it created; values arrive decoded as platform objects |
| JNI references | The Android C half | Only the host object and the buffer are global; none per view |

Elements and native views can't drift: a view never outlives its element by more than one frame, and a late event for a reused index fails the generation check.

## Errors across the layers

- **Thrown errors** start in actions and effects, since `body` can't throw. An uncaught one goes to the app's `onError(error, source)` and the app goes on ([error handling](errors.md)).
- **Misuse** the compiler can't catch (duplicate keys, state written during `body`, an update loop) is checked in Vex and stops debug builds with the view's type and `.vx` line; release builds recover where they can.
- **A record a backend can't apply** stops the program in every build, since the native tree no longer matches the elements. A record a backend doesn't know is skipped by its size in release builds and stops debug builds.
- **Runtime errors** stop the program. The router and the flush keep the current view and handler in a breadcrumb that the fatal error hook (V-517) reads for the debug error screen and the crash record; release traces need V-518.

## Vex, C, Objective-C and Kotlin

| Language | What lives there |
|---|---|
| Vex | Everything that needs Vex values or makes a decision: views, modifiers, elements, state, scheduler, diff, layout and its caches, event routing, text field rules, when native ids are allocated and freed, the headless backend's tree and printout, the view tester, the `ui` extension's executable |
| C | What crosses to the platform: `vxui.h`, the patch buffer and encoder, the decoder shared by headless and iOS, the native id allocator and its generation checks (`ids.c`), forwarding to Vex closures, the headless backend's `vxui_backend` shim, Android's JNI half (frame and event entries, the `timerfd` pump on the `Looper`) |
| Objective-C | The iOS host (scene, root view controller, run loop observer, pump timer) and backend (UIKit views, sizing instances, `sizeThatFits:`, text measured as `UILabel` draws it, target-action and delegate adaptors, environment from traits and safe areas) |
| Kotlin | The Android host (`Activity`, `Choreographer` callback, configuration changes) and backend (views, decoding the `ByteBuffer`, a container `ViewGroup` placing children at the frames received, listeners, `InputConnection`, insets and configuration) |
| Generated | `ops.inc` gives the C header, the Vex `extern enum`s and the Kotlin constants, so no number is written by hand twice |

The diff stays in Vex: views are already Vex values, the comparison is no faster in C, and copying the rebuilt subtree across would cost more than the diff it feeds ([render pipeline](render-pipeline.md), Where the diff runs).

## Module and package layout

```text
vex-ui/
  packages/ui/              package "ui"
    package.toml
    lib/
      ui.vx                 package:ui: re-exports the modules under src/
      src/                  modules importable only inside the package
        core/               views, elements, the diff, the app
        reactive/           State, Binding, dependencies and the flush
        layout/             geometry, the layout engine, stacks, modifiers, text measuring
        render/             patch records, ops.vx (generated) and the C declarations
      state/                package:ui/state (Phase 7)
      testing/              package:ui/testing: view tester, headless backend
    test/                   tests mirroring lib/: src/core/, src/reactive/, ..., testing/
    runtime/                C: vxui.h, ops.inc, buffer, encoder, decoder, shims; tests/
    platform/ios/           Objective-C host and backend, built through [c] sources
    platform/android/       Kotlin host and backend, and the JNI C half
  packages/ui_tools/        the "ui" extension: extension.toml, bin source, templates
  examples/                 counter, todo: projects depending on packages/ui by path
  tools/                    check.sh, vex.sh, the ops.inc generator
  docs/design/              these docs
```

The repository holds the framework's packages the way an SDK does, with nothing but documents and scripts at its root. The C runtime and the platform layers sit inside `packages/ui` because a package's `[c]` sources must be inside its folder, so a package fetched from git builds them from source. The sources live in `packages/ui/lib/` (V-623): `lib/ui.vx` is `package:ui`, and its `export` lines give the `pub` names of each module under `lib/src/`, which other packages can't import. Tests live in `packages/ui/test/`, mirroring `lib/` (V-624): `test/src/reactive/state_test.vx` belongs to `lib/src/reactive` and sees its private names, and `vex test` runs every module's tests. Fixtures shared by several modules' tests (test primitives and views) live once in `test/support/`, which tests import as `import "test/support"`. The internal module for `State` is `reactive`, so it isn't confused with the public `package:ui/state` (Phase 7). Names shared between modules are `internal`.

**Proposal:** the extension's sources live in `packages/ui_tools/` and the headless backend in `package:ui/testing`, beside the view tester that reads its tree. The SDK ships `package:ui` inside the extension (`<vex-sdk>/extensions/ui/package`), and an app depends on it with `ui = { sdk = "ui", version = "0.3" }` ([app commands](tool.md)). An app project holds only Vex and `package.toml`: the Xcode and Gradle host projects are generated into `build/` on every build and never committed.

## Testing and performance

Each layer is tested without a phone first ([testing strategy](testing.md)): Vex unit tests beside the code, view tests through the view tester on the headless backend, C runtime tests under the address and undefined behaviour sanitizers, and contract tests that replay recorded patch streams on every backend and compare their dumps. The same view test files later run on the iOS Simulator and the Android Emulator; a test that passes headless and fails there is a backend bug.

Targets set by the docs, measured by U-220 on the headless backend and later on mid-range phones:

| Case | Target |
|---|---|
| One label changed through `State` | One `body` run, one `set` record, no pipeline allocation, under 5 µs from write to commit |
| A button rebuilt with a new closure | No records |
| One text changed in a tree of 10,000 views | Relayout under 0.05 ms headless, 0.3 ms on a phone |
| 10,000 keyed rows, one moved | One `move` record, under 1 ms |
| N writes in one event | One flush, one commit |

## The design docs

| Doc | Task | What it settles |
|---|---|---|
| [API conventions](conventions.md) | U-102 | Naming, one constructor per form plus named static constructors, modifiers as `View` extension methods, children, actions, units |
| [View model](view-model.md) | U-103 | `View` and `body`, sealed primitives versus composed views, elements, identity by type, key and position |
| [State model: core](state-core.md) | U-104 | `State<T>`, `Binding<T>`, dependencies by reading, batching and the flush, hooks for `package:ui/state` |
| [State model draft](state.md) | U-006 | The `package:ui/state` primitives, reviewed in Phase 7 |
| [Render pipeline](render-pipeline.md) | U-105 | Elements, wrappers and containers, the diff, patch operations, the buffer and its encoding, flush order, memory |
| [Layout model](layout.md) | U-106 | Proposals, measure and place, built-in layouts and modifiers, measurement by description, right-to-left, rounding, custom layouts |
| [Environment](environment.md) | U-208 | Values passed down the tree: reading per value, overriding per subtree, keys for apps, platform values, headless |
| [Event model](events.md) | U-107 | Event kinds, routing, handlers and async tasks, `vex_poll` on the platform run loop, text input, gesture arbitration |
| [Platform contract](platform-contract.md) | U-108 | `vxui.h`, `vxui_backend`, start-up, applying, the id table, measuring, environment, factories, threading, conformance |
| [App commands](tool.md) | U-109 | The `ui` extension, `vex` command names, the project layout with committed native projects, versions and platform levels, builds and devices |
| [Testing strategy](testing.md) | U-110 | Unit, view and contract tests, one suite on three backends, snapshots, C runtime tests, benchmarks |
| [Error handling](errors.md) | U-111 | Thrown errors, misuse checks, runtime errors, the debug error screen and crash reports |
| [iOS layer](ios.md) | U-301 to U-309 | The host and run loop, the UIKit backend, building an app, the Xcode host project, simulator tests |
| [Android layer](android.md) | U-401 to U-410 | The host activity and the Looper, the JNI half and the Kotlin backend, the per-ABI build, the Gradle project and plugin, emulator tests |
| [Views and styling](views.md) | U-501 to U-529 | Rules for the Phase 5 views, ABI 2.0 and its additions, accessibility defaults, build slices |
| [Text and styling](text-and-styling.md) | U-501 to U-506 | Text styles and scaling, text options and spans, colours, the theme, visual modifiers, shapes |
| [Controls](controls.md) | U-507 to U-513 | Buttons, toggles, sliders, steppers, pickers, date pickers, progress, menus and links |
| [Input](input.md) | U-514 to U-517 | Text input settings, secure fields, text editors, focus and the keyboard, forms |
| [Scrolling and lists](scrolling-and-lists.md) | U-518 to U-525 | Scroll positions, grids, dividers, lists with recycled cells, sections, swipe actions, refresh, selection |
| [Images](images.md) | U-526 to U-529 | Images from assets, bytes and URLs, icons, the assets pipeline |
| [Navigation](navigation.md) | U-601 to U-610 | Route values in stores, stacks, tabs, sheets, dialogs, toasts and toolbars, back handling, links and their validation, restoration, ABI 2.0 additions, build slices |
| [Performance](performance.md) | U-1074 to U-1083 | Principles, frame and scenario budgets, large lists and the Android recycler, animation on the platform, threading, the device benchmark suite and its release gates, comparison runs |
| [Add to app](add-to-app.md) | U-1218 to U-1233 | Vex screens and apps inside existing UIKit, Android and drawing-engine apps: entries, several roots, the host API, typed messages, `vex build --format package\|xcframework\|aar`, build slices |
| [Maps and location](maps.md) | P3.19, U-1101 to U-1104, U-1112 | Public platform views and their ABI additions, native sources and Swift and Maven dependencies in packages, `google_maps` with full parity, the API key, `location`, geocoding |
| [Gestures](gestures.md) | PF2, U-902, U-903, U-908, U-910 to U-913 | Recognisers declared as a property and built natively, composition and priority, the Android arena, hit testing, velocity and drivers for animation, swipe to dismiss, drag and drop, scroll and back-swipe coordination, build slices |
| [Animation](animation.md) | F1, U-901, U-904 to U-909 | Implicit animation and transactions, curves, springs, keyframes, effect chains, transitions, the switcher, shared elements, controllers and drivers, the frame clock, Reduce Motion, ABI 2.3 additions, build slices |
| [Semantics and accessibility](semantics.md) | PF3, U-810, U-811, U-818, U-537, U-1306 | Labels, roles, states, actions, combining, order and focus, live regions, headings, user settings, touch targets, the UIAccessibility and AccessibilityNodeInfo mapping, test ids, the semantics tree in tests, build slices |

## Decisions of Phase 1

| Doc | Main decision |
|---|---|
| U-101 Architecture | Vex decides and backends translate; one thread, one commit per frame; native views known to Vex only as ids |
| U-102 Conventions | No overloading: the common form is the struct's constructor, other forms are named `static fn`s |
| U-103 View model | `Primitive` is a sealed interface matched exhaustively; `PlatformView` is the only open primitive |
| U-104 State core | `State` fields are carried from the old view to the new one by a compiler-derived field list (V-199); no equality cutoff in core |
| U-105 Render pipeline | The diff runs in Vex; one flat patch buffer in C memory per frame, committed in one call; numbers from one `ops.inc` |
| U-106 Layout | Proposals, not constraints; layout primitives have no native view of their own; text and controls measured by description |
| U-107 Events | The host pumps `vex_poll` from its own run loop; async handlers are tasks tied to the element; a text field is diffed against what it shows |
| U-108 Platform contract | One `vxui_backend` struct per backend, chosen at run time by `vxui_attach`; headless written in Vex on the shared C decoder |
| U-109 Tool | Every command is a `vex` command through the `ui` extension; app projects claim `run`, `build`, `test` and `clean`; apps hold committed, user-owned `ios/` and `android/` projects, kept thin (owner's decision) |
| U-110 Testing | One view test suite runs on headless, iOS and Android; backends conform through recorded patch streams |
| U-111 Errors | Thrown errors go to the app's `onError`; misuse stops debug builds; runtime errors stop the program through the fatal error hook |

Reconciled across the docs while writing this one:

- `Column`, `Row`, `Stack`, `Spacer`, padding and frames have no native view; a plain container is created only for a visual property, a tap or gesture handler, an accessibility group or a scroll view. Elements own zero or one top-level native view.
- Frame order: bodies, diff, queued `create` and property records, layout measuring by description, `frame` records, one commit. Layout never measures live views; `Measurer.control(kind:props:proposal:)`.
- `PlatformView` factories: create, set, event and destroy, plus measure.
- The headless backend is Vex on the shared C decoder, and its printout gives the native kind and the view type: `label (Text) "Buy milk" 16,63 64x20`.
- A text field's text is compared with what the native field shows; the event sink takes a `vxui_event`; the Android id table is a plain array.

## Language features used

- Structs with defaults, positional subjects and named arguments; non-`pub` fields; `copy`; structs as shared references.
- Interfaces with getters and setters, sub-interfaces, a sealed interface with exhaustive `match`, `is` and `as?`; generic interface extension methods and sub-interface defaults (V-196).
- Generics (`State<T>`, `Binding<T>`, `ForEach<T, K: Hashable>`, `tracking<T>`); enums with and without values, `.case` shorthand; optionals; `Hashable` and `Equatable`; maps; `Set`.
- Builder blocks with `if`, `for` and `...`; trailing blocks; closures, `async fn()` values and method tear-offs.
- `throws`, `try`, `catch`, typed errors; `assert`, `panic` and runtime errors with traces.
- `async` functions, `Future.cancel()`, `defer` in cancelled tasks, `time.sleep`, isolates and channels; `vex_poll` called from a platform run loop.
- C interop: `extern fn` with sized numbers, `extern type`, `extern enum` with `uint16` raw values, `extern struct`s passed and returned by value, plain `fn` callbacks kept by C, `export fn`, `copyString()`, `[c]` sources with Objective-C and frameworks.
- `test` blocks, `expect`, sanitizer builds; path dependencies (V-611) and `vex test ./...` (V-612).

## Language features missing

Every vex-lang task the framework waits on. Merged tasks are listed for completeness.

| Task | Feature | Needed by | Status |
|---|---|---|---|
| V-196 | Generic methods in interface extensions; defaults from sub-interfaces | `.id(value)`, `.onChange(of:)`, `Binding.field`, `Primitive.body` | Merged |
| V-611 | Path dependencies | Examples and test hosts in this repo | Merged |
| V-612 | `vex test ./...` | Running every project's tests | Merged |
| V-197 | Deprecation with a named replacement, warned at each use | U-1302, the 1.0 stability rule | In progress (vex-lang #188) |
| V-198 | Dynamic types: type ids stable across hot reload, `AnyHashable`, `is`/`as?` against generic structs, hashing optionals, identity (`===`) of function values | Element identity and keys, the text cache key, `Pure` skip checks | Merged (85fe3b4), with optional hashing, `===` on function values, `runtimeType` and `AnyHashable` |
| V-199 | Derived list of a struct's fields of a given interface type | Carrying `State` fields across rebuilds | Filed |
| V-516 | Test clock for `vex:time` and `vex:datetime` | `settle()`, timers and animations in tests | Merged (e6b9259) |
| V-517 | Fatal error hook, `os.onFatalError` | Debug error screen, crash records, naming the failing view | Filed |
| V-518 | Release symbols, `vex build --symbols`, `vex symbolize` | Release crash traces (U-1011) | Filed |
| V-515 | Extension commands, plus the changes U-109 lists (claimed project table, `VEX_EXTENSION`, `exec`, template flags and parameters, versions, packages from an extension, reserved names) | Every app command | Filed |
| V-613 | `vex test` on module folders inside a package | Tests of `package:ui/state` and `package:ui/testing` | Merged |
| V-614 | Building a dependency's `[c]` section, `.m` included | The C runtime and the iOS layer in apps | Filed |
| V-615 | `vex:process` | The extension driving `xcodebuild`, Gradle, `simctl`, `adb` | Filed |
| V-616 | Library outputs, `--archive` and `--shared`, with `vex_start` for hosts that own the main thread | `libapp.so`, the iOS XCFramework, both hosts' start-up | Filed |
| V-617 | `vex_wake_fd`, waking the host's run loop | Sleeping until work arrives instead of a 10 ms timer | Filed |
| V-618 | `vex_poll` inside a task as a runtime error; `Future.isDone` | Clear failure for `app()` in `async fn main()`; the event router | Filed |
| V-300, V-400 | iOS and Android targets, `[c.ios]`, `os.target == .ios` | Phases 3 and 4 | Filed |
| V-196 follow-up | `Self` in interface extensions, and `Equatable` as a super-interface (or `AnyEquatable`) | Field-by-field `unchanged(from:)` for every `Pure` view | Merged |

Reported by the Phase 1 docs and filed in vex-lang #187:

- **Host-owned main thread, `vex_start` (V-616).** On both platforms the host owns the main thread: a library entry `void vex_start(void)` must initialise the runtime with the calling thread's stack base, run `main` and return, leaving the loop to `vex_poll` ([platform contract](platform-contract.md)). Needed with V-400 and V-616.
- **`vex_wake_fd` (V-617).** A descriptor that becomes readable when `vex_poll` has work from another thread, so hosts sleep until there is work instead of polling every 10 ms ([event model](events.md)). Needed for 1.0.
- **`vex_poll` inside a task (V-618).** It returns 0 and runs nothing; it should stop with a runtime error naming the cause, so `app` called from `async fn main()` fails at once.
- **`Future.isDone` (V-618).** So the router stores a handler's future only while it runs, without wrapping every action.
