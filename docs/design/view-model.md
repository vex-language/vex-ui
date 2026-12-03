# View model

Status: proposed (2026-12-03). U-103.

What a view is, how the framework tells the kinds of views apart, how a view keeps its place in the tree from one update to the next, and the rules `body` follows. The [render pipeline](render-pipeline.md) (U-105) turns this model into native views; the [state model](state.md) (U-104) says how state attaches to it. Names follow the [API conventions](conventions.md).

The model was checked with a spike on the `spike/core` branch: a headless renderer, keyed children and state kept across rebuilds, with 11 tests passing on the compiler at `VEX_COMMIT`.

## Views

```swift
pub interface View {
    fn body() -> View
}
```

A view is a struct that implements `View`. It describes part of the screen: its public fields are its inputs, and `body` returns the views it is made of.

```swift
struct TaskRow: View {
    task: Task
    onToggle: fn()

    fn body() -> View => Row(spacing: 12) {
        Button(if task.done { "Undo" } else { "Done" }, action: onToggle)
        Text(task.title)
    }
}
```

Views are cheap, short-lived values. A parent creates its children anew every time its `body` runs, and the framework compares them with the previous ones and throws them away. Anything that has to last, such as state, a running task or a native view, belongs to the view's *element*, not to the view.

### Primitive views and composed views

There are two kinds of view:

- **Primitive views** are the ones the framework draws: `Text`, `Button`, `Column`, `Image`, the wrappers that modifiers return, and the rest of the built-in set. Each maps to a native view or to a layout. Layout primitives (`Column`, `Row`, `Stack`, `Spacer`, padding, frames) have no native view of their own; a plain container is created only when something needs one (U-105, U-106).
- **Composed views** are everything else, including every view an app writes. They are drawn by resolving `body` until only primitives remain.

```swift
pub sealed interface Primitive: View {}

pub struct Text: Primitive {
    pub content: string
    // ...
    pub fn body() -> View => self
}
```

The renderer asks `view as? Primitive` and then matches on the primitive types. Because the interface is sealed, the compiler checks that the renderer handles every primitive, with no fallback arm, so a new primitive can't be forgotten in a backend.

A primitive's `body` returns the view itself and is never called by the renderer. `Primitive` gives that default once (V-196), so no primitive writes it.

Alternatives:

| Option | Why not chosen |
|---|---|
| An open `Leaf` interface tested with `is` | Works, but the renderer's `match` needs a fallback arm, so a primitive missing from a backend is found at run time, not by the compiler. |
| Primitives return `self` from `body`, tested with `===` | The renderer must call `body` to find out, which builds a composed view's whole subtree just to learn it isn't a primitive. |

### Primitives from outside the framework

A sealed interface can only be implemented in its own module, so packages can't add primitives. Native views from packages (maps, web views, a camera preview) and from apps go through one open primitive, `PlatformView` (U-1101), which names a factory each platform registers with these operations: create, set (a property), event, destroy, plus measure (U-108). Everything else a package needs is a composed view.

### Modifiers

A modifier returns a wrapper primitive around the view it is called on:

```swift
pub extension View {
    fn padding(amount: float = 16) -> View => Padding(content: self, amount: amount)
}
```

`Text("Hi").padding(8).background(.surface)` is `Background(Padding(Text))`. Wrappers are primitives, so they are diffed like any other; the render pipeline folds most of them into properties of the native view they wrap rather than creating views for them.

## Elements

An *element* is the framework's record of one place in the tree. It lives from the moment a view first appears at that place until the place goes away, across any number of updates, and holds:

- the current view at that place;
- the view's state (U-104);
- its child elements;
- the id of its top-level native view, if it has one (an element owns zero or one);
- its effects and tasks (see Lifecycle effects), its environment (U-208) and its layout results (U-106).

Elements are internal: apps never see them. Package hooks reach them through the state model's tracking scopes.

### Identity

When a parent's `body` runs again, each new child view is matched to an existing element. A new view and an element match when they are at the same place:

1. **Same type.** The view's dynamic type equals the type of the element's current view (V-198 gives a type id that can be compared and hashed).
2. **Same key**, when the view has one.
3. **Same position** among its siblings, for views without a key.

A match *updates* the element: the new view replaces the old one, state moves across, and the element's subtree is updated in turn. No match means the old element is *unmounted* (its subtree, state, tasks and native views go) and a new one is *mounted*.

### Keys

A key says which item a view stands for when items can be inserted, removed or reordered. Keys come from the app, never from an index:

```swift
Column {
    Header()
    ForEach(tasks, id: fn(task) => task.id) { task in
        TaskRow(task: task)
    }
}

ProfileCard(user: user).id(user.id)     // a new element whenever the user changes
```

- `ForEach(items, id:, row)` turns a list of items into keyed children: each child's key is `id(item)`, a `Hashable` value stored as V-198's type-erased hashable. When items move, their elements, with their state, move with them.
- `.id(value)` gives a single view a key. Changing the value replaces the element, which is the way to reset a view's state on purpose.
- `.id(value)` on a `Group` or `ForEach` keys each of its children by the pair of that value and the child's own key, or its index when it has none.
- Keys are unique among siblings. A duplicate is a debug-build error naming both views and their `.vx` lines, the `ForEach`'s line for its rows (U-219).

