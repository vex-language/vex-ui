# DevTools

Status: the first version (U-1022 to U-1029) is approved with conditions (2026-12-04), amended to meet them. U-1008, U-1009, U-1012, with U-1010's frame timeline. The Full feature map (U-1030 to U-1053) and Profile mode are a proposal awaiting the owner's approval.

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

A simulator app shares the Mac's loopback, so its `127.0.0.1` is the Mac's and the port is reachable with no forwarding: the first version works there and on the headless reload host (U-1019), a Mac process. Physical devices need port forwarding, added later by the CLI: iPhones through a `devicectl` or usbmux tunnel to the phone's loopback port, Android emulators and phones through `adb forward tcp:0 tcp:<port>` (Phase 4). The protocol and the editor don't change; the `devtools` event just names the forwarded port.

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

**Proposal: a VS Code webview panel, opened by the toolbar button, beside the editor.** It needs no extra install, follows the editor's theme through its CSS variables, and its links open `.vx` files in the editor it sits in. A browser page served by the CLI, for terminal users and as a fallback, comes later if asked for (Open questions); it would need an HTTP and WebSocket server in the CLI.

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
| Debug toolbar button | The same command, `when: debugType == 'vex-ui'`, group `navigation@100`: the toolbar's own items use orders up to Stop's, so it sits last, after Stop and the reload buttons. The icon is the `inspect` glyph in blue (`#75BEFF`, the hue of the toolbar's step buttons), shipped as light and dark SVGs in `images/`, since a `$(codicon)` in a menu can't take a colour. Disabled, with the reason as tooltip, in profile and release runs and on devices without DevTools |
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

**Proposal, awaiting approval.** Everything DevTools should grow into, in the order it helps app developers most, each feature marked with what it needs. The first version above (U-1022 to U-1029) stays as approved; this section places it in the map and adds tasks U-1030 to U-1053.

### What each feature needs

| Mark | Meaning |
|---|---|
| **F** | Framework hooks only: `package:ui`, the CLI and the extension, with what the language has today |
| **P** | Native platform APIs, in the iOS or Android layer (or the CLI calling a platform tool) |
| **L** | Language or runtime support from vex-lang, listed under Language features missing (items 4 to 12) |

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

- **Editing live.** Layout values edited in the panel go to a debug-only override table read by the layout pass, keyed by element id, so a change lays out the next frame with no `body` run. Overrides are dropped on reload or restart and never written to source; the panel shows the value to copy into code. **Proposal:** protocol methods `layout.override` and `layout.clear`.
- **Overflow warnings** come from the layout pass, which already knows each offer and result; they are counted per frame and listed in the explorer and the Logs panel, never printed on every frame.
- **Rebuild flashes** are views in the debug layer of U-1023, a short fade over each element that rebuilt in the last app frame, fed from the rebuild counts every build keeps. Update flashes use the patch records of the frame (native ids that received a property or structure record). Platform redraw flashes: Android's dirty region display (`debug.hwui.show_dirty_regions`, set by the CLI through `adb`); iOS has no public switch, so it shows update flashes only.
- **Native hierarchy** is walked on request by the platform layer: `UIView.subviews` from the window on iOS, `ViewGroup` children on Android, with the native id the layer assigned to each view it made. The walk runs between frames on the main thread, like `tree.get`.

### Stage 2: Performance

Why a frame was slow, measured where it is fast: in a profile build on a phone.

| Feature | Needs | Task |
|---|---|---|
| Frame bars by stage, live numbers, frame table | F | U-1022 |
| **Profile mode**: an optimised build with the hooks below and nothing else of debug builds (Profile mode) | F, L | U-1035 |
| **DevTools on phones and Android**: port forwarding by the CLI (Transport); the protocol doesn't change | F, P (`devicectl` or usbmux tunnels, `adb forward`) | U-1036 |
| **Frame chart with jank**: each frame's build, layout, diff, apply (patches sent to the platform) and native stages, with the budget line at the display's real refresh rate (60, 90 or 120 Hz, and lower while the system throttles), frames over budget marked red, and the count and share of janky frames in the selected range | F, P (refresh rate: `CADisplayLink`, `Display.getRefreshRate`) | U-1037 |
| **Platform frame timing**: the native side of each frame, after the framework's apply: on iOS the Core Animation commit and when the frame was presented; on Android the UI thread's draw, the RenderThread's sync and command issue, and the GPU time | P | U-1038 |
| **Timeline**: trace events of the framework (frame stages, `body` runs of tracked views, effects, handlers, isolate work, reloads) and of the app (`Trace.span`), on one time axis with the frames; recorded on request into a ring buffer; exported as a trace file | F, P (platform tracks on the same clock) | U-1039 |
| **Rebuild statistics**: rebuild counts per view, per frame and in total since a reset; the views rebuilt most in the selected range; and, with "Track bodies" on, the time each `body` took, so expensive bodies stand out | F | U-1040 |

- **Native stage on iOS.** A run loop observer after Core Animation's own (`kCFRunLoopBeforeWaiting`, later order) times the commit of each frame the framework applied; `CADisplayLink`'s `targetTimestamp` against the presented time tells a frame that missed its vsync. **On Android,** `Window.addOnFrameMetricsAvailableListener` gives each frame's `FrameMetrics`: the UI thread's input, animation, layout and draw, then `SYNC_DURATION`, `COMMAND_ISSUE_DURATION`, `SWAP_BUFFERS_DURATION` and `GPU_DURATION` from the RenderThread. Both reach Vex as a few numbers per frame through the platform contract, in debug and profile builds only.
- **Trace export.** **Proposal:** the Trace Event Format in its JSON form (`{"traceEvents":[{"name":"build","ph":"X","ts":…,"dur":…,"pid":…,"tid":…}]}`), which Perfetto's viewer and most trace viewers open, so a recording can be shared and read without DevTools. Platform tracks join it on the same clock: Android's `ATrace` sections when the app is traced with Perfetto, and on iOS the framework's stages as `os_signpost` intervals, so a system trace shows them beside the platform's own.
- **App spans.** **Proposal:** `Trace.span(name) { … }` runs its block and records a span around it in debug and profile builds; in release it is only the call of its block. `Trace.mark(name)` records an instant. An async block is traced from start to end, including its waits.
- **Tracking bodies** costs two clock reads per `body`, so it is off until the panel turns it on; counts are kept in every build already.

### Stage 3: CPU profiler

Where the main isolate's time goes, down to the `.vx` line.

| Feature | Needs | Task |
|---|---|---|
| **Sampler**: the main isolate's thread and every other isolate's, sampled at 1 kHz while recording; stacks walked by frame pointer and mapped to `.vx` functions and lines | P, L | U-1041 |
| **Profiler panel**: record and stop; flame chart, call tree and bottom-up views of the recording, each frame a link to its `.vx` line; a toggle to show or fold C and native frames (runtime, platform, system libraries); filter by isolate and by time range, from the frame chart's selection | F | U-1042 |

- **Sampling on iOS.** A sampler thread in the debug and profile host suspends each sampled thread (`thread_suspend`), reads its registers (`thread_get_state`), walks its frame pointers, and resumes it, the way Mach-based samplers work. No signal reaches the app's code.
- **Sampling on Android.** A per-thread CPU timer (`timer_create` with `SIGEV_THREAD_ID`) sends a signal whose handler walks frame pointers into a lock-free buffer. For whole-system questions the CLI also runs `simpleperf record` on the app's process and imports its samples, which needs no code in the app.
- **Mapping** needs the language: frame pointers kept in profile builds, a map from code addresses to `.vx` functions and lines that the app can read at run time (or the CLI from the build), and a way to list isolate threads with their names (items 5 and 6). Until the map exists, samples show C function names, which already carry the `.vx` function's name.
- **Cost.** Nothing runs until recording starts; while it runs, one sampler thread and a fixed buffer.

### Stage 4: Memory

Is memory growing, what holds it, what leaked.

| Feature | Needs | Task |
|---|---|---|
| **Memory over time**: the Vex heap (`heapBytes`, `liveBytes`) per isolate, each collection marked with its kind, duration and bytes freed; the process's footprint; native views alive by kind; decoded image bytes | F, P, L (collection events) | U-1043 |
| **Allocations and snapshots**: objects and bytes allocated per type over a recorded range; a heap snapshot with live objects and bytes per type and the path that keeps a chosen object alive; two snapshots diffed | L | U-1044 |
| **Leak hints**: after a screen is closed, the elements, `State` objects and `Owned` or `Keyed` stores it released that are still reachable after a full collection, each with the path that keeps it | F, L | U-1045 |

- **Heap counters** exist: `runtime.stats()` gives allocations, bytes, collections, live and held bytes per isolate, which the `stats` event already reports. What a collection did, and when, needs events from the collector (item 7); allocations per type and snapshots need allocation sampling and a heap walk (item 8).
- **Process memory.** iOS: `task_info` with `TASK_VM_INFO`, `phys_footprint`, the figure the system judges the app by. Android: `Debug.getNativeHeapAllocatedSize` and the process's `Debug.MemoryInfo`. Native views by kind come from the platform layer's own registry; decoded image bytes from each image's pixel size and scale.
- **Leaks** need the runtime to say whether given objects are still reachable after a collection, through weak references or a reachability query (item 9). The framework records what it released on unmount; the runtime says what survived.

### Stage 5: Network

| Feature | Needs | Task |
|---|---|---|
| **Network panel**: every `vex:http` request with method, URL, status, size and timing (queued, connect, TLS, sent, first byte, done), request and response headers, bodies (text, JSON shown as a tree, images; capped at 1 MB each), redirects and errors; filter by text, method, status and type; export as HAR | F, L | U-1046 |

- **Instrumentation** must see requests the app makes without changing its code, so it needs a debug and profile hook in `vex:http` (item 10): an observer called at each step of a request with its timing, headers and body, which the framework registers when a client subscribes and which is compiled out of release builds.
- **Not shown:** requests a native SDK makes itself with `URLSession` or OkHttp, unless that SDK is reached through a later native hook (iOS `URLProtocol`, an OkHttp interceptor), out of this stage.
- **Bodies** are kept in a ring buffer of 32 MB, dropped oldest first; headers named `Authorization`, `Cookie` and `Set-Cookie` are masked unless the panel shows them on request.

### Stage 6: Logs, state, size and the rest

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

- **Logs.** **Proposal:** `Log.info(message, fields:)`, with `debug`, `warning` and `error` beside it, in `package:ui`, recording the caller's location with `#callerLocation`. In debug and profile builds an entry goes to the DevTools buffer and to the console; in release, `debug` and `info` entries cost nothing and `warning` and `error` go to the platform log (`os_log`, `android.util.Log`). An error entry carries the stack where it was written (item 11).
- **Editing state** answers Open question 4: `state.set` and `store.set` write a new value through the source's normal write path, so readers update as after any write; values are given as JSON and decoded into the field's `Codable` type, and a type that isn't `Codable` is shown read-only.
- **App size.** **Proposal:** `vex build --target ios --analyze-size` (and `android`) writes `build/<target>/size.json` beside the build: the linker's map (`-Wl,-map` on iOS, the NDK's `--Map`) for code by object file, the bundle's files for assets, and from the compiler a size per `.vx` module and function (item 12). The panel opens a report without a running app, and a second one to diff.
- **Platform conditions.** The environment changes in the framework alone (`env.override`), but native controls draw from the platform, so each switch also sets the platform's own: iOS window `overrideUserInterfaceStyle` and trait overrides for text size and legibility weight; Android `AppCompatDelegate.setDefaultNightMode` and a configuration override for font scale; locale and direction relaunch the app with the platform's language arguments (`-AppleLanguages`, a per-app locale on Android), since native controls read them once. Overrides last for the run.
- **Platform look** is not a switch: Vex UI shows real native views, so an iOS app looks like iOS. The panel offers instead to run the app on a device of the other platform.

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
| `env.override` | Overrides environment and platform conditions for the run | U-1053 |
| `gc`, `overflow` events | Each collection; layout overflows of the last app frame | U-1043, U-1031 |

