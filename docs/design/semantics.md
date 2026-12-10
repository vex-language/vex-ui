# Semantics and accessibility

Status: approved with changes (2026-12-10). PF3 (framework foundation F3); U-810, U-811, U-818 (accessibility values), U-909's environment value, U-537, U-1306. Build: the M3 subset by Dec 18, the rest in M3d by Jan 16.

What assistive technologies read and do with a Vex UI screen: labels, hints, values, roles and states; actions and custom actions; grouping, combining and hiding; reading and focus order; live regions and announcements; headings and landmarks; adjustable controls; and the user's settings an app must follow (text size, Reduce Motion, transparency, contrast, bold text) and the minimum touch target. It maps each onto `UIAccessibility` and onto `AccessibilityNodeInfo` with `View.AccessibilityDelegate` (no AndroidX), and says how tests read it. The per-view defaults stay in [views](views.md) (Accessibility defaults) and each view's doc.

## Goals

- **The native view is the node.** Vex UI draws with real UIKit and Android views, so each platform already has an accessibility tree: the views. Semantics are properties the core sets on those views, not a second tree kept in Vex and mirrored natively. With no screen reader running the cost is the strings in the properties and nothing per frame.
- **Right by default.** Every built-in view is labelled, has its role and value, and scales its text with no modifier ([views](views.md)). Modifiers exist for the app's own composed views and for overrides.
- **One element per idea.** A row of an icon and two texts is one element ("Invoice 42, due tomorrow"), not three stops, when the app says so or when it's a button or a list row.
- **The same on both platforms.** Each modifier has one meaning; the backends map it to what each screen reader expects (VoiceOver, TalkBack, Voice Control, Switch Control, Full Keyboard Access, Switch Access).
- **Testable without a phone.** The headless backend prints the tree as a screen reader sees it, and tests assert on it.

## API

New public API, for approval. Modifiers on `View`, named with the `accessibility` prefix so they group in completion and say what they're for. Every one folds into the host native view when the view has one, and gives a layout-only view (`Column`, `Row`) a container otherwise, as a background does ([layout](layout.md)).

```swift
extension View {
    /// Returns this view read as [text] instead of its own label.
    fn accessibilityLabel(text: string) -> View
    /// Returns this view with [text] read after a pause, saying what using it does.
    fn accessibilityHint(text: string) -> View
    /// Returns this view with [text] as its current value.
    fn accessibilityValue(text: string) -> View
    /// Returns this view announced as a [role].
    fn accessibilityRole(role: AccessibilityRole) -> View
    /// Returns this view announced as a heading, which screen readers can jump between.
    fn accessibilityHeading(on: bool = true) -> View
    /// Returns this view with the states given; nil leaves a state as the view sets it.
    fn accessibilityState(selected: bool? = nil, checked: CheckState? = nil, expanded: bool? = nil,
                          busy: bool? = nil, required: bool? = nil, invalid: bool? = nil) -> View
    /// Returns this view hidden from assistive technologies, with everything in it, when [on].
    fn accessibilityHidden(on: bool = true) -> View
    /// Returns this view and everything in it read as one element.
    fn accessibilityCombine(mode: CombineMode = .merge) -> View
    /// Returns this view grouping its elements as a [container].
    fn accessibilityContainer(container: AccessibilityContainer) -> View
    /// Returns this view read before (higher) or after (lower) its siblings in the nearest container.
    fn accessibilityOrder(priority: float) -> View
    /// Returns this view running [action] for the standard [kind].
    fn accessibilityAction(kind: AccessibilityActionKind, action: async fn() throws) -> View
    /// Returns this view offering [name] in the actions menu, running [action].
    fn accessibilityCustomAction(name: string, icon: IconName? = nil, action: async fn() throws) -> View
    /// Returns this view adjustable by swiping up and down, reading [value].
    fn accessibilityAdjustable(value: string, increment: fn(), decrement: fn()) -> View
    /// Returns this view announcing its label whenever it changes.
    fn accessibilityLiveRegion(politeness: Politeness = .polite) -> View
    /// Returns this view taking the screen reader's focus while [binding] equals [value].
    fn accessibilityFocused<T: Hashable>(binding: Binding<T?>, equals value: T) -> View
}

/// What a view is, as assistive technologies announce it.
pub enum AccessibilityRole {
    none, text, button, link, image, textField, searchField, toggle, checkbox, radio,
    adjustable, tab, tabBar, list, listItem, menu, menuItem, progress, alert, dialog,
    status, timer, keyboardKey, dragHandle
}
pub enum CheckState { unchecked, checked, mixed }
/// How the views in a combined view are read.
pub enum CombineMode {
    /// One element whose label joins its children's labels, values and roles in order.
    merge
    /// One element with only the label, value and role given on this view.
    replace
    /// No combining: the children stay separate elements, even where the view would combine by default.
    none
}
pub enum AccessibilityContainer { group, list, landmark, tabBar, table }
pub enum AccessibilityActionKind { activate, escape, magicTap, longPress, scrollForward, scrollBackward, dismiss, expand, collapse, copy, paste }
pub enum Politeness { polite, assertive }

/// Speaks [message] with the screen reader, if one is running, after what it is saying now ([.polite]) or at once.
pub fn announce(message: string, politeness: Politeness = .polite)
```