### Conditional and repeated children

A builder block produces a flat list of children, so an `if` that leaves out a child moves the positions of the siblings after it:

```swift
Column {
    if showBanner { Banner() }
    Text("Name")
    TextField("Name", text: name)
}
```

Here the `Text` and `TextField` keep their elements when the banner comes and goes, because matching uses the type too: a `Text` only matches a `Text`. A sibling of the *same* type as the one that appeared would shift onto the wrong element. Views in that position that hold state are given a key with `.id(...)`. The debug build warns when a child of the same type as its neighbours appears or disappears between updates and they hold state (U-219).

Lists of children made from data always use `ForEach`. A `for` loop in a builder block makes unkeyed children, which is right for fixed content and wrong for data that changes.

Alternative: the compiler could give each child of a builder block a hidden key from its place in the source, so an `if` never shifts its siblings. That would need the compiler to know what a builder block is for, which the architecture rules out, so it isn't proposed.

### Group and EmptyView

- `Group { ... }` collects children without adding a view or a layout of its own; its children take part in their parent's layout as if written there, and a modifier on the group applies to each of them.
- `EmptyView()` is a view that shows nothing and takes no space, for a `body` that sometimes has nothing to show.

## body

`body` describes the view; it doesn't do things. The framework relies on these rules:

- It runs on the main thread, when the view first appears and again whenever something it read changes, as often as the framework needs. It may run when nothing changed.
- It has no side effects. Writing state during `body` is a debug-build error; work belongs in actions and effects.
- It doesn't throw and doesn't `await`. A view that loads something shows its current state and starts the work in an effect (U-207).
- It reads its inputs, its state and its environment (U-208), and nothing else that changes: a global variable read in `body` doesn't make the view update when it changes, unless it is a state store from `package:ui/state`.
- It returns quickly. Expensive values are computed outside `body` or cached in derived state.

### When body runs

- A view's `body` runs when one of its state values changes, and then the bodies of its children run as their new views are matched. Core doesn't skip a child whose inputs are unchanged; the state package's `Pure` adds that where it pays (U-706).
- Updates from one event, or one frame of async work, are batched: each dirty element's `body` runs at most once per frame, parents before children, so a child its parent is about to remove never runs (U-204).

## Lifecycle effects

Status: proposed (2026-12-03), U-207. The names below need approval.

Work that starts when a view appears, stops when it goes, or follows a value is an *effect*, attached with a modifier. Effects belong to the element, so they last across rebuilds; the view only describes them.

```swift
struct Profile: View {
    userId: int
    user = State<Loadable<User>>(.loading)

    fn body() -> View => UserCard(user.value)
        .onAppear { analytics.log("profile shown") }
        .onDisappear { analytics.log("profile left") }
        .task(id: userId) {
            user.value = .loading
            if let u = try? await api.user(userId) {
                user.value = .loaded(u)
            }
        }
        .onChange(of: userId) { old, new in analytics.log("{old} -> {new}") }
}
```

| Modifier | Runs |
|---|---|
| `.onAppear(action: fn())` | once, after the commit of the frame that mounted the element |
| `.onDisappear(action: fn())` | once, after the commit of the frame that unmounted it, if it had appeared |
| `.task(id: AnyHashable? = nil, action: async fn())` | started where `onAppear` runs, as a task tied to the element; cancelled when the element is unmounted; after each frame in which `id` changed, compared by hash equality, the running task is cancelled and a new one started. Without an id it never restarts; any `Hashable` value converts to `AnyHashable` at the call: `.task(id: user.id) { ... }` |
| `.onChange<T: Equatable>(of: T, initial: bool = false, action: fn(T, T))` | with the old and the new value, after each frame in which `of` changed, compared with `==`; never on appear unless `initial`, which calls it once with the first value as both |

- **When.** The reconciler queues effects as it mounts, updates and unmounts elements; the renderer runs the queue right after it commits the frame's patch buffer, so an effect sees its view on screen. Nothing runs during `body` or during the diff: an effect that wrote state or started a task while siblings are being matched would run inside a reconcile that is still using its scratch lists.
- **Order.** Disappearances first, children before parents (the order they are unmounted); then changes, then appearances, parents before children (tree order). A modifier wraps the view it is called on, so in `Text("a").onAppear { A }.onAppear { B }` the outer `B` runs first.
- **Same frame.** An element mounted and unmounted before the queue runs neither appears nor disappears, and its task never starts. A change to an element unmounted before the queue runs is dropped.
- **State.** An effect may write state. Writes mark readers dirty and request the next frame; the frame that ran the effect is already committed.
- **The action that runs** is the one in the element's view when the queue runs, so it sees the values of the latest `body`.
- **Shutdown** unmounts the tree and runs the disappearances at once; a detached window (U-108) keeps its tree, so nothing disappears.
- **Wrappers.** Each effect is a primitive with one child and no native view or layout, so the renderer folds it away: its content takes part in its parent's layout as if written there. Adding or removing an effect around a view changes the element's type, which remounts it, as for any modifier.

