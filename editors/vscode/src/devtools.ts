import * as crypto from "node:crypto";
import * as vscode from "vscode";
import { DEBUG_TYPE } from "./debug";
import { DevToolsEndpoint } from "./devtoolsClient";
import { devtoolsAvailability, DevToolsLink, LinkState, sameEndpoint } from "./devtoolsLink";
import { runTarget } from "./project";
import { DEVTOOLS_EVENT } from "./runSession";
import { nodeAtLine, resolveOrigin } from "./sourceLink";

/** The methods the panel may ask the app for; anything else is refused in the extension host. */
const PANEL_METHODS = new Set(["tree.get", "node.get", "subscribe", "unsubscribe", "rebuilds.reset", "state.get"]);

/** The most frames and log lines kept for a panel that is shown again. */
const KEPT_FRAMES = 600;
const KEPT_LOGS = 2000;

/** What the panel keeps in the extension host, so it can be dropped while hidden and rebuilt. */
interface PanelState {
  tab: string;
  selected?: number;
  selectedPath?: string;
  showModifiers: boolean;
}

/** A line of the run's output, for the Logs panel. */
interface LogLine {
  stream: string;
  text: string;
  at: number;
}

/**
 * DevTools in the editor: the Open DevTools command and toolbar button, the status bar item, and the panel,
 * connected through the extension host to the app the active Vex UI session runs.
 */
export class DevTools implements vscode.Disposable {
  private readonly endpoints = new Map<string, DevToolsEndpoint>();
  private readonly opened = new Set<string>();
  private readonly item = vscode.window.createStatusBarItem("vexui.devtools", vscode.StatusBarAlignment.Left, 48);
  private readonly link: DevToolsLink;
  private readonly disposables: vscode.Disposable[] = [];
  private panel: vscode.WebviewPanel | undefined;
  private frames: unknown[] = [];
  private logs: LogLine[] = [];
  private state: PanelState = { tab: "inspector", showModifiers: false };

  constructor(
    private readonly context: vscode.ExtensionContext,
    private readonly log: vscode.LogOutputChannel,
  ) {
    this.link = new DevToolsLink(`vscode ${String(context.extension.packageJSON.version)}`, {
      onState: (state, detail) => this.onLinkState(state, detail),
      onEvent: (event) => this.onAppEvent(event),
      onTimeout: (method, id, ms) =>
        this.log.warn(`DevTools: ${method} (request ${id}) got no answer within ${ms} ms from ${this.link.uri ?? "the app"}; the connection stays open`),
      onLateAnswer: (method, id, ms) => this.log.warn(`DevTools: ${method} (request ${id}) was answered after ${ms} ms, past its timeout`),
    });
    this.item.name = "Vex UI DevTools";
    this.item.command = "vexui.openDevTools";
    this.disposables.push(
      this.item,
      vscode.commands.registerCommand("vexui.openDevTools", () => this.open()),
      vscode.commands.registerCommand("vexui.revealInDevTools", () => this.reveal()),
      vscode.debug.registerDebugAdapterTrackerFactory(DEBUG_TYPE, {
        createDebugAdapterTracker: (session) => ({
          onDidSendMessage: (message: { type?: string; event?: string; body?: Record<string, unknown> }) => {
            if (message.type !== "event") return;
            if (message.event === DEVTOOLS_EVENT) this.onEndpoint(session, message.body);
            else if (message.event === "output" && session === vscode.debug.activeDebugSession) this.onOutput(message.body);
          },
        }),
      }),
      vscode.debug.onDidChangeActiveDebugSession(() => this.follow()),
      vscode.debug.onDidStartDebugSession(() => this.follow()),
      vscode.debug.onDidTerminateDebugSession((session) => {
        this.endpoints.delete(session.id);
        this.opened.delete(session.id);
        this.follow();
      }),
    );
    this.follow();
  }

  /** The active Vex UI session, if any. */
  private get session(): vscode.DebugSession | undefined {
    const s = vscode.debug.activeDebugSession;
    return s?.type === DEBUG_TYPE ? s : undefined;
  }

