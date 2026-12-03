# Vex UI for Visual Studio Code

Editor support for apps built with [Vex UI](https://github.com/vex-language/vex-ui), the UI framework for the Vex language. It adds what app projects need on top of the [Vex extension](https://marketplace.visualstudio.com/items?itemName=vex-language.vex), which keeps highlighting, the language server, formatting, tests and plain program runs.

The extension is active only in app projects: a folder whose `package.toml` has an `[app]` table, or that has an `ios/` or `android/` folder.

## Features

- **Device picker.** The status bar shows the device the app runs on, such as `iPhone 17 (iOS 26.4)`. Click it to choose another: devices are grouped by platform, with ready ones first. Choosing a simulator that is shut down boots it, and choosing an Android emulator that is off launches it, with progress. Devices that can't be used now are listed with the reason. The choice is kept per workspace, and the list follows devices as they are connected, booted and shut down.
- **Commands**, from the Command Palette:
  - **Vex UI: Select Device** opens the device picker.
  - **Vex UI: Launch Emulator** starts an Android virtual device.
  - **Vex UI: New App…** asks for a folder, a name and an app id, creates the app, runs `git init` in it and opens it.
  - **Vex UI: Show Logs** shows what the extension ran and what the tools printed.

All device work is done by the framework's own command line tools (`packages/ui/tools/vex-ui`); the extension only shows what they report.

## Requirements

- The [Vex extension](https://marketplace.visualstudio.com/items?itemName=vex-language.vex), installed with this one.
- An app project that depends on the `ui` package, such as `ui = { path = "../vex-ui/packages/ui" }` in `package.toml`.
- For iOS: macOS with Xcode and an iOS simulator runtime.
- For Android: the Android SDK with `adb` and the emulator. Android apps can be listed and emulators launched; running apps on them comes with the Android layer.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| `vexui.cli` | empty | The Vex UI tools: a path to `vex-ui`, or a command line such as `vex ui`. When empty, `tools/vex-ui` inside the `ui` dependency in `package.toml` is used. |
| `vexui.createApp` | empty | The `create-app.sh` script for **New App…**. When empty, `tools/create-app.sh` in the workspace, or beside the `ui` dependency, is used. |

## License

Licensed under either of the [Apache License, Version 2.0](https://github.com/vex-language/vex-ui/blob/main/LICENSE-APACHE) or the [MIT License](https://github.com/vex-language/vex-ui/blob/main/LICENSE-MIT), at your option.
