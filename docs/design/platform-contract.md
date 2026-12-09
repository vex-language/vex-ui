# Platform layer contract

Status: proposed (2026-12-03). U-108.

What every backend (headless, iOS, Android, and any added later) provides, and what it may not do, so that the same patch stream gives the same native tree everywhere. The [render pipeline](render-pipeline.md) (U-105) defines the patch buffer, `ops.inc`, ids, the event sink and frame scheduling; this doc turns them into the full interface between the core and a backend, and decides what U-105 left open. The layout model (U-106, `layout.md`) is the consumer of measurement and environment; the event model (U-107, `events.md`) gives events and the run loop their meaning. Choices still open are marked **Proposal**.

## Roles

| Part | Written in | Owns |
|---|---|---|
| Core (`package:ui`) | Vex | Views, elements, state, the diff, layout, when ids are allocated and freed, every decision |
| Runtime (`runtime/`) | C | The patch buffer and its encoder, the shared decoder, `vxui.h`, forwarding between backend and core |
| Backend | Vex on the shared C decoder (headless), Objective-C (iOS), Kotlin and a C half for JNI (Android) | The native views, the id table, measuring with the platform's own text layout, reporting the environment and events |
| Host | Objective-C (iOS), Kotlin (Android), the view tester (headless) | The process, the main thread and its run loop, starting the core, frame callbacks |

A backend is a translator: patch records in, native views out; native callbacks in, event records out. It holds no app state and decides nothing about layout.

## The C interface

Everything crosses through `runtime/vxui.h`. Numbers for ops, kinds, properties, events and enums come from `runtime/ops.inc`, which also generates the Vex `extern enum`s and the Kotlin constants (U-105).

```c
#define VXUI_ABI ((2u << 16) | 2)   // major << 16 | minor, from ops.inc

typedef struct { double width, height; } vxui_size;

typedef struct {
    double size;              // points or dp, text scale already applied
    uint32_t family;          // interned family name; 0 is the system font
    uint16_t weight;          // 100 to 900
    uint8_t italic;
    uint8_t wraps;            // 1 when width is set
    int32_t line_limit;       // 0 for no limit
    double width;             // the width to wrap at
} vxui_text_request;

typedef struct {
    double width, height;
    double first_baseline, last_baseline;
    int32_t line_count;
} vxui_text_metrics;

typedef struct {
    double width, height, scale;      // window in points or dp; pixels per point
    double safe_top, safe_left, safe_bottom, safe_right;
    double keyboard;                  // overlap from the bottom edge
    double text_scale;                // 1 is the platform's default size
    uint8_t color_scheme;             // light, dark
    uint8_t contrast;                 // standard, high
    uint8_t direction;                // leftToRight, rightToLeft
    uint8_t phase;                    // active, inactive, background
    uint32_t flags;                   // reduce motion, bold text, ...
} vxui_environment;

typedef struct {
    uint32_t id;              // native id with generation; 0 for the window
    uint16_t kind;            // vxui_event_kind
    uint8_t phase;            // began, changed, ended, cancelled; 0 if discrete
    uint8_t flags;
    double x, y;              // location in the view
    double dx, dy;            // translation, scroll offset
    double vx, vy;            // velocity per second
    double value;             // slider value, scale, ...
    int64_t start, end;       // selection or composition, UTF-8 offsets
    int64_t serial;           // text edit serial; interned name for platform events
    double time;              // monotonic seconds
} vxui_event;

// Provided by a backend.
typedef struct {
    uint32_t abi;
    const char *name;         // "headless", "ios", "android"
    void *ctx;
    void (*apply)(void *ctx, const uint8_t *buf, size_t len);
    vxui_text_metrics (*measure_text)(void *ctx, const vxui_text_request *r,
                                      const char *text, size_t len);
    vxui_size (*measure_control)(void *ctx, uint16_t kind, const uint8_t *props,
                                 size_t len, vxui_size proposal);
    void (*request_frame)(void *ctx);
    void (*release)(void *ctx);
    vxui_screen_geometry (*measure_screen)(void *ctx, uint16_t kind, const uint8_t *props,
                                           size_t len, const vxui_screen_geometry *container);
} vxui_backend;

// Called by the host or backend, on the main thread.
void vxui_attach(const vxui_backend *b, const vxui_environment *env, const char *locale);
void vxui_environment_changed(const vxui_environment *env, const char *locale);
void vxui_send_event(const vxui_event *e, const char *text, size_t len);
void vxui_frame(double time);
void vxui_screen_changed(uint32_t id, const vxui_screen_geometry *g);
void vxui_detach(void);
void vxui_shutdown(void);
```

