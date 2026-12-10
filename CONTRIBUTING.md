# Contributing to Vex UI

## Before writing code

Every public API is designed before it is built. A design is a document in `docs/design/`, opened as its own pull request and approved before any code that implements it. Each design doc ends with two sections:

- **Language features used**: the Vex features the design relies on.
- **Language features missing**: anything Vex can't express yet. Each one becomes a task in the [vex-lang backlog](https://github.com/vex-language/vex-lang/blob/main/BACKLOG.md); the framework never works around a missing feature.

Small experiments that prove a design compiles and runs go on a `spike/<name>` branch, which is never merged.

## Branches

- `main` always works. Nothing is committed to it directly.
- One branch per task in [BACKLOG.md](BACKLOG.md): `feature/<name>`, `fix/<name>`, `docs/<name>` or `chore/<name>`.
- Work in a worktree per branch, so `main` stays checked out:

  ```sh
  git worktree add ../VEX-UI-worktrees/<name> -b feature/<name> main
  ```

- A branch that builds on another unmerged branch starts from it, and its pull request targets that branch.
- A pull request is opened when it is ready for review: no drafts, no labels. It lists the backlog task IDs, the checks that ran and the `VEX_COMMIT` they ran on. Tasks are ticked (`[x]`) in the branch that completes them.
- A pull request stays under about 800 changed lines of code; tests and generated files don't count. A larger task is split into stacked pull requests.
- A task is usually two to five commits, one per logical step (the type, its tests, its docs). Commits aren't squashed; changes asked for in review are new commits.
- Changes to public API, design decisions, licensing, dependencies or behaviour need an approved review before merging. Compiler bumps, backlog ticks, check-script changes and typo fixes in approved docs are merged once the checks pass.
- Pull requests are merged with merge commits, never squashed or rebased. After the merge, remove the worktree and delete the branch.

## Commit messages

- Imperative mood, capitalized, no trailing period, at most 50 characters: `Add the View interface`.
- A body only when the reason isn't obvious: a blank line after the subject, wrapped at 72 characters, saying why rather than what.
- One logical change per commit. No prefixes, emoji, trailers or footers.

## Checks

Run them before every pull request:

```sh
tools/check.sh --sanitize
```

It checks the formatting of every `.vx` file, runs the tests of every module with `vex test ./...` three times (a debug build, a debug build with the address and undefined behaviour sanitizers, and a release build with `--release`, where `os.isDebug` is false and the tests of the release-only paths run), and builds and runs the C runtime's tests under the address and undefined behaviour sanitizers. On a Mac with the iOS simulator SDK it also compiles the iOS sources and hosts of `packages/ui/package.toml` for the simulator, in debug and release, so a broken include fails it and not only app builds. The compiler comes from the vex-lang commit in `VEX_COMMIT`; `tools/vex.sh` builds it the first time.

A change to `packages/ui/platform/ios/`, `packages/ui/runtime/` or `ops.inc` also runs `tools/ios-check.sh` on a Mac with Xcode: it builds the iOS layer and its tests into a simulator app with the layer's warning flags, and three Vex programs (the counter example and the ticker and environment test apps) as simulator archives into apps run by the host, runs them on a simulator (`VEXUI_SIMULATOR`, else the shared simulator `vex-temp`, an iPhone 16 it creates if missing and leaves in place; it never uses a simulator someone has booted) and fails when a check fails. Only the foreground app of a simulator runs, so `ios-check.sh`, `cli-check.sh` and `ios-measure.sh` wait while another of them, from any worktree, holds the simulator; an app another program opens there still suspends a test app, which then fails after 2 minutes with a message saying so. Names of apps, such as `tools/ios-check.sh EnvironmentTests`, build and run only those. It isn't part of `tools/check.sh`, which runs on any machine.

A change to `packages/ui/templates/app/`, `packages/ui/extension/` or the iOS layer also runs `tools/template-check.sh` on a Mac with Xcode: it installs the checkout as the `ui` extension of the pinned toolchain, creates an app with `vex new --app`, checks its formatting, runs its tests and integration tests, builds its Xcode project for the iOS simulator and checks that git sees none of the build's outputs or generated files. It runs nothing on a simulator.

A change to `packages/ui/tools/` or `packages/ui/extension/` also runs `tools/cli-check.sh` on a Mac with Xcode: through `vex` with the checkout installed as its `ui` extension, it lists devices, runs a small app on the simulator `vex-temp` (created once, then reused) with `vex run --json`, stops it with SIGINT and checks the events, a compile error and a headless run. It stays out of `tools/check.sh` for the same reason.

Before every merge, run `tools/smoke.sh` on a Mac with Xcode and idb. It is the smoke app: every end-to-end test in `tools/e2e/` (text, buttons, layout, images, toggles and pickers, navigation, paged scroll views, the status bar, colour schemes) run on the simulator by `tools/e2e.sh`, then `tools/hot-reload-e2e.sh`, which makes a fresh app with `vex new --app`, starts `vex run`, taps the counter to 3, edits a `Text`, sends `r` and checks the new text shows within 2 seconds with the count kept, then checks `R` resets it. It prints a pass or fail line for each part and a summary, and exits 1 on any failure; attach the summary to the pull request. A new view adds a folder to `tools/e2e/`, which the smoke app then runs. `--android` adds the same steps on the phone (`E2E_ANDROID`), which runs only in the phone's slots; `--no-reload` skips the reload check.

CI is off during the beta. The [CI workflow](.github/workflows/ci.yml) is started by hand for one full run after the last pull request of a batch, so the local checks are what keep `main` working.

A change to the core that may affect speed or allocations also runs `tools/bench.sh --json > results.jsonl` and `tools/bench-compare.sh results.jsonl`, which compares it with the stored baseline; [testing](docs/design/testing.md#baseline) says how to update it.

### The editor extension

A change to `editors/vscode/` also runs `tools/vscode-check.sh`, which needs Node.js and npm. It installs the locked dependencies with `npm ci`, lints and type checks the TypeScript, runs the unit tests (which use a fake command line tool in `test/fixtures/` in place of `packages/ui/tools/vex-ui`) and packages the extension into `editors/vscode/vex-ui-<version>.vsix`. It isn't part of `tools/check.sh`, which needs no Node. The package is never published from a branch.

To try the extension, run `npm install` and `npm run compile` in `editors/vscode/`, then open an app project in an Extension Development Host, a window that loads the extension from the source folder:

```sh
code --extensionDevelopmentPath="$PWD/editors/vscode" path/to/my_app
```

Or install the package into a separate profile:

```sh
code --extensions-dir /tmp/vexui-ext --user-data-dir /tmp/vexui-user \
    --install-extension editors/vscode/vex-ui-0.1.0.vsix
```

The Vex language extension must be installed in the same profile, since this one depends on it.

## Code style

- Vex code is formatted with `vex fmt`.
- Doc comments are full sentences above declarations: `///` in Vex, `//` in C, Objective-C and Kotlin.
- Functions start with a third-person verb (`/// Returns the laid-out size of [view].`); types and fields with a noun phrase (`/// A node in the view tree.`).
- Identifiers are referenced in square brackets: `[View]`, `[State.value]`.
- The first sentence is a short summary; more lines only when they say something the code doesn't. No placeholder or TODO comments.
- APIs are explained on their own terms, without naming other frameworks.

## Changing the compiler version

`VEX_COMMIT` moves when the framework needs a newer vex-lang commit, in its own pull request, with `tools/check.sh --sanitize` passing on the new compiler.
