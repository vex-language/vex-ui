# Text and styling

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-501 to U-506.

Fonts, text options, colours, the theme, visual modifiers and shapes. The shared rules, the ABI changes and the build slices are in [views and styling](views.md). `Font.weight` and `Font.design` (U-531) are already built ([debug badge](debug-banner.md)); this doc builds on them. `cornerRadius` (U-530), also built, is replaced by `clipShape` (U-505).

## U-501 Fonts

### API

```swift
/// A font: a text style or a fixed size, with an optional weight, design,
/// slant and family.
pub struct Font: Hashable {
    /// The size in points, for a font with no [textStyle].
    pub let size: float = 16
    /// How thick the strokes are, or nil for the style's own weight.
    pub let weight: FontWeight? = nil
    /// The family of the system font, or nil for the style's own.
    pub let design: FontDesign? = nil
    /// Whether the letters slant.
    pub let italic: bool = false
    /// The family of a font bundled with the app, or "" for the system font;
    /// `string?` again once optional strings pack into 16 bytes.
    pub let family: string = ""
    /// The text style whose size, weight and family this font takes, scaled
    /// with the user's text size; nil for a fixed [size].
    pub let textStyle: TextStyle? = nil
    /// The text style a fixed [size] scales with, or nil to keep it fixed.
    pub let relativeTo: TextStyle? = .body

    /// The largest text, for a screen's opening title.
    pub static let display = Font(textStyle: .display)
    pub static let headline = Font(textStyle: .headline)
    pub static let title = Font(textStyle: .title)
    pub static let subtitle = Font(textStyle: .subtitle)
    pub static let body = Font(textStyle: .body)
    pub static let callout = Font(textStyle: .callout)
    pub static let label = Font(textStyle: .label)
    pub static let footnote = Font(textStyle: .footnote)
    pub static let caption = Font(textStyle: .caption)
}

/// The roles text plays on a screen, each sized by the platform for the
/// user's text size.
pub enum TextStyle { display, headline, title, subtitle, body, callout, label, footnote, caption }
```

```swift
Text("Inbox").font(.display)
Text("3 unread").font(.footnote).foregroundColor(.secondary)
Text("Total").font(Font.subtitle.copy(weight: .bold))
Text("12:45").font(Font(size: 48, weight: .light, design: .rounded))
Text("v1.2").font(Font(size: 11, relativeTo: nil))         // never scales
Text("Welcome").font(Font(family: "Inter", textStyle: .headline))
```

- **Two forms in one struct.** A text style font (`Font.title`) takes its size from the platform and scales on the platform's curve; a fixed font (`Font(size: 48)`) scales in proportion to its `relativeTo` style, body by default, or not at all with `relativeTo: nil`. `size` and `relativeTo` are unused when `textStyle` is set, which each field's doc says. The static members and `.name` shorthand cover the common case, and `copy(...)` changes one part of a preset.
- **Optional weight and design.** `weight` and `design` become optional so that `Font.subtitle` takes the theme's weight for subtitles while `Font.subtitle.copy(weight: .bold)` overrides it. A breaking change to U-531: `Font(size: 48, weight: .bold)` still compiles, reading `font.weight` now gives an optional.
- **The default font** of the environment becomes `Font.body`, so unstyled text follows the user's text size. Headless body text stays 16, so no snapshot changes.
- **Resolving.** A leaf resolves its font when it reads it: the fields set on the font win, then the theme's font for its text style ([U-504](#u-504-theme)), then regular weight, standard design and the system family. The size is the style's entry in the platform's `text_style_sizes`, or for a fixed font `size` times the ratio of its `relativeTo` style's scaled size to its size at the default setting.
- **Custom families** name a font file bundled under `assets/fonts/` ([images](images.md), U-529); the family name is the one inside the file. A family the platform doesn't have falls back to the system font, with a debug-build warning naming the view.
- Arguments follow field order, as for every struct: `Font(weight: .bold, family: "Inter", textStyle: .headline)`.

### Text styles on each platform

| Style | iOS (default size) | Android (default size) | Headless | Default weight |
|---|---|---|---|---|
| `display` | `largeTitle` (34) | `displaySmall` (36) | 34 | regular |
| `headline` | `title1` (28) | `headlineSmall` (24) | 28 | regular |
| `title` | `title2` (22) | `titleLarge` (22) | 22 | regular |
| `subtitle` | `headline` (17) | `titleMedium` (16) | 17 | semibold |
| `body` | `body` (17) | `bodyLarge` (16) | 16 | regular |
| `callout` | `callout` (16) | `bodyMedium` (14) | 15 | regular |
| `label` | `subheadline` (15) | `labelLarge` (14) | 14 | medium |
| `footnote` | `footnote` (13) | `bodySmall` (12) | 13 | regular |
| `caption` | `caption1` (12) | `labelSmall` (11) | 12 | regular |

The names are this framework's, chosen for the role they play. The sizes come from the platform at run time, not from this table: iOS reports `UIFontMetrics(forTextStyle:)` scaling of each default size for the current content size category; Android reports `TypedValue.applyDimension(COMPLEX_UNIT_SP, size)` over the density, which applies Android 14's non-linear font scale. The headless backend reports its column times its `textScale`.

### Platforms

- **iOS.** `UIFont systemFontOfSize:weight:` with the italic and design traits added through its descriptor, or `UIFont fontWithDescriptor:` for a family with the weight trait; `adjustsFontForContentSizeCategory` stays off, since sizes arrive scaled. Bundled fonts are registered once at start-up with `CTFontManagerRegisterFontsForURL`, so `Info.plist` needs no font list.
- **Android.** `Typeface.create(family, weight, italic)` (API 28), the family from `Typeface.createFromAsset` for bundled fonts or `sans-serif`, `serif` and `monospace` for designs; sizes are set in pixels with `setTextSize(COMPLEX_UNIT_PX, ...)`, so the system's font scale isn't applied twice.
- **New properties**, for `label`, `button`, `textField`, `textEditor`, `toggle`, `stepper`, `picker`, `menuButton` and `listCell`'s header: `italic` (`bool`, affects layout, default `false`) and `fontFamily` (`string`, affects layout, default `""` for the system font). `vxui_text_request` already carries `family` (interned) and `italic`; the core leaves `family` at 0 and sends a family as a span over the whole text instead, since it measures before the frame that interns the name is applied.

### Headless

