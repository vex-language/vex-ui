# State package

Status: approved (2026-12-04). Phase 7, U-701 to U-712. Replaces the draft of 2026-11-30.

How an app holds state that outlives one view or is shared by several, how a change to it reaches exactly the native views that show it, and the performance the implementation must prove. Core state (`State<T>`, `Binding<T>`, the scheduler and the hooks) is settled in [state core](state-core.md) and is not repeated here. Elements and `body` are defined in the [view model](view-model.md); patches in the [render pipeline](render-pipeline.md).

The answers settled in review are listed under Approved decisions; every new public name is listed under New public API.

## Goals

- **One official answer.** One way to hold shared state, one way to derive values, one way to load them, one way to give an app's parts what they need. No competing patterns to choose between, so every Vex UI app reads the same.
- **Fastest possible update.** A write updates the smallest piece of UI that read it: one native view patched with no `body` run and no diff, where the app asks for it. Unchanged views are skipped, derived values are cached and stop at an unchanged result, and the hot path doesn't allocate.
- **Plain Vex.** Stores are structs, actions are methods, values are the language's value structs. No code generation, no annotations, no runtime registry or lookup by type or string.
- **Free when unused.** `package:ui/state` is a separate import; an app that only uses `State` compiles none of it.
- **Visible.** Every store, value and change can be listed, named and replayed by DevTools and kept by hot reload, through compiler-derived field listings, not reflection.

## Decisions

1. **`State<T>` stays the view's own state, in core.** Assigning `.value` re-runs the `body` of every view that read it (state core). It is the first thing a developer learns and covers state that belongs to one view and dies with it: a text being typed, a toggle, a selected tab.
2. **Shared state lives in stores, in `package:ui/state`.** A store is a struct whose fields are tracked values (`Cell`, `Rows`, `Derived`, `AsyncCell`, `Keyed`, `EventCell`) and whose methods are the only code that changes them. The package ships inside the SDK, versioned with `package:ui`, and is imported as `import "package:ui/state"`.
3. **Stores are given, never found.** A store reaches a view as a field, passed from the view that created it, back to the app's one place of construction. There are no global stores, no service locator and no lookup at run time. The compiler checks every connection.
4. **Store values are immutable values.** What a `Cell` holds is a value struct, an enum, or a list or map of those, never something changed in place. A change is a new value assigned through a store method, which is how a write is seen and why equality can stop it.
5. **Granularity is opt-in at the read.** A plain read in `body` updates the view, as for `State`. `Watch { }` narrows the update to a block, `Live { }` to one native view with no diff, and `Pure` skips a view whose fields are unchanged. The default stays easy to reason about; precision is one word away.
6. **Everything batches by frame.** Writes mark, and the scheduler flushes once per frame. There is no `batch` call to forget.

### Why a separate import inside the SDK

| Option | Verdict |
|---|---|
| Everything in core `package:ui` | Rejected. Core stays small: `State`, `Binding`, effects, `Environment`. Apps with only local state never compile stores. |
| A package fetched with `vex get` | Rejected. Granular updates need hooks inside the renderer (scopes, leaf patches, skip checks), so it must be versioned with `package:ui`. A separate download also invites rival packages, each with its own idioms. |
| **A folder in the SDK, `package:ui/state`** | **Chosen.** One answer, always present, versioned with the framework, compiled only when imported, first-class in DevTools and hot reload. |

The hooks it is built on (state core, Hooks for the state package) are internal to the framework for 1.0.

## Layers

```
package:ui/state    Store  Cell  Rows  Derived  AsyncCell  Loadable  Keyed  Owned
                    EventCell  Watch  Live  Pure
package:ui/persist  persisted cells (vex:storage)
-------------------------------------------------------------------------------
core hooks          sources, tracking scopes, dirty marking, frame scheduler,
                    leaf patch, skip check
-------------------------------------------------------------------------------
package:ui          View, body, State, Binding, effects, Environment, views
-------------------------------------------------------------------------------
renderer            element tree, diff, patch operations, platform layers
```

`package:ui/persist` is its own module because `vex:storage` is built on SQLite, and a standard module's native code is linked whenever it is imported. Keeping it out of `package:ui/state` keeps SQLite out of apps that don't persist.