The runtime forwards each call to a Vex closure the core registered once at start-up (U-105, Events), so no closure per view crosses into C. The Vex side declares the same structs as `extern struct`s; callbacks with `extern struct` parameters and results were checked with the compiler at `VEX_COMMIT`.

### Start-up handshake

1. The host starts the core by calling `vex_start()` on the main thread (V-616), which runs the program's `main`, where `app(root)` records the root and returns: on iOS from the host's Objective-C `main`, before it calls `UIApplicationMain`; on Android from a JNI call when the `Activity` starts. The view tester does the same in-process.
2. When the host has a window, its backend calls `vxui_attach` with its `vxui_backend`, the first environment and the locale. Nothing reaches the screen before this.
3. The core checks `b->abi` against `VXUI_ABI`: the same major and a backend minor at least the core's, or the program stops with both versions in the message, in every build. The Android C half also checks that the Kotlin half's generated version, passed when it starts, equals its own, since a stale `.aar` is the likeliest mismatch.
4. The core mounts the root and runs the first frame inside `vxui_attach`, so the first screen is complete before the launch screen goes.

**Proposal:** the backend is chosen at run time by whichever host calls `vxui_attach`, not by what is linked. A test binary can hold the headless backend and an app the platform one with no build switch.

### Applying a patch buffer

`apply` receives the frame's whole buffer once, from `vxui_commit` at the end of the flush (U-105, Frame scheduling). A backend:

- applies every record in order, before returning; the screen shows all of a frame or none of it (on iOS the buffer is applied inside the run loop turn, before Core Animation commits; on Android before the traversal of the same vsync);
- applies them without animation, unless a record asks for one (iOS wraps `apply` in `UIView.performWithoutAnimation`; Android has no implicit animations to stop);
- suppresses native callbacks that applying causes, such as a `TextWatcher` firing for `setText` or a scroll delegate firing for a new content size, with a flag set during `apply`;
- treats id 0 as its root view, the window's content, whose frame it sets itself and the core never sends;
- places children of a `scroll` relative to its content origin, and takes the content size from the `contentSize` property, which layout sends with the children's frames;
- in debug builds checks every record: the id is live with that generation (or free, for `create`), the parent of an `insert` or `move` is a kind that takes children, and the property is listed in `ops.inc` for that kind with that value kind. A failure stops the program, naming the record and its frame; in release builds it stops too, since the native tree no longer matches the elements (U-111, `errors.md`). A record of an op, kind or property the backend doesn't know is skipped by its `size` in release builds and stops debug builds (U-105).

**Proposal:** `PlatformView` property and event names are interned through one more op, `intern`, whose `arg` is the new number and whose payload is the name. It is sent once per name, before the first record that uses it, and the backend keeps the table until `release`. U-105 said names are interned "on first use" without saying how the backend learns them.

### The native id table

- Ids are 24 bits of index and 8 of generation (U-105). The C runtime allocates them (`runtime/ids.c`), since the generation checks live on the C side, and the Vex core decides when, through externs: it allocates on mount, frees on unmount and commits the table after each `vxui_commit`, so a freed index is reused only after the frame that destroyed its view is committed. Backends never allocate ids. The backend stores views by index and keeps the full id beside each one, for the debug checks and to fill `vxui_event.id`.
- The table is dense: an array sized to the highest index seen, grown by doubling. The core reuses the lowest free indexes first, so it stays as large as the screen's peak view count.
- `destroy` removes the view from its parent and clears its table entry and every descendant's; the backend frees nothing else, and holds no other reference that would keep a view alive.
- Native views never leave the backend. Vex knows only ids, and C code outside the backend (a `PlatformView` factory) receives only the views it created.

