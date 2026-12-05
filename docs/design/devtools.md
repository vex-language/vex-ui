# DevTools

Status: the first version (U-1022 to U-1029) is approved with conditions (2026-12-04), amended to meet them. U-1008, U-1009, U-1012, with U-1010's frame timeline. The Full feature map (U-1030 to U-1053), Profile mode and the map's additions U-1054 to U-1072 are approved (2026-12-04), with the answers in Decisions; package panels' app API and U-1071 are **Later**, until protocol v1 is declared stable. The additions are the source debugger, slow animations, oversized images, inspector options, frame analysis, tracing toggles, import and export, profiler, memory, network, log and size extras, package panels, attaching to a running app, the property editor and the on-device performance overlay.

Tools that look inside an app while it runs from the editor: its view tree with each view's properties and frame, a highlight on the device for the selected view, frame timings, the framework's log, the environment, and later each view's state, what it depends on, and the events that changed it. This doc fixes how the tools reach a running debug app, the protocol they speak, where their interface lives, the editor's button and commands, what stays out of release builds, and the order to build it in, then the Full feature map of everything DevTools should grow into, in stages. Choices open for review are marked **Proposal**; new public names are collected under New public API.

## Goals

- **One click from a running app.** A button in the debug toolbar opens the tools on the app the session runs; nothing else to install or start.
- **Free when unused.** A debug app that nobody inspects pays for one idle listening socket and nothing else: no timers, no tree walks, no work per frame beyond the counters the [debug banner](debug-banner.md) already keeps.
- **Never in a release build.** No code, no strings, no open port.
- **One implementation.** The VS Code panel, a later JetBrains panel and the tests speak the same protocol to the same server in `package:ui`.

## Where things stand

- `vex-ui run --device <simulator> --json` streams the app's console as `log` events and reads `reload`, `restart` and `stop` from stdin ([devices and run](devices-cli.md), [hot reload](hot-reload.md)). Lines the host prints for the CLI start with `\x1evxui ` and are kept out of the log (`hostNote` in `tools/cli/lib/src/run/session.vx`).
- The renderer already gathers what the tools show: an internal `FrameStats` per frame (rebuilt and skipped elements, records, buffer bytes, build, diff, layout and commit times), a rebuild count per element, and `debugTree(root)`, which prints the element tree with type, key, native id and kind ([render pipeline](render-pipeline.md), Debug support). The headless printer formats native properties as snapshot tests read them ([testing](testing.md)).
- Every state source has a version and a list of readers ([state core](state-core.md)), which is the dependency graph's raw material.
- Primitive views, `ForEach`, `State` and `.id(...)` record where they were created as an internal `origin: SourceLocation = #callerLocation`; composed views made by the app record nothing ([errors](errors.md)).
- The VS Code extension runs apps through the `vex-ui` debug type, with Hot Reload and Hot Restart in the debug toolbar.

## Transport

**The debug app serves the protocol itself, on a loopback TCP port, as JSON lines. The CLI sets it up and tells the editor where it is; the editor connects directly.**

```
VS Code extension host ──TCP 127.0.0.1:<port>, JSON lines──▶ app (debug build: debug C socket, package:ui DevTools server)
        ▲                                                         │
        │ run --json: {"event":"devtools","uri":…,"token":…}       │ console: \x1evxui {"devtools":{"port":…}}
        └──────────────────────── vex-ui run (CLI) ◀──────────────┘
```

1. In `debug` mode the CLI makes a token of 128 random bits, new for each run and written as 32 hex digits, and launches the app with `VEXUI_DEVTOOLS_TOKEN` set: `SIMCTL_CHILD_VEXUI_DEVTOOLS_TOKEN` for `simctl launch`, the environment of the child for the headless reload host. It never prints the token in the log or for people. The bits come from `getentropy`, through an `extern fn` in the CLI: `vex:random` isn't cryptographically strong (its docs say it isn't for keys), and `vex:crypto` is kept out of this path (Release size). The app never makes a token; it only compares one.
2. At start, when the variable is set and `os.isDebug` holds, the app opens a listener on `127.0.0.1` with port 0, letting the system choose the port, and prints `\x1evxui {"devtools":{"port":53122,"protocol":1}}`. Without the variable it opens nothing.
3. The CLI reads that note from the console it already streams and emits a `devtools` event, after setting up any port forwarding the device needs, so the address is always one on this Mac.
4. The extension connects with Node's `net` and sends `hello` with the token. After a restart or a reload the app prints a new note, the CLI emits a new `devtools` event, and the extension reconnects.

A simulator app shares the Mac's loopback, so its `127.0.0.1` is the Mac's and the port is reachable with no forwarding: the first version works there and on the headless reload host (U-1019), a Mac process. Physical devices need port forwarding, added later by the CLI: iPhones through a `devicectl` tunnel to the phone's loopback port (Apple's supported path), Android emulators and phones through `adb forward tcp:0 tcp:<port>` (Phase 4). The protocol and the editor don't change; the `devtools` event just names the forwarded port.

### Why this transport

| Option | Verdict |
|---|---|
| **App serves loopback TCP, JSON lines** | **Chosen.** Two-way, streaming and fast; plain POSIX sockets, no library; works the same on simulators, headless and (with forwarding) Android; the CLI stays a setup step and isn't in the data path, so a large tree costs one copy |
| App serves a WebSocket | Needed only by a browser page. `vex:net` has no WebSocket or HTTP server, so `package:ui` would carry its own handshake and framing. A plain socket also can't be reached by a web page in a browser, which removes a whole class of drive-by connections |
| CLI relays over the console and the control channel | App to CLI is the console, shared with the app's log and line-limited; CLI to app is the control file of hot reload, which is simulator-only and polled by a folder watch. A tree of thousands of nodes as one console line, and a request round trip through a file, are both poor |
| Files, as hot reload's `state.json` | No streaming, a write and a read per message, simulator-only |

### Security

- **Loopback only.** The listener binds `127.0.0.1` and nothing else, never every interface, so nothing on the network sees it and iOS shows no local-network prompt.
- **Debug only.** The server is compiled only under `os.isDebug` in Vex and `VEX_DEBUG` in C; release builds contain none of it (Debug-only guarantees).
- **A token per run.** 128 random bits, new for each run. The first message must be `hello` with it, within 2 seconds of connecting; anything else closes the connection. The socket itself enforces the deadline with a timer, closing a client that has sent nothing with `{"error":{"code":"timeout"}}`, so a silent local process can't keep the one client slot. The comparison takes the same time whatever the token sent: lengths are checked first (a length isn't secret), then every byte pair is XORed into one accumulator with no early exit, in a few lines of Vex, so no crypto module is needed. The token keeps out other processes and users on the same Mac, which share the simulator's loopback.
- **Refused without a token.** Without `VEXUI_DEVTOOLS_TOKEN`, as when the app is started from Xcode or the home screen, no port is opened at all.
- **One client at a time.** While a client is connected, further connections are refused: closed at once with `{"error":{"code":"busy"}}`. The extension closes its connection when the panel closes or the session ends, and reconnects when the panel opens again, so reopening the panel just works.
- **The webview never holds the socket or the token.** The extension host connects; the panel talks to the extension host through webview messages under a strict content security policy.

## Protocol

JSON lines with the rules of the run protocol: UTF-8, one object per line, no raw newline inside, absent fields left out rather than `null`. A line may be at most 16 MB once `hello` is accepted, and 4 KB before; a longer line closes the connection with `{"error":{"code":"tooLong"}}`.

- **Requests** `{"id":4,"method":"tree.get","params":{…}}`; **responses** `{"id":4,"result":{…}}` or `{"id":4,"error":{"code":"unknownNode","message":"…"}}`; **events** `{"event":"frames",…}`, unrequested.
- **Versions.** `hello` carries `protocol`, raised only for changes an existing reader can't skip, as for the run protocol. New methods, events and fields don't raise it; each side ignores what it doesn't know. `capabilities` in the answer lists the methods this app offers, so a newer panel greys out what an older framework lacks.
- **Node ids** are the element's serial number in this process, unique for its lifetime. Each node also has a `path` (types and keys from the root), which the panel uses to select the same view again after a reload or restart.
- **Frames** are in points, in window coordinates, `[x, y, width, height]`.

### Connecting

```json
{"id":1,"method":"hello","params":{"protocol":1,"token":"9f2c…","client":"vscode 0.2.0"}}
{"id":1,"result":{"protocol":1,"appId":"com.example.hello","pid":84849,"vex":"0.1.0","ui":"0.1.0","abi":"1.3","platform":"ios","osVersion":"26.4","capabilities":["tree.get","node.get","node.select","env.get","logs.get","subscribe"]}}
```

### Requests

