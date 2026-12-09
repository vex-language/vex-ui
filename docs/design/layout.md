# Layout model

Status: proposed (2026-12-03). U-106.

Layout decides where every view goes and how big it is. It is computed in Vex, once per frame, the same way on iOS, Android and the headless backend; the platform layer only applies the resulting frames to native views. This doc settles the protocol, the built-in layouts and modifiers, how text and native controls are measured, right-to-left, safe areas and scrolling, rounding, custom layouts and performance. It is the basis for U-210 to U-213, U-303, U-403, U-518 to U-520 and U-809, and follows the [API conventions](conventions.md). Choices still open are marked **Proposal**, with the alternatives.

## Goals

- **One answer per screen.** The same tree, size, scale and text metrics give the same frames on every platform, so headless tests are layout tests.
- **Small by default.** A view is as small as its content until it is told to grow. One rule explains most layouts.
- **Cheap to re-run.** A state change re-lays out only the views it touched, within a fixed budget per frame.
- **No hidden second system.** Built-in layouts are written against the same interface apps use.

## 1. The protocol

Layout is two passes over the layout tree. In the **measure** pass a parent proposes a size to each child and the child answers with the size it wants; in the **place** pass the parent gives each child its final frame, and the child does the same for its own children.

```swift
pub struct Size: Equatable {
    pub let width: float
    pub let height: float
}

pub struct Point: Equatable {
    pub let x: float
    pub let y: float
}

pub struct Rect: Equatable {
    pub let origin: Point
    pub let size: Size
}

/// The space a parent offers a child; `nil` on an axis means no limit.
pub struct Proposal: Equatable {
    pub let width: float? = nil
    pub let height: float? = nil
}

/// A child's answer: its size and, when it shows text, its baselines from its top edge.
pub struct Measured: Equatable {
    pub let size: Size
    pub let firstBaseline: float? = nil
    pub let lastBaseline: float? = nil
}
```

Their fields are `let`, and they list no interface besides `Equatable`, so the compiler stores them by value: a proposal, an answer or a frame is passed, returned and kept in a list or a field without allocating, which is what lets a pass that answers from caches allocate nothing. `TextMetrics` (section 3) follows the same rule.

A proposal asks one of three questions on each axis:

| Proposal on an axis | Question | Example answer from a two-word `Text` |
|---|---|---|
| `nil` | What is your ideal length? | Both words on one line |
| `0` | What is your minimum length? | The wider word, one word per line |
| a positive length | What do you want, given this much? | Wrapped to fit, or the ideal length if it is shorter |

Rules every view follows:

- **Pure.** The answer depends only on the view's inputs, the environment and the proposal. That is what makes caching safe.
- **Within the offer.** For a finite proposal the answer is no larger than the proposal, unless the view's minimum is larger; then it answers its minimum and overflows, and debug builds report the overflow with the view's `.vx` line.
- **Finite.** No answer and no proposal is infinite or NaN; debug builds stop on one.
- **Repeatable.** A parent may measure a child several times in one pass (minimum, ideal, final). A repeated proposal is answered from the cache.

There is no separate maximum question. A view that grows is marked by its parent's rules (`.flex` in a row or column, `.fill` on any axis), and a limit such as `.frameLimits(maxWidth: 480)` shows up when the view answers less than it was offered.

**Proposal:** proposals, not constraints.

| Option | Why not chosen |
|---|---|
| Minimum and maximum constraints on each axis, the child picks within them | Two numbers per axis to reason about, and "take your ideal size" needs a convention such as an infinite maximum, which then leaks into answers. |
| Proposals with infinity meaning "as large as you like" | Gives a maximum question, but an infinite answer has to be special-cased by every parent, and "fill" and "flex" become two spellings of the same thing. |

### The layout tree

Layout runs on the element tree (U-202). Every view that takes part in layout has a layout node: leaf views, containers, and modifiers that change size or position (padding, frames, flex, offsets). Modifiers that only change appearance have no node of their own.

**Proposal:** layout-only nodes are flattened. A `Column`, `Row`, `Stack`, `Spacer`, a padding or a frame creates no native view of its own. A plain container view is created only when something needs one: a visual property (a background, a border, a corner radius, clipping, a shadow, opacity on a group), a tap or gesture handler on the container, an accessibility group, or a scroll view. Each element owns zero or one top-level native view, and each native view's frame is relative to its nearest native ancestor. The alternative, one native container for every layout node, makes the diff simpler but doubles the native view count of a typical screen, and native view count is what costs memory and frame time on both platforms. The render pipeline (U-105) follows the same rule.