`accessibilityFocused` needs generic methods in interface extensions (V-196), as `.focused` does; until then it takes `Binding<bool>`.

### Environment values

Read through `Environment.current()` like the others ([environment](environment.md)), each a reader of one value:

| Getter | Type | iOS | Android |
|---|---|---|---|
| `textScale` | float (have) | `UIContentSizeCategory` through `UIFontMetrics` | `Configuration.fontScale` (non-linear from API 34, through `TypedValue.applyDimension`) |
| `reduceMotion` | bool | `UIAccessibilityIsReduceMotionEnabled` | `ValueAnimator.areAnimatorsEnabled()` false, or `Settings.Global.TRANSITION_ANIMATION_SCALE` 0 |
| `reduceTransparency` | bool | `UIAccessibilityIsReduceTransparencyEnabled` | false (no such setting) |
| `contrast` | enum `standard`, `increased` | `UITraitCollection.accessibilityContrast` | `UiModeManager.getContrast()` (API 34) above 0, else standard |
| `boldText` | bool | `UIAccessibilityIsBoldTextEnabled` | `Configuration.fontWeightAdjustment` > 0 (API 31) |
| `differentiateWithoutColor` | bool | `UIAccessibilityShouldDifferentiateWithoutColor` | false |
| `invertColors` | bool | `UIAccessibilityIsInvertColorsEnabled` | `Settings.Secure accessibility_display_inversion_enabled` |
| `screenReader` | bool | `UIAccessibilityIsVoiceOverRunning` | `AccessibilityManager.isTouchExplorationEnabled` |
| `switchControl` | bool | `UIAccessibilityIsSwitchControlRunning` | an enabled service with `FEEDBACK_GENERIC` and no touch exploration, else false |

All but `textScale` and `contrast` are bits in the environment record's `flags` (the iOS host already reports four of them, [iOS layer](ios.md)), so adding them is a minor ABI change, not the struct change risk R7 warns about. Each change arrives through the platform's notification (`UIAccessibility…StatusDidChangeNotification`; `AccessibilityManager.addAccessibilityStateChangeListener`, `addTouchExplorationStateChangeListener`, a `ContentObserver` on the settings; `onConfigurationChanged` for scale and weight).

How the framework itself follows them:

- **Text size.** Every font already scales ([text and styling](text-and-styling.md)); U-537 adds `.textScaleLimit(max: float)` for a view and its subtree, clamped in the core before the size is sent. Layout follows because controls are measured with scaled fonts. The live Dynamic Type bug (P0.15) is fixed in S1.
- **Bold text.** iOS applies it to system fonts itself; custom fonts get the next weight up from the core when `boldText` is on. Android applies `fontWeightAdjustment` to the system font; the core adds it to custom font weights.
- **Reduce Motion.** F1's animations replace movement with a cross-fade or nothing; F2's settles are instant; built-in views already follow it (images, the code field). The environment value is for app logic.
- **Reduce transparency, contrast.** Blur and materials fall back to opaque fills; semantic colours resolve to the platform's increased-contrast variants themselves. App colours get an increased-contrast variant through F4's style values (`Color.adaptive(..., increasedContrast:)`), not here.

### Minimum touch targets

Views with a tap, press, long press or a standard action take touches in an area grown to 44 by 44 points (iOS) or 48 by 48 dp (Android) around their frame, without changing layout, as buttons and controls already do ([views](views.md)); F2's hit testing implements it for every gesture view, clipped where it would overlap a sibling's area. U-811's check flags interactive views whose grown area is still smaller (crowded siblings), in tests and in debug builds.

## Rules

