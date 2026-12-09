# Testing strategy

Status: proposed (2026-12-03). U-110.

How the framework is tested, and what it gives apps for testing their own views. Every layer has a test that runs without a phone, and the same view tests run against the headless backend, iOS and Android, so a backend can't drift from the others unnoticed.

## Layers and what tests them

| Layer | Tests | Where they run |
|---|---|---|
| Views, state, diff, layout (Vex) | `vex test` unit tests and view tests on the headless backend | Mac and Linux, in seconds |
| C runtime | C tests built with the address and undefined behaviour sanitizers | Mac and Linux |
| Patch operations and the platform contract | Contract tests: one suite of patch sequences each backend must apply with the same result | Headless, iOS Simulator, Android Emulator |
| iOS and Android layers | The view test suite run on the backend | Simulator and Emulator, then real devices |
| Whole apps | Integration tests that drive the app on a device | Simulator, Emulator, devices |
| Speed and size | Benchmarks with stored baselines | Mac, then devices |

## Unit tests

Pure Vex code (layout maths, the diff, keyed matching, the scheduler, formatting) is tested with plain `test` blocks next to the code, in `<name>_test.vx`. These are the bulk of the tests and must stay fast: the whole unit suite runs in under a minute, so it runs before every pull request.

## View tests on the headless backend

The headless backend (U-216) applies patch operations to an in-memory tree of nodes with the same properties a native view has, uses fixed text metrics (U-213), and prints the tree. Each node links its children, so an insert or move takes constant time; `HeadlessNode.children` is a read-only list built from those links when read. The view tester (U-217) drives it:

```swift
import "package:ui"
import "package:ui/testing"

test "adding a task shows it" {
    let tester = ViewTester(TaskList())
    tester.enterText("Buy milk", into: tester.find(label: "New task"))
    tester.tap(tester.find(text: "Add"))
    expect(tester.find(text: "Buy milk").exists)
}
```

- **Finding.** By text, by accessibility label, by `.testId(...)`, by type; finders that match none or several are reported with the tree around them.
- **Acting.** Tap, long press, enter text, scroll, swipe, all delivered as the same events a backend sends, so they go through the real event path (U-107).
- **Time.** `pump()` runs one frame: the flush, layout and patches. `settle()` pumps until no work is scheduled, advancing a fake clock for timers and animations, so tests never sleep.
- **Async work.** Effects and tasks run on the test's event loop; `settle()` waits for them. Network and storage are replaced by fakes the app passes in; the tester never reaches the network.
- **Counting.** The tester reports `body` runs and patch operations per frame, so a test can assert that a change updated only what it should (state core, Testing).

The API, from U-217 (`package:ui/testing`):