| Method | Params | Result | Task |
|---|---|---|---|
| `hello` | `protocol`, `token`, `client` | as above | U-1022 |
| `tree.get` | `root` (default the app's root), `depth` (default all) | `{"frame":812,"root":Node}`, with `more` on nodes whose children were cut by `depth` or by the 5,000-node limit | U-1022 |
| `node.get` | `node` | `NodeDetails` | U-1022, fuller in U-1023 |
| `subscribe`, `unsubscribe` | `streams`: any of `frames`, `stats`, `tree`, `logs`, `env`, `events` | `{}` | U-1022 |
| `node.select` | `node`, or none to clear | `{}`; the device highlights the view | U-1023 |
| `overlay.set` | `bounds`: draw every native view's frame on the device | `{}` | U-1023 |
| `env.get` | | the window's `Environment` values | U-1024 |
| `logs.get` | `since` (sequence number) | the buffered framework entries | U-1024 |
| `rebuilds.reset` | | `{}`; every element's count starts again from 0 | U-1026 |
| `state.get` | `node` | the node's states (State panel) | U-1026 |
| `deps.get` | `node` or `state` | what it reads and who reads it | U-1027 |
| `events.get`, `events.step` | `since`; `to` (event number) | the event log; stepping restores the states as they were after that event | U-1028 |
| `pick.set` | `on` | `{}`; while on, a tap on the device selects a view instead of reaching the app, and sends `picked` | U-1029 |

`Node`:

```json
{"node":412,"type":"Counter","kind":"composed","key":"3","path":"App/Home/Column/Counter#3",
 "origin":"lib/screens/home.vx:14:9","native":{"id":37,"kind":"label"},"frame":[16,63,64,20],
 "rebuilds":3,"testId":"count","children":[…],"more":12}
```

`kind` is `composed`, `native`, `folded` or `promoted`, as `debugTree` names them. `origin` is the creation site when the view has one (Jump to source).

`NodeDetails` adds `view`, the view value as the language prints it (`Counter(title: "Taps")`, its `State` fields shown by position); `properties`, the last native properties sent, formatted as the headless printout formats them, so the panel and snapshots read alike; `modifiers`, the folded wrappers with their own origins; and from U-1023 `layout`: the last offer, the measured size, the frame, and the flex, padding and alignment of the node's layout modifiers.

### Events

| Event | Fields | Sent |
|---|---|---|
| `frames` | `frames`: a list of `{"n":812,"at":10450.2,"build":0.21,"diff":0.04,"layout":0.12,"commit":0.31,"total":0.68,"rebuilt":2,"skipped":40,"records":3,"bytes":96}`, times in milliseconds, `at` since launch | Subscribed to `frames`: batched, at most 10 a second, only when app frames ran |
| `stats` | `fps`, `renders`, `heapBytes`, `liveBytes`, `collections` | Subscribed to `stats`: once a second while app frames run, one last time when they stop, then nothing while idle |
| `treeChanged` | `frame` | Subscribed to `tree`: after an app frame that mounted, removed or moved elements, at most 4 a second; the panel asks again for what it shows |
| `log` | `seq`, `level` (`error`, `warning`, `info`), `message`, `source` (`onAppear of Profile`), `origin`, `trace`, `at` | Subscribed to `logs` |
| `environmentChanged` | the values that changed | Subscribed to `env` |
| `picked` | `node` | While `pick.set` is on |

- **What isn't sent.** The app's own `print` output already reaches the editor as the run's `log` events; the Logs panel merges those with the framework's entries by time, so nothing is sent twice.
- **Back-pressure.** Writes are awaited. While one is outstanding, further `frames` batches are merged into the next and `treeChanged` notices collapse into one, so a slow panel slows nothing in the app; a `frames` batch says how many frames it merged in `dropped`.
- **Never inside a frame.** The server's tasks run between frames on the main isolate's event loop, like any task. Answering `tree.get` for a large tree costs a walk and its encoding, a few milliseconds per thousand nodes, paid only when asked.

### Run protocol additions

```json
{"event":"devtools","uri":"tcp://127.0.0.1:53122","token":"9f2c…","protocol":1}
```

- Emitted after `launched` once the app has printed its note, and again after each restart or reload that started a new server; the newest replaces the old. Only `debug` runs emit it. Its absence means the run has no DevTools, which the editor shows as a disabled button with the reason in its tooltip.
- **Proposal:** the run protocol stays at version 1; this is a new event old readers skip.

## Interface

**Proposal: a VS Code webview panel, opened by the toolbar button, beside the editor.** It needs no extra install, follows the editor's theme through its CSS variables, and its links open `.vx` files in the editor it sits in. A browser page served by the CLI, for terminal users and as a fallback, comes later if asked for (Decisions); it would need an HTTP and WebSocket server in the CLI.

- One panel, which follows the active `vex-ui` debug session; it shows the device and app in its title and reconnects by itself when the session's `devtools` event changes.
- Plain TypeScript and CSS, bundled with the extension, no runtime dependencies. The panel keeps no state the extension host doesn't also hold, so it is dropped when hidden (`retainContextWhenHidden: false`) and rebuilt when shown.

### Panels, first version

- **Inspector** (U-1022, U-1023). The element tree on the left: composed views in the default colour, native ones with their kind, folded modifiers hidden behind a toggle and listed under the view they fold into, each row with its rebuild count when above zero. Selecting a row shows its details on the right: the view value, native properties, modifiers, layout (a box diagram of size and padding), and a link to its origin. Selecting also highlights the view on the device with a translucent blue rectangle (`#3B82F6` at 30%) over its frame, which follows the view as it moves. A toolbar toggles layout bounds of every native view on the device, and refreshes.
- **Performance** (U-1022, the frame timeline of U-1010). A bar per app frame, stacked by stage (build, diff, layout, commit), with a line at the display's frame budget (16.7 ms at 60 Hz); the live numbers of the debug banner above it (frame time, fps, renders per second, layout time, heap); a table of the selected range's frames, sortable by total. Pause and clear. Frames run only when something changed, so an idle app draws no bars and says `idle`, as the banner does.
- **Logs** (U-1024). The run's output and the framework's entries in one list, filterable by level and text; errors show their source, their trace, and their `.vx` lines as links.
- **State** (U-1026). The selected view's `State` fields with their values, types and versions, and the rebuild count; a missed `update` shows as a value that changed while the version didn't. Fields are named by the field names `Fields<T>` gains in debug builds (gap 2, approved and in progress): `count` rather than `state 1`. Until that lands, U-1026 ships with positions (`state 1 · int · 3`) and the protocol's `name` field is left out, so the panel picks names up with no protocol change; the [errors](errors.md) messages switch to names at the same time. The environment the view sees sits here too (U-1024).

### Later

- **Dependency graph** (U-1027): for the selected view, the states and derived values it reads, and for a state, every view that reads it, drawn as a small graph around the selection rather than the whole app.
- **Event log with stepping back** (U-1028): each native event with its handler, the states it wrote with before and after values, and the dropped events count of the [event model](events.md); choosing an earlier event restores every state to its value after that event, using the snapshots of `vex:runtime/reload` that hot reload uses, until the developer resumes. Recording is off until the panel turns it on.
- **Pick on device** (U-1029): tap a view on the simulator to select it. Needs a touch location in events, which the gesture work (U-902) brings.

### Mockup

```text
┌─ Vex UI DevTools ── iPhone 17 · com.example.hello ───────────────────── ● connected ─┐
│  Inspector   Performance   Logs   State                       ⟳ refresh   ▢ bounds    │
├────────────────────────────────────┬─────────────────────────────────────────────────┤
│ ▾ App                              │ Counter                lib/screens/home.vx:14 ↗ │
│   ▾ Home                       ⟳ 2 │ ── View ──────────────────────────────────────── │
│     ▾ Column                       │ Counter(title: "Taps")                           │
│       ▸ TitleBar                   │ ── Native ────────────────────────────────────── │
│       ▾ Stack                      │ label   text "Count: 3"   font 48 bold           │
│         ▾ Column                   │ ── Modifiers ─────────────────────────────────── │
│             label  Text "You have" │ padding 16             lib/screens/home.vx:15 ↗  │
│ ▶         ▸ Counter            ⟳ 3 │ ── Layout ────────────────────────────────────── │
│             button Button "+"      │ frame   16, 63   64 × 20     offered 0…343 × 0…∞ │
│                                    │   ┌──────────── padding 16 ────────────┐         │
│                                    │   │              64 × 20               │         │
│                                    │   └────────────────────────────────────┘         │
├────────────────────────────────────┴─────────────────────────────────────────────────┤
│ Performance                                                                           │
│ frame 0.8 ms · 60 fps · renders 12/s · layout 0.1 ms · heap 12.4 MB      ❚❚  clear    │
│ ms 16.7 ┤- - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -    │
│         │        █                                                                    │
│         │ ▂ ▁ ▁ ▂█▁ ▁ ▃ ▁ ▁        ▂ ▁                                                │
│         └──────────────────────────────────────────── build ▇ diff ▇ layout ▇ commit ▇│
│   #   total  build  diff  layout  commit  rebuilt  records                            │
│ 812   0.68   0.21   0.04  0.12    0.31    2        3                                  │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

The Performance panel is a tab of its own; the mockup shows it docked below the Inspector, which the panel offers when it is wider than tall.

## Editor integration (U-1012)

**Proposal:**

| Contribution | Behaviour |
|---|---|
| Command `vexui.openDevTools`, "Open DevTools" (palette: "Vex UI: Open DevTools") | Opens the panel on the active `vex-ui` session, or brings it to the front. Enabled while the session has had a `devtools` event (context key `vexui.devtoolsAvailable`) |
| Debug toolbar button | The same command, `when: debugType == 'vex-ui'`, group `navigation@100`: the toolbar's own items use orders up to Stop's, so it sits last, after Stop and the reload buttons. The icon is the `$(inspect)` codicon in the theme's icon colour, as the toolbar's other buttons are, so it fits every theme, high contrast included; the panel's tab, whose icon can only be a file, has the same glyph as light and dark SVGs in `images/` in the codicon colours. Disabled, with the reason as tooltip, in profile and release runs and on devices without DevTools |
| Status bar item | `$(inspect)` beside the reload status while a `vex-ui` session runs: tooltip "Open DevTools (iPhone 17)", greyed until `devtools` arrives, `$(inspect) DevTools` with a dot while the panel is connected. Clicking runs the command |
| Setting `vexui.devtools.openOnLaunch`, boolean, default `false` | Opens the panel when a session's first `devtools` event arrives |

### Jump to source

- A node's `origin` and each modifier's link open the file at the line and column in the editor. `file` in a `SourceLocation` is relative to the project folder; `package:<name>/…` resolves through the app's `package.toml` path dependencies, as the extension already finds the CLI.
- **What has an origin today:** primitive views, `ForEach` rows (the `ForEach`'s line), views keyed with `.id(...)` (that call's line) and `State` (where it was created). **What doesn't:** composed views made by the app, such as `Counter(title:)` in a parent's `body`, since `package:ui` can't add a field to an app's struct.
- **In three steps,** following the language work vex-lang approved (gap 1):
  1. **Now:** a composed view links to the nearest descendant with an origin, which lies in its own `body`, marked as such.
  2. **With `Type.declaredAt`** (the declaration's location, `nil` in release builds): every node gets `declaredAt`, and a composed view's link goes to `struct Counter` itself. The protocol adds the field to `Node`; the panel prefers `origin`, then `declaredAt`, then the descendant. This is U-1025's main part.
  3. **With creation-site fields,** after their own design in vex-lang: `View` asks for one, every composed view gets an `origin` of where its parent's `body` made it, and the panel shows both links, "made at" and "declared at". A later task once the feature exists.
- The other direction, from the cursor in a `.vx` file to the view in the tree, comes after: the panel matches the cursor's line against origins it has seen (a command "Reveal in DevTools").

## Debug-only guarantees

- **Release.** Every line of the server, the log buffer and the highlight layer sits behind `if os.isDebug { … }`, a constant, so a release build compiles none of it, as the debug banner does; the socket's C file is inside `#ifdef VEX_DEBUG`, as parts of the iOS host already are. `profile` runs build `Release` today, so they have no DevTools either, until the proposed Profile mode gives them a build of their own. A test in `tools/check.sh` builds the template app in release and checks that the library holds none of the server's strings (`vxui-devtools`, `"method"`) and no `vxui_devtools_` symbol, and that its size is within 1 KB of the same build without the DevTools sources.

### Release size

Importing a module links its C packages and system frameworks into every build, even when it is reached only under `if os.isDebug`: `vex:crypto` took a release build from 72 KB to 187 KB in vex-lang's measurement. A fix is queued in vex-lang. Until it lands:

- **No `vex:crypto` in the app.** The token is made by the CLI with `getentropy` and compared in Vex (Security).
- **No `vex:net` in the app.** The socket is a small debug-only C file, `runtime/devtools.c` in the package's `[c]` sources: `socket`, `bind` to `127.0.0.1`, `listen`, `accept`, non-blocking `read` and `write`, splitting input into lines and buffering output, all inside `#ifdef VEX_DEBUG`, using only the C library, so a release build gets an empty object. The host watches the listening and connected descriptors on its own run loop, as the reload loader watches its folder: a `DISPATCH_SOURCE_TYPE_READ` source on the main queue in the iOS host, the poll loop of the headless reload host. When one is readable, between frames and on the main thread, it calls `vxui_devtools_poll()`, which accepts, reads, and hands each complete line to Vex through an `export fn`; Vex answers through an `extern fn vxui_devtools_send`. Nothing runs and nothing is woken while no descriptor is readable.
- **One seam.** Vex sees the transport only through `src/debug/devtools/transport.vx` (`start(token)`, lines in, `send`, `close`). Once vex-lang's fix lands, that file may switch to `vex:net`, and be the only one in the package to import it; the protocol, the server and the hosts' callers don't change.
- **Started only by the CLI.** Without `VEXUI_DEVTOOLS_TOKEN` nothing is opened: no listener, no buffer.
- **Not connected.** One listening socket the host's run loop watches, which keeps no timer and wakes nothing until a client connects, so an idle app stays idle and `vex_poll` reports nothing to wait for. Frame timing is the banner's existing clock reads; rebuild counts are an increment per rebuild in every build already. The only other work is the log ring buffer: the last 500 framework errors and warnings, appended when one happens.
- **Connected, not subscribed.** Nothing is pushed; requests are answered when made.
- **Its own frames don't count.** The highlight and bounds layer is a marked subtree in the debug root wrapper, beside the banner, excluded from `FrameStats`, `fps` and `renders` the way the banner's frames are. It isn't in `tree.get`. Its native view lets touches pass through (an internal property, below).
- **Checked by tests,** on headless: with the server listening and no client, `settle()` then 10 seconds of test clock runs no frame and leaves no task or timer; a pump with nothing dirty allocates nothing; with `frames` subscribed, an app frame adds at most one bounded batch.

## Inside the framework

- **Where.** `packages/ui/lib/src/debug/devtools/`: `transport.vx` (the seam over `runtime/devtools.c`), `server.vx` (hello, the token check, dispatch), `tree.vx` (nodes from the element tree, reusing `debugTree`'s walk and the headless property formatter), `frames.vx` (subscriptions over `FrameStats`), `highlight.vx` (the layer's views), `logs.vx` (the ring buffer, fed by the reporting path of [errors](errors.md)). Nothing in it is public; `lastFrame()` stays internal unless the owner wants it public with U-1010 ([debug banner](debug-banner.md) proposed that).
- **Highlight.** Ordinary views in the debug wrapper's `Stack`: a rectangle sized with `frame` and moved with `offset` to the node's window frame, so it runs on headless and its tests read the printed tree. Its container must not take touches: **Proposal:** an internal property `passesTouches` (`bool`, default false, not affecting layout) in `ops.def` for `container`, ABI 2.0; iOS sets `userInteractionEnabled = NO`, headless prints `passesTouches`. Bounds of every view use the same layer with outlines, which need a border: the internal properties `borderWidth` and `borderColor` in the same ABI step, kept internal until U-505 decides the public `border` modifier.
- **Reload.** The server lives in the reloadable library (U-1017), so it stops with the old library and the new one opens a new port; nothing of it crosses `vxui_entry`.

## Full feature map

**Proposal, awaiting approval.** Everything DevTools should grow into, in the order it helps app developers most, each feature marked with what it needs. The first version above (U-1022 to U-1029) stays as approved; this section places it in the map and adds tasks U-1030 to U-1053, then U-1054 to U-1072, which fill the gaps left against a mature mobile tools suite: above all a source-level debugger, which gets a stage of its own.

### What each feature needs

| Mark | Meaning |
|---|---|
| **F** | Framework hooks only: `package:ui`, the CLI and the extension, with what the language has today |
| **P** | Native platform APIs, in the iOS or Android layer (or the CLI calling a platform tool) |
| **L** | Language or runtime support from vex-lang, listed under Language features missing (items 4 to 22) |

A feature marked with several needs is built in that order: what the framework can do alone ships first, and the rest joins when its platform or language part exists.

### Stage 1: Inspector and layout

What a developer reaches for first: why is this view here, this size, this colour.

| Feature | Needs | Task |
|---|---|---|
| Live element tree, view details, native properties, modifiers | F | U-1022 |
| Device highlight of the selected view; layout bounds of every view | F | U-1023 |
| Environment values and their changes; the theme's values once U-504 exists | F | U-1024 |
| Jump to source and Reveal in DevTools | F, L (shipped: `Type.declaredAt`) | U-1025 |
| Tap on the device to select a view | F (touch locations from U-902) | U-1029 |
| **Search the tree** by type, text, key, `testId` or origin file; filter to composed views or to views that rebuilt; next and previous match, each revealed and highlighted | F | U-1030 |
| **Layout explorer**: for the selected view and its children, the flex properties (direction, spacing, grow, shrink, alignment), the size each child was offered beside the size it took, and the frame; warnings for overflow (a child larger than its offer), content clipped by a parent, and zero-size views; flex and padding values editable live | F | U-1031 |
| **Debug paint**: every view's bounds, padding and spacing shaded apart, and text baselines | F, P (baselines: the font's ascender and descender from the platform's measure) | U-1032 |
| **Rebuild and update flashes** on the device: a view flashes when its `body` ran, a native view when a patch reached it; and, where the platform has one, its own redraw flashes | F, P (redraws) | U-1033 |
| **Native view hierarchy** beside the Vex tree: every native view in the window with its class, frame, hidden and alpha, including views the platform adds itself (bars, keyboards, system controls); each one linked to the element that owns it, if any | P | U-1034 |
| **Connect to a running app**: attach to a debug app already launched by an earlier run, and reconnect by itself after the connection drops | F, P (finding the app's process: `simctl`, `devicectl`, `adb`) | U-1057 |
| **Inspector options**: hovering a tree row highlights its view on the device; the tree refreshes by itself after a reload, a restart or a navigation, keeping the selection; a toggle shows or hides the framework's internal views and views from packages, with the project's own folders remembered per project | F | U-1058 |

- **Editing live.** Layout values edited in the panel go to a debug-only override table read by the layout pass, keyed by element id, so a change lays out the next frame with no `body` run. Overrides are dropped on reload or restart and never written to source; the panel shows the value to copy into code. **Proposal:** protocol methods `layout.override` and `layout.clear`.
- **Overflow warnings** come from the layout pass, which already knows each offer and result; they are counted per frame and listed in the explorer and the Logs panel, never printed on every frame.
- **Rebuild flashes** are views in the debug layer of U-1023, a short fade over each element that rebuilt in the last app frame, fed from the rebuild counts every build keeps. Update flashes use the patch records of the frame (native ids that received a property or structure record). Platform redraw flashes: Android's dirty region display (`debug.hwui.show_dirty_regions`, set by the CLI through `adb`); iOS has no public switch, so it shows update flashes only.
- **Native hierarchy** is walked on request by the platform layer: `UIView.subviews` from the window on iOS, `ViewGroup` children on Android, with the native id the layer assigned to each view it made. The walk runs between frames on the main thread, like `tree.get`.
- **Attaching.** A run that ends without stopping its app (the editor closed, or a session started with `"request": "attach"`) leaves the app's server listening, as it does between clients. The CLI writes each debug run's app id, pid, port and token to a file only the user can read (mode 0600) under the user's cache folder (`~/Library/Caches/vex-ui/runs/<device>/<appId>.json`), removed when the app exits. **Proposal:** `vex-ui attach --device <id> [--app <appId>] --json` checks that the pid still runs and the port answers `hello`, then emits `launched` and `devtools` as a run does, streams the app's log (`simctl spawn <udid> log stream --process <pid>` on simulators), and reads `reload`, `restart` and `stop`, where `restart` relaunches the app under the session. A `vex-ui` launch configuration with `"request": "attach"` (and `device`, optional `appId`) runs it, and the command "Vex UI: Attach to Running App" lists the debug apps the files name. Disconnecting an attached session leaves the app running. An app started from Xcode or the home screen has no server, as Security requires; attach offers to relaunch it under the CLI instead.
- **Reconnecting.** When the socket drops while the session lives (the app was paused in the debugger, the Mac slept, a forwarded port was reset), the extension retries after 0.5, 1, 2 and 4 seconds, then every 4 seconds for a minute, sends `hello` again, restores its subscriptions and selects the same node by `path`; the panel shows `reconnecting` meanwhile. Half-open connections are found with **Proposal:** a `ping` method the extension sends after 5 idle seconds, answered with `{}`; the app closes a connection whose write fails, freeing the one client slot.
- **Hover.** Hovering a row sends **Proposal:** `node.hover` with the node (none to clear), throttled to 20 a second; the device draws the hovered view's outline in the highlight layer of U-1023, without fill, so it stays apart from the selection.
- **Auto-refresh** is the panel's own: after a new `devtools` event (reload or restart) or a `treeChanged` that follows a route change, it fetches the tree again and reselects by `path`. On by default, a toolbar toggle turns it off for a tree the developer is reading.
- **Framework and package views.** Each `Node` gains `package`, the package of the view's `declaredAt` or `origin` (none for the app's own code). With the toggle off (the default), views from `package:ui` that the app never wrote (the debug wrapper, internal layout wrappers) and views from other packages fold into their nearest shown ancestor, as folded modifiers do. Path dependencies that are the developer's own code count as the project's when their folders are listed in the app's `package.toml`, in a `[devtools]` table that `package:ui` owns through vex-lang's owned sections, as it owns `[assets]`: `project-dirs = ["."]`, the folders whose views always show, edited by the panel from the toggle's menu. The same table holds package panels' enablement (Stage 7).
- **Project settings and preferences.** What a team shares about a project goes in the app's `[devtools]` table and is committed: `project-dirs` and `[devtools.package-panels]`. What one developer prefers (the sampling rate, the panel's layout and docking, pinned memory types, toggles such as auto-refresh) goes in the editor's settings and workspace state and is never committed.

