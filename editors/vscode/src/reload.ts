import * as vscode from "vscode";
import { DEBUG_TYPE } from "./debug";
import { debounce, SAVE_WAIT_MS, statusText } from "./reloadStatus";
import { RELOAD_REQUEST, ReloadKind, ReloadStatus } from "./runSession";

/** How long a finished reload's message stays in the status bar, in milliseconds. */
const SHOWN_MS = 4000;

/** Reloads on save, runs the Hot Reload and Hot Restart commands, and shows how reloads go in the status bar. */
export class Reloads implements vscode.Disposable {
  private readonly item = vscode.window.createStatusBarItem("vexui.reload", vscode.StatusBarAlignment.Right, 99);
  private readonly reloadButton = vscode.window.createStatusBarItem("vexui.hotReload", vscode.StatusBarAlignment.Left, 50);
  private readonly restartButton = vscode.window.createStatusBarItem("vexui.hotRestart", vscode.StatusBarAlignment.Left, 49);
  private readonly disposables: vscode.Disposable[] = [];
  private hideTimer: NodeJS.Timeout | undefined;

  constructor() {
    this.item.name = "Vex UI Reload";
    this.reloadButton.name = "Vex UI Hot Reload";
    this.reloadButton.text = "$(zap) Hot Reload";
    this.reloadButton.tooltip = "Reload the running app with your changes";
    this.reloadButton.command = "vexui.hotReload";
    this.restartButton.name = "Vex UI Hot Restart";
    this.restartButton.text = "$(debug-restart)";
    this.restartButton.tooltip = "Hot Restart: start the running app again with your changes";
    this.restartButton.command = "vexui.hotRestart";
    const reloadSoon = debounce(() => this.request("reload"), SAVE_WAIT_MS);
    this.disposables.push(
      this.item,
      this.reloadButton,
      this.restartButton,
      vscode.debug.onDidStartDebugSession(() => this.updateButtons()),
      vscode.debug.onDidTerminateDebugSession(() => this.updateButtons()),
      vscode.debug.onDidChangeActiveDebugSession(() => this.updateButtons()),
      vscode.commands.registerCommand("vexui.hotReload", () => this.request("reload")),
      vscode.commands.registerCommand("vexui.hotRestart", () => this.request("restart")),
      vscode.workspace.onDidSaveTextDocument((doc) => {
        if (doc.uri.scheme !== "file" || !doc.uri.fsPath.endsWith(".vx")) return;
        if (!vscode.workspace.getConfiguration("vexui").get<boolean>("hotReloadOnSave", true)) return;
        if (this.sessions().length > 0) reloadSoon();
      }),
    );
    this.updateButtons();
  }

  /** Shows the Hot Reload and Hot Restart buttons while a Vex UI session runs. */
  private updateButtons(): void {
    const running = vscode.debug.activeDebugSession?.type === DEBUG_TYPE;
    for (const button of [this.reloadButton, this.restartButton]) {
      if (running) button.show();
      else button.hide();
    }
  }

  /** Shows [status] in the status bar; finished reloads hide again after a few seconds, failures stay. */
  show(status: ReloadStatus): void {
    if (this.hideTimer) clearTimeout(this.hideTimer);
    const { text, tooltip } = statusText(status);
    this.item.text = text;
    this.item.tooltip = tooltip;
    this.item.command = status.state === "failed" ? "workbench.actions.view.problems" : undefined;
    this.item.show();
    if (status.state === "reloaded") this.hideTimer = setTimeout(() => this.item.hide(), SHOWN_MS);
  }

  /** Hides the status bar item, when the last session ends. */
  clear(): void {
    if (this.sessions().length === 0) this.item.hide();
  }

  private sessions(): vscode.DebugSession[] {
    const active = vscode.debug.activeDebugSession;
    return active?.type === DEBUG_TYPE ? [active] : [];
  }

  private request(kind: ReloadKind): void {
    const sessions = this.sessions();
    if (sessions.length === 0) {
      void vscode.window.showInformationMessage("Vex UI: run the app first (Run and Debug) to reload it.");
      return;
    }
    for (const session of sessions) void session.customRequest(RELOAD_REQUEST, { kind });
  }

  dispose(): void {
    if (this.hideTimer) clearTimeout(this.hideTimer);
    for (const d of this.disposables) d.dispose();
  }
}