- `ViewTester(root)` makes `root` the app's root view and attaches the backend: the platform's own views inside a test host (On the iOS Simulator, below) and the headless backend everywhere else, or the one given with `backend:`. `tester.backend` is a `TestBackend` and gives its frame records (`lastFrame`, `frames`) and native tree.
- `find(text:, label:, testId:, type:)` gives a `Finder` for the views matching every criterion given; `type` is the view type's name (`"Text"`), and a text field without an accessibility label is labelled by its placeholder. A finder is looked up again each time it is used, so one made before a frame sees the views after it. `finder.exists` and `finder.count` never fail; when a view and the one view it is made of both match, only the inner one counts.
- `tap(finder)`, `enterText(text, into: finder)`, `typeText(text, into: finder)`, the text inputs' `focus(finder)` and `submit(finder)`, and the controls' `toggle(finder)`, `slide(finder, to:)`, `increment(finder)` and `decrement(finder)` act on the one view found and then run the frame they asked for. `slide` begins the drag at the slider's value, moves it and ends it, with a frame after each; `increment` and `decrement` do nothing at the ends of the stepper's range, as the platform's buttons do. Finding none or several, a view shown by more than one native view, or one without the handler stops the test with a message naming them, followed by the printed tree.
- `text(of: finder)` gives the text the view shows; `isFocused(finder)` whether the text input found has the keyboard focus, read from the native view on a platform; `printout()` the printed tree, where the focused input shows `focused=true` for snapshots.
- `pump()` runs a frame if one was asked for and says whether it ran. `settle()` is async (`run(tester.settle())`): it pumps and awaits the tasks of mounted views until no frame is asked for and none is left.
- `.testId("id")` marks a view for tests; it adds no native view and changes nothing on screen, and the printed tree shows it after the view type: `button (Button) #add "Add"`.
- The nearest test id over a native view, with only composed views and folded modifiers between, reaches the platform as the `testId` property (ABI 2.1), so tools that drive a running app find the view by it: its `accessibilityIdentifier` on iOS (idb's `AXUniqueId`), and on Android the resource name of its accessibility node, set through an accessibility delegate (uiautomator's `resource-id`, `By.res`). `View.setTag` and content descriptions are not used: uiautomator can't see a tag, and a description is spoken. Neither platform property is read by VoiceOver or TalkBack. A test id over a layout of several views marks no native view; `tools/e2e.sh` steps name a test id as `#id`. `.id(...)` stays a key only: keys are any `Hashable` value, often data such as a user's id, and making each one an identifier would cost a string per keyed view and expose that data.

Long press, drag, `back()` and `setPhase` are added with the views and environment values they act on. `scroll(finder, to: Point(...))` moves a scroll view's content to an offset from its place at rest as a drag does, sending the `scroll` event while something reads the offset and then `scrollEnd`. `showKeyboard(height:)` reports a keyboard of that height, with its event and the window's `keyboardHeight`, and 0 hides it.

### Snapshots

A snapshot test compares the printed tree, with frames, with a file stored next to the test (`<test>.snap`); `vex test --update-snapshots` rewrites them (U-218). The printed form is stable and readable: one native view per line, indented under its native parent, giving its native kind, the view type that produced it, its properties sorted and its frame rounded to the pixel grid (`label (Text) "Buy milk" 16,63 64x20`). Snapshots record the result of layout and patches, not pixels; pixel comparison belongs to platform tests.

`tester.expectSnapshot()` compares the tree with the snapshot of the running test, and `expectSnapshot("after adding")` names one of several in a test. The snapshots of a test file are kept in one file beside it, `counter_test.snap` for `counter_test.vx`, each under a `=== <test name>` line (`=== <test name>: <name>` for a named one), so a file of tests reviews as one diff. A mismatch stops the test, naming the first line that differs and printing the tree. A snapshot missing from the file fails too, telling to run `vex test --update-snapshots`, so a forgotten snapshot never passes unnoticed. With the flag, the snapshots of the tests that run are written anew. Names holding a line break are refused, so none can forge a section, and line endings are compared as `\n`, so checkouts with `\r\n` pass. The test's file, name and the flag come from `vex:testing`.

## One suite, three backends

View tests don't know which backend they run on. The same files run:

1. on the headless backend, with `vex test`, always;
2. on the iOS Simulator and the Android Emulator, through the integration runner (below), which installs a test host app, runs the tests inside it and reads back each native view's properties to compare with what headless printed.

A test that passes headless and fails on a platform is a backend bug by definition. The comparison covers the properties the contract defines (text, colours, frames, enabled, hidden, accessibility); platform-only details are compared by platform tests.

### On the iOS Simulator (U-309)

Status: approved (2026-12-04) and built. It adds public API to `package:ui/testing` and a command, marked **Approved** below. Check scripts pass the device explicitly and never rely on a default device.

What U-309 asks: the view tests that pass on the headless backend run against UIKit on the simulator, unchanged, and a test that passes headless and fails there points at the iOS layer.

#### The command

```sh
vex test --device <id> [-filter text] [-timeout seconds] [--json] [program]
```

