# DevTools

Status: proposed (2026-12-04), for approval. U-1008, U-1009, U-1012, with U-1010's frame timeline.

Tools that look inside an app while it runs from the editor: its view tree with each view's properties and frame, a highlight on the device for the selected view, frame timings, the framework's log, the environment, and later each view's state, what it depends on, and the events that changed it. This doc fixes how the tools reach a running debug app, the protocol they speak, where their interface lives, the editor's button and commands, what stays out of release builds, and the order to build it in. Choices open for review are marked **Proposal**; new public names are collected under New public API.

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

**Proposal: the debug app serves the protocol itself, on a loopback TCP port, as JSON lines. The CLI sets it up and tells the editor where it is; the editor connects directly.**

```
VS Code extension host ──TCP 127.0.0.1:<port>, JSON lines──▶ app (debug build, package:ui DevTools server)
        ▲                                                         │
        │ run --json: {"event":"devtools","uri":…,"token":…}       │ console: \x1evxui {"devtools":{"port":…}}
        └──────────────────────── vex-ui run (CLI) ◀──────────────┘
```

1. In `debug` mode the CLI makes a token, 32 random bytes from `crypto.randomBytes` as hex, and launches the app with `VEXUI_DEVTOOLS_TOKEN` set: `SIMCTL_CHILD_VEXUI_DEVTOOLS_TOKEN` for `simctl launch`, the environment of the child for the headless reload host. It never prints the token in the log or for people.
2. At start, when the variable is set and `os.isDebug` holds, `package:ui` opens a listener with `net.listen("127.0.0.1", 0)` on the main isolate, letting the system choose the port, and prints `\x1evxui {"devtools":{"port":53122,"protocol":1}}`.
3. The CLI reads that note from the console it already streams and emits a `devtools` event, after setting up any port forwarding the device needs, so the address is always one on this Mac.
4. The extension connects with Node's `net` and sends `hello` with the token. After a restart or a reload the app prints a new note, the CLI emits a new `devtools` event, and the extension reconnects.

A simulator app shares the Mac's network stack, so its `127.0.0.1` is the Mac's and the port is reachable with no forwarding. The headless reload host (U-1019) is a Mac process. Android emulators and phones get `adb forward tcp:0 tcp:<port>` from the CLI (Phase 4). iPhones need a tunnel to the phone's loopback; see Open questions.

### Why this transport

| Option | Verdict |
|---|---|
| **App serves loopback TCP, JSON lines** | **Chosen.** Two-way, streaming and fast; `vex:net` has listeners today; works the same on simulators, headless and (with forwarding) Android; the CLI stays a setup step and isn't in the data path, so a large tree costs one copy |
| App serves a WebSocket | Needed only by a browser page. `vex:net` has no WebSocket or HTTP server, so `package:ui` would carry its own handshake and framing. A plain socket also can't be reached by a web page in a browser, which removes a whole class of drive-by connections |
| CLI relays over the console and the control channel | App to CLI is the console, shared with the app's log and line-limited; CLI to app is the control file of hot reload, which is simulator-only and polled by a folder watch. A tree of thousands of nodes as one console line, and a request round trip through a file, are both poor |
| Files, as hot reload's `state.json` | No streaming, a write and a read per message, simulator-only |

### Security

- **Loopback only.** The listener binds `127.0.0.1`, never every interface, so nothing on the network sees it and iOS shows no local-network prompt.
- **Debug only.** Release builds compile none of it (Debug-only guarantees).
- **A token per run.** The first message must be `hello` with the run's token, compared with `crypto.equal`, within 2 seconds of connecting; anything else closes the connection. The token keeps out other processes and users on the same Mac, which share the simulator's loopback.
- **Opt-in by launch.** Without `VEXUI_DEVTOOLS_TOKEN`, as when the app is started from Xcode or the home screen, no port is opened at all.
- **One client.** A second successful `hello` replaces the first, which gets `{"event":"replaced"}` and is closed, so reopening the panel just works.
- **The webview never holds the socket or the token.** The extension host connects; the panel talks to the extension host through webview messages under a strict content security policy.

## Protocol

JSON lines with the rules of the run protocol: UTF-8, one object per line, no raw newline inside, absent fields left out rather than `null`. A line may be at most 16 MB.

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
| `replaced` | | To a client that another `hello` replaced |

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

**Proposal: a VS Code webview panel, opened by the toolbar button, beside the editor.** It needs no extra install, follows the editor's theme through its CSS variables, and its links open `.vx` files in the editor it sits in. A browser page served by the CLI, for terminal users and as a fallback, comes later if asked for (Open questions); it would need an HTTP and WebSocket server in the CLI.

