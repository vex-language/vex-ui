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

test("puts Hot Reload beside Restart and Open DevTools after Stop in the debug toolbar", () => {
  const items = manifest.contributes.menus["debug/toolBar"];
  assert.deepEqual(
    items.map((item) => item.command),
    ["vexui.hotReload", "vexui.openDevTools"],
  );
  // Step Out is at 40, Restart at 60 and Stop last in the editor's own toolbar.
  assert.equal(items[0].group, "navigation@58");
  assert.equal(items[1].group, "navigation@100");
  assert.equal(items[1].when, "debugType == 'vex-ui'");
});

test("gives Open DevTools its blue icons, the palette and an enablement", () => {
  const command = manifest.contributes.commands.find((c) => c.command === "vexui.openDevTools");
  assert.match(fs.readFileSync(new URL(command.icon.dark, root), "utf8"), /#75BEFF/);
  assert.match(fs.readFileSync(new URL(command.icon.light, root), "utf8"), /fill="#/);
  assert.match(command.enablement, /vexui\.devtoolsAvailable/);
  assert.ok(manifest.contributes.menus.commandPalette.some((m) => m.command === "vexui.openDevTools"));
  assert.equal(manifest.contributes.configuration.properties["vexui.devtools.openOnLaunch"].default, false);
});

test("ships the panel's script and styles", () => {
  for (const file of ["media/devtools.js", "media/devtools.css"]) assert.ok(fs.existsSync(new URL(file, root)), file);
  const ignored = fs.readFileSync(new URL(".vscodeignore", root), "utf8");
  assert.doesNotMatch(ignored, /^media/m);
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
