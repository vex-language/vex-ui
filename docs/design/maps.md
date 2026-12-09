# Maps and location

Status: proposal (2026-12-09), for approval with its public API. P3.19, U-1101 to U-1104, U-1112.

Google Maps as the first package outside `package:ui` that wraps a native SDK, and a small `location` package beside it. It is also the test of the package system with real native dependencies: a Swift package on iOS, a Maven artifact on Android, an API key per platform, and native views registered with the backends through a public extension point that every native-view package will use. Choices open for review are marked **Proposal**; new public names are collected under New public API, and what the toolchain must add under Language features missing.

## Goals

- An app adds maps with one `package.toml` line and a key, and nothing else: no Xcode or Gradle edits, no CocoaPods, no manual manifest entries.
- Core Vex UI stays free of Google Play services, AndroidX and every third-party SDK. Only apps that depend on a package get its native dependencies.
- The native map owns rendering and gestures. Vex does no per-frame work while the user pans, and updates reach the map as diffs.
- Every option of the leading mobile map bindings is listed below with its status; the view isn't done while a planned row is missing.

## Packages

| Package | Holds | Native dependencies |
|---|---|---|
| `google_maps` | `GoogleMap`, markers, shapes, camera, `MapController`, `Geocoder` | GoogleMaps SDK for iOS; `play-services-maps` on Android |
| `location` | Permission, current location, updates, accuracy | none: Core Location on iOS, `LocationManager` on Android |

**Proposal: `google_maps`, named after the provider.** The package brings Play services and a Google key, which an app should choose knowingly; a later `maps` package can offer MapKit on iOS (U-1112) behind the same kind of view, and own the `[maps]` section, without renaming anything here.

