import { spawn } from "node:child_process";
import { once } from "node:events";
import { appendFileSync, existsSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { childEnvironment, notify, processIdentity, readJson, recordMessage, rejectInbox, writeJson } from "./store.mjs";

const directory = process.argv[2];
const launch = readJson(join(directory, "launch.json"));
let state = readJson(join(directory, "state.json"));
let activeProcess;
let ready = false;
let closing = false;
let processingInbox = false;
let lastActivity = Date.now();
let latestAssistant;
let pendingPrompts = 0;
let settledRecord;
let outputBuffer = "";
let commandSequence = 0;
let deadline;
const requests = new Map();
const logPath = join(directory, "events.jsonl");
const environment = { ...childEnvironment(launch), PI_LOCAL_SUBAGENT_TASK: directory };

writeJson(join(directory, "worker.lock", "owner.json"), { pid: process.pid, identity: processIdentity(process.pid) });

function update(changes) {
  state = { ...state, ...changes, updatedAt: new Date().toISOString() };
  writeJson(join(directory, "state.json"), state);
}

function log(record) {
  appendFileSync(logPath, `${JSON.stringify(record)}\n`, { mode: 0o600 });
}

function clearDeadline() {
  clearTimeout(deadline);
  deadline = undefined;
}

function startDeadline() {
  // Steering and retries must not extend the deadline of work already running.
  if (deadline) return;
  deadline = setTimeout(() => {
    deadline = undefined;
    if (["starting", "running"].includes(state.status)) {
      void finish("failed", "Subagent exceeded its runtime deadline. Session and changes are preserved.");
    }
  }, (launch.timeoutSeconds || 3600) * 1000);
}

function descendants(processId) {
  const identities = new Map();
  const parents = new Map();
  for (const entry of readdirSync("/proc")) {
    if (!/^\d+$/.test(entry)) continue;
    try {
      const fields = readFileSync(`/proc/${entry}/stat`, "utf8").split(") ").slice(1).join(") ").split(" ");
      parents.set(Number(entry), Number(fields[1]));
    } catch { /* Processes may exit while /proc is being read. */ }
  }
  const collect = parent => {
    for (const [child, recordedParent] of parents) {
      if (recordedParent === parent && !identities.has(child)) {
        identities.set(child, processIdentity(child));
        collect(child);
      }
    }
  };
  collect(processId);
  identities.set(processId, processIdentity(processId));
  return identities;
}

async function terminateChild() {
  const child = activeProcess;
  if (!child?.pid) return;
  const identities = descendants(child.pid);
  const signalTree = signal => {
    for (const [processId, identity] of identities) {
      if (!identity || processIdentity(processId) !== identity) continue;
      try { process.kill(processId, signal); } catch { /* Already exited. */ }
    }
    // Include children still in the original group, even if their parent exited.
    try { process.kill(-child.pid, signal); } catch { /* Group already exited. */ }
  };
  signalTree("SIGTERM");
  await new Promise(resolve => setTimeout(resolve, 1000));
  signalTree("SIGKILL");
}

async function finish(status, error, announce = true) {
  if (closing) return;
  closing = true;
  ready = false;
  clearInterval(inboxTimer);
  clearDeadline();
  if (status !== "completed") rejectInbox(directory, error || `Subagent ${status}`);
  await terminateChild();
  update({ status, error, workerStopped: true });
  if (announce) notify(directory, status, error || `Subagent ${status}.`);
  rmSync(join(directory, "worker.lock"), { recursive: true, force: true });
  process.exit(status === "failed" ? 1 : 0);
}

function command(type, fields = {}) {
  if (!activeProcess?.stdin?.writable) return Promise.reject(new Error("Child input is closed"));
  const id = `command-${++commandSequence}`;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      requests.delete(id);
      reject(new Error(`Pi did not acknowledge ${type} within 30 seconds`));
    }, 30000);
    requests.set(id, { resolve, reject, timer });
    activeProcess.stdin.write(`${JSON.stringify({ id, type, ...fields })}\n`, error => {
      if (!error) return;
      const request = requests.get(id);
      if (!request) return;
      clearTimeout(request.timer);
      requests.delete(id);
      reject(error);
    });
  });
}

