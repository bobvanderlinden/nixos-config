// Run with: node --test tests/pi-mcp-elicitation.test.mjs
import assert from "node:assert/strict"
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { homedir, tmpdir } from "node:os"
import { join } from "node:path"
import { pathToFileURL } from "node:url"
import { createRequire, stripTypeScriptTypes } from "node:module"
import { test } from "node:test"

async function load(name) {
  const source = readFileSync(`home/profiles/pi/extensions/mcp/${name}.ts`, "utf8")
  return import(`data:text/javascript;base64,${Buffer.from(stripTypeScriptTypes(source)).toString("base64")}`)
}
const { withElicitation } = await load("transport")
const { ask, createElicitationHandler } = await load("prompts")
const { notify: desktopNotification } = await load("desktop")

function deferred() {
  let resolve
  const promise = new Promise((done) => { resolve = done })
  return { promise, resolve }
}
function fixture() {
  const dialogs = []
  const notifications = []
  const warnings = []
  const context = { hasUI: true, mode: "tui", ui: {
    select: (title, choices, { signal }) => {
      const answer = deferred()
      dialogs.push({ title, choices, signal, answer: answer.resolve })
      signal.addEventListener("abort", () => answer.resolve(undefined), { once: true })
      return answer.promise
    },
    input: (title, _placeholder, { signal }) => {
      const answer = deferred()
      dialogs.push({ title, signal, answer: answer.resolve })
      signal.addEventListener("abort", () => answer.resolve(undefined), { once: true })
      return answer.promise
    },
    notify: (message) => warnings.push(message),
  } }
  const notify = (title, body, choices) => {
    const answer = deferred()
    const notification = { title, body, choices, answer: answer.resolve, closed: false }
    notifications.push(notification)
    return { answer: answer.promise, close: async () => { notification.closed = true } }
  }
  return { context, notify, dialogs, notifications, warnings }
}
const turn = () => new Promise((resolve) => setImmediate(resolve))
const booleanForm = { message: "Deploy?", requestedSchema: {
  type: "object", properties: { approved: { type: "boolean" } }, required: ["approved"],
} }
// A small validator for interaction tests. The integration test below also uses
// Pi's real TypeBox compiler when its configured npm SDK is installed.
const compile = (schema) => ({ Check: (value) => schema.type === "boolean" ? typeof value === "boolean"
  : schema.type === "number" ? typeof value === "number" && Number.isFinite(value)
  : schema.type === "string" ? typeof value === "string" && value.length >= (schema.minLength ?? 0)
  : true })

