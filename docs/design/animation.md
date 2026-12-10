# Animation

Status: proposed (2026-12-10), for approval. F1 (PF1); U-901, U-904 to U-909; meets section 6 of the [performance design](performance.md).

How views move: implicit animations of state changes, timing curves, springs and keyframes, transitions for views that come and go, a content switcher, shared elements within a screen and across a push, explicit controllers, physics tied to gestures, and Reduce Motion. The performance design already fixes the rule this doc builds on: an animation is a value sent once and run by the platform. This doc turns that rule into an API, a patch format, a native mapping on each platform, tests and build slices.

## 1. Principles

1. **The platform runs every declarative animation.** A state change made inside an animation sends its target values as usual, plus one animation descriptor. iOS hands it to Core Animation, which runs in the render server, a separate process; Android hands it to a Kotlin animator on the UI thread (`ViewPropertyAnimator`, `ObjectAnimator`, `ValueAnimator`) whose frames RenderThread draws from cached display lists. Neither calls into Vex until the animation ends.
2. **Zero Vex work per animation frame,** unless the app reads a per-frame value in `body` (an explicit controller's current value, a clock, a drag's translation). Readers are opt-in, coalesced to one flush per vsync, and marked in DevTools ([performance](performance.md), section 6).
3. **The model is always the target.** State holds the final value the moment it is written; the screen catches up. An interruption starts from what is on screen with its current velocity, and the last target sent always wins, so the model and the screen can't disagree.
4. **Every curve runs natively.** Cubic curves and springs map to the platforms' own timing; any other curve (bounce, elastic, steps, decay, an app's own function) is sampled once by the core into a table that the platform interpolates. No curve forces per-frame Vex work.
5. **Reduce Motion is the framework's job.** Movement turns into fades or jumps by a fixed policy, and Android's animator duration scale applies, without code in the app.
6. **Lifetimes follow the element.** Controllers are fields of a view, created on its first `body` and stopped and released when its element unmounts (F5). Nothing is disposed by hand.

## 2. What exists today

| Piece | Where | How it animates |
|---|---|---|
| Push, pop, swipe-back, predictive back | `navStack` ([navigation](navigation.md)) | the platforms' own transitions; `skipAnimation` command turns one off |
| Image load fade | `Image.loadTransition(.fade)` ([images](images.md)) | the backend's own fade |
| Status bar change | `.statusBar(animation:)` | `BarAnimation` none, fade, slide |
| One-time code field | `OneTimeCodeField` ([input](input.md), U-569) | the native view animates itself: cursor, entry, colours, shake; reads Reduce Motion natively |
| Switch, slider, progress, scroll to | native controls | the platform's own; `scrollTo(animated:)` has no curve |
| List row insert, remove, move | `listUpdate` ([scrolling and lists](scrolling-and-lists.md)) | the platform's batch update animations |
| Transforms | `scaleEffect`, `rotationEffect`, `rotation3DEffect`, `opacity`, `offset` | instant |

The patch buffer applies every record at once, without animation (render pipeline, step 9). There is no frame clock that reaches Vex; `VXUI_ENV_REDUCE_MOTION` arrives in the environment but no view reads it. Section 11 moves each item above onto the engine.

## 3. API

All signatures are proposals for approval. Durations are `ms: int` (whole milliseconds), the unit motion specs are written in; springs take seconds for `response`, as their physics does.

### 3.1 Animation and Curve

```swift
/// How a change moves from its old value to its new one: a timing curve
/// over a duration, or a spring, with an optional delay, speed and repeat.
pub struct Animation: Equatable {
    /// Returns an animation along [curve] taking [ms] milliseconds.
    pub static fn timing(curve: Curve, ms: int = 250) -> Animation
    /// Returns an animation at constant speed taking [ms] milliseconds.
    pub static fn linear(ms: int = 250) -> Animation
    /// Returns an animation that starts slowly, taking [ms] milliseconds.
    pub static fn easeIn(ms: int = 250) -> Animation
    /// Returns an animation that ends slowly, taking [ms] milliseconds.
    pub static fn easeOut(ms: int = 250) -> Animation
    /// Returns an animation that starts and ends slowly, taking [ms] milliseconds.
    pub static fn easeInOut(ms: int = 250) -> Animation

    /// Returns a spring that settles in about [response] seconds; [damping]
    /// is the fraction of critical damping (1 doesn't overshoot) and
    /// [velocity] the starting speed in units of the change per second.
    pub static fn spring(response: float = 0.5, damping: float = 0.825, velocity: float = 0) -> Animation
    /// Returns a spring of [mass], [stiffness] and [damping] coefficients.
    pub static fn physicalSpring(mass: float = 1, stiffness: float = 170, damping: float = 26, velocity: float = 0) -> Animation
    /// A spring with no bounce that settles in 0.5 s.
    pub static let smooth: Animation
    /// A spring with a little bounce that settles in 0.3 s.
    pub static let snappy: Animation
    /// A spring with a visible bounce that settles in 0.5 s.
    pub static let bouncy: Animation

    /// Returns a slowing glide from [velocity], units per second, losing
    /// speed by [deceleration] (the fraction kept each millisecond); its
    /// end is where the glide stops, which [projectedEnd] computes.
    pub static fn decay(velocity: float, deceleration: float = 0.998) -> Animation
    /// Returns where a glide of [decay] that starts at [from] comes to rest.
    pub static fn projectedEnd(from: float, velocity: float, deceleration: float = 0.998) -> float

    /// Returns this animation starting [ms] milliseconds late.
    pub fn delay(ms: int) -> Animation
    /// Returns this animation running [factor] times faster.
    pub fn speed(factor: float) -> Animation
    /// Returns this animation played [count] times, or forever when nil,
    /// back and forth when [autoreverses] is true.
    pub fn repeating(count: int? = nil, autoreverses: bool = true) -> Animation
    /// Returns this animation with [policy] under Reduce Motion.
    pub fn reduceMotion(policy: ReduceMotion) -> Animation
}

/// How progress maps to the fraction of the change over a timed animation.
pub struct Curve: Equatable {
    pub static let linear: Curve
    pub static let ease: Curve
    pub static let easeIn: Curve
    pub static let easeOut: Curve
    pub static let easeInOut: Curve
    /// The platform's standard curve for elements that move on screen.
    pub static let standard: Curve
    /// Starts fast and ends slowly, for elements entering.
    pub static let decelerate: Curve
    /// Starts slowly and ends fast, for elements leaving.
    pub static let accelerate: Curve
    /// The sine, quadratic, cubic, quartic, quintic, exponential, circular
    /// and back families, each with in, out and in-out forms, as cubic curves.
    pub static let easeInSine: Curve  // ... and the other 23 of the families
    /// Bounces at the end, at the start, or both; sampled.
    pub static let bounceOut: Curve  // bounceIn, bounceInOut
    /// Overshoots like a spring on a fixed duration; sampled.
    pub static fn elasticOut(period: float = 0.4) -> Curve  // elasticIn, elasticInOut

    /// Returns the cubic curve through (0, 0), ([x1], [y1]), ([x2], [y2]) and (1, 1).
    pub static fn cubic(x1: float, y1: float, x2: float, y2: float) -> Curve
    /// Returns a curve that jumps in [count] equal steps.
    pub static fn steps(count: int) -> Curve
    /// Returns 0 until [threshold], then 1.
    pub static fn threshold(at: float) -> Curve
    /// Returns a curve of [map], sampled at 64 points when sent.
    pub static fn custom(map: fn(float) -> float) -> Curve

    /// Returns this curve squeezed into [begin] to [end] of the duration,
    /// holding 0 before and 1 after.
    pub fn interval(begin: float, end: float) -> Curve
    /// Returns this curve played backwards in time.
    pub fn flipped() -> Curve
    /// Returns this curve repeated [count] times over the duration.
    pub fn sawtooth(count: int) -> Curve
}

/// What an animation does while the user asks for less motion.
pub enum ReduceMotion {
    /// Fades instead of moving, scaling or turning; other changes jump. The default.
    automatic
    /// Runs as written: for motion the user started, such as a drag settling.
    keep
    /// Jumps to the end.
    instant
}
```