### Stage 2: Source debugger

Breakpoints on `.vx` lines, stepping and Vex values, in the editor's own debugger. Next to the inspector it is what a developer reaches for most, and much of it exists: vex-lang's `vex dap` (V-506) already debugs plain Vex programs over lldb with `.vx` line info (V-504), so this stage brings it to apps on simulators and devices rather than building a debugger.

| Feature | Needs | Task |
|---|---|---|
| **Breakpoints and stepping on simulators**: breakpoints on `.vx` lines, conditional and hit-count breakpoints and logpoints, continue, pause, step in, over and out, the call stack with `.vx` functions and lines, and breakpoints kept across hot reloads | F, P (`simctl launch --wait-for-debugger`, lldb), L (attach and debug info in app builds, items 13 to 15) | U-1054 |
| **Variables, errors and evaluation**: locals, parameters and `self` as Vex values (structs, enums, optionals, lists, maps, `State` with its value and version); pause on runtime errors, on thrown errors and on errors the framework catches from actions and effects; frames from `package:ui`, other packages and the runtime shown as library code; evaluating variables, fields and list elements, and full expressions once vex-lang can | F, L (pause on errors, frames by package, expressions: items 16 to 18) | U-1055 |
| **Debugging on phones and Android**: the same session on iPhones through the debug server `devicectl` starts, and on Android emulators and phones through the NDK's `lldb-server` | F, P (`devicectl`, `adb`, `lldb-server`), L (remote attach, item 13) | U-1056 |