**Approved:** a `test` command in the CLI ([devices and run](devices-cli.md)), the command [app commands](tool.md) already names `vex test --device`, which it becomes with V-515. `program` is a project folder, as for `run`. It runs the project's test modules on the device and prints what `vex test ./...` prints for them, each module's own output followed by an `ok` or `FAIL` line and the count, and exits as `vex test` does: 0 when every test passed, 1 when one failed, 2 for a usage error. `-filter` and `-timeout` are handed to the tests. `--update-snapshots` is refused with `--device`, since snapshots record headless layout (Snapshots, below). With `--json` it prints the `run` command's `building`, `installing`, `launching` and `log` events, then `{"event":"tested","module":"test/src","code":0}` per module and `exited` with the overall status.

For each module with tests, in turn:

1. `vex test --target ios-sim-arm64 --archive -o build/ios-test/vex <module>` builds the module's tests into a library with `vex_test_main` (vex-lang a925cd8). The library holds the tests, the core, the C runtime and the iOS layer, host files included.
2. A host app is made from it (below), signed ad hoc with the bundle id `<app id>.tests`, so the user's installed app and its data are never touched, and installed.
3. `simctl launch --console-pty` runs it. The host runs the tests and prints their output, then the line `\x1evxui {"testExit":1}` with `vex_test_main`'s status, and exits; the CLI reads the line as it reads the other host notes and keeps it out of the output, since `simctl` doesn't return an app's exit status. A crash or a host that stops printing for longer than the timeout fails the module.
4. The host app is uninstalled when the command ends.

#### The host app

- **An app project** (`ios/Runner.xcodeproj` present) is built once with `xcodebuild` into `build/ios-test`, as `run` builds it, so the test host has the app's asset catalog, Info.plist and native packages. Its `Runner` executable is then linked again with the test library in place of `lib<name>.a` and the host library, from Xcode's objects and link list, the way hot restart relinks it ([hot reload](hot-reload.md), Link), once per module.
- **A project without `ios/`**, such as a package or a test module of the framework, gets a plain host: a one-line `main` compiled with `xcrun --sdk iphonesimulator clang` and linked with the library, an Info.plist, ad hoc signing, as `tools/ios-check.sh` builds its test apps. It has no assets.
- **The user's `main.m` stays as it is.** `entry.c` declares `vex_start` weak and the host is linked with `-Wl,-U,_vex_start`, so in a test library, which has none, the entry table's `start` is null and the host knows it runs tests. The table also carries `vex_test_main`, which `entry.c` defines weak as a stand-in, never called, that a test library's own replaces, so a program's build links without it; the host reaches the library only through the table, as hot reload requires. The host then starts UIKit as always, but the root view controller doesn't attach the app; once the scene is active it calls `vex_test_main` on the main thread with the arguments the CLI passed, prints the exit line and exits.
- The tests run on the main thread while the run loop waits, so frames run only when a tester pumps them, as on headless, and nothing UIKit schedules runs between a test's steps. The launch has finished by then, so the system's launch watchdog doesn't apply.
- A module's tests share one process on the device, where headless gives each test its own. A tester attaching a backend detaches any an earlier test left attached, and allocation counts are taken after one warm-up change and a collection. The first failure, a frame mismatch included, ends that module's run, as the language's in-app test runner does.
- Because the run loop stays parked, work UIKit schedules for itself never finishes inside a test: animations don't complete, and nothing the backend queues to the main thread runs, such as setting an image after decoding it off the main thread. Image tests use the decode path's synchronous test hook, so the image is set within the same pump; today the backend sets asset images synchronously and decodes no URLs, so the hook comes with the decode path. `pump()` doesn't turn the run loop, which keeps frames under the tester's control alone.
- The tests of a module share the host's process, where on headless each runs in its own. So `HeadlessBackend.attach()` first detaches a backend an earlier test left attached, and tests that count allocations or frame requests start from a settled state rather than a fresh process.

#### The tester on UIKit

