# Gestures

Status: approved with changes (2026-12-10). PF2 (framework foundation F2); U-902, U-903, U-908, U-910 to U-913, and the gesture side of U-523 and U-563. Build: M3b, Dec 15 to Jan 9.

How an app recognises taps, double taps, long presses, drags, pinches, rotations, swipes and hover on any view; how gestures on one view and on nested views decide who wins; how a release velocity reaches the animation engine (F1); drag and drop; swipe to dismiss; and how gestures live beside scrolling and the system's back gestures. It replaces the "Gesture arbitration" section of the [event model](events.md) as the full rules that section points to (U-902, U-903); routing, batching and async handlers stay as that doc defines them.

## Goals

- **The platform recognises.** Every gesture is recognised by native code: `UIGestureRecognizer`s on iOS, and on Android the platform's detectors (`GestureDetector`, `ScaleGestureDetector`, `VelocityTracker`) driven by a small arena in the host. Vex never sees a raw touch for a gesture; it sees phase changes, coalesced to one per frame.
- **Declared, not coded.** A view's gestures and the rules between them are a value the core sends once, as a property. The backend builds recognisers from it and keeps them until the value changes.
- **Only state changes cross.** A tap crosses once. A drag crosses at most once per frame while the app's handler reads changes, and not at all when the app binds the drag to a native property and only wants the end.
- **The same rules on three backends.** Headless, iOS and Android resolve the same touch sequence to the same winner; one contract suite proves it.
- **Native feel.** Slop, timeouts, velocity and fling thresholds are the platform's (`UIKit`'s defaults; `ViewConfiguration`), never constants of ours.

## Kinds of gesture

| Gesture | Recognises | Phases | Values handed to Vex |
|---|---|---|---|
| Tap | `count` taps (1 for a tap, 2 for a double tap), within the platform's slop and double-tap timeout | discrete | location |
| Press | a finger down and up or cancelled on the view, for pressed looks | began, ended, cancelled | location |
| Long press | a finger held for `minimumDuration` within `maximumDistance` | began, changed, ended, cancelled | location |
| Drag | movement past `minimumDistance`, optionally on one axis | began, changed, ended, cancelled | location, start location, translation, velocity |
| Magnify | two fingers pinching | began, changed, ended, cancelled | scale, focal point, velocity of the scale |
| Rotate | two fingers turning | began, changed, ended, cancelled | angle in radians, velocity |
| Swipe | a quick flick in one of the allowed directions: four, or eight with the diagonals | discrete | direction, velocity |
| Hover | a pointer or a stylus over the view without touching (iPad pointer and Pencil; Android mouse and stylus) | began, changed, ended | location |

Raw touches (U-911) are not a gesture: they are a separate `onTouch` modifier with no arbitration, below.

## API

New public API, for approval. It follows the [conventions](conventions.md): one spelling per job, events named `on…`, value structs of 64 bytes or less, physical left and right only where the direction is physical.

### Common forms as modifiers

```swift
extension View {
    /// Returns this view running [action] when tapped [count] times in a row.
    /// An action that waits becomes a task of the view.
    fn onTap(count: int = 1, action: async fn() throws) -> View

    /// Returns this view running [action] when pressed for [minimumDuration],
    /// or the platform's long-press duration when nil; a tap shorter than
    /// that goes to [View.onTap].
    fn onLongPress(minimumDuration: datetime.Duration? = nil, action: async fn() throws) -> View

    /// Returns this view calling [action] with true when a finger goes down
    /// on it and false when it lifts or the touch is taken by a scroll.
    fn onPressChange(action: fn(bool)) -> View

    /// Returns this view calling [action] with true when a pointer enters it
    /// and false when it leaves.
    fn onHover(action: fn(bool)) -> View

    /// Returns this view recognising [gesture] beside its other gestures, the
    /// innermost view winning a conflict.
    fn gesture(gesture: Gesture, priority: GesturePriority = .normal) -> View
}
```

`.onTap` exists today; `count` is added with a default, so every call site stays as it is. A double tap is `.onTap(count: 2)`. When a view has `.onTap()` and `.onTap(count: 2)`, the single tap waits for the double tap to fail, as both platforms do for their own views (a stated rule, below, not an option).

### Gesture values

Continuous gestures and composition use values of the sealed interface `Gesture`:

```swift
/// A gesture a view recognises, built natively from its description.
pub sealed interface Gesture {}

/// A gesture recognising taps.
pub struct TapGesture: Gesture {
    pub let count: int = 1
    pub let action: async fn() throws
}

/// A gesture recognising a press held in place.
pub struct LongPressGesture: Gesture {
    pub let minimumDuration: datetime.Duration? = nil   // nil: the platform's
    pub let maximumDistance: float = 10
    pub let onStarted: fn(Point)? = nil
    pub let action: async fn() throws
}

/// A gesture following one finger's movement.
pub struct DragGesture: Gesture {
    pub let minimumDistance: float = 10
    pub let axis: GestureAxis = .both
    pub let onStarted: fn(DragValue)? = nil
    pub let onChanged: fn(DragValue)? = nil
    pub let onEnded: fn(DragValue)? = nil
    pub let onCancelled: fn()? = nil
}

/// A gesture following two fingers pinching.
pub struct MagnifyGesture: Gesture {
    pub let onChanged: fn(MagnifyValue)? = nil
    pub let onEnded: fn(MagnifyValue)? = nil
    pub let onCancelled: fn()? = nil
}

/// A gesture following two fingers turning.
pub struct RotateGesture: Gesture {
    pub let onChanged: fn(RotateValue)? = nil
    pub let onEnded: fn(RotateValue)? = nil
    pub let onCancelled: fn()? = nil
}

/// A gesture recognising a quick flick.
pub struct SwipeGesture: Gesture {
    pub let directions: SwipeDirections = .fourWay
    /// The shortest movement that counts, in points.
    pub let minimumDistance: float = 30
    /// The slowest release that counts, in points per second; nil for the platform's fling velocity.
    pub let minimumVelocity: float? = nil
    pub let action: fn(SwipeDirection)
}

/// A gesture following a pointer over the view.
pub struct HoverGesture: Gesture {
    pub let onChanged: fn(Point?)    // nil when the pointer leaves
}
```

Values handed to handlers, each an all-`let` value struct:

```swift
/// Where a drag is, from its start.
pub struct DragValue {
    pub let location: Point          // in the view, leading-based
    pub let startLocation: Point
    pub let translation: Point       // location − startLocation
    pub let velocity: Point          // points per second, from the platform's tracker

    /// Returns where the drag would come to rest if released now, with the
    /// platform's deceleration.
    pub fn predictedEnd() -> Point
}

pub struct MagnifyValue { pub let scale: float; pub let focalPoint: Point; pub let velocity: float }
pub struct RotateValue { pub let angle: float; pub let velocity: float }   // radians, radians per second

pub enum GestureAxis { both, horizontal, vertical }
pub enum SwipeDirection { left, right, up, down, upLeft, upRight, downLeft, downRight }   // physical
pub struct SwipeDirections { ... }   // a set: .fourWay, .eightWay, .horizontal, .vertical, .left, ...
pub enum GesturePriority { normal, high, simultaneous }
```

The handler phase is the callback: `onStarted`, `onChanged`, `onEnded` and `onCancelled` replace a phase field, so a handler can't forget a case. Every gesture that called `onStarted` or `onChanged` ends with exactly one `onEnded` or `onCancelled` (the [event model](events.md)'s phase rule).

**Swipe classification.** A swipe is decided once, when the finger lifts: the movement from the touch's start must be at least `minimumDistance` and the release speed at least `minimumVelocity`. Its angle picks the direction: with `.fourWay`, four sectors of 90° centred on the axes; with `.eightWay`, eight sectors of 45° centred on the axes and the diagonals, so a flick 20° off horizontal is `left` or `right` and one at 40° is a diagonal. A direction outside `directions` doesn't recognise, and the touch stays free for a scroll view or an ancestor. The rule is the same code on the three backends (iOS and Android don't classify diagonals natively), so the contract suite pins the sector boundaries.

### Composition

```swift
extension Gesture {
    /// Returns a gesture recognising this one and [other] at the same time.
    fn simultaneously(with other: Gesture) -> Gesture
    /// Returns a gesture trying this one first and [other] only if this one fails.
    fn exclusively(before other: Gesture) -> Gesture
    /// Returns this gesture held until [other] fails.
    fn requiringFailure(of other: Gesture) -> Gesture
}
```

Priority between views is the `priority` of `.gesture`:

| `priority` | Meaning |
|---|---|
| `.normal` | the innermost view's gesture wins a conflict with an ancestor's gesture of a conflicting kind |
| `.high` | this view's gesture is tried before its descendants' gestures, which wait for it to fail |
| `.simultaneous` | this view's gesture runs together with its descendants' gestures |

Conflicting kinds: taps with taps of the same count, long presses with long presses, drags with drags on an overlapping axis and with scrolling on that axis, magnify and rotate with themselves and with zooming scroll views. A tap and a drag never conflict: a touch that moves past the slop is no longer a tap.

### Hit testing

```swift
extension View {
    /// Returns this view taking touches inside [outline] instead of its
    /// painted area.
    fn contentShape(outline: Outline) -> View
    /// Returns this view letting touches through to the views behind it when
    /// [on] is false; its descendants don't receive them either.
    fn allowsHitTesting(on: bool) -> View
}
```

- **Default.** A native container takes touches in its whole frame (today's behaviour, [event model](events.md) parity row). A layout-only view (`Column`, `Row`, padding) has no native view, so a gesture on it creates a container for it (as `.onTap` does today, [layout](layout.md)), which then takes touches in its whole frame.
- `.contentShape(.circle)` narrows the area (a round button in a square frame); `.contentShape(.rectangle)` is the explicit form of the default. The outline is an [`Outline`](text-and-styling.md), the type `.clipShape` takes.
- `.allowsHitTesting(false)` is U-912; `.disabled()` keeps its meaning (blocks and announces disabled).
- **Minimum targets.** Views with a tap, press or long press take touches in an area grown to 44 points (iOS) or 48 dp (Android) around their frame, as buttons do already ([views](views.md), accessibility defaults), clipped where it would overlap a sibling's area. Layout is unchanged. The rules and the checks are in [semantics](semantics.md).

### Gesture-driven motion and F1

A drag hands its release velocity to the animation engine in three ways.

1. **Through state.** The handler writes state and starts an F1 animation with the velocity: `onEnded: { v in withAnimation(.spring(velocity: v.velocity.y)) { offset.value = snapped(v.predictedEnd()) } }`. F1's `Animation.spring(response:dampingFraction:velocity:)` takes one number, the velocity along the change, so the handler passes the component of `velocity` on the animated axis. F2 guarantees `velocity` is the platform tracker's value at the last move, in points per second in the view's leading-based coordinates. `MagnifyValue.velocity` and `RotateValue.velocity` feed a spring on scale and angle the same way.
2. **Moving the view, no Vex per frame.** `.dragOffset` is the one way a view follows the finger with no Vex work per frame; F1 (animation) references it rather than defining its own. The common "card follows the finger, then settles" needs no handler per move:

```swift
extension View {
    /// Returns this view moved by [offset] and moved natively while dragged
    /// on [axis], kept inside [bounds] with rubber-banding at its edges;
    /// [offset] is written once when the drag ends, and [onEnded] chooses
    /// where it settles.
    fn dragOffset(offset: Binding<Point>, axis: GestureAxis = .both, bounds: Rect? = nil,
                  onEnded: fn(DragValue) -> Point = { v in v.translation }) -> View
}
```

While the finger is down the backend sets the view's translation itself (`transform` on iOS, `translationX`/`translationY` on Android). On release Vex runs `onEnded` once, writes the binding, and the move to the settled point is an F1 spring descriptor seeded with the release velocity, so it is platform-run too. Vex cost for the whole gesture: two crossings.

Fling of scroll views stays the platform's physics (UIScrollView deceleration, `OverScroller`), never ours.

3. **Driving an animation, no Vex per frame.** A drag that should move something other than its own view (a scene that zooms, layers that part, a header that collapses) drives an F1 controller's timeline instead:

```swift
extension DragGesture {
    /// Returns this drag moving [controller]'s timeline while held: [distance]
    /// points along the drag's axis is the whole timeline, from where it is
    /// when the drag starts; a negative [distance] advances it as the finger
    /// moves up or toward the leading edge.
    fn drives(controller: AnimationController, distance: float) -> DragGesture
}
```

The backend maps the native recogniser straight onto the timeline: on iOS the pan recogniser's action, on Android the arena's drag member, each sets the controller's fraction (`translation / distance`, clamped to 0 and 1, plus where the drag started) and the views following that controller's driver update in the same callback, with no Vex call. On release the velocity, converted to fractions per second (`velocity / distance`), goes to the controller: with no `onEnded` on the drag, the backend flings the controller with it (F1's `fling`); with an `onEnded`, Vex runs it once with the `DragValue` and the app chooses `fling` or `animateTo` with a spring seeded by that velocity. Either way the run after the finger lifts is platform-run. F1 owns the controller and its release animations; F2 owns the recogniser, the mapping and the velocity.

### Drivers: continuous values for F1 (PS.2)

Some motion follows a continuous input frame by frame: a pager's layers fade and slide with the fractional page, a header shrinks with the scroll offset, a scene scales with a drag. Reading those values in `body` works (one crossing per frame, coalesced, [performance](performance.md) section 6), but the common cases should cost no Vex at all. F2 exposes the inputs as **drivers**, values that live on the native side, and F1 maps them to view properties natively.

```swift
/// A continuous value produced natively by a scroll view or a gesture,
/// which animations can follow without Vex running each frame.
pub struct Driver {
    internal source: int       // the source's element key, resolved to its native id at commit
    internal channel: DriverChannel
}

extension reactive.ScrollPosition {
    /// The scroll offset on [axis], in points from the content's place at rest.
    fn offsetDriver(axis: layout.Axis = .vertical) -> Driver
    /// The fractional page of a paging scroll view or list: 2.5 is halfway between pages 2 and 3.
    fn pageDriver() -> Driver
    /// The current fractional page, read in `body` (one crossing per frame while read).
    get page -> float
}


```

- **Sources**: a scroll view's or list's offset per axis, the fractional page (offset divided by the page size of a `.paging` scroll view, or by the row pitch of a snapping list), a controller driven by a drag (through `DragGesture.drives`, so a drag reaches other views only through a controller's timeline), a magnify's scale, a dismissible's progress (0 to 1).
- **Consumers** are F1's: a view property mapped from a driver through a piecewise-linear table, clamped or extended, optionally smoothed by a spring (F1's `.animated(by: pager.pageDriver(), from: float(i - 1), to: float(i + 1), tracks: [...])`). F1 owns that side; F2 owns that the source publishes once per display frame on the main thread, before Core Animation's commit (iOS: `scrollViewDidScroll:` and the recognisers' actions; Android: `OnScrollChangeListener` and the arena, before `Choreographer`'s traversal), so a driven property never lags its source by a frame.
- **Native path.** The backend keeps, per source, the list of driven properties; on each source change it evaluates the tables and sets `transform`, `alpha` and the rest directly. Vex runs when the mapping changes, not per frame.
- **Vex path.** `ScrollPosition.offset` (have) and the new `page` read the same values in `body` when app logic needs them, such as a page indicator's label; `onPageChange` fires once per settled page.

### Call sites: controllers, pinch with pan, eight-way swipe, pagers

A vertical drag that zooms a full-screen scene: dragging up drives the zoom, and letting go springs back or, after a flick, completes it:

```swift
struct Scene: View {
    zoom = AnimationController(duration: .millis(600), curve: .easeOut)   // F1's controller

    fn body() -> View => Stack {
        Sky().animated(by: zoom.driver, tracks: [.scale([Key(value: 1, at: 0), Key(value: 1.1, at: 1)])])
        Monument().animated(by: zoom.driver, tracks: [.scale([Key(value: 1, at: 0), Key(value: 1.4, at: 1)])])
    }
    .gesture(DragGesture(axis: .vertical, onEnded: { d in release(d) }).drives(zoom, distance: -300))

    /// Completes the zoom after a flick or most of the way, and springs back otherwise.
    fn release(d: DragValue) {
        let v = d.velocity.y / -300
        if v > 1.5 || zoom.value > 0.6 {
            zoom.fling(velocity: max(v, 1))
        } else {
            zoom.animateTo(fraction: 0, animation: .spring(response: .millis(350), dampingFraction: 0.8, velocity: v))
        }
    }
}
```

The drag and both release animations cost no Vex per frame: one crossing when the finger lifts, to run `release`. Without `onEnded` the backend flings the controller with the release velocity and Vex isn't called at all.

Pinch and pan together, on content that relayouts with the scale (a timeline whose zoom changes spacing, not a bitmap):

```swift
Timeline(events, pointsPerYear: base.value * pinch.value)
    .offset(x: pan.value)
    .gesture(MagnifyGesture(onChanged: { m in pinch.value = m.scale },
                            onEnded: { m in base.value *= m.scale; pinch.value = 1 })
        .simultaneously(with: DragGesture(minimumDistance: 0,
                            onChanged: { d in pan.value = start.value + d.translation.x },
                            onEnded: { d in start.value = pan.value })))
```

With two fingers down the drag follows their centroid (iOS: the pan's `translationInView:` over all touches; Android: the arena's drag member uses the focal point), so pinching while moving zooms about the fingers and pans at once. For a photo, where a bitmap scale is right, `ScrollView.zoom` does both natively with no handler.

An eight-way swipe that moves the selection in a grid:

```swift
PhotoGrid(photos, selected: selected.value)
    .gesture(SwipeGesture(directions: .eightWay, minimumDistance: 40) { dir in
        withAnimation(.spring(response: .millis(300), dampingFraction: 0.85)) { selected.value = neighbour(selected.value, dir) }
    })
```

A pager whose layers follow the fractional page natively:

```swift
let pager = ScrollPosition()
ScrollView(.horizontal, position: pager) {
    Row { for i in 0..scenes.len {
        Stack {
            Sky(scenes[i]).animated(by: pager.pageDriver(), from: float(i - 1), to: float(i + 1),
                                    tracks: [.offsetX([Key(value: -80, at: 0), Key(value: 80, at: 1)])])
            Foreground(scenes[i]).animated(by: pager.pageDriver(), from: float(i - 1), to: float(i + 1),
                                           tracks: [.opacity([Key(value: 0, at: 0.25), Key(value: 1, at: 0.5), Key(value: 0, at: 0.75)])])
        }.frame(width: screenWidth)
    } }
}
.snap(.paging)
Text("{int(pager.page) + 1} / {scenes.len}")     // reads the page in body: one crossing per page change
```

### Swipe to dismiss and swipe actions

Rows of a `List` already get swipe actions, delete and move from U-523 ([scrolling and lists](scrolling-and-lists.md)): native on iOS (`UIContextualAction`), the host's gesture layer on Android. F2 supplies that gesture layer, and makes the same modifier work outside a list:

```swift
extension View {
    /// Returns this view sliding away when swiped past [threshold] of its
    /// width toward an edge in [edges], showing [background] behind it;
    /// [confirm] may keep it, and [onDismiss] runs once it has gone.
    fn dismissible(edges: HorizontalEdges = .trailing, threshold: float = 0.4,
                   background: fn(HorizontalEdge) -> View,
                   confirm: (async fn(HorizontalEdge) -> bool)? = nil,
                   onDismiss: async fn(HorizontalEdge)) -> View
}
```

- Edges are leading and trailing, flipped in right-to-left layouts, unlike `SwipeDirection`.
- The slide, the snap back and the collapse after dismissal are F1 descriptors run by the platform; Vex runs `confirm` (may wait, e.g. for an alert) and `onDismiss`.
- A horizontal dismissible inside a vertical scroll view never fights it: the drag is axis-locked (below).
- `.swipeActions` outside a list (a card in a `ScrollView`) uses the same layer instead of warning, once G4 ships.
- Both are offered as accessibility custom actions ([semantics](semantics.md)), so no one needs the swipe.

### Drag and drop (U-913)

```swift
/// What a drag carries; the app keeps its model and carries a key for in-app moves.
pub enum DragItem {
    text(string)
    url(string)
    image(Bytes)
    app(kind: string, key: string)   // only inside this app
}

extension View {
    /// Returns this view starting a drag of [items] on a long press, shown
    /// under the finger as a lifted copy of the view.
    fn onDrag(items: fn() -> [DragItem]) -> View
    /// Returns this view accepting drops of the kinds in [accepts]; [action]
    /// gets the items and the location and returns whether it took them.
    fn onDrop(accepts: [DragItemKind], isTargeted: Binding<bool>? = nil,
              action: async fn([DragItem], Point) -> bool) -> View
}
```

`DragItem` is an enum rather than a generic payload because generic methods in interface extensions (V-196) aren't available; `app(kind:key:)` keeps typed model values in the app, keyed. System drag between apps: iPad and iPhone on iOS 15 and later (`UIDragInteraction`, `UIDropInteraction`, with `NSItemProvider` for text, URLs and images); Android with `View.startDragAndDrop` and `DRAG_FLAG_GLOBAL` (split screen, freeform windows), `OnDragListener` for drops. Reordering inside lists stays U-523's `onMove`.

### Raw touches (U-911)

`fn onTouch(action: fn(Touch)) -> View`, with `Touch { phase, location, pressure, kind }` (finger, pencil, pointer). It doesn't join arbitration: it observes every touch on the view (iOS `touchesBegan` and the rest on the host container, with `cancelsTouchesInView` unaffected; Android the container's `dispatchTouchEvent` before children), coalesced to one call per frame per touch. For drawing apps and custom controls; Should, after M3b's Must rows.

## Call sites

A swipe row with actions, in a list (U-523's modifier, F2's layer on Android):

```swift
List(tasks.value, id: { t in t.id }) { t in
    TaskRow(t)
        .swipeActions {
            SwipeAction("Delete", icon: .trash) { remove(t) }.role(.destructive)
            SwipeAction("Pin", icon: .pin) { pin(t) }.tint(.warning)
        }
        .swipeActions(edge: .leading) {
            SwipeAction("Done", icon: .check) { complete(t) }.tint(.success)
        }
}
```

The same outside a list, with a card that slides away:

```swift
NoticeCard(n)
    .dismissible(edges: .both, background: { edge in
        Label(edge == .trailing ? "Archive" : "Snooze", icon: edge == .trailing ? .archive : .clock)
            .padding(16).background(.surface)
    }) { edge in await settle(n, edge) }
```

Drag to reorder, in a list and in a free-form board:

```swift
List {
    ForEach(steps.value, id: { s in s.id }) { s in StepRow(s) }
        .onMove { from, to in steps.value.move(from, to) }
}

// A board: columns accept cards dragged from any column.
Column {
    for card in column.cards {
        CardView(card).onDrag { [.app(kind: "card", key: card.id)] }
    }
}
.onDrop(accepts: [.app], isTargeted: hovering) { items, at in
    move(items, to: column, at: at)
    return true
}
```

Pinch zoom on an image, natively, with double tap to zoom (U-563):

```swift
ScrollView(.both) {
    Image.url(photo.url).resizable(.fit)
}
.zoom(scale: zoom, range: 1...4, doubleTapScale: 2)
```

`.zoom` is a `ScrollView` method: `UIScrollView`'s own zooming on iOS (`viewForZoomingInScrollView:`, `minimumZoomScale`, `maximumZoomScale`, `zoomToRect:animated:` for the double tap), and on Android the host's two-axis scroll view with a `ScaleGestureDetector` scaling the content's `scaleX`/`scaleY` about the focal point and widening its scroll range. `zoom` is a `Binding<float>` written once when each pinch ends. The pinch never calls Vex while it moves.

Pinch with app logic, when the scale must drive other views:

```swift
struct Photo: View {
    var scale = State(1.0)
    var live = State(1.0)
    fn body() -> View => Image("map")
        .scaleEffect(scale.value * live.value)
        .gesture(MagnifyGesture(
            onChanged: { m in live.value = m.scale },
            onEnded: { m in
                withAnimation(.spring(velocity: m.velocity)) {
                    scale.value = clamp(scale.value * m.scale, 1, 4)
                    live.value = 1
                }
            }))
}
```

A nested horizontal carousel in a vertical scroll, on a pushed screen, beside the back swipe:

```swift
ScrollView {                                   // vertical
    Header()
    ScrollView(.horizontal) { Row { for p in promos { PromoCard(p) } } }
        .snap(.children(alignment: .start))
    Feed()
}
// Nothing to write: the carousel scrolls horizontally, the page vertically,
// and a swipe from the leading screen edge goes back. When the carousel is at
// its first card, a swipe from its leading part that starts at the screen edge
// goes back too.
```

## Arbitration rules

These are the rules every backend implements, and the contract suite checks.

1. **Hit test picks a chain.** The platform's hit test (`hitTest:withEvent:` honouring `.contentShape` and `.allowsHitTesting`; `dispatchTouchEvent` likewise on Android) gives the deepest view under the finger. Its gestures and those of its ancestors, up to the root, are the candidates; gestures of siblings never are.
2. **Innermost first.** Among conflicting candidates, the deepest view's gesture is tried first; an ancestor's waits for it to fail. `.high` reverses that for the view that sets it; `.simultaneous` exempts it.
3. **Within one view**, gestures are composed by the app's composition, else: a higher tap count is tried before a lower one (single waits for double); a long press and a tap run together until the long press's duration passes; a drag and a long press: the drag wins if movement passes its distance first.
4. **Scrolling.** A drag on an axis a scroll view scrolls conflicts with that scroll view. The deeper of the two wins (rule 2), but an axis-locked drag only begins when the first movement past the slop is on its axis; otherwise it fails and the scroll takes the touch. So a horizontal drag or `dismissible` inside a vertical scroll view and a vertical scroll inside a horizontal pager both work with no code. A tap, press or long press is `cancelled` once its scroll view starts scrolling.
5. **Nested scroll views** use the platform's own handling: the inner one scrolls on its axis; on the same axis the inner one scrolls until it reaches its end, then the outer one takes over on the next drag (both platforms' nested scrolling).
6. **System back.** On iOS a swipe starting within the screen's leading edge goes to the navigation stack's `interactivePopGestureRecognizer`: horizontal drags, horizontal scroll views at their leading end and dismissibles require it to fail. On Android the system's back gesture and the gesture insets (`getSystemGestureInsets`) win before the app sees the touch; intercepting back stays U-607's `.onBack`. Views that must take touches at the edge get exclusion rectangles: automatically for drawers, sliders and `.dismissible`s near an edge, and by `.systemGestureExclusion(edges)` for anything else (Android mapping, item 6).
7. **Controls keep their own tracking.** Buttons, toggles, sliders and text fields aren't arbitrated by Vex rules; an ancestor's gesture conflicting with them waits for them (a slider inside a dismissible slides).
8. **Cancellation.** A system gesture, a scroll taking over, the view's removal or its gesture value changing kind cancels a gesture in progress, which then gets `onCancelled`.

## Native mapping

### iOS

| Description | Recogniser |
|---|---|
| Tap, `count` | `UITapGestureRecognizer`, `numberOfTapsRequired` |
| Press | `VXUIPressRecognizer`, a `UIGestureRecognizer` subclass: began on `touchesBegan`, ended on lift, failed past the slop; recognises simultaneously with every other recogniser and never cancels touches |
| Long press | `UILongPressGestureRecognizer`, `minimumPressDuration`, `allowableMovement` |
| Drag, axis | `UIPanGestureRecognizer`; `gestureRecognizerShouldBegin:` checks `translationInView:` against `minimumDistance` and the axis (a subclass delays `began` until the distance is reached, since the pan's own threshold is fixed) |
| Magnify | `UIPinchGestureRecognizer` (`scale`, `velocity`, `locationInView:`) |
| Rotate | `UIRotationGestureRecognizer` (`rotation`, `velocity`) |
| Swipe | `VXUISwipeRecognizer`, a `UIPanGestureRecognizer` subclass that classifies on lift by the rule above (`UISwipeGestureRecognizer` has no diagonals and no thresholds to set); velocity from `velocityInView:` |
| Hover | `UIHoverGestureRecognizer` |
| Drag and drop | `UIDragInteraction` (lift preview from the view), `UIDropInteraction` |
| Zoom | `UIScrollView` zooming |
| Content shape, hit testing | `pointInside:withEvent:` of the host container against the outline's path; `userInteractionEnabled` |

Composition through `UIGestureRecognizerDelegate` on the shared `VXUIEventTarget` ([events.m](../../packages/ui/platform/ios/events.m), which already handles link taps):

- **Simultaneous**: `gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:` returns YES for pairs in a simultaneous group, and for `.simultaneous` views' recognisers with any other.
- **Exclusive, requires-failure, tap counts**: `requireGestureRecognizerToFail:` when the recognisers are made, for edges inside one view.
- **Across views**: `gestureRecognizer:shouldRequireFailureOfGestureRecognizer:` and `shouldBeRequiredToFailByGestureRecognizer:` answer from the two views' depth and priority, so rule 2 holds without the backend walking the tree for each touch: the answer compares the recognisers' views with `isDescendantOfView:`.
- **Scroll**: axis-locked pans fail on the wrong axis in `gestureRecognizerShouldBegin:`, which hands the touch to `UIScrollView`'s `panGestureRecognizer`; a scroll view whose content is at its leading end requires the navigation controller's `interactivePopGestureRecognizer` to fail.

### Android

Android has no recogniser framework for arbitrary views, so the host has a small arena, in Kotlin, at the root (`VexRoot`'s `dispatchTouchEvent`, which sees every `MotionEvent` before any child):

1. On `ACTION_DOWN` it hit-tests (honouring content shapes and `allowsHitTesting`), collects the chain's gesture descriptions and makes one member per gesture, reusing members from a pool.
2. Members are the platform's detectors wrapped in a common state machine (`possible`, `began`, `changed`, `ended`, `failed`, `cancelled`):
   - taps, double taps and long presses: `GestureDetector` with `OnDoubleTapListener` (timeouts from `ViewConfiguration.getDoubleTapTimeout`, `getLongPressTimeout`, slop from `getScaledTouchSlop`);
   - drags: the slop and axis check, with `VelocityTracker` (`computeCurrentVelocity(1000)`) for velocity;
   - magnify: `ScaleGestureDetector`; rotate: the angle between the first two pointers, smoothed;
   - swipe: a drag that ends above `getScaledMinimumFlingVelocity` in an allowed direction;
   - hover: `onHoverEvent` on the host view (no arena; hover doesn't conflict).
3. Each event is fed to the live members in rule order. The first member to leave `possible` for `began` wins its conflicts: the others fail, unless the composition says simultaneous or a requires-failure edge holds it.
4. When a drag wins, the arena calls `requestDisallowInterceptTouchEvent(true)` on the target's parent, so scroll views (the host's `Scroll.kt` and the list) stop intercepting. When an axis-locked drag fails, the scroll view's own `onInterceptTouchEvent` takes the touch on the same move, since it sees the event after the arena: the decision is made once, on one event, with the same slop as the scroll view.
5. Controls (`Button`, `Switch`, `SeekBar`, `EditText`) keep their own `onTouchEvent`; members of ancestors that conflict with them wait for `ACTION_UP` or a cancel.
6. **System gesture exclusion.** Views that must win over the system back gesture set `setSystemGestureExclusionRects` on themselves, in their own coordinates, updated with their frames:
   - automatically for drawers (the edge strip the drawer opens from), sliders (the track) and `.dismissible`s whose frame lies within the system gesture inset of the edge they swipe toward;
   - for anything else, only with `fn systemGestureExclusion(edges: HorizontalEdges) -> View`, which excludes the view's frame where it meets those edges' insets; it does nothing on iOS, where the back swipe is arbitrated by rule 6 instead.
   The platform honours at most 200 dp of exclusion per edge, the lowest rectangles first. The host sums the requested heights per edge on each commit; past 200 dp a debug build logs a warning naming the views, the edge and the total, and release builds leave the platform's cap to apply.

Drag and drop: `startDragAndDrop` with a `DragShadowBuilder` drawn from the view, `OnDragListener` on targets; `DRAG_FLAG_GLOBAL` and `ClipData` for text, URIs and images between apps. Zoom: the host scroll view and `ScaleGestureDetector`, described above. Press feedback (U-910): the press member drives the view's pressed state, drawn as the dim the [performance](performance.md) design picked over the ripple.

### Headless

The headless backend runs the same arena as Android, written in Vex over the decoded gesture descriptions, with fixed slop (8), double-tap timeout (300 ms), long-press duration (500 ms) and fling velocity (50/s), on the fake clock. It doesn't imitate UIKit's recognisers one by one: the contract suite defines the outcomes, and each backend must reach them.

## Op and ABI impact

All minor additions to ABI 2 (each `since` the next minor after the branches merged before it):

| Addition | Kind | Notes |
|---|---|---|
| `gestures` | property, bytes, on every kind that takes `tap` today | the encoded gesture list: per gesture its kind, options (count, durations, distances, axis, directions), its priority, and the composition edges (simultaneous groups, requires-failure pairs) as indices; sent whole when it changes, compared by bytes so a rebuilt closure doesn't resend it |
| `hitOutline` | property, outline | `.contentShape`; default none (the frame) |
| `hitTesting` | property, bool | `.allowsHitTesting`; default true |
| `dragOffset` | property, bytes | axis, bounds and rubber-band flag of `.dragOffset` |
| drives, in `gestures` | part of the encoded gesture | for a drag with `.drives`, the controller's timeline id (F1's `timeline` kind) and the distance; the backend moves the timeline from the recogniser and, with no `onEnded`, flings it on release |
| `gestureExclusion` | property, int | the edges of `.systemGestureExclusion`, or set by the core for drawers, sliders and edge dismissibles; Android only |
| `zoom`, `zoomRange`, `doubleTapZoom` | properties of `scroll` | U-563 |
| `drivers` | property, bytes | on a driven view: per driven property, the source's native id, the channel and the input and output tables (F1 defines the property side); a source with no driven view publishes nothing |
| `drag`, `drop` | properties, bytes | the item kinds a view offers and accepts |
| `gesture` | event kind | `serial` = the gesture's index in `gestures`; `phase`; `x`/`y` location; `dx`/`dy` translation; `vx`/`vy` velocity; `value` scale or angle; `flags` the swipe direction or the tap count |
| `dragItems`, `dropItems` | event kinds | the payload as bytes (items encoded like menus) |
| `touch` | event kind | U-911 |

`vxui_event` already carries `x`, `y`, `dx`, `dy`, `vx`, `vy` and `value`, so no struct changes and no major bump. The existing `tap` and `longPress` events stay for controls and links, and for views with only `.onTap()` (one recogniser, no `gestures` bytes), so today's apps send exactly the same records.

The event router finds the handler from the element's current view and the `serial` index, as it does for menus; a gesture list that changed shape since the event was sent is detected by the gesture's kind in the encoded list, and the event is dropped as late (counted, as today).

## Performance budget

| Case | Vex | Main thread | Allocations |
|---|---|---|---|
| Touch on a view whose gestures don't recognise | 0 crossings | iOS: UIKit's own; Android: arena ≤ 30 µs per `MotionEvent` | 0 in the arena (pooled members) |
| Tap | 1 crossing, ≤ 0.5 ms to the handler's writes (P1's budget) | as P1 | the handler's own |
| Drag with `onChanged` | 1 crossing per frame at most (coalesced to the latest move), ≤ 0.3 ms of Vex beside the flush | ≤ 4.2 ms per frame at 120 Hz | the handler's own |
| Drag with `.dragOffset` or `.drives`, a `.zoom` pinch, a dismissible's slide, a list swipe | **2 crossings for the whole gesture** (start is not even one: began isn't sent; end and the settle) | ≤ 2 ms per frame on Android; UIKit's own on iOS | 0 per frame |
| Driven properties (pager layers, header from offset) | **0 crossings per frame** | ≤ 2 µs per driven property per frame on Android; iOS sets layer properties in the same transaction | 0 |
| Building recognisers | once per change of `gestures`, ≤ 20 µs per gesture | | one object per recogniser |
| Input to photon (drag with a reader) | performance.md's gates: Android p50 ≤ 3 intervals; iOS p95 ≤ 1 interval to the commit | | |

