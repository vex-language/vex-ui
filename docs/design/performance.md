# Performance

Status: approved (2026-12-04). U-1074 to U-1083, and the performance rules of U-521, U-901 and U-1305.

The owner's priority for Vex UI is performance: every complex case must be smoother than an equivalent app in a comparable framework that draws with its own rendering engine, measured on a real phone, not claimed. This doc turns that into an engineering contract: the structural rules that make it possible, the budgets each frame and scenario must meet, the benchmark suite that measures them on device with pass gates in absolute numbers, the comparison process, and what each upcoming slice must include. The pipeline it builds on is in the [render pipeline](render-pipeline.md), [layout model](layout.md), [state model](state-core.md) and [scrolling and lists](scrolling-and-lists.md); this doc doesn't repeat them.

## 1. The contract

1. **Every scenario of the suite (section 9) has absolute gates**, in frames over budget, milliseconds of main-thread time, bytes and allocations, measured on the reference phones. A slice that touches a scenario runs it before its pull request is merged, and its numbers are in the pull request.
2. **Release gates.** P1 (tap stress), P2 (10,000 and 100,000-row fling, and the thermal run P2c) and P5 (50 concurrent animations) have **0 frames over budget** on the reference phones. No preview or 1.0 release ships while one fails (U-1305).
3. **Smoother than the comparison app, scenario by scenario.** Each scenario is also run against an equivalent app in a comparable framework, kept outside the repo (section 10). A scenario in which Vex has more frames over budget, a worse 99th-percentile frame time or a worse hitch ratio than that app is a bug: a backlog task is filed for it before the slice that ran it is ticked.
4. **At every refresh rate.** Gates run at 120 Hz and at 60 Hz (or the device's actual rate when it offers others), and every budget scales with the refresh interval. A phone in power-saving mode at 60 Hz must still have 0 frames over budget.
5. **Frame time, not only the count.** Every frame gate includes the 99th-percentile frame time as well as the frames over budget, so a regression shows before it drops a frame: the app's p99 frame time (FrameTimeline's app duration on Android, the commit and render time on iOS) at most 75% of the interval, unless a scenario sets a lower bound.
6. **Before and after.** Every pull request that claims or may change performance carries before and after numbers from the reference phone for the scenarios it touches.
7. **Measured, not argued.** Numbers come from the scripts in `tools/` on a phone, with the device, build, OS and conditions recorded. The simulator, the emulator and the headless backend give rough guides and deterministic counts (records, `body` runs, allocations), never frame gates.

**Reference phones.** Android: Samsung Galaxy S25 Ultra (SM-S938B), 120 Hz adaptive, the owner's phone, measured at 120 Hz and at 60 Hz. iOS: a physical iPhone from the owner, arriving with U-308 (device builds); until then iOS frame gates are not checked and the simulator is a rough guide only. A mid-range Android phone (a 60 or 90 Hz phone of the Pixel 6a class) is added as a second reference before 1.0, with the same gates, because a flagship hides costs a mid-range phone shows.

**Over budget.** A frame is over budget when it is presented later than the vsync it was meant for, and the lateness is attributed to the app:

- **Android:** Perfetto's FrameTimeline (Android 12 and later) reports, per surface, each frame's expected and actual present time and its jank type. A frame counts when its jank type names the app (`App Deadline Missed`, `Buffer Stuffing`, `Unknown` with a late app deadline). `dumpsys gfxinfo ... framestats` is the quick check during development; FrameTimeline is the gate, since it sees every app's frames the same way, including apps that draw into their own surface.
- **iOS:** the Animation Hitches instrument (`xctrace`) reports hitches per commit and the hitch time ratio. A frame counts when it is a hitch with the app's commit or render phase late. XCTest's scroll metrics (`XCTOSSignpostMetric.scrollingAndDecelerationMetric`) give the same hitch ratio from a UI test.

## 2. Where we stand

Measured on the Android reference phone (2026-12-04), the template's counter app, release build with R8, against an equivalent counter in the comparison framework (its numbers are kept outside the repo):

| Measure | Vex UI | Against the comparison app |
|---|---|---|
| Cold start, time to first frame with content | 85 ms median, 100 ms p90 | faster, by 1.4x to 1.8x |
| Hot start | 17.5 ms median | faster, about 2x |
| Memory (PSS, 1 s and 30 s after start) | 56 MB | about a third |
| ARM64 APK | 2.73 MiB, 1.56 MiB with resource shrinking | about a fifth |
| 100 taps at 50 per second, 10 runs, 120 Hz | 3 frames over budget of 1,685 before the press, allocation and warm-up fixes, 2 to 4 of about 2,000 after; p99 frame 8.20 ms before, 4.9 to 5.5 ms after | p99 now at or below the comparison app's 5.3 ms; **behind** on late frames: it had 0 of 1,000 |
| The same at 60 Hz | 2 over budget of 1,039 before, 1 of 1,121 after; p99 8.64 ms before, 4.51 ms after | p99 below; one late frame left |
| Warm relaunch (a second activity in a live process) | crashed; fixed in #150, where the process owns the tree and a re-attach replays it | to be measured again |

Vex draws about two frames per tap at 120 Hz, the press and the release with the new count, against the comparison app's one. The late frames left are each run's first count change in the first launches after an install, which waits 7 to 18 ms on the GPU drawing the 168 pt count for the first time; warming its glyphs after the first frame cut that from up to 40 ms, and the rest is the GPU's own first use of those draws. Frames on a 120 Hz phone have 8.3 ms, and an idle phone starting a burst of taps at low clock speeds is the hardest case, which is why P1 is a release gate.

## 3. Principles: the structural edge

A framework with its own rendering engine records and rasterises every frame itself, on its own threads, and composites a surface. Vex UI hands native views to the platform and lets the platform's own compositor draw them. Each rule below keeps that advantage; together they are why Vex can be smoother rather than merely as smooth.

