import * as vscode from "vscode";
import { CliCommand } from "./cli";
import { DEBUG_TYPE, RunAdapterFactory, RunConfigurationProvider } from "./debug";
import { Devices } from "./devices";
import { DevTools } from "./devtools";
import { newApp } from "./newApp";
import { Reloads } from "./reload";
import { expandHome, isAppProject, resolveCli } from "./project";

/** Returns the first workspace folder that is an app project. */
export function appRoot(): string | undefined {
  return vscode.workspace.workspaceFolders?.find((f) => f.uri.scheme === "file" && isAppProject(f.uri.fsPath))?.uri.fsPath;
}

/** How to run the Vex UI tools for a project: the command, the folder and the environment. */
export interface CliContext {
  cli?: CliCommand;
  cwd?: string;
  env: NodeJS.ProcessEnv;
}

/** Returns how to run the Vex UI tools for the project in [root], passing the `vex.path` setting on as `VEX`. */
export function cliFor(root: string | undefined): CliContext {
  const setting = vscode.workspace.getConfiguration("vexui").get<string>("cli", "");
  const vex = vscode.workspace.getConfiguration("vex").get<string>("path", "").trim();
  const env = vex === "" ? process.env : { ...process.env, VEX: expandHome(vex) };
  return { cli: resolveCli(root, setting), cwd: root, env };
}

let devices: Devices | undefined;

export function activate(context: vscode.ExtensionContext): void {
  const log = vscode.window.createOutputChannel("Vex UI", { log: true });
  let root = appRoot();
  const getDevices = (): Devices => {
    if (!devices) {
      devices = new Devices(context.workspaceState, log, () => cliFor(root));
      context.subscriptions.push(devices);
    }
    return devices;
  };
  const refresh = (): void => {
    root = appRoot();
    void vscode.commands.executeCommand("setContext", "vexui.isAppProject", root !== undefined);
    if (root !== undefined && !devices) getDevices().start();
  };
  refresh();

  const problems = vscode.languages.createDiagnosticCollection("vex-ui");
  const reloads = new Reloads();
  const manifests = vscode.workspace.createFileSystemWatcher("**/package.toml", false, false, true);
  context.subscriptions.push(
    log,
    problems,
    manifests,
    vscode.debug.registerDebugConfigurationProvider(DEBUG_TYPE, new RunConfigurationProvider(getDevices, () => root)),
    vscode.debug.registerDebugConfigurationProvider(
      DEBUG_TYPE,
      { provideDebugConfigurations: () => new RunConfigurationProvider(getDevices, () => root).provideDebugConfigurations() },
      vscode.DebugConfigurationProviderTriggerKind.Dynamic,
    ),
    reloads,
    new DevTools(context, log),
    vscode.debug.registerDebugAdapterDescriptorFactory(
      DEBUG_TYPE,
      new RunAdapterFactory(getDevices, cliFor, () => root, problems, log, (status) => reloads.show(status)),
    ),
    vscode.debug.onDidTerminateDebugSession(() => reloads.clear()),
    manifests.onDidCreate(refresh),
    manifests.onDidChange(refresh),
    vscode.workspace.onDidChangeWorkspaceFolders(refresh),
    vscode.workspace.onDidChangeConfiguration((e) => {
      if (e.affectsConfiguration("vexui.cli") || e.affectsConfiguration("vex.path")) devices?.restart();
    }),
    vscode.commands.registerCommand("vexui.selectDevice", () => getDevices().pick()),
    vscode.commands.registerCommand("vexui.launchEmulator", () => getDevices().launchEmulator()),
    vscode.commands.registerCommand("vexui.newApp", () => newApp(root ?? vscode.workspace.workspaceFolders?.[0]?.uri.fsPath, log)),
    vscode.commands.registerCommand("vexui.showLogs", () => log.show(true)),
  );
}

export function deactivate(): void {
  devices = undefined;
}
