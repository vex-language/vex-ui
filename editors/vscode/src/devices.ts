import * as vscode from "vscode";
import { CliCommand, CliProcess, runCli } from "./cli";
import { asDevice, asPlatformNotice, defaultDevice, Device, deviceLabel, groupDevices, isReady, PickAction, Platform, PlatformNotice, platformName } from "./protocol";

const SELECTED_KEY = "vexui.deviceId";
const RESTART_MS = [1000, 5000, 30000];

type PickItem = vscode.QuickPickItem & { device?: Device; action?: PickAction | "emulator" | "notice" };

/** Keeps the device list from `devices --watch --json`, the chosen device and its status bar item. */
export class Devices implements vscode.Disposable {
  private readonly devices = new Map<string, Device>();
  private readonly notices = new Map<Platform, PlatformNotice>();
  private readonly item = vscode.window.createStatusBarItem("vexui.device", vscode.StatusBarAlignment.Right, 100);
  private readonly changed = new vscode.EventEmitter<void>();
  private watcher: CliProcess | undefined;
  private restartTimer: NodeJS.Timeout | undefined;
  private failures = 0;
  private problem: string | undefined;
  private disposed = false;

  /** Fires when the device list or the chosen device changes. */
  readonly onDidChange = this.changed.event;

  constructor(
    private readonly state: vscode.Memento,
    private readonly log: vscode.LogOutputChannel,
    private readonly cli: () => { cli?: CliCommand; cwd?: string; env?: NodeJS.ProcessEnv },
  ) {
    this.item.name = "Vex UI Device";
    this.item.command = "vexui.selectDevice";
    this.render();
  }

  /** Shows the status bar item and starts watching devices. */
  start(): void {
    this.item.show();
    this.watch();
  }

  /** Stops watching and starts again, after the CLI setting changes. */
  restart(): void {
    this.failures = 0;
    this.problem = undefined;
    this.stopWatching();
    this.devices.clear();
    this.notices.clear();
    this.watch();
  }

  /** Returns the device apps run on: the chosen one, or the first ready device when none was chosen. */
  get selected(): Device | undefined {
    const id = this.state.get<string>(SELECTED_KEY);
    return (id !== undefined ? this.devices.get(id) : undefined) ?? defaultDevice([...this.devices.values()]);
  }

  /** The id of the chosen device, even when it isn't connected now. */
  get selectedId(): string | undefined {
    return this.state.get<string>(SELECTED_KEY) ?? this.selected?.id;
  }

  /** Returns the known device with [id]. */
  get(id: string): Device | undefined {
    return this.devices.get(id);
  }

  /** Returns every known device. */
  all(): Device[] {
    return [...this.devices.values()];
  }