1. **The platform's render thread composites.** iOS: Core Animation commits the layer tree once per frame and the render server, a separate process, draws and animates it. Android: the UI thread records display lists once per changed view and RenderThread replays them on the GPU. Scrolling an unchanged view, moving it, fading it or animating a platform animation costs neither Vex nor rasterisation in the app: the layer or display list is reused.
2. **Zero Vex work per scroll or animation frame,** unless the app reads a per-frame value (a scroll offset, an animation's current value, a drag's translation). With no reader, a scroll or a platform animation never crosses into Vex: no event, no `vxui_frame`, no JNI call. Readers are opt-in and coalesced to one update per vsync (section 6).
3. **Work only where state changed.** A write marks the scopes that read it; only those `body`s run, and `Live`, `Watch`, `Pure` and `Rows` narrow it to one view, one block or one row ([state](state.md), Granular updates). Covered screens and unselected tabs run no `body` while hidden ([navigation](navigation.md), Covered screens wait).
4. **No allocation in steady state.** The patch buffer, dirty queue, scratch maps and layout caches are reused; a frame with nothing dirty allocates nothing, and the pipeline's own allocations per frame are zero, so the collector runs only for what the app's `body`s build. Allocation counts are exact, so tests gate them ([testing](testing.md), Allocation tests).
5. **One batched commit per frame, at frame start.** All writes of an event coalesce into one flush; the flush runs before the platform's traversal of the same vsync (the run loop observer before Core Animation's commit on iOS, a `Choreographer` frame callback on Android), and its patches are applied in one call, so the screen shows all of a frame or none of it and a tap changes the screen in the next refresh.
6. **Layout skipped when sizes don't change.** Layout runs on dirty subtrees only; each node caches its last four proposals and answers; a column skips siblings when a child's height is unchanged; native containers place children at stored frames and decide nothing ([layout](layout.md), sections 3 and 8). A text change that keeps its size costs a pass over one branch.
7. **Text measured once.** Measurements are cached in Vex by request, so a string crosses to the platform's text layout once; the platform side keeps the layout it measured for the label it draws where the platform allows (section 7, Text).
8. **Images decoded off the main thread, at the drawn size.** Decoding runs on a background queue or executor, downsampled to the view's pixel size, into a decoded cache bounded in bytes; the main thread only sets the decoded image ([images](images.md)).
9. **Fewer native views.** Layout primitives and layout modifiers have no native view; paint modifiers fold into the view they wrap. A row of 25 Vex views typically has under 12 native views, and the platform measures and draws only those.
10. **A backgrounded app costs nothing.** While the app is detached from its window or in the background, no frame and no layout pass runs: state writes only mark scopes dirty and queue, timers and tasks keep their own schedule, and the queued scopes are flushed once, in the frame that attaches or shows the window again. The process owns the element tree and a re-attach replays it, so nothing is rebuilt from scratch on return.
11. **The collector pauses between frames.** After a frame's views are handed over, the host gives the runtime the time left until shortly before the next vsync (`vex_collect_idle`, 1 ms of margin), and the runtime collects only when the heap is halfway to its next collection and its predicted pause fits; a collection that would have started inside a later frame's work runs in this idle time instead. It never runs while another frame is pending. On Android it runs after the frame's traversal, timed from `Choreographer`'s frame time and the display's fastest mode; on iOS from an observer after Core Animation's commit, timed from a vsync a display link samples for one callback when the last sample is over a second old. Entering the background runs one full collection, after the phase handlers, so the app waits with its smallest heap, and then nothing more (item 10).

## 4. Budgets

### Per frame

The main thread's budget includes the platform's own work on it (Android's measure, layout and display-list recording, iOS's layout and commit), because RenderThread and the render server need the rest of the interval and the CPU may start a burst at a low clock.

| | 120 Hz (8.33 ms) | 90 Hz (11.1 ms) | 60 Hz (16.7 ms) |
|---|---|---|---|
| Main thread, steady scroll or animation frame | ≤ 4.2 ms | ≤ 5.6 ms | ≤ 8.3 ms |
| Main thread, interaction frame (tap, keystroke, bind) | ≤ 6.2 ms | ≤ 8.3 ms | ≤ 12.5 ms |
| Of which Vex (flush: `body`, diff, layout, encode) | ≤ 3 ms | ≤ 4 ms | ≤ 6 ms |
| Exception frames (a screen pushed, a sheet presented, a first frame) | one interval, once, before the platform's transition starts | | |

### Per scenario (main thread per frame, at 120 Hz; budgets scale with the interval, so 60 Hz allows double)

| Case | Vex per frame | Main thread per frame | Allocations |
|---|---|---|---|
| Idle | none: no frame, no callback | none | none; wakeups ≤ 0.3 per second |
| Backgrounded or detached, state changing | **0: no flush, no layout, no frame request reaching the platform** | the writes and the app's own tasks only | the written values only |
| Scroll or fling, no row bound, nothing reads the offset | **0: no crossing into Vex** | ≤ 3 ms | 0 in Vex and in the backend's scroll path |
| Scroll frame that binds rows | ≤ 1 ms per plain row, ≤ 2 ms per complex row (P4), ≤ 3 ms in total | ≤ 4.2 ms | the rows' views only; 0 in the pipeline |
| Scroll with an offset reader (a parallax header) | ≤ 0.5 ms | ≤ 3.5 ms | the reader's views only |
| Platform animation running (implicit, explicit, spring, transition) | **0** | ≤ 2 ms on Android (its animators run on the UI thread); 0 app work on iOS | 0 |
| Animation whose value is read in `body`, ≤ 20 views changing | ≤ 1 ms | ≤ 3 ms | the readers' views only |
| Tap that changes one label | ≤ 0.5 ms | ≤ 4 ms | the new leaf and its string |
| Keystroke filtering 10,000 rows (P11) | ≤ 4 ms, list diff included | ≤ 6.2 ms | the changed rows' views |
| Push of a 300-view screen | ≤ 6 ms in the push frame | one interval | the screen's views |

### Input to photon

From the input event's timestamp to the present of the first frame that shows its result:

- **Android:** measured in Perfetto from the input event (`input` and `view` atrace categories, the dispatch to the app) to the FrameTimeline actual present of the frame its flush produced. p50 ≤ 3 intervals (25 ms at 120 Hz), p95 ≤ 4 intervals.
- **iOS:** from the touch's timestamp to the Core Animation commit that carries the change, by signposts: p95 ≤ 1 interval to the commit; render and present are the platform's.
- Camera-based end-to-end measurement is not needed for the gates; a 240 fps camera run once per release checks that the trace-based number agrees.

### Startup

| | Gate | Today |
|---|---|---|
| Android cold start, template app (`am start -W` TotalTime, first frame with content) | median ≤ 100 ms, p90 ≤ 120 ms | 85 / 100 ms |
| Android cold start, sample app with tabs and a list (U-1304) | median ≤ 150 ms | not built |
| Android hot start | median ≤ 25 ms | 17.5 ms |
| Android warm start (new activity, live process) | the median measured in the phone run after #151, plus 10% | crashed; fixed in #150, to be measured |
| iOS cold start, process start to first frame on the reference iPhone | set from the first device run plus 10% | simulator only |

### Memory

| | Gate |
|---|---|
| Template app, PSS 1 s and 30 s after start (Android) | ≤ 64 MB (today 56 MB) |
| A list's memory per row that isn't bound or parked | ≤ 16 bytes in the core for `int` keys (one key and one measured height), plus string bytes for string keys; no element, no layout node, no native view |
| A parked row (scrolled away, state kept) | ≤ 4 KB for P4's complex row, measured as `allocatedBytes`; at most `keepRowState` of them (1,000 by default) |
| Native cells alive | visible rows + prefetched rows + at most 4 spare cells per reuse group |
| Flinging 100,000 rows end to end and back (P2b) | PSS growth ≤ 8 MB over the same list at rest, parked rows included; back to within 1 MB of it after a major collection and `keepRowState(0)` |
| Decoded images | the decoded cache's bound (an eighth of the memory class on Android, `totalCostLimit` on iOS); no image decoded at more than twice the bytes of its drawn pixels (U-1059) |
| 30-minute soak (P10) | PSS growth ≤ 5% between minute 5 and minute 30; native view count back to its baseline at each loop's end |

