# Security

Status: approved (2026-12-04), with its public API. U-532, U-533, U-610, U-813 to U-816, U-1119, U-1120, U-1211 to U-1217, U-1307.

What Vex UI does to make a shipped app hard to misuse, hard to read and hard to tamper with, and what it leaves to the app. It covers release builds, obfuscation, data at rest and on the network, device integrity, privacy and screen protection, the boundaries where untrusted input enters, and the supply chain. For each part it says what ships, where it lives, whether it is on by default, how it is tested and what it costs. Choices open for review are marked **Proposal**; new public names are collected under New public API, and the compiler and toolchain work under Language features missing.

## Goals

- **Safe by default.** A release build made from the template, with no change, is stripped, hardened, sends no cleartext traffic, has no debug machinery and keeps its symbols off the device for crash reports. Opting out takes an explicit line in the app.
- **Free when unused.** Hardening costs little enough to be always on. Everything that costs size or speed (obfuscation, string encryption, integrity checks) is opt-in and costs nothing when off.
- **Honest.** Each protection says what it stops and what it doesn't. Nothing here makes code shipped to a user's phone secret; the design says so where it matters.
- **Checked by a test.** Every default in this doc is verified on a built release app, not trusted from a flag.

## Threat model

| Attacker | Can | Vex UI's answer |
|---|---|---|
| A curious user with the store package | Unzip it, list symbols and strings, read the code with a disassembler | Strip, hidden symbols, LTO; optional obfuscation and string encryption raise the cost, they don't prevent it |
| A user with a jailbroken or rooted phone and a debugger or hooking tool | Read memory, patch checks, change return values, bypass pinning | Out of reach of any client-side measure. Server-side checks with attestation tokens (U-1119) are the defence |
| Someone on the same network | Read or change traffic | TLS by default, no cleartext, optional pinning |
| Another app on the device | Read shared storage, claim a URL scheme, read the clipboard | Private storage, secure storage, verified links, link validation, sensitive clipboard |
| Someone looking at the screen or the app switcher, a screen recorder | See sensitive content | Secure fields, `.sensitive()` |
| A compromised package or toolchain download | Run code in the app or on the developer's machine | Lock file hashes, the checksum log, signed toolchain releases, SBOMs |

Out of scope: the app's own server, its authentication design, and the security of the platforms themselves.

**The rule for secrets.** Anything inside the app, a string literal, a file in `assets/`, a value in `Info.plist` or `strings.xml`, encrypted or not, is readable by anyone who has the app. API keys that grant more than the app's own public access, signing keys and server credentials never ship in an app. They stay on a server, which the app reaches with a user's token, an attestation token or both. The secure storage of U-813 is for secrets the app receives at run time (a session token, a refresh token), never for secrets it is built with. This rule opens the security page of the docs and is repeated in the doc comments of secure storage and string encryption.

## 1. Release hardening (U-1211 to U-1214)

### What a release build does today

`vex build` compiles the generated C at `-O3` with no debug information. An incremental build links with `-Wl,-dead_strip`; a shared or reloadable library exports only its listed symbols on macOS, iOS and Linux. On iOS the Release configuration ships the Vex code as `App.framework`, written by the "Embed Vex" phase (`vex build --xcode-embed`), and the template's project already builds `Runner` with `DEBUG_INFORMATION_FORMAT = dwarf-with-dsym`. On Android the Gradle plugin builds `libapp.so` per ABI with `--shared`, exporting `JNI_OnLoad` (the Android layer design, `docs/design/android.md`, under review), and the template's release build type has `isMinifyEnabled = true`.

Missing: `App.framework` is neither stripped nor paired with a dSYM, since Xcode doesn't build it; the package and runtime C isn't compiled with hidden visibility in archives; there is no LTO, no explicit stack protector or `_FORTIFY_SOURCE`, no symbol files for Android, no keep rules for the classes JNI names, and no test that any of it holds.

### What ships

