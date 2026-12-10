# Input

Status: approved (2026-12-04), with the decisions in [views and styling](views.md). U-514 to U-517.

Text fields with their keyboard and autofill settings, secure fields, multi-line editors, focus and the keyboard, and forms. The controlled-field rules (the field's own value, no echo, composition, the cursor) are the [event model](events.md)'s and apply unchanged to every text input here. The shared rules, the ABI changes and the build slices are in [views and styling](views.md).

## U-514 Text fields

### API

`TextField(placeholder, text:)` stays as it is. The settings of the keyboard and of text entry are environment modifiers, read by every text input below them (`TextField`, its secure form and `TextEditor`):

```swift
pub extension View {
    /// Returns this view with its text inputs showing the [keyboard].
    fn keyboard(keyboard: KeyboardType) -> View
    /// Returns this view with the return key of its text inputs reading [label].
    fn submitLabel(label: SubmitLabel) -> View
    /// Returns this view with its text inputs offering autofill for [type].
    fn contentType(type: ContentType) -> View
    /// Returns this view with its text inputs capitalising by [rule].
    fn capitalization(rule: Capitalization) -> View
    /// Returns this view with spelling correction in its text inputs on or off.
    fn autocorrection(on: bool) -> View
    /// Returns this view with its text inputs holding at most [count]
    /// characters, counted as the user sees them.
    fn maxLength(count: int) -> View
    /// Returns this view running [action] when the return key is pressed in
    /// one of its single-line text inputs.
    fn onSubmit(action: async fn() throws) -> View
}

/// The keyboard a text input shows.
pub enum KeyboardType { text, number, decimal, phone, email, url }

/// What the return key of a text input says it does.
pub enum SubmitLabel { done, go, next, search, send }

/// The kind of value a text input holds, for the platform's autofill.
pub struct ContentType: Equatable {
    /// The platform's name for it on iOS (a `UITextContentType`).
    pub ios: string
    /// The platform's name for it on Android (an autofill hint).
    pub android: string

    pub static let username: ContentType
    pub static let password: ContentType
    pub static let newPassword: ContentType
    pub static let oneTimeCode: ContentType
    pub static let email: ContentType
    pub static let phone: ContentType
    pub static let name: ContentType
    pub static let givenName: ContentType
    pub static let familyName: ContentType
    pub static let streetAddress: ContentType
    pub static let postalCode: ContentType
    pub static let city: ContentType
    pub static let country: ContentType
    pub static let creditCardNumber: ContentType
    pub static let url: ContentType
}

/// How a text input capitalises what is typed.
pub enum Capitalization { none, words, sentences, characters }
```

```swift
TextField("Email", text: email)
    .keyboard(.email)
    .contentType(.email)
    .capitalization(.none)
    .autocorrection(false)
    .submitLabel(.next)
    .onSubmit { focus.value = .password }

TextField("Code", text: code).keyboard(.number).contentType(.oneTimeCode).maxLength(6)
```

- **Why environment modifiers.** The settings apply to three views, and a form often wants them for every field at once (`Form { ... }.autocorrection(false)`). As methods they would be written three times. The nearest modifier wins, as for every environment value ([views and styling](views.md), decision 3).
- **`ContentType` is a struct** with the platform names in it, since the platforms add autofill types every year and apps can add one before the framework does: `ContentType(ios: "birthdate", android: "birthDateFull")`.
- **`maxLength`** is enforced by the core, not the platform: an edit that makes the text longer is cut to `count` grapheme clusters before the binding is written, and the field shows the cut text with the cursor rule of the event model. While an input method composes text the cut waits for the composition to end, as every binding change does. This counts what the user sees on both platforms, where each platform's own limit counts UTF-16 units.
- **Submit.** In a single-line field the `submit` event runs the nearest `onSubmit` action and the field keeps the focus, so the action decides where it goes. Without an action, the return key inserts nothing and the field gives up the focus, which hides the keyboard, on both platforms; its focus binding is set to nil. A text editor never submits: return always inserts a line, an `onSubmit` above it is ignored, and it keeps the focus.
- **Return key label.** With no `submitLabel` the return key shows the platform's default label. The ABI sends that as the `automatic` case, which has no public spelling: `SubmitLabel` lists only the labels an app chooses.
- **Defaults** are the platform's: text keyboard, the return key, sentence capitalisation, correction on, no limit.
- **Field looks** are the `Style` cases `bordered` (an outline around the text) and `borderless` (the text alone, for fields whose look comes from around them, such as form rows), set with `.style(...)` like every look ([views and styling](views.md), Styles). Unset, a field is a rounded-rect field on iOS and the platform's `EditText` look on Android.

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `keyboardType` | textField, textEditor | enum | no | text | `UIKeyboardTypeDefault`, `NumberPad`, `DecimalPad`, `PhonePad`, `EmailAddress`, `URL` | `inputType` `TYPE_CLASS_TEXT`, `NUMBER`, `NUMBER` with `FLAG_DECIMAL`, `PHONE`, `TEXT_VARIATION_EMAIL_ADDRESS`, `TEXT_VARIATION_URI` |
| `submitLabel` | textField | enum | no | automatic, the platform's default label | `returnKeyType` `Done`, `Go`, `Next`, `Search`, `Send` | `imeOptions` `IME_ACTION_DONE`, `GO`, `NEXT`, `SEARCH`, `SEND` |
| `contentType` | textField, textEditor | string | no | `""` | `textContentType` | `setAutofillHints` |
| `capitalization` | textField, textEditor | enum | no | sentences | `autocapitalizationType` | `TYPE_TEXT_FLAG_CAP_WORDS`, `CAP_SENTENCES`, `CAP_CHARACTERS` |
| `autocorrection` | textField, textEditor | bool | no | true | `autocorrectionType`, `spellCheckingType` | `TYPE_TEXT_FLAG_AUTO_CORRECT`, or `NO_SUGGESTIONS` when off |
| `fieldStyle` | textField | enum | yes | automatic | `borderStyle` `RoundedRect` for automatic and bordered, `None` for borderless | an `EditText` whose look the backend draws: a filled rounded box for automatic, an outlined one for bordered, nothing for borderless ([Android layer](android.md), Text input) |

The core sends `contentType` as the name for the platform it runs on, so the backend receives one string. `submit` (existing event) is switched on only when an `onSubmit` is above the field.

### Headless

`textField (TextField) "ada@" autocorrection=false capitalization=none contentType="email" keyboardType=email placeholder="Email" selection=4..4 submitLabel=next on=composition,focus,selectionChange,submit,textChange 0,387 390x36`. `contentType` prints the iOS name; settings at their defaults print nothing. `tester.submit(finder)` presses the return key of a single-line field; in a text editor a return is a `"\n"` typed with `enterText` or `typeText`.

### Accessibility

The placeholder is the field's label unless one is set (U-810); the text is its value. Both platforms announce the keyboard and the return key's label.

## U-515 Secure fields and text editors

### API

```swift
pub struct TextField {
    // ... as today ...

    /// Returns a field that hides what is typed, showing [placeholder]
    /// while empty.
    pub static fn secure(placeholder: string, text: Binding<string>) -> TextField
}

/// A control that edits the text of a binding over many lines, growing with
/// its text until it is limited, then scrolling.
pub struct TextEditor: Primitive {
    pub placeholder: string
    pub text: Binding<string>
}
```

```swift
TextField.secure("Password", text: password).contentType(.password).submitLabel(.go)
TextEditor("Notes", text: notes).frameLimits(minHeight: 120, maxHeight: 320)
```

- **A secure field is a form of `TextField`**, so every field method and modifier applies; it starts with `contentType(.password)` unless a nearer one is set, and correction and capitalisation are off on both platforms whatever is set, as the platforms require.
- **A text editor is its own view**, since its native widget differs and a return inserts a line instead of submitting. Its measured height is that of its text, at least one line; layout limits apply as usual, and once the frame is shorter than the text, the editor scrolls inside it.
- Showing the password while typing is not in this task: neither platform's plain field offers it.

### Platforms

| | iOS | Android |
|---|---|---|
| secure field | `UITextField` with `secureTextEntry` | `EditText` with `TYPE_TEXT_VARIATION_PASSWORD` |
| `textEditor` (new kind) | `UITextView` with no insets (`textContainerInset` zero, `lineFragmentPadding` 0), scrolling only when its content is taller than its frame, and a `UILabel` as its placeholder, since `UITextView` has none | `EditText` with `TYPE_TEXT_FLAG_MULTI_LINE`, `gravity` top and start |

`secure` (bool, no layout, default false) is a new `textField` property. `textEditor` takes `text`, `placeholder`, `textSerial`, `selection`, the font, colour and tint properties, the input settings above, and the events `textChange`, `selectionChange`, `composition` and `focus`, with the text field's rules for each. It is measured as text with the editor's insets (zero on both), wrapped at the width offered.

### Headless

`textField (TextField) "••••" contentType="password" placeholder="Password" secure=true on=... 0,435 390x36`, the text printed as `•` for each character, so snapshots never hold a password; a secure field with no kind of value set is a password. `textEditor (TextEditor) "First line\nSecond" placeholder="Notes" on=composition,selectionChange,textChange 0,409 390x40`, with `focus` among its events only under `.focused`; height is the lines' height (20 each at body size) plus nothing, at least one line, and no more than a frame limit allows.

### Accessibility

A secure field is read as a secure text field, its value never spoken. A text editor is a multi-line text field on both platforms.

## U-516 Focus

### API

```swift
pub extension View {
    /// Returns this view's text input focused while [binding] holds [value],
    /// and writing [value] to it when the user focuses the input, and nil
    /// when the input loses focus.
    fn focused<T: Hashable>(binding: Binding<T?>, equals: T) -> View
}

/// Hides the keyboard, taking focus away from any text input.
pub fn dismissKeyboard()

// Environment
pub get keyboardHeight -> float
```

```swift
enum Field { email, password }

struct SignIn: View {
    email = State("")
    password = State("")
    focus = State<Field?>(nil)

    fn body() -> View => Column(spacing: 12) {
        TextField("Email", text: email)
            .focused(focus, equals: .email)
            .submitLabel(.next)
            .onSubmit { focus.value = .password }
        TextField.secure("Password", text: password)
            .focused(focus, equals: .password)
            .submitLabel(.go)
            .onSubmit { await signIn() }
    }
    .onAppear { focus.value = .email }
}
```

- **One binding for a group of fields.** Setting it to a value moves the focus to the input with that value; setting it to nil dismisses the keyboard. A field that gains or loses focus by a tap writes the binding. Submit-to-next is an `onSubmit` that sets the next value, as above.
- A single field uses `State<bool?>` with `equals: true` (a bool form is left out of 1.0).
- **`dismissKeyboard()`** is for actions with no focus binding at hand, such as a tap on a background; it sends the `blur` command to the window. Scroll views can also dismiss it while scrolling (U-518).
- **Order.** Focus moves in reading order when a hardware keyboard's tab key is pressed, as each platform does for its own views.
- `keyboardHeight` is the overlap the platform reports, for views that place themselves above the keyboard; layout already proposes content the safe region above it (U-518 for scroll views).

### Platforms

- `focus` events (existing, `phase` began or ended) from `textField` and `textEditor` write the binding.
- **`command`** (new op): `focus` and `blur` on a text input's id, `blur` on the window (id 0) for `dismissKeyboard`. iOS: `becomeFirstResponder`, `resignFirstResponder`, and for the window `endEditing:`. Android: `requestFocus` with `InputMethodManager.showSoftInput`, and `clearFocus` with `hideSoftInputFromWindow`.
- A binding that names a value no input on screen has is kept; the field that appears with that value takes the focus when it is mounted, so `focus.value = .email` in `onAppear` works.
- Commands are sent after the frame's records, so a field created in the same frame exists when it is focused.

### Headless

The focused input prints `focused=true`; the window line prints `keyboard=336` while the keyboard is shown. `tester.focus(finder)` sends the focus event as a tap would, and `tester.showKeyboard(height:)` exists already ([event model](events.md)).

### Accessibility

Moving focus moves the keyboard focus only, not the screen reader's cursor; both platforms announce the newly focused field when it gets the keyboard.

## U-517 Forms

### API

```swift
/// A screen of grouped settings or input, scrolling, its sections laid out
/// as each platform lays out its own settings.
pub struct Form: View {
    pub children: [View]
}

/// A group of rows with an optional title above and note below, in a
/// [Form] or a [List].
pub struct Section: View {
    pub title: string = ""
    pub footer: string = ""
    pub children: [View]
}
```

```swift
Form {
    Section("Account") {
        TextField("Name", text: name).style(.borderless)
        TextField("Email", text: email).style(.borderless).keyboard(.email)
        if let err = emailError() {
            Text(err).font(.footnote).foregroundColor(.error)
        }
    }
    Section("Notifications", footer: "Sent at most once a day.") {
        Toggle("Daily summary", isOn: summary)
        Picker("Time", selection: hour, options: [7, 8, 9]) { h in "{h}:00" }
    }
    Section {
        Button("Save") { await save() }.disabled(emailError() != nil)
    }
}
.autocorrection(false)
```

- **Composed, not native.** Neither platform has a form widget: a form is a vertical `ScrollView` holding its sections in a `Column`, made from today's primitives, so it is the same in tests and on devices and needs no backend work. Long collections use `List` (U-521), which recycles rows; a form lays out every row.
- **A native look on each platform**, chosen by `Environment.platform`:
  - iOS: the grouped background; each section's rows on a `groupedSurface` card with the theme's `radius.large` (10 points when the theme sets none, since UIKit publishes no metric for its grouped sections), inset by the theme's `spacing.medium`, a hairline `Divider` between rows inset to the text; the title above in `footnote` and secondary colour, the footer below in the same.
  - Android: the background colour; rows flush with the edges, 16 dp of padding; the title in `label` style and the accent colour; no cards; dividers between sections only.
  
  The headless backend reports `ios` unless the test sets `ViewTester(root, platform: .android)`, so snapshots stay stable and both looks can be tested.
- **Rows** are any views. Each row is padded to the platform's row height: at least 44 points on iOS and 56 dp on Android. A view that is a row itself, with no view laying it out beside others, takes the row's look: a menu picker draws its title as the row's label, a compact date picker keeps its title on the leading edge, and a button with no shape (a `Link`, a `text` or `plain` button, or on iOS a button with no look) gets the `flush` property (bool, affects layout), dropping its leading and trailing insets so its title lines up with the text of the other rows.
- **`Section` is shared with `List`**: in a list it becomes the list's native section (U-522); in a form it is composed as above.
- **Keyboard.** The form's scroll view keeps the focused field above the keyboard (U-518).

### Validation patterns

Validation needs no API of its own; it is state and plain functions, and the docs and examples show this pattern:

```swift
struct SignUp: View {
    email = State("")
    submitted = State(false)

    fn emailError() -> string? {
        if !submitted.value { return nil }
        if !email.value.contains("@") { return "Enter an email address" }
        return nil
    }

    fn body() -> View => Form {
        Section("Email") {
            TextField("you@example.com", text: email).style(.borderless).keyboard(.email)
            if let err = emailError() {
                Text(err).font(.footnote).foregroundColor(.error)
            }
        }
        Section {
            Button("Create account") {
                submitted.value = true
                if emailError() == nil { await create() }
            }
        }
    }
}
```

- Errors show after the first submit, not while typing the first characters.
- The message is a `Text` under the field, so it is read in order by screen readers; U-810's announcements can speak it when it appears.
- A native error style (Android's `TextInputLayout.setError`, which iOS lacks) is left for after this phase.

### Headless

A form prints as its primitives: `scroll (ScrollView)`, the sections' containers with `background=semantic(13) clipOutline=roundedRectangle cornerRadius=16` on the iOS look, their labels and dividers. `tester.find(text: "Daily summary")` finds rows as usual.

### Accessibility

Section titles are headers, so screen-reader users can move between sections. Rows are read in order; each control keeps its own role and label.

## U-569 One-time-code field

Status: built on headless, iOS and Android; Android awaits its device run.

A row of boxes for a short code sent by SMS or email, one character a box, with a cursor, entry animations, an error shake and the platforms' code autofill. It is a native view, as the switch is: the backend draws the boxes and runs every animation itself, so it needs no general animation API and does no per-frame work in Vex.

### API

```swift
/// A field for a code of [length] characters, shown one a box.
pub struct OneTimeCodeField: View {
    /// Creates a field read by assistive technologies as [label], writing
    /// what is typed to [code] and running [onComplete] with the code once
    /// the user's edit puts all [length] characters in.
    pub init(label: string, code: Binding<string>, length: int = 6, spacing: float = 8,
             onComplete: async fn(string) throws = { _ in })

    /// Returns this field with boxes of [width] by [height] points and
    /// [outline], for every state.
    pub fn box(width: float = 48, height: float = 56, outline: Outline = .roundedRectangle(radius: 8)) -> OneTimeCodeField
    /// Returns this field drawing its boxes in [state] with [fill] and a
    /// border of [border] and [borderWidth]; nil keeps the default.
    pub fn boxColors(state: CodeBoxState, fill: Color? = nil, border: Color? = nil, borderWidth: float? = nil) -> OneTimeCodeField
    /// Returns this field showing its cursor as [cursor] in [color], or in
    /// the text's colour for nil, blinking unless [blinks] is false.
    pub fn cursor(cursor: CodeCursor = .bar, color: Color? = nil, blinks: bool = true) -> OneTimeCodeField
    /// Returns this field giving up the focus, hiding the keyboard, after
    /// the user's edit that fills its last box while [on] is true.
    pub fn dismissesKeyboardOnComplete(on: bool = true) -> OneTimeCodeField
    /// Returns this field keeping only the characters of [set].
    pub fn allowedCharacters(set: CodeCharacters) -> OneTimeCodeField
    /// Returns this field taking the focus but no edits while [on] is true.
    pub fn readOnly(on: bool = true) -> OneTimeCodeField
    /// Returns this field showing each new character with [animation].
    pub fn entryAnimation(animation: CodeEntryAnimation) -> OneTimeCodeField
    /// Returns this field drawn in its error state while [on] is true; it
    /// shakes when [on] becomes true and screen readers announce [message].
    pub fn error(on: bool = true, message: string = "Code is incorrect") -> OneTimeCodeField
    /// Returns this field showing [character] in place of each entered one.
    pub fn obscured(character: string = "•") -> OneTimeCodeField
    /// Returns this field showing [character] in each empty box.
    pub fn placeholder(character: string) -> OneTimeCodeField
    /// Returns this field giving [feedback] for each edit, and an error buzz
    /// when it shakes unless [feedback] is none.
    pub fn haptics(feedback: CodeHaptic = .selection) -> OneTimeCodeField
}

/// The states a box of a code field is drawn in.
pub enum CodeBoxState { idle, focused, filled, error, disabled }

/// The cursor in the box that takes the next character.
pub enum CodeCursor { bar, underline, none }

/// How a character appears in its box.
pub enum CodeEntryAnimation { none, fade, scale, slide, rotation }

/// The haptic feedback for each edit.
pub enum CodeHaptic { none, selection, light, medium, heavy }

/// The characters a code field keeps.
pub enum CodeCharacters { digits, alphanumeric, custom(characters: string) }
```

```swift
OneTimeCodeField(label: strings.verificationCode, code: code, length: 6) { entered in await verify(entered) }
    .box(width: 52, height: 60, outline: .roundedRectangle(radius: 12))
    .boxColors(state: .focused, border: .accent, borderWidth: 2)
    .boxColors(state: .filled, fill: Color.hex(0xFFF5EF))
    .error(failed.value)
    .font(.title)
    .tint(Color.hex(0xFF6B17))
```

- **Reuses what exists.** Characters take `.font` and `.foregroundColor`, and the cursor follows the text colour unless `.cursor(color:)` sets one; the focused border takes `.tint`; `.disabled()` gives the disabled state; `.keyboard` and `.contentType` apply as to every text input, the keyboard following the allowed characters (`.number` for digits, `.text` otherwise) and the kind of value defaulting to `.oneTimeCode`; the focus binding (`.focused`) and `.onSubmit` work as on `TextField`. Box shapes are `Outline` and colours are `Color`, so no style type is added; the small enums are the field's own options. The label is a parameter, not a fixed string, so apps pass it in their own language.
- **States.** A box is `filled` when it holds a character, `focused` when it takes the next one while the field has focus (the last box once the code is complete), `idle` otherwise; `error` and `disabled` apply to every box. Each state starts from `idle`'s look, which starts from the platform's: a clear fill with a separator-coloured 1-point border; focused adds the tint at 2 points; error uses the theme's error colour.
- **The binding.** Only the first [length] characters of the allowed set are kept (`.digits` by default; `.alphanumeric` is the ASCII letters and digits), filtered by the platform and again in the core, cut as `maxLength` is. A paste or an autofill of a whole code fills every box in one write. A write from elsewhere (clearing after an error) redraws the boxes without animating them.
- **Completion.** `onComplete` runs once each time the code reaches [length] characters by the user's edit, typed, pasted or autofilled; a write from the app (restoring or clearing a code) never runs it. After that edit the field gives up the focus, hiding the keyboard, unless `.dismissesKeyboardOnComplete(false)`.
- **Order.** The characters stay in typing order and the row mirrors in right-to-left layouts: the first character is in the rightmost box. The core sends the layout direction it reads (`codeRightToLeft`), so a `.layoutDirection` subtree mirrors as the system's direction does.
- **Read only.** `.readOnly()` keeps the field focusable and readable by assistive technologies but takes no edit, shows no keyboard and offers no paste.
- **Clipboard.** The field never reads the clipboard by itself, for privacy; a code reaches it only through the user's paste or the platform's autofill.
- **Why a view, not a modifier on `TextField`.** It has its own drawing, states and animations, and none of a text field's looks; as a separate primitive the compiler rejects options that mean nothing on the other.

### Platforms

One native kind, `codeField`. The view holds the platform's own text input, so the keyboard, autofill, paste, the edit menu and accessibility are the platform's; the boxes are drawn over it.

**iOS.** A `UITextField` subclass, so the platform's text plumbing, events and accessibility apply unchanged, with clear text and a clear caret (`tintColor` clear), the insertion point pinned after the last character wherever a tap lands, `textContentType = .oneTimeCode`, `keyboardType = .numberPad`. Each box is a `CAShapeLayer` (fill, border, outline path) with a `CATextLayer` for its character, and one `CATextLayer` is the cursor.

- Cursor: the `|` glyph of the digits' font in the cursor colour (`.bar`) or a 2-point line (`.underline`), shown only while the field has the focus and a box is empty; a linear 450 ms `opacity` `CABasicAnimation` from 0 to 1, `autoreverses`, repeating, restarted when it moves to the next box without animation.
- Entry: on a new character, a 180 ms ease-in `transform.scale` from 0 to 1, `opacity` from 0 to 1, `transform.translation.x` from 0.8 of the box on the trailing side, or `transform.rotation.z` through one turn, on its text layer; a deleted character runs the same in reverse on a copy that is then removed.
- State changes: the layers' implicit 180 ms actions animate fill, stroke colour and width.
- Shake: a 400 ms `CAKeyframeAnimation` of `position.x` on the row (0, -10, 10, -6, 6, -2, 0).
- Haptics: `UISelectionFeedbackGenerator` (`.selection`) or `UIImpactFeedbackGenerator` light, medium or heavy on each edit, typing or deleting, `UINotificationFeedbackGenerator` `.error` on a shake.
- Autofill: the QuickType bar offers the code from Messages and Mail, inserted in one edit; a code with more characters is cut to [length].

**Android.** A subclass of `EditText` drawing its boxes in `onDraw` over a hidden text layer (transparent text and cursor, no background), with `inputType` number, `setAutofillHints("smsOTPCode")` and `IMPORTANT_FOR_AUTOFILL_YES`, no AndroidX.

- Cursor, entry and state changes: one `ValueAnimator` each (450 ms reversing repeat; 180 ms with an `AccelerateInterpolator`; 180 ms colour `ArgbEvaluator`), each calling `invalidate()` only on this view.
- Shake: an `ObjectAnimator` on `translationX` with the same keyframes.
- Haptics: `performHapticFeedback` `CLOCK_TICK`, `VIRTUAL_KEY`, `KEYBOARD_TAP` or `CONTEXT_CLICK` for selection, light, medium and heavy on each edit, typing or deleting, `REJECT` (API 30, `LONG_PRESS` before) on a shake.
- Autofill: the `smsOTPCode` hint (a plain string; the platform's `AutofillManager` takes any hint) lets the autofill service offer the code, and the keyboard's own code suggestion (Gboard reads codes from Messages) commits the whole code in one `commitText`. Both need nothing in the app.
- **SMS Retriever and SMS User Consent** read the message in the app without a keyboard step, but both are Google Play services APIs (`play-services-auth-api-phone`) and Retriever needs the app's hash in the SMS. Reading SMS directly needs `READ_SMS`, which Play allows only for default SMS apps. So the core field uses the autofill hint and the keyboard; Retriever is a later opt-in package that adds the Play services dependency and writes the code to the same binding. It is not built here. It is on the first-party packages list as a follow-up. When the error state turns on, the field posts an accessibility announcement of the message (`UIAccessibility.post(.announcement)` on iOS, `announceForAccessibility` on Android), with or without Reduce Motion.

| Property | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|
| `codeLength` | int | yes | 6 | boxes and text cap | boxes and `InputFilter.LengthFilter` |
| `codeBox` | width, height; the outline is the shape's `outline` and `outlineRadius` | yes | 48, 56, rounded 8 | box layer frames and paths | `onDraw` rects and paths |
| `codeSpacing` | float | yes | 8 | box positions | box positions |
| `codeColors` | per state: fill, border, width, as 15 properties `code<State>Fill`, `code<State>Border`, `code<State>BorderWidth` | no | platform separator, tint, error | layer colours | `Paint` colours |
| `codeCursor` | enum | no | bar | cursor layer | drawn cursor |
| `codeEntry` | enum | no | scale | text layer animation | `ValueAnimator` |
| `codeError` | bool | no | false | error colours; shake and announcement on true | same |
| `codeErrorMessage` | string | no | `""` | announced when `codeError` turns on; sent before it | same |
| `codeObscure` | string | no | `""` | text layers show it | `onDraw` shows it |
| `codePlaceholder` | string | no | `""` | text layers of empty boxes, in the placeholder colour | same, in `onDraw` |
| `codeHaptics` | enum | no | selection | feedback generators | `performHapticFeedback` |
| `codeDismissOnComplete` | bool | no | true | `resignFirstResponder` after the completing edit | `clearFocus` and the input method hidden |
| `codeCharacters`, `codeCustomCharacters` | enum, string | no | digits | `shouldChangeCharactersIn` filter | `InputFilter` |
| `codeCursorColor`, `codeCursorBlinks` | colour, bool | no | text colour, true | cursor layer and its animation | drawn cursor and its animator |
| `codeReadOnly` | bool | no | false | empty `inputView`, edits refused | `showSoftInputOnFocus` off, edits refused |

The text, focus, `keyboardType`, `contentType`, enabled flag, font, foreground colour and tint are the existing text field properties. `textChange` carries edits as for `TextField`; `complete` is a new event, sent once when an edit fills the last box.

### Reduce Motion

With Reduce Motion on (`UIAccessibilityIsReduceMotionEnabled`; `ValueAnimator.areAnimatorsEnabled()` false or the animator duration scale at 0): no shake (the error colours alone show the error), characters appear without scale or fade, state changes are immediate, and the cursor is shown without blinking. Haptics stay on.

### Headless

`codeField (OneTimeCodeField) "123" codeBox=52x60 codeEntry=fade codeError=true codeErrorMessage="Code is incorrect" codeLength=4 outlineRadius=12 on=complete,composition,focus,selectionChange,textChange 79,399 232x60`. Options at their defaults print nothing. `tester.enterText("123456", into: finder)` replaces the text in one edit and `tester.typeText` types one character at a time, each running `onComplete` when it fills the last box; `tester.paste("123456", into: finder)` inserts at the selection in one edit, as a paste or autofill does. The headless backend keeps what the platforms keep: digits with the number keyboard, cut to the boxes.

### Accessibility

One element, a text field: VoiceOver and TalkBack read the label the app passes, the entered digits one by one ("1, 2, 3"; the value is the text, spelled out) and "6 digits, 3 entered" as the hint; obscured, the digits are not read. The boxes are not elements. On iOS the inner `UITextField` is the element, with its `accessibilityValue` set to that text; on Android the `EditText` gives `AccessibilityNodeInfo` the same text, `setMaxTextLength(length)` and `setHintText`. Each typed digit is announced by the platform as in any field; completion announces nothing extra.

### Performance

- No per-frame work in Vex: animations are Core Animation and `ValueAnimator`s on the view, still running when the Vex thread is busy.
- One patch per edit (the text), none per frame; a state change sends one property.
- Six boxes on iOS are 18 layers with no offscreen passes (no masks, no shadows); on Android one `onDraw` of six rounded rects and six glyphs, and only while an animation runs.
- Haptic generators are prepared on focus so the first tap has no delay.

### Acceptance tests (tools/e2e, a fresh `vex new --app`)

1. **Typing.** idb and adb type `123456`; `expect` reads the field's value `123456`; the screen shows the six digits in their boxes (`check`), and a label written by `onComplete` shows "done".
2. **States.** Pixel checks of the idle, focused, filled and disabled border and fill colours at each box.
3. **Error.** A button sets `.error(true)`: the borders take the error colour; a screenshot sequence shows the row moved during the shake; with Reduce Motion on (the simulator's `com.apple.Accessibility` `ReduceMotionEnabled` default; `settings put global animator_duration_scale 0` on Android) the row never moves.
4. **Cursor.** Two screenshots 450 ms apart differ only at the cursor box; with Reduce Motion both show the cursor.
5. **Paste and autofill.** The clipboard set to `654321` and pasted from the edit menu fills every box in one edit (one `textChange` in the app's log); on Android a `commitText` of the whole code through the keyboard does the same.
6. **Obscured.** With `.obscured("*")` every filled box shows `*` and the accessibility value holds no digits.
7. **Accessibility.** The tree has one element for the field with the label and "6 digits, 3 entered" after three digits; no element per box.
8. **Right to left.** Under `.layoutDirection(.rightToLeft)` the first digit is in the rightmost box.

## Parity

Every capability the leading cross-platform framework offers for text input, focus and forms, compared by what an app can do rather than by name. A look that only belongs to that framework's own design language is not a gap when the platform's own look is drawn instead. **have**: built; **missing**: a task in the backlog; **planned**: an existing task; **infeasible**: with the reason. Android is API 29 and later with no AndroidX; iOS is 18 and later.

### Text field and text editor

| Capability | Status | Notes |
|---|---|---|
| Placeholder, text binding, change and submit | have | `TextField`, `onSubmit` |
| Bordered and borderless looks | have | a floating label is the other framework's own design language |
| Keyboards: text, number, decimal, phone, email, URL | have | |
| Signed-number and ASCII keyboards | missing U-555 | `numbersAndPunctuation`, `asciiCapable`; `TYPE_NUMBER_FLAG_SIGNED`, `TYPE_TEXT_VARIATION_VISIBLE_PASSWORD` |
| Return keys: done, go, next, search, send | have | |
| Return keys: previous, join, continue, route | missing U-555 | iOS has join, route, continue; Android has previous; each falls back to the default label where absent |
| Capitalisation, correction | have | |
| Suggestions bar off; smart quotes and dashes | missing U-555 | `spellCheckingType`, `inlinePredictionType`, `smartQuotesType`, `smartDashesType`; `TYPE_TEXT_FLAG_NO_SUGGESTIONS`. Android has no smart punctuation, so that part is iOS only |
| Autofill content types | have | `ContentType` |
| Asking the platform to save the entered password | missing U-557 | saved on iOS when the fields leave the screen; `AutofillManager.commit()` on Android |
| Secure entry | have | `TextField.secure` |
| Showing the password on demand | missing U-553 | toggling `isSecureTextEntry`, keeping the caret; switching the transformation method |
| A different obscuring character | infeasible | iOS's secure field draws its own dots |
| Length limit | have | `maxLength`, in the core |
| Filtering and formatting as the user types (digits only, phone and card masks) | missing U-554 | `.inputFilter`, on the core's `maxLength` path: a function from old and new text to the text kept, before the binding is written. It filters only committed text and leaves marked (composing) text alone, tested with an IME |
| Read-only, selectable text in a field | missing U-555 | `shouldChangeCharactersIn` returning false; a null key listener |
| Alignment of the text in a field | missing U-555 | `textAlignment`, `gravity` |
| A selection binding; selecting all on focus | missing U-555 | the `selectionChange` event exists; `selectedTextRange`, `setSelection` |
| Leading icon, trailing text or icon, clear button | missing U-553 | `leftView`, `rightView`, `clearButtonMode`; relative compound drawables and a clear button of the host's own |
| Helper, error and counter text under a field | have | composed, as in Validation patterns |
| Several lines growing with the text | have | `TextEditor` with `frameLimits` |
| Caret colour | have | `tint` |
| Caret width and height | missing U-555 | a `UITextField` subclass overriding `caretRect(for:)`; `setTextCursorDrawable` |
| Caret corner radius | infeasible | iOS draws the caret itself; only its rectangle can be changed |
| Custom items in the edit menu | missing U-559 | `editMenu(for:suggestedActions:)`; `setCustomSelectionActionModeCallback` |
| Images inserted from the keyboard or pasted | missing U-559 | `UITextPasteDelegate`; `InputConnection.commitContent` (framework since API 25) |
| Undo, handwriting, magnifier | have | the platform's own |
| A search field | missing U-558 | `Style.search`: `UISearchTextField`; Android's `SearchView` |
| Suggestions under a field (autocomplete) | missing U-558 | composed: a field and a list in an overlay |

### Focus

| Capability | Status | Notes |
|---|---|---|
| Moving focus by a binding, dismissing the keyboard | have | `focused`, `dismissKeyboard` |
| Focus on appear | have | set the binding in `onAppear` |
| Dismissing the keyboard on a tap outside the field | missing U-556 | a window-level tap recogniser on iOS; the root's touch dispatch on Android |
| A custom order for the tab key | missing U-556 | `focusGroupIdentifier` and `focusGroupPriority`; `nextFocusForwardId` |
| Hardware keyboard focus on controls | have | the platform's own |

### Form and section

| Capability | Status | Notes |
|---|---|---|
| Grouped sections with titles and footers, native look per platform | have | `Form`, `Section` |
| Validation, saving and resetting | have | state holds the values; Validation patterns show validating on change and on submit |
| Section headers and footers made of views | missing U-560 | composed |
| Rows with a leading icon, title, subtitle, trailing value and disclosure mark | missing U-560 | composed, with the platform's row heights and chevron (`chevron.forward`, the shared icon set on Android) |

### One-time-code field

Compared with the most used pin-entry package of the leading cross-platform framework.

| Capability | Status | Notes |
|---|---|---|
| Length | have | `length:` |
| Box size, gap, radius, border | have | `.box`, `spacing:`, `.boxColors` |
| Styles for default, focused, submitted, error, disabled | have | `CodeBoxState`; "submitted" is `filled` |
| A style for the boxes after the focused one | have | `idle` |
| Separator views between boxes | infeasible | the boxes are drawn by the platform, not composed; a gap is offered instead |
| Text style of the digits | have | `.font`, `.foregroundColor` |
| Cursor shape, colour and blink on or off | have | `.cursor(_:color:blinks:)`, the text colour by default; a cursor made of any view is infeasible for the same reason as separators |
| Cursor blink, 450 ms fade repeating in reverse | have | |
| Digit entry: scale, fade, slide, rotation, about 180 ms | have | `CodeEntryAnimation` |
| Animated state changes | have | 180 ms on colours and border width |
| Error shake | have | built in; the package leaves it to the app |
| Error text under the field | have | composed, as in Validation patterns |
| Haptics per edit | have | `CodeHaptic`: none, selection, light, medium, heavy; the reference's vibrate is the error buzz |
| Characters allowed | have | `.allowedCharacters`: digits, alphanumeric or a custom set; the keyboard follows it |
| Closing the keyboard on completion | have | `.dismissesKeyboardOnComplete`, on by default |
| Read-only | have | `.readOnly()` |
| Right-to-left row | have | the row mirrors; characters stay in typing order |
| Accessibility label | have | `label:`, passed in the app's language |
| Clipboard detection on start and resume | infeasible | left out for privacy: reading the clipboard unasked shows the platform's paste notice; the user's paste and autofill cover it |
| Obscuring, custom character | have | `.obscured`; obscuring with any view is infeasible, as for separators |
| A character shown in empty boxes | have | `.placeholder` |
| Paste of a whole code | have | the platform's edit menu |
| One-time-code autofill | have | iOS `.oneTimeCode`; Android `smsOTPCode` hint and the keyboard |
| Android SMS Retriever and User Consent | missing | Google Play services only; a later opt-in package |
| Keyboard type | have | `.keyboard`, default `.number` |
| Return key action and submit | have | `.submitLabel`, `.onSubmit` |
| Autofocus, focus binding | have | `.focused` |
| Closing the keyboard on completion | have | the app clears the focus binding in `onComplete` |
| Read-only, disabled | planned U-569 | `.disabled()`; read-only waits for U-555 |
| Input filters | missing U-554 | `.inputFilter` once built |
| Right to left | planned U-569 | left to right always, as numbers are |
| Accessibility as one field | planned U-569 | |
| Completion and change callbacks | planned U-569 | `onComplete`; changes through the binding |

## Language features used

- Generic methods in interface extensions over a `Binding<T?>` (`.focused<T: Hashable>`), V-196.
- Static constructors as forms (`TextField.secure`), static `let` members found by `.name` for `ContentType`.
- Environment modifiers with closures (`onSubmit`), compared by identity.
- Grapheme counting on strings (V-116) for `maxLength`.

## Language features missing

- **Enums that can grow** (before 1.0, syntax pending; [views and styling](views.md)): `KeyboardType`, `SubmitLabel` and `Capitalization` must be complete until it lands. `ContentType` is a struct for this reason.