`label (Text) "Inbox" fontSize=34` for a style font at text scale 1; `fontSize=68` at text scale 2. `italic=true` and `fontFamily="Inter"` print when set. Measuring uses the size; families and italic don't change headless metrics.

### Environment and theme

Reads `font` from the environment as today, the theme's typography for the font's text style, and `text_style_sizes` from the platform values. A change of text size marks only the readers of the sizes, which are the leaves showing text.

## U-502 Text options

### API

```swift
// Methods of Text
pub struct Text {
    // ... content and origin as today ...

    /// Returns this text shown on at most [count] lines, or on as many as
    /// it needs when nil.
    fn lineLimit(count: int?) -> Text
    /// Returns this text with its lines aligned by [alignment].
    fn alignment(alignment: TextAlignment) -> Text
    /// Returns this text cut, where it doesn't fit, at [truncation].
    fn truncation(truncation: Truncation) -> Text
    /// Returns this text letting the user select and copy it.
    fn selectable(on: bool = true) -> Text
    /// Returns text made of [spans], each with its own style.
    static fn spans(spans: [Span]) -> Text
}

/// How the lines of a text line up, flipping in right-to-left layouts.
pub enum TextAlignment { leading, center, trailing }

/// Where a text that doesn't fit is cut, shown with an ellipsis.
pub enum Truncation { head, middle, tail }

/// A run of text with its own style, inside [Text.spans].
pub struct Span {
    /// The text of the run.
    pub content: string

    /// Returns this run in [font].
    pub fn font(font: Font) -> Span
    /// Returns this run in [color].
    pub fn foregroundColor(color: Color) -> Span
    /// Returns this run underlined.
    pub fn underline(on: bool = true) -> Span
    /// Returns this run struck through.
    pub fn strikethrough(on: bool = true) -> Span
    /// Returns this run as a link that opens [url] when tapped.
    pub fn link(url: string) -> Span
    /// Returns this run as a link that runs [action] when tapped.
    pub fn onTap(action: async fn() throws) -> Span
}
```

```swift
Text("You have tapped the button this many times:").alignment(.center)
Text(path).lineLimit(1).truncation(.middle)
Text(code).selectable()

Text.spans {
    Span("I agree to the ")
    Span("terms").link("https://example.com/terms")
    Span(" and the ")
    Span("privacy policy").onTap { showPolicy.value = true }
}
.font(.footnote)
```

- Spans take the text's font and colour from the environment for anything they don't set; a link span is drawn in the tint colour unless it sets a colour. A span with both `link` and `onTap` runs the action.
- A link opens through the environment's URL opener (see [controls](controls.md), U-513), so tests see the URL and apps can intercept it.
- Line limit, alignment and truncation are methods of `Text` because only text has them. `Text.spans` is a second form of `Text`, so every `Text` method works on it.

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `lineLimit` | label | int | yes | 0 (none) | `numberOfLines` | `setMaxLines`, `MAX_VALUE` for 0 |
| `textAlignment` | label | enum | no | leading | `NSTextAlignmentNatural`, `Center`, and the trailing side for the view's direction | `setTextAlignment(TEXT_ALIGNMENT_VIEW_START / CENTER / VIEW_END)` |
| `truncation` | label | enum | no | tail | `lineBreakMode` head, middle, tail | `setEllipsize(START / MIDDLE / END)` |
| `selectable` | label | bool | no | false | an `UIEditMenuInteraction` on long press offering Copy of the whole text | `setTextIsSelectable(true)`: range selection with the system's handles |
| `spans` | label | bytes | yes | none | an `NSAttributedString`; links found under a tap with `NSTextLayoutManager` | a `SpannableString` with `ClickableSpan`s and `LinkMovementMethod` |

- Each span is encoded as its UTF-8 range, then only the attributes it sets (size, weight, design, italic, family, colour, underline, strikethrough, link index). The same bytes go into `vxui_text_request.spans`, so a span in a bigger font is measured as drawn.
- Tapping a link sends `link` (new event, `label`) with the span's index in `serial`; the core runs that span's action or opens its URL.
- iOS can't select part of a label, so selection there copies the whole text, as iOS apps do for labels; Android selects ranges.

### Headless

```
label (Text) "Very long path name" lineLimit=1 truncation=middle 0,0 160x20
label (Text) "I agree to the terms and the privacy policy" spans=[15..20 link, 29..43 link] on=link 0,0 344x20
```