### 3.2 Implicit animation

```swift
/// Runs [changes] so that every view their writes change animates with
/// [animation], and runs [onEnd] when the last of those animations ends.
pub fn withAnimation(animation: Animation = .smooth, onEnd: fn() = {}, changes: fn())
/// Runs [changes] so that nothing they change animates, not even views
/// with their own `.animation`.
pub fn withoutAnimation(changes: fn())

pub extension View {
    /// Returns this view animating every change of its own properties and
    /// frame with [animation] whenever [value] changes, whoever changes it.
    fn animation<T: Equatable>(animation: Animation?, value: T) -> View
}
```

- **The transaction.** `withAnimation` sets the current transaction for the writes in `changes`. Each scope those writes mark dirty records the transaction; when the frame's flush runs that scope's `body`, every `set` record its diff produces, and every `frame` record that layout produces for nodes inside it, carries the transaction's animation. Frames that move because of an animated scope elsewhere (siblings pushed down by a row that grew) take the same animation, so a layout change moves as one. A flush can hold several transactions; each record carries its own.
- **`.animation(_:value:)`** is local: the view and its subtree animate with it when `value` differs from the last frame's, overriding the transaction inside. `nil` turns animation off for the subtree.
- **Only synchronous writes.** Writes after an `await` inside `changes` are outside it, as for any batch.
- **Completion.** `onEnd` runs once, after the last animation of the transaction has finished or been taken over by another, in its own event. A transaction that changes nothing on screen, or runs under `instant`, ends in the next frame.

### 3.3 Keyframes

```swift
pub extension View {
    /// Returns this view playing [tracks] over [ms] milliseconds each time
    /// [trigger] changes, from its laid-out state and back to it.
    fn keyframes<T: Equatable>(trigger: T, ms: int, tracks: [Track]) -> View
    /// Returns this view playing [tracks] over [ms] milliseconds from its
    /// first frame on screen, as often as [repeat] says.
    fn keyframeLoop(ms: int, tracks: [Track], repeat: Repeat = .forever(autoreverses: false)) -> View
}

/// The values one animatable property takes over time, relative to its laid-out value.
pub enum Track {
    opacity(keys: [Key])
    scale(keys: [Key])
    rotation(keys: [Key])
    offsetX(keys: [Key])
    offsetY(keys: [Key])
    trim(keys: [Key])
    foreground(keys: [ColorKey])
    background(keys: [ColorKey])
}

/// A value reached at [at], a fraction of the duration, along [curve] from the previous key.
pub struct Key {
    value: float
    at: float
    curve: Curve = .linear

    /// Returns keys for [values] spaced evenly over the duration, each reached along [curve].
    pub static fn evenly(values: [float], curve: Curve = .linear) -> [Key]
}

/// A colour reached at [at], a fraction of the duration, along [curve].
pub struct ColorKey { color: Color; at: float; curve: Curve = .linear }

/// How many times a timeline plays.
pub enum Repeat {
    once
    count(times: int, autoreverses: bool)
    forever(autoreverses: bool)
}
```

The shake of a field on a wrong entry is `.keyframes(trigger: attempts.value, ms: 400, tracks: [.offsetX(Key.evenly([0, -10, 10, -6, 6, -2, 0]))])`; three bouncing dots are three views with `.keyframeLoop(ms: 1400, tracks: [.scale(...)])`, each with its keys shifted by a third.

### 3.4 Effect chains and stagger

Short entrance and attention effects, written as a list and run natively as one keyframe set per view:

```swift
pub extension View {
    /// Returns this view playing [effects] once, [delay] milliseconds
    /// after it first appears; each effect starts at its own delay, or
    /// after the one before it ends when [sequence] is true.
    fn entrance(effects: [Effect], delay: int = 0, sequence: bool = false) -> View
    /// Returns this view playing [effects] each time [trigger] changes.
    fn effects<T: Equatable>(trigger: T, effects: [Effect], delay: int = 0, sequence: bool = false) -> View
}

/// One effect of a chain, from a starting look to the laid-out one.
pub enum Effect {
    fade(from: float = 0, ms: int = 300, delay: int = 0, curve: Curve = .easeOut)
    scale(from: float = 0.8, ms: int = 300, delay: int = 0, curve: Curve = .easeOut)
    slide(x: float = 0, y: float = 20, ms: int = 300, delay: int = 0, curve: Curve = .easeOut)
    rotate(from: float, ms: int = 300, delay: int = 0, curve: Curve = .easeOut)
    shake(distance: float = 8, count: int = 3, ms: int = 400, delay: int = 0)
    tint(color: Color, ms: int = 300, delay: int = 0, curve: Curve = .easeOut)
}
```

- The core turns a chain into tracks on one timeline (each effect an `interval` of the whole), so a chain of five effects is one descriptor and one native animation group per view. Stagger is a delay per view: `.entrance(effects: …, delay: i * 60)` in a `ForEach`.
- The view is drawn at the chain's starting look in its first frame, so nothing flashes at its final look before the delay ends. Under Reduce Motion a chain keeps only its fades.

### 3.5 Transitions and the content switcher

```swift
/// How a view enters when it is inserted and leaves when it is removed.
pub struct Transition: Equatable {
    /// Fades in from transparent and out to it.
    pub static let opacity: Transition
    /// Grows from [scale] around [anchor], and shrinks back to it.
    pub static fn scale(scale: float = 0, anchor: UnitPoint = .center) -> Transition
    /// Moves in from beyond [edge] of its parent, and back out.
    pub static fn move(edge: Edge) -> Transition
    /// Slides in by [x] and [y] points, and back out.
    pub static fn offset(x: float = 0, y: float = 0) -> Transition
    /// Moves in from [edge] and leaves toward the opposite edge.
    pub static fn push(from: Edge) -> Transition
    /// Opens from nothing along [axis], clipping its content, as its
    /// neighbours make room.
    pub static fn reveal(axis: Axis = .vertical) -> Transition
    /// Doesn't change; the view appears and goes at once.
    pub static let identity: Transition

    /// Returns this transition and [other] at once.
    pub fn combined(other: Transition) -> Transition
    /// Returns a transition that enters as [insert] and leaves as [remove].
    pub static fn asymmetric(insert: Transition, remove: Transition) -> Transition
    /// Returns this transition with its own [animation], used even outside
    /// an animated change.
    pub fn animation(animation: Animation) -> Transition
}

pub extension View {
    /// Returns this view entering and leaving with [transition] when an
    /// animated change inserts or removes it.
    fn transition(transition: Transition) -> View
}

/// Shows the view [content] builds for [value], replacing it with
/// [transition] when [value] changes, the old and new views overlapping.
pub struct Switcher<T: Equatable>: View {
    pub init(value: T, animation: Animation = .easeInOut(ms: 250),
             transition: Transition = .opacity, alignment: Alignment = .center,
             content: fn(T) -> View)
}
```

- A removed view with a transition leaves the element tree in the frame it is removed; the backend keeps its native view, now with no id, on screen until the transition ends, then drops it (as navigation does for the outgoing screen). Its neighbours are laid out without it at once and move to their new places with the same animation.
- `Switcher` is a composed view: a keyed child per value under an overlay stack, inside its own transaction, so the old child is removed with the transition's `remove` and the new one inserted with `insert`. The switcher's size animates between the two children's sizes.
- List rows (`ForEach` inside `List`) use the platform's row animations, which take the transaction: none under `withoutAnimation`, the platform's under any animation. Custom row transitions are a later option (Parity, AnimatedList rows).

### 3.6 Matched geometry and shared elements

