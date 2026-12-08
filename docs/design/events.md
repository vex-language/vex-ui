# Event model

Status: proposed (2026-12-03). U-107.

How a touch, a keystroke or a system change becomes a handler run, a state write and a new frame; where handlers run and how async handlers live; how the Vex event loop runs inside the platform's run loop; and how text fields, gestures and tests fit in. The record format and the threading rules are the [platform contract](platform-contract.md)'s (U-108); the patch side is the [render pipeline](render-pipeline.md)'s (U-105). Choices still open are marked **Proposal**.

## From a native event to the screen

```
 UIKit target-action, gesture recogniser, delegate │ Android listener, InputConnection
   → backend: vxui_event { id, kind, phase, x, y, ... } + text            ObjC / Kotlin
   → vxui_send_event → the sink, one Vex closure kept by C                C
   → router: table[index], generation and mount checked                   Vex
   → handler from the element's current view, run in a batch
   → state writes mark readers dirty → one frame request
   → frame: flush, layout, commit (U-105) → native views updated
```

Everything on that path runs on the main thread, synchronously: when `vxui_send_event` returns, the handler has run, its writes are recorded and a frame is requested. The frame itself runs later, once, however many events came before it.

## Event kinds

Each kind is a number in `ops.def`, listed with the native kinds that send it. A backend sends an event only while the core has switched it on with an `event` record, which it does exactly when the element's current view has a handler for it (U-105). Window and app events use id 0.

| Kind | Sent by | Fields used | Handler in the view |
|---|---|---|---|
| `tap` | buttons, any view with `.onTap` | `x`, `y` | `action: async fn()`, `.onTap` |
| `longPress` | views with `.onLongPress` | `phase`, `x`, `y` | `.onLongPress` |
| `valueChange` | toggle, slider, stepper, picker | `value` | the control's binding |
| `textChange` | text fields | text, `start`/`end` (selection), `serial`, `flags` (composing) | the field's `text` binding |
| `selectionChange` | text fields | `start`/`end`, `serial` | the field's optional selection binding |
| `composition` | text fields | `phase`, `start`/`end` (marked range) | none; read by the core |
| `submit` | text fields (return key) | text | `.onSubmit` |
| `focus` | focusable views | `phase`: `began` gained, `ended` lost | `.focused(binding)` (U-516) |
| `scroll` | scroll views | `phase`, `dx`/`dy` (offset), `vx`/`vy` | `.onScroll`, a scroll position binding (U-518) |
| `drag`, `pinch`, `rotate` | views with gestures (U-902) | `phase`, `x`/`y`, `dx`/`dy`, `vx`/`vy`, `value` | gesture handlers |
| `accessibilityAction` | any view with custom actions | `serial` (action number) | `.accessibilityAction` (U-811) |
| `platform` | `PlatformView` | `serial` (interned name), `value` or text | the `events` map (U-105) |
| `back` | id 0 | `phase`, `value` (progress of a predictive back gesture) | `.onBack` |
| `keyboard` | id 0 | `phase`, `value` (overlap), `dx` (duration), `flags` (curve) | none; feeds layout |
| `memoryWarning` | id 0 | none | `.onMemoryWarning` |

- **Phases** are `began`, `changed`, `ended` and `cancelled`; discrete events have none. A continuous gesture always ends with `ended` or `cancelled`, so a handler that started something in `began` can always undo it. `cancelled` means the platform took the touch, for a scroll or a system gesture.
- **Locations** are in the view's own coordinates, in points or dp, physical (top-left origin). The core turns them into leading-based coordinates for handlers when the layout direction is right-to-left.
- **Lifecycle** has no event kinds of its own. App phases (active, inactive, background) are part of the environment (U-108), and the core calls `.onPhaseChange` handlers when the phase changes. Appear and disappear are effects the core runs after a commit (U-207), not native events.
- **Keyboard.** The overlap is in the environment too; the `keyboard` event comes first and carries the system's duration and curve, so the layout that follows animates with the keyboard (U-518, U-905).

## Routing

```swift
fn elementFor(id: int) -> Element? {
    let index = id & 0xffffff
    if index >= table.len { return nil }
    guard let e = table[index] else { return nil }
    if e.host != id || !e.mounted { return nil }
    return e
}
```