### Property defaults

Every property in `ops.inc` has a default, and a freshly created view of every kind must show that default on every backend. A property left at its default is never sent, so "not sent" must mean the same thing on UIKit and Android: a `label` starts with no line limit, natural alignment, the `label` semantic colour and the body font, whatever `UILabel` or `TextView` would do on its own. The backend sets these in `create`.

```c
// VXUI_PROP(name, number, value kind, native kinds, affects layout, default, since)
VXUI_PROP(text,      1, string, LABEL | BUTTON | TEXT_FIELD, 1, "",      0x10000)
VXUI_PROP(color,     4, color,  LABEL | BUTTON,              0, "label", 0x10000)
VXUI_PROP(lineLimit, 7, int,    LABEL,                       1, "0",     0x10000)
// VXUI_EVENT(name, number, native kinds, since)
VXUI_EVENT(tap,      1, BUTTON | CONTAINER,                     0x10000)
```

A property that one platform has and another lacks is still listed, with the kinds and platforms that honour it; the others accept it and ignore it, and the contract tests check that they do.

### Measuring

Layout runs in Vex before the buffer is committed (U-105, Flush order), and asks the backend only for what Vex can't compute.

- **Text.** `measure_text` takes a request and the UTF-8 text, and returns what the platform's label of that kind draws: the widest line's width, the height, both baselines from the top and the line count. A negative `width` is never sent; `wraps` is 0 for one line per paragraph. The font size is final: the core has applied the text scale (U-501), so the backend measures and draws without scaling again (on iOS fonts are made with a size and `adjustsFontForContentSizeCategory` is off; on Android sizes are set in pixels, size times density, so the system font scale isn't applied twice). Measuring and drawing use the same settings, which U-303 and U-403 check against the drawn views.
- **Native controls.** **Proposal:** controls are measured by description, not on the live view. `measure_control` takes the kind, the encoded `set` records of that kind's size-affecting properties (those marked "affects layout" in `ops.inc`), and a proposal in which a negative length means no proposal on that axis (layout's `nil`). The backend applies them to a sizing instance it keeps per kind, off screen, and measures it. A `PlatformView` is measured the same way through its factory.
- Answers are in points or dp, finite and not negative. The core caches them (layout, section 3), so a backend never caches measurements itself.

Measuring the live view instead would need two commits per frame, structure and then frames, and a second crossing on Android. Measuring by description keeps one commit, measures a control that was created in the same frame, and gives the same answer for every instance with the same properties, which the cache wants anyway. The layout doc's `Measurer.control(kind:props:proposal:)` is this call.

### Environment

The backend reports a `vxui_environment` and the locale (a BCP 47 tag) in `vxui_attach`, and again through `vxui_environment_changed` whenever any field changes: rotation or resizing, safe area, keyboard overlap, colour scheme, contrast, text scale, locale, layout direction, app phase, Reduce Motion and the other accessibility flags. It always sends the whole struct; the core compares fields and marks only the readers of the ones that changed (U-208).

- Safe-area edges are physical (`left`, `right`); the core turns them into leading and trailing with `direction`, so a backend never mirrors anything.
- `vxui_environment_changed` requests a frame; it never runs one. When the window size changes inside the platform's own layout pass (iOS `viewWillTransitionToSize`, Android `onSizeChanged`), the backend calls `vxui_frame` right after it, so the new frames land in the same pass and a rotation never shows one frame of the old layout.
- Semantic colours resolve in the platform (U-105, Encoding), so a light to dark switch updates colours with no frame; the change is still reported, for views that read the scheme.

### Events

The backend turns each native callback it was asked for (`event` records switch them on and off) into a `vxui_event` and calls `vxui_send_event`, with the text when the event carries one. The record is the event sink's parameter (U-105), with room for locations, phases, velocities and selections; the meaning of each field per kind is the event model's (U-107).

