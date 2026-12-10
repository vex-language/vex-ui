# Devices and run CLI

Status: proposed (2026-12-03). U-1003, U-1004, U-1012.

The machine-readable command line that lists devices, boots them and runs an app on one. The terminal, CI and the editor extensions all use this one implementation; an editor extension is a thin interface over it and never calls `simctl`, `devicectl`, `adb` or `xcodebuild` itself. It is the `ui` extension's executable ([app commands](tool.md)): `vex` runs it for `vex devices` and `vex logs` anywhere, and for `vex run`, `vex build`, `vex test` and `vex clean` in projects with `[app]`, so users and editors only ever call `vex`. Choices open for review are marked **Proposal**.

## Commands

```sh
vex devices [--json] [--watch] [--boot <id or name>]
vex run [--device <id or name>] [--target ios|android] [--mode debug|profile|release] [--oslog] [--verbose] [--json] [program]
vex test --device <id or name> [-filter text] [-timeout seconds] [--json] [program]
```

`devices boot <id>` and `emulators launch <avd>`, the first spellings, still work after `vex devices`. Without `--device`, `run` takes the only running device, of the `--target` platform when given; `--machine` is `--json`, `--release` and `--debug` set `--mode`.

`test` runs a project's view tests on an iOS simulator, as [testing](testing.md), On the iOS Simulator, describes; `program` may also be one module of the project, such as `packages/ui/lib/testing`.

- `program` is the app's project folder, the current folder by default. A path inside a project, such as `lib/main.vx`, means the project that holds it: the nearest folder at or above it with a `package.toml`. For `headless` a `.vx` file outside any project is run on its own (Headless, below).
- Without `--json` every command prints for people: a table, progress lines, the app's log as plain text and errors in the compiler's own format. With `--json` it prints JSON lines on stdout and nothing else there; anything for people goes to stderr.
- The exit status is 0 on success, 1 when the command failed and 2 for a usage error. With `--json`, every non-zero exit, a usage error or a crash included, comes after exactly one `error` event whose `code` is that status. `run` exits with 0 once the app has exited on its own, whatever its code, since the `exited` event carries that, or when it was stopped (`q`, Ctrl-C, `stop`). An app ended by a signal no stop asked for makes it exit with 128 plus the signal, and one that printed a crash report (`FATAL EXCEPTION`) without a signal with 1, each after an `error` event saying why; it also exits 1 when the run itself failed.

## Protocol

Every command run with `--json` prints this line first:

```json
{"protocol":1,"version":"0.1.0","command":"devices"}
```

`protocol` is raised only for a change an existing reader can't ignore: a renamed or removed field, an event whose meaning changed. New fields and new events don't raise it, and readers ignore what they don't know. An extension checks `protocol` before reading on and refuses a CLI whose number it doesn't support, naming both. `version` is the framework's version, for messages.

Every later line is one JSON object. Strings are UTF-8, with control characters escaped; a line never holds a raw newline. Fields with no value are left out rather than written as `null`.

## Devices

`devices --json` prints one device per line, then ends:

```json
{"protocol":1,"version":"0.1.0","command":"devices"}
{"id":"headless","name":"Headless","platform":"headless","kind":"simulator","state":"booted","osVersion":""}
{"id":"9526FF02-5C4C-475F-8DAF-6CFD3252F865","name":"iPhone 17","platform":"ios","kind":"simulator","state":"booted","osVersion":"26.4","runtime":"com.apple.CoreSimulator.SimRuntime.iOS-26-4"}
{"id":"BD9ACA32-7690-41AD-A9D0-C3686056F02D","name":"iPad Pro 11-inch (M5)","platform":"ios","kind":"simulator","state":"shutdown","osVersion":"26.4","runtime":"com.apple.CoreSimulator.SimRuntime.iOS-26-4"}
{"id":"00008020-001378E81E3B002E","name":"iPhone","platform":"ios","kind":"physical","state":"unavailable","osVersion":"18.7.9","reason":"not connected"}
{"id":"compose_test","name":"compose_test","platform":"android","kind":"emulator","state":"shutdown","osVersion":"","reason":"Android apps aren't available until the Android layer"}
```