- **One session.** The `vex-ui` debug type stays the session the developer starts: run, reload, restart and stop as today. Started with Start Debugging (no `noDebug` in the launch request), the adapter in the extension starts `vex dap` as a child once the app is launched, attached to its pid, and forwards the debugging requests to it (`setBreakpoints`, `setExceptionBreakpoints`, `threads`, `stackTrace`, `scopes`, `variables`, `evaluate`, `continue`, `next`, `stepIn`, `stepOut`, `pause`), passing its `stopped`, `continued` and `breakpoint` events back. Today the adapter answers breakpoints as unverified and `pause` with a console line; these answers go. Run Without Debugging stays as it is.
- **Launching for the debugger.** The CLI launches the app stopped so breakpoints in startup code hit: `simctl launch --wait-for-debugger` on simulators, `devicectl device process launch --start-stopped` on iPhones, `am start -D` on Android. The adapter attaches, sets the breakpoints, and continues. **Proposal:** `vex-ui run --debugger` asks for that, and `launched` gains `waiting: true` and `debugInfo`, the path of the debug information the build wrote.
- **Builds for the debugger.** `vex-ui run --debugger` (Start Debugging) and the builds of attach configurations (a restart under an attached session) build the Vex code with debug information (`-g`, the `#line` directives of V-504) and `--opt 0` (V-845), so stepping follows `.vx` lines and variables aren't optimised away; plain debug runs, Run Without Debugging among them, keep today's default. On iOS that is `vex build --xcode` under the template's Debug configuration with `VEX_OPT=0` and debug information, which `--xcode` leaves out today (item 14). Android's unstripped `.so` stays in the build folder for lldb, since Gradle strips the packaged copy.
- **Hot reload.** Each reloadable library (U-1017) is built with its own debug information, and the `reloaded` event names it (**Proposal:** `library` and `debugInfo` fields); `vex dap` loads it and resolves the breakpoints again in the new library (item 15). A reload asked for while the app is paused waits until it continues; the toolbar says so.
- **Paused apps and DevTools.** The DevTools server runs on the main thread, so while the debugger holds it the panel shows `paused in the debugger` rather than timing out, and resumes its requests on `continued`.
- **Pause on errors.** `vex dap`'s exception filters (item 16): "Runtime errors" (on by default) stops where the runtime raises a fatal error, before `os.onFatalError` runs; "Thrown errors" stops at a `throw`. The framework adds "Errors caught by the framework": in debug builds the reporting path of [errors](errors.md) calls `vxui_debug_error_reported`, an empty C function the filter breaks on, so an uncaught error from an action or effect, which the framework reports rather than letting it stop the app, stops in the debugger with its stack before it is reported.
- **Library code.** Frames whose function belongs to `package:ui`, another package or the runtime are marked as library code (`presentationHint: "subtle"`, sources `deemphasize`), so the editor collapses them and step in passes over them; this needs each frame's package (item 17). Isolates appear as threads by name (item 6).
- **Evaluation.** `vex dap` evaluates variables, fields and list elements today, enough for hovers and watches. Arithmetic, comparisons and calls need the compiler to compile an expression in a frame's scope (item 18); U-1055 ships without them.
- **Phones and Android.** On iPhones the app is built with `get-task-allow` (Debug signing does that) and lldb connects to the debug server `devicectl` starts for the process. On Android the debug build is `debuggable`; the CLI copies the NDK's `lldb-server` into the app's data folder with `run-as`, starts it, forwards its port with `adb forward`, and lldb connects with `platform select remote-android`. Both need `vex dap` to attach to a remote debug server (item 13). JetBrains reaches the same through LSP4IJ, as the language's plugin reaches `vex dap`.
- **Why here.** It helps every app developer every day, and its framework part is small: the adapter's forwarding, the CLI's launch flags and the error hook. It is independent of the DevTools server, so it can be built beside Stage 1 once items 13 to 15 land, and before the performance stages, which wait for profile mode and phones.

### Stage 3: Performance

Why a frame was slow, measured where it is fast: in a profile build on a phone.

| Feature | Needs | Task |
|---|---|---|
| Frame bars by stage, live numbers, frame table | F | U-1022 |
| **Profile mode**: an optimised build with the hooks below and nothing else of debug builds (Profile mode) | F, L | U-1035 |
| **DevTools on phones and Android**: port forwarding by the CLI (Transport); the protocol doesn't change | F, P (`devicectl` tunnels, `adb forward`) | U-1036 |
| **Frame chart with jank**: each frame's build, layout, diff, apply (patches sent to the platform) and native stages, with the budget line at the display's real refresh rate (60, 90 or 120 Hz, and lower while the system throttles), frames over budget marked red, and the count and share of janky frames in the selected range | F, P (refresh rate: `CADisplayLink`, `Display.getRefreshRate`) | U-1037 |
| **Platform frame timing**: the native side of each frame, after the framework's apply: on iOS the Core Animation commit and when the frame was presented; on Android the UI thread's draw, the RenderThread's sync and command issue, and the GPU time | P | U-1038 |
| **Timeline**: trace events of the framework (frame stages, `body` runs of tracked views, effects, handlers, isolate work, reloads) and of the app (`Trace.span`), on one time axis with the frames; recorded on request into a ring buffer; exported as a trace file | F, P (platform tracks on the same clock) | U-1039 |
| **Rebuild statistics**: rebuild counts per view, per frame and in total since a reset; the views rebuilt most in the selected range; and, with "Track bodies" on, the time each `body` took, so expensive bodies stand out | F | U-1040 |
| **Tracing toggles**: "Track bodies", "Track layouts" and "Track applies" put each `body` run, each layout pass over a subtree and each batch of native patches on the timeline as an event with its view and element, while on; the panel warns that they slow frames and marks timings taken with them on | F | U-1061 |
| **Frame analysis**: for a selected janky frame, hints at what made it expensive: the bodies that ran longest, a large diff (many rebuilt elements, records or bytes), layout of a long list that isn't lazy, image decodes on the main thread, a slow native commit; each hint linked to its view and `.vx` line | F, P (where and how long each decode ran) | U-1062 |
| **On-device performance overlay**: a small graph of the last frames' times drawn in the app, framework stages and the platform's beside them, with the budget line, toggled from the panel; debug and profile builds only. This is U-1010's overlay | F, P (a native view drawing the graph) | U-1060 |
| **Highlight oversized images**: images whose decoded pixels are much larger than the pixels they are drawn at are marked on the device, and a hint is logged with the decode size to ask for | F, P (the decoded size of assets) | U-1059 |
| **Slow animations**: a time-dilation switch (1x, 2x, 5x, 10x) that slows the framework's animations and the platform's own, for checking motion frame by frame; built with Phase 9's frame clock, animations and transitions (U-904 to U-907) | F, P (Core Animation layer speed, Android's animator duration scale) | U-1063 |
| **Import and export**: performance data (frames, timeline), CPU profiles and memory data saved to a file and loaded again; offline mode opens a saved file with no app connected | F | U-1064 |

