import * as path from "node:path";
import { dependencyDir } from "./project";

/** A place in a source file, with 1-based line and column. */
export interface SourcePlace {
  file: string;
  line: number;
  column: number;
}

/**
 * Returns the file, line and column of [origin], a location as the app prints it, such as
 * `lib/screens/home.vx:14:9`.
 *
 * A path relative to the project is resolved against [root]; `package:<name>/…` against the folder of the
 * project's path dependency [name].
 */
export function resolveOrigin(origin: string, root: string, packageDir: (name: string) => string | undefined = (n) => dependencyDir(root, n)): SourcePlace | undefined {
  const m = /^(.*):(\d+):(\d+)$/.exec(origin);
  if (!m) return undefined;
  const [, file, line, column] = m;
  let resolved: string | undefined;
  const pkg = /^package:([A-Za-z0-9_]+)\/(.*)$/.exec(file);
  if (pkg) {
    const dir = packageDir(pkg[1]);
    resolved = dir ? path.join(dir, pkg[2]) : undefined;
  } else {
    resolved = path.isAbsolute(file) ? file : path.join(root, file);
  }
  return resolved ? { file: resolved, line: Number(line), column: Number(column) } : undefined;
}

/** A node as the panel's tree holds it, as much as matching needs. */
export interface LocatedNode {
  node: number;
  origin?: string;
  children?: LocatedNode[];
}

/**
 * Returns the node whose origin is in [file] at [line], or the nearest one above it in that file, for Reveal in
 * DevTools; the deepest such node wins.
 */
export function nodeAtLine(tree: LocatedNode | undefined, file: string, line: number, root: string, packageDir?: (name: string) => string | undefined): number | undefined {
  let best: { node: number; line: number; depth: number } | undefined;
  const visit = (n: LocatedNode, depth: number): void => {
    const place = n.origin ? resolveOrigin(n.origin, root, packageDir) : undefined;
    if (place && path.resolve(place.file) === path.resolve(file) && place.line <= line) {
      if (!best || place.line > best.line || (place.line === best.line && depth > best.depth)) best = { node: n.node, line: place.line, depth };
    }
    for (const c of n.children ?? []) visit(c, depth + 1);
  };
  if (tree) visit(tree, 0);
  return best?.node;
}