function handleRecord(record) {
  log(record);
  if (record.type === "response") {
    const request = requests.get(record.id);
    if (request) {
      requests.delete(record.id);
      clearTimeout(request.timer);
      if (record.success) request.resolve(record.data);
      else request.reject(new Error(record.error || "Pi command failed"));
    }
  }
  if (record.type === "message_end" && record.message?.role === "assistant") {
    latestAssistant = record.message;
    const text = (record.message.content || []).filter(part => part.type === "text").map(part => part.text).join("\n");
    writeFileSync(join(directory, "result.txt"), text, { mode: 0o600 });
  }
  if (record.type === "agent_start") {
    startDeadline();
    settledRecord = undefined;
    update({ status: "running" });
  }
  if (record.type === "agent_settled") {
    settledRecord = record;
    settle();
  }
  if (record.type === "extension_ui_request" && ["select", "confirm", "input", "editor"].includes(record.method)) {
    // Never approve a permission dialog on the child's behalf.
    activeProcess.stdin.write(`${JSON.stringify({ type: "extension_ui_response", id: record.id, cancelled: true, confirmed: false })}\n`);
    notify(directory, "question", `Child interaction was cancelled: ${record.title || record.method}. Send instructions with subagent action=message.`);
  }
}

function settle() {
  if (!settledRecord || pendingPrompts > 0 || closing) return;
  const record = settledRecord;
  settledRecord = undefined;
  lastActivity = Date.now();
  const failed = latestAssistant?.stopReason === "error";
  const status = record.aborted ? "cancelled" : failed ? "failed" : "completed";
  update({ status, error: failed ? latestAssistant.errorMessage || "Model request failed" : undefined });
  clearDeadline();
  notify(directory, status, `${launch.name}: ${status}. Result: ${join(directory, "result.txt")}`);
}

async function sendPrompt(message, mode = "followUp", messageId) {
  lastActivity = Date.now();
  const previousStatus = state.status;
  startDeadline();
  if (!["starting", "running"].includes(previousStatus)) latestAssistant = undefined;
  update({ status: "running", error: undefined });
  pendingPrompts++;
  try {
    const response = await command("prompt", { message, streamingBehavior: mode });
    recordMessage(directory, { sender: "parent", id: messageId, text: message, disposition: response?.disposition });
    if (response?.disposition === "handled") update({ status: previousStatus === "starting" ? "completed" : previousStatus });
  } catch (error) {
    update({ status: previousStatus, error: error.message });
    throw error;
  } finally {
    pendingPrompts--;
    settle();
    if (!["starting", "running"].includes(state.status)) clearDeadline();
  }
}

async function processInbox() {
  if (closing || processingInbox) return;
  processingInbox = true;
  try {
    for (const name of readdirSync(join(directory, "inbox")).filter(name => name.endsWith(".json")).sort()) {
      const path = join(directory, "inbox", name);
      const message = readJson(path);
      if (message.action === "stop") {
        recordMessage(directory, { sender: "parent", text: "Stop requested", id: message.id });
        renameSync(path, join(directory, "delivered", name));
        await finish("cancelled");
        return;
      }
      if (!ready) continue;
      try {
        await sendPrompt(message.text, message.mode, message.id);
      } catch (error) {
        notify(directory, "delivery_failed", `Message ${message.id}: ${error.message}`);
        recordMessage(directory, { sender: "parent", id: message.id, error: error.message });
      }
      renameSync(path, join(directory, "delivered", name));
    }
    if (ready && !["starting", "running"].includes(state.status) && Date.now() - lastActivity > (launch.idleTimeoutMs || 300000)) {
      // Keep completed sessions available briefly for low-latency follow-ups.
      // The parent can restart this worker with the same session afterward.
      await finish(state.status, state.error, false);
    }
  } catch (error) {
    await finish("failed", error.message);
  } finally {
    processingInbox = false;
  }
}

const inboxTimer = setInterval(() => { void processInbox(); }, 150);
startDeadline();
for (const signal of ["SIGTERM", "SIGINT"]) process.on(signal, () => { void finish("interrupted", `Worker received ${signal}`); });
process.on("uncaughtException", error => { void finish("failed", error.message); });
process.on("unhandledRejection", error => { void finish("failed", String(error)); });