### When layout runs

Once per frame, after the rebuild and the diff, and before the frame's patches are applied:

1. Rebuild dirty views and diff them, queueing `create` and property patches.
2. Lay out dirty subtrees, measuring text and native controls by description through the backend (section 3), never on live views.
3. Queue a `frame` patch for each frame that changed, then commit everything in one batch (U-105, U-304).

A node is marked dirty when its inputs change in the diff, when the text or font of a leaf changes, when a property that affects a native control's size changes (U-105 lists which), or when an environment value it read changes (size class, text scale, layout direction, safe area, display scale). The mark stays on the node until the pass, which works out how far it reaches: the node is measured again for each proposal it answered since its cache was last emptied, and only when an answer changed is its parent measured again the same way, and so on up. The climb stops at the first node whose answers all stay the same, which is placed again where it was, so its siblings and ancestors keep their frames; a change that reaches the window places the tree again from the top. There is no fixed list of **layout boundaries**: a `.frame` fixed on both axes, a scroll view's content or a list row stop the climb because their answers don't depend on their subtree, and any other node stops it whenever its answers happen not to change. A node whose cache has dropped an answer, or that was never measured, can't be compared and passes the change to its parent.

Nodes that aren't dirty answer from their cache. Each node caches its last four (proposal, answer) pairs, enough for minimum, ideal and final in one pass; a cache hit allocates nothing. A dirty node measured early in the pass, from an empty cache below an ancestor measured for another dirty node, keeps its old answers until it is compared, since its other ancestors' caches may rest on them.

A column also skips its other children when one of them changes only its width. Heights decide where each child sits and every flex and shrinking choice, so when the child's heights and baselines are unchanged for every proposal it answered, and the column gave each child its ideal height (no flex child, nothing shrunk), the column's width is the widest child's: its cached answers are updated from that child alone, without measuring the rest. If the column's answers keep their values, only the child is placed again, at the height it had; if the column got wider or narrower it places all its children again, from their caches. A column placed at a new width drops its children's cached answers for the old width, so that their caches keep only what the column still uses. In a list where one label's text changes and its line count doesn't, a frame measures and places that label alone, whatever the number of rows. Rows and stacks have no such shortcut: a changed child's parent row measures its other children again, from their caches.

## 2. The built-in layouts

### Column and Row

`Column` places its children from top to bottom, `Row` from leading to trailing. On its main axis each one:

1. Measures every child's minimum and ideal length, with its own cross-axis proposal.
2. Gives each child without `.flex` its ideal length, and each child with `.flex` its minimum.
3. If that fits, shares the free space between the flex children in proportion to their `grow`, starting from their minimum (so `.flex(2)` and `.flex(1)` split two to one whatever their content). A flexed view takes its whole share even when its content needs less, such as a short text or a button, and its content is aligned inside; modifiers written after `.flex()`, such as padding, frames and backgrounds, keep it flexed and take their part of the share. A flex child offered its share may answer less, because of a size limit; the remainder goes to the others, repeating until nothing is left or nobody can take more. A flex child that answers more than its share (a minimum that only shows once it is offered any length) is counted as taking its share, so its siblings keep theirs, but keeps its own larger answer; the container then overflows by the difference.
4. If it doesn't fit, shrinks children towards their minimum, lowest `layoutPriority` first, and within one priority in proportion to how far each can shrink. A text that shrinks is measured again at its new width and wraps.
5. If even the minimums don't fit, the children overflow at the trailing (or bottom) end and debug builds report it.

Spacing is added between every pair of children that are present: a child left out by an `if` takes no spacing, and a `Spacer` counts as a child. The container's main length is the sum, or its proposal when it has flex children and a finite proposal.

On the cross axis every child is proposed the container's own cross proposal and is aligned by `alignment`. The container's cross length is its widest (or tallest) child; then children with `.fill` on that axis are measured again at that length, so a `Divider` in a row runs the row's full height without a fixed frame.

Baselines: `Row(alignment: .firstBaseline)` lines up the first baselines of its children; `.lastBaseline` the last. A child without text aligns its bottom edge to the baseline. A container's first baseline is that of its first child with one; padding and frames shift it with their content.

### Stack, Spacer, Grid and Wrap