```swift
pub extension View {
    /// Returns this view sharing its frame and look with the view of the
    /// same [id] that it replaces in an animated change, or with the one
    /// on the screen below or above it in a push or pop.
    fn matchedGeometry(id: AnyHashable) -> View
}

pub extension View {
    /// Returns this screen pushed and popped with [transition].
    fn screenTransition(transition: ScreenTransition) -> View
}

/// How a screen enters and leaves its stack.
pub enum ScreenTransition {
    /// The platform's push and pop. The default.
    automatic
    /// Fades over the screen below, taking [ms] milliseconds.
    fade(ms: int)
    /// Grows from the view marked `.matchedGeometry(id:)` with [id] on the
    /// screen below, and shrinks back into it, following the back gesture.
    zoom(from: AnyHashable)
    /// The platform's push and pop, with the matched views flying between
    /// the two screens.
    sharedElements
}
```

- **Within a screen.** When one animated change removes a view marked with an id and inserts another with the same id, the core sends a `match` command pairing them: the backend animates the new view from the old one's window frame, corner radius and opacity to its own, cross-fading their content, and removes the old one.
- **Across a push.** When the frame that pushes a screen finds ids marked both on the covered screen and the new one, it sends the pairs with the stack change; on pop, the reverse. The flight runs on the backend's copies (a snapshot of the source, the real destination), under the platform's own interactive back gesture, so dragging back scrubs it.

### 3.7 Explicit controllers

```swift
/// A timeline from 0 to 1 that views follow, played, reversed, repeated
/// and scrubbed by the app and run by the platform.
pub struct AnimationController: AnyState {
    /// Creates a timeline of [ms] milliseconds along [curve], playing from
    /// its view's first frame when [autoplay] is true.
    pub init(ms: int, curve: Curve = .linear, autoplay: bool = false)

    /// Plays toward 1, from [from] when given.
    pub fn play(from: float? = nil)
    /// Plays toward 0, from [from] when given.
    pub fn reverse(from: float? = nil)
    /// Plays the other way.
    pub fn toggle()
    /// Plays [count] times, or until stopped when nil, back and forth when
    /// [autoreverses], between [min] and [max].
    pub fn repeat(count: int? = nil, autoreverses: bool = false, min: float = 0, max: float = 1)
    /// Moves to [fraction] at once and holds there.
    pub fn seek(fraction: float)
    /// Animates to [fraction] with [animation].
    pub fn animateTo(fraction: float, animation: Animation)
    /// Continues from where it is with [velocity], fractions per second,
    /// along [spring], to 1 for a positive velocity or 0 for a negative one.
    pub fn fling(velocity: float = 1, spring: Animation = .smooth)
    /// Stops where it is.
    pub fn stop()
    /// Moves the timeline with [drag] while it is held: [distance] points
    /// along [axis] is the whole timeline, from where it is when the drag
    /// starts. The platform moves it; the drag's end event comes as usual.
    pub fn follow(drag: DragGesture, axis: Axis, distance: float)
    /// Runs [action] each time the status changes.
    pub fn onStatus(action: fn(AnimationStatus))

    /// Where the timeline is: stopped at 0, playing forward, playing in
    /// reverse, or stopped at 1. Changes a few times per run, so reading
    /// it in `body` costs nothing per frame.
    pub get status -> AnimationStatus
    /// The fraction now on screen. Reading it in `body` runs that body on
    /// every frame while the timeline plays.
    pub get value -> float
}

pub enum AnimationStatus { dismissed, forward, reverse, completed }

pub extension View {
    /// Returns this view following [driver] with [tracks], each relative
    /// to its laid-out value.
    fn animated(by driver: Driver, tracks: [Track]) -> View
}

/// What moves a view's tracks from 0 to 1, run by the platform.
pub enum Driver {
    /// The timeline of [controller].
    controller(controller: AnimationController)
    /// The offset of [position] on its axis, from [from] to [to] points.
    scroll(position: ScrollPosition, from: float, to: float)
    /// How far the pager of [position] is from page [index], from -1 (one
    /// page before) through 0 (on it) to 1 (one page after); tracks span -1 to 1.
    page(position: ScrollPosition, index: int)
}
```

- **Lifetime (F5).** A controller is a field of a view, like `State`: created with the element, carried across rebuilds, and stopped and freed when the element unmounts. A controller on a covered screen or in a hidden tab keeps its timeline; the platform pauses nothing that isn't drawn anyway.
- **Scroll and page drivers.** The backend maps the offset to each bound view's tracks inside its own scroll callback (`scrollViewDidScroll:` on iOS, `onScrollChanged` on Android), setting layer or view properties with no Vex call: a parallax header, an illustration that fades as the text covers it, carousel items that shrink as they leave the centre. Reading `ScrollPosition.offset` in `body` stays available and is a per-frame reader.
- **Bound, not read.** `.animated(by:tracks:)` sends the tracks once; the platform runs them from the controller's timeline. `value` is for the rare view that must compute from the fraction in Vex (a number counting up as text), and makes that view a per-frame reader.

### 3.8 Physics and gestures (with F2)

- **Release velocity.** Every F2 continuous gesture's end carries a velocity in points per second. `Animation.spring(velocity:)` takes it as a fraction of the remaining distance per second; `GestureEnd.velocity(toward:from:)` (F2) converts, so a settle starts at the finger's speed.
- **Native following.** A drag can move a view with no Vex work per frame:

```swift
pub extension View {
    /// Returns this view moved by [drag]'s translation on [axis] while it
    /// is held, kept within [bounds] and stretched with resistance past
    /// them when [rubberBand] is true.
    fn follows(drag: DragGesture, axis: Axis, bounds: ClosedRange<float>? = nil, rubberBand: bool = true) -> View
}
```

  The backend adds the translation to the view's transform from its own touch handling; on release it sends the gesture's end event and keeps the view where the finger left it, from which the next animated write starts. F2 owns `DragGesture` and arbitration; this doc owns the property binding.
- **Fling and friction.** `Animation.decay` and `projectedEnd` let a write aim at the resting place of a glide (snap a card to the nearest slot after a flick). The decay runs natively as a sampled curve.
- **Controllers.** `follow(drag:axis:distance:)` hands a controller to a drag, and `fling(velocity:spring:)` or `animateTo` continues it from the release, so a drag that zooms a scene and springs back runs natively from touch to rest.

### 3.9 Driving many views from one gesture

A drag that moves a controller moves every view bound to it: layered pieces of an illustration that scale and shift by different amounts as the user drags up, each through its own tracks. The cost is the controller's: one timeline, its tracks per view, no Vex per frame.

### 3.10 Per-frame readers and the frame clock

Some work must run in Vex on every frame: a view that computes from a controller's fraction, a canvas that draws 1,200 particles (the paint layer, PF6), a simulation stepped per frame. The frame clock serves all of them.

```swift
/// A source of display frames for work that runs in Vex on every frame
/// while it is started, its view is on screen and the app is active.
pub struct FrameClock: AnyState {
    /// Creates a clock asking for [rate] frames per second, the display's
    /// own rate when nil, starting with its view when [autostart] is true.
    pub init(rate: FrameRate = .display, autostart: bool = true)
    /// Starts delivering frames.
    pub fn start()
    /// Stops delivering frames; the time stops with them.
    pub fn stop()
    /// Runs [action] once per frame, before the frame's flush, with the
    /// frame's timing, in place of any action set before, so a body can
    /// set it on every run. Writes it makes are part of that frame.
    pub fn onFrame(action: fn(FrameTime))
    /// The time of the frame being drawn, for views that read it in
    /// `body`, which then run on every frame.
    pub get time -> FrameTime
}

/// The timing of one display frame.
pub struct FrameTime {
    /// Seconds since the clock started, not counting time stopped or paused.
    elapsed: float
    /// Seconds since the previous frame, at most 0.1 after a pause.
    delta: float
    /// When the frame will be shown, in seconds on the platform's clock.
    presentAt: float
    /// The number of frames delivered since the clock started.
    count: int
}

/// How often a clock asks for frames.
pub enum FrameRate {
    /// The display's current rate, up to 120.
    display
    /// About [fps] frames per second, rounded to a rate the display can show.
    fixed(fps: int)
}

/// Returns the seconds since the first frame a view read it, for views
/// that draw from the time; the reading body runs on every frame.
pub fn clockSeconds() -> float
```

