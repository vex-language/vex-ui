# Vex UI for Visual Studio Code

Editor support for apps built with [Vex UI](https://github.com/vex-language/vex-ui), the UI framework for the Vex language: pick a simulator, emulator or phone, create apps, run them with logs and errors in the editor, and reload them on save. It adds what app projects need on top of the [Vex extension](https://marketplace.visualstudio.com/items?itemName=vex-language.vex), which keeps highlighting, the language server, formatting, tests and plain program runs.

The extension is active only in app projects: a folder whose `package.toml` has an `[app]` table, or that has an `ios/` or `android/` folder.

## Features

- **Device picker.** The status bar shows the device the app runs on, such as `iPhone 17 (iOS 26.4)`. Click it to choose another: devices are grouped by platform, with ready ones first. Choosing a simulator that is shut down boots it, and choosing an Android emulator that is off launches it, with progress. Devices that can't be used now are listed with the reason. The choice is kept per workspace, and the list follows devices as they are connected, booted and shut down.
- **Commands**, from the Command Palette:
  - **Vex UI: Select Device** opens the device picker.
  - **Vex UI: Launch Emulator** starts an Android virtual device.
  - **Vex UI: New App…** asks for a folder, a name and an app id, creates the app, runs `git init` in it and opens it.
  - **Vex UI: Show Logs** shows what the extension ran and what the tools printed.
  - **Vex UI: Hot Reload** and **Vex UI: Hot Restart**, while an app runs.
  - **Vex UI: Open DevTools** and **Vex UI: Reveal in DevTools**, while a debug run's app runs.

- **Run and debug apps** with the `vex-ui` debug type. **Run > Start Debugging** (F5) builds the app, installs it on the chosen device and launches it. The Debug Console shows the app's output, with progress while it builds, installs and launches. Compile errors go to the Problems view and link to their line. **Stop** ends the app.
- **Hot reload and restart.** Saving a `.vx` file while the app runs reloads it (`vexui.hotReloadOnSave`). **Hot Reload** (lightning) sits in the debug toolbar; **Hot Reload** and **Hot Restart** sit in the status bar, the Run and Debug view's title and the editor title of `.vx` files while an app runs, and both are in the Command Palette. The toolbar's own **Restart** and ⇧⌘F5 (Ctrl+Shift+F5) do a hot restart. On a simulator both build only the Vex code and swap it into the running app in a second or two, so the app never closes; a change to `ios/`, `assets/` or `package.toml` builds the app in full and relaunches it. A reload keeps the app's state: the status bar says how many states it kept, as in "Hot reload in 0.9 s · kept 3", and the Debug Console lists any that started again and why. The status bar shows the progress and how long it took; a compile error leaves the running app as it was and goes to Problems.

- **DevTools.** In a debug run, the blue inspect button after **Stop** in the debug toolbar (also **Vex UI: Open DevTools** and the `$(inspect)` status bar item) opens a panel beside the editor on the running app:
  - **Inspector**: the live view tree, searchable, with each view's kind, rebuild count and frame; modifiers are hidden behind a toggle. Selecting a view shows its value, the native properties last sent, its modifiers, its frame and its states, and a link to the line that made it (or the view's declaration). **Reveal in DevTools** in a `.vx` file's context menu selects the view made at the cursor.
  - **Performance**: frame time, fps, renders per second, layout time and heap; a bar per app frame stacked by build, diff, layout and commit against the 16.7 ms budget; a table of frames, sortable by total.
  - **State**: the selected view's `State` fields by name, with values, types and versions, and its rebuild count with a reset.
  - **Logs**: the run's output, filterable, with `.vx` locations as links.

  The app serves DevTools only in debug builds, on `127.0.0.1`, to one client at a time, with a token the run makes for each launch; the panel reconnects by itself after a reload or restart. Simulators only for now.

All device work is done by the framework's own command line tools (`packages/ui/tools/vex-ui`); the extension only shows what they report.

## Launch configurations

Without a `launch.json`, F5 in an app project runs `lib/main.vx` in debug mode on the device in the status bar. **Run > Add Configuration…** adds Debug, Profile and Release configurations:

```json
{
  "type": "vex-ui",
  "request": "launch",
  "name": "Debug",
  "program": "lib/main.vx",
  "mode": "debug"
}
```

| Attribute | Meaning |
|---|---|
| `program` | The app's entry file or project folder. A file inside a project runs the whole project. |
| `mode` | `debug`, `profile` or `release`. |
| `deviceId` | The device to run on, as the device list names it. Defaults to the device chosen in the status bar. |
| `platform` | `ios`, `android` or `headless`: without `deviceId`, runs on the chosen device if it is of this platform, else on the first ready one. |
| `oslog` | Also shows the app's unified log entries on iOS. |

Breakpoints and stepping aren't supported yet: a session runs the app and shows its output.

## Requirements

- The [Vex extension](https://marketplace.visualstudio.com/items?itemName=vex-language.vex), installed with this one.
- An app project that depends on the `ui` package, such as `ui = { path = "../vex-ui/packages/ui" }` in `package.toml`.
- For iOS: macOS with Xcode and an iOS simulator runtime.
- For Android: the Android SDK with `adb` and the emulator. Android apps can be listed and emulators launched; running apps on them comes with the Android layer.

## Settings

| Setting | Default | Meaning |
|---|---|---|
| `vexui.cli` | empty | The Vex UI tools: a path to `vex-ui`, or a command line such as `vex ui`. When empty, `tools/vex-ui` inside the `ui` dependency in `package.toml` is used. |
| `vexui.hotReloadOnSave` | `true` | Reload the running app when a `.vx` file is saved. |
| `vexui.devtools.openOnLaunch` | `false` | Open DevTools when a debug run's app starts. |
| `vexui.createApp` | empty | The `create-app.sh` script for **New App…**. When empty, `tools/create-app.sh` in the workspace, or beside the `ui` dependency, is used. |

## License

Licensed under either of the [Apache License, Version 2.0](https://github.com/vex-language/vex-ui/blob/main/LICENSE-APACHE) or the [MIT License](https://github.com/vex-language/vex-ui/blob/main/LICENSE-MIT), at your option.