- **Native stage on iOS.** A run loop observer after Core Animation's own (`kCFRunLoopBeforeWaiting`, later order) times the commit of each frame the framework applied; `CADisplayLink`'s `targetTimestamp` against the presented time tells a frame that missed its vsync. **On Android,** `Window.addOnFrameMetricsAvailableListener` gives each frame's `FrameMetrics`: the UI thread's input, animation, layout and draw, then `SYNC_DURATION`, `COMMAND_ISSUE_DURATION`, `SWAP_BUFFERS_DURATION` and `GPU_DURATION` from the RenderThread. Both reach Vex as a few numbers per frame through the platform contract, in debug and profile builds only.
- **Trace export.** The Trace Event Format in its JSON form (`{"traceEvents":[{"name":"build","ph":"X","ts":…,"dur":…,"pid":…,"tid":…}]}`), which Perfetto's viewer and most trace viewers open, so a recording can be shared and read without DevTools. Platform tracks join it on the same clock: Android's `ATrace` sections when the app is traced with Perfetto, and on iOS the framework's stages as `os_signpost` intervals, so a system trace shows them beside the platform's own.
- **App spans.** **Provisional names, not approved API** (Decision 9): `Trace.span(name) { … }` runs its block and records a span around it in debug and profile builds; in release it is only the call of its block. `Trace.mark(name)` records an instant. An async block is traced from start to end, including its waits. No app-facing name ships until the timeline panel that reads it does; until then the timeline holds the framework's own events.
- **Tracking bodies** costs two clock reads per `body`, so it is off until the panel turns it on; counts are kept in every build already.
- **Tracing toggles** generalise U-1040's "Track bodies": **Proposal:** `trace.set` with `bodies`, `layouts` and `applies`, each a boolean, recorded into the timeline's ring buffer while `trace.start` runs and into the per-frame detail of frame analysis always. Each event costs two clock reads and a buffer write, which inflates frames full of small bodies; the panel shows a warning while any toggle is on, and frames recorded with one on carry `traced: true`.
- **Frame analysis** reads what the app already keeps for the last 300 frames while the Performance panel is subscribed: the stage times, `FrameStats`, the ten longest `body` runs (when "Track bodies" is on; otherwise the hint says to turn it on), layout time per subtree with its child count, and decode records. **Proposal:** `frame.analyze` with `frame` returns `hints`, each with a `kind` (`slowBody`, `largeDiff`, `longListLayout`, `mainThreadDecode`, `slowCommit`), a message, the node and its origin. Decodes of bytes run off the main thread by design ([images](images.md)), but asset images can decode lazily at their first commit on the main thread; the backends time each decode and report the thread it ran on with the existing `imageLoad` event's timing (**Proposal:** `decodeMs` and `mainThread` fields), and a slow commit comes from U-1038's platform timing.
- **Performance overlay.** **Proposal:** `overlay.set` gains `performance`. The graph is one native view in the debug layer, beside the highlight, drawn by the platform from a ring of the last 120 frame times (Core Graphics in `drawRect:` on iOS, `Canvas` in `onDraw` on Android) rather than 120 rectangle views, so it adds one property record per app frame. **Proposal:** an internal native kind `perfGraph` with an internal `samples` property in `ops.def` (an ABI step), never public. Its own redraws are excluded from `FrameStats` like the badge's. No `AppConfig` switch: the panel turns it on for the run.
- **Oversized images.** Bytes decode at the size they are drawn ([images](images.md)), so oversize comes from assets decoded at their file size, an image drawn smaller than when it was decoded (a resize, a cell reused at a smaller size), or a cached decode reused at a smaller size. For each image element the core knows the drawn frame and the screen scale, and the backend reports the decoded pixel size in `imageLoad`; an image is flagged when its decoded bytes (width by height by 4) are more than twice those of its drawn pixels. **Proposal:** `overlay.set` gains `oversizedImages`: flagged images get an amber hatched overlay with their decoded and drawn sizes in the debug layer, and each image is logged once as a warning: `Image at lib/home.vx:12 decoded at 4000×3000 (45.8 MB) for 100×100 pt (300×300 px, 0.3 MB): ship a smaller asset or give it a frame before it loads`.
- **Slow animations.** **Proposal:** `animation.speed` with `factor` (1, 2, 5 or 10). The framework's frame clock (U-904) divides the time it hands animations by the factor, so implicit and explicit animations (U-905, U-906) and transitions (U-907) slow together. Native animations follow the platform: on iOS the window's `layer.speed` set to `1 / factor` slows every Core Animation animation in the window, the system controls' included; on Android the CLI sets `animator_duration_scale` through `adb shell settings put global` and restores the previous value when the switch goes off or the run ends, since the in-process scale is not public API. It lasts for the run, and frames recorded while it is on carry `slowed: true`. Reduce motion (U-909) still wins.
- **Import and export.** **Proposal:** one file format for every panel, JSON with the extension `.vxdevtools`: `{"format":"vex-ui-devtools","version":1,"app":{…},"saved":"…","performance":{…},"cpu":{…},"memory":{…}}`, `app` holding the `hello` answer and each section a panel's data in its protocol shapes, so a file holds one panel or several. Each panel has Export and Import; the command "Vex UI: Open DevTools File" (**Proposal:** `vexui.openDevToolsFile`) opens a file with no app connected, in offline mode: the panels whose data the file holds, read-only, with a banner naming the app and time. The timeline still exports as a Trace Event file too (U-1039), and memory tables as CSV (U-1067). Recordings from `--record-startup` (below) can be saved the same way.

### Stage 4: CPU profiler

Where the main isolate's time goes, down to the `.vx` line.

| Feature | Needs | Task |
|---|---|---|
| **Sampler**: the main isolate's thread and every other isolate's, sampled at 1 kHz while recording; stacks walked by frame pointer and mapped to `.vx` functions and lines | P, L | U-1041 |
| **Profiler panel**: record and stop; flame chart, call tree and bottom-up views of the recording, each frame a link to its `.vx` line; a toggle to show or fold C and native frames (runtime, platform, system libraries); filter by isolate and by time range, from the frame chart's selection | F | U-1042 |
| **Sampling rate and startup profiling**: a rate of low (250 Hz), medium (1 kHz, the default) or high (4 kHz); recording from launch, before the first frame, keeping the first samples once the buffer fills | F, P (the sampler started by the host before Vex's `main`) | U-1065 |
| **Method table, filters and search**: every function with self and total time, its callers and callees with their shares; the views filtered by module, by package or by user tag; search by function or file, matches highlighted in the flame chart and kept in the trees | F, L (module and package of each address, item 17) | U-1066 |

- **Sampling on iOS.** A sampler thread in the debug and profile host suspends each sampled thread (`thread_suspend`), reads its registers (`thread_get_state`), walks its frame pointers, and resumes it, the way Mach-based samplers work. No signal reaches the app's code.
- **Sampling on Android.** A per-thread CPU timer (`timer_create` with `SIGEV_THREAD_ID`) sends a signal whose handler walks frame pointers into a lock-free buffer. For whole-system questions the CLI also runs `simpleperf record` on the app's process and imports its samples, which needs no code in the app.
- **Mapping** needs the language: frame pointers kept in profile builds, a map from code addresses to `.vx` functions and lines that the app can read at run time (or the CLI from the build), and a way to list isolate threads with their names (items 5 and 6). Until the map exists, samples show C function names, which already carry the `.vx` function's name.
- **Cost.** Nothing runs until recording starts; while it runs, one sampler thread and a fixed buffer.
- **Rate.** **Proposal:** `cpu.start` gains `rate` (`low`, `medium`, `high`). High suspends each sampled thread 4,000 times a second, which itself slows the app; the panel says so beside the choice.
- **Startup recording.** **Proposal:** `vex run --record-startup <what>` (`cpu`, `network`, `trace`, comma-separated), a `recordStartup` list in `vex-ui` launch configurations, and the variable `VEXUI_DEVTOOLS_RECORD` the CLI sets. The host reads it before Vex's `main` and starts those recordings at once: the CPU sampler from the host's `main` on iOS and from `JNI_OnLoad` on Android, the network observer when the framework starts. A startup buffer keeps the first samples or requests: when it fills, recording stops and the result is marked `truncated`, since startup questions are about the first seconds. The panel collects the recording when it connects. Debug and profile builds only, like everything here.
- **Method table.** Built in the panel from the recorded stacks: self time, total time and sample counts per function; choosing one shows its callers and callees, each with the share of the function's time it accounts for.
- **Filters.** By module and package, from the address map with each function's module and package (items 5 and 17); by user tag, which is the name of the innermost app span (provisionally `Trace.span`) open on the thread when the sample was taken: `Trace.span` writes its name to a per-thread slot the sampler reads, so tags need no API of their own. Filtering keeps or drops whole samples, and the flame chart, call tree, bottom-up view and method table all follow it.

### Stage 5: Memory

Is memory growing, what holds it, what leaked.

| Feature | Needs | Task |
|---|---|---|
| **Memory over time**: the Vex heap (`heapBytes`, `liveBytes`) per isolate, each collection marked with its kind, duration and bytes freed; the process's footprint; native views alive by kind; decoded image bytes | F, P, L (collection events) | U-1043 |
| **Allocations and snapshots**: objects and bytes allocated per type over a recorded range; a heap snapshot with live objects and bytes per type and the path that keeps a chosen object alive; two snapshots diffed | L | U-1044 |
| **Leak hints**: after a screen is closed, the elements, `State` objects and `Owned` or `Keyed` stores it released that are still reachable after a full collection, each with the path that keeps it | F, L | U-1045 |
| **Memory extras**: the per-type table refreshed on each collection; CSV export; types pinned to the top; instances of chosen types traced with the call stacks that allocated them | F, L (collector events, allocation stacks: items 7, 11 and 19) | U-1067 |

- **Heap counters** exist: `runtime.stats()` gives allocations, bytes, collections, live and held bytes per isolate, which the `stats` event already reports. What a collection did, and when, needs events from the collector (item 7); allocations per type and snapshots need allocation sampling and a heap walk (item 8).
- **Process memory.** iOS: `task_info` with `TASK_VM_INFO`, `phys_footprint`, the figure the system judges the app by. Android: `Debug.getNativeHeapAllocatedSize` and the process's `Debug.MemoryInfo`. Native views by kind come from the platform layer's own registry; decoded image bytes from each image's pixel size and scale.
- **Leaks** need the runtime to say whether given objects are still reachable after a collection, through weak references or a reachability query (item 9). The framework records what it released on unmount; the runtime says what survived.
- **Refresh on collection.** With "Refresh on GC" on, each `gc` event (item 7) makes the panel ask for the per-type table again, at most twice a second.
- **CSV** of the per-type table: type, package, instances, bytes, and the change since the previous refresh or snapshot. Pinned types stay at the top of the table and the chart's legend; pins are kept in the editor's workspace state, not in the project.
- **Tracing instances.** **Proposal:** `memory.trace` with `types` turns on allocation tracing for those types (none to stop) and `memory.traced` lists their live instances, grouped by allocating stack and linked to `.vx` lines. The runtime calls a debug and profile hook on each allocation of a chosen type with the current stack (items 19 and 11); with no type chosen the check costs one load and branch per allocation.

### Stage 6: Network

| Feature | Needs | Task |
|---|---|---|
| **Network panel**: every `vex:http` request with method, URL, status, size and timing (queued, connect, TLS, sent, first byte, done), request and response headers, bodies (text, JSON shown as a tree, images; capped at 1 MB each), redirects and errors; filter by text, method, status and type; export as HAR | F, L | U-1046 |
| **Network extras**: WebSocket connections with frames and lifecycle; copy as cURL; pause and resume; response size; recording from startup; clear | F, L (WebSockets: item 20) | U-1068 |

- **Instrumentation** must see requests the app makes without changing its code, so it needs a debug and profile hook in `vex:http` (item 10): an observer called at each step of a request with its timing, headers and body, which the framework registers when a client subscribes and which is compiled out of release builds.
- **Not shown:** requests a native SDK makes itself with `URLSession` or OkHttp, unless that SDK is reached through a later native hook (iOS `URLProtocol`, an OkHttp interceptor), out of this stage.
- **Bodies** are kept in a ring buffer of 32 MB, dropped oldest first; headers named `Authorization`, `Cookie` and `Set-Cookie` are masked unless the panel shows them on request.
- **Extras** (U-1068): WebSocket connections with their lifecycle (connecting, open, closing, closed with code and reason) and frames each way (time, text or binary, size, the content capped at 64 KB each); copy a request as a cURL command, with masked headers left masked unless shown; pause and resume recording (**Proposal:** `network.record` with `on`); each response's size on the wire and decoded; recording from startup with `--record-startup network`; and clear (**Proposal:** `network.clear`, which also empties the app's buffer). `vex:http` has no WebSocket client yet; when it gains one, item 10's hook covers it (item 20), and until then the WebSocket view is absent.

### Stage 7: Logs, state, size and the rest

