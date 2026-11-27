// Run with: node --test tests/pi-subagent.test.mjs
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { test } from "node:test";
import { discoverAgents, parseFrontmatter } from "../home/profiles/pi/extensions/subagent/agents.mjs";
import { acquireWorker, childEnvironment, enqueue, initializeTask, notify, processIdentity, readJson, taskState, workerAlive } from "../home/profiles/pi/extensions/subagent/store.mjs";

const extension = resolve("home/profiles/pi/extensions/subagent");
const fakePi = `#!${process.execPath}
import { spawn } from 'node:child_process';
import { writeFileSync } from 'node:fs';
let buffer = '';
let model = { provider: 'test', id: 'exact-model' };
let thinkingLevel = 'medium';
let isStreaming = false;
const send = record => process.stdout.write(JSON.stringify(record) + '\\n');
process.stdin.setEncoding('utf8').on('data', chunk => {
  buffer += chunk;
  let newline;
  while ((newline = buffer.indexOf('\\n')) >= 0) {
    const request = JSON.parse(buffer.slice(0, newline));
    buffer = buffer.slice(newline + 1);
    let data;
    if (request.type === 'get_available_models') data = { models: [model] };
    if (request.type === 'set_model') model = { provider: request.provider, id: request.modelId };
    if (request.type === 'get_available_thinking_levels') data = { levels: ['off', 'low', 'medium', 'high'] };
    if (request.type === 'set_thinking_level') thinkingLevel = request.level;
    if (request.type === 'get_state') data = { model, thinkingLevel, isStreaming, sessionId: 'child-session', sessionFile: process.cwd() + '/fake-session.jsonl' };
    if (request.type === 'prompt') data = { disposition: 'started' };
    send({ type: 'response', id: request.id, success: true, data });
    if (request.type !== 'prompt') continue;
    writeFileSync(process.cwd() + '/child-observed.json', JSON.stringify({ args: process.argv, environment: process.env, prompt: request.message, mode: request.streamingBehavior }));
    send({ type: 'agent_start' });
    isStreaming = true;
    if (request.message === 'hold') {
      const descendant = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' });
      writeFileSync(process.cwd() + '/descendant.pid', String(descendant.pid));
      continue;
    }
    send({ type: 'agent_end', willRetry: true });
    setTimeout(() => {
      send({ type: 'message_end', message: { role: 'assistant', stopReason: request.message === 'fail' ? 'error' : 'stop', errorMessage: 'provider failed', content: [{ type: 'text', text: 'answer: ' + request.message + '\\u2028separator' }] } });
      isStreaming = false;
      send({ type: 'agent_settled', aborted: false });
    }, 80);
  }
});
`;

async function waitFor(predicate, description = "condition") {
  const deadline = Date.now() + 8000;
  while (Date.now() < deadline) {
    const value = predicate();
    if (value) return value;
    await new Promise(resolve => setTimeout(resolve, 25));
  }
  throw new Error(`Timed out waiting for ${description}`);
}