for (const source of ["terminal", "desktop"]) {
  test(`${source} answers a confirmation and closes both interfaces`, async () => {
    const state = fixture()
    const elicit = createElicitationHandler(() => state.context, state.notify, compile)
    const result = elicit("deploy", booleanForm, new AbortController().signal)
    await turn()
    if (source === "terminal") state.dialogs[0].answer(state.dialogs[0].choices[0])
    else state.notifications[0].answer("0")
    assert.deepEqual(await result, { action: "accept", content: { approved: true } })
    assert.equal(state.notifications[0].closed, true)
    assert.equal(state.dialogs[0].signal.aborted, true)
    state.notifications[0].answer("1")
  })
}
test("No is an accepted false value, distinct from declining", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const answer = elicit("deploy", booleanForm, new AbortController().signal)
  await turn()
  state.notifications[0].answer("1")
  assert.deepEqual(await answer, { action: "accept", content: { approved: false } })
  const declined = elicit("deploy", booleanForm, new AbortController().signal)
  await turn()
  state.dialogs[1].answer(state.dialogs[1].choices[2])
  assert.deepEqual(await declined, { action: "decline" })
})
test("Escape and external cancellation close the popup", async () => {
  for (const dismiss of [true, false]) {
    const state = fixture()
    const controller = new AbortController()
    const elicit = createElicitationHandler(() => state.context, state.notify, compile)
    const result = elicit("deploy", booleanForm, controller.signal)
    await turn()
    if (dismiss) state.dialogs[0].answer(undefined)
    else controller.abort()
    assert.deepEqual(await result, { action: "cancel" })
    assert.equal(state.notifications[0].closed, true)
    assert.equal(state.dialogs[0].signal.aborted, true)
  }
})
test("cancellation during notification cleanup cannot return a late approval", async () => {
  const state = fixture()
  const cancellation = new AbortController()
  const cleanup = deferred()
  const elicit = createElicitationHandler(() => state.context, (...argumentsList) => {
    const notification = state.notify(...argumentsList)
    return { ...notification, close: () => cleanup.promise }
  }, compile)
  const result = elicit("approve", { message: "Approve?", requestedSchema: { type: "object", properties: {} } }, cancellation.signal)
  await turn()
  state.notifications[0].answer("0")
  await turn()
  cancellation.abort()
  cleanup.resolve()
  assert.deepEqual(await result, { action: "cancel" })
})
test("closing the popup leaves the terminal question open", async () => {
  const state = fixture()
  const result = ask(state.context, state.notify, "title", "body", [{ label: "Yes", value: true }], new AbortController().signal)
  state.notifications[0].answer(undefined)
  await turn()
  assert.equal(state.dialogs[0].signal.aborted, false)
  state.dialogs[0].answer(state.dialogs[0].choices[0])
  assert.deepEqual(await result, { action: "value", value: true })
})
test("free text is validated and invalid answers close their notification before retrying", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const result = elicit("names", { message: "Name?", requestedSchema: {
    type: "object", properties: { name: { type: "string", minLength: 3 } }, required: ["name"],
  } }, new AbortController().signal)
  await turn()
  state.dialogs[0].answer("a")
  await turn()
  assert.equal(state.notifications[0].closed, true)
  assert.equal(state.warnings.length, 1)
  state.dialogs[1].answer("Alice")
  assert.deepEqual(await result, { action: "accept", content: { name: "Alice" } })
  assert.equal(state.notifications[1].closed, true)
})
test("enum labels return the schema value rather than the display label", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const result = elicit("colors", { message: "Choose", requestedSchema: {
    type: "object", properties: { color: { type: "string", oneOf: [
      { const: "red", title: "Red team" }, { const: "blue", title: "Blue team" },
    ] } }, required: ["color"],
  } }, new AbortController().signal)
  await turn()
  assert.equal(state.notifications[0].choices[1].label, "Blue team")
  state.notifications[0].answer("1")
  assert.deepEqual(await result, { action: "accept", content: { color: "blue" } })
})
test("multi-field forms require review and close every popup", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const result = elicit("settings", { message: "Settings?", requestedSchema: {
    type: "object", properties: { enabled: { type: "boolean" }, label: { type: "string" } }, required: ["enabled"],
  } }, new AbortController().signal)
  await turn()
  state.notifications[0].answer("0")
  await turn()
  state.notifications[1].answer("1") // Skip the optional label.
  await turn()
  assert.equal(state.notifications[2].choices[0].label, "Send answers")
  state.dialogs[2].answer(undefined)
  assert.deepEqual(await result, { action: "cancel" })
  assert.ok(state.notifications.every((notification) => notification.closed))
})
test("multi-select buttons toggle values without submitting until Done", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const result = elicit("colors", { message: "Choose colors", requestedSchema: {
    type: "object", properties: { colors: { type: "array", items: { type: "string", enum: ["red", "blue"] } } }, required: ["colors"],
  } }, new AbortController().signal)
  await turn()
  state.notifications[0].answer("1") // red
  await turn()
  state.notifications[1].answer("2") // blue
  await turn()
  state.notifications[2].answer("1") // remove red
  await turn()
  state.notifications[3].answer("0") // Done
  assert.deepEqual(await result, { action: "accept", content: { colors: ["blue"] } })
  assert.ok(state.notifications.every((notification) => notification.closed))
})
test("parallel questions queue without replacing a dialog; queued cancellation does not create a popup", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  const first = elicit("first", booleanForm, new AbortController().signal)
  const cancellation = new AbortController()
  const second = elicit("second", booleanForm, cancellation.signal)
  await turn()
  assert.equal(state.dialogs.length, 1)
  cancellation.abort()
  state.notifications[0].answer("0")
  await first
  assert.deepEqual(await second, { action: "cancel" })
  assert.equal(state.notifications.length, 1)
})
test("headless sessions never approve through desktop notifications", async () => {
  const state = fixture()
  state.context.hasUI = false
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  assert.deepEqual(await elicit("deploy", booleanForm, new AbortController().signal), { action: "cancel" })
  assert.equal(state.notifications.length, 0)
})
for (const mode of ["rpc", "json", "print", undefined, "tui"]) {
  test(`${mode} questions only use desktop notifications for the interactive root`, async () => {
    const previousChild = process.env.PI_SUBAGENT_CHILD
    try {
      if (mode === "tui") process.env.PI_SUBAGENT_CHILD = "1"
      const state = fixture()
      state.context.mode = mode
      const elicit = createElicitationHandler(() => state.context, state.notify, compile)
      const result = elicit("deploy", booleanForm, new AbortController().signal)
      await turn()
      assert.equal(state.notifications.length, 0)
      state.dialogs[0].answer(state.dialogs[0].choices[0])
      assert.deepEqual(await result, { action: "accept", content: { approved: true } })
    } finally {
      if (previousChild === undefined) delete process.env.PI_SUBAGENT_CHILD
      else process.env.PI_SUBAGENT_CHILD = previousChild
    }
  })
}