- **One clock source.** All started clocks share one `CADisplayLink` on iOS (its `preferredFrameRateRange` the highest any clock asks for) and one `Choreographer` frame callback on Android (`Surface.setFrameRate` from API 30). The host sends one `frameTick` per vsync with the target present time; the core runs every `onFrame` action, then the flush of every scope they and the readers dirtied, in one buffer. With no started clock and no reader, there is no display link and no callback.
- **Paused when not seen.** A clock on a covered screen, in an unselected tab, under a full-screen cover, or in a backgrounded app gets no frames and its `elapsed` doesn't advance; it resumes with a `delta` capped at 0.1 s.
- **The paint layer** (PF6) takes a `FrameTime` in its draw callback and is redrawn on each frame of the clock that drives it; how its draw commands reach the platform is PF6's design. F1 guarantees the timing: the callback runs at the start of the frame, before the flush and the platform's traversal, with the present time to compute positions for.
- **Budget.** Clock work is Vex work inside the frame budget (section 8): at 120 Hz, `onFrame` actions and the flush they cause should take ≤ 3 ms together. DevTools shows each clock's time per frame.
- **Controllers aren't clocks.** A controller's timeline runs natively; only reading its `value` in `body` joins the frame clock.

### 3.11 Reduce Motion

```swift
/// Whether the user asked for less motion, from the platform's setting.
pub get reduceMotion -> bool  // on Environment
```

Under Reduce Motion the core rewrites every descriptor by its policy before sending it: with `automatic`, opacity and colour still animate; position, size, scale, rotation and offset jump; transitions that move become `.opacity` with 150 ms; matched geometry and zoom screens cross-fade; repeating animations stop at their first frame; springs become a 150 ms ease-out on opacity only. `keep` sends the descriptor unchanged; `instant` sends none. Android's animator duration scale multiplies every duration natively (0 makes animations jump and completions run next frame), as the platform does for its own animators. The policy also covers the existing self-animating views, which already follow it (section 11).

### 3.12 Vector animation files

**Out of the core; a first-party package after 1.0.** The open players are third-party code (an iOS framework of about 2 MB, and an Android library that depends on AndroidX, which the Android layer excludes), so the package would carry its own player or a slimmer one over `CAShapeLayer` and `Canvas` paths, as a `PlatformView` with play, pause, progress and loop bound to an `AnimationController`. The core covers the common need without it: SF Symbols' effects and animated vector drawables through `Icon` (Parity), and animated images through `Image`.

## 4. Call sites

**A sheet that springs into place.** A bottom card shown by a tap, dragged down to dismiss:

```swift
struct FilterCard: View {
    shown: Binding<bool>
    drag = DragGesture(axis: .vertical)

    fn body() -> View => FilterForm()
        .frame(height: 360)
        .follows(drag: drag, axis: .vertical, bounds: 0..360)
        .offset(y: if shown.value { 0 } else { 400 })
        .animation(.spring(response: 0.4, damping: 0.85), value: shown.value)
        .onDragEnd(drag) { end in
            withAnimation(.spring(response: 0.4, damping: 0.85, velocity: end.velocity(toward: 400, from: end.translation.y))) {
                shown.value = end.projectedTranslation.y < 180
            }
        }
}
```

The finger moves the card natively; the release writes `shown`, and the spring starts at the finger's speed from where the card was left. No Vex work runs during the drag or the settle.

**A swipe row that settles.**

```swift
struct MessageRow: View {
    message: Message
    open = State(false)
    drag = DragGesture(axis: .horizontal)

    fn body() -> View => Stack(alignment: .trailing) {
        RowActions(message: message)
        MessageContent(message: message)
            .follows(drag: drag, axis: .horizontal, bounds: -120..0)
            .offset(x: if open.value { -120 } else { 0 })
            .onDragEnd(drag) { end in
                let rest = Animation.projectedEnd(from: end.translation.x, velocity: end.velocity.x)
                withAnimation(.snappy) { open.value = rest < -60 }
            }
    }
}
```

List rows get the built-in `swipeActions` of U-523; this is the custom form, and it runs in a recycled cell with the same zero per-frame cost.

**A content switcher.** A button whose label turns into a spinner, and an error line that comes and goes:

```swift
Button.content(action: save) {
    Switcher(value: saving.value, transition: .opacity.combined(.scale(scale: 0.8))) { busy in
        if busy { Progress() } else { Text("Save") }
    }
}
if let e = error.value {
    Text(e).foregroundColor(.error).transition(.reveal().combined(.opacity))
}
```

The error line appears inside `withAnimation(.easeOut(ms: 200)) { error.value = message }`; its neighbours make room with the same animation.

**A shared element push.**

```swift
// Grid on the first screen
ForEach(photos, id: fn(p) => p.id) { p in
    Image.url(p.thumb).resizable().frame(width: 110, height: 110)
        .clipShape(.roundedRectangle(radius: 8))
        .matchedGeometry(id: p.id)
        .onTap { router.path.value = [...router.path.value, .photo(p.id)] }
}

// The pushed screen
PhotoScreen(photo: p) // body: Image.url(p.full).matchedGeometry(id: p.id)
    .screenTransition(.zoom(from: p.id))
```

The push frame sends the stack change with the pair; the thumbnail grows into the full image and shrinks back on pop or with the back gesture, scrubbed by the finger.

**A timeline.** A splash logo that fades and slides in over the first 20% of 1.8 s, then a countdown that pulses on every tick:

```swift
struct Splash: View {
    intro = AnimationController(ms: 1800, autoplay: true)

    fn body() -> View => Logo().animated(by: .controller(intro), tracks: [
        .opacity([Key(value: 0, at: 0), Key(value: 1, at: 0.2, curve: .easeOut)]),
        .offsetY([Key(value: -25, at: 0), Key(value: 0, at: 0.2, curve: .easeOut)]),
    ])
}

Text("Resend in {seconds.value}s")
    .keyframes(trigger: seconds.value, ms: 500, tracks: [.scale([Key(value: 1, at: 0), Key(value: 1.1, at: 0.5, curve: .easeInOut), Key(value: 1, at: 1, curve: .easeInOut)])])
```

**An effect chain with stagger.** A found item revealed in stages, then a grid of results that cascade in:

```swift
ItemImage(item)
    .entrance(effects: [.fade(ms: 400), .scale(from: 0.6, ms: 600, curve: Curve.easeOutBack)], delay: 300)
Text(item.title)
    .entrance(effects: [.fade(), .slide(y: 12)], delay: 700)

ForEach(0..results.len, id: fn(i) => results[i].id) { i in
    ResultTile(results[i]).entrance(effects: [.fade(ms: 250), .slide(y: 16, ms: 250)], delay: i * 40)
}
```

**A vertical drag feeding a controller.** Dragging up zooms a layered illustration; letting go springs back, or a fast flick completes the zoom and opens the details:

```swift
struct SceneHome: View {
    zoom = AnimationController(ms: 600, curve: .easeOut)
    drag = DragGesture(axis: .vertical)

    fn body() -> View => Stack {
        Sky().animated(by: .controller(zoom), tracks: [.scale([Key(value: 1, at: 0), Key(value: 1.1, at: 1)])])
        Monument().animated(by: .controller(zoom), tracks: [
            .scale([Key(value: 1, at: 0), Key(value: 1.4, at: 1)]),
            .offsetY([Key(value: 0, at: 0), Key(value: -60, at: 1)]),
        ])
        Foreground().animated(by: .controller(zoom), tracks: [.offsetY([Key(value: 0, at: 0), Key(value: 120, at: 1)])])
    }
    .onDragStart(drag) { _ in zoom.follow(drag: drag, axis: .vertical, distance: -300) }
    .onDragEnd(drag) { end in
        let v = end.velocity.y / -300
        if v > 1.5 || zoom.value > 0.6 { zoom.fling(velocity: max(v, 1)); openDetails() }
        else { zoom.animateTo(fraction: 0, animation: .spring(response: 0.35, damping: 0.8, velocity: v)) }
    }
}
```

