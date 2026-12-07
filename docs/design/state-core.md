# State model: core

Status: proposed (2026-12-03). U-104.

How a view holds values that change, how a change reaches the screen, and the hooks that `package:ui/state` builds on. This doc settles the core part of the [state model draft](state.md): `State<T>`, `Binding<T>`, the scheduler and the hooks. The draft's `package:ui/state` primitives (stores, derived values, `Watch`, `Live`, `Pure` and the rest) stay in that draft until Phase 7 and are reviewed there. Elements and `body` are defined in the [view model](view-model.md).

## Local state

```swift
import "package:ui"

struct Counter: View {
    count = State(0)

    fn body() -> View => Column(spacing: 12) {
        Text("Count: {count.value}")
        Button("Add") { count.value += 1 }
    }
}
```

- A view declares its state as fields of type `State<T>`, with the starting value as the default.
- `count.value` reads the value; assigning `count.value` changes it and schedules the views that read it to update.
- The state belongs to the view's element (see the view model), not to the view struct. When the parent's `body` creates a new `Counter`, its `count` field is a new `State(0)`, and the framework replaces it with the element's existing state before the new view's `body` runs. The value survives every rebuild of the parent and ends when the element is unmounted.

### How state moves to the new view

`State<T>` is a handle to a shared box that holds the value and its version:

```swift
pub struct State<T>: Binding<T> {
    box: StateBox<T>
    // ...
}
```

When an element is updated, the framework lists the `State` fields of the old view and of the new one, in declaration order, and points each new handle at the old handle's box. Listing a struct's fields of a given type is V-199, derived by the compiler the way `Equatable` and `Codable` walk fields, and required by `View`, so a view can't leave a state field out. The handle the parent created is thrown away with its starting value.

Rules that follow:

- The starting value is used once, when the element is mounted. Changing the default in the parent's code doesn't change state that already exists; giving the view a new `.id(...)` does (view model, Keys).
- The starting value is evaluated every time the parent creates the view, then dropped. It should be cheap; a costly one goes in an effect that fills the state when the view appears.
- A state field's position among the view's state fields is its identity. Reordering or inserting state fields is a code change, applied by hot reload as a restart of that view's state (U-1005).

### State and references

Structs and lists in Vex are shared references, so changing a value *inside* a state doesn't assign the state:

```swift
tasks.value.push(task)          // the list changes, but nothing is scheduled
```

There are two correct ways:

```swift
tasks.value = [...tasks.value, task]       // assign a new value
tasks.update { it.push(task) }             // change it in place, then schedule
```

`update` runs the closure on the current value and then marks the state changed, whatever the closure did. The view tester and the debug build can't see a change made without either; the docs for `State` lead with this rule, and the debug build's state view in DevTools shows the version of each state so a missed update is visible (U-1009).

### Writes of an equal value

`State<T>` puts no constraint on `T`, so it can't compare values: every assignment schedules an update, even of an equal value. The cost is one `body` run that produces no patches, since the diff finds nothing changed. Equality cutoff, where an equal write stops propagation, belongs to the state package's stores and derived values, which constrain their types (state draft, Performance model).

Alternative: `State<T: Equatable>`. Rejected for core, because it would forbid state holding closures or structs that don't list `Equatable`, for a saving the diff already mostly makes.

## Bindings

```swift
pub interface Binding<T> {
    get value -> T
    set value(v: T)
}
```

A control that changes a value takes a `Binding<T>`, so the value lives with whoever owns it and the control reads and writes it there:

```swift
struct Settings: View {
    wifi = State(true)
    fn body() -> View => Toggle("Wi-Fi", isOn: wifi)
}
```

- `State<T>` is a `Binding<T>`, and so is every store in `package:ui/state`.
- Reading a binding's value inside `body` is a read of the state behind it, so the view that reads it updates when it changes, wherever the binding was passed.
- A binding to part of a value, such as one field of a struct in state, is made with `field`, which copies the struct with the field changed:

  ```swift
  Toggle("Done", isOn: task.field(get: fn(t) => t.done, set: fn(t, v) => t.copy(done: v)))
  ```

- `constant(value)` is a binding that never changes, for previews and tests.

`field` is a generic method added to the `Binding` interface (V-196).

### Passing state to a child

A parent passes its state to a child as a `Binding<T>`, never as a field of type `State<T>`:

```swift
struct Stepper: View {
    count: Binding<int>                  // not State<int>
    fn body() -> View => Button("+") { count.value += 1 }
}

struct Screen: View {
    count = State(0)
    fn body() -> View => Stepper(count: count)
}
```

A `State` field is the view's own state: it is listed by `fields()`, so on every update the child's element points it at the storage it held before. Given the parent's state, the child would take that state over, and a parent that passes a different state later would find its own state sharing the child's old storage.

Each state's storage remembers the element that mounted it. A view mounted with another element's state in a `State` field stops the program, and so does an update that hands a child another element's state:

