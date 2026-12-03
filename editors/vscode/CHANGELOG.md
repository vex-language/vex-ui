# Changelog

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
