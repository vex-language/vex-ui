# Vex UI state model: design note

Status: proposed (2026-11-30). The starting draft for U-104 (state model) and
Phase 7 (`package:ui/state`); not yet approved. U-104 settles the core part
(`State<T>`, `Binding<T>`, the scheduler and the hooks) and replaces this
status line when it is approved.

## Decisions

1. **`State<T>` stays as it is: the setState of Vex UI.** It lives in core
   `package:ui`. Assigning `.value` re-runs the `body` of every view that read it, and
   that view's children rebuild with it, exactly like Flutter's `setState`. It is the
   first thing every developer learns, and it needs no extra concepts.
2. **Everything beyond local state lives in `package:ui/state`**, a first-party
   package that ships inside the Vex UI SDK. It is a separate import, not a download.
3. **`package:ui/state` is granular by design.** Its unit of update is not the view but
   the smallest piece of UI that read a value: a `Watch` block, a `Live` leaf, or a
   `select`ed slice. A change to one counter updates one native label, with no `body`
   run and no tree diff.

### Why a separate import, but in the SDK

| Option | Verdict |
|---|---|
| Everything in core `package:ui` | Rejected. Core stays small and learnable: `State`, `Binding`, effects, `Environment`. Apps that only need local state never see stores, graphs or scopes. |
| A separate package fetched with `vex get` | Rejected. Granular rebuilds need hooks inside the renderer (scope tracking, leaf patching, skipping), so the package must be versioned in lockstep with `package:ui`. A separate download also invites what happened to Flutter: setState, then Provider, Riverpod, BLoC, GetX, MobX, Redux, each with its own idioms, and teams arguing about which to pick. |
| **Folder inside the SDK, `import "package:ui/state"`** | **Chosen.** One official answer, versioned with the framework, always available offline, zero cost when not imported (nothing is compiled in), and first-class in DevTools. |

Third-party state packages remain possible: everything the package does goes through
public core hooks (below), so others can build on the same machinery.

## Layers

```
package:ui/state   Store  Computed  Observable  KeyedStore  AsyncStore  EventStore
                   Watch  Live  select  Pure  overrides  persist  batch
-------------------------------------------------------------------------------
core hooks         tracking scopes, dirty marking, frame scheduler,
                   leaf property patching, skip check
-------------------------------------------------------------------------------
package:ui         View, body, State, Binding, effects, Environment, widgets
-------------------------------------------------------------------------------
renderer           view tree, diff, native patch operations (UIKit / Android)
```

### Core hooks (public, documented for package authors, not for apps)

- **Tracking scope.** A scope records every reactive source read while it runs. Each
  view `body` is a scope; `package:ui/state` creates smaller ones. A source is anything
  with a version counter and a subscriber list.
- **Dirty marking and scheduler.** A write bumps the source's version and marks
  subscriber scopes dirty. The scheduler flushes dirty scopes once per frame, parents
  before children, so a child that its parent is about to remove never runs.
- **Leaf patch.** A scope that produces a single leaf view can hand the renderer the
  new leaf; the renderer compares its properties with the previous leaf and calls the
  native setters for the ones that changed. No tree, no diff, no child matching.
- **Skip check.** Before running a child view's `body`, the renderer asks whether the
  child may be skipped. Core never skips; `Pure` from `package:ui/state` opts in.

## Primitives of `package:ui/state`

| Primitive | Role | Rebuilds |
|---|---|---|
| `Store<T>` | One app-wide value, top-level `let` | Scopes that read it |
| `Computed<T>` | Derived value, cached, auto-tracked dependencies | Only when its result changes (`==`) |
| `Observable` | Model struct with methods, `notify()` | Scopes that read it; use `select` to narrow |
| `KeyedStore<K, T>` | One store per key, created on first read, freed when unread | Scopes that read that key |
| `AsyncStore<T>` | Value loaded by an async function, as `Loadable<T>` | Scopes that read it; loads once, shared |
| `EventStore<S, E>` | State changed only by sending events through a reducer | Scopes that read it; events are logged |
| `Watch { }` | A rebuild scope inside `body` | Only the block |
| `Live { }` | A scope for a single leaf view; patches native properties | Only that native view, no diff |
| `.select { }` | Reads a slice of any source | Only when the slice changes (`==`) |
| `Pure` | View is skipped when its fields equal the previous ones | Never because of its parent alone |
| `batch { }` | Groups writes outside an event handler | One flush |
| `persist:` | Saves a `Codable` store with `Preferences` | n/a |
| overrides | Replace a store for a subtree or a test | n/a |