- Only events for views whose kind lists that event in `ops.inc`, and only while switched on. Window and app events (back, lifecycle, keyboard) use id 0.
- Never during `apply`, `measure_text` or `measure_control`; an event that arrives while the core runs a frame is queued by the core and delivered after the commit, in order.
- All text is UTF-8 and every text offset is a UTF-8 byte offset; the backend converts from UTF-16 on both platforms.
- `PlatformView` events use the `platform` kind, with the interned event name in `serial` and the payload in `value` or the text.

### Frames

- `request_frame` asks for one call to `vxui_frame` before the next display refresh. The runtime keeps a flag, so a backend sees at most one request per frame.
- On iOS it sets the backend's flag and wakes the main run loop (`CFRunLoopWakeUp`); a run loop observer at `beforeWaiting`, ordered before Core Animation's commit, calls `vxui_frame` when the flag is set. On Android the Kotlin half posts one `Choreographer` frame callback, which calls `vxui_frame`. Headless records the request; `pump()` runs the frame.
- The backend never runs a frame on its own initiative for content, only for requests, attach and size changes.

### Platform view factories

`PlatformView` names a factory that each backend registers before `vxui_attach`, from the package's native start-up code (U-1102). Each backend registers in its own language (`VXUIRegisterPlatformView` in `VXUIPlatformView.h`, `PlatformViews.register` on Android):

| Operation | iOS (`VXUIPlatformViewFactory`) | Android (`PlatformViewFactory`) |
|---|---|---|
| create | `- (UIView *)createWithHost:(VXUIPlatformHost *)host creation:(NSDictionary *)creation` | `fun create(host: PlatformHost, creation: Map<String, Any?>): View` |
| set | `- (void)view:(UIView *)v setProperty:(NSString *)name value:(id)value` | `fun set(view: View, name: String, value: Any?)` |
| setItem | `- (void)view:setItem:value:inCollection:` (optional) | `fun setItem(view, collection, key, value)` |
| removeItem | `- (void)view:removeItem:fromCollection:` (optional) | `fun removeItem(view, collection, key)` |
| destroy | `- (void)destroyView:(UIView *)v` (optional) | `fun destroy(view: View)` |

- **Records (ABI 2.2).** The `create` record of the `platform` kind carries the factory's name; its creation properties follow it as `set` records with the `VXUI_SET_NAMED` and `VXUI_SET_CREATION` flags, and the backend has the factory make the view at the first record that isn't one of them, or at the end of the buffer. The backend's own view is a container the factory's view fills, so frames, paint properties and test ids work as on any view. Other properties are `set` records with `VXUI_SET_NAMED`, whose `arg` is an interned name; a removed property is a `set` with value `none`. `setItem` carries its key (a string payload padded to 8) and then a value payload; `removeItem` carries its key. An `event` record with `VXUI_EVENT_NAMED` switches a named event on or off, and the host sends only those that are on.
- **Values.** Scalars use the ordinary value kinds. `list` and `record` carry one tagged platform value: a byte tag, a `vxui_value`, then int64, float64, one byte for a boolean, a counted UTF-8 string or bytes, a colour's four float32 and semantic, or a count and that many values (a record's each after its key). The same encoding carries a platform event's value in place of its text, read by the core through `vxui_event_payload_data`. Factories receive platform objects: `NSNull`, `NSNumber`, `NSString`, `UIColor`, `NSData`, `NSArray` and `NSDictionary` on iOS; `null`, `Boolean`, `Long`, `Double`, `String`, an ARGB `Int`, `ByteArray`, `List` and `Map` on Android.
- **Names.** Property, collection and event names are interned once per backend attachment with the `intern` op, so a frame sends numbers. Item keys travel as strings in their records and are kept in no table, so a map whose marker ids change grows nothing.
- **The host object** gives a factory `emit(name, value)` and `isListening(name)`, the window's dark mode, layout direction and text scale, and on Android the activity, its context and its lifecycle (`onStart`, `onResume`, `onPause`, `onStop`, `onLowMemory`, `onSaveInstanceState`) through `addLifecycleObserver`, which replays start and resume as far as the activity has come. An `emit` during `apply` is sent after it.
- **Measuring.** A platform view takes the size it is offered. Measuring through the factory is not built yet; no package needs it.
- **Headless** needs no factory: it prints the factory name, the properties (creation ones as `create.<name>`), the named events and one `item <collection>/<key> <value>` line per item, and tests send events with `ViewTester.emit`. The test hosts register `test.echo`, whose container reads its values back in the same form.
- An unknown factory name at `create` stops debug builds; in release builds the container stays empty.