- **`Stack`** layers its children back to front, the first at the back. Every child is proposed the stack's proposal; the stack is as large as its largest child on each axis, children with `.fill` are then sized to the stack, and every child is placed by `alignment`.
- **`Spacer`** is an empty view with `.flex()`, a minimum of `minLength` on the main axis and zero on the cross axis. Its main axis is that of the nearest enclosing `Row` or `Column`, looking through single-child modifiers. Outside a `Row` or `Column` it takes no space.
- **`Grid`** places children in rows of `columns`: `.fixed(count)` or `.adaptive(minWidth:)`, where the count is the most columns of at least `minWidth` that fit with `spacing` between them. Columns share the width equally; each row is as tall as its tallest child, and children sit in their cell by `alignment`. With no width limit (a horizontal scroll view), a fixed grid sizes each column to its widest child and an adaptive one uses a single column, with a debug warning. Long collections use `List` (U-521), which recycles cells; `Grid` lays out every child.
- **`Wrap`** (U-566) places children one after the other along `axis` (`.horizontal` fills rows, `.vertical` fills columns) with `spacing` between them, and starts a new run when the next child doesn't fit the length offered, with `runSpacing` between runs. Each child is offered the run's whole length and no cross limit, so a child longer than a run, such as a long tag's text, wraps inside it and sits alone on its run. The wrap is as long as its longest run and as deep as its runs; with no limit along its axis, such as in a horizontal scroll view, it lays out as one run. When given more than it asked for, such as with `fill`, `alignment` spreads each run's free space (`start`, `center`, `end`, `spaceBetween`, `spaceAround`, `spaceEvenly`), `runAlignment` spreads the free space across the runs the same way, and `crossAlignment` (`start`, `center`, `end`) places a child shorter than its run. `start` and `end` are leading and trailing, so right to left mirrors it as every layout is mirrored: rows run from the right, `end` packs them on the left, and a vertical wrap adds its columns from the right.

### Size modifiers

Each modifier is a layout node wrapping the view it is called on, in the order written: `.padding(8).frame(width: 100)` puts the padding inside the 100 points. The method returns a wrapper primitive holding the modifier's layout (internal to the package), which the renderer turns into the node; every layout modifier is the same wrapper type, so an `if` that swaps `.flex()` for `.padding(4)` updates the node in place rather than replacing the view below it.

| Modifier | Proposes to its child | Answers |
|---|---|---|
| `.frame(width:height:)` | the fixed length on each given axis, its own proposal on the other | the fixed length; the child is placed in it by `alignment` |
| `.frameLimits(minWidth:maxWidth:minHeight:maxHeight:)` | its proposal clamped to the limits | the child's answer clamped to the limits |
| `.fill(axes)` | its proposal | the whole proposal on those axes when it is finite, the child's answer otherwise |
| `.fixedSize(axes)` | `nil` on those axes | the child's ideal, even if larger than offered |
| `.aspectRatio(ratio, mode:)` | the largest (`.fit`) or smallest (`.fill`) size with that ratio around the proposal | that size |
| `.flex(grow)`, `.layoutPriority(n)` | unchanged | unchanged; read by the enclosing `Row` or `Column` only, through any single-child modifiers in between, so `.flex().padding(8)` still grows |

Limits are finite: `.frameLimits(maxWidth: float.infinity)` is a debug error that points to `.fill(.horizontal)`, so there is one way to say "take the space offered". Along a row's or column's main axis, children are proposed their ideal length, so `.fill` there does nothing and debug builds suggest `.flex()`.

### Padding and offsets

Padding proposes its proposal less the insets, and answers the child's size plus the insets. Insets are leading and trailing, never left and right.

`.offset(x:y:)` moves a view after it has been placed, without changing its size or anyone else's frame; positive `x` points towards the trailing edge, positive `y` down. `.backgroundContent { }` and `.overlay { }` (U-505) are proposed exactly the size of the view they decorate and don't change it.

### Transforms

`.scaleEffect`, `.rotationEffect` and `.rotation3DEffect` (U-540) change how a view is drawn, never its layout: the view keeps the frame layout gave it, its neighbours keep their places, and nothing is measured or placed again when a transform changes, so animating one sends only the changed property. Touches follow the transformed shape: a tap lands where the view is drawn, which both platforms' hit testing does through the native transform. Each transform turns around an anchor, a `UnitPoint` (`.center` by default), mirrored in right-to-left layouts like every leading-based position. A transform folds into the native view below it like the other paint modifiers; one stacked on another gets a container of its own, so they apply from the innermost out.

