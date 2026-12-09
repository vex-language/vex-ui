# {{Name}}

An app built with Vex UI: views written in Vex, drawn with UIKit on iOS and Android views on Android.

## Getting started

You need the Vex SDK with Vex UI, and for iOS a Mac with Xcode 26 or later and an iOS simulator. `vex doctor` says what is missing.

```sh
vex test                 # the view tests, on the headless backend
vex devices              # simulators, emulators and phones to run on
vex run                  # build, install and run on a simulator or phone
vex logs                 # the app's log, without building it again
```

`vex run` picks the only running device; name another with `--device <id or name>`. In a run, `r` reloads the code, `R` restarts the app and `q` quits.

Run and debug from VS Code: pick a device in the status bar, press F5. The Debug, Profile and Release configurations are in `.vscode/launch.json`.

## Project structure

```
package.toml          the package: name, version, dependencies
lib/
  main.vx             the entry point: fn main() starts the app
  app.vx              the root view
  screens/            one view per screen; every folder under lib/ is a module
test/                 view tests, run by vex test on the headless backend
integration_test/     whole-app tests, run on a device by vex test --device
assets/               images and files bundled with the app
ios/                  the iOS app's Xcode project
android/              the Android app's Gradle project
```

`ios/` and `android/` are this app's own native projects: commit them and change them as you need. The host, the platform layers and the build steps come from Vex UI, so they stay small.

## Tests

```sh
vex test              # every *_test.vx file under test/
vex test -filter Add  # only the tests whose names contain "Add"
```

The tests in `integration_test/` drive the whole app. `vex test` leaves them out, since they are meant for devices; until the device runner exists, `vex test integration_test` runs them on this computer.

## iOS

Open `ios/Runner.xcodeproj` in Xcode and press Run, or build from the terminal:

```sh
xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios build
xcrun simctl install <simulator> build/ios/Build/Products/Debug-iphonesimulator/Runner.app
xcrun simctl launch <simulator> <bundle id>
```

The Runner target's "Build Vex" phase compiles the Vex code into a library for the SDK and architectures Xcode is building, and Xcode links it. It finds the toolchain through `ios/Vex/Generated.xcconfig`, which is written for this machine and never committed. If it is missing, the build stops with "run vex build --config-only once, or set VEX_ROOT"; `vex build --config-only`, or any `vex run`, writes it again.

Signing, the team, capabilities, entitlements and schemes are set in Xcode like in any other iOS app.

## Android

`android/` is the app's Gradle project. Build it with `./gradlew assembleDebug` in `android/`, or open the folder in Android Studio and press Run; the debug APK is `build/android/app/outputs/apk/debug/app-debug.apk`. The `org.vexlang.ui` plugin, which `app/build.gradle.kts` applies, compiles the Vex code into `libapp.so` for each processor and adds Vex UI's host activity, which `MainActivity` subclasses.

The plugin finds the toolchain and Vex UI through `android/vex.properties`, which is written for this machine and never committed, like `local.properties` and the Gradle wrapper scripts; `vex build --config-only` writes them again. Building for Android needs the Android SDK with its NDK and JDK 17 or later.

An `Image("Name")` reads the image set `Name` in `ios/Runner/Assets.xcassets` on iOS and the drawable `name` (lowercased) in `android/app/src/main/res/drawable-*` on Android, such as the template's `VexMark`.

## Changing the app

| What | Where |
|---|---|
| Name under the icon | iOS: `CFBundleDisplayName` in `ios/Runner/Info.plist`. Android: `app_name` in `android/app/src/main/res/values/strings.xml` |
| App id | iOS: Runner's Bundle Identifier in Xcode (`PRODUCT_BUNDLE_IDENTIFIER`). Android: `applicationId` in `android/app/build.gradle.kts`. iOS ids hold letters, digits, `-` and `.`; Android ids letters, digits and `_`, each part starting with a letter, so an app id with `_` is written with `-` on iOS |
| Version and build number | `version = "1.0.0+1"` in `package.toml`: the store version, then the build number after `+`. Both platforms read it; to set either yourself, write it in `ios/Runner/Info.plist` in place of `$(MARKETING_VERSION)` or `$(CURRENT_PROJECT_VERSION)`, or as `versionName` or `versionCode` in `android/app/build.gradle.kts` |
| Icon | iOS: `ios/Runner/Assets.xcassets/AppIcon.appiconset`, one opaque 1024 by 1024 image. Android: the `mipmap-*` folders in `android/app/src/main/res`, with the adaptive icon's background, foreground and monochrome layers. The source image is `assets/icon.png` |
| Launch screen | iOS: `ios/Runner/Base.lproj/LaunchScreen.storyboard`. Android: the theme in `res/values/themes.xml` |
| Minimum OS | Set by the SDK; to raise it, add `ios = "26.0"` or `android-min = 31` to the `[app]` table in `package.toml`, or assign `IPHONEOS_DEPLOYMENT_TARGET` after the includes in `ios/Vex/Debug.xcconfig` and `Release.xcconfig`, or `minSdk` in `android/app/build.gradle.kts`. A value below the SDK's minimum is an error |

## Upgrading Vex UI

The tools never rewrite a committed file in `ios/` or `android/`. The files that depend on your machine or the build (`ios/Vex/Generated.xcconfig`, the library in `ios/Vex/`, `android/vex.properties`) are written again by each build and never committed.

The native projects record the template version they came from as `VEX_TEMPLATE_VERSION`, in `ios/Vex/Debug.xcconfig`, `ios/Vex/Release.xcconfig` and `android/gradle.properties`. When a Vex UI release needs a change in them, it raises the version and its release notes give the change as a small patch, such as a line in an xcconfig file or a key in `Info.plist`. Apply it and raise `VEX_TEMPLATE_VERSION` to match. Builds warn when the project's version is older than the framework's.