1. The id's index finds the element in the core's table, which holds the element of every live native id. A missing element, another generation or an unmounted element means the event was meant for a view that is gone: it is dropped and counted (DevTools shows the count, U-1009).
2. The handler comes from the element's **current** view, through the renderer's exhaustive `match` over primitives, so a handler that captured new values in the last rebuild is the one that runs, with no patch (U-105).
3. Folded wrappers are part of the host's element chain. There is at most one handler per kind per native view: a second wrapper of the same kind further out (`.onTap` on a view that already has one) is promoted to its own container at mount, as paint wrappers are (U-105), and gets its own id.
4. If the event was switched off since the native side sent it (the handler went away in a frame that hasn't reached the user's finger yet), there is no handler and the event is dropped.

There is no bubbling in the core. Which view receives a touch is decided by the platform's own hit-testing and gesture arbitration (below); the core routes what it is given to exactly one handler.

**`back`** goes to the most recently mounted, still-mounted `.onBack` whose `enabled` is true; navigation (Phase 6) gives screens their place in that order. While any such handler exists, the core keeps `back` switched on for id 0, so the platform doesn't act on its own: Android's predictive back has to know before the gesture starts whether the app will handle it (a callback registered with `OnBackInvokedDispatcher`), so a handler can't decide by returning a value.

## Running handlers

- **On the main thread, inside a batch.** The router runs the handler with a batch open. A write stores the value at once, so the handler and later handlers read it straight away, and marks the readers dirty; the first write requests a frame. The flush never runs inside a handler, so ten writes cost one flush (state core, U-104).
- **In order.** Events are handled one at a time, in the order the platform delivers them. An event that arrives while the core runs a frame (a native callback set off by measuring, say) is queued and delivered after the commit (U-108).
- **Errors.** A handler that throws reports the error to the app's handler and the app goes on; a runtime error stops the program, with the view and the handler named through the fatal error hook (U-111, V-517). The router keeps the current view and handler in the breadcrumb that hook reads.
- **No re-entry.** A handler can't run a frame, and the core never sends an event from inside one. A handler that needs layout results reads them from the last frame.

## Async handlers

An action is `async fn()` wherever an action may wait (conventions, Actions and callbacks); a plain block can be passed there and simply never waits. Calling an async function value runs it at once, up to its first `await`, which the compiler at `VEX_COMMIT` confirms. So:

- A handler that never waits runs to its end inside the event, like a plain one, and leaves nothing behind.
- A handler that waits becomes a **task tied to the view**: the router keeps its future on the element. When the element is unmounted, its tasks are cancelled (U-207): each stops at its next `await`, and its `defer` blocks run. Detaching the window (U-108) keeps them; shutdown cancels them.
- When a task resumes, it runs inside `vex_poll` on the main thread (below). Its writes are batched like an event's: they mark readers dirty and request a frame, and every task resumed in the same poll shares that frame.
- Each event starts its own task. Two quick taps on Save start two saves; a view that must not do that guards with state: the first task sets `isSaving` before its first `await`, a second tap in the same frame reads it at once and returns, and the next frame disables the button.

```swift
fn start(e: Element, action: async fn()) {
    let token = e.nextTask
    e.nextTask += 1
    var finished = false
    let f = runTracked(fn() { finished = true }, action)
    if !finished { e.tasks[token] = f }
}
```

`runTracked` wraps the action in an async closure that calls `done` after it, so a handler that finished without waiting is never stored. A future that could say it is done would make the wrapper unnecessary (see Language features missing).

## The Vex event loop on the platform's run loop

The platform owns the main thread and its loop: `CFRunLoop` under `UIApplicationMain` on iOS, the main `Looper` on Android, the test runner's loop on headless. The Vex loop never blocks that thread and its own idle loop never runs there. Instead the host **pumps** it: `vex_poll()` runs every task that is ready and every timer that is due, and returns the milliseconds until the next timer, or -1 when nothing is pending.

```c
// Runs the Vex tasks and timers that are ready, then arms the timer for the
// next one; -1 means nothing is pending.
static void pump(void) {
    int64_t ms = vex_poll();
    CFAbsoluteTime at = ms < 0 ? CFAbsoluteTimeGetCurrent() + 1e9
                               : CFAbsoluteTimeGetCurrent() + (double)ms / 1000.0;
    CFRunLoopTimerSetNextFireDate(pump_timer, at);
}
```

The host pumps:

1. after each event it delivers, since a handler may have started tasks or completed futures;
2. when its pump timer fires, for `time.sleep` and timeouts;
3. at the start of each frame, so tasks woken since land in that frame, and again after the commit, for tasks the commit's effects started;
4. when the loop is woken from another thread (below).

