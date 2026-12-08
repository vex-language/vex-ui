# Vex UI

The UI framework for the [Vex](https://github.com/vex-language/vex-lang) language. Apps are written in plain Vex and drawn with each platform's own widgets: UIKit on iOS and Android views on Android. When state changes, views build a new tree, the tree is compared with the previous one, and only the native views that changed are updated. One flex layout model, computed in Vex, places views the same way on both platforms.

Website and guides: [ui.vexlang.org](https://ui.vexlang.org).

Vex UI is in early development; see [BACKLOG.md](BACKLOG.md) for the plan.

## Layout

| Path | Contents |
|---|---|
| `packages/ui/` | `package:ui`, the framework, with its `package.toml` |
| `packages/ui/lib/ui.vx` | The root module, `package:ui`: it re-exports the modules under `lib/src/` |
| `packages/ui/lib/src/` | The framework's own modules, importable only inside the package: `core/` (views, elements, the diff, the app), `reactive/` (`State`, `Binding`), `layout/` and `render/` (patch records and the C declarations) |
| `packages/ui/lib/<folder>/` | Public modules, imported as `package:ui/<folder>`, such as `testing/` |
| `packages/ui/test/` | The tests, mirroring `lib/`: `test/src/core/` tests `lib/src/core` and sees its private names; `test/support/` holds the fixtures they share |
| `packages/ui/runtime/` | The C runtime: patch buffer, decoder, native ids and backend entry points |
| `packages/ui/platform/ios/`, `packages/ui/platform/android/` | The platform layers that apply patches to native views |
| `packages/ui/extension/`, `packages/ui/tools/cli/`, `packages/ui/templates/app/` | The `ui` extension of the Vex SDK: its manifest, the program behind the app commands and the app template |
| `examples/` | Example apps, each a project depending on `packages/ui` with a committed `ios/` project |
| `editors/vscode/` | The Vex UI extension for Visual Studio Code: device picker, app commands and running apps ([README](editors/vscode/README.md)) |
| `tools/` | Scripts for building and checking the framework |
| `docs/design/` | Design documents |
| `VEX_COMMIT` | The vex-lang commit the framework builds with |

The C runtime and platform layers live inside the package because a package's `[c]` sources ship with it.

## Making apps

Vex UI is installed into the Vex SDK as its `ui` extension, and apps are made and run with `vex` alone:

```sh
vex new --app my_app        # --id com.example.my_app by default
cd my_app
vex test                    # the view tests, on the headless backend
vex devices                 # simulators, emulators and phones
vex run                     # build, install and run on the running device, or --device <id or name>
vex logs                    # the app's log from a device
vex doctor                  # Xcode, simulators, the Android SDK, devices and this app
```

`vex build --target ios-sim` builds the app for simulators and `vex build --config-only` writes the files Xcode and Gradle need on this machine. Until releases ship the SDK with the extension inside, `tools/install-extension.sh [sdk]` installs this checkout into a local SDK (the argument, else `$VEX_SDK`, else `~/Documents/VEX`), linked back to it, so that SDK's `vex` has the app commands.

## Building

The framework builds with the Vex compiler from the commit in `VEX_COMMIT`. `tools/vex.sh` builds that compiler the first time (Go is needed) and runs it:

```sh
tools/vex.sh test packages/ui                 # every module
tools/vex.sh test packages/ui/lib/src/core    # one module
```

`tools/check.sh` runs every check a change must pass: formatting, the tests of every module in debug and release builds, and the C runtime's tests with sanitizers. Add `--sanitize` to run the Vex tests with sanitizers too.

## Editor

The [Vex UI extension](editors/vscode/README.md) for Visual Studio Code works next to the Vex language extension in app projects: it picks the simulator, emulator or phone to run on, creates new apps, and runs them with the `vex-ui` debug type, with their output in the Debug Console and compile errors in Problems. `tools/vscode-check.sh` checks and packages it.

## License

Vex UI is licensed under either of

- [Apache License, Version 2.0](LICENSE-APACHE)
- [MIT License](LICENSE-MIT)

at your option, with the [Runtime Library Exception](LICENSE-RUNTIME-EXCEPTION): apps built with Vex UI may be distributed without attribution, even though parts of Vex UI are built into them.

Unless you explicitly state otherwise, any contribution you intentionally submit for inclusion in Vex UI, as defined in the Apache-2.0 license, shall be dual licensed as above, without any additional terms or conditions.