New benchmark **P14**, added with G2: a list of 200 cards, each with `.dismissible` and a `.dragOffset` handle; 20 drags and 20 dismissals scripted (`input swipe`; XCTest), with a variant whose drags use `onChanged` writing a `State` read by a label. Gates: 0 frames over budget; 0 Vex crossings per frame during `.dragOffset` and dismissal slides; 1 crossing and ≤ 0.3 ms per frame in the reader variant.

## Testing

### Headless

```swift
test "a dismissed card is archived" {
    let tester = ViewTester(Inbox())
    tester.drag(tester.find(testId: "notice-1"), by: Point(x: -300, y: 0), velocity: Point(x: -900, y: 0))
    await tester.settle()
    expect(archived.value == ["notice-1"])
}
```

Tester calls send the full event sequences through the headless arena, so arbitration is tested, not bypassed: `tap(finder, count:)`, `press(finder)`, `longPress(finder, duration:)`, `drag(finder, by:, velocity:, steps:)` (a drag on a view inside a scroll view goes through rule 4), `pinch(finder, scale:, velocity:)`, `rotate(finder, angle:)`, `swipe(finder, direction:)`, `hover(finder, at:)`, `dragAndDrop(from:, to:)`, `swipeBack(...)` (navigation). Each fails naming the view when nothing recognised the gesture ("Card 'notice-1' has no gesture that recognises a horizontal drag; the vertical ScrollView took it").