### Order and tasks

| Stage | Tasks | Umbrella |
|---|---|---|
| 1 Inspector and layout | U-1022, U-1023, U-1024, U-1025, U-1029, U-1030 to U-1034 | U-1008, U-1012 |
| 2 Performance | U-1035 to U-1040 | U-1010 |
| 3 CPU profiler | U-1041, U-1042 | U-1010 |
| 4 Memory | U-1043 to U-1045 | |
| 5 Network | U-1046 | |
| 6 Logs, state, size and the rest | U-1047, U-1026 to U-1028, U-1048 to U-1053 | U-1009 |

U-1022's Performance panel arrives with stage 1, since the first version ships both. U-1035 and U-1036 open stage 2 because timings from a debug build on a simulator mislead.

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
- **Answers Open question 1:** profile runs keep DevTools, read-only for the inspector, rather than a frames-only flag.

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
- **Extension.** `vexui.openDevTools` with the blue toolbar button and the status item; the socket client in the extension host; the webview with the Inspector (tree, details) and Performance (frame bars, live numbers, frame table) panels; tests that feed a fake server recorded answers.
- **Out of it:** the device highlight, layout section, Logs, State, environment, jump to source, and every Later item.

## Testing

- **Protocol on headless.** The dispatcher is a function from a request and the element tree to a response, tested with `ViewTester` trees: node shapes, `depth` and the node limit, `more`, `treeChanged` after mounts but not after property-only frames, batching and merging of `frames`.
- **Socket.** One test per run of `vex test` listens on loopback, connects, checks that a wrong token, a late `hello` and a request before `hello` are refused, that a second client is refused with `busy` while the first is connected and accepted once it has gone, and that the token comparison reads every byte whatever the input.
- **Highlight.** The layer's printed tree for a selected node, following it after a frame that moves it, and absent from `tree.get` and from stats.
- **CLI.** Reading the note out of the console, the event's JSON, the token never appearing in `log` events or stderr.
- **Extension.** A fake server answering with recorded lines; the button's enablement from `devtools` events; reconnect after a restart.
- **Simulator.** `tools/devtools-check.sh` on `vex-temp` only, like `tools/reload-check.sh`: runs the template app, connects with the event's token, fetches the tree, finds the counter's label, taps the button through the debug dump, waits for a `frames` batch, and checks the release build opens no port. It stays out of `tools/check.sh`.

