# Images

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-526 to U-529.

Images from the app's assets and from the network, icons from one shared name set, and the pipeline that bundles assets into both apps and reads them at run time. The shared rules, the ABI changes and the build slices are in [views and styling](views.md); the app's `assets/` folder is the [tool design](tool.md)'s.

## U-526 Images from assets

### API

`Image(name)` and `Image.url(url)` exist. The struct gains (the options after `template` were added on 2026-12-08, from the parity table below):

```swift
pub struct Image: Primitive {
    pub name: string
    /// What the image shows, read by assistive technologies; nil for an
    /// image that is only decoration, which they skip.
    pub label: string? = nil

    /// Returns an image decoded from [data], such as a photo the app holds,
    /// at [scale] pixels per point.
    pub static fn bytes(data: Bytes, scale: float = 1, label: string? = nil) -> Image
    // Image.url(url:) and Image.file(path:) in U-527.

    /// Returns this image taking the size it is offered, drawn in it by
    /// [mode] and placed by [alignment].
    pub fn resizable(mode: ImageMode = .fit, alignment: Alignment = .center) -> Image
    /// Returns this image drawn as a shape in the foreground colour, ignoring
    /// its own colours, as icons are.
    pub fn template(on: bool = true) -> Image
    /// Returns this image repeating at its own size along [axes].
    pub fn tiled(axes: Axes = .both) -> Image
    /// Returns this image with its edges kept at their size while its middle
    /// stretches.
    pub fn capInsets(insets: EdgeInsets) -> Image
    /// Returns this image with [color] blended over its pixels by [mode].
    pub fn colorBlend(color: Color, mode: BlendMode = .multiply) -> Image
    /// Returns this image sampled by [quality] when drawn at another size.
    pub fn interpolation(quality: Interpolation) -> Image
    /// Returns this image mirrored in right-to-left layouts.
    pub fn flipsForRightToLeft(on: bool = true) -> Image
    /// Returns this image playing its animation when [on], or showing its
    /// first frame.
    pub fn animated(on: bool) -> Image
}

pub enum ImageMode { fit, fill, stretch, fitWidth, fitHeight, original, scaleDown }
@nonExhaustive
pub enum BlendMode { multiply, screen, overlay, darken, lighten, sourceAtop }
@nonExhaustive
pub enum Interpolation { none, low, high }
```

```swift
Image("logo", label: "Acme")
Image("hero").resizable(mode: .fill, alignment: .top).frame(height: 240).clipShape(.rectangle)
Image("badge").template().foregroundColor(.accent)
Image.bytes(photo.data, label: photo.caption).resizable()
Image("bubble").capInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
Image("paper").tiled()
Image("sprite").resizable().interpolation(.none)
Image("arrow").flipsForRightToLeft()
```