function fixture(overrides = {}) {
  const root = mkdtempSync(join(tmpdir(), "pi-subagent-test-"));
  const cwd = join(root, "source");
  const destination = join(root, "worktree");
  mkdirSync(cwd);
  mkdirSync(destination);
  const executable = join(root, "fake-pi.mjs");
  writeFileSync(executable, fakePi, { mode: 0o700 });
  const worktreeExecutable = join(root, "fake-worktree.mjs");
  writeFileSync(worktreeExecutable, `#!${process.execPath}\nimport { writeFileSync } from 'node:fs';\nwriteFileSync(${JSON.stringify(join(root, "worktree-args.json"))}, JSON.stringify(process.argv.slice(2)));\nconsole.log(${JSON.stringify(destination)});\n`, { mode: 0o700 });
  const directory = join(root, "task");
  const launch = {
    id: "test-task", name: "Test worker", cwd, executable, worktreeExecutable,
    provider: "test", model: "exact-model", thinking: "medium", worktree: false,
    extensionPath: join(extension, "index.ts"), direnvExtension: resolve(extension, "..", "direnv.ts"),
    timeoutSeconds: 30, idleTimeoutMs: 10000, ...overrides,
  };
  initializeTask(directory, launch);
  let worker;
  const start = () => {
    assert.equal(acquireWorker(directory), true);
    worker = spawn(process.execPath, [join(extension, "worker.mjs"), directory], { stdio: ["ignore", "pipe", "pipe"] });
    let errors = "";
    worker.stderr.on("data", chunk => { errors += chunk; });
    worker.on("exit", code => { if (code && errors) console.error(errors); });
    return worker;
  };
  const clean = async () => {
    if (worker && worker.exitCode === null && worker.signalCode === null) {
      enqueue(directory, { action: "stop" });
      await once(worker, "exit");
    }
    rmSync(root, { recursive: true, force: true });
  };
  return { root, cwd, destination, directory, launch, start, clean };
}

test("inherits environment by default, with overrides and removals", () => {
  assert.deepEqual(childEnvironment({ environment: { REMOVE: null, ADD: "new" } }, { HYPR_TEST: "desktop", REMOVE: "old" }), { HYPR_TEST: "desktop", ADD: "new" });
  assert.deepEqual(childEnvironment({ inheritEnvironment: false, environment: { ONLY: "value" } }, { HYPR_TEST: "desktop" }), { ONLY: "value" });
});

test("worker completes only on settlement, retains Unicode, and accepts follow-ups", async () => {
  const context = fixture({ environment: { SUBAGENT_TEST: "override" } });
  try {
    enqueue(context.directory, { action: "message", text: "first", mode: "followUp" });
    context.start();
    await waitFor(() => existsSync(join(context.cwd, "child-observed.json")));
    assert.equal(taskState(context.directory).status, "running");
    await waitFor(() => taskState(context.directory).status === "completed");
    assert.equal(readFileSync(join(context.directory, "result.txt"), "utf8"), "answer: first\u2028separator");
    const observed = readJson(join(context.cwd, "child-observed.json"));
    assert.equal(observed.environment.SUBAGENT_TEST, "override");
    assert.equal(observed.environment.PI_LOCAL_SUBAGENT_TASK, context.directory);
    assert.equal(observed.args.includes("--mode"), true);
    assert.equal(statSync(join(context.directory, "launch.json")).mode & 0o777, 0o600);
    enqueue(context.directory, { action: "message", text: "follow-up", mode: "steer" });
    await waitFor(() => readFileSync(join(context.directory, "result.txt"), "utf8").includes("follow-up"));
    await waitFor(() => taskState(context.directory).status === "completed");
    assert.equal(readJson(join(context.cwd, "child-observed.json")).mode, "steer");
  } finally { await context.clean(); }
});

test("worktree owns target and allocation, and cancellation stops descendants", async () => {
  const context = fixture({ worktree: "https://github.com/example/project/pull/12" });
  try {
    enqueue(context.directory, { action: "message", text: "hold" });
    const worker = context.start();
    await waitFor(() => existsSync(join(context.destination, "descendant.pid")));
    assert.deepEqual(readJson(join(context.root, "worktree-args.json")), [context.launch.worktree]);
    assert.equal(taskState(context.directory).worktreePath, context.destination);
    const descendant = Number(readFileSync(join(context.destination, "descendant.pid"), "utf8"));
    assert.ok(processIdentity(descendant));
    enqueue(context.directory, { action: "stop" });
    await once(worker, "exit");
    assert.equal(taskState(context.directory).status, "cancelled");
    await waitFor(() => !processIdentity(descendant), "descendant termination");
    assert.ok(existsSync(context.destination));
  } finally { await context.clean(); }
});

