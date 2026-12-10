# Hot reload

Status: proposed (2026-12-03); U-1015 to U-1018 built. U-1005, U-1012, U-1015 to U-1021.

**Owner decision (2026-12-03): neither a reload nor a restart closes the app.** On simulators both swap the code inside the running process, so the window stays and the pid doesn't change; a restart runs `main` again with fresh state, a reload keeps state (U-1018). The app is relaunched only when there is no other way: a native change (`ios/`, assets, `package.toml`), a first install, a failed swap, release and profile runs, and phones.

When an app runs from the editor, saving a `.vx` file puts the change on screen. This doc fixes the levels of reload and what each keeps, the order to build them in, the `run` command channel that [devices and run](devices-cli.md) reserved, the editor's side, the debug banner's `reload` row, and what the framework needs from the language. Choices open for review are marked **Proposal**; new public names are collected under New public API.

## Goals

- **Save, see the change.** On a simulator a save shows the change in about a second for the template app, from the first version on, with no new language feature.
- **Keep what the developer was looking at.** A later version keeps every `State` value whose type didn't change shape, so a screen reached by five taps stays reached.
- **Never a wrong app.** When the old state can't be carried over safely, the app restarts and says why. A compile error leaves the old app running and shows the error in the editor.
- **One implementation.** The terminal, the editor and the tests drive reloads through the same `run` command, on the same protocol.

## Where things stand

- `vex run --device <simulator> --json` builds the app's committed `ios/` project with `xcodebuild`, installs it with `simctl install`, launches it with `simctl launch --console-pty` and streams its log ([devices and run](devices-cli.md)). Its stdin is reserved for `{"command":"reload"}`, `{"command":"restart"}` and `{"command":"stop"}`, none read yet.
- The Xcode project's "Build Vex" phase runs `vex build --xcode`, which compiles the whole program, `package:ui`'s Vex code included, into one C file, builds it with `-O3` in debug configurations, and writes `lib<name>.a`. The archive holds the program, the Vex runtime, the package's C runtime (`[c]`) and the iOS layer (`[c.ios]`); the Runner executable links it ([iOS layer](ios.md)).
- The core and every backend meet only at the C interface of the [platform contract](platform-contract.md): `vxui_attach`, `vxui_send_event`, `vxui_frame`, `vxui_detach` and the backend's function table. `vxui_detach` followed by `vxui_attach` already replays the whole native tree.
- State lives in `StateBox`es that an element carries from the old view to the new one by field position (V-199, [state core](state-core.md)). Type ids are a hash of the qualified type name (V-198), so they are equal in two builds of the same program.
- The VS Code extension runs apps through the `vex-ui` debug type, shows build errors in Problems and has no reload yet.

## Measurements

Taken on the template app (counter screen) on an Apple silicon Mac with a load average between 20 and 30 from other work, on the iOS 26.4 simulator `vex-temp`. Times are wall clock; an idle machine will be faster.

| Step | Time |
|---|---|
| `vex emit-c` of the template app (26,500 lines of C) | 0.12 s |
| `vex build --target ios-sim-arm64 --archive`, `-O3`, warm cache | 1.85 s (2.33 s cold) |
| The same with `--debug` (`-O0`), warm | 0.67 s to 1.10 s |
| `xcodebuild` of the app, cold | 20.6 s |
| `xcodebuild`, nothing changed (the Vex phase still runs) | 3.25 s |
| `xcodebuild` after a one-line change to `lib/screens/home.vx` | 4.0 s |
| `simctl install` (652 KB app) | 1.0 s |
| `simctl launch --terminate-running-process` of the installed app | 0.3 s to 0.7 s |
| **Restart today: change, `xcodebuild`, install, launch** | **about 5.5 s** |
| `vex build --debug --archive`, then `clang` linking Runner from Xcode's `main.o` straight into the installed bundle, ad hoc signing, relaunch | **1.73 s** (1.10 + 0.19 + 0.05 + 0.40) |
| `dlopen` of a Vex `--shared` library in a simulator process, then `vex_start` | 0.9 ms to 1.2 ms, then 0.04 ms |
| `dlopen` of a new Vex library in a Mac process started from a terminal | about 5 s the first time each new file is loaded (the system's check of new code), under 1.5 ms after |

The fast restart was checked on screen: the edited text showed after the relaunch. The library experiment loaded two builds of one small Vex program (a global counter, a list of structs) into one simulator process: each ran its own `main` with its own runtime and heap, the first kept working after the second was loaded, and `dlclose` of the first left the second working. `vex build --shared --target ios-sim-arm64` of the template app itself fails to link: the frameworks of `[c.ios]` and the Objective-C runtime aren't passed to the dylib's link, and the iOS layer's classes would be inside it (see Language and toolchain needs).

## Levels

| Level | What changes | What it keeps | Where |
|---|---|---|---|
| **Full rebuild** | Anything, `ios/`, assets and `package.toml` included | Nothing; the app is reinstalled | Every device |
| **Hot restart** | Vex code | The process, the native window, the install and the run session; app state is lost | Simulators in-process (U-1017); a relaunch on phones and as a fallback |
| **Hot reload** | Vex code | `State` values whose type kept its shape, the native window, the run session | Simulators and the headless device; phones later |

The run decides the level from what changed, so the editor only says "reload" or "restart": a reload asked for when only a restart is possible becomes a restart with its reason, and a change to `ios/`, `assets/` or `package.toml` makes either a full rebuild, reported as `native change: ...`.

### Hot restart (U-1015)

On simulators in debug runs a restart is now the library swap of U-1017 below, with `main` run again and nothing carried over. What follows, the relink and relaunch, is the fallback for a swap that can't be done (a failed load, an app that doesn't answer in 10 s, release and profile runs) and the path for phones.