The printed tree shows gestures decoded: `container (NoticeCard) #notice-1 gestures=[dismissible(trailing,0.4), tap×2 ⊳ tap] on=gesture`.

The contract suite holds one table of touch sequences (positions over time, two fingers for pinch and rotate) and the winner and callbacks each must produce, run on headless, on the simulator (synthesised through `UITouch` injection in the test host, as the iOS tester's tap does) and on Android (`MotionEvent.obtain` dispatched to the root in `TestHost`).

### End to end (R evidence)

Fresh `vex new --app` apps under `tools/e2e/`, driven by `tools/e2e.sh`:

| Check | iOS (`vex-temp` simulator, idb) | Android (RZCY21QK7MA, adb) |
|---|---|---|
| Tap, double tap, long press | `idb ui tap --duration`; two taps within 0.2 s | `input tap`; `input swipe x y x y 800` for a long press |
| Drag and fling, axis lock in a scroll view | `idb ui swipe --duration` | `input swipe x1 y1 x2 y2 ms` |
| Swipe row actions, dismissible, swipe back | `idb ui swipe` from the edge | `input swipe`; back from the edge through the system |
| Pinch, rotate, zoom | the XCUITest target (`pinch(withScale:velocity:)`, `rotate(_:withVelocity:)`), since idb has no multi-touch | `input` has no multi-touch: the instrumentation APK injects two-pointer `MotionEvent`s through `UiAutomation.injectInputEvent` |
| Drag and drop | XCUITest `press(forDuration:thenDragTo:)` | instrumentation, as pinch |

**Test-only artefacts.** The XCUITest target and the Android instrumentation APK live in vex-ui's e2e tooling (`tools/e2e/`), are built only by the e2e runner, and are never part of the app template or linked into a user's app. AndroidX test libraries (the instrumentation runner, UiAutomator) are allowed inside the instrumentation APK only; the framework and apps stay free of AndroidX.

Each asserts on the accessibility tree (`idb ui describe-all`, `uiautomator dump`) for the resulting labels and values, plus a screenshot, as PLAN rule 8 requires.

## Migration of existing views

- `.onTap(action)`: unchanged; it gains `count`. Its record stays the `tap` event while it's a view's only gesture.
- `onLongPress` on buttons (U-547) becomes the general modifier; the existing `longPress` event kind and its phases are kept for controls.
- `events.m`'s per-name recogniser lookup becomes the gesture list builder; the link tap's `requireGestureRecognizerToFail:` becomes an instance of rule 3.
- `Events.kt`'s click and touch listeners stay for controls and plain taps; the arena replaces the shared `OnTouchListener` for views with a `gestures` property.
- List swipe actions (U-523) on Android are built on the arena's drag member; on iOS they stay `UIContextualAction`.
- The event model's "Gesture arbitration" section is replaced by a link here, and its parity rows for U-902, U-903, U-911 to U-913 point to this table. "Custom gesture recognisers and arbitration: infeasible" changes to the narrower row below.
- DevTools' pick on device (U-1029) reads tap locations from the `gesture` and `tap` events.

## Parity

Every gesture capability the leading cross-platform framework offers, by what an app can do. Android is API 29 and later with no AndroidX; iOS is 18 and later. Need: Must for 1.0, Should, Later.

| Capability | Need | Vex UI | iOS | Android | Slice |
|---|---|---|---|---|---|
| Tap | Must | have; `count` added | tap recogniser | click / arena | G1 |
| Tap down, up, cancel with location | Must | `onPressChange`, `TapGesture` location | press recogniser | arena press member | G1 |
| Double tap, with single tap waiting | Should | `onTap(count: 2)` | `numberOfTapsRequired`, require-to-fail | `OnDoubleTapListener` | G1 |
| Long press: start, move, up, end, cancel, with positions | Must | `onLongPress`, `LongPressGesture` | long-press recogniser | `GestureDetector` | G1 |
| Secondary and tertiary taps (mouse buttons) | Later | secondary click opens `contextMenu` (have); others missing | `UITapGestureRecognizer.buttonMaskRequired` | `MotionEvent.getButtonState` | after 1.0 |
| Force press | infeasible | | no current iPhone has a pressure screen | no API | |
| Pan / drag with delta, position, velocity | Must | `DragGesture` | pan | arena + `VelocityTracker` | G2 |
| Horizontal and vertical drags | Must | `axis` | `gestureRecognizerShouldBegin:` | slop and axis check | G2 |
| Drag start at down or at slop (`dragStartBehavior`) | Later | `minimumDistance: 0` gives start at down | pan subclass | arena | G2 |
| Scale with focal point, pointer count, velocity | Should | `MagnifyGesture` | pinch | `ScaleGestureDetector` | G3 |
| Rotation | Later (cheap, built) | `RotateGesture` | rotation | pointer angle | G3 |
| Swipe / fling with velocity, four or eight directions, with thresholds | Must | `SwipeGesture`, `DragValue.velocity` | pan subclass | drag member, fling threshold | G2 |
| Hover, enter, exit | Should | `onHover`, `HoverGesture` | `UIHoverGestureRecognizer` | `onHoverEvent` | G4 |
| Raw pointer events: down, move, up, cancel, signal | Should | `onTouch` (U-911); scroll-wheel signals are a scroll view's | touches | `dispatchTouchEvent` | after M3b |
| Gesture arena: simultaneous, exclusive, requires-failure, priority | Should | composition and `priority` | delegate | host arena | G3 |
| Custom recognisers written in app code | infeasible | | recognition is native by design; `onTouch` covers custom tracking without arbitration | | |
| Supported devices filter (touch, stylus, mouse, trackpad) | Later | `Touch.kind` in `onTouch` | `allowedTouchTypes` | `getToolType` | after 1.0 |
| Hit test behaviour: opaque | Should | `.contentShape(.rectangle)` | `pointInside:` | arena hit test | G1 |
| Hit test behaviour: defer to child | Should | the default for views with no native container | | | have |
| Hit test behaviour: translucent (siblings beneath also get it) | infeasible | | native hit testing delivers a touch to one view chain | same | |
| Ignore pointer | Should | `.allowsHitTesting(false)` (U-912) | `userInteractionEnabled` | dispatch returns false | G1 |
| Absorb pointer | Should | `.disabled()` (have) | | | have |
| Press feedback (highlight, ripple) on any tappable view | Must | U-910 on the press member | highlight | pressed dim | G1 |
| Dismissible: direction, background, secondary background, confirm, on dismissed, thresholds, movement and resize durations | Must | `.dismissible` (`background` per edge, `confirm`, `threshold`; durations are F1 springs) | host gesture layer, Core Animation | arena, animators | G4 |
| Swipe actions on rows | Must | `.swipeActions` (U-523) | `UIContextualAction` | arena | M3 (Dec 18) |
| Reorder in lists | Must | `onMove` (U-523) | reordering handlers | host reorder | M3 |
| Draggable, long-press draggable, drag target: data, feedback, child when dragging, axis, on accept, on leave, on move | Later (Need list); built in G4 | `.onDrag`, `.onDrop`, `isTargeted` | drag and drop interactions | `startDragAndDrop` | G4 |
| Drag between apps | Later | `DragItem` text, url, image | iOS 15+ | `DRAG_FLAG_GLOBAL` | G4 |
| Drag feedback as an arbitrary view | Later | a lifted copy of the source; custom preview views after 1.0 | `UITargetedDragPreview` | `DragShadowBuilder` | after 1.0 |
| Interactive pan and zoom of content | Should | `ScrollView.zoom` (U-563); pinch with pan composed for relayouting content | scroll view zoom | host scroll view | G3 |
| Scroll offset and fractional page as continuous animation inputs | Must | `offsetDriver`, `pageDriver`, `page` (PS.2) | `scrollViewDidScroll:` | `OnScrollChangeListener` | G2 |
| Gesture-driven springs and flings | Must | velocity to F1; `.dragOffset`; `DragGesture.drives` | Core Animation | animators | G2 |
| Scroll and gesture coordination, nested scrolling | Must | rules 4 and 5 | delegate | arena + intercept | G2 |
| Swipe back conflicts | Must | rule 6 | pop recogniser | system insets, exclusion rects | G2 |
| Haptics on gestures | Should | U-802 | | | M3s |
| Semantic label and exclusion for gestures | Should | [semantics](semantics.md): gestures as accessibility actions | | | M3d |

## Build slices for M3b (Dec 15 to Jan 9)

| Slice | Dates | Contents | Done when |
|---|---|---|---|
| G0 (inside M3) | by Dec 18 | the Android drag member and swipe layer that U-523's list swipe actions need | list swipe actions R-iOS and R-Android |
| G1 | Dec 15 to 19 | ABI additions; `gestures`, `hitOutline`, `hitTesting`; tap counts, press, long press; `.contentShape`, `.allowsHitTesting`; press feedback (U-910); headless arena and tester; contract suite skeleton | headless and contract tests pass on three backends; e2e tap, double tap, long press R-iOS |
| G2 | Dec 20 to 27 | drag with axis and distance, velocity, `predictedEnd`; `.dragOffset` with F1's spring; `DragGesture.drives` into F1 controllers; drivers (offset, page); rules 4 to 6; four- and eight-way swipe; P14 | e2e drag in a scroll view, swipe back beside a carousel R-iOS; P14 gates |
| G3 | Dec 28 to Jan 2 | magnify, rotate, composition and priority; `ScrollView.zoom` | e2e pinch zoom R-iOS via XCUITest |
| G4 | Jan 3 to 7 | `.dismissible`, `.swipeActions` off-list, drag and drop in-app and between apps, hover | e2e dismiss and drag and drop R-iOS |
| G5 | Jan 7 to 9 | Android pass on the phone for G1 to G4; accessibility actions for gestures (F3) | every row above R-Android or listed as owed in ANDROID-PENDING |

## Decisions

| Decision | Why | Alternative not chosen |
|---|---|---|
| Recognition in native code, declared by a property | no Vex per touch; native slop, timing and cancellation for free; matches the performance contract (section 6) | recognising in Vex from raw touches: every move crosses the C boundary and the gestures feel unlike the platform's |
| An arena in the Android host | Android views have no recogniser framework; `GestureDetector` alone can't arbitrate between nested views | AndroidX's nested scrolling helpers: the dependency policy forbids them, and they cover scrolling only |
| One `gesture` event kind with an index | the router finds the handler as for menus; adding a gesture kind isn't an ABI change on the event side | an event kind per gesture: four kinds, more cases in every backend |
| Phases as separate callbacks | a handler can't miss `cancelled` | one callback with a phase enum |
| `.onTap(count:)` and `.onLongPress` as modifiers, `.gesture` for the rest | the common forms read as today; continuous gestures need values to compose | gesture values only: `.gesture(TapGesture { ... })` for every tap |
| `DragItem` enum | generic modifiers need V-196; system drags carry text, URLs and images anyway | a generic `onDrop<T>` |
| Both `.onTap(count:)` and `TapGesture` (approved 2026-12-10) | the modifier is the common case; the value is needed for composition | one spelling only |
| `.dragOffset` always moves the view; `DragGesture.drives(controller:distance:)` drives an animation; both with no Vex per frame (approved 2026-12-10) | one way to move a view with the finger and one way to drive a timeline, shared by F1 and F2 | a drag binding in F1 beside F2's; a drag source handle on `.dragOffset` |
| Android exclusion automatic for drawers, sliders and edge dismissibles, opt-in elsewhere, 200 dp cap warned in debug (approved) | back stays the default; the controls that always need the edge get it | opt-in everywhere; automatic for every drag |
| Multi-touch and drag-and-drop e2e through test-only XCUITest and instrumentation targets (approved) | idb and `input` have no multi-touch | pinch and rotate left at H |

## Open questions

1. **Bound forms for scale and rotation**: is `.dragOffset` enough for 1.0, or should magnify and rotate get the same zero-Vex bound forms later?
2. **Driver names with F1.** The source side (`offsetDriver`, `pageDriver`, `DragGesture.drives`) is here and the consumer side (`.animated(by:from:to:tracks:)`) is F1's, merged.

## Language features used

- Sealed interfaces and exhaustive `match` for `Gesture`; value structs for gesture values; optional function fields; `async fn` actions; builder blocks for swipe actions.

## Language features missing

- **V-196**: generic methods in interface extensions, for a typed `onDrop<T: Hashable>`; until then `DragItem.app(kind:key:)`.
- **Default closure values for optional function fields** (`confirm: (async fn(HorizontalEdge) -> bool)? = nil`) are assumed to compile at `VEX_COMMIT`; if they don't, `dismissible` takes `confirm` as a separate modifier.