async function createWorktree() {
  return new Promise((resolve, reject) => {
    const child = spawn(launch.worktreeExecutable, [launch.worktree === true ? launch.cwd : launch.worktree], {
      cwd: launch.cwd, env: environment, detached: true, stdio: ["ignore", "pipe", "pipe"],
    });
    activeProcess = child;
    child.once("spawn", () => update({ childPid: child.pid, childIdentity: processIdentity(child.pid) }));
    let output = "";
    child.stdout.setEncoding("utf8").on("data", chunk => { output += chunk; });
    child.stderr.on("data", chunk => appendFileSync(join(directory, "stderr.log"), chunk, { mode: 0o600 }));
    child.on("error", reject);
    child.on("close", code => {
      activeProcess = undefined;
      if (!closing) update({ childPid: null, childIdentity: null });
      if (code !== 0) reject(new Error(`worktree failed (${code}). See ${join(directory, "stderr.log")}`));
      else {
        const destination = output.trim();
        if (!destination.startsWith("/") || destination.includes("\n") || !existsSync(destination)) reject(new Error("worktree did not return an existing absolute directory"));
        else resolve(destination);
      }
    });
  });
}

async function main() {
  if (state.childIdentity && processIdentity(state.childPid) === state.childIdentity) {
    activeProcess = { pid: state.childPid };
    await terminateChild();
    activeProcess = undefined;
  }
  update({ status: "starting", workerStopped: false, childPid: null, childIdentity: null });
  await processInbox();
  if (closing) return;
  if (launch.worktree && !state.worktreePath) {
    const destination = await createWorktree();
    if (closing) return;
    update({ cwd: destination, worktreePath: destination });
    for (const [field, argumentsList] of [["baseCommit", ["rev-parse", "HEAD"]], ["branch", ["branch", "--show-current"]]]) {
      const git = spawn("git", ["-C", destination, ...argumentsList], { env: environment, stdio: ["ignore", "pipe", "ignore"] });
      let output = "";
      git.stdout.setEncoding("utf8").on("data", chunk => { output += chunk; });
      git.on("error", () => {});
      await once(git, "close");
      if (git.exitCode === 0) update({ [field]: output.trim() || null });
    }
  }
  const argumentsList = ["--mode", "rpc", "--session-dir", join(directory, "sessions"), "--name", launch.name,
    "--extension", launch.extensionPath, "--extension", launch.direnvExtension];
  if (launch.tools) argumentsList.push("--tools", launch.tools.join(","));
  if (launch.systemPromptPath) argumentsList.push("--append-system-prompt", launch.systemPromptPath);
  if (state.sessionFile) argumentsList.push("--session", state.sessionFile);
  const child = spawn(launch.executable, argumentsList, { cwd: state.cwd, env: environment, detached: true, stdio: ["pipe", "pipe", "pipe"] });
  activeProcess = child;
  child.stdin.on("error", error => { if (!closing) void finish("failed", error.message); });
  child.stderr.on("data", chunk => appendFileSync(join(directory, "stderr.log"), chunk, { mode: 0o600 }));
  child.stdout.setEncoding("utf8").on("data", chunk => {
    outputBuffer += chunk;
    let newline;
    while ((newline = outputBuffer.indexOf("\n")) !== -1) {
      const line = outputBuffer.slice(0, newline).replace(/\r$/, "");
      outputBuffer = outputBuffer.slice(newline + 1);
      if (!line) continue;
      try { handleRecord(JSON.parse(line)); } catch (error) { void finish("failed", `Invalid Pi event: ${error.message}`); }
    }
  });
  child.on("error", error => { void finish("failed", error.message); });
  child.on("exit", (code, signal) => {
    if (!closing) void finish("interrupted", `Pi exited unexpectedly (${signal || code}). Session and changes are preserved.`);
  });
  await once(child, "spawn");
  update({ childPid: child.pid, childIdentity: processIdentity(child.pid) });
  const available = await command("get_available_models");
  if (!available.models.some(model => model.provider === launch.provider && model.id === launch.model)) {
    throw new Error(`Model is unavailable: ${launch.provider}/${launch.model}`);
  }
  await command("set_model", { provider: launch.provider, modelId: launch.model });
  // Without a requested level, the child keeps the model's default level.
  if (launch.thinking) {
    const levels = await command("get_available_thinking_levels");
    if (!levels.levels.includes(launch.thinking)) throw new Error(`Thinking level ${launch.thinking} is unsupported by ${launch.provider}/${launch.model}`);
    await command("set_thinking_level", { level: launch.thinking });
  }
  const childState = await command("get_state");
  if (childState.model?.provider !== launch.provider || childState.model?.id !== launch.model || (launch.thinking && childState.thinkingLevel !== launch.thinking)) {
    throw new Error("Child model or thinking level differs from the launch request");
  }
  update({ sessionFile: childState.sessionFile, childSessionId: childState.sessionId, thinking: childState.thinkingLevel });
  ready = true;
  await processInbox();
}

main().catch(error => { if (!closing) void finish("failed", error.message); });