**iOS.** The pump timer is a `CFRunLoopTimer` in the common modes, so it fires while a scroll view tracks a finger. The frame observer (U-105, U-108) runs at `beforeWaiting`, ordered before Core Animation's commit: pump, frame if one was requested, pump. A task resumed by the pump timer requests a frame in the same turn of the loop, so its change is on screen in the next refresh. A scratch program checked this arrangement with `CoreFoundation` on macOS: a task waiting on `time.sleep` and then on `isolate.run` resumed from the run loop and finished.

One turn of the main run loop on iOS, with a tap that starts a save:

```
 sources     touch → UIButton action → backend → vxui_send_event → handler
             handler writes isSaving, starts the save task (runs to its first await)
             pump: nothing else ready
 timers      pump timer (if due): tasks whose sleep ended resume, write state
 observer    beforeWaiting: pump · frame (flush, layout, commit) · pump
 CA commit   UIKit draws the button disabled, in the same refresh
 wait        until the next touch, timer or wake-up
```

**Android.** The C half pumps without crossing into Kotlin: its pump timer is a `timerfd` registered on the main `Looper` with `ALooper_addFd`, armed with the delay `vex_poll` returns, and the `Choreographer` callback pumps around each frame inside the `nativeFrame` crossing (U-108). Events already cross into C (`nativeEvent`), which pumps after the handler before returning.

**Headless.** No host loop: the test's own Vex loop is the loop. `pump()` runs a frame; `settle()` is async and awaits until no frame is requested and no view task is pending, moving the fake clock (V-516) to the next timer when the remaining tasks are waiting on time.

### Wake-ups

Work that finishes off the main thread has to wake the host loop: an `isolate.run` result, a message on a channel the main isolate awaits, a call to an `async fn` callback from a C thread (an SDK, a download), and descriptors that become ready for `vex:net` and `vex:http`, which the runtime polls with `poll` inside `vex_poll`. Today none of these can wake a loop the runtime doesn't own: while only they are pending, `vex_poll` returns 10, asking to be called again in 10 ms.

**Proposal:** the host honours that 10 ms for the previews, which costs up to 100 wake-ups a second only while such work is outstanding, and 1.0 waits for a wake descriptor from the runtime (see Language features missing). With one, the host registers it once and polls only when there is work:

- iOS: a `dispatch_source` reading it on the main queue, served in the common modes, whose handler pumps; a `CFFileDescriptor` source never fires for the kqueue ([iOS layer](ios.md)).
- Android: `ALooper_addFd(ALooper_forThread(), fd, ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, callback, data)` from the C half, with no JNI at all.

Isolates need nothing else: a worker sends its result on a channel, the main isolate's task awaiting `receive()` resumes in the next pump, writes state and requests a frame, as the state core describes.

## Text input

A text field is controlled: its `text: Binding<string>` is the source of truth, and the native field shows what the binding holds. Typing must not lose the cursor, echo back into the field, or break input methods that compose text.

**The field's own value.** The element of a text field keeps the text and selection the native field is showing, updated from each `textChange` and `selectionChange` before the handler runs. The diff arm for text fields compares the new view's text with that, not with the previous view's text. Comparing with the old view would find "ab" against "abc" and send it back, so the comparison has to be against what the field shows, as U-105 also says.

1. The user types; the native field already shows "abc". The backend sends `textChange` with "abc", the selection and the field's edit `serial`.
2. The router records "abc" as shown and writes it to the binding.
3. Next frame: the new view's text is "abc", equal to what is shown, so nothing is sent and the cursor is untouched.
4. If the binding changed the value (upper-cased it, cut it at a maximum length, refused it), the texts differ, and the core sends `set text` followed by `set selection`. The core, not the backend, works out where the cursor goes: it keeps its distance from the unchanged prefix or suffix of the text, and lands at the end of the changed part when it was inside it:

```swift
/// Returns where the cursor goes when [shown] is replaced by [next].
fn moveCursor(shown: string, next: string, cursor: int) -> int {
    let a = shown.toBytes()
    let b = next.toBytes()
    var prefix = 0
    while prefix < a.len && prefix < b.len && a[prefix] == b[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < a.len - prefix && suffix < b.len - prefix && a[a.len - 1 - suffix] == b[b.len - 1 - suffix] { suffix += 1 }
    if cursor <= prefix { return cursor }
    if cursor >= a.len - suffix { return cursor + b.len - a.len }
    return b.len - suffix
}
```

