# Painting

Status: approved (2026-12-10) by the head of development, with the decisions in section 15. PF6; U-542, U-543, P3d.9; the drawing layer under PS.3 (sprites) and PS.4 (text on a circle, drop caps). Builds on [animation](animation.md) (F1), the [style system](style-system.md) (F4) and [controllers and the extensible op table](controllers.md) (F5), section 4 of which fixes how a drawn view is registered, repainted and released; this doc designs what it draws and how each platform draws it.

Vex UI shows native views, so until now there has been nothing to draw into: `Shape` draws four outlines, gradients fill backgrounds, and everything else is a native control. Apps need more: a progress ring with dashes, a chart, a timeline with ticks and markers, a cut-out overlay, a card blurred over a photo, a burst of particles, a title set around a circle. This doc adds a view whose content Vex code records as a display list, the paths, clips, blend modes, masks, blurs and shaders it needs, a mesh and sprite path for drawing thousands of things per frame, and the rules that keep all of it inside the [performance](performance.md) budgets. Choices open for review are marked **Proposal**.

## 1. Principles

1. **Recorded once, replayed natively.** A canvas's drawing is recorded in Vex into a compact display list, sent when it changes, and kept by the platform: a layer's backing store on iOS, a `RenderNode` on Android. A canvas whose inputs didn't change costs nothing, in Vex or natively, in any frame.
2. **Each canvas is its own layer.** A canvas is one native view, so it is the repaint boundary: redrawing it never redraws its neighbours, and moving, fading or scrolling it never redraws it. Splitting a drawing into a still part and a moving part is two canvases in a `Stack`.
3. **Invalidated by inputs, not by frames.** A canvas re-records when its painter isn't equal to the last one, when a reactive value it read changes, when its size changes, or when its `PaintController` asks (F5). A dark-mode switch redraws natively from the colours already in the list, with no Vex work.
4. **Animate natively first.** A single path's trim, dash phase, colour and transform animate with F1's descriptors on the platform, so a progress ring that fills runs no Vex per frame. Only a drawing that is computed from time (particles, a waveform) records per frame, and then within a fixed budget.
5. **One API, full parity, two exact backends.** Every command draws the same on iOS and Android; where a platform can't, the row says so in the parity table (section 13) with the reason, and debug builds stop on use.

## 2. What exists today

| Piece | Where | Draws |
|---|---|---|
| `Shape` | `views/shape.vx`, kind `shape` | rectangle, rounded rectangle, circle, capsule; one fill (colour or gradient) and one stroke; F4 adds `ellipse` and per-corner `corners` |
| Gradients | `Color.linearGradient`, `radialGradient`, `angularGradient` (U-539) | backgrounds, shape fills, text |
| `.clipShape(Outline)` | `views/modifiers.vx` | clips to the four outlines with the layer's corner radius or the outline provider |
| `Image.colorBlend(color, mode)` | images | six blend modes of a colour over an image |
| `Image.tile` | images | tiling an image across its frame |

Nothing draws a path, clips to one, blends a view with what's behind it, masks, blurs, or draws per frame.

## 3. API

Signatures are approved. Names follow F5 section 4 (`Painter`, `PaintController`) with one change, made in the [controllers](controllers.md) and [style system](style-system.md) docs too: the view is `Canvas`, as PF3's virtual elements call it, and the recording context passed to painters is `PaintContext`.

### 3.1 The view

```swift
/// A view whose content [draw] records, repainted when what it read changes.
///
/// It takes the whole size offered on each axis, like [Shape], so it is
/// given a size with [View.frame], [View.fill] or a stack.
pub struct Canvas: Primitive {
    /// Records the drawing into the context, which knows the canvas's size.
    pub draw: fn(PaintContext)
    /// Repaints the canvas when told, without a rebuild.
    pub controller: PaintController? = nil
    /// Records the drawing again on each frame of this clock (F1), with the frame's time.
    pub clock: FrameClock? = nil
    /// Whether the drawing covers every pixel with opaque colour, which
    /// lets the platform skip blending what's behind it.
    pub opaque: bool = false

    /// Returns a canvas drawn by [painter], recorded again only when a
    /// painter not equal to it arrives.
    pub static fn painter(painter: Painter, controller: PaintController? = nil, clock: FrameClock? = nil, opaque: bool = false) -> Canvas
}

/// Draws content into a canvas the size of its view.
pub interface Painter: Equatable {
    /// Records the drawing into [c].
    fn paint(c: PaintContext)
}

pub extension View {
    /// Returns this view with [painter]'s drawing behind its content.
    fn paintBehind(painter: Painter) -> View
    /// Returns this view with [painter]'s drawing over its content.
    fn paintOver(painter: Painter) -> View
}
```

- **Two forms.** `Canvas { c in ... }` is the short form: its closure runs as a reader of its own (F5), so it records again when a value it read changes, and when its parent rebuilds; a recording equal byte for byte to the last isn't sent. `Canvas.painter(p)` skips recording entirely while the new painter equals the old one, which is the form for drawings in list rows and anything that rebuilds often.
- **`paintBehind` and `paintOver`** are a canvas placed behind or over the view, sized to it, in the same native container; they add a native view only where the view has none to fold into.
- **Lifetime.** The display list lives in the native view and is freed with it (F5). Images it uses are interned per session and reference counted by the lists that hold them.

### 3.2 The context

```swift
/// Where a painter records its drawing: figures, images, text, meshes and
/// sprites, under a stack of transforms, clips and layers.
pub struct PaintContext {
    /// The canvas's size in points.
    pub get size -> Size
    /// The style the canvas resolves colours with: the theme's palette,
    /// light or dark, and its control states when it asked for them.
    pub get style -> PaintStyle
    /// The frame being drawn when a clock drives the canvas, else nil.
    pub get time -> FrameTime?

    // Drawing
    pub fn fill(figure: Figure, paint: Paint)
    pub fn stroke(figure: Figure, stroke: Stroke, paint: Paint)
    /// Fills the whole clip with [paint].
    pub fn fillAll(paint: Paint)
    /// Draws [points] as dots, as segments between pairs, or as one line through them.
    pub fn points(points: [Point], mode: PointMode, stroke: Stroke, paint: Paint)
    /// Draws the [source] part of [image] scaled into [target].
    pub fn image(image: Image, target: Rect, source: Rect? = nil, paint: Paint = Paint())
    /// Draws [image] into [target], stretching only its centre [center] part.
    pub fn nineSlice(image: Image, center: Rect, target: Rect, paint: Paint = Paint())
    /// Draws the shadow [figure] casts at [elevation] points, as the platform draws a raised surface's.
    pub fn shadow(figure: Figure, color: Color, elevation: float, occluderOpaque: bool = false)
    /// Draws a recording made once and shared between canvases.
    pub fn recording(recording: Recording)

    // Text (section 3.7)
    pub fn text(text: string, look: TextLook, at: Point, anchor: UnitPoint = .topLeading, maxWidth: float? = nil)
    pub fn textAlong(text: string, look: TextLook, path: Path, offset: float = 0, align: TextAlign = .start, side: PathSide = .outside)
    pub fn measure(text: string, look: TextLook) -> TextMetrics

    // Meshes and sprites (section 3.6)
    pub fn vertices(mesh: Vertices, blend: BlendMode = .modulate, paint: Paint = Paint())
    pub fn sprites(image: Image, buffer: SpriteBuffer, blend: BlendMode = .modulate, sampling: Interpolation = .low)

    // State
    pub fn save()
    /// Saves and starts a layer that is composited back with [opacity], [blend] and [filter] at [restore].
    pub fn saveLayer(bounds: Rect? = nil, opacity: float = 1, blend: BlendMode = .sourceOver, filter: ImageFilter? = nil)
    pub fn restore()
    pub fn translate(dx: float, dy: float)
    pub fn scale(x: float, y: float)
    /// Rotates by [degrees], clockwise, about [around].
    pub fn rotate(degrees: float, around: Point = Point(x: 0, y: 0))
    pub fn skew(x: float, y: float)
    pub fn concat(transform: Transform)
    pub fn clip(figure: Figure, op: ClipOp = .intersect, antialias: bool = true)
}

/// What a canvas fills, strokes or clips to.
pub enum Figure: Equatable {
    rect(Rect)
    roundedRect(Rect, radii: CornerRadii, style: CornerStyle = .circular)
    /// A rounded rectangle cut out of a larger one, as a ring around a card.
    ring(outer: Figure, inner: Figure)
    oval(Rect)
    circle(center: Point, radius: float)
    /// Part of the oval in [rect], from [start] degrees clockwise from the
    /// trailing side, through [sweep] degrees; closed through the centre when [wedge].
    arc(Rect, start: float, sweep: float, wedge: bool = false)
    line(from: Point, to: Point)
    path(Path)
}

pub enum ClipOp { intersect, difference }
pub enum PointMode { points, lines, polygon }
```

