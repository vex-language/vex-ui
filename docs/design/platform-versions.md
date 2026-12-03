# Platform versions

Status: approved (U-112).

Vex UI supports a short, fixed window of iOS, Android and toolchain versions and enforces it: a project outside the window doesn't build, and a toolchain older than the framework needs is an error, not a warning. Users update to stay inside the window; the framework never carries code for old platforms.

## The versions table

One file in the framework, `packages/ui/platforms.toml`, holds every version the framework depends on. Nothing else in the repository or the extension writes a version number of its own; the app template's minimums and pins are copied from it when an app is created.

```toml
[ios]
minimum = "18.0"         # oldest iOS an app may run on
sdk = "26.0"             # SDK the framework builds and tests against
xcode = "26.0"           # oldest Xcode accepted

[android]
minimum = 29             # oldest API level an app may run on (Android 10)
target = 36              # targetSdk of every app
compile = 36             # compileSdk
ndk = "28"               # NDK major
jdk = 17                 # oldest JDK accepted
gradle = "pinned"        # wrapper version, pinned by the host template
plugin = "pinned"        # Android Gradle plugin, pinned by the host template
```

The values above are the starting point; U-1210 sets the pinned ones when the host templates are written.

## Rules

- **Store requirements are the floor, not the goal.** The window always satisfies the current App Store and Google Play upload rules (today: Xcode 26 with the iOS 26 SDK; target API 36), and moves before each announced deadline, not after it.
- **iOS: the current and previous major releases.** Today that is iOS 26 and 18, so the minimum is 18.0; when iOS 27 ships, the minimum becomes 26.0, well above the store's own iOS 15 floor reported for April 2027. **Android: the last eight releases**, API 29 (Android 10) to 36 today, raised by one level with each new release.
- **Apps can raise minimums, never lower them.** The deployment target of the app's Xcode project and `minSdk` in `android/app/build.gradle.kts` start at the table's values and may name newer versions; an older one is a build error naming the framework's floor, raised by the Xcode build phase and the Gradle plugin. An app can't choose its own `target`, `compile`, SDK, NDK, Gradle or plugin version: the plugin sets `compileSdk` and `targetSdk` from the table and stops a build whose project names others, so every app targets what the framework tests against.
- **The toolchain is checked on every command that builds, not only by `vex doctor`.** For an app project, `vex build`, `vex run` and `vex test` hand the command to the framework's extension first (V-515), which checks the table and the toolchains and then calls the compiler for each target with `--min-os` from the table (V-300, V-400), so the C is built for the same minimum as the native project. Plain packages without `[app]` aren't checked. `vex build`, `vex run` and `vex test --device` stop before compiling when Xcode, the iOS SDK, the NDK, the Android platform, or the JDK is older than the table, with the version found, the version needed and how to update. `vex doctor` reports the same checks as errors.
- **The framework itself builds with platform deprecations as errors.** The Objective-C layer builds with `-Werror=deprecated-declarations` against the table's SDK and the Kotlin layer with `allWarningsAsErrors`, so a native API that the newest SDK deprecates fails the framework's own checks and is replaced before release; apps never inherit deprecated native calls from the framework.

## Moving the window

- **When.** After each yearly iOS and Android release, and before each store deadline, a framework minor release raises the table. A window move is never mixed into a patch release.
- **Notice.** The minor release before the move warns: every build of an app whose minimum would fall below the next floor prints the date-free notice "`ui` 0.N raises the iOS minimum to 19.0; this app's minimum is 18.0". The move itself then makes it an error. This is the same one-minor-release notice that conventions.md gives public API (U-1302).
- **SDK and framework stay together.** An app depends on `ui = { sdk = "ui", version = "0.N" }`; building with an older SDK than `version` is an error, and the extension's checks always use the table of the SDK in use, so updating the SDK is the one action that brings the window forward.
- **Release notes** list each move under its own heading, with the old and new values.

## Alternatives considered

| Option | Why not |
|---|---|
| Warnings only below the floor | A warning in a build log is ignored until a store rejects the upload; the rejection then comes at release time instead of during development. |
| Supporting every version the stores allow | iOS 15 and API 24 would keep code paths for platforms few users run, and every native layer change would be tested against seven more years of behaviour. |
| Letting apps pin `target` and the toolchain | Apps would drift behind the store rules and behind what the framework is tested on, and a framework update would change behaviour in apps that skipped several targets. |

## Tasks

- U-112: this document.
- U-1210: `platforms.toml`, the checks in `vex build`, `vex run`, `vex test --device` and `vex doctor`, and the build errors for minimums below the floor.
- U-1201 reads the minimums from the table; Phases 3 and 4 build the platform layers with deprecations as errors.