| Field | Values |
|---|---|
| `id` | The tool's own id: a simulator's UDID, a phone's UDID (the one Xcode and `devicectl --device` accept), an adb serial, or an Android virtual device's name while it is off. Stable, so editors keep it between sessions. `headless` for the headless backend |
| `name` | The name to show |
| `platform` | `ios`, `android`, `headless`; `macos` is reserved for a Mac backend |
| `kind` | `simulator`, `emulator`, `physical`. `headless` is listed as a `simulator`: it runs on this machine and needs no connection |
| `state` | `booted` (ready to run on), `shutdown` (can be booted), `connected` (a phone ready to run on), `unavailable` (can't be used now: see `reason`) |
| `osVersion` | `26.4`, `18.7.9`, `14`; empty when unknown, as for an emulator that is off |
| `runtime` | iOS simulators only: the simulator runtime's identifier |
| `reason` | Why a device can't be used now, or what is missing: `not connected`, `not paired: unlock the phone and trust this Mac`, `Developer Mode is off`, `unauthorized: accept the debugging prompt on the phone`, the simulator runtime's own availability error, or Android's `not available until the Android layer`. May also be set on a usable device as a note |

Rules:

- **Always a `headless` entry**, first, on every machine.
- **Unusable devices are listed** with `state` `unavailable` and a `reason`, so a picker can show them greyed out with the reason instead of hiding them.
- **Sources.** iOS simulators from `xcrun simctl list devices -j` (all devices, `isAvailable` false giving `unavailable` with its `availabilityError`); phones from `xcrun devicectl list devices --json-output <temp file>` (only `reality` `physical`; `connectionProperties.tunnelState` `connected` gives `connected`; `pairingState` and `deviceProperties.developerModeStatus` give the reasons); Android from `adb devices -l` and `emulator -list-avds`. A running emulator is listed once, by its adb serial (`emulator-5554`), with its virtual device's name.
- **Missing tools aren't errors.** Without Xcode (or off macOS) there are no iOS devices; without adb or the emulator there are no Android ones. The command still succeeds, and `--json` adds one line per missing tool, so an editor can say why a platform is empty:

  ```json
  {"event":"unavailable","platform":"android","reason":"adb not found: install the Android SDK platform-tools or set ANDROID_HOME"}
  ```

  adb and the emulator are found in `$ANDROID_HOME`, then `$ANDROID_SDK_ROOT`, then `~/Library/Android/sdk` (macOS) or `~/Android/Sdk` (Linux), then `PATH`.
- Without `--json` the same list prints as a table: name, id, platform, kind, state and OS version, with the reason in place of the state for unusable devices, and the missing tools under it.

### Watching

`devices --watch --json` prints the protocol line, one `added` event per current device, then an event whenever something changes, until it is stopped:

```json
{"event":"added","device":{"id":"9526FF02-...","name":"iPhone 17","platform":"ios","kind":"simulator","state":"shutdown","osVersion":"26.4","runtime":"com.apple.CoreSimulator.SimRuntime.iOS-26-4"}}
{"event":"changed","device":{"id":"9526FF02-...","name":"iPhone 17","platform":"ios","kind":"simulator","state":"booted","osVersion":"26.4","runtime":"com.apple.CoreSimulator.SimRuntime.iOS-26-4"}}
{"event":"removed","device":{"id":"9526FF02-...", "...":"..."}}
```

- It polls every 2 seconds: the three listing commands above take about 0.1 s each, with no simulator booted for it. `changed` carries the whole new device; `removed` the last one seen. Two devices are the same when their `id`s match; `changed` means another field differs.
- `unavailable` lines for missing tools are printed once at the start, and again only when a tool appears or disappears.
- Without `--json`, `--watch` prints a line per change, `+ iPhone 17 (shutdown)`, `~ iPhone 17 (booted)`, `- iPhone 17`.
- SIGINT or SIGTERM ends it with status 0.

### Booting

`devices boot <id> --json` boots an iOS simulator:

```json
{"protocol":1,"version":"0.1.0","command":"devices boot"}
{"event":"booting","device":{"id":"BD9ACA32-...","state":"shutdown", "...":"..."}}
{"event":"booted","device":{"id":"BD9ACA32-...","state":"booted", "...":"..."}}
```

It runs `xcrun simctl boot <id>`, waits with `xcrun simctl bootstatus <id>` until the simulator can install apps, and opens the Simulator app on it (`open -a Simulator --args -CurrentDeviceUDID <id>`) so its window shows. A booted simulator gives `booted` at once. On failure it prints `{"event":"error","message":"..."}` and exits 1. An unknown id, a phone (which can't be booted), `headless`, or an Android id (which goes through `emulators launch`) are errors.

`emulators launch <avd> --json` starts an Android emulator: `booting`, then `emulator -avd <avd>` started detached, then `booted` once `adb -s <serial> shell getprop sys.boot_completed` answers `1` (polled every second, for at most 180 seconds), with the device by its adb serial. It needs adb and the emulator only, not the Android layer, so it works now.

**Proposal: `emulators launch` stays its own command** as the approved contract has it, and `vex run --device <avd>` also starts an emulator that is off. [App commands](tool.md) proposed `vex devices --boot` for both platforms; with V-515 the two spellings are `vex devices boot <id>` and `vex emulators launch <avd>`, and tool.md follows this doc.

## Running

```sh
vex run --device 9526FF02-5C4C-475F-8DAF-6CFD3252F865 --mode debug --json examples/hello
```

```json
{"protocol":1,"version":"0.1.0","command":"run"}
{"event":"building","device":"9526FF02-...","configuration":"Debug","project":"ios/Runner.xcodeproj"}
{"event":"installing","path":"build/ios/Build/Products/Debug-iphonesimulator/Runner.app"}
{"event":"launching","appId":"com.example.hello"}
{"event":"launched","appId":"com.example.hello","pid":84849}
{"event":"log","stream":"stdout","text":"hello","timestamp":"2026-12-03T15:12:42.118Z"}
{"event":"exited","signal":"SIGKILL","stopped":true}
```

| Event | Fields |
|---|---|
| `building` | `device`, `configuration`; `project` for iOS. With `--verbose`, further `building` events carry `text`, one per line of the build's output |
| `booting`, `booted` | `device`: as for `devices boot`, when the device was off |
| `installing` | `path`: the built app |
| `launching` | `appId` |
| `launched` | `appId`, `pid` |
| `log` | `stream` (`stdout`, `stderr`, `oslog`), `text` (one line, without its newline), `timestamp` (UTC, ISO 8601 with fractions of a second, when the CLI read the line) |
| `exited` | `code` (the app's exit status) or `signal` (`SIGTERM`, `SIGKILL`, the signal's name), and `stopped`: `true` when the run was stopped by SIGINT or SIGTERM to the CLI, `false` when the app ended itself; `reason` when neither `code` nor `signal` tells how the run ended: `device shut down`, `simulator closed` or `app exited` |
| `diagnostic` | `severity` (`error`), `message`, `file`, `line`, `column`: one compile error |
| `error` | `message`, never empty; `code`, the exit status that follows; `source`, `ui` for the extension and `vex` for vex itself; `details`, the last lines of the failing tool's output |

- Event order is fixed: `building`, `booting` and `booted` when needed, `installing`, `launching`, `launched`, any `log`s, and `exited`; or an `error` at any point, after which the command ends with its `code`. A build that fails prints one `diagnostic` per compile error found, then the one `error` naming the step (`xcodebuild failed with exit code 65`).
- When `xcodebuild` fails because vex rewrote a build settings file that Xcode had already read (vex's `... changed, and Xcode read the old one before this build began; build again`), the build runs once more, with a `building` event whose `text` says so, and fails only if that second build does.
- `xcodebuild` and Gradle run in a process group of their own, recorded as `<group> <owner>` in the app's `build/.vex-build.pid`. SIGINT, SIGTERM or SIGHUP to the run ends the whole group, with SIGKILL after 5 s. A run that finds the file with its owner alive fails with `another build is running in this app; stop it or wait`; one whose owner is gone while the group still runs `xcodebuild` or Gradle ends that group and builds. A build that fails on a locked build database or Gradle lock gets the same message.
- `--mode` is `debug` by default. `debug` builds the `Debug` configuration, `profile` and `release` build `Release`; `profile` will differ from `release` once the framework has profiling hooks (U-1010).
- Compile errors are read from the build's output in the compiler's format, `error: <message>` followed by ` --> <file>:<line>:<column>`, and in clang's, `<file>:<line>:<column>: error: <message>`. A relative `file` is made absolute against the folder the compiler ran in, so an editor can open it.
- `log` lines carry the app's output only, never the build's or the tools'.

### iOS simulators

1. **Boot** the simulator if it is off, as `devices boot` does.
2. **Build** the app's committed project: `xcodebuild -project ios/Runner.xcodeproj -scheme Runner -configuration <Debug|Release> -destination id=<udid> -derivedDataPath build/ios build`, from the app's folder, with `CODE_SIGNING_ALLOWED=NO`. The project's own "Build Vex" phase compiles the Vex code ([app commands](tool.md), Native projects); the CLI writes nothing into `ios/`. When `ios/Runner.xcodeproj` is missing it's an error saying so.
3. **Install** `build/ios/Build/Products/<Configuration>-iphonesimulator/*.app` (the only app there) with `xcrun simctl install`. The app id is the bundle's `CFBundleIdentifier`, read with `plutil`.
4. **Launch** with `xcrun simctl launch --console-pty --terminate-running-process <udid> <appId>`. The app's stdout and stderr share the console's pseudo-terminal, so both arrive as `log` lines with `stream` `stdout`; `simctl` keeps them line-buffered, which a pipe wouldn't. The pid comes from `xcrun simctl spawn <udid> launchctl list` (the `UIKitApplication:<appId>` entry), polled until it shows, since `simctl launch` prints its own pid line only when it ends.
5. **`--oslog`** adds the app's unified log: `xcrun simctl spawn <udid> log stream --style ndjson --level debug --predicate 'process == "<executable>"'`, each entry a `log` line with `stream` `oslog` and the entry's own timestamp. It is off by default because `NSLog` and the framework's own messages reach both the console and the unified log, which would show them twice.
6. **Exit.** When the app ends, the console closes and `simctl launch` returns, always with status 0: it doesn't pass on the app's exit status. The CLI reads it from the simulator's log, where `runningboardd` records `termination reported by launchd (0, 0, <wait status>)` for the pid, and decodes the wait status into `code` or `signal`. When that line isn't found within 3 seconds, `exited` has neither field.
7. **Watch.** `simctl launch` doesn't always return when the app is gone: quitting Simulator.app or shutting the simulator down can leave it waiting. So while the app runs, the CLI looks every second at `xcrun simctl spawn <udid> launchctl list`. When that fails and `xcrun simctl list devices -j` shows the simulator isn't booted, the run ends with `exited` with `reason` `device shut down`. Simulator.app may quit without shutting the simulator down, leaving the app running unseen; so when one look finds Simulator.app running (`pgrep -x Simulator`) and a later one doesn't, the CLI stops the app with `simctl terminate` and ends the run with `reason` `simulator closed`. A run that never had Simulator.app open, such as a check without a screen, isn't affected. When the app's entry is missing three looks in a row, it ends with `reason` `app exited`. A reload or restart can replace the app's process, so looks taken while one is under way, or in a launch that just replaced the last one, don't count. A run whose console closed on its own also checks the simulator, and reports `device shut down` rather than reading the log of a simulator that isn't running.

### Phones

Built the same way with `-destination id=<udid>` and without `CODE_SIGNING_ALLOWED=NO`, adding `-allowProvisioningUpdates`; signing is the user's, set in Xcode (U-308). Then `xcrun devicectl device install app --device <udid> <app>` and `xcrun devicectl device process launch --device <udid> --console --terminate-existing --json-output <temp file> <appId>`, whose console carries the app's output as `stdout`, and whose JSON gives the pid; `exited` takes `code` or `signal` from `devicectl`'s own exit. A phone in state `unavailable` stops the run with its `reason`. Phone runs are implemented but untested until a phone is connected to the machine that runs the checks.

### Headless

`--device headless` needs no device and no native project. For an app project it runs the app's view tests on the headless backend, `"$VEX" test` in the project folder (`--release` added for `profile` and `release`), since a headless app has no window to show; the tests' output is the run's log. For a `.vx` file outside any project it runs `"$VEX" run <file>` (`--release` is not a `vex run` flag, so `profile` and `release` build it with the default optimisation). `building` is printed before the command starts, `launching` and `launched` (with the child's pid and the project's package name as `appId`) once it has; compile errors become `error` events as above; `exited` has the command's own exit code. A program's output is buffered on a pipe, so on macOS the command runs under `script -q /dev/null`, which gives it a pseudo-terminal: lines arrive as they are printed, and stdout and stderr both arrive as `stdout`, as on simulators. Elsewhere it runs on pipes, with the streams apart but buffered (see Language features missing).

### Android

`run` on an Android phone or emulator (an emulator that is off is started first) writes `android/vex.properties`, `android/local.properties` and the Gradle wrapper, as `vex build --config-only` does, then builds with the app's Gradle project for the device's ABI only: `./gradlew -q assembleDebug -Pandroid.injected.build.abi=<abi>` in `android/`, `assembleRelease` for `profile` and `release` (Android has no profile build type). The APK and the application id come from the `output-metadata.json` Gradle writes beside it, under `build/android/app/intermediates/apk/<variant>` for a one-ABI build; a release APK the project doesn't sign is signed with the debug key in `~/.android/debug.keystore` into `build/android/run/`. `building` has `"project":"android"`. It installs with `adb -s <serial> install -r -t` (a one-ABI build is marked test-only), finds the launch activity with `cmd package resolve-activity --brief` and starts it with `am start -W -S -n`, then reports `launched` with the app's pid. Logs are `adb logcat -v tag --pid=<pid>` limited to the tag the runtime writes standard output under (the package's name: priority `E` is `stderr`, the rest `stdout`) and `AndroidRuntime`, `System.err` and `libc` crash lines, which come as `stderr` with their tag. The run ends when the app's process does (a shell loop on the device watches `/proc/<pid>`), with no exit code, which Android doesn't report; an unplugged device ends it with reason `device disconnected`. `stop`, `q` and SIGINT stop the app with `am force-stop`. A release build logs only when `[app]` has `release-logs = true`. Hot reload and restart aren't on Android yet: `reload` and `restart` are answered with `reloading` and then `reloadFailed` with reason `unsupported` and a message, and the app runs on; `launched` has `"reload":"none"`.

### Stopping

SIGINT or SIGTERM to the `run` process stops the app and ends with an `exited` event with `stopped` true, then status 0:

- after `launched`: `xcrun simctl terminate <udid> <appId>`, or `xcrun devicectl device process terminate --device <udid> --pid <pid>` on a phone, or SIGTERM to the headless child; `exited` follows when the console closes, with the signal the app got (`simctl terminate` ends an app with SIGKILL). Only the app this run launched is stopped: `simctl launch --terminate-running-process` and `simctl terminate` name its app id, and nothing else on the device is touched;
- before `launched`: the running step's process (xcodebuild, the install) gets SIGTERM, nothing is installed or launched, and `exited` has `signal` `SIGINT` or `SIGTERM`, the one the CLI received.

A second SIGINT while stopping ends the CLI at once, without waiting for the app.

A script that starts the CLI in the background must turn on job control (`set -m`) to be able to stop it with SIGINT: a non-interactive shell starts background jobs with SIGINT ignored, and a signal ignored on entry can't be trapped. Editors start it with the default signal handling and need nothing.

**How it works.** `vex` passes the signals it gets on to the extension's executable, `packages/ui/extension/bin/vex-ui`, a short POSIX sh script that does this part:

- It builds the Vex program on first use (below), starts it in the background with its stdin passed on, and waits for it. A background job of a non-interactive shell ignores SIGINT, so a Ctrl-C in the terminal reaches only the script, not the program or the tools it started.
- It gives the program a state file in `VEX_UI_STATE`. The program writes to it, replacing it each time, the step it is in: `child <pid>` while a build or install runs, `sim <udid> <appId>`, `phone <udid> <pid>` or `child <pid>` once the app runs.
- On SIGINT or SIGTERM the script writes `stop <SIGNAL>` to a second file, `VEX_UI_STOP`, then runs the terminate command the state file names, or sends SIGTERM to the `child` pid. The program sees its step end, finds the stop file, prints `exited` with `stopped` true and exits. The script waits for it and exits with its status.

When `vex:process` or `vex:os` gains signal handlers, the program handles the signals itself and the script shrinks to the build-and-exec lines.

### The command channel

stdin carries commands, one JSON object per line, for `run` only, read once the app has launched on a simulator (U-1015); runs on phones and the headless device don't read it yet and say so with `reload` `none` on `launched`. A line the CLI doesn't understand is answered with `{"event":"error","message":"unknown command: reload"}` once the channel is read, and the run goes on.

| Command | Meaning | Task |
|---|---|---|
| `{"command":"reload"}` | Hot reload: apply the changed code, keeping state | U-1015, U-1017, U-1018, V-500 |
| `{"command":"restart"}` | Hot restart: apply the changed code, resetting state | U-1015 |
| `{"command":"stop"}` | Stop the app, as SIGINT does | |

A reader may leave stdin open or closed; it is read through a `cat` child, since reading stdin in the program itself would block it. The requests' fields and the events they produce are in [hot reload](hot-reload.md).

## Finding the CLI

An editor extension and scripts run `vex`: the setting `vexui.cli` when the user set it, else the Vex extension's `vex.path`, else `vex` on `PATH`. `vex` finds the `ui` extension in its SDK's `extensions/ui` and runs `bin/vex-ui` with `VEX`, `VEX_SDK` and `VEX_EXTENSION` set.

The CLI builds an app with `$VEX`, the `vex` that ran it, whose folder `$VEX_SDK` is, except when the app's `ui` path dependency sits in a framework checkout, the nearest folder above it with `VEX_COMMIT` and `tools/vex.sh`: then it asks `tools/vex.sh --root` for the toolchain built from that commit, which builds it first when missing, and uses its `bin/vex` for every build, restart and headless run. Xcode's "Build Vex" phase runs the toolchain `VEX_ROOT` in `ios/Vex/Generated.xcconfig` names, and that toolchain writes its own folder back there, so before calling xcodebuild the CLI writes `ios/Vex` again with `vex build --xcode` whenever the file is missing or names another toolchain; otherwise a new SDK would never reach the app. A build started from Xcode itself uses the toolchain last written until a CLI run moves it. It passes on the `VEX_LINK` of the committed `ios/Vex/<Configuration>.xcconfig`, as Xcode's phase sees it, so the link flags match and the first build links without a second one. A project without the committed `ios/Vex/Debug.xcconfig` builds its Vex code its own way and is left alone.

### Building the CLI

The CLI is a Vex program in `packages/ui/tools/cli/` (a project of its own, with its tests in `test/`). The script builds it with `"$VEX" build` into `cli/build/vex-ui` the first time and again whenever a `.vx` file there or `package.toml` is newer than the binary, so the first command takes a few seconds and later ones start at once. `build/` is git-ignored. A released extension ships the binary built, with no sources, so the script only runs it.

## Versions

The CLI's `version` is `[package] version` of `packages/ui/package.toml`, compiled in. `protocol` is a constant in the CLI's source; raising it is a change to this doc first.

## Changes to app commands

When this is approved, [app commands](tool.md) follows it:

- `vex run --machine` becomes `--json`, with the events above, and `--release` becomes `--mode release` (`--release` stays as its shorthand for people).
- `vex devices --boot <id>` boots simulators and emulators alike; `vex devices boot <id>` and `vex devices emulators launch <avd>`, U-1003's original two commands, stay as other spellings.
- Device states are `booted`, `shutdown`, `connected` and `unavailable` with a `reason`, in place of `running`, `off`, `connected` and `unauthorised`.
- `vex devices --watch --json` prints `added`, `removed` and `changed` events in place of whole lists.

## Tests

- **Unit tests** in `packages/ui/tools/cli/test/`, run by `tools/check.sh` with every project's tests: the JSON encoding of every event, and the parsing of `simctl list devices -j`, `devicectl list devices` JSON, `adb devices -l`, `emulator -list-avds`, `launchctl list`, the termination log line, and compiler and clang errors, from fixtures captured from the real commands and trimmed.
- **`tools/cli-check.sh`**, on a Mac with Xcode and a simulator runtime, through `vex` with this checkout installed as its `ui` extension: lists devices, copies the minimal Runner fixture in `packages/ui/tools/cli/test/fixtures/app/` to a temporary folder, runs it on a simulator with `--json`, checks for `building`, `installing`, `launching`, `launched` and at least one `log` line, sends SIGINT, and checks for `exited` and that the app is no longer in `launchctl list`. It also checks that a compile error gives an `error` event with its file, line and column, runs a project's view tests on the headless device, and checks that shutting the simulator down ends a run with `reason` `device shut down`, booting it again after. It runs only on the simulator named `vex-temp` (an iPhone 16 on the newest iOS runtime), created when it doesn't exist and left booted, or the one `VEXUI_SIMULATOR` names; the app gets a bundle id of its own, `com.example.vexui.cli.<random>`, and is uninstalled at the end. No other device or app is touched. Like `tools/ios-check.sh` it stays out of `tools/check.sh`, which runs on any machine.

## Language features used

- `vex:process` (V-615): starting `xcrun`, `xcodebuild`, `adb`, the emulator and `"$VEX"` with argument lists, streaming their output line by line, waiting for exit, sending SIGTERM.
- `vex:json` for reading the tools' JSON and writing events; `vex:fs`, `vex:os` (`args`, `env`, `exit`, `stdout`), `vex:time` and `vex:datetime` for polling and timestamps; async tasks to read several streams at once.

## Language features missing

- **Signal handlers (new).** A Vex program can't catch SIGINT or SIGTERM, so it can't stop the app and print `exited` before it ends; the sh script above does that part. Needed: something like `os.onSignal(.interrupt) { ... }`, or a `Stream<process.Signal>` of the signals this program received, delivered on the event loop. Minimal repro:

  ```swift
  import "vex:time"

  async fn main() {
      // Nothing can run when Ctrl-C arrives: the program ends at once.
      await time.sleep(60_000)
      println("cleanup")
  }
  ```

- **Line-buffered output on pipes, or pseudo-terminals in `vex:process` (new).** A Vex program's stdout is block-buffered when it goes to a pipe (a write to stderr flushes it), so a child started with `stdout: .pipe` delivers its lines only when the buffer fills, it writes to stderr, or it ends; a run on the headless device would show nothing until the program exits. `vex:process` offers no pseudo-terminal, so on macOS the CLI starts the child under `script -q /dev/null`, which merges its stdout and stderr; elsewhere the output stays buffered. Needed: stdout flushed at each newline (as stderr is), at least while `os.isDebug`; or `stdout: .pty` in `process.start`. Minimal repro: build this and run `./child | cat`; both lines appear together after 3 seconds.

  ```swift
  import "vex:time"

  async fn main() {
      println("start")
      await time.sleep(3000)
      println("end")
  }
  ```