The Vex library is built again, the app is relinked and relaunched. On a simulator the CLI skips `xcodebuild` and `simctl install`, which cost about 4 s of the 5.5:

1. **Build** the Vex library with `vex build --target ios-sim-arm64 --archive`, with the fast compile of a reload build (Language and toolchain needs, item 4; `--debug` until it exists), into `build/ios/vex/`.
2. **Link** the Runner executable again with `clang`, from the objects of the last full build (`Runner.build/<Configuration>-iphonesimulator/Runner.build/Objects-normal/<arch>/`, listed in Xcode's `Runner.LinkFileList`), the new archive and the link line in `ios/Vex/Generated.xcconfig`, plus `-fobjc-link-runtime` and `-framework Foundation`, which Xcode adds itself. The output is written straight into the installed bundle, found with `simctl get_app_container <udid> <appId> app`.
3. **Sign** it ad hoc (`codesign -f -s -`), as simulator builds are.
4. **Relaunch** with `simctl launch --console-pty --terminate-running-process`, on the session's console, so logs keep flowing into the same run.

- **When it falls back to `xcodebuild`.** Before the first full build of the session; when a file under `ios/`, `assets/` or `package.toml` changed since the last full build; when the link line changed; when the installed bundle is gone. The fallback is the normal build, install and launch, reported with the reason.
- **Phones** restart through the normal path: incremental `xcodebuild`, `devicectl device install app`, `devicectl device process launch --terminate-existing`. A phone's installed bundle can't be changed in place.
- **What it keeps.** Nothing of the app's memory. The simulator, the install, the app's files and defaults stay, so data the app saved itself survives.

Expected: about 1.2 s from the command to the first frame on an idle machine for the template app, of which the Vex compile is 0.5 s to 0.7 s.

### Hot reload (U-1017, U-1018)

In debug builds on simulators a reload or a restart loads a new build of the app's Vex code, as a dynamic library, into the same process. The UIKit side stays, the old build stops, the new one starts (and, with U-1018, adopts the old state).

**As built (U-1017).** The app still links the whole static library that the Xcode phase writes, the iOS layer and the core together, so app projects need no change and the first launch loads nothing. The iOS layer reaches the core only through the entry table of the build it drives; at launch that is the linked build's own table. The first reload stops the linked build with `vex_stop` and moves to a library; later reloads replace one library with the next and `dlclose` the old one. The library comes from `vex build --reloadable`, which leaves out the files `[c.ios]` lists under `host` (the iOS layer) and exports `vxui_entry_get`, listed under `exports`. The loader exists only when `VEX_DEBUG` is defined on a simulator, so release builds carry none of it.

#### What is reloadable and what is the host

```
Runner executable (built by Xcode, never reloaded)
  main.m · the iOS layer (host.m, backend.m, events.m, measure.m, dump.m)
  the reload loader, in debug simulator builds only
        │  the platform contract (vxui.h) through an entry table
lib<name>.<n>.dylib (one per reload, from the app's data container)
  the program, package:ui's Vex code, its C runtime ([c]), the Vex runtime
```

- **Proposal: the whole Vex program reloads, with its own runtime.** Vex compiles a program as one C translation unit with the runtime's header included, so the collector, the heap, the task scheduler and the globals are `static` in each library. Two libraries in one process have two runtimes that never see each other, which the experiment confirmed. That rules out carrying heap objects across and makes the boundary simple: the only thing that crosses is the platform contract, which is already C and versioned by `VXUI_ABI`. The language needs no stable ABI between host and library, since no Vex value crosses it.
- **The iOS layer stays in the executable.** It holds Objective-C classes, which can't be unloaded and would be defined twice by a second library, and it owns the window and every `UIView`. It calls the core through an entry table instead of linked symbols:

  ```c
  // The runtime and core calls of one build of the program (platform/entry.h).
  typedef struct {
      uint32_t version;                   // VXUI_ENTRY_VERSION, raised when the fields change
      uint32_t abi;                       // VXUI_ABI
      void (*start)(void);                // vex_start
      int64_t (*poll)(void);              // vex_poll
      int (*wake_fd)(void);               // vex_wake_fd
      void (*stop)(void);                 // vex_stop
      void (*attach)(const vxui_backend *b, const vxui_environment *env, const char *locale);
      void (*environment_changed)(const vxui_environment *env, const char *locale);
      void (*send_event)(const vxui_event *e, const char *text, size_t len);
      void (*frame)(double time);
      void (*detach)(void);
      bool (*frame_requested)(void);
  } vxui_entry;

  const vxui_entry *vxui_entry_get(void);
  ```

  U-1018 adds `save_state`, `restore_state` and `state_report` and raises the version to 2. Version 4 adds `collect_idle` and `now_ns`, the runtime's idle collection and its clock, which the hosts call between frames ([performance](performance.md)). In release builds and on phones the table is the linked build's, so the iOS layer has one code path.
- **Native views are made again.** On a reload the host calls the old core's `detach`, which releases the backend's table and every native view, then the new core's `attach`, which mounts and commits its first frame inside one `CATransaction`, as at launch: the screen goes from the old frame to the new with nothing between. The template's screen has a few dozen views, a millisecond of work. Native-only state, such as a scroll offset, the focused field and a selection, is lost; carrying scroll offsets and focus by element path in the state snapshot is left for later.

#### One reload, step by step

As built, the CLI brings the app to the front with `simctl launch <udid> <appId>` (which activates a running app without starting it again) while the library compiles, since a suspended app never reads the control file; the host also reads the control file when its scene becomes active.

1. The CLI writes `{"state":"reloading","id":7}` to the control file in the app's data container (`simctl get_app_container <udid> <appId> data`, then `tmp/vexui-reload/`) and starts the build. The old app shows `reloading` in the banner.
2. The CLI builds `lib<name>.dylib` with the reloadable build (Language and toolchain needs, item 1) and the fast compile. On a compile error it writes `{"state":"failed","id":7,"errors":2}`, reports the errors, and stops here: the old app runs on.
3. It copies the library into the control folder as `lib<name>.7.<nanoseconds>.dylib` (a new name each time, since a loaded file can't be replaced in place and a new name is never confused with a cached one), then writes `{"state":"load","id":7,"path":"lib<name>.7.dylib","kind":"reload"}`; `kind` is `restart` for a restart, which skips steps 5 and the restore. Each control write goes to a temporary name and is renamed, so the app never reads half a file.
4. The loader in the app watches the folder with a `DISPATCH_SOURCE_TYPE_VNODE` source on the main queue and reads the control file. It runs between frames, on the main thread, never inside a frame or an event. Every control write carries `"launch":<id>`, the id the CLI gives each launch in `VEXUI_LAUNCH_ID` and writes to the control file just before it. At startup the loader carries out a request for its own launch even if it was written before the loader watched the folder, and ignores any request for another launch. The CLI also holds a request sent before the app's first frame until that frame, and its timing starts then.
5. **Save.** The old core's `save_state` walks the element tree and writes, for each element with state, its path and, for each `State` field, its position, the shape fingerprint of its type and the snapshot of its value (State transplant, below).
6. **Load.** `dlopen` the new library with `RTLD_NOW | RTLD_LOCAL`, read its entry table, check `abi`. A failure here (a missing symbol, another ABI) leaves the old library running and is reported as a failed reload with the loader's message.
7. **Swap.** Old `detach`; old `stop` (Language and toolchain needs, item 3); the host's wake source moves to the new `wake_fd`; new `start`, which runs `main`, where `app(root)` registers the root; new `restore_state`; new `attach`, which mounts with the restored state and commits.
8. The host prints one line on its console, which the CLI reads from the log stream it already has and doesn't pass on as a log line: `\x1evxui {"reloaded":7,"kept":12,"reset":1,"ms":{"save":0.3,"load":1.1,"mount":2.4}}`, or `{"reloadFailed":7,"message":"..."}` when the library didn't load, which the CLI turns into a relaunch with the message as its reason. As built the note carries `pid`, `footprintMB` and `ms` with `save`, `load`, `stop`, `start` and `mount`, and for a reload `kept`, `reset` and, when the new build adopted nothing, `fallback`. The CLI adds its own build and copy times and reports `reloaded`.
9. `vex_stop` frees the old build's heap and joins its threads before `dlclose`, so nothing of it stays but what the system keeps of its code. There is no limit on the number of swaps, and a swap never turns into a relaunch for memory: the host reports the process's footprint in each note, so growth shows in the run's events.

#### What Vex's compilation means for each kind of thing

| Thing | What happens on reload | Why |
|---|---|---|
| Functions, closures, method tables | All new; old code is never called again | The whole program is in the library; the old one is stopped |
| `State` values of plain data (numbers, strings, lists, maps, sets, optionals, records, structs and enums of those, at any depth) | Carried over when the type's shape fingerprint is equal | Snapshot in the old runtime, rebuilt in the new heap |
| `State` values holding a function, a future, a task, a channel, an isolate handle or an `extern type` | Reset to the starting value, reported | Code and runtime handles of the old library mean nothing to the new one |
| Values of interface type inside a state | Carried when the dynamic type exists with the same shape in the new program, else reset | The snapshot names the dynamic type by its qualified name |
| Shared structure: two states pointing at one list | Still shared after the reload | The snapshot keeps object identity within one save, cycles included |
| Module-level `let` and `var`, constants, `static` data | Initialised again by the new library | The new program runs `main` from the start; this is documented, and stores of `package:ui/state` (Phase 7), which are passed down from `main` rather than held in top-level variables, keep their values through the snapshot under their names in the app's store graph ([state](state.md#hot-reload)) |
| Pending tasks, timers, `onAppear` work, `.task` | Old ones stop without running more code; the new mount runs `onAppear` and starts `.task` again | A task's stack runs old code; stopping it cleanly needs no app code. Side effects such as a request in flight are repeated |
| Worker isolates | Must stop; until `vex_stop` exists a program that started one restarts instead of reloading | Their threads run old code |
| Native views | Made again from the new tree | Detach and attach of the platform contract |
| Native-only state (scroll offset, focus, selection) | Lost in the first version, then carried by element path | It isn't in Vex state |
| The GC heap of the old library | Kept until `vex_stop`, then freed with `dlclose` | Each library has its own heap |

#### State transplant (U-1018)

- **The key.** An element's path is the list of `(type id, key or position)` from the root, the ids being V-198's stable hashes. A state is found by its element's path and its position among that view's `State` fields (V-199). A view whose struct name changes, or that moves to another parent, is a new view, as in an ordinary rebuild.
- **The shape.** Each `State<T>` field carries the shape fingerprint of `T`: a hash of its structure, field names and order, field types, enum cases, type arguments and representation, recursively (Language and toolchain needs, item 5). Equal fingerprints mean the snapshot can be read into the new type; any difference resets that state.
- **Restore.** On mount, before the first `body` of a composed view, each `State` field looks up its path and position in the restored table; if the fingerprint matches, it decodes the snapshot into a new `StateBox`, else it keeps its starting value. Entries no element asks for are dropped after the first frame.
- **Proposal: a change of shape resets that view's state, not the whole app.** The developer changed that type, so that state is what they expect to lose. The whole app restarts only when the new program can't safely start from the old one at all:

| Change | Result |
|---|---|
| A body, a modifier, a string, a colour, a new view, a new screen | Reload, all state kept |
| A field added, removed, reordered or retyped in a struct held by a state | Reload; states of that type reset, reported |
| A `State` field added, removed or reordered in a view | Reload; that view's states reset by position mismatch, reported |
| A view type renamed | Reload; its subtree's state reset (new type id) |
| `main` changed, an `AppConfig` field changed, the root view's type changed | In-process restart, with the reason |
| Load failed: missing symbol, ABI mismatch | Relaunch, with the loader's message |
| `ios/`, assets or `package.toml` changed | Full build and relaunch, `native change: ...` |

**As built (U-1018).** Before the old build stops, the host calls its `save_state`: the core walks the mounted tree and, for each `State` field, records the element's path (one segment per level, the view type's name with `#key` or `@position` among its siblings), the field's position, the number of states in the view, `reload.shapeOf` of the value's type and `reload.snapshot` of the value, each state on its own, so a value that can't be carried resets only itself. The table is itself one snapshot, kept in memory the host owns across the swap. After the new build's `start`, `restore_state` hands it over, and `attach` adopts it during the first mount, before each view's first `body`: a matching shape restores the value with `reload.restore` into a new `StateBox`, without running `init` or `didSet`; anything else keeps the initial value and is reported as `{view, field, reason}`, where `field` is the state's position (`state 1`) since views list their states without names, and `reason` is `its type changed shape`, `the view's states changed` or `it holds a function, task or other value that can't be carried`. A new root view type or a changed `AppConfig` (its banner switch and whether it has an error handler) adopts nothing and the note carries `fallback`, which the CLI reports as a restart with that reason; the CLI itself turns a reload into a restart when the app's `lib/main.vx` changed. Entries no element asked for are dropped. The code that calls `vex:runtime/reload` is one file, `lib/src/reactive/transplant.vx`, and every call into it is under `os.isDebug`; release builds compile the import with stubs (`shapeOf` gives 0, `snapshot` and `restore` give nil) and carry none of it.

A crash during `start` or the first frame of the new library is a crash of the app, as in any run: the CLI reports it, and the next save does a restart.

### Faster than a reload

- **Compile only what changed.** The reload's time is almost all the C compile of the whole program: 0.12 s to emit the C, 0.5 s to 0.7 s for clang at `-O0`. Splitting the C into one unit per module, cached by content, and a precompiled runtime header would bring a one-file change of the template app to an estimated 200 ms to 300 ms. It is a language change with a cost (generic instances shared between units), so it is requested only once an app shows the need: when the `-O0` build of the largest sample app passes 1 s (item 7).
- **Report errors before compiling C.** The checker's errors are known after 0.12 s; the CLI reports them then, without waiting for clang, so a typo shows in Problems almost at once.
- **Rejected: patching single functions.** Rewriting the entry of each changed function to jump to its new version keeps every heap object, but Vex's output is one C unit with inlined calls, monomorphised generics and layouts shared across the program, so knowing which functions a change touched needs the compiler to track it per function. Large work for a few hundred milliseconds over a whole-program reload.

## Recommended order

1. **Hot restart, fast path, with the command channel and the editor (U-1015, U-1016).** No language change. Save to the new screen in about 1.2 s on a simulator, against 5.5 s for a full run today, with compile errors shown in Problems and the old app left running. `reload` behaves as `restart` and says so, so the editor's save action and buttons are the final ones from day one.
2. **The headless reload host (U-1019).** The whole loop, editor, CLI, protocol, library swap and state transplant, tested on the Mac with printed trees before any simulator.
3. **Reloadable library on simulators (U-1017),** built on items 1 to 4. Reload and restart both keep the process and the window; neither keeps state yet.
4. **State transplant (U-1018),** once shapes and snapshots exist (item 5): the reload that keeps state.
5. **The banner's row (U-1020)** with 1, and **phones (U-1021)** after 4.

## The command channel

On the `run` command's stdin, one JSON object per line, as reserved in [devices and run](devices-cli.md):

```json
{"command":"reload","id":7}
{"command":"restart","id":8}
{"command":"stop"}
```

- `id` is optional; the events of that request repeat it, so an editor can match them. Without it the CLI numbers requests itself.
- **Coalescing.** A request that arrives while one is running is queued; further requests replace the queued one, a `restart` winning over a `reload`. Three saves in a row give at most two builds.
- **Before `launched`** a request is queued and runs once the app is up; during a full build it is answered with `reloadFailed` and reason `the app is still building`.

### Events

```json
{"event":"launched","appId":"com.example.hello","pid":84849,"reload":"state"}
{"event":"reloading","id":7,"kind":"reload"}
{"event":"diagnostic","id":7,"severity":"error","message":"unknown name 'conut'","file":"/…/lib/screens/home.vx","line":10,"column":24}
{"event":"reloadFailed","id":7,"reason":"compile","errors":1}
{"event":"reloading","id":8,"kind":"reload"}
{"event":"reloaded","id":8,"kind":"reload","kept":12,"reset":[{"view":"Home","field":"draft","reason":"Draft changed shape"}],"ms":{"compile":640,"copy":3,"load":1,"mount":3,"total":690}}
{"event":"reloaded","id":9,"kind":"restart","fallback":"main changed","ms":{"compile":650,"link":190,"launch":380,"total":1240}}
```

| Event | Fields |
|---|---|
| `launched` | adds `reload`: `state` (reload keeps state; simulator debug runs), `code` (reload swaps code without state, U-1017 before U-1018), `restart` (reload requests restart), `none` (release and profile runs, where both are refused) |
| `reloading` | `id`; `kind`, `reload` or `restart`, what was asked |
| `diagnostic` | `id`; `severity` (`error`, `warning`); `message`; `file` (absolute), `line`, `column`: a compile error of a reload, which unlike `error` doesn't end the run |
| `reloadFailed` | `id`; `reason`: `compile` (with `errors`, the count), `load` (with `message`), `busy` (with `message`), `unsupported` (with `message`, on devices without reload yet, such as Android); the old app runs on |
| `reloaded` | `id`; `kind`: what was done, `reload` or `restart`; `fallback`: the reason when a reload became a restart or a full rebuild (`ios/Runner.xcodeproj changed`, `main changed`, `the program uses isolates`, `20 reloads in one process`); `kept`, the states carried, and `reset`, those started again with `view`, `field` and `reason` (reloads only); `ms`, the steps and `total`, from the request to the first frame committed |

- **Timing.** `total` runs from the moment the CLI read the command to the first frame the new code committed, which the host reports on the console with the frame's commit time. The editor adds the time from the save to the command: the 100 ms wait for further saves, then a few milliseconds.
- **Ordering.** `reloading` is always followed by `reloadFailed` or `reloaded` with the same id; `log` lines may come between. A restart's relaunch prints no `launching` or `launched` again. `reloaded` carries `pid`: unchanged after an in-process swap (as built, its `ms` has `prepare`, `compile`, `copy` and `swap`), new after a relaunch.
- **The existing `error` event** still ends the run, as now; reload compile errors use `diagnostic` so the run goes on. **Proposal:** the protocol version stays 1, since every addition is a new event or field that old readers skip.
- In the terminal, without `--json`, `r` and `R` send the same requests, and results print as `Reloaded in 690 ms (12 states kept, 1 reset: Home.draft, Draft changed shape)`.

## VS Code (U-1016)

**Proposal:**

| Contribution | Behaviour |
|---|---|
| Setting `vexui.hotReloadOnSave`, boolean, default `true` | Saving a `.vx` file inside the app's folder or its path dependencies, while a `vex-ui` session has `launched`, sends `reload`. Saves within 100 ms of each other send one request. Auto-save after a delay counts as a save |
| Command `vexui.hotReload`, "Hot Reload", icon `$(zap)` | Sends `reload`; in the debug toolbar while a `vex-ui` session runs (`debug/toolbar`, `when: debugType == 'vex-ui'`) and in the command palette |
| Command `vexui.hotRestart`, "Hot Restart", icon `$(debug-restart)` | Sends `restart`, same places, and on ⇧⌘F5 (Ctrl+Shift+F5) while a `vex-ui` session runs |
| Editor title of `.vx` files | Both buttons, while a `vex-ui` session runs |
| The toolbar's own Restart button | A hot restart too: the adapter answers `supportsRestartRequest` and turns the `restart` request into `{"command":"restart"}` instead of ending and starting the session, which would rebuild with `xcodebuild` |

- **Status.** A status bar item next to the device picker: `$(sync~spin) Reloading…`, then `$(zap) Hot reload in 0.69 s · kept 3` (`, reset 1` when states started again) for a few seconds, `$(debug-restart) Hot restart in 1.24 s: main changed` when a reload became a restart, `$(debug-restart) Restarted in 1.24 s: main changed`, or `$(error) Reload failed: 1 error`, which stays until the next reload and opens Problems when clicked. Reset states print in the Debug Console, one line each.
- **Problems.** `diagnostic` events go into the extension's `vex-ui` diagnostic collection, the one build errors use, replacing the last reload's; a successful reload clears it. The language server's own diagnostics are left alone.
- **Buttons follow the device.** From `launched`'s `reload` field: `none` hides both, `restart` shows the restart button and makes the lightning a restart with a tooltip saying so.
- The save trigger, coalescing and status live in `runSession.ts`; the adapter writes requests to the CLI's stdin, which `CliProcess` keeps open for that.

## The debug banner's row (U-1020)

The corner badge replaced the banner and its panel on 2026-12-04 ([debug badge](debug-banner.md)), so this row has no place yet; its states and the control file below stand, and where they show is decided with U-1020.

The panel's `reload` row, which the [debug banner](debug-banner.md) leaves out until reload exists, is shown only when the app runs under a reload session (its control folder exists), so an app started from Xcode or the home screen shows none:

```text
reload    ready · 0.7 s
reload    reloading
reload    failed · 1 error
reload    restart only
```

- `ready` with the last reload's total, `reloading` from the control file's `reloading` until the swap, `failed` with the error count until the next success, and `restart only` when the library isn't reloadable (U-1015 before U-1017, phones).
- The state comes from the control file, which the loader reads into the core with the reloadable build, and which the first version reads from Vex with `vex:fs`. With the hot restart (U-1015) the CLI launches simulator apps with `VEXUI_RELOAD_DIR` set to `tmp/vexui-reload` in the app's data container and replaces `state.json` there, whole, at each step: `{"state":"reloading","id":7}` when a request starts, `{"state":"failed","id":7,"errors":1}` when it fails, and `{"state":"ready","id":7,"ms":1240}` once the relaunched app has drawn its first frame. Without the variable, or before the first request, the row shows `restart only` until reload exists. `reloading` and `failed` are shown by the old process before it is replaced, so they are real.
- Debug builds of the iOS host print `\x1evxui {"frame":1}` once the first frame is committed; the CLI times restarts by it and keeps it out of the log.
- Nothing of it exists in release builds (`os.isDebug`).

## Devices

| Device | Restart | Reload |
|---|---|---|
| iOS simulator | Library swap in the running app (U-1017), about 1.3 s; relink and relaunch as the fallback | Library swap, U-1017, then state with U-1018 |
| Headless | The program runs again | Library swap in the headless host, U-1019 |
| iPhone | Incremental `xcodebuild` and `devicectl`, about 6 s to 10 s | Not in the first versions. iOS loads only code signed for the device, and an app can't load a library written into its container unless it is signed with the developer's own certificate and allowed by the app's entitlements. U-1021 tries a library signed on the Mac with the developer's identity and copied with `devicectl device copy to`; if iOS refuses it, phones keep restart, and say so in `launched` |
| Android emulator and phone | Phase 4 | Expected to work: an app may `dlopen` a library from its own files folder, which `adb push` and `run-as` reach in debug builds. Designed with Phase 4 on the same entry table |

## Testing

- **Headless first (U-1019).** A small C program, `vxui-reload-host`, runs on the Mac: it loads an app library with `dlopen`, attaches the headless backend, prints the printed tree after each frame as `log` lines, and swaps libraries on the same control file as the simulator loader. `run --device headless` uses it for app projects, so the editor, the CLI and the protocol are tested with no simulator.
- **Transplant tests.** Fixture apps in `packages/ui/test/reload/` come in versions, `v1/` and `v2/`, built into two libraries by the test script. Each test runs v1, sends events (taps, text), reloads v2 and compares the printed tree and the `reloaded` event with an expected file: a body change keeps every state; a struct field added resets exactly that state; a renamed view resets its subtree; two states sharing a list still share it; a state holding a closure resets with its reason; `.task` starts again; a module `var` starts again; a compile error leaves v1's tree unchanged; `main` changed gives a restart. They run in `tools/check.sh` on macOS. The Mac's check of new code costs about 5 s per new library when the terminal isn't listed under Developer Tools in the system's privacy settings; the tests build each library once and assert no timing on the Mac.
- **Unit tests** of the CLI: request coalescing, the control file, reading `\x1evxui` lines out of the log, and every new event's JSON.
- **Simulator check.** `tools/reload-check.sh` runs on `vex-temp` only, with a unique bundle id that it uninstalls at the end, like `tools/cli-check.sh`: it creates the template app, runs it, edits the counter's text, sends `restart` and `reload`, waits for `reloaded`, checks the new text through the debug dump, taps the button three times before a reload and checks the count is still 3 after it, and records each `total`. It stays out of `tools/check.sh`.
- **The extension's tests** feed a fake CLI that echoes requests and answers with recorded events, checking the save trigger, coalescing, the status text and Problems.

### Targets

For the template app on an idle Apple silicon Mac and the newest simulator, from the request to the first frame committed (`total`), median of five runs in `tools/reload-check.sh`:

| Path | Target | Budget |
|---|---|---|
| Compile error reported | 300 ms | checker 120 ms; clang not run |
| Hot restart, fast path (U-1015) | 1,200 ms | compile 600, link 200, sign 50, launch and first frame 350 |
| Hot reload, library swap (U-1017, U-1018) | 800 ms | compile 600, copy 10, save and restore 10, load 5, mount and first frame 20, slack 155 |
| Hot reload with per-module compile (item 7, later) | 300 ms | compile 150 |
| Full rebuild (`ios/` changed) | as `xcodebuild` | 4 s to 5 s plus install |

A target missed by more than half is a failure of the check; the result table goes into the PR that changes the path.

## New public API

All need the owner's approval:

- Setting `vexui.hotReloadOnSave` and commands `vexui.hotReload` and `vexui.hotRestart` (names above).
- The protocol additions: `id` on commands; the `reloading`, `diagnostic`, `reloadFailed` and `reloaded` events; `reload` on `launched`.
- The banner's `reload` row and its four texts.
- No new Vex API for apps: reload is invisible to app code. `vxui_entry` and the control file are internal to the framework and its host.

## Alternatives

| Option | Why not chosen |
|---|---|
| Restart only through `xcodebuild` and `simctl install` | Measured at 5.5 s, of which 4 s is the build system and install; the in-place relink gets the same app in 1.7 s under load |
| Runtime in the host, one shared heap, the new library adopting old objects in place | Needs the runtime split out of the program into a shared library with exported thread-local heaps, a deregistration of the old library's globals as roots, and stale method tables and closures detected in every object; old objects would still point at old code. Snapshotting a few kilobytes of state costs under a millisecond and needs none of it. Kept open if snapshots ever prove slow |
| Requiring `Codable` on state types to carry them over | An API burden on every app type for a debug feature; a compiler-derived snapshot covers every plain data type with nothing written |
| Keeping the native views and having the new core adopt their ids | The new core would have to rebuild its element tree to match the old ids exactly; a fresh mount inside one transaction costs a millisecond and shows no flicker |
| A socket between the CLI and the app for requests and replies | A port or a socket path to manage per run; the app's console already reaches the CLI, and a file in the app's own container is the simplest request channel a simulator offers |
| Posting a system notification with `simctl spawn notifyutil` | A process launch per reload (about 0.4 s for `simctl spawn`); a folder watch costs nothing |
| Patching changed functions in place | See Faster than a reload |

## Language and toolchain needs

For `../VEX/BACKLOG.md`, as parts of V-500 (hot reload runtime) unless marked otherwise, in the order the framework needs them.

Items 1 to 4 shipped in vex-lang (`ea1719d`): `--reloadable` with `host` files, `[c] exports`, `vex_stop()` and `--opt`; item 5 shipped as `vex:runtime/reload` (`bfd1ab5`), importable in release builds since `65ebaad`. Item 7 is still open.

1. **A reloadable build of an app.** `vex build --target ios-sim-arm64 --reloadable` (or `--shared` with a host split) writes two outputs: `lib<name>.dylib` with the program, the Vex runtime and the packages' C sources, linked with the frameworks and libraries those sources declare; and `lib<name>-host.a` with the C sources a package marks as host-side, which the executable links. Marking: `[c.ios] host = ["platform/ios/host.m", "platform/ios/backend.m", ...]`. Today `vex build --shared --target ios-sim-arm64` of the template app fails to link: `[c.ios]` frameworks (UIKit, QuartzCore, CoreGraphics) and Foundation and the Objective-C runtime aren't passed to the dylib link (`Undefined symbols ... _OBJC_CLASS_$_NSObject, _CFRunLoopGetMain`), and the Objective-C classes would be inside the reloadable library. The missing frameworks are a bug on their own.
2. **Exported C symbols of packages.** A `--shared` library exports only `vex_start`, `vex_poll`, `vex_wake_fd`, `vex_release`, the task switch and `export fn`s (8 symbols for the test program). A package needs to export a C function of its own, here `vxui_entry_get`: `[c] exports = ["vxui_entry_get"]`, kept visible in `--shared` and `--reloadable` builds.
3. **`vex_stop()`.** Ends a library's runtime started with `vex_start`, on its thread: no more Vex code runs (tasks and timers are dropped without running `defer` blocks), isolates are stopped and their threads joined, the wake descriptor is closed, and every page and large object of the heap is returned to the system, so that `dlclose` then frees all of it. A later call into the library stops with a message naming the function. Without it each reload keeps the old heap and isolates' threads alive.
4. **A fast compile with debug semantics.** An optimisation level for builds that keep `os.isDebug`, `VEX_DEBUG` and traces: `--opt 0|1|2|3` on `vex build`, also read by `--xcode` from a build setting (`VEX_OPT`). Today a debug configuration builds with `-O3` (1.85 s for the template app) and `--debug` (`-O0 -g`, 0.67 s) is refused with `--xcode`.
5. **Shape fingerprints and state snapshots,** in debug builds only, compiled only where used under `os.isDebug`:
   - `runtime.shapeOf<T>() -> int`: a hash of `T`'s structure (field names in order, field types, enum cases with their payloads, type arguments, and whether the struct is stored by value, V-823), recursively, equal across two builds when the declaration's shape is unchanged and different otherwise.
   - `runtime.snapshot<T>(value: T) -> [byte]?`: encodes the value graph, keeping shared objects shared and cycles, with each interface value's dynamic type by qualified name and shape; nil when it reaches a function value, future, task, channel, isolate handle or `extern type`.
   - `runtime.restore<T>(bytes: [byte]) -> T?`: decodes into the current program's heap; nil when a shape differs or a dynamic type doesn't exist in this program, which needs a decoder table for the concrete types converted to interfaces.
6. **Stable type ids across builds.** Already V-198 (FNV-1a of the qualified name); kept as a requirement: element paths depend on it, and it must hold between two library builds of one program.
7. **Incremental compile (later, when needed).** One C unit per module, cached by content hash, with generic instances placed so that a change to one module recompiles only it and the instances it owns, and a precompiled runtime header. Filed when the `-O0` build of the largest sample app passes 1 s.

Not needed: a stable ABI between the host and the reloaded code beyond the platform contract, and symbol versioning, since each library carries its own runtime and is loaded with `RTLD_LOCAL`, and no Vex value crosses the boundary.

## Tasks

| Task | Needs |
|---|---|
| U-1015 Hot restart on simulators, the command channel and its events | nothing new |
| U-1016 Editor: reload on save, toolbar buttons, status and Problems | U-1015 |
| U-1017 Reloadable library on simulators: host split, entry table, loader | items 1 to 3 |
| U-1018 State transplant by element path and shape | item 5, U-1017 |
| U-1019 Headless reload host and transplant tests | items 1, 2 (macOS), then 5 |
| U-1020 The debug banner's `reload` row | U-1015 |
| U-1021 Reload on phones | U-1018 |

U-1005 is done when U-1015 to U-1019 are; U-1012's reload part is U-1016.