- **No allocation while recording.** Each call encodes straight into the canvas's recording buffer in C memory, which the core reuses (F5); nothing is kept per command in Vex. What a painter allocates is its own arguments: a `Path`, a `Paint` with a gradient or a dash list. A painter that records per frame keeps those in fields or constants, and allocation tests hold it to 0.
- **Images** are `Image` values used as sources (an asset, bytes or a URL), decoded off the main thread by the backend's decoded cache and interned per session (F5); an image not decoded yet draws nothing, and the canvas redraws natively when it arrives, with no Vex work.
- **Balanced state.** `save`, `saveLayer` and `restore` must pair within one `paint`; debug builds stop at the end of `paint` naming the unbalanced call's line, release builds restore what is left.
- **Coordinates** are points, origin top-leading. In right-to-left layouts the canvas isn't mirrored: a drawing is a picture, and a painter that should mirror reads `c.style.direction`.

### 3.3 Paths

```swift
/// A shape made of straight and curved segments in one or more contours.
pub struct Path: Equatable, Hashable {
    pub init(fillRule: FillRule = .nonZero)

    pub fn move(to: Point)
    pub fn line(to: Point)
    /// A quadratic curve to [to] pulled toward [control].
    pub fn quad(to: Point, control: Point)
    /// A cubic curve to [to] pulled toward [control1] then [control2].
    pub fn cubic(to: Point, control1: Point, control2: Point)
    /// A conic section to [to] through [control] with [weight]; 1 is a parabola, below 1 an ellipse.
    pub fn conic(to: Point, control: Point, weight: float)
    /// Part of the oval in [rect], connected to the current point unless [startNewContour].
    pub fn arc(rect: Rect, start: float, sweep: float, startNewContour: bool = false)
    /// An elliptical arc from the current point to [to], with [radius] and [rotation] degrees,
    /// taking the larger or smaller way round, clockwise or not.
    pub fn arcTo(to: Point, radius: Size, rotation: float = 0, largeArc: bool = false, clockwise: bool = true)
    pub fn moveBy(dx: float, dy: float)
    pub fn lineBy(dx: float, dy: float)
    pub fn quadBy(dx: float, dy: float, controlDx: float, controlDy: float)
    pub fn cubicBy(dx: float, dy: float, c1dx: float, c1dy: float, c2dx: float, c2dy: float)
    pub fn close()

    pub fn addRect(rect: Rect)
    pub fn addRoundedRect(rect: Rect, radii: CornerRadii, style: CornerStyle = .circular)
    pub fn addOval(rect: Rect)
    pub fn addCircle(center: Point, radius: float)
    pub fn addPolygon(points: [Point], closed: bool = true)
    pub fn addPath(path: Path, transform: Transform = .identity)
    pub fn reset()

    /// Returns the path made by [op] of this path and [other].
    pub fn combined(other: Path, op: PathOp) -> Path
    pub fn transformed(transform: Transform) -> Path
    pub fn shifted(dx: float, dy: float) -> Path
    /// Returns the path's dashes: [intervals] alternate on and off lengths, starting [phase] in.
    pub fn dashed(intervals: [float], phase: float = 0) -> Path
    /// Returns the part from [start] to [end], fractions of the whole length.
    pub fn trimmed(start: float, end: float) -> Path

    pub get bounds -> Rect
    pub get isEmpty -> bool
    pub fn contains(point: Point) -> bool
    /// Returns the path's contours with their lengths, for positions along it.
    pub fn metrics() -> PathMetrics
}

pub enum FillRule { nonZero, evenOdd }
/// How two paths combine: what either covers, what both cover, the first
/// without the second, the second without the first, or what exactly one covers.
pub enum PathOp { union, intersect, difference, reverseDifference, xor }

/// The contours of a path, measured.
pub struct PathMetrics {
    pub get contours -> [Contour]
    pub get length -> float
}

/// One contour of a path, measured along its length.
pub struct Contour {
    pub get length -> float
    pub get isClosed -> bool
    /// Returns the point [distance] along the contour and the direction of
    /// travel there, in degrees clockwise from the trailing side.
    pub fn position(at: float) -> ContourPoint
    /// Returns the part from [start] to [end] points along the contour.
    pub fn extract(start: float, end: float, startWithMove: bool = true) -> Path
}
```

- **Geometry lives in Vex.** A path is its verbs and points in Vex memory; `bounds`, `contains`, `metrics`, `dashed`, `trimmed` and `transformed` are computed in Vex with the same code on every platform and headless, so a marker placed along a path lands on the same point everywhere. Curves are measured by adaptive subdivision to 0.05 points; arcs exactly.
- **Combined paths are resolved natively.** `combined` returns a path that holds both operands and the operation; it is drawn and clipped by the platform's own path operations (`CGPath` union, intersection, subtracting and symmetric difference on iOS 16 and later; `Path.op` on Android). In Vex, `contains` is exact (each operation is the same Boolean of its operands' `contains`), `bounds` is the operands' union or intersection, which is exact for `union` and an upper bound for the rest. `metrics()`, `dashed` and `trimmed` of a combined path come after 1.0, since they need the platform's resolved geometry back in Vex; in 1.0 they stop debug builds, and release builds measure the first operand.
- **Equality** is by verbs and points, so a painter holding a path compares cheaply, and `Outline.path(Path)` (section 11) is data an app can store.

### 3.4 Paint, strokes, blend modes and filters

```swift
/// How a figure is coloured: a colour or gradient, or an image shader;
/// how it meets what's below; and the filters on the way.
pub struct Paint: Equatable {
    /// The colour or gradient; a gradient's points are fractions of the
    /// figure's bounds, or of the canvas with [gradientSpace].
    pub color: Color = .label
    pub shader: Shader? = nil
    pub blend: BlendMode = .sourceOver
    pub opacity: float = 1
    pub antialias: bool = true
    /// Blurs the figure's edges by [radius] points, inside, outside or both.
    pub edgeBlur: EdgeBlur? = nil
    pub colorFilter: ColorFilter? = nil
    pub gradientSpace: GradientSpace = .figure
}

/// How a line is drawn along a figure.
pub struct Stroke: Equatable {
    pub width: float = 1
    pub cap: LineCap = .butt
    pub join: LineJoin = .miter
    pub miterLimit: float = 4
    /// On and off lengths, repeated along the line; empty for a solid line.
    pub dash: [float] = []
    pub dashPhase: float = 0
}

pub enum LineCap { butt, round, square }
pub enum LineJoin { miter, round, bevel }

/// What fills a figure besides a colour: an image, tiled or not.
pub enum Shader: Equatable {
    /// [image] drawn at [scale], from [origin], repeated along each axis by [tileX] and [tileY].
    image(Image, tileX: TileMode = .repeat, tileY: TileMode = .repeat, origin: Point = Point(x: 0, y: 0), scale: float = 1, sampling: Interpolation = .low)
}

/// What a gradient or image shader does past its edges: keep its edge
/// colour, repeat, repeat mirrored, or draw nothing.
pub enum TileMode { clamp, repeat, mirror, decal }

pub enum EdgeBlur { normal(radius: float), solid(radius: float), outer(radius: float), inner(radius: float) }

/// A change to every colour drawn: a 4x5 matrix, a colour blended in, or
/// the standard grayscale, saturation, brightness and contrast adjustments.
pub enum ColorFilter: Equatable {
    matrix([float])
    blend(Color, BlendMode)
    grayscale(amount: float)
    saturation(amount: float)
    brightness(amount: float)
    contrast(amount: float)
}

/// A filter on everything drawn into a layer, or on a view.
pub enum ImageFilter: Equatable {
    blur(radius: float, tile: TileMode = .decal)
    dilate(radius: float)
    erode(radius: float)
    color(ColorFilter)
    /// [outer] applied to the result of [inner].
    composed(outer: ImageFilter, inner: ImageFilter)
}
```

