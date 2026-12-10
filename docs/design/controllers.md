# Controllers and the extensible op table

Status: approved (2026-12-10) by the head of development, with the review decisions at the end. PF5, foundation F5 of the plan.

Two limits block the next views. First, imperative APIs have no home: scrolling to a row, moving focus, selecting text, running an animation, moving a map camera or seeking a video all need an object that outlives `body`, belongs to one view, reaches one native view and is released when its owner goes. `ScrollPosition` and `MapController` each solved this on their own; focus is a binding with no traversal; text has no selection API; nothing has a dispose rule. Second, the patch ABI is one closed table, `packages/ui/runtime/ops.inc`, numbered by hand: two pull requests that each take "the next free number" collide (main holds properties 103 to 107 while #192 claims 103 to 108 and #214 adds more), every new view is a change across four backends, and a package can't add a property, event or command at all except through a platform view's string map.

This doc defines:

1. **Controllers**: one lifetime model (create, attach, detach, dispose) tied to view identity, with ownership in the declaring view, rules for multiple attachment, and hot reload behaviour.
2. **The controllers** built on it: scroll, text, focus, page, animation (lifetime only; F1 owns its API), map, video, paint.
3. **The extensible op table**: generated numbers for built-in entries, session-interned names for package entries, versioning and the ABI evolution rules.
4. **The paint layer's** registration, repaint, invalidation, controller and lifetime.

It builds on the [state core](state-core.md) (`State`, `AnyState`, adoption by field position), the [platform contract](platform-contract.md), [hot reload](hot-reload.md), [maps](maps.md) (`PlatformView`, #212) and [style system](style-system.md) (F4), whose properties land through the table here.

## Goals

- **A controller is as easy as `State`.** A field with a default, used in `body` and actions; no `init`, no explicit dispose call.
- **Nothing leaks.** Every native resource a controller holds is released when its owner unmounts, with debug builds stopping on use after that.
- **No numbers written by hand.** Two pull requests adding entries can't clash; a rebase never renumbers anything.
- **Packages extend the table without the SDK.** A package adds properties, events and commands under its own name, checked for version, at no per-frame cost.

## 1. Controller lifetime

### API

```swift
/// An object a view keeps across rebuilds to drive a native view imperatively.
///
/// Declared as a field of the view that owns it, with a default, as a
/// [State] is. The owner's element keeps it while mounted and disposes it
/// when unmounted; views it is passed to only use it.
pub interface Controller: AnyState {
    /// Whether the owner has been unmounted and the controller released.
    get isDisposed -> bool
}

/// The part of a controller that tracks its owner, the native views it is
/// attached to and the commands waiting for one; each controller holds one.
pub struct ControllerLink {
    /// The most native views this controller drives at once; 0 for any number.
    pub let maxAttached: int = 1
    /// Where the controller was created, which messages name.
    internal origin: SourceLocation = #callerLocation

    /// The native views the controller is attached to now.
    pub get attached -> [NativeView]
    /// Sends [command] with [value] to each attached view, or queues it for
    /// the next attachment when [queue] says so.
    pub fn send(command: CommandName, value: PlatformValue = .none, queue: QueuePolicy = .latest)
}

/// What a command does while no view is attached.
pub enum QueuePolicy {
    /// Kept, replacing an earlier one of the same name; sent on attach.
    latest
    /// Kept in order; sent on attach.
    all
    /// Dropped, with a debug warning.
    drop
}

/// What a controller is told about its lifetime; each method has an empty
/// default.
pub interface ControllerEvents {
    /// Called after [view] is created and before the first frame shows it.
    fn attached(view: NativeView)
    /// Called before [view] is destroyed or given another controller.
    fn detached(view: NativeView)
    /// Called once, when the owner is unmounted, after its tasks are cancelled.
    fn disposed()
}
```

### Rules

| Moment | What happens |
|---|---|
| **Create** | The field's default makes a handle. When the owning element mounts, before its first `body`, it claims every `Controller` field: the controller's storage is made and records the owner. A later rebuild's new handle adopts the storage by field position, exactly as `State` does, so the controller is the same object for the element's whole life. |
| **Attach** | A primitive given the controller (`ScrollView(controller: scroll)`, `TextField(text: query)`) attaches it when its native view is created, in the same frame. Queued commands go out in that frame's buffer after the create and properties. `attached` runs. |
| **Detach** | When the primitive is unmounted, its view is replaced, or it is given another controller. `detached` runs; queued commands wait for the next attach by their policy. |
| **Dispose** | When the owner unmounts: after its tasks are cancelled (their `defer` blocks still see the controller), before its storage is released. Attached views are detached first, then `disposed` runs, which releases native resources (a player, a ticker). |
| **Use after dispose** | Debug builds stop with the controller's type, its origin and the owner's path. Release builds ignore the call. |

- **Ownership is the declaring view's.** Because the owner claims at mount, before any child, a controller passed down (`Child(scroll: scroll)`) is already owned, and the child's field adopts the owner's storage without taking it over: children borrow. This differs from `State`, where passing the state itself is an error and a `Binding` is required, because a controller has no value to split from its storage.
- **Keyed identity.** The owner is an element, so a view moved with a stable `.id` keeps its controllers; a view whose identity changes (another type, another key) gets new ones and the old ones are disposed.
- **A controller made in `body`** (not a field) is a new one on each run, attaches, and is disposed when the primitive using it unmounts; debug builds warn once per call site, as an `EnvironmentKey` made in `body` does.

### Multiple attachment

Each controller states how many views it may drive at once (`maxAttached`):

| Controller | Attachments | Why |
|---|---|---|
| `ScrollController`, `PageController`, `TextController`, `MapController`, `VideoController` | 1 | one offset, one text, one camera, one playback |
| `FocusController<T>` | one per value of `T` | each field registers the value it stands for; two fields for one value is the error |
| `AnimationController` (F1) | any | it drives values that views read, not a native view |
| `PaintController` | any | invalidates every canvas it is given |

A second attachment beyond the limit stops debug builds with both views' paths: "`ScrollController` (Chat.vx:12) is attached to the List at Chat/Column/List and the ScrollView at Chat/Column/ScrollView; it drives one view. Give each its own." Release builds detach the earlier view and keep the newer, so the app goes on with a defined result.

### Hot reload

Native handles mean nothing to a new build, but what the user sees should survive a reload. Each built-in controller has a plain snapshot, carried by the element's path and the field's position like a `State` ([hot reload](hot-reload.md), State transplant):

| Controller | Snapshot | Restored |
|---|---|---|
| `ScrollController` | offset, or the key of the top row in a list | scrolled there on attach, not animated |
| `TextController` | text, selection | set before the first frame |
| `FocusController<T>` | the focused value | focused after the first frame |
| `PageController` | page | shown on attach |
| `AnimationController` | value, status | per F1; a running animation restarts from its value |
| `MapController` | camera | camera property |
| `VideoController` | source, position, playing | reloaded, sought, resumed |

A controller whose type changed shape resets, and is reported as a state is. Package controllers opt in by implementing the `Carriable` snapshot of the state core; others reset. This closes the hot reload doc's "native-only state (scroll offset, focus, selection): lost in the first version" row for controllers.

## 2. The controllers

### Scroll

`ScrollPosition` is renamed `ScrollController`, becomes a `Controller` and gains the missing members. One method takes every kind of target, since Vex has no overloading by argument label before 1.0: one verb with an enum of targets is the pattern wherever a design needs the same verb for different targets.

```swift
pub struct ScrollController: Controller {
    pub get offset -> layout.Point                          // as today
    /// Scrolls to [target], placed by [anchor], moving with [animation], or
    /// at once when it is nil.
    pub fn scrollTo(target: ScrollTarget, anchor: layout.Alignment = .top,
                    animation: Animation? = .platform)
    pub fn scrollBy(delta: layout.Point, animation: Animation? = .platform)
    /// Whether the user or an animation is moving the content; a read.
    pub get isScrolling -> bool
    /// Whether the content rests against [edge]; a read that rebuilds only
    /// when the answer changes.
    pub fn isAtEdge(edge: layout.Edge) -> bool
    pub get contentSize -> layout.Size
    pub get viewportSize -> layout.Size
}

/// Where [ScrollController.scrollTo] scrolls.
pub enum ScrollTarget {
    /// The view keyed [key] by [View.id] or a [ForEach], shown yet or not in a list.
    id(key: AnyHashable)
    /// The content's top leading corner [offset] points from where it rests.
    offset(offset: layout.Point)
    /// An edge of the content; a list has only a top and a bottom.
    edge(edge: layout.Edge)
}

/// The previous name of [ScrollController], kept for one release.
@deprecated("use ScrollController")
pub typedef ScrollPosition = ScrollController
```

```swift
// A scroll controller.
struct Chat: View {
    messages: [Message]
    scroll = ScrollController()

    fn body() -> View => Stack(alignment: .bottomTrailing) {
        List(controller: scroll) {
            ForEach(messages, id: fn(m) => m.id) { m in Bubble(m) }
        }
        Button("Latest", icon: .chevronDown) { scroll.scrollTo(.edge(.bottom)) }
            .iconOnly()
            .hidden(scroll.isAtEdge(.bottom))
    }
    .onChange(of: messages.len) { _, _ in
        if scroll.isAtEdge(.bottom) { scroll.scrollTo(.edge(.bottom)) }
    }
}
```

- `controller.scrollTo(.id("row-3"))`, `scrollTo(.offset(Point(x: 0, y: 240)), animation: nil)`, `scrollTo(.edge(.bottom))`. The offset is a point because a scroll view may scroll on both axes; a list reads only `y`.
- `Animation` is F1's type; until F1 lands, `.platform` (the platform's own scroll animation) and nil are the only values.
- **Deprecated for one release:** `ScrollPosition` (the alias above), the `position:` parameter of `ScrollView` and `List` (kept beside `controller:`), and `scrollToEdge(edge:animated:)`, which becomes `scrollTo(.edge(...))`. Each warns with the replacement. `scrollTo(id:anchor:animated:)` can't stay beside the new `scrollTo` under the same name, so it changes in place: `scroll.scrollTo(id: k)` becomes `scroll.scrollTo(.id(k))`, a compile error that names the fix.
- `isAtEdge` is computed natively from the scroll events the view already sends when the offset is watched, so it costs nothing while nobody reads it.

### Focus

```swift
/// Which field of a group has the focus, with traversal between them.
///
/// A [Binding] of the focused value, so [View.focused] takes it as it
/// takes a state.
pub struct FocusController<T: Hashable>: Controller, Binding<T?> {
    pub get value -> T?
    pub set value(v: T?)
    /// Focuses the field for [target].
    pub fn move(to target: T)
    /// Takes the focus from every field and hides the keyboard.
    pub fn clear()
    /// Focuses the next field in reading order, or none after the last.
    pub fn next()
    pub fn previous()
    /// Whether a field follows the focused one, for a toolbar's next button.
    pub get hasNext -> bool
}

pub extension View {
    /// Returns this view left out of [FocusController.next] and [previous].
    fn focusSkipped(on: bool = true) -> View
}
```

```swift
// A focus controller.
enum Field: Hashable { name, email, password }

struct SignUp: View {
    name = State("")
    email = State("")
    password = State("")
    focus = FocusController<Field>()

    fn body() -> View => Form {
        TextField("Name", text: name).focused(focus, equals: .name)
            .submitLabel(.next).onSubmit { focus.next() }
        TextField("Email", text: email).focused(focus, equals: .email)
            .submitLabel(.next).onSubmit { focus.next() }
        TextField.secure("Password", text: password).focused(focus, equals: .password)
            .submitLabel(.done).onSubmit { focus.clear(); submit() }
    }
    .onAppear { focus.move(to: .name) }
}
```

- **Reading order** is the order the fields' elements appear in the tree, leading to trailing and top to bottom after layout direction, which the core knows without asking the platform. `focusSkipped` removes a field; a group's own order (U-516's follow-up) is a later modifier if a Must app needs it.
- **Existing code is unchanged**: `.focused(state, equals:)` with a `State<T?>` keeps working; the controller adds traversal and `clear`.

### Text

```swift
/// The text of a field with its selection and composition.
///
/// A [Binding] of the text, so a field takes it as its `text`.
pub struct TextController: Controller, Binding<string> {
    pub let initial: string = ""
    pub get value -> string
    pub set value(v: string)
    /// The selected range in grapheme clusters, or nil with no focus; setting
    /// it moves the caret or selection.
    pub get selection -> Range<int>?
    pub set selection(r: Range<int>?)
    /// The range the keyboard is composing (marked text), read only.
    pub get composing -> Range<int>?
    pub fn selectAll()
    /// Replaces the selection with [text], leaving the caret after it.
    pub fn insert(text: string)
    pub fn clear()
}
```

```swift
query = TextController()
TextField("Search", text: query).onSubmit { search(query.value) }
Button("Paste and go") { query.insert(clipboard.text()); search(query.value) }
```

Selection uses the `selectionChange` event that exists and a new `selection` property; composition stays read-only, and writes during composition wait for it to end, as the marked-text guard does today.

### Page, animation, map, video

- **`PageController`**: `page` (a read), `show(page:animation:)`, `next()`, `previous()`, with the paging scroll view of M3. One attachment.
- **`AnimationController`**: F1 decides its API and clock. This doc fixes its lifetime: owned by the declaring view, its ticker stopped while the app is in the background and while no reader is mounted, released on dispose.
- **`MapController`** ([maps](maps.md)) keeps its API and moves onto `ControllerLink`; its camera commands become named commands of the `google_maps` table (section 3).
- **`VideoController`** (a `video` package, after 1.0 scope is set): load, play, pause, seek, rate, volume, looping, and a read of position and status; a platform view with named commands and events, the first package controller written entirely on this doc's API.

## 3. The extensible op table

### Today

`ops.inc` holds ops, value kinds, native kinds, properties, events, commands, cases and colours, each with a hand-written number. The C header expands it with X-macros; `tools/opsgen.sh` writes `ops.vx` and `Ops.kt`. Numbers are never reused, adding is a minor bump, changing a major bump. Packages have the platform view: a factory name and a string-keyed map of properties, interned per view (#212).

### Built-in entries: numbers from position

- **The number column goes.** An entry's number is its position within its section, counted by the X-macro expansion itself (`enum { VXUI_PROP_BASE, VXUI_PROPS(...) }` gives each name the next value) and by `opsgen.sh` for Vex and Kotlin. Nobody writes a number again. The cases of an enum property count from 0 under a `VXUI_CASES(property)` line, which starts a new C enum so each property's cases restart.
- **Append-only.** New entries go at the end of their section. A removed entry stays as `VXUI_RETIRED_PROP(name)`, which keeps its position and is rejected on decode, until the next major version.
- **A check enforces it.** `tools/opscheck.sh`, run by `tools/check.sh`, compares the sections with the table at the newest `abi-<major>.<minor>` tag (the merge base with main when there is none): every released entry at the same position with the same value kind, kinds, layout flag and default, or the major version bumped. Unreleased entries may move freely, which is what lets two pull requests merge: when both append, git reports a one-line textual conflict, both lines are kept, and the generator numbers them.
- **No literals.** Backends and tests refer to entries by generated name (`VXUI_PROP_cornerRadii`, `Ops.PROP_CORNER_RADII`, `render.Prop.cornerRadii`); `opscheck.sh` rejects a numeric literal passed where a property, event or command is expected in the platform sources.
- **A table hash.** The generator writes a 64-bit hash of every entry (names, order, value kinds, kinds, layout, defaults). The core and each backend exchange it in `vxui_attach`; a mismatch stops the program with both SDK versions in every build. Within one SDK this replaces trusting the minor number, and it catches the stale Android `.aar` the platform contract worries about.

This keeps every property of today's design (compile-time constants, switch dispatch, no handshake for built-ins) and removes the hand numbering that caused the clashes.

### Package entries: names interned per session

```swift
// package haptics, lib/haptics.vx: a package adding a prop to built-in controls.
import "ui"

/// The haptic a control plays when pressed.
pub enum PressHaptic { none, light, medium, heavy, selection }

let pressHaptic = ui.PackageProp<PressHaptic>("haptics.press", value: .enumValue,
                                              kinds: [.button, .toggle, .listCell])

pub extension ui.View {
    /// Returns this view's controls playing [haptic] when pressed.
    fn pressHaptic(haptic: PressHaptic) -> ui.View => pressHaptic.set(on: self, haptic)
}
```

```objc
// package haptics, ios/Haptics.m
VXUIRegisterProp(@"haptics.press", VXUIValueEnum, 1 /* table major */, ^(UIView *view, VXUIValue value) {
    VXUIHapticsAttach(view, (NSInteger)value.integer);
});
```

```kotlin
// package haptics, android/Haptics.kt
PropRegistry.register("haptics.press", ValueKind.ENUM, major = 1) { view, value ->
    Haptics.attach(view, value.int)
}
```

- **Names are namespaced** `<package>.<name>`, the package's name from its `package.toml`, unique in the package index; `ui.` is reserved for the SDK. A name collision is impossible across packages and textual within one.
- **Numbers are per session.** The first time a session uses a package entry, the core sends the existing `intern` record with the name, the value kind and the package table's major version, and a number from the upper half of the space: properties and events 0x8000 to 0xFFFF, commands 0x80000000 and up. Built-ins stay below. The backend looks the name up once in its registry and keeps the handler in a slot array indexed by the number, so a later `set` with that number costs an array index, as a switch would.
- **What a package can add:** properties on built-in kinds (a handler per name, given the native view), properties, items, events and commands of its own platform views (#212's names move from per-view to per-session interning; item keys stay per view), and commands sent by its controllers through `ControllerLink.send`. It can't add ops or value kinds: those are the decoder's grammar, and `list` and `record` (#212) carry any structured value.
- **An allow list of kinds.** A package property on built-in views names the kinds it applies to (`kinds: [.button, .toggle, .listCell]` above), and the list travels in the `intern` record. Setting it on any other kind stops debug builds with the property, the kind and the view's path ("`haptics.press` is declared for button, toggle, listCell; it was set on a label at Feed/Row/Text"), and release builds don't send it. The native handler is only ever called for the kinds declared. Properties of a package's own platform views need no list.
- **Missing native side.** A name no handler registered for: debug builds stop with "`haptics.press` has no native handler; is the haptics package's native code linked?"; release builds ignore the property and log once.
- **Events** from a package's handler are sent with the interned number and read in Vex through the `PackageEvent` handle the package declared, as platform view events are today.

### Versioning and ABI evolution rules

| Change | Built-in table | Package table |
|---|---|---|
| Add an entry or enum case at the end | minor | minor |
| Add a value kind or op | minor (core only) | not allowed |
| Retire an entry | keep its slot as retired; drop at the next major | minor; the name is never reused |
| Change an entry's value kind, kinds, layout flag, default or meaning | major | major |
| Change a struct in `vxui.h` or a record layout | major | n/a |
| Reorder or insert before released entries | major (and `opscheck.sh` fails without it) | n/a (names, not positions) |

- The core and backends ship together in one SDK and must match by table hash; `major.minor` remains the published statement of compatibility and the `since` of each entry.
- A package's Vex side and native side come from one package version; the major in the `intern` record must equal the handler's, or debug builds stop and release builds ignore the entry. Minor differences are allowed: an older native side ignores names it lacks, as above.
- Names are never reused with another meaning, in either table, even across a major version.

## 4. The paint layer

A view whose content Vex code draws: the foundation the showcase plan needs with F1, F2 and F4. This section fixes how it is registered, repainted, invalidated, controlled and released; the drawing API, its native mapping and its full parity are in [painting](painting.md) (PF6).

```swift
/// Draws content into a canvas the size of its view.
pub interface Painter: Equatable {
    /// Records the drawing into [c], which knows the canvas's size.
    fn paint(c: PaintContext)
}

/// A view whose content [draw] records, repainted when what it read changes;
/// [Canvas.painter] draws with a [Painter] instead (painting design, section 3.1).
pub struct Canvas: Primitive {
    pub draw: fn(PaintContext)
    pub controller: PaintController? = nil
}

/// Repaints the canvases it is given without rebuilding their views.
pub struct PaintController: Controller {
    /// Repaints every attached canvas in the next frame.
    pub fn invalidate()
}
```

```swift
struct Ring: Painter {
    progress: float
    color: Color
    fn paint(c: PaintContext) {
        let r = min(c.size.width, c.size.height) / 2 - 6
        let box = Rect(x: c.size.width / 2 - r, y: c.size.height / 2 - r, width: 2 * r, height: 2 * r)
        c.stroke(figure: .arc(box, start: -90, sweep: 360 * progress), stroke: Stroke(width: 12, cap: .round), paint: Paint(color: color))
    }
}

Canvas.painter(Ring(progress: done.value, color: .accent)).frame(width: 96, height: 96)
```

- **Registration.** `canvas` is a built-in kind in the generated table, with one property, `displayList` (a new value kind: a byte stream of draw commands with its own version byte). Packages that draw natively (a chart engine, a signature pad) register a platform view factory instead; packages that only add commands register named properties on `canvas` through the package table.
- **Recording.** `paint` writes commands (paths, rectangles, rounded rectangles, ovals, arcs, lines, text runs, images by interned id, gradients, clips, transforms, save and restore) into a recording buffer the core reuses, double-buffered per canvas. A recording equal byte for byte to the last sent isn't sent.
- **Repaint and invalidation.** A canvas repaints when: its painter is not equal to the last (a rebuild with a new value); a reactive value read inside `paint` changes (`paint` runs as a reader of its own, like a leaf update, with no `body` above); its size changes; or its `PaintController` is invalidated (F1's animations call this each frame, which repaints without layout or `body`). Nothing else repaints it.
- **Native backing.** iOS: `VXUICanvasView`, whose layer replays the list with Core Graphics in `drawInContext:`; a list of only filled and stroked paths is mapped to `CAShapeLayer` sublayers instead, so the GPU draws it and resizing doesn't raster. Android: a custom `View` replaying the list on the platform's `android.graphics.Canvas` in `onDraw`, hardware-accelerated, so the platform keeps it as a display list (`RenderNode`) and redraws without the core until `invalidate()`. No AndroidX on either.
- **Lifetime.** The list lives in the native view and is freed with it. Images it references are interned per session and reference counted by the lists that use them. A `PaintController` attaches to any number of canvases and is disposed with its owner like every controller; a disposed controller's canvases keep their last list.
- **Composition with styles.** Decorations and stated values of F4 fold onto the canvas's native view (style system, section 7).
- **Performance budget** (120 Hz, reference phones): recording ≤ 0.3 ms for 500 commands; 0 allocations in a steady repaint; native replay ≤ 1 ms for 500 commands; 0 work on a frame where nothing invalidated; P5's 50 concurrent animations with 50 canvases at 0 frames over budget.

## Op and ABI impact

- `ops.inc`: the number column removed (generated from position), `VXUI_RETIRED_*` forms, the table hash in `vxui_attach`'s record. This is a **major** version, 3.0, because the attach struct gains the hash; it lands first, alone, as slice 0 on Dec 13, before F1's first slice (A1) and F4's, whose entries then append. Open pull requests (#192, #214) rebase onto it and drop their numbers.
- New: the `intern` record's payload grows a value kind and package major (part of 3.0); the `selection` property on text inputs; `displayList` value kind and the `canvas` kind; commands for scroll offset, `scrollBy`, page, focus traversal and text selection.
- Package registries: `VXUIRegisterProp`, `VXUIRegisterCommand` (iOS); `PropRegistry`, `CommandRegistry` (Android); the headless backend records package properties by name.

## Performance

| Case | Budget |
|---|---|
| A controller command (scroll, focus, select) | 1 record of ≤ 32 bytes; 0 allocations after the controller's first use |
| Attach and detach | no allocation beyond the controller's storage, made once at mount |
| Dispose of a screen with 20 controllers | ≤ 50 µs in the unmount |
| A package property set | one array index in the backend; the same encode cost as a built-in |
| Interning | once per name per session; ≤ 0.1 ms for 100 names in the first frame that uses them |
| Built-in dispatch | unchanged: compile-time constants and switches |
| Paint | as section 4 |

## Test plan

- **Headless.** Lifetime unit tests: claim at mount, adoption across rebuilds, borrowing by a child, dispose after task cancellation, use after dispose (debug stop, release no-op), double attachment (debug stop with both paths; release keeps the newer), queue policies. The headless backend prints attachments (`list (List) controller=ScrollController@Chat.vx:12`) and commands (`command scrollTo edge(bottom) animation=platform`). Focus traversal order in LTR and RTL. Text selection and insert with composition open (the IME helpers of #192). Hot reload transplant of each controller's snapshot through `vex test`'s reload harness.
- **Op table.** `opscheck.sh` tests: an inserted entry, a changed kind and a numeric literal each fail; two appended entries pass. Runtime C tests: interning, the slot table, an unknown name, a major mismatch. The `test.echo` factory of #212 gains a package property, a command and an event; a second test package registers the same local name under its own namespace with no clash.
- **Allocation tests** for commands and package property sets (0 after first use).
- **R acceptance** (`tools/e2e`, a fresh `vex new --app`, iOS simulator and the phone RZCY21QK7MA):
  1. `controller_scroll`: the Chat screen with 200 messages; tap Latest (idb/adb), screenshot shows the last message and the button hidden; add a message while at the bottom and check it follows.
  2. `controller_focus`: the sign-up form; type and press return twice (idb key, adb `input keyevent`), the accessibility tree shows focus on Email then Password; done hides the keyboard (keyboard frame reported 0).
  3. `controller_text`: select all, then insert; the field's accessibility value and selection read back.
  4. `package_prop`: a local package in the app's `packages/` adding `demo.badgeColor` to `container`; screenshot pixel check of the colour on both platforms, then a hot reload changing it.
  5. `paint_ring`: the ring above at 0.25, 0.5 and 1; pixel checks along the arc; an animated version driven by a `PaintController` held at P5's gate on the phone.

## Migration

- **`ScrollPosition`** becomes `ScrollController`, a `Controller`, with `scrollTo(target: ScrollTarget, ...)`. The old name, the `position:` parameter and `scrollToEdge` stay one release as deprecated forms that warn; `scrollTo(id:)` changes in place to `scrollTo(.id(...))`. The 12 uses in the repo move in slice 1.
- **`.focused(state, equals:)`** is unchanged; `FocusController` is optional.
- **`TextField(text:)`** takes a `TextController` as it takes any `Binding<string>`.
- **`MapController`** ([maps](maps.md)) moves onto `ControllerLink`; its commands become `google_maps.*` names. No API change.
- **#212 `PlatformView`**: property, event and command names interned per session instead of per view; collection keys stay per view. Factory APIs unchanged.
- **#192, #214 and F4's entries**: rebased onto slice 0, their numbers dropped; nothing to renumber by hand. Until slice 0 merges, an open pull request takes numbers after main's last and renumbers on rebase as today.
- **Docs**: `platform-contract.md`'s "Versioning and adding an operation" points here when approved; `hot-reload.md`'s native-state row is updated with slice 4.

## Parity

Every capability the leading cross-platform framework offers for controllers, extension of the native interface and custom painting, by what an app can do. **have**: built; **F5**: this doc (slice in brackets); **later**: a later task; **infeasible**: with the reason.

### Lifetimes

| Capability | Status | Notes |
|---|---|---|
| A retained object with init and dispose tied to a view | F5 (1) | `Controller`, claim and dispose |
| Listeners on a controller | F5 (1) | reads in `body` and `onChange(of:)`; no listener lists to leak |
| Owner checks (used after dispose, attached twice) | F5 (1) | debug stops with paths |
| Keeping state across a move with a key | have | `.id` keeps the element |
| Restoring state after the system ends the app | later U-609 | controller snapshots are the input |

### Scroll

| Capability | Status | Notes |
|---|---|---|
| Offset read, jump and animate to offset | F5 (1) | `offset`, `scrollTo(.offset(...))` |
| Scroll to an item by key | have | `scrollTo(.id(...))` |
| Scroll by a delta | F5 (1) | `scrollBy` |
| Initial offset; keeping the offset across rebuilds | F5 (1) | a first `scrollTo` queued before attach; the element keeps it |
| Has clients, positions, attach and detach callbacks | F5 (1) | `ControllerLink.attached`, `ControllerEvents` |
| Is scrolling, at an edge, content and viewport sizes | F5 (1) | reads |
| One controller on several scroll views | infeasible by design | one offset; a debug stop; a shared offset is two controllers synced by `onChange` |
| Scroll notifications bubbling to ancestors | later F2 | gesture events |

### Text

| Capability | Status | Notes |
|---|---|---|
| Text get and set | have | binding |
| Selection get and set, select all | F5 (3) | `selection`, `selectAll` |
| Composing range | F5 (3) | read only |
| Clear, insert | F5 (3) | |
| Styled spans built from the text (highlighting) | later U-555 | an attributed field |
| Undo history control | infeasible | the platform's undo manager; no shared API on Android before 34 |

### Focus

| Capability | Status | Notes |
|---|---|---|
| Request and release focus, has focus | have, F5 (3) | binding; `move`, `clear` |
| Next and previous in reading order | F5 (3) | `next`, `previous` |
| Skip a field in traversal, refuse focus | F5 (3) | `focusSkipped`, `.disabled` |
| Custom traversal order and groups | later U-516 | |
| Key events on a focused view | later F2 | hardware keys |
| Focus scopes that remember their last focus | later | |

### Page, tab, sheet and other controllers

| Capability | Status | Notes |
|---|---|---|
| Page: current page, jump, animate, next, previous, viewport fraction | F5 (5) | `PageController`; fraction with the paging view |
| Tab: index, animate to, length | later M3 tabs | a `selection` binding, no controller needed |
| Sheet extent controller | later M3 sheets | detents as a binding |
| Menu open and close | later | a binding |
| Animation | F1 | lifetime here |
| Map | have API, F5 (2) base | maps.md |
| Video player | later | the `video` package on this API |
| External control of a control's pressed or selected state | later F4 | a `ControlStates` binding if a Must app needs it |

### Native interface and packages

| Capability | Status | Notes |
|---|---|---|
| Native views from packages | have #212 | `PlatformView` |
| Method calls to native code (request and reply) | have | the language's FFI and package native code |
| Streams of events from native code | F5 (2) | package events |
| Typed messages generated from a schema | F5 (2) | the package table generates Vex, Objective-C and Kotlin names |
| Properties added to built-in views by packages | F5 (2) | named properties; the other framework has no equivalent, as its views are drawn by it |
| Generated plugin registration | have | maps.md's generated registrant |
| Versioned compatibility between a package's two halves | F5 (2) | major in the `intern` record |

### Painting

| Capability | Status | Notes |
|---|---|---|
| A view drawn by app code with a painter, foreground and background painters | F5 (6) | `Canvas`; behind and over a view with `.paintBehind` and `.paintOver` (PF6) |
| Repaint on a change, on a notifier, should-repaint check | F5 (6) | painter equality, reactive reads, `PaintController` |
| Marking a canvas complex or changing (caching hints) | F5 (6) | the platform caches display lists itself; no hint needed |
| Paths, shapes, arcs, text, images, gradients, clips, transforms | F5 (6) | the canvas commands above |
| Blend modes, colour and mask filters, blur | planned (PF6) | all 29 blend modes inside a canvas; a documented subset on views; see [painting](painting.md) |
| Vertices and sprite atlases | planned (PF6) | Metal on iOS, `drawVertices` on Android ([painting](painting.md), section 6) |
| Shaders written by the app | infeasible for 1.0 | no shared shading language on Core Graphics and the platform `Canvas` below API 33 |
| Hit testing in a painter | later F2 | |
| Semantics from a painter | PF3 | virtual elements with `.accessibilityElements` |
| Repaint boundaries | have by design | each `Canvas` is its own native view and layer |

## Slices

| Slice | For | Scope |
|---|---|---|
| 0 | Dec 13, first of all F slices | ABI 3.0: numbers from position, retired entries, `opscheck.sh` (append-only), the table hash in attach |
| 1 | M3 (Dec 18) | `Controller`, `ControllerLink`, claim, dispose in unmount, multiple-attachment checks; the `ScrollController` rename with its deprecated aliases, `ScrollTarget`, `scrollBy`, `isScrolling`, `isAtEdge`, sizes; R acceptance 1 |
| 2 | before google_maps slice 2 | package table: `PackageProp`, events, commands, registries on both platforms and headless; #212 names per session; `MapController` on `ControllerLink`; R acceptance 4 |
| 3 | M3 fields (with #192) | `FocusController`, `focusSkipped`, `TextController` with the `selection` property; R acceptance 2, 3 |
| 4 | M3e | controller snapshots across hot reload |
| 5 | with the paging view and F1 (M3b) | `PageController`; `AnimationController` lifetime |
| 6 | showcase, after F1, F2, F4 | the paint layer: `canvas`, `displayList`, `Painter`, `PaintController` (PF6's slices); R acceptance 5 |

**Order across the foundations.** Slice 0 (ABI 3.0) merges first, on Dec 13. F1's slice A1 and F4's slice 1 come after it and append their entries to the table; every later slice of F1, F2, F3, F4 and F5 appends the same way, so no two of them touch the same lines except at a section's end.

## Decisions

1. **Ownership by the declaring view, claimed at mount**, so passing a controller down needs no second type.
2. **Positions, not hand numbers, for built-ins**: compile-time constants stay; clashes go.
3. **Names interned per session for packages**: no global registry to coordinate, collision-free by package name, one array index per use.
4. **No package ops or value kinds**: the decoder stays one grammar every backend fuzz-tests.
5. **Display lists, not a per-frame Vex canvas**: a canvas's drawing crosses only when it changes, and the platform keeps it.

## Alternatives

| Option | Why not chosen |
|---|---|
| Number ranges reserved per pull request or per area | Still hand numbers; ranges run out and leave holes; doesn't help packages |
| A namespace in the high bits of every number (core 0, each package a number) | Package numbers would need a central registry; built-ins still clash within namespace 0 |
| Interning every name, built-ins included | A handshake and a table lookup for the hot path; built-ins gain nothing from it |
| Explicit `dispose()` called by the app | Leaks when forgotten; the element already knows when its owner goes |
| A retained `State` object with lifecycle methods per view | A second way to write a view; controllers cover the resources that need it |

## Language features used

- Interfaces with default methods (`ControllerEvents`), generic structs conforming to `Binding<T?>`, `#callerLocation`, field adoption by position (V-199).
- `@deprecated` and `typedef` for the one-release `ScrollPosition` alias; `@nonExhaustive` on `ScrollTarget` and `QueuePolicy`, so cases can be added later.
- One method with an enum of targets (`scrollTo(.id(...))`) where a verb takes different kinds of target, since the language has no overloading by argument label before 1.0.

## Decided in review (2026-12-10)

1. `ScrollPosition` is renamed `ScrollController`, with a deprecated alias for one release.
2. ABI 3.0 lands first, as slice 0 on Dec 13, before F1 A1 and F4; their entries append.
3. Package properties on built-in views declare an allow list of kinds; debug builds reject others.
4. Same verb, different target: one method with an enum (`ScrollTarget`).