**Proposal: location in a sibling package.** Many apps need a position without a map (SpareMate's address form, delivery tracking, weather), and a map package would force Play services and a large iOS SDK on them. `location` uses only platform APIs, so it adds nothing to an app's size or licences. `GoogleMap(myLocation: true)` asks for permission through `location`, which `google_maps` depends on.

Both live in this repository as `packages/google_maps/` and `packages/location/`, with tags `google_maps/v0.1.0` and `location/v0.1.0`, and apps depend on them through git so `vex get`, `package.lock`, the read-only cache and the checksum log are exercised as any third-party package would be:

```toml
[dependencies]
ui = { sdk = "ui", version = "0.1" }
google_maps = { git = "https://github.com/vex-language/vex-ui", path = "packages/google_maps", version = "0.1" }
```

Each package keeps the SDK layout: `lib/` (Vex), `test/` (headless tests), `platform/ios/` (Objective-C), `platform/android/` (Kotlin), `package.toml`.

## The extension point: platform views

`PlatformView` (U-1101, proposed in [render pipeline](render-pipeline.md#platform-views)) becomes public. It is the one open primitive; everything else a package offers is a composed view around it.

```swift
/// A native view made by a factory a package registers with each backend.
pub struct PlatformView: Primitive {
    /// The factory's name, `<package>.<view>`.
    pub kind: string
    /// Properties, compared entry by entry; only changed entries reach the factory.
    pub props: [string: PlatformValue] = [:]
    /// Keyed collections, compared item by item by key, such as markers by id.
    pub items: [string: [string: PlatformValue]] = [:]
    /// Properties read once, when the native view is made.
    pub creation: [string: PlatformValue] = [:]
    /// Handlers of the events the native view sends.
    pub events: [string: fn(PlatformValue)] = [:]
    /// Accessibility identifier of the native view, as for every primitive.
    pub id: string? = nil
}

/// A value a platform view property or event carries.
pub enum PlatformValue {
    case none
    case bool(bool)
    case int(int)
    case float(float)
    case string(string)
    case color(Color)
    case bytes(Bytes)
    case list([PlatformValue])
    case record([string: PlatformValue])
}
```

- **ABI 2.x additions** (a minor bump, [platform contract](platform-contract.md#versioning-and-adding-an-operation)): `setItem` and `removeItem` operations carrying the collection name, the key and the value; the `list` and `record` value kinds, decoded as `NSArray` and `NSDictionary` on iOS and `List` and `Map` on Android; and creation properties, sent with `create` so a factory can pass them to the native constructor (Android's lite mode and map id exist only there). A changed creation property makes the view again, as a changed kind does.
- **Factory operations** grow from create, set, measure and destroy to: `create(host, creation)`, `set(view, name, value)`, `setItem(view, collection, key, value)`, `removeItem(view, collection, key)`, `measure`, `destroy`. A removed property arrives as `set` with `none`.
- **Names are interned**, collection keys too, per view and dropped with it, so a frame sends integers and a map with changing marker ids doesn't grow a global table.
- **The host object** gives a factory `emit(name, value)`, the view's environment (colour scheme, layout direction, text scale), and on Android the activity's lifecycle (`onStart`, `onResume`, `onPause`, `onStop`, `onLowMemory`, `onSaveInstanceState`), which `MapView` must receive. Callbacks arrive on the main thread (U-1105).
- **Measuring.** A factory may answer `measure`; without one the view takes the proposal, as a map does.
- **Registration.** Each package names a registration function per platform in its `package.toml` (below). The framework generates a registrant that calls every package's function at start-up, before `vxui_attach`, and passes it the values of the package's own section of the app's `package.toml`. Factories live in the host, so they survive a hot reload.
- **Headless** needs no factory: it prints the kind, properties and items, and tests send events through the view tester (`tester.emit(id, "camera", value)`).
- **As built (slice 1).** Vex enum cases can't be named after built-in types, so `PlatformValue`'s cases are `none`, `boolValue`, `intValue`, `floatValue`, `stringValue`, `colorValue`, `bytesValue`, `listValue` and `recordValue`, as the enum already had for controls. The accessibility identifier comes from `.testId(...)`, as for every view, rather than an `id` field. Item keys travel as strings rather than interned numbers, so nothing per key is kept. Measuring through the factory is not built, since a map takes the proposal. The [platform contract](platform-contract.md#platform-view-factories) has the records.

## Native code and dependencies

Native code is declared in `[native.ios]` and `[native.android]`, sections vex reads itself and checks (P3.19c, vex-lang #361), so any package can write them and `vex bind ios` and `vex bind android` will read the same keys:

```toml
[package]
name = "google_maps"
version = "0.1.0"
owns = ["google_maps"]

[dependencies]
location = { git = "https://github.com/vex-language/vex-ui", path = "packages/location", version = "0.1" }

[native.ios]
swift-packages = [{ url = "https://github.com/googlemaps/ios-maps-sdk", version = "10.4.0", products = ["GoogleMaps"] }]
sources = ["platform/ios"]
register = "VXGoogleMapsRegister"
min-ios = "16.0"
licenses = ["platform/ios/NOTICE"]
env = { VEX_GOOGLE_MAPS_IOS_KEY = "google_maps.ios-key" }

[native.android]
dependencies = [{ coordinate = "com.google.android.gms:play-services-maps", version = "19.2.0" }]
sources = ["platform/android/kotlin"]
register = "org.vexlang.google_maps.Registrant"
proguard = ["platform/android/proguard-rules.pro"]
min-sdk = 23
licenses = ["platform/android/NOTICE"]
env = { VEX_GOOGLE_MAPS_ANDROID_KEY = "google_maps.android-key" }

[native.android.manifest]
features = ["android.hardware.location.gps"]

[native.android.manifest.meta-data]
"com.google.android.geo.API_KEY" = "${mapsKey}"

[native.android.placeholders]
mapsKey = "google_maps.android-key"
```

Versions are examples; the build slice pins the current releases.

### iOS

- **One local Swift package for all native packages.** The extension writes `ios/Vex/Packages/` (git-ignored, rewritten when it changes, from `vex build --print-app-info --json`'s `packages`): a `Package.swift` with one target per native package (`Vex` and its name in upper camel case), holding a copy of its `sources` (Objective-C or Swift, not both), depending on its `swift-packages` products with `exact:` versions and on a header-only `VexUI` target with `VXUIPlatformView.h`, plus a `VexPackages` target whose generated registrant calls each `register` function as `void VXGoogleMapsRegister(NSDictionary<NSString *, NSString *> *settings)`. The settings, the app's values of the package's owned sections with `env` overrides, travel in the built Info.plist under `VexSettings`, written by the "Vex Native" build phase, so keys never land in generated sources. Xcode compiles and links the package with the app, so the glue sees the SDK's headers and modules the way any Swift package does. `vex get` rewrites it through the `after-get` hook (`vex-ui prepare`), and so does every `vex run` and `vex build`.
- **The Xcode project changes once.** A template patch (`VEX_TEMPLATE_VERSION` 2) adds the local package reference `Vex/Packages` to Runner, links its `VexPackages` product, and adds one line to `main.m`, `VXRegisterPackages();`, before `vxui_ios_main`. After that, adding or removing a package rewrites only the generated `Package.swift`; `project.pbxproj` is never edited by a tool, which fits the rule that committed native files are the user's. An app without native packages gets an empty `VexPackages`.
- **Pinning.** `exact:` versions in the generated manifest, and Xcode's `Package.resolved` under `Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`, which the template commits. Binary targets carry their checksums in the SDK's own manifest, which Swift Package Manager checks.
- **Resolving and caching** are Swift Package Manager's, in its shared cache, never in the app or the Vex cache. `vex run` and `vex build` call `xcodebuild -resolvePackageDependencies` when the generated manifest changed, so the first build doesn't stop half-way.
- **Why not a vendored xcframework:** about 50 MB of binary per release in the package repository, no checksum by the vendor, and no update path. Swift Package Manager is built into Xcode and needs no tool, workspace or `Podfile`. CocoaPods is not supported.

### Android

- **The framework's Gradle plugin reads the packages at configuration time** from `vex build --print-app-info --json`, and for each native package adds its `sources` as a Kotlin source folder of the app module, its `dependencies` as `implementation` dependencies with `strictly` versions, its `proguard` files to every build type, its `manifest` as a generated manifest merged into the app's, and its `placeholders` as manifest placeholders, read from the app's sections with `env` overrides. It writes `org.vexlang.ui.generated.VexPackages`, which `VexActivity` calls once per process before attaching, calling each `register` object (a `PackageRegistrant`) with its settings.
- **Pinning.** `strictly` versions, and Gradle dependency locking (`gradle.lockfile` in `android/app/`, committed), which the plugin turns on only when an app has native dependencies. Resolving and caching are Gradle's, from Google's Maven repository, which the template's `settings.gradle.kts` already lists.
- `play-services-maps` brings `play-services-base` and, through it, a few AndroidX libraries (`fragment`, `core`, `lifecycle`). That is acceptable inside the package's apps only. The map uses the `MapView` class with lifecycle calls forwarded by the host, never `SupportMapFragment`, so the host keeps no AndroidX code of its own.
- **Play services availability.** Devices without Google Play services (some tablets, Huawei, emulators without Google APIs) get a map that shows the platform's prompt to install or update them; `GoogleMap.isAvailable` lets an app show a fallback.

### The rule

**Core Vex UI never depends on Google Play services, AndroidX, Firebase or any third-party SDK, on either platform.** Only a package may declare them, and they reach only the apps that depend on that package. `tools/check.sh` builds the template app and fails if its APK holds an `androidx.` or `com.google.android.gms.` class, or its iOS app links a framework outside the system's.

### Licences and size

- **Licences.** Each package lists its notices in `licences`. The extension gathers them, with those of the SDKs, into `build/licences.txt` at every build and a generated `Licences` value the app can show (U-1106 adds a screen). Google's terms also require its logo and attribution on the map, which both SDKs draw; `padding` moves them but must not hide them, and the docs say so. On iOS `GMSServices.openSourceLicenseInfo()` is included in the gathered text.
- **Size.** The iOS SDK is a large static binary plus a resource bundle; Android's renderer lives in Play services, so the app grows by the client library and its AndroidX dependencies. The build slice records the measured growth of the template app's release IPA and AAB with `tools/release-size-check.sh` in this doc, and the package's README states it. An app without the package grows by nothing.

## The API key

Keys never appear in Vex code. Each comes from the app's `[google_maps]` section or the environment, per platform; the environment wins, so CI and local builds can use different keys:

```toml
[google_maps]
ios-key = "AIza..."               # or set VEX_GOOGLE_MAPS_IOS_KEY
android-key = "AIza..."           # or set VEX_GOOGLE_MAPS_ANDROID_KEY
geocoding-key-env = "MY_GEOCODING_KEY"  # an environment variable naming the Geocoding API key
```

- Maps SDK keys are not secrets: every app binary carries one, and Google restricts them to the app's bundle id or package name and signing certificate. Committing them in `package.toml` is allowed; the docs tell users to restrict each key in the Google Cloud console: the iOS key by bundle id, the Android key by package name plus signing certificate SHA-1, and each to the APIs it needs. CI uses the environment variables. `-env` keys name an environment variable instead, for teams that keep keys out of the repository.
- **iOS.** The key reaches the generated registrant, which passes the section's values to `VXGoogleMapsRegister`; it calls `[GMSServices provideAPIKey:]` before any map is made. The registrant is git-ignored and rewritten at every `vex run` and `vex build`.
- **Android.** The plugin adds a manifest placeholder and the package's manifest carries `<meta-data android:name="com.google.android.geo.API_KEY" android:value="${vexGoogleMapsKey}"/>`, merged into the app at build time. Gradle reads the environment itself, so builds from Android Studio see the same key.
- A missing key is a build warning naming the section and variable, and in debug builds the map shows a banner saying which key is missing, rather than Google's grey tiles with no explanation.

## The view

### Signatures

```swift
/// A Google map.
pub struct GoogleMap: View {
    /// Where the camera looks. The user's gestures write it when the camera comes to rest; writing it moves the camera.
    pub camera: Binding<CameraPosition>
    /// How code-driven camera changes move: animated by default, or [CameraAnimation.none] to jump.
    pub cameraAnimation: CameraAnimation = .default
    /// The markers, kept apart by [Marker.id].
    pub markers: [Marker] = []
    /// The lines.
    pub polylines: [Polyline] = []
    /// The filled areas.
    pub polygons: [Polygon] = []
    /// The circles.
    pub circles: [Circle] = []
    /// The kind of map drawn.
    pub mapType: MapType = .normal
    /// The look of the map: a JSON style, a cloud map id, or the default.
    pub style: MapStyle = .standard
    /// Whether the map follows the app's light or dark appearance.
    pub colorScheme: MapColorScheme = .system
    /// Which gestures move the map.
    pub gestures: MapGestures = .all
    /// Which controls the map shows.
    pub controls: MapControls = .standard
    /// Whether the user's location dot is shown; asks for permission through `location` when needed.
    pub myLocation: bool = false
    /// Space the map keeps clear of its controls, logo and camera target.
    pub padding: EdgeInsets = .zero
    /// The least and greatest zoom the user may reach.
    pub zoomRange: ClosedRange<float>? = nil
    /// The area the camera's target must stay inside.
    pub bounds: LatLngBounds? = nil
    /// Layers drawn on top of the base map.
    pub layers: MapLayers = []
    /// A non-interactive image of the map, for lists; Android only, ignored on iOS.
    pub liteMode: bool = false
    /// Gives code control of the camera, the projection and snapshots.
    pub controller: MapController? = nil
    /// Runs when the user taps the map away from markers and shapes.
    pub onTap: fn(LatLng)? = nil
    /// Runs when the user presses the map for a while.
    pub onLongPress: fn(LatLng)? = nil
    /// Runs when the camera starts moving, with whether a gesture moved it.
    pub onCameraMoveStart: fn(CameraMoveReason)? = nil
    /// Runs for each frame the camera moves; leave it nil unless needed, as each call is work in Vex.
    pub onCameraMove: fn(CameraPosition)? = nil
    /// Runs when the camera comes to rest.
    pub onCameraIdle: fn(CameraPosition)? = nil
}

/// Where a map's camera looks.
pub struct CameraPosition: Equatable {
    pub target: LatLng
    pub zoom: float = 15
    pub tilt: float = 0
    pub bearing: float = 0
}

/// A point on the earth, in degrees.
pub struct LatLng: Equatable { pub latitude: float; pub longitude: float }

/// A pin on a map.
pub struct Marker: Equatable {
    /// Keeps the marker apart from the others; a new id makes a new marker.
    pub id: string
    pub position: LatLng
    pub icon: MarkerIcon = .standard
    /// The point of the icon placed at [position], from 0,0 (top left) to 1,1.
    pub anchor: Point = Point(x: 0.5, y: 1)
    pub title: string? = nil
    pub snippet: string? = nil
    pub infoWindowAnchor: Point = Point(x: 0.5, y: 0)
    pub alpha: float = 1
    pub rotation: float = 0
    pub flat: bool = false
    pub draggable: bool = false
    pub visible: bool = true
    pub zIndex: float = 0
    pub onTap: fn()? = nil
    pub onInfoWindowTap: fn()? = nil
    pub onDragStart: fn(LatLng)? = nil
    pub onDrag: fn(LatLng)? = nil
    pub onDragEnd: fn(LatLng)? = nil
}

/// The image a marker shows.
pub enum MarkerIcon {
    case standard
    case hue(float)              // the standard pin in another colour, 0 to 360
    case asset(string, width: float? = nil, height: float? = nil)
    case bytes(Bytes, scale: float = 1)
    case symbol(string, color: Color? = nil)   // an icon of package:ui, drawn to a bitmap
}

pub struct Polyline: Equatable {
    pub id: string
    pub points: [LatLng]
    pub color: Color = .black
    pub width: float = 4
    pub pattern: [PatternItem] = []    // dashes, dots and gaps
    pub startCap: Cap = .butt
    pub endCap: Cap = .butt
    pub joint: JointType = .mitered
    pub geodesic: bool = false
    pub visible: bool = true
    pub zIndex: float = 0
    pub onTap: fn()? = nil
}

pub struct Polygon: Equatable {
    pub id: string
    pub points: [LatLng]
    pub holes: [[LatLng]] = []
    pub fillColor: Color = .black
    pub strokeColor: Color = .black
    pub strokeWidth: float = 4
    pub geodesic: bool = false
    pub visible: bool = true
    pub zIndex: float = 0
    pub onTap: fn()? = nil
}

pub struct Circle: Equatable {
    pub id: string
    pub center: LatLng
    pub radius: float                  // metres
    pub fillColor: Color = .clear
    pub strokeColor: Color = .black
    pub strokeWidth: float = 4
    pub visible: bool = true
    pub zIndex: float = 0
    pub onTap: fn()? = nil
}

pub enum MapType { case normal, satellite, hybrid, terrain, none }
pub enum MapStyle { case standard; case json(string); case cloud(mapId: string) }
pub enum MapColorScheme { case system, light, dark }
pub enum CameraAnimation { case none; case `default`; case duration(Duration) }
pub enum CameraMoveReason { case gesture, animation, code }

/// Which gestures move a map.
pub struct MapGestures: OptionSet { scroll, zoom, rotate, tilt; static all, none }
/// Which controls a map shows.
pub struct MapControls: OptionSet { compass, myLocationButton, zoomButtons, toolbar, indoorPicker; static standard, none }
/// Extra layers of a map.
pub struct MapLayers: OptionSet { traffic, buildings, indoor }

/// Gives code control of a [GoogleMap] for what a binding can't say.
pub struct MapController: AnyState {
    /// Moves the camera so [bounds] fits, with [padding] around it.
    pub fn fit(_ bounds: LatLngBounds, padding: float = 0, animation: CameraAnimation = .default)
    /// Zooms in or out by [amount] around [focus], or the centre.
    pub fn zoom(by amount: float, focus: Point? = nil, animation: CameraAnimation = .default)
    /// Moves the camera by a distance in points.
    pub fn scroll(by offset: Point, animation: CameraAnimation = .default)
    /// Returns the area the map shows.
    pub async fn visibleRegion() -> LatLngBounds
    /// Returns the point on screen of [position].
    pub async fn screenPoint(of position: LatLng) -> Point
    /// Returns the position under [point].
    pub async fn position(at point: Point) -> LatLng
    /// Shows, hides or reports the info window of the marker [id].
    pub fn showInfoWindow(_ id: string)
    pub fn hideInfoWindow(_ id: string)
    pub async fn isInfoWindowShown(_ id: string) -> bool
    /// Returns a PNG of the map as drawn, or nil before the first tiles load.
    pub async fn snapshot() -> Bytes?
    /// Returns the reason the JSON style was rejected, or nil.
    pub async fn styleError() -> string?
}
```

Exact constructors follow [API conventions](conventions.md): `GoogleMap(camera: $camera)` with the rest as modifiers where a modifier reads better (`.mapType(.hybrid)`, `.mapPadding(...)`, `.onCameraIdle { }`), decided with the conventions at review. Shapes besides markers take an `id` so they diff like markers.

```swift
struct PickPlace: View {
    let camera = State(CameraPosition(target: LatLng(latitude: 25.2048, longitude: 55.2708)))

    fn body() -> View {
        Stack {
            GoogleMap(camera: camera.binding)
                .mapControls(.none)
                .onCameraIdle { p in address.lookup(p.target) }
            Icon("mappin").offset(y: -16)              // the centre pin
        }
    }
}
```

### As built (slice 3)

- `GoogleMap` takes every field above as an initializer argument; the controller is given with `.controller(map)`, since a view can't hold another view's state as a field, and the zoom range is `minZoom` and `maxZoom`, since ranges are of integers. `MarkerIcon.asset` and `.bytes` take all their arguments (enum cases have no defaults). `CameraAnimation.default` is `.standard` and `.duration` takes milliseconds.
- The map is `PlatformView(kind: "google_maps.map")`: `camera` (target, zoom, tilt, bearing and the animation in milliseconds, -1 for the platform's), `mapType`, `style`, `colorScheme`, `gestures`, `controls`, `layers`, `myLocation`, `padding`, `zoomRange`, `bounds` and `debug` as properties; `mapId` and `liteMode` as creation properties; `markers`, `polylines`, `polygons`, `circles` and `commands` as items. Controller calls are items of `commands`, numbered; the factory answers each with a `reply` event and the item goes, so calls made before the map is shown wait.
- Events: `camera` (at rest, always on, writing the binding unless equal), `cameraMoveStart`, `cameraMove` (only with a handler), `tap`, `longPress`, `markerTap`, `infoWindowTap`, `markerDrag` (with its phase), `shapeTap` and `reply`.
- The geocoder's key is `[google_maps] geocoding-key`, or `VEX_GOOGLE_MAPS_GEOCODING_KEY` at build time, carried to the app as a setting like the SDK keys. It runs over `NSURLSession` and `HttpURLConnection`.
- Markers carry `marker-<id>` as their accessibility label on iOS and content description on Android. Without a key, debug builds show a banner labelled `google-maps-missing-key`, naming the platform's key and variable.
- Pinned: Maps SDK for iOS 11.4.0, `play-services-maps` 20.1.0.
- iOS draws no line patterns yet: `GMSStyleSpans` measures in metres, not points, so `pattern` is drawn solid there until spans are recomputed on zoom.

### How the binding behaves

- Gestures write `camera` once, when the camera comes to rest, never per frame, so a pan re-runs no `body`. `onCameraMove` is the opt-in for per-frame positions.
- Code that writes a new value moves the camera with `cameraAnimation`. The factory ignores a value equal to where it already is, so the write that a gesture's own idle causes sends one property and moves nothing.
- A write during a gesture wins: the gesture is cancelled and the camera moves, as both SDKs do.

### Parity

Have: built and tested on headless, iOS and Android. Planned: in this design, built in the slices below. Later: designed, built after the first release of the package. Infeasible: with the reason.

| Item | iOS | Android | Status |
|---|---|---|---|
| Initial camera; camera as a binding | `GMSMapView camera` | `GoogleMapOptions.camera` | Planned |
| Animate and move camera; duration | `animateWithCameraUpdate`, `CATransaction` duration | `animateCamera(update, ms, cb)`, `moveCamera` | Planned |
| Camera updates: position, target, target and zoom, fit bounds with padding, scroll by, zoom by around a point, zoom in, out, to | `GMSCameraUpdate` | `CameraUpdateFactory` | Planned (`camera` and `MapController`) |
| Target bounds, min and max zoom | `cameraTargetBounds`, `setMinZoom:maxZoom:` | `setLatLngBoundsForCameraTarget`, `setMin/MaxZoomPreference` | Planned |
| Map type: normal, satellite, hybrid, terrain, none | `mapType` | `setMapType` | Planned |
| JSON style; style error | `GMSMapStyle styleWithJSONString:error:` | `MapStyleOptions`, `setMapStyle` returns false | Planned |
| Cloud map id | `GMSMapID` at creation | `GoogleMapOptions.mapId` | Planned (creation property) |
| Dark mode following the app | `overrideUserInterfaceStyle` with cloud styling; else the `json` style swapped by the environment | `setMapColorScheme(FOLLOW_SYSTEM)` (19.0+) | Planned |
| Markers: position, title, snippet, anchor, info window anchor, alpha, rotation, flat, visible, z-index | `GMSMarker` | `MarkerOptions` | Planned |
| Marker icons: standard, hue, asset, bytes, scaled | `markerImageWithColor:`, `icon` | `BitmapDescriptorFactory` | Planned |
| Marker icon from a Vex view | `iconView` takes a `UIView` | needs a bitmap | Later: render the view to a bitmap on both, refreshed only when it changes |
| Marker tap, info window tap, consume taps | `didTapMarker`, `didTapInfoWindowOfMarker` | `OnMarkerClickListener`, `OnInfoWindowClickListener` | Planned |
| Marker drag start, drag, end | `didBeginDraggingMarker` … | `OnMarkerDragListener` | Planned |
| Show, hide, query info window | `selectedMarker` | `showInfoWindow`, `isInfoWindowShown` | Planned |
| Custom info window contents | `markerInfoWindow:` returns a `UIView` | `InfoWindowAdapter` returns a `View` | Later, with marker views |
| Polylines: points, colour, width, pattern, caps, joint, geodesic, visible, z-index, tap | `GMSPolyline`, `GMSStrokeStyle`, spans for patterns | `PolylineOptions` | Planned; iOS caps are round only: `startCap` and `endCap` other than round are drawn butt, noted in the doc comment |
| Polygons: points, holes, fill, stroke, geodesic, visible, z-index, tap | `GMSPolygon` | `PolygonOptions` | Planned |
| Circles: centre, radius, fill, stroke, visible, z-index, tap | `GMSCircle` | `CircleOptions` | Planned |
| Ground overlays | `GMSGroundOverlay` | `GroundOverlayOptions` | Later |
| Tile overlays and cache clearing | `GMSURLTileLayer`, `clearTileCache` | `TileOverlayOptions`, `clearTileCache` | Later |
| Heatmaps | Google Maps utility library | Google Maps utility library | Later: one more dependency each |
| Marker clustering; cluster tap | Google Maps utility library | Google Maps utility library | Later: one more dependency each |
| Gestures: scroll, zoom, rotate, tilt on and off | `settings` | `UiSettings` | Planned |
| My-location dot; button | `myLocationEnabled`, `settings.myLocationButton` | `setMyLocationEnabled`, `setMyLocationButtonEnabled` | Planned; permission through `location` |
| Compass | `settings.compassButton` | `setCompassEnabled` | Planned |
| Zoom buttons | none | `setZoomControlsEnabled` | Planned, Android only |
| Map toolbar (open in Google Maps) | none | `setMapToolbarEnabled` | Planned, Android only |
| Indoor maps and level picker | `indoorEnabled`, `settings.indoorPicker` | `setIndoorEnabled`, `setIndoorLevelPickerEnabled` | Planned |
| Traffic, buildings | `trafficEnabled`, `buildingsEnabled` | `setTrafficEnabled`, `setBuildingsEnabled` | Planned |
| Padding | `padding` | `setPadding` | Planned |
| Layout direction of controls | follows `semanticContentAttribute` | follows the view's direction | Planned, from the environment |
| Tap, long press | `didTapAtCoordinate`, `didLongPressAtCoordinate` | `OnMapClickListener`, `OnMapLongClickListener` | Planned |
| Camera move start (with reason), move, idle | `willMove:`, `didChangeCameraPosition`, `idleAtCameraPosition` | `OnCameraMoveStarted/Move/IdleListener` | Planned |
| Visible region, screen point of a position, position at a point, zoom level | `projection` | `getProjection` | Planned (`MapController`; zoom is `camera.zoom`) |
| Snapshot | `UIGraphicsImageRenderer` over the map view after `didFinishTileRendering` | `GoogleMap.snapshot` | Planned |
| Lite mode | none | `GoogleMapOptions.liteMode` | Planned, Android only (creation property) |
| Renderer choice (latest or legacy) | none | `MapsInitializer.initialize(ctx, renderer)` | Planned: latest always; legacy is deprecated |
| 45° imagery | none on mobile | none on mobile | Infeasible: web only |
| Web gesture handling | none | none | Infeasible: web only |
| Gesture recognisers passed through to the map | not needed | not needed | Infeasible and unneeded: the map is a real native view, so it gets touches first and scroll views arbitrate natively |
| Map created callback | not needed | not needed | Replaced: `MapController` is ready when the map is mounted, and calls before then wait |

### Geocoding

`Geocoder` turns a position into an address and back with the Geocoding API over HTTPS:

```swift
/// Looks up addresses with the Google Geocoding API.
pub struct Geocoder {
    /// Uses the key from the app's `[google_maps]` section unless one is given.
    pub init(key: string? = nil, language: string? = nil, region: string? = nil)
    /// Returns the addresses at [position], best first.
    pub async fn addresses(at position: LatLng) throws -> [Address]
    /// Returns the places matching [query], best first.
    pub async fn places(matching query: string) throws -> [Address]
}

/// An address the geocoder found.
pub struct Address: Equatable {
    pub formatted: string
    pub position: LatLng
    pub placeId: string
    pub components: [AddressComponent]   // street number, route, locality, country, postal code ...
}
```

- **Proposal: the request runs on the platform for now** (`NSURLSession`, `HttpURLConnection`), as URL images do, since `vex:net` has no TLS on Android yet (V-406); it moves to `vex:http` when that lands, with no API change.
- The Geocoding API is a web service, so its key can't be restricted to the app the way an SDK key is. The docs recommend a separate key limited to the Geocoding API with a quota, or the app's own server as a proxy (`Geocoder(endpoint:)`, Later). `location.addresses(at:)` offers the free platform geocoders (`CLGeocoder`, `android.location.Geocoder`) as the keyless choice.

### The SpareMate screen

A draggable map with a pin fixed at its centre, the camera moved to a place picked from search, and the address under the pin shown when the map comes to rest: `GoogleMap(camera:)` with `.mapControls(.none)` and a `Stack` holding an `Icon` at the centre, `camera.value = CameraPosition(target: place.position, zoom: 17)` for the picked place (animated), and `onCameraIdle` calling `Geocoder().addresses(at:)`, cancelling the previous lookup. `location.current()` gives the starting position. Every piece is in the planned rows above; the e2e app under `packages/google_maps/example/` is this screen.

## Location

```swift
/// Whether and how precisely the app may read the device's location.
pub enum LocationPermission { case notDetermined, denied, restricted, whileInUse, always }
pub enum LocationAccuracy { case reduced, precise }

/// A position the device reported.
pub struct Location: Equatable {
    pub latitude: float
    pub longitude: float
    pub accuracy: float           // metres
    pub altitude: float?
    pub speed: float?
    pub heading: float?
    pub time: Time
}

/// Returns the permission the app has.
pub fn permission() -> LocationPermission
/// Asks the user for permission, once; later calls return the answer.
pub async fn requestPermission(always: bool = false) -> LocationPermission
/// Returns the accuracy the user allowed.
pub fn accuracy() -> LocationAccuracy
/// Asks for precise location once, for [purpose], when the user allowed only reduced accuracy (iOS).
pub async fn requestPrecise(purpose: string) -> LocationAccuracy
/// Returns one fresh position, asking for permission first when needed.
pub async fn current(accuracy: LocationAccuracy = .precise, timeout: Duration = 10.seconds) throws -> Location
/// Returns positions as the device moves at least [distance] metres.
pub fn updates(accuracy: LocationAccuracy = .precise, distance: float = 10) -> Stream<Location>
/// Opens the app's page in the system settings, for a user who denied permission.
pub fn openSettings()
/// Returns the addresses at a position with the platform's free geocoder.
pub async fn addresses(at latitude: float, _ longitude: float) throws -> [string]
```

- iOS: `CLLocationManager`; usage text from the app's `[location]` section (`when-in-use = "..."`, `always = "..."`), written into the built Info.plist (U-1103).
- Android: `LocationManager` with the fused provider of Android 12 and later (`LocationManager.FUSED_PROVIDER`) and GPS and network below it, so no Play services; `ACCESS_FINE_LOCATION` and `ACCESS_COARSE_LOCATION` merged from the package's manifest, and the runtime request through the host activity.
- Headless: a `FakeLocation` set by tests, with a permission answer and a list of positions.
- Background location, geofencing and significant-change updates are Later.
- **As built (slice 2).** `permission`, `requestPermission`, `accuracy`, `requestPrecise`, `current` (throwing `LocationError`: `notPermitted`, `servicesOff`, `timedOut`, `unavailable`), `openSettings`; `Location.time` is a `datetime.DateTime`. Tests call `useFake(FakeLocation(...))`. iOS code is Objective-C in `[c.ios] host`; Android is Kotlin in `[native.android] sources` with JNI glue in `[c.android]`, the permission prompt going through `PlatformViews.requestPermissions` and the activity. The usage text comes from the app's `[location] when-in-use` through `[native.ios.placeholders]`, an unset value failing the build with its key; an app that asks for `always` adds `NSLocationAlwaysAndWhenInUseUsageDescription` to its own Info.plist. `updates` and `addresses(at:)` follow in the next location slice.

## Performance

- The map draws itself on its own render thread on both platforms; Vex runs no code per frame while the user pans, zooms or flings, unless the app sets `onCameraMove`.
- Markers, polylines, polygons and circles are keyed collections: a changed marker sends one `setItem`, a removed one `removeItem`, and an unchanged list sends nothing. Each object's record is built only when its struct differs from the previous body's, compared field by field in Vex.
- Marker icons from assets and bytes are decoded once per distinct image and shared between markers (`GMSMarker icon`, `BitmapDescriptor`), keyed by the asset name or the bytes' hash.
- Camera events are coalesced to one per frame, and `idle` carries the final position, so a fling makes one binding write.
- Budgets (P13 in [performance](performance.md)): 1 000 markers changing position once a second at under 2 ms of Vex work per update on the reference phones, and panning at the display's full rate with no dropped frame caused by Vex; measured on the device suite against the same screen built with the leading competitor, results kept untracked.

## Tests

- **Headless** (`packages/google_maps/test/`): the view tree prints the map and its props, and each marker as an item:

  ```
  platform (GoogleMap) kind=google_maps.map id=map camera=25.2048,55.2708 z15 t0 b0 mapType=normal gestures=all 0,0 390x600
    item markers/shop position=25.2,55.27 title="Shop" draggable=false
  ```

  Tests cover the diff (one changed marker gives one `setItem`), binding writes from a `camera` event, `onCameraIdle` and taps through `tester.emit`, and that a pan's events re-run no `body`.
- **Native unit tests** of each factory on the simulator and the phone: properties reach `GMSMapView` and `GoogleMap`, items add and remove markers, events reach the host object.
- **Real-app e2e** on the iOS simulator and on the owner's phone, with `packages/google_maps/example/` built by `vex run`:
  1. tiles load: a screenshot after `onCameraIdle` and a settle time has more than 64 distinct colours in the map's frame (a grey or blank map has a handful);
  2. a camera move moves the centre: after setting the binding to another city, the centre pixels and the visible region differ from before;
  3. a marker is found by its accessibility id (`marker-shop`) through idb on iOS and uiautomator on Android, and tapping it opens its info window;
  4. dragging the map changes the address shown under the pin (Geocoding API reached).
- **The key for tests.** The owner provides two keys, restricted to the example's bundle id and package name, as `VEX_GOOGLE_MAPS_IOS_KEY` and `VEX_GOOGLE_MAPS_ANDROID_KEY` (and `VEX_GOOGLE_GEOCODING_KEY`) in the shell profile on the test Mac, never in the repository. The e2e script skips with a message naming the variables when they are missing; headless tests need no key.
- `tools/check.sh` gains the dependency rule check (no AndroidX or Play services in the template app) and the packages' headless tests.

## Build slices

1. `PlatformView` public, ABI additions (`setItem`, `removeItem`, `list`, `record`, creation properties), factory registration and the Android lifecycle on the host; tested with a test factory on all three backends (U-1101).
2. `[native.ios]` and `[native.android]` in packages: the generated local Swift package and registrant, the template patch to version 2, the Gradle plugin's sources, dependencies, keep rules, manifest, placeholders and registrant; tested with a package whose native code depends on a small public Swift package and Maven artifact (U-1102, U-1104).
3. `location`: permission, current, updates, Info.plist and manifest entries (U-1103).
4. `google_maps`: key handling, camera, map type, style, dark mode, gestures, controls, padding, callbacks, markers with icons, info windows and drag, shapes, `MapController`, snapshot, lite mode; e2e on both platforms.
5. `Geocoder`, and the SpareMate screen as the example.
6. Later rows: marker views, info window contents, ground and tile overlays, then heatmaps and clustering through the utility libraries.

## New public API

`package:ui`: `PlatformView`, `PlatformValue`, the factory protocols (`VXUIPlatformViewFactory`, `PlatformViewFactory`) and host objects. `package:google_maps`: `GoogleMap`, `CameraPosition`, `LatLng`, `LatLngBounds`, `Marker`, `MarkerIcon`, `Polyline`, `Polygon`, `Circle`, `PatternItem`, `Cap`, `JointType`, `MapType`, `MapStyle`, `MapColorScheme`, `CameraAnimation`, `CameraMoveReason`, `MapGestures`, `MapControls`, `MapLayers`, `MapController`, `Geocoder`, `Address`, `AddressComponent`, `GoogleMap.isAvailable`, the `[google_maps]` section. `package:location`: the functions and types above and the `[location]` section.

## Language features used

`owns` sections, `vex build --print-app-info --json` and its `sections`, git dependencies with `path` and folder tags, `[c.ios]` and `[c.android]` for the packages' small C parts, `async fn`, `Stream`.

## Language features missing

None left. The three this design asked for are delivered by vex-lang #361 (P3.19a, b and c): `packages` in `vex build --print-app-info --json`, with each package's folder, owned sections, `native` sections and own sections; the `[hooks] after-get` step that runs `vex-ui prepare` after `vex get`; and `[native.ios]` and `[native.android]` as sections vex reads itself, which `vex bind` will read too. The framework codes against that schema.
