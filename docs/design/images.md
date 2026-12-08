# Images

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-526 to U-529.

Images from the app's assets and from the network, icons from one shared name set, and the pipeline that bundles assets into both apps and reads them at run time. The shared rules, the ABI changes and the build slices are in [views and styling](views.md); the app's `assets/` folder is the [tool design](tool.md)'s.

## U-526 Images from assets

### API

`Image(name)` and `Image.url(url)` exist. The struct gains:

```swift
pub struct Image: Primitive {
    pub name: string
    /// What the image shows, read by assistive technologies; nil for an
    /// image that is only decoration, which they skip.
    pub label: string? = nil

    /// Returns an image decoded from [data], such as a photo the app holds.
    pub static fn bytes(data: Bytes, label: string? = nil) -> Image
    // Image.url(url:) in U-527.

    /// Returns this image taking the size it is offered, drawn in it by
    /// [mode].
    pub fn resizable(mode: ContentMode = .fit) -> Image
    /// Returns this image drawn as a shape in the foreground colour, ignoring
    /// its own colours, as icons are.
    pub fn template(on: bool = true) -> Image
}
```

```swift
Image("logo", label: "Acme")
Image("hero").resizable(mode: .fill).frame(height: 240).clipShape(.rectangle)
Image("badge").template().foregroundColor(.accent)
Image.bytes(photo.data, label: photo.caption).resizable()
```

- **Sizes.** An image takes its own size, in points: its pixel size over the density it was made for. `resizable` makes it take the size offered instead: with `.fit` the largest size with the image's aspect ratio inside the offer, so layout hugs what is drawn; with `.fill` the whole offer, drawn to cover it (clip it to keep it inside). On an axis offered nothing, a resizable image takes its own length there.
- **Names** are paths under `assets/images/` without the extension or density suffix: `assets/images/onboarding/step1@2x.png` is `Image("onboarding/step1")` (U-529). A name with no asset is a debug-build error naming the view and the name, and an empty image in release builds, reported to the app's error handler.
- **Labels.** Without a `label` an image is decoration and hidden from assistive technologies, so the accessible choice is explicit; U-811 can flag images in buttons or rows with no label.
- **Bytes** decode on the platform, at the size the image is drawn (as in U-527); they cross once, when the data changes. Their own size is their pixel size, read from the header and turned upright by its orientation (EXIF in JPEG, `irot` in HEIC).

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `asset` | image | string | yes | `""` | `[UIImage imageNamed:]` from the generated asset catalogue | the generated drawable resource, by the name the pipeline gave it |
| `contentMode` | image | enum: fit, fill | no | fit | `UIViewContentModeScaleAspectFit`, `ScaleAspectFill` | `ScaleType.FIT_CENTER`, `CENTER_CROP` |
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

What an image can be asked for, checked on both platforms. Items marked proposed need approval before they are built; costs are against the [performance](performance.md) budgets.

| Option | API | iOS | Android | Cost | Task |
|---|---|---|---|---|---|
| Asset, with 1x, 2x and 3x variants | `Image(name)` | asset catalogue, `imageNamed:` | density drawables | decoded once by the platform's cache | U-526, U-529 |
| Bytes | `Image.bytes(data)` | `CGImageSourceCreateThumbnailAtIndex` off the main thread | `ImageDecoder` off the main thread | one decode per data and drawn size | U-526 |
| Bytes at a density | proposed `Image.bytes(data, scale: 2)` | `imageWithCGImage:scale:` | pixel size over scale in the core | none | U-526 |
| File | proposed `Image.file(path)` | `CGImageSourceCreateWithURL` off the main thread | `ImageDecoder.createSource(File)` | as bytes, no copy into Vex | U-527 |
| Network | `Image.url(url)` | as bytes | as bytes | caches as U-527 | U-527 |
| Package assets | `Image("charts/legend")` | catalogue | drawables | none | U-529 |
| Own size, or the offer | `resizable()` | frame | frame | none | U-526 |
| Fit, fill (cover) | `resizable(mode: .fit / .fill)` | `ScaleAspectFit`, `ScaleAspectFill` | `FIT_CENTER`, `CENTER_CROP` | none | U-526 |
| Stretch, fit width, fit height, original size, scale down | proposed `ImageMode` cases `.stretch`, `.fitWidth`, `.fitHeight`, `.original`, `.scaleDown` | `ScaleToFill`; fit width and height pick fit or fill from the two aspect ratios at layout; `Center`; scale down picks fit or centre | `FIT_XY`; the same choice; `CENTER`; `CENTER_INSIDE` | one comparison per frame change | U-526 |
| Alignment of the drawn image | proposed `resizable(mode:alignment:)` | an image sublayer framed to the drawn rect, clipped | `ScaleType.MATRIX` set on size change | no allocation; the matrix and rect are reused | U-526 |
| Repeat (tile) | proposed `.tiled(axes:)` | `resizableImageWithCapInsets:resizingMode:` tile | `BitmapDrawable.setTileModeXY` | none per frame | U-526 |
| Centre slice (stretchable caps) | proposed `.capInsets(EdgeInsets)` | `resizableImageWithCapInsets:` stretch | a drawable drawing nine slices with preallocated rects | none per frame | U-526 |
| Template (colour, source-in) | `template()` | `AlwaysTemplate` and `tintColor` | `setImageTintList` | none | U-526 |
| Colour with another blend mode | proposed `.colorBlend(color, mode:)`, modes both platforms have: multiply, screen, overlay, darken, lighten, sourceAtop | one tinted copy rendered off the main thread per image, colour and mode | `BlendModeColorFilter` (API 29) | iOS: one render per change, held with the decoded image | U-526 |
| Opacity | `.opacity(...)` | `alpha` | `alpha` | none | built |
| Filter quality | proposed `.interpolation(.none / .low / .high)` | layer `magnificationFilter`, `minificationFilter` (trilinear for high) | `setFilterBitmap`, mipmaps for high | none | U-526 |
| Antialiasing | none: the backend turns edge antialiasing on for transformed images | `allowsEdgeAntialiasing` | paint antialias | none | U-526 |
| Decode size hints | none: always decoded at the drawn pixel size | thumbnail size | `setTargetSize` | the budget's rule | U-526, U-527 |
| Keeping the old image until the new one is drawn | none: always so | kept until the decode lands | same | none | U-526, U-527 |
| Fade in once loaded | proposed `.loadTransition(.fade)` | `UIView transition` on set | `ViewPropertyAnimator` alpha | one animation per load | U-527 |
| Loading progress and failure views | proposed `placeholder { phase in ... }` with `ImagePhase.loading(fraction:)`, `.failed(error:)` | core views | core views | events per load, not per frame | U-527 |
| Label, or hidden as decoration | `label:` | accessibility element with the image trait | `contentDescription` | none | U-526 |
| Mirrored in right-to-left layouts | proposed `.flipsForRightToLeft()` | `imageFlippedForRightToLeftLayoutDirection` | `scaleX = -1` on the view | none | U-526 |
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

    /// Returns this image showing [content] while it loads and if it fails.
    pub fn placeholder(content: [View]) -> Image
}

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
- **Placeholder** views are shown in the image's frame until the image is drawn, and again if loading fails. Without one, the frame is empty.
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
- **https on Android waits for TLS in `vex:net`** (see Language features missing): until then images from URLs load on iOS and headless only, and on Android show their placeholder, with a debug-build warning.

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
