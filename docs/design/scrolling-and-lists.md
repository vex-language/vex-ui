# Scrolling and lists

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-518 to U-525.

Scroll views, grids, dividers and the safe area, and lists whose rows live in recycled native cells. The layout rules for `ScrollView`, `Grid`, `SizeReader` and the safe area are the [layout model](layout.md)'s (sections 2 and 5) and aren't repeated; this doc adds their remaining API, their native side and lists. The shared rules, the ABI changes and the build slices are in [views and styling](views.md).

## U-518 Scroll views

### API

`ScrollView(axes: .vertical, showsIndicators: true) { ... }` as in the layout model, plus:

```swift
pub struct ScrollView: Primitive {
    pub axes: Axes = .vertical
    pub showsIndicators: bool = true
    /// The position of this scroll view, for reading its offset and
    /// scrolling it from actions; nil when nothing needs either.
    pub position: ScrollPosition? = nil
    pub children: [View]

    /// Returns this scroll view hiding the keyboard as [mode] says.
    pub fn dismissesKeyboard(mode: KeyboardDismissMode) -> ScrollView
}

/// Where a scroll view is scrolled to: read in body, changed in actions.
///
/// Kept in a field of the view that owns the scroll view, like a [State],
/// so it lasts across rebuilds.
pub struct ScrollPosition: AnyState {
    /// The offset of the content's top leading corner from the visible
    /// area's, in points; reading it makes the view update as it scrolls.
    pub get offset -> Point

    /// Scrolls until the view keyed [id] is visible, placed by [anchor].
    pub fn scrollTo(id: AnyHashable, anchor: Alignment = .top, animated: bool = true)
    /// Scrolls to the [edge] of the content.
    pub fn scrollToEdge(edge: Edge, animated: bool = true)
}

/// When a scroll view hides the keyboard.
pub enum KeyboardDismissMode { never, onDrag, interactive }
```

```swift
struct Chat: View {
    messages: [Message]
    scroll = ScrollPosition()

    fn body() -> View => ScrollView(position: scroll) {
        Column(spacing: 8) {
            ForEach(messages, id: fn(m) => m.id) { m in Bubble(m) }
        }
    }
    .dismissesKeyboard(.interactive)
    .onChange(of: messages.len) { _, _ in scroll.scrollToEdge(.bottom) }
}
```

- **Scrolling to an item** finds the descendant keyed `id` (by `.id(...)` or a `ForEach` key), takes its frame from layout, which the core already has, works out the offset that places it by `anchor`, clamped to the content, and sends one `scrollTo` command. No platform code finds views.
- **Reading the offset** is opt-in: only views that read `offset` in `body` rebuild while scrolling, and the `scroll` event is switched on only while something reads it. With no reader, a scroll or fling never calls into Vex until it comes to rest; with one, the backend sends at most one `scroll` event per frame, carrying the latest offset, and the readers rebuild once in the next frame. Handling either event runs no handler and allocates nothing.
- **Offsets count from the content's place at rest**, inside the insets, so a scroll view at rest is at `0,0` whatever its insets; `offset` grows as the content moves up and towards the leading edge. In right-to-left layouts, horizontal offsets count from the physical left for now; the lists slice (U-521) brings leading-based offsets.
- **Keyboard avoidance.** A scroll view that reaches the bottom of the safe region adds the keyboard's overlap to its bottom content inset, so content can scroll above the keyboard (layout, section 5). When a text input inside it gains focus and its frame is behind the keyboard, the core scrolls it into view, the field's bottom 16 points above the keyboard, in the same frame as the keyboard's environment change.
- `dismissesKeyboard` defaults to `never`, as both platforms do.

### Platforms

The `scroll` kind exists. New properties and commands:

| Property | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|
| `contentSize` | vector | no | 0x0 | `contentSize` | the size of its single content child, which it measures to that size |
| `contentInset` | insets | no | 0,0,0,0 | `contentInset` and `verticalScrollIndicatorInsets` | `setPadding` with `clipToPadding` off |
| `scrollAxes` | enum: vertical, horizontal, both | no | vertical | bounce and indicators per axis | a platform `ScrollView` (nested scrolling is built into `View`), a `HorizontalScrollView`, or one inside the other for both |
| `showsIndicators` | bool | no | true | `showsVerticalScrollIndicator`, `showsHorizontalScrollIndicator` | `setVerticalScrollBarEnabled`, `setHorizontalScrollBarEnabled` |
| `keyboardDismiss` | enum | no | never | `keyboardDismissMode` | `onDrag` and `interactive` both hide the keyboard when a drag starts, since Android has no interactive dismissal |
| `scrollEnabled` | bool | no | true | `scrollEnabled` | the host stops taking touches, so a drag reaches the views around it |

