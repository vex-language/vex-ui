# Navigation

Status: approved (2026-12-04), with its public API and the review answers recorded under Decisions from review. U-601, covering U-602 to U-610.

How a Vex UI app moves between screens: stacks of screens, tabs, sheets, alerts, toasts and toolbars drawn with the platform's own containers; back buttons and gestures; links from outside the app; and the app's place restored after the system ends its process. Views and elements are the [view model](view-model.md)'s; shared state is the [state package](state.md)'s, which already fixes that navigation is route values held in a store; links follow [security](security.md) (U-610); new native kinds and calls join [ABI 2.0](views.md#abi-20). Each part gives the public API, the UIKit and Android mapping, the headless printout, the tests and the language gaps. Every new public name is listed under New public API.

## Goals

- **Native containers.** A stack is a `UINavigationController` on iOS and the platform's back stack behaviour on Android, with their bars, transitions, back button and back gestures, so an app moves the way people expect on each platform with no code for it.
- **Navigation is data.** Where the user is (the routes of each stack, the selected tab, the sheet shown) is a set of plain values in a store. A test reads and writes them, a deep link and a restored app set them, hot reload keeps them, DevTools shows them. There is no navigator object to find and no global to call.
- **The platform's changes come back.** A swipe back, a sheet pulled down, a tab tapped twice: every change the platform makes on its own is written back into the same values in the same event, so the store and the screen never disagree.
- **Fast.** Pushing a screen mounts that screen and nothing else; no screen below it runs `body`.
- **Safe links.** A link opens only screens the app declared, with typed and bounded parameters, and can't run an action.

## Decisions

1. **Routes are the app's own values.** An app declares its destinations as an enum (`enum TasksRoute: Hashable { detail(id: int), edit(id: int?) }`); a route carries ids, never objects, and the screen reads what it shows from stores.
2. **A stack is a list of routes behind a binding.** `NavigationStack(path:)` takes a `Binding<[R]>`: a `Cell` in a store for most apps, a `State` for a one-screen demo. The binding is the back stack's only owner; push, pop and replace are writes to it.
3. **Every presentation is driven by a value.** Tabs by a selection binding, sheets, covers, alerts, confirmation dialogs and toasts by a `Binding<T?>`: non-nil shows, nil hides, and the platform's own dismissals write nil.
4. **Android uses a stack of its own, not fragments,** inside the one activity (Navigation stack, Android below).
5. **Links produce a value, not a screen.** A link is matched to an app-defined destination value, which one app function applies to the stores; the routes API has no other effect.
6. **Restoration saves chosen cells,** each a `restorable(key, initial)` cell of a `Codable` value, in the platform's own saved state.
7. **The stack reads its path itself,** as a text field reads its binding, so a path change updates the stack alone, with no `body` run above or below it.

## The model

```swift
import "package:ui"
import "package:ui/state"

/// The screens of the Tasks tab above its list.
pub enum TasksRoute: Hashable, Codable {
    detail(id: int)
    edit(id: int?)
}

pub enum SettingsRoute: Hashable, Codable { account, about }
pub enum AppTab: Hashable, Codable { tasks, settings }
pub enum Sheet: Hashable, Codable { newTask }
pub enum Confirm: Hashable { delete(id: int), discard }
pub enum Notice: Hashable { archived(id: int), unsupportedLink }

/// Where the user is in the app.
pub struct Router: Store {
    pub let tab = restorable("router.tab", AppTab.tasks)
    pub let tasks = restorable("router.tasks", [TasksRoute]())
    pub let settings = restorable("router.settings", [SettingsRoute]())
    pub let sheet = restorable<Sheet?>("router.sheet", nil)
    pub let confirm = Cell<Confirm?>(nil)
    pub let notice = Cell<Notice?>(nil)

    pub fn push(route: TasksRoute) { tasks.value = [...tasks.value, route] }

    pub fn pop() {
        if tasks.value.len > 0 { tasks.value = tasks.value[0..tasks.value.len - 1] }
    }

    /// Shows [place], from a link or a notification.
    pub fn show(place: Place) {
        sheet.value = nil
        tab.value = place.tab
        tasks.value = place.tasks
    }
}

pub struct App: View {
    stores: AppStores

    fn body() -> View {
        let r = stores.router
        return TabView(selection: r.tab) {
            Tab("Tasks", icon: .checklist, value: .tasks, badge: .count(stores.tasks.openCount.value)) {
                NavigationStack(path: r.tasks, root: TaskListScreen(tasks: stores.tasks, router: r)) { route in
                    match route {
                        detail(id) => TaskDetailScreen(id: id, tasks: stores.tasks, router: r)
                        edit(id) => EditTaskScreen(id: id, tasks: stores.tasks, router: r)
                    }
                }
            }
            Tab("Settings", icon: .settings, value: .settings) {
                NavigationStack(path: r.settings, root: SettingsScreen(settings: stores.settings)) { route in
                    settingsScreen(route)
                }
            }
        }
        .sheet(item: r.sheet) { sheet in
            match sheet {
                newTask => EditTaskScreen(id: nil, tasks: stores.tasks, router: r)
            }
        }
        .toast(item: r.notice) { notice in noticeToast(notice) }
    }

    fn settingsScreen(route: SettingsRoute) -> View => match route {
        account => AccountScreen(settings: stores.settings)
        about => AboutScreen()
    }

    fn noticeToast(notice: Notice) -> Toast => match notice {
        archived(id) => Toast("Task archived", action: Button("Undo") { await stores.tasks.unarchive(id) })
        unsupportedLink => Toast("That link can't be opened here")
    }
}
```

- **One `match` per stack.** The destination closure switches over the route enum, so a new case without a screen doesn't compile.
- **The router is an app store,** written in the app as above, not a framework type: its shape is the app's (how many tabs, which sheets), and its methods are ten lines. The template and docs show this one. Apps that have no state package yet use `State<[TasksRoute]>` in their root view; nothing else changes.
- **Screens get ids and stores,** never objects (the [app structure](state.md#where-stores-come-from) of the state package), so a link, a restored path and a hot reload all rebuild the same screens.
- **Badges and parents.** The badge above is read in `App`'s `body`, so a change to the open count runs it again, and with it each stack's `destination` for its live entries; screens marked `Pure` make that one field compare per screen. A badge that changes often can come from a smaller view of its own holding the `TabView`'s badges, as any frequent read can.
- Feature modules share routes, not screens: a route enum lives with the stores, and only the app's `match` knows the screen types.

## 1. Navigation stack (U-602)

### API

```swift
/// A stack of screens: [root] at the bottom and one screen for each route
/// in [path] above it, the last one shown.
pub struct NavigationStack<R: Hashable>: Primitive {
    /// The routes of the screens above [root], bottom first.
    pub path: Binding<[R]>
    /// The screen shown when [path] is empty.
    pub root: View
    /// Returns the screen for [route].
    pub destination: fn(R) -> View
}

pub extension View {
    /// Returns this view setting [title] as the title of the screen it is in.
    fn navigationTitle(title: string) -> View
    /// Returns this view setting how the title of the screen it is in is shown.
    fn titleDisplay(mode: TitleDisplay) -> View
    /// Returns this view hiding the bar of the screen it is in when [hidden].
    fn navigationBarHidden(hidden: bool = true) -> View
}

/// How a screen's title is shown in its bar.
pub enum TitleDisplay {
    /// Large at the root of a stack, inline above it, as the platform does.
    automatic
    /// Large, shrinking into the bar as the content scrolls.
    large
    /// In the bar.
    inline
}
```

```swift
struct TaskDetailScreen: View, Pure {
    id: int
    tasks: TaskStore
    router: Router

    fn body() -> View => match tasks.details[id].value {
        loading => ProgressView()
        failed(error) => RetryView(message: error.message) { await tasks.details[id].refresh() }
        loaded(d) => ScrollView {
            Column(spacing: 8) {
                Text(d.title).font(.title)
                Text(d.notes)
            }
        }
        .navigationTitle(d.title)
        .titleDisplay(.inline)
    }
}

router.push(.detail(id: 7))                          // push
router.pop()                                         // pop
router.tasks.value = []                              // pop to the root
router.tasks.value = [.detail(id: 7), .edit(id: 7)]  // replace the whole stack
```

- **Screens.** The root and each destination is a *screen*: a layout root whose size and safe area come from the platform, inside a `screen` native view. Modifiers inside a screen that set its title, title display, bar and toolbar items attach to the nearest enclosing screen, wherever they are in its tree; the outermost one wins, and two that conflict are a debug warning naming both lines. One outside any screen is a debug warning and does nothing.
- **Why `navigationTitle`.** `Button`, `Menu` and `Tab` have `title` fields, so a `.title(...)` modifier would read as the view's own title; this one names where the title goes.
- **Identity.** Each entry is keyed by its depth and its route, so a screen keeps its element, and with it its `State`, `Owned` stores and tasks, for as long as the routes from the bottom up to it are unchanged. Replacing the route at one depth replaces that screen; the same route pushed twice at two depths gives two screens. The root is keyed as an ordinary child.
- **State kept per screen.** Covered screens stay mounted: their state, stores and tasks live on. A popped screen is unmounted: its tasks are cancelled, its `Owned` stores released and their task scopes cancelled (V-868), and pushing the same route again starts afresh.
- **Covered screens wait.** A covered screen doesn't run `body` while covered. When something it reads changes, its scopes are marked dirty and held; its tasks and stores keep running, so its data stays fresh and only `body` and diff work for a screen nobody sees is skipped. The held scopes are flushed just before the screen shows again: in the frame of a pop, of a switch to its tab, and at the start of a swipe-back or predictive back gesture, before the first frame of the reveal (Back, section 6). The same holds for screens in unselected tabs and under a sheet or cover.
- **Shown and hidden.** Inside a stack, `.onAppear` runs each time the screen becomes the top one and `.onDisappear` each time it is covered or unmounted, driven by the stack; tabs and sheets do the same for their content. A screen refreshes on return by doing it in `.onAppear`. `.task` stays tied to the mount.
- **The stack is its own reader.** The stack's element reads `path`; a write marks only it. In the flush it compares the new path with its entries: it calls `destination` for each new entry and mounts its screen, unmounts the entries that went, and leaves the others untouched, with no `body` run in them. When the stack's parent runs `body`, every live entry gets a new view from the new `destination` closure, as any child would; screens are `Pure`, as the docs teach, so that costs one field compare per screen.
- **Layout.** A `NavigationStack` fills what it is offered and reaches under the safe area on every edge it touches, as the bars draw behind the status bar; its screens get their own size and safe area from the platform. `Environment.current().safeArea` inside a screen gives that screen's insets, and its root lays out inside them as the window's root does ([layout](layout.md), section 5). A stack inside a screen of another stack is a debug error naming both; a stack inside a sheet or a tab is the normal case.
- **Animation.** A change that the user can see animates: one route added is a push, routes removed a pop to the new top, any other change goes to the new top as a push when it wasn't in the stack before and as a pop when it was. Nothing animates in the first frame, in a frame that replays the tree after attach, while the app isn't active, or for a restored or launch-link path. Phase 9 adds the controls (Transitions below).

### Screen geometry

The platform owns each screen's frame and insets: the bar's height depends on the title display, the status bar, the device and the platform version. The core needs them before it lays a new screen out, so it asks the backend by description, as it measures controls:

```c
typedef struct {
    double width, height;
    double safe_top, safe_left, safe_bottom, safe_right;   // physical edges
} vxui_screen_geometry;

// In vxui_backend: the geometry the platform will give a screen-like view of
// [kind] with these size-affecting properties inside [container].
vxui_screen_geometry (*measure_screen)(void *ctx, uint16_t kind, const uint8_t *props,
                                       size_t len, const vxui_screen_geometry *container);

// From the backend: the geometry of the screen-like view [id] changed.
void vxui_screen_changed(uint32_t id, const vxui_screen_geometry *g);
```

- `screen`, `tab` and `sheet` are screen-like kinds: like the root, id 0, their frames are set by the backend and never by a `frame` record; everything inside them is placed by Vex at the frames it sends.
- The core lays a new screen out with `measure_screen`'s answer, which the backend computes from a sizing bar it keeps off screen. When the real geometry differs (rotation, a bar that changed, a sheet that settled at another height), the backend calls `vxui_screen_changed` and, when that happens inside the platform's own layout pass, `vxui_frame` right after it, as for a window resize, so no frame of the old layout shows ([platform contract](platform-contract.md), Environment).
- **Large titles.** As content scrolls, a large title shrinks into the bar and the screen's top inset changes continuously. That change is not reported: the screen's top-level scroll view reaches under the bar ([layout](layout.md), section 5), and on iOS the backend lets UIKit inset that one scroll view itself (`contentInsetAdjustmentBehavior` automatic, registered with `setContentScrollView:forEdge:`), so the title collapses with the scroll at no frame cost. Slice 1 starts with a simulator spike that confirms this before the rule is written into the layout doc.

### iOS

| Vex | UIKit |
|---|---|
| `navStack` | a `UINavigationController` child of the presenting controller; its view is placed at the stack's frame |
| `screen` | a `VXUIScreenController`, a `UIViewController` whose view is a `VXUIContainerView`; `viewWillLayoutSubviews` and `viewSafeAreaInsetsDidChange` report its geometry |
| entries | `setViewControllers:animated:` once per buffer, after `apply` returns, from the stack's child list |
| `title`, `titleDisplay` | `navigationItem.title`, `navigationItem.largeTitleDisplayMode`, with `prefersLargeTitles` on the bar |
| `barHidden` | `setNavigationBarHidden:animated:` when the screen becomes the top |
| back button, edge swipe | UIKit's own; a completed pop sends `pop` |

- Screens are children of the `navStack` node in the native tree, bottom first. A backend doesn't apply a `navStack`'s child changes one by one: it queues them while applying the buffer and, after `apply` returns, makes the controller's stack equal to the child list in one `setViewControllers:animated:`, as list updates are queued ([platform contract](platform-contract.md), Re-entry guard, rule 1). Animated unless the buffer holds a `skipAnimation` command for the stack.
- **Pops UIKit makes.** When the back button, the edge swipe or a tab re-tap pops, the delegate's `navigationController:didShowViewController:animated:` finds UIKit's stack shorter than the child list the backend last applied and sends `pop` with `value` the number of entries left above the root. A swipe the user abandons sends nothing, and the backend's own changes send nothing.
- `VXUIScreenController` holds no state: its title, items and bar visibility are properties the backend set.

### Android

**A stack of views inside the one activity, not fragments.** `VexStack`, a `ViewGroup`, holds a `VexScreen` view per entry and shows the top one; each `VexScreen` holds an `android.widget.Toolbar` (the top app bar) above a `VexContainer` for its content.

| Option | Verdict |
|---|---|
| Fragments on the activity's `FragmentManager` | Rejected. Transactions are asynchronous unless committed with `commitNow`, which can't take part in the back stack, so a frame's changes wouldn't land in its vsync. After process death the `FragmentManager` restores its own back stack by recreating fragments through reflection before Vex runs, a second owner of the stack beside the store, and every fragment class needs a no-argument constructor kept from the shrinker. Each screen pays the fragment lifecycle and its saved-state machinery, which this design ignores anyway. |
| One activity per screen | Rejected. One core per window (the [Android layer](android.md)'s rule), activity transitions between processes' worth of state, and a back stack the system owns. |
| **A view stack in the activity** | **Chosen.** Changes apply synchronously in the frame's buffer, the store is the only owner of the stack, nothing is recreated behind the core's back, and predictive back animates plain views through the platform's `BackEvent` progress. The cost is code the platform would otherwise give: the transitions, the toolbar's up button and the predictive back preview, all written by the backend and tested on the emulator. |

| Vex | Android |
|---|---|
| `navStack` | `VexStack`; covered screens stay attached and are `INVISIBLE`, so their views keep their state |
| `screen` | `VexScreen`: `android.widget.Toolbar` (small top app bar, 64 dp) and the content `VexContainer`; reports its geometry from its own layout |
| entries | one transition per buffer after `apply`: a horizontal slide with a fade, 300 ms, forward for a push, backward for a pop |
| `title` | `toolbar.title` |
| `titleDisplay` | ignored: Android shows the small top app bar for now; collapsing medium and large bars come later |
| `barHidden` | toolbar `GONE`, the screen's top inset drops to the status bar |
| up button | `toolbar.navigationIcon` on screens above the root, `contentDescription` "Navigate up"; a tap pops and sends `pop` |
| system back | the activity's back callback (Back, section 6) |

The transition runs on the backend's copies of the outgoing and incoming views, and the outgoing screen's `destroy` waits for its end before the view is dropped, the one way a backend outlives a record. `ValueAnimator.areAnimatorsEnabled()` false skips it.

### Headless

```
window 390x844 scale 1 ltr safe 47,0,34,0
  navStack (NavigationStack) depth=1 0,0 390x844
    screen (TaskListScreen) title="Tasks" titleDisplay=large covered safe=143,0,34,0 0,0 390x844
      ...
    screen (TaskDetailScreen) back="Tasks" title="Buy milk" titleDisplay=inline safe=91,0,34,0 0,0 390x844
      label (Text) "Buy milk" 16,91 72x20
```

- Covered screens print with `covered` and their whole subtree; finders skip covered screens, as a finger can't reach them.
- Fixed metrics, iOS look (the default): bar 44 inline and 96 large below the window's top inset. Android look (`ViewTester(root, platform: .android)`): top app bar 64. The headless backend's `measure_screen` gives exactly what it later reports, so a headless frame never needs a second pass.

### Tests

```swift
test "a push mounts one screen and runs no body below it" {
    let stores = AppStores.make(services: fakeServices(tasks: samples))
    let tester = ViewTester(App(stores: stores))
    run(tester.settle())
    stores.router.push(.detail(id: 1))
    tester.pump()
    expect(tester.backend.lastFrame.rebuilt == 1)
    expect(tester.find(text: "Buy milk").exists)
}

test "a swipe back pops the store's path" {
    let stores = AppStores.make(services: fakeServices(tasks: samples))
    let tester = ViewTester(App(stores: stores))
    stores.router.push(.detail(id: 1))
    run(tester.settle())
    tester.swipeBack()
    expect(stores.router.tasks.value == [])
}
```

Cases for U-602: push, pop, pop to root, replace the top, replace the whole path, the same route at two depths, state kept on covered screens and dropped on pop, `Owned` released and tasks cancelled on pop, a covered screen running no `body` while its store changes and showing the new value when popped to, `.onAppear` and `.onDisappear` on cover and reveal, titles from nested views, two conflicting titles warning, a stack inside a stack failing, no animation in the first frame.

### A stack with one screen (proposed)

A one-screen app wants a title bar without a path. Proposed with slice 1, for approval: `path` becomes optional and `destination` gets a default, so a stack can show its root alone:

```swift
pub struct NavigationStack<R: Hashable>: Primitive {
    pub path: Binding<[R]>? = nil
    pub root: View
    pub destination: fn(R) -> View = fn(route: R) -> View => EmptyView()
}

NavigationStack<int>(root: SettingsScreen().navigationTitle("Settings"))
```

- The type argument is written today, since nothing in the call names `R`. With default type arguments (`struct NavigationStack<R: Hashable = Never>`, a language gap below) the call becomes `NavigationStack(root: SettingsScreen())`.
- The builder form `NavigationStack { SettingsScreen() }` can't be had: a trailing block fills the last function or list parameter, which is `destination`, so the block would be taken as the destination closure. It would need `root` to be the block's parameter, which breaks the approved `NavigationStack(path:, root:) { route in ... }`.
- Back with no path does nothing in the stack: the platform's own back applies.

### Parity

Every item the leading framework offers for a stack of pages, its app bar and its back handling, with where it lands here. "Slice 1" items are built and tested on headless, iOS and Android in this slice.

| Item | Here | iOS | Android | When |
|---|---|---|---|---|
| Push a page | a write that appends to `path` | `setViewControllers:animated:` | `VexStack` slide | Slice 1 |
| Pop, maybe-pop, can-pop | a write that drops the last route; `path.value.len > 0` | the same | the same | Slice 1 |
| Pop with a result | the screen writes the result to a store before popping; no result channel, by design (Decisions 1, 3) | – | – | – |
| Pop until, push and remove until, push replacement, remove a route, replace | writes to `path` (replace the top, the whole path, pop to the root) | one `setViewControllers` per frame | one transition per frame | Slice 1 |
| Declarative pages list with a pop callback | `NavigationStack(path:)`, the platform's pops written back | delegate `didShow` sends `pop` | up button and system back send `pop` | Slice 1 |
| Named routes, route generation, unknown routes | route enums and the `destination` match; an unknown route doesn't compile | – | – | Slice 1 |
| URL routes, initial route from a link | `Links`, `AppConfig.links` | – | – | Slice 7 |
| Page state kept while covered | covered screens stay mounted, their `body` held until shown | – | covered views `INVISIBLE` | Slice 1 |
| Unmounting covered pages (maintain state off) | not offered: a covered screen keeps its state, and its scopes wait, so it costs memory but no work | – | – | – |
| Route observers (did push, did pop next) | `.onAppear` and `.onDisappear` driven by the stack | – | – | Slice 1 |
| Title | `.navigationTitle` | `navigationItem.title` | `Toolbar.title` | Slice 1 |
| Large title collapsing on scroll | `.titleDisplay(.large)`, automatic at the root | `largeTitleDisplayMode`, `prefersLargeTitles` | small bar only (Decisions from review, 2) | Slice 1 (iOS); Android later |
| Previous page title on the back button | the title of the screen below | UIKit's back button | – | Slice 1 |
| Automatic back button | shown above the root | UIKit's | up button, "Navigate up" | Slice 1 |
| Hiding the bar | `.navigationBarHidden()` | `setNavigationBarHidden:animated:` | toolbar `GONE` | Slice 1 |
| Leading and trailing actions | `.toolbar(.leading)`, `.toolbar(.trailing)` | bar button items | toolbar items | Slice 3 |
| Custom leading view, flexible space, bottom widget in the bar | not offered: arbitrary views in bars lose the platform's looks and accessibility (Alternatives) | – | – | – |
| Centred title, title spacing, bar height, title style | not offered: each platform's own placement and metrics | – | – | – |
| Bar colours, elevation, scrolled-under look, status bar style | needs API: bar appearance with U-817's system bars | `UINavigationBarAppearance` | toolbar background, elevation | Later (U-817) |
| iOS edge swipe back | UIKit's, written back to `path` | `interactivePopGestureRecognizer` | – | Slice 1 |
| System back | pops the stack in front | – | `OnBackInvokedCallback`, `onBackPressed` | Slice 1 |
| Predictive back preview | the screen below shows from the gesture's start (`reveal`) | – | `OnBackAnimationCallback` | Slice 2 (`reveal` itself in slice 1) |
| Pop interception (can-pop false, on-pop-invoked) | `.onBack(enabled:)` | `backAction`, gesture disabled | callback consumes back | Slice 2 |
| Full-screen dialog pages | `.fullScreenCover` | `UIModalPresentationFullScreen` | cover layer | Slice 5 |
| Modal sheets and dialogs as routes | `.sheet`, `.alert`, `.confirmationDialog` | – | – | Slices 5, 6 |
| Nested navigators | a stack in a tab or a sheet; a stack in a screen of a stack is a debug error | – | – | Slices 4, 5 |
| Page transitions per platform | each platform's own motion | UIKit's push and pop | slide and fade, 300 ms | Slice 1 |
| Custom transitions, durations, shared elements | `transition` in place of `skipAnimation`, zoom from a source view | iOS 18 zoom | shared element motion | Phase 9 |
| No transition | first frame, replay, app not active (`skipAnimation`) | `animated:NO` | no animator | Slice 1; app control in Phase 9 |
| Restorable pushes | `restorable` path cells | – | – | Slice 8 |
| Route announcements | the platform's | UIKit announces the screen | `accessibilityPaneTitle` | Slice 1 |
| A navigator object found from the tree | not offered (Alternatives) | – | – | – |

Built in slice 1 beyond the list above: a screen's own safe area for `Environment.current().safeArea`, `.ignoresSafeArea` and scroll views inside it, which reach the screen's edges under its bar. Not yet: `.ignoresKeyboard()` on a screen's root, which the window's root supports; it joins slice 5, where sheets need the same rule.

### Language gaps

Generic primitives (`ForEach` already is one) and `as?` against them without type arguments are V-198; the renderer reaches the path through an internal non-generic interface the stack implements, so that needs nothing.

Default type arguments (`struct NavigationStack<R: Hashable = Never>`, with an uninhabited `Never`) for the stack with one screen above: without them the call writes a type argument. For `../VEX/BACKLOG.md`.

## 2. Toolbars and bar buttons (U-606)

### API

```swift
pub extension View {
    /// Returns this view adding [items] to the bar of the screen it is in, at
    /// [placement].
    fn toolbar(placement: ToolbarPlacement = .trailing, items: [ToolbarItem]) -> View
}

/// Where toolbar items go.
pub enum ToolbarPlacement {
    /// The leading end of the top bar.
    leading
    /// The trailing end of the top bar.
    trailing
    /// A bar at the bottom of the screen.
    bottom
}

/// Something a toolbar shows: a [Button], a [Menu], or a [Spacer] between
/// items of a bottom bar.
pub sealed interface ToolbarItem {}

// Button: Primitive, ToolbarItem
// Menu: Primitive, MenuEntry, ToolbarItem
// Spacer: Primitive, ToolbarItem
```

```swift
EditTaskScreen(...)
    .navigationTitle(if id == nil { "New task" } else { "Edit task" })
    .toolbar(.leading) {
        Button("Cancel") { router.sheet.value = nil }.role(.cancel)
    }
    .toolbar {
        Button("Save") { if await form.save() { router.sheet.value = nil } }
            .style(.filled)
            .disabled(!form.canSave.value)
    }

TaskDetailScreen(...)
    .toolbar {
        Button("Edit", icon: .edit) { router.push(.edit(id: id)) }
        Menu("More", icon: .more) {
            MenuItem("Pin", icon: .pin) { await tasks.togglePin(id) }
            MenuItem("Delete", icon: .trash) { router.confirm.value = .delete(id: id) }.role(.destructive)
        }
    }
    .toolbar(.bottom) {
        Button("Previous", icon: .chevronUp) { router.step(-1) }
        Spacer()
        Button("Next", icon: .chevronDown) { router.step(1) }
    }
```

- **Items are descriptions, not views.** A bar shows the platform's own bar buttons, so an item is a `Button` or `Menu` with a title, an optional icon, a role, `.style(.filled)` for the screen's primary action, and `.disabled()`; a `Button.content` form is a debug error here. The compiler admits only `ToolbarItem`s in the block, as `MenuEntry` blocks admit only menu entries.
- Items of every `.toolbar` in a screen are combined per placement, in tree order. An item with an icon shows the icon, with its title as its accessibility label; one without shows its title.
- The action that runs is the one in the latest view, as for buttons.
- `Spacer` is only for `bottom`; elsewhere it is a debug warning and ignored.

### Platforms

| Vex | iOS | Android |
|---|---|---|
| `leading`, `trailing` | `navigationItem.leftBarButtonItems`, `rightBarButtonItems`, each a `UIBarButtonItem` with its title or symbol image | `Toolbar` menu items, `SHOW_AS_ACTION_IF_ROOM` with their icons, the rest in the overflow menu; leading items come first. A leading `cancel` item on a sheet's root screen becomes the navigation icon, a close mark |
| `bottom` | the controller's `toolbarItems`, the stack's toolbar shown while the top screen has any | a `BottomAppBar` in the screen, its menu items |
| `Spacer` | `UIBarButtonItem.flexibleSpaceItem` | an empty weighted item |
| `Menu` | a bar button item with `menu` | an item with a sub-menu |
| `role(.destructive)` | the item's tint is the error colour | the item's icon tint and title colour are `colorError` |
| `role(.cancel)` | `UIBarButtonSystemItemCancel` style | as above, close icon when it is the navigation icon |
| `.style(.filled)` | `UIBarButtonItemStyleProminent` on iOS 26, `UIBarButtonItemStyleDone` before | the action shown as a filled tonal button in the bar |
| `.disabled()` | `enabled` | `isEnabled` |

The items cross as one `barItems` property of the screen (bytes): per item its placement, kind, title, icon, role, style and enabled flag, with menus in the encoding of U-513's menus. Choosing one sends `barSelect` with `serial` the item's number, items and their menu entries numbered depth first.

### Headless

```
screen (TaskDetailScreen) bar=[trailing: Edit(edit), More(more)>[Pin, —, Delete !]; bottom: Previous, ~, Next] title="Buy milk" ...
```

`~` is a spacer, `!` destructive, `*` filled, `(icon)` the icon, menus as in U-513. Bottom bars take 49 points (iOS look) and 80 dp (Android look) from the screen's bottom inset. `tester.tapBarItem("Edit")` and `tester.chooseMenu("Delete", within: tester.barItem("More"))` send `barSelect`.

### Tests

Items per placement and their order across nested `.toolbar`s; a disabled item refusing taps; a menu entry's action; a destructive role printed; the action of the latest view running after a rebuild; a `Button.content` item failing in debug.

### Language gaps

None: a struct implementing several interfaces, one of them sealed, is how `Menu` already is both a view and an entry.

## 3. Tabs (U-603)

### API

```swift
/// Top-level sections of an app, one shown at a time, switched with a tab bar.
pub struct TabView<T: Hashable>: Primitive {
    /// The value of the tab shown.
    pub selection: Binding<T>
    pub tabs: [Tab<T>]
}

/// One section of a [TabView].
pub struct Tab<T: Hashable> {
    pub title: string
    pub icon: IconName
    /// The value [TabView.selection] holds while this tab is shown.
    pub value: T
    /// The badge shown on the tab, or nil for none.
    pub badge: Badge? = nil
    /// Returns the tab's content, built when the tab is first shown.
    pub content: fn() -> View
}

/// A mark on a tab that asks for attention.
pub enum Badge: Hashable {
    /// A number; 0 shows no badge.
    count(n: int)
    /// A dot with no number.
    dot
}
```

The model's `App` above shows the usage: each tab holds its own `NavigationStack`, with its own path in the router, so each keeps its own history.

- **Lazy, then kept.** A tab's content is built the first time it is selected and stays mounted afterwards, with its stack, its state and its tasks; unselected tabs wait as covered screens do, and are flushed in the frame that selects them. Switching to a visited tab runs no `body`: the tab view reads `selection` itself, as the stack reads its path.
- **Re-selecting** the shown tab pops its stack to the root, as both platforms do, and scrolls the root's top-level scroll view to the top when already there. The pop is sent back as the stack's `pop`, so the store follows.
- **Selection** written by the app shows that tab; a value no tab has is a debug error and leaves the selection unchanged in release builds. At most five tabs on phones, the platforms' limit; more is a debug error.
- A tab's content is a screen-like root: its safe area includes the tab bar.

### Platforms

| Vex | iOS | Android |
|---|---|---|
| `tabs` | `UITabBarController` with `UITab`s (iOS 18), `tabBarController:didSelectTab:previousTab:` sends `select` | `VexTabs`: content above `VexTabBar`, a bar of `VexButton`s each showing its icon over its title, the selected one in the tint, since the platform has no bottom bar; a tap on another tab sends `select`, a tap on the selected one pops the tab's stack |
| `tab` | a `UITab` with title, symbol image and a `VXUIScreenController` built on first selection | a menu item with title and icon, its content `VexContainer` |
| `badge` | `badgeValue`: the number, an empty string for `dot`, nil for none or 0 | `getOrCreateBadge(id)`: `number` for `count`, no number for `dot`, removed for none or 0 |
| re-select | UIKit pops to root itself; the stack sends `pop` | the backend pops the tab's stack natively and the stack sends `pop` |

### Headless

```
tabs (TabView) selected=0 0,0 390x844
  tab "Tasks" badge=3 icon=checklist selected safe=47,0,83,0 0,0 390x844
    navStack (NavigationStack) depth=0 0,0 390x844
      ...
  tab "Settings" icon=settings unvisited 0,0 390x844
```

A dot prints as `badge=dot`.

Tab bar 49 points above the bottom inset (iOS look), 80 dp (Android look). `tester.selectTab("Settings")` taps it; content of unselected tabs is skipped by finders.

### Tests

First selection builds the content once; switching back runs no `body`; a badge changing alone sends one `set`, and `dot` prints; re-selecting pops to the root and writes the path; selection written from a link; a sixth tab failing.

### Language gaps

None. Checked with the compiler at `VEX_COMMIT`: `TabView(selection: AppTab.tasks) { Tab("Tasks", value: .tasks, badge: .count(open)) { ... } }` infers `Tab<AppTab>` in the builder block and `.tasks` from it.

## 4. Sheets and full-screen covers (U-604)

### API

```swift
pub extension View {
    /// Returns this view presenting a sheet with the content for [item]
    /// while it isn't nil, resting at [detents].
    fn sheet<T: Hashable>(item: Binding<T?>, detents: [SheetDetent] = [.large],
                          onDismiss: (fn())? = nil, content: fn(T) -> View) -> View
    /// Returns this view presenting the content for [item] over the whole
    /// screen while it isn't nil.
    fn fullScreenCover<T: Hashable>(item: Binding<T?>, onDismiss: (fn())? = nil,
                                    content: fn(T) -> View) -> View
}

/// A height a sheet can rest at.
pub enum SheetDetent: Hashable {
    /// About half the screen.
    medium
    /// Nearly the whole screen.
    large
    /// A fixed height in points.
    height(points: float)
    /// A fraction of the screen's height.
    fraction(of: float)
}
```

```swift
.sheet(item: router.sheet, detents: [.medium, .large]) { sheet in
    match sheet {
        newTask => EditTaskScreen(id: nil, tasks: tasks, router: router)
    }
}

.fullScreenCover(item: router.onboarding) { _ in OnboardingScreen(router: router) }
```

- **Shown while non-nil.** Writing a value presents; nil dismisses; another value replaces the content as a new element (dismissed and presented again, by key). Pulling a sheet down, or the back gesture on a cover, dismisses it natively and writes nil into the binding in the same event.
- **`onDismiss`** runs after the commit of the frame that removed the sheet, however it was dismissed, as `onDisappear` runs; it is for work after the sheet has gone, not for stopping it. A sheet that must not be pulled away while it holds unsaved work uses `.onBack` (section 6).
- **Presented from the top.** A sheet declared on a covered screen still presents over everything shown, as the platforms require; in the native tree it stays under the screen that declared it. Two sheets shown at once stack in the order they were set.
- **When the declaring view goes,** a shown sheet is dismissed and its binding set to nil after the commit, so a store never keeps a sheet for a screen that's gone. The same holds for alerts, dialogs and toasts.
- The content is a screen-like root, so `.navigationTitle` and `.toolbar` inside it give it a bar, with a stack or without one.

### Platforms

| Vex | iOS | Android |
|---|---|---|
| `sheet` | a `VXUIScreenController` presented with `UIModalPresentationPageSheet` from the top-most presented controller | a layer of `VexRootView`: `VexSheet`, a scrim and the sheet's `VexContainer`, dragged between its detents by its own touch handling (`VelocityTracker`) and settled with a `ValueAnimator`, since the platform has no bottom sheet |
| detents | `sheetPresentationController.detents`: `medium`, `large`, and custom detents for `height` and `fraction`; `prefersGrabberVisible` with more than one | half the window for `medium`, the height for one `height` or `fraction`, full for `large`; a drawn drag handle with more than one; more than three is a debug error |
| pulled down | `presentationControllerDidDismiss:` sends `dismiss` | a drag past the lowest detent sends `dismiss` |
| cover | `UIModalPresentationFullScreen` | a full-height `VexContainer` layer sliding up |
| content size | the sheet's view at its detent, reported when it settles | the full expanded height; the drag moves it |

Android keeps sheets in the activity's window rather than in a dialog, because a dialog is a second window: it doesn't get `FLAG_SECURE` that `.sensitive()` sets on the activity's window ([security](security.md), Sensitive content), its insets and keyboard arrive separately, and the core has one window ([Android layer](android.md)). While a sheet or cover is shown, the views below it get `importantForAccessibility` `noHideDescendants`.

### Headless

```
screen (TaskListScreen) title="Tasks" ...
  ...
  sheet (EditTaskScreen) detents=[medium, large] detent=large safe=0,0,34,0 0,57 390x787
    ...
```

Fixed metrics, iOS look: `large` starts 10 points below the window's top inset, `medium` at half the window's height; covers fill the window. `tester.dismissSheet()` pulls the frontmost sheet down; content under a sheet is skipped by finders.

### Tests

Present and dismiss by the binding; pull down writes nil and runs `onDismiss` once; a new value replaces the content and its state; a sheet with its own stack; a sheet declared on a covered screen; the declaring screen popped while the sheet shows; detents printed; `.onBack` stopping a pull.

### Language gaps

None. Checked with the compiler at `VEX_COMMIT`: a generic method in an interface extension taking a generic interface over an optional (`fn sheet<T: Hashable>(item: Binding<T?>, ...)`) with a trailing `match` block.

## 5. Alerts, confirmation dialogs and toasts (U-605)

### API

```swift
pub extension View {
    /// Returns this view showing the alert for [item] while it isn't nil.
    fn alert<T: Hashable>(item: Binding<T?>, dialog: fn(T) -> Dialog) -> View
    /// Returns this view offering the choices for [item] while it isn't nil,
    /// next to this view where the platform anchors them.
    fn confirmationDialog<T: Hashable>(item: Binding<T?>, dialog: fn(T) -> Dialog) -> View
    /// Returns this view showing the toast for [item] while it isn't nil.
    fn toast<T: Hashable>(item: Binding<T?>, toast: fn(T) -> Toast) -> View
}

/// The content of an alert or a confirmation dialog.
pub struct Dialog {
    pub title: string
    pub message: string = ""
    /// The buttons, each closing the dialog and then running its action.
    pub actions: [Button]
}

/// A short message that needs no answer, with at most one action.
pub struct Toast {
    pub message: string
    pub action: Button? = nil
    pub duration: ToastDuration = .short
}

/// How long a toast stays.
pub enum ToastDuration {
    /// 4 seconds.
    short
    /// 10 seconds.
    long
}
```

```swift
.alert(item: router.confirm) { confirm in
    match confirm {
        delete(id) => Dialog("Delete this task?", message: "This can't be undone.") {
            Button("Delete") { await tasks.remove(id); router.pop() }.role(.destructive)
            Button("Cancel") { }.role(.cancel)
        }
    }
}

.confirmationDialog(item: choosingPhoto) { _ in
    Dialog("Add a photo") {
        Button("Take photo") { await camera.capture() }
        Button("Choose from library") { picking.value = true }
        Button("Cancel") { }.role(.cancel)
    }
}

.toast(item: router.notice) { notice in
    match notice {
        archived(id) => Toast("Task archived", action: Button("Undo") { await tasks.unarchive(id) })
        unsupportedLink => Toast("That link can't be opened here")
    }
}
```

- **Buttons are the actions.** A dialog's buttons are `Button`s, whose `role` already says what dialogs need (U-507): `destructive` is coloured, `cancel` is placed where the platform puts it. Choosing one sets the binding to nil and runs its action in the same event. A `Button.content` here is a debug error.
- **Dismissed without a choice** (Android back, a tap outside on Android or around an iPad popover): the `cancel` button's action runs if there is one, and the binding is set to nil.
- **Toasts** dismiss themselves after their duration by setting the binding to nil; with an action they stay at least 10 seconds, and while a screen reader is on, until acted on or replaced. A new value replaces the shown toast. A toast is shown at the bottom of the screen or sheet that declared it, above its bottom bars.
- **Alerts are for decisions.** The docs say so; a notice that needs no answer is a toast.

### Platforms

| Vex | iOS | Android |
|---|---|---|
| alert | `UIAlertController`, `UIAlertControllerStyleAlert`, presented from the top-most controller; each `UIAlertAction`'s style from its role | `android.app.AlertDialog.Builder` with the views' platform theme: the `cancel` button as the negative button, the first other as positive, a second as neutral; more than three is a debug error that points to `confirmationDialog`. A destructive button's text is `error` |
| confirmation dialog | `UIAlertControllerStyleActionSheet`; on iPad a popover anchored to the view that declared it | a `VexSheet` listing the actions as rows, the destructive ones in `error`; the `cancel` button isn't listed, since back and a tap outside cancel |
| toast | `VXUIToastView`, a capsule `UIVisualEffectView` with a label and an optional button, placed at the frame Vex gives; `UIAccessibilityAnnouncementNotification` with the message | `VexToast`, a capsule in `label` with its text in `background` and its action in `accent`; `accessibilityLiveRegion` polite |
| choice | `dialogAction` with `serial` the button's index, -1 for none | the same |

- Alerts and dialogs hold only the platform's own text, so they may use dialog windows on Android; the backend copies the activity window's `FLAG_SECURE` onto them.
- A toast is a native view placed by Vex, measured by description like a control, and fades in and out with the platform's motion when it is inserted and destroyed; like a popped screen, its view outlives its `destroy` record until the fade ends.
- Toasts' durations need to know whether a screen reader is on: a new environment flag, `VXUI_ENV_SCREEN_READER` (iOS `UIAccessibilityIsVoiceOverRunning`, Android `AccessibilityManager.isTouchExplorationEnabled`).

### Headless

```
alert (Dialog) actions=[Delete !, Cancel ^] message="This can't be undone." style=alert title="Delete this task?"
toast (Toast) "Task archived" action="Undo" 101,746 188x48
```

`^` marks `cancel`. Alerts have no frame; a toast is measured as text width plus 32 (plus the action's width and 8) by 48, and placed 16 above the presenter's bottom inset. `tester.chooseDialogButton("Delete")`, `tester.dismissDialog()` and `tester.tapToastAction()` act on them; `settle()` moves the fake clock past a toast's duration.

### Tests

Choosing each button sets nil and runs its action; dismissing without a choice runs `cancel`; an alert with four buttons failing; a toast going after 4 seconds of fake time, staying with an action, replaced by a new value; the declaring screen popped while an alert shows.

### Language gaps

None.

## 6. Back: Android back, predictive back and iOS swipe-back (U-607)

### API

```swift
pub extension View {
    /// Returns this view running [action] instead of going back, while
    /// [enabled], when the user goes back from the screen or sheet it is in.
    fn onBack(enabled: bool = true, action: async fn()) -> View
}
```

```swift
EditTaskScreen(...)
    .onBack(enabled: form.isDirty.value) { router.confirm.value = .discard }
```

- **One way to stop leaving.** `.onBack` catches every way of going back from the screen or sheet it is in: the back button, the iOS edge swipe, pulling a sheet down, the Android back button and gesture, and the accessibility escape gesture. While enabled, those don't happen on their own; the action runs instead, and can pop or dismiss itself. The [event model](events.md) already routes `back` to the newest enabled handler; this places it in the navigation order below.

### The back target

The core works out after each frame what going back would do, from the frontmost layer (the last sheet or cover shown, else the window's content) and, within it, the visible screens through selected tabs and top screens:

1. the newest enabled `.onBack` on one of those screens: **intercepted**;
2. else the innermost visible stack with a non-empty path: **pop** it;
3. else the layer, when it is a sheet or cover: **dismiss** it;
4. else nothing: the platform's own back (on Android, the system moves the task to the back).

Alerts and dialogs handle back themselves (dismissed without a choice). The core sends the result as two properties of the root, id 0: `backTarget`, the id of the stack or sheet that back acts on (0 for none), and `backIntercepted`. It keeps the `back` event on for id 0 while either is set, so Android knows before a gesture starts whether the app takes it ([event model](events.md), Routing).

### iOS

- Not intercepted: the back button and edge swipe pop natively and send `pop`; pulling a sheet down sends `dismiss`. iOS never sends `back` then.
- Intercepted: the target stack's `interactivePopGestureRecognizer` is disabled and its top screen's `navigationItem.backAction` sends `back` (phase `ended`); a sheet target gets `isModalInPresentation`, and `presentationControllerDidAttemptToDismiss:` sends `back`.
- `accessibilityPerformEscape` on a screen or sheet does what its back button does.

### Android

One callback on the window's `OnBackInvokedDispatcher`, registered while `back` is on: an `OnBackAnimationCallback` on API 34 and later, a plain `OnBackInvokedCallback` on 33, and the activity's `onBackPressed` before 33 ([Android layer](android.md), Back), with `android:enableOnBackInvokedCallback="true"` in the template's manifest.

| Callback | Intercepted | A stack target | A sheet target |
|---|---|---|---|
| `onBackStarted` | `back` began | sends `reveal`, then starts the predictive preview: the top screen shrinks toward 90% and moves with the swiped edge, rounded, over the screen below | `VexSheet` follows the progress toward its lowest detent |
| `onBackProgressed` | `back` changed, `value` the progress | moves the preview | moves the sheet with the progress |
| `onBackCancelled` | `back` cancelled | animates back | settles the sheet back at its detent |
| `onBackInvoked`, `onBackPressed` | `back` ended: the handler runs | pops natively, sends `pop` | slides the sheet out, sends `dismiss` |

API 29 to 33, which have no back progress for apps, and three-button navigation give only the last row. The handler's action runs only on `ended`; the progress phases are for Phase 9's custom animations.

### Revealing a covered screen

A gesture shows the screen below from its first frame, so that screen's held scopes must be flushed before the platform draws it. When a swipe-back or predictive back gesture starts on a stack (not intercepted), the backend sends `reveal` on the `navStack` with `value` the depth about to show, before it starts the transition; the core flushes that screen's held scopes and commits in the same event, so the reveal's first frame shows current content. iOS sends it when the interactive pop begins (the stack's `transitionCoordinator` appears in `navigationController:willShowViewController:animated:`); Android sends it from `onBackStarted` before the preview starts. An abandoned gesture leaves the screen covered and up to date. Pops the app writes and tab switches need no event: the core flushes in the frame that makes the change.

### Store updates from native pops

`pop` carries the number of entries left; `dismiss` has no value. The core first records what the platform now shows on the element (as a text field records the text the field shows, [event model](events.md), Text input), then writes the binding (`path.value = path.value[0..left]`, or nil) in the event's batch. The next frame's diff finds those screens already gone natively and sends their `destroy` records with no transition; a binding that refuses the write makes the diff push the screens back.

### Headless

The root's line shows `backTarget=12` or `backTarget=12 intercepted`. `tester.back()` does what the target does: on the iOS look it taps the back button or pulls the sheet down, on the Android look it sends system back. `tester.swipeBack(progress: [0.3, 0.6], completes: true)` sends the gesture with its progress, the iOS edge swipe or Android's predictive back, completed or abandoned.

### Tests

Back pops, then dismisses, then does nothing; a predictive back or swipe that starts after a store write the covered screen reads reveals the new content in its first frame, with that screen's `body` run once in the `reveal` frame and not before; an enabled `.onBack` catches the back button, the swipe, the pull-down and system back, and a disabled one doesn't; an abandoned swipe changes nothing; a completed swipe writes the path; the target updates when a sheet appears.

### Language gaps

None.

## 7. Links: routes, deep links and notifications (U-608, U-610)

### API

```swift
/// The links an app opens: each URL matched to a destination value of type
/// [D] by the first fitting pattern.
pub struct Links<D>: AnyLinks {
    /// Custom schemes the app registered, such as "todo".
    pub schemes: [string] = []
    /// Hosts of verified https links, such as "todo.example.com".
    pub hosts: [string] = []
    /// Receives the destination of each link that matched.
    pub onOpen: fn(D)
    /// Receives each link that matched no pattern, or whose parameters
    /// didn't parse.
    pub onUnknownLink: fn(string) = fn(url) {}
    pub patterns: [UrlPattern<D>]
}

/// A path pattern such as "/tasks/:id" and how to turn its parameters into a
/// destination.
pub struct UrlPattern<D> {
    pub pattern: string
    pub parse: fn(LinkParams) throws(LinkError) -> D
}

/// The captures and query items of one link, read with their types.
pub struct LinkParams {
    /// Returns the whole number named [name], which must lie in [range].
    pub fn integer(name: string, range: Range, fallback: int? = nil) throws(LinkError) -> int
    /// Returns the text named [name], at most [maxLength] bytes long.
    pub fn text(name: string, maxLength: int, fallback: string? = nil) throws(LinkError) -> string
    /// Returns the option whose key is the text named [name].
    pub fn choice<T>(name: string, options: [string: T], fallback: T? = nil) throws(LinkError) -> T
}

/// Why a link's parameters didn't parse.
pub enum LinkError {
    missing(name: string)
    invalid(name: string)
    tooLong(name: string)
}

/// Links of any destination type, for [AppConfig.links].
pub sealed interface AnyLinks {}

// AppConfig gains:
//     /// The links the app opens, or nil for none.
//     pub links: AnyLinks? = nil
```

```swift
/// Where a link takes the user.
pub struct Place: Equatable {
    pub let tab: AppTab
    pub let tasks: [TasksRoute] = []
}

fn main() throws {
    let stores = AppStores.make(services: try Services.live())
    let links = Links<Place>(
        schemes: ["todo"],
        hosts: ["todo.example.com"],
        onOpen: fn(place) { stores.router.show(place) },
        onUnknownLink: fn(url) { stores.router.notice.value = .unsupportedLink },
    ) {
        UrlPattern("/tasks") { _ in Place(tab: .tasks) }
        UrlPattern("/tasks/:id") { p in
            Place(tab: .tasks, tasks: [.detail(id: try p.integer("id", range: 1..=int.max))])
        }
        UrlPattern("/settings") { _ in Place(tab: .settings) }
    }
    app(App(stores: stores), config: AppConfig(stores: stores, links: links))
}
```

- **A destination, not a screen.** A pattern turns a link into a value of the app's own type; `onOpen` applies it to the stores. A link can therefore only put the app somewhere it could already go, and the routes API has nothing else to run. The docs say that `onOpen` only navigates, and that a screen which changes something asks the user first ([security](security.md), Incoming URLs).
- **Where links come from.** Links that open the app, links that arrive while it runs, and notifications the user taps (Phase 8 gives a notification's link to the same entry) all go through `AppConfig.links`. Links are matched before anything else in their event.
- **The launch link** is applied before the first frame, after restoration: the first frame shows its screens, with no animation and no frame of the root before them.
- `integer` is not named `int` because the language reserves built-in type names as method names (checked at `VEX_COMMIT`: "'int' is a built-in type and can't be used as a method name").

### Matching rules (U-610)

1. **Size.** At most 2,048 bytes, 16 path segments and 16 query items; more is an unknown link.
2. **Scheme and host.** The scheme, compared without case, is one of `schemes`, or `https` with a host, compared without case, in `hosts`, with no port and no user information. `http` is never accepted. For a custom scheme, what follows `scheme://` is the path: `todo://tasks/42` and `https://todo.example.com/tasks/42` both match `/tasks/:id`.
3. **Path.** Split on `/` before decoding, then each segment percent-decoded once (`%2F` inside a segment stays inside it; `%252F` decodes to the text `%2F`, never further). Empty segments other than one trailing slash, `.` and `..` segments, control characters (raw or decoded) and invalid UTF-8 make an unknown link. Literal segments compare exactly, with case.
4. **Patterns.** Literal segments and `:name` captures of one whole segment, nothing else: no wildcards, optional segments or expressions. Of the patterns whose shape fits, the one with the most literal segments wins, then the one declared first. If its `parse` throws, the link is unknown; matching never falls through to another pattern.
5. **Query.** Items split on `&` and `=`, decoded once, `+` read as a space in values. A name given twice, or the name of a capture, makes an unknown link. Items the parse doesn't read are ignored, so tracking tags don't break links.
6. **Typed reads.** `integer` takes an optional `-` and 1 to 18 ASCII digits, nothing else (no `+`, spaces or leading zeros), then checks the range. `text` checks its length in bytes after decoding against `maxLength`, which has no default. `choice` takes only a listed key. A missing item without a fallback is `missing`.
7. **Fragments** are ignored.
8. **Checked at start.** A malformed pattern (an empty capture name, two captures of one name, more than 16 segments) or two patterns of the same shape stop the program when `app` is called; a capture the parse never reads is a debug error the first time that pattern matches.
9. **Nothing from the link reaches a screen** except through the destination value, so a type name or a raw segment can never choose code to run.

The matcher decodes with `strings.percentDecode` in its component form, once that lands in vex-lang; until then it uses `vex:http`'s `decodeComponent`, and since vex-lang f411282 a program links no C of `vex:net` while nothing calls it.

### Platforms

| | iOS | Android |
|---|---|---|
| Launch | `scene:willConnectToSession:options:`: `URLContexts` (schemes) and `userActivities` of type `NSUserActivityTypeBrowsingWeb` (verified links), given to `vxui_open_link` before `vxui_attach` | the launching intent's `ACTION_VIEW` data, given before attach, only when the activity isn't being restored, since a restored activity is handed the same intent again |
| Running | `scene:openURLContexts:`, `scene:continueUserActivity:` | `onNewIntent`; the template sets `launchMode="singleTask"`, so links reach the running activity; this settles the [Android layer](android.md)'s open question on several windows |
| Registering | the app's `Info.plist` (`CFBundleURLTypes`) and Associated Domains, which the user edits in Xcode | intent filters on `MainActivity`, `autoVerify` for App Links; `MainActivity` stays the only exported activity |

```c
// Hands the core a link that opened the app or arrived while it runs; [source]
// is 0 for a link, 1 for a notification. Before vxui_attach, the core keeps it
// until the first frame.
void vxui_open_link(const char *url, size_t len, uint8_t source);
```

Verified links are preferred, as security says: the docs and `vex` set-up steer to universal links and App Links; custom schemes are for returning from flows the app started. DevTools' deep links panel (U-1050) checks the association files.

### Headless

`tester.openLink("todo://tasks/42")` hands the link to the core as a backend would and runs the frame; the printout then shows the screens. `links.match(url)`, internal to `package:ui/testing`, gives the destination or the reason a link is unknown without a tester.

### Tests

- **The matcher, U-610:** malformed URLs, over-long URLs and parameters, percent-encoded separators and double encoding, Unicode in segments and hosts, `.` and `..`, empty segments, ports and user information, `http`, unknown hosts and schemes, duplicate query items, integers with signs, spaces and leading zeros, out of range, a capture shadowed by a query item, and the most-literal rule. Each unknown link reaches `onUnknownLink` and opens nothing.
- **Flows:** a launch link showing its screens in the first frame; a link while a sheet is shown; a link to another tab; a link during restoration.
- **On devices:** `simctl openurl` and `adb shell am start -W -a android.intent.action.VIEW -d <url>` with the app closed and running.
- **Fuzzing:** U-610 ships the validation with table tests of the cases above first; the fuzz target for the matcher follows when `fuzz` blocks land, and U-610's fuzz item stays open until then.

### Language gaps

Fuzz targets for Vex code (1 below). Checked with the compiler at `VEX_COMMIT`: `UrlPattern` entries in a `Links<Place>` builder infer `UrlPattern<Place>` when the closure's result names its type, and closures typed `throws(LinkError)` are stored and called from a generic struct implementing a non-generic interface.

## 8. State restoration (U-609)

### API

```swift
// package:ui/state

/// Returns a cell holding [initial], or the value saved under [key] when the
/// platform restores the app after ending its process.
pub fn restorable<T: Codable & Equatable>(key: string, initial: T) -> Cell<T>
```

The `Router` of the model shows the use: the selected tab, each stack's path and the shown sheet are restorable, so an app the system ended in the background comes back on the same screens.

- **What comes back** is the restorable cells and nothing else. Screens are built again from their routes and read their data from stores, which load as on any launch. `State` of views, scroll offsets and text being typed don't come back; a draft that must survive goes in a restorable or persisted cell.
- **When.** Only when the platform restores the app: iOS when it ends a scene in the background and the user returns, not after the user closes the app from the switcher; Android when it ends the process with the activity in the background, not when the user leaves with back. A plain launch starts from the initial values.
- **Not persistence.** Restorable cells are saved only when the platform asks and forgotten when the user closes the app; values that must outlive that are `persisted` cells ([state](state.md#persisted-cells)).
- **Keys** are unique in the app; a second cell with the same key is a debug error. A value that no longer decodes (the type changed in an update) keeps its initial value and is logged in debug builds.
- **Size.** The whole archive is at most 64 KB, well inside Android's limit on saved state. Above it, debug builds stop naming the largest keys; release builds save nothing and report it to `AppConfig.onError`.

### How it works

```c
// Before vxui_attach, when the platform restored the app after ending its
// process: the archive vxui_save gave.
void vxui_restore(const uint8_t *data, size_t len);

// When the platform asks the app to save; the bytes stay valid until the
// next call.
size_t vxui_save(const uint8_t **data);
```

- `restorable` registers its cell by key. `vxui_save` encodes every registered cell with `vex:json` into one archive, `{"v":1,"cells":{"router.tab":"tasks",...}}`. `vxui_restore` keeps the archive; at attach, before the root mounts and before the launch link, each registered cell takes its saved value, and cells made later (in an `Owned` or `Keyed` store) take theirs when made. Writes happen before any view reads, so nothing is marked.
- iOS: the scene delegate's `stateRestorationActivityForScene:` returns an `NSUserActivity` of type `<bundle id>.restoration` with the archive in `userInfo`; `scene:willConnectToSession:options:` reads `session.stateRestorationActivity` back. The template's `Info.plist` lists the type under `NSUserActivityTypes`, as iOS requires.
- Android: `onSaveInstanceState` puts the archive in the bundle as a byte array; `onCreate` with a saved bundle calls `vxui_restore` before attaching.
- Encoding runs on the main thread when the platform asks, a few hundred microseconds for a typical archive (N8).
- **Codable value structs.** Routes and places are small `Codable` enums and structs. vex-lang #280 (merged as 0009074, after `VEX_COMMIT` 2ace86f) keeps all-`let` `Codable` structs inline; `VEX_COMMIT` moves past it before this slice.

### Headless

`tester.saveState()` gives the archive as `Bytes`, and `ViewTester(root, restoring: saved)` restores it before attaching, as the platforms do. Since each test is its own process, a test of process death builds a fresh store graph for the second tester:

```swift
test "the stack comes back after the process ends" {
    let first = AppStores.make(services: fakeServices(tasks: samples))
    let tester = ViewTester(App(stores: first))
    first.router.push(.detail(id: 2))
    run(tester.settle())
    let saved = tester.saveState()

    let second = AppStores.make(services: fakeServices(tasks: samples))
    let restored = ViewTester(App(stores: second), restoring: saved)
    run(restored.settle())
    expect(second.router.tasks.value == [.detail(id: 2)])
    expect(restored.find(text: "Call the bank").exists)
}
```

### Tests

Round trips of every cell kind used for navigation; a value whose type changed keeping its initial value; duplicate keys failing; the 64 KB limit; restoration then a launch link; on devices, `xcrun simctl terminate` after backgrounding with the restoration debug option, and Android's "Don't keep activities" plus `adb shell am kill`.

### Language gaps

None once `VEX_COMMIT` includes #280; `json.encode` and `json.decode<T>` of `Codable` values are used as they are.

## 9. Transitions and animation (hooks for Phase 9)

Phase 6 uses each platform's own motion and decides only whether a change animates (Navigation stack, Animation). The pieces Phase 9 builds on:

- **The animation flag per change.** Every structural change of a `navStack`, `tabs`, `sheet` or `alert` animates unless the buffer carries the `skipAnimation` command for it. Phase 9's transaction API (U-905) decides that flag for a write made inside it, so `withoutAnimation { router.tasks.value = [] }` or its approved equivalent turns a pop into a jump with no change here.
- **Custom transitions.** The `skipAnimation` command becomes `transition` with an enum value; Phase 9 adds cases such as a zoom from a source view (iOS 18's zoom transition, Android's shared element motion) and a screen modifier to choose one.
- **Back progress.** The `back` event's phases and progress already reach the core; Phase 9 hands them to custom animations on intercepted screens.
- **Sheets.** Detent changes and the current detent are reported by `vxui_screen_changed`; a detent binding and its animation are Phase 9's.
- Reduce Motion: platform transitions follow the system setting on each platform; Phase 9's own animations read `VXUI_ENV_REDUCE_MOTION`.

## 10. Testing summary

New view tester calls, in `package:ui/testing`, each sending what a backend would:

| Call | Does |
|---|---|
| `back()` | what the back target does: the iOS back button or pull-down, or Android system back |
| `swipeBack(progress: [float] = [0.3, 0.6], completes: bool = true)` | the iOS edge swipe or Android predictive back, completed or abandoned; sends `reveal` first, as a backend does |
| `selectTab(title)` | taps a tab |
| `dismissSheet()` | pulls the frontmost sheet down |
| `tapBarItem(title)`, `barItem(title)` | taps a toolbar item; a finder for a toolbar menu, for `chooseMenu` |
| `chooseDialogButton(title)`, `dismissDialog()` | chooses an alert or dialog button; dismisses without a choice |
| `tapToastAction()` | taps the shown toast's action |
| `openLink(url)` | hands a link to the core |
| `saveState()`, `ViewTester(root, restoring:)` | the restoration archive out and in |

Finders skip covered screens, unselected tabs and content under a sheet, cover or alert. The navigation state itself is a store, so most assertions read it directly: `expect(stores.router.tasks.value == [.detail(id: 1)])`.

The integration suite for "Phase 6 done" (U-1206's runner): the tasks example with tabs, stacks, a sheet with its own stack, an alert, a toast and links, driven on the simulator and the emulator through push, back button, swipe and predictive back, tab re-selection, links with the app closed and running, and process death with restoration.

## 11. DevTools

**Protocol additions** (DevTools protocol v1 rules: new methods and events, listed in `capabilities`):

| Method or event | Does |
|---|---|
| `nav.get` | The navigation tree: each stack with its node, the store field its path comes from when it is a store cell (`router.tasks`), and its entries, each with the route as the language prints it (`TasksRoute.detail(id: 7)`), the screen's type, node and origin; each tab view with its selection, tabs and badges; each shown sheet, cover, alert and toast with its item value; the back target |
| `nav` stream, `navigation` event | Each change: the container, `push`, `pop`, `replace`, `select`, `present` or `dismiss`, the routes before and after, and its source: `app` (a write), `backButton`, `swipe`, `systemBack`, `reselect`, `link`, `restore` |

- **Navigation panel** (Stage 7, beside Stores): the tree as above, live; choosing an entry selects its screen in the Inspector and jumps to the route's case or the screen's declaration with `Type.declaredAt`. Since the paths are store cells, editing one with `store.set` (U-1048) pushes or pops from the panel with no method of its own.
- **Logs:** the `navigation` entry kind the Logging extras (U-1069) already name comes from this event.
- **Deep links** (U-1050): `deeplink.check` runs the matcher on a URL and shows the pattern, the parameters and the destination value, or the rule that rejected it, without calling `onOpen`; `deeplink.open` hands it to `vxui_open_link`.
- To be filed as a Phase 10 task when approved.

## 12. Accessibility

| | iOS | Android |
|---|---|---|
| Screen changes | UIKit announces the new screen and moves focus to it on push, pop and presentation | the new screen's `accessibilityPaneTitle` is its title, so TalkBack announces it; focus moves to its toolbar title; covered screens get `importantForAccessibility` `noHideDescendants` |
| Back | the back button, labelled with the previous title; the escape gesture | the up button, "Navigate up"; system back |
| Tabs | tab bar items with their selected state and badge, read by UIKit | navigation bar items, selected state, and the badge's content description from its number, or "new" for a dot |
| Bar items | the item's title as its label when it shows an icon | the same, as `contentDescription` |
| Sheets and covers | modal to VoiceOver by UIKit; the grabber is adjustable | content below hidden; the drag handle's actions expand, collapse and dismiss |
| Alerts | the platform's | the platform's |
| Toasts | announced; reachable while shown; stay while VoiceOver is on and they have an action | live region; the same staying rule with TalkBack |

- Titles, bar items, tabs and alerts use the platform's own views, so they scale with the user's text size and support the large content viewer on iOS without work here.
- `.onBack` also catches the escape gesture, so a screen with unsaved work behaves the same for every way of leaving.
- The headless printout's lines carry the values the accessibility tests of U-811 read: the screen's `title`, tab `selected` and `badge`, and the toast's text.

## 13. ABI 2.0 additions

Navigation's contract changes join ABI 2.0, as the [views decisions](views.md#decisions) have Phase 5's do: in every backend, in the pull request of the slice that adds them.

The struct member `measure_screen`, `vxui_screen_geometry` and the four calls into the core are declared in ABI 2.0's first slice, with Phase 5's struct changes. A struct change is a major one, so declaring them now means a v0.4 release between the phases can't force a 3.0; until navigation's slice 1 the backends answer `measure_screen` with the container's geometry and nothing calls the others. The kinds, properties, events and commands are added entries: they go into 2.0 while no SDK release has been cut since 2.0 began, and arrive as 2.1, the contract's minor bump, if v0.4 ships first.

| Kind of entry | New entries |
|---|---|
| Struct | `vxui_screen_geometry` |
| Backend function | `measure_screen` in `vxui_backend` |
| Calls into the core | `vxui_screen_changed`, `vxui_open_link`, `vxui_restore`, `vxui_save` |
| Native kinds | `navStack`, `screen`, `tabs`, `tab`, `sheet`, `alert`, `toast` |
| Properties | `screen`: `title` (string, layout), `titleDisplay` (enum, layout), `barHidden` (bool, layout), `barItems` (bytes, layout); `tabs`: `selected` (int); `tab`: `title`, `icon`, `badge` (int, -1 for a dot); `sheet`: `sheetStyle` (enum: sheet, cover), `detents` (bytes); `alert`: `title`, `message`, `dialogStyle` (enum: alert, confirmation), `actions` (bytes); `toast`: `text`, `actionTitle`; the root, id 0: `backTarget` (int), `backIntercepted` (bool). Layout-affecting ones feed `measure_screen` |
| Events | `pop` (`navStack`, `value` the entries left), `reveal` (`navStack`, `value` the depth about to show), `select` (`tabs`, `value` the index), `dismiss` (`sheet`), `barSelect` (`screen`, `serial`), `dialogAction` (`alert`, `serial`), `toastAction` (`toast`); `back` (id 0) with phases and progress, extending the Android layer's entry |
| Commands | `skipAnimation` on `navStack`, `tabs`, `sheet` and `alert` |
| Environment flag | `VXUI_ENV_SCREEN_READER` |

- Screen-like kinds (`screen`, `tab`, `sheet`) get their frames from the backend, as id 0 does; the debug check refuses a `frame` record for one.
- Child changes of `navStack` are applied after `apply` returns, under rule 1 of the re-entry guard; `measure_screen` is a core-to-backend call like `measure_control`, under rule 2.
- The contract tests (U-110) gain streams for each kind: a push, a pop, a native pop event followed by its `destroy`, a tab switch, a sheet with detents, an alert, a toast, a replay after attach without animation, and restoration bytes in and out.

## 14. Performance

The stack and the tab view read their bindings themselves; entries and tabs that didn't change are left alone; native containers change once per frame. Measured on the headless backend in release builds on the M1 of `bench/baseline.jsonl`, core time only, as the state targets are, in `packages/ui/bench/navigation.vx`:

| # | Case | Target |
|---|---|---|
| N1 | Push onto a stack of 5 screens of 1,000 views each | 0 `body` runs in the 5; time the new screen's mount plus at most 20 µs; 1 `insert` for the stack |
| N2 | Pop the top of that stack | 0 `body` runs; the unmount plus at most 20 µs |
| N3 | A native `pop` event | 0 `body` runs; records only the popped screen's `destroy` |
| N4 | Switch to a visited tab | 0 `body` runs; 1 `set`; at most 10 µs |
| N5 | A link to a 3-deep place in another tab | the match at most 5 µs; 3 mounts; one change of the native stack |
| N6 | 1,000 push and pop cycles of a screen with an `Owned` store and a `.task` | live heap back within 5% of the start; every store released, every task cancelled |
| N7 | Match a 200-byte URL against 30 patterns | at most 5 µs; allocations only for decoded segments |
| N8 | Save 10 restorable cells holding a 10-route path | at most 0.5 ms; archive under 2 KB |
| N9 | A store change read by a covered screen | 0 `body` runs while covered; its scopes held; flushed in the frame that reveals it |
| N10 | A stack 10 deep, one store write that every screen reads | only the top screen runs `body`; records for the top screen only |

On devices, U-310's measurement script gains the time from a tap that pushes a 200-view screen to the commit that starts the transition: within one display frame on the iPhone 16 simulator and a mid-range emulator.

## 15. Hot reload

- Paths, selections and sheets are store values, kept by the state package's reload ([state](state.md#hot-reload)); a changed route enum resets only the router, reported as `router (Router changed shape)`, and the app returns to its tabs' roots.
- Screens keep their `State` and `Owned` stores by element path, each entry's segment being its depth and its route as printed, so the same route at the same depth finds its state again.
- The native stack is made again by the replay after attach ([platform contract](platform-contract.md), Detach, attach and teardown), without animation: the developer sees the same screen with the change.

## Build slices

Each slice works on headless and iOS with tests through the view tester; its tasks are ticked when it also runs on Android, as "Done for a view or modifier" asks. Slice 1 needs Phase 5's ABI 2.0 slice 1 and, for Android, the Android backend (U-402).

| Slice | Tasks | What an app can build after it |
|---|---|---|
| 1. Stacks | U-602: kinds `navStack` and `screen`, `measure_screen` and `vxui_screen_changed`, `NavigationStack`, titles, bar hidden, native pops from the back button, the iOS swipe and Android system back written to the path | A list that opens details and pops back, with the store always right |
| 2. Back | U-607: the back target, `.onBack`, Android's predictive back, the escape gesture | Screens that guard unsaved work, with the platform's back motion |
| 3. Toolbars | U-606 | Edit, add and more buttons; bottom bars |
| 4. Tabs | U-603 | A tabbed app with a stack per tab and badges |
| 5. Sheets | U-604 | Sheets with detents and their own stacks; full-screen covers |
| 6. Dialogs and toasts | U-605 | Confirmations, choices and notices |
| 7. Links | U-608, U-610 with table tests (the fuzz target when `fuzz` blocks land); building a URL from a destination, its API proposed with the slice | Deep links and notification links into any tab |
| 8. Restoration | U-609, after U-702 (`Cell`) and `VEX_COMMIT` past #280 | Apps that come back where they were |
| 9. DevTools | the navigation panel, a Phase 10 task | The stack and route inspector |

Examples use `State` paths until Phase 7's `Cell` lands, then move to the router store. After slice 7 the Phase 6 goal holds: a tabbed app with stacks, sheets and deep links passes the integration suite on both platforms.

## New public API

Each needs the owner's approval before it is built:

- `package:ui`: `NavigationStack` (its `path` optional and `destination` defaulted, proposed with slice 1 for a stack with one screen), `TitleDisplay`, `View.navigationTitle`, `View.titleDisplay`, `View.navigationBarHidden`; `View.toolbar`, `ToolbarPlacement`, `ToolbarItem` (implemented by `Button`, `Menu`, `Spacer`); `TabView`, `Tab`, `Badge`; `View.sheet`, `View.fullScreenCover`, `SheetDetent`; `View.alert`, `View.confirmationDialog`, `Dialog`; `View.toast`, `Toast`, `ToastDuration`; `View.onBack`; `Links`, `UrlPattern`, `LinkParams`, `LinkError`, `AnyLinks`, `AppConfig.links`.
- `package:ui/state`: `restorable`.
- `package:ui/testing`: `back`, `swipeBack`, `selectTab`, `dismissSheet`, `tapBarItem`, `barItem`, `chooseDialogButton`, `dismissDialog`, `tapToastAction`, `openLink`, `saveState`, `ViewTester(restoring:)`.
- DevTools protocol: `nav.get`, the `nav` stream and `navigation` event.
- Template: `launchMode="singleTask"` and `enableOnBackInvokedCallback` in the Android manifest; the restoration activity type in `Info.plist`.

## Decisions from review

The questions put with the proposal, as answered at approval:

1. **Android stack.** A stack of plain views in the one activity, not fragments.
2. **Large titles on Android.** Small top app bars now; collapsing medium and large bars come later.
3. **Covered screens.** They don't run `body` while covered: their scopes are held and flushed just before they show again, on pop, on tab switch and at the start of a swipe or predictive back gesture (Navigation stack, Covered screens wait; Back, Revealing a covered screen). Tasks and stores keep running.
4. **Detent binding.** Phase 9.
5. **Badges.** `badge: .count(n)` or `.dot`.
6. **URLs from destinations.** Part of the links slice, with its API proposed then.
7. **Restoration.** The archive is capped at 64 KB, and `restorable` lives in `package:ui/state`.
8. **Large titles on iOS.** UIKit insets the screen's top-level scroll view, confirmed by a spike at the start of slice 1.
9. **Unknown query items** are ignored.
10. **ABI.** `measure_screen`, `vxui_screen_geometry` and the calls into the core are declared in ABI 2.0's first slice.
11. **A screen shown again** learns it through `.onAppear` and `.onDisappear`, driven by the stack.

## Alternatives

| Option | Why not chosen |
|---|---|
| A navigator object found from the environment (`navigate(to: Screen())`, `back()`) | The stack would live in the framework, unseen by tests, links and restoration; actions would need a current view, which async code doesn't have; screens built from values captured at the call couldn't be restored or reloaded |
| Links holding screen closures (`"/tasks/:id"` → `TaskDetail(...)`) | A link would build views from strings, the parameters would arrive untyped, and opening a link would bypass the stores that tabs and stacks are made from |
| A framework `Router` store type with push and pop | Every app's router has its own shape: tabs, sheets, several stacks. The ten lines an app writes are clearer than a generic type with type parameters for each |
| `isPresented: Binding<bool>` for sheets and alerts | Vex has no overloading, so there can be one form; an optional item covers yes-or-no (`enum Sheet { add }`) and content that depends on a value, and restores as data |
| Sheets as Android dialog windows | A second window: no `FLAG_SECURE` from `.sensitive()`, separate insets and keyboard, and a second root for the core |
| Arbitrary views as bar items | They would lose the platforms' bar button looks, spacing, overflow and accessibility; a `Button` or `Menu` description maps to each platform's own |
| Re-running every destination when the path changes | Pushing would rebuild every screen below; the stack reading its own path calls `destination` only for new entries |
| Restoring every `State` by element path, as hot reload does | Element paths and state shapes change between app versions, and a restored screen would show data captured hours ago; routes and chosen cells are small, typed and validated by decoding |

## Language features used

- Generic structs as primitives (`NavigationStack<R>`, `TabView<T>`) and in builder blocks with inference of the element type and enum cases (`Tab("Tasks", value: .tasks)`), checked with the compiler at `VEX_COMMIT`.
- Generic methods in interface extensions over generic interfaces of optionals (`.sheet<T>(item: Binding<T?>)`, V-196), checked.
- Sealed interfaces implemented by structs that implement others (`Button: Primitive, ToolbarItem`), as `Menu` is.
- Derived `Hashable` and `Codable` on enums with values, round-tripped through `vex:json` (checked: `[TasksRoute]` encodes as `["list",{"detail":{"id":3}}]` and decodes equal).
- Typed throws in closure fields (`fn(LinkParams) throws(LinkError) -> D`), `try ... catch` around them, `int.parse`, `Range` with `contains`, `int.max`.
- `Bytes`, `vex:json`, `TaskScope` (V-868) for `Owned` stores released on pop, `os.isDebug`, `Type.declaredAt`.

## Language features missing

For `../VEX/BACKLOG.md`. Nothing in this design works around them.

1. **Enums that can grow (merged at vex-lang 408f16f).** `TitleDisplay`, `ToolbarPlacement`, `SheetDetent`, `ToastDuration`, `LinkError` and `Badge` are `@nonExhaustive`, so an app's `match` on them ends with `_` and a later case breaks no app.
2. **`strings.percentEncode` and `strings.percentDecode` (in progress in vex-lang),** with a choice between a URL component and a full URL. The matcher switches from `vex:http`'s `decodeComponent` to `percentDecode` in its component form when it lands.
3. **Fuzz blocks (queued).** `fuzz "name" { ... }` run by `vex test --fuzz`; at `VEX_COMMIT` a `fuzz` block gives "expected 'fn', 'struct', 'enum' or 'interface', found 'fuzz'". U-610 ships its validation with table tests first; its fuzz item stays open until fuzz blocks land.
4. **Default type arguments.** `struct NavigationStack<R: Hashable = Never>` and an uninhabited `Never`, so the stack with one screen is `NavigationStack(root: Screen())`; at `VEX_COMMIT` a default gives "expected ',' or '>', found '='" and the call writes `NavigationStack<int>(root:)`.

Toolchain, not a gap: `VEX_COMMIT` moves past vex-lang 0009074 (#280, `Codable` value structs inline) before slice 8.

## Differences from the website

The site's [navigation](https://ui.vexlang.org/docs/ui/navigation) and [deep links](https://ui.vexlang.org/docs/platform/deep-links) pages sketch an earlier shape. For the website session to correct:

- **Destinations.** The site's `NavigationLink(destination: fn() => Screen(...))` builds screens from closures; here screens come from route values in a store and a tap calls a store method (`router.push(.detail(id:))`). There is no `NavigationLink`.
- **Navigating from code.** `navigate(to:)`, `back()` and `Navigator.current` with `push`, `pop`, `popToRoot` and `replace` don't exist; they are writes to the path.
- **Titles.** `NavigationStack(title:)` is gone: the root screen sets `.navigationTitle`. `.titleDisplayMode` is `.titleDisplay`.
- **Android stack.** The site says a fragment back stack; this design uses a view stack in the activity, with a platform toolbar.
- **Tabs.** `TabView(selection:)` takes a required binding of the app's tab enum, and each `Tab` has a `value:`; `icon` is an `IconName`, not a string; `badge` is `.count(n)` or `.dot`, not optional text.
- **Toolbars.** No `ToolbarItem(placement:) { view }` wrapper: `.toolbar(.leading) { Button(...) }` takes `Button`s and `Menu`s, not views.
- **Sheets.** `.sheet(isPresented:)` is `.sheet(item:)`; `back()` doesn't dismiss, nil does. On Android a sheet is a bottom sheet layer in the activity's window, not a dialog window.
- **Alerts.** `.alert(title, isPresented:, message:) { AlertAction(...) }` is `.alert(item:) { Dialog(title, message:) { Button(...).role(...) } }`; `confirmationDialog` takes the same `Dialog`.
- **Toasts.** `showToast("...")` is `.toast(item:)` driven by a store value; on Android it is a view of the backend's own in the app's window, not the system `Toast`.
- **Deep links.** `Router(routes: [Route("/tasks/:id") { params in Screen }])` with `params.get` strings and `.onOpenUrl` becomes `Links<D>` in `AppConfig.links`, with typed and bounded parameters, destination values and `onUnknownLink`; there is no `router.open(url)` returning a bool. The launch link shows its screens in the first frame rather than being pushed after the first screen appears. The site's tab example (`url.contains("/settings")`) is replaced by a destination that names the tab.
- **Loader example.** The site's `TaskDetailLoader` keeps a `Loadable` in `State` with `failed(message)`; the state package's `Loadable.failed` holds an `Error`, and details load through a `Keyed` `AsyncCell` in a store.
- **List disclosure indicators** for rows that push are not covered here; they belong to lists (U-521).