- **Labels.** A view's label is, in order: `.accessibilityLabel`; the built-in view's own (a button's title, a field's placeholder, an image's `label`); for a combined view, its children's spoken parts joined with ", " (the join the core already does for content buttons, `spokenParts` in render.vx). An empty label on an element that's interactive is a U-811 finding.
- **Combine.** `.merge` makes the view one element: iOS `isAccessibilityElement = YES` on its container with the joined label, the children's traits folded (a button child makes it a button; a toggle child gives it the toggle's value and activation); Android the container `setScreenReaderFocusable(true)` with the joined `contentDescription` and children `IMPORTANT_FOR_ACCESSIBILITY_NO`. Actions of children (their taps, custom actions) become actions of the combined element, the first tap as `activate`. `.replace` reads only what's set on the view. List rows and content buttons combine by default ([views](views.md)).
- **Tappable containers.** A container with a tap, long press or tap gesture ([gestures](gestures.md)) and no interactive descendants combines by default: one element with the button role and its children's labels joined, its tap as `activate`, so a tappable card is read as one button. With interactive descendants (a button, a toggle, a field, another tappable view inside) it acts as a container instead (`group`): its children stay separate elements, and its own tap is offered as a custom action, named by its label, on each of them. `.accessibilityCombine(.none)` opts out of the default; `.merge` or `.replace` force combining.
- **Hidden** removes the view and its subtree: `accessibilityElementsHidden` on iOS, `IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS` on Android. Decorative images and icons without a label are hidden already.
- **Containers** group elements so screen readers move by group: iOS `accessibilityContainerType` (`semanticGroup`, `list`, `landmark`, `dataTable`), Android `setAccessibilityPaneTitle` for landmarks (a pane announced when it appears) and `CollectionInfo` for lists and tables.
- **Order.** The default reading order is the layout order: top to bottom, leading to trailing, which both platforms derive from the native frames. `.accessibilityOrder` changes it within the nearest container: iOS sets the container's `accessibilityElements` to its children sorted by priority, Android chains `setAccessibilityTraversalBefore` and `setAccessibilityTraversalAfter` between the sorted siblings. Keyboard focus order (Full Keyboard Access, hardware keyboards, U-556) follows the same order.
- **Focus.** `.accessibilityFocused` moves the screen reader's cursor: iOS posts `UIAccessibilityLayoutChangedNotification` with the view; Android `performAccessibilityAction(ACTION_ACCESSIBILITY_FOCUS)`. A pushed screen focuses its first heading, else its first element, as each platform does; a dismissed sheet returns focus to what opened it.
- **Live regions and announcements.** `.accessibilityLiveRegion` on Android is `setAccessibilityLiveRegion(POLITE or ASSERTIVE)`; iOS has no live regions, so the backend posts `UIAccessibilityAnnouncementNotification` with the new label when the label changes after the view appeared, with `UIAccessibilitySpeechAttributeAnnouncementPriority` (iOS 17) `default` or `high`. `announce` uses the same announcement on iOS; on Android, where `announceForAccessibility` is deprecated from API 36, the host keeps one hidden zero-size live-region view on the root and sets its text, which TalkBack reads on every level from 29.
- **Headings** set `UIAccessibilityTraitHeader` and `setAccessibilityHeading(true)` (API 28). Heading levels have no native meaning in either platform's views, so there is no `level`.
- **Adjustable** sets `UIAccessibilityTraitAdjustable` with `accessibilityIncrement` and `accessibilityDecrement`; Android `ACTION_SCROLL_FORWARD` and `ACTION_SCROLL_BACKWARD` with `RangeInfo` when the view gives a range, and `stateDescription` for the spoken value (API 30; `contentDescription` suffix before).
- **Actions.** Standard kinds map to the platform's: `activate` (`accessibilityActivate`; `ACTION_CLICK`), `escape` (`accessibilityPerformEscape`; system back reaches `.onBack`), `magicTap` (`accessibilityPerformMagicTap`; none on Android, offered as a custom action), `longPress` (`ACTION_LONG_CLICK`; a custom action on iOS), `scrollForward`, `scrollBackward`, `dismiss` (`ACTION_DISMISS`), `expand`, `collapse` (`ACTION_EXPAND`, `ACTION_COLLAPSE`; `expanded` state on iOS 18), `copy`, `paste`. Custom actions are `UIAccessibilityCustomAction`s (with `image` for icons) and `AccessibilityNodeInfo.AccessibilityAction`s with ids from `View.generateViewId()` kept per view. All of them come back as the `accessibilityAction` event with the action's index in `serial` ([event model](events.md)).
- **Gestures get alternatives.** A view whose only way in is a gesture from [gestures](gestures.md) (a double tap, a swipe, a dismissible, a drag handle) must offer an action too: `.onTap(count: 2)` and `.dismissible` add custom actions named by the app (`dismissible` uses its background's label), drag handles get `dragHandle` and `scrollForward`/`scrollBackward`; U-811 flags a gesture with no action.

## The native mapping

Properties are set on the host native view of the element; iOS sets `UIAccessibility` properties directly on the `UIView` (UIKit's controls fill traits only while VoiceOver runs, so the backend sets them itself, as it does today); Android uses one shared `View.AccessibilityDelegate`, `SemanticsDelegate`, which reads the view's semantics state in `onInitializeAccessibilityNodeInfo` and `performAccessibilityAction`, replacing today's `TestIdDelegate` and carrying the test id beside the rest.

| Semantics | iOS (`UIAccessibility`) | Android (`AccessibilityNodeInfo`, delegate) |
|---|---|---|
| label | `accessibilityLabel` | `contentDescription`, or the text for text views |
| hint | `accessibilityHint` | `info.setHintText` (API 26) |
| value | `accessibilityValue` | `stateDescription` (API 30); text in `contentDescription` before |
| role | `accessibilityTraits` (button, link, image, staticText, searchField, adjustable, tabBar, header, keyboardKey, updatesFrequently for timer), `accessibilityRespondsToUserInteraction` | `className` (`android.widget.Button`, `CheckBox`, `RadioButton`, `Switch`, `EditText`, `SeekBar`, `ProgressBar`, `TabWidget`, `ListView`), `roleDescription` via `info.extras` "AccessibilityNodeInfo.roleDescription" for others |
| selected, checked, mixed | `UIAccessibilityTraitSelected`, value "checked"/"mixed" | `isSelected`, `isCheckable` and `setChecked` (`CHECKED_STATE_PARTIAL` from API 36, `stateDescription` "partially checked" before) |
| expanded | `accessibilityExpandedStatus` (iOS 18) | `ACTION_EXPAND`/`ACTION_COLLAPSE` presence |
| busy | `UIAccessibilityTraitUpdatesFrequently` and value "busy" | `stateDescription` "busy" |
| required, invalid | appended to the value ("required", "invalid") | `setContentInvalid(true)`, `setError(text)`; required via `stateDescription` |
| disabled | `UIAccessibilityTraitNotEnabled` from `enabled` (have) | `isEnabled` (have) |
| hidden | `accessibilityElementsHidden` | `importantForAccessibility` |
| combine | `isAccessibilityElement` on the container | `screenReaderFocusable`, children not important |
| container | `accessibilityContainerType` | `accessibilityPaneTitle`, `CollectionInfo` |
| order | container's `accessibilityElements` | `accessibilityTraversalBefore`/`After` |
| heading | `UIAccessibilityTraitHeader` | `setHeading(true)` |
| adjustable | trait and increment/decrement | scroll actions, `RangeInfo` |
| actions | `accessibilityCustomActions`, `accessibilityActivate`… | `addAction` with standard and custom ids |
| live region | announcement on change | `accessibilityLiveRegion` |
| announce | `UIAccessibilityAnnouncementNotification` | the root's live-region view |
| focus | `UIAccessibilityLayoutChangedNotification` | `ACTION_ACCESSIBILITY_FOCUS` |
| test id | `accessibilityIdentifier` (have) | `viewIdResourceName` through the delegate (have) |

Lists keep their recycler's own mapping (`CollectionInfo`, `CollectionItemInfo`, off-screen focus scrolling) from [performance](performance.md), section 5.

## Custom painting: virtual elements

A canvas from PF6 (the painting design, `docs/painting`, in review) is one native view drawing many things (chart bars, timeline markers, a map of seats). Screen readers need each of those as an element, so a canvas exposes virtual elements: accessibility objects with no view of their own.

```swift
extension Canvas {
    /// Returns this canvas read as [elements] instead of as one image; the
    /// block runs only while a screen reader, a test or a driver reads the tree.
    pub fn accessibilityElements(elements: fn() -> [AccessibilityElement]) -> Canvas
}

/// An element of a canvas for assistive technologies, at [frame] in the canvas.
pub struct AccessibilityElement {
    pub let key: string                 // stable across rebuilds, so focus stays on it
    pub let frame: Rect
    pub let label: string
    pub let value: string = ""
    pub let hint: string = ""
    pub let role: AccessibilityRole = .none
    pub let heading: bool = false

    /// Returns this element running [action] for the standard [kind].
    pub fn action(kind: AccessibilityActionKind, action: async fn() throws) -> AccessibilityElement
    /// Returns this element offering [name] in the actions menu.
    pub fn customAction(name: string, action: async fn() throws) -> AccessibilityElement
    /// Returns this element adjustable by swiping up and down.
    pub fn adjustable(increment: fn(), decrement: fn()) -> AccessibilityElement
}
```

```swift
Canvas { ctx in drawTimeline(ctx, events, scale.value) }
    .accessibilityElements {
        events.map({ e in
            AccessibilityElement(key: e.id, frame: markerFrame(e, scale.value),
                                 label: "{e.title}, {e.year}", role: .button)
                .action(.activate) { open(e) }
        })
    }
```

- **Order** is the list's order; elements are read inside the canvas's place in its container.
- **iOS.** The canvas view returns an `accessibilityElements` array of `VXUICanvasElement`s, a `UIAccessibilityElement` subclass with `accessibilityFrameInContainerSpace`, label, value, hint, traits, `accessibilityCustomActions`, and `accessibilityActivate`, `accessibilityIncrement` and `accessibilityDecrement` that send the action event. Objects are reused by `key`; when the set changes the backend posts `UIAccessibilityLayoutChangedNotification` with the focused element if it still exists.
- **Android.** The canvas view returns our own `CanvasNodeProvider`, an `AccessibilityNodeProvider` on platform API only (no AndroidX helper): `createAccessibilityNodeInfo` builds the host node with `addChild(view, virtualId)` and each virtual node with `setSource(view, virtualId)`, `setParent`, `setBoundsInParent` and screen bounds from the view's location, text, class name and actions; `performAction` handles accessibility focus (`ACTION_ACCESSIBILITY_FOCUS`, `ACTION_CLEAR_ACCESSIBILITY_FOCUS`, drawing nothing, as the framework draws no focus ring) and sends the others as events; `dispatchHoverEvent` on the canvas maps explore-by-touch to the element under the finger and sends `TYPE_VIEW_HOVER_ENTER` and `EXIT` through `sendAccessibilityEventUnchecked`. Virtual ids are indices into the current list, remapped by `key` on each change, after which the provider sends `TYPE_WINDOW_CONTENT_CHANGED` with `CONTENT_CHANGE_TYPE_SUBTREE`.
- **ABI.** A bytes property `accessibilityElements` on the canvas kind (each element's key, frame, strings, role, heading flag and action list); the `accessibilityAction` event carries the element's index in `start` and the action's in `serial`.
- **Cost.** The block runs in `body` only while `screenReader` is on or a test or driver asks for the tree; otherwise the canvas sends nothing beyond its own label. With a screen reader on, the elements are re-encoded only when the block's result changes.

## Test ids beside semantics

`.testId` (#206) stays the only way tests and drivers identify a view: `accessibilityIdentifier` on iOS (idb's `AXUniqueId`), `viewIdResourceName` on Android (uiautomator's `resource-id`). No screen reader reads either, so a test id never changes what users hear and a label is never used as an identity (labels are translated). Combining hides the children's native elements from accessibility clients, idb and uiautomator included; so a test id inside a combined view is reported in a debug build ("testId 'due' is inside a combined row; put it on the row"), and the headless tester still finds it, since it searches the element tree.

## Call sites

A labelled code field, its error announced:

```swift
Column(spacing: 12) {
    Text("Enter the code we sent").font(.title).accessibilityHeading()
    OneTimeCodeField(code: code, length: 6) { c in await verify(c) }
        .error(failed.value)
        .accessibilityLabel("Code from your text message")
        .accessibilityHint("Six digits")
    if failed.value {
        Text("That code didn't work. Try again.")
            .foregroundColor(.error)
            .accessibilityLiveRegion(.assertive)
    }
}
```

VoiceOver: "Enter the code we sent, heading", then "Code from your text message, text field, 6 digits, 3 entered", and on failure "That code didn't work. Try again." spoken at once, without the user moving to it. The same with a one-off message: `announce("Code sent again")` from the resend button's action.

A custom action on a list row:

```swift
List(mail.value, id: { m in m.id }) { m in
    MessageRow(m)
        .swipeActions { SwipeAction("Archive", icon: .archive) { archive(m) } }
        .accessibilityCustomAction(name: m.flagged ? "Unflag" : "Flag") { toggleFlag(m) }
}
```

The row reads "Ana, Lunch on Friday, 2 hours ago, unread" (merged by default), and the actions rotor offers Archive (from the swipe action) and Flag.

A heading and a landmark:

```swift
ScrollView {
    Text("Upcoming").font(.title).accessibilityHeading()
    UpcomingList()
    Text("Past").font(.title).accessibilityHeading()
    PastList()
}
.accessibilityContainer(.landmark)
```

An adjustable rating of the app's own:

```swift
Stars(rating: rating)
    .accessibilityCombine(.replace)
    .accessibilityLabel("Rating")
    .accessibilityAdjustable(value: "{rating.value} of 5 stars",
                             increment: { rating.value = min(5, rating.value + 1) },
                             decrement: { rating.value = max(0, rating.value - 1) })
```

## Op and ABI impact

Minor additions to ABI 2 (each `since` the next minor):

| Addition | Kind | Notes |
|---|---|---|
| `accessibilityLabel` | property (have, 6) | widened to every kind |
| `accessibilityHint`, `accessibilityValue` | string properties | |
| `accessibilityRole` | enum property | `AccessibilityRole`'s cases; `automatic` default keeps today's per-kind roles |
| `accessibilityState` | int property, bits | selected, checked, mixed, expanded, collapsed, busy, required, invalid, heading |
| `accessibilityMode` | enum property | `automatic`, `element` (combine), `hidden`, `contain`, `separate` (`.none`) |
| `accessibilityElements` | bytes property, canvas kind | virtual elements; see Custom painting |
| `accessibilityContainer` | enum property | |
| `accessibilityOrder` | float property | |
| `accessibilityActions` | bytes property | each action's kind or custom name and icon, encoded like menus |
| `accessibilityLiveRegion` | enum property | `off`, `polite`, `assertive` |
| `accessibilityRange` | vector property | minimum and maximum, with the value in `accessibilityValue` |
| `announce` | command, window | string payload, politeness in flags |
| `accessibilityFocus` | command | to a view |
| `accessibilityAction` | event kind (listed in events.md) | `serial` = action index |
| `accessibilityFocus` | event kind | `phase` began or ended, for `.accessibilityFocused`'s binding (`accessibilityElementDidBecomeFocused`; `TYPE_VIEW_ACCESSIBILITY_FOCUSED`) |
| environment `flags` bits | | screenReader, invertColors, switchControl, contrast |

Merged labels are computed in the core at diff time (the join exists for content buttons), so a change in a child's text resends one string on the combining view, not a tree.

**Folding (risk R3).** Semantics modifiers fold into the host native view like paint modifiers. When two semantics modifiers would fold into one view with different subjects (a label on a padding around a button whose own title is its label), the outer one wins, which is the order rule for modifiers; a semantics modifier on a view folded into a parent's native view (a `Text` drawn inside a combined row) is honoured through the merge, not lost.

## Performance budget

| Case | Cost |
|---|---|
| No screen reader running | properties set once per change, like any other; no tree, no announcement work; 0 per frame |
| Screen reader running | the platform queries the native views; Android's delegate allocates nothing beyond the `AccessibilityNodeInfo` the platform passes in; custom action objects are cached per view and rebuilt only when `accessibilityActions` changes |
| Merged label change | one string joined in Vex (≤ 5 µs for a row of 5 parts) and one `set` record |
| Live region | Android's own; iOS one announcement per change, coalesced to one per frame per view |
| Memory | ≤ 64 bytes of semantics state per native view that has any (Android delegate state object; iOS properties UIKit keeps) |

P4 (complex rows) gains a variant with TalkBack and VoiceOver on, gating the same 0 frames over budget while flinging.

## Testing

### Headless

```swift
test "a failed code is announced" {
    let tester = ViewTester(Verify())
    tester.enterText(tester.find(label: "Code from your text message"), "000000")
    await tester.settle()
    expect(tester.announcements == ["That code didn't work. Try again."])
    expect(tester.semantics(of: tester.find(type: "OneTimeCodeField")).label == "Code from your text message")
}
```

- `tester.semanticsTree()` prints what a screen reader traverses, in reading order, one element per line, combined and hidden views applied:

```
heading "Enter the code we sent"
textField "Code from your text message" value="6 digits, 6 entered" hint="Six digits" #code
text "That code didn't work. Try again." live=assertive
button "Resend"
```

- `semantics(of:)` returns label, hint, value, role, states, actions; `performAccessibilityAction(finder, name:)` sends the event; `announcements` lists announcements and live-region changes in order; `find(label:)` matches the effective label after merging.
- U-811: `tester.checkAccessibility()` reports interactive elements without a label, targets under the minimum, text contrast under 4.5:1 (3:1 for large text) against the resolved background, gestures without an action, test ids inside combined views; the debug build logs the same findings once per screen.

### End to end (R evidence)

| Check | iOS (`vex-temp` simulator) | Android (RZCY21QK7MA) |
|---|---|---|
| Labels, values, roles, headings, hidden | `idb ui describe-all`: `AXLabel`, `AXValue`, `type`, `role_description`, traits | `uiautomator dump`: `content-desc`, `text`, `class`, `checked`, `selected`; heading, hint, state and actions through the debug build's tree dump (`Dump.kt`, which reads `AccessibilityNodeInfo`), since uiautomator omits them |
| Custom actions | `describe-all`'s custom actions; performed through the XCUITest target | `Dump.kt` lists them; performed with an instrumentation `AccessibilityNodeInfo.performAction` |
| Announcements and live regions | the host's debug announcement log (the backend logs each post) | `Dump.kt` live-region flag; TalkBack log (`adb logcat -s talkback`) in the manual pass |
| Text size | `simctl ui vex-temp content_size accessibility-extra-extra-extra-large`, screenshot, no clipping | `settings put system font_scale 2.0`, screenshot |
| Reduce Motion, contrast, bold | `com.apple.Accessibility` defaults on the simulator, as the code field's tests do | `settings put global animator_duration_scale 0`; high-contrast text setting |

Manual passes (U-1306), recorded in `notes/evidence/` per slice: TalkBack on the Android phone (enabled with `settings put secure enabled_accessibility_services`), every screen of the e2e apps swiped through, each action used once. VoiceOver passes on a physical iPhone are **pending device**: VoiceOver doesn't run on the simulator, so until a device is available the iOS evidence is idb's tree and Accessibility Inspector's audit on the simulator, and each VoiceOver step is marked pending device in the evidence.

**Test-only artefacts.** Performing custom actions end to end uses the same XCUITest target and Android instrumentation APK as the gesture tests ([gestures](gestures.md)): they live in vex-ui's e2e tooling, are built only by the e2e runner and are never part of the app template or linked into a user's app; AndroidX test libraries are allowed inside the instrumentation APK only.

## Migration of existing views

- **Button** content labels: the join moves into `.merge` and stays the default; `iconOnly` keeps sending its title as the label.
- **Label**: its container's `accessibilityLabel` (static text, children hidden) becomes `accessibilityMode = element` with role `text`; the printout changes from `traits=staticText` to `role=text`.
- **`accessibilityLabel` on a container** (iOS: one element with static text): now only through `.accessibilityCombine(.replace)` plus a label, so a label alone on a container labels it without hiding its children's actions.
- **Image and Icon** `label:` stay; they set the same property the modifier sets, and the modifier wins.
- **Form section titles** take `heading` from the state bits instead of a per-kind special case.
- **OneTimeCodeField**: its default label "Verification code" (input.md) is overridden by `.accessibilityLabel`; its value text stays its own.
- **List rows**: swipe actions as custom actions (U-523) go through `accessibilityActions`.
- **Android `TestIdDelegate`** becomes `SemanticsDelegate`; `Dump.kt` prints the new fields.
- **Toggle, Slider, Stepper, Picker, DatePicker, Progress** keep their own roles and values; `.accessibilityValue` and `.accessibilityLabel` override them.

## Parity

Every semantics capability the leading cross-platform framework offers, by what an app can do. Need: Must for 1.0, Should, Later. Slices below.

| Capability | Need | Vex UI | iOS | Android | Slice |
|---|---|---|---|---|---|
| Label, attributed label | Must | `accessibilityLabel`; attributed (spelling out, language) later | `accessibilityAttributedLabel` | `SpannableString` with `TtsSpan` | S0; attributed after 1.0 |
| Hint, hint overrides (tap, long-press hints) | Must | `accessibilityHint`; overrides via named actions | `accessibilityHint` | `hintText`; action labels | S0 |
| Value, increased and decreased values | Must | `accessibilityValue`, `accessibilityAdjustable` | value, increment/decrement | `stateDescription`, `RangeInfo` | S1 |
| Tooltip | Should | with the tooltip view (M3c) | `toolTip` (iOS 15 pointer); label suffix | `tooltipText` | M3c |
| Roles (button, link, image, text field, slider, tab, list, menu, dialog, alert, progress, …) | Must | `AccessibilityRole` | traits | class name, role description | S1 |
| Link URL | Should | link role; URL carried by `Link` | link trait | `URLSpan` | have (links) |
| Enabled, checked, mixed, toggled, selected, expanded | Must | `accessibilityState`, controls' own | traits, value | node flags | S1 |
| Read only, obscured, multiline, max and current length | Should | from the field's own settings | `UITextField` | `EditText` | have (fields) |
| Required, invalid / validation result | Should | `accessibilityState(required:, invalid:)` | value suffix | `contentInvalid`, `error` | S1 |
| Focusable, focused, focus requests | Should | `accessibilityFocused` | layout-changed post | accessibility focus action | S2 |
| Hidden, exclude | Must | `accessibilityHidden` | `accessibilityElementsHidden` | `importantForAccessibility` | S0 |
| Merge, block, container | Must | `accessibilityCombine`, `accessibilityContainer` | element, container type | focusable container | S1 |
| Sort key, traversal order, traversal parent and child identifiers | Should | `accessibilityOrder` within a container | `accessibilityElements` | traversal before/after | S2 |
| Scopes route, names route (screen changes announced with a title) | Must | navigation screens (have: titles); sheets and dialogs announce their title | `UIAccessibilityScreenChangedNotification` | pane titles, window title | S2 |
| Live region | Should | `accessibilityLiveRegion` | announcement on change | live region | S0 |
| Announce, tooltip announce | Should | `announce` | announcement notification | root live-region view | S0 |
| Header, heading level | Must | `accessibilityHeading`; levels infeasible (neither platform's views have them) | header trait | heading flag | S0 |
| Landmarks | Should | `accessibilityContainer(.landmark)` | landmark container | pane title | S2 |
| Actions: tap, long press, scroll four ways, increase, decrease, dismiss, expand, collapse, copy, cut, paste, set text, set selection, cursor moves | Must (tap, long press, scroll, increase/decrease, dismiss); Should (rest) | `accessibilityAction` kinds; text actions are the fields' own | actions | node actions | S1 |
| Custom actions | Should | `accessibilityCustomAction` | custom actions | custom action ids | S1 |
| Gained and lost accessibility focus callbacks | Later | `accessibilityFocused` binding | element did become focused | accessibility focus events | S2 |
| Identifier | Must | `.testId` (have) | `accessibilityIdentifier` | `viewIdResourceName` | have |
| Text direction of a label | Should | from the layout direction | `accessibilityLanguage` | locale spans | S2 |
| Controls nodes, input type, keyboard key, drag handle roles | Later | roles `keyboardKey`, `dragHandle`; controls-relation infeasible | trait | role description | S1 |
| Semantics debugger overlay | Should | DevTools accessibility inspector (U-1051) | | | M3d (tools) |
| Guideline checks in tests (labels, tap targets, contrast) | Should | `checkAccessibility` (U-811) | | | S2 |
| Text scale, its limit | Must | `textScale` (have), `.textScaleLimit` (U-537) | content size category | font scale | S1 |
| Bold text, high contrast, invert, reduce motion, reduce transparency, screen reader running, switch control | Must (motion, contrast, screen reader); Should (rest) | environment values | UIAccessibility | settings, managers | S1 |
| Minimum touch target | Should | grown hit area for all tappables; check in tests | `pointInside:` | host hit test | S1 (with F2's G1) |
| Semantics tree in tests | Must | `semanticsTree`, `semantics(of:)` | | | S0 |
| Semantics of custom painting (elements with frames, labels, actions) | Should | `Canvas.accessibilityElements` | `UIAccessibilityElement` array | own `AccessibilityNodeProvider` | S2, with PF6 |

## Slices

| Slice | Dates | Contents | Done when |
|---|---|---|---|
| S0, the M3 subset | Dec 11 to 18 | `accessibilityLabel` public and on every kind; `accessibilityHint`; `accessibilityHidden`; `accessibilityHeading`; `accessibilityLiveRegion` and `announce`; headless `semanticsTree` and `announcements` | the code field labelled and its error announced, R-iOS (idb describe-all, announcement log) and R-Android (uiautomator, Dump.kt); section headings read as headings |
| S1 | Jan 5 to 10 | roles, states, combine, containers, actions and custom actions, adjustable, environment values, `.textScaleLimit`, touch targets with F2 | e2e assertions per row R-iOS; TalkBack pass on the phone |
| S2 | Jan 11 to 16 | order, focus, landmarks, screen-change announcements for sheets and dialogs, `checkAccessibility` (U-811), the P4 variant; canvas virtual elements once PF6's canvas exists | every Must row R-iOS and R-Android; TalkBack pass recorded, VoiceOver pass pending device (U-1306) |

## Decisions

| Decision | Why | Alternative not chosen |
|---|---|---|
| Properties on native views, no Vex-side semantics tree | the native views are already the platform's tree; nothing to keep in sync, nothing per frame | a semantics tree built in Vex and mirrored to virtual nodes (`AccessibilityNodeProvider`, `UIAccessibilityElement`s): needed only by renderers that don't use native views, and costs a tree walk per change |
| `accessibility…` modifiers, one per property | each reads as one sentence; independent options don't fight | one `.semantics(label:, hint:, value:, …)` modifier: long calls, and `nil` meaning "keep" versus "clear" is ambiguous |
| Merged labels computed in the core | one rule on both platforms, testable headless | relying on each screen reader's own merge: TalkBack and VoiceOver join differently |
| `announce` through a live-region view on Android | `announceForAccessibility` is deprecated from API 36 | calling the deprecated method |
| No heading levels | neither platform exposes them in native views | a `level` the screen reader ignores |
| The `accessibility` prefix (approved 2026-12-10) | groups in completion and says what it's for | a shorter family (`.spoken…`) |
| Tappable containers combine by default unless they hold interactive views; `.none` opts out (approved) | a tappable card is one idea; a card with buttons in it must keep them reachable | combining only list rows and content buttons |
| Virtual elements for canvases through our own node provider (approved) | a canvas is one native view; the platform helper is AndroidX | a native view per drawn element |
| Test-only XCUITest and instrumentation targets (approved) | custom actions need a driver that can perform them | idb and uiautomator only |

## Open questions

1. **A physical iPhone** for VoiceOver passes; until one is available those steps stay pending device.

## Language features used

- Optional parameters with defaults; enums with lowercase cases; `async fn` actions; builder blocks.

## Language features missing

- **V-196**: generic methods in interface extensions, for `accessibilityFocused<T: Hashable>`; until then a `Binding<bool>` form.
