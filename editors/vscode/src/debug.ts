import * as vscode from "vscode";
import { Devices, showMissingCli } from "./devices";
import type { CliContext } from "./extension";
import { Device, deviceLabel, isReady, Platform } from "./protocol";
import { runTarget } from "./project";
import { CompileError, DapMessage, ReloadStatus, RunSession } from "./runSession";

/** The debug type that runs Vex UI apps. */
export const DEBUG_TYPE = "vex-ui";

const modes = ["debug", "profile", "release"] as const;

/** Returns the launch configuration that runs the app in [mode]. */
export function launchConfiguration(mode: (typeof modes)[number]): vscode.DebugConfiguration {
  const name = mode[0].toUpperCase() + mode.slice(1);
  return { type: DEBUG_TYPE, request: "launch", name, program: "lib/main.vx", mode };
}

/** Fills in launch configurations: the program, the mode and the device chosen in the status bar. */
export class RunConfigurationProvider implements vscode.DebugConfigurationProvider {
  constructor(
    private readonly devices: () => Devices,
    private readonly appRoot: () => string | undefined,
  ) {}

  provideDebugConfigurations(): vscode.DebugConfiguration[] {
    return modes.map(launchConfiguration);
  }

  resolveDebugConfiguration(_folder: vscode.WorkspaceFolder | undefined, config: vscode.DebugConfiguration): vscode.DebugConfiguration | undefined {
    if (!config.type && !config.request && !config.name) {
      if (!this.appRoot()) return config;
      config = launchConfiguration("debug");
    }
    config.type ??= DEBUG_TYPE;
    config.request ??= "launch";
    config.name ??= "Debug";
    config.program ??= "lib/main.vx";
    config.mode ??= "debug";
    // The app can't be paused or stepped, so the session runs as a run
    // without debugging, which hides the pause button.
    config.noDebug ??= true;
    return config;
  }

  async resolveDebugConfigurationWithSubstitutedVariables(
    _folder: vscode.WorkspaceFolder | undefined,
    config: vscode.DebugConfiguration,
  ): Promise<vscode.DebugConfiguration | undefined> {
    if (!modes.includes(config.mode)) {
      void vscode.window.showErrorMessage(`Vex UI: mode must be debug, profile or release, not ${String(config.mode)}.`);
      return undefined;
    }
    if (typeof config.deviceId !== "string" || config.deviceId === "") {
      const device = this.deviceFor(config.platform as Platform | undefined) ?? (await this.devices().pick());
      if (!device) {
        void vscode.window.showWarningMessage("Vex UI: choose a device to run the app on.");
        return undefined;
      }
      config.deviceId = device.id;
    }
    const known = this.devices().get(config.deviceId);
    if (known?.state === "unavailable") {
      void vscode.window.showErrorMessage(`Vex UI: ${known.name} is unavailable: ${known.reason ?? "no reason given"}.`);
      return undefined;
    }
    return config;
  }

  private deviceFor(platform: Platform | undefined): Device | undefined {
    const devices = this.devices();
    const selected = devices.selected;
    if (!platform) return selected;
    if (selected?.platform === platform) return selected;
    const candidates = devices.all().filter((d) => d.platform === platform && d.state !== "unavailable");
    return candidates.find(isReady) ?? candidates[0];
  }
}

/** Creates the inline debug adapter that runs the app with the tools' `run` command. */
export class RunAdapterFactory implements vscode.DebugAdapterDescriptorFactory {
  constructor(
    private readonly devices: () => Devices,
    private readonly cliFor: (root: string | undefined) => CliContext,
    private readonly appRoot: () => string | undefined,
    private readonly problems: vscode.DiagnosticCollection,
    private readonly log: vscode.LogOutputChannel,
    private readonly status: (status: ReloadStatus) => void = () => {},
  ) {}

  async createDebugAdapterDescriptor(session: vscode.DebugSession): Promise<vscode.DebugAdapterDescriptor | undefined> {
    const config = session.configuration;
    const folder = session.workspaceFolder?.uri.fsPath ?? this.appRoot();
    if (!folder) {
      void vscode.window.showErrorMessage("Vex UI: open an app folder to run it.");
      return undefined;
    }
    const { cwd, program } = runTarget(folder, typeof config.program === "string" ? config.program : undefined);
    const { cli, env } = this.cliFor(cwd);
    if (!cli) {
      void showMissingCli();
      return undefined;
    }
    const device = this.devices().get(config.deviceId);
    const adapter = new RunAdapter(
      {
        cli,
        cwd,
        env,
        deviceId: config.deviceId,
        deviceName: device ? deviceLabel(device) : undefined,
        mode: config.mode,
        program,
        oslog: config.oslog === true,
      },
      this.problems,
      this.log,
      this.status,
    );
    return new vscode.DebugAdapterInlineImplementation(adapter);
  }
}

/** The inline debug adapter: a [RunSession] wired to the editor. */
class RunAdapter implements vscode.DebugAdapter {
  private readonly sent = new vscode.EventEmitter<vscode.DebugProtocolMessage>();
  private readonly session: RunSession;

  readonly onDidSendMessage = this.sent.event;

  constructor(
    options: ConstructorParameters<typeof RunSession>[0],
    problems: vscode.DiagnosticCollection,
    log: vscode.LogOutputChannel,
    status: (status: ReloadStatus) => void,
  ) {
    this.session = new RunSession(options, {
      send: (message) => this.sent.fire(message),
      diagnostics: (errors) => showProblems(problems, errors),
      log: (line) => log.info(line),
      status,
    });
  }

  handleMessage(message: vscode.DebugProtocolMessage): void {
    this.session.handle(message as DapMessage);
  }

  dispose(): void {
    this.session.stop();
    this.sent.dispose();
  }
}

/** Replaces the Problems from the last run with [errors]. */
function showProblems(problems: vscode.DiagnosticCollection, errors: CompileError[]): void {
  problems.clear();
  const byFile = new Map<string, vscode.Diagnostic[]>();
  for (const error of errors) {
    const position = new vscode.Position(error.line, error.column);
    const diagnostic = new vscode.Diagnostic(new vscode.Range(position, position), error.message, vscode.DiagnosticSeverity.Error);
    diagnostic.source = "vex-ui";
    byFile.set(error.file, [...(byFile.get(error.file) ?? []), diagnostic]);
  }
  for (const [file, diagnostics] of byFile) problems.set(vscode.Uri.file(file), diagnostics);
}