  private onEndpoint(session: vscode.DebugSession, body: Record<string, unknown> | undefined): void {
    if (typeof body?.uri !== "string" || typeof body.token !== "string") return;
    const endpoint: DevToolsEndpoint = { uri: body.uri, token: body.token, protocol: typeof body.protocol === "number" ? body.protocol : 1 };
    const old = this.endpoints.get(session.id);
    this.endpoints.set(session.id, endpoint);
    this.log.info(`DevTools: ${session.name} listens on ${endpoint.uri}`);
    if (!sameEndpoint(old, endpoint)) this.frames = [];
    this.follow();
    const auto = vscode.workspace.getConfiguration("vexui").get<boolean>("devtools.openOnLaunch", false);
    if (auto && !this.opened.has(session.id) && session === vscode.debug.activeDebugSession) {
      this.opened.add(session.id);
      this.open();
    }
  }

  private onOutput(body: Record<string, unknown> | undefined): void {
    if (typeof body?.output !== "string") return;
    const stream = body.category === "stderr" ? "stderr" : body.category === "stdout" ? "stdout" : "console";
    for (const text of body.output.replace(/\n$/, "").split("\n")) {
      const line = { stream, text, at: Date.now() };
      this.logs.push(line);
      void this.panel?.webview.postMessage({ type: "log", line });
    }
    if (this.logs.length > KEPT_LOGS) this.logs = this.logs.slice(-KEPT_LOGS);
  }

  /** Points the connection, the context key and the status item at the active session. */
  private follow(): void {
    const session = this.session;
    const endpoint = session ? this.endpoints.get(session.id) : undefined;
    void vscode.commands.executeCommand("setContext", "vexui.devtoolsAvailable", endpoint !== undefined);
    this.link.setEndpoint(endpoint);
    this.updateItem();
    this.postStatus();
  }

  private updateItem(): void {
    const session = this.session;
    if (!session) {
      this.item.hide();
      return;
    }
    const endpoint = this.endpoints.get(session.id);
    const { reason } = devtoolsAvailability(session.configuration.mode, endpoint);
    const connected = this.link.state === "connected" && this.panel !== undefined;
    this.item.text = connected ? "$(inspect) DevTools ●" : "$(inspect)";
    this.item.tooltip = endpoint ? `Open DevTools (${session.name})` : reason;
    this.item.color = endpoint ? undefined : new vscode.ThemeColor("disabledForeground");
    this.item.show();
  }

  /** Opens the panel on the active session, or brings it to the front. */
  open(): void {
    const session = this.session;
    if (!session) {
      void vscode.window.showInformationMessage("Vex UI: run the app first (Run and Debug) to open DevTools.");
      return;
    }
    if (!this.endpoints.has(session.id)) {
      const { reason } = devtoolsAvailability(session.configuration.mode, undefined);
      void vscode.window.showInformationMessage(`Vex UI: ${reason}.`);
    }
    if (this.panel) {
      this.panel.reveal();
    } else {
      this.panel = this.createPanel();
    }
    this.link.open();
    this.updateItem();
  }

  private createPanel(): vscode.WebviewPanel {
    const media = vscode.Uri.joinPath(this.context.extensionUri, "media");
    const panel = vscode.window.createWebviewPanel("vexui.devtools", "Vex UI DevTools", vscode.ViewColumn.Beside, {
      enableScripts: true,
      retainContextWhenHidden: false,
      localResourceRoots: [media],
    });
    panel.iconPath = {
      light: vscode.Uri.joinPath(this.context.extensionUri, "images", "devtools-light.svg"),
      dark: vscode.Uri.joinPath(this.context.extensionUri, "images", "devtools-dark.svg"),
    };
    panel.webview.html = panelHtml(panel.webview, media);
    panel.webview.onDidReceiveMessage((m) => void this.onPanelMessage(m as Record<string, unknown>), undefined, this.disposables);
    panel.onDidDispose(() => {
      this.panel = undefined;
      this.link.close();
      this.updateItem();
    });
    return panel;
  }

  private async onPanelMessage(m: Record<string, unknown>): Promise<void> {
    switch (m.type) {
      case "ready":
        this.postStatus();
        void this.panel?.webview.postMessage({ type: "restore", state: this.state, frames: this.frames, logs: this.logs });
        return;
      case "ui":
        this.state = { ...this.state, ...(m.state as Partial<PanelState>) };
        return;
      case "open":
        if (typeof m.origin === "string") await this.openOrigin(m.origin);
        return;
      case "clearFrames":
        this.frames = [];
        return;
      case "clearLogs":
        this.logs = [];
        return;
      case "request": {
        const id = m.id;
        const method = typeof m.method === "string" ? m.method : "";
        if (!PANEL_METHODS.has(method)) {
          void this.panel?.webview.postMessage({ type: "response", id, error: { code: "refused", message: `the panel can't ask for ${method}` } });
          return;
        }
        try {
          const result = await this.link.request(method, (m.params as Record<string, unknown>) ?? {});
          void this.panel?.webview.postMessage({ type: "response", id, result });
        } catch (e) {
          const err = e as { code?: string; message?: string };
          void this.panel?.webview.postMessage({ type: "response", id, error: { code: err.code ?? "error", message: err.message ?? String(e) } });
        }
        return;
      }
    }
  }