## Stores

```swift
import "package:ui/state"

pub struct CounterStore: Store {
    pub let count = Cell(0)
    pub fn add() { count.value += 1 }
    pub fn reset() { count.value = 0 }
}
```

- `Store` is an interface that extends `Fields<AnySource>`. Every store gets `fields()`, its tracked values in declaration order, and `fieldNames()`, their names, both derived by the compiler in every build. That listing is what DevTools shows, what hot reload carries and what releases a store's work; nothing is registered by hand.
- Tracked values are `let` fields: the cell is fixed for the store's life, its value changes.
- Fields that aren't tracked values, such as the services a store calls, are ordinary fields and are left out of the listing.
- Methods are the only code that writes the store's values. A view calls `counter.add()`; it never assigns `counter.count.value`. A store that wants the compiler to hold it to that keeps the cell private and exposes a read-only view of it:

  ```swift
  pub struct CounterStore: Store {
      _count = Cell(0)
      pub get count -> ReadCell<int> => _count.reader
      pub fn add() { _count.value += 1 }
  }
  ```

  `ReadCell<T>` has `value` to read (tracked like the cell's) and no setter, and `reader` returns one without allocating, since it is the cell seen through a narrower type. The private cell is still listed by `fields()` and named by `fieldNames()` (as `_count`, shown as `count` by DevTools), so hot reload and DevTools see it. The template and docs use this form for stores other modules use; DevTools also names the store and field of every write.
- Writes happen on the main isolate, outside `body`. Debug builds stop the program on a write during `body` (as for `State`) and on a write from another isolate, which would otherwise change that isolate's own copy unseen.

### Where stores come from

A store is created by code, passed down as a field, and lives as long as what holds it. There are three lifetimes and one primitive for each:

| Lifetime | How | Freed |
|---|---|---|
| App-wide | Created in `main`, held by the app's store graph, passed to screens | When the app ends |
| One screen | An `Owned<S>` field of the screen view, created on its first `body` | When the screen's element is unmounted |
| On first use | An entry of a `Keyed<K, V>` in a store, created when first read | When no scope has read it for a frame (or `keepFor`) |

```swift
pub struct AppStores: Fields<Store> {
    pub let tasks: TaskStore
    pub let router: Router
}

fn main() throws {
    let services = try Services.live()
    let stores = AppStores(tasks: TaskStore.make(repo: services.tasks), router: Router())
    app(App(stores: stores), config: AppConfig(stores: stores))
}
```

- **`AppConfig.stores: Fields<Store>?`** hands the graph to the framework for DevTools and hot reload. It is read in debug builds only; release builds keep the field and never walk it.
- A screen gets the stores it uses as fields: `TaskListScreen(tasks: stores.tasks, router: stores.router)`. Reusable components get values and actions, never stores.
- Tests and previews build the same graph with fake services. Nothing is replaced behind the code's back, so there is no override mechanism to learn.

### Owned: a store for one screen

```swift
struct EditTaskScreen: View {
    id: int?
    tasks: TaskStore
    form = Owned<EditForm>()

    fn body() -> View {
        let f = form.get { EditForm.make(id: id, tasks: tasks) }
        return TextField("Title", text: f.title)
    }
}
```

- `Owned<S>` implements `AnyState`, so it is carried across rebuilds exactly like a `State` field. `get(make)` runs `make` only when the element has no store yet, on its first `body`; later calls return the same store.
- When the element is unmounted, the store is released: if `S` implements `Releasable`, its `release()` runs, and the stores it holds are released with it.
- A new `.id(...)` on the screen gives it a new store, as for any state.

### Keyed: created on first use

```swift
// in TaskStore.make(repo:)
let details = Keyed<int, AsyncCell<TaskDetail>> { id in
    AsyncCell { try await repo.detail(id) }
}

tasks.details[42].value            // created and loading on first read
```

- `Keyed<K: Hashable, V>(keepFor: Duration = .zero, make: fn(K) -> V)`. Indexing creates the entry on first read and records the reading scope.
- An entry no scope has read during a frame is released at the end of that frame, or after `keepFor` (for a detail screen that the user leaves and comes back to); `V`'s `release()` runs if it has one, which cancels an `AsyncCell`'s load.
- Reads from store methods and actions, which have no scope, don't keep an entry alive by themselves, but they don't drop it either: **an entry created outside a view scope**, such as by a prefetch in a store method, lives for `keepFor`, or until at least one frame after the first scope reads it, whichever is longer. A prefetched detail therefore keeps loading until the screen that shows it opens, and is released only once that screen has stopped reading it.
- `V` may be any tracked value or a store; `Keyed` of a store gives each key its own store with its own lifetime.

## Tracked values

| Primitive | Holds | A write or change updates |
|---|---|---|
| `Cell<T: Equatable>` | One value | Scopes that read it, unless the new value `==` the old |
| `Rows<K: Hashable, T: Equatable>` | An ordered collection, each item tracked on its own | Scopes that read the changed item, or the order if it changed |
| `Derived<T: Equatable>` | A value computed from others, cached | Its readers, only when its result changed |
| `AsyncCell<T: Equatable>` | A value an async function loads, as `Loadable<T>` | Scopes that read it, as the load moves on |
| `Keyed<K: Hashable, V>` | A `V` per key, created on first read | Through each entry's own values |
| `EventCell<S: Equatable, E>` | A value changed only by events through a reducer | Scopes that read it; each event is logged |

`State`, `Cell`, `Rows` items and `EventCell` values are sources in the core's sense (a version and a list of readers); `Derived` and `AsyncCell` are both a source and a scope. All of them are read with `.value` (or indexing), so a read anywhere in `body`, `Watch`, `Live` or a `Derived` is tracked the same way.

### Cell

```swift
pub let filter = Cell(Filter.all)
filter.value = .open                   // marks readers, unless already .open
```

- `T: Equatable`, so an equal write stops at once. Store values are value structs, enums and lists of them, which derive `==`.
- `Cell` is a `Binding<T>`, so it drives controls directly: `Toggle("Done", isOn: settings.wifi)`. `field(get:set:)` gives a binding to part of the value, from state core.
- A `Cell` compares with `==` by identity: two references to one cell are equal, two cells never are. That is what lets a `Pure` view hold a binding or a store and still be skipped.
- There is no `update { }` that changes the value in place. A value changed in place can't be compared with its old self, so the equality cutoff would be wrong; assign a new value (`items.value = [...items.value, item]`, `draft.value = draft.value.copy(title: t)`). Debug builds detect a value changed without a write where the language allows it (see Language features, frozen collections).

### Rows

```swift
pub let items = Rows<int, Task>(id: fn(t) => t.id)

items.ids                     // [int], tracked as the order
items[7]                      // Task?, tracked as item 7 only
items.all                     // [Task], tracked as the order and every item
items.put(task)               // replaces item task.id, or appends it
items.replaceAll(fetched)     // only changed items and a changed order mark readers
```

The collection primitive, used from the first screen: a list shows `ForEach(items.ids, ...)` and each row reads its own `items[id]`, so editing one item re-runs one row and nothing else, at any list length. A `Cell<[Task]>` works too, but every change re-runs the list's `body` and compares every row (see Performance targets, B7 and B8); the docs teach `Rows` for collections so an app doesn't have to change pattern when it grows.

- Writes: `put(item)`, `insert(item, at:)`, `remove(id)`, `move(id, to:)`, `replaceAll(items)`. Each compares with the item held under the same key; an equal item marks nothing.
- `replaceAll` matches by key: changed items mark their readers, new and removed ones and a changed order mark the order. A refresh that returns the same data marks nothing.
- `all` is cached and rebuilt only when read after a change.

### Derived

```swift
let openCount = Derived { items.all.filter { !it.done }.len }
```

- **Lazy.** Computed on first read, cached until something it read changes.
- **Push, then pull.** A write marks it stale and marks its readers as possibly dirty; nothing is recomputed until a reader runs in the flush and asks. A stale `Derived` that nobody reads costs nothing.
- **Cut off.** When the new result `==` the old, its readers are left alone: renaming a task doesn't touch the "3 open" label.
- **Consistent.** Every source is versioned and recomputation is pulled in dependency order within one flush, so a reader never sees a mix of old and new inputs.
- **Dependencies are what it read last time,** re-tracked on each run, so a branch not taken costs nothing.
- `Derived` doesn't write. A write inside one is a debug-build error.
- **Settled in tree order.** A view that read a stale `Derived` waits in the flush's queue; at its turn its `Derived` values are settled in the order it read them, up to the first that changed. One read only by a view that an ancestor removes in the same flush isn't recomputed.
- `Derived` is a `ReadCell`, so a view can take either. `Environment.current()` inside one gives the window's values, since views in different places share the result.

### AsyncCell and Loadable

```swift
pub enum Loadable<T: Equatable>: Equatable {
    loading
    loaded(value: T)
    failed(error: Error)
}

let profile = AsyncCell { try await api.profile() }

match profile.value {
    loading => ProgressView()
    loaded(p) => ProfileCard(profile: p)
    failed(error) => RetryView(message: error.message) { await profile.refresh() }
}
```

- `AsyncCell<T: Equatable>(load: async fn() throws -> T)`. The load starts on first read, as a task owned by the cell on the main isolate, not by the view that read it; concurrent readers share one load.
- `refresh()` is `async` and resolves when the new value is in, so a pull-to-refresh spinner can wait on it. During a refresh the previous value stays shown and `isRefreshing` (tracked) is true. Every `refresh()` passes through `isRefreshing`, true when it starts and false when it ends, whatever the outcome, so the UI reacts to each attempt even when the result is the same as before.
- Sources read inside `load` before its first `await` are tracked; when one changes, the cell loads again and cancels the load in flight.
- The load is cancelled when the cell is released (by `Keyed`, `Owned`, or a store's `release()`). `Loadable` values are compared with `==`, except that two `failed` values are never equal, not even the same one: each failure is news (a retry that fails again must show that it was tried), and `Error` has no equality of its own to compare by. The cutoff therefore never hides a failure.
- `Loadable<T>` is the one loading enum: apps don't write their own. It has `valueOr(fallback)` and `isLoading`.
- `failed` holds the built-in `Error`. Typed errors thrown inside `load` arrive as an `Error` whose message names the case; keeping the enum needs typed errors generic over the error type (see Language features).

### EventCell

For flows where every change must be a named event that can be listed and replayed: checkout, sign-in, an offline sync queue.

```swift
pub enum CartEvent { add(item: Item), remove(id: int), clear }

// a field of CartStore
pub let cart = EventCell(Cart()) { state, event in
    match event {
        add(item) => state.copy(items: [...state.items, item])
        remove(id) => state.copy(items: state.items.filter { it.id != id })
        clear => Cart()
    }
}

cart.send(.add(item))
cart.on { event, state in await analytics.log(event) }
```

- The reducer is pure: state and event in, new state out. It runs synchronously in `send`, so the new value is readable on the next line.
- `on` handlers run after the change, may be async, and run as tasks owned by the cell.
- `value` is read-only; `send` is the only write.
- Debug builds keep the last 100 events with the state after each, which DevTools lists and steps back through (Decision on the open question below). Release builds keep none.

### Persisted cells

```swift
import "package:ui/persist"

pub struct SettingsStore: Store {
    pub let settings = persisted("settings", Settings())    // a Cell<Settings>
}
```

- `persisted<T: Codable & Equatable>(key, initial) -> Cell<T>` reads the value synchronously from `vex:storage` on first read (microseconds) and saves after each change, coalesced to once per frame.
- Saving encodes on the main isolate and writes on a storage isolate, since each `vex:storage` write is on disk before it returns.
- Secrets don't go here; they belong in the secure storage service (Phase 8).

## Granular updates

```swift
// 1. A read in body: the view's body re-runs, and its children are matched.
Text("{tasks.openCount.value} open")

// 2. Watch: only the block re-runs; the rest of body doesn't.
Watch { Text("{tasks.openCount.value} open").font(.title) }

// 3. Live: no body, no diff; the label's text is set directly.
Live { Text("{tasks.openCount.value} open") }

// 4. Pure: a row whose fields are unchanged is skipped when its parent re-runs.
struct TaskRow: View, Pure { id: int; tasks: TaskStore; ... }
```

- **`Watch { }`** is a scope of its own inside `body`: what the block reads marks the block, not the view. Its result is matched and diffed like any child.
- **`Live { }`** is a scope that must produce one primitive leaf (`Text`, `Image`, `Toggle`, `ProgressView`, ...), with any modifiers that fold into it. When it re-runs, the renderer compares the new leaf's properties with the old and emits a `set` for each one that changed: no element matching, no diff of children, no layout unless a measured property changed. A block that returns a container stops the program in debug builds and is treated as a `Watch` in release builds.
- **`Pure`** marks a view that may be skipped when every field `==` the previous view's. Reads inside it are still tracked on their own, so a skipped row still updates when its own item changes. Fields must be `Equatable`: values, cells and stores (by identity). Closures created in a parent's `body` are new each time and make a view never equal, so app screens pass ids and stores, and call store methods from inside the row. `State` and `Binding` fields have no `==`: a view that holds one writes its own `pub operator ==` over the fields it is given, and a skipped view keeps its state.
- `State` reads inside `Watch`, `Live` and `Derived` are tracked the same way, so the granular tools work on local state too.

Which to use is taught in one rule: start with plain reads; mark list rows and other repeated views `Pure`; put a frequently changing value (a timer, a counter, a progress figure) in `Live`; use `Watch` for a frequently changing group.

## Performance model

### How

- **Versions, not listener closures.** A source holds an `int` version and its readers: the first two inline in fields, the rest in a list kept between runs. A scope keeps the `(source, version)` pairs it read last time in an array it reuses. Subscribing allocates nothing once a scope has run once with the same dependencies.
- **Push marks, pull computes.** A write walks its readers once, marking scopes dirty and `Derived` values stale. Nothing is recomputed until the flush reads it.
- **Equality cutoff everywhere.** `Cell` writes, `Rows` items, `Derived` results, `Loadable` steps and `Pure` fields all stop propagation on `==`. Store values are value structs, so `==` is a few field compares with no pointer chasing.
- **Ordered flush.** Dirty scopes run once per frame in tree order; a scope its parent removes is dropped before it runs; a scope already run because its parent rebuilt it isn't run twice.
- **Leaf fast path.** `Live` skips matching and diffing and emits only the changed properties.
- **Skip.** `Pure` turns a parent's re-run over 10,000 rows into 10,000 field compares, and `Rows` removes even those for item edits.
- **Scopes free themselves.** An unmounted element's scopes leave their sources' reader lists; `Keyed` and `Owned` entries release their tasks.
- **No debug cost in release.** The checks (writes in `body`, writes from other isolates, values changed without a write), the event history and the DevTools bookkeeping are all under `if os.isDebug`, so release builds compile none of them.
- **Main isolate only.** Stores are touched only by the UI isolate, so nothing takes a lock. Heavy work runs in `isolate.run`, inside a service, and its copied result is written by a store method.

### Targets

Measured on the headless backend in release builds on an Apple M1 (the reference machine of `bench/baseline.jsonl`), core time only (Vex work up to the committed patch buffer), allocations counted with `runtime.stats()`. Device targets follow with the iOS benchmarks (Phase 3) at no more than three times the Mac figure on an A15.

| # | Case | Target |
|---|---|---|
| B1 | Write to a cell nobody reads | ≤ 10 ns, 0 allocations |
| B2 | Write of an equal value (value struct of 4 fields) | ≤ 15 ns, readers untouched, 0 allocations |
| B3 | `Live` label: one write to the next committed frame | ≤ 1 µs, 0 `body` runs, 0 diffs, 1 `set` record; allocations only for the new leaf and its string (2) |
| B4 | `Watch` block of 5 views | ≤ 5 µs; 0 `body` runs outside the block; allocations only for the block's views |
| B5 | `Derived` chain of 10, result unchanged at level 3 | Levels 4 to 10 not recomputed; their readers untouched |
| B6 | Write under a stale `Derived` nobody reads | ≤ 20 ns per node marked, 0 recomputations |
| B7 | Edit one item of a 10,000-item `Rows` shown as `Pure` rows | 1 row `body`, 0 list `body` runs, ≤ 10 µs |
| B8 | Same edit with a `Cell<[Task]>` and `Pure` rows | 1 list `body`, 10,000 row compares, 1 row `body`, ≤ 1.5 ms (the documented cost of not using `Rows`) |
| B9 | Insert one item in the middle of a 10,000-item `Rows` | 1 list `body`, 1 row `body`, 1 `insert` record, ≤ 1 ms |
| B10 | 100 writes to 100 cells in one handler | 1 flush; each dirty scope runs once |
| B11 | Open and close a `Keyed` detail screen 1,000 times | Live heap back within 5% of the start; every entry released; every load cancelled |
| B12 | 100 scopes reading one `AsyncCell` | 1 load |
| B13 | A scope re-run with unchanged dependencies | 0 allocations for tracking |
| B14 | 10,000 `EventCell` events | ≤ 100 ns per event beyond the reducer in release |
| B15 | Hot reload save and restore of a store with a 10,000-item `Rows` | ≤ 20 ms in debug builds |
| B16 | A typical screen update: 3 sources written, 2 `Live` leaves and one `Watch` of 10 views | ≤ 0.5 ms |
| M1 | Memory per source, per scope | ≤ 64 bytes per source with two readers, 16 more per extra reader; ≤ 48 bytes per scope |

The zero-allocation targets for `Live` (B3) wait on the language: a leaf view is a struct that implements `Primitive`, so it is a heap object today (see Language features).

### Benchmarks (U-712)

The cases above become `packages/ui/bench/state.vx`, beside the core's `bench/main.vx`, run by `tools/bench.sh` and compared with `bench/baseline.jsonl` like the core benchmarks. Each case reports nanoseconds per operation (`vex:time`), allocations (`runtime.stats().since`), `body` runs and skips (`FrameStats`) and patch records (the headless backend). Each case runs several times (at least 7) and is judged by the median, so one noisy run on a shared machine neither fails nor passes it. A case fails when its median misses its target or regresses more than 10% from its baseline. B11 also asserts that `Keyed` holds no entries at the end; B15 runs in a debug build, since reload is debug-only.

## Hot reload

- **App-wide stores** are found through `AppConfig.stores`: each store is saved on its own, under its field name in the graph (`tasks`), with the shape fingerprint of its tracked values and their snapshot. A changed type resets only that store, reported as `tasks (TaskStore changed shape)`.
- **`Owned` stores** are carried like `State`, by element path and field position.
- **`Keyed` entries** are saved with a snapshot of their key; `AsyncCell` keeps its loaded value, so a reload doesn't fetch again.
- **`Derived`** values aren't saved; they are recomputed on first read.
- Store values hold no closures, futures, tasks, channels, streams or C handles, so they can always be snapshot; those belong in services, which are built again by `main`. A store field of such a type outside the tracked values is fine, since it isn't saved.
- Store entries are kept for the whole run rather than the first frame, since app-wide stores are often first read later, when a screen opens.

This replaces the hot reload doc's note that stores keep their values under qualified names: there are no top-level stores to name.

## DevTools

Extends U-1026 to U-1028 ([devtools](devtools.md)); the protocol names below are proposals.

- **Stores** (in the State panel): the graph from `AppConfig.stores`, each store with its tracked values named by `fieldNames()`, each with its value, type, version and readers; `Derived` values with stale or fresh and their recompute count; `AsyncCell` with its `Loadable` step; `Keyed` with its live keys; `Owned` stores under the screen that holds them. Jump to source uses `Type.declaredAt`. Methods `stores.get` and `source.get`.
- **Dependency graph**: for a view, the sources it reads; for a source, the scopes and `Derived` values that read it.
- **Event log**: each native event with its handler, then each write it caused, named `tasks.items[7]` with the value before and after, and the scopes it marked; `EventCell` events with their state after, and stepping back through them.

## Testing

- **Stores without views.** A store is a struct built with fake services and driven by its methods: `let store = TaskStore.make(repo: FakeTaskRepository(tasks: samples)); run(store.load()); expect(store.items.ids == [1, 2])`.
- **Screens.** `ViewTester(App(stores: AppStores.fake()))`, or a single screen with only the stores it takes. `settle()` also awaits the tasks of `AsyncCell`, `EventCell` handlers and released entries.
- **Lifetimes.** Cases the tests of U-707 include: a `Keyed` entry read by no scope during a frame is released and its load cancelled; an entry kept by `keepFor` survives leaving and returning within it; an entry created by a store method (a prefetch) keeps loading across frames until a screen reads it, survives at least one frame after that first read, and is released only after the screen stops reading it and `keepFor` has passed; an `Owned` store is released on unmount and not on a rebuild.
- **Counting.** The headless backend reports `body` runs, skips, `Derived` recomputations and patch records per frame, so a test can assert that an edit re-ran one row.
- Each test runs in its own process, and nothing is global, so tests never see each other's stores.

## Approved decisions

Approved by the language owner on 2026-12-04:

- Stores reach views only by constructor parameters from `main`; there is no other way to provide them.
- `batch`, model structs with `notify()` and `select`, and overrides are dropped (reasons below).
- `EventCell` step-back ships in 1.0, in debug builds only.
- Persisted cells live in `package:ui/persist`.
- The names under New public API.
- The keyed collection is `Rows`, keeping `Table` free for a table view.

## Resolved questions

| Question | Recommendation |
|---|---|
| Should `Live` accept containers, such as a `Row` of leaves? | No, not in 1.0. A container needs child matching, which is what `Watch` is; two primitives with clear jobs beat one with a blurry edge. Revisit only if benchmarks show `Watch` of a few leaves is costly. |
| Does `EventCell` time travel ship in 1.0? | Yes for `EventCell`, in debug builds: it keeps the states its pure reducer returns, so stepping back costs a ring of 100 values. Stepping back the whole app goes with DevTools' snapshot stepping (U-1028). |
| `Live`, `Watch`, `Pure`, or other names? | Keep them. `Live` and `Watch` are short and say what happens; `Pure` states the contract (the body depends only on its fields and what it reads), where `Skippable` names the mechanism. |
| One app-wide value as a top-level `Store<T>`? | Replaced. Top-level stores are global singletons: tests and previews can't give them fakes without an override mechanism, and nothing frees them. Stores are structs passed down from `main`. |
| Model structs with `notify()` and `select`? | Replaced by stores of cells. Each field is its own source, so a read tracks exactly that field with no selector closure run on every change; a selected slice of one value is a `Derived`. |
| Overrides for subtrees and tests? | Replaced by building the graph with fakes. An override needs a current scope in actions and across `await`, which the language doesn't have, and a graph built by code needs none. |
| `batch { }`? | Dropped. Writes already wait for the frame, and a `Derived` read between two writes recomputes, so a batch would change nothing. |
| `persist:` on every store? | A separate `persisted(...)` in `package:ui/persist`, so `T: Codable` constrains only persisted cells and SQLite links only where used. |

## New public API

Approved with the design (2026-12-04).

- `package:ui/state`: `Store`, `AnySource`, `Releasable`, `Cell`, `ReadCell`, `Rows`, `Derived`, `AsyncCell`, `Loadable`, `Keyed`, `Owned`, `EventCell`, `Watch`, `Live`, `Pure`.
- `package:ui/persist`: `persisted`.
- `package:ui`: `AppConfig.stores`.
- DevTools protocol: `stores.get`, `source.get`; write records in the `events` stream.

## Language features

### Used today

- `Fields<T>` with `fields()` and `fieldNames()` in every build: a store's tracked values, an app's store graph, `Owned` carried like `State`.
- Derived `Equatable` and `Hashable`, `copy(...)`, and value structs: store values compared in a few instructions and stored without allocation.
- `os.isDebug`, removing every check and the DevTools bookkeeping from release builds.
- `runtimeType`, `Type.declaredAt` (debug), `#callerLocation`: names and sources in DevTools and messages.
- `async`, `Future.cancel()`, `time.timeout`, tasks on the main isolate's loop; `isolate.run` for heavy work.
- `vex:runtime` counters for the benchmarks; `vex:runtime/reload` snapshots and shapes for hot reload.

### Needed, with what waits on them

Each is filed in `../VEX/BACKLOG.md` by the language session, in the language owner's order (2026-12-04); none is worked around here.

`Codable` on value structs, the identity fast path in `==` with `freeze()` and `isFrozen`, and `lazy let` merged at vex-lang 67ab7ec; nothing built yet works around their absence, and U-702 and U-703 use them as the tables below say.

**Now**

| Feature | What it gives | Until then |
|---|---|---|
| **Task scopes**: a value that starts tasks from plain code, owns them and cancels them all, its tasks not children of the caller's task | Store work (a save, a toggle) outlives the view that asked for it, and stops when the store is released. Today a store method called from a button runs inside the view's handler task and is cancelled when the view goes; `AsyncCell` loads started from the flush have no parent and are cancelled by hand | Work that must finish is started from a flush or by `AsyncCell`; a save started from a button that closes its screen can be cut short |
| **Codable on value structs** | Domain types that are read from JSON or storage stay inline and allocation-free; today listing `Codable` moves a struct to the heap | Persisted and fetched types are heap structs |
| **Identity fast path in `==`** for lists, maps and structs, guaranteed | Equality cutoff of an unchanged collection in O(1) | Comparing an unchanged list costs its length |
| **Frozen lists and maps**: an O(1) runtime freeze, as constant lists already have | Debug builds freeze what a `Cell` stores, so changing it in place fails at the line that does it | In-place changes go unseen until the next write |
| **Lazy `let` fields** that may use `self`, run on first read | `pub lazy let open = Derived { items.all.filter { !it.done }.len }` as a field | Stores with derived values are made by a `static fn make` that builds the cells as locals first |

**Next (key paths before nested copy)**

| Feature | What it gives | Until then |
|---|---|---|
| **Compile-time key paths**, `\Task.title` as `KeyPath<Root, Value>`, a static constant: read (`get(root)`), write by copy (`set(root, value) -> Root`, nested, built on the derived `copy`), `==` and hash by identity, composition (`\Form.draft.title`), and the field's name in debug builds | `draft.at(\.title)` bindings with no closures made per `body`, comparable so `Pure` views holding them are skipped; per-field subscriptions inside one cell's value; DevTools labels for slices | `field(get:set:)` with two closures; slices are `Derived` |
| **Nested copy**: `s.copy(at: \.address.city, "Oslo")`, derived like `copy` | One-line updates of nested store values | Nested `copy` calls |
| **Derived identity equality** for reference structs, by listing an interface | Stores usable as `Pure` view fields with nothing written | Each store passed to `Pure` views writes `operator ==(other: S) -> bool => self === other` |
| **Cancelling `isolate.run` work** | A screen that leaves stops its heavy work instead of letting it run to the end | The result is dropped, the work isn't |

**Later**

| Feature | What it gives | Until then |
|---|---|---|
| **Escape analysis, or value structs that implement interfaces** | A `Live` leaf rebuilt on the stack: zero allocations per update (B3) | Two allocations per `Live` update |
| **Typed errors generic over the error type**, `throws(E)` with `E` a type parameter | `Loadable<T, E>` keeping the service's error enum, matchable in the view | `failed` holds `Error`; views show its message |
| **Fixed-size inline arrays** | Reader lists and scope dependencies with no list object | Two inline fields and a list |

**Declined:** write access through a field, so that `pub private(set) count = Cell(0)` would stop `store.count.value = 1` outside the store. The library pattern covers it: keep the cell private and expose `ReadCell<T>` through a getter (Stores, above).

Cancellation when a view disappears mid-load is covered today for work the view owns: `.task` and handler tasks are cancelled on unmount and stop at their next `await` (view model, Lifecycle effects). The gaps are the two above: store work that should outlive the view, and isolate work that should stop with it.

## Backlog

- Core: U-203 and U-204 (done); U-701 adds the hooks.
- `package:ui/state`: U-701 to U-712.
- DevTools: U-1026 to U-1028.