Every layer moves from the finger and settles from the release without Vex running per frame (reading `zoom.value` in the release handler reads the fraction once).

**Scroll and page drivers.** A header illustration that rises and fades as the article scrolls, and carousel cards that shrink as they leave the centre:

```swift
struct Article: View {
    scroll = ScrollPosition()

    fn body() -> View => ScrollView(position: scroll) {
        Column {
            Illustration().animated(by: .scroll(position: scroll, from: 0, to: 400), tracks: [
                .offsetY([Key(value: 0, at: 0), Key(value: -120, at: 1)]),
                .opacity([Key(value: 1, at: 0), Key(value: 0, at: 1, curve: .easeIn)]),
            ])
            ArticleBody()
        }
    }
}

ScrollView(axes: .horizontal, position: pager) {
    Row {
        ForEach(0..cards.len, id: fn(i) => cards[i].id) { i in
            Card(cards[i]).animated(by: .page(position: pager, index: i), tracks: [
                .scale([Key(value: 0.85, at: 0), Key(value: 1, at: 0.5), Key(value: 0.85, at: 1)]),
            ])
        }
    }
}
.snap(.paging)
```

A page driver's tracks span -1 to 1 as fractions 0 to 1, so the key at 0.5 is the card centred.

**A per-frame canvas.** A particle burst for the paint layer:

```swift
struct Burst: View {
    clock = FrameClock()
    particles = Owned<ParticleField>()

    fn body() -> View {
        let field = particles.get { ParticleField(count: 1200) }
        clock.onFrame { t in field.step(t.delta) }
        return Canvas(redraw: clock) { ctx in field.draw(ctx) }  // Canvas: PF6
    }
}
```

### Coverage of a real app

The owner's production app (74 animations in its current implementation) as the checklist:

| Need | Count | Vex API |
|---|---|---|
| Press feedback on tappable rows and buttons | 14 | built in: the platforms' press states (no ripple on Android, [Android layer](android.md), Buttons) |
| A property eased on a state change: border colour, size, radius, gradient, dot size, margins, radio rings | 18 | `.animation(_:value:)` or `withAnimation` |
| Fade and slide in on first show; staggered content | 4 | `.keyframeLoop(ms:tracks:repeat: .once)` or a controller with `interval` curves |
| Label to spinner, error rows, icon cross-fade, text swaps | 9 | `Switcher`, `.transition` |
| Size changes of an error area or prefix | 3 | `withAnimation` (frames animate), `.transition(.reveal())` |
| Loaders, shimmer, bouncing dots, stepped spinner | 6 | `.keyframeLoop(ms:tracks:repeat:)` (offsets, opacity; shimmer as a moving gradient), `Progress` |
| Route fade, push, pop, bottom sheets | 6 | `.screenTransition(.fade(ms:))`, navigation, sheets |
| Paging and animated scrolls with a curve | 4 | `.snap(.paging)`, `scrollTo(animation:)` (section 11) |
| A bar that fills, a number that counts | 2 | `.animation` on a frame; a controller's `value` for the number |
| Check mark drawing in | 2 | `Track.trim` on a `Shape` path |
| Map camera | 1 | the map package's own |
| Vector file (offline illustration) | 1 | the vector package (3.12); until then an animated image |
| Cursor, entry and shake of the code field | 4 | `OneTimeCodeField`, built |

## 5. What's animatable