| Feature | Needs | Task |
|---|---|---|
| Framework errors and warnings, merged with the run's output, traces as links | F | U-1024 |
| **Structured logs**: app entries with a level, a message, fields and the place they were written; filter by level, text, field and time range; errors with their `.vx` stack | F, L (the current stack as frames) | U-1047 |
| A view's states, rebuild counts | F, L (shipped: field names) | U-1026 |
| Dependency graph | F | U-1027 |
| Event log with stepping back, `EventCell` history | F, L (V-500 snapshots, shipped) | U-1028 |
| **Stores**: the graph from `AppConfig.stores`, with each `Cell`, `Rows` item, `Derived` (stale or fresh, recompute count), `AsyncCell` (its `Loadable` step), `Keyed` entry and `Owned` store, their versions and readers ([state](state.md), DevTools); a value edited from the panel | F | U-1048 |
| **App size**: a release build broken down by Vex module and package, assets, the C runtime and package C, and the platform layer; two reports diffed | F, P (linker map), L (sizes per `.vx` module) | U-1049 |
| **Deep links**: the app's routes listed, a URL checked against them showing the screen and parameters it would open, opened on the device, and the domain files checked (`apple-app-site-association`, `assetlinks.json`) | F, P (`simctl openurl`, `adb shell am start -d`) | U-1050 |
| **Accessibility inspector**: each view's label, role (traits), value and hint; contrast of text against its background; touch targets under 44 by 44 points (48 dp on Android); views a screen reader can't reach; the platform's own accessibility tree beside it | F, P | U-1051 |
| **Reload history**: each hot reload and restart with its time, files, duration, and the states kept or reset, from the run protocol's events | F | U-1052 |
| **Platform conditions** from the panel: dark mode, text scale, locale, right-to-left, reduced motion, bold text | F, P | U-1053 |
| **Logging extras**: collector events and framework events (janky frames, reloads, restarts, navigation) as entries in the log; a details view of a structured entry's fields, location and stack; search across messages and field values | F, L (collector events, item 7) | U-1069 |
| **App size extras**: a treemap with drill-down from package to module to function and breadcrumbs back up; a table view; a "why included" dominator tree from the entry points; a call graph of the selected function | F, L (a reference graph, item 21) | U-1070 |
| **Package panels** (**Later**, after protocol v1 is declared stable): a package can ship a DevTools panel that appears when an app depends on it, enabled per project in the app's `[devtools]` table, in a sandboxed webview | F | U-1071 |
| **Property editor**: in the editor, the arguments of the view call under the cursor in a form (text, numbers, booleans, enum cases, colours); a change is written into the `.vx` source and hot reloaded | F, L (a language server request for calls, item 22) | U-1072 |

- **Logs.** **Provisional names, not approved API** (Decision 9): `Log.info(message, fields:)`, with `debug`, `warning` and `error` beside it, in `package:ui`, recording the caller's location with `#callerLocation`. In debug and profile builds an entry goes to the DevTools buffer and to the console; in release, `debug` and `info` entries cost nothing and `warning` and `error` go to the platform log (`os_log`, `android.util.Log`). An error entry carries the stack where it was written (item 11). The names are settled when the Logs panel that reads them ships.
- **Editing state** follows Decision 4: `state.set` and `store.set` write a new value through the source's normal write path, so readers update as after any write; values are given as JSON and decoded into the field's `Codable` type, and a type that isn't `Codable` is shown read-only.
- **App size.** **Proposal:** `vex build --target ios --analyze-size` (and `android`) writes `build/<target>/size.json` beside the build: the linker's map (`-Wl,-map` on iOS, the NDK's `--Map`) for code by object file, the bundle's files for assets, and from the compiler a size per `.vx` module and function (item 12). The panel opens a report without a running app, and a second one to diff.
- **Platform conditions.** The environment changes in the framework alone (`env.override`), but native controls draw from the platform, so each switch also sets the platform's own: iOS window `overrideUserInterfaceStyle` and trait overrides for text size and legibility weight; Android `UiModeManager.setApplicationNightMode` (API 31; before it, a `uiMode` override configuration on the activity) and a configuration override for font scale; locale and direction relaunch the app with the platform's language arguments (`-AppleLanguages`, a per-app locale on Android), since native controls read them once. Overrides last for the run.
- **Platform look** is not a switch: Vex UI shows real native views, so an iOS app looks like iOS. The panel offers instead to run the app on a device of the other platform.
- **Logging extras.** The Logs panel gains entry kinds beside `error`, `warning` and `info`: `gc` (from the `gc` event: kind, duration, bytes freed), `frame` (janky frames only, with their total and a link to the frame in Performance), `reload` and `restart` (from the run protocol), and `navigation` (route changes, once Phase 6 has them); each kind has its own filter, all off but reloads by default. Choosing an entry opens a details view: the message, the fields of a `Log` entry as a tree, the caller location and the stack as links. Search matches messages and field values, with next and previous match.
- **Size extras.** The report of U-1049 gains views in the panel: a treemap whose blocks are packages, then modules, then functions (assets by folder), clicked to drill down with a breadcrumb trail back; a sortable table of the same rows; "why included", a dominator tree from the entry points (`main`, exported functions, functions the platform layer calls) over the reference graph, so choosing a function shows the chain that keeps it and what removing a dominator would drop; and a call graph of callers and callees around the selection with their sizes. The graph comes from the compiler (item 21); the linker map gives sizes, as before.
- **Property editor.** A "Vex UI: Properties" view in the editor's sidebar follows the cursor in a `.vx` file. For the view or modifier call under it, the language server (item 22) gives the callee, its parameters with types and defaults, enum cases, and each argument's range and value. Literal arguments get a field: text, a number, a checkbox, a menu of enum cases, a colour picker for `Color` literals; other arguments show read-only with a link. A change replaces just that argument's text through a workspace edit and saves, and hot reload on save (U-1016) applies it; leaving out an argument with a default deletes it. It needs no running app, and no DevTools protocol.

#### Package panels

**Later.** The design is kept, but package panels, `DevTools.handle`, `DevTools.post` and the `ext.*` namespace ship only after protocol v1 is declared stable, since `ext.` methods are the one part of the protocol other packages build on. A package such as a charts or storage package can then show its own tools beside the built-in panels.

The `[devtools]` table of `package.toml` has two uses, told apart by their keys: in a package that provides a panel, `panel` and `title` describe it; in an app, `project-dirs` and `[devtools.package-panels]` are the project's settings. A package that is also an app may hold both.

- **Declared** by the package that provides it, in its own `package.toml`:

  ```toml
  [devtools]
  panel = "devtools/index.html"   # the panel's entry page, inside the package
  title = "Charts"                # its tab's name
  ```

  The files under the panel's folder ship with the package as its C sources do, and are never built into an app.
- **Enabled per project** in the app's own `package.toml`: the first time the panel finds a dependency whose `[devtools]` table names a `panel`, it asks "Package charts provides a DevTools panel. Enable it?", and writes the answer into the app's table:

  ```toml
  [devtools]
  project-dirs = ["."]

  [devtools.package-panels]
  charts = true      # shown
  analytics = false  # asked once, declined
  ```

  A package with no entry isn't shown, and nothing runs until enabled.
- **Sandboxed.** Each package panel is its own webview: no Node, a content security policy of `default-src 'none'` with scripts, styles and images only from its own folder (`localResourceRoots` set to it), no network, no access to the workspace. It talks only to the extension host through webview messages, which forwards only methods in its package's namespace, `ext.<package>.<method>`, plus a read-only allowlist (`hello`'s app fields, `node.get` for a node the developer selected). It never sees the token or the socket.
- **In the app.** **Later:** the package registers its methods with `DevTools.handle("ext.charts.series") { params in … }`, taking and returning `json.Json`, and pushes events with `DevTools.post("ext.charts.changed", data)`, both in `package:ui`. A name outside the caller's own `ext.<package>.` prefix is refused, checked against the caller's location through an internal `#callerLocation` parameter. In release builds both calls do nothing and their closures are never called; their bodies sit behind `os.isDebug || os.isProfile`.
- **Listed** in `hello`'s `capabilities` like built-in methods, so a panel greys out when the app runs an older version of its package.

### Protocol additions

**Proposal.** New methods and events, added to protocol v1 as its versioning rules allow and listed in `capabilities` when the app offers them:

| Method or event | Does | Task |
|---|---|---|
| `layout.override`, `layout.clear` | Sets or drops a live layout value of a node | U-1031 |
| `overlay.set` gains `paint` and `flashes` | Debug paint and rebuild or update flashes on the device | U-1032, U-1033 |
| `native.tree` | The platform's view hierarchy, with each view's owning node | U-1034 |
| `trace.start`, `trace.stop` | Records the timeline; `stop` gives the trace file | U-1039 |
| `cpu.start`, `cpu.stop` | Records CPU samples; `stop` gives the samples and their frames | U-1042 |
| `memory.snapshot`, `memory.leaks` | A heap snapshot by type; what closed screens left reachable | U-1044, U-1045 |
| `network.get` and the `network` event | Requests in the buffer, then each new step of one | U-1046 |
| `stores.get`, `source.get`, `state.set`, `store.set` | Stores and tracked values, and editing them | U-1048 |
| `a11y.get` | Accessibility values and findings for a node and its subtree | U-1051 |
| `deeplink.check`, `deeplink.open` | Matches a URL against the routes; opens it in the app | U-1050 |
| `env.override` | Overrides environment values for the run, brought forward as the follow-up to U-1026 (Decision 4); U-1053 adds the platform's own conditions | U-1073, U-1053 |
| `gc`, `overflow` events | Each collection; layout overflows of the last app frame | U-1043, U-1031 |
| `ping` | Answers `{}`; finds half-open connections | U-1057 |
| `node.hover`; `Node` gains `package` | Outlines the hovered view on the device; the package a view comes from | U-1058 |
| `overlay.set` gains `oversizedImages` | Marks images decoded much larger than drawn | U-1059 |
| `overlay.set` gains `performance` | The on-device frame graph | U-1060 |
| `trace.set` | Turns the body, layout and apply tracing toggles on or off | U-1061 |
| `frame.analyze` | Hints at what made a frame expensive | U-1062 |
| `animation.speed` | Slows animations by a factor | U-1063 |
| `cpu.start` gains `rate` | The sampling rate | U-1065 |
| `memory.trace`, `memory.traced` | Allocation tracing for chosen types; their live instances with allocating stacks | U-1067 |
| `network.record`, `network.clear` | Pauses or resumes recording; empties the buffer | U-1068 |
| `ext.<package>.<method>` and the `ext` event (**Later**) | Methods and events a package registers for its panel | U-1071 |

### Order and tasks