`command scrollTo` carries the offset (a `vector`) and the animated flag in the record's flags: `setContentOffset:animated:`, and `smoothScrollTo` or `scrollTo`. The `scroll` event (existing) reports the offset in `dx`, `dy`, with phases, at most once per frame. The `scrollEnd` event (new, always on for scroll views) reports the offset where a drag, a fling or an animated scroll comes to rest, which keyboard avoidance and `scrollToEdge` start from; it builds nothing unless the offset is read.

On iOS the frame that follows a keyboard change runs inside the keyboard's animation block, with the keyboard's duration and curve, so the new frames, the bottom inset and the scroll that keeps the focused field in view move with the keyboard and no Vex work runs while it moves.

### Headless

`scroll (ScrollView) contentInset=47,0,336,0 contentSize=390x1480 offset=0,640 on=scroll,scrollEnd 0,0 390x844`. `offset` is printed from the last `scrollTo` or scroll event, unless it is `0,0`, since the headless backend has no scrolling of its own. `tester.scroll(finder, to: Point(...))` moves the offset as a drag does: a `scroll` event while one is switched on, then `scrollEnd`. A `scrollTo` command prints as `command 4 scrollTo 0x640 animated`.

### Accessibility

Native: VoiceOver's three-finger scroll and TalkBack's scroll actions work, and moving the screen reader's focus to an element off screen scrolls it into view on both platforms.

## U-561 Paging and snapping

```swift
/// Where a scroll view or a list comes to rest when a drag ends.
@nonExhaustive
pub enum ScrollSnap: Equatable {
    none
    paging
    children(alignment: SnapAlignment)
}

/// Which part of a child a snapping scroll view lines up with the same part of its visible area.
pub enum SnapAlignment { start, center, end }

extension ScrollView {
    pub fn snap(snap: ScrollSnap) -> ScrollView
    pub fn scrollDisabled(disabled: bool = true) -> ScrollView
}
extension List {
    pub fn snap(snap: ScrollSnap) -> List
    pub fn scrollDisabled(disabled: bool = true) -> List
}
```

`ScrollSnap` is `@nonExhaustive`, so more ways to come to rest can be added later; `SnapAlignment` has every alignment a child has and is exhaustive.

```swift
ScrollView(axes: .horizontal) {
    for card in cards { CardView(card).frame(width: 300) }
}
.snap(.children(alignment: .center))
```

- **Paging.** A page is the viewport's size along the axis, whatever the children's sizes, as UIKit pages, and a drag moves at most one page: the next one for a fling faster than 300 points a second, else the nearest. A scroll view that scrolls both ways pages on both.
- **Snapping to children.** A scroll view's own children are the snap targets, along the axis it stacks them on. The layout works out each child's offset at the alignment, inside the insets and kept within the content, so the content's ends stay reachable, and sends them once per layout that changes them as the `snapOffsets` property. A list snaps to its rows; the platform finds them, since most aren't laid out.
- **No Vex work while scrolling.** Both decisions happen in the host when the finger lifts. iOS sets `targetContentOffset` in `scrollViewWillEndDragging` to the offset nearest the natural end, or the next one on for a fling that would otherwise go back. Android picks the same way, then flings with the velocity that the platform's own fling physics (`OverScroller`) carry exactly to that point, found by a short search, so the content decelerates as a free fling does; a release with no fling flings to the nearest point. A list whose target row's height differed from its estimate aims again once the row is bound.
- **Lists snap from estimates.** A list knows the heights of the rows it has laid out and estimates the rest, so the row edges it snaps to past the bound rows are estimates; a target can shift slightly as rows are bound and their estimates corrected.
- **Right to left.** `start` and `end` are leading and trailing, so on a horizontal axis they flip in right-to-left layouts.
- **Turning dragging off.** `.scrollDisabled()` sends `scrollEnabled=false`: a drag no longer scrolls the view, and on Android reaches the views around it, while `ScrollPosition` still scrolls it. The test backends' `scroll`, a user's drag, leaves it where it is.
- **Headless.** The scroll view's line shows `scrollSnap=` and `snapOffsets=` (points, ascending); a list's line shows `scrollSnap=`.

## U-519 Grids

`Grid(columns: .fixed(2) | .adaptive(minWidth:), spacing:, rowSpacing:, alignment:) { ... }` is built as the layout model specifies, a layout with no native view of its own. Nothing is added to its API.

- **Accessibility.** Children are read in row order, leading to trailing, which is their order in the tree.
- **Headless.** No line of its own; its children print with their frames.
- **Long collections.** `Grid` lays out every child, which suits tens of items. A photo grid of hundreds uses a list with columns, `List { ... }.columns(.adaptive(minWidth: 100))` (U-521), whose cells are recycled.

## U-520 Divider, safe area and reading the size

### API

```swift
/// A hairline separating views: horizontal in a column, vertical in a row.
pub struct Divider: Primitive {}

// Environment
pub get displayScale -> float
```