`BlendMode` is today's image blend enum, grown to the full set, shared by `Image.colorBlend`, `Paint.blend`, `saveLayer`, meshes and sprites; views take the subset in section 3.5. Its six existing cases keep their numbers:

```swift
@nonExhaustive
pub enum BlendMode {
    multiply, screen, overlay, darken, lighten, sourceAtop,          // today's
    clear, source, destination, sourceOver, destinationOver,
    sourceIn, destinationIn, sourceOut, destinationOut, destinationAtop, xor,
    plus, modulate, colorDodge, colorBurn, hardLight, softLight,
    difference, exclusion, hue, saturation, color, luminosity
}
```

### 3.5 Clips, masks, blend modes and blur on any view

```swift
pub extension View {
    /// Returns this view composited onto what's behind it with [mode], one of
    /// [ViewBlendMode]'s; every other mode is drawn inside a [Canvas].
    fn blendMode(mode: ViewBlendMode) -> View
    /// Returns this view shown only where [mask]'s pixels are opaque, by their alpha.
    fn mask(alignment: Alignment = .center, mask: fn() -> View) -> View
    /// Returns this view blurred by [radius] points.
    fn blur(radius: float, opaque: bool = false) -> View
    /// Returns this view over a blurred copy of what's behind it, tinted with [tint].
    fn backdropBlur(radius: float, tint: Color = .clear, saturation: float = 1) -> View
    /// Returns this view with every colour changed by [filter].
    fn colorFilter(filter: ColorFilter) -> View
}

/// The blend modes a view can be composited with on both platforms.
pub enum ViewBlendMode {
    /// Over what's behind it, by its alpha: the default.
    normal
    /// Shown only where [View.mask]'s content is opaque: destination-in.
    masked
    /// Shown only where [View.mask]'s content is clear: destination-out.
    maskedOut
}
```

- **Path clips** come through the existing `.clipShape(Outline)`, whose `Outline` gains `path(Path, reference: Size? = nil)` (section 11). With no `reference` the path is in the view's points; with one, it is drawn in a box of that size and scaled to the view's frame when the frame changes, natively, so a path made once fits any size and `Outline` stays an `Equatable` value. Combined paths clip (a rectangle minus a shape is a cut-out overlay); `clipShape` animates under F1 when the old and new paths have the same verbs (section 6).
- **`.mask`** takes any views; a mask that is a single `Shape` with a gradient fill takes a fast path on both platforms (section 6), which covers the common fading edge.
- **Blend modes on views are a subset.** iOS composites views in the render server and offers no public way to blend a view with what's behind it in any other mode (`CALayer.compositingFilter` isn't honoured on iOS), so views take `ViewBlendMode`: normal, and destination-in and destination-out through a mask layer. The full 29 modes, `colorBurn`, `luminosity` and `color` included, work inside a canvas: an image, a picture or a backdrop that must blend is drawn by the canvas (`c.image(…, paint: Paint(blend: .colorBurn))`), and `Image.colorBlend` keeps blending a colour into an image. Android could blend views in every mode, but takes the same subset so an app behaves alike on both. Slice 0 confirms the iOS limit on device.
- **`.blur` and `.backdropBlur`** are exact on Android 12 (API 31) and later and approximate or replaced below and on iOS where the platform can't; section 6 says exactly where.

### 3.6 Meshes and sprites

```swift
/// Triangles with a colour and an image coordinate per vertex.
pub struct Vertices: Equatable {
    pub init(mode: VertexMode, positions: [Point], colors: [Color] = [], textureCoordinates: [Point] = [], indices: [int] = [])
}

pub enum VertexMode { triangles, strip, fan }

/// Sprites drawn from one image in one call, kept in C memory and reused
/// across frames, so filling it allocates nothing.
pub struct SpriteBuffer {
    /// Creates a buffer for up to [capacity] sprites.
    pub init(capacity: int)
    pub fn clear()
    /// Adds the [source] part of the image, its [anchor] at [x], [y], scaled
    /// by [scale], rotated by [rotation] degrees, coloured with [color] by
    /// the draw's blend mode.
    @frameSafe
    pub fn add(source: Rect, x: float, y: float, scale: float = 1, rotation: float = 0, anchor: Point = Point(x: 0.5, y: 0.5), color: Color = .white)
    pub get count -> int
}
```

- **`vertices`** draws the triangles with the paint's shader (an image) sampled at the texture coordinates, blended with each vertex's colour by `blend`; with no shader, the colours alone, interpolated across each triangle.
- **`sprites`** is the many-things path: a particle burst, a starfield, a sprite-sheet animation. Each sprite is 32 bytes (source index or rectangle, position, scale, rotation, anchor, colour), copied into the patch buffer as one block. The sprite's colour is the blend's source and its image the destination: `.modulate` tints the image, `.sourceIn` paints the colour where the image is opaque, `.destinationIn` shows the image at the colour's alpha, which fades each sprite on its own.
- **A buffer filled in a painter that reads the clock** draws per frame (section 3.8). The buffer is the painter's field, so the painter compares equal from frame to frame and only the sprite data crosses.

### 3.7 Text in a canvas

```swift
/// A text's size as a canvas draws it, and where each character falls.
pub struct TextMetrics {
    pub get width -> float
    pub get height -> float
    pub get ascent -> float
    pub get descent -> float
    /// Each grapheme cluster's advance, in order.
    pub get advances -> [float]
}

pub enum PathSide { outside, inside, on }
```