| Stage | Tasks | Umbrella |
|---|---|---|
| 1 Inspector and layout | U-1022, U-1023, U-1024, U-1025, U-1029, U-1030 to U-1034, U-1057, U-1058, U-1073 | U-1008, U-1012 |
| 2 Source debugger | U-1054 to U-1056 | U-1012 |
| 3 Performance | U-1035 to U-1040, U-1059 to U-1064 | U-1010 |
| 4 CPU profiler | U-1041, U-1042, U-1065, U-1066 | U-1010 |
| 5 Memory | U-1043 to U-1045, U-1067 | |
| 6 Network | U-1046, U-1068 | |
| 7 Logs, state, size and the rest | U-1047, U-1026 to U-1028, U-1048 to U-1053, U-1069 to U-1072 | U-1009 |

U-1022's Performance panel arrives with stage 1, since the first version ships both. The debugger comes second because it helps every developer every day and is independent of the DevTools server, so it can be built beside stage 1 once vex-lang's items 13 to 15 land. U-1035 and U-1036 open stage 3 because timings from a debug build on a simulator mislead. U-1063 waits for Phase 9's frame clock and animations; U-1064 ships with the performance data and gains the CPU and memory sections as stages 4 and 5 land. U-1071 is **Later**, after protocol v1 is declared stable.

### Profile mode

**Proposal:** a third build mode beside debug and release, for measuring.

| | Debug | Profile | Release |
|---|---|---|---|
| Optimised | as `VEX_OPT` sets | `-O3` | `-O3` |
| `os.isDebug` | true | false | false |
| `os.isProfile` (item 4) | false | true | false |
| Hot reload, debug checks, debug badge, stack traces | yes | no | no |
| DevTools server, started by the CLI's token | yes | yes | no |
| Inspector | full, with editing | read-only: tree, details, layout, no overrides | |
| Performance, timeline, CPU, memory, network, logs | yes, timings marked "debug build" | yes | |
| State editing, stepping back | yes | no | |
| Frame pointers and the address map | yes | yes | no |

- **Selected** by `vex run --profile` (beside `--release`), which runs `vex-ui run --mode profile`. On iOS it builds the template's Profile configuration, whose name contains "profile"; the Profile configuration of the template's `launch.json` passes it. Today profile builds `Release` (devices and run); it changes only once vex-lang has the mode.
- **Gated** in Vex with `if os.isDebug || os.isProfile { … }` around the server, the hooks and the buffers, and in C with `#if defined(VEX_DEBUG) || defined(VEX_PROFILE)`. Both are constants, so a release build compiles none of it, as today.
- **Release stays clean.** The release test of Debug-only guarantees covers profile hooks too: no server strings, no `vxui_devtools_` or sampler symbol, and size within 1 KB of a build without the DevTools sources. A profile build shows no badge, so screenshots and timings match release.
- **Phones first.** Profile mode is meant for phones, where timings are real, so it needs U-1036. On a simulator it works but the panel says timings are the Mac's.
- **Decision 1:** profile runs keep DevTools, read-only for the inspector, rather than a frames-only flag.

### Zero cost when not used

Every feature above keeps the rules of Debug-only guarantees: nothing in release; in debug and profile builds, nothing runs until a client asks. Recordings (timeline, CPU samples, allocations, network bodies, events) are off until the panel starts them and stop when it disconnects; buffers have fixed sizes; costs paid per frame while not recording stay the counters every build keeps. The headless tests of Debug-only guarantees grow with each task: with the feature's hooks compiled in and no client, an idle app runs no frame and wakes nothing.

## Plan

| Task | Scope | Size | Needs |
|---|---|---|---|
| **U-1022** DevTools first version | The server with `hello`, `tree.get`, `node.get` (view, native properties, modifiers), `subscribe` for `frames`, `stats` and `tree`; the CLI's token, environment and `devtools` event; the extension's command, toolbar button, status item and panel with the Inspector tree and details and the Performance panel | L | U-1015 (done) |
| **U-1023** Highlight and layout | `node.select` with the device highlight, `overlay.set` bounds, the layout section, `passesTouches` and border properties (ABI 2.0) on headless and iOS | M | U-1022 |
| **U-1024** Logs and environment | The framework's log buffer and `log` events, merged with the run's output; `env.get` and `environmentChanged`; links to `.vx` lines in traces | M | U-1022 |
| **U-1025** Jump to source | Origins as links, `declaredAt` for composed views, the nearest-descendant fallback until then, "Reveal in DevTools" | S | U-1022, `Type.declaredAt` (gap 1a) |
| **U-1026** State and rebuild counts | `state.get` with values, types and versions, by name once gap 2 lands, by position before; rebuild counts in the tree with a reset | M | U-1022, field names (gap 2) for names |
| **U-1027** Dependency graph | `deps.get` from the sources' reader lists and tracking scopes; the graph around the selection | M | U-1026 |
| **U-1028** Event log and stepping back | `events` stream with handler, writes and dropped events; recording on request; stepping back through `vex:runtime/reload` snapshots | L | U-1026, V-500's snapshots |
| **U-1029** Pick on device | `pick.set` and `picked` | S | U-1023, touch locations (U-902) |

U-1008 is done when U-1022, U-1023, U-1024 and U-1029 are; U-1009 when U-1026 to U-1028 are; U-1012's DevTools part is U-1022's editor half and U-1025. JetBrains, phones and Android follow their own tasks with the same protocol. The tasks after U-1029 are in the Full feature map.

### The first pull request (U-1022)

- **Framework.** `runtime/devtools.c` and the hosts' descriptor watch (iOS, headless reload host), the server and its protocol for `hello`, `tree.get`, `node.get` without layout, `subscribe` (`frames`, `stats`, `tree`), started only under the CLI's token in debug builds; the tests of Debug-only guarantees; protocol tests that drive the dispatcher with a `ViewTester` tree and no socket, plus one test that connects over loopback.
- **CLI.** The 128-bit token from `getentropy` and its environment variable on simulator and headless-host launches, reading the host note, the `devtools` event, with unit tests of each.
- **Extension.** `vexui.openDevTools` with the toolbar button and the status item; the socket client in the extension host; the webview with the Inspector (tree, details) and Performance (frame bars, live numbers, frame table) panels; tests that feed a fake server recorded answers.
- **Out of it:** the device highlight, layout section, Logs, State, environment, jump to source, and every Later item.

## Testing

- **Protocol on headless.** The dispatcher is a function from a request and the element tree to a response, tested with `ViewTester` trees: node shapes, `depth` and the node limit, `more`, `treeChanged` after mounts but not after property-only frames, batching and merging of `frames`.
- **Socket.** One test per run of `vex test` listens on loopback, connects, checks that a wrong token, a late `hello` and a request before `hello` are refused, that a second client is refused with `busy` while the first is connected and accepted once it has gone, and that the token comparison reads every byte whatever the input.
- **Highlight.** The layer's printed tree for a selected node, following it after a frame that moves it, and absent from `tree.get` and from stats.
- **CLI.** Reading the note out of the console, the event's JSON, the token never appearing in `log` events or stderr.
- **Extension.** A fake server answering with recorded lines; the button's enablement from `devtools` events; reconnect after a restart.
- **Simulator.** `tools/devtools-check.sh` on `vex-temp` only, like `tools/reload-check.sh`: runs the template app, connects with the event's token, fetches the tree, finds the counter's label, taps the button through the debug dump, waits for a `frames` batch, and checks the release build opens no port. It stays out of `tools/check.sh`.

## New public API

Approved (2026-12-04), except what is marked **Later**:

- The DevTools protocol v1: its envelope, the methods and events above, and their fields.
- The run protocol's `devtools` event, and the `VEXUI_DEVTOOLS_TOKEN` variable the CLI sets.
- The command `vexui.openDevTools`, the context key `vexui.devtoolsAvailable`, the setting `vexui.devtools.openOnLaunch`, the toolbar button and status item.
- Proposed with the Full feature map: `vex run --profile` and the profile mode it selects (U-1035); `vex build --analyze-size` and its `size.json` (U-1049); protocol methods `layout.override`, `layout.clear`, `native.tree`, `trace.start`, `trace.stop`, `cpu.start`, `cpu.stop`, `memory.snapshot`, `memory.leaks`, `network.get`, `stores.get`, `source.get`, `state.set`, `store.set`, `env.override`, `a11y.get`, `deeplink.check` and `deeplink.open`, and events `gc`, `network` and `overflow`.
- With U-1054 to U-1072, approved except what is marked **Later**:
  - **Debugger (U-1054 to U-1056):** `vex-ui run --debugger`; the run protocol's `launched` gaining `waiting` and `debugInfo`, and `reloaded` gaining `library` and `debugInfo`; the exception filter "Errors caught by the framework" and its C function `vxui_debug_error_reported`.
  - **Attaching (U-1057):** `vex-ui attach` and its flags; `"request": "attach"` in `vex-ui` launch configurations with `device` and `appId`; the command "Vex UI: Attach to Running App"; the per-run files under `~/Library/Caches/vex-ui/runs/`; the `ping` method.
  - **Project settings (U-1058, U-1071):** the app's `[devtools]` table in `package.toml`, owned by `package:ui` through vex-lang's owned sections, with `project-dirs` and `[devtools.package-panels] <package> = true | false`. Per-user preferences stay in editor settings.
  - **Package manifest (U-1071):** a providing package's `[devtools]` table with `panel` and `title`.
  - **Later, after protocol v1 is declared stable (U-1071):** `DevTools.handle(name) { params in … }` and `DevTools.post(name, data)` in `package:ui`, and the `ext.<package>.<method>` namespace and `ext` event.
  - **Recording (U-1064, U-1065, U-1068):** `vex run --record-startup <cpu,network,trace>`, the `recordStartup` launch attribute and the `VEXUI_DEVTOOLS_RECORD` variable; the `.vxdevtools` file format and the command `vexui.openDevToolsFile`.
  - **Protocol:** `node.hover`, `Node.package`, `trace.set`, `frame.analyze`, `animation.speed`, `memory.trace`, `memory.traced`, `network.record`, `network.clear`; `overlay.set` gaining `oversizedImages` and `performance`; `cpu.start` gaining `rate`; `imageLoad` gaining `decodeMs` and `mainThread` between core and backend.
- Internal only, listed for review: the `passesTouches`, `borderWidth` and `borderColor` properties (ABI 2.0); the `perfGraph` native kind and its `samples` property (U-1060).
- Provisional, not approved API (Decision 9): `Trace.span` and `Trace.mark` (U-1039), `Log` with `debug`, `info`, `warning` and `error` (U-1047). No app-facing name ships until the panel that reads it does.
- No new Vex API for apps in the first version.

## Language features used

- POSIX sockets in debug-only C, bound to `127.0.0.1` with port 0, reached through `extern fn` and `export fn`; `getentropy` through an `extern fn` in the CLI; `vex:json`. Not `vex:net` or `vex:crypto` in the app until imports reached only under `os.isDebug` stop linking into release builds (Release size).
- `os.isDebug` removing the code behind it from release builds; `x.runtimeType.name` and struct printing for node types and view values; `Fields<AnyState>` for a view's states; `SourceLocation` for origins; `vex:runtime/reload` snapshots for stepping back (U-1028).