Tasks follow the language's cancellation rules, and the framework adds nothing to them:

- Cancelling is done in the unmount path, children first, before the renderer frees the element's native ids. The task stops at its next `await` on a future or timer, which happens on the loop's next turn: so its `defer` blocks run after the frame's `onDisappear` actions, and after a restarted task has started. They still read the view's state, which the element no longer updates.
- Work between two awaits runs to its end; an `await` inside a `defer` returns at once, so cleanup there can't wait.
- Tasks the task started are cancelled with it.
- Cancelling a task that already finished does nothing, so removing a view whose task is done is always safe.
- Non-async code must not `run()` a cancelled future, which stops the program; check `isCancelled` first.

Alternatives:

| Option | Why not chosen |
|---|---|
| A separate generic method, `.taskFor<T: Equatable>(value)` | Two names for one idea; an optional `AnyHashable` id gives one method that covers both. |
| `.task { }.id(value)` instead of an id | Works today, but resets the state of the whole view, not only the task. |
| Effects on lifecycle events from the backend | Appear and disappear are tree changes the core already knows; the events doc gives lifecycle no event kinds. |
| Appear children first | Parents first matches the order elements are mounted, and lets a parent's appear set up what its children read. |

## The app

```swift
import "package:ui"

struct TodoApp: View {
    fn body() -> View => TaskList()
}

fn main() {
    app(TodoApp())
}
```

`app(root)` mounts the root view as the root element and hands control to the platform's run loop (U-209). The root is a view like any other; its state works the same way.

### App configuration

Status: proposed (2026-12-03), U-209. The names below need approval.

```swift
fn main() {
    app(TodoApp(), config: AppConfig(onError: fn(error, source) {
        crashes.record(error.message, where: source.view)
    }))
}
```

- `app(root: View, config: AppConfig = AppConfig())`. Settings that apply to the whole app and are given once go in `AppConfig`, a struct of fields with defaults, so a new setting is a new field and never a new parameter of `app`. Calling `app` again replaces both.
- `AppConfig.onError: (fn(Error, ErrorSource))?` receives uncaught errors from actions, effects and tasks, and in release builds the misuse the framework recovers from, such as duplicate keys ([error handling](errors.md)).

Alternatives:

| Option | Why not chosen |
|---|---|
| Parameters of `app` (`app(root, onError: ...)`) | Every new setting widens the entry point, and a configuration can't be built or tested apart from it. |
| A builder (`App(root).onError(...).run()`) | Two ways to start an app; a struct with defaults already reads as one call. |

### App phase

```swift
struct Editor: View {
    draft = State("")

    fn body() -> View => TextField("Notes", text: draft)
        .onPhaseChange { phase in
            if phase == .background { drafts.save(draft.value) }
        }
}
```

- `enum AppPhase { active, inactive, background }`: in front and taking input; in front but not taking input (a system alert, the app switcher); not visible, and possibly suspended soon.
- The backend reports the phase in every environment it sends ([platform contract](platform-contract.md)): `0` active, `1` inactive, `2` background. The phase in `vxui_attach` is the starting one and calls no handler; each `vxui_environment_changed` whose phase differs from the last one calls the handlers.
- `.onPhaseChange(action: fn(AppPhase) throws)` is an effect: its view registers when it appears and leaves when it disappears, and each change calls the handlers of the views shown, in the order they appeared, with the new phase. Writes request a frame like an event's.
- Reading the phase in `body`, so a view updates when it changes, belongs to the environment (U-208): the proposal is a `phase` value read from the environment next to the colour scheme and the rest, and `.onPhaseChange` stays as the way to run work on a change. Until it lands the phase lives in one internal hook, `phaseChanged(phase)` in core, which the environment calls when it takes over the platform environment; the two must agree before either is approved.

## Testing the model

The headless backend (U-216) prints the native tree, each line with the native kind, the view type that produced it, its properties and its frame (`label (Text) "Buy milk" 16,63 64x20`), and `debugTree` (U-105) prints the element tree with types and keys, so view tests can check what was mounted, updated and unmounted after an update. The spike's tests are the first cases: a counter that keeps its count when its parent rebuilds, keyed rows whose state follows a reorder, and a single dirty element rebuilding without its siblings.

## Language features used

- Interfaces, a sealed interface and `as?` with an exhaustive `match` for primitives; a sub-interface default for `body` and generic interface extension methods such as `.id(value)` (V-196, since e3575e5).
- Extensions of an interface for modifiers.
- Builder blocks with `if`, `for` and `...`; trailing blocks for `ForEach` rows.
- Structs with default fields and non-`pub` fields; generic structs (`ForEach<T, K: Hashable>`).
- `Hashable` keys.

## Language features missing

- **V-198**: a type id for an interface value's dynamic type, to match views by type; a type-erased `Hashable` to store keys in the non-generic element tree; and `is`/`as?` against a generic struct such as `ForEach` without type arguments. Without these, the spike matched types by parsing printed values and turned keys into strings.
- **V-199**: listing a struct's fields of a given interface type, so state fields move from the old view to the new one when an element is updated (see the state model).