`State<T>` reads inside `Watch`, `Live` and `select` are tracked too, so the granular
tools work on local state as well; only the default stays view-level.

### Granularity, from coarsest to finest

```vex
// 1. View (core State, like setState): body and children re-run.
Text("Count: {count.value}")

// 2. Watch: only the block re-runs; its siblings and the rest of body don't.
Watch { Text("Count: {count.value}").font(.title) }

// 3. select: the block re-runs only when the selected slice changes.
Watch { Text("{todo.select { it.openCount }} open") }

// 4. Live: no body, no diff; the label's text setter is called directly.
Live { Text("Count: {count.value}") }
```

`Live` requires its block to return one leaf view (`Text`, `Image`, `Icon`,
`ProgressView`, `Toggle`, ...). Returning a container is a runtime error in debug
builds and falls back to `Watch` in release builds. Language note: Vex has no
overloading, so a "live property" form like `Text(live { ... })` would need a second
initializer per widget. A leaf scope works with the existing initializers and every
modifier, which is why it was chosen.

### Computed

```vex
let openCount = Computed { tasks.value.filter { !it.done }.len }
```

- Lazy: computed on first read, cached until a dependency changes.
- Push-pull: a write marks it stale (push); it recomputes only when read (pull). A
  stale `Computed` that nobody reads costs nothing.
- Equality cutoff: if the new result `==` the old one, its readers are not marked.
  Typing in a task title doesn't rebuild the "3 open" badge.
- Glitch-free: readers never see a mix of old and new inputs, because all sources
  are versioned and recomputation runs in dependency order within one flush.

### Observable

Unchanged from the current docs (`notify()` after changing fields), with one addition:
views can read through `select`, so a model with many fields doesn't rebuild every
reader on every `notify()`.

### KeyedStore

```vex
let taskDetail = KeyedStore<int, Loadable<TaskDetail>> { id in .loading }
taskDetail[42].value
```

Entries are created on first read and dropped when no scope has read them for one
frame, unless `keepAlive: true`.

### AsyncStore

```vex
let profile = AsyncStore { try await api.profile() }
match profile.value { loading => ..., loaded(p) => ..., failed(msg) => ... }
profile.refresh()
```

- Starts loading on first read; concurrent reads share one load.
- `refresh()` keeps the previous value visible (`isRefreshing` is true) instead of
  dropping back to `.loading`.
- Cancelled when nothing reads it, unless `keepAlive: true`.
- Reads of other stores inside the loader are tracked: when they change, it reloads.
- `Loadable<T>` is `loading | loaded(T) | failed(string)`, the enum apps
  would otherwise write by hand; the package provides it, with `loadedOr(fallback)`.
- `refresh()` is `async`, so `.onRefresh { await store.refresh() }` keeps the spinner
  up until the new value is in.

### EventStore

For teams that want every change to be a named, logged event:

```vex
enum CartEvent { add(Item), remove(int), clear }

let cart = EventStore(Cart()) { state, event in
    match event {
        add(item) => state.copy(items: [...state.items, item])
        remove(id) => state.copy(items: state.items.filter { it.id != id })
        clear => Cart()
    }
}

cart.send(.add(item))
```

- The reducer is pure: state and event in, new state out. Side effects go in
  `cart.on { event in ... }`, which may be async and runs after the state changes.
