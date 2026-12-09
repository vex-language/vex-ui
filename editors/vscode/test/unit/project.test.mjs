import assert from "node:assert/strict";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { test } from "node:test";
import { appIdError, appNameError, hasAppTable, isAppProject, resolveCli, uiDependencyPath } from "../../out/project.js";

function tempProject(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "vexui-"));
  for (const [name, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(root, name)), { recursive: true });
    if (text !== null) fs.writeFileSync(path.join(root, name), text);
  }
  return root;
}

test("finds the [app] table", () => {
  assert.equal(hasAppTable('[package]\nname = "a"\n\n[app]\nid = "com.example.a"\n'), true);
  assert.equal(hasAppTable("[app.ios]\nteam = \"X\"\n"), true);
  assert.equal(hasAppTable('[package]\nname = "app"\n[application]\n'), false);
});

test("reads the ui dependency path, inline or as a table", () => {
  assert.equal(uiDependencyPath('[dependencies]\nui = { path = "../../packages/ui" }\n'), "../../packages/ui");
  assert.equal(uiDependencyPath('[dependencies.ui]\npath = "/opt/ui" # local\n'), "/opt/ui");
  assert.equal(uiDependencyPath('[dev-dependencies]\nui = { path = "x" }\n'), undefined);
  assert.equal(uiDependencyPath('[dependencies]\nui = { version = "0.1" }\n'), undefined);
});

test("knows app projects", () => {
  assert.equal(isAppProject(tempProject({ "package.toml": "[app]\n" })), true);
  assert.equal(isAppProject(tempProject({ "package.toml": "[package]\n", "ios/Runner/x": "" })), true);
  assert.equal(isAppProject(tempProject({ "package.toml": "[package]\n", "android/app/x": "" })), true);
  assert.equal(isAppProject(tempProject({ "package.toml": "[package]\n", "lib/main.vx": "" })), false);
});

test("runs the app commands with vex unless a setting names another program", () => {
  const app = tempProject({ "package.toml": "[app]\n" });
  assert.deepEqual(resolveCli(app, ""), { command: "vex", args: [] });
  assert.deepEqual(resolveCli(app, "", "/sdk/bin/vex"), { command: "/sdk/bin/vex", args: [] });
  assert.deepEqual(resolveCli(app, "vex ui"), { command: "vex", args: ["ui"] });
  assert.deepEqual(resolveCli(app, "bin/vex"), { command: path.join(app, "bin", "vex"), args: [] });
});

test("checks app names and ids", () => {
  assert.equal(appNameError("my_app"), undefined);
  assert.ok(appNameError("My App"));
  assert.ok(appNameError("1app"));
  assert.equal(appIdError("com.example.my_app"), undefined);
  assert.ok(appIdError("myapp"));
  assert.ok(appIdError("com..x"));
  assert.ok(appIdError("com.example.my-app"));
  assert.ok(appIdError("com.example.2app"));
});