- One panel, which follows the active `vex-ui` debug session; it shows the device and app in its title and reconnects by itself when the session's `devtools` event changes.
- Plain TypeScript and CSS, bundled with the extension, no runtime dependencies. The panel keeps no state the extension host doesn't also hold, so it is dropped when hidden (`retainContextWhenHidden: false`) and rebuilt when shown.

### Panels, first version

- **Inspector** (U-1022, U-1023). The element tree on the left: composed views in the default colour, native ones with their kind, folded modifiers hidden behind a toggle and listed under the view they fold into, each row with its rebuild count when above zero. Selecting a row shows its details on the right: the view value, native properties, modifiers, layout (a box diagram of size and padding), and a link to its origin. Selecting also highlights the view on the device with a translucent blue rectangle (`#3B82F6` at 30%) over its frame, which follows the view as it moves. A toolbar toggles layout bounds of every native view on the device, and refreshes.
- **Performance** (U-1022, the frame timeline of U-1010). A bar per app frame, stacked by stage (build, diff, layout, commit), with a line at the display's frame budget (16.7 ms at 60 Hz); the live numbers of the debug banner above it (frame time, fps, renders per second, layout time, heap); a table of the selected range's frames, sortable by total. Pause and clear. Frames run only when something changed, so an idle app draws no bars and says `idle`, as the banner does.
- **Logs** (U-1024). The run's output and the framework's entries in one list, filterable by level and text; errors show their source, their trace, and their `.vx` lines as links.
- **State** (U-1026). The selected view's `State` fields with their values, types and versions, and the rebuild count; a missed `update` shows as a value that changed while the version didn't. The environment the view sees sits here too (U-1024).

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
| Debug toolbar button | The same command, `when: debugType == 'vex-ui'`, group `navigation@100`: the toolbar's own items use orders up to Stop's, so it sits last, after Stop and the reload buttons. The icon is the `inspect` glyph in blue (`#75BEFF`, the hue of the toolbar's step buttons), shipped as light and dark SVGs in `images/`, since a `$(codicon)` in a menu can't take a colour. Disabled, with the reason as tooltip, in profile and release runs and on devices without DevTools |
| Status bar item | `$(inspect)` beside the reload status while a `vex-ui` session runs: tooltip "Open DevTools (iPhone 17)", greyed until `devtools` arrives, `$(inspect) DevTools` with a dot while the panel is connected. Clicking runs the command |
| Setting `vexui.devtools.openOnLaunch`, boolean, default `false` | Opens the panel when a session's first `devtools` event arrives |

### Jump to source

- A node's `origin` and each modifier's link open the file at the line and column in the editor. `file` in a `SourceLocation` is relative to the project folder; `package:<name>/…` resolves through the app's `package.toml` path dependencies, as the extension already finds the CLI.
- **What has an origin today:** primitive views, `ForEach` rows (the `ForEach`'s line), views keyed with `.id(...)` (that call's line) and `State` (where it was created). **What doesn't:** composed views made by the app, such as `Counter(title:)` in a parent's `body`, since `package:ui` can't add a field to an app's struct. For them the panel links to the nearest descendant with an origin, which lies in the composed view's own `body`, and marks the link as such. A real creation site needs the language (gap 1).
- The other direction, from the cursor in a `.vx` file to the view in the tree, comes after: the panel matches the cursor's line against origins it has seen (a command "Reveal in DevTools").

## Debug-only guarantees

- **Release.** Every line of the server, the log buffer and the highlight layer sits behind `if os.isDebug { … }`, a constant, so a release build compiles none of it, as the debug banner does. `profile` runs build `Release`, so they have no DevTools either (Open questions). A test in `tools/check.sh` builds the template app in release and checks that the library holds none of the server's strings (`vxui-devtools`, `"method"`).
- **Started only by the CLI.** Without `VEXUI_DEVTOOLS_TOKEN` nothing is opened: no listener, no buffer.
- **Not connected.** One listening socket with a pending accept, which keeps no timer and doesn't wake the event loop, so an idle app stays idle and `vex_poll` reports nothing to wait for. Frame timing is the banner's existing clock reads; rebuild counts are an increment per rebuild in every build already. The only other work is the log ring buffer: the last 500 framework errors and warnings, appended when one happens.
- **Connected, not subscribed.** Nothing is pushed; requests are answered when made.
- **Its own frames don't count.** The highlight and bounds layer is a marked subtree in the debug root wrapper, beside the banner, excluded from `FrameStats`, `fps` and `renders` the way the banner's frames are. It isn't in `tree.get`. Its native view lets touches pass through (an internal property, below).
- **Checked by tests,** on headless: with the server listening and no client, `settle()` then 10 seconds of test clock runs no frame and leaves no task or timer; a pump with nothing dirty allocates nothing; with `frames` subscribed, an app frame adds at most one bounded batch.

## Inside the framework

- **Where.** `packages/ui/lib/src/debug/devtools/`: `server.vx` (listener, hello, dispatch), `tree.vx` (nodes from the element tree, reusing `debugTree`'s walk and the headless property formatter), `frames.vx` (subscriptions over `FrameStats`), `highlight.vx` (the layer's views), `logs.vx` (the ring buffer, fed by the reporting path of [errors](errors.md)). Nothing in it is public; `lastFrame()` stays internal unless the owner wants it public with U-1010 ([debug banner](debug-banner.md) proposed that).
- **Highlight.** Ordinary views in the debug wrapper's `Stack`: a rectangle sized with `frame` and moved with `offset` to the node's window frame, so it runs on headless and its tests read the printed tree. Its container must not take touches: **Proposal:** an internal property `passesTouches` (`bool`, default false, not affecting layout) in `ops.def` for `container`, ABI 1.4; iOS sets `userInteractionEnabled = NO`, headless prints `passesTouches`. Bounds of every view use the same layer with outlines, which need a border: the internal properties `borderWidth` and `borderColor` in the same ABI step, kept internal until U-505 decides the public `border` modifier.
- **Reload.** The server lives in the reloadable library (U-1017), so it stops with the old library and the new one opens a new port; nothing of it crosses `vxui_entry`.

## Plan

| Task | Scope | Size | Needs |
|---|---|---|---|
| **U-1022** DevTools first version | The server with `hello`, `tree.get`, `node.get` (view, native properties, modifiers), `subscribe` for `frames`, `stats` and `tree`; the CLI's token, environment and `devtools` event; the extension's command, toolbar button, status item and panel with the Inspector tree and details and the Performance panel | L | U-1015 (done) |
| **U-1023** Highlight and layout | `node.select` with the device highlight, `overlay.set` bounds, the layout section, `passesTouches` and border properties (ABI 1.4) on headless and iOS | M | U-1022 |
| **U-1024** Logs and environment | The framework's log buffer and `log` events, merged with the run's output; `env.get` and `environmentChanged`; links to `.vx` lines in traces | M | U-1022 |
| **U-1025** Jump to source | Origins as links, the nearest-descendant fallback, "Reveal in DevTools"; composed views' creation sites when gap 1 is filled | S | U-1022 |
| **U-1026** State and rebuild counts | `state.get` with values, types and versions, rebuild counts in the tree with a reset, field names when gap 2 is filled | M | U-1022 |
| **U-1027** Dependency graph | `deps.get` from the sources' reader lists and tracking scopes; the graph around the selection | M | U-1026 |
| **U-1028** Event log and stepping back | `events` stream with handler, writes and dropped events; recording on request; stepping back through `vex:runtime/reload` snapshots | L | U-1026, V-500's snapshots |
| **U-1029** Pick on device | `pick.set` and `picked` | S | U-1023, touch locations (U-902) |

U-1008 is done when U-1022, U-1023, U-1024 and U-1029 are; U-1009 when U-1026 to U-1028 are; U-1012's DevTools part is U-1022's editor half and U-1025. JetBrains, phones and Android follow their own tasks with the same protocol.

### The first pull request (U-1022)

- **Framework.** The server and its protocol for `hello`, `tree.get`, `node.get` without layout, `subscribe` (`frames`, `stats`, `tree`), started only under the CLI's token in debug builds; the tests of Debug-only guarantees; protocol tests that drive the dispatcher with a `ViewTester` tree and no socket, plus one test that connects over loopback.
- **CLI.** The token and its environment variable on simulator and headless-host launches, reading the host note, the `devtools` event, with unit tests of each.
- **Extension.** `vexui.openDevTools` with the blue toolbar button and the status item; the socket client in the extension host; the webview with the Inspector (tree, details) and Performance (frame bars, live numbers, frame table) panels; tests that feed a fake server recorded answers.
- **Out of it:** the device highlight, layout section, Logs, State, environment, jump to source, and every Later item.

## Testing

- **Protocol on headless.** The dispatcher is a function from a request and the element tree to a response, tested with `ViewTester` trees: node shapes, `depth` and the node limit, `more`, `treeChanged` after mounts but not after property-only frames, batching and merging of `frames`.
- **Socket.** One test per run of `vex test` listens on loopback, connects, checks that a wrong token, a late `hello` and a request before `hello` are refused, and that a second client replaces the first.
- **Highlight.** The layer's printed tree for a selected node, following it after a frame that moves it, and absent from `tree.get` and from stats.
- **CLI.** Reading the note out of the console, the event's JSON, the token never appearing in `log` events or stderr.
- **Extension.** A fake server answering with recorded lines; the button's enablement from `devtools` events; reconnect after a restart.
- **Simulator.** `tools/devtools-check.sh` on `vex-temp` only, like `tools/reload-check.sh`: runs the template app, connects with the event's token, fetches the tree, finds the counter's label, taps the button through the debug dump, waits for a `frames` batch, and checks the release build opens no port. It stays out of `tools/check.sh`.

## New public API

All need the owner's approval:

- The DevTools protocol v1: its envelope, the methods and events above, and their fields.
- The run protocol's `devtools` event, and the `VEXUI_DEVTOOLS_TOKEN` variable the CLI sets.
- The command `vexui.openDevTools`, the context key `vexui.devtoolsAvailable`, the setting `vexui.devtools.openOnLaunch`, the toolbar button and status item.
- Internal only, listed for review: the `passesTouches`, `borderWidth` and `borderColor` properties (ABI 1.4).
- No new Vex API for apps.

## Language features used

- `vex:net` listeners and sockets on the event loop, bound to `127.0.0.1` with port 0; `vex:crypto` (`randomBytes`, `equal`) for the token; `vex:json`.
- `os.isDebug` removing the code behind it from release builds; `x.runtimeType.name` and struct printing for node types and view values; `Fields<AnyState>` for a view's states; `SourceLocation` for origins; `vex:runtime/reload` snapshots for stepping back (U-1028).

## Language features missing

For `../VEX/BACKLOG.md`:

1. **Creation sites of structs an interface asks for (new).** A framework can record where its own structs are made with `origin: SourceLocation = #callerLocation`, but not where an app's struct that implements its interface is made, so DevTools can't jump from `Counter` in the tree to the `Counter(title:)` call in the parent's `body`. Needed, in debug builds at least: a way for an interface to give every implementing struct a hidden creation-site field, read through the interface. A smaller step that would still help: the declaration's location on a `Type` (`view.runtimeType.declaredAt`), to jump to `struct Counter`.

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

2. **Field names in `Fields<T>` (new).** `fields()` lists the values by position only, so the State panel, like the [errors](errors.md) messages (`state field 1 of Counter`), can't say `count`. Needed: the names alongside, such as `fieldNames() -> [string]` generated with `fields()`, compile-time constant strings.

   ```swift
   struct Counter: View { count = State.of(0); fn body() -> View => Text("{count.value}") }
   // Prints 1; nothing gives "count".
   println(Counter().fields().len)
   ```

3. **Imports used only under `os.isDebug` (to verify).** The server imports `vex:net` and `vex:crypto`, used only inside `if os.isDebug`. A release build must link nothing for them (no Security framework or OpenSSL on their account). To be checked on the template app when U-1022 is built; filed if a release build still links them.

Not needed: a WebSocket or HTTP server in `vex:net` or `vex:http` for the chosen transport. They become needed only for a browser page served by the CLI or the app (Open questions).

## Open questions for the owner

1. **Profile runs.** Should `profile` builds keep the Performance panel (frames and stats only, at release speed) behind its own flag, or stay without DevTools as proposed?
2. **Browser page.** Is a page served by the CLI wanted for terminal users and other editors, or does the JetBrains plugin embed the same panel? Either way it needs an HTTP and WebSocket server, in the CLI (a relay) or in `vex:http`.
3. **Phones.** iPhones need a tunnel from the Mac to the app's loopback port. Options: the device tunnel CoreDevice keeps for `devicectl`, with the app listening on the tunnel's interface (which brings the local-network prompt), or a relay over the console (one-way). Leave phones out of the first versions?
4. **Editing from the panel.** Changing a `State` value, or the environment (dark mode, text scale, locale) from the panel, is a small addition to the protocol (`state.set`, `env.override`) and very useful. In scope for U-1024 and U-1026?
5. **Where the panel opens.** Beside the editor, as proposed, or as a view in the bottom panel area next to the Debug Console?
6. **The icon.** The `inspect` glyph in `#75BEFF` as proposed, or the plain theme-coloured codicon, which needs no SVG files?
7. **One client** at a time, as proposed, or several (editor and a browser page together)?

## Alternatives

| Option | Why not chosen |
|---|---|
| A WebSocket served by the app | No server in `vex:net`; reachable by web pages; the editor doesn't need it |
| Relaying through the CLI's stdin and the console | See Why this transport |
| A separate desktop application | An install of its own, and out of the editor where the code is |
| Drawing the highlight in the native layer with a new patch operation | A new op in every backend for a debug feature; ordinary views in the debug wrapper run on headless and need only one internal property |
| Collecting the tree continuously and pushing it on every frame | Costs work per frame whether anyone looks or not; notices plus requests on demand keep an unwatched app free |