- `cart.events` is a `Stream<E>` (the language's streams) for logging and analytics.
- DevTools shows every event with the state before and after, and can step back
  through them (time travel) in debug builds.

### Pure

```vex
struct TaskRow: View, Pure {
    let task: Task
    fn body() -> View => ...
}
```

The renderer skips `body` when every field `==` the previous render's. Equality is
the language's derived `==`; closures compare by identity, so pass method tear-offs
or closures stored in fields, not closures created in the parent's `body`.

### Overrides

```vex
// A subtree, for previews and settings screens:
TaskListScreen().override(tasks, with: [Task(title: "Sample")])

// A test:
test "empty list shows the placeholder" {
    tasks.override([]) {
        let tester = ViewTester(TaskListScreen())
        expect(tester.find(text: "No tasks yet").exists)
    }
}
```

An override replaces the store's value for every read inside the subtree or block.
Writes inside go to the override, never to the real store.

### persist

```vex
let settings = Store(Settings(), persist: "settings")   // Settings: Codable
```

Loads synchronously on first read from `Preferences`, saves in the background after
each change (coalesced to once per frame). Secrets don't belong here; use
`SecureStorage`.

## Performance model

Targets for the implementation, measured on the headless backend (U-216) and on device:

| Case | Target |
|---|---|
| `Live` update of one label | No allocations, no `body`, one native setter call |
| `Watch` update | Allocations only for the block's views; diff only inside the block |
| Write with no readers | Version bump only, under 50 ns |
| `Computed` whose result is unchanged | Readers untouched |
| One row changed in a 10,000-row `List` of `Pure` rows | O(1) row bodies run |
| N writes in one event | One flush, one frame |

How:

- **Versions, not listener closures.** Each source keeps a version counter and a small
  inline array of subscriber scope ids. A scope stores `(source, version)` pairs from
  its last run; re-tracking reuses the array. No closure is allocated per subscription.
- **Dirty propagation is push, recomputation is pull.** Writes walk subscriber lists
  marking dirty; nothing recomputes until the frame flush reads it.
- **Equality cutoff everywhere**: `State`/`Store` writes of an equal value, `Computed`
  results, `select` slices and `Pure` fields all stop propagation.
- **Ordered flush.** Dirty scopes run in tree order once per frame; a scope removed by
  its parent's rebuild is dropped before it runs.
- **Leaf fast path.** `Live` skips the view-tree diff entirely and calls native
  property setters only for properties that changed.
- **Scopes free themselves.** When a view leaves the tree, its scopes unsubscribe;
  unread `KeyedStore` and `AsyncStore` entries are released.
- **Per isolate.** Stores are top-level values, and Vex gives each isolate its own
  copy, so the UI isolate needs no locks. Heavy derivations run in another isolate
  from an effect and write the result back.

## Compared with existing approaches

| | setState | Provider | Riverpod | BLoC | SwiftUI `@Observable` | Compose | `package:ui/state` |
|---|---|---|---|---|---|---|---|
| Rebuild unit | Subtree | Widget that watches | Widget that watches | `BlocBuilder` | View body | Recomposition scope | `Watch` block, `Live` leaf |
| Rebuild without diff | No | No | No | No | No | No | Yes (`Live`) |
| Slice selection | No | `select` | `select` | `BlocSelector`, `buildWhen` | Per property | Per state object | `select`, `Computed` |
| Derived, cached values | No | `ProxyProvider` | Providers | Manual | Computed properties (uncached) | `derivedStateOf` | `Computed` |
| Async values | Manual | `FutureProvider` | `FutureProvider`, `AsyncValue` | Manual | Manual | Manual | `AsyncStore`, `Loadable` |
| Keyed, auto-freed | No | No | `family`, `autoDispose` | No | No | No | `KeyedStore` |
| Event log, time travel | No | No | No | Events, `BlocObserver` | No | No | `EventStore`, DevTools |
| Test overrides | n/a | Wrap in providers | `ProviderScope(overrides:)` | Mock blocs | Manual | Manual | `override` |
| Wrapping the app | No | `MultiProvider` | `ProviderScope` | `BlocProvider` | `.environment` | No | No |
| Code generation | No | No | Often | No | Macro | Compiler plugin | No |
| Persistence | Manual | Manual | Manual | `hydrated_bloc` | `@AppStorage` | Manual | `persist:` |
| Ships with the framework | Yes | No | No | No | Yes | Yes | Yes |

The headline: one built-in system that covers what Flutter developers combine three
packages for, with finer updates than any of them (`Live` touches one native view
without a diff), no app wrapper, no code generation, and no annotations.

## Rejected alternatives

- **Making default `State` granular.** It would change the mental model people bring
  from Flutter and React, and make simple apps harder to reason about. Granularity is
  one import away when it matters.
- **Compiler-driven fine-grained tracking (SolidJS-style compiled templates).**
  Violates the rule that the compiler knows nothing about UI ([architecture](https://github.com/vex-language/vex-lang/blob/main/docs/design/architecture.md)).
- **Property-level `live { }` values (`Text(live { ... })`).** Needs overloading or a
  second initializer for every widget; `Live { }` leaf scopes give the same result.
- **Field-level tracking in `Observable` via key paths.** Vex has no key paths; `select`
  covers the need without new language features.
- **Wrapping the app in a provider scope.** Top-level `let` stores are lazy and
  per-isolate already; overrides cover tests and previews.

## Open questions

- Whether `Live` should support a short list of containers (`Row` of leaves) later.
- Whether `EventStore` time travel ships in 1.0 or after.
- Names: `Live` and `Watch` are short and read well; `Pure` could be `Skippable`.

## Backlog

- Core: U-203 (`State<T>`, `Binding<T>`), U-204 (frame scheduler).
- `package:ui/state`: U-701 to U-712, from the core hooks to the benchmarks for the
  performance targets above.
- DevTools views of the dependency graph, rebuild counts and event log: U-1009.