for (const scenario of ["missing-model", "unsupported-thinking", "provider-error"]) {
  test(`worker reports ${scenario} without substituting settings`, async () => {
    const context = fixture(scenario === "missing-model" ? { model: "missing" } : scenario === "unsupported-thinking" ? { thinking: "max" } : {});
    try {
      enqueue(context.directory, { action: "message", text: "fail" });
      context.start();
      await waitFor(() => taskState(context.directory).status === "failed");
      assert.match(taskState(context.directory).error, scenario === "missing-model" ? /unavailable/ : scenario === "unsupported-thinking" ? /unsupported/ : /provider failed/);
      assert.ok(readdirSync(join(context.directory, "notifications")).length > 0);
      assert.equal(readdirSync(join(context.directory, "inbox")).length, 0, "failed startup must not replay the initial prompt");
    } finally { await context.clean(); }
  });
}

test("completed work stays completed when its runtime deadline passes while idle", async () => {
  const context = fixture({ timeoutSeconds: 1, idleTimeoutMs: 1400 });
  try {
    enqueue(context.directory, { action: "message", text: "first" });
    const worker = context.start();
    await once(worker, "exit");
    assert.equal(taskState(context.directory).status, "completed");
    assert.equal(taskState(context.directory).workerStopped, true);
    const notifications = readdirSync(join(context.directory, "notifications")).map(name => readJson(join(context.directory, "notifications", name)));
    assert.deepEqual(notifications.map(notification => notification.kind), ["completed"]);
  } finally { await context.clean(); }
});

test("a follow-up after an idle period receives a fresh runtime deadline", async () => {
  const context = fixture({ timeoutSeconds: 1, idleTimeoutMs: 5000 });
  try {
    const startedAt = Date.now();
    enqueue(context.directory, { action: "message", text: "first" });
    const worker = context.start();
    await waitFor(() => taskState(context.directory).status === "completed");
    await waitFor(() => Date.now() - startedAt > 1300, "original deadline to pass");
    assert.equal(taskState(context.directory).status, "completed");
    const followUpAt = Date.now();
    enqueue(context.directory, { action: "message", text: "hold" });
    await waitFor(() => existsSync(join(context.cwd, "descendant.pid")));
    await waitFor(() => Date.now() - followUpAt > 500, "follow-up to remain active");
    assert.equal(taskState(context.directory).status, "running");
    await once(worker, "exit");
    assert.equal(taskState(context.directory).status, "failed");
    assert.match(taskState(context.directory).error, /runtime deadline/);
    const descendant = Number(readFileSync(join(context.cwd, "descendant.pid"), "utf8"));
    await waitFor(() => !processIdentity(descendant));
  } finally { await context.clean(); }
});

test("a stopped idle worker resumes the recorded child session", async () => {
  const context = fixture({ idleTimeoutMs: 100 });
  try {
    enqueue(context.directory, { action: "message", text: "first" });
    const worker = context.start();
    await once(worker, "exit");
    assert.equal(taskState(context.directory).status, "completed");
    assert.equal(workerAlive(context.directory), false);
    enqueue(context.directory, { action: "message", text: "resumed" });
    context.start();
    await waitFor(() => readFileSync(join(context.directory, "result.txt"), "utf8").includes("resumed"));
    const observed = readJson(join(context.cwd, "child-observed.json"));
    assert.equal(observed.args.includes("--session"), true);
    assert.equal(observed.args.includes(join(context.cwd, "fake-session.jsonl")), true);
  } finally { await context.clean(); }
});

const source = readFileSync(join(extension, "index.ts"), "utf8");
const javascript = stripTypeScriptTypes(source)
  .replace('import { Type } from "typebox";', 'const Type = new Proxy({}, { get: () => () => ({}) });')
  .replace('from "./store.mjs"', `from ${JSON.stringify(pathToFileURL(join(extension, "store.mjs")).href)}`)
  .replace('from "./agents.mjs"', `from ${JSON.stringify(pathToFileURL(join(extension, "agents.mjs")).href)}`)
  .replaceAll("import.meta.url", JSON.stringify(pathToFileURL(join(extension, "index.ts")).href));