**Approved:** `ViewTester.backend` changes type from `HeadlessBackend` to a new interface, `TestBackend`, with what the tester and the tests use: `attach()`, `pump() -> bool`, `tap(id)`, `enterText(text, into:)`, `node(id) -> NativeNode?`, `printout() -> string`, `lastFrame`, `frames`, `detach()` and `shutdown()`. `HeadlessBackend` implements it, unchanged. The text slice ([text and styling](text-and-styling.md)) adds two members for links: `tapLink(index, id:)`, which taps a label's link span through the platform's link path, and `openedUrls`, the URLs the app asked to open. Inside the iOS test host, URLs are recorded in place of opening them, so a test never leaves the app. The controls slice adds `changeValue(id, value:, phase:)`, which changes a toggle, slider or stepper as a user does, through the test host's `change_value` call on a platform. The text input slice adds `focus(id)`, `submit(id)` and `showKeyboard(height)`, through the test host's `focus`, `submit` and `show_keyboard` calls; `enterText` takes text editors too and focuses the input first, as a tap does. The pickers and menus slice adds `chooseMenu(index, id:)`, which chooses a menu entry, counted depth first, through the test host's `choose_menu` call; `changeValue` takes pickers (the option's index) and date pickers (seconds since 1970). The default is the platform's backend inside a test host and `HeadlessBackend()` everywhere else, so:

- `ViewTester(Counter())` runs on UIKit on the simulator and headless under `vex test`, with the same test.
- A test that passes its own `HeadlessBackend` runs headless on every device, inside the host too, since the headless backend is portable C and Vex. That is how a test that depends on fixed text metrics, the headless window's size, or the exact records of a frame says so: no marker and no skip is needed. Today's `ViewTester(Count(), config: AppConfig(debugBanner: true), backend: HeadlessBackend(direction: .rightToLeft))` keeps working as written. The tests that read `tester.backend.lastFrame` keep compiling, since `lastFrame` is in the interface.

The UIKit side is internal:

- A table of test calls (attach a fresh root in the test window, tap, enter text, read a view back) is registered by the iOS host before it calls `vex_test_main`, through a small portable C file in `[c]`, so the Vex code that reaches it builds for every target. The platform backend in `package:ui/testing` uses it when it is registered.
- `attach()` detaches the previous tester's tree, empties the window's root view and attaches the core with the UIKit backend and the window's real environment (size, safe area, scale, text scale, locale), so each tester starts from an empty window.
- `tap` acts as UIKit does: `sendActionsForControlEvents:` with the primary action for a button, and the tap recogniser's action for a container, label or image. `enterText` makes the field the first responder, so its cursor reads back, sets its text with the cursor at the end, without reporting those steps, and sends the editing-changed action. Both go through `events.m` and its edit serials, so the iOS event path is what the test exercises.
- `changeValue` reaches a switch, checkbox, segments or wheel only as a finger does. It hit-tests the window at the part a tap lands on and refuses the change, failing the test, unless the window hands the touch to the view that part itself picks, the one carrying the platform control's recognizers. Only then does it send the platform control's own action. A test that called the control's handler straight away passed while a real tap was lost: the toggle hit-tested to the switch itself, which on iOS 26 holds none of the recognizers that flip it, so no tap reached them. What UIKit does between a real touch and those recognizers is private, so the end-to-end tests of real apps (`tools/e2e.sh`) tap every control through the simulator's touch input as well.
- `node(id)` and `printout()` read the views back with `dump.m`: text, colours, frame, enabled, hidden, accessibility label, placeholder and the events switched on, in the headless printed form, with the view types added from the element tree as on headless. A field the user edited shows its text and cursor, as on headless. Finders, `text(of:)` and the messages naming views therefore see what UIKit shows.
- `lastFrame` and `frames` are the records of each buffer, decoded and printed by the same code as headless, before UIKit applies them.
- **Every frame is checked.** After applying a buffer the backend compares the views read back with the tree the records describe, kept by a headless tree fed the same buffers (with UIKit's measurements, so the frames match), and fails the test at the first line that differs, naming the records of that view. Any view test is then also a check that UIKit applied every record faithfully. Frames compare to a millionth of a point, since a frame read back from a view's centre loses its last digits.

**Approved:** `HeadlessNode` becomes what `node(id)` returns on every backend: one native view in the printed form. It is renamed `NativeNode` now, while only the framework's own tests name it (about 30 mentions in five files).

#### Snapshots

`expectSnapshot` on a backend other than headless compares the printed tree with the stored snapshot with every frame, and the window's size, left out of both, so a snapshot checks the kinds, view types, properties, order and events on UIKit too, and its frames on headless. Frames on UIKit come from UIKit's measurements and are checked by every frame's comparison above, not by the file. Snapshots are written only headless.

#### Which tests run

- `tools/ios-check.sh` runs `vex test --device` on `examples/counter`, `examples/todo` and the framework's `packages/ui/lib/testing` module (the tests in `packages/ui/test/testing`). Tests there that depend on headless metrics pass a `HeadlessBackend`: the counter's "a tap changes only the count's text" and the tester's "pump runs a frame only when one was asked for", whose frame records depend on text widths, and the debug badge's place, which depends on the headless window's width.
- `tools/template-check.sh` runs the template's tests the same way once it installs on a simulator; today it installs nothing.
- `integration_test/` modules run on the device the same way; the app tester's device actions are U-1206's.

#### Alternatives

| Option | Why not chosen |
|---|---|
| Comparing the headless printout with the UIKit read-back as two separate runs | The trees differ in every frame wherever UIKit measures differently, so the comparison would need a list of tolerated differences. Feeding UIKit's measurements to the headless tree in the same run removes the difference. |
| A `headlessOnly` marker or a skip in `vex:testing` | New API in the tester or the language, where passing a `HeadlessBackend` already says the same with what exists. |
| XCTest | See [iOS layer](ios.md), Alternatives. |
| Switching the host entry with a build setting in the user's project | Changes the user's Xcode project; the weak `vex_test_main` needs no change there. |
| A `VEX_TEST` mode in `vex build --xcode` that builds the test library inside Xcode's build | A vex-lang change for something the relink already does with Xcode's own objects. |

### Contract tests

The platform contract (U-108) is checked by a suite of patch sequences, independent of views: create, update, insert, move, remove, set frames, attach handlers, destroy. Each backend applies them and reports its resulting tree in the headless printed form, without view types, since patch sequences have no views. Every backend must produce identical output. This suite gates every change to a platform layer.

## Integration tests

Integration tests run a whole app on a simulator, emulator or device (U-1206): they live in `integration_test/` in an app project, use an app tester with the same finders and actions as the view tester plus device actions (rotate, background and resume, deep links, permission prompts), and take screenshots on failure. The command that runs them is set in U-109.

## C runtime tests

Each `runtime/tests/*_test.c` is built with the runtime's sources and run under the address and undefined behaviour sanitizers by `tools/check.sh`. The diff and patch encoding are also fuzzed: random trees diffed against each other must produce patches that turn one into the other, checked by applying them headless.

## Benchmarks

Benchmarks (U-220, U-712, U-1305) measure, with stored baselines:

- rebuild, diff and layout for 100, 1,000 and 10,000 views, and one change in a 10,000-row list;
- allocations per frame for a single label update;
- frame time of 100 shadowed rows scrolling on device, which shows whether shadows keep their paths;
- frames over budget under tap stress on device (P1 in [performance](performance.md)): 100 taps at about 50 a second on the template counter, with 0 frames over budget as a release gate;
- launch time, memory and app size of the sample apps on device.

A change that makes a benchmark more than 10 per cent worse says why in its pull request.

`tools/android-frames.sh app.apk` runs the tap stress on the one phone adb sees (never an emulator): it installs the app, taps its `+` after a fresh start in each of `--runs` runs (5 by default), reads `dumpsys gfxinfo framestats` throughout, uninstalls the app, and prints the frames per tap, the frames over budget and the 50th, 90th and 99th percentile frame, UI thread and render thread times. `--out dir` keeps each run's files and `--from dir` reports on them again without a phone. `--hz 60` runs at 60 Hz: it saves the phone's refresh rate settings, sets 60 Hz, and on any exit puts them back and reads them back, failing when one differs. It exits with status 1 when a frame was over budget. It needs a phone, so CI doesn't run it; FrameTimeline in a Perfetto trace stays the gate ([performance](performance.md), section 1).

`tools/bench.sh` runs the core benchmarks in `packages/ui/bench` with `vex run`, as a release program, and prints for each the median, 90th percentile, fastest and slowest of several runs, in milliseconds, and the median objects allocated per run, counted by `vex:runtime`; `tools/bench.sh --debug` builds them for a profiler. `tools/check.sh` type-checks them with the package.

### Baseline

`tools/bench.sh --json` prints one line of JSON per benchmark and size instead of the table:

```json
{"name":"one row's state","size":1000,"runs":15,"medianNs":111000,"p90Ns":137000,"minNs":103000,"maxNs":944000,"allocations":8234,"allocatedBytes":392512}
```

`packages/ui/bench/baseline.jsonl` holds these lines for a full run, and `tools/bench-compare.sh results.jsonl` compares a run with it, printing both for each benchmark. It exits with status 1 when a benchmark regressed:

- **Time:** the median got more than twice as slow (`--time-factor`) and by more than 0.05 ms. Times move by tens of per cent between runs and machines, so only a large change counts.
- **Allocations:** the median count grew by more than 1% (`--alloc-tolerance`). Counts are exact; frames that lay out text move by a few hundredths of a per cent between runs.

A benchmark missing from either side, or one that allocates less, is noted without failing. The `bench` job of the CI workflow runs the comparison on the `macos-latest` runner and keeps the results and the comparison as the `bench-results` artifact. The baseline is taken from that runner's results, so the times it holds are the runner's; a local run on a faster Mac reports lower times, which never fail.

To update the baseline, after a change that makes the core faster, allocate less, or more for a reason the pull request gives:

```sh
tools/bench.sh --json > packages/ui/bench/baseline.jsonl
```

on an idle Apple Silicon Mac, or take `bench-results.jsonl` from the artifact of a CI run, and commit it in its own commit.

### Allocation tests

Time is too noisy for `vex test`, but allocation counts are exact, so tests guard them with fixed bounds: a pump with nothing dirty allocates nothing; one state write rebuilds the same 22 objects whatever the number of siblings; a rebuild with nothing changed, and a frame for one row's state, stay under a bound per row; and a second frame of each allocates exactly as much as the first. Each bound is the count measured in debug builds plus 13 to 15%, with the measurement written beside it.

## Running the tests

- `tools/check.sh --sanitize` runs formatting, the unit and view tests in a debug build, a sanitized debug build and a release build (`vex test --release`, where the tests of release-only paths run), and the C tests, before every pull request (CI is off during the beta; see CONTRIBUTING.md).
- Platform runs (simulator, emulator) are added to the check script when Phases 3 and 4 add the backends, and to the manual CI run on macOS. Until then the iOS backend's simulator tests and the view tests on UIKit (U-309) run with `tools/ios-check.sh` ([iOS layer](ios.md), Testing on the simulator).
- Device runs happen before each preview release, on a list of devices kept in `tests/devices.md` with that phase.

## Language features used

- `test` blocks, `expect`, `vex test` with filters, sanitizer and release builds and timeouts.
- Async functions and the event loop, and the test clock (V-516: `time.testClock()` and `advance(ms)`, read by `now()`, sleeps, timeouts and `datetime.now()`), for `settle()`.
- Path dependencies (V-611) and `vex test ./...` (V-612), for example apps and test host projects.
- `vex test --target ios-sim-arm64 --archive` and `vex_test_main` (vex-lang a925cd8), for U-309.

## Language features missing