| Measure | iOS | Android | Lives in | Default |
|---|---|---|---|---|
| Strip symbols | `App.framework/App` stripped of local symbols (`strip -x`) after its dSYM is written; `Runner` by Xcode's `STRIP_INSTALLED_PRODUCT` in Release | `libapp.so` stripped by the Android Gradle plugin when it packages the app | vex-lang (`--xcode-embed`), template (Release settings), Gradle plugin | On in release and profile; never in debug |
| Split debug symbols | `App.framework.dSYM` written into `DWARF_DSYM_FOLDER_PATH`, so `xcodebuild archive` collects it beside `Runner.app.dSYM` and uploads it to App Store Connect | `ndk.debugSymbolLevel = "FULL"` set by the plugin on release variants, so the bundle carries `native-debug-symbols.zip` for Play; also copied to `build/android/` | vex-lang (debug info in release objects), plugin, CLI | On in release |
| Hidden visibility | Every C file of the program, its packages and the runtime compiled with `-fvisibility=hidden`; exports listed by name | The same; exports `JNI_OnLoad` only | vex-lang, `package:ui`'s `[c] exports` | On in every build |
| Dead code and LTO | `-ffunction-sections -fdata-sections`, `-dead_strip`, ThinLTO across the generated C, the runtime and package C | The same with `--gc-sections` | vex-lang | Dead stripping on in every build; LTO on in release, off in debug for link speed |
| Kotlin shrinking | | R8 with the plugin's consumer rules (below); `isShrinkResources = true` in the template | Gradle plugin, template | On in release |
| Stack protector | `-fstack-protector-strong` | `-fstack-protector-strong` | vex-lang | On in every build |
| `_FORTIFY_SOURCE` | `_FORTIFY_SOURCE=2`, as Apple's headers set it when optimizing, made explicit | `-D_FORTIFY_SOURCE=2` | vex-lang | On in optimized builds |
| PIE | Required for arm64, verified | Shared libraries are position independent; the loader requires it | vex-lang (verified only) | Always |
| RELRO and immediate binding | Mach-O's read-only `__DATA_CONST` after binding, which the linker does by default | `-Wl,-z,relro,-z,now`, `-z noexecstack` | vex-lang | On in every build |
| No debug machinery | DevTools, the reload loader, the debug badge and the debug checks are compiled out ([below](#no-debug-machinery-in-release)) | The same | `package:ui` | Always |

Flags that toolchains set by default (PIE, Apple's fortify, the NDK driver's defaults) are still written explicitly by `vex build`, so a toolchain change can't silently drop them, and the release check below reads them back from the binary.

**Profile builds** are release builds with symbols kept on the Mac: they share the Release configuration on iOS and the release variant's flags on Android, so profiling never measures a binary that differs from what ships.

### Kotlin shrinking and JNI (U-1213)

R8 renames and removes Kotlin code it can't see being used; C reaching Kotlin through JNI is invisible to it. The host's classes and members that `jni/host.c` looks up by name (the activity's native methods, the backend's methods called from C, the classes found with `FindClass`) are marked with an internal annotation, `org.vexlang.ui.UsedFromNative`, and `package:ui`'s Gradle plugin adds consumer rules:

```
-keepclasseswithmembernames,includedescriptorclasses class * { native <methods>; }
-keep @org.vexlang.ui.UsedFromNative class *
-keepclassmembers class * { @org.vexlang.ui.UsedFromNative *; }
```

Resource shrinking (`isShrinkResources`, on in the template's release build) can't see the drawables the backend looks up by name, so the plugin lists the app's own drawables in a generated `tools:keep` file ([Android layer](android.md), The Gradle plugin).

The template's `proguard-rules.pro` stays empty for the app's own rules. Everything else in the host is renamed. R8's `mapping.txt` goes into the bundle, where Play reads it for Kotlin stack traces, and is copied to `build/android/`.

R8 breakage shows only at run time, so the test is a run: the release APK of the template launches on an emulator and passes the same smoke test as debug (U-408). A rule that lists a member C no longer uses is harmless; a member C uses without the annotation fails that test.

### Crash symbolication (U-1212, with U-1011)

A release crash has three layers, and each needs its own file:

| Layer | Symbol file | Written by |
|---|---|---|
| The Vex program (`.vx` functions and lines) | `<name>.vxsym`, the address map of V-518, and the obfuscation map when `--obfuscate` is on | vex-lang |
| The C and Objective-C of the runtime and platform layers | `App.framework.dSYM` and `Runner.app.dSYM`; `native-debug-symbols.zip` | vex-lang, Xcode, the Android Gradle plugin |
| Kotlin | R8's `mapping.txt` | R8 |

`vex build --target ios|android` collects all of them into `build/<target>/symbols/`, next to the `.ipa` or `.aab`, with a `manifest.json` naming the build's version, build number and the UUID or build id of each binary. U-1011's crash reports carry the same ids, and `vex symbolize` (V-518) reads a report together with that folder. Store uploads carry the platform files as they do for any app; the `.vxsym` and obfuscation map are for the developer's crash pipeline and never ship in the app.

### No debug machinery in release

Restated from the [DevTools](devtools.md), [hot reload](hot-reload.md), [debug badge](debug-banner.md) and [errors](errors.md) designs, as one list the release check verifies:

| Machinery | Removed by |
|---|---|
| DevTools server, log buffer, highlight layer, `runtime/devtools.c` | `os.isDebug` in Vex, `#ifdef VEX_DEBUG` in C |
| The reload loader: the control file watcher, `dlopen` of a library from the data container, the reload entry table's `save_state` and `restore_state` | `#ifdef VEX_DEBUG` in the iOS host; `vex:runtime/reload` does nothing in release |
| The debug badge | `os.isDebug` |
| Misuse checks that stop the app | `os.isDebug`; release keeps only the recoveries in [errors](errors.md) |
| `Type.declaredAt` locations | Not emitted by vex in release |
| Reading `VEXUI_DEVTOOLS_TOKEN` and `VEXUI_LAUNCH_REPORT` | `#ifdef VEX_DEBUG`; the launch report moves behind it once U-1305 measures with a profile-only switch |

Code push (U-1207, U-1208) is not debug machinery and isn't covered by this list. Until its design is approved, a release build loads no code from outside its signed bundle; afterwards, only patches signed by a key the app was built with (section 6).

### The release check (U-1214)

`tools/release-check.sh` builds the template app in release for `ios-arm64` and `android-arm64` (each skipped with a note when Xcode or the NDK is missing) and checks the binaries with the toolchain's own readers (`nm`, `otool`, `dwarfdump`, `llvm-readelf`, `apkanalyzer`):

- **Exports.** `App.framework/App` exports only the host's entry points; `libapp.so` only `JNI_OnLoad`. Any other exported symbol fails.
- **Stripped.** No local symbols in the shipped binaries; the dSYM's UUID matches `App.framework/App`, and `native-debug-symbols.zip` holds a library whose build id matches `libapp.so`.
- **Hardening.** `__stack_chk_guard` is referenced; the Mach-O has `MH_PIE`; the ELF has `GNU_RELRO`, `BIND_NOW` and a non-executable stack, and its segments are 16 KB aligned as Play requires.
- **No debug machinery.** No symbol matching `vxui_devtools_`, `vxui_reload_` or `vxui_debug_`, and none of the strings `vxui-devtools`, `VEXUI_DEVTOOLS_TOKEN`, the reload control file's name or the badge's accessibility identifier. This replaces the check the DevTools design placed in `tools/check.sh`.
- **No machine paths.** No string with the build machine's home folder or the checkout's path.
- **Kotlin.** The host's classes not marked `UsedFromNative` are renamed in the APK's dex.
- **Size.** The release library is within 1 KB of the same build without the debug-only sources.

`tools/check.sh` runs it when Xcode and the NDK are installed, and CI runs it on every manual run.

### Cost

Measured with `tools/ios-measure.sh` and its Android counterpart before and after, and kept in U-1305's baselines. Expected, from the toolchains' usual effect on C code of this size:

| Measure | Size | Speed | Build time |
|---|---|---|---|
| Strip | Smaller: removes the symbol table, roughly a tenth to a fifth of `App.framework` | None | Negligible |
| Split symbols | None in the app; a dSYM of a few MB on the Mac | None | `dsymutil` adds about a second per release build |
| Hidden visibility, dead code | Smaller | Slightly faster: more inlining, fewer dynamic symbols to bind at launch | None |
| ThinLTO | Smaller, typically 5 to 15 % of the library | Typically a few percent faster | Release link several times slower; debug unaffected |
| R8 | Much smaller Kotlin layer | Slightly faster start | Seconds per release build |
| Stack protector, fortify | Under 2 % larger | Under 1 % slower | None |
| RELRO, `now` | None | All symbols bound at load: a few microseconds for a library with one export | None |

## 2. Obfuscation (U-1215, vex-lang)

### What survives a stripped release build

With hidden visibility and stripping, function names and C identifiers are already gone from the shipped binary; they remain only in the dSYM and `.vxsym`, which stay on the Mac. What a stripped Vex binary still holds is **data the program reads at run time**:

- `Type.name` of every type whose name is read, and the default printing of structs and enums (`Counter(title: "Taps")`);
- `fieldNames()` of every type with `fields()`, which vex-lang generates in every build;
- the case names of enums, used for printing and by `Codable`;
- `Codable` keys;
- function names and source paths in fatal error messages and in traces built with `--traces`;
- every string literal;
- the Objective-C class and selector names of the iOS layer and the Kotlin names R8 must keep, which are the framework's and the same in every app.

### `vex build --obfuscate` (vex-lang)

**Proposal (for vex-lang):** one flag for release builds, refused with `--debug`:

- **Renames diagnostic names.** `Type.name`, default printing, `fieldNames()`, enum case names when printed, and function names in fatal messages become short ids (`T4f1`, `f2`, `F9a0c`), stable for the same name and salt. Source paths and lines in fatal messages are replaced by an id the map resolves.
- **Renames C identifiers** in the emitted C, so a dSYM shared with a third party, or a symbol a platform tool prints, doesn't name the app's code.
- **Leaves behaviour alone.** `Codable` keys and enum raw values are the data format, so they stay as written. Type identity is already a hash of the fully qualified name computed at compile time, so `==` on `Type`, `AnyHashable` and element identity don't change. `os.isDebug` code is gone already.
- **Writes a map** to `build/<target>/symbols/<name>.vxmap` (JSON: id to qualified name, file and line), and `vex symbolize` reads it with the `.vxsym`. The salt is generated once per project and kept in the map; passing the previous release's map with `--obfuscate-map` keeps ids stable across releases, so crash groups don't split.

**Dropping names instead of renaming them.** `--obfuscate=strip` gives empty strings for `Type.name` and `fieldNames()` rather than ids, saving their bytes (a few KB in a large app). It breaks only tools that need names, and those are debug-only (DevTools, state transplant). Release error reports name views by type, as `body of Profile` in [errors](errors.md); renamed, they print an id that `vex symbolize` resolves, and stripped, they print `body of <view>`. Renaming is the default because it keeps reports useful.

**What the framework guarantees** so obfuscation is safe to turn on:

- `package:ui` never uses `Type.name` or `fieldNames()` as a persistent key or in a decision. Persisted cells (U-711), restored state (U-609) and store graph names (U-710) use explicit keys or type ids. A test runs the persistence and restoration suites with `--obfuscate` and compares the stored keys with a plain release build.
- Release error reports and the `ErrorSource` passed to the app's handler may carry renamed names; their doc comments say so.

**`Codable` and obfuscation.** Field names of `Codable` types stay readable in the binary, because the JSON on the wire uses them anyway: someone who can see the traffic sees them. An app that wants its domain types' names out of the binary keeps separate transfer types for JSON. A per-field key option (`key: "n"`) would let the two differ; it's not needed for this plan and is left to the language.

### String literal encryption (vex-lang)

**Proposal (for vex-lang):** literals marked for it are stored encrypted and decoded on first use:

- **Per string:** a compile-time form in the style of `#callerLocation`, such as `#obscured("https://internal.example.com")`, of type `string`. The syntax is vex-lang's to design and approve.
- **Per module:** `obscure-strings = ["lib/config"]` in `package.toml`'s `[build]` table encrypts every literal in those modules.
- Each build picks a random key; a literal is XORed with a keystream from it and decoded once into the heap, where it then lives as any string does.
- **Cost:** off by default. Each marked literal costs its own length plus a few bytes, and one decode of its length on first use; none after.

### What obfuscation does not protect against

- **Running the app.** The decoded strings, the real values of fields and every network request exist in memory and can be read with a debugger or a hooking tool on a jailbroken or rooted phone, or in a simulator build the attacker makes from a decrypted package.
- **Encrypted strings.** The key is in the binary next to them. Encryption stops `strings` and a quick search, nothing more.
- **Control flow and logic.** The machine code is all there; obfuscation renames, it doesn't restructure. A determined reader recovers what a function does.
- **Platform names.** UIKit and Android view classes, the framework's own Objective-C and kept Kotlin names, and every system API the app calls are visible and the same for all Vex apps.
- **Secrets.** See the rule for secrets above. Obfuscation is never a reason to ship one.

Obfuscation is worth turning on to keep casual readers from learning an app's internal names and endpoints from a quick look, and to keep competitors' cost of copying higher. It's not a security boundary, and the docs say that in its first sentence.

## 3. Data and network

### Secure storage (U-813, split from U-805)

**Proposal:** `package:ui/storage` gains `SecureStorage`, a small key-value store of strings and `Bytes` for secrets the app receives at run time:

```swift
let secure = SecureStorage()                                       // the app's default store
try await secure.write("refreshToken", value: token)
let token = try await secure.read("refreshToken")                  // string?
try await secure.delete("refreshToken")

let vault = SecureStorage(name: "vault", access: .whenUnlocked, requiresAuthentication: true)
```

| | iOS | Android |
|---|---|---|
| Kept in | Keychain generic password items, service = app id + store name | A file in the app's no-backup folder, each value encrypted with AES-256-GCM under a key in the Android Keystore, StrongBox when the device has one |
| `access: .afterFirstUnlock` (default) | `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` | Key usable once the user has unlocked since boot |
| `access: .whenUnlocked` | `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` | Key with `setUnlockedDeviceRequired` |
| `requiresAuthentication: true` | Access control with `.userPresence`; reads show the system prompt | Key with user authentication required; reads go through `BiometricPrompt` (U-1114) |
| Backup | Never (`ThisDeviceOnly`) | Never: the no-backup folder, and the template's backup rules exclude it |
| After reinstall | Keychain items survive deletion; the store clears them on the first launch after a reinstall, by a marker kept in preferences | The Keystore key is deleted with the app; the file is gone too |

- **Errors** are a `SecureStorageError` enum: `locked` (the device is locked for this access level), `authenticationFailed`, `cancelled`, `keyInvalidated` (biometrics changed; the value is deleted and the app must sign in again) and `unavailable(reason:)`.
- **Async** because a read can show a system prompt and Keystore operations can take milliseconds; calls run off the main thread and resume on it.
- **Headless:** an in-memory store with the same errors, which tests can set to fail.
- **What it doesn't do:** protect against code running inside the app, or a debugger on a rooted phone reading the decrypted value. It protects values at rest, from backups, from other apps and from someone holding a locked phone.
- **Cost:** a Keychain or Keystore call per read, typically under a few milliseconds; size a few KB of platform glue. No cost to apps that don't use it.
- **Tests:** headless tests of the API and errors; simulator and emulator tests of write, read, delete, the access levels, a reinstall (the marker) and, on Android, a Keystore key that no longer exists.

The template's `AndroidManifest.xml` gains `android:dataExtractionRules` and `android:fullBackupContent` files that exclude the secure store, so a restore to a new phone never brings back values whose key stayed on the old one. The [secrets rule](#threat-model) opens `SecureStorage`'s doc comment.

### TLS and pinning (vex-lang)

`vex:http` and `vex:net` verify certificates and host names by default and need TLS 1.2 or later. What the framework needs from them, filed for vex-lang:

- **Pinning.** `pins: [Pin]` on `http.Client` and `net.connectTls`: SHA-256 hashes of a certificate's public key (SPKI), per host pattern, at least two (one a backup key not in use), with an optional expiry after which pins are ignored rather than locking out an app that wasn't updated. A mismatch throws `NetError.certificate`. Pinning is off by default; the docs recommend it only for apps that control both ends and can rotate keys through an app update.
- **TLS 1.3 on Apple systems.** `vex:net` uses Secure Transport there today, which stops at TLS 1.2 and is deprecated; Network.framework gives TLS 1.3.
- **TLS on Android** (already listed under Language dependencies).
- **The cleartext policy** below.

`verifyCertificate: false` stays for tests. **Proposal:** in a release build of an app, `package:ui` refuses to start when the policy hook reports that a client was made with it, rather than letting it ship; debug builds print a warning.

### No cleartext (U-814)

**iOS.** The template's `Info.plist` has no `NSAppTransportSecurity` key, so App Transport Security is on with its defaults, and the docs say never to add `NSAllowsArbitraryLoads`. But ATS governs the system's URL loading only: `vex:http` opens its own sockets, which ATS doesn't see.

**Android.** The template gains `res/xml/network_security_config.xml`, named by `android:networkSecurityConfig`:

```xml
<network-security-config>
    <base-config cleartextTrafficPermitted="false">
        <trust-anchors><certificates src="system" /></trust-anchors>
    </base-config>
</network-security-config>
```

and a debug-only copy in `src/debug/res/xml/` that also allows cleartext to `localhost` and `10.0.2.2` (a dev server on the Mac) and trusts user-added certificates (a debugging proxy). The platform applies this to its own HTTP stacks and reports it through `NetworkSecurityPolicy`, but native code is expected to ask.

**Proposal:** both hosts read the platform's policy at start (the ATS keys of the bundle's `Info.plist`; `NetworkSecurityPolicy.isCleartextTrafficPermitted(host)`) and install it in `vex:http` and `vex:net` through a process-wide cleartext hook (vex-lang). An `http://` request or a plain `net.connect` to a host the policy refuses then throws, as the platform's own stacks do. Default: cleartext refused in release and debug alike, except the debug hosts above.

- **Tests:** on the simulator and emulator, an `http://` request to a test server fails, `https://` succeeds, and the debug exception reaches the Mac's loopback; the release check reads the merged manifest and the built `Info.plist`.
- **Cost:** one policy lookup per connection.

### Safe logging (U-815)

- **The framework logs nothing from the app's data in release.** Its release messages, the reports passed to the app's error handler, carry the message, the view type and the source, never state values, text or properties.
- **Secure fields are redacted everywhere outside the platform view** (U-532): DevTools shows `••••` with the length, even in debug builds; the headless print shows `secure` and bullets; error messages and crash context never include them. A view test reads a secure field's value through its binding, not the print.
- **Standard output in release.** The Android host forwards standard output and error to logcat. **Proposal:** in release builds it doesn't, so a stray `println` with a token never reaches the system log, which any developer with a USB cable can read; `[app] release-logs = true` keeps the forwarding for apps that want it. iOS doesn't collect standard output into the system log, so it needs no change.
- **App code** is advised, in the docs, to log through `if os.isDebug { ... }`, which leaves release builds without the code or its strings.
- **Tests:** a release build's view test writes a token into a secure field and into state, triggers an error report and a crash report, and checks that the token appears in none of them; the Android release smoke test checks that `println` output doesn't reach logcat.
- **Cost:** none.

## 4. Integrity packages (U-1119, U-1120)

Both are first-party packages, designed and approved before they're built, versioned with the framework, and never added to the template. They return information for the app's server to judge; neither decides anything on the device.

### Attestation (U-1119)

**Proposal:** a package `attest` with one flow on both platforms:

1. The app asks its server for a one-time challenge.
2. `try await attest.token(challenge: bytes)` returns an `AttestationToken`: on iOS an App Attest attestation the first time (a key made with `DCAppAttestService`, attested against the challenge's hash) and an assertion with that key afterwards; on Android a Play Integrity token from a standard request whose request hash is the challenge's hash.
3. The app sends the token to its server, which verifies it with Apple's or Google's service and decides.

- `attest.isSupported` is false on simulators, emulators, iOS devices without App Attest and Android devices without Play services; `attest.deviceCheckToken()` gives the older DeviceCheck token on iOS as a fallback.
- The package documents the server's side (what to verify, keeping the attested key, replay protection) but ships no server code.
- **Cost:** a network round trip to Apple or Google per token, done only when called; on Android the Play Integrity client library, about a few hundred KB.
- **Tests:** headless fake tokens; on devices, the flow against a test server that verifies with the vendors' test modes. Simulators and emulators test only `isSupported` and the errors.

### Device integrity (U-1120)

**Proposal:** a package `integrity` giving signals, not verdicts:

```swift
let report = integrity.check()        // IntegrityReport
report.debuggerAttached               // bool
report.signals                        // [IntegritySignal]: .jailbreakFiles, .rootBinaries, .writableSystem, .hookingLibraries, .signatureMismatch, .emulator, ...
```

- **iOS:** the debugger through `sysctl` (`P_TRACED`); jailbreak through known files and URL schemes, writable system folders, and unexpected libraries loaded into the process.
- **Android:** the debugger through `TracerPid` and `Debug.isDebuggerConnected`; root through known binaries, packages and properties; the installed signing certificate compared with one the app names; the emulator through build properties.
- **Honest limits**, in the package's first doc comment: every check runs in a process the attacker controls and is bypassed by hiding tools that are a download away. The signals catch careless tampering and unmodified rooted phones. They are inputs to a server's decision, alongside attestation, and must never be the only gate, nor a reason to refuse users who rooted their own phone without asking.
- **Default:** off; nothing runs until the app calls `check()`. **Cost:** a few milliseconds per call (file checks); size a few KB.
- **Tests:** headless fakes; simulator and emulator runs check that a clean device reports nothing and that an emulator is reported as one.

## 5. Privacy and UI protection

### Secure fields (U-532)

`TextField.secure` (U-515) already hides its text with the platform's secure entry, which also keeps the system from caching it for suggestions, and turns off correction and autofill learning. U-532 adds what this doc needs: the redaction of section 3, copy and cut disabled, and on Android `FLAG_SECURE` on the window while a secure field has focus, so the keyboard's view of it and the screen behind it don't appear in captures. iOS already leaves secure entry out of screenshots and recordings. Default: on for every secure field. Cost: none.

### Sensitive content (U-533)

**Proposal, new public API:** one modifier marks a subtree as sensitive:

```swift
/// Returns this view marked as showing sensitive content, which is hidden
/// from screen captures and covered in the app switcher.
pub fn sensitive(_ isSensitive: bool = true) -> View
```

```swift
CardDetails(card).sensitive()
```

While any mounted view is sensitive:

| | iOS | Android |
|---|---|---|
| Screenshots and recordings | The view's native view is placed inside the content layer of a secure text field, which the system leaves out of captures and mirroring | `FLAG_SECURE` on the window: captures, recordings and non-secure displays show black for the whole window, not only the view |
| App switcher | A cover (the app's launch screen colour with its icon) added when the scene becomes inactive and removed when it becomes active again, so the switcher's snapshot shows the cover | `FLAG_SECURE` blanks the recent apps thumbnail; with `.sensitive()` only for the switcher, `setRecentsScreenshotEnabled(false)` on Android 13 and later |
| DevTools and headless print | Values of the subtree's text shown as bullets, as for secure fields | The same |

- **Window-wide on Android.** The platform has no per-view capture protection, so the whole window is protected while one sensitive view is mounted. The doc comment says so.
- **iOS relies on an internal view of the system's text field.** It isn't documented API and may change in an iOS release, so the simulator tests run it on every iOS in the [supported window](platform-versions.md); if the layer is missing, the modifier falls back to covering the view whenever the scene's capture state is active, and the app switcher cover still applies. A screenshot can't be prevented on iOS except by this trick; the system notifies after it's taken.
- **Layout is unchanged.** The secure container measures and places as the view does; no extra element in the tree.
- **Name.** `sensitive` reads as an assertion about the content, takes the `bool` defaulting to `true` that the [conventions](conventions.md) ask of modifiers that turn something on, and doesn't promise more than it does. Alternatives considered: `private`, which reads like visibility; `concealed`, which suggests the view is hidden on screen.
- **Later, if asked for:** `Environment.isScreenCaptured`, so an app can change what it shows while the screen is recorded or mirrored, and options to pick only captures or only the switcher.
- **Tests:** headless prints with bullets; on the simulator, a screenshot through `simctl io screenshot` shows the view's area blank and the switcher snapshot shows the cover; on the emulator, `adb exec-out screencap` is black and the window has `FLAG_SECURE` while the view is mounted and loses it after.
- **Cost:** one container view per sensitive subtree; nothing when unused.

### Clipboard (with U-802)

Copying a value with `sensitive: true` marks it local to the device and expiring (iOS: `localOnly` and an expiration date, so Universal Clipboard doesn't send it) and hides it from the clipboard preview (Android 13 and later: `ClipDescription.EXTRA_IS_SENSITIVE`). A parameter on U-802's copy call, approved with U-802.

### Privacy manifest and usage strings (U-816)

- **The app's manifest.** The template keeps `ios/Runner/PrivacyInfo.xcprivacy`, user-owned, declaring no tracking and the required-reason APIs `Runner` and the host use (today the system boot time, for frame timing).
- **`App.framework`'s manifest.** The Vex code ships as its own framework, which Apple reads separately. **Proposal:** packages declare their required-reason API uses and collected data in a `[privacy.ios]` table of `package.toml` (`package:ui`, `vex:storage`'s use of file timestamps, U-805's `UserDefaults`), and `vex build --xcode-embed` writes `App.framework/PrivacyInfo.xcprivacy` merged from every package the app builds with. The table is owned by the `ui` extension (V-515's extension-owned tables).
- **Usage strings.** iOS stops an app that asks for a permission without its `Info.plist` usage string. Usage strings are the app's text and stay in its native project, but a package that asks for a permission (U-804, camera, location) declares which keys it needs, and the build fails with the missing key's name and an example line. On Android the permissions come from the packages' manifest entries (U-1103), and the docs list what each first-party package adds.
- **Permission prompts.** U-804's API asks at the moment of use, never at launch, and exposes the status first so the app can explain before the system prompt. The docs say so; the framework never requests a permission by itself.
- **Tests:** the template check validates the built app's merged privacy manifest with `plutil` and that it lists every package's entries; a test package that asks for the camera without the key fails the build with the expected message.

## 6. Deep links and native boundaries

### Incoming URLs (U-610, with U-608)

Every incoming URL, from a link, a notification or another app, is untrusted input:

- **Only declared routes.** U-608's routes match a URL against the app's declared patterns; anything else goes to the app's `onUnknownLink` and opens nothing. No route builds a screen from a type name or a path segment.
- **Typed parameters.** Parameters are parsed to the route's types (`int`, an enum, a string with a length limit) before the screen exists; a parse failure is an unknown link.
- **No actions from a link alone.** A link may open a screen; a screen that changes something (pays, deletes, signs out) asks the user first. The docs say so and the routes API has no way to run an action on open.
- **Verified links preferred.** The docs and `vex` set-up commands steer to universal links (Associated Domains) and Android App Links with `autoVerify`, which other apps can't claim; custom schemes are for returning from flows the app started, since any app can register the same scheme.
- **No secrets in URLs.** Tokens never travel in a link or a custom scheme callback; sign-in uses the system's authentication sessions with PKCE (a later package).
- **Only one exported activity** in the template, `MainActivity`.
- **Tests:** headless tests of the route matcher with malformed, over-long, percent-encoded, Unicode and path-traversal URLs, and a fuzz target for the parser; simulator and emulator tests open links through `simctl openurl` and `adb shell am start -d`.
- **Default:** always. **Cost:** a parse per link.

### The C and JNI boundary (U-1216)

The patch buffer and the event stream cross between Vex, C, Objective-C and Kotlin many times a frame:

- **Checked in every build.** The decoder already stops on malformed buffers, unknown ids, stale generations, a `create` of a live id and an insert into a leaf, in release too (the Android layer design, Errors). The event sink does the same for events: a known kind, a live id and generation, payload lengths within the record.
- **Strings.** Text crosses as UTF-8 with an explicit length; JNI text is converted from UTF-16 with `GetStringRegion` and the runtime's converter, never through `GetStringUTFChars`, whose modified UTF-8 differs from UTF-8 for some characters.
- **No unbounded copies.** Every read from a buffer goes through the bounds-checked reader; no `strcpy`, `sprintf` or variable-length array in the runtime or the platform layers, enforced by a grep in `tools/check.sh`.
- **References.** JNI local references are released inside loops or wrapped in local frames; global references are only the documented two.
- **Fuzzing.** libFuzzer targets for the patch decoder, the event sink and the text measurement request, under the address and undefined behaviour sanitizers, with a seed corpus from the view tests. `tools/check.sh --fuzz` runs each for a fixed time; CI runs them longer.
- **Cost:** the checks exist already; fuzzing costs only CI time.

### Hot reload and code push

- The reload loader exists only in debug builds and is verified absent by the release check (section 1).
- Code push (U-1207, U-1208) is designed separately. This doc sets its security requirements, which U-1207 must meet: patches signed with a key that never ships in the app, verified with a public key built into it before anything is loaded; a version that only goes forward, so an old signed patch can't be replayed; off unless the app turns it on; and an honest statement of what each store's rules allow for native code, which differs from interpreted code. The security review (U-1307) checks U-1207 against this list.

## 7. Supply chain (mostly vex-lang)

| Item | State | Lives in |
|---|---|---|
| **Package checksums.** `package.lock` records a SHA-256 hash of each package version; every build checks it. `vex get` checks new versions against the checksum log. | Built (V-607). The public log isn't running, so its check is off by default. | vex-lang: run the public log and turn the check on (listed below) |
| **Reproducible builds.** The same sources, lock file and toolchain give the same `App.framework` and `libapp.so`, byte for byte, on any machine. | Not built. | vex-lang: no absolute paths (`-ffile-prefix-map`) or timestamps in outputs, deterministic archives, a fixed order of inputs. Vex UI: U-1217 tests the app library; the signed `.ipa` and `.aab` aren't reproducible, since signing and the platform tools add their own data. |
| **SBOM per release build.** | Not built. | vex-lang: `vex build --sbom <file>` in SPDX JSON, listing the toolchain, the standard library's C (SQLite, zlib) with versions, and every package with its lock hash. Vex UI (U-1217): `vex build --target ios|android` writes `build/<target>/sbom.spdx.json`, adding the native components the framework brings (the Android Gradle plugin version its Gradle plugin pins; the host itself takes no libraries). |
| **Signed toolchain releases.** | Not built. | vex-lang: SDK archives signed and checksummed, macOS binaries notarized, and verified by the installer and self-update. Vex UI: U-1209 signs the framework's archives the same way. |

The framework's own repository pins its toolchain by commit (`VEX_COMMIT`). The template's Gradle wrapper names its Gradle version but no checksum; U-1217 adds `distributionSha256Sum` to `gradle-wrapper.properties`, so a changed download fails the build.

## 8. Security review (U-1307)

Before 1.0, a review against this doc, done by someone who didn't build the part under review, with the result recorded in the decisions log. The checklist:

- [ ] Release check (U-1214) passes on both platforms, for the template and every sample app (U-1304).
- [ ] Crash reports from a release build of each sample app symbolicate to `.vx` lines, C lines and Kotlin lines from `build/<target>/symbols/`, with and without `--obfuscate`.
- [ ] R8: each sample app's release APK passes its integration tests.
- [ ] No secrets in the template, the samples or the docs' examples; the secrets rule is on the security docs page and in `SecureStorage`'s and string encryption's doc comments.
- [ ] Secure storage: access levels, reinstall, backup exclusion and key invalidation tested on devices.
- [ ] Network: cleartext refused on both platforms in release; the debug exception limited to the debug variant; pinning tested with a matching, a mismatched and an expired pin set.
- [ ] Logging: no secret in logs, error reports or crash reports (U-815's test); release logcat silent.
- [ ] Secure fields and `.sensitive()` absent from screenshots, recordings and the switcher on every supported iOS and Android version.
- [ ] Privacy manifests valid and complete; every package's usage keys checked.
- [ ] Deep links: fuzzed; no route performs an action on open; only `MainActivity` exported.
- [ ] Boundaries: fuzz targets run clean for the agreed time; the grep for unbounded copies passes.
- [ ] Debug machinery absent from release; code push's design (U-1207) meets section 6's requirements, or code push is not in 1.0.
- [ ] Integrity packages, when shipped, carry their honest-limits text, and attestation verifies end to end against a test server.
- [ ] Supply chain: SBOMs produced for the samples; toolchain and framework archives signed; the checksum log check on.
- [ ] Every vex-lang item marked as blocking 1.0 below has shipped.
- [ ] A dependency review of the Gradle plugin's pinned libraries and the toolchain's bundled C for known vulnerabilities.

## Plan

| Task | Phase | Blocks 1.0 | Depends on |
|---|---|---|---|
| **U-1211** Release hardening | 12 | Yes | vex-lang hardening flags, LTO |
| **U-1212** Split debug symbols and the symbols folder | 12 | Yes | V-518, vex-lang release debug info; U-1011 |
| **U-1213** Kotlin shrinking and keep rules | 12 | Yes | U-401, U-410 |
| **U-1214** Release check | 12 | Yes | U-1211 to U-1213 |
| **U-1215** Obfuscation in app builds | 12 | No | vex-lang `--obfuscate`, string encryption |
| **U-1216** Boundary checks and fuzzing | 12 | Yes | U-402 for the JNI part |
| **U-1217** SBOM and reproducible app libraries | 12 | No | vex-lang SBOM, reproducible builds |
| **U-813** Secure storage | 8 | Yes | U-1114 for authentication |
| **U-814** Network security defaults | 8 | Yes | vex-lang cleartext hook |
| **U-815** Safe logging | 8 | Yes | U-532 |
| **U-816** Privacy manifests and usage strings | 8 | Yes | U-804, U-1103, V-515 |
| **U-532** Secure field protection and redaction | 5 | Yes | U-515 |
| **U-533** `.sensitive()` | 5 | No | Owner's approval of the API |
| **U-610** Incoming link validation | 6 | Yes | U-608 |
| **U-1119** Attestation package | 11 | No | Its own approved design |
| **U-1120** Device integrity package | 11 | No | Its own approved design |
| **U-1307** Security review | 13 | Yes | All of the above marked Yes |

## New public API

Each needs the owner's approval before it is built:

- `View.sensitive(_ isSensitive: bool = true)` (U-533).
- `SecureStorage(name:access:requiresAuthentication:)` with `read`, `write`, `delete`, the `SecureAccess` enum and `SecureStorageError` (U-813), in `package:ui/storage`.
- `sensitive:` on U-802's clipboard copy.
- `[app] release-logs` (U-815) and `[privacy.ios]` (U-816) in `package.toml`.
- `vex build --target ios|android --obfuscate` and the `symbols/` and `sbom.spdx.json` outputs (U-1212, U-1215, U-1217).
- The `attest` and `integrity` packages (U-1119, U-1120), each in its own design.

## Language features used

- `os.isDebug` and `VEX_DEBUG` removing debug code from release builds (V-621).
- `[c] exports` and hidden symbols in shared and reloadable libraries (V-500, V-616).
- `-dead_strip` in incremental builds.
- `package.lock` hashes and the checksum log client (V-607).
- `vex:net` and `vex:http` certificate and host name checks (V-608, V-601).
- Type identity as a compile-time hash of the qualified name.

## Language features missing

For `../VEX/BACKLOG.md`; the vex-lang owner assigns IDs. Items marked **1.0** block Vex UI's 1.0.

1. **Release hardening flags (1.0).** `-fvisibility=hidden` for the generated C, the runtime, the standard library's C and package C in every output, archives included, with exports only by name; `-ffunction-sections -fdata-sections` and dead stripping (`-dead_strip`, `--gc-sections`) in every output; `-fstack-protector-strong`; `-D_FORTIFY_SOURCE=2` in optimized builds; `-Wl,-z,relro,-z,now,-z,noexecstack` and 16 KB page alignment for Android; PIE verified. Written explicitly rather than left to driver defaults.
2. **LTO for release libraries.** ThinLTO across all the C of a `--shared`, `--xcode-embed` or Android build in release, with an opt-out.
3. **Split debug information in release (1.0).** Release objects compiled with line-table debug information (`-gline-tables-only`) without `VEX_DEBUG`; `--xcode-embed` writes `App.framework.dSYM` into `DWARF_DSYM_FOLDER_PATH` with `dsymutil` and strips the framework; Android `--shared` libraries left unstripped with debug information so the Android Gradle plugin strips them and packages `native-debug-symbols.zip`; no machine paths in debug information (`-ffile-prefix-map`).
4. **V-518 release symbols and `vex symbolize` (1.0).** Already filed; needed by U-1212 and U-1011.
5. **`vex build --obfuscate`.** Renaming `Type.name`, default printing, `fieldNames()`, printed enum case names, function names and source paths in fatal messages, and C identifiers, with a map file, `--obfuscate-map` for stable ids across releases, `--obfuscate=strip`, and `vex symbolize` reading the map; `Codable` keys and raw values unchanged; refused with `--debug`.
6. **String literal encryption.** A per-string compile-time form (syntax for vex-lang to design, such as `#obscured("...")`) and a per-module `obscure-strings` setting in `package.toml`, decoded once on first use.
7. **Pinning in `vex:net` and `vex:http`.** SPKI SHA-256 pins per host pattern, a backup pin required, an optional expiry.
8. **A process-wide cleartext policy (1.0).** A hook `vex:http` and `vex:net` consult before any connection without TLS, which a framework sets from the platform's policy.
9. **TLS 1.3 on Apple systems.** Network.framework in place of Secure Transport in `vex:net`.
10. **TLS on Android in `vex:net` (1.0).** Already listed under Language dependencies, now needed before 1.0: the network defaults mean nothing on Android without it.
11. **The public checksum log (1.0).** Run it, and turn `vex get`'s check on by default.
12. **Reproducible builds.** No absolute paths or timestamps in outputs, deterministic archives, a fixed input order, and a test that builds in two folders give identical libraries.
13. **SBOM.** `vex build --sbom <file>` in SPDX JSON: the toolchain, the standard library's bundled C with versions, packages with lock hashes; extensions can add components.
14. **Signed toolchain releases (1.0).** SDK archives signed and checksummed, macOS binaries notarized, verified by the installer and self-update.
15. **Later: wiping secrets.** A way to clear `Bytes` that held key material when done, which `vex:crypto` lists as a limit today.

The fix already queued in vex-lang for modules imported only under `os.isDebug` (DevTools, Release size) keeps their C out of release builds and is needed by U-1214's size check.

## Decisions

- **Obfuscation's default.** Opt-in with `--obfuscate`, not on by default. Release builds already strip symbols and hide them, so default renaming would complicate every crash report for little gain.
- **Release standard output on Android.** Silenced by default, as on iOS; `[app] release-logs = true` keeps it.
- **`verifyCertificate: false` in release.** Refused: the connection throws a TLS error saying verification can't be turned off in release and pointing to pinning, which is the tool for self-signed devices on a local network. The compiler also warns where the literal `false` is written.
- **`.sensitive()` on Android.** The window is protected while any sensitive view is on screen, documented as window-wide.

## Alternatives

| Alternative | Why not |
|---|---|
| Obfuscating the generated C with a control-flow obfuscator | Large size and speed costs, slower builds, harder crash reports, and still undone by running the app. Renaming covers what a stripped binary actually reveals |
| Encrypting every string by default | Costs size and a decode per string for little gain: the key is in the binary |
| Root and jailbreak detection in `package:ui` | Every app would pay for checks most don't want, and refuse legitimate users when they misfire; as an opt-in package it is the app's choice |
| Pinning in the template by default | An app that can't rotate its pins locks its users out when a certificate changes; pinning is for apps that plan for it |
| Encrypted preferences instead of secure storage | Preferences are for settings; a separate store with per-item access levels and no backup is clearer and maps to what each platform provides |
| Relying on ATS and the network security config alone | Neither sees `vex:http`'s own sockets |
