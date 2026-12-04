import assert from "node:assert/strict";
import * as net from "node:net";
import * as path from "node:path";
import { test } from "node:test";
import { DevToolsClient, LineSplitter, parseEndpoint } from "../../out/devtoolsClient.js";
import { devtoolsAvailability, DevToolsLink } from "../../out/devtoolsLink.js";
import { DEVTOOLS_EVENT, RunSession } from "../../out/runSession.js";
import { nodeAtLine, resolveOrigin } from "../../out/sourceLink.js";
import { fakeCli, withEnv } from "./helpers.mjs";

const TOKEN = "0123456789abcdef0123456789abcdef";

// Answers recorded from an app on the simulator, trimmed.
const recorded = {
  hello: { protocol: 1, pid: 82198, ui: "0.1.0", platform: "ios", capabilities: ["hello", "tree.get", "node.get", "subscribe", "unsubscribe", "rebuilds.reset", "state.get"] },
  "tree.get": {
    frame: 2,
    root: {
      node: 2, type: "App", kind: "composed", path: "App", declaredAt: "lib/app.vx:5:12", rebuilds: 1,
      children: [{ node: 4, type: "Text", kind: "native", path: "App/Text", origin: "lib/screens/home.vx:60:9", native: { id: 3, kind: "label" }, frame: [56, 71, 67, 21] }],
    },
  },
  subscribe: {},
};

/** Starts a fake DevTools server that checks the token and answers with [recorded]; resolves with it and its port. */
function fakeServer({ busy = false, slow = undefined } = {}) {
  const seen = [];
  const clients = [];
  const server = net.createServer((socket) => {
    clients.push(socket);
    socket.setEncoding("utf8");
    if (busy) {
      socket.end(JSON.stringify({ error: { code: "busy", message: "another client is connected" } }) + "\n");
      return;
    }
    const split = new LineSplitter();
    socket.on("data", (chunk) => {
      for (const line of split.push(chunk)) {
        const m = JSON.parse(line);
        seen.push(m);
        if (m.method === "hello" && m.params.token !== TOKEN) {
          socket.end(JSON.stringify({ id: m.id, error: { code: "unauthorized", message: "wrong token" } }) + "\n");
          continue;
        }
        if (m.method === slow) {
          setTimeout(() => socket.write(JSON.stringify({ id: m.id, result: {} }) + "\n"), 120);
          continue;
        }
        const result = recorded[m.method];
        const answer = result ? { id: m.id, result } : { id: m.id, error: { code: "unknownMethod", message: m.method } };
        socket.write(JSON.stringify(answer) + "\n");
        if (m.method === "subscribe") socket.write(JSON.stringify({ event: "frames", frames: [{ n: 3, total: 0.5 }] }) + "\n");
      }
    });
  });
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () =>
      resolve({
        port: server.address().port,
        seen,
        close: () => {
          for (const c of clients) c.destroy();
          server.close();
        },
      }),
    ),
  );
}

const until = async (cond, ms = 2000) => {
  const end = Date.now() + ms;
  while (!cond() && Date.now() < end) await new Promise((r) => setTimeout(r, 10));
  assert.ok(cond(), "timed out");
};

test("splits lines across chunks and reads only loopback endpoints", () => {
  const s = new LineSplitter();
  assert.deepEqual(s.push('{"a":1}\n{"b"'), ['{"a":1}']);
  assert.deepEqual(s.push(":2}\r\n"), ['{"b":2}']);
  assert.deepEqual(parseEndpoint("tcp://127.0.0.1:53122"), { host: "127.0.0.1", port: 53122 });
  assert.equal(parseEndpoint("tcp://10.0.0.2:53122"), undefined);
  assert.equal(parseEndpoint("ws://127.0.0.1:1"), undefined);
});

test("the client says hello with the token, then gets answers and events", async () => {
  const server = await fakeServer();
  const events = [];
  const client = new DevToolsClient({ uri: `tcp://127.0.0.1:${server.port}`, token: TOKEN }, "test", { onEvent: (e) => events.push(e) });
  const hello = await client.connect();
  assert.equal(hello.platform, "ios");
  assert.deepEqual(server.seen[0].params, { protocol: 1, token: TOKEN, client: "test" });
  const tree = await client.request("tree.get");
  assert.equal(tree.root.children[0].native.kind, "label");
  await assert.rejects(client.request("nope"), (e) => e.code === "unknownMethod");
  await client.request("subscribe", { streams: ["frames"] });
  await until(() => events.length === 1);
  assert.equal(events[0].event, "frames");
  client.close();
  server.close();
});