```swift
Column { Header(); Divider(); Content() }
Row(spacing: 12) { Text("12 items"); Divider().frame(height: 16); Text("3 selected") }
```

- One device pixel thick (`1 / displayScale` points), filling the cross axis of the nearest enclosing `Row` or `Column`, as `Spacer` finds its axis; in the separator colour. Outside a row or column it is horizontal.
- **Safe area.** `.ignoresSafeArea(edges:)` and `.ignoresKeyboard()` are built as the layout model specifies, and `Environment.current().safeArea` reads the insets.
- **Reading the size.** `SizeReader { size in ... }` is built as the layout model specifies.
- `displayScale` is the platform's scale, which layout already receives; the getter lets views draw hairlines of their own.

### Platforms

`Divider` is a layout leaf whose element owns a `container` with the separator background; no new kind. `ignoresSafeArea` and `SizeReader` are layout only.

### Headless

`container (Divider) background=semantic(7) 0,120 390x1` at scale 1. `ignoresSafeArea` shows in frames that reach the window's edges.

### Accessibility

A divider is hidden from assistive technologies.

## U-521 Lists

### API

```swift
/// A scrolling list of rows in recycled native cells: rows from [ForEach]
/// are built only when they are shown, and identified by their keys.
pub struct List: Primitive {
    /// The position of this list, for reading its offset and scrolling it
    /// from actions; nil when nothing needs either.
    pub position: ScrollPosition? = nil
    pub children: [View]

    /// Returns this list laying its rows out in [columns], as a grid.
    pub fn columns(columns: GridColumns) -> List
    /// Returns this list keeping the state of the [count] rows shown most
    /// recently after they scroll away; 0 keeps state only while on screen.
    /// Debug builds stop the program at a negative [count].
    pub fn keepRowState(count: int) -> List
}
```

```swift
List {
    ForEach(tasks, id: fn(t) => t.id) { t in
        TaskRow(task: t)
    }
}

List {
    Section("Pinned") {
        ForEach(pinned, id: fn(n) => n.id) { n in NoteRow(n) }
    }
    Section("All notes") {
        ForEach(notes, id: fn(n) => n.id) { n in NoteRow(n) }
    }
}
.style(.inset)

List {
    ForEach(photos, id: fn(p) => p.id) { p in
        Image.url(p.thumbnail).resizable(mode: .fill).aspectRatio(1).clipShape(.rectangle)
    }
}
.columns(.adaptive(minWidth: 100))
```