## Language features missing

For `../VEX/BACKLOG.md`:

Gaps 1 and 2 are approved by vex-lang and starting.

1. **Where an app's views come from.** A framework can record where its own structs are made with `origin: SourceLocation = #callerLocation`, but not where an app's struct that implements its interface is made, nor where it is declared.
   - **(a) First: `Type.declaredAt`,** a `SourceLocation?` of the type's declaration, static, `nil` in release builds. U-1025 builds on it.
   - **(b) Later: a creation-site field** an interface asks every implementing struct for, after its own design in vex-lang. Jump to source gains "made at" with it.

   ```swift
   interface View { fn body() -> View }
   struct Counter: View { title: string; fn body() -> View => Text(title) }

   fn show(v: View) {
       // Nothing gives the line of `Counter(title: "a")` below,
       // nor where `struct Counter` is declared.
       println(v.runtimeType.name)
   }

   fn main() { show(Counter(title: "a")) }
   ```

2. **Field names in `Fields<T>`, in debug builds at least.** `fields()` lists the values by position only, so the State panel, like the [errors](errors.md) messages (`state field 1 of Counter`), can't say `count`. U-1026 uses the names once they exist and positions before.

   ```swift
   struct Counter: View { count = State.of(0); fn body() -> View => Text("{count.value}") }
   // Prints 1; nothing gives "count".
   println(Counter().fields().len)
   ```

3. **Imports reached only under `os.isDebug` link into release builds** (measured by vex-lang: `vex:crypto` took a release build from 72 KB to 187 KB; a fix is queued there). DevTools avoids both modules in the app until it lands (Release size).

For the Full feature map, numbered on from the above. None is filed yet; each waits for the owner's approval of the stage that needs it.

4. **A profile build mode.** `os.isProfile`, a `bool` constant true only in profile builds, with `VEX_PROFILE` defined for C; `vex build --profile` and `vex run --profile`, and `vex build --xcode` treating a configuration whose name contains "profile" as one. Optimised as release, `os.isDebug` false, no stack traces, frame pointers and the address map of item 5 kept. Profile mode (U-1035) is built on it.
5. **Frame pointers and an address map.** Debug and profile builds keep frame pointers in the generated and package C (`-fno-omit-frame-pointer`), and a map from code addresses to `.vx` functions, files and lines that the running app can read, or the CLI from the build. V-518's `--symbols` map could be the same file. The CPU sampler (U-1041) needs it.
6. **Isolate threads by name.** A debug and profile C call listing the live isolates' threads (thread id, Mach port on Apple systems, a name such as `main` or the function an `isolate.spawn` runs), with a callback when one starts or ends. The sampler (U-1041) samples them.
7. **Collector events.** In debug and profile builds, a record per collection (isolate, minor or major, start, duration, bytes before and after) kept in a ring buffer that a framework drains, or passed to a registered hook outside the collection. The memory chart (U-1043) shows them.
8. **Allocation sampling and heap snapshots.** Allocation counts and bytes per type over a range, sampled every N bytes; a heap walk giving live objects and bytes per type; for a chosen object, a path from a root that keeps it alive; snapshots that can be compared. U-1044 is built on them.
9. **Reachability after a collection.** Weak references, or a debug-only query "which of these objects are still live after a major collection", so the framework can tell what a closed screen left behind (U-1045).
10. **An instrumentation hook in `vex:http`.** In debug and profile builds, an observer registered once that sees every request of every client: start, connect, TLS, request sent, first byte and end times, headers, bodies (or a capped copy), redirects and errors, compiled out of release builds. The Network panel (U-1046) needs it.
11. **The current stack as frames.** A call, in debug builds at least, that gives the stack where it is called as `[os.StackFrame]`, as the fatal error hook gets it, without an error, so a logged error carries its `.vx` stack (U-1047).
12. **Code size per `.vx` module.** A map from the generated C's functions to their `.vx` module and package, or one object file per module, so a linker map can be summed by module (U-1049).

For the additions U-1054 to U-1072. `vex dap` (V-506) already gives breakpoints, stepping, call stacks, Vex values and evaluation of variable paths for programs it builds and launches itself; items 13 to 18 bring it to apps. All ten are accepted by vex-lang (2026-12-04), scheduled as each item says:

- **With the debug-info and symbols work, which blocks 1.0:** 14, 17, 16.
- **Next:** 13, 15, 22, 20.
- **Later:** 19, 21, 18.

13. **Attaching in `vex dap`.** *Accepted; Next.* `attach` answers "attaching isn't supported" today. The debugger needs it in two forms: to a running process by pid (simulator apps are processes on the Mac), and to a remote debug server (the one `devicectl` starts on iPhones, the NDK's `lldb-server` on Android), with the program's debug information read from a file the build wrote rather than from a build `vex dap` ran itself. Stage 2 (U-1054, U-1056) is built on it.
14. **Debug information in app builds.** *Accepted; with the debug-info and symbols work (blocks 1.0).* `vex build --xcode` under a debug configuration builds without `-g` today (since Xcode's debugger couldn't step Vex code), and Android's NDK builds the same. A debugging run needs `-g` with V-504's `#line` directives, `VEX_OPT=0` honoured, and the debug information `vex dap` reads (its `DebugInfo`: functions, variables and the C reading each) written to a file beside the build, for the app and for each reloadable library (U-1054).
15. **Libraries loaded and replaced while debugging.** *Accepted; Next.* Hot reload loads a new copy of the app library into the running process and closes the old one (U-1017). `vex dap` needs debug information per loaded library, breakpoints resolved again in the new copy, and frames of the old copy readable until it is closed (U-1054).
16. **Pause on errors.** *Accepted; with the debug-info and symbols work (blocks 1.0).* `setExceptionBreakpoints` answers no filters today. Filters "Runtime errors", stopping where the runtime raises a fatal error before `os.onFatalError` runs, and "Thrown errors", stopping at a `throw`, through stable runtime functions to break on (U-1055).
17. **Each function's module and package.** *Accepted; with the debug-info and symbols work (blocks 1.0).* In the debug information and in item 5's address map, so the debugger marks frames from packages and the runtime as library code (U-1055) and the CPU profiler filters by module and package (U-1066).
18. **Expressions in a paused frame.** *Accepted; Later.* `vex dap` evaluates variables, fields and list elements. Arithmetic, comparisons, and method and function calls need the compiler to compile a Vex expression in a frame's scope to C for lldb to run, or an evaluator over the frame's values. Later; U-1055 ships without it.
19. **Allocation stacks for chosen types.** *Accepted; Later.* In debug and profile builds, a hook called on each allocation of the types a framework selects at run time, with the current stack (item 11), costing one check per allocation while none is selected (U-1067).
20. **A WebSocket client in `vex:http`.** *Accepted; Next.* `vex:http` has none yet. It is covered by item 10's hook: connecting, open, each frame each way with its kind, size and a capped copy, pings, and the close code and reason (U-1068).
21. **A reference graph for size.** *Accepted; Later.* For each generated function and global, the functions and globals it references, with its `.vx` module and package (item 12), written beside the size report, so DevTools can show why code is included (a dominator tree from the entry points) and a call graph (U-1070).
22. **A language server request for calls.** *Accepted; Next.* For a position in a `.vx` file, the call around it: the callee, its parameters with their types, defaults and enum cases, and each argument's range and value when it is a literal, so the editor can build a form and write an edit (U-1072). Signature help and hover give parts of it, but not argument ranges or enum cases.

Tables of `package.toml` owned by a package merged at vex-lang 67ab7ec: `package:ui` adds `"devtools"` to its `owns` list beside `"assets"` when the app's `[devtools]` table is built.

Not needed: a WebSocket or HTTP server in `vex:net` or `vex:http` for the chosen transport. They become needed only for a browser page served by the CLI or the app (Decisions).

## Decisions

Questions 1 to 9 were answered with the approval of #131, 10 to 12 with that of #137 (2026-12-04).

1. **Profile runs:** yes. `os.isProfile` from vex-lang, and profile builds keep DevTools with a read-only inspector (Profile mode, U-1035).
2. **No browser page** for now. It is revisited, as a relay in the CLI, when the JetBrains embedding is designed.
3. **Phones:** `devicectl` on iOS, Apple's supported path, and `adb forward` on Android, in a later task (U-1036).
4. **Editing from the panel:** `env.override` comes forward, since it is cheap and safe, as U-1073, the follow-up to U-1026 (ticked by #136 before this answer); `state.set` stays in U-1048, with type checks (values decoded into the field's `Codable` type, others read-only). U-1053 keeps the platform's own conditions.
5. **The panel opens beside the editor,** as a webview.
6. **The icon:** the plain theme-coloured `$(inspect)` codicon, which works in every theme; the blue glyph U-1022 shipped is gone.
7. **Stage order** as the map gives it: inspector and layout, the source debugger, performance, CPU, memory, network, then logs, state, size and the rest.
8. **Trace files** use the Trace Event Format's JSON, which the Perfetto UI also opens. Revisited when Android's own tracks matter.
9. **No app-facing `Trace` or `Log` names** until the panels that read them ship, so no API is frozen early. `Trace.span`, `Trace.mark` and `Log` are provisional names, not approved API.
10. **Debugging builds.** `vex-ui run --debugger` and the builds of attach configurations use `--opt 0` with debug information; plain debug runs keep today's default.
11. **No `devtools.toml`.** Project settings (the inspector's `project-dirs`, package panels' enablement) go in a `[devtools]` table of the app's `package.toml`, owned by `package:ui` through vex-lang's owned sections as `[assets]` is. Per-user preferences (sampling rate, panel layout) go in editor settings and are never committed. A providing package's own `[devtools]` table, with `panel` and `title`, still describes its panel.
12. **Package panels wait.** The design is kept; `DevTools.handle`, `DevTools.post`, the `ext.*` namespace and U-1071 are **Later**, shipping only after protocol v1 is declared stable.

## Alternatives

| Option | Why not chosen |
|---|---|
| A WebSocket served by the app | No server in `vex:net`; reachable by web pages; the editor doesn't need it |
| Relaying through the CLI's stdin and the console | See Why this transport |
| A separate desktop application | An install of its own, and out of the editor where the code is |
| Drawing the highlight in the native layer with a new patch operation | A new op in every backend for a debug feature; ordinary views in the debug wrapper run on headless and need only one internal property |
| Collecting the tree continuously and pushing it on every frame | Costs work per frame whether anyone looks or not; notices plus requests on demand keep an unwatched app free |