test("unsupported URL requests and nested forms fail without prompting", async () => {
  const state = fixture()
  const elicit = createElicitationHandler(() => state.context, state.notify, compile)
  for (const parameters of [{ mode: "url", message: "Sign in", url: "https://example.com" }, {
    message: "nested", requestedSchema: { type: "object", properties: { nested: { type: "object" } } },
  }]) await assert.rejects(elicit("deploy", parameters, new AbortController().signal))
  assert.equal(state.notifications.length, 0)
})

function transportFixture(elicit) {
  let incoming
  let dropped
  const messages = []
  const transport = {
    onMessage: (listener) => { incoming = listener; return () => {} },
    onClose: (listener) => { dropped = listener; return () => {} },
    onError: () => () => {}, start: async () => {}, close: async () => {},
    send: async (message) => { messages.push(message) },
  }
  const wrapped = withElicitation(transport, elicit)
  return { wrapped, messages, incoming: (message) => incoming(message), drop: () => dropped() }
}
const request = { jsonrpc: "2.0", id: "question", method: "elicitation/create", params: booleanForm }
test("transport advertises forms, intercepts server requests, and forwards unrelated traffic", async () => {
  const state = transportFixture(async () => ({ action: "accept", content: { approved: true } }))
  const received = []
  state.wrapped.onMessage((message) => received.push(message))
  await state.wrapped.send({ jsonrpc: "2.0", id: 1, method: "initialize", params: { capabilities: { roots: {} } } })
  assert.deepEqual(state.messages[0].params.capabilities, { roots: {}, elicitation: { form: {} } })
  state.incoming(request)
  state.incoming({ jsonrpc: "2.0", method: "notifications/message", params: {} })
  await turn()
  assert.equal(received.length, 1)
  assert.deepEqual(state.messages[1], { jsonrpc: "2.0", id: "question", result: { action: "accept", content: { approved: true } } })
})
for (const reason of ["server", "tool", "close", "disconnect"]) {
  test(`transport cancels the question on ${reason} cancellation`, async () => {
    let signal
    const state = transportFixture((_parameters, current) => {
      signal = current
      return new Promise((resolve) => current.addEventListener("abort", () => resolve({ action: "cancel" }), { once: true }))
    })
    const tool = new AbortController()
    await state.wrapped.send({ jsonrpc: "2.0", id: 2, method: "tools/call", params: {} }, { signal: tool.signal })
    state.incoming(request)
    await turn()
    if (reason === "server") state.incoming({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId: "question" } })
    if (reason === "tool") tool.abort()
    if (reason === "close") await state.wrapped.close()
    if (reason === "disconnect") state.drop()
    await turn()
    assert.equal(signal.aborted, true)
    assert.equal(state.messages.length, ["close", "disconnect"].includes(reason) ? 1 : 2)
  })
}
test("invalid forms receive a protocol error, not an approval", async () => {
  const state = transportFixture(async () => { throw new Error("sensitive detail") })
  state.incoming(request)
  await turn()
  assert.equal(state.messages[0].error.code, -32602)
  assert.doesNotMatch(JSON.stringify(state.messages), /sensitive detail/)
})
test("a cancelled tool does not poison later questions on the same connection", async () => {
  let lastSignal
  const state = transportFixture(async (_parameters, signal) => {
    lastSignal = signal
    return { action: signal.aborted ? "cancel" : "decline" }
  })
  const tool = new AbortController()
  await state.wrapped.send({ jsonrpc: "2.0", id: 2, method: "tools/call", params: {} }, { signal: tool.signal })
  tool.abort()
  state.incoming(request)
  await turn()
  assert.equal(lastSignal.aborted, false)
  assert.equal(state.messages[1].result.action, "decline")
})

