# API conventions

Status: proposed (2026-12-03). U-102.

These rules govern every public name in `package:ui` and the packages that ship with it. The other design docs and every API review (U-1301) follow them. Where a rule offers a choice that is still open, it is marked **Proposal** with the alternatives, so it can be approved or changed in review.

The examples use names from later design docs only to show a rule; those names are decided in their own docs.

## Goals

- **Reads like Vex.** An app should look like ordinary Vex code: structs, named arguments, trailing blocks, enums. Nothing the language can't express, and no second dialect for UI.
- **One obvious way.** For each job there is one spelling. Two APIs that do the same thing are a bug.
- **Checked by the compiler.** Choices are enums and types, not strings or flags checked at run time.
- **Small surface.** A new public name has to earn its place; a parameter with a default is better than a second type.

## Naming

- Types, interfaces and enums are `UpperCamelCase`: `Text`, `ScrollView`, `Binding`. Functions, methods, fields, parameters and enum cases are `lowerCamelCase`: `padding`, `isOn`, `.center`.
- Names are whole words. Abbreviations only where they are the common word: `id`, `url`, `min`, `max`. Acronyms are words: `Url`, `HttpClient`, `idFor`, not `URL` or `HTTPClient`.
- Booleans read as assertions: `isOn`, `isEnabled`, `showsIndicators`, `hidden`. A modifier that turns something on takes a `bool` defaulting to `true`: `.disabled()`, `.disabled(isSaving)`.
- Event handlers start with `on` and name the event in the present tense: `onTap`, `onSubmit`, `onAppear`, `onChange`.
- A method that returns a changed copy is named for the result, not the action: `color.opacity(0.5)`, `insets.adding(top: 8)`.
- A name doesn't repeat its type or module: `Text.size`, not `Text.textSize`; `Color`, not `UiColor`.
- No name is borrowed from another framework only because it is familiar there; each is chosen for what it means here.

## Views

- A view is a struct that implements `View`. Its public fields are its inputs; fields that only the framework uses are not `pub`, so other modules can neither set nor see them in the constructor.
- The constructor is the struct's own: arguments follow the field order, the first one positional when it is the view's subject (`Text("Hello")`, `Toggle("Wi-Fi", isOn: wifi)`), every other one named. Fields after the subject have defaults wherever a sensible one exists.
- A view never needs `init` blocks or factory functions to be created in its common form; `Text("Hello")` is the whole call.
- Views are values the framework compares and throws away. A view's fields describe what to show; work, state and resources live elsewhere (state in `State`, work in effects).

### Several forms of one view

Vex has no overloading, so a view with genuinely different ways of being made can't have two constructors.

**Proposal:** the common form is the struct's constructor, and each other form is a named `static fn` on the same type that returns it:

```swift
Image("logo")                                   // the common form: an asset
Image.url("https://example.com/a.png")
Image.bytes(data)

Button("Save") { save() }                       // a title and an action
Button.content(action: save) {                  // any views as its label
    Icon("tray")
    Text("Save")
}
```

- Static constructors take trailing blocks and builder blocks like any call.
- Each form has its own name, so the call says which one it is, and the compiler checks each form's arguments.
- The struct keeps one set of fields that covers every form; a form that doesn't use a field leaves its default.

Alternatives:

| Option | Why not chosen |
|---|---|
| One constructor with optional fields (`Image(asset: ..., url: ...)`) | Wrong combinations (both, or neither) only fail at run time. |
| An enum argument (`Image(.url("..."))`) | Fine when the choice is data that travels, such as an image source stored in a model; then the enum exists too and the static constructors are shorthands for it. As the only spelling it adds a level of nesting to every call. |
| Separate types (`AsyncImage`, `IconButton`) | More names for one idea, and modifiers that apply to all forms must be written for each type. |

## Modifiers

- A modifier is a method that an `extension View` adds, returning a `View`: `Text("Hi").padding(8).background(.surface)`. It wraps the view it is called on; it never changes it.
- Order is meaningful and kept: each modifier applies to the result of the ones before it.
- A modifier that only makes sense for one kind of view is a method of that view's struct, returning that struct, so the compiler rejects it elsewhere: `Text("Hi").lineLimit(2)`.
- A modifier's subject is its first, positional parameter; the rest are named: `.padding(8)`, `.padding(horizontal: 16)`, `.shadow(radius: 4, y: 2)`.
- Forms of one modifier follow the rule for views: the common form is the method; other forms are separate methods with distinct names, never one method with optional parameters that fight (`.padding(8)` and `.paddingEdges(top: 8)`, not `.padding(all: 8, top: 4)`).

## Children and content

- A view with any number of children takes them as its last field, `children: [View]`, filled by a builder block: `Column(spacing: 8) { ... }`.
- A view that holds exactly one child takes it as a positional `View` field, `Card(content)`, since a builder block always makes a list.
- A view that builds content only when it is needed (a sheet, the next screen, a list row) takes a function: `content: fn() -> View`, or `row: fn(T) -> View`. A trailing block passes it.
- Builder blocks are the only way to list children; there is no separate list type for views.

## Actions and callbacks