## New public API

All need the owner's approval:

- The DevTools protocol v1: its envelope, the methods and events above, and their fields.
- The run protocol's `devtools` event, and the `VEXUI_DEVTOOLS_TOKEN` variable the CLI sets.
- The command `vexui.openDevTools`, the context key `vexui.devtoolsAvailable`, the setting `vexui.devtools.openOnLaunch`, the toolbar button and status item.
- Proposed with the Full feature map: `vex run --profile` and the profile mode it selects (U-1035); `Trace.span` and `Trace.mark` (U-1039); `Log` with `debug`, `info`, `warning` and `error` (U-1047); `vex build --analyze-size` and its `size.json` (U-1049); protocol methods `layout.override`, `layout.clear`, `native.tree`, `trace.start`, `trace.stop`, `cpu.start`, `cpu.stop`, `memory.snapshot`, `memory.leaks`, `network.get`, `stores.get`, `source.get`, `state.set`, `store.set`, `env.override`, `a11y.get`, `deeplink.check` and `deeplink.open`, and events `gc`, `network` and `overflow`.
- Internal only, listed for review: the `passesTouches`, `borderWidth` and `borderColor` properties (ABI 2.0).
- No new Vex API for apps in the first version; the Full feature map proposes `Trace` and `Log` above.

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