### Allocations per frame

Zero in the pipeline always; zero in total in steady scroll (no frame runs) and during platform animations. A frame that binds or rebuilds allocates only the views its `body`s return and their strings. A `Live` update allocates the new leaf and its string (2 objects) until the language lets value structs implement interfaces (Language features missing). The backends allocate nothing per frame in their scroll and apply paths (Android: no boxing, no iterators, no lambdas captured per record; iOS: no autoreleased temporaries per record).

## 5. Large lists (slice 8, U-521 and U-522)

### What is native and what is Vex

- **The platform recycles and scrolls.** iOS: `UICollectionView` with a compositional layout, as [scrolling and lists](scrolling-and-lists.md) specifies. Android: **a recycling list of the host's own, `VexListView`** (below). Scrolling, flinging, overscroll, scroll bars, pinned headers and item animations are native code; Vex is called only to bind a row.
- **Vex binds rows lazily.** A `List` asks its `ForEach` for the count, the key of an item and the row of one item when it is shown. Off-screen rows have no element unless parked, no layout node and no native view.
- **Vex computes diffs; the platform applies them as one batch.** When the data changes, the core compares the keys it sent with the new ones using the keyed diff (common prefix and suffix without a map, then the longest increasing subsequence for the middle) and sends one `listUpdate`, which the backend applies after `apply` returns (`performBatchUpdates:` on iOS, `VexListView`'s own batch on Android).

### The Android recycler

The Android host loses its last AndroidX libraries in #151 (the template check's allowlist empty, the release APK `libapp.so` plus about 140 KB). `RecyclerView` lives in AndroidX, and so do `NestedScrollView`, `SwipeRefreshLayout`, `ItemTouchHelper` and `LinearSmoothScroller`, which [scrolling and lists](scrolling-and-lists.md) named for Android; its Android column now names the host's own classes, as this section decides. Two ways remain: (a) a recycling list of the host's own on platform classes, built for the core's diff and patch model, or (b) `RecyclerView` as the one AndroidX exception.

| | (a) `VexListView`, the host's own | (b) `RecyclerView` as the one exception |
|---|---|---|
| Size | A few thousand lines of Kotlin; after R8 an estimated 30 to 60 KB of dex | `recyclerview` plus the `androidx.core`, `customview`, `collection` and `annotation` it brings back: an estimated 150 to 300 KB of dex after R8, so the non-native part of the APK would roughly double or triple; measured before the decision is final if anyone contests it |
| Hot path | Ours, built for the model: heights come from the core, so a cell measures to a stored height and the list never runs a measure pass to learn it; scrolling moves children with no relayout; binding is one synchronous call; no allocation in a steady fling (pools and scrap lists preallocated, no boxing, no lambdas per frame), checked by P2 | A general engine: an adapter and `notifyItem…` calls translated from `listUpdate`, a measure and layout pass for rows it already knows the height of, its own item animator and change payloads the core doesn't need; allocation in the hot path is outside our control |
| Prefetch | Ours, by the frame deadline and the measured bind time per reuse group | Its own idle-time prefetch, well tuned, but blind to the core's bind costs |
| Gestures | Swipe actions and reorder in the host's gesture layer (U-902, U-903), shared with the rest of the framework | `ItemTouchHelper` is AndroidX too, so it would be a second exception, or our own gesture code anyway |
| Risk | Feel and edge cases: fling, overscroll, nested scrolling, accessibility, focus and keyboard navigation, years of fixes the AndroidX list has. Fling and overscroll come from the platform classes below, so the physics are the system's | Low for behaviour, but it reopens the dependency policy, ties the host to a library's release cycle and minimum versions, and leaves the hot path we are gated on in code we can't change |
| Control | Full: every frame cost in P2 to P4 is fixable in our code | Partial: a missed gate inside `RecyclerView` can only be worked around |

**Decision: (a), under conditions** (approved in direction by the approver, 2026-12-04):

1. **Platform physics, not hand-made ones:** `OverScroller` with `VelocityTracker` for flings, `EdgeEffect` for overscroll (the stretch from API 31 comes with it), `ViewConfiguration` for touch slop and fling velocities, and the platform's nested-scroll dispatch.
2. **Idle-time prefetch:** upcoming items are bound and laid out in the frame's idle time, after the UI thread has handed the frame to RenderThread, timed from `Choreographer`'s frame time, so a fling doesn't bind on the critical path.
3. **Accessibility built by hand, and part of the gate:** `CollectionInfo` and `CollectionItemInfo`, `ACTION_SCROLL_FORWARD` and `ACTION_SCROLL_BACKWARD`, and the full item count reported for items not created yet.
4. **The gate, and its milestone:** before U-521 is ticked, `VexListView` beats the comparison app on P2 (fling jank) and P3 and P4 (long lists of images and complex rows) on the Android reference phone, with all their absolute gates and the accessibility checks of condition 3 passing. Otherwise `RecyclerView` becomes the single allowed AndroidX exception. To keep that switch cheap, the backend talks to its list through one internal interface (counts, batch updates, bind and unbind callbacks into the core, scroll commands, pinned headers), with no recycler type in it, from the first commit.
5. **Drag to reorder** is our own code on the platform's drag events, under the same gate as the list (slice 9).

Performance is the priority, and the hot path of the scenarios that gate releases should be code we can change; the size and dependency policy point the same way. If `VexListView` misses the gate and the cause is not quickly fixable, `RecyclerView` is measured on the same scenarios behind the same interface before the switch is made, so the switch is decided by numbers too.

`VexListView` is a `ViewGroup` in `platform/android/kotlin` built only on platform classes:

- **Scrolling** with the platform's `OverScroller` (its fling physics are the system lists' and `ScrollView`'s, so the feel matches the device), `VelocityTracker`, `ViewConfiguration`'s slop and fling velocities, `EdgeEffect` (the stretch overscroll from API 31, the glow before), and `View`'s own nested scrolling, so a list inside a sheet or under a refresh control hands scroll distance up as platform views do. Scrolling to an item uses the same `OverScroller`, replacing `LinearSmoothScroller`.
- **Layout by anchor.** The list keeps an anchor (the first visible item and its offset). Scrolling moves the children with `offsetTopAndBottom` and no relayout, binds items entering at an edge and recycles items leaving into a pool per reuse group; a full layout happens only on a size change or a batch update. Linear and grid layouts (columns from the core's `GridColumns`) are two small strategies of the same class.
- **Cells** are `VexListCell`s that measure to the height the core returned and place the row's native views at their frames, like `VexContainer`.
- **Stable ids.** Cells are tracked by the row's key, so a batch update moves the cell that shows a key rather than rebinding by position.
- **Heights.** Bound rows report their height from `vxui_list_bind`. Unbound rows use an estimate: the running average height of their reuse group. When a measured height differs from its estimate above the anchor, the list shifts its offset by the difference so visible content never jumps; the scroll bar's range comes from the estimates (`computeVerticalScrollRange`).
- **Prefetch.** After each frame's traversal, once the UI thread has synced the frame to RenderThread, the list posts work for the time left before the next vsync's deadline (the frame time from `Choreographer` plus the interval, less a safety margin of 25%): it binds the next item in the scroll direction into a spare cell, off screen, when the reuse group's running average bind time fits. At most two items per frame, cancelled when the direction changes. This spreads binds so a fling rarely binds more than one row inside a frame.
- **Batch updates** from `listUpdate`: removed, inserted, moved and resized items adjust the anchor and the visible children, then animate with `ViewPropertyAnimator` (translation and alpha), honouring the system's animator duration scale and Reduce Motion (`ValueAnimator.areAnimatorsEnabled()`).
- **Zero allocation in a steady fling:** pools, scrap lists and the visible-cell array are sized once and reused; no iterator, boxing or lambda per frame.
- **Pinned headers** of `plain` lists are one header view the list positions on each scroll offset, in Kotlin, with no call into Vex.
- **Accessibility**: `AccessibilityNodeInfo.CollectionInfo` with the full row and column counts and `CollectionItemInfo` for each cell, `ACTION_SCROLL_FORWARD` and `ACTION_SCROLL_BACKWARD`, and moving the screen reader's focus to an off-screen row scrolls it into view (U-521's accessibility rules).
- Swipe actions and pull to refresh (slice 9) are handled by the host's gesture layer and a small refresh view of its own, replacing `ItemTouchHelper` and `SwipeRefreshLayout`; drag to reorder uses the platform's drag events (`startDragAndDrop`, `OnDragListener`), scrolling the list near its edges.

Other alternatives:

| | Why not |
|---|---|
| `android.widget.ListView` and `GridView` | Platform and recycling, but no batch updates (a change rebinds every visible row), no move or insert animations, no sections in grids, no pinned headers; would need as much code on top as `VexListView` with worse foundations. |
| A plain `ScrollView` of every row | Mounts every row; fine for tens (that is `ScrollView` with `ForEach`), not for 10,000. |

P2 is also checked by eye on the reference phone beside a system list (the Settings app), for feel as well as numbers.

### Rows, keys and the data

- **Stable ids.** A row's identity is its `ForEach` key, never its index ([scrolling and lists](scrolling-and-lists.md), Identity by key). Keys are kept in the order last sent, for the next diff: in a typed array when the key type is `int` or `string`, so 100,000 `int` keys are one 800 KB array, not 100,000 boxed values (Language features missing, small `AnyHashable`).
- **`Rows` (U-704) is the list's source of truth.** `ForEach(store.items.ids, ...)` with each row reading `items[id]` means editing an item re-runs one row and no list `body` (B7: ≤ 10 µs); inserting runs one list `body` and one diff (B9). Lists over a `Cell<[T]>` work and cost one list `body` and a compare per row (B8), which the docs show as the slower path.
- **Diffs off the main thread for big changes.** See section 8: above a measured threshold of keys in the changed middle, the diff runs on a worker isolate on shared snapshots and the edit script comes back; below it, inline.
- **Height cache.** The core keeps each section's measured heights in a `float32` array by item, shifted by each `listUpdate`, cleared on a width or text-scale change and per row when its row updates. A 100,000-row list measured end to end holds 400 KB of heights.

### Fast flinging

- Rows bind during the platform's layout pass, synchronously, so a cell is never shown blank; the bind's budget is 1 ms for a plain row and 2 ms for a complex one at 120 Hz.
- Binding is layout only: no awaits, no tasks, no flush; images and data that aren't ready show their placeholder and arrive in a later frame ([scrolling and lists](scrolling-and-lists.md), Binding cells, rule 3).
- A rebind of a cell from one row to another of the same type sends only the properties that differ, and a parked key's elements are reused, so a row scrolled back allocates only its new views.
- iOS prefetches cells itself (`prefetchingEnabled`); the list's `prefetchDataSource` starts the image loads (`Image.url`) of rows about to show, so decodes finish before the cell appears. `VexListView` does both in its prefetch step.
- Image decodes for a cell that scrolled away before its decode finished are cancelled; a decode never reaches a cell that now shows another key (the image id is checked when the decode lands).

### Sections, sticky headers and grids

- Sections are native sections (supplementary views on iOS, header items on Android). Pinned headers in `plain` lists are the platform's on iOS (`pinToVisibleBounds`) and `VexListView`'s on Android; neither calls into Vex while scrolling.
- Grids are lists with columns: the core turns `GridColumns` into a column count and a cell width for the list's width, and rows fill their cell. A photo grid of thousands is a list, never `Grid`, which lays out every child (U-519).

### Tests (headless, deterministic)

Beside U-521's tests: rows bound per scroll step with a fixed visible area; a scroll of 1,000 points through bound rows calls no `body` of a row already bound and parked; a rebind sends only differing properties (records counted); 0 pipeline allocations in a frame that binds a parked row; memory per unbound row (bytes per key and height) at 100,000 rows; the height cache shifting on insert and remove.

## 6. Animation and gestures (Phase 9)

This section is the performance contract U-901's design must meet; the animation API itself is designed and approved there.

### Descriptors run by the platform

- **An animation is a value sent once.** When a change is animated (an implicit animation on a view's property, an explicit animation of a state change, a transition, a matched geometry), the core sends the target values as usual and a descriptor with them: the curve (timing curve or spring: stiffness, damping, mass, initial velocity), duration, delay and repeat. The backend runs it; Vex is not called again until it ends.
- **iOS:** Core Animation (`CABasicAnimation`, `CASpringAnimation`, `UIViewPropertyAnimator` where interruption needs it) on the views' layers. The render server, a separate process, runs them, so the app's main thread can be busy for whole frames without an animation frame dropping.
- **Android:** the backend's animators on the UI thread (`ViewPropertyAnimator` and `ValueAnimator`, with springs computed by the host from the closed-form solution of a damped spring, since the platform's spring animation lives in AndroidX). They run in Kotlin with no call into Vex, a few microseconds per view per frame, and the RenderThread draws them from cached display lists. They do run on the UI thread, which is also Vex's: a Vex frame that takes longer than the interval delays them. This is the one place Android can't match iOS's isolation, so on Android the rule is that **Vex work stays inside its per-frame budget while animations run** (section 4) and anything longer goes to an isolate (section 8). The platform's ripple and `AnimatedVectorDrawable`s run on RenderThread, but each of their frames still has to make its deadline, and a ripple draws dozens of frames for one tap, so buttons show a press by dimming instead ([Android layer](android.md), Buttons).
- **Layout animations.** A state change inside an animation that moves or resizes views sends the new frames with the descriptor; iOS animates `frame` within the animation; Android animates the view's bounds (`setLeft`, `setTop`, `setRight`, `setBottom` per frame from the animator, with no measure pass) or translation and scale where the size doesn't change. Children are placed for the final size; content of a growing container is clipped, not laid out again per frame.
- **Transitions and matched geometry** run on the backend's copies of the views (as the navigation design does for page transitions), so an unmount waits for the end of its transition without Vex keeping the element.

### Interruptible and retargetable

A new descriptor for a property that is animating starts from its current presented value and, for springs, its current velocity: iOS reads the presentation layer (or uses additive animations), Android reads the animator's current value and the spring's analytic velocity. No jump, no Vex involvement, and the final state is always the last target the core sent, so the model and the screen can't disagree.

### Per-frame values, only when read

- **The frame clock (U-904)** runs (`CADisplayLink`, `Choreographer` callbacks) only while some scope reads a per-frame value: an animation's current value in `body`, a clock, a scroll offset. With no reader there is no display link and no callback.
- **Coalesced.** Each per-frame source updates at most once per vsync; all of a frame's updates are one flush. Gesture events (drag translation, pinch scale) are coalesced by the backend to the latest value per frame, with the velocity from the platform's tracker; iOS's coalesced touches and Android's batched `MotionEvent`s already deliver once per frame on these phones.
- **Gesture-driven animations** (a sheet following a finger, a card dragged and flung) hand the release velocity to a spring descriptor, so the part after the finger lifts is platform-run. Following the finger needs Vex per frame only when the app reads the translation in `body`; a gesture bound directly to a native property (an offset that follows the drag, with bounds and rubber-banding) is designed in U-901, so that common drags cost no Vex at all.

### APIs that never call back into Vex per frame

Scrolling (`ScrollView`, `List`) without an offset reader; pinned headers; implicit and explicit animations, springs, repeats and sequences once started; transitions and matched geometry; navigation push, pop, swipe-back and predictive back reveals; sheets dragged between detents; the keyboard's own animation (the core lays out once for the end frame, and the backend animates with the keyboard's curve and duration); swipe actions and reordering in lists; pull to refresh; progress spinners; native controls while dragged (a slider's value events are coalesced to one per frame, and its thumb moves natively).

APIs that do call back per frame, coalesced: reading `ScrollPosition.offset` in `body`; reading an animation's or clock's current value in `body`; drag and pinch handlers that update state on every change. DevTools marks these readers in the frame chart (section 11), so a per-frame cost is visible and attributable.

### Gates for Phase 9

P5: 50 concurrent spring animations with 0 frames over budget and 0 calls into Vex per animation frame; retargeting each animation every 100 ms adds no frames over budget; a variant that blocks the main thread for 50 ms every 200 ms, and one for 16 ms, still drops no animation frame, on iOS and on Android ([animation](animation.md), Android under main-thread load). Phase 9's "holds the display's frame rate" is P5 passing on the reference phones.

## 7. Complex items and screens

- **Deep trees.** Composed views cost a `body` when dirty and nothing otherwise; layout primitives add no native view. The native view count per row is a P4 metric (≤ 12 for its 25-view row) and DevTools shows it per subtree.
- **Many text runs.** `Text.spans` is one native label with an attributed string, never a label per run; measured once per request.
- **Shadows.** iOS sets `shadowPath` whenever the outline is known ([text and styling](text-and-styling.md)), so Core Animation never derives a shadow from the layer's alpha, which needs an offscreen pass per frame. Android draws shadows from elevation and the outline provider, on RenderThread. P4 scrolls 1,000 shadowed cards.
- **Clipping.** Rounded clips use the layer's own corner radius and the outline provider (`clipToOutline`), which both platforms draw without an offscreen pass for rectangles, rounded rectangles, circles and capsules. Arbitrary path clips are not in 1.0. P4 gates offscreen passes at 0 per steady scroll frame on iOS (checked with Core Animation's offscreen-rendered colouring in a profile run) and overdraw at 2x or less on Android (`debug.hwui.overdraw`, checked by eye once per slice).
- **Blur and materials** (not designed yet): iOS `UIVisualEffectView`, Android `RenderEffect.createBlurEffect` from API 31 on RenderThread, a translucent fill below it. Whatever API brings them, it maps to these and adds a P4 variant.
- **Images in rows.** Decoded off the main thread at the cell's pixel size, from the decoded cache on rebind, loads started by prefetch; the main thread only sets a decoded image. P3 checks that no decode runs on the main thread.
- **Text.** Measurement is cached in Vex. Android measures with a sizing `TextView` today; **Proposal:** the backend measures long texts with `PrecomputedText` (API 28, platform) and sets the same `PrecomputedText` on the label it draws, so the line breaking done for measurement isn't done again at draw, and precomputes texts of prefetched rows off the main thread (U-1081). iOS keeps `UILabel` and its own layout; P7 decides whether a label drawing a cached layout is needed.
- **Screens in a navigation stack.** Covered screens and unselected tabs run no `body` and get no diff, and are flushed only in the frame that shows them again ([navigation](navigation.md)). A push builds the new screen in one frame (budget: one interval, ≤ 6 ms of Vex for 300 views at 120 Hz), and the platform's transition runs after it with no Vex work. P6 checks both, at a stack depth of 20.