Three modifiers do change layout, as layouts that then draw their child transformed. `.scaledToFit(alignment:)` lays its child out at its ideal size and has it drawn scaled, keeping its aspect ratio, to the largest size that fits in the offer, and answers that size; `.scaledToFill(alignment:)` scales it to the smallest size that covers the offer and answers the offer, which the child overflows (clip it to keep it inside). `.quarterTurns(n)` turns its child by quarter turns clockwise and changes layout: with an odd number the width and height swap, both those it offers its child and those it answers, so a turned 30 by 10 view takes 10 by 30 in a row and its neighbours move to make room. Both give their child a native view of its own, which only they transform; the renderer sends its scale or rotation after the layout pass that works it out.

The properties are `scale` (x and y), `rotation` (degrees clockwise), `tilt` (degrees around the horizontal and vertical axes: the vertical turn, left edge nearer, then the horizontal one, top edge away), `perspective` (the eye's distance in points, 1000 by default) and `anchor`, printed headless as `anchor=0x0 perspective=400 rotation=30 scale=2x2 tilt=20x-10`. iOS sets the layer's `anchorPoint` and one `CATransform3D`, keeping the frame through the bounds and centre; Android sets `scaleX`/`Y`, `rotation`, `rotationX`/`Y`, `cameraDistance` and the pivot, which follows the frame, and draws a view's shadow through the same matrix. Neither allocates for a change.

## 3. Text and native control sizes

Layout never guesses a size it can't compute in Vex. It asks the platform layer through one interface, which each backend implements (U-213 headless, U-303 iOS, U-403 Android):

```swift
pub struct TextRequest {
    pub text: string
    pub font: Font
    pub lineLimit: int? = nil
    pub width: float? = nil
}

pub struct TextMetrics {
    pub let size: Size
    pub let firstBaseline: float
    pub let lastBaseline: float
    pub let lineCount: int
}

/// Measures what layout can't compute itself, with the platform's own text layout and controls.
pub interface Measurer {
    fn text(request: TextRequest) -> TextMetrics
    /// [props] holds only the size-affecting properties of [kind].
    fn control(kind: NativeKind, props: [Prop: PlatformValue], proposal: Proposal) -> Measured
}
```

- **Text** is measured from a description, not a view: the string, the resolved font (after text scale, U-501), the line limit and the width to wrap at, or `nil` for one line per paragraph. The platform breaks lines with its own line breaker and returns the width of the widest line, so wrapped text hugs its lines. Mixed styles (U-502) add runs to `TextRequest` later. iOS and Android must return what `UILabel` and `TextView` draw at that width; U-303 and U-403 test this against the native views.
- **Native controls** (`Toggle`, `Slider`, a `Button`'s chrome, a `TextField`) are measured from a description too: the native kind and its size-affecting properties (those `ops.inc` marks as affecting layout), which the backend applies to an off-screen sizing instance (U-108). A control created in the same frame is measured before it exists, and the frame still needs only one commit. Answers are cached by kind and properties until a size-affecting property changes.
- **The headless backend** uses fixed metrics so that frames in tests are whole numbers and identical on every machine: each character advances half the font size, a line is 1.25 times the font size, the first baseline sits one font size below the top, and lines break at spaces, and, as on a platform, a text is never wider than the width offered: a word longer than the width answers with the width. With the headless body font of 16, "Buy milk" is 64 × 20. Controls have fixed sizes from a table (a `Toggle` is 51 × 31).

Text measurements are cached in Vex, keyed by request, so a repeated string never crosses into the platform twice. One width-independent shortcut keeps the cache small while resizing: once a text's ideal width is known, any request at that width or more returns the ideal answer. A request answered with one line narrower than its width gives the ideal too; one exactly as wide is not reused, since platforms answer a line cut to the width offered, such as any text at width zero, with that width. The cache holds 4,096 entries per window, least recently used out first, and is cleared when the text scale, the locale or the registered fonts change. Answers are rounded up to the pixel grid, so a measured text never truncates after rounding.

## 4. Right-to-left

Every layout computes in leading-based coordinates: `x` grows from the leading edge. When a node places its children, it converts each child's `x` to physical coordinates using the layout direction from the environment (U-208):

```swift
fn physicalX(x: float, width: float, parentWidth: float, direction: LayoutDirection) -> float =>
    match direction {
        leftToRight => x
        rightToLeft => parentWidth - x - width
    }
```

The conversion is relative to the parent, so a subtree that forces one direction (`.layoutDirection(.leftToRight)` around a phone number) lays out correctly inside one that goes the other way. Built-in and custom layouts, padding, alignment, offsets and safe-area edges all flip without code of their own. The platform layer sets each native view's own direction too, so text alignment and native controls follow. Directional images and gestures are U-809's.

## 5. Safe areas, the keyboard and scrolling

The environment carries the window's `safeArea: EdgeInsets` and the keyboard's overlap from the bottom (U-306, U-405). The window proposes its content the safe region, the window's size less the insets, with the bottom inset being the larger of the system inset and the keyboard's overlap. The window then places its content like a `Stack` with `.center` alignment.

A screen of a `NavigationStack` is a region of its own: its size and safe area come from the platform ([navigation](navigation.md), Screen geometry), its content is laid out inside that safe area as the window's is, and views inside it that reach past the safe region, such as a background ignoring it or a scroll view, reach the screen's edges, under its bar, rather than the window's.

`.ignoresSafeArea(edges:)` lets a background reach the screen edges: after placement, on each listed edge where the view's frame touches the safe region's boundary, the frame grows to the window's edge. It changes no other frame, so a full-bleed background behind a column doesn't move the column. `.ignoresKeyboard()` on the root of a window, sheet or navigation destination lays it out as if the keyboard were hidden; elsewhere it has no effect.

**`ScrollView`** proposes `nil` on its scrolling axes and its own proposal on the other, so its content takes its ideal length there; it fills its proposal on every axis and hands its content's size to the platform as the content size. Its children are stacked along the scrolling axis with no spacing; a `Column` inside gives spacing and alignment. A `Spacer` or `.flex()` along a scrolling axis gets nothing, and a scroll view proposed `nil` on its own scrolling axis (one vertical scroll view inside another) is a debug error. A scroll view that touches a safe edge on its scrolling axis extends under the bars and passes the inset to its content as a content inset, so content scrolls under the bars and rests inside the safe region; the keyboard's overlap is added the same way (U-518).

**`SizeReader`** gives its content the size it is offered, for layouts that change shape with the width (U-520). It fills its proposal, and its `content` closure runs during the layout pass, building its subtree there and then; it runs again only when the proposal changes, at most once per frame. A proposal of `nil` on an axis is passed as 0 with a debug warning.

```swift
SizeReader { size in
    return if size.width >= 600 { TwoPanes() } else { Detail() }
}
```

## 6. Pixel rounding and coordinates

Layout works in unrounded `float` points (iOS) or dp (Android). In the place pass each node also knows its position in the window; there, each frame's edges, not its size, are rounded to the device pixel grid (`displayScale` from the environment, such as 3), so neighbours never overlap or leave a gap. Frames are then made relative to their nearest native ancestor, and in physical coordinates (top-left origin, `y` down).

What the platform layer receives per native view is a `Rect` in points or dp, relative to its native parent, already on the pixel grid. iOS sets it as the view's frame; Android multiplies by the density and rounds, which is exact because the edges are already whole pixels. Only frames that changed since the last frame are sent.

## 7. Custom layouts

Apps and packages can write their own layouts, and the built-in ones are written the same way, which keeps the interface honest. A layout is a view with children that answers the measure and place questions for them:

```swift
pub interface LayoutChild {
    get grow -> float
    get priority -> int
    fn measure(proposal: Proposal) -> Measured
    fn place(frame: Rect)
}

pub interface Layout: View {
    get children -> [View]
    fn measure(proposal: Proposal, children: [LayoutChild]) -> Measured
    fn place(size: Size, children: [LayoutChild])
}
```

The engine measures a custom layout through these two methods only; the built-in layouts implement the same methods. A `LayoutChild` is the engine's handle on one child: measuring through it hits the child's cache, and `place` takes a frame relative to the layout's top-leading corner, in leading-based coordinates, so a custom layout gets right-to-left, rounding and safe areas for free. A flow layout that wraps tags onto new lines:

```swift
import "vex:math"

struct Flow: Layout {
    spacing: float = 8
    children: [View]

    fn body() -> View => self

    fn measure(proposal: Proposal, children: [LayoutChild]) -> Measured {
        let frames = arrange(proposal.width ?? float.infinity, children)
        var size = Size(width: 0, height: 0)
        for f in frames {
            size.width = math.max(size.width, f.origin.x + f.size.width)
            size.height = math.max(size.height, f.origin.y + f.size.height)
        }
        return Measured(size: size)
    }

    fn place(size: Size, children: [LayoutChild]) {
        for i, f in arrange(size.width, children) {
            children[i].place(f)
        }
    }

    fn arrange(width: float, children: [LayoutChild]) -> [Rect] {
        var frames: [Rect] = []
        var x = 0.0
        var y = 0.0
        var line = 0.0
        for c in children {
            let s = c.measure(Proposal()).size
            if x > 0 && x + s.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.push(Rect(origin: Point(x: x, y: y), size: s))
            x += s.width + spacing
            line = math.max(line, s.height)
        }
        return frames
    }
}

Flow(spacing: 6) {
    for tag in tags { Chip(tag) }
}
```

**Proposal:** `Layout` is public in 1.0, with exactly these members. Not in 1.0: per-child values read by a custom layout (other than `grow` and `priority`), a cache owned by the layout, and custom alignment guides. All three can be added later without breaking this interface. The alternative, keeping custom layouts private until after 1.0, would leave apps with `SizeReader` as their only escape, which re-runs builds during layout and is slower for the same result.

## 8. Performance and testing

Targets, measured by the benchmarks of U-220 and compared with their baseline in CI ([testing](testing.md#baseline)):

| Case | Mid-range phone (iPhone 12, Pixel 6a) | Headless on a Mac |
|---|---|---|
| Relayout of 1,000 dirty views, text cached | ≤ 2 ms | ≤ 0.5 ms |
| One text changed in a tree of 1,000 views | ≤ 0.1 ms | ≤ 0.02 ms |
| One text changed in a tree of 10,000 views | ≤ 0.3 ms | ≤ 0.05 ms |
| First layout of 1,000 views, text not cached | ≤ 8 ms | ≤ 2 ms |

Memory: 976 bytes per layout node, cache included, measured for a leaf in debug and release builds as the `allocatedBytes` of making it (12 objects, the four cache slots included). Filling the cache and a cache hit allocate nothing.

The headless backend is a backend like the others: it receives the same patch operations and frames, and prints its native tree with each frame. Window size, safe area, scale, direction and text scale are set per test, and the defaults are a 390 × 844 window, a safe area of 47 at the top and 34 at the bottom, scale 1 and left-to-right. This view:

```swift
Column(spacing: 8, alignment: .leading) {
    Text("Buy milk")
    Text("Due tomorrow")
}
.padding(16)
.fill(alignment: .topLeading)
```

prints as follows, and the same test run right-to-left gives `310,63` and `278,91`:

```
window 390x844 scale 1 ltr safe 47,0,34,0
  label (Text) "Buy milk" 16,63 64x20
  label (Text) "Due tomorrow" 16,91 96x20
```

Each line gives the native kind, the view type that produced it and the frame. The column, padding and fill have no native view, so both labels sit directly in the window.

Snapshot tests (U-218) compare this text with a stored file; the view tester (U-217) also gives `frame(of:)` in window coordinates for targeted checks. The same suites run on iOS and Android with real metrics, where they check relations (aligned, no overlap, within the safe area) rather than exact numbers.

## 9. Public API

Views, in `package:ui`:

| View | Fields, in order |
|---|---|
| `Column` | `spacing: float = 0`, `alignment: HorizontalAlignment = .center`, `children: [View]` |
| `Row` | `spacing: float = 0`, `alignment: VerticalAlignment = .center`, `children: [View]` |
| `Stack` | `alignment: Alignment = .center`, `children: [View]` |
| `Spacer` | `minLength: float = 0` |
| `Grid` | `columns: GridColumns`, `spacing: float = 0`, `rowSpacing: float? = nil` (same as `spacing` when `nil`), `alignment: Alignment = .center`, `children: [View]` |
| `Wrap` | `axis: Axis = .horizontal`, `spacing: float = 0`, `runSpacing: float = 0`, `alignment: WrapAlignment = .start`, `runAlignment: WrapAlignment = .start`, `crossAlignment: WrapCrossAlignment = .start`, `children: [View]` |
| `ScrollView` | `axes: Axes = .vertical`, `showsIndicators: bool = true`, `children: [View]` |
| `SizeReader` | `content: fn(Size) -> View` |

Modifiers, all methods of `extension View` returning `View`:

| Modifier | Parameters |
|---|---|
| `padding` | `length: float = 16` |
| `paddingAxes` | `horizontal: float = 0`, `vertical: float = 0` |
| `paddingEdges` | `top: float = 0`, `leading: float = 0`, `bottom: float = 0`, `trailing: float = 0` |
| `frame` | `width: float? = nil`, `height: float? = nil`, `alignment: Alignment = .center` |
| `frameLimits` | `minWidth`, `maxWidth`, `minHeight`, `maxHeight`, each `float? = nil`; `alignment: Alignment = .center` |
| `fill` | `axes: Axes = .both`, `alignment: Alignment = .center` |
| `fixedSize` | `axes: Axes = .both` |
| `aspectRatio` | `ratio: float`, `mode: ContentMode = .fit` |
| `flex` | `grow: float = 1` |
| `layoutPriority` | `priority: int` |
| `offset` | `x: float = 0`, `y: float = 0` |
| `scaleEffect` | `scale: float = 1` (positional), `x: float = 1`, `y: float = 1`, `anchor: UnitPoint = .center`; draws scale × x by scale × y |
| `rotationEffect` | `degrees: float`, `anchor: UnitPoint = .center` |
| `rotation3DEffect` | `x: float = 0`, `y: float = 0` (degrees), `anchor: UnitPoint = .center`, `perspective: float = 1000` |
| `scaledToFit`, `scaledToFill` | `alignment: Alignment = .center` |
| `quarterTurns` | `turns: int` |
| `ignoresSafeArea` | `edges: Set<Edge> = [.top, .leading, .bottom, .trailing]` |
| `ignoresKeyboard` | none |
| `layoutDirection` | `direction: LayoutDirection` |

Enums: `HorizontalAlignment` (`leading`, `center`, `trailing`); `VerticalAlignment` (`top`, `center`, `bottom`, `firstBaseline`, `lastBaseline`); `Alignment` (`topLeading`, `top`, `topTrailing`, `leading`, `center`, `trailing`, `bottomLeading`, `bottom`, `bottomTrailing`, with getters `horizontal` and `vertical`); `Axes` (`horizontal`, `vertical`, `both`); `Edge` (`top`, `leading`, `bottom`, `trailing`); `ContentMode` (`fit`, `fill`), shared with `Image` (U-526); `LayoutDirection` (`leftToRight`, `rightToLeft`); `GridColumns` (`fixed(count: int)`, `adaptive(minWidth: float)`); `Axis` (`horizontal`, `vertical`), for what runs along exactly one axis, such as a `Wrap`, where `Axes` is for what can act along both, such as a `ScrollView`; `WrapAlignment` (`start`, `center`, `end`, `spaceBetween`, `spaceAround`, `spaceEvenly`); `WrapCrossAlignment` (`start`, `center`, `end`), `@nonExhaustive` so a baseline case can be added later. Structs, with `let` fields and stored by value: `Size`, `Point`, `Rect`, `EdgeInsets`, `Proposal`, `Measured`, and `UnitPoint` (`x`, `y` as fractions from the top-leading corner, with presets `topLeading` through `bottomTrailing` named as `Alignment`'s cases). For package authors: `Layout`, `LayoutChild`, and for backends `Measurer`, `TextRequest`, `TextMetrics`.

`GridColumns` is an enum rather than two `Grid` forms because the column rule is data an app computes, from a `SizeReader` for example. `frame` and `frameLimits` are separate because a fixed length and a range fight when given together. In use:

```swift
Row(spacing: 12, alignment: .firstBaseline) {
    Text(task.title).flex()
    Text("Tomorrow").layoutPriority(1)
}
.paddingAxes(horizontal: 16, vertical: 8)

Grid(columns: .adaptive(minWidth: 160), spacing: 12) {
    for project in projects { ProjectCard(project) }
}

Stack(alignment: .bottomTrailing) {
    Avatar(user).frame(width: 48, height: 48)
    Badge(count).offset(x: 4, y: 4)
}
```

## Parity

Every layout capability the leading cross-platform framework offers, compared by what an app can do rather than by name. Everything here is computed in the core, so nothing depends on a platform. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason.

| Capability | Status | Notes |
|---|---|---|
| Rows and columns: spacing, cross alignment, baselines | have | `Row`, `Column` |
| Space between, around and evenly; packing at the start, centre or end | have | `Spacer`s |
| Children sharing the free space by weight | have | `flex`, `layoutPriority` |
| Children stretched to the tallest or widest sibling | missing U-568 | a stretch alignment, measured from the siblings' sizes |
| A stack whose axis is data, keeping its children's state when it flips | missing U-568 | |
| Reversed order | have | reverse the children |
| Overlapping children, aligned or pinned to edges | have | `Stack`, `paddingEdges`, `offset` |
| A stack showing one child and keeping the others alive | missing U-568 | the others kept in the tree and hidden |
| Wrapping children onto new lines (tags, chips) | have | `Wrap`: `spacing`, `runSpacing` |
| Wrap: alignment along a run (start, centre, end, space between, around, evenly) | have | `alignment` |
| Wrap: alignment of the runs across the wrap | have | `runAlignment` |
| Wrap: alignment of a child within its run | have | `crossAlignment` |
| Wrap: rows or columns | have | `axis` |
| Wrap: text direction | have | follows the layout direction, as every layout does |
| Wrap: runs stacked from the bottom up | deferred, not for 1.0 | rare; rows from the top with the children reversed covers most uses |
| Wrap: clipping its children | have | `clipShape` on the wrap |
| Columns of different widths, cells spanning columns (tables) | missing U-567 | |
| Fixed, minimum and maximum sizes; filling the offered space | have | `frame`, `frameLimits`, `fill` |
| Ignoring the offered size (ideal size) | have | `fixedSize` |
| Aspect ratio | have | |
| A fraction of the parent's size | have | `SizeReader` |
| Scaling a child to fit or to fill | have | `scaledToFit(alignment:)`, `scaledToFill(alignment:)` |
| Scaling only down, stretching, or matching one side | deferred, not for 1.0 | left out of U-540's approved API; the same layout with another scale rule |
| Transforms (scale, rotation, rotation in depth, anchor) | have | a transform never changes layout: the view keeps the frame layout gave it, neighbours don't move, and hit testing follows the transformed shape. Quarter-turn rotation and fitting are the layouts that do change sizes |
| Rotating layout by quarter turns | have | `quarterTurns(n)` |
| Padding, directional insets, right-to-left | have | |
| Safe areas and the keyboard | have | |
| Reading the offered size | have | `SizeReader` |
| Custom layouts | have | the `Layout` interface |
| Views placed relative to another view (popovers, tooltips) | planned U-604 | sheets and popovers |

## Breaking changes

- **Geometry fields are `let`.** The fields of `Size`, `Point`, `Rect`, `EdgeInsets`, `Proposal`, `Measured` and `TextMetrics` changed from `var` to `let`, so that these structs are stored by value (section 1). Code that assigned a field after creation, such as `rect.origin = p` or `insets.top += 8`, no longer compiles; it makes a new value instead: `Rect(origin: p, size: rect.size)`. Reading the fields, creating the values and comparing them with `==` are unchanged.

## Language features used

- Structs with defaults and `Equatable`; optionals for "no limit" proposals and limits.
- Structs stored by value (all fields `let`, no interfaces besides `Equatable`, at most 64 bytes, never compared with `===`), for the geometry types, so layout passes don't allocate them.
- Enums with and without values, `.case` shorthand, getters on enums, `match` with alternatives.
- Interfaces with getters met by stored fields, interfaces extending interfaces (`Layout: View`), interface values in lists.
- `extension View` for modifiers; `Set<Edge>` with a list-literal default.
- Builder blocks for children, trailing blocks for `SizeReader`, closures, `if` as a value.
- Maps with `Hashable` struct keys for the text cache, `vex:math`.

## Language features missing

- **Hashing optionals (V-198).** `float?` and `int?` can't be hashed, so a struct with an optional field can't list `Hashable` ("field 'width' is float?, which can't be hashed, so TextRequest can't be Hashable"), and `hash(width)` on one is rejected too. The text cache is keyed by `TextRequest`, whose `width` and `lineLimit` are optional by design; the only ways round it are sentinels, which the conventions forbid.
- **Enum cases without values allocate.** Making a case of an enum without values, such as `Axis.vertical` or the `.horizontal` that `Axis.cross` returns, allocates an object each time, while passing or matching one already made doesn't. Layout loops work out such values once before the loop, but each `arrange(.vertical, ...)` of a column still allocates one. Stored by value like the structs above, they would cost nothing.
