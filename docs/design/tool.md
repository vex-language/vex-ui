# App commands and project layout

Status: proposed (2026-12-03). U-109.

Every command is a `vex` command (vex-ui PR #11): the framework has no tool of its own. It is installed into the SDK as the extension `ui` (vex-lang V-515, [design](https://github.com/vex-language/vex-lang/blob/main/docs/design/sdk.md#frameworks-and-extension-commands)) and adds to `vex` what apps need. This doc fixes the command names and flags, the extension's manifest, the layout of an app project and how a build works. Where a real choice exists it is marked **Proposal** with the alternatives. Changes this design needs in V-515 are marked **V-515 change** and collected at the end.

## Goals

- **One verb per job, and the verbs the user already knows.** `vex new`, `vex run`, `vex build` and `vex test` work on an app the way they work on a program; only what has no built-in counterpart gets a new name.
- **No Xcode or Gradle project to set up or maintain.** The user writes Vex and `package.toml`; the native host projects are generated.
- **Few new top-level names.** Every extension command takes a name from `vex`'s single namespace, so the framework adds two.
- **Scriptable.** Everything an editor or CI needs has machine-readable output.

## How commands reach the framework

V-515 lets an extension add commands, templates and doctor checks, but built-in commands can't be replaced. `run`, `build`, `test` and `clean` are built-ins, and an app needs its own version of each.

**Proposal (V-515 change): an extension claims a project table, and built-in commands hand projects with that table to it.** The extension's manifest names a top-level table of `package.toml`, here `[app]`, and the built-in commands it takes over for projects that have it: `run`, `build`, `test` and `clean`. When one of those runs on a project whose `package.toml` has `[app]`, `vex` hands the whole command line, unparsed, to the extension's executable. For every other project the built-in runs as today, and built-ins still can't be replaced anywhere else. `vex` sets `VEX_EXTENSION=ui` in the child's environment, and a `vex` started with it set never hands a command on, so the framework calls `"$VEX" build ...` to compile without looping back to itself.

The result: `vex run` in an app folder runs the app on a phone, in a program folder runs the program, and the user never has to know which kind of project picks which spelling.

| Option | Why not chosen |
|---|---|
| A separate command for apps: `vex app run`, `vex app build`, `vex app test` (works with V-515 as it is) | Two spellings for "run this project", chosen by project kind; `vex run` in an app folder would silently run `main` on the Mac. Kept as the fallback if the V-515 change is refused. |
| App knowledge in the built-ins (`vex run --ios`, as in the old V-303) | The toolchain would learn about devices, signing and host projects, which the architecture keeps out of vex-lang. |
| Pre- and post-hooks around each built-in | Run and build for an app share nothing with the built-ins' run and build; hooks would need one escape hatch per step. |

## Commands

| Command | Kind | Reaches the framework through |
|---|---|---|
| `vex new --template app <name>`, `vex new --app <name>` | built-in, template from the extension | V-515 templates; `--app` is a **V-515 change** |
| `vex run` | built-in, handed on in app projects | claimed project table (**V-515 change**) |
| `vex build` | built-in, handed on in app projects | claimed project table |
| `vex test` | built-in, handed on in app projects | claimed project table |
| `vex clean` | built-in, handed on in app projects | claimed project table |
| `vex doctor` | built-in, with the extension's checks | V-515 doctor checks |
| `vex devices` | extension command | V-515 commands |
| `vex logs` | extension command | V-515 commands |
| `vex help`, `vex version` | built-in, listing the extension | V-515 help; extension version is a **V-515 change** |

`check`, `fmt`, `doc`, `get`, `emit-c`, `lsp` and `dap` work on app projects unchanged: an app is ordinary Vex.

Flags follow the built-ins' spelling: single-dash `-filter` and `-timeout` as in `vex test`, double-dash elsewhere, `--target` and `--debug` meaning what they mean for programs.

### Creating an app

```sh
vex new --template app todo --id com.acme.todo
vex new --app todo                       # the same, with id com.example.todo
```

**Proposal: one verb, `vex new`, with `--app` as the shorthand for `--template app`.** `--app` sits beside the existing `--lib`, so the three kinds of project read alike: `vex new todo`, `vex new --lib charts`, `vex new --app todo`. `--id` sets the app id; its default is `com.example.<name>`. Every other value has a default the user changes in `package.toml`.

| Option | Why not chosen |
|---|---|
| `vex create todo` (asked about by the owner) | A second verb for the job `vex new` already does. It could only be an extension command, so it would show under `ui` in `vex help`, away from `new`, and couldn't share `new`'s flags or checks (valid names, empty folder). Users would ask what the difference is; there would be none. |
| `vex new --template app` only, no shorthand | Correct but long for the command every app starts with; needs no V-515 change. Acceptable if the shorthand is refused. |
| Apps as the default of `vex new` once the framework is installed | The same command would make different projects on different machines. |

### Running

```sh
vex run [--device <id or name>] [--target ios|android] [--release] [--machine]
```

- Builds the app, installs it on the device, launches it, streams its logs and keeps a hot reload session open (U-1004, U-1005). Keys in the terminal: `r` hot reload, `R` hot restart, `q` stop the app and quit.
- `--device` takes an id or a name from `vex devices`; a name may be a unique prefix, matched without case. A simulator or emulator that is off is booted first.
- Without `--device`: the only running device; else, in a terminal, a numbered choice of them; else an error listing them. `--target ios` or `--target android` narrows the choice to one platform.
- An app's `vex run` is a debug build by default, unlike a program's, because hot reload and symbols are the point of the loop; `--release` builds it optimised and without reload.
- `--machine` replaces the keys and coloured output with JSON lines on stdout (build progress, the device, log lines, reload results, exit) and takes commands as JSON lines on stdin (`reload`, `restart`, `stop`). Editor plugins drive runs through it (U-1012, V-513).

### Devices and logs

```sh
vex devices [--json] [--watch] [--boot <id or name>]
vex logs [--device <id or name>]
```

`vex devices` lists every place an app can run: connected phones, simulators and emulators, running or not, with platform, kind, OS version and state (`running`, `off`, `connected`, `unauthorised`). `--boot` starts a simulator or emulator. `--json` prints the list as JSON; `--watch` with `--json` prints a new list whenever it changes, for device pickers. Creating simulators and emulators stays in Xcode and Android Studio.

`vex logs` streams the app's logs from a device without building or reinstalling it, for an app started from the home screen or by `vex test`.

**Proposal: one `devices` command, not `devices` and `emulators`** (U-1003). `vex run --device` boots what is off, so listing what can run and booting it are one question. A separate `emulators` command would take another top-level name for a second list of nearly the same things.

### Building for the stores

```sh
vex build --target ios [--export app-store|ad-hoc|development] [--debug] [--build-number <n>]
vex build --target ios-sim [--debug]
vex build --target android [--format aab|apk] [--debug] [--build-number <n>]
```

| Target | Output in `build/` |
|---|---|
| `ios` | `ios/<Name>.ipa`, exported for the App Store unless `--export` says otherwise, and `ios/<Name>.app.dSYM` |
| `ios-sim` | `ios-sim/<Name>.app`, for simulators and for CI tests |
| `android` | `android/<name>.aab`, or with `--format apk` one APK for every processor, and `android/native-debug-symbols.zip` |

- A build is optimised and release-signed by default, as `vex build` is optimised for programs; `--debug` builds without optimisations and signs for development.
- `--target` is required: an app has no host platform to default to. Finer names from vex-lang's targets (`android-arm64`, `ios-sim-arm64`) build only those processors.
- `--build-number` overrides `build` from `[app]`, for CI that counts builds itself.
- iOS signs with the team in `[app.ios]`; Android with the upload key named by `signing.toml` (git-ignored) or, on CI, by `VEX_ANDROID_KEYSTORE`, `VEX_ANDROID_KEYSTORE_PASSWORD`, `VEX_ANDROID_KEY_ALIAS` and `VEX_ANDROID_KEY_PASSWORD`. U-1203 to U-1205 design signing on CI and uploading to the stores; `--flavor` is reserved for U-1202.

### Tests

```sh
vex test [-filter <text>] [-timeout <seconds>]
vex test --device <id or name> [-filter <text>] [-timeout <seconds>]
```

Without `--device`, the framework runs the built-in `vex test`: the project's `*_test.vx` files on the headless backend, on the Mac or PC. With `--device` it builds a test app holding those tests and the whole-app tests in `integration/`, runs it on the device with native views, and reports results in the same format and exit status as `vex test`. Which tests suit which backend is U-110's decision; the command is fixed here.

### Icons and launch screen

**Proposal: no `icons` command** (U-1007 becomes part of the build). Because the host projects are generated (below), every build writes the icons and launch screen from `[app.icon]` and `[app.splash]`, cached by the source image's hash, so there is no generated file to forget to refresh or commit. `vex doctor` in an app folder checks the source image: square, at least 1024 pixels, opaque. The alternative, a `vex icons` command writing into committed host projects, only exists because those projects are committed.

### Doctor

`vex doctor` runs its own checks and then the extension's, printed under `ui` in the same format. The built-in already checks Xcode, the Android SDK, the NDK and a JDK for its cross-compilation targets; the extension checks only what apps need on top:

| Check | Looks for |
|---|---|
| `xcode` | Full Xcode selected, not only the Command Line Tools; the oldest version the framework supports; licence accepted (macOS only) |
| `ios-simulators` | At least one iOS simulator runtime (macOS only) |
| `android-sdk` | `platform-tools` (adb), the build tools and the platform the framework compiles against, and a JDK new enough for the pinned Gradle |
| `android-emulators` | At least one Android virtual device, or a connected phone |
| `devices` | Connected phones that are locked, unpaired or unauthorised for debugging |
| `project` | In an app folder: the `[app]` fields, the icon image, and a signing identity for `[app.ios].team` when one is set |

iOS checks are skipped elsewhere than macOS. Problems are warnings except where the project can't build at all on this machine, matching the built-in's exit status rule. Nothing is installed.

### Clean

In an app project `vex clean` removes the project's `build/` folder (outputs, generated host projects, their native build caches) and then runs the built-in `vex clean` with the same flags. It always does what `vex clean` does elsewhere, plus the app's own folder.

### Help and version

`vex help` lists `devices` and `logs` under `ui`. `vex help run` (and `build`, `test`, `clean`) prints the built-in's help followed by "In an app project:" and the extension's help for it. `vex version` prints `vex 0.9.4` and then `ui 0.3.0` for each installed extension.

## The extension manifest

`<vex-sdk>/extensions/ui/extension.toml`:

```toml
[extension]
name = "ui"
version = "0.3.0"
vex = "0.9.4"                 # the SDK it was built and released with (V-515 change)
description = "Native iOS and Android apps"
exec = "bin/vex-ui"           # runs every command below (V-515 change)

[[command]]
name = "devices"
summary = "List and boot simulators, emulators and connected phones"

[[command]]
name = "logs"
summary = "Stream an app's logs from a device"

[project]                     # V-515 change
table = "app"
commands = ["run", "build", "test", "clean"]

[[template]]
name = "app"
summary = "An app for iOS and Android"
path = "templates/app"
flag = "app"                  # vex new --app (V-515 change)

[[template.param]]            # V-515 change
name = "id"
default = "com.example.{{name}}"
help = "the app id, reversed domain style"

[[doctor]]
id = "xcode"
title = "Xcode, for iOS apps"

[[doctor]]
id = "ios-simulators"
title = "iOS simulators"

[[doctor]]
id = "android-sdk"
title = "Android SDK, for Android apps"

[[doctor]]
id = "android-emulators"
title = "Android emulators"

[[doctor]]
id = "devices"
title = "Connected phones"

[[doctor]]
id = "project"
title = "This app"

[packages]                    # V-515 change
ui = "package"                # package:ui is <extension>/package
```

Conventions the manifest relies on:

- `vex <cmd> args...` runs `<extension>/<exec> <cmd> args...` with `VEX`, `VEX_SDK` and `VEX_EXTENSION` set, the same for extension commands and claimed built-ins.
- `vex help <cmd>` runs `<exec> help <cmd>`.
- `vex doctor` runs `<exec> doctor --json <id>...` once and reads one JSON object per line: `id`, `status` (`ok`, `warning`, `error`, `skipped`), `summary`, `details`, `fix`.
- A template is a folder copied into the new project. In file contents and names, `{{name}}` is the package name, `{{Name}}` the same in title case with spaces (`my_notes` becomes `My Notes`), and `{{<param>}}` each declared parameter, set with `--<param> <value>`.
- `vex` loads an extension only when `vex` matches its own version, so a hand-copied extension from another release fails with a message naming both versions.
- Tables of `package.toml` named by `[project] table`, and their subtables, are left to the extension; today `vex` rejects unknown sections.

The extension's executable is a Vex program, built for each SDK platform and shipped in the archive: the framework's tools are written in the framework's language.

## Project layout

`vex new --app todo` writes:

```
todo/
  package.toml
  main.vx              fn main() calls ui.app() with the root view
  main_test.vx         a view test, run by vex test on the headless backend
  integration/
    app_test.vx        a whole-app test, run by vex test --device
  assets/
    icon.png           a placeholder icon, 1024 by 1024
  README.md
  .gitignore           /build/ and signing.toml
```

There are no `ios/` or `android/` folders. Modules grow as folders beside `main.vx`, as in any Vex project; everything under `assets/` is bundled with the app.

```toml
[package]
name = "todo"
version = "1.0.0"            # also the version the stores show
vex = "0.9"

[dependencies]
ui = { sdk = "ui", version = "0.3" }

[app]
id = "com.acme.todo"
name = "Todo"                # under the icon; default {{Name}}
build = 1                    # raised for every store upload

[app.icon]
image = "assets/icon.png"
background = "#FFFFFF"       # Android's adaptive icon layer

[app.splash]
background = "#FFFFFF"

[app.ios]
minimum = "18.0"             # optional; never below the framework's floor

[app.android]
minimum = 29                 # optional; never below the framework's floor

[app.usage]                  # only for permissions the app asks for
camera = "Todo scans documents into tasks."
```

- **One version.** The store version is `[package] version`; an app is never imported, so a second version field would only drift. `[app] build` is the build number both stores compare.
- **One usage table.** Each key is a permission case from U-804. iOS shows the text in its prompt; Android declares the matching permissions. One table instead of one per platform means a permission can't be declared on one and forgotten on the other.
- **`ui` from the SDK.** `{ sdk = "ui" }` resolves `package:ui` to the copy inside the installed extension, so the framework and the SDK always match; `version` is the oldest framework the app accepts, checked on every build (**packages change**, below).
- `[app.splash] image` adds a centred image to the launch screen; `[app.ios] team`, the Apple team id, is needed for phone and store builds.
- Links, fonts and flavors add their own `[app.*]` tables in U-608, U-501 and U-1202.

### Host projects

**Proposal: generated, never committed, never edited.** Every build writes `build/ios/host/` (a small Xcode project) and `build/android/host/` (a small Gradle project) from templates in the extension and the values in `package.toml`. The template project files themselves never vary between apps; per-app values go only into generated `Info.plist`, entitlements, an `.xcconfig`, `AndroidManifest.xml`, resources and a properties file the Gradle build reads. A stamp of the framework version and the inputs' hash decides whether to write them again, so an unchanged project skips the step.

- The user changes the app through `package.toml`. Native additions (sources, extra plist and manifest entries, entitlements, native dependencies) go in a committed `native/ios/` and `native/android/` folder that the generator merges in; U-1103 and U-1104 design what may go there.
- To profile or debug native code in Xcode or Android Studio, the user opens the generated project in `build/`; edits there are lost at the next build, as a comment at the top of each generated file says.
- Updating the framework needs no migration of native projects: the next build writes the new host.

| Option | Why not chosen |
|---|---|
| Committed `ios/` and `android/` folders the user may edit | Every framework update becomes a merge into native projects the user didn't write; generated files (icons, plist values) go stale or conflict. |
| Generated once by `vex new`, then owned by the user | The same update problem, from the first upgrade on. |

## How a build works

`vex build --target android` in an app project:

1. `vex` sees `[app]`, hands the command to `bin/vex-ui` with `VEX_EXTENSION=ui`.
2. The extension reads and checks `package.toml`, then for each processor calls `"$VEX" build --target android-arm64 --shared -o build/android/lib/arm64-v8a/libapp.so` (and `android-armv7`, `android-x64`). `vex` compiles the app and its packages, `package:ui` included, to C, and cross-compiles it with the NDK (V-400), linking the C runtime of `package:ui` from its package `[c]` section. For iOS the calls are `--target ios-arm64` and the simulator targets with `--archive`, giving static libraries the extension wraps into an XCFramework (V-300).
3. It writes the host project, icons and launch screen, and copies `assets/`.
4. The host project builds the app around the library: on Android, the pinned Gradle wrapper compiles the Kotlin host and platform layer and packages and signs the bundle; on iOS, `xcodebuild` compiles the Objective-C host and platform layer, links the library, signs, archives and exports.
5. Outputs are copied to `build/<target>/`; native build caches stay in `build/<target>/host/`.

What has to be installed:

| Step | Needs |
|---|---|
| Compiling Vex to C and C to a library | The SDK; on macOS the Command Line Tools; for Android the NDK; for iOS Xcode's iOS SDK |
| iOS apps, simulators and phones | A Mac with full Xcode; an Apple developer account for phones and the stores |
| Android apps | The Android SDK command-line tools, platform-tools, the NDK and a JDK, on macOS, Linux or Windows. Android Studio is the easy way to get them and to create emulators, but builds don't use it. The first Gradle build downloads its plugins from Maven. |

`xcodebuild` and Gradle are kept rather than calling the compilers, `actool`, `codesign`, `aapt2` and `bundletool` directly: signing, provisioning, asset catalogues and the native dependencies of packages (U-1104) are theirs to get right, and the user never sees either project.

## Devices

| Platform | Discover | Boot | Install and launch | Logs |
|---|---|---|---|---|
| iOS simulator | `xcrun simctl list --json` | `simctl boot`, then the Simulator app | `simctl install`, `simctl launch` | `simctl spawn <id> log stream`, filtered to the app's process |
| iPhone, iPad | `xcrun devicectl list devices` | | `devicectl device install app`, `devicectl device process launch --console` | the launch's console |
| Android emulator | `emulator -list-avds`, plus running ones from `adb devices -l` | `emulator -avd <name>` | `adb install -r`, `adb shell am start` | `adb logcat --pid` |
| Android phone | `adb devices -l` | | the same | the same |

- A device's id is the tool's own: a simulator or phone UDID, an adb serial, or an emulator's virtual device name while it is off. Ids are stable, so editors and scripts keep them.
- Running on a physical iPhone uses `devicectl`; the framework's iOS minimum ([platform versions](platform-versions.md)) is above what it needs.
- `vex logs` and `vex run` show the app's own output and the platform's messages about it (crashes, permission refusals), not the whole system log.
- Editor plugins (U-1012, V-513) list devices with `vex devices --json --watch` and run with `vex run --machine --device <id>`; no plugin calls `simctl` or `adb` itself.

## Versioning and updating

- The framework has its own semantic version (`ui 0.3.0`), independent of the SDK's (`vex 0.9.4`). The download, `vex-ui-sdk-<ui version>-<platform>`, is the SDK with the extension inside, and `extension.toml` pins the exact SDK, so one framework version always means one toolchain.
- A project states the oldest framework it accepts in `ui = { sdk = "ui", version = "0.3" }`; an older installed framework stops the build with a message naming both versions. A newer one builds it.
- Updating is replacing the download: a new archive, or the same package manager that installed it. The framework's archive provides `vex` and replaces a plain SDK installed the same way. The next build regenerates the host projects. Whether `vex` updates itself is vex-lang's decision for every SDK (U-1209 follows it).
- CI pins the archive by version and SHA-256, as the SDK's own downloads are pinned.

## Toolchain features used

- V-515 extension commands, templates and doctor checks, `VEX` and `VEX_SDK` in the child's environment, extension commands in `vex help`.
- V-300 and V-400 cross-compilation for iOS and Android.
- V-500 hot reload, for `vex run`.
- Path dependencies (V-611) while the framework is developed in this repository.
- `vex:fs`, `vex:json`, `vex:compress` (PNG decoding and encoding for icons) and isolates, in the extension's executable.

## Toolchain features missing

V-515 changes, all in its manifest and dispatch:

1. **Claimed project table.** `[project] table` and `commands`: built-in commands in the list hand projects whose `package.toml` has that top-level table to the extension, unparsed; `package.toml` accepts that table and its subtables; `vex help <cmd>` appends the extension's help; two extensions claiming one table or one command for the same table are an error.
2. **`VEX_EXTENSION`.** Set in every extension child; a `vex` started with it never hands a command on.
3. **`exec`.** The executable that runs all of an extension's commands, called as `<exec> <cmd> args...`, `<exec> help <cmd>` and `<exec> doctor --json <id>...`, with the doctor result format above.
4. **Template flags and parameters.** `flag` makes `vex new --<flag>` a shorthand for `--template <name>`; `[[template.param]]` declares `--<param>` values with defaults; files are copied with `{{name}}`, `{{Name}}` and parameter substitution.
5. **Versions.** `version` and `vex` in `[extension]`: `vex version` lists extensions, and an extension whose `vex` doesn't match isn't loaded.
6. **Packages from an extension.** `[packages]` maps package names to folders inside the extension, and `package.toml` gains the dependency source `{ sdk = "<name>", version = "..." }`, resolved from the installed extensions with no download or lock hash (a change to the packages design as well).
7. **Reserved names.** sdk.md lists `devices` and `logs` as taken by the `ui` extension, so no built-in later takes them.

Other vex-lang changes:

- **Target names (V-300, V-400) and library outputs (V-616).** `ios-arm64`, `ios-sim-arm64`, `ios-sim-x64`, `android-arm64`, `android-armv7` and `android-x64`, and `vex build --archive` (static library) and `--shared` (shared library) whose entry point the host calls instead of a process `main`.
- **C sources of packages (V-614).** The `[c]` section of a dependency built into the program for every target, `.m` files included for iOS; packages.md lists it as not done yet. `package:ui`'s C runtime needs it.
- **`vex:process` (V-615).** Starting a program with arguments, environment and working folder, streaming its output, sending it input and reading its exit status. The extension drives `xcodebuild`, Gradle, `simctl`, `devicectl`, `adb` and `"$VEX"` with it; the standard library has nothing for it today.