Offsets are UTF-8 bytes (U-108); the backend moves an offset that falls inside a character to the grapheme boundary before it, which only the platform knows.

**Its own reader.** A text field reads its binding with its own element as the reader, so a change made to the binding elsewhere updates the field alone, with no `body` run above it, even with no composed view above it, such as a field passed straight to `app` ([environment](environment.md)).

**No echo loops.** Programmatic changes don't come back as events: the backend suppresses its own callbacks while it applies a buffer (U-108). Each `set text` is preceded by a `set textSerial` holding the serial the core last saw; a backend whose field has moved on since drops the text, and the newer edit's event, already on its way, settles the value. On Android, edits inside an `InputConnection` batch (`beginBatchEdit` to `endBatchEdit`) are sent as one `textChange` at the end of the batch.

**Composition.** Input methods for Chinese, Japanese and Korean, and Android's predictive keyboards, hold uncommitted text in the field (marked text on iOS, the composing region on Android). While a composition is open:

- `textChange` events carry the whole text, composing part included, with the composing flag set, and `composition` events give the marked range. The binding receives that text, so live search and counters see what the user sees.
- The core sends no `set text` or `set selection` to that field: a change the binding made is held until the composition ends (a `composition` event with `ended`), then compared and sent once. Replacing text under an open composition would cancel it on both platforms and lose what the user was composing.
- Tapping elsewhere or moving focus commits the composition on both platforms first, so a button that clears the field still works.

**Focus and submit.** `focus` events update the focus binding of `.focused` (U-516); focusing and dismissing are commands (`command` records). The return key sends `submit`, and the field's return-key type and secure, autocorrect and keyboard settings are ordinary properties.

## Gesture arbitration

The platform arbitrates; the core never sees a touch it didn't ask for. Basics that hold from the first release, with the full rules in U-902 and U-903:

- **Controls use their own handling.** Buttons, toggles and sliders keep `UIControl` tracking and Android's click and touch handling, with the platform's own feedback, delays and cancellation inside scroll views.
- **Gestures on other views** attach native recognisers to the host view: `UITapGestureRecognizer` and `UILongPressGestureRecognizer` on iOS, a `GestureDetector` in the container's touch handling on Android.
- **The innermost view wins** between handlers of the same kind: a tap on a row's button runs the button's action, not the row's `.onTap`. On iOS an ancestor's recogniser requires its descendants' recognisers of the same kind to fail; on Android the child consumes the touch.
- **Scrolling wins over taps that move.** Inside a scroll view, a touch that moves past the platform's slop becomes a scroll: the tap never fires, and a long press or drag that had begun gets `cancelled`.
- **Long press and tap** on one view: the long press wins once its duration passes, and the tap fires only on a release before that.
- **System gestures** (the iOS edge swipe back, Android's back gesture, the home indicator) take precedence and cancel what they interrupt.

## Testing through the headless backend

The view tester (U-217) sends events through `vxui_send_event`, as a backend does, so tests exercise the router, batching, tasks and the text rules, not a shortcut.

- `tap(finder)` checks that the view has `tap` switched on, and fails naming the view when it hasn't ("Text 'Save' has no tap handler"), then sends a tap at the view's centre. Long press, drag and scroll send full phase sequences.
- `enterText` sends one `textChange` with the whole text and the cursor at the end; `typeText` sends one per character, for fields whose binding changes the value; `compose` sends a composition and its commit.
- `back()`, `setPhase(.background)` and `showKeyboard(height:)` send id 0 events and environment changes.
- Each frame's records are kept, so a test can assert that typing sent no `set text`, or that an upper-casing binding sent one `set text` and one `set selection` with the cursor where the user left it.
- `pump()` and `settle()` drive frames and tasks as described above; the fake clock (V-516) makes waits instant.

```swift
test "upper-casing keeps the cursor" {
    let tester = ViewTester(CodeField())
    let field = tester.find(label: "Code")
    tester.typeText("ab", into: field)
    tester.pump()
    expect(tester.text(of: field) == "AB")
    expect(tester.selection(of: field) == TextRange(start: 2, end: 2))
}
```

The tester's names are U-217's to settle. The contract tests (U-108) check the backend side: no events while applying, late events for destroyed ids, events only while switched on. On the simulator and emulator, the integration runner drives real touches and keyboards, so the native path to `vxui_send_event` is covered there.

## Parity

Every gesture and event capability the leading cross-platform framework offers, compared by what an app can do rather than by name. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

| Capability | Status | Notes |
|---|---|---|
| Tap | have | `onTap`, control actions |
| The platform's press feedback on views with a tap action | missing U-910 | a highlight on iOS; a `RippleDrawable` foreground on Android. Respects Reduce Motion and never fires for a touch that starts a scroll |
| Tap location | planned U-902 | the `tap` event carries it; handlers don't receive it yet |
| Double tap, long press, drag, swipe, pinch, rotate, velocity | planned U-902 | |
| Gesture conflicts with scrolling and system gestures | planned U-903 | |
| Secondary click | have | opens `contextMenu` on both platforms |
| Raw touches: down, move, up, cancel, with location, pressure and kind | missing U-911 | `touchesBegan` and the rest on the host view; `onTouchEvent` |
| Letting touches pass through a view | missing U-912 | `isUserInteractionEnabled = false`; the host's `dispatchTouchEvent` returns false |
| Blocking touches without dimming | have | `disabled` |
| Taps on the empty parts of a container | have | a native container takes touches in all its bounds |
| Custom gesture recognisers and arbitration | infeasible | the platform arbitrates, by design (Gesture arbitration above) |
| Drag and drop inside the app and between apps | missing U-913 | `UIDragInteraction`, `UIDropInteraction`; `View.startDragAndDrop`, `OnDragListener` |
| Swipe to dismiss, reordering | planned U-523 | in lists; other views with U-907 |
| Pointer hover, cursors, hardware keyboard shortcuts | planned | after 1.0, with pointer and keyboard input on tablets |
| Force touch | infeasible | no current iPhone has a pressure screen |
| Appear, disappear, tasks, app phases, value changes | have | `onAppear`, `onDisappear`, `task`, `onPhaseChange`, `onChange` |
| Memory warnings | planned U-806 | |
| Back button and predictive back | planned U-607 | |
| Haptics | planned U-802 | |

## Language features used

- Plain `fn` callbacks kept by C, taking an `extern struct` and an optional string, for the sink.
- `async fn()` values as actions, called without `await` to start a task that runs at once; `Future.cancel()` and cancellation reaching nested tasks; `defer` in cancelled tasks.
- `vex_poll` from a platform run loop; `time.sleep`; `isolate.run` and channels for work off the main isolate.
- Sealed interfaces and exhaustive `match` for handler lookup; maps of futures per element; `toBytes()` for byte offsets.

## Language features missing

- **Waking a run loop the runtime doesn't own (new).** Messages from other isolates and from `async fn` callbacks on C threads wake only the runtime's own idle wait, and descriptors are polled only inside `vex_poll`, so a host can't sleep until there is work. No error to quote; the result shows it, from a scratch program calling `vex_poll` from C:

  ```swift
  import "vex:isolate"

  extern fn host_turn() -> int   // C: returns vex_poll()

  fn spin() -> int {
      var s = 0
      for i in 0..50000000 { s += i % 7 }
      return s
  }

  fn main() {
      let f = isolate.run(spin)
      println(host_turn())       // 10: "poll me again in 10 ms", with no way to be woken
      println(run(f))
  }
  ```

  Needed: `int vex_wake_fd(void)`, a descriptor that becomes readable whenever `vex_poll` has work it didn't get from the calling thread (a kqueue with a user event on Apple systems, an epoll descriptor with an eventfd on Linux and Android, both holding the descriptors the loop waits on), so hosts register it with `CFFileDescriptor` and `ALooper_addFd`.
- **`vex_poll` called from async code (new).** Inside a task, `vex_poll` returns 0 and runs nothing, so `app(root)` called from `async fn main()` would leave the host pumping in a busy loop with no task ever running. The same scratch program, calling it from an async function, prints `vex_poll inside a task: 0`. Needed: a runtime error naming the cause ("vex_poll called from async code; call it from the platform's run loop"), so the mistake is found at once; the framework then documents that `app` is called from a plain `main`.
- **Whether a future is done (new, small).** The router stores a handler's future only if it is still running; without a way to ask, it wraps every action in a second async closure. `f.isDone` gives "Future<void> has no member 'isDone'". Needed: `isDone` on `Future`, next to `isCancelled`.
- **V-516:** a fake clock that `time.sleep`, timeouts and `vex:datetime` read, for `settle()` to move time without waiting.
- **V-517:** the fatal error hook, which reads the router's breadcrumb to name the view and handler that failed.
- **V-196:** generic methods in interface extensions, for `.onChange(of:)` and for `.focused(binding)` over any `Hashable` focus value.
