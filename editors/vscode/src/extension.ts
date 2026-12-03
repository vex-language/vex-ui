import * as vscode from "vscode";
import { CliCommand } from "./cli";
import { Devices } from "./devices";
import { newApp } from "./newApp";
import { isAppProject, resolveCli } from "./project";

/** Returns the first workspace folder that is an app project. */
export function appRoot(): string | undefined {
  return vscode.workspace.workspaceFolders?.find((f) => f.uri.scheme === "file" && isAppProject(f.uri.fsPath))?.uri.fsPath;
}

/** Returns the command that runs the Vex UI tools, and the folder to run it in. */
export function cliFor(root: string | undefined): { cli?: CliCommand; cwd?: string } {
  const setting = vscode.workspace.getConfiguration("vexui").get<string>("cli", "");
  return { cli: resolveCli(root, setting), cwd: root };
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
      if (e.affectsConfiguration("vexui.cli")) devices?.restart();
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
