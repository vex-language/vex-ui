# Changelog

## Unreleased

### Changed

- **Vex UI: New App…** leaves `git init` to `vex new`, which runs it itself.

## 0.3.0

### Changed

- Every device and run command goes through `vex` (`vex devices`, `vex run`, `vex test --device`), which hands it to the Vex UI extension installed in the SDK; `vexui.cli` is empty by default and `vex.path` names the `vex` to use.
- **Vex UI: New App…** creates the app with `vex new --app`.

### Removed

- `vexui.createApp`.

## 0.2.1

### Changed

- The DevTools button in the debug toolbar and the DevTools panel's tab use the theme's icon colour, as the toolbar's other buttons do, in every theme including high contrast.

## 0.2.0

### Added

- DevTools for debug runs: a blue inspect button after Stop in the debug toolbar, **Vex UI: Open DevTools** in the Command Palette and a status bar item open a panel beside the editor with the Inspector (live view tree, search, a view's value, native properties, modifiers, frame and states, links to source), Performance (live frame numbers, a stacked bar per frame against the frame budget, a frame table), State (named `State` fields and rebuild counts with a reset) and Logs (the run's output, filterable, with links to `.vx` lines).
- **Vex UI: Reveal in DevTools** selects the view made at the cursor's line.
- `vexui.devtools.openOnLaunch` opens the panel when a debug run's app starts.
- A DevTools request the app doesn't answer within 10 seconds is logged in **Vex UI: Show Logs** with its method and request id, as is an answer that comes after that.

## 0.1.3

### Changed

- Hot Reload is an orange lightning bolt, placed in the debug toolbar after Step Out and before Restart.
- Runs start with debugging again, so the toolbar shows Pause. Pausing says in the Debug Console that it isn't supported for Vex UI apps yet, and the app runs on.

## 0.1.2

### Changed

- The debug toolbar shows only Hot Reload (⚡) beside its own Restart, which already does a hot restart; Hot Restart (↻) stays in the status bar, the Run and Debug view and the command palette.
- Runs start without debugging (`noDebug`), which hides the pause button: a Vex UI app can't be paused or stepped yet. Set `"noDebug": false` in `launch.json` to show it.
- The Debug Console says why a run ended when the app didn't report it, such as `Exited (device shut down)` or `Exited (simulator closed)`.

## 0.1.1

### Fixed

- The Hot Reload (⚡) and Hot Restart (↻) buttons now appear in the debug toolbar; the menu was contributed under a misspelt id and ignored.

### Added

- Hot Reload and Hot Restart buttons in the status bar and in the Run and Debug view's title while an app runs.
- The extension also activates when a debug session starts and when a `.vx` file is opened.

## 0.1.0

First release.

### Added

- A device picker in the status bar: simulators, emulators and phones grouped by platform, ready ones first. Choosing a device that is off boots or launches it, and the choice is kept per workspace.
- Commands: Select Device, Launch Emulator, New App…, Show Logs, Hot Reload and Hot Restart.
- New App… creates an app from the template, runs `git init` in it and opens it.
- The `vex-ui` debug type: F5 builds the app, installs it on the chosen device and launches it, with the app's output and build progress in the Debug Console and compile errors in the Problems view. Debug, Profile and Release launch configurations, and F5 without a `launch.json`.
- Hot restart on save of a `.vx` file (`vexui.hotReloadOnSave`), with progress and timing in the status bar. A compile error leaves the running app as it was.
- Hot Reload (⚡) and Hot Restart (↻) buttons in the debug toolbar and in the editor title of `.vx` files, and ⇧⌘F5 (Ctrl+Shift+F5) for a hot restart.
- Settings: `vexui.cli`, `vexui.createApp` and `vexui.hotReloadOnSave`.
- An extension icon and gallery banner.