### Detach, attach and teardown

- **Detach.** When the window goes while the process stays (an iOS scene disconnects, an Android `Activity` is destroyed), the backend calls `vxui_detach` and then the core calls `release`: the backend drops its table and every native view. The core keeps elements, state and tasks, and stops requesting frames. A detach with no backend attached does nothing.
- **Attach again.** The next `vxui_attach` replays the tree: the core emits `create`, properties, events, `insert` and `frame` for every native view, with the same ids, into an empty table. The result is the same native tree, which the contract tests check by comparing dumps before and after. A root newly given to `app`, or states saved by a reload's previous build, mount a new tree instead.
- **One window, newest first.** The core has one window. A new window can arrive before the old one goes (Android creates the new activity before destroying the old one), so the host's newest window takes over: the host detaches the old window and attaches the new one, and the old window's later teardown detaches only if it still holds the window, compared by identity. As a safety net, `vxui_attach` while a backend is attached detaches that backend first, as `vxui_detach` does, instead of stopping the program. A backend that keeps state shared between attachments (headless, Android) detaches itself before it changes that state.
- **Configuration changes.** The Android host declares `configChanges` for orientation, screen size, layout, keyboard, UI mode, density, font scale, locale and layout direction, so the `Activity` is not recreated; each change arrives as an environment change.
- **Shutdown.** `vxui_shutdown` unmounts everything (disappear effects run, tasks are cancelled, U-207) and then calls `release`. The view tester calls it at the end of every test; on device the process usually ends without it, which is allowed.

## Threading

