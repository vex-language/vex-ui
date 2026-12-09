# Vex UI Backlog

Vex UI is the UI framework for the Vex language: declarative views written in plain Vex, drawn with each platform's own widgets (UIKit on iOS, Android views on Android), with no drawing engine and no bridge. State changes rebuild a view tree, the tree is diffed, and only the native views that changed are updated. One flex layout model, computed in Vex, places views the same way on both platforms.

Pipeline: app `.vx` → `package:ui` (views, state, diff, layout) → patch operations → platform layer (Objective-C / JNI) → native views.

The compiler knows nothing about UI ([architecture](../VEX/docs/design/architecture.md)). A missing language feature becomes a task in `../VEX/BACKLOG.md`, never a workaround here.

**Status:** `[ ]` todo · `[~]` in progress · `[x]` done
**Size:** S (≤ ½ day) · M (1–2 days) · L (3–5 days) · XL (1–2 weeks)
**Blocks 1.0:** security tasks that must be done before the 1.0 release are marked (blocks 1.0); U-1307 checks them.
**IDs:** `U-<phase><nn>`. Tasks that replace a language-repo task name it, such as (was V-201).

Every public API is designed and approved by the owner before it is built. The site at ui.vexlang.org is a sketch to borrow ideas from, not a specification; where they differ, this backlog and the approved design docs win, and the site is updated afterwards.

### Done for a view or modifier
A view or modifier task is done when it has an approved API, works on the headless backend, on iOS and on Android, has view tests that pass on all three, has accessibility (label, role, value, Dynamic Type or font scale), works in light, dark and right-to-left, and has a doc comment on every public declaration. Platform work that comes later is a separate task, never a half-done tick.

---

## Phase 0: Foundation (v0.0)

Goal: a repo that builds, tests and checks itself on every push before any framework code exists.

- [x] **U-001** Repo layout: `package:ui` in `packages/ui/` (its `.vx` files are the core module, subfolders are `package:ui/<folder>`, with `runtime/` (C) and `platform/ios/`, `platform/android/` inside it), `examples/`, `tools/` and `docs/design/` at the root (S)
- [x] **U-002** Pin the Vex toolchain by commit: a `VEX_COMMIT` file names the vex-lang commit the framework builds with, and a script checks the local `vex` against it; switch to a release version once vex-lang tags a release that has what the framework needs (S)
- [x] **U-003** License files, matching the language repo's choice (S)
- [x] **U-004** CI workflow on macOS and Linux running `tools/check.sh --sanitize` (formatting, each module folder's tests, the C runtime's tests with sanitizers). Disabled during the beta, as in vex-lang: it runs only when started by hand, for one full run after the last PR of a batch (M)
- [x] **U-005** Contributing guide: branches, commit style, design-doc process, one script that runs every check locally, and when CI runs while it is disabled (S)
- [x] **U-006** Move the state model note into `docs/design/state.md` as the starting draft for U-104 (S)

**Phase 0 done when:** a trivial `package:ui` test passes with the local check script, and the disabled CI workflow passes when run by hand.

---

## Phase 1: Design (v0.0)

Goal: the shape of the framework is written down and approved before it is built. Each doc lists the language features it relies on and any that are missing. (V-200 split into parts.)

- [x] **U-101** Architecture doc: layers (app, `package:ui`, C runtime, platform layers), what lives in Vex and what in C, threading, ownership across the C boundary (M)
- [x] **U-102** API conventions: naming, no overloading (named parameters, defaults and distinct names instead), modifiers as `View` extension methods, builder blocks for children, units, colours, durations, errors (M)
- [x] **U-103** View model: the `View` interface, `body()`, leaf views versus composed views, identity (position, `id:` keys), lifetime of a view's place in the tree (M)
- [x] **U-104** State model: `State<T>`, `Binding<T>`, what reading and writing do, the frame scheduler, batching writes in one event, equality cutoff; the hooks a state package builds on (M)
- [x] **U-105** Render pipeline: view tree → element tree → diff → patch operations; the patch operation set and its C ABI, which every backend implements (L)
- [x] **U-106** Layout model: measure and place passes, flex rules, alignment, min/max/ideal sizes, text measurement from the platform, right-to-left, safe areas (L)
- [x] **U-107** Event model: native event → C runtime → handler → write → frame; main-thread rules; how the Vex event loop and isolates sit next to the UIKit run loop and the Android Looper (M)
- [x] **U-108** Platform layer contract: what each backend must provide (create, update, insert, remove, measure, events), versioned so headless, iOS and Android stay in step (M)
- [x] **U-109** Tool design: the app commands under `vex` (creating an app, run, devices, build and the rest), how `vex` hands them to the framework installed with it, how the framework's archive embeds the Vex SDK, project layout and the generated iOS and Android host projects (M)
- [x] **U-110** Testing strategy: headless view tests, snapshots, integration tests on simulators and emulators, device CI (S)
- [x] **U-111** Error handling: errors in `body` and handlers, the debug error screen, release behaviour, crash reporting hooks (S)
- [x] **U-112** Platform versions: the supported window of iOS, Android and toolchain versions, enforced as errors, and how it moves (S)

**Phase 1 done when:** U-101 to U-112 are approved and their missing language features are filed in `../VEX/BACKLOG.md`.

---

## Phase 2: Headless core (v0.1, preview 1)

Goal: views, state, diffing and layout work and are unit-tested on a Mac, rendering the tree to text. No phone involved.

### Core
- [x] **U-201** `View` interface, `body()`, `EmptyView`, `Group`, conditional and repeated children through builder blocks (was V-201) (L)
- [x] **U-202** Element tree: mounting, updating and unmounting views, identity by position and by key (L)
- [x] **U-203** `State<T>` and `Binding<T>`: a write schedules a rebuild of the views that read it; derived bindings (was V-202) (L)
- [x] **U-204** Frame scheduler: dirty views flushed once per frame, parents before children, writes in one event coalesced (M)
- [x] **U-205** C runtime: patch buffer, decoder, event sink and frame request (the diff runs in Vex, see render-pipeline.md) (was V-203) (XL)
- [x] **U-206** Keyed child diffing: insert, remove and move with stable identity, for lists that reorder (L)
- [x] **U-207** Lifecycle effects: appear, disappear, async tasks cancelled on removal, reacting to a value change (M)
- [x] **U-208** `Environment`: values passed down the tree (colour scheme, locale, layout direction, text scale, safe area), read and overridden per subtree (M)
- [x] **U-209** App entry point and app configuration: `app(root)`, app phases (active, inactive, background) (S)

### Layout
- [x] **U-210** Layout engine in Vex: measure and place, `Column`, `Row`, `Stack`, `Spacer` (was V-206) (XL)
- [x] **U-211** Size modifiers: fixed, min/max, fill, flex grow, aspect ratio (M)
- [x] **U-212** Padding, alignment, offsets and right-to-left mirroring (M)
- [x] **U-213** Text measurement interface, with fixed metrics on the headless backend (M)

### First views and modifiers
- [x] **U-214** First leaf views: `Text`, `Button`, `Image`, `TextField`, `Spacer` (was V-204) (L)
- [x] **U-215** First modifiers: font size, colour, padding, background, tap handler (was V-205) (M)
- [x] **U-222** Re-decide whether a paint modifier folds into its content or gets a container when the content's native view changes (S)

### Headless backend and testing
- [x] **U-216** Headless backend: applies patch operations to an in-memory tree and prints it as text (was V-207) (M)
- [x] **U-217** View tester: find by text, label or id; tap, type, scroll; pump a frame; settle async work (L)
- [x] **U-218** Snapshot tests: the rendered text compared with a stored file, updated by a flag (S)
- [x] **U-219** Debug checks: errors in `body`, state written during `body`, duplicate keys; clear messages pointing to `.vx` lines (M)
- [x] **U-220** Benchmarks: rebuild, diff and layout cost for 100, 1,000 and 10,000 views, tracked in CI (M)
- [x] **U-221** Example: counter and todo list as headless tests (S)

**Phase 2 done when:** the todo example renders, updates and is fully tested on the headless backend, and the benchmarks have a baseline.

---

## Phase 3: iOS layer (v0.2, preview 2)

Goal: the same todo app running on the iOS Simulator and an iPhone with real UIKit views.

Needs from the language repo: V-300 (iOS cross-compilation).

- [x] **U-301** iOS host: a `UIApplication` and scene that start the Vex app, with the Vex event loop driven from the main run loop (L)
- [x] **U-302** Objective-C platform layer: patch operations to `UILabel`, `UIButton`, `UIImageView`, `UITextField` and plain container views (was V-301) (XL)
- [x] **U-303** Text measurement with the system's text layout, matching what `UILabel` draws (M)
- [x] **U-304** Applying computed frames to native views, with batching per frame (M)
- [x] **U-305** Event path: UIKit target-actions and delegates → C runtime → handler → re-render (was V-302) (M)
- [x] **U-306** Safe area, keyboard insets, light and dark mode, Dynamic Type and app phases reported into `Environment` (M)
- [x] **U-307** Build and run the app's committed `ios/` project: write `ios/Vex` with `vex build --xcode`, build with `xcodebuild` (derived data in `build/ios`), install and launch on a simulator, stream its logs (was V-303) (L)
- [ ] **U-308** Device builds: signing with the user's team, install on a connected iPhone, `.ipa` export (was V-305) (L)
- [x] **U-309** View tests on the simulator: the same tests as headless, run against UIKit (M)
- [x] **U-310** Demo: counter and todo on iOS; measure app size, launch time and memory (was V-304) (M)
- [x] **U-311** App template and creation: a complete app project (`lib/`, `test/`, `integration_test/`, `assets/`) with committed, user-owned `ios/` (Xcode) and `android/` (Gradle) folders, the Xcode build phase through `package:ui`, `tools/create-app.sh` until `vex new --app` (V-515), and `tools/template-check.sh` so the template can't rot (M)
- [x] **U-312** The template's counter home page: a title bar with the app's display name, a centred message and count, and a round accent `+` button, from today's views plus U-530 and U-531, right in light and dark; its tests through the view tester ([design](docs/design/debug-banner.md)) (S)

