# Error handling

Status: proposed (2026-12-03). U-111.

What happens when something goes wrong in an app: an error the app throws, a mistake in how it uses the framework, and a runtime error that stops the program. Each kind is reported where the developer will see it, with the `.vx` line, and release builds behave predictably for users.

## Three kinds of error

| Kind | Examples | Can the app go on? |
|---|---|---|
| **Thrown errors** | A request fails, a file is missing, JSON doesn't parse | Yes: they are values the app handles |
| **Misuse of the framework** | Duplicate keys, state written during `body`, an update loop, a `PlatformView` that returns no view | In release builds, usually; in debug builds, it stops with a clear message |
| **Runtime errors** | An index out of range, division by zero, a failed `assert`, `panic` | No: the language stops the program |

## Thrown errors

Vex errors are values passed up with `try`. `body` can't throw (view model), so every error starts in an action or an effect:

```swift
struct Profile: View {
    user = State<Loadable<User>>(.loading)

    fn body() -> View => match user.value {
        loading => ProgressView()
        loaded(u) => UserCard(user: u)
        failed(message) => ErrorMessage(message) { reload() }
    }
}
```

- An action or effect may be `throws` or `async fn() throws`. An error it doesn't catch reaches the framework.
- An uncaught error from an action or effect is reported, not fatal: in debug builds it is printed with its trace and shown in DevTools (U-1008); in every build it goes to the app's error handler, if it has set one, and the app goes on.
- The app's error handler is set once at start-up, in the app configuration (U-209): `onError: fn(Error, ErrorSource)`, called with the error and its source, which says which view and which action or effect raised it. This is where an app sends errors to its crash reporting.
- The framework never shows an error UI of its own for a thrown error in release builds: what the user sees is the app's choice, made through state.

### The error source

Status: proposed (2026-12-03), U-209. The names need approval.

```swift
pub enum ErrorSource {
    action(view: string)        // an event handler, such as a button's action, or the task it started
    task(view: string)          // a task of .task
    appear(view: string)        // .onAppear
    disappear(view: string)     // .onDisappear
    change(view: string)        // .onChange
    phaseChange(view: string)   // .onPhaseChange
    body(view: string)          // a view's body: a mistake the framework works around in release builds

    pub get view -> string
}
```

- `view` is the type name of the nearest composed view at or above the element that ran the code: the view whose `body` attached the handler or effect, such as `Profile`, not `Button`. It prints as `onAppear of Profile`.
- `body` is used in release builds for misuse the framework recovers from in what a `body` gave, such as duplicate keys among the children of a `Column` in `Profile`'s body, which prints as `body of Profile`; debug builds stop instead (below). A runtime error in a `body` doesn't use it: the program is ending, so it goes to the fatal error hook instead (below), never to `onError`.
- Actions, effect actions and tasks are typed `throws` (`fn() throws`, `async fn() throws`, `fn(T, T) throws`), and a plain closure is accepted wherever one is expected. A sync action is called inside `try ... catch`; an async one runs inside a wrapper task that awaits it and catches, so an error after an `await` is caught too.
- A cancelled task stops without an error, so nothing is reported for it.
- In debug builds each error is also printed to standard error as `error in onAppear of Profile: <message>`; with no handler set, that is all that happens. The trace and DevTools follow with U-1008.

## Misuse of the framework

Wrong use that the compiler can't catch is checked at run time:

| Check | Debug build | Release build |
|---|---|---|
| Duplicate keys among siblings | Stops, naming both views and their lines | Keeps every child: the first with a key keeps its element and state, each later duplicate mounts as a new element, so no content disappears. Reports to the error handler once per parent per frame in which its children change, with the duplicate-key message and `.body` of the view that gave them |
| State written during `body` | Stops, naming the view, the state and where it was created | Applies the write in the next frame |
| A view holds another view's state in a `State` field | Stops, naming both views, the fields' positions and where the state was created | Nothing; the child takes the state over |
| An element scheduled more than 30 frames in a row without settling | Stops, naming the element and the states that keep changing | Same: an endless update loop would freeze the app |
| A same-typed sibling with state appears or disappears without a key | Warning in the log and DevTools | Nothing |
| `PlatformView` factory returns no view, or a layout returns a negative size | Stops, naming the view | Draws nothing in its place, reports to the error handler |
| A patch operation the backend can't apply (a framework bug) | Stops, with the operation and the element | Stops: the native tree no longer matches the element tree |

