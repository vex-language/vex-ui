import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { CliCommand } from "./cli";

/** Returns the text of `package.toml` in [root], or undefined if it has none. */
function readManifest(root: string): string | undefined {
  try {
    return fs.readFileSync(path.join(root, "package.toml"), "utf8");
  } catch {
    return undefined;
  }
}

function isDir(p: string): boolean {
  try {
    return fs.statSync(p).isDirectory();
  } catch {
    return false;
  }
}

function isFile(p: string): boolean {
  try {
    return fs.statSync(p).isFile();
  } catch {
    return false;
  }
}

/** Reports whether [manifest] has an `[app]` table or one of its subtables. */
export function hasAppTable(manifest: string): boolean {
  return /^\s*\[app(\.[^\]]+)?\]\s*(#.*)?$/m.test(manifest);
}

/** Reports whether [root] is an app project: `package.toml` with `[app]`, or an `ios/` or `android/` folder. */
export function isAppProject(root: string): boolean {
  const manifest = readManifest(root);
  if (manifest !== undefined && hasAppTable(manifest)) return true;
  return isDir(path.join(root, "ios")) || isDir(path.join(root, "android"));
}

/** Returns the `path` of the `ui` dependency in [manifest], as written. */
export function uiDependencyPath(manifest: string): string | undefined {
  return dependencyPath(manifest, "ui");
}

/** Returns the `path` of the dependency [name] in [manifest], as written. */
export function dependencyPath(manifest: string, name: string): string | undefined {
  let section = "";
  let tablePath: string | undefined;
  for (const raw of manifest.split(/\r?\n/)) {
    const line = raw.replace(/\s+#.*$/, "").trim();
    const header = /^\[([^\]]+)\]$/.exec(line);
    if (header) {
      section = header[1].trim();
      continue;
    }
    if (section === "dependencies") {
      const inline = new RegExp(`^${name}\\s*=\\s*\\{(.*)\\}$`).exec(line);
      const p = inline && /\bpath\s*=\s*"([^"]*)"/.exec(inline[1]);
      if (p) return p[1];
    } else if (section === `dependencies.${name}`) {
      const p = /^path\s*=\s*"([^"]*)"$/.exec(line);
      if (p) tablePath = p[1];
    }
  }
  return tablePath;
}

/** Returns the absolute folder of the `ui` package that the project in [root] depends on. */
export function uiPackageDir(root: string): string | undefined {
  const manifest = readManifest(root);
  const dep = manifest && uiDependencyPath(manifest);
  return dep ? path.resolve(root, expandHome(dep)) : undefined;
}

/** Returns the absolute folder of the package [name] that the project in [root] depends on by path. */
export function dependencyDir(root: string, name: string): string | undefined {
  const manifest = readManifest(root);
  const dep = manifest && dependencyPath(manifest, name);
  return dep ? path.resolve(root, expandHome(dep)) : undefined;
}

/** Returns [p] with a leading `~` replaced by the home folder. */
export function expandHome(p: string): string {
  if (p === "~" || p.startsWith("~/") || p.startsWith("~\\")) return path.join(os.homedir(), p.slice(1));
  return p;
}

/**
 * Returns the command that runs the Vex UI tools for the project in [root].
 *
 * A non-empty [setting] wins: a path to the tools, or a command line such as `vex ui`.
 * Otherwise it is `tools/vex-ui` inside the project's `ui` dependency.
 */
export function resolveCli(root: string | undefined, setting: string): CliCommand | undefined {
  const configured = setting.trim();
  if (configured !== "") {
    const asPath = path.resolve(root ?? process.cwd(), expandHome(configured));
    if (isFile(asPath) || !/\s/.test(configured)) return { command: asPath, args: [] };
    const [command, ...args] = configured.split(/\s+/);
    return { command: expandHome(command), args };
  }
  const ui = root && uiPackageDir(root);
  if (!ui) return undefined;
  const tool = path.join(ui, "tools", "vex-ui");
  return isFile(tool) ? { command: tool, args: [] } : undefined;
}

/** Returns the script that creates a new app: [setting], or `tools/create-app.sh` in [root] or beside its `ui` package. */
export function resolveCreateApp(root: string | undefined, setting: string): string | undefined {
  const configured = setting.trim();
  if (configured !== "") return path.resolve(root ?? process.cwd(), expandHome(configured));
  if (!root) return undefined;
  const candidates = [path.join(root, "tools", "create-app.sh")];
  const ui = uiPackageDir(root);
  if (ui) candidates.push(path.join(ui, "tools", "create-app.sh"), path.join(ui, "..", "..", "tools", "create-app.sh"));
  return candidates.find(isFile);
}

/** Returns the error in an app name, or undefined when [name] is valid. */
export function appNameError(name: string): string | undefined {
  if (!/^[a-z][a-z0-9_]*$/.test(name)) return "Use lowercase letters, digits and underscores, starting with a letter.";
  return undefined;
}

/** Returns the error in an app id, or undefined when [id] is a valid reverse-domain id such as `com.example.app`. */
export function appIdError(id: string): string | undefined {
  if (!/^[A-Za-z][A-Za-z0-9_-]*(\.[A-Za-z][A-Za-z0-9_-]*)+$/.test(id)) return "Use a reverse-domain id such as com.example.app.";
  return undefined;
}

/** Returns the nearest folder at or above [start] that holds a `package.toml`. */
export function projectRootOf(start: string): string | undefined {
  let dir = isDir(start) ? start : path.dirname(start);
  for (;;) {
    if (isFile(path.join(dir, "package.toml"))) return dir;
    const parent = path.dirname(dir);
    if (parent === dir) return undefined;
    dir = parent;
  }
}

/**
 * Returns the folder to run the tools in and the `program` to pass them for a launch [program].
 *
 * The tools build a whole project, so a file or folder inside one runs that project, with the
 * program left out since it is the folder the tools run in. A file outside any project is passed on.
 */
export function runTarget(folder: string, program: string | undefined): { cwd: string; program?: string } {
  const target = path.resolve(folder, expandHome(program && program !== "" ? program : "."));
  const root = projectRootOf(target);
  if (root) return { cwd: root };
  if (isDir(target)) return { cwd: target };
  return { cwd: path.dirname(target), program: path.basename(target) };
}