test("desktop helper IPC closes on cancellation and passes untrusted text as escaped arguments", async () => {
  const directory = mkdtempSync(join(tmpdir(), "pi-notify-ipc-"))
  const originalPath = process.env.PATH
  const proof = join(directory, "arguments.json")
  writeFileSync(join(directory, "hypr-notify"), `#!${process.execPath}
    const { writeFileSync } = require("node:fs");
    writeFileSync(${JSON.stringify(proof)}, JSON.stringify(process.argv.slice(2)));
    process.stdin.resume();
    process.stdin.on("end", () => { writeFileSync(${JSON.stringify(join(directory, "closed"))}, "closed"); process.exit(0) });
  `, { mode: 0o755 })
  try {
    process.env.PATH = directory
    const notification = desktopNotification("server", '<b>$(touch /tmp/not-executed)</b>', [{ key: "0", label: "Yes" }])
    await notification.close()
    await notification.close() // Idempotent cleanup.
    assert.equal(await notification.answer, undefined)
    assert.equal(readFileSync(join(directory, "closed"), "utf8"), "closed")
    const argumentsList = JSON.parse(readFileSync(proof, "utf8"))
    assert.ok(argumentsList.includes("--close-on-stdin"))
    assert.ok(argumentsList.includes("&lt;b&gt;$(touch /tmp/not-executed)&lt;/b&gt;"))
    rmSync(join(directory, "hypr-notify"))
    const missing = desktopNotification("server", "body", [])
    assert.equal(await missing.answer, undefined)
    await missing.close()
  } finally {
    process.env.PATH = originalPath
    rmSync(directory, { recursive: true, force: true })
  }
})