const { default: register } = await import(`data:text/javascript;base64,${Buffer.from(javascript).toString("base64")}`);

function extensionFixture() {
  const tools = new Map();
  const handlers = new Map();
  const messages = [];
  const events = [];
  register({ registerTool: tool => tools.set(tool.name, tool), registerCommand: () => {}, on: (event, handler) => handlers.set(event, handler), sendMessage: (message, options) => messages.push({ message, options }), getThinkingLevel: () => "medium", events: { emit: (name, data) => events.push({ name, data }) } });
  return { tools, handlers, messages, events };
}

test("parent tool is registered immediately, with no activation tool", () => {
  const context = extensionFixture();
  assert.deepEqual([...context.tools.keys()], ["subagent"]);
});

test("parent reconnects after reload, delivers child messages, and enforces capacity", async () => {
  const fixtureState = fixture();
  const previousEnvironment = { ...process.env };
  let registered;
  let taskDirectory;
  try {
    const configDirectory = join(fixtureState.root, "config");
    mkdirSync(join(configDirectory, "extensions"), { recursive: true });
    symlinkSync(extension, join(configDirectory, "extensions", "subagent"));
    symlinkSync(resolve(extension, "..", "direnv.ts"), join(configDirectory, "extensions", "direnv.ts"));
    process.env.PI_CODING_AGENT_DIR = configDirectory;
    process.env.XDG_STATE_HOME = fixtureState.root;
    writeFileSync(join(configDirectory, "subagent.json"), JSON.stringify({ executable: fixtureState.launch.executable, nodeExecutable: process.execPath, maxConcurrent: 1 }));
    const context = { cwd: fixtureState.cwd, model: { provider: "test", id: "exact-model" }, modelRegistry: { find: () => ({}) }, sessionManager: { getSessionId: () => "parent-session" }, hasUI: false, ui: { setStatus: () => {} } };
    registered = extensionFixture();
    await registered.handlers.get("session_start")({}, context);
    const call = async parameters => JSON.parse((await registered.tools.get("subagent").execute("call", parameters, undefined, undefined, context)).content[0].text);
    const launched = await call({ action: "launch", name: "Investigate", task: "hold" });
    taskDirectory = launched.directory;
    assert.deepEqual(registered.events.at(-1), {
      name: "subagent:background-jobs",
      data: { sessionId: "parent-session", jobs: [{ id: launched.id, wakesAgent: true }] },
    });
    const launchSettings = readJson(join(taskDirectory, "launch.json"));
    assert.equal(launchSettings.extensionPath, join(configDirectory, "extensions", "subagent", "index.ts"));
    assert.equal(launchSettings.direnvExtension, join(configDirectory, "extensions", "direnv.ts"));
    await waitFor(() => existsSync(join(fixtureState.cwd, "descendant.pid")));
    await assert.rejects(call({ task: "hello" }), /concurrency limit/);
    await registered.handlers.get("session_shutdown")({});
    assert.equal(workerAlive(taskDirectory), true);
    notify(taskDirectory, "question", "Can I run the tests?");
    registered = extensionFixture();
    await registered.handlers.get("session_start")({}, context);
    assert.deepEqual(registered.events.at(-1).data.jobs, [{ id: launched.id, wakesAgent: true }]);
    await waitFor(() => registered.messages.some(entry => entry.message.content.includes("Can I run the tests?")));
    const delivered = registered.messages.find(entry => entry.message.content.includes("Can I run the tests?"));
    assert.equal(delivered.options.triggerTurn, true);
    assert.equal(delivered.options.deliverAs, "followUp");
    const status = await call({ action: "status", id: launched.id });
    assert.equal(status.status, "running");
    await assert.rejects(call({ action: "status", id: "../outside" }), /valid task ID/);
    await call({ action: "message", id: launched.id, text: "reply", mode: "steer" });
    await waitFor(() => existsSync(join(taskDirectory, "result.txt")));
    const answer = await call({ action: "result", id: launched.id });
    assert.match(answer.answer.text, /answer: reply/);
    await call({ action: "stop", id: launched.id });
    await waitFor(() => taskState(taskDirectory).status === "cancelled" && !workerAlive(taskDirectory));
    await waitFor(() => registered.events.at(-1)?.data.jobs.length === 0);
  } finally {
    if (registered) await registered.handlers.get("session_shutdown")({});
    if (taskDirectory && workerAlive(taskDirectory)) {
      enqueue(taskDirectory, { action: "stop" });
      await waitFor(() => !workerAlive(taskDirectory));
    }
    for (const key of Object.keys(process.env)) {
      if (!(key in previousEnvironment)) delete process.env[key];
    }
    Object.assign(process.env, previousEnvironment);
    await fixtureState.clean();
  }
});