```
Stepper holds state field 1 of Screen (created at lib/screen.vx:5:13) in a State<int> field (its state field 1); pass it to Stepper as a Binding<int>, not a State<int>
```

`fields()` lists values without their names, so the message names the fields by their position among the view's state fields, and the state by the line that created it, which a `State` records in an internal field defaulting to `#callerLocation`. The check is meant for debug builds only (see [errors](errors.md)), but it runs in every build until the language can tell them apart (below).

## From a write to the screen

1. **Write.** Assigning a state's value (or `update`) stores it, increases the box's version and marks every element that read the state during its last `body` as dirty.
2. **Batch.** Dirty elements wait in the scheduler's queue. Any number of writes in one event handler, or in one turn of async work, produce one update.
3. **Flush.** Once per frame, before layout, the scheduler runs the `body` of each dirty element, parents before children. An element whose parent unmounts it in the same flush is dropped without running. An element already updated because its parent rebuilt it is not run twice.
4. **Diff and patch.** Each rebuilt subtree is matched and diffed, and the changes go to the platform layer as patch operations ([render pipeline](render-pipeline.md)).

- Writes during a flush, such as from an effect that runs on mount, go to the next frame, not the current one; the debug build stops a flush that schedules the same element more than a set number of frames in a row, naming it, to catch update loops.
- The flush runs on the main thread, driven by the platform's frame callback (U-107). The headless backend flushes when the view tester pumps a frame (U-217).

### Which views update

Dependencies are recorded by reading, not by ownership:

- While a `body` runs, the element is the current tracking scope. Every state read in it, directly or through a binding, records the element as a reader, with the version it saw.
- A write marks the readers recorded since their last run. An element that stopped reading a state stops being marked by it after its next run.
- A view that owns a state but never reads it in `body` (only in an action) is not updated by changes to it.

This is the same machinery the state package uses for its finer scopes; core uses only one scope per element.

## Async work and isolates

- State is touched only on the main isolate. An action or effect that awaits resumes on the main isolate, and its writes are batched like an event's.
- Work on another isolate sends its result back over a channel, and the main isolate writes it to state.
- Effects that start, cancel and restart work when a view appears, disappears or a value changes are U-207; they write to state like any other code.

## Hooks for the state package

These are internal to the framework for 1.0, and apps never use them. Their names and signatures are in the [render pipeline](render-pipeline.md), built on this model:

| Hook | What it does |
|---|---|
| Source | Anything with a version and a list of readers. `StateBox` is one; the state package's stores and derived values are others. |
| Tracking scope | Records the sources read while it is current. Each element's `body` is one; the state package creates smaller ones. |
| Mark dirty | A source's write marks its readers; the scheduler queues their elements or scopes for the next flush. |
| Leaf patch | A scope that produces one primitive view hands the new view to the renderer, which updates that native view's changed properties without a diff. |
| Skip check | Before running a child's `body`, the renderer asks whether it may be skipped. Core always answers no. |

## Testing

- `ViewTester` (U-217) taps, types, pumps a frame and prints the tree, so a test sees exactly what one write changed.
- The headless backend counts `body` runs and patch operations per flush, so tests can check that a write updated only what read it.
- The spike's tests are the first cases: a counter keeps its count when its parent rebuilds; one tap rebuilds one element.

## Alternatives considered

| Option | Verdict |
|---|---|
| **State fields carried by V-199 (proposed)** | The plain `count = State(0)` field, with no extra declarations. Needs V-199 in the compiler. |
| State created by a call in `body` (`let count = state(0)`), stored on the element by call order | Works with today's compiler and on the root view. But the order of calls is the identity, so a call inside an `if` or a loop silently swaps values; that rule has to be taught and checked. Kept as the fallback if V-199 can't be built, not offered alongside. |
| Each view lists its state (`fn states() -> [AnyState] => [count]`) | Works today, but a field left out of the list resets without warning on every rebuild. |
| `State(...)` as a field default that registers with whatever is being built | Looks like the proposed form, but the state lands on the parent: a change rebuilds the parent, a child that comes and goes shifts the others' state, and on the root view nothing owns it. Rejected. |

## Language features used

- Generic structs and interfaces with getters and setters (`State<T>`, `Binding<T>`).
- Structs as shared references, for the box that several handles point at.
- Closures and trailing blocks (`update { }`), `copy` for field bindings, and a generic method added to `Binding` for `field` (V-196).
- Top-level variables for the scheduler, one per isolate.
- Async functions and isolates for work off the main thread.

## Language features missing

- **V-199**: listing a struct's fields whose type implements an interface, derived by the compiler and required by `View`. It is what lets a plain `State` field survive a parent rebuild. Without it, core falls back to state created by calls in `body`.
- **A build mode constant**: code can test `os.target`, but not whether it is built with `--debug`, so checks meant for debug builds, such as a state passed in a `State` field, run in release builds too. Their cost is one owner per state and one listing of a view's state fields when it is mounted.
