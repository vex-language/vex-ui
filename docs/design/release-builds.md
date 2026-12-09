# Release builds

Status: proposed (2026-12-09). P4.1; built by P4.2, P4.3, P4.5–P4.7 (U-308, U-407). Store upload docs and a CI recipe are P4.4, on the website.

How `vex build` turns an app project into files a store or a phone accepts: an IPA for iOS, an APK and an App Bundle (AAB) for Android. It extends the [app commands](tool.md) and the [devices CLI](devices-cli.md); the native projects, the version rules and `[app]` stay as those designs accepted them.

## Commands

```
vex build --target ios      [--release | --profile | --debug] [ios flags] [common flags]
vex build --target android  [--release | --profile | --debug] [android flags] [common flags]
vex build --target ios-sim  [--release | --debug]               (exists: a simulator .app, unsigned)
```

| Target | Runs | Gives |
|---|---|---|
| `ios` | `vex build --config-only`, then `xcodebuild archive` on `ios/Runner.xcodeproj`, scheme `Runner`, `-destination generic/platform=iOS`, then `xcodebuild -exportArchive` | `.ipa`, `.xcarchive`, dSYMs |
| `android` | `vex build --config-only` (writes `vex.properties` through `vex build --gradle`'s config, V-408), then `./gradlew assembleRelease bundleRelease` in `android/`; the plugin calls `vex build --gradle` once per variant for all three ABIs | universal `.apk`, `.aab`, R8 mapping, native symbols |

**Modes.** `--release` is the default. `--profile` builds the same `Release` configuration (iOS) and `release` build type (Android) with the profiling hooks of U-1035 once they exist; until then it equals `--release` and says so. `--debug` builds `Debug`/`debug`, signed for development only, never for a store; it exists for side-loading a debuggable build.

**Common flags.**

| Flag | Meaning |
|---|---|
| `--build-name <x.y.z>` | Overrides the store version, the part of `[package] version` before `+` |
| `--build-number <n>` | Overrides the build number, the part after `+` (1 to 2100000000) |
| `-o, --output <dir>` | Output folder; default `build/release/` |
| `--json` | Machine events as in the devices CLI: `building`, then one `built` per file, or `error` |
| `--verbose` | Passes `xcodebuild` and Gradle output through |

**iOS flags.** All optional; without them the Xcode project's own signing settings are used.

| Flag | Environment | Meaning |
|---|---|---|
| `--team <ID>` | `VEX_IOS_TEAM` | `DEVELOPMENT_TEAM` for this build only |
| `--export-method <m>` | | `app-store-connect` (default), `release-testing` (ad hoc), `debugging` (development), `enterprise` |
| `--provisioning-profile <name or UUID>` | `VEX_IOS_PROFILE` | Manual signing: sets `CODE_SIGN_STYLE=Manual` and this profile for Runner |
| `--sign-identity <name>` | `VEX_IOS_IDENTITY` | Manual signing identity; default `Apple Distribution` |

**Android flags.**

| Flag | Meaning |
|---|---|
| `--format apk,aab` | What to build; default both |
| `--abis <list>` | Default `arm64-v8a,armeabi-v7a,x86_64`; the AAB always holds all three |
| `--keystore <path>`, `--key-alias <alias>` | Same as the variables below; the passwords have no flag |

## Inputs

### Identity: where each value lives

The owner's decision of 2026-12-03 (tool.md, Versions and platform levels) keeps one place per value: the version in `package.toml`, platform floors from the SDK with `[app]` overrides, and every native setting in the user-owned `ios/` and `android/`. Release builds read them there; they add no `[app]` identity keys. The version and build number stay in `package.toml`'s `[app]` and are written into both native projects at build time; the bundle and application id, display name, icon and launch screen are edited only in `ios/` and `android/`.

| Value | iOS source | Android source |
|---|---|---|
| Bundle / application id | `PRODUCT_BUNDLE_IDENTIFIER` of Runner | `applicationId` in `app/build.gradle.kts` |
| Version, build number | `[package] version = "1.2.0+7"`, via `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION` | the same, via `vex.versionName`, `vex.versionCode` |
| Display name | `CFBundleDisplayName` in `Runner/Info.plist` | `android:label` in the manifest |
| Icon | `Runner/Assets.xcassets/AppIcon` | `mipmap-*/ic_launcher*` |
| Launch screen | `Base.lproj/LaunchScreen.storyboard` | the launch theme in `res/values/styles.xml` |
| Minimum OS | `[app] ios`, floor from `package:ui` (`18.0`) | `[app] android-min`, floor `29`; target and compile `36` from the SDK |
| Release logs | `[app] release-logs = true` | the same |

The brief for P4.1 named `[app]` keys for the id, display name, icon and launch screen. They would undo that decision, so this spec doesn't add them; the approver can reopen it.

### Signing

Secrets never go in a file in the project, on the command line or in output. Everything comes from the keychain (iOS) or the environment (Android).

**iOS.**
- **Automatic** (the template's `CODE_SIGN_STYLE = Automatic`): the team is the project's `DEVELOPMENT_TEAM`, or `--team`. The archive runs with `-allowProvisioningUpdates`, so Xcode creates or fetches the distribution profile with the Apple ID signed in to Xcode, or with an App Store Connect API key from `VEX_ASC_KEY_PATH`, `VEX_ASC_KEY_ID` and `VEX_ASC_ISSUER_ID` (passed as `-authenticationKeyPath`, `-authenticationKeyID`, `-authenticationKeyIssuerID`) on CI.
- **Manual**: `--provisioning-profile` plus a certificate already in the login or CI keychain. The profile must be installed (`~/Library/Developer/Xcode/UserData/Provisioning Profiles`).
- The export options plist is generated into `build/ios/ExportOptions.plist` from the flags (method, `teamID`, `signingStyle`, `provisioningProfiles` keyed by the bundle id) and never committed.

**Android.**

| Variable | Holds |
|---|---|
| `VEX_ANDROID_KEYSTORE` | Path to the upload or release keystore (`.jks` or `.p12`) |
| `VEX_ANDROID_KEY_ALIAS` | Key alias |
| `VEX_ANDROID_KEYSTORE_PASSWORD` | Store password |
| `VEX_ANDROID_KEY_PASSWORD` | Key password; defaults to the store password |

The `org.vexlang.ui` Gradle plugin reads these with `System.getenv` and gives the `release` build type a `vexRelease` signing config, only when the project's `release` has no `signingConfig` of its own: a user's config always wins. The template's `.gitignore` already ignores `*.keystore` and `keystore.properties`. A build without them is an error for `--release` and `--profile`; it never falls back to the debug key, which `vex run` alone still uses.

## Outputs

All under `build/release/` (or `-o`), named `<package>-<version>-<build>`:

```
build/release/
  ios/todo-1.2.0-7.ipa
  ios/todo-1.2.0-7.xcarchive/        dSYMs inside
  android/todo-1.2.0-7.apk           universal, signed (v2 + v3 schemes)
  android/todo-1.2.0-7.aab           signed with the upload key
  android/todo-1.2.0-7-mapping.txt   R8 mapping for the Play Console
  android/todo-1.2.0-7-symbols.zip   native debug symbols for the Play Console
  SHA256SUMS                         one line per file above, `shasum -a 256` format
```

The last lines printed are each file's path, size and SHA-256; with `--json`, one `{"event":"built","path":…,"bytes":…,"sha256":…}` per file. A new build of the same version replaces its own files and leaves other versions alone. `vex clean` removes `build/`.

## Behaviour

### Checks before building

Each failure is one line, `error: <text>`, exit status 1 (2 for a usage error). Checked in this order, all reported before stopping:

| Check | Error |
|---|---|
| `ios/Runner.xcodeproj` or `android/` exists for the target | `this app has no ios/ project; --target ios needs one` |
| Version | `version "1.2" has no valid store version: use x.y.z or x.y.z+n in [package] version` |
| Build number | `build number 0 is out of range: both stores take 1 to 2100000000` |
| Minimum OS | `[app] ios = "17.0" is below the SDK's floor 18.0` (existing check) |
| Bundle / application id | `application id "com.example.todo" is the template's placeholder: change it in android/app/build.gradle.kts` (and the same for `PRODUCT_BUNDLE_IDENTIFIER`, for `--release` only); `bundle id "my app" isn't a reverse-DNS id` |
| iOS team | `no signing team: set one for Runner in Xcode (Signing & Capabilities) or pass --team` |
| iOS manual profile | `provisioning profile "X" isn't installed` / `profile "X" is for com.a.b, not com.a.c` / `profile "X" expired on 2026-11-01` |
| Icon | `AppIcon has no 1024-pixel image` / `the 1024-pixel app icon has transparency, which the App Store rejects` / `ic_launcher is missing from mipmap-xxxhdpi` |
| Launch screen | `LaunchScreen.storyboard is missing but Info.plist names it` |
| Android keys | `VEX_ANDROID_KEYSTORE isn't set: a release build needs your upload key (see vex help build)` / `keystore /x.jks doesn't exist` / `alias "upload" isn't in /x.jks` (checked with `keytool -list`, password through `-storepass:env`) / `the keystore password is wrong` |
| Debug machinery | the release check of [security](security.md) section 4 runs on the built binary; a hit fails the build naming the symbol |

### Caching

- Xcode derived data stays in `build/ios`, Gradle's in `build/android` and its own cache; the Vex library is rewritten only when it changes (`--xcode`, `--gradle`), so a rebuild with no `.vx` change compiles nothing of Vex.
- The archive, the export and the Gradle packaging always run, so the outputs carry the current version and signature.
- Nothing secret is cached: no password in Gradle properties, the configuration cache or `build/`.

### Release logs

In release builds the app's standard output and error go nowhere unless `[app] release-logs = true`: on Android the runtime doesn't pipe them to logcat (V-408); on iOS a release app started from the home screen has no console, and with the key set they go to the unified log under the app's subsystem (U-815). The key is for diagnosing a store build, not for shipping.

## Physical iPhone (U-308)

`vex run --device <iPhone> --release` builds as above with the team, installs with `devicectl device install app` and launches; Developer Mode must be on and the phone trusted. `vex build --target ios --export-method release-testing` gives an ad hoc IPA for registered devices; `xcrun devicectl device install app --device <udid> <ipa>` installs it. Missing Developer Mode, an unregistered device and an expired profile each get their own message from `devicectl`'s error, rewritten to say what to do.

## Uploading (brief; full docs are P4.4)

- **App Store.** Upload the IPA with Apple's Transporter app, or `xcrun altool --upload-app -f <ipa> -t ios --apiKey <id> --apiIssuer <issuer>`. TestFlight picks it up after processing. The API key and issuer come from the environment (`VEX_ASC_KEY_PATH`, `VEX_ASC_KEY_ID`, `VEX_ASC_ISSUER_ID`), never from the repo, and `vex` never prints them.
- **Play Store.** Create the app in the Play Console, enrol in Play App Signing, keep the keystore above as the upload key, and upload the `.aab` with its mapping and symbols to a testing track, then production. The APK is for side-loading and other stores.

## Acceptance tests

Run from `tools/e2e/release/` with a fresh `vex new --app` project, the owner's team and an upload keystore from the environment. Each ends with a screenshot kept under `notes/evidence/<task>/`.

| PLAN | Test | Passes when |
|---|---|---|
| P4.2 | `vex build --target ios` on a fresh app; then `--target ios-sim --release` and install on a simulator | IPA, archive and `SHA256SUMS` exist; `codesign -dv` shows the team; the simulator app launches to the counter screen (screenshot). An IPA is built for devices, so the IPA itself is checked on a phone in P4.5 |
| P4.3 | `vex build --target android`; `adb install` the APK on the phone | APK and AAB exist, `apksigner verify` passes with the upload key's certificate; the app launches to the counter screen (screenshot) |
| P4.5 | Ad hoc IPA installed on a physical iPhone with `devicectl` | The app launches to the counter screen (screenshot) |
| P4.6 | `bundletool validate --bundle <aab>`; `bundletool build-apks --connected-device` then `install-apks` | Both pass; the app from the bundle launches on the phone (screenshot) |
| P4.7 | Set id `org.vexlang.release`, `version = "1.2.0+7"`, a new display name and icon; build both | Home screen shows the name and icon on both (screenshot); `devicectl device info apps` and `adb shell dumpsys package` report 1.2.0 and 7 |
| — | Each error row above, on headless, by `packages/ui/tools/cli/test/` | The exact message and exit status |

## Open for approval

- New flags and variables above (`--team`, `--export-method`, `--provisioning-profile`, `--sign-identity`, `--format`, `--abis`, `--keystore`, `--key-alias`, `VEX_IOS_*`, `VEX_ASC_*`, `VEX_ANDROID_*`) and the `release-logs` key on iOS.