  /** Shows the device picker and returns the device chosen, started if it had to be. */
  async pick(): Promise<Device | undefined> {
    const cli = this.cli().cli;
    if (!cli) {
      await showMissingCli();
      return undefined;
    }
    const choice = await vscode.window.showQuickPick(this.pickItems(), {
      title: "Select a device for Vex UI",
      placeHolder: this.devices.size === 0 ? "No devices found" : "Choose where to run the app",
      matchOnDescription: true,
    });
    if (!choice) return undefined;
    switch (choice.action) {
      case "select":
        return this.choose(choice.device!);
      case "boot":
        return (await this.startDevice(choice.device!, ["devices", "boot", choice.device!.id], `Booting ${choice.device!.name}`))
          ? this.choose(choice.device!)
          : undefined;
      case "launch":
        return this.launch(choice.device!);
      case "emulator":
        return this.launchEmulator();
      case "unavailable":
        void vscode.window.showWarningMessage(`${choice.device!.name} is unavailable: ${choice.device!.reason ?? "no reason given"}.`);
        return undefined;
      case "notice":
        void vscode.window.showWarningMessage(choice.label.replace(/^\$\([^)]*\)\s*/, ""));
        return undefined;
    }
    return undefined;
  }

  /** Asks for an Android emulator, launches it and chooses it. */
  async launchEmulator(): Promise<Device | undefined> {
    if (!this.cli().cli) {
      await showMissingCli();
      return undefined;
    }
    const emulators = this.all().filter((d) => d.kind === "emulator" && d.state === "shutdown");
    if (emulators.length === 0) {
      const avd = await vscode.window.showInputBox({
        title: "Launch Emulator",
        prompt: "No stopped emulators were found. Enter the name of an Android virtual device to launch.",
      });
      if (!avd) return undefined;
      const ok = await this.startDevice(undefined, ["emulators", "launch", avd.trim()], `Launching ${avd.trim()}`);
      if (ok) this.state.update(SELECTED_KEY, avd.trim()).then(() => this.render());
      return undefined;
    }
    const choice = await vscode.window.showQuickPick(
      emulators.map((device) => ({ label: `$(vm) ${device.name}`, description: device.osVersion, device })),
      { title: "Launch Emulator" },
    );
    return choice ? this.launch(choice.device) : undefined;
  }

  dispose(): void {
    this.disposed = true;
    this.stopWatching();
    this.item.dispose();
    this.changed.dispose();
  }

  private async launch(device: Device): Promise<Device | undefined> {
    return (await this.startDevice(device, ["emulators", "launch", device.id], `Launching ${device.name}`)) ? this.choose(device) : undefined;
  }

  private async choose(device: Device): Promise<Device> {
    await this.state.update(SELECTED_KEY, device.id);
    this.render();
    this.changed.fire();
    return device;
  }

  /** Runs a command that starts a device, with progress, and reports whether it succeeded. */
  private async startDevice(device: Device | undefined, args: string[], title: string): Promise<boolean> {
    const { cli, cwd, env } = this.cli();
    if (!cli) return false;
    this.log.info(`${title}: ${[cli.command, ...cli.args, ...args, "--json"].join(" ")}`);
    const result = await vscode.window.withProgress(
      { location: vscode.ProgressLocation.Notification, title, cancellable: false },
      (progress) =>
        runCli(
          cli,
          [...args, "--json"],
          { cwd, env },
          (event) => {
            const message = progressMessage(event);
            if (message) {
              progress.report({ message });
              this.log.info(message);
            }
            const d = asDevice(event.device);
            if (d) this.set(d);
          },
          (text) => this.log.info(text),
        ),
    );
    const failure = result.error ?? (result.code === 0 ? undefined : failureMessage(result.events) ?? `exit code ${result.code}`);
    if (failure !== undefined) {
      this.log.error(`${title} failed: ${failure}`);
      void vscode.window.showErrorMessage(`Vex UI: ${title.toLowerCase()} failed: ${failure}`);
      return false;
    }
    if (device && !isReady(this.devices.get(device.id) ?? device)) this.set({ ...device, state: "booted" });
    return true;
  }

  private pickItems(): PickItem[] {
    const items: PickItem[] = [];
    const selectedId = this.selected?.id;
    for (const group of groupDevices(this.all(), [...this.notices.values()])) {
      items.push({ label: platformName(group.platform), kind: vscode.QuickPickItemKind.Separator });
      for (const reason of group.notices) items.push({ label: `$(info) ${reason}`, action: "notice" });
      for (const { device, action } of group.entries) {
        items.push({
          label: `${icon(device, action)} ${device.name}`,
          description: describe(device, action),
          detail: device.reason,
          picked: device.id === selectedId,
          device,
          action,
        });
      }
    }
    items.push({ label: "", kind: vscode.QuickPickItemKind.Separator });
    items.push({ label: "$(add) Launch Emulator…", action: "emulator" });
    return items;
  }

  private watch(): void {
    if (this.disposed || this.watcher) return;
    const { cli, cwd, env } = this.cli();
    if (!cli) {
      this.problem = "Vex UI tools not found";
      this.render();
      return;
    }
    this.log.info(`Watching devices: ${[cli.command, ...cli.args, "devices", "--watch", "--json"].join(" ")}`);
    let refused = false;
    const watcher = new CliProcess(cli, ["devices", "--watch", "--json"], { cwd, env }, {
      onEvent: (event) => {
        this.failures = 0;
        this.problem = undefined;
        this.apply(event);
      },
      onText: (text) => this.log.info(`devices: ${text}`),
      onProtocolError: (message) => {
        refused = true;
        this.problem = "Vex UI tools need an update";
        this.log.error(message);
        void vscode.window.showErrorMessage(`Vex UI: ${message}`);
      },
      onClose: (code, signal, error) => {
        if (this.watcher === watcher) this.watcher = undefined;
        if (this.disposed) return;
        if (error) this.log.error(`Couldn't watch devices: ${error.message}`);
        else this.log.warn(`The device watcher stopped (${signal ?? `exit code ${code}`}).`);
        if (refused) return this.render();
        this.problem ??= error ? "Vex UI tools not found" : undefined;
        this.render();
        const delay = RESTART_MS[Math.min(this.failures++, RESTART_MS.length - 1)];
        this.restartTimer = setTimeout(() => this.watch(), delay);
      },
    });
    this.watcher = watcher;
  }

  private stopWatching(): void {
    if (this.restartTimer) clearTimeout(this.restartTimer);
    this.restartTimer = undefined;
    const watcher = this.watcher;
    this.watcher = undefined;
    watcher?.stop(1000);
  }

  private apply(event: Record<string, unknown>): void {
    const notice = asPlatformNotice(event);
    if (notice) {
      this.notices.set(notice.platform, notice);
      this.changed.fire();
      return;
    }
    const device = asDevice(event.device) ?? asDevice(event);
    if (!device) return;
    if (event.event === "removed") {
      this.devices.delete(device.id);
    } else {
      this.notices.delete(device.platform);
      this.set(device, false);
    }
    this.render();
    this.changed.fire();
  }

  private set(device: Device, notify = true): void {
    this.devices.set(device.id, device);
    if (notify) {
      this.render();
      this.changed.fire();
    }
  }

  private render(): void {
    if (this.problem) {
      this.item.text = `$(warning) ${this.problem}`;
      this.item.tooltip = "Vex UI couldn't list devices. Click to choose a device, or see Vex UI: Show Logs.";
      return;
    }
    const device = this.selected;
    const id = this.state.get<string>(SELECTED_KEY);
    if (device) {
      this.item.text = `${icon(device, "select")} ${deviceLabel(device)}`;
      this.item.tooltip = `Vex UI runs the app on ${deviceLabel(device)}. Click to change the device.`;
    } else if (id !== undefined) {
      this.item.text = `$(device-mobile) ${id} (offline)`;
      this.item.tooltip = "The chosen device isn't connected. Click to choose another.";
    } else {
      this.item.text = "$(device-mobile) No Device";
      this.item.tooltip = "Click to choose a device for Vex UI.";
    }
  }
}