test("children can report and ask questions but cannot launch nested agents", async () => {
  const context = fixture();
  const previous = process.env.PI_LOCAL_SUBAGENT_TASK;
  try {
    process.env.PI_LOCAL_SUBAGENT_TASK = context.directory;
    const registered = extensionFixture();
    assert.deepEqual([...registered.tools.keys()], ["subagent_message"]);
    await registered.tools.get("subagent_message").execute("question", { kind: "question", text: "Which test should I run?" });
    const notifications = readdirSync(join(context.directory, "notifications"));
    const notification = readJson(join(context.directory, "notifications", notifications[0]));
    assert.equal(notification.kind, "question");
    assert.equal(notification.text, "Which test should I run?");
  } finally {
    if (previous === undefined) delete process.env.PI_LOCAL_SUBAGENT_TASK;
    else process.env.PI_LOCAL_SUBAGENT_TASK = previous;
    await context.clean();
  }
});

function writeAgent(directory, name, frontmatter, body = "") {
  mkdirSync(directory, { recursive: true });
  writeFileSync(join(directory, `${name}.md`), `---\nname: ${name}\n${frontmatter}\n---\n${body}`);
}

test("agent frontmatter supports inline and block tool lists", () => {
  assert.deepEqual(parseFrontmatter("---\nname: scout\ndescription: \"Recon: fast\"\ntools: [read, 'grep']\n---\nBody\n"), { frontmatter: { name: "scout", description: "Recon: fast", tools: ["read", "grep"] }, body: "Body\n" });
  assert.deepEqual(parseFrontmatter("---\ntools:\n  - read\n  - bash\nmodel: x\n---\n").frontmatter, { tools: ["read", "bash"], model: "x" });
});

test("project agents come from cwd and its parents up to home, nearest first, even for a missing cwd, and only from cwd outside home", () => {
  const root = mkdtempSync(join(tmpdir(), "pi-subagent-agents-"));
  try {
    const user = join(root, "user-agents");
    const home = join(root, "home");
    const project = join(home, "projects", "project");
    writeAgent(user, "scout", "description: user scout");
    writeAgent(user, "reviewer", "description: user reviewer");
    writeAgent(join(root, ".pi", "agents"), "outside", "description: above home");
    writeAgent(join(home, ".pi", "agents"), "planner", "description: home planner");
    writeAgent(join(home, ".pi", "agents"), "scout", "description: home scout");
    writeAgent(join(project, ".pi", "agents"), "scout", "description: project scout\ntools: read, bash");
    const missing = join(project, "does", "not", "exist");
    const discovered = discoverAgents({ cwd: missing, userDirectory: user, home });
    assert.deepEqual(Object.fromEntries(discovered.agents.map(agent => [agent.name, agent.description])), { scout: "project scout", reviewer: "user reviewer", planner: "home planner" });
    assert.deepEqual(discovered.projectDirectories, [join(project, ".pi", "agents"), join(home, ".pi", "agents")]);
    writeAgent(join(root, "elsewhere", ".pi", "agents"), "elsewhere", "description: outside home");
    const outside = discoverAgents({ cwd: join(root, "elsewhere"), userDirectory: user, home });
    assert.deepEqual(outside.projectDirectories, [join(root, "elsewhere", ".pi", "agents")], "outside home, parents are not read");
    assert.deepEqual(discoverAgents({ cwd: join(root, "elsewhere", "child"), userDirectory: user, home }).projectDirectories, []);
    assert.deepEqual(discoverAgents({ cwd: `${home}-other`, userDirectory: user, home }).projectDirectories, [], "a sibling sharing the home prefix is outside home");
  } finally { rmSync(root, { recursive: true, force: true }); }
});

