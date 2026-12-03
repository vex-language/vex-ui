import assert from "node:assert/strict";
import { test } from "node:test";
import { asDevice, asPlatformNotice, defaultDevice, deviceLabel, groupDevices, isHeaderOnly, protocolError } from "../../out/protocol.js";

const device = (id, platform, kind, state, extra = {}) => ({ id, name: id, platform, kind, state, osVersion: "", ...extra });

test("accepts protocol 1 and refuses others, naming both", () => {
  assert.equal(protocolError({ protocol: 1, version: "0.1.0", command: "devices" }), undefined);
  assert.match(protocolError({ protocol: 2 }), /protocol 2.*protocol 1.*Update this extension/);
  assert.match(protocolError({ protocol: 0 }), /protocol 0.*protocol 1.*Update the ui package/);
  assert.match(protocolError({ event: "added" }), /didn't report a protocol version/);
});

test("tells the header from a first line with data", () => {
  assert.equal(isHeaderOnly({ protocol: 1, version: "0.1.0", command: "run" }), true);
  assert.equal(isHeaderOnly({ protocol: 1, event: "added", device: {} }), false);
});

test("reads devices and platform notices", () => {
  assert.equal(asDevice({ id: "x", name: "X", platform: "ios" }).id, "x");
  assert.equal(asDevice({ id: "x", name: "X", platform: "watchos" }), undefined);
  assert.equal(asDevice(null), undefined);
  assert.deepEqual(asPlatformNotice({ event: "unavailable", platform: "android", reason: "adb not found" }), {
    event: "unavailable",
    platform: "android",
    reason: "adb not found",
  });
  assert.equal(asPlatformNotice({ event: "added", platform: "android" }), undefined);
});

test("labels devices for the status bar", () => {
  assert.equal(deviceLabel(device("iPhone 17", "ios", "simulator", "booted", { osVersion: "26.4" })), "iPhone 17 (iOS 26.4)");
  assert.equal(deviceLabel(device("pixel_8", "android", "emulator", "shutdown")), "pixel_8 (Android)");
  assert.equal(deviceLabel(device("Headless", "headless", "simulator", "booted")), "Headless");
});

test("groups devices by platform with ready ones first", () => {
  const groups = groupDevices(
    [
      device("Headless", "headless", "simulator", "booted"),
      device("iPad", "ios", "simulator", "shutdown"),
      device("Phone", "ios", "physical", "unavailable", { reason: "not connected" }),
      device("iPhone 17", "ios", "simulator", "booted"),
      device("A phone", "ios", "physical", "connected"),
      device("pixel_8", "android", "emulator", "shutdown"),
    ],
    [{ event: "unavailable", platform: "android", reason: "adb not found" }],
  );
  assert.deepEqual(
    groups.map((g) => [g.platform, g.entries.map((e) => `${e.device.name}:${e.action}`), g.notices]),
    [
      ["ios", ["A phone:select", "iPhone 17:select", "iPad:boot", "Phone:unavailable"], []],
      ["android", ["pixel_8:launch"], ["adb not found"]],
      ["headless", ["Headless:select"], []],
    ],
  );
});

test("keeps a platform that has only a notice", () => {
  const groups = groupDevices([], [{ event: "unavailable", platform: "ios", reason: "Xcode not found" }]);
  assert.deepEqual(groups, [{ platform: "ios", entries: [], notices: ["Xcode not found"] }]);
});

test("defaults to a ready device, preferring real ones over headless", () => {
  const headless = device("Headless", "headless", "simulator", "booted");
  const sim = device("iPhone 17", "ios", "simulator", "booted");
  assert.equal(defaultDevice([headless, device("iPad", "ios", "simulator", "shutdown"), sim]), sim);
  assert.equal(defaultDevice([headless]), headless);
  assert.equal(defaultDevice([device("iPad", "ios", "simulator", "shutdown")]), undefined);
});
