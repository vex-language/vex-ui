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

## U-553 Field decorations

Status: approved (2026-12-08), with #192.

### API

```swift
pub struct TextField {
    // ... as today ...

    /// Returns this field with [icon] before its text.
    pub fn leadingIcon(icon: IconName) -> TextField
    /// Returns this field with [text] before its text, such as a currency sign.
    pub fn leadingText(text: string) -> TextField
    /// Returns this field with [text] after its text, such as a unit.
    pub fn trailingText(text: string) -> TextField
    /// Returns this field with [icon] after its text.
    pub fn trailingIcon(icon: IconName) -> TextField
    /// Returns this field with a button that clears its text, shown while
    /// the field is focused and holds text.
    pub fn clearButton() -> TextField
    /// Returns this secure field with a button that shows and hides its
    /// text, writing [isRevealed].
    pub fn revealButton(isRevealed: Binding<bool>) -> TextField
}
```

```swift
TextField("Search", text: query).leadingIcon(.search).clearButton()
TextField("Weight", text: weight).keyboard(.decimal).trailingText("kg")
TextField("Amount", text: amount).leadingText("$").inputFilter(.digits)
TextField.secure("Password", text: password).revealButton(isRevealed: showPassword)
```

- **Methods, not modifiers**, since only a single-line field has them ([views and styling](views.md), Rules). An editor's text runs over many lines, where neither platform puts icons beside it.
- **Order.** Before the text: the icon, then the text. After it: the text, the icon, the clear button, then the reveal button. Each slot holds one of each; an icon that acts, such as a microphone, is a `Button` placed beside the field in a `Row`.
- **Clearing is an edit by the user**: it writes the binding through the filter and the length limit, as typing does.
- **Revealing** writes `isRevealed`, so the app can also show or hide the text from elsewhere. The field stays the same element, so the focus, the caret and the selection stay. A shown password is still one: correction and capitalisation stay off, autofill still offers a password, and Android's input type is the visible-password variation, so the keyboard learns nothing. The button shows an open eye while the text is hidden. On a field that isn't secure the button does nothing.
- **Text editors** take `leadingIcon` and `trailingIcon` too, beside their first line, with every line kept clear of them; text and buttons beside an editor's lines have no place on either platform.

### Helper, error and counter

```swift
pub extension View {
    /// Returns this text input with [text] under it while it has no error.
    fn helperText(text: string) -> View
    /// Returns this text input in its error state while [text] is a message,
    /// shown under it in place of the helper and announced; nil or "" for none.
    fn errorText(text: string?) -> View
    /// Returns this text input holding at most [max] characters, with a
    /// counter such as `12/40` under its trailing end.
    fn counter(max: int) -> View
}
```

```swift
TextField("Name", text: name)
    .helperText("Shown on your profile")
    .errorText(nameError())
    .counter(max: 40)
```

- **One line under the input**: the error, or else the helper, at its leading end and the counter at its trailing end; footnote size on iOS and caption size on Android, in the secondary colour or the error colour, inset to line up with the field's text (8 points, 12 dp). They work on `TextField`, its secure form and `TextEditor`, in any order; set one after another, they make one line.
- **The error state** is the `errorText` property of the input: on iOS a border in the error colour, the error as the accessibility hint and an announcement when it appears or changes; on Android the outline in the error colour, the error and content-invalid state in the accessibility node, and the error spoken as the field's live-region state (an announcement on API 29).
- **`counter(max:)`** is the length limit with its count shown; the count is the characters the user sees.
- **A floating label is not built in**: it animates the placeholder into a label above the text, the other framework's own design language; neither UIKit nor Android's framework `EditText` has one (Android's lives in an AndroidX library). The placeholder, a form section's title or a `Text` above the field labels it the native way.

### Platforms

| Property | Kinds | Value | Layout | Default | iOS | Android |
|---|---|---|---|---|---|---|
| `leadingIcon`, `trailingIcon` | textField, textEditor | string | yes | `""` | a symbol in `leftView` or `rightView`, `secondaryLabel`, at the field's font; beside an editor's first line with `textContainerInset` keeping its lines clear | the shared set's drawable, drawn by the field in its padding |
| `leadingText`, `trailingText` | textField | string | yes | `""` | a `UILabel` in `leftView` or `rightView` | drawn by the field in its padding |
| `clearButton` | textField | bool | no | false | `clearButtonMode` `whileEditing` | an `close` icon drawn while focused and holding text; its room is always kept |
| `errorText` | textField, textEditor | string | no | `""` | an error-coloured border, `accessibilityHint`, an announcement | an error-coloured outline, `AccessibilityNodeInfo.setError` and `setContentInvalid`, a live region's state |
| `revealButton` | textField | bool | yes | false | a `UIButton` with `eye` or `eye.slash` in `rightView` | `visibility` or `visibility_off` drawn by the field |

`revealText` (new event, textField) is the reveal button's tap. Secure entry is switched with the `secure` property; on iOS a field being edited inserts its text again after the switch, since a field turned secure would clear it on the next key, and puts the caret back. Items are 6 points apart, with 8 points of inset in a bordered field on iOS and the look's 12 dp on Android.

### Headless

`textField (TextField) "" clearButton=true leadingIcon="magnifyingglass" placeholder="Search" trailingText="kg" on=... 0,411 390x36`, icons by the iOS name. A field offered no width adds 1.25 times its font size and a gap of 6 for each icon and the reveal button, and each text's width and a gap. `tester.clearText(finder)` taps the clear button, which only shows while the field is focused and holds text; `tester.toggleReveal(finder)` taps the reveal button.

### Accessibility

The clear and reveal buttons are buttons on iOS ("Show password", "Hide password"); on Android, where the field draws them, they are its accessibility actions. Decoration icons and texts are not read: the placeholder or label says what the field holds.

## U-554 Input filters

Status: approved (2026-12-08), with #192.

### API

```swift
/// A rule for the text a text input keeps from each edit the user commits.
pub struct InputFilter: Equatable {
    /// Returns the text kept when the user changes the first text to the second.
    pub let keep: fn(string, string) -> string

    /// Keeps only the digits 0 to 9.
    pub static let digits: InputFilter
    /// Returns a rule that formats what is typed by [pattern]: `#` takes a
    /// digit, `*` any character, and every other character is written by
    /// the rule once the next one is typed.
    pub static fn mask(pattern: string) -> InputFilter
}

