// Run with: node --test tests/pi-desktop-status.test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { basename } from "node:path";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

function fixture(extension, child, origin) {
  const handlers = new Map();
  const listeners = new Map();
  const tools = new Map();
  let sessionName = "Test session";
  const entries = [];
  const effects = [];
  const socketHandlers = new Map();
  const socket = {
    writable: true,
    connecting: true,
    on: (name, handler) => socketHandlers.set(name, handler),
    write: (message) => effects.push(["publish", JSON.parse(message)]),
    destroy: () => {},
  };
  const source = stripTypeScriptTypes(readFileSync(`home/profiles/pi/extensions/${extension}.ts`, "utf8"))
    .replace(/^import .*\n/gm, "")
    .replace(/export default function/, "globalThis.register = function")
    .replace(/export function/g, "function");
  const sandbox = {
    process: { env: child ? { PI_SUBAGENT_CHILD: "1" } : {}, pid: 123, getuid: () => 1000, cwd: () => "/launch/project" },
    basename,
    URL,
    Type: new Proxy({}, { get: () => () => ({}) }),
    StringEnum: () => ({}),
    net: { createConnection: () => { effects.push(["connect"]); return socket; } },
    spawn: (...argumentsList) => {
      effects.push(["spawn", ...argumentsList]);
      return { on: () => {}, unref: () => {} };
    },
    setTimeout: () => { throw new Error("Unexpected reconnect timer"); },
    clearTimeout: () => {},
  };
  runInNewContext(source, sandbox);
  sandbox.register({
    on: (name, handler) => handlers.set(name, handler),
    registerTool: (tool) => tools.set(tool.name, tool),
    events: { on: (name, handler) => listeners.set(name, handler) },
    getSessionName: () => sessionName,
    setSessionName: (name) => { sessionName = name; },
    appendEntry: (customType, data) => entries.push({ type: "custom", customType, data }),
    exec: async (...argumentsList) => {
      effects.push(["exec", ...argumentsList]);
      return argumentsList[0] === "git" ? { code: origin ? 0 : 1, stdout: origin } : { code: 0 };
    },
  });
  const context = {
    cwd: "/project",
    mode: "tui",
    sessionManager: { getSessionFile: () => "/session.json", getSessionId: () => "session", getEntries: () => entries },
    ui: { setTitle: (title) => effects.push(["title", title]) },
  };
  return {
    handlers, listeners, tools, effects, context, entries,
    connect() { socket.connecting = false; socketHandlers.get("connect")(); },
    latest() { return effects.filter(([kind]) => kind === "publish").at(-1)?.[1]; },
    rename: (name) => { sessionName = name; handlers.get("session_info_changed")({}, context); },
  };
}

test("subagents do not register desktop notifications or play coin sounds", () => {
  const state = fixture("notify", true);
  assert.equal(state.handlers.has("agent_settled"), false);
  assert.deepEqual(state.effects, []);
});

test("parent completion still sends a desktop notification and plays the coin sound", async () => {
  const state = fixture("notify", false);
  await state.handlers.get("agent_settled")({}, state.context);
  assert.equal(state.effects[0][0], "exec");
  assert.equal(state.effects[0][1], "coin");
  assert.equal(state.effects[1][0], "spawn");
  assert.equal(state.effects[1][1], "hypr-notify");
  assert.deepEqual(Array.from(state.effects[1][2]).slice(4), ["--bell", "--", "Test session"]);
});

for (const mode of ["rpc", "json", "print", undefined]) {
  test(`${mode} completion does not send desktop notifications or play sounds`, async () => {
    const state = fixture("notify", false);
    state.context.mode = mode;
    await state.handlers.get("agent_settled")({}, state.context);
    assert.deepEqual(state.effects, []);
  });
}

test("subagents do not register a task naming tool or publish desktop status", () => {
  const state = fixture("session-status", true);
  assert.equal(state.tools.size, 0);
  assert.equal(state.handlers.size, 0);
  assert.deepEqual(state.effects, []);
});

test("session waits for wake-enabled jobs only after the parent settles", async () => {
  const state = fixture("session-status", false);
  const dispatch = (event) => state.handlers.get(event)({}, state.context);
  const jobs = (source, jobs, sessionId = "session") => state.listeners.get(`${source}:background-jobs`)({ sessionId, jobs });
  const child = { id: "child", wakesAgent: true };
  const build = { id: "build", wakesAgent: true };
  const server = { id: "server", wakesAgent: false };

  // The subagent extension can restore detached jobs before session-status starts.
  jobs("subagent", [child]);
  await dispatch("session_start");
  state.connect();
  assert.equal(state.latest().sessionStatus, "waiting");
  await dispatch("agent_start");
  jobs("process", [build, server]);
  assert.equal(state.latest().sessionStatus, "working");
  assert.equal(state.latest().state, "busy");
  await dispatch("agent_settled");
  assert.equal(state.latest().sessionStatus, "waiting");
  jobs("subagent", []);
  assert.equal(state.latest().sessionStatus, "waiting");
  jobs("process", [server]);
  assert.equal(state.latest().sessionStatus, "idle");
  jobs("subagent", [child], "other-session");
  assert.equal(state.latest().sessionStatus, "idle");
  await dispatch("session_shutdown");
  assert.equal(state.latest().type, "remove");
});

test("task naming uses the saved title and persists a repository override", async () => {
  const state = fixture("session-status", false, "git@github.com:owner/project.git\n");
  const start = () => state.handlers.get("session_start")({}, state.context);
  const name = (parameters) => state.tools.get("set_session_task").execute("call", parameters);
  await start();
  state.connect();
  assert.equal(state.latest().title, "Test session");
  assert.equal(state.latest().repository, "owner/project");
  assert.equal(state.tools.has("set_session_status"), false);
  await name({ title: "Fix sorting", repository: "other/project" });
  assert.equal(state.latest().title, "Fix sorting");
  assert.equal(state.latest().repository, "other/project");
  state.rename("Fix stable sorting");
  assert.equal(state.latest().title, "Fix stable sorting");
  await state.handlers.get("session_shutdown")();
  await start();
  state.connect();
  assert.equal(state.latest().repository, "other/project");
  await name({ title: "Update dependencies" });
  assert.equal(state.latest().repository, "owner/project");
  assert.equal(state.latest().sessionStatus, "idle");
});

test("without a Git remote, use Pi's launch directory instead of the session directory", async () => {
  const state = fixture("session-status", false);
  await state.handlers.get("session_start")({}, state.context);
  state.connect();
  assert.equal(state.latest().repository, "project");
  assert.equal(state.latest().cwd, "/project");
});
