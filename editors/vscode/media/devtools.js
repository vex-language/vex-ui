// The DevTools panel: the Inspector, Performance, State and Logs tabs. It
// talks only to the extension host, which holds the connection to the app.
(function () {
  "use strict";
  const vscode = acquireVsCodeApi();
  const BUDGET_MS = 1000 / 60;
  const STAGES = [
    ["build", "var(--vscode-charts-blue)"],
    ["diff", "var(--vscode-charts-purple)"],
    ["layout", "var(--vscode-charts-orange)"],
    ["commit", "var(--vscode-charts-green)"],
  ];

  const ui = {
    tab: "inspector",
    selected: undefined,
    selectedPath: undefined,
    showModifiers: false,
    search: "",
    expanded: new Set(),
    collapsed: new Set(),
  };
  const app = {
    state: "unavailable",
    detail: undefined,
    title: "",
    tree: undefined,
    byId: new Map(),
    details: undefined,
    states: undefined,
    frames: [],
    stats: undefined,
    lastFrameAt: 0,
    paused: false,
    sortByTotal: false,
    logs: [],
    logFilter: "",
    logStreams: { stdout: true, stderr: true, console: true },
  };

  // Requests to the app, through the extension host.
  let nextId = 1;
  const waiting = new Map();
  function request(method, params) {
    const id = nextId++;
    vscode.postMessage({ type: "request", id, method, params: params || {} });
    return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
  }

  function saveUi() {
    vscode.postMessage({
      type: "ui",
      state: { tab: ui.tab, selected: ui.selected, selectedPath: ui.selectedPath, showModifiers: ui.showModifiers },
    });
  }

  // Small DOM helpers; text always goes in through textContent.
  function el(tag, attrs, ...children) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === undefined || v === null || v === false) continue;
      if (k === "class") e.className = v;
      else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
      else e.setAttribute(k, v === true ? "" : v);
    }
    for (const c of children.flat()) {
      if (c === undefined || c === null || c === false) continue;
      e.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return e;
  }

  function fileOf(origin) {
    const m = /^(.*):(\d+):(\d+)$/.exec(origin || "");
    if (!m) return origin;
    return `${m[1].split("/").pop()}:${m[2]}`;
  }

  function sourceLink(origin, label) {
    if (!origin) return undefined;
    return el(
      "a",
      { class: "source", href: "#", title: origin, onclick: (ev) => { ev.preventDefault(); vscode.postMessage({ type: "open", origin }); } },
      label || fileOf(origin),
    );
  }

  // The tree.
  function index(node, parent) {
    node.parent = parent;
    app.byId.set(node.node, node);
    for (const c of node.children || []) index(c, node);
  }

  async function loadTree() {
    if (app.state !== "connected") return;
    try {
      const r = await request("tree.get");
      app.tree = r.root;
      app.byId = new Map();
      if (app.tree) index(app.tree, undefined);
      if (ui.selected !== undefined && !app.byId.has(ui.selected) && ui.selectedPath) {
        const same = [...app.byId.values()].find((n) => n.path === ui.selectedPath);
        ui.selected = same ? same.node : undefined;
      }
      if (ui.selected === undefined && app.tree) ui.selected = app.tree.node;
      render();
      await loadDetails();
    } catch (e) {
      app.detail = e.message;
      render();
    }
  }

  async function loadDetails() {
    const id = ui.selected;
    if (id === undefined || app.state !== "connected") {
      app.details = undefined;
      app.states = undefined;
      render();
      return;
    }
    try {
      const [details, states] = await Promise.all([request("node.get", { node: id }), request("state.get", { node: id })]);
      if (ui.selected !== id) return;
      app.details = details;
      app.states = states;
    } catch (e) {
      app.details = { error: e.message };
      app.states = undefined;
    }
    render();
  }

  function select(id) {
    ui.selected = id;
    const n = app.byId.get(id);
    ui.selectedPath = n ? n.path : undefined;
    for (let p = n && n.parent; p; p = p.parent) ui.collapsed.delete(p.node);
    saveUi();
    render();
    void loadDetails();
  }

  // The nearest descendant made at a known line, for a view that records
  // no origin of its own.
  function locatedBelow(n) {
    for (const c of n.children || []) {
      if (c.origin) return c;
      const d = locatedBelow(c);
      if (d) return d;
    }
    return undefined;
  }

  function matches(n) {
    if (!ui.search) return true;
    const q = ui.search.toLowerCase();
    return [n.type, n.detail, n.testId, n.native && n.native.kind].some((s) => s && String(s).toLowerCase().includes(q));
  }

  function subtreeMatches(n) {
    if (matches(n)) return true;
    return (n.children || []).some(subtreeMatches);
  }

  function treeRows(n, depth, out) {
    const hidden = n.modifier && !ui.showModifiers;
    if (ui.search && !subtreeMatches(n)) return;
    if (!hidden) {
      const kids = n.children || [];
      const open = !ui.collapsed.has(n.node) || ui.search;
      const row = el(
        "div",
        {
          class: `row${ui.selected === n.node ? " selected" : ""}${n.modifier ? " modifier" : ""}${ui.search && matches(n) ? " match" : ""}`,
          style: `padding-left:${depth * 14 + 4}px`,
          onclick: () => select(n.node),
          title: n.path,
        },
        el(
          "span",
          {
            class: "caret",
            onclick: (ev) => {
              ev.stopPropagation();
              if (ui.collapsed.has(n.node)) ui.collapsed.delete(n.node);
              else ui.collapsed.add(n.node);
              render();
            },
          },
          kids.length || n.more ? (open ? "▾" : "▸") : "",
        ),
        n.native ? el("span", { class: "kind" }, n.native.kind) : undefined,
        el("span", { class: "type" }, n.type),
        n.key !== undefined ? el("span", { class: "key" }, `#${n.key}`) : undefined,
        n.detail ? el("span", { class: "detail" }, n.detail) : undefined,
        n.rebuilds ? el("span", { class: "rebuilds", title: "body runs" }, `⟳ ${n.rebuilds}`) : undefined,
        n.more ? el("span", { class: "more" }, `+${n.more}`) : undefined,
      );
      out.push(row);
      if (!open) return;
      depth += 1;
    }
    for (const c of n.children || []) treeRows(c, depth, out);
  }

  function section(title, ...body) {
    return el("div", { class: "section" }, el("div", { class: "section-title" }, title), ...body);
  }

  function frameText(f) {
    if (!f) return "";
    return `${f[0]}, ${f[1]}   ${f[2]} × ${f[3]}`;
  }

  function detailsPane() {
    const n = app.byId.get(ui.selected);
    if (!n) return el("div", { class: "empty" }, app.tree ? "Select a view." : "");
    const d = app.details || {};
    const below = !n.origin ? locatedBelow(n) : undefined;
    const link = n.origin
      ? sourceLink(n.origin)
      : n.declaredAt && !n.declaredAt.startsWith("package:")
        ? sourceLink(n.declaredAt, `struct ${n.type} · ${fileOf(n.declaredAt)}`)
        : below
          ? sourceLink(below.origin, `in body · ${fileOf(below.origin)}`)
          : undefined;
    const parts = [
      el("div", { class: "details-head" }, el("span", { class: "details-type" }, n.type), n.native ? el("span", { class: "kind" }, n.native.kind) : undefined, el("span", { class: "spacer" }), link),
    ];
    if (d.error) parts.push(el("div", { class: "error" }, d.error));
    if (d.view) parts.push(section("View", el("pre", { class: "value" }, d.view)));
    if (n.declaredAt && n.origin) parts.push(el("div", { class: "also" }, "declared at ", sourceLink(n.declaredAt)));
    if (d.properties) {
      const names = Object.keys(d.properties).sort();
      parts.push(
        section(
          "Native",
          names.length === 0
            ? el("div", { class: "muted" }, "all properties at their defaults")
            : el("table", { class: "props" }, names.map((k) => el("tr", {}, el("td", { class: "name" }, k), el("td", {}, d.properties[k])))),
        ),
      );
    }
    if (d.modifiers && d.modifiers.length) {
      parts.push(
        section(
          "Modifiers",
          el(
            "table",
            { class: "props" },
            d.modifiers.map((m) => el("tr", {}, el("td", { class: "name" }, m.type), el("td", {}, m.detail || ""), el("td", { class: "right" }, sourceLink(m.origin)))),
          ),
        ),
      );
    }
    if (n.frame) parts.push(section("Layout", el("div", { class: "frame" }, `frame   ${frameText(n.frame)}`), boxDiagram(n.frame)));
    if (app.states && app.states.states && app.states.states.length) parts.push(section("State", statesTable(app.states.states)));
    return el("div", { class: "details" }, parts);
  }

  function boxDiagram(f) {
    return el("div", { class: "box" }, el("div", { class: "box-inner" }, `${f[2]} × ${f[3]}`));
  }

  function statesTable(states) {
    return el(
      "table",
      { class: "props states" },
      el("tr", {}, el("th", {}, "name"), el("th", {}, "type"), el("th", {}, "value"), el("th", { class: "right" }, "version"), el("th", {})),
      states.map((s) =>
        el(
          "tr",
          {},
          el("td", { class: "name" }, s.name || `state ${s.position}`),
          el("td", { class: "muted" }, s.type || ""),
          el("td", {}, el("code", {}, s.value !== undefined ? s.value : "")),
          el("td", { class: "right" }, s.version !== undefined ? String(s.version) : ""),
          el("td", { class: "right" }, sourceLink(s.origin)),
        ),
      ),
    );
  }

  function inspector() {
    const rows = [];
    if (app.tree) treeRows(app.tree, 0, rows);
    return el(
      "div",
      { class: "split" },
      el(
        "div",
        { class: "tree" },
        el("input", {
          class: "search",
          type: "search",
          placeholder: "Search views",
          value: ui.search,
          oninput: (ev) => {
            ui.search = ev.target.value;
            renderKeepingFocus(".search");
          },
        }),
        el("div", { class: "rows" }, rows.length ? rows : el("div", { class: "empty" }, app.state === "connected" ? "No views mounted." : "")),
      ),
      detailsPane(),
    );
  }

  // Performance.
  function performance() {
    const s = app.stats;
    const idle = Date.now() - app.lastFrameAt > 1500;
    const number = (label, value) => el("div", { class: "stat" }, el("div", { class: "stat-value" }, value), el("div", { class: "stat-label" }, label));
    const live = el(
      "div",
      { class: "stats" },
      number("frame", s ? `${s.frameMs.toFixed(2)} ms` : "–"),
      number("fps", s ? (idle ? "idle" : String(s.fps)) : "–"),
      number("renders/s", s ? String(s.renders) : "–"),
      number("layout", s ? `${s.layoutMs.toFixed(2)} ms` : "–"),
      number("heap", s && s.heapBytes !== undefined ? `${(s.heapBytes / 1048576).toFixed(1)} MB` : "–"),
      el("span", { class: "spacer" }),
      el("button", { onclick: () => { app.paused = !app.paused; render(); } }, app.paused ? "▶ Resume" : "❚❚ Pause"),
      el("button", { onclick: () => { app.frames = []; vscode.postMessage({ type: "clearFrames" }); render(); } }, "Clear"),
    );
    const canvas = el("canvas", { class: "chart", height: "180" });
    requestAnimationFrame(() => drawChart(canvas));
    const legend = el("div", { class: "legend" }, STAGES.map(([name, color]) => el("span", {}, el("i", { style: `background:${color}` }), name)), el("span", { class: "muted" }, `budget ${BUDGET_MS.toFixed(1)} ms`));
    let rows = app.frames.slice(-200).reverse();
    if (app.sortByTotal) rows = rows.slice().sort((a, b) => b.total - a.total);
    const ms = (v) => (v === undefined ? "" : v < 1 ? v.toFixed(3) : v.toFixed(2));
    const table = el(
      "table",
      { class: "frames" },
      el(
        "tr",
        {},
        el("th", {}, "#"),
        el("th", { class: "right sortable", onclick: () => { app.sortByTotal = !app.sortByTotal; render(); } }, app.sortByTotal ? "total ▾" : "total"),
        ...STAGES.map(([n]) => el("th", { class: "right" }, n)),
        el("th", { class: "right" }, "rebuilt"),
      ),
      rows.map((f) =>
        el(
          "tr",
          { class: f.total > BUDGET_MS ? "jank" : "" },
          el("td", {}, String(f.n)),
          el("td", { class: "right" }, ms(f.total)),
          ...STAGES.map(([n]) => el("td", { class: "right" }, ms(f[n]))),
          el("td", { class: "right" }, String(f.rebuilt)),
        ),
      ),
    );
    return el(
      "div",
      { class: "perf" },
      live,
      app.frames.length === 0 ? el("div", { class: "empty" }, "No app frames yet: frames run only when something changes.") : undefined,
      canvas,
      legend,
      el("div", { class: "frames-wrap" }, table),
    );
  }

  function cssColor(value, probe) {
    probe.style.color = value;
    return getComputedStyle(probe).color;
  }

  function drawChart(canvas) {
    const width = canvas.clientWidth || 600;
    const height = 180;
    const ratio = window.devicePixelRatio || 1;
    canvas.width = width * ratio;
    canvas.height = height * ratio;
    const g = canvas.getContext("2d");
    g.scale(ratio, ratio);
    const probe = el("span");
    document.body.append(probe);
    const colors = STAGES.map(([, c]) => cssColor(c, probe));
    const text = cssColor("var(--vscode-descriptionForeground)", probe);
    const warn = cssColor("var(--vscode-charts-red)", probe);
    probe.remove();
    const frames = app.frames.slice(-Math.floor(width / 4));
    const top = Math.max(BUDGET_MS * 1.5, ...frames.map((f) => f.total || 0));
    const y = (v) => height - 14 - (v / top) * (height - 24);
    const bar = 3;
    frames.forEach((f, i) => {
      let base = 0;
      const x = width - (frames.length - i) * (bar + 1);
      STAGES.forEach(([name], k) => {
        const v = f[name] || 0;
        g.fillStyle = colors[k];
        g.fillRect(x, y(base + v), bar, Math.max(y(base) - y(base + v), v > 0 ? 1 : 0));
        base += v;
      });
    });
    g.strokeStyle = warn;
    g.setLineDash([4, 3]);
    g.beginPath();
    g.moveTo(0, y(BUDGET_MS));
    g.lineTo(width, y(BUDGET_MS));
    g.stroke();
    g.setLineDash([]);
    g.fillStyle = text;
    g.font = "10px var(--vscode-font-family)";
    g.fillText(`${BUDGET_MS.toFixed(1)} ms`, 4, y(BUDGET_MS) - 3);
    g.fillText(`${top.toFixed(1)} ms`, 4, 10);
  }

  // State.
  function statePane() {
    const n = app.byId.get(ui.selected);
    const head = el(
      "div",
      { class: "toolbar" },
      el("span", {}, n ? `${n.type}` : "Select a view in the Inspector."),
      n ? el("span", { class: "rebuilds" }, `body runs: ${n.rebuilds || 0}`) : undefined,
      el("span", { class: "spacer" }),
      el("button", { onclick: async () => { await request("rebuilds.reset"); await loadTree(); } }, "Reset rebuild counts"),
    );
    if (!n) return el("div", { class: "state" }, head);
    const states = app.states && app.states.states;
    return el(
      "div",
      { class: "state" },
      head,
      states && states.length ? statesTable(states) : el("div", { class: "empty" }, "This view has no State fields."),
      el("div", { class: "muted note" }, "A value that changed while its version didn't was changed without assigning it or calling update."),
    );
  }

  // Logs.
  function logsPane() {
    const q = app.logFilter.toLowerCase();
    const lines = app.logs.filter((l) => app.logStreams[l.stream] !== false && (!q || l.text.toLowerCase().includes(q))).slice(-1000);
    const box = (name) =>
      el("label", {}, el("input", { type: "checkbox", checked: app.logStreams[name], onchange: (ev) => { app.logStreams[name] = ev.target.checked; render(); } }), name);
    return el(
      "div",
      { class: "logs" },
      el(
        "div",
        { class: "toolbar" },
        el("input", { class: "log-filter", type: "search", placeholder: "Filter", value: app.logFilter, oninput: (ev) => { app.logFilter = ev.target.value; renderKeepingFocus(".log-filter"); } }),
        box("stdout"),
        box("stderr"),
        box("console"),
        el("span", { class: "spacer" }),
        el("button", { onclick: () => { app.logs = []; vscode.postMessage({ type: "clearLogs" }); render(); } }, "Clear"),
      ),
      el("div", { class: "log-lines" }, lines.map(logLine)),
    );
  }

  function logLine(l) {
    const parts = [];
    const re = /((?:package:[\w]+\/)?[\w./-]+\.vx:\d+:\d+)/g;
    let last = 0;
    let m;
    while ((m = re.exec(l.text))) {
      parts.push(l.text.slice(last, m.index));
      parts.push(sourceLink(m[1], m[1]));
      last = m.index + m[1].length;
    }
    parts.push(l.text.slice(last));
    return el("div", { class: `log ${l.stream}` }, el("span", { class: "time" }, new Date(l.at).toLocaleTimeString()), ...parts);
  }

  // The frame of the page.
  function header() {
    const tabs = [
      ["inspector", "Inspector"],
      ["performance", "Performance"],
      ["state", "State"],
      ["logs", "Logs"],
    ];
    const dot = { connected: "● connected", connecting: "◌ connecting", disconnected: "○ disconnected", unavailable: "○ waiting for the app" }[app.state];
    return el(
      "div",
      { class: "header" },
      el(
        "div",
        { class: "tabs" },
        tabs.map(([id, label]) => el("button", { class: `tab${ui.tab === id ? " active" : ""}`, onclick: () => { ui.tab = id; saveUi(); render(); } }, label)),
      ),
      el("span", { class: "spacer" }),
      ui.tab === "inspector"
        ? el("label", { class: "toggle" }, el("input", { type: "checkbox", checked: ui.showModifiers, onchange: (ev) => { ui.showModifiers = ev.target.checked; saveUi(); render(); } }), "modifiers")
        : undefined,
      el("button", { class: "icon", title: "Refresh", onclick: () => void loadTree() }, "⟳"),
      el("span", { class: `status ${app.state}`, title: app.detail || "" }, `${app.title ? app.title + " · " : ""}${dot}`),
    );
  }

  function render() {
    const root = document.getElementById("app");
    const scroll = [...root.querySelectorAll(".rows, .frames-wrap, .log-lines, .details")].map((e) => e.scrollTop);
    let body;
    if (ui.tab === "performance") body = performance();
    else if (ui.tab === "state") body = statePane();
    else if (ui.tab === "logs") body = logsPane();
    else body = inspector();
    const notice =
      app.state !== "connected" && ui.tab !== "logs"
        ? el("div", { class: "notice" }, app.state === "unavailable" ? "Start the app in debug mode to inspect it." : app.detail ? `Not connected: ${app.detail}` : "Connecting to the app…")
        : undefined;
    root.replaceChildren(header(), notice || "", body);
    [...root.querySelectorAll(".rows, .frames-wrap, .log-lines, .details")].forEach((e, i) => {
      if (scroll[i] !== undefined) e.scrollTop = scroll[i];
    });
    const logs = root.querySelector(".log-lines");
    if (logs && ui.tab === "logs") logs.scrollTop = logs.scrollHeight;
  }

  function renderKeepingFocus(selector) {
    const at = document.activeElement && document.activeElement.selectionStart;
    render();
    const input = document.querySelector(selector);
    if (input) {
      input.focus();
      if (at !== undefined && at !== null) input.setSelectionRange(at, at);
    }
  }

  let treeTimer;
  window.addEventListener("message", (ev) => {
    const m = ev.data;
    switch (m.type) {
      case "status": {
        const was = app.state;
        app.state = m.state;
        app.detail = m.detail;
        app.title = m.title;
        if (m.state === "connected" && was !== "connected") {
          void request("subscribe", { streams: ["frames", "stats", "tree"] }).catch(() => {});
          void loadTree();
        }
        if (m.state !== "connected") app.details = undefined;
        render();
        return;
      }
      case "restore":
        Object.assign(ui, { tab: m.state.tab, selected: m.state.selected, selectedPath: m.state.selectedPath, showModifiers: m.state.showModifiers });
        app.frames = m.frames || [];
        app.logs = m.logs || [];
        render();
        return;
      case "response": {
        const w = waiting.get(m.id);
        if (!w) return;
        waiting.delete(m.id);
        if (m.error) w.reject(new Error(m.error.message || m.error.code));
        else w.resolve(m.result || {});
        return;
      }
      case "log":
        app.logs.push(m.line);
        if (app.logs.length > 2000) app.logs.splice(0, app.logs.length - 2000);
        if (ui.tab === "logs") render();
        return;
      case "select":
        ui.tab = "inspector";
        if (app.byId.has(m.node)) select(m.node);
        else {
          ui.selected = m.node;
          void loadTree();
        }
        return;
      case "event": {
        const e = m.event;
        if (e.event === "frames") {
          app.lastFrameAt = Date.now();
          // Frames change values and rebuild counts without changing the
          // tree's shape, so what the Inspector shows is asked for again.
          if (ui.tab === "inspector" || ui.tab === "state") {
            clearTimeout(treeTimer);
            treeTimer = setTimeout(() => void loadTree(), 250);
          }
          if (!app.paused) {
            app.frames.push(...e.frames);
            if (app.frames.length > 600) app.frames.splice(0, app.frames.length - 600);
            if (ui.tab === "performance") render();
          }
        } else if (e.event === "stats") {
          app.stats = e;
          if (ui.tab === "performance") render();
        } else if (e.event === "treeChanged") {
          clearTimeout(treeTimer);
          treeTimer = setTimeout(() => void loadTree(), 50);
        }
        return;
      }
    }
  });

  render();
  vscode.postMessage({ type: "ready" });
})();