Spans print as their byte ranges and what each sets (`w700`, `italic`, `color=...`, `underline`, `link`). A tester sends a `link` event for the span with a given text: `tester.tapLink("terms", within: finder)`. (`in` can't be an argument label, since it is a keyword.)

### Accessibility

Plain text reads its content. On iOS each link of a label is exposed as an accessibility element of its own with the link trait through `accessibilityElements` built from the link ranges, and the label lists them in its rotor; on Android `ClickableSpan`s are exposed as links by the system. Selectable text offers Copy to assistive technologies.

### Environment

Reads the font, foreground colour and tint (for links).

## U-503 Colours

### API

The existing `Color` keeps its fields, its semantic colours and `hex`. New:

```swift
pub extension Color {
    /// Returns this colour with its opacity multiplied by [amount].
    fn opacity(amount: float) -> Color
    /// Returns a colour that is [light] in light mode and [dark] in dark mode,
    /// resolved by the platform with no rebuild.
    static fn dynamic(light: Color, dark: Color) -> Color
}

/// The colour of fills behind controls, such as a search field or a track.
pub static let fill: Color
/// The colour of the background of grouped lists and forms.
pub static let groupedBackground: Color
/// The colour of rows and cards on [groupedBackground].
pub static let groupedSurface: Color
/// The colour of text and icons on the accent colour.
pub static let onAccent: Color
```

```swift
Text("Draft").foregroundColor(Color.warning.opacity(0.8))
Column { ... }.background(Color.dynamic(light: .hex(0xFFF7ED), dark: .hex(0x431407)))
```

- `opacity` works on semantic colours too: the platform resolves the colour, then multiplies its alpha.
- Every semantic colour also follows high contrast, which both platforms resolve.
- `Color.accent` is the theme's accent, which defaults to the platform's (`AccentColor` in the app's asset catalogue on iOS, `colorPrimary` of the app's theme on Android).

### Platforms

- **New semantic colours** in `ops.inc`, numbered 11 to 14: `fill` (iOS `systemFillColor`), `groupedBackground` (`systemGroupedBackgroundColor`), `groupedSurface` (`secondarySystemGroupedBackgroundColor`), `onAccent` (white). The existing ones map as the [iOS layer](ios.md) lists; on Android every semantic colour resolves through the platform theme's attributes, as the [Android layer](android.md) tables them (Colours).
- **`dynamicColor`** (new value kind): two colours. iOS makes one `UIColor` with `colorWithDynamicProvider:`. Android has no dynamic colour objects, so the backend keeps the views that hold a semantic or dynamic colour and sets them again when the configuration's `uiMode` changes: the one change a backend makes outside `apply`, since the platform changed the appearance, not the app.
- **Alpha on semantic colours.** The `color` payload's alpha, which semantic colours sent as 1 until now, multiplies the resolved colour's alpha: a meaning added in a minor version, compatible with every buffer sent before.

### Headless

`color=semantic(2)` as today, `color=semantic(2)@0.5` with an opacity, `background=dynamic(rgba(1,0.97,0.93,1),rgba(0.26,0.08,0.03,1))`. The headless backend resolves nothing, so tests check what was asked for.

### Environment and theme

Colours are values; they read nothing. Primitives that send a semantic colour resolve it through the theme's palette first ([U-504](#u-504-theme)).

## U-539 Gradients

### API

A gradient is a `Color`, so everything that takes a fill takes one without a gradient modifier of its own:

```swift
pub extension Color {
    /// Returns a gradient through [colors] along the line from [start] to
    /// [end], evenly spaced unless [stops] gives each colour's place.
    static fn linearGradient(colors: [Color], stops: [float] = [], start: UnitPoint = .top, end: UnitPoint = .bottom) -> Color
    /// Returns a gradient through [colors] in circles around [center], from
    /// [startRadius] to [endRadius] points; no [endRadius] reaches half the
    /// shorter side of what it fills.
    static fn radialGradient(colors: [Color], stops: [float] = [], center: UnitPoint = .center, startRadius: float = 0, endRadius: float? = nil) -> Color
    /// Returns a gradient through [colors] swept around [center], from
    /// [startAngle] to [endAngle] degrees clockwise from the trailing side.
    static fn angularGradient(colors: [Color], stops: [float] = [], center: UnitPoint = .center, startAngle: float = 0, endAngle: float = 360) -> Color
}
```

```swift
Column { ... }.background(Color.linearGradient(colors: [.accent, .hex(0x7C3AED)], start: .topLeading, end: .bottomTrailing))
Text("Sale").foregroundColor(Color.angularGradient(colors: [.error, .warning, .error]))
Shape(.circle, fill: Color.radialGradient(colors: [.white, .clear], endRadius: 40))
```

- Stops run from 0 to 1; without stops the colours are evenly spaced. Stops that go back, or a stop count other than the colours', stop debug builds; release builds keep the stops going forward, or space the colours evenly. Past its ends a gradient keeps its end colours.
- `background`, `foregroundColor` on text and shapes, and `Shape.fill` draw it. Where only one colour can apply (a border, a shadow, a tint, a stroke, an image's blend colour, the foreground colour of icons and controls, which their carets and separators take), debug builds stop with a message naming the modifier, and release builds use its first colour. `opacity` fades each of its colours, and semantic and dynamic colours in it resolve as anywhere else.
- A `Color` stays a value of a few numbers: the gradient lives in a table of the gradients made, each once, and the colour holds its number and its first colour, as a dynamic colour holds its dark side.
- A gradient background is drawn behind its view's children, so it folds into a container only, and any other view gets a container for it. A background that changes from a colour to a gradient moves to a container then.

### Platforms

- **`gradient`** (new value kind), taken wherever a colour is: a kind, a stop count and four numbers of geometry, then each stop's location and light and dark colours, as `ops.inc` lays out.
- **iOS**: a background is a `CAGradientLayer` at the bottom of the container's sublayers, sized with its bounds; a shape fill is a `CAGradientLayer` masked to the outline with the stroke drawn over it; text takes a pattern colour of the gradient drawn at the label's size, made again when the size or appearance changes. Radial start radii and angular sweeps map onto the layer's locations, and a sweep that goes back, or a mirrored one, is drawn forward with its stops reversed.
- **Android**: one `LinearGradient`, `RadialGradient` or `SweepGradient` shader on the fill paint of the background or shape drawable, or on the label's text paint, built again when the bounds, direction or appearance change.
- Neither builds anything per frame: shaders, layers and patterns are made when a size or appearance changes.

### Headless

`background=linear(0.5,0,0.5,1;rgba(1,0,0,1)@0;rgba(0,0,1,1)@1)`: the kind, the four numbers, then each stop's colour and location, with `dynamic(...)` for a stop that differs in dark mode.

## U-504 Theme

### API

```swift
/// App-wide colours, fonts, corner radii and spacing, read by the built-in
/// views and by any view through [Environment.theme].
pub struct Theme: Equatable {
    pub colors: Palette = Palette()
    pub typography: Typography = Typography()
    pub radius: Radii = Radii()
    pub spacing: Spacing = Spacing()
}

/// The colour of each semantic role; each defaults to the platform's.
pub struct Palette: Equatable {
    pub primary: Color = .primary
    pub secondary: Color = .secondary
    pub tertiary: Color = .tertiary
    pub background: Color = .background
    pub surface: Color = .surface
    pub groupedBackground: Color = .groupedBackground
    pub groupedSurface: Color = .groupedSurface
    pub fill: Color = .fill
    pub separator: Color = .separator
    pub accent: Color = .accent
    pub onAccent: Color = .onAccent
    pub error: Color = .error
    pub success: Color = .success
    pub warning: Color = .warning
}

/// The font of each text style.
pub struct Typography: Equatable {
    pub display: Font = Font(textStyle: .display)
    // ... one field per TextStyle, with the default weights of U-501 ...
    pub caption: Font = Font(textStyle: .caption)
}

/// Corner radii for small shapes (controls), medium ones (fields, cards)
/// and large ones (sheets, grouped sections); each nil one leaves those
/// shapes the platform's own corners.
pub struct Radii: Equatable {
    pub let small: float? = nil
    pub let medium: float? = nil
    pub let large: float? = nil
}

/// Steps of space between and around views.
pub struct Spacing: Equatable {
    pub xsmall: float = 4
    pub small: float = 8
    pub medium: float = 16
    pub large: float = 24
    pub xlarge: float = 32
}

pub extension View {
    /// Returns this view with [theme] for itself and everything below it.
    fn theme(theme: Theme) -> View
}

// Environment
pub get theme -> Theme
```

```swift
let brand = Theme(
    colors: Palette(background: Color.dynamic(light: .hex(0xFFFBF5), dark: .hex(0x1C1917)),
                    accent: .hex(0xEA580C)),
    typography: Typography(headline: Font(weight: .bold, family: "Inter", textStyle: .headline))
)

fn main() {
    app(TodoApp().theme(brand))
}

struct Card: View {
    content: View
    fn body() -> View {
        let theme = Environment.current().theme
        return content.padding(theme.spacing.medium).background(.surface).clipShape(.roundedRectangle(theme.radius.medium ?? 12))
    }
}
```

- **Semantic colours go through the palette.** `Color.accent` means the theme's accent everywhere: a primitive that sends a semantic colour looks it up in the palette and sends the palette's colour when it differs from the default. So `.foregroundColor(.accent)`, a button's tint and a link all follow `Palette.accent`. A palette entry may be fixed, dynamic or another semantic colour.
- **Fonts go through the typography.** A font with a text style takes the typography's font for that style, then its own fields on top (U-501).
- **Radii and spacing** are read by the built-in views that have chrome or insets (filled, tinted and outlined buttons, and form sections) and by app views through `Environment.current().theme`. A radius is optional: nil, the default, leaves the platform's own corner, and a value set, whatever it is, replaces it, so a theme can't set a radius by accident. `Radii` stays an all-`let` value struct of three optional floats, 48 bytes. `.padding()` keeps its fixed default of 16; spacing from the theme is passed explicitly.
- **Per subtree.** `.theme(...)` nests; the nearest wins, as for any environment value. Changing one field means passing a changed copy: `.theme(theme.copy(colors: theme.colors.copy(accent: .success)))`, or `.tint(...)` for controls only (U-505).
- **Not in the theme:** button, toggle and list styles (each view's own method), and app-specific colours, which an app keeps in its own `EnvironmentKey` as the [environment](environment.md) shows.

### Platforms

Nothing new crosses: the theme is resolved in the core into the colours and fonts each primitive already sends. A default theme sends exactly what today's views send.

### Headless

Nothing of its own: the resolved values print on the views (`color=rgba(0.92,0.35,0.05,1)` for a themed accent instead of `semantic(4)`).

### Accessibility

A palette of fixed colours doesn't follow high contrast; dynamic colours do in light and dark only. U-811 checks contrast.

## U-505 Visual modifiers

### API

```swift
pub extension View {
    /// Returns this view over [content], which is proposed exactly this
    /// view's size and placed in it by [alignment].
    fn backgroundContent(alignment: Alignment = .center, content: [View]) -> View
    /// Returns this view under [content], proposed exactly this view's size.
    fn overlay(alignment: Alignment = .center, content: [View]) -> View
    /// Returns this view with a border of [color] and [width] points inside
    /// its edges, following its corner radius.
    fn border(color: Color, width: float = 1) -> View
    /// Returns this view casting a shadow of [color], blurred by [radius]
    /// points and moved by [x] and [y].
    fn shadow(radius: float = 8, x: float = 0, y: float = 2, color: Color = Color.black.opacity(0.2)) -> View
    /// Returns this view drawn at [opacity], from 0 (invisible) to 1.
    fn opacity(opacity: float) -> View
    /// Returns this view with its content clipped to [outline].
    fn clipShape(outline: Outline) -> View
    /// Returns this view hidden, still taking its space, when [on].
    fn hidden(on: bool = true) -> View
    /// Returns this view with its controls and tap handlers turned off when [on].
    fn disabled(on: bool = true) -> View
    /// Returns this view with its controls, links and selection drawn in [color].
    fn tint(color: Color) -> View
}

// Environment
pub get isEnabled -> bool
pub get tint -> Color?
```

```swift
Text("3").font(.caption).foregroundColor(.onAccent)
    .paddingAxes(horizontal: 6, vertical: 2)
    .backgroundContent { Shape(.capsule, fill: .error) }

Image("avatar").resizable(mode: .fill).frame(width: 40, height: 40).clipShape(.circle)
    .overlay(alignment: .bottomTrailing) { Shape(.circle, fill: .success).frame(width: 10, height: 10) }

Column { ... }.padding().background(.surface).clipShape(.roundedRectangle(12)).shadow(radius: 12, y: 4)
Form { ... }.disabled(isSaving.value)
Section("Danger zone") { Button("Delete account") { } }.tint(.error)
```

- `background(color:)` exists. `backgroundContent` and `overlay` are separate methods because a colour and views can't share a parameter; the [layout model](layout.md) called the first `.background { }` until this doc.
- **Paint modifiers** (`border`, `shadow`, `opacity`, `clipShape`, `hidden`) fold into the native view below them and are promoted to a container by the existing rules ([render pipeline](render-pipeline.md), Modifier wrappers). `backgroundContent` and `overlay` are layouts with extra children: a container holding the content's views and the decoration's, the decoration's first (behind) or last (in front).
- **`disabled` and `tint` are environment values**, so they reach every control below: each control primitive reads `isEnabled` and sends `enabled`; `onTap` handlers below a disabled view don't run, and their tap event is switched off. A disabled control is dimmed by the platform; a plain view isn't dimmed (use `.opacity`).
- `tint` overrides the theme's accent for controls, links and selection in the subtree only; `.foregroundColor(.accent)` texts keep the theme's accent.
- **`clipShape` is the one way to round corners.** `.clipShape(.roundedRectangle(12))` rounds and clips a view, its background and its border; `.circle` and `.capsule` clip to those outlines, and `.rectangle` to the frame. A radius above half the shorter side is taken as half of it. **Breaking change:** `cornerRadius(radius:)` (U-530) is removed in slice 2; `.cornerRadius(r)` becomes `.clipShape(.roundedRectangle(r))`, the template's `+` button becomes `.clipShape(.circle)`, and the [debug badge](debug-banner.md) doc and the view tests follow.
- **Shadows on Android are elevation only.** Android draws shadows from a view's elevation and its own light sources, with no blur radius, offset or opacity to set: the backend sets `elevation` to the radius asked for, ignores the offset, and takes the colour on API 28 and later. So the same shadow looks softer and is centred lower on Android than on iOS; apps that need an exact shadow draw it themselves with shapes. The headless backend prints the shadow asked for (radius, offset and colour), not the elevation, so tests check the app's request on every platform.
- **Shadows and clipping on one view.** A shadow drawn outside a view that also clips its content (`clipShape`) would be clipped away, so a shadow modifier wrapping a clipped view is promoted to a container of its own: the outer container casts the shadow along the same outline, with no clipping, and the inner view clips. Decided at mount, as for other promotions.

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `borderColor`, `borderWidth` | all but `debugBadge` | color, float | no | clear, 0 | `layer.borderColor`, `borderWidth` | the stroke of the view's `GradientDrawable` background, which also draws its fill and corner radius |
| `shadowColor`, `shadowRadius`, `shadowOffset` | all but `debugBadge` | color, float, vector | no | clear, 0, 0x0 | `layer.shadowColor`, `shadowRadius` (half the blur), `shadowOffset`, `shadowOpacity` 1, `shadowPath` whenever the outline is known: the view's own `clipOutline`, or for a shadow promoted to a container of its own, that of the clipped view filling it; with no outline, no path, so the shadow follows the content and UIKit renders it offscreen on each frame, which is costly in lists | `elevation` equal to the radius, `outlineSpotShadowColor` and `outlineAmbientShadowColor` (API 28); offsets ignored, since Android places its light itself |
| `alpha` | the kinds that take `hidden` | float | no | 1 | `alpha` | `setAlpha` |
| `clipOutline` | the kinds that take `hidden` | enum: none, rectangle, roundedRectangle, circle, capsule | no | none | `clipsToBounds`; `layer.cornerRadius` with continuous corners for rounded rectangles; a `CAShapeLayer` mask for circle and capsule | `setClipToOutline` with an `OutlineProvider` (rect, round rect, oval, round rect of half the shorter side) |
| `cornerRadius` | the kinds that take `hidden` | float | no | 0 | the rounded rectangle's radius, set only with `clipOutline` roundedRectangle; kept from 1.3 with that meaning | the same |
| `tint` | button, toggle, slider, stepper, picker, datePicker, progress, menuButton, textField, textEditor, label (links), image (template images), list | color | no | accent | `tintColor` on the view itself | each widget's tint list: `setBackgroundTintList`, `thumbTintList`, `setIndicatorColor`, `highlightColor`, … |
| `hidden`, `enabled`, `background` | | | | | as today; `enabled` is added for every control kind | |

Each control is sent its tint explicitly rather than relying on UIKit's inherited `tintColor`, since Android has no inheritance and both must look the same from one stream.

### Headless

```
label (Text) "3" background=... 0,0 18x16
container (Shape) clipOutline=capsule fill=semantic(8) ...
container (Column) alpha=0.5 background=semantic(6) clipOutline=roundedRectangle cornerRadius=12 shadowColor=rgba(0,0,0,0.2) shadowOffset=0x4 shadowRadius=12 ...
button (Button) "Delete account" enabled=false tint=semantic(8) traits=button on=tap ...
```

A disabled `onTap` view prints without `on=tap`.

### Accessibility

Hidden views (`hidden` or `opacity(0)`) are left out by both platforms. Disabled controls are announced as dimmed or disabled. Borders, shadows and clipping change nothing for assistive technologies.

### Environment

`disabled` and `tint` set `isEnabled` and `tint`; the rest read nothing.

## U-506 Shapes

### API

```swift
/// A view that draws [outline], filled and stroked, at the size it is offered.
pub struct Shape: Primitive {
    /// The outline drawn.
    pub outline: Outline
    /// The colour inside the outline, or nil for the foreground colour.
    pub fill: Color? = nil

    /// Returns this shape outlined in [color], [width] points wide, inside its edges.
    pub fn stroke(color: Color, width: float = 1) -> Shape
}

/// The outline of a shape or of a clip.
pub enum Outline {
    rectangle
    roundedRectangle(radius: float)
    /// The largest circle centred in the frame.
    circle
    /// A rounded rectangle whose radius is half its shorter side.
    capsule
}
```

```swift
Shape(.circle, fill: .accent).frame(width: 8, height: 8)
Shape(.roundedRectangle(12)).stroke(.separator, width: 1).frame(height: 120)
Shape(.capsule, fill: .fill).stroke(.separator)
```

- One view with an outline enum, not one type per shape, so `fill`, `stroke` and every modifier are written once, and the outline is data an app can store. The same enum is `clipShape`'s parameter (U-505).
- **The fill is a constructor parameter**, not a method: `View.fill(axes:alignment:)` keeps its layout meaning, and a method of the same name on `Shape` can't be declared. The stroke stays a method.
- A shape with neither `fill` nor `stroke` is filled with the environment's foreground colour, or the primary colour.
- **Layout.** A shape takes the whole size it is offered on each axis, and 0 on an axis offered none; it has no size of its own, so it is given one with `frame`, `fill` or a stack.

### Platforms

New native kind `shape`, which takes no children:

| Property | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|
| `outline` | enum: rectangle, roundedRectangle, circle, capsule | no | rectangle | `VXUIShapeView` with a `CAShapeLayer` whose path is rebuilt from the bounds on each frame | a `View` whose background is a `GradientDrawable`: rectangles and rounded rectangles with `cornerRadius`, capsules with a radius of half the shorter side, `OVAL` in a centred square for circles |
| `outlineRadius` | float | no | 0 | the rounded rectangle's radius, continuous corners | `setCornerSize` |
| `fill` | color | no | primary | `fillColor` | `setFillColor` |
| `strokeColor`, `strokeWidth` | color, float | no | clear, 0 | `strokeColor`, `lineWidth`, the path inset by half the width | `setStroke` |

### Headless

`shape (Shape) fill=semantic(4) outline=circle 0,0 8x8`; `outline=roundedRectangle outlineRadius=12 strokeColor=semantic(7) strokeWidth=1`.

### Accessibility

Hidden: a shape is decoration. A shape that means something is given a label with U-810's modifiers.

### Environment

Reads the foreground colour, for its default fill, and the theme's palette for semantic colours.

## Text spacing (P3.18, part of U-536)

Status: proposed. The public names below need approval from the vex-lang session.

### API

```swift
/// How tall each line of a text is.
pub enum LineHeight {
    /// The font's own line height.
    normal
    /// [factor] times the font size, so 1.5 is one and a half lines.
    multiple(factor: float)
    /// [points] points, whatever the font size.
    fixed(points: float)
}

extension View {
    /// Returns this view with the lines of every text input and text below it set to [height].
    fn lineHeight(height: LineHeight) -> View
    /// Returns this view with [points] added after each character of every text below it; negative tightens.
    fn letterSpacing(points: float) -> View
    /// Returns this view with [points] of space after each paragraph, a paragraph ending at a "\n".
    fn paragraphSpacing(points: float) -> View
}

extension Span {
    /// Returns this run with [points] added after each character.
    fn letterSpacing(points: float) -> Span
}
```

```swift
Text(body).lineHeight(.multiple(1.4)).paragraphSpacing(8)
Text("SECTION").font(.caption).letterSpacing(1.2)
TextEditor(text: notes).lineHeight(.fixed(24))
Column { ... }.letterSpacing(-0.2)
```

- **Environment values**, as the font and colour are, so one modifier covers `Text`, `TextField`, `TextEditor` and the text inside controls, and a subtree can restyle itself. `Span.letterSpacing` is the one per-run setting; line height and paragraph spacing belong to a paragraph, so they are not per span.
- **Which input takes what.** `TextEditor` takes all three. `TextField` takes letter spacing only: a single line has no paragraphs, and its height is the control's, so line height and paragraph spacing are read and ignored there, not an error.
- **Units.** Points, scaled by the text scale with the font (`relativeTo` as the font's). `multiple` scales with the font size by its nature.
- **iOS.** `NSAttributedString.Key.kern` for letter spacing; `NSMutableParagraphStyle` with `minimumLineHeight` and `maximumLineHeight` for `multiple` (factor times the font's `lineHeight`) and `fixed`, and `paragraphSpacing`. Lines are given the extra space above, and the baseline offset attribute shifts the glyphs so the text sits centred in the taller line rather than at the bottom. Fields set `defaultTextAttributes` and `typingAttributes`.
- **Android.** `setLetterSpacing` takes ems, so the core sends the letter spacing in points and the host converts: `ems = points / fontSizeInPoints` (pixels over pixels, the density cancels), recomputed whenever the size changes. Line height is `setLineHeight(px)` from API 28, which is the floor here, so there is no `setLineSpacing` fallback. `multiple` is sent as pixels from the font's metrics, since `setLineSpacing`'s multiplier leaves the first line unchanged and `setLineHeight` does not. Paragraph spacing is a `LineHeightSpan` paragraph span on the last line of each paragraph, adding to the line's descent; an `EditText` keeps it on its `Editable`.
- **Measurement.** The text request gains `lineHeightKind`, `lineHeight`, `letterSpacing` and `paragraphSpacing` ([views](views.md) ABI rules, minor bump); both backends measure with the same settings they draw with, and the core's line count and baselines use the taller line.
- **Cost.** Setting spacing builds an attributed string on iOS and spans on Android, so a text with any spacing leaves the plain-label fast path; the setting is part of the text's cache key, and the unset case costs nothing. Checked against [performance](performance.md) with a 1,000-row list of spaced labels before it is built.
- **Headless.** Printed only when set: `label "..." lineHeight=multiple(1.4) letterSpacing=1.2 paragraphSpacing=8`; measured by the same arithmetic the platforms report.

### Acceptance test

A `tools/e2e` screen with the same paragraph three times (normal; `multiple(2)`, `paragraphSpacing(24)`; `letterSpacing(6)`), a `TextEditor` with `fixed(40)`, and a `TextField` with `letterSpacing(6)`. `tools/e2e.sh` screenshots it on the iOS simulator and the Android phone and checks pixels: the height of the dark-pixel rows of each block against the expected line count times the line height (within 2 px), and the width of the spaced line against the plain one plus the spacing times the characters, on both platforms.

### Parity

| Capability | Status | Notes |
|---|---|---|
| Line height as a multiple of the font size | planned P3.18 | `LineHeight.multiple` |
| Line height as a fixed size | planned P3.18 | `LineHeight.fixed` |
| Where the extra height goes (above, below, split) | planned P3.18 | always split evenly above and below, so the glyphs sit in the middle of the line, the same on both platforms; the three-way choice would split the API for no common ground |
| Applying the height to the first line's top and last line's bottom | planned P3.18 | the first and last lines get the height too, as both platforms do; a per-end switch is infeasible on `TextView`, which pads the first line's ascent itself |
| Letter spacing, any sign | planned P3.18 | `letterSpacing`, `Span.letterSpacing` |
| Word spacing | infeasible | neither platform's text view has it, as in the style table above |
| A strut: a minimum line height from its own font size, forced or not | planned P3.18 | `lineHeight(.fixed)` on an input is a forced strut, and an empty input keeps that height; a strut that grows only when the text is taller is infeasible, as `minimumLineHeight` alone has no Android counterpart; its leading is `paragraphSpacing` or `lineHeight` |
| Paragraph spacing | planned P3.18 | the other framework has none; both platforms can do it, so it is added |
| Text baseline choice (alphabetic or ideographic) for the line box | infeasible | the line box is the platform's; baselines align in rows by `firstBaseline` and `lastBaseline` already |
| The same options on a text field and a text editor | planned P3.18 | environment values; letter spacing only on a single line |
| A per-run line height | infeasible | a paragraph property on both platforms |
| Scaling spacing with the user's text size | planned P3.18 | with the font's `relativeTo` |

## Continuous corners (P3.18, part of U-541)

Status: proposed. The public names below need approval from the vex-lang session.

### API

The existing `Outline.roundedRectangle(radius:)`, which `Shape` and `clipShape` take, gains a corner style. There is no second outline case and no new modifier: `cornerRadius` was removed by U-505, and `clipShape` is the one way to round corners.

```swift
/// The curve of a rounded corner.
pub enum CornerStyle {
    /// A circular arc, as a quarter of a circle.
    circular
    /// A curve that eases into the straight edge, the platform's smooth corner.
    continuous
}

pub enum Outline {
    rectangle
    roundedRectangle(radius: float, style: CornerStyle = .circular)
    circle
    capsule
}
```

```swift
Column { ... }.background(.surface).clipShape(.roundedRectangle(12, style: .continuous))
Shape(.roundedRectangle(20, style: .continuous), fill: .accent)
```

- **Existing code is unchanged**: `.roundedRectangle(12)` is circular, as before. If the language can't give an enum payload a default, the case takes both values and `Outline.rounded(_:style:)` is a static function building it; this is noted for `../VEX/BACKLOG.md`, not worked around in the framework.
- **Theme.** The theme's `radius` values and the button's `buttonRadius` stay circular unless the theme sets `Theme.cornerStyle`, one more field of the existing theme, read where it reads the radius.
- **Property.** `cornerStyle` (enum: circular, continuous, no layout, default circular) next to `cornerRadius` on the kinds with `clipOutline` and on `shape`, as `outlineStyle`. ABI minor bump.
- **iOS.** `CALayer.cornerCurve = .continuous` on the view's layer; a shape's `CAShapeLayer` path is the continuous curve built by `UIBezierPath` with the same continuous corner, drawn from the bounds on each frame as the circular one is. No cost over the circular corner.
- **Android.** `GradientDrawable` and `Outline.setRoundRect` have no continuous corner, so a continuous outline is a `Path` of the superellipse approximation (each corner a pair of cubic curves with the control points the iOS curve uses, reaching about 1.53 times the radius along the edge), built when the size or radius changes and cached with them. It is the view's clip through `Outline.setPath`, which clips from API 30 and, on API 29, only for a convex path through `setConvexPath`; the continuous rounded rectangle is convex, so API 29 is covered. The background is drawn by the host view's `onDraw` with the same path rather than a `GradientDrawable`, and a border strokes it. This costs one path build per resize, not per frame, and one `drawPath` in place of `drawRoundRect` that the GPU draws with the same cost; the shadow follows the outline's path. Checked against [performance](performance.md) in a list of 1,000 continuous rows before it is built; if scroll frames cost more than 2% over circular corners, the corner falls back to circular below the cutoff the benchmark sets and the doc records it.
- **Headless.** Printed with the outline: `clipOutline=roundedRectangle cornerRadius=12 cornerStyle=continuous`.

### Acceptance test

A `tools/e2e` screen with two 100-point squares filled in a contrasting colour, radius 40, one circular and one continuous, on a plain background. `tools/e2e.sh` screenshots it on the iOS simulator and the Android phone and checks the pixels along each square's top-left corner: the continuous one has background pixels where the circular one has fill, at 45 degrees from the corner, and the same pixels on the straight edges, 4 points in from where the curve starts.

### Parity

| Capability | Status | Notes |
|---|---|---|
| A rounded rectangle with circular corners | have | `Outline.roundedRectangle` |
| Continuous corners with one radius | planned P3.18 | `CornerStyle.continuous`; the corner of the other framework's continuous border has the same intent, a curve easing into the edge |
| The same on a clip, a background, a border and a shadow | planned P3.18 | all follow the outline |
| A different radius per corner, continuous or not | missing U-541 | its own task; takes the same style |
| A radius given as a share of the shorter side | not a gap | `capsule` is half; other shares are a computed radius |
| A second kind of smooth corner (a superellipse with a chosen exponent) | infeasible | iOS has one continuous curve, so the exponent can't be chosen; Android's approximation matches that one curve |
| A border on a shape drawn by its own side style | have | `border` and `stroke` follow the outline |

## Parity

Every capability the leading cross-platform framework offers for text, fonts, colours, themes, visual modifiers and shapes, compared by what an app can do rather than by name. A look that only belongs to that framework's own design language is not a gap when the platform's own look is drawn instead. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Text

| Capability | Status | Notes |
|---|---|---|
| Plain text, mixed-style runs, tappable runs | have | `Text`, `Text.spans`, `Span.link`, `Span.onTap` |
| Line limit, no wrapping | have | `lineLimit`; one line plus `fixedSize` for unwrapped text |
| Ellipsis at head, middle or tail | have | `truncation` |
| Clipping with no ellipsis; fading at the edge | missing U-535 | `NSLineBreakMode.byClipping`, `ellipsize = null`; fade on one line only (a gradient mask layer, `setHorizontalFadingEdgeEnabled`) |
| Leading, centre, trailing alignment | have | flips in right-to-left |
| Justified alignment | missing U-535 | `NSTextAlignment.justified`, `setJustificationMode` |
| Text direction per text | have | `layoutDirection` |
| Locale per text (glyph choice for Han characters) | missing U-535 | `languageIdentifier` attribute, `setTextLocale` |
| Width of the longest line instead of the whole width | missing U-535 | measured in the core from line widths both platforms report |
| Shrinking to fit a width | missing U-535 | `adjustsFontSizeToFitWidth` with a minimum scale; `setAutoSizeTextTypeUniformWithConfiguration` |
| Line limit, alignment and truncation for a subtree | missing U-535 | environment values, as font and colour already are |
| Scaling with the user's text size, or not at all | have | `Font.textStyle`, `relativeTo: nil` |
| A limit on how far text scales | missing U-537 | clamped in the core before the size is sent; `maximumPointSize` on iOS |
| Selecting and copying one text | have | `selectable` |
| One selection across several texts | infeasible | each platform's selection lives inside one native text view |
| Selection colour | have | follows `tint` |
| Inline views in text (icons, images) | missing U-538 | `NSTextAttachment`; a sized `ReplacementSpan` with the view drawn in place on Android |
| Accessibility label for a text | planned U-810 | |

### Text style

| Capability | Status | Notes |
|---|---|---|
| Size, weight, italic, design, system family | have | `Font` |
| Fonts bundled with the app | planned U-501 | the open subtask |
| Fallback families | have | the platform's font cascade |
| Colour | have | `foregroundColor`, per span |
| Background colour of a run | missing U-536 | `backgroundColor` attribute, `BackgroundColorSpan` |
| Letter spacing | planned P3.18 ([proposal](#text-spacing-p318-part-of-u-536)) | `kern`, `setLetterSpacing` / `LetterSpacingSpan` |
| Word spacing | infeasible | neither `UILabel` nor `TextView` has a word spacing setting |
| Line height, paragraph spacing | planned P3.18 ([proposal](#text-spacing-p318-part-of-u-536)) | `NSParagraphStyle` minimum and maximum line height, `setLineHeight` / `LineHeightSpan.Standard` |
| Underline, strikethrough | have | `Span.underline`, `Span.strikethrough` |
| Overline | infeasible | neither attributed strings nor Android spans draw one |
| Decoration colour, style (double, dotted, dashed, wavy) and thickness | infeasible | `UnderlineSpan` and `StrikethroughSpan` have no colour, style or thickness; an iOS-only option would split the API |
| Text shadow | missing U-536 | `NSShadow`, `setShadowLayer` |
| Font features (tabular and monospaced digits, small caps, ligatures) | missing U-536 | font descriptor feature settings, `setFontFeatureSettings` |
| Variable font axes | missing U-536 | descriptor variation axes, `setFontVariationSettings` |
| Gradient text | have | a gradient `foregroundColor`: a pattern colour of the gradient drawn at the label's size on iOS, a `Shader` on the text paint on Android |
| Stroked text | missing U-536 | left out of U-539; a text style: `NSStrokeWidthAttributeName`, a stroke style on the text paint |
| Baseline alignment in rows | have | `firstBaseline`, `lastBaseline` |

### Colour

| Capability | Status | Notes |
|---|---|---|
| RGB and alpha, hex, opacity | have | `Color`, `hex`, `opacity` |
| Semantic colours, light and dark, high contrast | have | |
| HSL and HSV, mixing two colours, luminance and contrast ratio | missing U-545 | pure Vex |
| Linear, radial and angular gradients, with stops | have | one fill type, `Color`, made a gradient by `Color.linearGradient`, `radialGradient` and `angularGradient`, taken by `background`, `foregroundColor` and shape fills; no separate gradient modifiers. `CAGradientLayer` (axial, radial, conic); `LinearGradient`, `RadialGradient`, `SweepGradient` shaders |
| Repeated or mirrored gradients past their ends | deferred, not for 1.0 | `CAGradientLayer` only clamps, so iOS would repeat the stops itself; Android has `REPEAT` and `MIRROR` tile modes |
| Gradients transformed (rotated, skewed) in their own space | not a gap | a linear gradient's start and end points give any direction; the view's own transforms cover the rest |
| A palette generated from one seed colour | not a gap | the other framework's own design language; the theme takes any colours |

### Theme

| Capability | Status | Notes |
|---|---|---|
| App-wide colours, fonts, radii, spacing, nested per subtree | have | `Theme`, `.theme` |
| App-specific theme values | have | an `EnvironmentKey` |
| Per-control themes (button, toggle and field looks app-wide) | have | `.style(...)` and `.tint(...)` on any subtree |
| Forcing light or dark for the app or a subtree | missing U-544 | `overrideUserInterfaceStyle`; on Android the backend resolves dynamic colours with the forced scheme and sets the subtree's configuration `uiMode` |
| Animated theme changes | planned U-905 | colour animation |

### Visual modifiers

| Capability | Status | Notes |
|---|---|---|
| Background colour, background and overlay views | have | |
| Border, uniform | have | |
| Per-side borders; dashed and dotted borders | missing U-541 | sublayers or `CAShapeLayer.lineDashPattern`; `LayerDrawable` insets, `GradientDrawable.setStroke(width, color, dash, gap)` |
| Shadow | have | Android draws elevation only, as documented above |
| Several shadows on one view | infeasible | Android has one elevation per view |
| Opacity, hidden, disabled, tint | have | |
| Clipping to rectangle, rounded rectangle, circle, capsule | have | `clipShape` |
| Clipping to any path | missing U-542 | `CAShapeLayer` mask; `clipPath` in the container's `dispatchDraw` (Android outlines clip paths only from API 33) |
| Transforms: scale, rotation, rotation in 3D with perspective, anchor point | have | `scaleEffect`, `rotationEffect`, `rotation3DEffect`; layout is unchanged and hit testing follows the transformed shape. `CATransform3D` and `anchorPoint`; `scaleX`/`Y`, `rotation`, `rotationX`/`Y`, `cameraDistance`, `pivotX`/`Y` |
| Skew and 2D matrices | deferred, not for 1.0 | Android views take only scale, rotation, rotation about x and y, and translation, so skew needs the matrix applied when the parent draws the view |
| Fitting a view to its frame by scaling | have | `scaledToFit`: a transform from measured and offered sizes |
| Quarter-turn rotation that rotates layout | have | `quarterTurns`: the layout swaps axes, then a transform |
| Colour filters and blend modes on any view | infeasible | iOS has no public filter on a `CALayer` |
| Blurring a view's own content | infeasible | no public layer blur on iOS; `RenderEffect` on Android only |
| Blurring what is behind a view | missing U-543 | `UIVisualEffectView`; Android 12 and later `RenderEffect` over a captured backdrop, a translucent fill before |

### Shapes

| Capability | Status | Notes |
|---|---|---|
| Rectangle, rounded rectangle, circle, capsule; fill and stroke | have | `Shape`, `Outline` |
| Ellipse filling the frame | missing U-541 | `Outline.ellipse` |
| Different radius per corner | missing U-541 | a path on iOS (`maskedCorners` takes one radius); `setCornerRadii` on Android |
| Continuous (smooth) corners | planned P3.18 ([proposal](#continuous-corners-p318-part-of-u-541)) | `cornerCurve = .continuous`; the same curve as a path on Android |
| Paths: lines, arcs, curves, polygons; stroke caps, joins, dashes | missing U-542 | `CAShapeLayer` with a `CGPath`; `android.graphics.Path` drawn by the host view |
| Gradient fills | have | a gradient `Shape.fill`: a `CAGradientLayer` masked to the outline under the stroke; a shader on the fill paint |
| A free drawing canvas | planned | after 1.0, with the language's graphics roadmap |

## Language features used

- Optional enum fields (`FontWeight?`), static `let` presets found by `.name`, `copy(...)` on presets, struct methods returning `self.copy(...)`.
- Builder blocks of `Span` (a list of a struct type) and of views for `backgroundContent` and `overlay`.
- Enums with values (`Outline.roundedRectangle(radius:)`, written `.roundedRectangle(12)` with its value unlabelled, checked with the compiler) used both as view subjects and as modifier parameters.
- `Equatable` structs of structs (`Theme`) as environment values, compared to mark readers only when the theme changes.

## Language features missing

- **Enums that can grow** (before 1.0, syntax pending; [views and styling](views.md)): `TextStyle`, `TextAlignment`, `Truncation` and `Outline` must be complete until it lands.

`Font` is an all-`let` value struct of exactly 64 bytes: a float size, an italic flag, a `string` family (`""` for the system font, a temporary exception until optional strings pack into 16 bytes, when it goes back to `string?`) and four optional enums. It is stored inline and changed through `copy(...)`, so making or changing one allocates nothing. `Color` stays inline too: a dynamic colour refers to its dark side by a number into a table of the dark colours made, each kept once.