test("launching with an agent applies its model, tools, and system prompt", async () => {
  const fixtureState = fixture();
  const previousEnvironment = { ...process.env };
  let registered;
  let taskDirectory;
  try {
    const configDirectory = join(fixtureState.root, "config");
    writeAgent(join(configDirectory, "agents"), "scout", "description: Recon\nmodel: exact-model\ntools: read, grep", "Only report findings.\n");
    writeAgent(join(fixtureState.cwd, ".pi", "agents"), "local", "description: Project agent\nmodel: missing-model");
    process.env.PI_CODING_AGENT_DIR = configDirectory;
    process.env.XDG_STATE_HOME = fixtureState.root;
    writeFileSync(join(configDirectory, "subagent.json"), JSON.stringify({ executable: fixtureState.launch.executable, nodeExecutable: process.execPath }));
    const context = {
      cwd: fixtureState.cwd, model: { provider: "parent", id: "parent-model" },
      modelRegistry: { find: (provider, id) => provider === "test" || id === "parent-model", getAvailable: async () => [{ provider: "test", id: "exact-model" }] },
      sessionManager: { getSessionId: () => "agent-session" }, hasUI: false, ui: { setStatus: () => {} },
    };
    registered = extensionFixture();
    await registered.handlers.get("session_start")({}, context);
    const call = async parameters => JSON.parse((await registered.tools.get("subagent").execute("call", parameters, undefined, undefined, context)).content[0].text);
    await assert.rejects(call({ agent: "absent", task: "hello" }), /Unknown agent "absent".*scout \(user\).*local \(project\)/);
    await assert.rejects(call({ agent: "local", task: "hello" }), /Unknown model: missing-model/);
    const launched = await call({ agent: "scout", task: "Find the auth code" });
    taskDirectory = launched.directory;
    const launch = readJson(join(taskDirectory, "launch.json"));
    assert.equal(launch.name, "scout");
    assert.equal(launch.thinking, undefined);
    assert.deepEqual([launch.provider, launch.model], ["test", "exact-model"]);
    await waitFor(() => taskState(taskDirectory).status === "completed");
    const observed = readJson(join(fixtureState.cwd, "child-observed.json"));
    assert.equal(observed.args[observed.args.indexOf("--tools") + 1], "read,grep,subagent_message");
    const promptPath = observed.args[observed.args.indexOf("--append-system-prompt") + 1];
    assert.equal(readFileSync(promptPath, "utf8"), "Only report findings.\n");
    assert.equal(taskState(taskDirectory).agent, "scout");
    assert.equal(taskState(taskDirectory).thinking, "medium");
    await call({ action: "stop", id: launched.id });
    await waitFor(() => !workerAlive(taskDirectory));
  } finally {
    if (registered) await registered.handlers.get("session_shutdown")({});
    if (taskDirectory && workerAlive(taskDirectory)) {
      enqueue(taskDirectory, { action: "stop" });
      await waitFor(() => !workerAlive(taskDirectory));
    }
    for (const key of Object.keys(process.env)) {
      if (!(key in previousEnvironment)) delete process.env[key];
    }
    Object.assign(process.env, previousEnvironment);
    await fixtureState.clean();
  }
});