Not needed: a WebSocket or HTTP server in `vex:net` or `vex:http` for the chosen transport. They become needed only for a browser page served by the CLI or the app (Open questions).

## Open questions for the owner

1. **Profile runs.** Profile mode now proposes that profile builds keep DevTools, with a read-only inspector, through `os.isProfile` from vex-lang, rather than a frames-only flag or no DevTools. Is that the wanted shape?
2. **Browser page.** Is a page served by the CLI wanted for terminal users and other editors, or does the JetBrains plugin embed the same panel? Either way it needs an HTTP and WebSocket server, in the CLI (a relay) or in `vex:http`.
3. **Phones.** Port forwarding through `devicectl` or usbmux, as Transport says: which one, and in which task? Phones are out of the first versions.
4. **Editing from the panel.** Changing a `State` value, or the environment (dark mode, text scale, locale) from the panel, is a small addition to the protocol (`state.set`, `env.override`) and very useful. The Full feature map places them in U-1048 and U-1053; should they come earlier, in U-1024 and U-1026?
5. **Where the panel opens.** Beside the editor, as proposed, or as a view in the bottom panel area next to the Debug Console?
6. **The icon.** The `inspect` glyph in `#75BEFF` as proposed, or the plain theme-coloured codicon, which needs no SVG files?
7. **The stage order.** Inspector and layout, then performance, CPU, memory, network, then logs, state, size and the rest, as the Full feature map proposes, or another order?
8. **Trace files.** The Trace Event Format's JSON, as proposed, or Perfetto's binary protobuf format, which is smaller and also carries Android's own tracks?
9. **App-facing names.** `Trace.span`, `Trace.mark` and `Log.info` as proposed, or none for apps until the panels that read them ship?

## Alternatives

| Option | Why not chosen |
|---|---|
| A WebSocket served by the app | No server in `vex:net`; reachable by web pages; the editor doesn't need it |
| Relaying through the CLI's stdin and the console | See Why this transport |
| A separate desktop application | An install of its own, and out of the editor where the code is |
| Drawing the highlight in the native layer with a new patch operation | A new op in every backend for a debug feature; ordinary views in the debug wrapper run on headless and need only one internal property |
| Collecting the tree continuously and pushing it on every frame | Costs work per frame whether anyone looks or not; notices plus requests on demand keep an unwatched app free |