## 8. Threading

Everything that touches views, elements, state and the patch buffer stays on the main thread, the main isolate's ([architecture](architecture.md), Threading and isolates). What may run elsewhere:

| Work | Where | How |
|---|---|---|
| App tasks: network, storage, parsing | worker isolates | `isolate.run { ... }` returns a future; the awaiting task resumes on the main isolate in the next pump (woken by `vex_wake_fd`) and writes state |
| JSON decoding of large payloads | a worker isolate | today the decoded value is copied back; with shared values (below) it is decoded straight into a shared value and read with no copy |
| Diffing big lists | a worker isolate, above a threshold | below |
| Image decoding and resizing | the platform's background queue or executor | the backend's own threads; never Vex ([images](images.md)) |
| Text precomputation for prefetched rows (Android) | a background executor | `PrecomputedText.create`, set on the main thread |
| Asset and file reads | a worker isolate | `Asset` reads with `isolate.run` |

### The list diff off the main thread

Designed around the language's planned shared values (Language features missing, plan 1b):

1. When a list's keys change, the core trims the common prefix and suffix inline (O(n) key comparisons, no allocation), which settles appends, single inserts, removes and edits.
2. If the changed middle has fewer keys than the threshold, the core diffs it inline, as today.
3. Above the threshold, the core shares the old and new key snapshots (`share(x)`, frozen and reference-counted, readable from any isolate with no copy), sends them to a worker isolate and keeps showing the old data: the platform list stays bound to the old counts, and rows bound meanwhile resolve against the old snapshot.
4. The worker returns only the edit script (removed, inserted, moved indexes). The core applies it in the next frame as one `listUpdate`. If the data changed again meanwhile, the next diff runs from the snapshot just applied to the newest one; intermediate snapshots are skipped.
5. **The threshold is measured**, not guessed: plan 1a benchmarks `isolate.run` on a 10,000-item diff, and U-1082 sets the threshold where the round trip (send, wake, resume) costs less than the inline diff on the reference phones, starting from the inline costs the render pipeline gives (one move in 10,000 keyed rows under 1 ms, a reverse under 5 ms on the Mac).

