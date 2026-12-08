import { execFile } from "node:child_process";
import * as fs from "node:fs";
import * as path from "node:path";
import * as vscode from "vscode";
import type { CliCommand } from "./cli";
import { appIdError, appNameError } from "./project";

/** Asks for a folder, name and id, creates the app with `vex new --app`, runs `git init` in it and opens it. */
export async function newApp(cli: CliCommand, log: vscode.LogOutputChannel): Promise<void> {

  const parent = await vscode.window.showOpenDialog({
    title: "Choose the folder to create the app in",
    openLabel: "Create Here",
    canSelectFiles: false,
    canSelectFolders: true,
    canSelectMany: false,
  });
  if (!parent || parent.length === 0) return;

  const name = await vscode.window.showInputBox({
    title: "New Vex UI App (2/3)",
    prompt: "The app's package name",
    placeHolder: "my_app",
    validateInput: (value) => appNameError(value) ?? (fs.existsSync(path.join(parent[0].fsPath, value)) ? "That folder already exists." : undefined),
  });
  if (!name) return;

  const id = await vscode.window.showInputBox({
    title: "New Vex UI App (3/3)",
    prompt: "The app's id, used as the iOS bundle id and the Android application id",
    value: `com.example.${name}`,
    validateInput: appIdError,
  });
  if (!id) return;

  const dir = path.join(parent[0].fsPath, name);
  const args = [...cli.args, "new", "--app", name, "--id", id];
  log.info(`Creating ${dir}: ${cli.command} ${args.join(" ")}`);
  const created = await vscode.window.withProgress(
    { location: vscode.ProgressLocation.Notification, title: `Creating ${name}` },
    async () => {
      const result = await exec(cli.command, args, parent[0].fsPath);
      if (result.output) log.info(result.output);
      if (result.error) return result.error;
      const git = await exec("git", ["init"], dir);
      if (git.error) log.warn(`git init failed: ${git.error}`);
      return undefined;
    },
  );
  if (created !== undefined) {
    log.error(`vex new --app failed: ${created}`);
    void vscode.window.showErrorMessage(`Vex UI: couldn't create the app: ${created}`);
    return;
  }
  await vscode.commands.executeCommand("vscode.openFolder", vscode.Uri.file(dir), { forceNewWindow: vscode.workspace.workspaceFolders !== undefined });
}

function exec(command: string, args: string[], cwd: string): Promise<{ output: string; error?: string }> {
  return new Promise((resolve) => {
    execFile(command, args, { cwd, timeout: 120000 }, (err, stdout, stderr) => {
      const output = `${stdout}${stderr}`.trim();
      resolve({ output, error: err ? (stderr.trim() || err.message) : undefined });
    });
  });
}