pub extension View {
    /// Returns this view with its text inputs keeping, from each edit the
    /// user commits, the text [filter] returns.
    fn inputFilter(filter: InputFilter) -> View
}
```

```swift
TextField("Phone", text: phone).keyboard(.phone).inputFilter(.mask("(###) ###-####"))
TextField("Card", text: card).keyboard(.number).inputFilter(.mask("#### #### #### ####"))
TextField("Code", text: code).inputFilter(.digits).maxLength(6)
TextField("Tag", text: tag).inputFilter(InputFilter(keep: fn(old: string, typed: string) => typed.lower()))
```

- **In the core, on the length limit's path.** Each committed edit runs the filter once, from the text kept before to the text typed, then the length limit cuts it, then the binding is written; the field shows the result with the event model's cursor rule, so the cursor lands after the last character kept. An environment modifier like `maxLength`, so a form can set one for every field; the nearest wins.
- **Composition is left alone.** While an input method composes text (marked text on iOS, a composing span on Android), the binding receives it unfiltered and the field keeps it, so kana before conversion and a Hangul syllable being built are never cut or rewritten. The filter runs once when the composition is committed, from the text kept before it began. Android's composition ends that leave the text as it was are reported for this ([Android layer](android.md), Text input).
- **Masks** keep what fits from pasted or typed text, in order: characters a slot doesn't take are skipped and those past the last slot dropped, so `"+1 (555) 123-4567 ext. 89"` in `"(###) ###-####"` keeps `"(155) 512-3456"`. Fixed characters are written only before a character typed, so deleting the last digit never leaves a stray `-` behind. The caret stays after the character typed, with the separators the mask adds or moves after it, by the event model's cursor rule. Formatting by locale (grouping a number, a phone number per country) is the app's own filter.
- **Equality.** `digits` is one constant, and masks of the same pattern are equal, so a view that builds `.mask(...)` each time its body runs changes nothing below it; a custom filter is equal to itself, its function compared by identity.
- **Cost.** A filter that changes nothing returns the text it got, so a keystroke allocates no more than without it; a mask builds the text once per commit.

### Headless

A filter prints nothing; the binding and the field show the kept text. `tester.compose(text, into:)` marks text at the end of an input as an input method composes it, and `tester.commitComposition(finder)` commits it, on headless and through the platforms' own marked-text paths.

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
| Showing the password on demand | have | `revealButton(isRevealed:)`: `isSecureTextEntry` switched with the caret kept; the visible-password input type |
| A different obscuring character | infeasible | iOS's secure field draws its own dots |
| Length limit | have | `maxLength`, in the core |
| Filtering and formatting as the user types (digits only, phone and card masks) | have | `.inputFilter`: `InputFilter.digits`, `.mask(pattern)` or a function from old and new text, on the `maxLength` path; only committed text is filtered, tested with marked text on headless, iOS and Android |
| Read-only, selectable text in a field | missing U-555 | `shouldChangeCharactersIn` returning false; a null key listener |
| Alignment of the text in a field | missing U-555 | `textAlignment`, `gravity` |
| A selection binding; selecting all on focus | missing U-555 | the `selectionChange` event exists; `selectedTextRange`, `setSelection` |
| Leading icon, trailing text or icon, clear button | have | `leadingIcon`, `leadingText`, `trailingText`, `trailingIcon`, `clearButton`: `leftView`, `rightView`, `clearButtonMode`; drawn by the Android field in its padding |
| Helper, error and counter text under a field | have | `helperText`, `errorText`, `counter(max:)`; the error state and its announcement on both platforms |
| A floating label | infeasible | the other framework's design language; neither platform's own field has one (Android's is AndroidX) |
| Prefix and suffix that show only while the field is focused or holds text | have | composed: set `leadingText` from the focus binding and the text |
| Icons beside a text editor | have | `TextEditor.leadingIcon`, `trailingIcon` |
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

## Language features used

- Generic methods in interface extensions over a `Binding<T?>` (`.focused<T: Hashable>`), V-196.
- Static constructors as forms (`TextField.secure`), static `let` members found by `.name` for `ContentType`.
- Environment modifiers with closures (`onSubmit`), compared by identity.
- Grapheme counting on strings (V-116) for `maxLength`.

## Language features missing

- **Enums that can grow** (before 1.0, syntax pending; [views and styling](views.md)): `KeyboardType`, `SubmitLabel` and `Capitalization` must be complete until it lands. `ContentType` is a struct for this reason.