test("a request without an answer times out, is reported with its id, and a late answer too", async () => {
  const server = await fakeServer({ slow: "node.get" });
  const timeouts = [];
  const late = [];
  const client = new DevToolsClient(
    { uri: `tcp://127.0.0.1:${server.port}`, token: TOKEN },
    "test",
    { onTimeout: (method, id, ms) => timeouts.push({ method, id, ms }), onLateAnswer: (method, id) => late.push({ method, id }) },
    50,
  );
  await client.connect();
  await assert.rejects(client.request("node.get", { node: 21 }), (e) => e.code === "timeout" && /node\.get \(request 2\)/.test(e.message));
  assert.deepEqual(timeouts, [{ method: "node.get", id: 2, ms: 50 }]);
  // The connection stays open for the next request.
  assert.equal((await client.request("tree.get")).frame, 2);
  await until(() => late.length === 1);
  assert.deepEqual(late, [{ method: "node.get", id: 2 }]);
  client.close();
  server.close();
});

test("a wrong token and a busy server are refused", async () => {
  const server = await fakeServer();
  const wrong = new DevToolsClient({ uri: `tcp://127.0.0.1:${server.port}`, token: "nope" }, "test");
  await assert.rejects(wrong.connect(), (e) => e.code === "unauthorized");
  server.close();
  const busy = await fakeServer({ busy: true });
  const second = new DevToolsClient({ uri: `tcp://127.0.0.1:${busy.port}`, token: TOKEN }, "test");
  await assert.rejects(second.connect(), (e) => e.code === "busy");
  busy.close();
});

test("the button is enabled by a devtools event and says why it isn't", () => {
  assert.equal(devtoolsAvailability("debug", { uri: "tcp://127.0.0.1:1", token: TOKEN }).enabled, true);
  const waiting = devtoolsAvailability("debug", undefined);
  assert.equal(waiting.enabled, false);
  assert.match(waiting.reason, /once the app has started/);
  assert.match(devtoolsAvailability("release", undefined).reason, /needs a debug run; this is a release run/);
});

test("the link connects again after a restart and keeps its subscriptions", async () => {
  const first = await fakeServer();
  const second = await fakeServer();
  const states = [];
  const events = [];
  const link = new DevToolsLink("test", { onState: (s) => states.push(s), onEvent: (e) => events.push(e) });
  link.setEndpoint({ uri: `tcp://127.0.0.1:${first.port}`, token: TOKEN });
  assert.equal(link.state, "disconnected");
  link.open();
  await until(() => link.state === "connected");
  await link.request("subscribe", { streams: ["frames", "tree"] });
  link.setEndpoint({ uri: `tcp://127.0.0.1:${second.port}`, token: TOKEN });
  await until(() => link.state === "connected" && second.seen.some((m) => m.method === "subscribe"));
  assert.deepEqual(second.seen.find((m) => m.method === "subscribe").params.streams, ["frames", "tree"]);
  assert.equal(link.hello.pid, 82198);
  link.setEndpoint(undefined);
  assert.equal(link.state, "unavailable");
  link.close();
  first.close();
  second.close();
});

test("origins resolve against the project and its path dependencies", () => {
  const root = "/apps/hello";
  const dirs = { ui: "/sdk/ui" };
  assert.deepEqual(resolveOrigin("lib/screens/home.vx:14:9", root, (n) => dirs[n]), { file: path.join(root, "lib/screens/home.vx"), line: 14, column: 9 });
  assert.deepEqual(resolveOrigin("package:ui/lib/src/views/text.vx:6:12", root, (n) => dirs[n]), { file: "/sdk/ui/lib/src/views/text.vx", line: 6, column: 12 });
  assert.equal(resolveOrigin("package:other/lib/a.vx:1:1", root, (n) => dirs[n]), undefined);
  assert.equal(resolveOrigin("nowhere", root), undefined);
  const tree = recorded["tree.get"].root;
  assert.equal(nodeAtLine(tree, path.join(root, "lib/screens/home.vx"), 62, root, () => undefined), 4);
  assert.equal(nodeAtLine(tree, path.join(root, "lib/screens/home.vx"), 10, root, () => undefined), undefined);
});

test("a run's devtools event reaches the extension as a custom debug event", async () => {
  const sent = [];
  await withEnv({ FAKE_CLI_SCENARIO: "devtools" }, async () => {
    await new Promise((resolve) => {
      const session = new RunSession(
        { cli: fakeCli, cwd: process.cwd(), deviceId: "SIM-17", mode: "debug" },
        {
          send(m) {
            sent.push(m);
            if (m.type === "event" && m.event === "terminated") resolve();
          },
          diagnostics() {},
          log() {},
        },
      );
      session.handle({ seq: 1, type: "request", command: "initialize", arguments: {} });
      session.handle({ seq: 2, type: "request", command: "launch", arguments: {} });
    });
  });
  const event = sent.find((m) => m.type === "event" && m.event === DEVTOOLS_EVENT);
  assert.deepEqual(event.body, { uri: "tcp://127.0.0.1:53122", token: TOKEN, protocol: 1 });
  // The token stays out of the Debug Console.
  for (const m of sent) if (m.event === "output") assert.ok(!m.body.output.includes(TOKEN));
});