**Phase 3 done when:** the todo app runs on a simulator and an iPhone, and its tests pass on both headless and iOS.

---

## Phase 4: Android layer (v0.3, preview 3)

Goal: the same app running on the Android Emulator and a phone with real Android views.

Needs from the language repo: V-400 (Android NDK cross-compilation).

- [x] **U-401** Android host: an `Activity` that loads `libapp.so` and drives the Vex event loop from the main `Looper` (L)
- [x] **U-402** Kotlin and JNI platform layer: patch operations to `TextView`, `Button` (looks drawn by the backend, no Material Components), `ImageView`, `EditText` and a container `ViewGroup` (was V-401) (XL)
- [ ] **U-403** Text measurement with Android's text layout, matching what `TextView` draws (M)
- [x] **U-404** Event path: Android listeners → JNI → C runtime → handler (was V-402) (M)
- [ ] **U-405** Insets, keyboard, dark mode, font scale, back button and app phases into `Environment` (M)
- [ ] **U-406** APK build of the app's committed `android/` project: write `android/vex.properties`, run the pinned Gradle wrapper, outputs in `build/android` (was V-403) (L)
- [ ] **U-407** App Bundle (`.aab`) builds and release signing (M)
- [x] **U-408** View tests on a phone, not an emulator, the same suite as headless and iOS (M)
  - [x] The test host, `vex-ui test --device` on Android and the tree printout; the counter and the text and styling tests pass
  - [x] The todo and the framework's suite
- [ ] **U-409** Demo on both platforms; size, launch time and memory compared (was V-404) (M)
- [x] **U-410** Android template: a runnable `android/` project, its Gradle wrapper, the Gradle plugin in `package:ui` (the Vex library per ABI; a `vex` extension with the versions and API levels from `vex.properties`, which `vex build --gradle` writes from `package.toml`) and `MainActivity` on the package's host activity (M)

**Phase 4 done when:** one codebase runs the todo app on iOS and Android, and one test suite passes on headless, iOS and Android.

---

## Phase 5: Views and styling (v0.4)

Goal: the views a typical app needs. Each task follows "Done for a view or modifier" above. The design is [views and styling](docs/design/views.md), which orders the tasks into nine build slices.

### Text and styling
- [ ] **U-501** Fonts: text styles sized by each platform, weights, italic, custom fonts bundled with the app, scaling with the user's text size ([design](docs/design/text-and-styling.md)) (M)
  - [x] Headless and iOS: text styles, weights, designs, italic, installed families, scaling with the user's text size
  - [x] Android
  - [ ] Fonts bundled with the app