- **One thread.** Every function in this contract, in both directions, runs on the platform's main thread, which is the main isolate's thread. Native views are touched only there.
- **Callbacks into Vex** are plain `fn` callbacks, which the language stops the program for if called from another thread. A native callback that arrives elsewhere (a factory's SDK, a sensor) hops to the main thread first, with `dispatch_async(dispatch_get_main_queue(), ...)` or `Handler(Looper.getMainLooper()).post`.
- **No re-entry.** A backend doesn't call into the core from `apply`, `measure_text`, `measure_control` or `request_frame`. The core calls `apply` only from the commit at the end of a frame or of an attach. The list bind calls of ABI 2.0 are the one exception, under the re-entry guard below.
- **No blocking.** Backend calls return promptly and never wait for another thread. Work that takes long runs on an isolate on the Vex side (U-104, `state-core.md`, Async work and isolates), never on a thread the backend starts to run Vex code.
- **The run loop** belongs to the host. It calls `vex_poll` and honours its result, as the event model specifies (U-107).

### Re-entry guard (ABI 2.0)

From ABI 2.0 the backend calls the core synchronously from its list cell callbacks: `vxui_list_cell_type`, `vxui_list_bind` and `vxui_list_unbind` ([scrolling and lists](scrolling-and-lists.md), U-521). Platforms run those callbacks inside `reloadData`, `performBatchUpdates:`, `notifyItem…` and `layoutIfNeeded`, so three rules keep them out of the core's own calls:

1. **Structural list changes after `apply` returns.** A backend queues each `listUpdate` record while it applies a buffer and applies the queue at the end of the batch, after the core call that produced the buffer (`vxui_frame`, `vxui_attach`, `vxui_list_bind`) has returned, never in the middle of `apply`.
2. **The guard.** The core sets a flag while it is inside `apply`, `measure_text`, `measure_control` or `request_frame`. A `vxui_list_bind` while it is set stops the program in debug builds with a message naming the list, the item and the interrupted call; in release builds the bind is deferred until that call returns, its row's last height or the list's estimate is returned meanwhile, and the event is logged to the app's error handler.
3. **Binds are synchronous layout only.** A bind runs `body` and layout for its row; it never awaits, runs a task or flushes a frame.

The contract tests replay a stream with a `listUpdate` and check, on each backend, that no cell callback reaches the core before `apply` has returned; a headless test calls `vxui_list_bind` from inside `apply` to check the guard.

## What a backend must not do

- **Hold state.** No copies of app values beyond what the native views themselves show, no caching of measurements, no reading of Vex values.
- **Decide layout.** No Auto Layout constraints, autoresizing, `sizeToFit`, or Android layout passes that move children; no mirroring of frames for right-to-left. Native containers place children exactly at the frames received (on Android a container `ViewGroup` whose `onMeasure` and `onLayout` use the stored frames; a child's `requestLayout` goes through, and the traversal applies the same frames again). The backend sets each view's own direction, for text alignment and the insides of native controls only.
- **Change the stream.** No dropping, merging, reordering or deduplicating of records; the core sends only changes.
- **Act on its own.** No animations nobody asked for, no frames for content, no timers or clocks for UI decisions, no events for changes it applied.
- **Change properties outside `apply`**, except native state the user changes (typed text, scroll position, a switch flipped), which it reports as events.
- **Keep references** to closures, JNI global references per view, or views after `destroy`.

## Backends

### Headless

**Proposal:** the native tree, the printing, the fixed metrics (layout, section 3) and the queries the view tester needs are written in Vex, on top of the shared C decoder. Its `vxui_backend` is a C shim that forwards to Vex closures, so it goes through the same `vxui_attach`, `apply` and measuring calls as the others, and the decoder that iOS uses runs in every `vex test`. Keeping the tree in Vex lets the tester find, read and print nodes directly instead of through a second query API.

Its printout gives each native view's kind, the view type that produced it, its properties and its frame (`label (Text) "Buy milk" 16,63 64x20`), the view type coming from the element tree. Contract tests replay patch streams with no views, so their dumps leave the view type out (`label "Buy milk" 16,63 64x20`).

### iOS

- Objective-C with ARC, in `platform/ios/`, compiled through the package's `[c]` sources and linked with UIKit. The decoder is the shared C one, called from `apply`.
- The id table is a growable array of strong `UIView` references. Containers are a `UIView` subclass whose `layoutSubviews` does nothing.
- Text is measured with the same attributed string and line-break settings `UILabel` draws with; controls with `sizeThatFits:` on the sizing instance.
- Environment from the root view controller: `safeAreaInsets`, keyboard notifications, `traitCollection` (colour scheme, contrast, `preferredContentSizeCategory` for the text scale), `effectiveUserInterfaceLayoutDirection`, `NSLocale.preferredLanguages`, scene activation states.
- Events through target-action and delegates, wrapped by small adaptor objects that hold the id.

### Android

- Kotlin in `platform/android/` for views, decoding and events; a C half for JNI. **One JNI crossing per frame:** the `Choreographer` callback calls `nativeFrame(time)`, the frame runs, and the call returns the length of the patch buffer, which Kotlin then decodes from a direct `ByteBuffer` over the C buffer (little-endian), so applying costs no call back into Kotlin. When the buffer grows, C hands Kotlin a new `ByteBuffer` once, before the return.
- Other crossings: one per event (`nativeEvent`), one per frame request, one per uncached text or control measurement. Text crosses as UTF-8 bytes in a scratch area of the same `ByteBuffer` and is decoded with `Charsets.UTF_8`, since JNI's `NewStringUTF` takes modified UTF-8 and mangles emoji.
- The id table is an array of `View?` indexed by the id's index, faster than a `SparseArray` for dense ids.
- `JNIEnv` is cached for the main thread and method ids once at start-up; the only global references are the host object and the buffer.
- Frames arrive in dp; the backend multiplies by the density and rounds, which is exact because layout put the edges on the pixel grid.
- Environment from `WindowInsets` (system bars, cutouts, IME), `Configuration` (`uiMode`, `fontScale`, locales, layout direction) and the `Activity` lifecycle; the back button through `OnBackInvokedDispatcher` (API 33 and later) or `onBackPressed`.

## Conformance

The contract test suite (U-110) is the definition of "conforms":

- **Patch streams.** Each test is a recorded stream in the `VEXUI_TRACE` text form and the expected dump. The runner encodes the stream, attaches the backend with a fixed environment, applies it, and asks the backend to dump its tree in the headless form, reading the real native views back (`UILabel.text`, `TextView.getText()`, frames, hidden, enabled, accessibility). Every backend must produce the same dump.

  ```
  create 1 label
  set 1 text "Count: 0"
  insert 1 0 0
  frame 1 16 63 64 20
  commit
  set 1 text "Count: 1"
  commit
  ```

- **Coverage.** Structure (create, insert and move with anchors, destroy of subtrees); every property of every kind, at its default and at another value; frames, including inside scroll views; event switches; suppression of events during `apply` (a `set text` that must produce no text event); late events for a destroyed id; unknown records; the version check; `intern` and a test `PlatformView` factory; detach and attach giving the same dump.
- **Measurement** can't be identical across platforms. The suite checks invariants (finite, baselines within the height, a wrapped width no wider than offered, the ideal width at or above it) and U-303 and U-403 compare each platform's answers with its drawn views.
- **Gate.** The headless run is part of `tools/check.sh`; the simulator and emulator runs are added with Phases 3 and 4 and gate every change to `platform/`, `runtime/` or `ops.inc`. The generator refuses an `ops.inc` entry that no contract test names.

## Versioning and adding an operation

The ABI version is `major << 16 | minor` (U-105). Adding an op, kind, property, event kind, enum case or value kind is a minor bump; changing a record's layout, a struct in `vxui.h`, a default or a meaning is a major one. Numbers in `ops.inc` are never reused, and removals wait for a major version.

To add an operation or property:

1. Add the entry to `ops.inc` with its value kind, kinds, layout flag, default and the version it arrives in, and bump the minor version.
2. Regenerate the C header, Vex enums and Kotlin constants.
3. Implement it in every backend in the same pull request. The SDK ships the core and all backends together, so no backend lags; skipping unknown records only protects against a mismatched build.
4. Add the diff arm in Vex and the contract tests, with a dump on each backend.

## Language features used

- `extern struct`s passed and returned by value, with sized numbers (`uint16`, `float64`) and `Pointer<uint8>?` fields; `extern fn` returning them.
- Plain `fn` callbacks kept by C, taking `extern struct`s and `Pointer<uint8>` with a length and returning an `extern struct`, for the event sink and the headless shim.
- `extern enum` with `uint16` raw values generated from `ops.inc`; `copyString()` on decoded strings.
- `vex_poll` for the host run loop; `[c]` sources with Objective-C (`.m`) and frameworks.

## Language features missing

- **Hosts that own the main thread (new).** On Android the `Activity` owns the main thread and the program must start inside a JNI call and return. `vex build` always emits a C `main` that runs the program's `main` and then the event loop until nothing is pending, and the runtime records the stack's base at that `main`'s frame for the collector, so callbacks that later arrive from frames above it would hide their Vex values. There is no error to quote; the mode doesn't exist:

  ```swift
  import "vex:time"

  fn main() {
      let _ = time.sleep(5000)    // the C main returns only after 5 s: no entry gives control back
  }
  ```

  V-616: an entry `void vex_start(void)` in library builds that initialises the runtime with the calling thread's real stack base, runs `main`, and returns, leaving the loop to `vex_poll`. Both platforms need it, since the app is a library on both: iOS calls it from the host's Objective-C `main` before `UIApplicationMain`, Android from a JNI call when the `Activity` starts.
- **iOS and Android targets (V-300, V-400).** The backends' native sources are per platform, and the core picks per platform at compile time. Today `[c.ios]` gives "unknown target 'ios' ... use [c.macos], [c.linux], [c.windows]", and `os.target == .ios` gives "Target has no case 'ios'"; both arrive with the cross-compilation tasks.
