import * as vscode from "vscode";
import { CliCommand } from "./cli";
import { Devices } from "./devices";
import { newApp } from "./newApp";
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

  const manifests = vscode.workspace.createFileSystemWatcher("**/package.toml", false, false, true);
  context.subscriptions.push(
    log,
    manifests,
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