Until shared values land, the off-thread path copies keys and is used only when the copy costs less than the inline diff; for `int` keys that is one array copy.

### Main-thread rules for framework code

- Hot paths (diff, layout, encode, bind) use `for` loops over lists, ranges, strings and the built-in `indices`, `enumerated()` and `zip(a, b)`, which allocate nothing; not chains that build lists (`map`, `filter`). Allocation tests guard them.
- No framework code blocks the main thread: file reads, decodes and hashing of large inputs go to an isolate or the platform's background threads.
- The host's pump runs ready task continuations between frames; the hosts pump with `vex_poll_until` and the next frame's deadline once it lands, so a burst of continuations waits for the next pump instead of delaying the frame (Language features missing).

## 9. The benchmark suite

### Where it lives

- **`examples/perf`** (U-1075): one app with committed `ios/` and `android/` projects whose scenarios are chosen by a launch argument (`--es scenario P2` through `am start`, a launch argument on iOS), with deterministic data generated from a seed and bundled images, so runs differ only by the device. Each scenario also runs as a headless view test that checks the deterministic counts (records, `body` runs, allocations, binds).
- **`tools/perf.sh <scenario> --device <serial or udid> [--runs N] [--json]`** builds the app in release (profile for traces), installs it and dispatches to **`tools/perf-android.sh`** (U-1076) or **`tools/perf-ios.sh`** (U-1077); `--json` prints one line per scenario and metric, as `tools/bench.sh --json` does.
- **`tools/perf-compare.sh results.jsonl`** (U-1078) checks the results against the absolute gates in `examples/perf/gates.json` and against the device's baseline in `examples/perf/baseline/<model>.jsonl` (more than 10% worse is reported, as for the core benchmarks), and exits 1 when a gate fails. `--release` checks only the release gates and fails on any of them.
- **Trace markers** (U-1074): profile builds put the frame stages, each list bind, each image decode and each `vxui_frame` on the platform's trace, `ATrace_beginSection` from the C runtime and Kotlin on Android, `os_signpost` intervals on iOS, with the same names DevTools uses. Release builds have none; the cost when tracing is off is one check per stage.

