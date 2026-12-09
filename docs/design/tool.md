# App commands and project layout

Status: accepted (2026-12-03). U-109. Revised the same day: app projects hold committed, user-owned `ios/` and `android/` folders, by the owner's decision (Project layout). Revised 2026-12-08 to the rules V-515 shipped with (vex-lang #329): the `[app]` table claims a project. Built as `packages/ui/extension/` (U-1001).

Every command is a `vex` command (vex-ui PR #11): the framework has no tool of its own. It is installed into the SDK as the extension `ui` (vex-lang V-515, [design](https://github.com/vex-language/vex-lang/blob/main/docs/design/sdk.md#frameworks-and-extension-commands)) and adds to `vex` what apps need. This doc fixes the command names and flags, the extension's manifest, the layout of an app project and how a build works. Where a real choice exists it is marked **Proposal** with the alternatives.

## Goals

- **One verb per job, and the verbs the user already knows.** `vex new`, `vex run`, `vex build` and `vex test` work on an app the way they work on a program; only what has no built-in counterpart gets a new name.
- **Native projects the user owns, kept thin.** Creating an app writes an Xcode project and a Gradle project the user commits and may change; the host, the platform layers and the build logic stay in `package:ui`, so the projects hold only what is the app's own.
- **Few new top-level names.** Every extension command takes a name from `vex`'s single namespace, so the framework adds two.
- **Scriptable.** Everything an editor or CI needs has machine-readable output.

## How commands reach the framework

V-515 lets an extension add commands, templates and doctor checks, but built-in commands can't be replaced. `run`, `build`, `test` and `clean` are built-ins, and an app needs its own version of each.

**An extension claims projects by a table of `package.toml`, and built-in commands hand those projects to it.** The manifest's `[project]` lists the tables it claims, `tables = ["app"]`, and the built-in commands it takes over: `run`, `build`, `test` and `clean`. When one of those runs on a project whose `package.toml` has `[app]` or any `[app.<name>]`, `vex` hands the whole command line, unparsed, to the extension's executable. A project without `[app]` uses the built-ins, whatever folders it has: `ios/` and `android/` mark nothing. A module for an existing native app ([add to app](add-to-app.md)) will be claimed the same way by adding `"module"` to `tables`; only `[app]` is built. With `[app]` and no extension claiming it, the command fails and says to install the Vex UI SDK; it never builds the app as a program. Built-ins can't be replaced anywhere else, and `vex build` with `--xcode`, `--xcode-info-plist`, `--xcode-embed`, `--gradle`, `--print-app-info`, `--shared` or `--archive` always runs the built-in, even in an app project, since the Xcode and Gradle build phases call it. `vex` sets `VEX_EXTENSION=ui` in the child's environment, and a `vex` started with it set hands nothing on: claimed built-ins run as built-ins, and extension commands, `vex-<cmd>` programs on `PATH` and extension doctor checks don't run, so the framework calls `"$VEX" build ...` to compile without looping back to itself.

The result: `vex run` in an app folder runs the app on a phone, in a program folder runs the program, and the user never has to know which kind of project picks which spelling.

| Option | Why not chosen |
|---|---|
| A separate command for apps: `vex app run`, `vex app build`, `vex app test` (works with V-515 as it is) | Two spellings for "run this project", chosen by project kind; `vex run` in an app folder would silently run `main` on the Mac. Kept as the fallback if the V-515 change is refused. |
| App knowledge in the built-ins (`vex run --ios`, as in the old V-303) | The toolchain would learn about devices, signing and host projects, which the architecture keeps out of vex-lang. |
| Pre- and post-hooks around each built-in | Run and build for an app share nothing with the built-ins' run and build; hooks would need one escape hatch per step. |

## Commands

| Command | Kind | Reaches the framework through |
|---|---|---|
| `vex new --template app <name>`, `vex new --app <name>` | built-in, template from the extension | V-515 templates and template flags |
| `vex new --module <name>` | built-in, template from the extension | V-515 template flag ([add to app](add-to-app.md)); not built yet |
| `vex run` | built-in, handed on in app and module projects; `--attach` is the extension's | claimed project table (`[module]` by V-929) |
| `vex build` | built-in, handed on in app and module projects; `--format package\|xcframework\|aar` is the extension's | claimed project table |
| `vex test` | built-in, handed on in app and module projects | claimed project table |
| `vex clean` | built-in, handed on in app and module projects | claimed project table |
| `vex doctor` | built-in, with the extension's checks | V-515 doctor checks |
| `vex devices` | extension command | V-515 commands |
| `vex logs` | extension command | V-515 commands |
| `vex help`, `vex version` | built-in, listing the extension | V-515 help and versions |

`check`, `fmt`, `doc`, `get`, `emit-c`, `lsp` and `dap` work on app projects unchanged: an app is ordinary Vex.

Flags follow the built-ins' spelling: single-dash `-filter` and `-timeout` as in `vex test`, double-dash elsewhere, `--target` and `--debug` meaning what they mean for programs.

### Creating an app

```sh
vex new --template app todo --id com.acme.todo
vex new --app todo                       # the same, with id com.example.todo
```

**One verb, `vex new`, with `--app` as the shorthand for `--template app`.** `--app` sits beside the existing `--lib`, so the three kinds of project read alike: `vex new todo`, `vex new --lib charts`, `vex new --app todo`. `--id` sets the app id; its default is `com.example.<name>`, and `vex` checks every value against the parameter's `pattern`, letters, digits and underscores in two or more dot-separated parts. That is an Android application id; an iOS bundle id can't hold `_`, so the iOS one is the app id with each `_` as `-` (`com.example.my_app` is `com.example.my-app` on iOS). The template writes the app id into both projects, and the first `vex run` or `vex build` turns an iOS bundle id still equal to the Android one into that form and says so. After that, `vex run` and `vex build` check the ids the native projects hold, the bundle id against Apple's letters, digits, `-` and `.`, the application id and namespace against Android's rules, and stop with the file, the value and what is wrong. Every other value has a default the user changes in `package.toml`. `vex new` writes the files and makes the folder a git repository, with no commit; the first build writes the generated files.

| Option | Why not chosen |
|---|---|
| `vex create todo` (asked about by the owner) | A second verb for the job `vex new` already does. It could only be an extension command, so it would show under `ui` in `vex help`, away from `new`, and couldn't share `new`'s flags or checks (valid names, empty folder). Users would ask what the difference is; there would be none. |
| `vex new --template app` only, no shorthand | Correct but long for the command every app starts with; needs no V-515 change. Acceptable if the shorthand is refused. |
| Apps as the default of `vex new` once the framework is installed | The same command would make different projects on different machines. |

### Running

```sh
vex run [--device <id or name>] [--target ios|android] [--release] [--machine] [program]
```

- Builds the app, installs it on the device, launches it, streams its logs and keeps a hot reload session open (U-1004, U-1005). Keys in the terminal: `r` hot reload, `R` hot restart, `q` stop the app and quit. On Android the app runs and its logs stream, but hot reload and restart aren't built yet: `r` and `R` say so and the app runs on ([devices and run](devices-cli.md), Android).
- `--device` takes an id or a name from `vex devices`; a name may be a unique prefix, matched without case. A simulator or emulator that is off is booted first.
- Without `--device`: the only running device; else, in a terminal, a numbered choice of them; else an error listing them. `--target ios` or `--target android` narrows the choice to one platform.
- An app's `vex run` is a debug build by default, unlike a program's, because hot reload and symbols are the point of the loop; `--release` builds it optimised and without reload.
- `--machine` replaces the keys and coloured output with JSON lines on stdout (build progress, the device, log lines, reload results, exit) and takes commands as JSON lines on stdin (`reload`, `restart`, `stop`). Editor plugins drive runs through it (U-1012, V-513). `--json` is the same, and `--mode debug|profile|release` is the long form of `--release`; the protocol is the [devices and run](devices-cli.md) command line's.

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
vex build --config-only
```

`--config-only` writes the git-ignored files of Native projects (`ios/Vex`, `android/vex.properties`, `android/local.properties` and the Gradle wrapper) and builds nothing, so a fresh clone opens and builds in Xcode and Android Studio. Built so far: `--target ios-sim` and `--config-only`; the store targets come with U-1201 to U-1205, and say so meanwhile.

| Target | Output in `build/` |
|---|---|
| `ios` | `ios/<Name>.ipa`, exported for the App Store unless `--export` says otherwise, and `ios/<Name>.app.dSYM` |
| `ios-sim` | `ios-sim/<Name>.app`, for simulators and for CI tests |
| `android` | `android/<name>.aab`, or with `--format apk` one APK for every processor, and `android/native-debug-symbols.zip` |

- A build is optimised and release-signed by default, as `vex build` is optimised for programs; `--debug` builds without optimisations and signs for development.
- `--target` is required: an app has no host platform to default to. Finer names from vex-lang's targets (`android-arm64`, `ios-sim-arm64`) build only those processors.
- `--build-name` and `--build-number` override the two parts of `[package] version` (`1.0.0+1`), for CI that counts builds itself.
- iOS signs with the team and signing settings of the app's Xcode project; Android with the upload key named by `signing.toml` (git-ignored) or, on CI, by `VEX_ANDROID_KEYSTORE`, `VEX_ANDROID_KEYSTORE_PASSWORD`, `VEX_ANDROID_KEY_ALIAS` and `VEX_ANDROID_KEY_PASSWORD`. U-1203 to U-1205 design signing on CI and uploading to the stores; `--flavor` is reserved for U-1202.

### Tests

```sh
vex test [-filter <text>] [-timeout <seconds>]
vex test --device <id or name> [-filter <text>] [-timeout <seconds>]
```

Without `--device`, the framework runs the built-in `vex test`: the project's `*_test.vx` files on the headless backend, on the Mac or PC. With `--device` it builds a test app holding those tests and the whole-app tests in `integration_test/`, runs it on the device with native views, and reports results in the same format and exit status as `vex test`. Which tests suit which backend is U-110's decision; the command is fixed here.

### Icons and launch screen

Creating an app writes the icon and launch screen into `ios/` and `android/` from the placeholder `assets/icon.png`; from then on they are the user's files. A later command (U-1007) writes them again on request from one source image and a background colour given to it, touching only the icon sets and launch resources. `vex doctor` in an app folder checks the source image: square, at least 1024 pixels, opaque.

### Doctor

`vex doctor` runs its own checks and then the extension's, printed under `ui` in the same format. The built-in already checks Xcode, the Android SDK, the NDK and a JDK for its cross-compilation targets; the extension checks only what apps need on top:

| Check | Looks for |
|---|---|
| `xcode` | Full Xcode selected, not only the Command Line Tools; the oldest version the framework supports; licence accepted (macOS only) |
| `ios-simulators` | At least one iOS simulator runtime (macOS only) |
| `android-sdk` | `platform-tools` (adb), the build tools and the platform the framework compiles against, and a JDK new enough for the pinned Gradle |
| `android-emulators` | At least one Android virtual device, or a connected phone |
| `devices` | Connected phones that are locked, unpaired or unauthorised for debugging |
| `project` | In an app folder: the `[app]` overrides against the SDK's floors, the native projects' `VEX_TEMPLATE_VERSION` against the framework's, and a signing identity for the Xcode project's team when one is set |

iOS checks are skipped elsewhere than macOS. Problems are warnings except where the project can't build at all on this machine (a project made by a newer framework); an `error` makes `vex doctor` exit with status 1, as the built-in's own failures do, and warnings don't. Nothing is installed.

### Clean

In an app project `vex clean` removes the project's `build/` folder (outputs and the Xcode and Gradle build caches) and the generated `ios/Vex/Generated.xcconfig` and `android/vex.properties`, then runs the built-in `vex clean` with the same flags. Committed files are never touched; the next build writes the generated ones again.

### Help and version

`vex help` lists `devices` and `logs` under `ui`. `vex help run` (and `build`, `test`, `clean`) prints the built-in's help followed by "In an app project:" and the extension's help for it. `vex version` prints `vex 0.9.4` and then `ui 0.3.0` for each installed extension.

## The extension manifest

`<vex-sdk>/extensions/ui/extension.toml`:

```toml
[extension]
name = "ui"
version = "0.3.0"
vex = "0.9.4"                 # the vex it was released with; any other vex won't use it
description = "Native iOS and Android apps"
exec = "bin/vex-ui"           # runs every command below

[[command]]
name = "devices"
summary = "List and boot simulators, emulators and connected phones"

[[command]]
name = "logs"
summary = "Stream an app's logs from a device"

[project]
tables = ["app"]              # package.toml's [app] or [app.<name>] claims the project
commands = ["run", "build", "test", "clean"]

[[template]]
name = "app"
summary = "An app for iOS and Android"
path = "templates/app"
flag = "app"                  # vex new --app

[[template.param]]
name = "id"
default = "com.example.{{name}}"
pattern = "^[A-Za-z][A-Za-z0-9_]*([.][A-Za-z][A-Za-z0-9_]*)+$"
help = "the app id, reversed domain style, such as com.example.notes"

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

[packages]
ui = "package"                # package:ui is <extension>/package
```

Conventions the manifest relies on:

- `vex <cmd> args...` runs `<extension>/<exec> <cmd> args...` with `VEX`, `VEX_SDK` and `VEX_EXTENSION` set, the same for extension commands and claimed built-ins.
- `vex help <cmd>` runs `<exec> help <cmd>`.
- `vex doctor` runs `<exec> doctor --json <id>...` once and reads one JSON object per line: `id`, `status` (`ok`, `warning`, `error`, `skipped`), `summary`, `details`, `fix`.
- A template is a folder copied into the new project; files ending in `.tmpl` lose the suffix, so the template's own `package.toml` and `.vx` files aren't read as a project. In text files and in file and folder names, `{{name}}` is the package name, `{{Name}}` the same in title case with spaces (`my_notes` becomes `My Notes`), and `{{<param>}}` each declared parameter, set with `--<param> <value>`. `vex` checks every value: never empty, no `/`, `\`, `..`, `{{`, quotes, `$`, `<`, `>`, `&` or control characters, and a match of the parameter's `pattern`. Binary files are copied unchanged and file modes kept.
- `vex` loads an extension only when `vex` matches its own version, so a hand-copied extension from another release fails with a message naming both versions.
- `package.toml`'s `[app]` table makes the project an app and holds its platform overrides (Project layout); the template always writes it, empty but for a comment. `vex` reads its platform keys and checks the rest only as TOML.

The extension's executable is a Vex program, built for each SDK platform and shipped in the archive: the framework's tools are written in the framework's language. In this repository `packages/ui/extension/` holds the manifest and `bin/vex-ui`, a short sh script that builds the program in `packages/ui/tools/cli` when its sources change and stops what the program runs on SIGINT and SIGTERM ([devices and run](devices-cli.md)). Installed, the extension folder holds `extension.toml`, `bin/vex-ui`, `cli/`, `package/` (package:ui) and `templates/app/`.

**Development install.** `tools/install-extension.sh [sdk]` installs this checkout as `<sdk>/extensions/ui`, the SDK being the argument, else `$VEX_SDK`, else `~/Documents/VEX`. The installed folder links back to the checkout, so edits apply at once, and its manifest's `vex` is set to that SDK's version. The checks install it into the toolchain `VEX_COMMIT` names and drive it through that `vex`.

## Project layout

Status: accepted (owner decision 2026-12-03).

**An app project holds its own native projects.** `vex new --app todo` writes a complete project: the Vex sources and tests, an Xcode project in `ios/` and a Gradle project in `android/`, all committed with the app and owned by the user, beside `lib/` and `test/`. The folder names and layout follow what mobile developers already know from other app frameworks; how the project builds is the framework's own. This reverses the first version of this design, which generated the native projects into `build/` on every build (see Alternatives).

```
todo/
  package.toml
  lib/
    main.vx                fn main() calls app() with the root view
    app.vx                 the root view
    screens/home.vx        the first screen; a folder is a module
  test/
    main_test.vx           view tests, run by vex test on the headless backend
  integration_test/
    app_test.vx            whole-app tests, run by vex test --device (U-309)
  assets/
    icon.png               a placeholder icon, 1024 by 1024
  ios/                     the app's Xcode project (Native projects, below)
  android/                 the app's Gradle project (Native projects, below)
  .vscode/
    launch.json            Debug, Profile and Release run configurations
    extensions.json        recommends the Vex and Vex UI editor extensions
  README.md
  .gitignore               build outputs, generated and machine-specific files
  .gitattributes
  .editorconfig
```

Sources live under `lib/` and tests under `test/`, vex-lang's source and test roots. Modules grow as folders under `lib/`, as in any Vex project; everything under `assets/` is bundled with the app. `vex new` runs `git init` (`--no-git` turns it off); the first commit is the user's.

An app project is marked by the `[app]` table of its `package.toml`; its `ios/` and `android/` folders say which platforms it builds for.

```toml
[package]
name = "todo"
version = "1.0.0+1"          # the store version, then the build number
vex = "0.9"

[dependencies]
ui = { sdk = "ui", version = "0.3" }

[app]                        # makes it an app; keys only to raise the SDK's platform levels
ios = "26.0"
android-min = 31
```

### Versions and platform levels

Status: accepted (owner decision 2026-12-03).

- **One version.** `[package] version = "1.0.0+1"` is the single source. The part before `+` is the version the stores show (`CFBundleShortVersionString`, `versionName`); the number after it is the build number both stores compare (`CFBundleVersion`, `versionCode`), 1 when left out. There is no `[app] build`. `vex build --build-name 1.2.0 --build-number 42` overrides either for CI. An app is never imported, so its version only names releases.
- **Platform levels from the SDK.** `package:ui` declares the levels it is built and tested for in a `[platforms]` table of its `package.toml`: `ios` (the minimum iOS), `android-min`, `android-target` and `android-compile`. When several dependencies declare them, the highest wins. The values follow the [platform versions](platform-versions.md) policy and change only with the SDK.
- **`[app]` marks the app and only overrides.** The table is always there, since it claims the project for the framework; an app raises a level with the same keys in it, and a level below the SDK's floor is an error naming it. Nothing else goes in `[app]`.
- **How they reach the native projects.** `vex build --xcode` writes `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` and `VEX_IOS_DEPLOYMENT_TARGET` into `ios/Vex/Generated.xcconfig`; the committed `ios/Vex/Debug.xcconfig` and `Release.xcconfig` set `IPHONEOS_DEPLOYMENT_TARGET = $(VEX_IOS_DEPLOYMENT_TARGET)`, and `Info.plist` reads the two version settings. On Android, `vex.properties` carries `version.name`, `version.code`, `sdk.min`, `sdk.target` and `sdk.compile`, which `app/build.gradle.kts` reads through the plugin's `vex` extension (`vex.versionName`, `vex.minSdkVersion` and so on). A value the user sets after the include, or a literal in place of `vex.*`, wins, so any one of them can be taken over in the native project.
- **Native settings live in the native projects.** The display name, the bundle and application id, the icon, the launch screen, permissions and usage descriptions, signing, capabilities and entitlements are written into `ios/` and `android/` at creation and belong to the user from then on, changed in Xcode, Android Studio or by hand. `package.toml` doesn't repeat them, so there is one place for each.
- **`ui` from the SDK.** `{ sdk = "ui", version = "0.3" }` resolves `package:ui` to the copy inside the installed extension, so the framework and the SDK always match; `version`, optional, is the oldest framework the app accepts, checked on every build, and `package.lock` records only the name and `sdk`.
- Links, fonts and flavors (U-608, U-501, U-1202) keep their settings in the native projects too, unless their design shows a value both platforms must share.

### Native projects

Status: accepted (owner decision 2026-12-03).

The native folders are thin. The host, the platform layers, the event path and the build logic all live in `package:ui` (`vxui_ios_main` for iOS, a host activity for Android), so an app's `ios/` and `android/` hold only what is the app's own, and a framework upgrade rarely touches them.

```
ios/
  Runner.xcodeproj/        one app target, Runner; the shared scheme Runner in xcshareddata/
  Runner/
    main.m                 calls vxui_ios_main(argc, argv)
    Info.plist             one scene, no class names
    Assets.xcassets/       AppIcon and AccentColor
    Base.lproj/LaunchScreen.storyboard
    PrivacyInfo.xcprivacy  the app's privacy manifest
  Vex/
    Debug.xcconfig         committed: includes Generated.xcconfig, VEX_TEMPLATE_VERSION
    Release.xcconfig       committed: the same, for release and profile builds
    .gitignore             committed: the files below
    Generated.xcconfig     git-ignored: written by vex for this machine and build
    lib<name>.a, <name>.h  git-ignored: the Vex library vex builds
  .gitignore

android/
  settings.gradle.kts      includes app; builds the framework's Gradle plugin, found through vex.properties, under build/android
  build.gradle.kts
  gradle.properties        VEX_TEMPLATE_VERSION, JVM arguments
  gradle/wrapper/          the pinned Gradle wrapper
  app/
    build.gradle.kts       namespace, applicationId, minSdk; applies the framework's plugin
    proguard-rules.pro
    src/main/AndroidManifest.xml
    src/main/kotlin/MainActivity.kt        subclasses the package's host activity; Kotlin's layout leaves out the package's folders
    src/main/res/          strings, theme, adaptive launcher icon
  vex.properties           git-ignored: written by vex for this machine
  .gitignore
```

**What the user owns and what is generated.** Tools never rewrite a committed file in `ios/` or `android/`. Everything that depends on the machine or the build goes into git-ignored files that every `vex run` and `vex build` writes again, and that creating an app writes the first time:

| File | Holds |
|---|---|
| `ios/Vex/Generated.xcconfig` | `VEX_ROOT` (the SDK), `VEX_PROJECT`, `OTHER_LDFLAGS` (`-l<name>` and the libraries and frameworks the program needs), the library and header search paths, `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` and `VEX_IOS_DEPLOYMENT_TARGET` |
| `ios/Vex/lib<name>.a`, `<name>.h` | The Vex library for what Xcode is building |
| `android/vex.properties` | `vex.sdk` (the SDK), the package folders, `version.name`, `version.code`, `sdk.min`, `sdk.target` and `sdk.compile` |

No absolute path and no link line is ever committed, so the project builds on any machine and CI after one `vex` command writes the generated files. `ios/Vex/.gitignore` is part of the template and names exactly what vex writes there; vex writes its own only into a folder that has none.

**The Xcode build phases.** Runner's first Run Script phase, "Build Vex", is ordered before the link phase, which runs `"$VEX_ROOT/bin/vex" build --xcode` (V-832). Xcode doesn't give build phases the user's shell `PATH`, so the phase finds the toolchain only through `Generated.xcconfig`; when that file is missing the build fails with "run vex build --config-only once, or set VEX_ROOT". `vex build --xcode` reads `PLATFORM_NAME`, `ARCHS`, `CONFIGURATION`, the deployment target and `SRCROOT`, finds the project from the nearest `package.toml`, builds the library for each architecture (a configuration whose name contains "debug" as `vex run` does, others as `vex build` does), joins them with `lipo`, and writes `ios/Vex`, rewriting files only when they change. Compile errors show in Xcode's Issue navigator at their line. Xcode reads build settings before the phase runs, so when the link flags change the build stops and asks for one more build; creating an app, `vex run` and `vex build` write `ios/Vex` before calling Xcode, so their first build links. In Debug, Runner's Frameworks phase links `ios/Vex/lib<name>.a` as a file, so Xcode relinks whenever vex rewrites it. Release and profile builds set `VEX_LINK = framework`: the Vex code becomes `ios/Vex/App.framework`, and the "Embed Vex" phase, after linking, runs `"$VEX_ROOT/bin/vex" build --xcode-embed` to copy it into the app when it changed and sign it, so a `.vx` edit replaces only the framework. A last phase, "Set Version", runs after Xcode writes the app's Info.plist and before signing: `"$VEX_ROOT/bin/vex" build --xcode-info-plist` sets the version and build number in the built Info.plist, so a version bump reaches the app in one build. The target sets `ENABLE_USER_SCRIPT_SANDBOXING = NO`, which vex requires, and Mac Catalyst is off.

**Android** does the same through a Gradle plugin shipped in `package:ui` and applied from `app/build.gradle.kts`: it reads `vex.properties`, which `vex build --gradle` writes, builds the Vex shared library for each ABI and offers the versions and API levels as its `vex` extension (U-410). The project's `build.gradle.kts` moves Gradle's build folders under `build/android/`.

**Template version.** `ios/Vex/Debug.xcconfig`, `ios/Vex/Release.xcconfig` and `android/gradle.properties` carry `VEX_TEMPLATE_VERSION = 1`. A framework release that needs a change in the native projects raises the version and documents the change as a small, targeted patch: a line in an xcconfig, a key in `Info.plist`, a line in a Gradle file. The user applies it, or later an upgrade command does (U-1013), which edits those lines and nothing else. A native project is never regenerated, since it holds the user's own changes. `vex doctor` warns when a project's template version is older than the framework's, naming the upgrade steps.

**Template version 2** (native packages, P3.19). In `ios/Runner.xcodeproj`: the local Swift package `Vex/Packages` added to the project, its `VexPackages` library linked by Runner, and a last Run Script phase, "Vex Native", with the built `Info.plist` as its input, running `exec env -u SDKROOT -u IPHONEOS_DEPLOYMENT_TARGET VEX="$VEX_ROOT/bin/vex" "$VEX_ROOT/extensions/ui/bin/vex-ui" build --xcode-native`; in `Runner/main.m`, `#import "VexPackages.h"` and a call of `VXRegisterPackages()` before `vxui_ios_main`; `/Packages/` in `ios/Vex/.gitignore`. Android needs no change: the Gradle plugin reads the packages itself. Every `vex run`, `vex build` and `vex get` rewrites `ios/Vex/Packages` from the packages' `[native.ios]` sections, and Xcode resolves it again when it changed.

**Owned by the user.** Signing, the team, capabilities, entitlements, schemes, extra targets such as widgets and extensions, `Info.plist` keys and usage descriptions, Android permissions and Gradle settings beyond what the plugin sets. The icons and launch screen are written at creation; the icon command can write them again on request (Icons and launch screen).

**Native dependencies.** Packages declare the native SDKs they need in their `package.toml` (U-1104). Since the user owns the Xcode project, `vex get` or the upgrade step adds them to Runner as Swift Package references (Swift Package Manager; there is no CocoaPods support), and on Android as Gradle dependencies through the plugin.

## How a build works

`vex run` or `vex build --target ios` in an app project:

1. `vex` sees `[app]` in `package.toml` and hands the command to `bin/vex-ui` with `VEX_EXTENSION=ui`.
2. The extension reads and checks `package.toml` and writes `ios/Vex` with `vex build --xcode` and the settings as flags.
3. It runs `xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug -destination <device> -derivedDataPath build/ios build` (Release, and `archive` and `-exportArchive` for the stores). Derived data goes to `build/ios`, so `ios/` stays clean.
4. Xcode's "Build Vex" phase runs `vex build --xcode`, which compiles the app and its packages, `package:ui` included, to C and to a static library, with the C runtime of `package:ui` from its `[c]` section and the iOS layer from `[c.ios]`. Xcode then compiles `main.m`, links the library, copies the assets and signs.
5. `vex run` installs and launches the app with `simctl install` and `simctl launch` on a simulator, and with `devicectl` on a phone; `vex build` copies the outputs to `build/<target>/`.

On Android the extension writes `android/vex.properties` with `vex build --gradle` and runs the pinned Gradle wrapper on `android/`; the plugin calls `"$VEX" build --target android-arm64 --shared` (and `android-armv7`, `android-x64`), and Gradle compiles the Kotlin host from `package:ui`, packages and signs. `vex run` builds only the device's ABI (`-Pandroid.injected.build.abi`), installs with `adb install -r` and launches with `adb shell am start`.

The same projects build without `vex` once `Generated.xcconfig` or `vex.properties` exists: opening `ios/Runner.xcodeproj` in Xcode and pressing Run, or `./gradlew assembleDebug` in `android/`, runs the same phases.

What has to be installed:

| Step | Needs |
|---|---|
| Compiling Vex to C and C to a library | The SDK; on macOS the Command Line Tools; for Android the NDK; for iOS Xcode's iOS SDK |
| iOS apps, simulators and phones | A Mac with full Xcode; an Apple developer account for phones and the stores |
| Android apps | The Android SDK command-line tools, platform-tools, the NDK and a JDK, on macOS, Linux or Windows. Android Studio is the easy way to get them and to create emulators, but builds don't need it. The first Gradle build downloads its plugins from Maven. |

`xcodebuild` and Gradle are kept rather than calling the compilers, `actool`, `codesign`, `aapt2` and `bundletool` directly: signing, provisioning, asset catalogues and native dependencies are theirs to get right, and they are the tools the user opens the projects in.

### Alternatives

| Option | Why not chosen |
|---|---|
| Generated host projects in `build/`, never committed or edited, with native additions merged in from `native/ios/` and `native/android/` (this design's first version) | The owner chose committed, user-owned folders. Apps need native work the generator would have to model one feature at a time (signing, capabilities, extensions, widgets, native SDKs), and users expect to open and change their app's project in Xcode and Android Studio. The update cost it avoided is kept small instead: the folders are thin, machine-specific values are generated beside them, and upgrades are versioned patches. |
| A project generator (a spec file turned into the Xcode project on every build) | A third-party dependency, and changes made in Xcode would be lost at the next build. |
| An `[app]` table describing the app: `[app] build`, `[app.icon]`, `[app.splash]`, `[app.ios]` and `[app.android]` minimums, `[app.usage]` (replaced) | Replaced by the owner's decision: the build number is part of `version`, platform levels come from the SDK with `[app]` only for overrides, and name, id, icon, splash and permissions belong to the native projects the user edits in Xcode and Android Studio, so each value has one place. |
| The archive built outside Xcode and linked as an XCFramework | Building in Xcode's own phase means Run in Xcode, `xcodebuild` and `vex run` all build the same way, for only the architectures needed. |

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
- Updating is replacing the download: a new archive, or the same package manager that installed it. The framework's archive provides `vex` and replaces a plain SDK installed the same way. The next build writes the generated files again; when the release raises `VEX_TEMPLATE_VERSION`, its notes list the patch to the native projects (Native projects). Whether `vex` updates itself is vex-lang's decision for every SDK (U-1209 follows it).
- CI pins the archive by version and SHA-256, as the SDK's own downloads are pinned.

## Toolchain features used

- V-515 extension commands, templates and doctor checks, `VEX` and `VEX_SDK` in the child's environment, extension commands in `vex help`.
- V-300 and V-400 cross-compilation for iOS and Android; `vex build --xcode` (V-832) and `vex build --xcode-info-plist` in the Xcode build phases.
- Versions with a build number (`version = "1.0.0+N"`, `--build-name`, `--build-number`), the `[platforms]` table of packages, the app's `[app]` overrides, which work today, and `vex build --print-app-info --json`.
- `vex test integration_test`, which runs `integration_test/` on this computer until the device runner exists.
- V-500 hot reload, for `vex run`.
- Path dependencies (V-611) while the framework is developed in this repository.
- `vex:fs`, `vex:json`, `vex:compress` (PNG decoding and encoding for icons) and isolates, in the extension's executable.

## Toolchain features missing

V-515 shipped everything this design asked of it (vex-lang #329), with the `[app]` claim in place of marker folders. Still missing:

- **A step after `vex new`.** A template can't run anything once copied, so the generated files wait for the first build. A `[[template]]` hook run as `<exec> new-done <dir>` would let creating an app write them.