- "Stops" in debug builds means a runtime error with a message that names the view by its type and the `.vx` line where it was created, followed by the stack trace the language prints, so it goes through the same path as runtime errors (below).
- Views and states record where they were created in an internal `origin: SourceLocation = #callerLocation` field, which the app can't pass; each site is one object made when compiling, so recording it allocates nothing. The framework's primitive views, `ForEach` and `State` record it. `.id(...)` records its caller's line in an internal parameter, `internal at: SourceLocation = #callerLocation`, which the app can't pass either. A row of a `ForEach` is named by the `ForEach`'s line, a view keyed by `.id(...)` by that call's line, and any other view by its own. Composed views that aren't keyed, and views made by `Button.content` and `Image.url`, have no site of their own, so messages name them by type and path.
- Messages say what to change, in the style of the compiler's. The release report of a duplicate key carries the same message:

  ```
  duplicate key 1 among the children of Tasks > Column (lib/tasks.vx:12:29): TaskRow in ForEach at lib/tasks.vx:13:9 (child 2) and TaskRow in ForEach at lib/tasks.vx:13:9 (child 3); keys must be unique among siblings, such as an item's id
  state field 1 of Counter (created at lib/counter.vx:4:13) was written during the body of Counter (Screen > Counter); body must not change state, so write it in an action or an effect
  Taker holds state field 2 of Giver (created at lib/giver.vx:6:13) in a State<int> field (its state field 1); pass it to Taker as a Binding<int>, not a State<int>
  ```
- Each check exists only when it costs nothing in release builds or prevents corruption. The list grows with the framework; every new check is added to this table.

## Runtime errors

A runtime error stops the program: the language prints the message and the stack trace, and exits with code 1. Vex has no way to catch one and go on, and the framework doesn't try: after an index out of range in `body`, the element tree is half-built, so continuing would show a screen that doesn't match the app's state.

What the framework does around it:

- **In every build**, `app(...)` registers the runtime's fatal error hook, `os.onFatalError` (V-517). When a runtime error stops the program while a view's `body` runs, the hook prints the path of that view before the language's message and trace:

  ```
  while building Screen > Column > Broken
  error: index 3 is out of range for a list of length 1
   --> lib/screen.vx:7
    at Broken.body (lib/screen.vx:7)
  ```

  The exit status is unchanged. The hook belongs to the main isolate, which runs the views. An app's own `os.onFatalError` hooks are added beside it: every hook of the isolate runs once, newest first.
- **During development** (`vex run` on a device or simulator, U-1004), the device's output is streamed to the terminal, so the message and trace appear where the developer ran the command, with `.vx` lines. The command then offers to restart the app. With hot reload (U-1005), fixing the code and reloading restarts it.
- **In debug builds on the device**, a native error screen replaces the app's window for the moment before it exits, showing the message, the first lines of the trace and the view whose `body` or action was running, so a developer testing away from the terminal sees what happened. This uses the runtime's fatal error hook (V-517).
- **In release builds**, the program exits as any crashed app does. The message, trace and the current view are written where crash reporting can collect them (U-1011), through the same hook.

## Where errors are reported

| Build | Thrown, uncaught | Misuse | Runtime error |
|---|---|---|---|
| `vex run` (debug) | Terminal and DevTools, then the app's handler | Stops with the misuse message | Terminal, then the device's error screen |
| Debug build on a device | Device log and DevTools, then the app's handler | Stops with the misuse message | Device's error screen |
| Release | The app's handler | Recovered where possible, reported to the handler | Crash report |
| View tests | Fails the test with the error and the view | Fails the test with the misuse message | Fails the test (the runner reports the runtime error) |

## Language features used

- `throws`, typed errors with `throws(E)`, `try`, `try?` and `catch`.
- Enums with values for loading states; `match` in `body`.
- Runtime errors with stack traces in debug builds, `assert` and `panic`.
- The fatal error hook, `os.onFatalError` (V-517), which adds a hook beside the others.
- Caller locations: `SourceLocation` and `#callerLocation` (V-821, V-824), internal fields that aren't initializer parameters outside the package (V-825), and internal parameters with defaults.

## Language features missing

- **Release traces: V-518.** Plain builds record return addresses at a fatal error; `vex build --symbols` writes a `.vxsym` map and `vex symbolize` turns addresses back into `.vx` lines. The framework's release build keeps the `.vxsym` file and its crash reporting uploads it (U-1011), as for any native app's symbols.