### Driving and measuring

- **Android:** `adb shell input tap`, `input swipe x1 y1 x2 y2 ms` (a 50 ms swipe over 1,600 pixels is the fastest repeatable fling), `input text` and `input keyevent`, scripted with fixed waits; no random input. Metrics: Perfetto (`gfx`, `view`, `input`, `sched`, `freq` categories, FrameTimeline, and the Vex markers) for frames over budget, main-thread time per frame and input to present; `dumpsys gfxinfo <pkg> framestats` after `gfxinfo reset` for a quick view; `dumpsys meminfo` for PSS; `am start -W` for start-up. Each run records the device, build, OS build, battery level, charging state and thermal status (`dumpsys thermalservice`); a run with a thermal status above 0 is discarded and repeated, except in P2c, which measures under sustained load on purpose. Each scenario runs at 120 Hz and again at 60 Hz (the display's refresh rate forced through the developer setting or power-saving mode, restored afterwards).
- **iOS devices:** a UI test target in the perf app's `ios/` project drives taps, swipes (`swipeUp(velocity:)`) and typing through XCTest, run with `xcodebuild test-without-building`; `xcrun xctrace record --template "Animation Hitches"` and the Vex signposts give hitches and main-thread time; XCTest's scroll metrics give the hitch ratio; launch from the host's `VEXUI_LAUNCH_REPORT` line, as `tools/ios-measure.sh` does today. Device runs need U-308.
- **iOS simulator:** the same UI test and launch report, as a rough guide only: no gate is checked on the simulator.
- **Runs:** 10 per scenario unless the table says otherwise, alternating with the comparison app when one is measured; gates apply to the total over all runs.

### Scenarios

Gates are at 120 Hz on the Android reference phone unless noted; "over budget" is section 1's definition.

| ID | Scenario | Driven by | Metrics | Gates | Release gate |
|---|---|---|---|---|---|
| **P1** | Tap stress: the template counter, 100 taps on `+` at about 50 per second | `input tap` loop; XCTest tap loop | frames over budget, main-thread time per frame, Vex time per flush, taps counted, input to present | 0 frames over budget in 10 runs (about 1,700 frames); p99 main thread ≤ 4 ms; all 100 taps counted; input to present p95 ≤ 4 intervals | yes |
| **P2** | Fling 10,000 rows (P2a) and 100,000 rows (P2b): `Pure` rows of two texts and an icon, keyed, from `Rows` | 20 flings down and 20 up (`input swipe 540 1900 540 300 50`, 400 ms apart); `swipeUp(velocity: .fast)` | frames over budget, binds per frame, bind time, Vex frames during flings, PSS before and after | 0 frames over budget; p99 frame time ≤ 75% of the interval; bind p99 ≤ 1 ms; ≤ 3 ms of binds in any frame; 0 Vex calls in frames that bind nothing; P2b memory per section 4 | yes |
| **P2c** | Thermal: P2a run after 5 minutes of sustained load (P2 and P4's flings in a loop), with the thermal status recorded rather than discarded | as P2 | as P2, with the thermal status and CPU frequencies (`freq` track) | P2's gates, under the throttling the load causes | yes |
| **P3** | Image grid: a list with adaptive 100-point columns of 2,000 photos, bundled (1 to 12 megapixel JPEG and HEIC) and from a local server | 10 flings each way | frames over budget after the first second, decodes on the main thread, decoded bytes against drawn bytes, PSS | 0 frames over budget after the first second; 0 decodes on the main thread; no image over 2x its drawn bytes; PSS ≤ 64 MB plus the decoded cache's bound | no |
| **P4** | Complex rows: 1,000 feed cards, each a clipped avatar image, three texts with spans, a badge, four icon buttons, a rounded shadowed card (about 25 views) | 10 flings each way | frames over budget, bind time, native views per row, offscreen passes (iOS), overdraw (Android) | 0 frames over budget; bind p99 ≤ 2 ms; ≤ 12 native views per row; 0 offscreen passes per steady frame | no |
| **P5** | 50 concurrent animations: a grid of 50 cards animating scale, opacity and position with springs, repeating; a retarget variant every 100 ms; a busy variant blocking the main thread 50 ms every 200 ms | the scenario runs itself for 10 s | frames over budget, Vex calls per animation frame | 0 frames over budget and 0 Vex calls per frame (plain and retarget); busy variants (50 ms and 16 ms blocks) 0 dropped animation frames on iOS and Android | yes (plain, retarget and busy) |
| **P6** | Navigation: push and pop a 300-view screen 30 times; push to a depth of 20, write a store every covered screen reads, pop to the root | scripted taps on the push and back buttons; `input keyevent BACK` | Vex time in the push frame, frames over budget during transitions, `body` runs of covered screens, PSS after pop to root | push frame Vex ≤ 6 ms; 0 frames over budget during transitions; 0 covered-screen `body` runs; PSS within 1 MB of the start after a major collection | no |
| **P7** | Text-heavy screen: an article of 5,000 words in 60 paragraphs with spans and three fonts, at the default and the largest text size | open, then 10 flings each way | first-frame Vex time, measure calls, frames over budget | first frame Vex ≤ 12 ms at the default size; 0 measure calls during scroll; 0 frames over budget | no |
| **P8** | Keyboard and a scrolling form: 30 fields in a scroll view; focus a field, type 20 characters, return to the next, drag with the keyboard up, dismiss | `input tap`, `input text`, `input keyevent ENTER`, `input swipe`; XCTest typing | frames over budget during the keyboard's animation, input to present per keystroke, the focused field's frame against the keyboard | 0 frames over budget; keystroke input to present p95 ≤ 4 intervals; the focused field is visible in the keyboard's first frame | no |
| **P9** | Start-up: the template app and the sample app | `am force-stop`, `am kill`, `am start -W` (15 cold, 12 hot, 12 warm); `VEXUI_LAUNCH_REPORT` on iOS | TotalTime, PSS at first frame | section 4, Startup | no |
| **P10** | Memory soak: P2, P3 and P6's scripts in a loop for 30 minutes | the scripts above | PSS each minute, Vex heap after a collection, native view count | section 4, Memory; no crash, no error logged | no |
| **P11** | Search as you type: a field filtering a 10,000-item list, 10 characters at 10 per second, then deleted | `input text` one character at a time, `input keyevent DEL` | Vex time per keystroke (diff included), frames over budget | Vex ≤ 4 ms per keystroke; the list changes in the keystroke's frame; 0 frames over budget | no |
| **P12** | Long scroll view: 200 static rows in a `ScrollView`, without and with a parallax header that reads the offset | 10 flings each way | Vex calls during flings, events per frame | 0 Vex calls without the reader; with it, 1 event and ≤ 0.5 ms of Vex per frame | no |
| **P13** | Background: a 10 Hz timer writes a `State` the screen shows, for 60 s in the background, then the app is shown again | `input keyevent HOME`, wait, `am start`; on iOS the UI test sends the app to the background and activates it | flushes, layout passes and `Choreographer` callbacks while backgrounded, CPU time, the first frame after showing | 0 flushes, 0 layout passes, 0 frame callbacks while backgrounded; CPU time only the timer's; one flush on showing, with the latest value | no |

P13's deterministic half is a headless test: with the backend detached (and with the app phase `background`), 600 timer writes produce 0 flushes, 0 layout passes and 0 frame requests passed to the backend (counted through `FrameStats` and the test backend), and attaching produces exactly one flush whose tree shows the last value.

A slice's pull request runs the scenarios it touches (section 12) and pastes the `tools/perf-compare.sh` table. The full suite runs before every preview tag and after each major OS update of a reference phone.

## 10. The comparison process

- **Equivalent apps.** For each scenario, an equivalent app in a comparable framework, with the same screen, data, sizes and behaviour, built in its release mode, ahead-of-time compiled, with its default renderer. These apps, their build notes and their raw results live outside the repo, in an untracked notes folder of the owner's checkout, and are never committed, named in tracked files or linked from them.
- **Measured the same way.** Same phone, same session, runs alternated, same driver script and the same metrics: FrameTimeline per surface on Android (it sees an app that draws into its own surface exactly as it sees Vex's window, which `gfxinfo` does not), Animation Hitches on iOS (both commit through Core Animation), `meminfo`, `am start -W`. A metric one side can't produce is left out of the comparison rather than replaced by a different one.
- **Verdict per scenario.** Vex passes when its frames over budget are no more than the comparison app's, and its 99th-percentile frame time (Android) or hitch ratio (iOS) is no worse, and, for P9 and P10, its start-up and memory are no worse. A loss is filed as a backlog task before the slice is ticked; the repo records only Vex's numbers, the gates and whether the comparison passed.
- **Cadence.** A slice that touches a scenario runs its comparison too. The whole comparison runs before each preview tag, and again when Vex's result for a scenario moves by more than 10%.

## 11. DevTools

The frame chart and timeline (U-1037 to U-1040, U-1060 to U-1062, and U-1083 for this doc's additions) are where users and the framework's own developers see this contract hold or break:

- **Vex work per frame,** by stage (build, diff, layout, apply) beside the platform's (U-1038: Core Animation commit and present on iOS; UI thread, RenderThread and GPU from `FrameMetrics` on Android), against the display's real refresh rate, frames over budget in red.
- **Frames that ran no Vex work** are counted separately, so "a fling ran 0 Vex frames" is a number on screen; list binds per frame and bind times are a track of their own.
- **Per-frame readers** (views that read a scroll offset, an animation value or a gesture in `body`) are marked on the frames they cost, linked to the view.
- **Frame analysis** (U-1062) adds this doc's hints: binds over budget, main-thread image decodes, a list built in a `Column` of hundreds, a diff that should have gone off the main thread.
- **The same markers as the trace.** Profile builds put the same stage names on Perfetto and Instruments (U-1074), so an app developer can open a system trace and see Vex's stages beside the platform's, and a regression the suite finds can be opened in DevTools with the same names.

## 12. What each slice must include

Each slice below adds its scenarios to `examples/perf` (or extends one), runs them on the Android reference phone (and the iOS one once it exists), and pastes the gate table in its pull request. A gate it can't meet yet is a filed task, not a skipped run.

### Slice 5, scrolling (U-518 to U-520, in progress on `feature/scrolling`)

- **No AndroidX:** the Android `scroll` kind uses the platform's `ScrollView` and `HorizontalScrollView` (nested scrolling is built into `View` since API 21), not `NestedScrollView`, which is AndroidX, as [scrolling and lists](scrolling-and-lists.md) now says.
- **No crossing while scrolling unread:** the `scroll` event is switched on only while something reads `offset`; with it off, a fling makes no JNI call and no `vxui_frame`. Tested headless (no frame and no event per scroll step when unread) and on the phone with P12.
- **Coalesced offset:** with a reader, the backend sends at most one `scroll` event per frame (Android's `onScrollChanged` can fire several times per vsync; keep the latest and send it from the frame callback).
- `contentSize` and `contentInset` are sent only when they change; keyboard avoidance scrolls in the keyboard's first frame (P8's check).
- P12 added and passing; P8's scroll part added.

### Slice 7, assets and images (U-526 to U-529)

- Decodes off the main thread at the drawn size, the decoded cache bounded and cleared on memory warnings, the image id checked when a decode lands.
- Trace markers for decodes; P3 added (the list part waits for slice 8, so slice 7 runs P3 in a `ScrollView` of 200 images first).

### Slice 8, lists (U-521, U-522)

- `VexListView` on Android as section 5 describes, `UICollectionView` on iOS; prefetch on both; height cache and estimates; pinned headers natively; batch updates after `apply` returns.
- Keys in typed arrays for `int` and `string`; memory per unbound row measured headless at 100,000 rows.
- Headless tests of section 5; P2a, P2b, P3 and P4 added and passing, P2 as a release gate from this slice on.
- U-521 is ticked on Android only when `VexListView` beats the comparison app on P2, P3 and P4 and passes their gates and the accessibility checks; otherwise `RecyclerView` replaces it behind the same internal interface (section 5, condition 4). The interface carries no recycler type from the first commit.
- The inline list diff, with the off-thread path behind a threshold once U-1082 can measure it.

### Navigation (U-602 to U-604)

- Covered screens and unselected tabs: 0 `body` runs while hidden (already designed; tested headless and in P6).
- The push frame within one interval; transitions native with no Vex work; P6 added and passing.

### State package (Phase 7)

- `Rows` with `List` as the documented fast path; B7 to B9 of the state design measured on the phone through P2 and P11, not only headless.

### Animation (Phase 9, U-901 to U-909)

- U-901's design follows section 6: descriptors sent once, platform-run, interruptible from the presented value and velocity, per-frame values only when read and coalesced, and a list of the APIs that never call back per frame.
- U-904's frame clock runs only while read. P5 added with U-905, as a release gate from then on.

### App lifecycle (with the window handling of #150 and U-806)

- Detached or backgrounded: writes queue, no flush, no layout, no frame request reaches the platform; one flush on attach or return. P13's headless test lands with the next change to the attach path, and P13 on the phone with U-1076.

### Performance tools (U-1074 to U-1083)

- Trace markers first (U-1074), since every gate above reads them; then `examples/perf` (U-1075) and the Android runner (U-1076), which can run P1 and P9 today; the iOS runner (U-1077) once U-308 makes device builds possible.

## 13. Decisions

1. **The contract.** Absolute gates per scenario, release gates of 0 frames over budget for P1, P2 and P5 on the reference phones, and a per-scenario comparison with an equivalent app in a comparable framework, kept outside the repo.
2. **Over budget is measured by the system compositor's own timeline** (FrameTimeline on Android, Animation Hitches on iOS), because it sees both apps the same way.
3. **The Android list is the host's own `VexListView`,** on platform classes only, rather than `RecyclerView` as an AndroidX exception; the other AndroidX classes named by [scrolling and lists](scrolling-and-lists.md) are replaced too (`ScrollView`, a host refresh view, swipe and drag in the host's gesture layer, `OverScroller`-based smooth scrolling). The milestone: before U-521 is ticked, it beats the comparison app on P2, P3 and P4, or `RecyclerView` becomes the single allowed exception behind the same recycler-agnostic interface.
4. **Animations are descriptors run by the platform;** Android's UI-thread animators are accepted, with Vex's per-frame budget as the rule that protects them.
5. **Big list diffs run on a worker isolate above a measured threshold,** on shared snapshots once the language has them.
6. **A profile-build trace of Vex's stages on the platform's own tracer**, with DevTools' names.
7. **The benchmark app and runners live in the repo**; the comparison apps don't.
8. **A detached or backgrounded app runs no frame and no layout;** writes queue and are flushed once on attach or return (P13).
9. **Gates hold at 120 Hz and 60 Hz, under sustained load (P2c), and on p99 frame time as well as frames over budget;** every performance pull request carries before and after numbers from the reference phone.

## 14. Public API

None in this doc. The perf app, the scripts and the trace markers are internal. The animation and gesture rules of section 6 constrain U-901's API, which is approved with U-901, including the gestures bound directly to native properties it designs.

## 15. Answers to the open questions

Decided by the approver (2026-12-04):

1. **The iOS reference phone** comes from the owner, with U-308; the simulator is a rough guide until then.
2. **A mid-range Android reference** is added before 1.0, with the same gates.
3. **P5's busy-thread variant is absolute on Android too** (changed with the [animation design](animation.md), 2026-12-10): 0 dropped animation frames, measured in its first slice; the animation design has the plan for moving work off the UI thread if Android misses it.
4. **Gestures bound directly to native properties** are designed in U-901.
5. **The warm-start gate** is the median measured in the phone run after #151, plus a margin of 10%.

## Language features used

- Isolates with `isolate.run` and channels; `vex_wake_fd` to resume the main isolate when work finishes (V-617); `freeze` with its O(1) form for lists and maps.
- `vex:runtime` allocation counters for the allocation gates.
- `os.isProfile` for profile-build trace markers ([DevTools](devtools.md), Profile mode).

## Language features missing

The language owner's plans (2026-12-04), with their status:

| Plan | What | Needed for | Status |
|---|---|---|---|
| 1. Off the main thread | **Today:** `isolate.run { ... }` returns a future; isolates have their own heaps and no data races, but values cross by deep copy | Big list diffs, JSON decoding, asset reads (section 8) | Available |
| 1a | A benchmark of `isolate.run` on a 10,000-item diff and a 1 MB JSON decode | The off-thread diff threshold (U-1082) | Planned, design doc first |
| 1b | `share(x)`: deep-freezes a value into a reference-counted shared region readable from any isolate with no copy. A list diff sends the old and new snapshots shared and gets back only the edit script; JSON decodes in the worker straight into a shared value | The list diff path of section 8; JSON results with no copy back | Planned, design doc first |
| 1c | Large strings and `Bytes` cross isolates in O(1) | Image bytes and payloads handed between isolates | Planned, design doc first |
| 2. Zero-allocation iteration | `for`-in over lists, ranges, maps and strings, and the built-in `indices`, `enumerated()` and `zip(a, b)`, allocate nothing in loops; generic `Iterable` through an interface may still allocate | 0 pipeline allocations with idiomatic loops | Landed (vex 61dd3b0) |
| 3. Profiling | Frame pointers in profile builds, `--profile` mode and `os.isProfile`, a PC-to-`.vx`-line map (V-518), current-stack capture | The DevTools CPU profiler (U-1041, U-1042) and attributing frames over budget to `.vx` lines | Planned, after 1 and 2 |

Gaps this doc added, with the language owner's answers:

- **Inline `AnyHashable`** (accepted, queued after the zero-allocation audit): `int`s and strings up to 15 bytes held in the interface value, so a list's key snapshot is an array of values, not of boxes. Until then the list keeps typed arrays for `int` and `string` keys.
- **`vex_poll_until(deadline_ns)`** (accepted, in progress): runs ready tasks until the deadline and reports that work remains, so the host pumps again after the frame. It doesn't preempt a single task's slice, so a long synchronous step in one task still belongs on an isolate.
- **Already filed, needed here:** cooperative cancelling of `isolate.run` (V-862), so an off-thread diff or decode stops when its screen goes; value structs implementing interfaces, or escape analysis, for zero allocations per `Live` update (B3).