- [x] **U-502** Text options: line limit, alignment, truncation, selection; text with mixed styles and links (`Text.spans`) ([design](docs/design/text-and-styling.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-503** Colours: semantic colours that follow light and dark, fixed and dynamic colours, opacity ([design](docs/design/text-and-styling.md)) (S)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-504** Theme: app-wide colours, fonts, corner radii and spacing, read and overridden per subtree ([design](docs/design/text-and-styling.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-505** Visual modifiers: background views and overlays, border, shadow, opacity, clipping to an outline (`clipShape`, replacing `cornerRadius`), hidden, disabled, tint ([design](docs/design/text-and-styling.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-506** Shapes: rectangle, rounded rectangle, circle, capsule; fill and stroke; clipping to a shape ([design](docs/design/text-and-styling.md)) (M)
  - [x] Headless and iOS
  - [x] Android

### Controls
- [x] **U-507** Buttons: styles set with `.style(...)`, roles, icons, custom content, disabled state ([design](docs/design/controls.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-508** Toggle and checkbox ([design](docs/design/controls.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-509** Slider and stepper ([design](docs/design/controls.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-510** Pickers: menu, segmented and wheel styles ([design](docs/design/controls.md)) (L)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-511** Date and time pickers: compact, inline and wheel styles ([design](docs/design/controls.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-512** Progress: spinner and bar, determinate and indeterminate ([design](docs/design/controls.md)) (S)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-513** Menus, context menus and links, and the URL opener links use ([design](docs/design/controls.md)) (M)
  - [x] Headless and iOS
  - [x] Android

### Input
- [x] **U-514** Text fields: keyboard types, submit label, autofill content types, capitalisation, correction, length limits ([design](docs/design/input.md)) (L)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-515** Secure fields (`TextField.secure`) and multi-line text editors ([design](docs/design/input.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-516** Focus: moving focus between fields, submit to next, dismissing the keyboard ([design](docs/design/input.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-517** Forms: grouped sections and validation patterns ([design](docs/design/input.md)) (M)
  - [x] Headless and iOS
  - [x] Android

### Layout and scrolling
- [x] **U-518** Scroll views: both axes, indicators, scrolling to an item, keyboard avoidance and dismissal ([design](docs/design/scrolling-and-lists.md)) (L)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-519** Grids: fixed columns and adaptive columns ([design](docs/design/scrolling-and-lists.md)) (M)
  - [x] Headless and iOS
  - [x] Android
- [x] **U-520** Divider, safe-area control, reading the available size for adaptive layouts ([design](docs/design/scrolling-and-lists.md)) (M)
  - [x] Headless and iOS
  - [x] Android

### Lists
- [ ] **U-521** Lists with recycled native cells (`UICollectionView`, the Android host's own `VexListView`, [performance](docs/design/performance.md)), identity by key, row state kept for recent rows (`.keepRowState`), the re-entry guard, plain, inset and grouped styles, and columns for long grids ([design](docs/design/scrolling-and-lists.md)) (XL)
  - [x] Headless
  - [ ] iOS
  - [ ] Android, ticked when `VexListView` beats the comparison app on P2, P3 and P4 with their gates and the accessibility checks. Measured at 120 Hz over 5 × 40 flings: late presents 4 against 84, frames over deadline 20 against 3, with about 97% of frames stuffed, as the platform's own `ListView` is on the same phone ([measured](docs/design/scrolling-and-lists.md))
- [ ] **U-522** Sections with headers and footers ([design](docs/design/scrolling-and-lists.md)) (M)
- [ ] **U-523** Swipe actions, delete and reorder ([design](docs/design/scrolling-and-lists.md)) (L)
- [ ] **U-524** Pull to refresh and loading more at the end ([design](docs/design/scrolling-and-lists.md)) (M)
- [ ] **U-525** Selection and edit mode ([design](docs/design/scrolling-and-lists.md)) (M)
- [ ] **U-535** Spacing between the columns and lines of a list's `.columns`, after U-521; new public API, needs approval ([design](docs/design/scrolling-and-lists.md)) (S)

### Images and icons
- [ ] **U-526** Images from assets and bytes, with scales per screen density, content modes and template rendering ([design](docs/design/images.md)) (M)
- [ ] **U-527** Images from URLs: async loading, bounded memory and disk caches, placeholders, downsampling; https on Android once `vex:net` has TLS there ([design](docs/design/images.md)) (L)
- [ ] **U-528** Icons: one shared icon name set mapped to the system symbols on iOS and to drawables generated for the names used on Android, and `Label` ([design](docs/design/images.md)) (M)
  - [x] Headless and iOS
  - [ ] Android: the drawables the Gradle plugin generates for the icon names an app uses
    - [x] Drawables for the whole shared set, from Material Symbols
    - [ ] Only the names an app uses
- [ ] **U-529** Assets pipeline: the assets folder, its options in `package.toml`'s `[assets]` table, reading bundled files at run time ([design](docs/design/images.md)) (M)

- [ ] **U-534** Design-width scaling (approved 2026-12-05; opt-in, documented as a migration aid, not the recommended layout approach): `.scaled(designWidth:)` scales spacing, padding and frame sizes in a subtree by the window width over the design width (clamped, rounded to whole pixels), for screens built from a fixed-width design. Text sizes are never scaled, so the user's text size still applies; width classes stay the way to change layout. The factor is computed once per width change, never per frame, and hit areas stay at least 44 pt / 48 dp after scaling (S)

### Parity gaps
Missing items from the parity tables in each design doc, grouped per view. Each task's new public API needs approval before it is built, and each follows "Done for a view or modifier" above.

Text and styling ([parity](docs/design/text-and-styling.md#parity)):
- [ ] **U-535** Text layout: justified alignment, clipping with no ellipsis and fading at the edge (one line), width of the longest line, a locale per text, shrinking to fit a width, line limit, alignment and truncation for a subtree (M)
- [ ] **U-536** Text style: letter spacing, line height, text shadow, stroked glyphs, background colour of a run, font features (tabular digits, small caps), variable font axes (M)
- [ ] **U-537** A limit on how far text scales with the user's text size, per view and per subtree (S)
- [ ] **U-538** Inline views in text: icons and images inside a run (L)
- [x] **U-539** Gradients: linear, radial and angular, as one fill type (a colour or a gradient) that `background`, `foregroundColor` and shape fills accept, not separate gradient modifiers (M)
- [x] **U-540** Transforms: scale, rotation, 3D rotation with perspective, anchor point; scaling a view to fit its frame; quarter-turn rotation that rotates layout. Transforms never change layout, and hit testing follows the transformed shape (M)
- [ ] **U-541** Borders and corners: per-side borders, dashed and dotted strokes, a radius per corner, continuous corners, `Outline.ellipse` (M)
- [ ] **U-542** Path outlines: lines, arcs, curves and polygons with stroke caps, joins and dashes, for `Shape` and `clipShape` (L)
- [ ] **U-543** Background blur behind a view: `UIVisualEffectView`; Android 12 and later a blurred backdrop, a translucent fill before (M)
- [ ] **U-544** Forcing light or dark for the app or a subtree (S)
- [ ] **U-545** Colour helpers: HSL and HSV, mixing, luminance and contrast ratio (S)

Controls ([parity](docs/design/controls.md#parity)):
- [ ] **U-546** Control sizes: small, regular and large for buttons, spinners, segmented pickers and toggles, set for a subtree (S)
- [ ] **U-547** Long press actions on buttons; menu buttons with any content as their label (`Menu.content`) (S)
- [ ] **U-548** Mixed-state checkbox; a radio look for pickers (`Style.radio`) (M)
- [ ] **U-549** Slider: a range with two thumbs, each its own accessibility element with adjustable actions; start of drag; a secondary (buffered) track value (L)
- [ ] **U-550** Picker options: icons in menu and segmented options, disabled options, several selected values (toggle button rows) (M)
- [ ] **U-551** Date pickers: date ranges, each end its own accessibility element with adjustable actions; a 24-hour clock regardless of locale, a duration (countdown) picker (L)
- [ ] **U-552** A preview above iOS context menus (S)

Input ([parity](docs/design/input.md#parity)):
- [ ] **U-553** Field decorations: leading icon, trailing text or icon, clear button, showing the password on demand (M)
- [ ] **U-554** Filtering and formatting as the user types (digits only, phone and card masks), in the core before the binding is written (`.inputFilter`). Filters only committed text, never marked (composing) text; tested with an IME (M)
- [ ] **U-555** Field options: read-only, text alignment, a selection binding and selecting all on focus, caret width and height, signed-number and ASCII keyboards, more return-key labels, suggestions off, smart punctuation (M)
- [ ] **U-556** Focus: dismissing the keyboard on a tap outside the field, a custom tab-key order (S)
- [ ] **U-557** Asking the platform to save entered credentials (S)
- [ ] **U-558** Search fields (`Style.search`) and suggestions under a field (M)
- [ ] **U-559** Custom edit menu items; images inserted from the keyboard or pasted (M)
- [ ] **U-560** Form rows with a leading icon, title, subtitle, trailing value and disclosure mark; section headers and footers made of views (M)

Scrolling and layout ([scrolling](docs/design/scrolling-and-lists.md#parity), [layout](docs/design/layout.md#parity)):
- [x] **U-561** Paging and snapping to children in scroll views (L)
- [ ] **U-562** Scroll view options: scrolling to an offset, content kept at the end as it grows, scroll phases, the offset kept across rebuilds and tab switches, content drawn outside the bounds (M)
- [ ] **U-563** Pinch zoom and pan of a scroll view's content (L)
- [ ] **U-564** Headers pinned while a scroll view scrolls (M)
- [ ] **U-565** Pull to refresh on scroll views, sharing U-524's refresh view (S)
- [x] **U-566** `Wrap`: children flowing onto new lines, with spacing and alignment (M)
- [ ] **U-567** Grid columns of different widths (fixed, flexible, fitting content) and cells spanning columns (M)
- [ ] **U-568** Layout extras: children stretched to the tallest sibling, a stack whose axis is data, a stack showing one child and keeping the others alive, divider colour and thickness (M)
- [ ] **U-569** `OneTimeCodeField`: a native row of code boxes with cursor, entry and error animations, code autofill and paste, read as one field; new public API, needs approval ([design](docs/design/input.md)) (L)

### Privacy
- [ ] **U-532** Secure field protection, after U-515: copy and cut off, `FLAG_SECURE` on Android while a secure field has focus, the text redacted in DevTools, the headless print, error messages and crash context (blocks 1.0) ([design](docs/design/security.md)) (S)
- [ ] **U-533** `.sensitive()`: a subtree left out of screen captures (the secure text layer on iOS, `FLAG_SECURE` window-wide on Android) and covered in the app switcher, its text redacted in DevTools; new public API, needs approval ([design](docs/design/security.md)) (M)

### Early slices
Parts of the tasks above that U-312 and U-1014 need first, done on headless and iOS; their Android part comes with U-402.

- [x] **U-530** `cornerRadius(radius:)`: a paint modifier that rounds and clips a view, the `cornerRadius` property (part of U-505; replaced by `clipShape(.roundedRectangle(r))` in U-505, the property kept for rounded outlines) ([design](docs/design/debug-banner.md)) (S)
- [x] **U-531** `Font.weight` (nine weights) and `Font.design` (standard, serif, rounded, monospaced): the `fontWeight` and `fontDesign` properties and their measurement (part of U-501) ([design](docs/design/debug-banner.md)) (S)

**Phase 5 done when:** a settings screen, a form, a long list and a photo grid can be built with no native code, and all their tests pass on both platforms.

---

## Phase 6: Navigation (v0.5)

Goal: multi-screen apps that behave natively on each platform. (was V-600) The design is [navigation](docs/design/navigation.md), which orders the tasks into nine build slices.

- [x] **U-601** Design doc: navigation model, back stack ownership, state kept per screen, deep links, state restoration ([design](docs/design/navigation.md)) (M)
- [~] **U-602** Navigation stack: push, pop, replace, titles, bar items (`UINavigationController`, Android back stack) ([design](docs/design/navigation.md)) (XL)
- [ ] **U-603** Tabs with badges, each tab keeping its own stack ([design](docs/design/navigation.md)) (L)
- [ ] **U-604** Sheets with detents, full-screen covers, dismissal callbacks ([design](docs/design/navigation.md)) (L)
- [ ] **U-605** Alerts, confirmation dialogs and toasts ([design](docs/design/navigation.md)) (M)
- [ ] **U-606** Toolbars and bar buttons ([design](docs/design/navigation.md)) (M)
- [ ] **U-607** Android back handling and predictive back; iOS swipe-back ([design](docs/design/navigation.md)) (M)
- [ ] **U-608** Routes: URL patterns mapped to screens, used by deep links and notifications ([design](docs/design/navigation.md)) (L)
- [ ] **U-609** State restoration after the system ends the app in the background ([design](docs/design/navigation.md)) (L)
- [ ] **U-610** Incoming link validation, with U-608: only declared routes, typed and length-limited parameters, unknown links to `onUnknownLink`, no action on open, verified links in the docs, a fuzz target for the matcher (blocks 1.0) ([design](docs/design/security.md), [navigation](docs/design/navigation.md)) (M)

**Phase 6 done when:** a tabbed app with stacks, sheets and deep links passes integration tests on both platforms.

---

## Phase 7: State package (v0.5)

Goal: state shared across the app, and updates finer than a whole view, in `package:ui/state`, shipped with the framework ([design](docs/design/state.md)).

- [x] **U-701** Core hooks: sources, tracking scopes, leaf patching, skipping views; internal for 1.0; debug checks for writes in `body` and from other isolates (L)
  - [x] Sources, tracking scopes, derived sources settled in the flush, and the debug check for writes in `body` and in a derived value.
  - [x] Leaf patching, skipping views and the debug check for writes from other isolates.
- [x] **U-702** Stores and cells: `Store` with its derived listing, `Cell` with equality cutoff and identity `==`, `ReadCell` for read-only views, `AppConfig.stores`; no `batch`, writes wait for the frame (M)
- [x] **U-703** Derived values: cached, recomputed only when read, cut off when unchanged, consistent within a flush (L)
- [ ] **U-704** `Rows`: an ordered keyed collection with each item tracked on its own; `replaceAll` marks only what changed (M)
- [x] **U-705** `Watch` scopes inside `body` and `Live` leaves that skip the diff (L)
- [x] **U-706** `Pure`: skipping views whose fields are unchanged (M)
  - [x] An environment modifier whose value changes reaches the readers in subtrees that would be skipped: nothing below it is skipped in that update (see environment.md).
- [ ] **U-707** Lifetimes: `Owned` stores for one screen, released on unmount; `Keyed` entries created on first read and released when unread, with `keepFor`, entries made outside a view scope (prefetches) kept for `keepFor` or one frame after the first scope read; `Releasable` (M)
  - [ ] A discarded `Derived` is released at once; today it stays a reader until a value it read is next written. Needed before any release with `package:ui/state`, and before a `Derived` is created in list rows or in `body`.
- [ ] **U-708** `AsyncCell` and `Loadable`: shared loads owned by the cell, refresh keeping the old value and always passing through `isRefreshing`, `failed` values never equal, reload when a tracked input changes, cancelled on release (L)
- [ ] **U-709** `EventCell`: changes only through events and a pure reducer, `on` handlers, a debug history of 100 events that DevTools steps back through (L)
- [ ] **U-710** Stores in tests and on hot reload: `settle()` awaits store tasks; counts of `body` runs, skips and recomputations per frame; app-wide stores saved one by one under their graph names, `Owned` by element path, `Keyed` by key (M)
- [ ] **U-711** Persisted cells in `package:ui/persist`, on `vex:storage`, saved from a storage isolate once per frame (M)
- [ ] **U-712** Benchmarks B1 to B16 and M1 of the state design, in `bench/state.vx` with baselines, judged by the median of several runs (M)
  - [x] B1, B2, B5, B6 and B13 in `bench/state.vx`, all within their targets.
  - [x] M1: a cell takes 56 bytes (64 with the list that holds it in the benchmark), down from 140: its value is one private field, the first reader is kept in the cell and the rest in a `Readers` allocated on a second reader, and a cell no longer records where it was created, so the write-during-body message doesn't name the line (the stack trace does).
  - [ ] B3: a `Live` label in at most 1 µs and 2 allocations per frame. The reconcile step alone is 0.21 µs and 4 allocations; the rest is text measurement, layout and the patch, which the next attempt targets.

**Phase 7 done when:** every primitive is approved, built, tested and meets its performance target.

---

## Phase 8: Platform services (v0.6)

Goal: what apps need from the device, built on the language's standard library where it already exists (`vex:storage`, `vex:http`, `vex:datetime`).

- [ ] **U-801** Device and app information, platform checks, orientation (S)
- [ ] **U-802** Haptics, clipboard (with `sensitive:` copies, local and expiring, per the [security design](docs/design/security.md)), share sheet (M)
- [ ] **U-803** Opening URLs and other apps (S)
- [ ] **U-804** Permissions: request and status for camera, microphone, photos, location, notifications, contacts and more, with usage text from the manifest (L)
- [ ] **U-805** Preferences (`UserDefaults`, `SharedPreferences`); secure storage is U-813 (M)
- [ ] **U-806** Lifecycle: foreground, background, memory warnings, saving work before suspension (M)
- [ ] **U-807** Localisation: translation files, lookup, placeholders, plurals, previewing another locale (L)
- [ ] **U-808** Formatting numbers, currencies, dates and relative times with the platform's formatters (M)
- [ ] **U-809** Right-to-left layout end to end (M)
- [ ] **U-810** Accessibility modifiers: labels, hints, values, roles, custom actions, grouping, announcements (L)
- [ ] **U-811** Accessibility checks in view tests and the debug build: missing labels, small tap targets, contrast (was V-606) (L)
- [ ] **U-812** Force update: remote minimum and latest versions, blocking and optional prompts (M)
- [ ] **U-813** Secure storage (split from U-805): `SecureStorage` on the Keychain and an Android Keystore key, access levels, optional user authentication (U-1114), no backup, cleared after a reinstall, an in-memory headless store; the rule against secrets built into apps in its docs; new public API, needs approval (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-814** Network security defaults: the template's network security config (no cleartext, system trust anchors, a debug-only exception for the Mac's dev server), ATS left on, both hosts installing the platform's cleartext policy into `vex:http` and `vex:net` (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-815** Safe logging: no app data in release messages and reports, release standard output kept out of logcat unless `[app] release-logs`, a test that a token reaches no log or report (blocks 1.0) ([design](docs/design/security.md)) (S)
- [ ] **U-816** Privacy declarations: `App.framework`'s privacy manifest merged from the packages' `[privacy.ios]` tables, packages naming the usage strings they need and the build failing without them, the prompt rules in U-804's docs (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-817** System bars: status bar style per screen, Android navigation bar colour, hiding the bars, locking the orientation. The innermost presented screen wins; two screens at the same level asking for different values stop debug builds; iOS uses `setNeedsUpdateOfSupportedInterfaceOrientations` ([parity](docs/design/environment.md#parity)) (M)
- [ ] **U-818** Environment values: window size, screen reader running, bold text, inverted colours, reduce transparency, high contrast, 24-hour time, system gesture insets ([parity](docs/design/environment.md#parity)) (M)
- [ ] **U-819** App title and colour in the app switcher ([parity](docs/design/environment.md#parity)) (S)

**Phase 8 done when:** a sample app uses every service on both platforms with passing integration tests.

---

## Phase 9: Gestures and animation (v0.7)

Goal: interaction and motion that feel native. Animation runs on the platform's own animators. (was V-700 to V-705)

- [ ] **U-901** Design doc: gestures, implicit and explicit animations, the frame clock, how animations drive state, meeting the animation rules of the [performance design](docs/design/performance.md) (M)
- [ ] **U-902** Gestures: tap, double tap, long press, drag, swipe, pinch, rotate, with velocity (L)
- [ ] **U-903** Gesture conflicts with scrolling and the system's back gestures (M)
- [ ] **U-904** Frame clock: `CADisplayLink` and `Choreographer` drive a frame stream at the display's rate (M)
- [ ] **U-905** Implicit animations of opacity, position, size, scale, rotation and colour (L)
- [ ] **U-906** Explicit animations: controllers, curves, springs, sequences, repeats (L)
- [ ] **U-907** Transitions for inserted and removed views, and page transitions (L)
- [ ] **U-908** Gesture-driven animation: flings and springs from a gesture's velocity (L)
- [ ] **U-909** Reduce Motion respected everywhere (S)
- [ ] **U-910** The platform's press feedback on views with a tap action: a highlight on iOS, a ripple on Android; respects Reduce Motion and never fires for a touch that starts a scroll ([parity](docs/design/events.md#parity)) (S)
- [ ] **U-911** Raw touches: down, move, up and cancel, with location, pressure and pointer kind ([parity](docs/design/events.md#parity)) (M)
- [ ] **U-912** Letting touches pass through a view ([parity](docs/design/events.md#parity)) (S)
- [ ] **U-913** Drag and drop inside the app and between apps ([parity](docs/design/events.md#parity)) (L)

**Phase 9 done when:** a demo of each gesture and animation holds the display's frame rate on a mid-range phone.

---

## Phase 10: Developer tools (v0.8)

Goal: day-to-day work on a par with the best mobile frameworks: create, run, reload, inspect and debug from the terminal and the editor.

Needs from the language repo: V-500 (hot reload runtime, with the parts listed in the [hot reload design](docs/design/hot-reload.md)), V-513 (device picker in the editor plugins).

- [x] **U-1001** App commands under `vex`, per U-109: the framework's side of the hand-off from `vex` as the `ui` extension (`packages/ui/extension/`, `vex new --app`, run, build, test, clean, devices, logs), help, version, `tools/install-extension.sh` for development; the embedded Vex SDK is U-1209's (M)
- [ ] **U-1002** `vex` command for new apps: app, package and native package templates, the app template with its committed iOS and Android projects (U-311) (M)
- [x] **U-1003** `vex devices` and `vex emulators`: list and launch simulators, emulators and connected phones (M)
- [ ] **U-1004** `vex run` for apps: debug build, install, launch and logs on any device (L)
- [ ] **U-1005** Hot reload on simulators, emulators and phones, keeping state; hot restart. Done when U-1015 to U-1019 are ([design](docs/design/hot-reload.md)) (XL)
- [x] **U-1006** `vex doctor` app checks: Xcode, Android Studio, SDK, NDK, devices; says what is missing and how to fix it, never installs it (M)
- [ ] **U-1007** Icons command: writes the app icons and launch screens of the committed native projects again from one source image and a background colour, on request (M)
- [ ] **U-1008** DevTools: view tree, layout bounds, environment and logs for a running app. Done when U-1022, U-1023, U-1024 and U-1029 are ([design](docs/design/devtools.md)) (XL)
- [ ] **U-1009** DevTools: state, rebuild counts, dependency graph and event log with stepping back. Done when U-1026 to U-1028 are ([design](docs/design/devtools.md)) (L)
- [ ] **U-1010** Performance overlay and frame timeline (was V-740) (M)
- [ ] **U-1011** Debug error screen with the failing `.vx` line; release crash reports with symbols (M)
- [ ] **U-1012** Editor integration: run, reload and DevTools from the VS Code and JetBrains plugins. Its DevTools part is U-1022's editor half and U-1025 ([design](docs/design/devtools.md)) (M)
- [ ] **U-1013** Upgrade command: applies the documented patches between `VEX_TEMPLATE_VERSION`s to an app's `ios/` and `android/`, editing only the lines each patch names (M)
- [x] **U-1014** Debug badge: a `DEBUG` ribbon across the window's top trailing corner in debug builds, over the app and letting touches through, replacing the stats pill (owner, 2026-12-04); frame stages still timed into the frame log for U-1008 and U-1010; `AppConfig.debugBanner` to turn it off ([design](docs/design/debug-banner.md)) (M)
- [x] **U-1015** Hot restart on simulators, for U-1005 and U-1012: the `run` command reads `reload`, `restart` and `stop` from stdin, rebuilds the Vex library, relinks Runner into the installed bundle with Xcode's objects, signs it ad hoc and relaunches on the same console, falling back to `xcodebuild` when `ios/`, assets or `package.toml` changed; `reloading`, `diagnostic`, `reloadFailed` and `reloaded` events with timing and the fallback's reason; compile errors keep the old app running; phones restart through `devicectl`; `tools/reload-check.sh` on `vex-temp` ([design](docs/design/hot-reload.md)) (L)
- [x] **U-1016** Editor reload, U-1012's reload part: `vexui.hotReloadOnSave` (default on), Hot Reload (`$(zap)`) and Hot Restart (`$(debug-restart)`) in the debug toolbar, the toolbar's Restart as a hot restart, status bar messages with timing, reload compile errors in Problems ([design](docs/design/hot-reload.md)) (M)
- [x] **U-1017** Reloadable app library on simulators, for U-1005: the iOS layer reaches the core through a `vxui_entry` table; reload and restart both build a reloadable library that the debug loader swaps into the running app from its data container on a control file, with load, detach, stop, start and attach between frames, keeping the process and its window; the app is relaunched only for native changes or when a swap fails ([design](docs/design/hot-reload.md)) (L)
- [x] **U-1018** State transplant, for U-1005: `State` values carried by element path, field position and shape fingerprint, shared structure kept within each state, states of changed shapes reset and reported, restart for `main`, root or `AppConfig` changes; scroll offsets and focus by element path left for later ([design](docs/design/hot-reload.md)) (L)
- [ ] **U-1019** Headless reload host, for U-1005 and U-1012: `vxui-reload-host` loads the app library on the Mac with the headless backend for `run --device headless`; versioned fixture apps test what each kind of change keeps, in `tools/check.sh` (M)
- [ ] **U-1020** The app's reload state in debug builds: `ready` with the last time, `reloading`, `failed` with the error count, `restart only`, shown only under a reload session; its place is to be decided, since the banner's panel it was to sit in is gone ([design](docs/design/hot-reload.md)) (S)
- [ ] **U-1021** Reload on phones: try a library signed with the developer's identity and copied into the app's container; if iOS refuses it, phones keep hot restart and `launched` says so (M)
- [x] **U-1022** DevTools first version, for U-1008, U-1010 and U-1012: a server on `127.0.0.1` in debug builds only (a debug-only C socket, no `vex:net` or `vex:crypto` in apps), started by the CLI's 128-bit per-run token, one client at a time, protocol v1 (`hello`, `tree.get`, `node.get`, `subscribe` to frames, stats and tree changes), the run's `devtools` event, and in VS Code the Open DevTools command, a blue toolbar button after Stop, a status item and a panel with the Inspector tree and the Performance panel ([design](docs/design/devtools.md)) (L)
- [ ] **U-1023** DevTools highlight and layout, for U-1008: the selected view highlighted on the device, layout bounds of every view, the layout section; internal `passesTouches` and border properties (ABI 1.4) ([design](docs/design/devtools.md)) (M)
- [ ] **U-1024** DevTools logs and environment, for U-1008: the framework's error and warning buffer merged with the run's output, traces linked to `.vx` lines, the environment and its changes ([design](docs/design/devtools.md)) (M)
- [x] **U-1025** DevTools jump to source, for U-1012: view origins as links, `Type.declaredAt` for composed views (the nearest located descendant until it lands), Reveal in DevTools ([design](docs/design/devtools.md)) (S)
- [x] **U-1026** DevTools state and rebuild counts, for U-1009: a view's states with values, types and versions, named through `Fields<T>` field names once they land; rebuild counts in the tree with a reset ([design](docs/design/devtools.md)) (M)
- [ ] **U-1027** DevTools dependency graph, for U-1009: what a view reads and who reads a state, around the selection ([design](docs/design/devtools.md)) (M)
- [ ] **U-1028** DevTools event log with stepping back, for U-1009: events with handlers, writes and dropped events, recorded on request, stepping back through reload snapshots ([design](docs/design/devtools.md)) (L)
- [ ] **U-1029** DevTools pick on device, for U-1008: a tap on the simulator selects a view; needs touch locations (U-902) ([design](docs/design/devtools.md)) (S)
- [ ] **U-1030** DevTools tree search, for U-1008: search by type, text, key, `testId` or origin file, filters to composed views or rebuilt ones, matches revealed and highlighted ([design](docs/design/devtools.md)) (S)
- [ ] **U-1031** DevTools layout explorer, for U-1008: flex properties, offered and taken sizes, alignment, overflow, clipping and zero-size warnings, flex and padding editable live through debug-only overrides ([design](docs/design/devtools.md)) (M)
- [ ] **U-1032** DevTools debug paint, for U-1008: bounds, padding and spacing shaded on the device, text baselines from the platform's font metrics ([design](docs/design/devtools.md)) (M)
- [ ] **U-1033** DevTools rebuild and update flashes, for U-1008: views flash on the device when their `body` ran or a patch reached them; the platform's redraw flashes where it has them (Android) ([design](docs/design/devtools.md)) (S)
- [ ] **U-1034** DevTools native view hierarchy, for U-1008: the platform's views in the window beside the Vex tree, linked to their elements ([design](docs/design/devtools.md)) (M)
- [ ] **U-1035** Profile mode, for U-1010: `vex run --profile` builds optimised with DevTools and its hooks behind `os.isDebug || os.isProfile`, a read-only inspector, no reload or badge; release stays free of it, checked by the release test; needs `os.isProfile` from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1036** DevTools on phones and Android: the CLI forwards the app's port (`devicectl` on iPhones, `adb forward` on Android) and the `devtools` event names it ([design](docs/design/devtools.md)) (M)
- [ ] **U-1037** DevTools frame chart with jank, for U-1010: build, layout, diff, apply and native stages per frame against the display's real refresh rate, janky frames marked and counted ([design](docs/design/devtools.md)) (M)
- [ ] **U-1038** DevTools platform frame timing, for U-1010: the Core Animation commit and present time on iOS; UI thread, RenderThread and GPU times from `FrameMetrics` on Android ([design](docs/design/devtools.md)) (M)
- [ ] **U-1039** DevTools timeline, for U-1010: framework trace events, and app ones once their names are settled (`Trace.span` and `Trace.mark` are provisional), recorded on request and exported as a trace file; framework stages as `os_signpost` and `ATrace` sections ([design](docs/design/devtools.md)) (L)
- [ ] **U-1040** DevTools rebuild statistics, for U-1010: rebuilds per view, per frame and in total since a reset, the views rebuilt most, and `body` times when tracking is on ([design](docs/design/devtools.md)) (M)
- [ ] **U-1041** CPU sampler, for U-1010: main and other isolates sampled at 1 kHz while recording (Mach thread sampling on iOS, per-thread timer signals on Android, `simpleperf` import), stacks mapped to `.vx` lines; needs frame pointers, an address map and isolate threads from vex-lang ([design](docs/design/devtools.md)) (L)
- [ ] **U-1042** DevTools CPU profiler panel, for U-1010: record and stop, flame chart, call tree and bottom-up views linked to `.vx` lines, native frames toggle, isolate and time range filters ([design](docs/design/devtools.md)) (M)
- [ ] **U-1043** DevTools memory chart: heap per isolate over time, collections with kind, duration and bytes freed, process footprint, native views by kind, decoded image bytes; needs collector events from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1044** DevTools allocations and heap snapshots: allocations per type over a range, snapshots by type with retaining paths, two snapshots diffed; needs allocation sampling and heap walks from vex-lang ([design](docs/design/devtools.md)) (L)
- [ ] **U-1045** DevTools leak hints: elements, states and stores a closed screen released that are still reachable after a full collection, with the path that keeps them; needs a reachability query or weak references from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1046** DevTools network panel: every `vex:http` request with timing, headers, bodies, status, redirects and errors, filters and HAR export; needs an instrumentation hook in `vex:http` ([design](docs/design/devtools.md)) (L)
- [ ] **U-1047** Structured logs: `Log` (a provisional name) with levels, fields and caller locations, to DevTools and the console in debug and profile builds and to the platform log in release; filters; errors with their `.vx` stack ([design](docs/design/devtools.md)) (M)
- [ ] **U-1048** DevTools stores, for U-1009: stores from `AppConfig.stores` with every tracked value, its version, readers and state, and values edited from the panel (`state.set`, `store.set`); needs U-702 to U-709 ([design](docs/design/devtools.md)) (M)
- [ ] **U-1049** App size analysis: `vex build --analyze-size` breaks a release build down by Vex module and package, assets, C and the platform layer into `size.json`, opened and diffed in DevTools; needs sizes per `.vx` module from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1050** DevTools deep links: routes listed, a URL matched to its screen and parameters, opened on the device, domain files checked; needs U-608 ([design](docs/design/devtools.md)) (S)
- [ ] **U-1051** DevTools accessibility inspector: labels, roles, values, contrast, small touch targets and unreachable views, beside the platform's accessibility tree; shares U-811's checks ([design](docs/design/devtools.md)) (M)
- [ ] **U-1052** DevTools reload history, for U-1012: each reload and restart with its time, files, duration and the states kept or reset ([design](docs/design/devtools.md)) (S)
- [ ] **U-1053** DevTools platform conditions: dark mode, text scale, locale, right-to-left, reduced motion and bold text set from the panel, in the environment and on the platform ([design](docs/design/devtools.md)) (M)
- [ ] **U-1054** Source debugger on simulators, for U-1012: breakpoints on `.vx` lines (conditions, hit counts, logpoints), continue, pause, step in, over and out, and the call stack, by the `vex-ui` adapter forwarding to `vex dap` attached to the app; launched waiting for the debugger, built with debug info and `--opt 0`, breakpoints kept across reloads; `vex-ui run --debugger` and attach builds at `--opt 0`; needs attach, debug info in app builds and reloaded libraries from vex-lang ([design](docs/design/devtools.md)) (L)
- [ ] **U-1055** Debugger variables, errors and evaluation, for U-1012: Vex values for locals, parameters and `self`, pause on runtime, thrown and framework-caught errors (`vxui_debug_error_reported`), package and runtime frames as library code, evaluation of variable paths and later full expressions; needs exception filters, frames by package and expressions from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1056** Debugger on phones and Android: lldb through the debug server `devicectl` starts on iPhones and the NDK's `lldb-server` over `adb` on Android; needs remote attach in `vex dap` ([design](docs/design/devtools.md)) (M)
- [ ] **U-1057** DevTools connect to a running app, for U-1008: `vex-ui attach` and `"request": "attach"` for debug apps an earlier run launched, through per-run files the CLI keeps; reconnect with backoff after a drop, `ping` for half-open connections ([design](docs/design/devtools.md)) (M)
- [ ] **U-1058** DevTools inspector options, for U-1008: hover a row to outline its view on the device (`node.hover`), auto-refresh after reloads, restarts and navigation keeping the selection, a toggle for framework-internal and package views with the project's folders kept in the app's `[devtools]` table of `package.toml` (owned by `package:ui`); per-user preferences in editor settings ([design](docs/design/devtools.md)) (S)
- [ ] **U-1059** DevTools oversized images, for U-1010: images decoded at more than twice the bytes of their drawn pixels marked on the device, with a logged hint naming the decode size to ask for ([design](docs/design/devtools.md)) (S)
- [ ] **U-1060** On-device performance overlay, U-1010's overlay: a small graph of recent frame times drawn by a native view in the app, toggled from the panel, in debug and profile builds; internal `perfGraph` kind ([design](docs/design/devtools.md)) (S)
- [ ] **U-1061** DevTools tracing toggles, for U-1010: body runs, layouts and native applies as timeline events while on (`trace.set`), with a warning that they slow frames ([design](docs/design/devtools.md)) (S)
- [ ] **U-1062** DevTools frame analysis, for U-1010: hints for a janky frame (slow bodies, large diffs, long list layout, main-thread image decodes, slow commits) linked to views and `.vx` lines (`frame.analyze`) ([design](docs/design/devtools.md)) (M)
- [ ] **U-1063** DevTools slow animations: a 1x to 10x time-dilation switch for the frame clock's animations, Core Animation's layer speed and Android's animator duration scale; built with Phase 9 (U-904 to U-907) ([design](docs/design/devtools.md)) (S)
- [ ] **U-1064** DevTools import and export: performance, CPU and memory data saved to and loaded from a `.vxdevtools` file, offline mode with no app connected (`vexui.openDevToolsFile`) ([design](docs/design/devtools.md)) (M)
- [ ] **U-1065** CPU sampling rate and startup profiling, for U-1010: low, medium and high rates; `vex run --record-startup` records from launch and keeps the first samples once the buffer fills ([design](docs/design/devtools.md)) (M)
- [ ] **U-1066** DevTools CPU method table, filters and search, for U-1010: callers and callees per function, filters by module, package and app span tag, search; needs each function's module and package from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1067** DevTools memory extras: refresh on each collection, CSV export, pinned types, tracing instances of chosen types with allocating stacks; needs collector events and allocation stacks from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1068** DevTools network extras: WebSocket connections with frames and lifecycle, copy as cURL, pause and resume, response size, recording from startup, clear; WebSockets need a client and its hook in `vex:http` ([design](docs/design/devtools.md)) (M)
- [ ] **U-1069** DevTools logging extras: collector and framework events (janky frames, reloads, navigation) in the log, a details view of structured fields and stacks, search; needs collector events from vex-lang ([design](docs/design/devtools.md)) (S)
- [ ] **U-1070** App size extras: a treemap with drill-down and breadcrumbs, a table, a "why included" dominator tree and a call graph; needs a reference graph from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1071** **Later**, after protocol v1 is declared stable: DevTools package panels, a providing package's `[devtools]` `panel` and `title` shown when an app depends on it, enabled per project in the app's `[devtools.package-panels]`, in a sandboxed webview, served by `DevTools.handle`, `DevTools.post` and the `ext.*` namespace ([design](docs/design/devtools.md)) (L)
- [ ] **U-1072** Property editor: the arguments of the view call under the cursor in a form (text, numbers, enums, colours), written into the `.vx` source and hot reloaded; needs a language server request for calls from vex-lang ([design](docs/design/devtools.md)) (M)
- [ ] **U-1073** DevTools environment overrides (`env.override`), the follow-up to U-1026: environment values set from the State panel for the run, in the framework's environment only; the platform's own conditions stay in U-1053 ([design](docs/design/devtools.md)) (S)

### Performance program

The [performance design](docs/design/performance.md) makes "smoother than a comparable framework in every complex case" a contract: scenarios P1 to P13 with absolute gates, at 120 Hz and 60 Hz, measured on the reference phones; every performance pull request carries before and after numbers from the reference phone.

- [ ] **U-1074** Trace markers in profile builds: frame stages, list binds, image decodes and `vxui_frame` as `ATrace` sections on Android and `os_signpost` intervals on iOS, named as in DevTools, one check per stage when tracing is off ([design](docs/design/performance.md)) (M)
- [ ] **U-1075** Performance app `examples/perf`: scenarios P1 to P13 chosen by a launch argument, seeded data and bundled images, each scenario also a headless view test of its records, `body` runs, allocations and binds ([design](docs/design/performance.md)) (L)
- [ ] **U-1076** Android runner `tools/perf-android.sh` behind `tools/perf.sh`: drives scenarios with `adb input`, records Perfetto with FrameTimeline, `gfxinfo` framestats, `meminfo` and `am start -W`, discards throttled runs, prints JSON lines ([design](docs/design/performance.md)) (L)
- [ ] **U-1077** iOS runner `tools/perf-ios.sh`: an XCTest UI target in the perf app driving the scenarios, `xctrace` Animation Hitches and signposts on devices, the simulator as a rough guide; device runs need U-308 ([design](docs/design/performance.md)) (L)
- [ ] **U-1078** Gates and baselines: `examples/perf/gates.json` with the absolute gates, per-device baselines in `examples/perf/baseline/`, and `tools/perf-compare.sh` failing on a gate, with `--release` for the release gates ([design](docs/design/performance.md)) (M)
- [ ] **U-1079** Release gate runs: the full suite before every preview tag and after each major OS update of a reference phone, results recorded in the pull request or release notes ([design](docs/design/performance.md)) (S)
- [ ] **U-1080** Comparison runs: each scenario against an equivalent app in a comparable framework, kept outside the repo, measured with the same scripts; a loss filed as a task before the slice that ran it is ticked ([design](docs/design/performance.md)) (M)
- [ ] **U-1081** Text layout reuse: the Android backend measures long texts with `PrecomputedText`, sets the same text on the label it draws, and precomputes prefetched rows off the main thread; on iOS a label drawing a cached layout only if P7 misses its gate ([design](docs/design/performance.md)) (M)
- [ ] **U-1082** List diffs off the main thread: above a threshold measured on the reference phones, the changed middle of a list's keys diffed on a worker isolate on shared snapshots, the edit script applied as one `listUpdate`; needs the language's shared values for the no-copy path ([design](docs/design/performance.md)) (M)
- [ ] **U-1083** Frame chart additions for the contract: frames with no Vex work counted, list binds per frame and their times as a track, per-frame readers marked on the frames they cost, and frame analysis hints for binds over budget and off-thread diffs ([design](docs/design/performance.md)) (M)

**Phase 10 done when:** a new developer goes from install to an app on their phone with hot reload in under ten minutes, following only the docs.

---

## Phase 11: Native code and packages (v0.9)

Goal: anything the framework doesn't cover can be reached from Vex, and wrapped once as a package.

Needs from the language repo: V-306 and V-405 (Objective-C, Swift and Java bindings), V-604 (direct native calls).

- [ ] **U-1101** Native views inside the tree: embedding an existing UIKit or Android view (L)
- [ ] **U-1102** Native packages: native sources per platform in the package manifest, built with the app (L)
- [ ] **U-1103** Platform capabilities from packages: Info.plist keys, entitlements, AndroidManifest entries merged into the app (M)
- [ ] **U-1104** Native SDK dependencies declared in packages: Swift Package references added to the app's Xcode project, Gradle and Maven dependencies through the framework's Gradle plugin (L)
- [ ] **U-1105** Threading rules for native callbacks: delivered on the main thread, background work on isolates (M)
- [ ] **U-1106** Package testing on both platforms, and a guide to writing packages (M)
- [ ] **U-1107** Native bindings in packages through the language's `vex bind c`, `vex bind ios` and `vex bind android` (M)

### First-party packages
Each one is designed and approved before it is built; versioned and released with the framework.

- [ ] **U-1110** Notifications: local notifications, and push through APNs and FCM (L)
- [ ] **U-1111** Firebase: auth, Firestore, messaging, storage, remote config, crash reports (XL)
- [ ] **U-1112** Maps: MapKit and Google Maps (L)
- [ ] **U-1113** Camera: photo, video, barcode scanning (L)
- [ ] **U-1114** Biometrics: Face ID, Touch ID, BiometricPrompt (M)
- [ ] **U-1115** In-app purchases: StoreKit 2 and Google Play Billing (L)
- [ ] **U-1116** Payments: Apple Pay and Google Pay (L)
- [ ] **U-1117** Web view (M)
- [ ] **U-1118** Analytics with pluggable providers (M)
- [ ] **U-1119** Attestation (`attest`): App Attest with a DeviceCheck fallback and Play Integrity standard requests, a token bound to the server's challenge for the app's server to verify; the server's side documented ([design](docs/design/security.md)) (L)
- [ ] **U-1120** Device integrity (`integrity`): debugger, jailbreak and root, hooking, signature and emulator signals for a server to weigh, with their limits in the first doc comment ([design](docs/design/security.md)) (M)

**Phase 11 done when:** each first-party package has a sample app and integration tests passing on both platforms.

---

## Phase 12: Build, release and delivery (v0.9)

Goal: store-ready apps, built the same way on a Mac and on CI.

- [ ] **U-1201** App settings: `version = "1.0.0+N"` as the single version, the `[platforms]` levels of packages with `[app]` overrides, `--build-name` and `--build-number`, and their checks; id, name, icon, splash and usage text stay in the native projects (M)
- [ ] **U-1202** Flavors: separate ids, names, icons and settings per environment (M)
- [ ] **U-1203** iOS release: archive, export for App Store, ad hoc and development, upload to App Store Connect (L)
- [ ] **U-1204** Android release: signed App Bundle and APK, upload key handling (M)
- [ ] **U-1205** Signing on CI for both platforms; a reference GitHub Actions workflow (M)
- [ ] **U-1206** Integration tests on device CI (simulators, emulators, a device farm) (L)
- [ ] **U-1207** Code push design: signed patches of Vex code, channels, rollout, rollback, what store rules allow; meets the requirements of the [security design](docs/design/security.md) (a key never in the app, forward-only versions, off by default) (M)
- [ ] **U-1208** Code push: release baselines, building and verifying patches, the in-app updater (XL)
- [ ] **U-1209** Framework SDK archives for macOS, Linux and Windows embedding the pinned Vex SDK, signed and checksummed; self-update (L)
- [ ] **U-1210** Version enforcement: the `[platforms]` table of `package:ui`, toolchain checks in every building command, minimums below the floor as build errors (M)
- [ ] **U-1211** Release hardening: stripped `App.framework` and `libapp.so`, hidden symbols with named exports, dead stripping and ThinLTO, stack protector, fortify, PIE and RELRO from vex-lang's flags; the template's and Gradle plugin's release settings (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-1212** Crash symbols, with U-1011: `App.framework.dSYM` archived with the app, `native-debug-symbols.zip` in the bundle, and `build/<target>/symbols/` holding them with the `.vxsym`, R8's mapping, the obfuscation map and a manifest of build ids for `vex symbolize` (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-1213** Kotlin shrinking: R8 with the Gradle plugin's consumer rules for what JNI names (`UsedFromNative`), resource shrinking in the template, the release APK passing the emulator smoke test (blocks 1.0) ([design](docs/design/security.md)) (S)
- [ ] **U-1214** Release check: `tools/release-check.sh` builds the template in release for both platforms and checks exports, stripping, symbol file ids, hardening, 16 KB alignment, no debug machinery, no machine paths and size (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-1215** Obfuscation in app builds: `--obfuscate` through `vex build --target ios|android`, string encryption, its map in `symbols/`, and tests that no framework key depends on `Type.name` or `fieldNames()` ([design](docs/design/security.md)) (M)
- [ ] **U-1216** Native boundary checks: the event sink checked in every build as the decoder is, UTF-16 JNI text, no unbounded copies (a grep in `tools/check.sh`), libFuzzer targets for the decoder, the event sink and measurement requests under sanitizers, `tools/check.sh --fuzz` (blocks 1.0) ([design](docs/design/security.md)) (M)
- [ ] **U-1217** Supply chain for apps: `build/<target>/sbom.spdx.json` from vex-lang's SBOM plus the native components the framework pins, a test that the app library builds identically in two folders, a checksum for the template's Gradle wrapper ([design](docs/design/security.md)) (M)

### Add to app ([design](docs/design/add-to-app.md))

- [ ] **U-1218** Named entries: `entry(name:build:)` with `Codable` arguments beside `app(root)`, duplicates reported (M)
- [ ] **U-1219** Spike: one Swift package linking the debug or release XCFramework by build configuration; the two-package fallback if it fails (S)
- [ ] **U-1220** Several roots: root handles in the core and ABI 3.0 (`vxui_root_open`, attach, detach and environment per root), one frame for all visible roots, hidden roots doing no work, per-root reload and restart; platform contract, iOS and Android docs updated (XL)
- [ ] **U-1221** `vex build --target ios --format package|xcframework` and `vex new --module`: one XCFramework with the program, runtime, iOS layer and packages, the Swift API as source, package dependencies in `Package.swift`, both variants (L)
- [ ] **U-1222** iOS host API: `VexViewController`, `VexView` with content sizing, `VexScreen`, `VexRuntime`, results, joining the host's navigation stack, closing (L)
- [ ] **U-1223** `vex build --target android --format aar`: a local Maven repository with debug and release variants in module metadata, `libshopvex.so` naming, transitive dependencies, the platform floor with `tools:overrideLibrary` and `VexRuntime.isSupported` (L)
- [ ] **U-1224** Android host API: `VexActivity.intent` and `contract`, `VexView`, the AndroidX artifact with `VexFragment` and `VexContent`, back through the host's dispatcher (L)
- [ ] **U-1225** Host messages in Vex: `ToHost`, `FromHost`, `HostRequest`, `env.host`, `Host.process`, `close(result:)`, `testing.FakeHost` (M)
- [ ] **U-1226** Generated Swift and Kotlin message and argument types from the module's API description, with the JSON coders (L)
- [ ] **U-1227** Theming from the host: inherited tint, theme and traits, the host's accent in the environment, `VexTheme` (M)
- [ ] **U-1228** Embedded lifecycle: visibility per container, hidden roots queued, process background, `VexRuntime.stop` (M)
- [ ] **U-1229** `vex run --attach`: debug variant as a reloadable library, the run file and token, reload and restart inside the host (L)
- [ ] **U-1230** DevTools roots and host messages; `VexTesting` with `debugDump()` for host tests (M)
- [ ] **U-1231** Plugin for drawing-engine apps: `VexScreen.open`, `VexEmbed` as a platform view, generated message classes, documented costs; sample hosts in `examples/add-to-app/` (L)
- [ ] **U-1232** Add-to-app gates: resident memory of the first and second root, return after closing, download size per slice and ABI, measured on the reference phones (M)
- [ ] **U-1233** Message cost: JSON round trip and large payloads measured; a binary format only if hosts would notice (S)

**Phase 12 done when:** the sample apps are built and shipped to TestFlight and a Play testing track from CI.

---

## Phase 13: 1.0

Goal: an API that doesn't break within 1.x.

- [ ] **U-1301** Full API review against U-102; rename and remove before the freeze (L)
- [ ] **U-1302** Deprecation support: warnings that name the replacement, and a policy of one minor release before removal (M)
- [ ] **U-1303** Reference docs from doc comments; the public site brought in line with the shipped API (L)
- [ ] **U-1304** Sample apps: todo, shop, chat, news reader, each on both platforms (L)
- [ ] **U-1305** Performance targets met: the release gates of the [performance design](docs/design/performance.md) (0 frames over budget in P1, P2 with its thermal run and P5, at 120 Hz and 60 Hz on the reference phones), launch time, memory and app size against published baselines (L)
- [ ] **U-1306** Accessibility audit with VoiceOver and TalkBack on every view (M)
- [ ] **U-1307** Security review against the checklist of the [security design](docs/design/security.md): release hardening and symbols, R8, secrets, storage, network, logging, screen protection, privacy manifests, deep links, native boundaries, code push, integrity packages and the supply chain, by someone who didn't build the part, recorded in the decisions log (blocks 1.0) (M)
- [ ] **U-1308** Release: semantic versioning, changelog, migration guide from the last preview (S)

**1.0 done when:** U-1301 to U-1308 are done and the owner signs off.

---

## After 1.0

- Tablets and foldables: split views, multiple windows, pointer and keyboard input
- Graphics: canvas drawing, shaders and 3D, from the language roadmap (V-710 to V-732)
- Vector animation files
- Home-screen widgets, app extensions, watch apps
- Desktop (macOS) and web targets

---

## Language dependencies

Work tracked in `../VEX/BACKLOG.md` that this backlog waits on:

| Language task | Needed by |
|---|---|
| V-300 iOS cross-compilation | Phase 3 |
| V-400 Android NDK cross-compilation | Phase 4 |
| V-500 Hot reload runtime | U-1005 |
| V-500: reloadable app build (program and runtimes in a dylib, host-side C in an archive) and the `[c.ios]` frameworks linked into `--shared` builds | U-1017, U-1019 |
| V-500: `[c] exports` for package C symbols in shared builds | U-1017, U-1019 |
| V-500: `vex_stop()` ending a library's runtime and freeing its heap | U-1017 |
| V-500: `--opt` levels for builds that keep `os.isDebug`, read by `--xcode` | U-1015 |
| V-500: `runtime.shapeOf`, `runtime.snapshot` and `runtime.restore` in debug builds (shipped as `vex:runtime/reload`) | U-1018 |
| Incremental compile per module (filed when a sample app's `-O0` build passes 1 s) | Hot reload under 300 ms |
| V-513 Device picker in the editor plugins | U-1012 |
| V-306 Objective-C and Swift bindings | Phase 11 |
| V-405 Java bindings | Phase 11 |
| V-604 Direct native calls | Phase 11 |
| V-196 Generic methods in interface extensions, and sub-interface defaults | U-207, U-905 (modifiers that take any value) |
| V-197 Deprecation | U-1302 |
| V-198 Dynamic types: type ids, AnyHashable, `is` on generics | U-202, U-206 |
| V-199 Derived field listing | U-203 (`State` fields kept across rebuilds) |
| V-611 Local path dependencies | Examples and sample apps |
| V-612 `vex test ./...` | `tools/check.sh` |
| `vex` handing app commands to the framework (to be filed with U-109) | Phase 10 |
| V-929 Several project tables per extension (`[module]` claiming projects) | U-1221, U-1223, U-1229 |
| V-930 `vex build --emit-api`, JSON from the `vex doc` model | U-1218, U-1226 |
| V-931 An error naming both libraries when two runtimes load | U-1221, U-1223 |
| V-932 `vex build --archive --xcframework` | U-1221 |
| V-933 Lazy start on the first export call on its thread | U-1221, U-1222, U-1223 |
| Now: task scopes, tasks started from plain code, owned and cancelled together | U-707, U-708, U-709, U-527 (downloads owned by the image loader) |
| Merged (67ab7ec): `Codable` on value structs, keeping them inline | U-711, app domain types |
| Merged (67ab7ec): identity fast path in `==`, and an O(1) freeze for lists and maps | U-702 debug checks, cutoff cost |
| Merged (67ab7ec): lazy `let` fields that may use `self` | Stores with derived values (U-703) |
| Next: compile-time key paths (read, write by copy, `==` and hash, composition, debug names), then nested copy through key paths | Bindings and slices after U-702 |
| Next: derived identity equality through an interface | Stores held by `Pure` views (U-706) |
| Next: cooperative cancelling of `isolate.run` work | Heavy work stopping with its screen |
| Merged (408f16f): `@nonExhaustive` enums, `match` in other modules needing a `_` arm | Every public enum of Phase 5 (`Style` and the rest) |
| Next: a calendar date type in `vex:datetime` | U-511 (date-only pickers) |
| Before 1.0: TLS on Android in `vex:net` | U-527 on Android (https images), U-814 |
| Merged (67ab7ec): tables of `package.toml` owned by a package, `owns = ["assets"]` | U-529 (`[assets]`) |
| Merged (67ab7ec, 408f16f): V-622 tests that expect a fatal error, `@expectFatal`, and `@debugOnly` for the ones of debug-only stops | U-521 (the re-entry guard's debug stop) |
| Before 1.0: release hardening flags (hidden visibility everywhere, sections and dead stripping, stack protector, fortify, RELRO and `now`, 16 KB pages on Android), written explicitly | U-1211, U-1214 |
| Before 1.0: split debug information in release (line tables without `VEX_DEBUG`, `App.framework.dSYM` from `--xcode-embed`, unstripped Android libraries, no machine paths) | U-1212 |
| Before 1.0: V-518 release symbols and `vex symbolize` | U-1011, U-1212 |
| Before 1.0: a process-wide cleartext policy in `vex:http` and `vex:net` | U-814 |
| Before 1.0: the public checksum log running, `vex get`'s check on by default | U-1307 |
| Before 1.0: signed and notarized toolchain releases, verified by the installer and self-update | U-1209, U-1307 |
| Merged (0d9611c, vex-lang #291): text the runtime allocates ends in a NUL, so passing a string to C never copies it | Allocation tests for a row change on the simulator (U-220) |
| Next: ThinLTO for release libraries | U-1211 |
| Next: certificate and public-key pinning in `vex:net` and `vex:http` | U-814 (pinning in the docs), U-1307 |
| Next: TLS 1.3 on Apple systems (Network.framework in `vex:net`) | U-814 |
| Later: `vex build --obfuscate` with a map, stable ids and `vex symbolize` reading it | U-1215 |
| Later: string literal encryption, per string (syntax pending) and per module | U-1215 |
| Later: reproducible builds | U-1217 |
| Later: `vex build --sbom` | U-1217 |
| Later: wiping `Bytes` that held key material | U-813 |
| Later: value structs implementing interfaces, or escape analysis | Zero allocations per `Live` update (U-712, B3) |
| Later: typed errors generic over the error type | `Loadable<T, E>` (U-708) |
| Later: fixed-size inline arrays | Reader lists without a list object (U-701) |
| Planned, design doc first: a benchmark of `isolate.run` on a 10,000-item diff and a 1 MB JSON decode | U-1082 (the off-thread diff threshold) |
| Planned, design doc first: `share(x)`, a deep-frozen, reference-counted value readable from any isolate with no copy | U-1082, JSON decoded off the main thread with no copy back |
| Planned, design doc first: large strings and `Bytes` crossing isolates in O(1) | Image bytes and payloads between isolates |
| In progress: `for`-in over lists, ranges and maps with no allocation, iterators specialised where the type is known | 0 pipeline allocations with idiomatic loops ([performance](docs/design/performance.md)) |
| Planned after those: profile builds with frame pointers, `os.isProfile`, a PC-to-line map (V-518) and stack capture | U-1041, U-1042, U-1074 |
| Accepted, queued after the zero-allocation audit: inline `AnyHashable` (`int`s and strings up to 15 bytes in the interface value) | List key snapshots without a box per row (U-521) |
| In progress: `vex_poll_until(deadline_ns)`, running ready tasks until the deadline without preempting a task's slice | Task continuations kept out of the next frame's time ([performance](docs/design/performance.md)) |

## Open decisions

- How several initialisers are expressed without overloading (`Image` from an asset, a URL or bytes; `Button` with a title or custom content) (U-102).

## Decisions log
| Date | Decision |
|---|---|
| 2026-12-03 | The backlog is planned from the language and architecture docs; the public site is a reference sketch, not a specification |
| 2026-12-03 | Native bindings use the language's `vex bind` (`c`, `ios`, `android`); the site's `vex bindgen` is corrected to match |
| 2026-12-03 | Cross-compilation for iOS and Android (V-300, V-400) stays in vex-lang, as the architecture doc says |
| 2026-12-03 | V-200 to V-207, V-301 to V-305, V-401 to V-404, V-600, V-606, V-700 to V-705 and V-740 move to this backlog; V-300, V-400, V-306, V-405, V-500, V-513, V-604 and V-710 to V-732 stay in vex-lang |
| 2026-12-03 | GitHub CI is disabled during the beta, as in vex-lang; checks run locally |
| 2026-12-03 | The Vex toolchain is pinned by vex-lang commit until a suitable release is tagged |
| 2026-12-03 | Every command is a `vex` command: the framework has no tool of its own. App commands (creating an app, running on a device, building for a store) are `vex` subcommands that `vex` hands to the framework installed with it; U-109 designs the names and the hand-off with vex-lang |
| 2026-12-03 | The repository is laid out as an SDK: `package:ui` moves into `packages/ui/`, with the C runtime and platform layers inside it, and only documents and scripts at the root. Sources move to `lib/` and tests to `test/` once vex-lang supports them (V-623, V-624) |
| 2026-12-03 | App projects hold committed, user-owned `ios/` (Xcode) and `android/` (Gradle) folders, kept thin, with machine-specific values in git-ignored generated files; this reverses U-109's generated host projects (owner's decision) |
| 2026-12-03 | An app's version is `[package] version = "1.0.0+N"`, N the build number; platform levels come from the SDK's `[platforms]` table, with an optional `[app]` table only for overrides; an app project is marked by its `ios/` or `android/` folders; name, id, icon, splash and permissions live in the native projects (owner's decision) |
| 2026-12-04 | The keyed collection store is `Rows`, keeping `Table` free for a table view |
| 2026-12-04 | The Android Gradle plugin is 9.3.3, pinned only in `package:ui`'s Gradle plugin, which apps load: AGP 9.4 and 9.5 need Gradle 9.6, so 9.3.x is the newest stable line Gradle 9.5 supports, and Android Studio Rabbit 2 (2026.2.2, stable) supports AGP up to 9.5. 9.3.3 over 9.3.1 for its fixes, among them a lint crash on JDK 17 ([Android layer](docs/design/android.md), The Gradle plugin) |
| 2026-12-04 | The Phase 5 views design is approved: one ABI 2.0 for the phase, styles through one `.style(...)` environment modifier, `clipShape` replacing `cornerRadius`, synchronous cell binding under the re-entry guard, URL images loaded in Vex, asset options in `package.toml` ([views and styling](docs/design/views.md), Decisions) |
| 2026-12-04 | Shape's fill is a constructor parameter; View.fill keeps its layout meaning |
| 2026-12-04 | The outline of the security plan is approved by the owner; its design is proposed in [security](docs/design/security.md), with the release-blocking tasks marked (blocks 1.0) |