- **One form.** A list's children are rows, `ForEach`es and `Section`s. A `ForEach` in a list is not expanded: the list asks it for its count, the key of each item and the row of one item when it is shown, through an interface `ForEach` implements inside the package. Other children are rows that are always built (a few fixed rows, a header). `List` isn't generic, so the static rows and sections need no type arguments.
- **Identity by key.** Each row's identity is its `ForEach` key, never its index; a fixed row's is its position among the fixed rows of its section. Keys are unique within a list, checked in debug builds as for siblings (U-219).
- **Rows** are any views. Each is laid out by the core at the list's content width (less the style's insets) with no height limit, so rows size themselves; a row's tap target is the whole cell when its root has `onTap` (the platform's highlight shows), and controls inside a row keep their own taps.
- **Looks** are the `Style` cases `plain` (rows from edge to edge with separators, headers pinned while their section scrolls; the default on both platforms), `inset` (each section's rows on a rounded card inset from the edges) and `grouped` (sections on cards from edge to edge, on the grouped background), set with `.style(...)` ([views and styling](views.md), Styles). `columns` uses the grid's column rules with the list's width; rows then fill their cell.
- **Position.** `List(position: scroll) { ... }` takes the same `ScrollPosition` as a scroll view. `scrollTo(id:, anchor:)` goes to the row of a key, shown yet or not, and places it by the vertical part of `anchor`, as far as the content allows. `scrollToEdge(.top)` and `.bottom` reach the true ends, whatever the height of the first and last rows; `.leading` and `.trailing` do nothing. A scroll asked for while the new rows are still being compared on a worker isolate waits for them, so a row just added can be scrolled to at once.
- **Offset.** `offset` is opt-in as for a scroll view: each frame of scrolling is reported only while something reads it, a list with a position otherwise reports only where it comes to rest, and one without sends nothing. It is the distance from the content's place at rest: exactly 0 at the top, and approximate further down, since rows above that were never shown count at an estimated height. It can change as rows are measured, without the content moving.

### Recycling

The design separates what a row *is* from where it is *drawn*:

- **Elements by cell.** Each cell the platform makes has an element of its own under the list's, holding the row it shows with its native views. When the platform binds a cell to another row of the same root type, the core updates the cell's elements to the new row's views as any update does, so a cell showing one `TaskRow` that is reused for another receives only the properties that differ: a text and a colour, not new labels. Where the two rows differ in type, the views below the difference are destroyed and created, as for any update. A cell bound again to the row it showed last does no work.
- **State by key.** A row's states belong to its key, not to its cell. When a row scrolls off screen it is *parked*: its `onDisappear` actions run and its tasks are cancelled, but its states are kept by key, so a row scrolled back shows what it showed, in whichever cell it lands. When it is shown again its `onAppear` actions and tasks start again. A rebind never carries one key's states to another: the new row starts from its own kept states, or from its views' initial ones. Parked rows past the 1,000 most recently shown lose their state, least recently shown first; `.keepRowState(500)` changes the number for one list, and `.keepRowState(0)` drops each row's state as it leaves the screen. A key that leaves the data loses its state at once. Rows without state keep nothing, so a list of plain rows costs a key and a height per row.
- **Reuse groups.** Cells are reused only among rows of the same root view type, so a header row and a task row never trade cells. The platform asks the core for a row's group before it dequeues a cell for it.

### Binding cells

Cells are bound when the platform needs them, during its own layout pass, so the core answers synchronously and the cell is never shown blank:

```c
// Called by the backend from its cell callbacks, on the main thread.
uint32_t vxui_list_cell_type(uint32_t list, int32_t section, int32_t item);
double   vxui_list_bind(uint32_t list, uint32_t cell, int32_t section, int32_t item, double width);
void     vxui_list_unbind(uint32_t list, uint32_t cell);
```

1. `vxui_list_cell_type` builds the item's row view (not its elements) and returns its reuse group: a number for its root type.
2. The backend dequeues or creates a cell of that group. A new cell is passed to `vxui_list_bind` as 0: the core gives it an id with a `create` record of kind `listCell`, the first record of the buffer the bind applies, and the backend registers the cell it is binding under that id.
3. `vxui_list_bind` checks the re-entry guard (rule 2 below), then updates the cell's elements to the row, starting from the key's kept states, lays the row out at `width`, writes the cell's records (creates, sets, frames) into a buffer of their own, calls `apply` with it before returning, and returns the row's height. Measuring may call `measure_text` and `measure_control` during it.
4. `vxui_list_unbind` (the cell leaves the screen: `didEndDisplayingCell:`, or `VexListView` recycling the cell) parks the row and leaves the cell's native views as they are for the next bind.

This is the one exception to the contract's "no re-entry" rule, allowed only under three rules, which are part of the ABI 2.0 contract ([platform contract](platform-contract.md), Re-entry guard):

1. **Structural changes after `apply` returns.** UIKit calls cell callbacks synchronously inside `reloadData`, `performBatchUpdates:` and `layoutIfNeeded`, and Android's `VexListView` binds inside its batch updates and layout passes. So a backend never makes those calls while it applies a buffer: it queues each `listUpdate` it decodes and applies the queue at the end of the batch, after the call into the core that produced the buffer has returned (`vxui_frame`, `vxui_attach` or `vxui_list_bind`), outside any core call. On iOS, where the core calls `apply` from inside `vxui_frame`, the host's run loop observer applies the queue right after `vxui_frame` returns and before Core Animation commits; on Android, Kotlin decodes the buffer after `nativeFrame` has returned and applies the queue at the end of its decode loop. Property and frame records inside cells are applied in order as usual; only the calls that make the platform bind cells wait.
2. **A re-entry guard in the core.** The core sets a flag while it is inside `apply`, `measure_text`, `measure_control` or `request_frame`. A `vxui_list_bind` that arrives while it is set stops the program in debug builds, naming the list, the item and the call it interrupted: `vxui_list_bind called during apply: apply listUpdate after apply returns (platform contract, re-entry guard)`. In release builds the bind is deferred and logged to the app's error handler: the call returns the row's last height, or the list's estimate, and the core binds the cell when the interrupted call has returned, sending its height in the next frame's `listUpdate` as a `resize`.
3. **Binding is synchronous layout only.** `vxui_list_bind` runs the row's `body`s and lays it out, and nothing else: it never awaits, runs no task and flushes no frame. The row's `onAppear` actions and tasks are queued and run after the next frame's commit, like any effect. A row that needs data it doesn't have yet (an image from a URL, a record still loading) shows its placeholder in the bind and is updated in a later frame when the data arrives.

A row that changes while bound (new item value, its own state) is updated in the next frame like any element, and a change in its height is sent as the cell's `rowHeight` property, which the platform lays the cell out again at.

### Updating the data

When the list's children change, the core compares the keys of each section with the ones it sent (common prefix and suffix, then the longest increasing subsequence of the middle) and sends one `listUpdate` command: the items removed (old indexes), inserted (new indexes) and moved, as `vxui_list_change` entries in the order both platforms apply batch updates. The first one sends the sections and every section's count, which the platform takes as a reload. The rows of bound cells are rebuilt from the new data in the same frame. The platform animates the changes with its own animations; with Reduce Motion it applies them without.

### Platforms

New native kinds `list` (holding `listCell`s, which the platform creates) and `listCell`:

| | iOS | Android |
|---|---|---|
| list | `UICollectionView` with `UICollectionViewCompositionalLayout`: a list section (`UICollectionLayoutListConfiguration` with appearance `plain`, `insetGrouped` or `grouped`) or, with columns, a grid of `NSCollectionLayoutGroup` rows; a data source of the counts the core sent, applying `listUpdate` in `performBatchUpdates` | `VexListView`, the host's own recycling `ViewGroup` on platform classes ([performance](performance.md), The Android recycler): a linear or, with columns, grid layout by anchor over the counts the core sent, cells tracked by key, applying `listUpdate` as one batch |
| cells | `UICollectionViewListCell` subclass whose content view holds the row's native views, and whose `preferredLayoutAttributesFittingAttributes:` returns the height the core gave | a `VexListCell` that measures to the height the core gave and places children at their frames |
| separators, insets, card corners | the list configuration's, inset to the row's leading text | `VexListView` drawing `separator` lines for `plain`, and the rounded card behind each section for `inset` and `grouped` |
| scrolling to a key | `setContentOffset:animated:` to the item's place in the layout, aimed again as rows on the way take their own heights | `VexListView` scrolling to the index with its `OverScroller`, aimed again once the item is shown |

Properties of `list`: `listStyle` (enum, default `automatic`, plain), `columns` (an encoded `GridColumns`, `none` by default), `contentInset` and `keyboardDismiss` as for `scroll`, `tint`. `command scrollToItem` carries the section and item, and in the record's flags whether it is animated (1) and whether the item goes to the middle (2) or the bottom (4) instead of the top; it waits its turn among the `listUpdate`s. The first item at the top and the last at the bottom are the content's ends. The `scroll` and `scrollEnd` events are those of a scroll view; `scrollEnd` also follows every `scrollToItem` and a change of the rows that moved the offset. Each row's frame inside its cell comes from the core; the cell's own frame from the platform's layout, which the core doesn't send.

### Headless

The headless backend lays the list out itself, as a platform would, at fixed heights from the core's answers, and shows the rows of its visible area, as a real list binds them:

```
list (List) listStyle=inset sections=[2, 40] 0,0 390x844
  listCell #section0 0,0 358x44
    label (NoteRow) "Groceries" 16,12 120x20
  ...
```

Cells print their section and item; only bound cells print. `tester.scroll(finder, to:)` binds and unbinds cells as the visible area moves, so tests can check parking: a row's `State` survives scrolling away and back, its `task` restarts. The view tester's `find` reaches unbound rows by key through `tester.scrollTo(key:, in:)`.

### Tests

On the headless backend, beside the view tests above:

- rows are built only for the visible area and a margin; scrolling binds and unbinds cells, and a cell reused for another key receives only the properties that differ;
- a row's `State` survives scrolling away and back; its `onAppear` runs and its `task` restarts; with `.keepRowState(0)` the state is lost, and past the limit the least recently shown row loses it first;
- `listUpdate` batches for insert, remove, move and resize, compared with the keyed diff, and an app that doesn't apply a delete or move gets the row back;
- `scrollTo` places a row by its anchor, `scrollToEdge(.bottom)` reaches the end of a last row taller than the list, a scroll to a row just added waits for its diff, and `scroll` events are on only while the offset is read;
- **a re-entrant bind**: a test backend that calls `vxui_list_bind` from inside `apply`, as a backend applying `listUpdate` too early would. In a release build the bind is deferred, logged to `AppConfig.onError` and done after `apply` returns, with the row's height in the next frame. In a debug build the program stops with the guard's message; that test is written with `@debugOnly @expectFatal("...")` (merged at vex-lang 408f16f), so the release pass skips it;
- binding never awaits: a row with an `Image.url` shows its placeholder in the bind, and a row's `task` starts only after the next commit.

On iOS and Android the backend tests check that `listUpdate` reaches `performBatchUpdates:` and `VexListView`'s batch only after the core call returns, and that no cell callback reaches the core while the guard is set.

### Measured on Android

On a 120 Hz phone with release builds and 10,000 rows, both apps fling 5 × 40 times:

| | Vex | comparison app |
|---|---|---|
| presents late by 1.5 intervals or more (SurfaceFlinger) | 4 of 12,041 | 84 of 11,900 |
| frames over deadline (gfxinfo) and over 8.33 ms (the app's own timings) | 20 of 12,175 | 3 of 12,021 |

At 60 Hz, 6 of 6,217 presents are late, against 2 of 6,229. At 120 Hz SurfaceFlinger marks about 97% of the list's frames as buffer stuffing: each frame is queued one frame ahead and waits for a buffer, so its gfx timing includes that wait (render thread p50 13.6 ms, against 2.3 ms at 60 Hz) and input reaches the screen one frame later. The platform's own `ListView` shows the same stuffing on this phone. P2's gate stays at 0 frames over budget, and the Android box of U-521 stays open until it is met.

### Accessibility

The list is a collection (Android `CollectionInfo` with row and column counts, iOS the collection view's own). Each cell is one accessibility element combining its row's texts, unless the row holds controls, which stay separate elements. Rows report their position ("3 of 40") on Android; headers are headers.

### Environment

The list reads the tint, for selection. Its styles are drawn by each platform's own list, so unlike forms it doesn't read the theme's spacing and radii or `Environment.platform`.

## U-522 Sections

`Section(title:, footer:) { ... }` (defined with forms, [input](input.md), U-517) inside a `List` becomes one native section:

- **Header and footer.** iOS: supplementary views with `UIListContentConfiguration.headerConfiguration` (`groupedHeaderConfiguration` for inset and grouped lists) and `footerConfiguration`; pinned in `plain` lists. Android: header and footer items of `VexListView`, a `TextView` in the `label` text style; in `plain` lists the list keeps the current section's header pinned at the top.
- An empty title or footer shows none. Custom header views are left out of 1.0.
- **Rows outside sections** form one section without a header.
- **Headless.** `listHeader "Pinned"` and `listFooter "…"` lines before and after a section's cells.
- **Accessibility.** Headers have the header trait and role, so screen-reader users can move between sections.

## U-523 Swipe actions, delete and reorder

### API

```swift
pub extension View {
    /// Returns this list row with [actions] revealed by swiping from [edge].
    fn swipeActions(edge: HorizontalEdge = .trailing, fullSwipe: bool = true, actions: [SwipeAction]) -> View
}

/// A button revealed by swiping a list row.
pub struct SwipeAction {
    pub title: string
    pub icon: IconName? = nil
    pub action: async fn() throws

    /// Returns this action with [role]; a destructive one is red and removes
    /// the row as it runs.
    pub fn role(role: ButtonRole) -> SwipeAction
    /// Returns this action drawn in [color].
    pub fn tint(color: Color) -> SwipeAction
}

/// The leading or trailing side.
pub enum HorizontalEdge { leading, trailing }

pub extension ForEach {
    /// Returns these rows deletable by the user, calling [action] with the
    /// keys of the rows deleted.
    fn onDelete(action: fn([K])) -> ForEach<T, K>
    /// Returns these rows movable by the user, calling [action] with the key
    /// of the row moved and its new index.
    fn onMove(action: fn(K, int)) -> ForEach<T, K>
}
```

```swift
ForEach(tasks, id: fn(t) => t.id) { t in
    TaskRow(task: t)
        .swipeActions {
            SwipeAction("Delete", icon: .trash) { remove(t) }.role(.destructive)
            SwipeAction("Pin", icon: .pin) { pin(t) }.tint(.warning)
        }
        .swipeActions(edge: .leading) {
            SwipeAction("Done", icon: .check) { complete(t) }.tint(.success)
        }
}
.onDelete { keys in model.remove(keys) }
.onMove { key, index in model.move(key, to: index) }
```

- Swipe actions are a modifier on the row view, read by the list when it binds the row; elsewhere they do nothing (a debug-build warning names the view).
- `fullSwipe` runs the first action when the row is swiped all the way, as both platforms allow.
- **Delete and move** belong to the data, so they are on `ForEach`: `onDelete` adds the platform's delete (a red "Delete" swipe action when the row has no trailing actions, and the delete control in edit mode); `onMove` adds the reorder handle in edit mode and long-press dragging. The list shows the change at once; the app updates its data in the action, and when it doesn't, the next frame's `listUpdate` moves the row back.
- `HorizontalEdge` is new because `Edge` includes top and bottom.

### Platforms

| | iOS | Android |
|---|---|---|
| swipe actions | `leadingSwipeActionsConfigurationProvider` and `trailing…` returning `UIContextualAction`s read from the cell's `swipeActions` property | the host's gesture layer on `VexListView`'s cells, revealing the actions' buttons behind the row and running the tapped one |
| delete | a destructive `UIContextualAction`; the `delete` cell accessory in edit mode | the same swipe handling; a delete button accessory in edit mode |
| move | `reorderingHandlers` on the data source, the `reorder` accessory in edit mode | the host's own reorder on the platform's drag events (`startDragAndDrop`, `OnDragListener`), started by the handle in edit mode or a long press, scrolling the list near its edges |

New `listCell` properties: `swipeActions` (bytes: each action's edge, title, icon, colour, role, and the full-swipe flag), `deletable`, `movable` (bool). Events: `swipeAction` (the cell, the action's index in `serial`), `listEdit` (the list: a delete with the section and item in `start` and `end`, or a move with the old and new index paths).

### Headless

`listCell swipeActions=[trailing: Delete !, Pin; leading: Done] deletable=true movable=true on=swipeAction`. `tester.swipe(finder, action: "Delete")`, `tester.delete(finder)` and `tester.move(finder, to: 3)` send the events.

### Accessibility

Swipe actions, delete and move are offered as custom actions of the row on both platforms (iOS `accessibilityCustomActions`, Android `AccessibilityNodeInfo.AccessibilityAction`), so they need no swipe.

## U-524 Pull to refresh and loading more

### API

```swift
pub extension View {
    /// Returns this list or scroll view refreshed by pulling it down, which
    /// shows a spinner until [action] returns.
    fn refreshable(action: async fn() throws) -> View
}

pub extension ForEach {
    /// Returns these rows running [action] when a row within [threshold] of
    /// the last one is shown, for loading the next page.
    fn onReachEnd(threshold: int = 5, action: async fn() throws) -> ForEach<T, K>
}
```

```swift
List {
    ForEach(feed.items, id: fn(i) => i.id) { i in FeedRow(i) }
        .onReachEnd { await feed.loadMore() }
    if feed.loading {
        Progress().frame(height: 44).fill(axes: .horizontal)
    }
}
.refreshable { await feed.reload() }
```

- `refreshable` applies to the nearest `List` or `ScrollView` it wraps. The action runs as a task of the list's element; the spinner hides when it returns or throws (the error goes to the app's error handler, as for any action).
- `onReachEnd` runs once per data length: it runs again only after the items have grown, so a slow load isn't started twice and an empty last page stops it. It is the core's work, from the rows it binds; the platform does nothing for it.

### Platforms

`refreshable` (bool) on `scroll` and `list` switches on the `refresh` event: iOS a `UIRefreshControl` (`tintColor` the tint), Android a refresh view of the host's own around the scroll view or list, taking the overscroll through nested scrolling and showing a platform `ProgressBar` in the tint. When the action ends the core sends `command endRefreshing`: `endRefreshing`, and the host's view hiding its spinner.

### Headless

`list (List) refreshable=true refreshing=true on=refresh`, `refreshing` printed while the action runs. `tester.refresh(finder)` sends the event; `settle()` waits for the action.

### Accessibility

Pull to refresh is offered as an action on the list on iOS (the refresh control is an accessible element) and through the scroll-up action at the top on Android.

## U-525 Selection and edit mode

### API

```swift
pub struct List {
    // ...

    /// Returns this list where tapping a row selects it, holding the key of
    /// the selected row in [binding], nil for none.
    pub fn selection<K: Hashable>(binding: Binding<K?>) -> List
    /// Returns this list where rows are selected and deselected in edit
    /// mode, holding the keys selected in [binding].
    pub fn multiSelection<K: Hashable>(binding: Binding<Set<K>>) -> List
    /// Returns this list in edit mode while [binding] is true: showing
    /// delete and reorder controls, and selection marks with [multiSelection].
    pub fn editing(binding: Binding<bool>) -> List
}
```

```swift
struct Inbox: View {
    selected = State(Set<int>())
    editing = State(false)

    fn body() -> View => Column {
        Button(if editing.value { "Done" } else { "Select" }) { editing.value = !editing.value }
        List {
            ForEach(mail, id: fn(m) => m.id) { m in MailRow(m) }
                .onDelete { ids in archive(ids) }
        }
        .multiSelection(selected)
        .editing(editing)
    }
}
```

- Keys are the `ForEach` keys; a binding of another key type matches no row, with a debug-build warning. The type check is `as? K` on each key.
- **Single selection** marks the tapped row selected (the platform's selected background) and writes its key. **Multiple selection** works in edit mode: each row shows the platform's check mark control, and a tap toggles it. Outside edit mode a multi-selection list's rows take taps as usual.
- **Edit mode** shows delete controls for rows of a `ForEach` with `onDelete`, reorder handles for one with `onMove`, and check marks with `multiSelection`; swipe actions are off while editing, as on both platforms. The navigation bar's Edit button (U-606) will set the same binding.

### Platforms

| | iOS | Android |
|---|---|---|
| selection | `allowsSelection`, `selectItemAtIndexPath:animated:scrollPosition:` from the binding; `didSelectItemAtIndexPath:` sends `cellSelect` | the cell's activated state (`setActivated`) drawn by the row background; a click sends `cellSelect` |
| multiple selection | `allowsMultipleSelectionDuringEditing`, the `multiselect` cell accessory | an `android.widget.CheckBox` accessory the backend adds to each cell in edit mode |
| edit mode | `editing` on the collection view and cells, with `delete` and `reorder` accessories | the backend adds the delete and drag handle accessories to each cell |

Properties: `selectionMode` (enum: none, single, multiple), `editing` (bool) on `list`; `selected` (bool) on `listCell`. `cellSelect` (new event) carries the cell; the core maps it to the key and writes the binding, then sends `selected` for the cells whose state changed.

### Headless

`list (List) editing=true selectionMode=multiple`, `listCell selected=true`. `tester.tap(finder)` on a row selects it.

### Accessibility

Selected rows are announced as selected (iOS `UIAccessibilityTraitSelected`, Android `isSelected` with the collection item's selection state). Edit-mode controls are labelled by each platform ("Delete Groceries", "Reorder Groceries").

## Parity

Every capability the leading cross-platform framework offers for scroll views, grids, dividers, safe areas and size reading, compared by what an app can do rather than by name. Lists are audited with U-521. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Scroll view

| Capability | Status | Notes |
|---|---|---|
| Vertical, horizontal, both axes; indicators | have | |
| The platform's bounce, fling and edge effects | have | |
| Scrolling to an item or an edge; reading the offset | have | `ScrollPosition` |
| Scrolling to an offset | missing U-562 | `setContentOffset`, `smoothScrollTo` |
| Turning scrolling off | have | `.scrollDisabled()`; `isScrollEnabled` on iOS; on Android the host stops taking touches |
| Content kept at the end as it grows (chat) | missing U-562 | the offset from the end kept on content size changes, on both |
| Scroll phases: dragging, decelerating, idle | missing U-562 | the `scroll` event's phases already exist |
| Keeping the offset across rebuilds and tab switches | missing U-562 | stored by element path, as state transplant does |
| Content drawn outside the bounds | missing U-562 | `clipsToBounds = false`, `setClipChildren(false)` |
| Paging, page by page | have | `.snap(.paging)`; `isPagingEnabled` on iOS; on Android a fling aimed at the next page |
| Snapping to children, with alignment (start, centre, end) | have | `.snap(.children(alignment:))`; `targetContentOffset` on iOS; on Android a fling aimed at the snap point |
| Pages narrower than the view (a carousel showing its neighbours) | have | children narrower than the view, snapped by `.center` |
| Paging and snapping in a list | have | `List.snap`, on its rows |
| The current page, and a callback when it changes | have | `ScrollPosition.offset` divided by the page's size, read where needed |
| Turning paging off without a rebuild of the content | have | `.snap(.none)` sends one property |
| Snapping to children nested in a row inside the scroll view | infeasible as such | snap targets are the scroll view's own children, so the cards go straight in the scroll view, which stacks them itself |
| A wheel of fixed-height items with a magnifier and 3D curve | planned | the wheel picker style covers choosing a value; a free-form wheel needs a drawn view |
| Pinch zoom and pan of the content | missing U-563 | `UIScrollView` zoom scales; a `ScaleGestureDetector` and a matrix in the host on Android |
| Headers pinned while scrolling | missing U-564 | the header's frame moved with the offset, in the host |
| Collapsing bars | planned U-602 | navigation bars |
| Mixing lists, grids and pinned headers in one scroll | planned U-521, U-522 | lists with sections |
| Pull to refresh | missing U-565 | `UIRefreshControl`; the refresh view U-524 builds for lists on Android |
| Dismissing the keyboard while scrolling | have | |
| Indicators always shown | infeasible | iOS has no setting; only a brief flash |
| A sheet that scrolls and drags | planned U-604 | |

### Grid

| Capability | Status | Notes |
|---|---|---|
| Fixed and adaptive columns, spacing, alignment | have | |
| Cell aspect ratio | have | `aspectRatio` on the cell |
| Columns of different widths (fixed, flexible, fitting content), cells spanning columns | missing U-567 | layout in the core |
| Hundreds of cells, recycled | planned U-521 | `List.columns` |

### Divider, safe area, size

| Capability | Status | Notes |
|---|---|---|
| Hairline divider on either axis; insets | have | `padding` for insets |
| Divider colour and thickness | missing U-568 | |
| Safe area insets kept or ignored per edge; keyboard overlap | have | |
| Reading the offered size | have | `SizeReader` |

## Language features used

- Generic methods on a struct taking bindings of a type parameter and of sets of one (`.multiSelection<K: Hashable>(binding: Binding<Set<K>>)`), with `as? K` on `AnyHashable` keys; checked with the compiler at `VEX_COMMIT`.
- Methods added to a generic struct from an extension (`extension ForEach`), returning the same generic type.
- `AnyHashable` keys from any `Hashable` value at the call (`scrollTo(id: message.id)`), V-198.
- `AnyState` for `ScrollPosition`, so its storage moves across rebuilds as `State`'s does (V-199).
- Builder blocks of `SwipeAction`s; `Set` values.

## Language features missing

- **Enums that can grow** (merged at vex-lang 408f16f, `@nonExhaustive`; [views and styling](views.md)): `KeyboardDismissMode` and `HorizontalEdge` take it when they are built.
- **A fatal error expected in debug builds only (merged at vex-lang 408f16f):** `@debugOnly` before a test skips it in `vex test --release`, so `@debugOnly @expectFatal("...")` tests a debug-build stop, such as the re-entry guard's.
