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
- its effects and tasks (U-207), its environment (U-208) and its layout results (U-106).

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
- Keys are unique among siblings. A duplicate is a debug-build error naming both views and their `.vx` lines (U-219).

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