- An action is a closure. One that takes nothing and returns nothing is `fn()`; one that receives a value is `fn(T)`; one that does async work is `async fn()`, and the framework runs it as a task tied to the view.
- An action is the last field or parameter wherever it can be, so it is written as a trailing block: `Button("Add") { count.value += 1 }`.
- Callbacks fire on the main thread, during event handling. Writes to state inside them are batched into one update.
- A method torn off a struct is a valid action: `Button("Save", action: model.save)`.

## State and bindings

- A control that changes a value takes a `Binding<T>`, never a value and a setter pair. Its parameter is named for what it holds: `isOn`, `text`, `selection`, `value`.
- Every state container implements `Binding<T>`, so `State`, the stores of `package:ui/state` and derived bindings all work wherever a binding is expected.
- A control that only shows a value takes the plain value.

## Identity

- Items in a dynamic collection are identified by a key the app gives: `id: fn(T) -> K` with `K: Hashable`. The key is stable across updates; an index is never used as a key by default.
- A single view that needs explicit identity uses `.id(value)`.

## Values and units

- Lengths are `float`, in points on iOS and density-independent pixels on Android, with no unit in the name.
- Durations are `datetime.Duration` from `vex:datetime`. Moments are `datetime.DateTime`.
- Angles are `float` radians, named `radians` or `angle`; a modifier that takes degrees says so in its parameter name: `.rotation(degrees: 90)`.
- Colours are `Color`. Alignment, edges and axes are enums.
- Absence is `nil` with an optional type, never a sentinel such as `-1` or `""`, with one temporary exception until optional strings pack into 16 bytes: `Font.family` is `""` for the system font, since `string?` would push `Font` past 64 bytes.
- Public value-like types are all-`let` value structs (64 bytes or less, numbers, bools, strings, payload-less enums and nested value structs), changed through `copy(...)`, as in `font.copy(weight: .bold)`. Mutable state lives in `State` or the state package's tracked values, never in shared structs, since copies of any other struct share one object. A type that can't fit, such as one holding a closure or a list, is still all-`let`.

## Choices

- A closed set of choices is an enum with lowercase cases, written with the `.case` shorthand: `.font(.title)`, `alignment: .leading`.
- A choice that carries data is an enum case with values: `.height(240)`, `.spring(response: 0.4, damping: 0.8)`.
- A set of choices that apps extend is a struct with static members instead, so other modules can add more: `Color.accent`, `Font.title`.
- Leading and trailing, never left and right, for anything that flips in right-to-left layouts. Left and right only where the direction is physical (a swipe, a drag).

## Errors

- `body` never throws. Work that can fail runs in an action or an effect, which may be `async` and may throw; the view shows the result through state.
- A function that can fail for reasons the app should handle throws. Wrong use of the API (a negative spacing, a duplicate key) stops the program in debug builds with a message that names the view and its `.vx` line, and is ignored in release builds where it can be (U-111).
- Error types are enums or structs, not strings.

## Modules

| Module | Holds |
|---|---|
| `package:ui` | Views, modifiers, `State`, `Binding`, effects, environment, layout, the app entry point |
| `package:ui/state` | Shared and finer-grained state ([state model](state.md)) |
| `package:ui/testing` | The view tester and test helpers |

A new module is added when a group of names is optional for most apps; everything most apps need is in `package:ui`.

App code imports these modules and uses their names without a prefix: `import "package:ui"` gives `Column`, `Text`, `State` and `Color.primary` as they are. Every public name is therefore chosen to read well alone and not to depend on its module for meaning. A name that is also a built-in name of the language, such as `Set` or `Future`, always means the built-in when written alone, so the framework avoids those names. The prefixed form, `ui.Text`, still works where two imports give the same name.

## Visibility

- Everything an app uses is `pub`. Everything else is not, including fields of public structs that only the framework reads.
- Hooks meant for package authors, such as the tracking scopes of the state model, are `pub` and documented as being for packages; apps never need them.

## Documentation

- Every public declaration has a `///` doc comment: functions start with a third-person verb (`/// Returns the size that fits [proposal].`), types and fields with a noun phrase (`/// A view that shows read-only text.`), identifiers in square brackets.
- The first sentence stands alone as a summary. Further lines only say what the code doesn't.
- APIs are explained on their own terms, without naming other frameworks.

## Stability

- Before 1.0 any name can change, through the design doc that owns it.
- From 1.0, a public name is removed only in a major release, after at least one minor release in which it is deprecated with its replacement named (U-1302).

## Language features used

- Structs with defaults, positional first arguments and named arguments; non-`pub` fields kept out of other modules' constructors.
- Interfaces, `extension View` for modifiers, including generic ones such as `.onChange(of:)` (V-196, in the compiler since e3575e5), generic interfaces with properties (`Binding<T>`).
- Static functions as named constructors, taking trailing and builder blocks.
- Trailing blocks, builder blocks, closures and method tear-offs.
- Enums with and without values, `.case` shorthand, `Hashable` and `Equatable`.
- Optionals, `throws`, `async`, modules and `pub`.

## Language features missing

- **Deprecation.** A way to mark a declaration deprecated with a message naming its replacement, reported as a warning at each use, for the 1.0 stability rule (U-1302). Filed as V-197.