  private onLinkState(state: LinkState, detail?: string): void {
    if (detail) this.log.info(`DevTools: ${state}: ${detail}`);
    this.updateItem();
    this.postStatus(detail);
  }

  private onAppEvent(event: Record<string, unknown>): void {
    if (event.event === "frames" && Array.isArray(event.frames)) {
      this.frames.push(...event.frames);
      if (this.frames.length > KEPT_FRAMES) this.frames = this.frames.slice(-KEPT_FRAMES);
    }
    void this.panel?.webview.postMessage({ type: "event", event });
  }

  private postStatus(detail?: string): void {
    if (!this.panel) return;
    const session = this.session;
    const hello = this.link.hello;
    const title = session ? session.name : "no app running";
    this.panel.title = session ? `Vex UI DevTools · ${session.name}` : "Vex UI DevTools";
    void this.panel.webview.postMessage({ type: "status", state: this.link.state, detail, title, platform: hello?.platform, capabilities: hello?.capabilities });
  }

  /** The project folder of the active session, which origins are relative to. */
  private projectRoot(): string | undefined {
    const session = this.session;
    const folder = session?.workspaceFolder?.uri.fsPath ?? vscode.workspace.workspaceFolders?.[0]?.uri.fsPath;
    if (!folder) return undefined;
    const program = typeof session?.configuration.program === "string" ? session.configuration.program : undefined;
    return runTarget(folder, program).cwd;
  }

  private async openOrigin(origin: string): Promise<void> {
    const root = this.projectRoot();
    const place = root ? resolveOrigin(origin, root) : undefined;
    if (!place) {
      void vscode.window.showWarningMessage(`Vex UI: can't find ${origin}.`);
      return;
    }
    const position = new vscode.Position(Math.max(place.line - 1, 0), Math.max(place.column - 1, 0));
    try {
      await vscode.window.showTextDocument(vscode.Uri.file(place.file), {
        viewColumn: vscode.ViewColumn.One,
        selection: new vscode.Range(position, position),
      });
    } catch (e) {
      void vscode.window.showWarningMessage(`Vex UI: can't open ${place.file}: ${e instanceof Error ? e.message : String(e)}`);
    }
  }

  /** Selects in the panel the view made at the cursor's line. */
  private async reveal(): Promise<void> {
    const editor = vscode.window.activeTextEditor;
    const root = this.projectRoot();
    if (!editor || !root) return;
    this.open();
    try {
      const answer = await this.link.request("tree.get");
      const node = nodeAtLine(answer.root as never, editor.document.uri.fsPath, editor.selection.active.line + 1, root);
      if (node === undefined) {
        void vscode.window.showInformationMessage("Vex UI: no view in the running app was made at or above this line.");
        return;
      }
      this.state.tab = "inspector";
      this.state.selected = node;
      void this.panel?.webview.postMessage({ type: "select", node });
    } catch (e) {
      void vscode.window.showInformationMessage(`Vex UI: DevTools isn't connected: ${e instanceof Error ? e.message : String(e)}`);
    }
  }

  dispose(): void {
    this.link.close();
    this.panel?.dispose();
    for (const d of this.disposables) d.dispose();
  }
}

/** Returns the panel's page, which loads its script and styles from [media] under a strict content security policy. */
function panelHtml(webview: vscode.Webview, media: vscode.Uri): string {
  const nonce = crypto.randomBytes(16).toString("base64");
  const script = webview.asWebviewUri(vscode.Uri.joinPath(media, "devtools.js"));
  const style = webview.asWebviewUri(vscode.Uri.joinPath(media, "devtools.css"));
  const csp = `default-src 'none'; style-src ${webview.cspSource}; script-src 'nonce-${nonce}'; img-src ${webview.cspSource} data:; font-src ${webview.cspSource};`;
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="${csp}">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<link rel="stylesheet" href="${style}">
<title>Vex UI DevTools</title>
</head>
<body>
<div id="app"></div>
<script nonce="${nonce}" src="${script}"></script>
</body>
</html>`;
}