- **`text`** draws a run with a `TextLook` (F4), laid out and drawn by the platform (Core Text on iOS, `StaticLayout` on Android), wrapped at `maxWidth`.
- **`measure`** answers from the core's text cache by description, as layout does today ([layout](layout.md)); the only new native work is the clusters' advances, measured once per description (section 7).
- **`textAlong`** is written in Vex on `measure` and `Contour.position`: each cluster is drawn centred on its point along the path and rotated to its direction, so a title set around a circle reads the same on every platform. It costs one draw per cluster, about 40 for a title.
- **Drop caps** are a text feature, not a drawing: PS.4 adds `Text.dropCap(lines:look:gap:)` to the [text and styling](text-and-styling.md) design, drawn by the label itself (iOS: a TextKit 2 label with an exclusion path; Android: `LeadingMarginSpan.LeadingMarginSpan2` on the first paragraph and the capital drawn in the label's `onDraw`). This doc only fixes the hook it needs: `measure` gives the capital's metrics to the label's layout code. PS.4 brings the API for approval.

### 3.8 Per-frame drawing and the clock

A canvas given a `FrameClock` (F1, section 3.10) records again on each of the clock's frames: the draw runs at the start of the frame, before the flush and the platform's traversal, with the frame's `FrameTime` in `c.time` (elapsed seconds, the delta, the present time), so positions are computed for the moment the frame is shown. A painter that reads `clockSeconds()` or an `AnimationController`'s `value` is a per-frame reader in the same way. A `PaintController` repaints on demand instead, for drawings fed from outside the reactive graph (an audio level from a platform callback). DevTools marks all three as per-frame work.

- **Only the canvas records.** A per-frame canvas re-records its own list; nothing else in the tree runs, and the platform redraws only that view.
- **Static and moving parts split.** A canvas whose list is mostly still and partly per frame keeps the still part in one canvas and the moving part in another, in a `Stack`: the still one costs nothing per frame.
- **Off screen, nothing.** A canvas on a covered screen, in a hidden tab, scrolled out of a list's bound rows or in a backgrounded app records nothing: F1's clock gets no frames there and resumes with its delta capped at 0.1 s.
- **The budget** is in section 8: 1,200 sprites at 120 Hz in 0.4 ms of Vex and 0 allocations.

### 3.9 Style values (F4)

- **Colours are recorded unresolved.** A semantic colour (`.accent`), a palette role (`c.style.colors.outline`) or a dynamic colour crosses as the same `color` or `dynamicColor` payload properties use, and the platform resolves it when it draws, so a light-to-dark switch redraws natively with no Vex work and no re-record. A `ByState<Color>` passed to a paint resolves against the canvas's control states when the canvas asked for them (`Canvas.painter(p).states(.pressedAndFocused)`, F4 section 7), one re-record per state change.
- **F4's value types are accepted as they are.** `BorderSide` is a stroke (`Stroke.from(side:)` maps `solid`, `dashed(length:gap:)` and `dotted(gap:)` to a width, a dash and a round cap); `Shadow` is `c.shadow` or an `edgeBlur` paint; `CornerRadii` and `CornerStyle` shape `roundedRect`; `TextLook` styles text.
- **Reads are tracked.** A painter that reads `c.style.colors.accent` re-records when the theme's accent changes, and not when another role does, by the same reading-is-depending rule as `body` ([environment](environment.md)).
- **Decorations fold** onto the canvas's native view like any other (F4 section 7): background, borders, clip and shadows are drawn around the list, which draws above the background and inside the clip.

### 3.10 Accessibility

A canvas is one native view with no children, so screen readers see one image or nothing. PF3 (semantics design, #220) gives a canvas virtual elements with `.accessibilityElements { … }`: each an `AccessibilityElement` with a key, a frame in the canvas, a label, a value, a role and actions; `UIAccessibilityElement`s on iOS and the backend's own `AccessibilityNodeProvider` on Android. This doc adds how their frames follow the drawing:

- **Frames update with layout and inputs, not per frame.** The elements block runs when the canvas is laid out at a new size or its painter's inputs change, and while a screen reader, test or driver reads the tree (PF3); a frame is in the canvas's coordinates, so the platform moves it with the view when the view moves, scrolls or animates, with no Vex work.
- **Per-frame drawings keep still elements.** A canvas that records every frame (particles, a waveform) doesn't run its elements block per frame: its elements change when the values they describe change (the selected range of a chart, not each sprite's position). Screen readers are told of a change with PF3's layout-changed notification, at most once per change.
- **Painters share geometry.** The same function that places a marker for drawing gives its frame, so drawing and focus rings agree; the call sites in section 4 show it.

## 4. Call sites

### A dashed progress ring

A `Shape` with a path, so its trim animates on the platform with no Vex per frame:

```swift
struct ProgressRing: View {
    progress: float
    fn body() -> View {
        return Stack {
            Shape(.path(ring, reference: box))
                .strokeStyle(.separator, Stroke(width: 6, cap: .round, dash: [2, 8]))
            Shape(.path(ring, reference: box))
                .strokeStyle(.accent, Stroke(width: 6, cap: .round))
                .trim(from: 0, to: progress)
                .animation(.smooth, value: progress)            // F1: strokeEnd on iOS, RenderThread on Android
        }
        .frame(width: 96, height: 96)
        .accessibilityLabel("Progress")
    }
}

let box = Size(width: 96, height: 96)
let ring = Path.ring(in: box, inset: 6)       // made once, scaled to the frame natively

pub extension Path {
    /// Returns a circle inset by [inset] in a [size] box, starting at the top, clockwise.
    static fn ring(in: Size, inset: float) -> Path {
        let p = Path()
        let r = min(in.width, in.height) / 2 - inset
        p.arc(rect: Rect(x: in.width / 2 - r, y: in.height / 2 - r, width: 2 * r, height: 2 * r), start: -90, sweep: 360, startNewContour: true)
        return p
    }
}
```

The same ring as a canvas, for a ring with ticks and labels drawn together:

```swift
struct Gauge: Painter {
    progress: float
    fn paint(c: PaintContext) {
        let ring = Path.ring(in: c.size, inset: 6)
        c.stroke(.path(ring), stroke: Stroke(width: 6, cap: .round, dash: [2, 8]), paint: Paint(color: .separator))
        c.stroke(.path(ring.trimmed(start: 0, end: progress)), stroke: Stroke(width: 6, cap: .round),
                 paint: Paint(color: Color.angularGradient(colors: [.accent, .hex(0x7C3AED)])))
    }
}

Canvas.painter(Gauge(progress: done.value)).frame(width: 96, height: 96)
```

### A masked and blurred card

```swift
// A rounded card with a notch cut from its top edge, made once.
let cardCutout = {
    let card = Path()
    card.addRoundedRect(rect: Rect(x: 0, y: 0, width: 320, height: 160), radii: CornerRadii.all(24))
    let notch = Path()
    notch.addCircle(center: Point(x: 160, y: 0), radius: 32)
    return card.combined(other: notch, op: .difference)
}()

Stack {
    Image("photos/canyon").resizable(mode: .fill)
    Column(alignment: .leading, spacing: 8) {
        Text("Canyon").font(.title)
        Text("Carved into red sandstone cliffs.").font(.body)
    }
    .padding(20)
    .backdropBlur(radius: 15, tint: Color.black.opacity(0.25))
    .clipShape(.path(cardCutout, reference: Size(width: 320, height: 160)))
}
.mask {
    Shape(.rectangle, fill: Color.linearGradient(colors: [.black, .black, .clear], stops: [0, 0.8, 1]))
}
```

### A 1,200-sprite particle field

The low-level form PS.3's helper is built on:

```swift
struct Burst: Painter {
    sim: Particles                // a heap struct: positions, velocities, ages, reused
    sheet: Image
    fn paint(c: PaintContext) {
        let t = c.time!           // the clock's frame: elapsed, delta, present time
        sim.step(by: t.delta)     // @frameSafe: no allocation
        sim.fill(sim.buffer)      // SpriteBuffer.add for each live particle
        c.sprites(image: sheet, buffer: sim.buffer, blend: .destinationIn)
    }
    // Equal while it's the same simulation, so a rebuild above doesn't restart it.
    fn ==(other: Burst) -> bool => sim === other.sim && sheet == other.sheet
}

struct Celebration: View {
    clock = FrameClock()                                   // F1: started with the view, kept across rebuilds
    sim = Particles(count: 1200, seed: 7, gravity: 900, lifetime: 1.6)   // owned like a controller (F5)
    fn body() -> View => Canvas.painter(Burst(sim: sim, sheet: Image("particles/sheet")), clock: clock)
        .accessibilityHidden()
}
```

Per frame this sends one `set instances` record of 38 KB (1,200 × 32 bytes), not the display list.

### Text on a circle

```swift
struct CircularTitle: Painter {
    title: string
    fn paint(c: PaintContext) {
        let r = min(c.size.width, c.size.height) / 2 - 12
        let circle = Path()
        circle.addCircle(center: Point(x: c.size.width / 2, y: c.size.height / 2), radius: r)
        c.textAlong(text: title.uppercased(), look: TextLook(font: Font(name: "Display", size: 18), color: .label),
                    path: circle, offset: 0, align: .center, side: .outside)
    }
}

Canvas.painter(CircularTitle(title: wonder.title))
    .frame(width: 220, height: 220)
    .keyframeLoop(duration: .ms(20000), tracks: [.rotation(keys: Key.evenly(values: [0, 360]))])   // F1: turns natively, never redrawn
    .accessibilityLabel(wonder.title)
```

### A timeline with virtual elements

```swift
Canvas.painter(Timeline(events: events, scale: scale.value, selected: selected.value))
    .accessibilityElements {
        events.map({ e in
            AccessibilityElement(key: e.id, frame: Timeline.markerFrame(e, scale.value), label: "{e.title}, {e.year}", role: .button)
                .action(.activate) { selected.value = e.id }
        })
    }
```

## 5. The display list

The recording that crosses as the `displayList` value kind (F5). It is the core's own grammar, versioned on its own, so a new draw command is a minor change to the list, not to the op table.

```text
header   u8 version, u8 flags (opaque, hasMesh, hasText), u16 reserved,
         u32 command bytes, u16 paths, u16 images, u16 instance slots, u16 reserved
paths    each: u8 fill rule, u8 kind (plain, combined), u16 verb count, u32 point count,
         verbs (u8 each), points (f32 x, y); a combined path: op, left index, right index
images   each: u32 interned image id (F5), the sampling
commands each: u8 op, u8 flags, u16 size in 4-byte words, payload
```

| Command | Payload |
|---|---|
| `save`, `restore` | none |
| `saveLayer` | bounds or none, opacity, blend, image filter |
| `transform` | 6 floats (affine) |
| `clip` | figure, op, antialias |
| `fill`, `stroke` | figure, paint, stroke |
| `fillAll`, `points` | paint; points, mode, stroke |
| `image`, `nineSlice` | image index, rectangles, paint |
| `shadow` | figure, colour, elevation, flags |
| `text` | string, look (the text cache's description), point, anchor, max width |
| `vertices` | mode, counts, positions, colours, texture coordinates, indices, blend, paint |
| `sprites` | image index, instance slot, blend, sampling |
| `recording` | shared recording id |

- **Floats are 32-bit** in the list (points don't need 64), colours are the existing colour payloads, so a semantic or dynamic colour resolves natively.
- **Unknown commands** are skipped by size in release builds and stop debug builds, as unknown records do ([architecture](architecture.md), Errors).
- **Instance slots** name dynamic data held outside the list: the `instances` property carries each slot's bytes (a sprite buffer, a mesh's positions), so a frame that only moves sprites sends that property and leaves the list as it is.
- **Shared recordings.** A `Recording` made once (`Recording.make(size:) { c in … }`) is sent once per session with the core op `recording` and referenced by id from any list; its use count is kept by the core and the native side drops it with `dropRecording` when no list holds it. Three hundred rows with the same chevron or the same tick ruler send it once.
- **Equal recordings aren't sent.** The core keeps the last list per canvas and compares bytes before sending (F5); a re-record that produced the same bytes costs the recording and a `memcmp`.
- **Headless** prints the list one command per line (section 10).

## 6. Native strategy

### iOS: Core Graphics for recorded drawings, shape layers for single paths, Metal for meshes and sprites

**Recommendation.** Three backings chosen per drawing by the backend, invisible to the app:

1. **Recorded canvases** draw with Core Graphics into the layer's backing store: `VXUICanvasView`'s layer replays the list in `drawInContext:` when the list or the size changes, with `drawsAsynchronously = YES`, so the main thread only records the Core Graphics calls and the rasterising runs on Core Animation's render queue. Core Graphics covers every command: all 29 blend modes (`CGBlendMode`, `kCGBlendModePlusLighter` for `plus`; `modulate` as `multiply` inside a transparency layer, exact for opaque destinations and checked by pixel tests for the rest), path operations through `CGPath`'s Boolean methods (iOS 16, below our floor of 18), dashes (`CGContextSetLineDash`), clips with either fill rule, gradients (`CGContextDrawLinearGradient`, radial with focal points; `repeat` and `mirror` by expanding stops across the clip), image shaders (`CGPattern`, mirrored tiles from a flipped 2x2 cell made once), nine-slice, shadows (`CGContextSetShadowWithColor`), edge blur (a shadow of the figure drawn off the clip), layers (`CGContextBeginTransparencyLayer`), text (Core Text), colour filters on images (Core Image, at record time). The backing store is then a still texture: compositing, scrolling and animating it costs no app work.
2. **A `Shape` with a path** stays a `CAShapeLayer` (as `Shape` is today), with `lineDashPattern`, `lineDashPhase`, `strokeStart`, `strokeEnd`, `lineCap`, `lineJoin` and `fillRule`. F1 animates `strokeEnd`, `strokeStart`, `lineDashPhase`, colours and `path` (between paths of the same verbs) in the render server, a separate process, with no app work at all. F5's plan to map path-only canvases to shape layers is kept as an optimisation for lists of at most 8 path draws with no blend, clip or text.
3. **Meshes and sprites** draw with Metal into a `CAMetalLayer` sublayer of the canvas, one per run of mesh commands: one pipeline of textured, vertex-coloured triangles, one instanced draw per `sprites` call from a triple-buffered `MTLBuffer` the instance bytes are copied into, and one draw per `vertices` call. Core Graphics has no per-vertex colour mesh and can't draw a thousand sprites a frame inside the budget, and it's the only part of a drawing that needs a GPU program, so this is the whole of the Metal code: one vertex and one fragment function, compiled into the package's metallib, the device and pipeline made on first use.

Numbers behind the choice, per frame at 120 Hz on an iPhone of the A16 class, estimated from the platform's published costs and to be measured in slice 0 before anything else is built:

| Way to draw 1,200 moving sprites | Main thread | Other cost | Verdict |
|---|---|---|---|
| Core Graphics, redrawn per frame | 3 to 6 ms of recording and drawing | a full-screen backing store (14 MB at 3x) uploaded per frame | over budget |
| 1,200 `CALayer`s with `contentsRect`, positions set per frame | 1.5 to 3 ms of property sets, plus a commit of 1,200 changed layers, 2 to 4 ms | render server work grows with layers | over the 4.2 ms main-thread budget |
| `CAEmitterLayer` | 0 | runs in the render server | no per-frame logic, no exact positions, no colour per sprite from the app; not the general path |
| Metal instanced quads in a `CAMetalLayer` | 0.1 to 0.2 ms to copy 38 KB and encode one draw | under 0.5 ms of GPU | **chosen** |

For still drawings the comparison runs the other way: a 300 by 300 point ring with ticks re-recorded on an input change costs about 0.05 ms of main-thread recording with `drawsAsynchronously`, and nothing after; Metal would need its own path tessellation, text and blur, which is a drawing engine and against the principles in the [architecture](architecture.md). A drawing with no mesh commands never creates a Metal layer.

**Segments.** A list with mesh commands is split by the backend into runs, each its own sublayer in order: Core Graphics, Metal, Core Graphics. A `saveLayer` with a blend other than `sourceOver`, or a blend mode on a draw, can't reach pixels in another segment; the recorder knows which commands are meshes and stops debug builds with "a blend across a mesh boundary isn't supported on iOS; draw the mesh in its own canvas" (decided: a debug error; drawing a whole canvas in Metal would need tessellation and text there). Android has no such limit, but the check runs on every backend so headless catches it.

**View modifiers on iOS:**

| Modifier | Mapping | Cost |
|---|---|---|
| `.clipShape(.path)` | a `CAShapeLayer` mask on the view's layer, path from the size | an offscreen pass in frames where the content under it changes; still content is cached by Core Animation. P4's offscreen gate counts it, and DevTools marks the view |
| `.mask { }` | `UIView.mask` set to the mask's native view; a single gradient `Shape` becomes a `CAGradientLayer` mask | as above |
| `.blendMode` | `normal`: nothing; `masked`: the mask's layer as `layer.mask`; `maskedOut`: the mask's content drawn into the mask layer's contents with its alpha inverted, again only when the mask changes | as `.mask` |
| `.backdropBlur` | `UIVisualEffectView` with `UIBlurEffect(style: .regular)`, its strength set by a paused `UIViewPropertyAnimator` that animates the effect from nil, at `fractionComplete` = the radius mapped as below; the tint is a subview with the colour. No private API (no `CABackdropLayer`) | the render server's own blur, no app work |
| `.blur` on an `Image` | the decoded image blurred off the main thread with vImage (three box passes, matching a Gaussian of the radius to within 3%), cached in the decoded cache by source and radius | once per image and radius |
| `.blur` on other views | a snapshot of the view (`drawViewHierarchyInRect:`), blurred with vImage and cached, shown in place of the view; taken again only in a frame whose records changed something inside it, never per frame: an animation inside is shown at its end state while blurred, and a scroll inside doesn't refresh it | 1 to 2 ms per change for a card; 0 in other frames |
| `.colorFilter` | images and canvases only: the filter applied at decode or record time; on other views it stops debug builds (parity table) | once |

**The backdrop radius on iOS.** `radius` means the same on both platforms: a Gaussian blur whose standard deviation is half the radius, in points. Android applies it exactly with `RenderEffect.createBlurEffect`, converted to pixels. On iOS the effect's strength is `fractionComplete` from 0 to 1, whose full strength blurs at about 30 points (measured per device class in slice 0, never assumed). Slice 0 measures the edge spread, the distance over which a sharp black-to-white edge goes from 10% to 90%, at 9 fractions on the simulator and the reference iPhone, and the backend keeps the result as a monotonic table; `radius` is mapped through its inverse. The tolerance is part of the contract: for radii from 2 to 30 points the iOS edge spread is within 20% of Android's for the same radius; above full strength iOS clamps, and debug builds warn once. The mapping is animatable: under an F1 animation the backend steps `fractionComplete` from its own display link with no Vex work, as Android steps the effect's radius from an animator.

### Android: a `RenderNode` per canvas, recorded only on change

1. **`VexCanvasView`**, a plain `View`, keeps one `RenderNode` (API 29) for its list. When the list or the size changes the backend records it with `RenderNode.beginRecording()`, replaying the commands onto the `RecordingCanvas`; `onDraw` is one `canvas.drawRenderNode(node)`. RenderThread replays the recorded node on the GPU every frame it is drawn, without the UI thread, so a still canvas costs nothing after its recording.
2. **Commands map one to one** onto `android.graphics`: `Path` with `Path.FillType` and `Path.op` for combined paths, `DashPathEffect`, `Paint.Cap` and `Paint.Join`, `Canvas.clipPath`, `clipOutPath` (API 26) for `difference`, `saveLayer` with a `Paint` carrying alpha, blend and `RenderEffect`-free filters, `LinearGradient`, `RadialGradient` (focal points with the API 29 constructor), `SweepGradient`, `BitmapShader` with `Shader.TileMode` (`DECAL` from API 31; before it, a clamp shader inside a clip to the image's bounds), `BlurMaskFilter` for edge blur (drawn by the hardware pipeline since API 28), `ColorMatrixColorFilter` and `BlendModeColorFilter`, `drawVertices` with `Canvas.VertexMode` for meshes, `StaticLayout` for text.
3. **Blend modes** are `Paint.setBlendMode(BlendMode)`, API 29, which has all 29 modes and is our floor, so no fallback is needed; were the floor ever lowered, `PorterDuffXfermode` covers the Porter-Duff and separable modes and the four non-separable ones (`hue`, `saturation`, `color`, `luminosity`) would stop debug builds.
4. **Sprites** are one `drawVertices` call per `sprites` command, in a child `RenderNode` of their own: the backend writes 4 corners per sprite (position, scale, rotation and anchor applied in Kotlin over a `FloatBuffer` view of the instance bytes, which arrive in the patch buffer's direct `ByteBuffer` with no copy), 6 indices per sprite and a colour per corner, into arrays allocated once at the buffer's capacity, and draws them with the sheet's `BitmapShader`. Only that child node is recorded again per frame; the rest of the canvas keeps its node. One draw for 1,200 sprites against 1,200 `drawBitmap` calls: about 0.3 ms against 1 to 2 ms of recording, and one GPU draw against many. A `GLSurfaceView` or `TextureView` was rejected: another surface to compose and keep in step with the view tree, and a GL context per app.
5. **Text along a path** uses the same Vex placement as iOS, not `drawTextOnPath`, so both platforms match.

**View modifiers on Android:**

| Modifier | Mapping | Cost |
|---|---|---|
| `.clipShape(.path)` | the container clips in `dispatchDraw` with `clipPath`; on API 33 and later `Outline.setPath` with `clipToOutline`, so shadows follow the path | no offscreen pass |
| `.mask { }` | the masked container gets a compositing layer (`RenderNode.setUseCompositingLayer`), draws its children, then the mask's node with a `DST_IN` paint; a gradient mask is one `LinearGradient` rectangle drawn the same way | one GPU layer while masked |
| `.blendMode` | `masked` and `maskedOut`: the mask's node drawn over the children with a `DST_IN` or `DST_OUT` paint in a compositing layer, as `.mask` | one GPU layer |
| `.backdropBlur`, API 31 and later | the backdrop view records the views behind it within its bounds (their own `RenderNode`s, drawn with `drawRenderNode`, so nothing beneath re-records) into a node with `RenderEffect.createBlurEffect` and a colour filter for tint and saturation; recorded again only in frames where the backend applied a record to a view beneath or a scroll view beneath moved | ≤ 1 ms of UI thread in such frames, 0 otherwise; the blur on RenderThread's GPU |
| `.backdropBlur`, API 29 and 30 | a translucent fill of the tint at 85% opacity, as U-543 specifies, with no blur | none |
| `.blur`, API 31 and later | `View.setRenderEffect(createBlurEffect(r, r, DECAL))`, exact | GPU per frame drawn |
| `.blur`, API 29 and 30 | images: blurred at decode in the JNI half (three box passes); other views: the view drawn into a quarter-size bitmap, blurred the same way, refreshed when anything inside changes | once per change |
| `.colorFilter` | the view's layer paint's `ColorFilter` (`setLayerPaint` on a hardware layer) | one GPU layer |

### Headless

The headless backend keeps the decoded list on the node and prints it; it doesn't rasterise. Vex-side geometry (`metrics`, `contains`, `bounds`, `trimmed`, `textAlong` placement) is the same code on every backend, so headless tests check positions exactly, and pixels are checked on devices (section 10).

## 7. Op and ABI impact

Everything lands in the table F5 generates (numbers from position, ABI 3.0 in F5's slice 0); every entry below is appended, a minor change, unless marked.

| Addition | Kind | Notes |
|---|---|---|
| `canvas` native kind | kind | F5's `drawing`, renamed; no children |
| `displayList` | value kind | F5's; its grammar is section 5, with its own version byte |
| `path` | value kind | a fill rule, verbs and 32-bit points, or a combined path's tree; used by `Shape`, `clipPath` and the list's path table |
| `recording`, `dropRecording` | ops (core only) | a shared recording defined for the session and dropped |
| `displayList`, `instances`, `opaque` | properties on `canvas` | `instances` is bytes: per slot, a length and the data |
| `path`, `strokeCap`, `strokeJoin`, `miterLimit`, `dash`, `trimStart`, `trimEnd`, `fillRule` | properties on `shape` | `trimStart`, `trimEnd`, `dash` (its phase) and `path` join F1's animatable list (`VXUI_ANIMATABLE`) |
| `clipOutline` case `path` and `clipPath` | case and property, all view kinds | the path relative to the view's frame |
| `blendMode` cases | 23 cases appended to `blendMode` | the six existing cases keep their positions; `Image.colorBlend` takes all of them |
| `viewBlend` (enum: normal, masked, maskedOut), `mask`, `blur`, `backdropBlur`, `colorFilter` | properties, all view kinds | `mask` holds the id of the mask's native view, which the core creates as a child flagged as the mask and lays out over the view |
| `accessibilityElements` on `canvas` | property | PF3's, unchanged |
| Cluster advances | `vxui_backend` | `measure_text` fills an optional advances buffer when the core passes one; a change to a struct in `vxui.h`, so **major**: it ships with ABI 3.0, F5's slice 0, so no second major is needed |

- **Packages** can't add draw commands (F5 decision 4: the list is the core's grammar). A package that draws natively (a chart engine) registers a platform view; one that only adds a hint registers a named property on `canvas` through F5's package table.
- **Older backends** skip unknown properties and list commands by size in release builds; a canvas then draws what its backend knows.
- **Headless printout** (section 10) gains the list and the new properties.

## 8. Performance budget

At 120 Hz on the reference phones ([performance](performance.md), section 4); 60 Hz allows double. "Vex" is the flush: `paint`, encoding, the diff.

| Case | Vex per frame | Main thread per frame | Allocations |
|---|---|---|---|
| Canvas, nothing changed (any size, any command count) | **0** | **0**; the backing store or `RenderNode` is reused | 0 |
| Scrolling, moving or fading canvases, nothing read | **0** | 0 | 0 |
| Re-record on an input change, ≤ 200 commands | ≤ 0.2 ms, ≤ 1 µs per command | ≤ 0.3 ms of native recording (iOS records, the render queue rasterises; Android records the node) | 0 in the recorder; the new painter value if it isn't a value struct |
| Re-record, 500 commands (F5's figure) | ≤ 0.3 ms | ≤ 1 ms | 0 |
| A `Shape` path's trim, dash phase, colour or path animated by F1 | **0** | iOS 0 app work; Android 0 for keyframed trims (F1 runs them as `AnimatedVectorDrawable`s on RenderThread), ≤ 0.05 ms per shape otherwise (an animator and `PathMeasure.getSegment` in `onDraw`) | 0 |
| Per-frame canvas, ≤ 100 commands | ≤ 0.5 ms | ≤ 1.5 ms | 0 |
| 1,200 sprites per frame (PS.3) | ≤ 0.4 ms (simulation ≤ 0.25, encoding 38 KB ≤ 0.05) | iOS ≤ 0.3 ms; Android ≤ 0.6 ms | **0** |
| Backdrop blur, nothing beneath changing | 0 | 0 | 0 |
| Backdrop blur over a scrolling list (Android 12+) | 0 | ≤ 1 ms for the backdrop's recording | 0 |
| Path clip over changing content (iOS) | 0 | one offscreen pass, counted | 0 |
| Text along a circle, 40 clusters, on an input change | ≤ 0.1 ms (cache hits) | ≤ 0.2 ms | 0 after the first measure |

- **Frame time.** The particle burst's p99 frame stays at or under 50% of the interval on the main thread (4.2 ms at 120 Hz), which keeps PS.3's gate of p99 under 8 ms with margin; 0 frames over budget during a 10-second burst.
- **Memory.** A canvas's list is at most its bytes plus its paths (a typical ring under 1 KB, a timeline with 400 ticks about 20 KB); an iOS backing store is width × height × scale² × 4 bytes, released with the view; a sprite buffer is 32 bytes per sprite, three copies on iOS for the triple buffer (115 KB for 1,200).
- **New scenarios** in the device suite ([performance](performance.md), section 9), added with the slices that need them: **P14** 200 list rows each with a dashed ring and a gauge canvas, flung (0 Vex calls per scroll frame, rows bound at P4's budget); **P15** the 1,200-sprite burst for 10 s at 120 and 60 Hz (the budget above; release gate from slice 5); **P16** a backdrop-blurred bar over a flung list, and a timeline canvas re-recorded per pinch frame with 400 ticks (≤ 1 ms of Vex per gesture frame).

## 9. Language features used and missing

- **Used:** enums with values, interfaces with `Equatable` as a super-interface, `===` on heap structs for painter equality, closures as fields, `@frameSafe` (V-918) on `SpriteBuffer.add` and the particle step, `extern fn` into the C recording buffer.
- **Missing, for `../VEX/BACKLOG.md`:** a packed array of `float32` (or `@valueStruct` elements stored inline in a list) so `Vertices` and paths built per frame avoid a heap object per point; until then per-frame meshes go through `SpriteBuffer`-like C buffers (`MeshBuffer`, slice 5). Argument-label dispatch would let `Path.line(to:)` and `line(by:)` share a name; without it, `lineBy` (F5 notes the same need).

## 10. Test plan

### Headless

```swift
let t = ViewTester(Canvas.painter(Gauge(progress: 0.25)).frame(width: 96, height: 96))
t.pump()
expect(t.find(kind: .canvas).displayList).toEqual("""
    stroke path#0 width=6 cap=round dash=[2,8] color=semantic(separator)
    stroke path#1 width=6 cap=round color=angular(...)
    """)
expect(t.find(kind: .canvas).path(1).metrics().length).toBeCloseTo(2 * 3.14159 * 42 * 0.25, 0.05)
t.rebuild(Canvas.painter(Gauge(progress: 0.25)))       // equal painter
expect(t.records).toBeEmpty()
```

- **Records and repaints:** an equal painter sends nothing; a changed one sends one `displayList`; a reactive read inside `paint` re-records only that canvas, with no `body`; a size change re-records; a dark-mode change sends nothing; equal bytes aren't sent; shared recordings are sent once and dropped when unused.
- **Geometry:** `metrics`, `position`, `extract`, `dashed`, `trimmed` against reference values for lines, quads, cubics, conics and arcs (to 0.05 points); `contains` with both fill rules and every `PathOp`; `textAlong` placement against hand-computed positions.
- **Allocations:** 0 in a steady per-frame canvas with 1,200 sprites; 0 in a re-record of a 200-command painter held in a value struct.
- **Debug checks:** unbalanced `save`; a blend across a mesh boundary (the iOS rule, checked by the recorder on every backend so headless catches it); `metrics` on a combined path; `.colorFilter` on a native control.
- **Accessibility:** `accessibilityElements` frames follow the painter's geometry and update on a size change and an input change, not on a clock tick (PF3's tester API).

### Contract tests

Recorded patch streams with every list command, every view modifier and an `instances` update are replayed on headless, iOS and Android; each backend dumps the list it decoded and the native objects it made (segments on iOS, nodes on Android), compared with the recorded expectation (U-108).

### On devices: pixels and frame timing

- **Pixel probes, not only goldens.** Each e2e screen draws known colours at known places; the test captures the screen (`simctl io screenshot`, `adb exec-out screencap`) and reads pixels at computed points: on the ring's stroke at 45° the stroke colour, in a dash gap the background; inside and outside a combined path's cut-out; a blend-mode grid of 29 cells, each a known source over a known destination, checked against the mode's formula computed in Vex (±3 per channel; ±8 for the non-separable modes); a mask's gradient sampled at 0, 50% and 100%; the backdrop blur's edge spread measured across a sharp stripe (exact on Android 12+, a monotonic range on iOS). A golden per platform per screen is kept too, compared with a perceptual tolerance, to catch what probes miss.
- **Frame timing.** P14 to P16 on the Android reference phone with FrameTimeline, and on the reference iPhone with Animation Hitches and a signpost around `drawInContext:` and the Metal encode; numbers in each slice's pull request. iOS frame gates start when the physical iPhone arrives (U-308), as for every other scenario; until then the simulator is a rough guide.

### R acceptance

Each from a fresh app made with `vex new --app` and run with `vex run` on the iOS simulator and the owner's Android phone, screenshots checked with the probes above:

| Slice | Acceptance |
|---|---|
| 1 | a path, an arc chart, a dashed ring and a clipped image (P3d.9's test); the ring's trim animated with F1 shows intermediate values in frame captures and 0 Vex calls per animation frame |
| 2 | the blend grid matches on both; a masked, path-clipped card; a tiled texture with mirror tiling |
| 3 | the blurred card over a scrolling photo list: exact on the phone (API 36), within range on iOS; text on a circle matching headless positions within 1 point |
| 5 | the 1,200-sprite burst at 120 Hz: 0 frames over budget and p99 main thread ≤ 4.2 ms on the phone; on the iPhone when it arrives, p99 under 8 ms (PS.3) |
| 6 | a timeline with virtual elements read by VoiceOver and TalkBack (idb and uiautomator see each element at its frame) |

## 11. Migration of existing views

| Today | Change |
|---|---|
| `Shape(Outline)` | `Outline` gains `path(Path, reference: Size? = nil)`, so `Shape(.path(p))` draws any path; `Shape` gains `strokeStyle(color, Stroke)` (caps, joins, dashes) beside `stroke(color:width:)`, which stays, and F1's `trim(from:to:)`. Existing call sites are unchanged |
| `.clipShape(Outline)` | takes `.path` and combined paths; rectangles, rounded rectangles, circles and capsules keep their fast paths with no offscreen pass |
| `Color.linearGradient`, `radialGradient`, `angularGradient` | unchanged; gain `tile: TileMode = .clamp`, and radial gains `focal: UnitPoint? = nil, focalRadius: float = 0`; a canvas takes them as `Paint.color`, relative to the figure's bounds |
| `Image.colorBlend(color, mode)` | `BlendMode` grows to 29 cases; it was `@nonExhaustive`, so no switch over it breaks. Views take `ViewBlendMode` |
| `Image.tile` | unchanged for images; tiling inside a canvas is `Shader.image(tileX:tileY:)` |
| F4's `BorderSide.dashed` and `dotted` | drawn by F4's border layer; `Stroke.from(side:)` maps them for canvases |
| F5 section 4, F4 section 7 | renamed in those docs in this change: `Drawing` is `Canvas`, its context `PaintContext`; F5's parity rows for vertices and sprite atlases are planned (PF6) |

No existing call site changes meaning.

## 12. Build slices

The showcase app's shell starts Dec 30 and doesn't need painting; its editorial screen (blend, clip, drop cap) is due Jan 19, timeline and gallery (painter, blur) Jan 26, collection and the particle burst Feb 2. F1's A2 (trims, Dec 19–23) and F5's slice 0 (ABI 3.0) come first.

| Slice | Dates | Scope | Done when |
|---|---|---|---|
| 0 Spike | Dec 15–17 | `canvas` kind on F5's table, `displayList` with paths, fill and stroke; iOS Core Graphics with `drawsAsynchronously` and Android `RenderNode`; Metal and `drawVertices` sprite spikes at 1,200 sprites; confirm on device that iOS honours no view blend mode beyond masks; measure the backdrop blur's fraction-to-radius table | the numbers of section 6 measured on the phone and the simulator, in the PF6 pull request; a go or a change to this doc |
| 1 Core | Dec 18–24 | `Canvas`, `Painter`, `PaintController`, `PaintContext` drawing, state and clips, `Figure`, `Path` with metrics and combined paths, gradients, images, nine-slice, shadows, shared recordings, headless printout; `Shape` paths, strokes, trims animated with F1; `.clipShape(.path)` (U-542) | headless suite; R acceptance 1; P14 |
| 2 Compositing | Dec 26–31 | all 29 blend modes on draws and layers, `Image.colorBlend`, the view subset `.blendMode`; `.mask`; `Shader.image` and tile modes; colour filters; edge blur | R acceptance 2 |
| 3 Blur and text | Jan 2–8 | `.backdropBlur` (U-543) and `.blur` with the fallbacks, `ImageFilter` in layers; `text`, `measure`, cluster advances, `textAlong`; the drop cap hook for PS.4 | R acceptance 3; P16's blur half |
| 4 Meshes | Jan 5–10 | `Vertices` and `vertices` on Metal and `drawVertices`, segments on iOS | a mesh screen matching on both |
| 5 Sprites | Jan 9–14 | `SpriteBuffer`, `sprites`, `instances` slots, per-frame canvases with the clock; PS.3's helper on top | R acceptance 5; P15 a release gate |
| 6 Proof | Jan 15–16 | virtual elements with PF3; the parity table updated; the website's differences flagged | R acceptance 6; ready for the showcase's Jan 19 screens |

Each slice closes iOS and Android together.

## 13. Parity

Every capability the leading cross-platform framework offers for custom painting, clips, compositing and filters, by what an app can do. **planned**: in a slice above; **later**: after 1.0, with a backlog task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Views

| Capability | Status | iOS | Android |
|---|---|---|---|
| A view drawn by a painter, with a size, a child, foreground and background painters | planned (1) | `VXUICanvasView` | `VexCanvasView` |
| Should-repaint, repaint on a notifier | planned (1) | painter equality, reactive reads, `PaintController` | same |
| Complex and will-change hints | not needed | the backing store is the cache | the `RenderNode` is the cache |
| Repaint boundary | have by design | each canvas is its own layer | each canvas is its own node |
| Hit testing in a painter | planned with F2 | `Path.contains` in `onTap(location:)` | same |
| Semantics from a painter | planned (6), PF3 | `UIAccessibilityElement`s | `AccessibilityNodeProvider` |
| Recording to a picture and replaying it | planned (1) | `Recording`, shared per session | same |
| Rendering a picture or a view to an image | later | `UIGraphicsImageRenderer` | `Bitmap` from a `RenderNode` |

### Canvas

| Capability | Status | Notes |
|---|---|---|
| Save, restore, restore to count, save count | planned (1) | restore to count by repeated `restore`; the count isn't needed with balanced calls |
| Save layer with bounds and paint | planned (2) | opacity, blend, image filter |
| Translate, scale, rotate, skew, affine transform | planned (1) | |
| Perspective (4x4) transform of drawing | infeasible on iOS | Core Graphics is affine; use the view's `rotation3DEffect` |
| Clip rect, rounded rect, superellipse, path; intersect and difference; antialias | planned (1) | superellipse is `CornerStyle.continuous` |
| Clip bounds queries | later | |
| Draw colour, paint, line, rect, rounded rect, double rounded rect, oval, circle, arc (with centre), path | planned (1) | `fillAll`, `Figure`, `ring` |
| Draw points: points, lines, polygon | planned (1) | |
| Draw image, image rect, nine-slice | planned (1) | |
| Draw paragraph | planned (3) | `text` with `maxWidth`; spans later |
| Draw shadow | planned (1) | |
| Draw vertices: triangles, strip, fan; colours; texture coordinates; indices | planned (4) | Metal on iOS, `drawVertices` on Android |
| Draw atlas: transforms, rects, colours, blend, cull rect | planned (5) | `sprites`; cull by the canvas bounds |

### Paths

| Capability | Status | Notes |
|---|---|---|
| Move, line, quad, cubic, conic, arc to, arc to point, relative forms, close | planned (1) | |
| Add rect, oval, arc, polygon, rounded rect, superellipse, path with transform; extend with path | planned (1) | |
| Fill types non-zero and even-odd | planned (1) | |
| Contains, bounds, shift, transform, reset | planned (1) | |
| Combine: union, intersect, difference, reverse difference, xor | planned (1) | resolved natively |
| Metrics: length, tangent at offset, extract, closed, contour index | planned (1) | Vex; not on combined paths in 1.0 |
| Dashed paths, trims | planned (1) | dashes natively, trims animate natively for shapes |

### Paint

| Capability | Status | Notes |
|---|---|---|
| Colour, antialias, fill and stroke, width, caps, joins, miter limit | planned (1) | |
| 29 blend modes | planned (2) | iOS `modulate` as multiply in a transparency layer |
| Linear, radial (with focal point), sweep gradients; clamp, repeat, mirror, decal | planned (1) | decal before API 31 by clipping |
| Image shader with tile modes, transform, sampling | planned (2) | |
| Mask filter blur: normal, solid, outer, inner | planned (2) | `edgeBlur` |
| Colour filters: mode, matrix, linear and sRGB gamma conversions | planned (2), gamma later | |
| Image filters: blur, dilate, erode, matrix, compose | planned (3) | dilate and erode on iOS through Core Image at record time |
| Invert colours | planned (2) | a colour matrix |
| Filter quality | planned (1) | `Interpolation` |
| Fragment shaders written by the app | infeasible for 1.0 | no shading language on Core Graphics and the platform `Canvas` below API 33 (AGSL); revisit with Metal and AGSL after 1.0 |

### Compositing on views

| Capability | Status | iOS | Android |
|---|---|---|---|
| Clip rect, rounded rect, oval, path | have / planned (1) | layer corners; shape mask | outline; `clipPath` |
| Opacity | have | | |
| Blend a subtree with what's behind it | planned (2): normal, destination-in, destination-out on views; all 29 inside a canvas | mask layer; Core Graphics in a canvas | mask with `DST_IN`/`DST_OUT`; `Paint` in a canvas |
| Other blend modes on a view subtree | infeasible on views | iOS has no public view blend beyond masks (`compositingFilter` isn't honoured); draw the content in a canvas | same subset, for one behaviour |
| Shader mask (gradient or image mask over a subtree) | planned (2) | `.mask` | `DST_IN` |
| Backdrop blur, blend mode, enabled, shared backdrop group | planned (3); groups later | `UIVisualEffectView`, radius approximate | `RenderEffect` 31+; tinted fill before |
| Exact backdrop blur radius on iOS | infeasible | public API has no radius; strength mapped through the measured table, within 20% of Android's edge spread for 2 to 30 points | |
| Image filter on a subtree (blur and others) | planned (3) | images exact; other views by a cached snapshot, refreshed on change only | `RenderEffect` 31+; snapshot on change before |
| Colour filter on a subtree | planned (2) for images and canvases | Core Image at decode or record; native controls infeasible (no layer filters on iOS) | layer paint |
| Physical model and shape borders | F4 | | |

## 14. Dependencies

- **F1** (merged): the animatable list and `Track.trim` (trims, dash phase, paths), `FrameClock` and `FrameTime` (slice A4, Dec 31–Jan 4), `clockSeconds()`, `AnimationController.value`.
- **F4:** `TextLook`, `Palette`, `ByState`, `BorderSide`, `CornerRadii`, `CornerStyle`, `Shadow`, decorations folding onto the canvas, painter states.
- **F5:** the generated op table and ABI 3.0, `PaintController` and its lifetime, the `displayList` value kind, interned images.
- **PF3:** `accessibilityElements` on a canvas.
- **PS.3, PS.4:** the particle helper and the drop cap API, built on slices 5 and 3.

## 15. Decisions

Approved by the head of development on 2026-12-10.

1. **Names.** `Canvas` is the view and `PaintContext` the drawing context; the controllers and style system docs use the same names.
2. **Blend modes on views** are the subset `ViewBlendMode` (normal, and destination-in and destination-out through masks), because iOS doesn't honour `CALayer.compositingFilter`. All 29 modes, `colorBurn`, `luminosity` and `color` included, live inside a canvas. Slice 0 confirms the iOS limit on device.
3. **Blends across a mesh boundary on iOS** are a debug error.
4. **Particles** are simulated in Vex for 1.0, on `SpriteBuffer`, with 0 allocations per frame (P15 gates it). A simulation on the GPU, in the Metal vertex function and a Kotlin loop, comes after 1.0.
5. **Backdrop blur on iOS** uses no private API: `UIVisualEffectView` with its strength set through a paused `UIViewPropertyAnimator`'s `fractionComplete`, public and animatable, mapped from the radius through a table slice 0 measures, within 20% of Android's edge spread (section 6).
6. **Blur of views other than images** is a snapshot taken when something inside changes, cached, never per frame.
7. **Path measurement of combined paths** (`metrics`, `dashed`, `trimmed`) comes after 1.0.
8. **Per-character text measurement** (cluster advances in `vxui.h`) ships with ABI 3.0.
9. **The website** says, in its native-widgets post, that a fully custom canvas means dropping to a native view; it should point to `Canvas` instead. Flagged to the website session, not edited.