| Property | iOS | Android | Notes |
|---|---|---|---|
| Opacity (`alpha`) | `opacity` on the layer | `ViewPropertyAnimator.alpha` | |
| Transform: scale, rotation, turns in depth, anchor | layer `transform` (scale, rotation keys) | `scaleX/Y`, `rotation`, `rotationX/Y`, `pivotX/Y`, `cameraDistance` | anchor and perspective jump |
| Offset (`.offset`), position | `position` | `translationX/Y` when the size is unchanged, else bounds | an offset is a frame change of a layout-only node, folded into the native view's frame |
| Frame: size and position from layout | `bounds` and `position` together; content placed for the final size and clipped while growing | `setLeft/Top/Right/Bottom` per animator frame with no measure pass; children at final frames | Text is laid out once, for the final size |
| Background, border colour, shadow colour | `backgroundColor`, `borderColor`, `shadowColor` | `ValueAnimator` with `ArgbEvaluator` on the backend's drawable | semantic colours resolve to concrete ones at the start |
| Text and tint colour | a 0.2 s cross-dissolve of the label (`UIView.transition`), since `UILabel` can't animate its colour | `ArgbEvaluator` on `setTextColor` | near-equal on screen; documented |
| Corner radius, border width | `cornerRadius`, `borderWidth` | outline provider radius and stroke, invalidating that view only | |
| Shadow radius, offset, opacity | `shadowRadius`, `shadowOffset`, `shadowOpacity`; `shadowPath` animated with it | `elevation`, `translationZ`, outline `alpha` | Android shadows are elevation-shaped; a radius maps to elevation as the static mapping does |
| Gradient colours, stops, direction | `CAGradientLayer` `colors`, `locations`, `startPoint`, `endPoint` | the gradient drawable re-made per animator frame | one view redrawn per frame on Android |
| Path trimming (`Track.trim`, `Shape.trim(from:to:)`) | `CAShapeLayer` `strokeStart`, `strokeEnd` | `PathMeasure.getSegment` in the shape's `onDraw` per frame | |
| Font size | the label set to the final size at once and scaled from the old size (transform), so text never re-wraps mid-animation | same, with `scaleX/Y` | a true size animation would lay text out per frame: rejected |
| Scroll offset (`scrollTo`) | `setContentOffset` inside a property animator with the curve | `OverScroller` with a matching interpolator | |
| Anything else (text, images, a control's value) | jumps; put it in a `Switcher` to cross-fade | same | |

## 6. Native strategy

### iOS

- **Timed and spring animations on views** run as Core Animation animations created from the descriptor: `CABasicAnimation` with a `CAMediaTimingFunction` for cubic curves, `CASpringAnimation` (mass, stiffness, damping, initial velocity) for springs, `CAKeyframeAnimation` for keyframes and for sampled curves (values, `keyTimes`, per-segment timing functions; `calculationMode` linear between samples). The model layer is set to the target first, so the presentation is the only thing animating.
- **Retargeting** uses additive animations: a new animation of a property already moving is added with `additive = YES`, from old target minus new target to zero, with the same curve kind. The sum is continuous in value and velocity, and nothing reads the presentation layer. Finished additive animations are removed by the layer; the backend caps live additive animations per property at 4 by folding older ones into a presentation snapshot.
- **Frames** animate as `bounds.size` and `position`; children are placed at final frames and the growing container clips. Shadows animate `shadowPath` with the bounds.
- **Removal transitions** move the outgoing view out of the id table into the same superview, run the transition, and remove it in the completion.
- **Controllers** are a `CAAnimationGroup` per bound view on a timeline layer whose `speed` and `timeOffset` the backend sets: play and reverse change `speed` (1, -1), seek sets `speed = 0` and `timeOffset`, repeat sets `repeatCount` and `autoreverses`. The render server keeps running it while the main thread is busy.
- **Shared elements across a push** use a `UIViewControllerAnimatedTransitioning` animator for the stack, with `UIPercentDrivenInteractiveTransition` driven by the edge swipe; `zoom(from:)` uses the platform's own zoom transition (iOS 18, the deployment floor) with the source view looked up by id.
- **Completion** comes from `CATransaction` completion blocks, one per transaction group; the backend counts a group's animations and sends `animationEnd` when the last one finishes or is replaced.

### Android

- **Animators on the UI thread, no Vex.** `ViewPropertyAnimator` for alpha, translation, scale and rotation; `ObjectAnimator` with `PropertyValuesHolder.ofKeyframe` for keyframes; `ValueAnimator` for colours (`ArgbEvaluator`), radii, gradients, trims and bounds. Each frame is Kotlin setting a property on one view; RenderThread redraws from the cached display list unless a view's own drawing changed (colours, gradients, trims invalidate only that view).
- **Curves.** Cubic curves are `PathInterpolator`s; springs, decay and sampled curves are host interpolators: a spring from its closed-form damped solution (critical, under and over damped), whose duration is the time the motion stays within 0.1% of the change; sampled curves by lookup with linear interpolation. The platform's spring and fling animators are AndroidX, which the Android layer excludes.
- **Retargeting** cancels the running animator, reads its current value and, for springs, the analytic velocity at its current time, and starts the new one from there.
- **Frames** animate with `setLeft`, `setTop`, `setRight`, `setBottom` per frame, with no measure or layout pass; when only the position changes, with translation from the final place.
- **Removal transitions** keep the outgoing view in the container (out of the id table, with no events) until its animator ends, as `VexStack` does for screens.
- **Controllers** are an `AnimatorSet` per controller, seeking with `setCurrentPlayTime` and reversing with `reverse()`; repeats use `setRepeatCount` and `setRepeatMode(REVERSE)`.
- **Shared elements** run in `VexStack`'s own transition: the source view is drawn into a `ViewGroupOverlay` copy at its window frame and its bounds and corner radius animate to the destination's, following predictive back progress (`OnBackAnimationCallback`, API 34) when the user swipes back.
- **The animator duration scale** applies natively; `ValueAnimator.areAnimatorsEnabled()` false (scale 0) makes every animator end at once.
- **The cost** is the one place Android can't match iOS: a Vex frame longer than the interval delays animator frames. The rule from the performance design holds: Vex stays within its frame budget while animations run, and longer work goes to an isolate.

### Headless

The headless backend runs the same descriptors on a virtual clock in Vex (section 9), with the same curve and spring code the Android host uses, ported to Vex, so headless values match Android's.

## 7. Patch and ABI

ABI 2.3, a minor bump: new ops, properties, events and one native kind; no record changes its layout.

| Addition | Entry | Payload | Meaning |
|---|---|---|---|
| Descriptor | `VXUI_OP(animation, 10, VALUE)` | `bytes`: a `vxui_animation` | defines descriptor slot `arg` (1 to 255) for the rest of the buffer |
| Selection | `VXUI_OP(animate, 11, NONE)` | none | the `set`, `frame`, `insert` and `destroy` records that follow animate with slot `arg`, 0 for none, until the next `animate` |
| Transitions | `VXUI_PROP(insertTransition, …, bytes, all view kinds)`, `VXUI_PROP(removeTransition, …)` | encoded `Transition` | used when an `insert` or `destroy` of the view comes under a non-zero slot |
| Matched pair | `VXUI_COMMAND(match, 8)` | `vector`: the source id and the slot | on the destination id; in a buffer that changes a stack, the pair flies across the push or pop |
| Tracks | `VXUI_PROP(tracks, …, bytes, all view kinds)` | encoded tracks, the controller's id or a trigger serial | keyframes and controller bindings |
| Controller | `VXUI_KIND(timeline, TIMELINE, 22)` | | a node with no view, created and destroyed with its element |
| Controller commands | `VXUI_COMMAND(timeline, 9)` | `vector`: fraction and velocity; the action in `flags` | play, reverse, repeat, seek, animate to, fling, stop, follow a drag (the gesture id in the payload) |
| Drivers | the `tracks` payload names its driver: a controller id, a scroll view id with a range, or a scroll view id with a page index | | the backend maps the driver to the tracks in its own scroll or timeline callback |
| Drag binding | `VXUI_PROP(follows, …, bytes)` | axis, bounds, rubber band, the gesture's id | the backend moves the view with the touch |
| Screen transition | `skipAnimation` becomes `VXUI_COMMAND(transition, 7)` with an `enum` | the `ScreenTransition` case; `none` is today's skip | same number, same meaning for `none` |
| Completion | `VXUI_EVENT(animationEnd, 18)` | `value`: the descriptor's token; `flags`: finished or replaced | once per transaction group |
| Controller status | `VXUI_EVENT(timelineStatus, 19)` | `value`: status; `dx`: fraction | on each status change |
| Frame clock | `VXUI_EVENT(frameTick, 20)` | `dx`: the target present time; `value`: the frame count | once per vsync, only while a clock is started or a reader is mounted (`vxui_backend.request_ticks` with the rate) |

```c
// An animation descriptor: a timed curve, a spring, a decay or a sampled
// table, with its delay, speed, repeat and completion token.
typedef struct {
    uint8_t curve;        // VXUI_CURVE_linear, cubic, spring, decay, table
    uint8_t repeat_mode;  // once, count, forever
    uint8_t autoreverses;
    uint8_t samples;      // table points that follow the struct, up to 64
    float duration_ms;
    float delay_ms;
    float speed;
    float p[4];           // cubic: x1, y1, x2, y2; spring: mass, stiffness, damping, velocity; decay: velocity, deceleration
    int32_t repeat_count;
    uint32_t token;       // 0 when nothing waits for the end
    // float samples[samples];
} vxui_animation;
```

- **A backend that doesn't know `animate`** skips it by size and applies the records at once, so an older backend shows the end state; the core gets `animationEnd` for nothing it didn't send.
- **Headless printout:** `animation 1 spring mass=1 stiffness=228 damping=30 token=4`, `animate 1`, then `set 12 alpha 1` and `frame 12 0,120 390x88` as today; `tester.tree()` shows `alpha=1 animating(1)` while the virtual clock is inside it.
- **Interruption** is a new descriptor on the same property (section 6); the core does nothing special. **Completion** tokens map to the transaction's `onEnd` closures in a core table, freed when the event arrives or the element unmounts.
- **One buffer per frame** still holds everything: an animated frame is the normal records with a handful of `animate` and `animation` records among them. Descriptors are interned per buffer, so 300 rows animating with one curve send one descriptor.
- **`ops.inc` gains** `VXUI_CURVE(name, number, since)` and an `animatable` list (`VXUI_ANIMATABLE(prop, since)`), so the core rejects a transaction animation on a non-animatable property in debug builds, and the Kotlin and Vex enums are generated as today.
- F5's extensible op table, when approved, carries these entries unchanged; nothing here depends on its final form.

## 8. Performance budget

From the [performance design](performance.md), section 4, at 120 Hz:

| Case | Vex per frame | Main thread | Allocations |
|---|---|---|---|
| Platform animation running, any kind in this doc, no reader | **0, no call into Vex** | iOS 0 app work; Android ≤ 2 ms for 50 animating views | 0 |
| The frame that starts an animated change | the change's normal flush, plus ≤ 0.2 µs per animated record and ≤ 1 µs per descriptor | as for an interaction frame, ≤ 6.2 ms | the descriptor bytes, in the C buffer; 1 closure for `withAnimation` |
| Retargeting 50 animations every 100 ms | the writes' flush only | as above | 0 extra |
| A controller's `value` or the clock read in `body`, ≤ 20 views | ≤ 1 ms | ≤ 3 ms | the readers' views only |
| Views driven by a scroll offset or page fraction | 0 | ≤ 5 µs per bound view per scroll frame, inside the scroll frame's ≤ 3 ms | 0 |
| `FrameClock.onFrame` actions (the paint layer's 1,200 sprites) | ≤ 3 ms with the flush they cause | ≤ 4.2 ms | PF6's; 0 from the clock |
| A removed view in its transition | 0 | Android: one animator; iOS: 0 | 0; the native view is kept by the backend only |
| Shared element push | push frame ≤ 6 ms of Vex for 300 views (P6) plus the pairs | the platform's transition | the pairs |

**Gates.** P5 (50 concurrent springs, a retarget variant, a busy-main-thread variant) is added with slice 1 and is a release gate from then on: 0 frames over budget and 0 Vex calls per animation frame on the reference phones; the iOS busy variant drops no animation frame. A new **P5b** runs the app-shaped mix: 20 keyframe loaders, a switcher every 500 ms and a shared element push and pop every 2 s, with the same gates. Allocation tests assert 0 allocations in the pipeline for a frame with only animations running (there is no such frame in Vex at all) and the exact count for the frame that starts one.

## 9. Testing

### Headless: a deterministic clock

```swift
let t = ViewTester(Counter())
t.tap(text: "Add")          // a withAnimation write
t.pump()                    // commits the change; the clock is at 0
expect(t.find(text: "1").presented.alpha).toBe(0)
t.advance(ms: 125)          // moves the virtual clock; no frame runs in Vex
expect(t.find(text: "1").presented.alpha).toBeCloseTo(0.5, 0.01)
t.finishAnimations()        // jumps every animation to its end and delivers completions
```

- `tester.advance(ms:)` moves the headless backend's virtual clock; `presented` reads a view's on-screen values from the backend's evaluator, which uses the Android host's curve and spring code ported to Vex. Completions and status changes arrive as events in the frame the clock passes them.
- `tester.animations` lists running animations: view, property, from, to, curve, elapsed. Tests assert records too: an animated change prints its `animation` and `animate` records under `VEXUI_TRACE`.
- Reduce Motion and the duration scale are tester settings (`t.environment.reduceMotion = true`, `t.animatorScale = 0`).
- Cases: every curve against reference values (cubic at 9 points, spring settle times, sampled curves at their samples); retarget continuity (value and velocity equal across a retarget, to 1e-6); `withoutAnimation` over `.animation`; a removed view kept until its transition ends and its element freed at once; `Switcher` overlap; matched pairs within a screen and across a push; controller play, reverse, seek, repeat and status events; controller freed on unmount with its timeline destroyed; completion once per transaction, including under `instant` and a scale of 0; Reduce Motion rewriting each kind; allocation counts.

### Contract tests

The conformance suite (U-108) gains streams with `animation` and `animate` records, transitions on `destroy`, a `match` across a stack change and controller commands, replayed against headless, iOS and Android, checking the end state and the `animationEnd` events.

### On devices: frame sampling

- **iOS simulator and device:** an e2e app per kind; `tools/e2e.sh` takes screenshots at fixed times after a tap (0, 1/4, 1/2, 3/4, 1 of the duration) through a debug hook that pauses the window's layer (`speed = 0`, `timeOffset`) so captures are exact; the samples are compared with the headless values. Animation Hitches during P5.
- **Android (the owner's phone):** the same app; `ValueAnimator.setDurationScale` through a debug hook fixes time, `adb exec-out screencap` at each sample; FrameTimeline during P5.
- **R acceptance** per kind (implicit, spring with gesture velocity, keyframes, transition, switcher, matched geometry, shared element push with back gesture, controller, Reduce Motion): a fresh app from `vex new --app`, run with `vex run` on the iOS simulator and the Android phone, a screenshot sequence matching headless within 2 points and 2% opacity, and the owner's real app screens with the timing he sets.

## 10. Build slices (M3b, Dec 15 to Jan 9)

| Slice | Dates | Scope | Done when |
|---|---|---|---|
| A1 Engine | Dec 15–18 | ABI 2.3 ops `animation` and `animate`, `vxui_animation`, curves and springs in the core, headless clock and evaluator, `Animation`, `Curve`, `withAnimation`, `withoutAnimation`, `.animation(_:value:)` for opacity, transforms, colours, radius, border, shadow; iOS Core Animation and Android animators; Reduce Motion policy and `Environment.reduceMotion`; P5 | headless suite, P5 numbers in the PR, R on both platforms for opacity, scale and colour |
| A2 Layout and keyframes | Dec 19–23 | frames and offsets, retargeting with velocity, `onEnd` and `animationEnd`, sampled curves, `decay`, `.keyframes`, `.keyframeLoop`, `Track`, `.entrance` and `.effects` with stagger, trim and gradients, `scrollTo(animation:)` | retarget continuity on device; shake, loader and shimmer screens |
| A3 Transitions | Dec 26–30 | `Transition`, `.transition`, deferred removal on both platforms, `Switcher`, list rows taking the transaction, `.screenTransition(.fade)` and the `transition` command | the error row, label-to-spinner and route fade screens |
| A4 Controllers and gestures | Dec 31–Jan 4 | `timeline` kind and commands, `AnimationController`, `.animated(by:tracks:)`, `value`, `FrameClock` and `clockSeconds()`, `follows(drag:)`, `follow(drag:)` and velocity handoff with F2, scroll and page drivers | splash timeline; the sheet, swipe row, drag zoom and parallax call sites; P5b; the clock the paint layer builds on |
| A5 Shared elements | Jan 5–8 | `matchedGeometry` within a screen and across push and pop, `.screenTransition(.zoom(from:))` and `.sharedElements`, interactive back on both | the photo grid call site with the back gesture |
| A6 Proof | Jan 9 | the owner's app screens, timing set by the owner, parity table updated, website flagged | M3b review |

A2 to A6 each close iOS and Android together. Vector files (3.12) and icon effects are after M3b.

## 11. Migration of existing views

| View | Change |
|---|---|
| `navStack`, `tabs`, `sheet`, `alert` | `skipAnimation` becomes `transition` with `none`; a stack change inside `withoutAnimation` sends `none`, inside `withAnimation` the platform's transition (the platforms' own durations; the descriptor isn't applied to them) |
| `Image.loadTransition(.fade)` | unchanged API; the fade becomes a `removeTransition`-style descriptor so it follows the Reduce Motion policy in one place |
| `.statusBar(animation:)` | unchanged; `BarAnimation` stays, since the status bar has its own platform animation |
| `OneTimeCodeField` | unchanged: a native view that animates itself; its Reduce Motion reading moves to the shared environment flag so headless tests can set it |
| `ScrollPosition.scrollTo`, `scrollToEdge`, list `scrollTo` | gain `animation: Animation? = .smooth`; `animated: bool` stays as a shorthand (`false` is `nil`) |
| List row insert, remove, move | take the transaction: `withoutAnimation` applies them without animation |
| `scaleEffect`, `rotationEffect`, `rotation3DEffect`, `opacity`, `offset`, `background`, `border`, `shadow`, `clipShape` | no API change; their properties join the animatable list |
| Switch, slider, stepper, progress, date picker | unchanged; native |

No existing call site changes meaning: without `withAnimation` or `.animation`, every change still applies at once.

## 12. Parity

Every capability the leading cross-platform framework offers for animation, compared by what an app can do rather than by name. **have**: built; **planned**: in a slice above; **later**: after M3b, with a backlog task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Timing, curves and physics

| Capability | Status | Notes |
|---|---|---|
| Duration, delay, reverse duration | planned A1 | `ms`, `delay`; a reverse duration is `asymmetric` transitions or a second `Animation` for `reverse` |
| Linear, ease, ease in, out, in-out | planned A1 | |
| Sine, quad, cubic, quart, quint, expo, circ, back families (in, out, in-out) | planned A1 | cubic forms, native on both |
| Emphasised and standard curves, fast-out-slow-in, decelerate, linear-to-ease-out and similar named curves | planned A1 | cubic forms; a three-point cubic as a sampled curve |
| Bounce in, out, in-out; elastic in, out, in-out | planned A2 | sampled |
| Cubic with four control values | planned A1 | |
| Interval, threshold, flipped, sawtooth, split | planned A2 | `interval`, `threshold`, `flipped`, `sawtooth`; split as `custom` |
| Catmull-Rom curves and 2D curves along a path | later | a curve is `custom`; motion along a path is a keyframe track over x and y (later: `Track.path`) |
| Custom curve function | planned A2 | sampled at 64 points |
| Spring by mass, stiffness and damping; by damping ratio; by duration and bounce | planned A1 | `physicalSpring`, `spring(response:damping:)`, presets |
| Spring with initial velocity | planned A1 | |
| Friction (decay) and bounded friction | planned A2 | `decay`, `projectedEnd`; bounds by clamping the target |
| Gravity simulation | later | a sampled curve from the closed form |
| Clamped simulation, tolerance | planned A2 | settle tolerance fixed at 0.1% of the change |
| Scroll physics: bouncing, clamping, page | have | native scrolling; `.snap` |
| Slow animations for debugging | planned with U-1063 | layer speed on iOS, duration scale on Android |

### Implicit animation

| Capability | Status | Notes |
|---|---|---|
| Animated container: size, padding, margin, alignment, colour, decoration, transform, constraints | planned A1–A2 | any modifiers under `.animation` or `withAnimation`; decoration as colours, radius, border, shadow, gradient |
| Animated padding, align, positioned, fractional size | planned A2 | frames animate |
| Animated opacity, scale, rotation, slide | planned A1 | |
| Animated text style | planned A2 | colour animates; size by scale (section 5); weight and family jump |
| Animated physical model (elevation, shadow colour, shape) | planned A1 | shadow properties |
| Animated theme | later | colours that change with the theme animate under `withAnimation`; semantic colour switching of the whole palette is a later option |
| Tween builder (any value over time to a builder) | planned A4 | a controller's `value` read in `body` (per frame, opt-in) |
| End callback | planned A2 | `onEnd` |
| Animated size of a child | planned A2 | frames animate and the container clips |

### Explicit animation

| Capability | Status | Notes |
|---|---|---|
| Controller: forward, reverse, toggle, repeat with min, max, period and reverse, animate to, animate back, fling, stop, reset, value, velocity, bounds | planned A4 | `play`, `reverse`, `toggle`, `repeat`, `animateTo`, `fling`, `stop`, `seek(0)`; velocity is read with `value`; bounds are 0 to 1 and tracks map them |
| Status listeners and value listeners; a future when done | planned A4 | `onStatus`, `status`; per-frame listeners are `value` in `body` |
| Animate with any simulation | planned A4 | `animateTo(animation:)` with a spring, decay or sampled curve |
| Vsync provider; muting offscreen tickers | planned A4 | nothing ticks in Vex; the frame clock runs only while read and stops when the reader is covered |
| Animation behaviour under reduced motion (normal, preserve) | planned A1 | `ReduceMotion.automatic`, `keep` |
| Tweens: begin and end, colour, rect, size, int, step, constant, reverse, chain, curve tween | planned A2 | keys hold values; colours have `ColorKey`; steps are `Curve.steps` |
| Tween sequences with weights | planned A2 | keys with `at` |
| Proxy, reverse, curved, train-hopping, compound (mean, min, max) animations | later | a controller drives tracks; combining controllers is a later option; train hopping has no native analogue and isn't needed for any listed use |
| Transitions bound to a controller: fade, slide, scale, rotation, size, positioned, relative positioned, decorated box, align, default text style, matrix | planned A4 | `Track` cases; size by the frame; decoration as colour tracks |
| Generic animated builder | planned A4 | `value` in `body` |
| Staggered animations and chained effects with per-effect delay, duration and curve | planned A2 | `.entrance`, `.effects`; one controller with `interval` curves for longer stories |
| Values driven by a scroll offset or a pager's fractional page | planned A4 | `Driver.scroll`, `Driver.page`, run natively |

### Structure

| Capability | Status | Notes |
|---|---|---|
| Animated switcher: duration, reverse duration, in and out curves, transition and layout builders | planned A3 | `Switcher` with `asymmetric` transitions; layout is the overlay stack with alignment |
| Cross-fade between two children with size animation | planned A3 | `Switcher` on a bool |
| Insert and remove transitions | planned A3 | `.transition` |
| Animated list and grid: insert and remove items with an animation builder | planned A3 for the platform's animations; later for custom ones | custom row transitions inside recycled cells need cell snapshots on both platforms |
| Animated visibility of a sliver or a list section | later | sections take the platform's animations in A3 |
| Animated modal barrier | planned A3 | the sheet's scrim is the platform's |
| Animated icons (morphing glyphs) | later | SF Symbols effects (`addSymbolEffect`, iOS 17) and animated vector drawables through `Icon` |

### Screens and shared elements

| Capability | Status | Notes |
|---|---|---|
| Platform page transitions | have | navigation |
| Custom page transitions, durations, barrier | planned A3 | `.screenTransition(.fade(ms:))`; others later as cases |
| Zoom, fade-upwards, open-upwards page transitions per platform | planned A5 (zoom) | the platforms' own push is each platform's correct motion; other looks belong to one design language |
| Predictive back transitions | have | navigation, U-607 |
| Shared element between screens: tag, custom flight path, flight content builder, placeholder, during gestures | planned A5 | `matchedGeometry` and `.screenTransition`; the flight moves along a straight line or an arc (later option); the source stays as a placeholder snapshot; follows the back gesture |
| Shared element disabled in a subtree | later | `matchedGeometry` is opt-in per view |

### Other

| Capability | Status | Notes |
|---|---|---|
| Reduce Motion read by all built-in animations | planned A1 | `Environment.reduceMotion`, the policy |
| Scroll to with duration and curve | planned A2 | `scrollTo(animation:)` |
| Progress indicators | have | native |
| Animated images | have | `Image` |
| Vector animation files | later | first-party package (3.12) |
| Per-frame drawing driven by time; tickers paused offscreen | planned A4 | `FrameClock`; the canvas is PF6 |
| Blur that animates | infeasible in 1.0 | Android blur needs API 31 (`RenderEffect`) and a redraw per frame; revisit with materials |

## 13. Dependencies

- **Language:** `.animation<T: Equatable>(…, value: T)` and `.keyframes<T>(trigger:)` are generic methods in an interface extension (V-196, already listed for U-905). If V-196 isn't in the toolchain by A1, `value: AnyHashable` ships and the generic form replaces it without a change at call sites.
- **F2 gestures:** `DragGesture`, `onDragEnd`, `GestureEnd.velocity(toward:from:)`, `projectedTranslation`, arbitration. This doc assumes those names; F2 owns them.
- **F5 lifetimes:** controllers as element-owned fields freed on unmount; the extensible op table.
- **PF6 painting:** draws on `FrameClock` frames (3.10); this doc fixes the clock, PF6 the canvas.
- **Navigation:** the `transition` command replaces `skipAnimation` as navigation section 9 planned.

## 14. Open questions

1. **Durations as `ms: int` or `Duration`.** `ms:` reads well at call sites and costs nothing; `datetime.Duration` is typed and matches tasks and timers. Proposed: `ms:`.
2. **`withAnimation`'s default.** `.smooth` (a spring) or `.easeInOut(ms: 250)`. Springs retarget better; designers specify durations. Proposed: `.smooth`.
3. **Platform push under a custom `Animation`.** Proposed: the platforms' own durations always; only `ScreenTransition` changes push and pop.
4. **Custom row transitions in lists** (A3 or later): cell snapshots are feasible on both platforms but cost a slice. Proposed: later, unless the owner's app needs it.
5. **The website** documents `animate(curve:duration:changes:)` with a `Duration`, `.animation(curve:value:)` and `Transition.slide`/`combined([…])`; this design names them `withAnimation`, `.animation(_:value:)`, `.offset`/`.push`, and `combined(other)`. The site is corrected after approval; flagged, not edited.
