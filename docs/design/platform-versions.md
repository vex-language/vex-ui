# Platform versions

Status: approved (U-112).

Vex UI supports a short, fixed window of iOS, Android and toolchain versions and enforces it: a project outside the window doesn't build, and a toolchain older than the framework needs is an error, not a warning. Users update to stay inside the window; the framework never carries code for old platforms.

## The versions table

The SDK sets the levels every app builds for; apps may raise them. `package:ui` declares them in a `[platforms]` table of its `package.toml`, the one place they are written:

```toml
[platforms]
ios = "..."              # oldest iOS an app may run on
android-min = ...        # oldest API level an app may run on
android-target = ...     # targetSdk of every app
android-compile = ...    # compileSdk
```

`vex` reads the table for every app that depends on the package (the highest value wins when several packages declare one) and passes the levels to the native projects through `ios/Vex/Generated.xcconfig` and `android/vex.properties` ([app commands](tool.md), Versions and platform levels); neither the app template nor these docs repeat the numbers. `vex check` prints a note naming each package when they ask for different values, and `vex build --print-app-info --json` prints the resolved levels for other tools.

The toolchain floors (the Xcode and iOS SDK versions, the NDK major, the JDK, and the Gradle and Android Gradle plugin versions the template pins) are checked by the extension (U-1210) and follow the same rules.

## Rules

- **Store requirements are the floor, not the goal.** The window always satisfies the current App Store and Google Play upload rules (today: Xcode 26 with the iOS 26 SDK; target API 36), and moves before each announced deadline, not after it.
- **iOS: the current and previous major releases**, so when a new major release ships the minimum moves up to the one before it, well above the store's own floor. **Android: the last eight releases**, raised by one level with each new release.
- **Apps can raise minimums, never lower them.** An app raises a level with the same key in its optional `[app]` table, or by assigning `IPHONEOS_DEPLOYMENT_TARGET` after the include in its committed xcconfigs or a literal `minSdk` in `android/app/build.gradle.kts`; a level below the SDK's floor is a build error naming the floor. An app can't choose its own SDK, NDK, Gradle or plugin version, and `targetSdk` and `compileSdk` come from the table, so every app targets what the framework tests against.
- **The toolchain is checked on every command that builds, not only by `vex doctor`.** For an app project, `vex build`, `vex run` and `vex test` hand the command to the framework's extension first (V-515), which checks the table and the toolchains and then calls the compiler for each target with `--min-os` from the resolved levels (V-300, V-400), so the C is built for the same minimum as the native project. Plain packages without `ios/` or `android/` folders aren't checked. `vex build`, `vex run` and `vex test --device` stop before compiling when Xcode, the iOS SDK, the NDK, the Android platform, or the JDK is older than the table, with the version found, the version needed and how to update. `vex doctor` reports the same checks as errors.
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
- U-1210: the `[platforms]` table, the checks in `vex build`, `vex run`, `vex test --device` and `vex doctor`, and the build errors for minimums below the floor.
- U-1201 reads the minimums from the table; Phases 3 and 4 build the platform layers with deprecations as errors.