function icon(device: Device, action: PickAction): string {
  if (action === "unavailable") return "$(circle-slash)";
  switch (device.platform) {
    case "headless":
      return "$(terminal)";
    case "macos":
      return "$(device-desktop)";
    default:
      return device.kind === "emulator" ? "$(vm)" : "$(device-mobile)";
  }
}

function describe(device: Device, action: PickAction): string {
  const parts: string[] = [];
  if (device.osVersion) parts.push(`${platformName(device.platform)} ${device.osVersion}`);
  if (device.kind !== "physical" && device.platform !== "headless") parts.push(device.kind);
  switch (action) {
    case "boot":
      parts.push("shut down; choose to boot");
      break;
    case "launch":
      parts.push("not running; choose to launch");
      break;
    case "unavailable":
      parts.push("unavailable");
      break;
  }
  return parts.join(" · ");
}

/** Returns the text to show for a progress event of `devices boot` or `emulators launch`. */
export function progressMessage(event: Record<string, unknown>): string | undefined {
  if (event.event === "booting") return "Booting…";
  if (event.event === "booted") return "Booted";
  for (const key of ["message", "status", "state", "event"]) {
    if (typeof event[key] === "string" && event[key] !== "") return event[key] as string;
  }
  return undefined;
}

function failureMessage(events: Record<string, unknown>[]): string | undefined {
  for (let i = events.length - 1; i >= 0; i--) {
    const e = events[i];
    if ((e.event === "error" || e.status === "error" || e.status === "failed") && typeof e.message === "string") return e.message;
  }
  return undefined;
}

/** Shows that the Vex UI tools couldn't be found, with a button that opens the `vexui.cli` setting. */
export async function showMissingCli(): Promise<void> {
  const open = "Open Settings";
  const choice = await vscode.window.showErrorMessage(
    "Vex UI: couldn't find the Vex UI tools. Add the ui package to package.toml, or set vexui.cli.",
    open,
  );
  if (choice === open) await vscode.commands.executeCommand("workbench.action.openSettings", "vexui.cli");
}