- **Sizes.** An image takes its own size, in points: its pixel size over the density it was made for. `resizable` makes it take the size offered instead: with `.fit` the largest size with the image's aspect ratio inside the offer, so layout hugs what is drawn, and `.scaleDown` the same but never larger than its own size; every other mode takes the whole offer and draws in it: `.fill` covering it (clip it to keep it inside), `.stretch` ignoring the aspect ratio, `.fitWidth` and `.fitHeight` matching one side, `.original` at its own size. On an axis offered nothing, a resizable image takes its own length there. `alignment` places the drawn image where it doesn't cover the frame or overflows it; leading and trailing follow the layout direction.
- **ImageMode, not ContentMode.** `aspectRatio(_:mode:)` keeps `ContentMode` (`fit`, `fill`): it sizes a box to a ratio, and the other image modes (stretch, one side, original size) have no meaning for a box with no pixels. `ImageMode` is how pixels are drawn in a frame; `.fit` and `.fill` read the same in both.
- **Tiles and cap insets** each make the image take the offer, as `resizable` does, and replace the mode: a tiled image repeats at its own size from the top leading corner, along one axis drawn once across the other at its own length; cap insets keep the edges at their size and stretch the middle, which is `.stretch` with slices. So `tiled` takes no `resizable`, no alignment and no cap insets; `capInsets` takes only `resizable(mode: .stretch)` (the same thing said twice) and no alignment; insets that leave no middle in the image are a mistake; alignment needs a resizable mode that keeps the aspect ratio. `template` and `colorBlend` both colour the image, so they don't combine. Each of these mistakes stops debug builds with a message naming the image, where it was made and what to change; release builds report it to the app's error handler and draw as written.
- **Colour.** A one-colour icon takes the foreground colour with `template()` (and `foregroundColor` above it), which draws its shape in that colour and needs no blend. `colorBlend` is for colouring a picture: every mode but `.sourceAtop` also colours transparent pixels, as the blend formulas say on both platforms. While a blended copy is being made (iOS draws one off the main thread per image, colour and mode), the previous rendering stays; the untinted image is never shown in between. Android applies the blend as a colour filter while drawing, with no copy.
- **Animated images** (GIF, animated WebP) play from bytes, files and URLs, and pause while off screen. Under Reduce Motion (iOS) or with animations off (Android's animator duration scale 0) they show their first frame, unless `.animated(true)` is written. Frames decode off the main thread at the drawn size; iOS keeps them all while they fit in 16 MB and past that decodes each one frame ahead as it plays. Android needs no cap of its own: `AnimatedImageDrawable` never keeps an animation's frames, it decodes each one as it plays into a buffer or two at the target size, so its memory is a few frames whatever the animation's length. An animated asset plays once U-529 bundles it as data; until then an asset shows its first frame.
- **Names** are paths under `assets/images/` without the extension or density suffix: `assets/images/onboarding/step1@2x.png` is `Image("onboarding/step1")` (U-529). A name with no asset is a debug-build error naming the view and the name, and an empty image in release builds, reported to the app's error handler, once U-529 tells the core which assets are bundled; until then it is an empty image.
- **Labels.** Without a `label` an image is decoration and hidden from assistive technologies, so the accessible choice is explicit; U-811 can flag images in buttons or rows with no label.
- **Bytes** decode on the platform, at the size the image is drawn (as in U-527); they cross once, when the data changes. Their own size is their pixel size over `scale`, read from the header and turned upright by its orientation (EXIF in JPEG, `irot` in HEIC). Bytes that aren't an image take no size and show nothing, never a crash; with U-527 they also give the failed phase (`ImageError.decode`) to the placeholder.

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `asset` | image | string | yes | `""` | `[UIImage imageNamed:]` from the generated asset catalogue | the generated drawable resource, by the name the pipeline gave it |
| `contentMode` | image | enum: fit, fill, stretch, fitWidth, fitHeight, original, scaleDown | no | fit | the drawn rect, from the mode, alignment and the image's size, frames a sublayer holding the image | the same rect as `ScaleType.MATRIX` |
| `imageAlignment` | image | enum: the nine of `Alignment` | no | center | as above | as above |
| `tile` | image | enum: none, horizontal, vertical, both | no | none | a pattern colour of the image | a `BitmapShader` with `REPEAT` |
| `capInsets` | image | insets | no | 0,0,0,0 | the layer's `contentsCenter` | nine `drawBitmap` slices, rects preallocated |
| `blendColor`, `blendMode` | image | colour, enum | no | clear, multiply | a copy drawn off the main thread with the `CGBlendMode` | `BlendModeColorFilter` |
| `interpolation` | image | enum: low, none, high | no | low | layer `magnificationFilter`, `minificationFilter` (trilinear for high) | `setFilterBitmap`, `setHasMipMap` for high |
| `flipsForRightToLeft` | image | bool | no | false | the sublayer scaled by -1 across in right-to-left layouts | the matrix scaled by -1 across |
| `animation` | image | enum: automatic, on, off | no | automatic | frames shown from a display link | `AnimatedImageDrawable.start`, `stop` |
| `imageScale` | image | float | yes | 1 | the decoded image's scale | the own size in dp |
| `resizable` | image | bool | yes | false | none (the frame decides) | none |
| `template` | image | bool | no | false | `imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate` with `tintColor` the foreground colour | `setImageTintList` with the foreground colour |
| `imageData` | image | bytes | yes | none | decoded off the main thread with `CGImageSourceCreateThumbnailAtIndex` at the drawn pixel size, then set on the main thread | `ImageDecoder` with `setTargetSize` (API 28), off the main thread |

An image measures by description: the backend answers an asset's size in points, and for bytes the core reads the pixel size from the data's header (PNG, JPEG, WebP, HEIC), so measuring never decodes.

### Headless

`image (Image) asset="hero" contentMode=fill resizable=true 0,0 390x240`. The headless backend measures assets from the files themselves: it reads each image's pixel size from its header in the project's `assets/images/` and divides by its density, so frames in tests are the ones on devices. `label` prints as `accessibilityLabel="Acme"`.

### Accessibility

An image with a label is an image element with that label; one without is hidden. A template image's colour follows contrast settings like text.

### Environment

Reads the foreground colour, for template images.

### Parity

What an image can be asked for, checked on both platforms; every item is approved (2026-12-08). Costs are against the [performance](performance.md) budgets.

| Option | API | iOS | Android | Cost | Task |
|---|---|---|---|---|---|
| Asset, with 1x, 2x and 3x variants | `Image(name)` | asset catalogue, `imageNamed:` | density drawables | decoded once by the platform's cache | U-526, U-529 |
| Bytes | `Image.bytes(data)` | `CGImageSourceCreateThumbnailAtIndex` off the main thread | `ImageDecoder` off the main thread | one decode per data and drawn size | U-526 |
| Bytes at a density | `Image.bytes(data, scale: 2)` | `imageWithCGImage:scale:` | pixel size over scale in the core | none | U-526 |
| File | `Image.file(path)` | `CGImageSourceCreateWithURL` off the main thread | `ImageDecoder.createSource(File)` | as bytes, no copy into Vex | U-527 |
| Network | `Image.url(url)` | as bytes | as bytes | caches as U-527 | U-527 |
| Package assets | `Image("charts/legend")` | catalogue | drawables | none | U-529 |
| Own size, or the offer | `resizable()` | frame | frame | none | U-526 |
| Fit, fill (cover) | `resizable(mode: .fit / .fill)` | `ScaleAspectFit`, `ScaleAspectFill` | `FIT_CENTER`, `CENTER_CROP` | none | U-526 |
| Stretch, fit width, fit height, original size, scale down | `ImageMode` cases `.stretch`, `.fitWidth`, `.fitHeight`, `.original`, `.scaleDown` | `ScaleToFill`; fit width and height pick fit or fill from the two aspect ratios at layout; `Center`; scale down picks fit or centre | `FIT_XY`; the same choice; `CENTER`; `CENTER_INSIDE` | one comparison per frame change | U-526 |
| Alignment of the drawn image | `resizable(mode:alignment:)` | an image sublayer framed to the drawn rect, clipped | `ScaleType.MATRIX` set on size change | no allocation; the matrix and rect are reused | U-526 |
| Repeat (tile) | `.tiled(axes:)` | `resizableImageWithCapInsets:resizingMode:` tile | `BitmapDrawable.setTileModeXY` | none per frame | U-526 |
| Centre slice (stretchable caps) | `.capInsets(EdgeInsets)` | `resizableImageWithCapInsets:` stretch | a drawable drawing nine slices with preallocated rects | none per frame | U-526 |
| Template (colour, source-in) | `template()` | `AlwaysTemplate` and `tintColor` | `setImageTintList` | none | U-526 |
| Colour with another blend mode | `.colorBlend(color, mode:)`, modes both platforms have: multiply, screen, overlay, darken, lighten, sourceAtop | one tinted copy rendered off the main thread per image, colour and mode | `BlendModeColorFilter` (API 29) | iOS: one render per change, held with the decoded image | U-526 |
| Opacity | `.opacity(...)` | `alpha` | `alpha` | none | built |
| Filter quality | `.interpolation(.none / .low / .high)` | layer `magnificationFilter`, `minificationFilter` (trilinear for high) | `setFilterBitmap`, mipmaps for high | none | U-526 |
| Antialiasing | none: the backend turns edge antialiasing on for transformed images | `allowsEdgeAntialiasing` | paint antialias | none | U-526 |
| Decode size hints | none: always decoded at the drawn pixel size | thumbnail size | `setTargetSize` | the budget's rule | U-526, U-527 |
| Keeping the old image until the new one is drawn | none: always so | kept until the decode lands | same | none | U-526, U-527 |
| Fade in once loaded | `.loadTransition(.fade)` | `UIView transition` on set | `ViewPropertyAnimator` alpha | one animation per load | U-527 |
| Loading progress and failure views | `placeholder { phase in ... }` with `ImagePhase.loading(fraction:)`, `.failed(error:)` | core views | core views | events per load, not per frame | U-527 |
| Accessibility label | `label: "..."` | accessibility element with the image trait | `contentDescription` | none | U-526 |
| Hidden as decoration | no `label` | not an accessibility element | no `contentDescription` | none | U-526 |
| Mirrored in right-to-left layouts | `.flipsForRightToLeft()` | `imageFlippedForRightToLeftLayoutDirection` | `scaleX = -1` on the view | none | U-526 |
| Animated GIF and WebP | proposed: plays by default, `.animated(false)` for the first frame | `CGAnimateImageDataWithBlock`, frames decoded off the main thread | `AnimatedImageDrawable.start()` | frame decodes off the main thread; paused when hidden or parked | U-526, U-527 |
| Icons from the shared set | `Icon(.name)` | system symbols | generated drawables | none | U-528 |

Nothing in the list is infeasible on either platform without AndroidX.

## U-527 Images from URLs

### API

```swift
pub struct Image {
    // ...

    /// Returns an image loaded from [url], over https.
    pub static fn url(url: string, label: string? = nil) -> Image

    /// Returns an image decoded from the file at [path] off the main thread.
    pub static fn file(path: string, scale: float = 1, label: string? = nil) -> Image

    /// Returns this image showing the view [content] gives in its place
    /// while it loads and if it fails, for each phase.
    pub fn placeholder(content: fn(ImagePhase) -> View) -> View
    /// Returns this image appearing by [transition] once it is decoded.
    pub fn loadTransition(transition: ImageTransition) -> Image
}

/// Where an image that isn't drawn yet is, as its placeholder sees it.
pub enum ImagePhase {
    /// [fraction] is how much has loaded, or nil when the size isn't known.
    loading(fraction: float?)
    failed(error: ImageError)
}

/// Why an image couldn't be shown.
@nonExhaustive
pub enum ImageError { network(reason: string), decode, notFound(path: string), cancelled }

/// How an image appears once decoded: at once, or faded in (at once under
/// reduced motion).
@nonExhaustive
pub enum ImageTransition { none, fade }

/// Loads the bytes of images from URLs: the framework's cached loader unless
/// a view above sets another.
pub struct ImageLoader: Equatable {
    pub load: async fn(string) throws -> Bytes
}

pub extension View {
    /// Returns this view loading the images below it with [loader].
    fn imageLoader(loader: ImageLoader) -> View
}
```

```swift
Image.url(user.avatarUrl, label: user.name)
    .resizable(mode: .fill)
    .placeholder { Shape(.circle, fill: .fill) }
    .frame(width: 40, height: 40)
    .clipShape(.circle)
```

- **Sizing.** An image from a URL doesn't know its size before it loads, so it takes the size offered, as today; give it a frame, an aspect ratio or `resizable`. Once loaded, a non-resizable image takes its own size, which moves the layout; that is why a frame is the usual choice.
- **Placeholder** views are shown over the image, in a stack with it, until the image is drawn, and again if loading fails; the builder gets the phase, so a view can show progress or say why it failed. `placeholder` returns a view, not an image, so the image's own options come before it. Without one, the frame is empty.
- **Phases.** The backend sends `imageLoad` once an image from a file, bytes or the network is decoded (phase `ended`, its pixel size in `dx`, `dy`) or can't be (`cancelled`, the error in `serial`: 1 network, 2 decode, 3 notFound, 4 cancelled). Bytes with no image header fail at once in the core. A missing file or bad data is a failed phase, never a crash.
- **Files** (`Image.file`) take an absolute path (a relative one is taken from the process's working directory, which apps don't control) and are read off the main thread (mapped on iOS, `ImageDecoder.createSource(File)` on Android) and decoded at the drawn size like bytes. Like a URL, a file image takes the size offered until it is decoded, then its own size. Headless reads the file's header at the next pump.
- **Load transition.** `.fade` fades the image in over 0.25 s when it first appears (`CATransition` on iOS, an alpha animation on Android), and shows it at once under Reduce Motion or with animations off.
- **Loading in Vex.** The default loader is written in Vex on `vex:http`, with two bounded caches of encoded bytes: in memory (32 MB, least recently used out first) and on disk in the platform's caches folder (200 MB, oldest read first out), keyed by the SHA-256 of the URL, honouring `Cache-Control: max-age` and `no-store`. Requests for the same URL share one download.
- **Downloads belong to the loader, waits to the image.** Each download runs in a task scope owned by the image loader (a language feature on its way; see Language features missing), not in the task of the image that asked first. An image's element only waits for the result, and that wait is cancelled when the image leaves the screen or its list row is parked. A download is cancelled when no image waits for it any more, so a shared download isn't cancelled when one of its views goes away.
- **Image ids.** The core gives each decoded-image source an id: one per entry of the encoded cache, and one per `Image.bytes` data. The id, not the URL, is what the backend sees.
- **Downsampling.** The bytes go to the backend with the size the image is drawn at, and the backend decodes at that pixel size, never at the full size of the file: a 4000-pixel photo in a 100-point cell decodes to 300 pixels on a 3x screen.
- **Only https**, as both platforms require by default; an `http` URL is a debug-build error.
- **Tests and apps** set their own loader with `.imageLoader(...)`: tests return bytes from files, apps add authentication headers.

### Platforms

| | iOS | Android |
|---|---|---|
| decoding | `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize` on a background queue | `ImageDecoder.createSource` with `setTargetSize` on a background executor |
| decoded cache | an `NSCache` of decoded images keyed by image id and pixel size, its `totalCostLimit` in bytes | an `LruCache` of bitmaps keyed the same way, `sizeOf` in bytes, bounded by an eighth of the app's memory class |

- The core sends `imageId` (int), `imageData` (the bytes) and `decodeSize` (vector, the pixel size) when loaded, all part of ABI 2.0; a backend whose cache holds that id at that size skips decoding; the backend decodes off the main thread and sets the image on the main thread, then sends `imageLoad` (new event) with phase `ended` and the pixel size in `dx`, `dy`, or `cancelled` when the data can't be decoded. The core hides the placeholder on `ended`.
- **The decoded cache is the one cache a backend keeps** ([views and styling](views.md), decision 9): without it, every rebind of a list cell would decode again on scroll. It is bounded by bytes, keyed by the core's image id and pixel size, holds only decoded pixels of bytes the core sent, and is cleared on memory warnings (`UIApplicationDidReceiveMemoryWarningNotification`, `onTrimMemory`).
- The caches folder comes from the platform at start-up (`NSCachesDirectory`, `Context.getCacheDir()`) through the backend.
- **Loading on the platform, for now** (2026-12-09). Until `vex:net` has TLS on Android and task scopes land, each backend loads URLs itself: iOS with a shared `NSURLSession` whose `NSURLCache` holds 32 MB in memory and 200 MB on disk in `Caches/vex-images`, Android with `HttpURLConnection` on four network threads, an `LruCache` of 32 MB of encoded bytes and an `HttpResponseCache` of 200 MB in `cacheDir/vex-images`, cleared from memory on `onTrimMemory`. Both share one download between images of one address, honour the server's caching headers, decode at the drawn size as for bytes, and send `imageLoad` (serial 1 on failure). The core treats a URL image like a file image: it takes the offer until decoded, then its own size. The app template asks for `INTERNET`. `ImageLoader` and the Vex loader replace this once the language features are in.

### Headless

`image (Image) url=https://example.com/a.png load=loading 0,0 40x40` with the placeholder's views as its children while loading; `load=loaded 600x400` after. `ViewTester` sets a loader that fails every URL unless the test gives one: `ViewTester(root, imageLoader: ImageLoader(load: testing.imageFiles("test/images")))`.

### Accessibility

As for asset images. While loading, an image with a label is announced with its label; placeholders are hidden.

## U-528 Icons

### API

```swift
/// A symbol from the shared icon set, drawn at the size of the current font.
pub struct Icon: Primitive {
    pub name: IconName
    /// What the icon means, read by assistive technologies; nil for one
    /// that is decoration.
    pub label: string? = nil
}

/// The name of an icon on each platform: a system symbol on iOS, a drawable
/// on Android.
pub struct IconName: Hashable {
    /// The name of the system symbol on iOS.
    pub ios: string
    /// The name of the drawable on Android.
    pub android: string

    pub static let add: IconName
    pub static let trash: IconName
    // ... the shared set below ...
}

/// A title with an icon before it, read as its title.
pub struct Label: View {
    pub title: string
    pub icon: IconName
}
```

```swift
Icon(.bell)
Icon(.heartFill, label: "Liked").foregroundColor(.error)
Icon(.settings).font(.title)
Label("Due tomorrow", icon: .calendar).foregroundColor(.secondary)
Button("Add", icon: .add) { add() }
```

- **Size and weight follow the font**, as icons do in text on both platforms: an icon in `.title` is as large as title text, and bold text gives a bolder symbol where the platform has weights (iOS symbols; Android drawables have one weight).
- **Colour** is the foreground colour; inside a control, the control's tint.
- **The shared set** is a struct with static members, not an enum, so apps add icons of their own (`IconName(ios: "leaf.fill", android: "vx_icon_leaf")`) with an SVG in `assets/icons/` that becomes its Android drawable (U-529).
- `Label` is a container holding a `Row` with first-baseline alignment of an `Icon` and a `Text`, its title sent as the container's `accessibilityLabel`, so assistive technologies read it as one element of static text: `container (Label) accessibilityLabel="Due tomorrow" traits=staticText`, the icon and text inside. On iOS a container with a label is an accessibility element, which hides the views it holds.
- **The icon's baseline** sits 0.8 of its height down from its top (`iconBaseline`), about where text of the icon's font has its baseline in a line as tall. It is a chosen ratio, not a measure of the symbol, so an icon beside text of its font lines up with it.

The first shared set, about sixty names, one per role, each with a filled variant where both platforms have one (`heart`, `heartFill`):

| Group | Names |
|---|---|
| Actions | `add`, `remove`, `close`, `check`, `edit`, `trash`, `share`, `copy`, `search`, `filter`, `sort`, `refresh`, `download`, `upload`, `send`, `pin`, `more`, `moreVertical` |
| Navigation | `back`, `forward`, `chevronUp`, `chevronDown`, `chevronLeading`, `chevronTrailing`, `home`, `menu`, `external` |
| Objects | `bell`, `calendar`, `clock`, `camera`, `photo`, `document`, `folder`, `mail`, `message`, `phone`, `location`, `link`, `lock`, `key`, `cart`, `tag`, `bookmark`, `flag` |
| People and state | `person`, `people`, `heart`, `star`, `info`, `warning`, `error`, `help`, `checkCircle`, `settings`, `eye`, `eyeOff` |

Each name maps to an SF Symbol (`add` to `plus`, `trash` to `trash`, `more` to `ellipsis`, `chevronTrailing` to `chevron.forward`) and to a Material Symbols drawable (`add`, `delete`, `more_horiz`, `chevron_right`, mirrored in right-to-left layouts); a filled variant takes the symbol's `.fill` name and the drawable's `_fill` one. The full table is `IconName`'s static members in `lib/src/views/icon.vx`. A view test that runs on iOS checks that every name draws a symbol; the drawable names are checked when the Gradle plugin generates them, with the Android backend. A shared name means the same intent on each platform, not the same shape; iOS's 'more' glyph is the horizontal ellipsis, so `moreVertical` draws `ellipsis` there, and it stays so.

### Platforms

| | iOS | Android |
|---|---|---|
| drawing | `[UIImage systemImageNamed:withConfiguration:]` with a `UIImageSymbolConfiguration` of the font's point size and weight, in a `UIImageView`, `tintColor` the foreground colour | a `VectorDrawable` generated at build time, in an `ImageView` with `setImageTintList`, sized to the font's line height |
| mirroring | symbols with `.forward` and `.backward` names flip by themselves | drawables marked `autoMirrored` |

- **Android drawables are generated for the icons the app uses.** The Gradle plugin collects the icon names the build uses (the shared set's static members the app's code reaches, and app icons from `assets/icons/`) and writes a `VectorDrawable` for each from the Material Symbols sources (Apache 2.0), so the app ships only those, never the whole symbols font. A name used only through a value the build can't see, such as one read from a file, is listed in `[assets] icons` in `package.toml`.

`Icon` is an `image` with a new property `symbol` (string, affects layout, `""`): the platform's name, chosen by the core. It takes the font properties for its size and weight.

### Headless

`image (Icon) symbol="bell" 0,0 20x20`, the iOS name; an icon measures as a square of the font's line height (1.25 times its size), as text does in the headless metrics.

### Accessibility

As images: labelled icons are image elements, unlabelled ones hidden. In a button, the button's title is the label; a `Label` is read as its title.

## U-529 The assets pipeline

### Layout and names

```text
assets/
  images/          Image("name"): PNG, JPEG, WebP, HEIC with @2x and @3x variants; SVG and PDF as vectors
  icons/           SVG drawn as IconName(android:) on Android, as image assets on iOS
  fonts/           TTF and OTF; each family by the name inside its files
  files/           anything else, read at run time with Asset
  icon.png         the app icon's source (tool design), not bundled as an asset
```

```toml
# package.toml: only where the defaults don't do
[assets]
icons = ["star", "starFill"]                 # icon names used only through values the build can't see
"images/badge" = { template = true }         # same as .template() everywhere
"images/map" = { vector = "rasterize" }      # PDF or SVG drawn at build time on Android
```

- **Folders decide the kind**, so most apps need no options file. A name is the path under its folder without the extension or density suffix.
- **Densities.** `name.png` is 1x, `name@2x.png` and `name@3x.png` the others; a missing density is scaled by the platform from the nearest.
- **Packages** bundle assets the same way from their own `assets/`; their names start with the package's: `Image("charts/legend")` from `package:charts`.
- **Options** live in an `[assets]` table of `package.toml`, beside `[app]`, which keeps holding only platform levels ([tool design](tool.md)). A separate file is used only if the table grows too large to read well as TOML. `package:ui` owns the table (`owns = ["assets"]` in its `[package]`), so `vex` checks only its TOML syntax and the tools read it from `vex build --print-app-info --json`, under `sections`.

### Reading files at run time

```swift
/// A file bundled with the app under `assets/files/`, or a package's.
pub struct Asset {
    pub path: string

    /// Returns the file's contents.
    pub async fn bytes() throws(AssetError) -> Bytes
    /// Returns the file's contents as UTF-8 text.
    pub async fn text() throws(AssetError) -> string
}

/// Why an asset couldn't be read.
pub enum AssetError: Error {
    notFound(path: string)
    unreadable(path: string, reason: string)
}
```

```swift
let cities: [City] = try json.decode(try await Asset("data/cities.json").text())
```

Reads run on an isolate, so a large file doesn't stall a frame. iOS reads from the app bundle's `assets/files/` with `vex:fs`; Android reads from the APK's assets through `AAssetManager` in the C half (`AAssetManager_fromJava` once at start-up), with no JNI call per read; headless reads the project's `assets/files/`.

### Build

| Kind | iOS (`vex build --xcode`, the "Build Vex" phase) | Android (the Gradle plugin) |
|---|---|---|
| images | an asset catalogue `ios/Vex/Assets.xcassets` with one image set per name, its densities as slots and vectors with Preserve Vector Data, compiled by Xcode's own asset step | `drawable-mdpi`, `-xhdpi`, `-xxhdpi` resources from 1x, 2x and 3x; SVG converted to `VectorDrawable`, or rasterised per density with `vector = "rasterize"` |
| icons | image sets in the same catalogue, as templates | `VectorDrawable`s |
| fonts | copied into the bundle's `assets/fonts/` and registered at start-up (U-501) | `assets/fonts/` in the APK, loaded with `Typeface.createFromAsset` |
| files | copied into the bundle's `assets/files/` | `assets/files/` in the APK |

- **As built** (2026-12-09): images only. On iOS the template's "Vex Assets" build phase, first in the target, runs `vex build --xcode-assets`, which writes `ios/Vex/Assets.xcassets` (one image set per name, namespace folders for `a/b` names, `template-rendering-intent` from `[assets]`, vectors with Preserve Vector Data), writing only changed files and removing sets of assets gone; `vex build --config-only` writes it too. On Android the plugin's `vexAssets<Variant>` task writes `drawable-mdpi`, `-xhdpi`, `-xxhdpi` copies named `vx_` and the FNV-1a hash of the name, keeps them from the shrinker, and lists `[assets]` templates in a `vx_template_assets` array the backend reads once. Both report files they can't bundle (Android takes PNG, JPEG, WebP and GIF; SVG and PDF on Android, icons, fonts, files, `Asset` and packages' assets are still to come).
- `ios/Vex/` is generated already; the app template's Xcode project references `Vex/Assets.xcassets` and the folder `Vex/assets` once, so new assets need no project edit. Android resources come from a generated source set the plugin adds.
- Android resource names allow only lower-case letters, digits and underscores, so the plugin names each `vx_` and a hash of the asset's name, and writes the table the backend looks names up in.
- `vex build` reports a missing density, an image whose densities differ in aspect ratio, two assets with one name, and a font file whose family can't be read, each naming the file.
- Changing assets falls back from hot reload to a rebuild, as the [hot reload](hot-reload.md) design already does for `assets/`.

### Headless

The view tester reads the project's assets directly: images for their sizes (U-526), files for `Asset`. No build step runs for `vex test`.

### Accessibility

None of its own.

## Language features used

- Static constructors as forms (`Image.bytes`, `Image.url`), struct methods returning `self.copy(...)`, builder blocks for placeholders.
- `throws(AssetError)` with an error enum; `async` reads on an isolate (`isolate.run`).
- `vex:http` with a shared client, `vex:fs` for the disk cache, `vex:crypto` for SHA-256 keys, cancellation of tasks for downloads.
- A struct holding an async function as an environment value (`ImageLoader`), compared by the function's identity; checked with the compiler at `VEX_COMMIT`.

## Language features missing

- **TLS on Android** (Next; [views and styling](views.md)): `vex:http` can't load `https` images on Android until `vex:net` has TLS for `android-*` targets, so U-527 is iOS and headless only until then.
- **Task scopes** (Now, filed): the loader owns its downloads in one, so shared downloads outlive the image that started them.