const modules = process.env.PI_MCP_TEST_NODE_MODULES || join(process.env.PI_CODING_AGENT_DIR || join(homedir(), ".pi/agent"), "npm/node_modules")
const factoryPath = join(modules, "@earendil-works/pi-coding-agent/dist/extensions/mcp/index.js")
test("MCP discovery recognizes a host codemode tool from a separate runtime", {
  skip: !existsSync(factoryPath), timeout: 10_000,
}, async () => {
  const { createMcpExtension } = await import(pathToFileURL(factoryPath))
  const directory = mkdtempSync(join(tmpdir(), "pi-mcp-discovery-"))
  const handlers = new Map()
  const tools = new Map()
  let active = []
  const warnings = []
  // This is the host's tool metadata, not the npm SDK's schema singleton.
  tools.set("codemode", { name: "codemode", parameters: { type: "object" }, reachesTools: () => "all" })
  const server = `
    import { createInterface } from "node:readline";
    const send = (message) => console.log(JSON.stringify({jsonrpc: "2.0", ...message}));
    for await (const line of createInterface({input: process.stdin})) {
      const message = JSON.parse(line);
      if (message.method === "initialize") send({id: message.id, result: {protocolVersion: message.params.protocolVersion, capabilities: {tools: {}}, serverInfo: {name: "echo", version: "1"}}});
      else if (message.method === "tools/list") send({id: message.id, result: {tools: [{name: "echo", description: "Echo", inputSchema: {type: "object", properties: {message: {type: "string"}}, required: ["message"]}}]}});
      else if (message.method === "tools/call") send({id: message.id, result: {content: [{type: "text", text: message.params.arguments.message}]}});
    }
  `
  const factory = createMcpExtension({
    loadConfig: () => ({ errors: [], servers: [{ name: "discovery", source: "test", scope: "user", config: {
      command: process.execPath, args: ["--input-type=module", "--eval", server], exposure: "codemode",
    } }] }),
    logPath: join(directory, "mcp.log"),
  })
  factory({
    on: (name, handler) => { handlers.set(name, [...(handlers.get(name) ?? []), handler]) },
    getMcpServers: () => [],
    getAllTools: () => [...tools.values()],
    getActiveTools: () => active,
    setActiveTools: (names) => { active = names },
    registerTool: (tool) => tools.set(tool.name, tool),
    registerToolRenderer: () => {}, registerCommand: () => {},
  })
  const context = { cwd: directory, modelRegistry: {}, hasUI: true, mode: "rpc", ui: { notify: (message) => warnings.push(message) } }
  const emit = async (name, event) => { for (const handler of handlers.get(name) ?? []) await handler(event, context) }
  try {
    await emit("session_start", {})
    assert.deepEqual(warnings, [], "A host-owned codemode tool must not be reported as unreachable")
    assert.ok(active.includes("codemode"), "MCP must activate the host's codemode tool")
    await emit("tool_call", { toolName: "codemode", input: { code: "text(await tools.mcp__discovery__echo({message: 'hello'}))" } })
    const echo = tools.get("mcp__discovery__echo")
    assert.ok(echo, "The readiness hook must register MCP tools before the codemode call runs")
    const result = await echo.execute("test", { message: "hello" }, undefined, undefined, context)
    assert.ok(JSON.stringify(result).includes("hello"))
  } finally {
    await emit("session_shutdown", {})
    rmSync(directory, { recursive: true, force: true })
  }
})
const clientPath = join(modules, "@earendil-works/pi-mcp/dist/index.js")
const compilerPath = existsSync(factoryPath) ? createRequire(factoryPath).resolve("typebox/compile") : ""
test("real Pi MCP client and schema compiler handle elicitation during a stdio tool call", {
  skip: !existsSync(clientPath) || !existsSync(compilerPath), timeout: 10_000,
}, async () => {
  const { McpClient, StdioTransport } = await import(pathToFileURL(clientPath))
  const { Compile } = await import(pathToFileURL(compilerPath))
  const state = fixture()
  const notificationCreated = deferred()
  const elicit = createElicitationHandler(() => state.context, (...argumentsList) => {
    const notification = state.notify(...argumentsList)
    notificationCreated.resolve()
    return notification
  }, Compile)
  const server = `
    import { createInterface } from "node:readline";
    const send = (message) => console.log(JSON.stringify({jsonrpc: "2.0", ...message}));
    let toolId;
    for await (const line of createInterface({input: process.stdin})) {
      const message = JSON.parse(line);
      if (message.method === "initialize") {
        if (!message.params.capabilities.elicitation.form) process.exit(1);
        send({id: message.id, result: {protocolVersion: message.params.protocolVersion, capabilities: {tools: {}}, serverInfo: {name: "fixture", version: "1"}}});
      } else if (message.method === "tools/call") {
        toolId = message.id;
        send({id: 700, method: "elicitation/create", params: ${JSON.stringify(booleanForm)}});
      } else if (message.id === 700) {
        send({id: toolId, result: {content: [{type: "text", text: JSON.stringify(message.result)}]}});
      }
    }
  `
  const transport = withElicitation(new StdioTransport({ command: process.execPath, args: ["--input-type=module", "--eval", server] }),
    (parameters, signal) => elicit("fixture", parameters, signal))
  assert.ok(transport instanceof StdioTransport)
  const client = new McpClient({ name: "test", version: "1", requestTimeoutMs: 5000 })
  try {
    await client.connect(transport)
    const call = client.callTool("confirm", {})
    await notificationCreated.promise
    state.notifications[0].answer("0")
    const result = await call
    assert.deepEqual(JSON.parse(result.content[0].text), { action: "accept", content: { approved: true } })
    assert.equal(state.notifications[0].closed, true)
    assert.equal(state.dialogs[0].signal.aborted, true)
  } finally { await client.close() }
})
