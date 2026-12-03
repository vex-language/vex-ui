# Render pipeline

Status: proposed (2026-12-03). U-105.

How a state change becomes a change on screen: views are rebuilt, matched against the element tree, compared, turned into patch operations and applied by a backend. Every backend (headless, iOS, Android) applies the same patch operations through one C ABI, which U-108 turns into the full platform contract. Choices still open are marked **Proposal** with their alternatives. Names follow the [API conventions](conventions.md); the hooks serve the [state model](state.md).

## Stages

```
 write to State ──► dirty queue ──► flush (once per frame, main thread)
                                     │
   view tree        body() of each dirty element, in tree order       Vex
   element tree     match by type, position and key; mount/update/unmount
   diff             props per primitive, keyed children                Vex
   patch buffer     create, structure and property records queued      C
   layout           dirty subtrees only, controls measured by          Vex
                    description, appends frame records (U-106)
                                     │  one call: vxui_commit
   backend          headless (Vex on the C decoder) · iOS (Objective-C)
                    · Android (Kotlin via JNI)
```

Vex owns everything that needs Vex values: views, elements, state, the diff and layout. C owns what crosses to the platform: the patch buffer and its encoder, the decoder shared by the headless and iOS backends, the event sink and the frame request. Native views never cross into Vex; Vex knows them only as integer ids.

### Where the diff runs

U-205 reads "C runtime: the virtual view tree and the diff". **Proposal:** the diff runs in Vex, and U-205 becomes "C runtime: patch buffer, decoder, event sink and frame request".

| | Diff in Vex (chosen) | Diff in C |
|---|---|---|
| Input | Views are Vex values already; the diff reads them in place | Each frame the rebuilt views are copied into C structs, every string included, or C reads Vex objects through generated accessors |
| Speed | Compiled to C and optimised by clang like the C version, specialised per primitive through the sealed `match` | The comparison itself is no faster; copying the rebuilt subtree across costs more than the diff it feeds |
| Memory | Elements are long-lived Vex objects, in the old generation after one collection; only rebuilt views are young garbage | A second tree in manual memory, with its own leaks and use-after-free, kept in step with the Vex one |
| Debugging | `.vx` lines in the debugger, `vex test` on the element tree, printing | Framework authors debug two languages for one feature |
| Hot reload (V-500) | Elements and state are Vex values the reload keeps; new primitives and properties arrive with the reloaded code | Fixed C would have to learn the property layouts of reloaded code |
| State hooks | Scopes, leaf patches and skip checks are plain Vex calls | A crossing per scope and per skip check |

A middle path, a C shadow of each native view's last properties to drop redundant sets, was rejected too: the element already holds the last view, which is that shadow.

## Elements

An element is a place in the tree. It holds the latest view for that place, the state that survives rebuilds, its children and, if it has one, the id of its native view.

```swift
struct Element {
    view: View
    let typeId: TypeId               // V-198
    let key: AnyHashable? = nil      // V-198
    parent: Element? = nil
    depth = 0
    host = 0                         // id of its top-level native view; 0 for none
    children: [Element] = []
    scope: Scope? = nil              // composed views only
    dirty = false
    mounted = true
    rebuilds = 0
}
```

Three kinds of view meet the tree:

| View | Element | Native view |
|---|---|---|
| Composed (any view that isn't a `Primitive`) | Owns a `Scope`; one child, from `body()` | None; its host is its child's |
| Native primitive (`Text`, `Button`, `TextField`, `Image`, `ScrollView`, `PlatformView`, ...) | Children from its fields | Exactly one, created with it |
| Layout primitive (`Column`, `Row`, `Stack`, `Spacer`, `Grid`) | Children from its fields | None, unless it needs a container (below) |
| Modifier wrapper (`Padding`, `Frame`, `Background`, ...) | One child, the wrapped view | None, unless promoted (below) |

`Group` and the `if` and `for` of builder blocks are flattened into the parent's child list before matching, so **every element owns zero or one top-level native view**. A layout primitive with no container passes its children's native views straight to its nearest native ancestor, and every frame is relative to that ancestor. Anchors follow from it: a child's native view goes before the first native view that follows it in tree order under the same native parent.

### Lifecycle

- **Mount.** A composed view runs `body()` inside its scope and mounts the result. A native primitive takes a new id, emits `create`, its properties (including those folded in from wrappers above it, see below) and its events, mounts its children into itself, then emits one `insert` into the nearest native ancestor. A layout primitive with no container mounts its children into that ancestor directly. A new subtree is built detached and attached once, so the platform lays it out once.
- **Update.** Same type and key as the old view at that place. A composed view is skipped if the skip check says so (see Hooks); otherwise its `State` fields are carried from the old view into the new one (V-199), the view is stored and `body()` runs again. A primitive's properties are compared and its children matched.
- **Unmount.** Post-order: scopes unsubscribe, effects get their disappear and tasks are cancelled (U-207), ids go to the free list. One `destroy` is emitted for each top-most native view in the subtree (one per child that has one, under a layout primitive with no container); the backend destroys their descendants.

### Identity

- Two views match when their dynamic types have the same `TypeId` (V-198) and their keys are equal. The spike's `str(view)` prefix is replaced by V-198; the type id must be stable across a hot reload (V-500), so it comes from the module-qualified name.
- Unkeyed children match by position among siblings. Keyed children (`ForEach`, `.id(value)`) match through a map from key to old element. `.id(value)` is a generic modifier and needs V-196.
- A match is reused and updated; a mismatch is replaced: unmount the old, mount the new in its place. There is no reparenting: identity is per parent, so a view that moves to another parent is a new view, and there is no detach operation.
- Duplicate keys stop the program in debug builds (U-219); in release builds the later duplicates are treated as new.

### Modifier wrappers

Wrappers fold into the native view they wrap instead of adding one. Each primitive says how it maps, in the renderer's exhaustive match:

```swift
enum Host {
    native(kind: NativeKind)         // creates a native view of this kind
    platform(factory: string)        // creates one through a registered factory
    paint(content: View)             // properties of the wrapped view's host
    layout                           // input to layout only; no native view of its own
}

fn hostOf(p: Primitive) -> Host => match p {
    Text() => .native(.label)
    Button() => .native(.button)
    v: PlatformView => .platform(v.kind)
    b: Background => .paint(b.content)
    Column(), Row(), Stack(), Spacer(), Grid(), Padding() => .layout
}
```

- A `layout` primitive (`Column`, `Row`, `Stack`, `Spacer`, `Grid`) or wrapper (padding, frame, offset, alignment) changes only what layout computes. It has no native view of its own and never emits a property.
- **Containers.** A plain `container` native view is created only when something needs one: a visual property (background, border, corner radius, clipping, shadow, opacity on a group), a tap or gesture handler on the container, an accessibility group, or a scroll view (which is its own `scroll` kind).
- A `paint` wrapper (background, border, corner radius, opacity, shadow, clipping, accessibility) sets properties on its host. If the content's host is replaced, the new host is created with the wrapper's properties again.
- **Promotion.** A paint wrapper gets a container view of its own when folding would paint the wrong area or lose a value: when the content has no native view (`Column { ... }.background(.red)` gets a container holding the column's children), when a layout wrapper lies between it and the host (`Text("a").padding(8).background(.red)` paints the padding too), or when a nearer wrapper already sets the same property (two backgrounds). Promotion is decided at mount from the chain of types down to the host. A composed view below the wrapper can change that chain without replacing the wrapper, when its body switches from a text to a column; so when a host below a folded wrapper is replaced or removed, the renderer checks the wrapper again and, if it can no longer fold, gives it a container and makes the native views under it again inside it (U-222). A promoted wrapper keeps its container when the content could fold again, so promotion changes at most once and only towards a container. Native views made again this way lose their native state (text being edited, focus, scroll position) when they were placed in an earlier frame, as when a deeper descendant changes type; in the common case they were created in the same frame and nothing is lost.
- Inherited styling (font, foreground colour, layout direction) is not a wrapper: it is an `Environment` value ([environment](environment.md)) that each leaf reads and sends as its own properties. The modifiers that set it have no native view or layout, so a paint modifier folds through them.

### Platform views

**Proposal:** third-party native views (maps, camera previews, web views, U-1101) use one open primitive that names a factory registered with every backend:

```swift
pub struct PlatformView: Primitive {
    pub kind: string                          // "maps.view", registered natively
    pub props: [string: PlatformValue] = [:]  // compared entry by entry
    pub events: [string: fn(PlatformEvent)] = [:]
    fn body() -> View => self
}
```

A package wraps it in a composed view (`MapView(region: r)` returns a `PlatformView`), and registers the factory's operations for `"maps.view"` in its native sources (U-1102): `create`, `set` (a property), `event` and `destroy`, plus `measure`, as the [platform contract](platform-contract.md) defines them. `PlatformValue` is an enum of the ABI's value kinds (`int`, `float`, `bool`, `string`, `color`, `bytes`), so the diff and the encoding stay generic. Property names are interned to ids on first use, so a frame sends integers, not strings.

Alternatives: letting other modules implement `Primitive` (gives up the exhaustive match, and with it the compiler's check that every backend handles every primitive); an interface with native callbacks per package (every package would hand-write diffing and encoding).

## The diff

### Properties

Each primitive has a diff arm that compares fields one by one and emits a `set` for each one that changed; a first mount compares against nothing. Closures are never compared and never sent: an event record only says whether a handler exists, and the handler is looked up from the element's current view when the event arrives (see Events). A new closure in every rebuild therefore costs nothing.

```swift
fn diffLeaf(id: int, old: Primitive?, new: Primitive, out: PatchBuffer) {
    match new {
        t: Text => {
            if let old, let o = old as? Text, o.content == t.content { return }
            vxui_set_string(out, id, .text, t.content)
        }
        b: Button => {
            var o: Button? = nil
            if let old { o = old as? Button }
            if o?.title != b.title { vxui_set_string(out, id, .title, b.title) }
            let had = o?.action != nil
            let has = b.action != nil
            if o == nil || had != has { vxui_set_event(out, id, .tap, has) }
        }
        _ => {}
    }
}
```

The arms are written by hand: derived `Equatable` is refused for structs with closure fields ("field 'action' is fn(), which has no ==, so B can't be Equatable"), and a per-field diff is what the patch needs anyway. Each arm costs one comparison per field, strings compared by length first. `PlatformView` compares its property maps entry by entry. A property whose value is unchanged is never sent, so backends need no deduplication of their own.

### Children

- **Unkeyed:** each child matches the old child of the same type at the same position among the unkeyed siblings of that type, so a conditional sibling of another type appearing or disappearing doesn't shift the others. Extra old children are unmounted, extra new ones mounted. O(n).
- **Keyed:** first the common prefix and suffix are matched by key without a map, which covers append, remove one, and edit one in O(n) key comparisons with no allocation. The middle goes through a scratch map from key to old position, kept by the renderer and cleared after use. Old children whose keys are gone are unmounted. For the rest, `oldIndex[i]` is the old position of the child now at `i`, or -1 for a new one, and the children on a longest increasing subsequence of `oldIndex` stay; every other one is moved. That is the fewest moves possible: n minus the length of the subsequence. O(n log n).

```swift
fn stayers(oldIndex: [int]) -> [bool] {
    var tails: [int] = []
    var prev: [int] = []
    for i in 0..oldIndex.len {
        prev.push(-1)
        let v = oldIndex[i]
        if v < 0 { continue }
        var lo = 0
        var hi = tails.len
        while lo < hi {
            let mid = (lo + hi) / 2
            if oldIndex[tails[mid]] < v { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0 { prev[i] = tails[lo - 1] }
        if lo == tails.len { tails.push(i) } else { tails[lo] = i }
    }
    var keep: [bool] = []
    for _ in 0..oldIndex.len { keep.push(false) }
    var at = if tails.len > 0 { tails[tails.len - 1] } else { -1 }
    while at >= 0 {
        keep[at] = true
        at = prev[at]
    }
    return keep
}
```

Moves and inserts are emitted from the last child to the first, each placed before the next sibling's host, which is already final. Placing by anchor rather than by index matters: a forward pass that moves each child to its final index gave the wrong order in 2,413 of 20,000 random reorders in the spike, while the backward anchored pass gave none.

## Patch operations

### The set

| Op | `id` | `arg` | Payload |
|---|---|---|---|
| `create` | new id | native kind (`container`, `label`, `button`, `image`, `textField`, `scroll`, `platform`, ...) | for `platform`: the factory name |
| `destroy` | id | 0 | none; destroys the view and its descendants and frees their ids |
| `insert` | child | parent id (0 is the host's root view) | anchor id to insert before; 0 appends |
| `move` | child | parent id | anchor id, as for `insert` |
| `set` | id | property id | one value |
| `frame` | id | 0 | x, y, width, height as `float64`, relative to the nearest native ancestor |
| `event` | id | event kind | on or off, in `flags` |
| `command` | id | command id | one value; one-off actions such as focus or scroll to (U-516, U-518) |

Lists with recycled cells (U-521) add their own operations (item count, batched item updates) in a minor version, mounting each row's elements into the cell the backend hands out.

### Encoding

**Proposal:** one flat buffer per frame, in C memory, of 8-byte-aligned records, each a 16-byte header and a payload:

```c
typedef struct {
    uint16_t op;      // vxui_op
    uint8_t  value;   // vxui_value: kind of payload
    uint8_t  flags;
    uint32_t size;    // whole record in bytes, a multiple of 8
    uint32_t id;
    uint32_t arg;
} vxui_record;
```

| Value kind | Payload |
|---|---|
| `int`, `float`, `bool` | 8 bytes: `int64`, `float64`, or `int64` 0 or 1 |
| `string` | `uint32` byte count, UTF-8 bytes, a NUL |
| `color` | `float32` red, green, blue, alpha in extended sRGB, then a `uint32` semantic colour id; 0 means fixed, any other id is resolved by the platform so light and dark switch with no rebuild |
| `bytes` | `uint32` count and the bytes (image data) |
| `enum` | `uint32` case (alignment, keyboard type, ...) |

- **Ids** are `uint32`: 24 bits of index into a dense table and 8 bits of generation, bumped each time an index is reused, so an event that arrives late for a destroyed view can't reach the view that took its index. The C runtime allocates them (`runtime/ids.c`), because the generation checks live on the C side; the Vex core decides when, through externs (`vxui_id_alloc` on mount, `vxui_id_free` on unmount, `vxui_ids_commit` after each commit). Backends treat them as opaque keys. Freed indexes are reused, lowest first, only after the frame that destroyed them is committed.
- **Writing.** Vex calls one small C function per record (`vxui_set_string(buf, id, .text, s)`): a direct call with no bridge, where the string is read in place and copied into the buffer once. Writing bytes into a Vex `Bytes` and handing it over would save that call but needs float stores into bytes, and puts a per-frame buffer in the collected heap.
- **Committing.** `vxui_commit(buf)` hands the whole buffer to the backend in one call, at the end of the flush. The headless and iOS backends decode it in place with the shared C decoder. Android receives it in one JNI call as a direct `ByteBuffer` (little-endian on every target) and decodes it in Kotlin, so a frame costs one JNI crossing, not one per operation. The buffer is reset, not freed, so steady frames allocate nothing.
- **One table.** Ops, value kinds, native kinds, property ids (with their value kind, the native kinds that take them and whether they affect layout), event kinds and semantic colours live in one file, `runtime/ops.def`, from which a tool writes the C header, the Vex `extern enum`s and the Kotlin constants. Nothing is numbered by hand in three places.
- **Versioning.** The ABI version is `major << 16 | minor`, written in the buffer header and reported by the backend at start-up. Adding an op, property, kind or value kind is a minor bump; changing a record's layout or a meaning is a major one. The core and the backends ship in one SDK, so the check is a safety net: a different major, or a backend minor below the core's, stops the app at start-up with both versions in the message. A record a backend doesn't know is skipped by its `size` in release builds and stops the program in debug builds. U-108 adds the conformance suite: recorded patch streams replayed against all three backends.

Alternatives: one C call per operation straight into UIKit or JNI (no batching, and on Android a JNI crossing per property); a text or JSON protocol (parsing and allocation in every frame); a schema library such as FlatBuffers (a dependency and generated code for records this simple).

A scratch spike for this design encoded and decoded this format through `extern fn`, `extern enum Prop: uint16` and an `extern struct` colour passed by value, with a headless decoder in C; a mount wrote 11 records and a label update one.

## Events

```
 native callback (target-action, listener)
   → backend: a vxui_event record (+ text)
   → C: vxui_send_event → the event sink, a Vex closure registered once at start-up
   → Vex: element = table[index], generation checked
   → handler from element's current view, run inside a batch
   → writes mark scopes dirty → one frame request
```

- The sink is a plain `fn` callback taking the `vxui_event` record defined in the [platform contract](platform-contract.md) (id, kind, phase, location, translation, velocity, value, selection, serial, time) and the text when the event carries one. Main-thread callbacks are the rule (U-107), which plain callbacks require. C keeps the sink for the app's lifetime, so no closure per handler crosses to C and nothing needs `vex_release` per view. Registering a sink or handler again passes the context it replaces to `vex_release`.
- The handler always comes from the element's latest view, so a handler that captures new values works without a patch.
- Writes in the handler are batched: they mark scopes dirty and request one frame. The flush doesn't run inside the handler, so ten writes cost one flush.
- Events raised by applying a patch (Android's `TextWatcher` firing for a programmatic `setText`) are suppressed by the backend while it applies a buffer.
- Text input: the element of a text field keeps the text the native field currently shows, updated from each text event before the handler runs, and the diff compares the new view's text with that, not with the previous view's ([event model](events.md)). The binding write rebuilds with the text the field already shows, so nothing is sent back and the cursor isn't disturbed. A handler that changes the text (upper-casing it) produces one `set`, and the backend keeps the selection where it can.
- An event for an id whose element is gone, or whose generation differs, is dropped.

## Frame scheduling

- A write that dirties a scope requests a frame; requests are idempotent until the frame runs.
- **iOS:** the flush runs in a main run loop observer at `beforeWaiting`, ordered before Core Animation's commit, so a change made by an event appears in the same display refresh. **Android:** the flush runs in a `Choreographer` frame callback, before the traversal of that vsync. **Headless:** the view tester's `pump()` runs it (U-217). The hosts call `vex_poll` each run loop turn (U-301, U-401), so async tasks run there too, and their writes request frames the same way.
- **Flush order:**
  1. Take the dirty queue and sort it by depth: parents before children. An element rebuilt by an ancestor in this flush is no longer dirty and is skipped; an unmounted one is dropped.
  2. Rebuild and diff each one, queueing `create`, structure and property records in the buffer. Nothing is applied yet.
  3. Apply the queued leaf patches (see Hooks).
  4. Layout runs on the layout-dirty subtrees and appends `frame` records (U-106). Text and native controls are measured by description (the kind and its size-affecting properties) through the backend's `measure_text` and `measure_control`, never on live views, so a control created in this frame can be measured before it exists. An element is layout-dirty when a property that affects layout changes (the table marks which), or when a child is inserted, moved or destroyed.
  5. Commit the buffer: one `vxui_commit` applies the frame's structure, properties and frames together.
  6. Run effects that wait for the commit, such as appear (U-207). Their writes request the next frame.
- Writing state during `body` or layout stops the program in debug builds (U-219); in release builds the write lands in the next frame.

## Hooks for the state package

U-701 builds on three hooks, public and documented for package authors.

```swift
/// Records the reactive sources read while it is current, and calls
/// [onChange] once when any of them changes.
pub struct Scope {
    pub let onChange: fn()
    stale = false

    pub fn invalidate() {
        if !stale {
            stale = true
            onChange()
        }
    }
}

/// Runs [build] with [scope] as the current tracking scope.
pub fn tracking<T>(scope: Scope, build: fn() -> T) -> T

/// Queues [view] to replace the leaf [element] shows; at the next flush only
/// its changed properties are patched. False when the element is not a leaf
/// of the same type, so the caller rebuilds instead.
pub fn patchLeaf(element: Element, view: Primitive) -> bool

/// A view that can tell the renderer its body would be unchanged.
pub interface Skippable: View {
    fn unchanged(from: View) -> bool
}
```

- **Tracking scopes.** Every composed element owns a `Scope` whose `onChange` marks it dirty, and its `body()` runs inside `tracking`. `Watch { }` needs nothing more: it is a composed view, so its block is an element with its own scope.
- **Leaf patch.** `Live { }` is a composed view whose scope's `onChange` runs its block under `tracking` and calls `patchLeaf` with the result, instead of marking itself dirty. Leaf patches are queued and applied at step 3 of the flush, so several writes still give one patch: `diffLeaf` against the element's current view, then layout-dirty only if a layout property changed. No `body`, no child matching. If the block returns a different type or a container, `patchLeaf` returns false and `Live` falls back to a rebuild.
- **Skip check.** Before updating a composed element, the renderer asks `(view as? Skippable)?.unchanged(from: old)`. Core never implements it. `Pure` in `package:ui/state` should implement it for every view by comparing fields, which needs the two new gaps below.

## Memory

- **Native views** belong to the backend's id table: an `NSMutableArray` of `UIView` on iOS, a plain array of `View?` indexed by the id's index in Kotlin on Android, and a Vex list of nodes in the headless backend. `destroy` removes the view from its parent and drops the table's reference, so UIKit and Android free it at once. Release functions and collection play no part, and no JNI global references are held per view.
- **Ids** are owned by the element tree, the only place that frees them. Vex never holds a native pointer, so a collection can't free a view that's still on screen, and a view never outlives its element by more than one frame.
- **Closures** stay in Vex. Native code holds one: the event sink. `PlatformView` factories are C functions.
- **The collector.** Elements and the id table survive collections and live in the old generation; each frame's garbage is the rebuilt views and their strings, which a minor collection frees cheaply. The patch buffer, the scratch key map, the dirty queue and the subsequence arrays are kept and reused.
- **Isolates.** Elements, views and the buffer belong to the main isolate. Other isolates can't reach them (closures and handles can't be copied), so heavy work runs in an isolate and writes its result back through state.

## Debug support

- `debugTree(root)` prints the element tree: type, key, native id, kind (composed, native, folded or promoted wrapper), rebuild count and the last properties sent. It is the view of the tree the spike's `render` printed; the headless printout (U-216) separately shows the native tree built from patches, each line with the native kind, the view type that produced it and the frame (`label (Text) "Buy milk" 16,63 64x20`), and snapshot tests compare that.
- `VEXUI_TRACE=1` prints each decoded record on every backend through the shared decoder: `set 12 text "Count: 1"`. The same text form is what the conformance suite records.
- `lastFrame()` returns a `FrameStats`: elements rebuilt and skipped, leaf patches, records per op, buffer bytes, and time spent building, diffing, laying out and committing. Each element keeps its rebuild count. DevTools (U-1008, U-1009) reads both; release builds keep the counters, which cost an increment each.

## Performance targets

Measured on the headless backend by U-220 on an Apple Silicon Mac, then on mid-range devices for U-1305. "Pipeline" means the renderer's own work, excluding allocations the app's `body` makes (the new `Text` and its string).

| Case | Target |
|---|---|
| One label changed through `State` | One `body` run, one `set` record, no pipeline allocation, write to commit under 5 µs |
| Same label through `Live` | No `body`, no child matching, one `set` record, under 1 µs |
| Button rebuilt with a new closure | No records |
| Steady frames | No pipeline allocation: buffer, queues and scratch reused |
| 10,000 keyed rows, one row changed, rows `Pure` | One row `body`, one record, under 0.5 ms |
| 10,000 keyed rows, one row moved | One `move` record, under 1 ms |
| 10,000 keyed rows reversed | 9,999 `move` records, under 5 ms in Vex |
| 10,000 rows mounted | 10,000 subtrees created and inserted, under 20 ms in Vex |
| N writes in one event | One flush, one commit |

Long lists in apps use recycled cells (U-521), which mount only the visible rows; the 10,000-row cases bound the cost of `ForEach` in a plain column.

## Language features used

- Sealed interfaces and exhaustive `match` over primitives; `is` and `as?` on interface values.
- Extensions of `View` for modifiers; enums with values (`Host`, `PlatformValue`).
- `extern fn` with sized numbers, `extern type` for the buffer, `extern enum` with a `uint16` raw type for ops and property ids, an `extern struct` passed by value for colours, `[c]` sources for the runtime.
- Plain `fn(...)` callbacks kept by C for the event sink; `export fn` and `vex_poll` for the host's run loop.
- Maps and `Hashable` keys, optionals, getters, `defer`, generics (`tracking<T>`), the collector's generations and non-moving objects.

## Language features missing

- **V-198:** the type id of an interface value's dynamic type and `AnyHashable`, for element identity and keys of any `Hashable` type. Addition from this design: the type id must be stable across a hot reload (V-500), as matching after a reload depends on it; V-198 makes it a hash of the qualified type name and type arguments.
- **V-199:** the derived list of a struct's `State` fields, to carry state from the old view into the new one on update.
- **Identity of function values (joined to V-198).** The skip check of `Pure` treats closures as equal when they are the same closure, as the state model says, but function values can be compared neither by value nor by reference:

  ```swift
  fn main() {
      let f = fn() {}
      let g = f
      println(f === g)    // error: '===' compares references, but a fn() is a value
      println(f == g)     // error: values of type fn() can't be compared with ==
  }
  ```

  Needed: `===` on function values, true when both are the same function or closure object, and derived `Equatable` using it for fields of function type. A closure created in the parent's `body` is a new object on every run, so a `Pure` view given one never skips; tear-offs and closures stored in fields do.
- **Comparing two views of the same dynamic type from interface code (`Self` in interface extensions, joined to V-196's follow-up).** `Pure` should give every view a field-by-field skip check without each view writing one. Neither `Self` in an interface extension nor `Equatable` as an interface's parent is accepted:

  ```swift
  interface View { fn body() -> View }
  interface Pure: View {}
  extension Pure {
      fn unchanged(from: View) -> bool {
          if let o = from as? Self { return self == o }
          // error: Self can only be used in the requirements of an interface
          //        and in the methods of a struct or enum
          return false
      }
  }
  interface PureEq: View, Equatable {}   // error: unknown interface 'Equatable'
  ```

  Needed: either `Self` (the dynamic type) in interface extensions with `Equatable` as a constraint on it, or an `AnyEquatable` alongside V-198's `AnyHashable` that compares two interface values when their dynamic types match. Without it, each `Pure` view writes `unchanged(from:)` by hand.
