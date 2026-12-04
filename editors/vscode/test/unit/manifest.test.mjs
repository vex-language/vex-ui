import assert from "node:assert/strict";
import * as fs from "node:fs";
import { test } from "node:test";

const root = new URL("../../", import.meta.url);
const manifest = JSON.parse(fs.readFileSync(new URL("package.json", root), "utf8"));
const sources = fs
  .readdirSync(new URL("src/", root))
  .map((name) => fs.readFileSync(new URL(`src/${name}`, root), "utf8"))
  .join("\n");

// Menu ids are matched exactly, so a misspelt one is silently ignored.
const menuIds = new Set([
  "commandPalette",
  "debug/callstack/context",
  "debug/toolBar",
  "debug/variables/context",
  "debug/watch/context",
  "editor/context",
  "editor/title",
  "editor/title/context",
  "explorer/context",
  "view/item/context",
  "view/title",
]);

test("uses only menu ids the editor knows", () => {
  for (const id of Object.keys(manifest.contributes.menus)) assert.ok(menuIds.has(id), `unknown menu id ${id}`);
});

test("puts only Hot Reload in the debug toolbar, beside its own Restart", () => {
  const items = manifest.contributes.menus["debug/toolBar"];
  assert.deepEqual(
    items.map((item) => item.command),
    ["vexui.hotReload"],
  );
  // Step Out is at 40 and Restart at 60 in the editor's own toolbar.
  assert.equal(items[0].group, "navigation@58");
});

test("gives Hot Reload its orange icons", () => {
  const command = manifest.contributes.commands.find((c) => c.command === "vexui.hotReload");
  for (const file of [command.icon.light, command.icon.dark]) {
    assert.match(fs.readFileSync(new URL(file, root), "utf8"), /#F5A623/);
  }
});

test("puts Hot Reload and Hot Restart in the editor title and the Run and Debug view", () => {
  const menus = manifest.contributes.menus;
  for (const id of ["editor/title", "view/title"]) {
    const commands = menus[id].map((item) => item.command);
    assert.deepEqual(commands, ["vexui.hotReload", "vexui.hotRestart"], id);
    for (const item of menus[id]) assert.match(item.group, /^navigation@/, `${id} ${item.command}`);
  }
});

test("registers every contributed command", () => {
  for (const { command } of manifest.contributes.commands) {
    assert.ok(sources.includes(`registerCommand("${command}"`), `${command} is never registered`);
  }
});

test("activates for debug sessions and .vx files", () => {
  for (const event of ["onDebug", "onDebugResolve:vex-ui", "onLanguage:vex", "workspaceContains:**/*.vx"]) {
    assert.ok(manifest.activationEvents.includes(event), event);
  }
});

test("has a changelog entry for its version", () => {
  const changelog = fs.readFileSync(new URL("CHANGELOG.md", root), "utf8");
  assert.equal(changelog.match(/^## (\S+)/m)?.[1], manifest.version);
});
